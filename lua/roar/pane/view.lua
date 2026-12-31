-- What's in view: gathers it from the other parts, and has it drawn as pictures (pictures.lua),
-- or writes it as text (board.lua, strip.lua).

local util = require("roar.util")
local queue = require("roar.speech.queue")
local agents = require("roar.agents")
local talk = require("roar.talk")
local join = require("roar.speech.join")
local window = require("roar.window")
local themes = require("roar.window.theme")
local board = require("roar.pane.board")
local cells = require("roar.pane.cells")
local strip = require("roar.pane.strip")
local terminal = require("roar.pane.terminal")

local View = {}
View.__index = View

function View.new(pane)
  return setmetatable({
    pane = pane,
    spots = {},        -- what can be pressed, and where
    laid = nil,        -- how the conversation and the box are laid out; nil in a strip
    written = {},      -- the rows of text in the terminal, and the cursor's `place`
    flat = nil,        -- the rows of the conversation that are in view, while that's text
    colors = nil,      -- from your theme
    theme = nil,
    themed_at = nil,   -- and when that was looked up
    light = false,     -- it's a light one
    mode = nil,        -- playing or not, and the state of a Talk
    sections = 0,      -- how many there are in the queue
    counted_at = 0,    -- and when they were counted: that opens every one's file
    ended = nil,       -- the last Talk whose end was seen to
    url = nil,         -- the window's address, to be tapped
    url_at = nil,
    retrying = false,
  }, View)
end

