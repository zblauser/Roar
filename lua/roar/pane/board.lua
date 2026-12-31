-- The voice pane when it has room, such as on a phone: the agent's name, the conversation, the
-- player and a box to type in. (With only a few rows it's a strip of buttons, see strip.lua.)
--
-- This says what goes where, and has no state of its own, so it can be tested.
--
--   local b = board.lay(cols, rows, state)
--   b.lines           what to write in each row
--   b.spots           what can be clicked: { id =, x =, y =, w =, h =, to = the section, or agent }
--   b.cursor          { x, y } in the box, or nil when that isn't where you type
--   b.box             where the text in the box is, for board.place() and Box:key()
--   b.height, b.view  rows of conversation there are, and in view; b.from = the first of those
--
-- `state` has what the strip gets (see strip.lay), and:
--   chat              the whole conversation as rows, from lines.lua, where there is one. Then
--                     what you sent and what the agent does is in those
--   sections, prompt  the reading of this pane's agent and what you had asked; nil while the
--                     queue holds some other pane's
--   said              what you sent since: { text =, after = the section it came after }
--   doing             what the agent is doing, see util.doing
--   auto              auto-read is on for it
--   box               what's being typed, from box.new()
--   focus             the box is where you type now
--   compose           the device has a text field of its own to write in: a button for that, and
--                     no box until something is in it
--   turn              which reply of the agent's it is: { earlier =, later = there's one }
--   top               the first row of the conversation to show; nil = where it reads
--   note              a few words to show for a while
--   card              a question that waits for an answer, { text =, yes =, no = }
--   empty             what to say instead of the conversation when there's none
--   url               the window's address, to be tapped
--   fresh             there's a newer reply than the one in view
--   small             it can be made a strip again
--   agents            the list of agents to switch to, while it's open: actions/panes.lua's
--                     rows, with at = the one marked
--   colors            from cells.colors()

local cells = require("roar.pane.cells")
local media = require("roar.agents.media")

local M = {}

local PLAY, PAUSE, NEXT, PREV = "▶", "⏸", "⏭", "⏮"
local DOT, CROSS, CHECK, UP, PEN, FILE = "●", "✕", "✓", "↑", "✎", "▤"
local MORE, LESS, SMALL = "▾", "▴", "▼"
local EDGE, ASK = "▎", "›"
local THICK, THIN, SIDE = "━", "─", "│"
local BARS = { [0] = "▁", "▁", "▂", "▃", "▄", "▅", "▆", "▇" }
local PLAIN, BOLD, FILLED = "\27[0m", "\27[1m", "\27[7;1m"

-- Fewer rows than this make a strip.
M.ROOM = 12
function M.fits(cols, rows) return rows >= M.ROOM and cols >= 34 end

-- What's at a cell.
function M.hit(spots, x, y)
  for _, s in ipairs(spots) do
    if x >= s.x and x < s.x + s.w and y >= s.y and y < s.y + s.h then return s end
  end
end

