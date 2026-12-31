-- The window's server: answers the page. It runs in the background, as
--
--   rex do main.lua --all script=window turn=NAME [claude_dir=PATH]
--
-- while a page is open and for a quarter of an hour after. It's split by what there is to look
-- after, and the parts find each other through the server:
--
--   web      the requests and answers themselves, through http.pl
--   pages    which pages are open, and which of them speaks
--   sounds   the reading in the queue, as audio files
--   news     what the pages should know
--   files    pictures and files of the conversation
--   orders   what a page can ask for

local util = require("roar.util")
local clips = require("roar.speech.clips")
local talk = require("roar.talk")
local window = require("roar.window")
local orders = require("roar.window.orders")
local Web = require("roar.window.web")

local PATIENCE = 900 -- seconds it stays when no page is open

local M = {}

local function asset(name) return util.root() .. "/window/" .. name end

local function unescape(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- "/file?a=1&b=2" as the file and { a = "1", b = "2" }.
local function parse(address)
  local file, query = address:match("^/([^?]*)%??(.*)$")
  local q = {}
  for k, v in (query or ""):gmatch("(%w+)=([^&]*)") do q[k] = unescape(v) end
  return file or "", q
end

-- The page -------------------------------------------------------------------------

-- Over the page an iPhone writes the host of its address. "localhost" says little there, so
-- door.html tries a name of its own under it. Since version 26 iOS knows by itself that this is
-- the same device; before, it would ask the network, which could send it anywhere. So it's only
-- for those, and only when what's there knocks back the way this server does: with a picture of
-- the size agreed on. Else it's localhost after all.
local function open_door(server, id)
  local a, b, c, d = (Web.random_name() or ("0"):rep(32)):match("(%x%x)(%x%x)(%x%x)(%x%x)")
  server.sign = { 1 + tonumber(a .. b, 16) % 16000, 1 + tonumber(c .. d, 16) % 16000 }
  local text = (util.read(asset("door.html")) or ""):gsub("/%*sign%*/", table.concat(server.sign, ", "))
  server:send_page(id, text)
end

-- The page itself. What it would ask for first comes with it, which saves a way there and back.
local function open_page(server, id, q)
  local text, p = server.html, (Web.random_name() or ""):sub(1, 16)
  if p ~= "" then
    server.pages.open[p] = { on = q.on or "", asks = 0, seen = os.time() }
    server.pages.main = server.pages.main or p
    server.news:tell()
    local first = rex.json.encode({ p = p, news = server.news:for_page(p, { page = p, from = -math.huge }) })
    text = text:gsub("/%*first%*/null", function() return (first:gsub("<", "\\u003c")) end)
  end
  server:send_page(id, text)
end

-- What's there for anyone who knows the address. Returns false for anything else.
local function fixed(server, id, file, q)
  local web = server.web
  if file == "" then
    server.news:look_at_pane() -- for its theme
    if q.door then open_door(server, id) else open_page(server, id, q) end
  elseif file == "knock" then
    local svg = '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d"/>'
    web:send(id, 200, "image/svg+xml", svg:format(server.sign[1], server.sign[2]))
  elseif file == "roar.svg" then
    server.files:logo(id)
  elseif file == "look" then
    web:file(id, "text/javascript;charset=utf-8", asset("look.js"))
  elseif file == "icon" then
    server.files:icon(id)
  else
    return false
  end
  return true
end

-- Sound, pictures and files, by their address. Returns false for anything else.
local function media(server, id, file)
  local files = server.files
  local reading, i, k = file:match("^clip/([%d%-]+)/(%d+)%.?(%d*)$") -- before v0.3.0 without the piece
  if reading then
    server.news:look()
    server.sounds:request(id, reading, tonumber(i), tonumber(k) or 1)
    return true
  end
  local which, size = file:match("^picture/([%d%-]+)/(%l+)$")
  if which and files.is_size(size) then
    files:picture(id, which, size)
    return true
  end
  local name, of = file:match("^sent/([%w%-]+%.%l+)/(%l+)$")
  if name and files.is_size(of) and files:upload(name) then
    files:sent(id, name, of)
    return true
  end
  local where, n, nth, how = file:match("^(%l+)/(%-?%d+)/(%d+)/([%l%d%-]+)$")
  if where == "file" or where == "ref" or where == "step" then
    files:file(id, where, tonumber(n), tonumber(nth), how)
    return true
  end
  return false
end

-- What an open page asks, by the file in its address.
local asks = {}

-- News, once there's something the page doesn't have.
function asks.state(server, id, q)
  local pages, p = server.pages, q.p
  if not pages.main then pages.main = p end
  server.news:tell()
  local knows = {
    page = p, since = os.time(), reading = q.reading, count = tonumber(q.count), screen = tonumber(q.screen),
    chat = q.chat, cv = tonumber(q.cv) or 0, from = tonumber(q.from) or -math.huge,
  }
  if tonumber(q.v) ~= server.news.version then return server.web:json(id, server.news:for_page(p, knows)) end
  pages.polls[id] = knows
end

function asks.upload(server, id, _, body) server.files:receive(id, body) end

-- Sound from its microphone, for the Talk that's going on.
function asks.mic(server, id, q, body)
  local t = talk.status()
  if t and t.id == q.talk and t.busy and t.state ~= "writing" then talk.hear(body) end
  server.web:send(id, 200, "text/plain", "")
end

asks["do"] = function(server, id, q, body)
  local o = rex.json.decode(body) or {}
  if o.what ~= "bye" then server.news:tell() end -- something may have been pressed in Rex a moment ago
  local r = orders[o.what] and orders[o.what](server, q.p, o) or {}
  server.news:tell()
  server.web:json(id, {
    v = server.news.version, id = r.id, keyboard = r.keyboard, panes = r.panes, typed = r.typed,
    error = r.ok == false and tostring(r.error) or nil,
  })
end

local POSTS = { upload = true, mic = true, ["do"] = true }

local function answer(server, id, method, address, body)
  local file, q = parse(address)
  if fixed(server, id, file, q) or media(server, id, file) then return end
  local p, pages = q.p, server.pages
  if not p or not p:find("^%w+$") or pages.closed[p] then return server.web:refuse(id, 404, "Nothing here") end
  local page = pages.open[p] or { on = q.on or "", asks = 0 }
  pages.open[p] = page
  page.seen, page.ready, page.hidden = os.time(), q.ready == "1", q.hidden == "1"
  if file ~= "mic" then page.asks = page.asks + 1 end
  pages:report()
  if asks[file] and (method == "POST" or not POSTS[file]) then return asks[file](server, id, q, body) end
  server.web:refuse(id, 404, "Nothing here")
end

-- The server -----------------------------------------------------------------------

local Server = {}
Server.__index = Server

function Server:send_page(id, html)
  html = html:gsub("/%*theme%*/", function() return self.news.style end)
  self.web:send(id, 200, "text/html;charset=utf-8", html)
end

function Server:stop(why)
  util.log("info", "page: stopped, " .. why)
  self.sounds:delete()
  if util.read(window.path("turn")) == self.turn then os.remove(window.path("status.json")) end
  self.web:stop()
  rex.stop(0)
end

function Server:each_second()
  local now = os.time()
  local held_up = now - self.ticked > 2
  self.ticked = now
  if util.read(window.path("turn")) ~= self.turn then return self:stop("a newer one took over") end
  if not self.web:running() then return self:stop("its web server ended") end
  if now % 10 == 0 and not rex.call("server.version", {}) then return self:stop("Rex stopped") end
  self.news:each_second()
  self.pages:each_second(held_up)
  if now - self.pages.empty_since > PATIENCE then return self:stop("nobody was listening") end
  self.pages:report(true)
  self.news:tell()
  self.sounds:make_ahead()
end

function M.run(args)
  local html = require("roar.window.page").read()
  local server = setmetatable({
    turn = args.turn,
    html = html,
    edition = clips.name(html, "", ""), -- a page that's older loads itself again
    sign = { 1, 1 },                    -- how the last one at the door knows this server
    ticked = os.time(),
  }, Server)
  server.pages = require("roar.window.pages").new(server)
  server.sounds = require("roar.window.sounds").new(server)
  server.files = require("roar.window.files").new(server)
  server.news = require("roar.window.news").new(server, args)
  server.news:listen()

  local err
  server.web, err = Web.start({
    request = function(...) answer(server, ...) end,
    gone = function(id) server.pages.polls[id] = nil end,
    listening = function() server.pages:report() end,
  })
  if not server.web then return util.log("warn", "page: " .. err) end

  local second = 0
  rex.every(0.1, function()
    server.sounds:work()
    server.files:work()
    if os.time() ~= second then
      second = os.time()
      server:each_second()
    elseif server.pages:any() then
      server.news:tell()
    end
  end)
end

return M
