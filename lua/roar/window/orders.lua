-- What a page can ask for, or tell: orders[what](server, p, o), with the page's name and what
-- came with it. What they return tells the page how it went.

local util = require("roar.util")
local queue = require("roar.speech.queue")
local indicator = require("roar.speech.indicator")
local talk = require("roar.talk")
local window = require("roar.window")

local orders = {}

local ANOTHER = { ok = false, error = "That's for another pane now" }

-- Pages ---------------------------------------------------------------------------

function orders.hello(server, p, o)
  local pages = server.pages
  local on, main = pages.open[p].on, pages:speaker()
  local another = main ~= nil and pages.main ~= p and main.on == on
  pages:speak_on(p)
  window.opened(on)
  if tostring(o.agent):find("(iPhone;", 1, true) then window.note_iphone(on) end
  util.log("info", string.format("page: open on %s%s, at %s, %s", pages:device(p), another and " as well" or "",
    tostring(o.host):sub(1, 40), tostring(o.agent):sub(1, 160)))
end

function orders.here(server, p) server.pages:speak_on(p) end

-- It went to the background or came back. Each request says which.
function orders.view(server, p, o)
  local where = server.pages.open[p].hidden and "in the background on " or "back in view on "
  util.log("info", "page: " .. where .. server.pages:device(p) .. ", " .. tostring(o.sound):sub(1, 20))
end

function orders.log(_, _, o) util.log("info", "page: " .. tostring(o.text):sub(1, 300)) end

-- The reading ---------------------------------------------------------------------

-- The page is reading section o.pos, or has stopped. Where to read is for Rex to say, except
-- when the page went on by itself while it was out of reach.
function orders.at(server, p, o)
  local pages, sounds = server.pages, server.sounds
  if o.reading ~= sounds.reading then return end
  local back = pages:was_reading(p) and o.on
  pages.away = nil
  if back then
    pages:speak_on(p)
    queue.carry_on(o.pos)
    server.news:look()
  elseif o.meanwhile and pages.main == p and sounds.play then
    util.write(queue.dir() .. "/pos", tostring(o.pos))
    server.news:look()
  end
  if pages.main ~= p or not sounds.play or o.pos ~= sounds.pos then return end
  pages:mark(p, o.on)
  if o.on then indicator.show(queue.dir(), "playing", sounds.pos, sounds.count) end
end

-- It has finished section o.pos, and goes on to the next by itself.
function orders.ended(server, p, o)
  local pages, sounds = server.pages, server.sounds
  local mine = pages.main == p or pages:was_reading(p)
  local there = o.pos == sounds.pos or o.meanwhile and o.pos > sounds.pos
  if not mine or o.reading ~= sounds.reading or not there then return end
  util.write(queue.dir() .. "/pos", tostring(o.pos + 1))
  if o.pos + 1 > sounds.count then
    if pages.main == p then pages:mark(p, false) end
    indicator.clear(queue.dir())
  end
end

-- `again`: what this page was reading and paused, also when it was another pane's.
function orders.play(server, p, o)
  server.pages:speak_on(p)
  if queue.playing() and server.sounds.play then return end
  local from = server.news.from
  if o.again and queue.paused(from.block) then
    return server.news:action("roar_read", { block = from.block, session = from.session })
  end
  return server.news:action("roar_read")
end

-- Where a page stopped, for if it goes on in the pane: a bit earlier than that. `was` is the
-- section it was in.
local function stopped(o, was)
  local at = o.pos == was and tonumber(o.at)
  if at and at > 1 then queue.keep_place(was, at - 1) end
end

function orders.pause(server, p, o)
  local pages, sounds = server.pages, server.sounds
  if sounds.play and not queue.playing() then pages:mark(p, true) end -- it hadn't started yet
  local was = sounds.play and sounds.pos
  queue.pause()
  stopped(o, was)
  pages.open[p].sounding = nil
end

function orders.bye(server, p, o)
  local pages, sounds = server.pages, server.sounds
  util.log("info", "page: closed on " .. pages:device(p))
  pages.closed[p] = true
  local was = sounds.play and pages.main == p and pages.open[p].sounding and sounds.pos
  pages:drop(p)
  stopped(o, was)
  pages:report()
end

function orders.go(server, p, o)
  server.pages:speak_on(p)
  return server.news:action("roar_sections", { section = tonumber(o.to) })
end

-- Read from this message on.
function orders.read(server, p, o)
  server.pages:speak_on(p)
  return server.news:action("roar_read", { part = tostring(o.part), switch = true })