-- The place in the text of a cell of the screen; `box` is what lay() says about it.
function M.place(box, x, y)
  local l = box.lines[math.max(1, math.min(#box.lines, box.first + y - box.y))]
  local at, w = l.from - 1, box.x
  while at < l.to do
    local c = box.chars[at + 1]
    if x < w + math.max(1, c[2]) then break end
    at, w = at + 1, w + c[2]
  end
  return at
end

-- What scrolls -------------------------------------------------------------------------
--
-- It comes in rows: { text =, x =, style =, id = and to = for a click, now = it's the one marked,
-- right = more, at the other end }, and with those the row that each section starts at.

local function wrapped(text, width)
  return cells.wrap(cells.characters((text:gsub("%s+$", ""))), width)
end

local function pictures(n) return FILE .. " " .. n .. (n > 1 and " pictures" or " picture") end

-- What you sent, in at most `most` rows.
local function yours(text, width, most)
  local sent
  text, sent = media.sent(text)
  if #sent > 0 then text = text .. " " .. pictures(#sent) end
  local lines = wrapped(text:gsub("%s*\n%s*", " "), width)
  local out = {}
  for i = 1, math.min(#lines, most) do out[i] = lines[i].text end
  if #lines > most then
    local last = cells.fit(out[most], width - 1)
    if last:sub(-#cells.CUT) == cells.CUT then last = last:sub(1, -#cells.CUT - 1) end
    out[most] = last:gsub("[%s,;:]+$", "") .. cells.CUT
  end
  return out
end

local function conversation(width, state, most)
  local rows, starts = {}, {}
  local c, turn = state.colors, state.turn or {}
  local function add(row) rows[#rows + 1] = row end
  local function you(text)
    for i, line in ipairs(yours(text, width - 2, most)) do
      add({ text = (i == 1 and ASK .. " " or "  ") .. line, x = 0, style = c.dim })
    end
    add({})
  end
  local function sent(after)
    for _, s in ipairs(state.said or {}) do
      if s.after == after then you(s.text) end
    end
  end

  if turn.earlier then
    add({ text = LESS .. " Earlier", x = 0, id = "earlier", style = c.dim })
    add({})
  end
  if state.sections and (state.prompt or "") ~= "" then you(state.prompt) end
  sent(0)
  for i, text in ipairs(state.sections or {}) do
    starts[i] = #rows + 1
    local now = i == state.pos
    for _, l in ipairs(wrapped(text, width - 2)) do
      add({ text = l.text, x = 2, id = "go", to = i, now = now, style = state.playing and not now and c.dim or "" })
    end
    add({})
    sent(i)
  end
  if turn.later then add({ text = MORE .. " Later", x = 0, id = "later", style = c.dim }) end

  if state.asks then
    for _, l in ipairs(wrapped("It waits for your answer in Rex: " .. state.asks, width - 2)) do
      add({ text = l.text, x = 2, style = c.yellow })
    end
  elseif (state.doing or {}).state == "working" or (state.loading and #rows == 0) then
    add({ text = DOT .. " " .. DOT .. " " .. DOT, x = 2, style = c.dim })
  end
  return rows, starts
end

-- The agents to switch to.
local function choice(width, state)
  local rows, starts = {}, {}
  local c = state.colors
  local tint = { ["needs you"] = c.yellow, new = c.blue }
  for i, agent in ipairs(state.agents) do
    local now, detail = i == state.agents.at, agent.detail or ""
    starts[i] = #rows + 1
    rows[#rows + 1] = {
      text = (cells.fit(agent.title, width - #detail - 4)), x = 2, id = "pick", to = i, now = now, style = BOLD,
      right = detail, tint = tint[detail] or c.dim,
    }
    if (agent.subtitle or "") ~= "" then
      local under = cells.fit(agent.subtitle, width - 2)
      rows[#rows + 1] = { text = under, x = 2, id = "pick", to = i, now = now, style = c.dim }
    end
    rows[#rows + 1] = { id = "pick", to = i }
  end
  return rows, starts
end

-- Where everything goes ----------------------------------------------------------------
--
-- The name is at the top. The rest goes from the bottom up: the box, the buttons, a line of
-- news. What's left is for the conversation, or the agents. Each part gets the row it ends at
-- and gives the one above it.

local Board = {}
Board.__index = Board

function Board:put(x, y, style, text)
  self.lines[y] = self.lines[y] .. string.format("\27[%dG%s%s%s", x, style, text, PLAIN)
end

function Board:spot(id, x, y, w, h, to)
  local spot = { id = id, x = x, y = y, w = w, h = h, to = to }
  self.spots[#self.spots + 1] = spot
  return spot
end

-- A filled area with a word in its middle row.
function Board:block(x, y, w, style, text)
  local middle = math.floor((self.tall - 1) / 2)
  for i = 0, self.tall - 1 do
    self:put(x, y + i, style, i == middle and text or string.rep(" ", w))
  end
end

-- The name, and how it's going.
function Board:title()
  local state, c, left = self.state, self.colors, self.left
  local agents = state.agents
  local name, len = cells.fit(agents and "Agents" or state.name or "", self.width - 14)
  self:put(left, 1, BOLD, name)
  local sign = agents and LESS or MORE
  if state.elsewhere then self:put(left + len + 1, 1, c.blue, sign .. " " .. DOT)
  else self:put(left + len + 1, 1, c.dim, sign) end
  self:spot("panes", 1, 1, len + 6, 2)

  local right = left + self.width
  if state.small then
    right = right - 3
    self:put(right + 1, 1, c.dim, SMALL)
    self:spot("small", right, 1, 4, 2)
  end

  if agents then return end
  if state.asks then self:put(right - 9, 1, c.yellow, "Needs you")
  elseif (state.doing or {}).state == "working" then self:put(right - 7, 1, c.dim, "Working")
  elseif state.fresh then
    self:put(right - 9, 1, c.blue, "New reply")
    self:spot("fresh", right - 10, 1, 10, 2)
  end
end

-- What's in the box: your words, with what you're saying right now.
local function words_of(state, talk)
  local words = state.box:text()
  if not talk or (talk.text or "") == "" then return words end
  return words:gsub("%s+$", "") .. (words:find("%S") and " " or "") .. talk.text
end

local function hint_of(state, talk, ready)
  if not talk then return state.hint or "Type a message" end
  return ready and "Listening" or talk.state == "writing" and "Writing it down" or "Starting"
end

-- One line of the box, with what's selected in it.
function Board:typed(x, y, chars, line, from, to)
  local c = self.colors
  if not from or from >= line.to or to < line.from then return self:put(x, y, c.text, line.text) end
  local a, b = math.max(from + 1, line.from), math.min(to, line.to)
  self:put(x, y, c.text, cells.join(chars, line.from, a - 1) .. c.press .. cells.join(chars, a, b)
    .. "\27[49m" .. cells.join(chars, b + 1, line.to))
end

-- The box has a border, blue while it's where you type.
function Board:typing()
  local state, c, left, width = self.state, self.colors, self.left, self.width
  local talk, box = self.talk, state.box
  local sends = not talk and not self.no_box and not box:empty()
  local focus = state.focus and not talk and not state.agents
  local inner = width - (sends and 8 or 4)
  local words = words_of(state, talk)
  local chars = cells.characters(words)
  local lines = cells.wrap(chars, inner)
  local at = #lines -- the line with the cursor
  if not talk then
    for i, l in ipairs(lines) do
      if box.at >= l.from - 1 then at = i end
    end
  end

  local shown = math.min(#lines, self.rows >= 26 and 6 or 3)
  local first = math.max(1, math.min(at, #lines - shown + 1))
  local y = self.rows - shown - 1
  self.field = { x = left + 2, y = y + 1, lines = lines, first = first, chars = chars }
  if self.no_box then
    self.field.y = self.rows + 2
    return self.rows + 1
  end

  local edge = focus and c.blue or c.line
  self:put(left, y, edge, "╭" .. THIN:rep(width - 2) .. "╮")
  self:put(left, y + shown + 1, edge, "╰" .. THIN:rep(width - 2) .. "╯")
  if #box.pictures > 0 then -- a click takes the last one out
    local label = " " .. pictures(#box.pictures) .. " " .. CROSS .. " "
    local _, w = cells.characters(label)
    self:put(left + 2, y, c.blue, label)
    self:spot("unshot", left + 2, y, w, 1, #box.pictures)
  end
  local from, to = box:selection()
  if talk then from = nil end
  for i = 1, shown do
    local line = lines[first + i - 1]
    self:put(left, y + i, edge, SIDE)
    self:put(left + width - 1, y + i, edge, SIDE)
    if words == "" then self:put(left + 2, y + i, c.dim, hint_of(state, talk, self.ready))
    else self:typed(left + 2, y + i, chars, line, from, to) end
    if focus and at == first + i - 1 then
      local x = 0
      for k = line.from, math.min(box.at, line.to) do x = x + chars[k][2] end
      self.cursor = { math.min(left + 2 + x, left + 1 + inner), y + i }
    end
  end
  if sends then
    self:put(left + width - 5, y + shown, c.blue .. FILLED, " " .. UP .. " ")
    self:spot("post", left + width - 7, y, 8, shown + 2)
  end
  self:spot("box", left, y, width, shown + 2)
  return y
end

-- The buttons for now, with `w` where one has a width of its own; the others share what's left.
function Board:buttons_for_now()
  local state, c = self.state, self.colors
  if self.talk then
    return {
      { id = "cancel", text = CROSS .. " Cancel", len = 8 },
      { id = "keep", text = CHECK .. " Keep", len = 6, off = not self.ready },
      { id = "send", text = UP .. " Send", len = 6, style = c.blue, off = not self.ready },
    }
  end
  local narrow = self.no_box
  local side = narrow and 5 or 7
  local list = {
    { id = "prev", text = PREV, len = 1, w = side },
    { id = "play", text = PLAY .. " Play", len = 6, style = c.blue },
    { id = "next", text = NEXT, len = 1, w = side },
    { id = "talk", text = DOT .. " Talk", len = 6 },
    { id = "auto", text = "Auto", len = 4, w = narrow and 6 or 8, style = state.auto and c.blue or c.dim },
  }
  if state.playing then list[2].text, list[2].len = PAUSE .. " Pause", 7 end
  if narrow then table.insert(list, 1, { id = "write", text = PEN, len = 1, w = 5 }) end
  return list
end

function Board:buttons(y)
  local state, c, width = self.state, self.colors, self.width
  y = y - self.tall
  if state.url then -- one big link instead
    local text = "  " .. PLAY .. " Tap here to listen" .. string.rep(" ", width - 21)
    for i = 0, self.tall - 1 do
      local on = i == math.floor((self.tall - 1) / 2) and text or string.rep(" ", width)
      self:put(self.left, y + i, c.blue .. FILLED .. "\27]8;;" .. state.url .. "\27\\", on .. "\27]8;;\27\\")
    end
    return y
  end

  local list = self:buttons_for_now()
  local fixed, open = 0, 0
  for _, b in ipairs(list) do fixed, open = fixed + (b.w or 0), open + (b.w and 0 or 1) end
  local each = math.min(20, math.floor((width - fixed) / math.max(1, open)))
  local x = self.left
  for _, b in ipairs(list) do
    local w = b.w or each
    local pressed = state.pressed == b.id and c.press or ""
    if pressed ~= "" then self:block(x, y, w, pressed, string.rep(" ", w)) end
    self:put(x + math.floor((w - b.len) / 2), y + math.floor((self.tall - 1) / 2),
      pressed .. (b.off and c.off or b.style or "") .. BOLD, b.text)
    self:spot(b.id, x, y, w, self.tall).off = b.off
    x = x + w
  end
  return y
end

-- A question, with its two answers under it.
function Board:card(y)
  local card, c = self.state.card, self.colors
  local x = self.left + self.width
  y = y - self.tall + 1
  for _, answer in ipairs({ { "card_yes", card.yes, c.blue .. FILLED }, { "card_no", card.no, c.press } }) do
    local id, text, style = unpack(answer)
    local w = #text + 4
    x = x - w
    self:block(x, y, w, style, "  " .. text .. "  ")
    self:spot(id, x, y, w, self.tall)
    x = x - 2
  end
  local lines = cells.wrap(cells.characters(card.text), self.width)
  y = y - #lines
  for i, line in ipairs(lines) do self:put(self.left, y + i - 1, c.text, line.text) end
  return y
end

-- How far it is, how loud you are, or what went wrong.
function Board:news(y)
  local state, c, talk, left, width = self.state, self.colors, self.talk, self.left, self.width
  y = y - 1
  if state.note then
    self:put(left, y, c.yellow, (cells.fit(state.note, width)))
    return y
  end
  if talk then
    local bars = {}
    for d in (talk.meter or ""):sub(-math.min(40, width - 9)):gmatch("%d") do bars[#bars + 1] = BARS[tonumber(d)] end
    local s = talk.seconds or 0
    local time = talk.state == "full" and "Stopped" or string.format("%d:%02d", math.floor(s / 60), math.floor(s % 60))
    self:put(left, y, c.red, DOT .. PLAIN .. " " .. time .. " " .. c.blue .. table.concat(bars))
    return y
  end
  if state.card then return self:card(y) end
  local n, pos = #(state.sections or {}), state.pos or 1
  if n > 0 then
    local over = pos > n
    local where = over and "" or " " .. pos .. "/" .. n
    local long = width - #where
    local done = math.floor(long * (over and 1 or (pos - 1) / n))
    self:put(left, y, c.blue, THICK:rep(done) .. PLAIN .. c.line .. THIN:rep(long - done) .. PLAIN .. c.dim .. where)
  end
  return y
end

-- The first row to show of `all`, with `view` of them in view.
function Board:first_row(all, starts, reads, view)
  local state, pos = self.state, self.state.pos or 1
  local last = #all - view + 1
  local from = state.top
  if not from and self.chat then -- at the end, unless it's reading
    from = state.playing and reads and reads[1] - math.floor(view / 4) or last
  elseif not from then -- where it reads, or at the end once you've sent something
    local sent = state.asks or #(state.said or {}) > 0
    local mark = state.agents and state.agents.at or pos
    if sent and not state.agents and not state.playing then from = last
    elseif starts[mark] and mark > 1 then from = starts[mark] - math.floor(view / 4)
    else from = 1 end
  end
  return math.max(1, math.min(from, last))
end

-- One of its rows, the n-th, at `y`.
function Board:row(row, n, y, reads)
  local state, c, left, width = self.state, self.colors, self.left, self.width
  if not row then return end
  if row.text then
    if reads and n >= reads[1] and n <= reads[2] and (state.playing or (state.pos or 1) > 1) then
      self:put(left - 1, y, state.playing and c.blue or c.line, EDGE)
    end
    if row.now then self:put(left, y, c.blue, EDGE) end
    self:put(left + row.x, y, row.style, row.text)
    if (row.right or "") ~= "" then self:put(left + width - #row.right, y, row.tint, row.right) end
  end
  if row.id then
    self:spot(row.id, left, y, width, 1, row.to)
  elseif self.chat and state.playing then -- a tap on something else of the reading goes there
    for k, section in pairs(self.chat.sections) do
      if n >= section[1] and n <= section[2] then return self:spot("go", left, y, width, 1, k) end
    end
  end
end

function Board:middle(y)
  local state, top = self.state, 3
  local view = y - top
  local all, starts = {}, {}
  if state.agents then
    all, starts = choice(self.width, state)
  elseif self.chat then
    all = self.chat.rows
    if view > 12 then view = view - 1 end
  else
    all, starts = conversation(self.width, state, self.rows >= 30 and 3 or 2)
  end
  while not self.chat and #all > 0 and not all[#all].text do all[#all] = nil end

  local reads = self.chat and self.chat.sections[state.pos or 1] or nil -- its rows
  local from = self:first_row(all, starts, reads, view)
  for i = 0, view - 1 do self:row(all[from + i], from + i, top + i, reads) end
  if #all == 0 then
    local nothing = state.sections and "Nothing to read yet" or "Play reads the last reply here"
    self:put(self.left, top, self.colors.dim, state.empty or nothing)
  end
  self.height, self.view, self.from = #all, view, from
end

function M.lay(cols, rows, state)
  local talk = state.talk and state.talk.busy and state.talk or nil
  local b = setmetatable({
    lines = {}, spots = {}, state = state, colors = state.colors,
    rows = rows, left = 2, width = math.min(cols - 2, 100),
    tall = rows >= 20 and 3 or 1, -- a button
    talk = talk, ready = talk and (talk.state == "listening" or talk.state == "full"),
    no_box = state.compose and not talk and (state.composing or state.box:empty()),
    chat = not state.agents and state.chat or nil,
  }, Board)
  for y = 1, rows do b.lines[y] = "" end
  b:title()
  b:middle(b:news(b:buttons(b:typing())))
  return {
    lines = b.lines, spots = b.spots, cursor = b.cursor, box = b.field,
    height = b.height, view = b.view, from = b.from,
  }
end

return M
