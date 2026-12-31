-- Pictures and files for the page.
--
-- It can only get those of the conversation: what the agent handed over, wrote about or worked
-- on, and what you sent. None goes out as something that could run in the page's place: a web
-- page or a drawing goes as text, the rest as plain bytes, and look.js shows it.

local util = require("roar.util")
local media = require("roar.agents.media")
local clips = require("roar.speech.clips")
local window = require("roar.window")
local Web = require("roar.window.web")

local AT_ONCE = 3               -- pictures being made ready side by side
local TEXT = 512 * 1024         -- bytes of a file that are shown as text
local MOST = 80 * 1024 * 1024   -- bytes of one that comes through whole
local SIZES = { small = 720, large = 2200 } -- pixels: in the conversation, and by itself
local DOCS = { doc = true, docx = true, rtf = true, odt = true }
local CANT = "This kind of file can't be shown here"

local Files = {}
Files.__index = Files

function Files.new(server)
  local self = setmetatable({
    server = server,
    pictures = util.mkdir(window.path("pictures")),
    uploads = util.mkdir(window.path("uploads")),
    making = {},   -- [file] = { ids = the requests for it, argv =, proc = }
    line = {},     -- those that wait for their turn
    helpers = {},  -- programs whose words are an answer: { id =, kind =, proc = }
  }, Files)
  -- What's shown can be had again from the log. What you've sent may still be of use to the agent.
  for folder, days in pairs({ [self.pictures] = "+7", [self.uploads] = "+30" }) do
    rex.exec({ "find", folder, "-type", "f", "-mtime", days, "-delete" }, { stdout = false, stderr = false })
  end
  return self
end

-- Making --------------------------------------------------------------------------

