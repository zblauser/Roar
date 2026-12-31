-- What the pages should know: the pane they're for, what its agent does, the conversation, the
-- reading and a Talk. A page asks for news with what it has already, and gets an answer once
-- there's something new.

local util = require("roar.util")
local agents = require("roar.agents")
local chat = require("roar.agents.chat")
local media = require("roar.agents.media")
local extract = require("roar.text.extract")
local queue = require("roar.speech.queue")
local clips = require("roar.speech.clips")
local talk = require("roar.talk")
local window = require("roar.window")
local menus = require("roar.window.menu")
local themes = require("roar.window.theme")

local LAST = 24000    -- bytes of a terminal that are shown
local REMEMBERED = 900 -- seconds: how a Talk ended, for a page that was away then

local News = {}
News.__index = News

function News.new(server, opts)
  local known = util.read_json(window.path("theme.json")) or {}
  return setmetatable({
    server = server,
    opts = opts,           -- with claude_dir, for the agents
    version = os.time() * 10, -- goes up with any news, also from one server to the next
    signature = nil,       -- all of it, as it was when that last went up
    pane = {},             -- the one the page is for: { block =, session =, title =, known = there's an agent }
    pane_json = nil, pane_at = 0,
    doing = nil, asked_at = 0, -- what its program says it's doing, and when that was looked up
    fresh = false,         -- it has a new reply, which waits because you're in the middle of something
    auto = false,          -- auto-read is on for it
    others = {},           -- [another pane] = "done" or "blocked", since you last saw the list
    elsewhere = nil,       -- the one of those two that matters most
    feed = nil, feed_of = nil, feed_at = 0, -- the conversation, see agents/chat.lua
    mores = 0,             -- how often a page has asked for what came before
    screen = nil,          -- a terminal without an agent: { v =, text = }
    screens = os.time(),
    screen_of = nil,       -- the pane that's of, and its last rows
    menu = nil,            -- what the agent waits for, with its answers
    looks = 0,
    from = {},             -- the pane that's being read, which may be another one:
                           -- { block =, session =, title =, prompt = }
    ended = nil,           -- how the last Talk did, and when; its words are never written down
    themes = known,
    style = themes.style(known),
  }, News)
end

-- The pane ------------------------------------------------------------------------

-- Run one of Roar's actions for the page.
function News:action(name, more)
  local args = { block = self.pane.block, session = self.pane.session, page = true }
  for k, v in pairs(more or {}) do args[k] = v end
  local r, err = rex.invoke(util.order(name, args))
  return r or { ok = false, error = tostring(err) }
end

-- Put its last reply in view. With auto-read on, the watcher does that.
function News:get_ready()
  self.fresh = not self.auto and self:action("roar_read", { ready = true }).busy == true
end

function News:look_at_program()
  local pane, was = self.pane, (self.doing or {}).state
  self.doing, self.asked_at = pane.block and agents.doing(pane.block, pane.session, self.opts) or nil, os.time()
  if was == "working" and (self.doing or {}).state ~= was then
    rex.after(1, function() self:get_ready() end) -- once it's written down
  end
end

local function look_at_theme(self)
  local r = util.block_call("format", self.pane.block, self.pane.session, {
    format = "vt", extra_palette = true, area = { from = "cursor", to = "cursor" },
  })
  local theme = themes.read(r and r.content)
  if not theme then return end
  self.themes[theme.light and "light" or "dark"] = theme
  local style = themes.style(self.themes)
  if style == self.style then return end
  self.style = style
  util.write_json(window.path("theme.json"), self.themes)
end

function News:look_at_pane()
  local now = util.read(window.path("pane.json")) or ""
  if now == self.pane_json and os.time() - self.pane_at < 15 then return end
  if now ~= self.pane_json then self.doing, self.fresh = nil, false end
  self.pane_json, self.pane_at = now, os.time()
  local p = rex.json.decode(now) or {}
  self.pane = { block = p.block, session = p.session, title = "" }
  if not p.block then return end
  self.others[p.block] = nil
  self.pane.title = agents.title(p.block, p.session)
  self.pane.known = agents.detect(p.block, p.session) ~= nil
  self:look_at_program()
  look_at_theme(self)
end

-- What's new in the conversation costs next to nothing to see.
local function look_at_chat(self)
  local pane = self.pane
  if self.feed_of ~= pane.block or os.time() - self.feed_at >= 5 then -- it may have begun another one
    self.feed_of, self.feed_at = pane.block, os.time()
    self.feed = pane.block and chat.of(pane.block, pane.session, self.opts) or nil
  elseif self.feed then
    self.feed:update()
  end
end

-- What the agent waits for, or nil and what's on its screen. The menu's `id` goes to the page
-- and back, so it's made short.
function News:read_menu()
  local text = util.menu(self.doing) and extract.pane_text(self.pane.block, self.pane.session, true)
  local menu = menus.read(text or nil)
  if not menu then return nil, text or nil end
  menu.id = clips.name(menu.id, self.pane.block, "")
  return menu, text
end

local function show_screen(self, text)
  self.screens = self.screens + 1
  self.screen = { v = self.screens, text = text }
end

-- A terminal without an agent we know is shown as it is, its last lines. Of an agent that waits
-- for an answer it's the menu, to answer it here. Only while someone looks.
local function look_at_screen(self)
  local pane, of = self.pane, self.screen_of
  if not pane.block then
    self.screen, self.menu, self.screen_of = nil, nil, nil
    return
  end
  if not self.server.pages:in_view() then return end
  self.looks = self.looks + 1
  if self.looks % 4 ~= 1 and of and of.block == pane.block then return end -- every 0.4 seconds
  self.screen_of = { block = pane.block }
  if util.menu(self.doing) then
    local text
    self.menu, text = self:read_menu()
    if not self.menu and text then -- one we can't read: as it looks
      if not (self.screen and self.screen.text == text) then show_screen(self, text) end
      return
    end
  else
    self.menu = nil
  end
  if pane.known then
    self.screen = nil
    return
  end
  local live = extract.pane_text(pane.block, pane.session, true)
  local same = of and of.block == pane.block and of.live == live
  self.screen_of.live = live
  if not same then show_screen(self, extract.pane_tail(pane.block, pane.session, LAST) or live or "") end
end

function News:look_again() self.looks = 0 end

local function look_at_reading(self)
  local reading = self.server.sounds.reading
  if self.from.reading == reading and os.time() - self.from.seen < 15 then return end
  local st = queue.status(0)
  self.from = {
    reading = reading, seen = os.time(), block = st.block, session = st.session,
    title = st.block and agents.title(st.block, st.session) or "", prompt = util.read(queue.dir() .. "/prompt"),
  }
end

-- What was there to read counts as heard once you've answered it, or gone on to another pane.
function News:heard()
  local marker = self.from.block == self.pane.block and queue.unheard()
  if marker then agents.mark_heard(marker) end
end

-- The Talk that's going on, or the last one, as the page shows it. `late` when that's a while
-- ago: then it's only for the page that ended it, if that was away.
function News:talking()
  local t, late = talk.status(), false
  if t then
    self.ended = not t.busy and { t = t, at = os.time() } or nil
  elseif self.ended and os.time() - self.ended.at < REMEMBERED then
    t, late = self.ended.t, true
  end
  return t and {
    id = t.id, block = t.block, state = t.state, busy = t.busy, late = late, code = t.code, error = t.why or t.error,
    sent = t.sent, said = t.said, kept = t.kept, seconds = math.floor(t.seconds or 0), meter = t.meter, text = t.text,
  } or nil
end

-- News ----------------------------------------------------------------------------

-- Everything whose change is news, as one string.
local function signature(self)
  local sounds, pages, pane = self.server.sounds, self.server.pages, self.pane
  local t, doing, speaker = self:talking() or {}, self.doing or {}, pages:speaker()
  local out = {}
  for i, v in ipairs({
    sounds.reading, sounds.gen, sounds.pos, sounds.count, sounds.play, queue.playing() and not sounds.play,
    pages.main or "", speaker and speaker.sounding or false,
    pane.block or "", pane.title or "", self.from.title or "", self.style, self.auto, self.fresh, self.elsewhere or "",
    doing.state or "", doing.msg or "",
    self.feed and self.feed.id or "", self.feed and self.feed.v or "", self.mores,
    self.screen and self.screen.v or "", self.menu and self.menu.id or "",
    t.id or "", t.state or "", t.seconds or "", t.meter or "", t.text or "",
  }) do out[i] = tostring(v) end
  return table.concat(out, "\n")
end

-- See how everything is. Returns true when there's news.
function News:look()
  local sounds, pages = self.server.sounds, self.server.pages
  self:look_at_pane()
  local ok, new = sounds:look()
  if not ok then return false end
  if new then self.fresh = false end
  look_at_reading(self)
  if pages.main and not sounds.play then pages.open[pages.main].sounding = nil end
  local autos = (util.read_json(util.state_dir() .. "/auto.json") or {}).blocks or {}
  self.auto = self.pane.block ~= nil and autos[self.pane.block] ~= nil
  sounds:want_all()
  if pages:any() then
    look_at_chat(self)
    look_at_screen(self)
  end
  self.elsewhere = nil
  for _, state in pairs(self.others) do self.elsewhere = self.elsewhere ~= "blocked" and state or self.elsewhere end
  local now = signature(self)
  if now == self.signature then return false end
  self.version, self.signature = self.version + 1, now
  return true
end

-- Answer the pages that wait for it. What's new may have been seen before this, by a request that
-- had to look: that counts as well.
function News:tell()
  self:look()
  if self.told == self.version then return end
  self.told = self.version
  local polls = self.server.pages.polls
  for id, poll in pairs(polls) do
    self.server.web:json(id, self:for_page(poll.page, poll))
    polls[id] = nil
  end
end

-- What the page `p` should know, that it doesn't by `knows`:
--   reading, count   the reading whose texts it has
--   chat, cv, from   the conversation, its version, and the first message it has of it
--   screen           the version of the terminal's text
function News:for_page(p, knows)
  local sounds, pages, pane = self.server.sounds, self.server.pages, self.pane
  local main, page, turn = pages:speaker(), pages.open[p], queue.status(0).turn or {}
  local screen = self.screen
  local n = {
    v = self.version, edition = self.server.edition, style = self.style,
    -- the reading
    reading = sounds.reading, gen = sounds.gen, pos = sounds.pos, count = sounds.count, play = sounds.play,
    at = sounds.play and (sounds.place.at or 0) > 0 and sounds.place.at or nil,
    earlier = turn.earlier, later = turn.later,
    from = { block = self.from.block, title = self.from.title }, prompt = self.from.prompt,
    here = pages.main == p,
    beside = main ~= nil and pages.main ~= p and main.on == page.on, -- another page on the same device speaks
    sounding = page.sounding == true,
    there = queue.playing() and not sounds.play,
    -- the pane
    pane = pane.title or "", block = pane.block, has_pane = pane.block ~= nil, auto = self.auto, fresh = self.fresh,
    doing = (self.doing or {}).state, asks = util.menu(self.doing) and (self.doing.msg or "") or nil, menu = self.menu,
    elsewhere = self.elsewhere,
    chat = self:chat_for(page, knows),
    screen = screen and { v = screen.v, text = knows.screen ~= screen.v and screen.text or nil } or nil,
    talk = self:talking(),
  }
  if knows.reading ~= sounds.reading or knows.count ~= sounds.count then
    n.texts, n.ids = queue.sections(), queue.ids()
  end
  if sounds.play and sounds.count > 0 then
    n.cuts = {}
    for i = 1, sounds.count do n.cuts[i] = #sounds:pieces(i) end
  end
  return n
end

-- The conversation ----------------------------------------------------------------

-- The number of the message to begin with, going back from `to` or from the end. A page begins
-- with the last of the conversation, from something you said on, and goes back in steps: what's
-- in memory may be hundreds of messages.
local function back(items, to)
  local i = #items
  while i > 0 and to and items[i].n >= to do i = i - 1 end
  local least = i - chat.WANT + 1
  for k = math.max(1, least), math.max(1, least - chat.WANT), -1 do
    if items[k] and items[k].kind == "you" then return items[k].n end
  end
  return (items[math.max(1, least)] or { n = 0 }).n
end

-- Have more of what came before for this page.
function News:load_more(page)
  local feed = self.feed
  if not feed or page.chat ~= feed.id then return end
  if not feed.items[1] or feed.items[1].n >= page.base then feed:more() end
  page.base = back(feed.items, page.base)
  self.mores = self.mores + 1
end

local function about_file(path)
  local name = tostring(path):match("([^/\\]+)$") or "file"
  return { name = name, size = util.size(path), gone = not util.exists(path) or nil }
end

-- A message as the page gets it: without where anything is on this computer.
local function for_the_page(item)
  local one = {}
  for k, v in pairs(item) do one[k] = v end
  one.dir, one.paths, one.pictures, one.files = nil, nil, nil, nil
  one.took = item.kind == "work" and chat.took(item.at, item.till) or nil
  if item.pictures then
    one.pictures = {}
    for k, p in ipairs(item.pictures) do one.pictures[k] = { id = p.id, w = p.w, h = p.h } end
  end
  if item.files then
    one.files = {}
    for k, path in ipairs(item.files) do one.files[k] = about_file(path) end
  end
  -- What it wrote about or worked on can be opened too, if it's there.
  if item.kind == "say" then
    for k, path in ipairs(media.paths(item)) do
      one.refs = one.refs or {}
      one.refs[k] = about_file(path.at)
      one.refs[k].said = path.said
    end
  elseif item.steps then
    one.steps = {}
    for k, step in ipairs(item.steps) do
      local size = step.path and util.size(step.path) or 0
      local there = size > 0
      one.steps[k] = {
        name = step.name, what = step.what, bad = step.bad,
        file = there and step.path:match("([^/\\]+)$") or nil, size = there and size or nil,
      }
    end
  end
  return one
end

-- The conversation, as far as this page doesn't have it yet.
function News:chat_for(page, knows)
  local feed = self.feed
  if not feed then return nil end
  local have = knows.chat == feed.id and knows.cv or 0
  local changed, all = feed:since(have)
  if all or page.chat ~= feed.id then page.chat, page.base = feed.id, back(feed.items) end
  local items = {}
  for _, item in ipairs(all and changed or feed.items) do
    if item.n >= page.base and (all or item.v > have or item.n < knows.from) then
      items[#items + 1] = for_the_page(item)
    end
  end
  return {
    id = feed.id, v = feed.v, items = #items > 0 and items or nil, all = all,
    earlier = feed:earlier() or feed.items[1] ~= nil and feed.items[1].n < page.base,
  }
end

-- To be called every second.
function News:each_second()
  self:talking() -- it may end while no page is there to hear of it
  local sounds = self.server.sounds
  if self.fresh and sounds.pos > sounds.count and not queue.playing() then self:get_ready() end
  -- An agent that doesn't tell Rex what it does is asked, in case it's done.
  if self.server.pages:any() and self.doing and not self.doing.app and os.time() - self.asked_at >= 3 then
    self:look_at_program()
  end
end

function News:listen()
  rex.on("terminal.program_status_changed", function(_, ev)
    if ev.block_id == self.pane.block then return self:look_at_program() end
    local state = (ev.record or {}).state
    self.others[ev.block_id] = (state == "done" or state == "blocked") and state or nil
  end)
  rex.on("terminal.program_status_removed", function(_, ev)
    self.others[ev.block_id] = nil
    if ev.block_id == self.pane.block then self:look_at_program() end
  end)
  rex.on("block_closed", function(_, ev) self.others[ev.block_id] = nil end)
end

return News