end

-- The reply before this one, or after it.
function orders.turn(server, p, o)
  server.pages:speak_on(p)
  return server.news:action(tonumber(o.step) == 1 and "roar_later" or "roar_earlier")
end

-- The new reply that waits.
function orders.fresh(server, p)
  server.pages:speak_on(p)
  queue.pause()
  return server.news:action("roar_read_reply")
end

function orders.auto(server) return server.news:action("roar_auto") end

-- The conversation ----------------------------------------------------------------

-- What came before what the page has of it.
function orders.more(server, p) server.news:load_more(server.pages.open[p]) end

-- The agents' panes, to pick another one from.
function orders.panes(server)
  server.news.others = {}
  return server.news:action("roar_panes", { list = true })
end

-- The one that was picked, which is read right away.
function orders.pane(server, p, o)
  server.pages:speak_on(p)
  if o.block ~= server.news.pane.block then server.news:heard() end
  return server.news:action("roar_panes", { pane = tostring(o.block), session = tostring(o.session) })
end

-- Go to the pane that's being read.
function orders.follow(server) window.show(server.news.from.block, server.news.from.session) end

-- Answering -----------------------------------------------------------------------

-- Talk. The page records, and sends the sound to /mic as it goes.
function orders.talk(server, p)
  server.pages:speak_on(p)
  return server.news:action("roar_talk", { buttons = true })
end
function orders.send(_, _, o) talk.order("send", type(o.before) == "string" and o.before or nil, "page") end
function orders.keep() talk.order("keep", nil, "page") end
function orders.cancel() talk.order("cancel", nil, "page") end

-- What was typed on the page is typed into the pane once. When the answer to that got lost, the
-- page sends the same again, or a new page asks what became of it. So the last ones are kept:
-- { id =, ok =, error = }.
local typed
local function load_typed()
  typed = typed or util.read_json(window.path("typed.json")) or {}
  return typed
end
local function save_typed() util.write_json(window.path("typed.json"), typed) end

local function was_typed(id)
  for _, one in ipairs(load_typed()) do
    if one.id == id then return one end
  end
end
local function note_typed(one)
  load_typed()
  typed[#typed + 1] = one
  while #typed > 30 do table.remove(typed, 1) end
  return one
end

-- What became of it? If it didn't get here, it's back in the box, and isn't typed any more either.
function orders.typed(_, _, o)
  local id = tostring(o.id)
  local one = was_typed(id) or note_typed({ id = id, ok = false, error = "It's back in the box" })
  save_typed()
  return { typed = one.ok ~= false }
end

function orders.words(server, _, o)
  local pane, files = server.news.pane, type(o.files) == "table" and o.files or {}
  if not pane.block or type(o.text) ~= "string" or not (o.text:find("%S") or files[1]) then return end
  local id = tostring(o.id)
  local before = was_typed(id)
  if before then return before end
  if o.block ~= pane.block then return ANOTHER end
  local one = note_typed({ id = id }) -- at once, in case it's asked again while Rex types
  -- What you attached goes in by its path, as Rex's own composer does it.
  local text = o.text
  for _, name in ipairs(files) do
    local path = server.files:upload(name)
    if path then text = text .. "\n" .. path end
  end
  local ok, err = util.type_into(pane.block, pane.session, (text:gsub("^%s+", "")), true)
  one.ok, one.error = ok, not ok and tostring(err) or nil
  save_typed()
  if ok then server.news:heard() end
  return one
end

local function press(server, key)
  local pane = server.news.pane
  local r, err = util.block_call("input", pane.block, pane.session, { parts = { { key = key } } })
  server.news:look_again()
  return { ok = r ~= nil, error = err }
end

-- An answer from the menu: only to the one the page showed, since what 1 means changes with it.
function orders.choose(server, _, o)
  local news = server.news
  if o.block ~= news.pane.block then return ANOTHER end
  news:look_at_program()
  local menu = news:read_menu()
  if not menu or menu.id ~= o.of then return { ok = false, error = "It asks something else now" } end
  for _, option in ipairs(menu.options) do
    if option.key == o.key then return press(server, option.key) end
  end
end

-- The keys a phone doesn't have.
local KEYS = {
  escape = true, tab = true, up = true, down = true, left = true, right = true, enter = true, ["ctrl+c"] = true,
}
function orders.key(server, _, o)
  if o.block ~= server.news.pane.block then return ANOTHER end
  if KEYS[o.key] then return press(server, o.key) end
end

return orders