-- Answer with the picture `name`, made by argv(file) the first time. Its type is beside it.
local function make_once(self, id, name, argv)
  local file = self.pictures .. "/" .. name
  local kind = util.read(file .. ".type")
  if kind and util.exists(file) then return self.server.web:file(id, kind, file) end
  if self.making[file] then
    table.insert(self.making[file].ids, id)
    return
  end
  self.making[file] = { ids = { id }, argv = argv(file) }
  self.line[#self.line + 1] = file
end

-- One that picture.pl makes, `most` pixels wide, from a file or from a place in the log.
local function picture(self, id, name, most, ...)
  local from = { ... }
  make_once(self, id, name, function(file)
    return { window.perl(), util.root() .. "/agents/picture.pl", file, tostring(most), unpack(from) }
  end)
end

-- Answer with what a program prints.
local function ask_program(self, id, kind, argv)
  local proc = rex.exec.start(argv, { detach = true, stderr = false })
  if not proc then return self.server.web:refuse(id, 415, CANT) end
  self.helpers[#self.helpers + 1] = { id = id, kind = kind, proc = proc }
end

local function finish_picture(self, file, job)
  local web, r = self.server.web, job.proc:wait() or {}
  self.making[file] = nil
  local kind = r.ok and (r.stdout or ""):match("^(image/%w+)")
  if kind then util.write(file .. ".type", kind) end
  for _, id in ipairs(job.ids) do
    if kind then web:file(id, kind, file) else web:refuse(id, 404, "That picture can't be shown") end
  end
end

-- Go on with what there is to do.
function Files:work()
  local web, busy = self.server.web, 0
  for n = #self.helpers, 1, -1 do
    local one = self.helpers[n]
    if not one.proc:running() then
      table.remove(self.helpers, n)
      local r = one.proc:wait() or {}
      if r.ok then web:send(one.id, 200, one.kind, r.stdout or "") else web:refuse(one.id, 415, CANT) end
    end
  end
  for file, job in pairs(self.making) do
    if job.proc and not job.proc:running() then finish_picture(self, file, job) elseif job.proc then busy = busy + 1 end
  end
  while busy < AT_ONCE and #self.line > 0 do
    local file = table.remove(self.line, 1)
    local job = self.making[file]
    job.proc = rex.exec.start(job.argv, { detach = true, stderr = false })
    busy = busy + 1
    if not job.proc then finish_picture(self, file, { ids = job.ids, proc = { wait = function() end } }) end
  end
end

-- Requests ------------------------------------------------------------------------

-- A picture of the conversation.
function Files:picture(id, which, size)
  local feed = self.server.news.feed
  local p = feed and feed:picture(which)
  if not p then return self.server.web:refuse(id, 404, "Nothing here") end
  picture(self, id, feed.id:gsub("[^%w%-]", "") .. "-" .. which .. "-" .. size, SIZES[size], feed.path, tostring(p.at),
    tostring(p.size), tostring(p.k))
end

-- One you've sent.
function Files:sent(id, name, size)
  picture(self, id, "sent-" .. name .. "-" .. size, SIZES[size], self.uploads .. "/" .. name)
end

-- Where a picture you've sent is, if there's one by that name.
function Files:upload(name)
  local path = self.uploads .. "/" .. tostring(name)
  return tostring(name):find("^[%w%-]+%.%w+$") and util.exists(path) and path or nil
end

function Files:receive(id, body)
  local ext = body:sub(1, 3) == "\255\216\255" and "jpg" or body:sub(1, 4) == "\137PNG" and "png"
  if not ext then return self.server.web:refuse(id, 415, "Only pictures can be sent") end
  local name = os.date("%Y%m%d-%H%M%S-") .. (Web.random_name() or "0"):sub(1, 6) .. "." .. ext
  util.write(self.uploads .. "/" .. name, body)
  self.server.web:json(id, { name = name })
end

-- The icon picked for Rex, for the lock screen.
function Files:icon(id)
  if not util.mac then return self.server.web:refuse(id, 415, "Only a Mac can tell") end
  ask_program(self, id, "text/plain", { "osascript", "-l", "JavaScript", util.root() .. "/window/icon.js" })
end

-- The logo, in the colors of that icon: roar-NAME.svg where it has its own.
local LOGO = [[
pick=$(defaults read com.superlogical.rex Workspace.appIcon 2>/dev/null)
cat "$0/roar-$pick.svg" 2>/dev/null || cat "$0/roar.svg"]]
function Files:logo(id)
  local svg = "image/svg+xml"
  if not util.mac then return self.server.web:file(id, svg, util.root() .. "/roar.svg") end
  ask_program(self, id, svg, { "sh", "-c", LOGO, util.root() })
end

-- A file of message `n`, the k-th of those that `where` says.
local function path_of(feed, where, n, k)
  for _, item in ipairs(feed and feed.items or {}) do
    if item.n == n then
      if where == "file" then return (item.files or {})[k] end
      if where == "step" then return ((item.steps or {})[k] or {}).path end
      if where == "ref" then return (media.paths(item)[k] or {}).at end
    end
  end
end

local function as_text(web, id, path, size)
  local f = io.open(path, "rb")
  local text = f and f:read(TEXT) or ""
  if f then f:close() end
  if text:find("%z") then return web:refuse(id, 415, CANT) end
  if size > TEXT then text = text:gsub("[^\n]*$", "") end -- no half a line
  web:send(id, 200, "text/plain;charset=utf-8", text)
end

-- One of those, in the way `how` says:
--   small, large   a picture           text      the beginning of what's in it
--   raw            all of it           doc       a Word file and the like, as a web page
--   pages          how many a PDF has  page-3    one of them, as a picture
function Files:file(id, where, n, k, how)
  local web, path = self.server.web, path_of(self.server.news.feed, where, n, k)
  if type(path) ~= "string" or not util.exists(path) then return web:refuse(id, 404, "The file is gone") end
  local ext, size = (path:match("%.(%w+)$") or ""):lower(), util.size(path)
  local name = "file-" .. clips.name(path .. size, size, "") .. "-" .. how
  if SIZES[how] then return picture(self, id, name, SIZES[how], path) end
  if how == "text" then return as_text(web, id, path, size) end
  if how == "raw" then
    if size > MOST then return web:refuse(id, 415, "It's too big to come through here") end
    return web:file(id, "application/octet-stream", path)
  end

  -- macOS reads the rest.
  local page = how:match("^page%-(%d+)$")
  if not (how == "doc" or how == "pages" or page) then return web:refuse(id, 404, "Nothing here") end
  if not util.mac or how == "doc" and not DOCS[ext] then return web:refuse(id, 415, CANT) end
  if how == "doc" then
    return ask_program(self, id, "text/plain;charset=utf-8", { "textutil", "-convert", "html", "-stdout", path })
  end
  local pages_js = { "osascript", "-l", "JavaScript", util.root() .. "/window/pages.js", path }
  if how == "pages" then return ask_program(self, id, "application/json", pages_js) end
  make_once(self, id, name, function(file)
    pages_js[6], pages_js[7], pages_js[8] = file, "1500", page
    return pages_js
  end)
end

function Files.is_size(size) return SIZES[size] ~= nil end

return Files
