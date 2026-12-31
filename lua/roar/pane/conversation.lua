-- The conversation in the pane, from the agent's own log (see agents/chat.lua): its layout, its
-- pictures, the menu the agent waits with, scrolling and copying.

local util = require("roar.util")
local chat = require("roar.agents.chat")
local media = require("roar.agents.media")
local extract = require("roar.text.extract")
local queue = require("roar.speech.queue")
local menus = require("roar.window.menu")
local lines = require("roar.pane.lines")
local markdown = require("roar.text.markdown")
local drawn = require("roar.pane.drawn")
local rows = require("roar.pane.rows")
local terminal = require("roar.pane.terminal")
local Reply = require("roar.pane.reply")

local SECOND = 5       -- ticks of the pane's clock
local FRAME = 0.016    -- seconds: a flick is many small scrolls, and gets one picture for each of these
local AHEAD = 2        -- how many panes high there's to be more above, until what came before is loaded,
local PIECE = 4 * 1024 * 1024 -- and how much of the log to go through for that at once
local AT_ONCE = 2      -- pictures being made ready side by side
local END = math.huge  -- a `top` that stays at the end when there's more

local Conversation = {}
Conversation.__index = Conversation

function Conversation.new(pane)
  return setmetatable({
    pane = pane,
    feed = nil,            -- what's in the log
    of = nil,              -- the pane it's of
    looked_at = -100,      -- and when that was looked up, in ticks
    text = lines.new(rows),           -- lays it out as rows of text
    drawn = lines.new(drawn),         -- and as things for paint.js
    top = nil,             -- the row it was scrolled to by hand
    top_at = nil,          -- and when, in seconds
    moving = false,        -- a scroll has just been drawn,
    moved_on = false,      -- and there was more of it since
    back = false,          -- up
    menu = nil,            -- what the agent waits for, with the answers
    menu_at = -100,        -- and when that was read
    copied = nil,          -- what was, for a check mark on it
    copied_at = nil,
    sizes = {},            -- [file] = { w, h } of a picture, or false
    asked = {},            -- [picture] = true once it's made ready, or about to be
    line = {},             -- those that wait for their turn
    busy = 0,              -- how many are being made
    came = 0,              -- how many there have been
  }, Conversation)
end

function Conversation:reset()
  self.text, self.drawn = lines.new(rows), lines.new(drawn)
  self.top, self.menu, self.menu_at = nil, nil, -100
end