-- The pane while there's no picture in it yet: a name, about where the picture has it. Or only
-- `text`, in the middle, as the pane beside it has it (see speech/join.lua).
function View.quiet(cols, rows, name, text)
  local lines = {}
  for y = 1, rows do lines[y] = "" end
  if text then
    local left = math.max(0, math.floor((cols - #text) / 2))
    lines[math.floor(rows / 2)] = string.rep(" ", left) .. "\27[2m" .. text .. "\27[0m"
  else
    lines[math.min(rows, 2)] = "       \27[1m" .. cells.fit(name or "", math.max(4, cols - 14)) .. "\27[0m"
  end
  return lines
end

function View:look_at_theme()
  local pane = self.pane
  if self.themed_at and os.time() - self.themed_at < (pane.seen and 30 or 120) then return end
  local r = util.block_call("format", pane.id, pane.session, {
    format = "vt", extra_palette = true, area = { from = "cursor", to = "cursor" },
  })
  self.theme = themes.read(r and r.content)
  self.colors, self.themed_at = cells.colors(self.theme, self.light), os.time()
end

function View:count_again() self.sections, self.counted_at = 0, 0 end

-- A picture is in view, with these spots.
function View:drawn(spots, laid)
  self.spots, self.laid, self.written = spots, laid, {}
end

-- What there is to show in a pane that has room for all of it.
local function fill(self, state, status, t)
  local pane, switcher, conversation = self.pane, self.pane.switcher, self.pane.conversation
  local at = pane.devices.at
  local ours = pane.reply:fill(state, status)
  if status.playing and not ours and status.block then
    state.note = pane.note or "Reading " .. agents.title(status.block, status.session)
  end
  if t and t.block ~= pane.target then state.talk = nil end
  state.target, state.agents = pane.target, switcher.menu
  state.picking, state.editing = switcher.picking, switcher.editing
  state.doing, state.elsewhere = switcher.doing, next(switcher.others) ~= nil
  state.asks = util.menu(switcher.doing) and (switcher.doing.msg or "") or nil
  state.box, state.focus, state.url = pane.box, pane.focus, self.url
  state.empty = not pane.target and "Start an agent in any pane, and it shows up here" or nil
  state.small = pane.cols >= 70 and not pane.own
  state.card = pane.card and { text = pane.card.text, yes = pane.card.yes, no = pane.card.no } or nil
  state.window = pane.own and at.touch and at.far and at.can["client.url.open"] or false
  state.compose, state.composing = pane.keyboard:composes(), pane.keyboard.composing
  conversation:let_go(status.playing)
  state.top = conversation.top
  conversation:lay(state)
  switcher:beside(state)
end

-- Only what's different, and all of it at once. `away` goes first. When the conversation has
-- only moved, the terminal moves what it has, and what's written are the rows that weren't there.
local function write(self, lines, cursor, away, flat)
  local pane, was = self.pane, self.written
  local out = { away }
  local by = flat and self.flat and #lines == #was and self.flat.view == flat.view and flat.from - self.flat.from or 0
  if by ~= 0 and math.abs(by) < flat.view then
    out[#out + 1] = string.format("\27[3;%dr\27[%d%s\27[r", 2 + flat.view, math.abs(by), by > 0 and "S" or "T")
    local moved = { place = was.place }
    for y = 1, #was do moved[y] = was[y] end
    for y = 3, 2 + flat.view do
      local from = y + by
      moved[y] = from >= 3 and from <= 2 + flat.view and was[from] or ""
    end
    was = moved
  end
  self.flat = flat
  if #lines ~= #was then
    out[#out + 1] = "\27[H\27[2J"
    was = {}
  end
  for y, line in ipairs(lines) do
    if line ~= was[y] then out[#out + 1] = (pane:roomy() and string.format("\27[%d;1H\27[2K", y) or "") .. line end
  end
  local place = cursor and string.format("\27[%d;%dH\27[?25h", cursor[2], cursor[1]) or "\27[?25l"
  if #out == 0 and place == was.place then
    self.written = was
    return
  end
  lines.place = place
  self.written = lines
  pane:put(terminal.BEGIN, table.concat(out), place, terminal.END)
end

-- The pane with room for everything. Returns the rows to write, or nil when it's a picture.
local function show_board(self, state)
  local pane, pictures = self.pane, self.pane.pictures
  if not pictures:drawable() then pictures.begun = nil end -- the first one isn't late while nobody looks
  if pictures:drawable() and pictures:draw(state) then return nil end
  if pictures:possible() and not pictures:late() then
    -- It's about to be a picture, or nobody looks. What's in the terminal shows for a moment when
    -- you come back to it, so that's only a name, where the picture has it too.
    return View.quiet(pane.cols, pane.rows, state.name, pane.sound:covers() and join.TEXT)
  end
  if state.chat and pictures:possible() then pane.conversation:lay(state, true) end -- it was for a picture
  local laid = board.lay(pane.cols, pane.rows, state)
  local field = laid.box
  laid.place = function(x, y) return board.place(field, x, y) end
  self.spots, self.laid = laid.spots, laid
  return laid.lines, not (state.talk and state.talk.busy) and laid.cursor
end

local function show_strip(self, state, status)
  local pane = self.pane
  if status.block ~= pane.target then state.pos, state.count = 1, 0 end -- some other pane's reading
  if self.url then
    state.link = window.link(self.url, (self.colors or cells.colors()).blue .. "\27[7;1m Tap here to listen ")
  end
  self.spots, self.laid = strip.layout(pane.cols, pane.rows, state), nil
  return { strip.draw(self.spots, pane.cols, pane.rows, state) }
end

-- The queue's status. While another reading is being put there it isn't whole for a moment: then
-- what's in view stays, and this looks again.
local function read_queue(self)
  if os.time() - self.counted_at >= 2 then
    self.sections, self.counted_at = queue.count(queue.dir()), os.time()
  end
  local status = queue.whole(self.sections)
  if not status and not self.retrying then
    self.retrying = true
    rex.after(0.02, function()
      self.retrying = false
      self:show()
    end)
  end
  return status
end

function View:show()
  local pane, pictures, waits = self.pane, self.pane.pictures, self.pane.waits
  if not pane.settled or pane.size.dip then return end
  pane.seen = pane.devices:watched()
  if pictures:dropped() then return end
  pane.switcher:look()
  self:look_at_theme()
  local status = read_queue(self)
  if not status then return end

  local t = talk.status()
  if t and not t.busy and t.id ~= self.ended then
    self.ended = t.id
    pane.reply:talk_ended(t)
  end
  local mode = tostring(status.playing) .. ((t or {}).state or "")
  if mode ~= self.mode then self.mode, pane.buttons.pressed = mode, nil end
  pane.buttons:let_go()
  if pane.note and os.time() - pane.note_at >= 5 then pane.note = nil end
  if self.url and (os.time() - self.url_at >= 120 or window.in_view()) then self.url = nil end
  pane.sound:offer_window(status)

  local name = pane.switcher.name
  local state = {
    name = not pane.target and "No agents" or name ~= "" and name or "Terminal",
    -- It takes a moment to start, and a tap shows at once.
    playing = (status.playing or waits.play ~= nil) and not waits.dont,
    pos = status.pos, count = status.count, talk = t,
    colors = self.colors, pressed = pane.buttons.pressed, note = pane.note,
  }
  local stay = not pictures:drawable() and pictures:stay()
  local away -- what takes the pictures away
  if pictures.painted and not stay and (pane.devices:is_loading() or not pictures:drawable()) then
    away, self.written, self.flat = pictures:clear(), {}, nil
  end
  local lines, cursor
  if pane:roomy() then
    fill(self, state, status, t)
    if stay then return pictures:out_of_view() end
    pictures:in_view()
    lines, cursor = show_board(self, state)
    if not lines then return end
  else
    lines = show_strip(self, state, status)
  end
  local laid = self.laid
  local text = laid and state.chat and not state.agents
  local flat = text and { from = laid.from, view = laid.view, rows = state.chat.rows }
  write(self, lines, cursor, away, flat or nil)
end

-- Is there something in view that ends by itself, or goes on?
function View:is_lively()
  return self.pane.buttons.pressed or self.pane.note or self.url or self.mode and self.mode ~= "false"
end

return View