-- The number of its last message.
function Conversation:last()
  local item = self.feed and self.feed.items[#self.feed.items]
  return item and item.n or 0
end

-- See what's new in the log.
function Conversation:follow()
  local pane = self.pane
  if self.of ~= pane.target or pane.ticks - self.looked_at >= 5 * SECOND then -- it may have begun another one
    self.of, self.looked_at = pane.target, pane.ticks
    self.feed = pane.target and chat.of(pane.target, pane.target_session, pane.opts) or nil
  elseif self.feed then
    self.feed:update()
  end
  if self.feed then self:drop_arrived() end
end

-- What's in the log by now isn't on its way any more.
function Conversation:drop_arrived()
  local reply = self.pane.reply
  for i = #reply.said, 1, -1 do
    local said = reply.said[i]
    for k = #self.feed.items, 1, -1 do
      local item = self.feed.items[k]
      if item.n <= (said.n or 0) then break end
      if item.kind == "you" and Reply.like(item.text) == Reply.like(said.text) then
        reply:arrived(i)
        return self:follow()
      end
    end
  end
end

function Conversation:size(path)
  if self.sizes[path] == nil then self.sizes[path] = media.measure(path) or false end
  return self.sizes[path] or nil
end

-- Lay it out for `state`: things to draw, or rows of text when that can't be done or `as_text`
-- asks for them.
function Conversation:lay(state, as_text)
  self:follow()
  if not self.feed or #self.feed.items == 0 then return end
  local pane, reply = self.pane, self.pane.reply
  local sections = state.sections
  local o = {
    colors = pane.view.colors, doing = pane.switcher.doing, asks = state.asks, said = reply.said,
    sizes = function(path) return self:size(path) end,
    texts = sections, ids = sections and (sections == reply.queued and reply.ids or sections.ids) or nil,
  }
  if as_text or not pane.pictures:possible() then
    state.chat = self.text:lay(self.feed, math.min(pane.cols - 2, 100), o)
    return
  end
  o.shot = function(picture) return self:file(picture) end
  o.menu = state.asks and self:look_at_menu() or nil
  state.chat = self.drawn:lay(self.feed, 0, o)
  state.of, state.came = self.feed.path, self.came
  state.copied = self.copied and pane.ticks - self.copied_at < 8 and self.copied or nil
end

-- The menu ------------------------------------------------------------------------

-- What the agent waits for, with its answers, read from its screen.
function Conversation:look_at_menu()
  local pane = self.pane
  if pane.ticks - self.menu_at >= 3 then
    self.menu_at = pane.ticks
    self.menu = menus.read(extract.pane_text(pane.target, pane.target_session, true))
  end
  return self.menu
end

-- Give an answer from there, but only to what you saw: what 1 means changes with it.
function Conversation:answer(key)
  local pane, switcher, was = self.pane, self.pane.switcher, self.menu
  self.menu_at = -100
  switcher:look_at_program()
  local now = util.menu(switcher.doing) and self:look_at_menu()
  if not (was and now and now.id == was.id) then return pane:tell("It asks something else now") end
  local ok, err = util.block_call("input", pane.target, pane.target_session, { parts = { { key = key } } })
  if not ok then return pane:tell(tostring(err)) end
  self.menu, self.menu_at = nil, pane.ticks + 2
  rex.after(0.3, function()
    switcher:look_at_program()
    pane:show()
  end)
end

-- Pictures ------------------------------------------------------------------------

-- Where a picture of the log is once it's ready to be shown.
function Conversation:file(picture)
  local log = self.feed.path:match("([^/\\]+)%.%w+$") or "log"
  return util.state_dir("page") .. "/pictures/" .. log .. "-" .. picture.id .. "-pane"
end

-- The command that takes one out of the log, at most `most` pixels wide, and then runs `after`,
-- a shell command that finds the file in $out.
local function take_out(feed, picture, file, most, after)
  local script = 'out=$1; shift; /usr/bin/perl "$@" && ' .. after
  return {
    "sh", "-c", script, "sh", file, util.root() .. "/agents/picture.pl", file .. ".new", tostring(most),
    feed.path, tostring(picture.at), tostring(picture.size), tostring(picture.k),
  }
end

-- Have these made ready, as they come into view.
function Conversation:get_pictures(ids)
  for _, id in ipairs(ids) do
    local picture = not self.asked[id] and self.feed and self.feed:picture(id)
    if picture then
      self.asked[id] = true
      self.line[#self.line + 1] = take_out(self.feed, picture, self:file(picture), 900, 'mv -f "$out.new" "$out"')
    end
  end
  while self.busy < AT_ONCE and #self.line > 0 do
    util.mkdir(util.state_dir("page") .. "/pictures")
    local job = rex.exec.start(table.remove(self.line, 1), { detach = true, stdout = false, stderr = false })
    if not job then return end
    self.busy = self.busy + 1
    local function look()
      if job:running() then return rex.after(0.05, look) end
      self.busy, self.came = self.busy - 1, self.came + 1
      self:get_pictures({})
      self.pane:show()
    end
    rex.after(0.05, look)
  end
end

-- Open one, or a file the agent named, in this Mac's Quick Look.
function Conversation:quick_look(kind, which)
  local quiet = { detach = true, stdout = false, stderr = false }
  if kind == "file" and util.exists(which) then
    rex.exec.start({ "qlmanage", "-p", which }, quiet)
    return
  end
  local picture = kind == "shot" and self.feed and self.feed:picture(which)
  if picture then
    local file = util.state_dir("page") .. "/look.png"
    rex.exec.start(take_out(self.feed, picture, file, 2200, 'mv -f "$out.new" "$out" && qlmanage -p "$out"'), quiet)
  end
end

-- Copying -------------------------------------------------------------------------

-- Put a message on the clipboard, or with `number:n` the n-th code in it.
function Conversation:copy(what)
  local n, k = tostring(what):match("^(-?%d+):?(%d*)$")
  n, k = tonumber(n), tonumber(k)
  for _, item in ipairs(self.feed and self.feed.items or {}) do
    if item.n == n then
      local text, at = item.text, 0
      for _, block in ipairs(k and markdown.blocks(item.text) or {}) do
        if block.kind == "code" then
          at = at + 1
          if at == k then text = table.concat(block.lines, "\n") end
        end
      end
      self.copied, self.copied_at = what, self.pane.ticks
      self.pane:put(terminal.clipboard(text))
    end
  end
end

-- Scrolling -----------------------------------------------------------------------

-- What's in view stays there.
function Conversation:hold()
  local laid = self.pane.view.laid
  if not self.top or self.top == END then self.top = laid and laid.from end
  self.top_at = os.time()
end

-- Open or close the agent's work, one of its lines.
function Conversation:toggle(which)
  local laid = self.pane.view.laid
  self:hold()
  local lay = laid and laid.chat and self.drawn or self.text
  lay:toggle(which)
end

-- After a while without a touch the view goes with the reading again.
function Conversation:let_go(playing)
  if self.top and os.time() - self.top_at >= 20 and playing then self.top = nil end
end

-- Paint.js has put `rows` more above what's in view.
function Conversation:moved(rows)
  if self.top and self.top ~= END then self.top = self.top + rows end
end

-- By this many rows, with the mouse at column `x`.
function Conversation:scroll(by, x)
  local pane = self.pane
  local laid = pane.view.laid
  if not laid then return end
  if laid.side and x and x <= laid.side.cols then -- that's the list at the side
    local switcher = pane.switcher
    switcher.first = math.max(0, math.min(#(switcher.side or {}) - 3, switcher.first + by))
    return pane:show()
  end
  local last = math.max(1, laid.height - laid.view + 1)
  self.top = math.max(1, (self.top == END and last or self.top or laid.from) + by)
  if self.top >= last then self.top = END end
  self.top_at = os.time()
  if not (pane.view.flat or laid.chat) then return pane:show() end
  if by < 0 then self.back = true end
  if self.moving then
    self.moved_on = true
    return
  end
  self:show_scroll()
end

-- The first step shows at once, and those that follow within a frame together.
function Conversation:show_scroll()
  self.moving, self.moved_on = true, false
  if self.back then self:load_earlier() end
  self.back = false
  self.pane:show()
  rex.after(FRAME, function()
    self.moving = false
    if self.moved_on then self:show_scroll() end
  end)
end

-- Near the top of what's loaded, get what came before.
function Conversation:load_earlier()
  local feed, view = self.feed, self.pane.view
  if not (self.top and feed and feed:earlier()) then return end
  if view.flat and self.top < 40 then
    local had = #view.flat.rows
    feed:more(nil, PIECE)
    self.top = self.top + math.max(0, #self.text:lay_again(feed).rows - had)
  elseif view.laid.chat and self.top < AHEAD * view.laid.view then
    feed:more(nil, PIECE) -- paint.js says how far that moves what's in view: see moved()
  end
end

-- What you hear stays in view when you pause it.
function Conversation:pause()
  local view = self.pane.view
  if view.flat or view.laid and view.laid.chat then
    self.top, self.top_at = self.top or view.laid.from, os.time()
  end
  queue.pause()
end

return Conversation
