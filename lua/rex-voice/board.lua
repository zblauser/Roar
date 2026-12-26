-- rex-voice/board.lua: the voice pane when it has room, such as on a phone.
--
-- With a few rows the pane is a strip of buttons (bar.lua). With more it has all of it:
-- the agent's name, the conversation, the player and a box to type in. This says what
-- goes where, and has no state of its own, so it can be tested.
--
--   local b = board.lay(cols, rows, state)
--   b.lines      what to write in each row
--   b.spots      what can be clicked: { id =, x =, y =, w =, h =, to = the section, or agent }
--   b.cursor     { x, y } in the box, or nil when that isn't where you type
--   b.box        where the text in the box is, for board.place() and Box:key()
--   b.height, b.view   rows of conversation there are, and in view
--
-- state has what the strip gets (see bar.layout), and:
--   sections, prompt   the reading of this pane's agent and what you had asked; nil
--                      while the queue holds some other pane's
--   said               what you sent since: { text =, after = the section it came after }
--   doing              what the agent is doing, see util.doing
--   auto               auto-read is on for it
--   box                what's being typed, from board.box()
--   focus              the box is where you type now
--   compose            the device has a text field of its own to write in: a button for
--                      that, and no box until something is in it
--   turn               which reply of the agent's it is: { earlier =, later = there's one }
--   top                the first row of the conversation to show; nil = where it reads
--   note               a few words to show for a while
--   card               a question that waits for an answer, { text =, yes =, no = }
--   empty              what to say instead of the conversation when there's none
--   url                the window's address, to be tapped
--   fresh              there's a newer reply than the one in view
--   small              it can be made a strip again
--   agents             the list of agents to switch to, while it's open: init.lua's
--                      pane_items(), with at = the one marked
--   colors             from board.colors()

local M = {}

local PLAY, PAUSE, NEXT, PREV = "\226\150\182", "\226\143\184", "\226\143\173", "\226\143\174" -- ▶ ⏸ ⏭ ⏮
local DOT, CROSS, CHECK, UP = "\226\151\143", "\226\156\149", "\226\156\147", "\226\134\145" -- ● ✕ ✓ ↑
local MORE, LESS, SMALL = "\226\150\190", "\226\150\180", "\226\150\188" -- ▾ ▴ ▼
local CUT, EDGE, ASK = "\226\128\166", "\226\150\142", "\226\128\186" -- … ▎ ›
local PEN = "\226\156\142" -- ✎
local THICK, THIN, SIDE = "\226\148\129", "\226\148\128", "\226\148\130" -- ━ ─ │
local ROUND = { "\226\149\173", "\226\149\174", "\226\149\176", "\226\149\175" } -- ╭ ╮ ╰ ╯
local BARS = { [0] = "\226\150\129", "\226\150\129", "\226\150\130", "\226\150\131", "\226\150\132", "\226\150\133",
  "\226\150\134", "\226\150\135" } -- ▁ to ▇
local PLAIN = "\27[0m"

-- Fewer rows than this make a strip.
M.ROOM = 12
function M.fits(cols, rows) return rows >= M.ROOM and cols >= 34 end

-- Colors ----------------------------------------------------------------------------

-- The pane's colors as escape sequences. They are your theme's own, by their numbers in
-- the terminal: 0 to 15, and after those the shades Rex makes of them, of which 232 to 255
-- go from the background to the text. So each device shows the pane in the theme it
-- has, light or dark. `t` is that theme, from page.theme(), to pick those that stand out in
-- it. false means "Use extended theme palette" is off; then the shades are the same few
-- grays whatever the theme is, and `light` says which of them do.
function M.colors(t, light)
  local at = t and t.at or { blue = 4, red = 1, yellow = 3 }
  local function ink(i) return "\27[38;5;" .. i .. "m" end
  local box, press, dim, line, off = 233, 236, 248, 237, 241
  if t == false and light then box, press, dim, line, off = 255, 253, 243, 251, 248 end
  if t == false and not light then box, press, dim, line, off = 236, 239, 246, 239, 242 end
  return { box = "\27[48;5;" .. box .. "m", press = "\27[48;5;" .. press .. "m", dim = ink(dim), line = ink(line), off = ink(off),
    text = "\27[39m", blue = ink(at.blue), red = ink(at.red), yellow = ink(at.yellow) }
end

-- Text --------------------------------------------------------------------------------

-- A text's characters, each with its columns: one, or two for the wide ones of East Asia
-- and emoji. A line break has none.
function M.characters(text)
  local out, len = {}, 0
  for c in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    local w = c == "\n" and 0 or (#c >= 3 and c:byte() >= 227) and 2 or 1
    out[#out + 1] = { c, w }
    len = len + w
  end
  return out, len
end

-- A text in lines of `width` columns, broken between words where there are any:
-- { text =, w = its columns, from =, to = its characters }.
function M.wrap(chars, width)
  local lines, from = {}, 1
  while from do
    local i, w, space, to, after = from, 0, nil, nil, nil
    while not to do
      local c = chars[i]
      if not c then
        to = i - 1
      elseif c[1] == "\n" then
        to, after = i - 1, i + 1
      elseif w + c[2] > width and i > from then
        if c[1] == " " then to, after = i - 1, i + 1
        elseif space then to, after = space - 1, space + 1
        else to, after = i - 1, i end
      else
        if c[1] == " " and i > from then space = i end
        w, i = w + c[2], i + 1
      end
    end
    local text, used = {}, 0
    for k = from, to do text[#text + 1], used = chars[k][1], used + chars[k][2] end
    lines[#lines + 1] = { text = table.concat(text), w = used, from = from, to = to }
    from = after
  end
  return lines
end

-- A text in at most `width` columns, and how many it takes.
function M.fit(text, width)
  local chars, len = M.characters(text)
  if len <= width then return text, len end
  local out, used = {}, 0
  for _, c in ipairs(chars) do
    if used + c[2] > width - 1 then break end
    out[#out + 1], used = c[1], used + c[2]
  end
  return table.concat(out) .. CUT, used + 1
end

local function wrapped(text, width) return M.wrap(M.characters((text:gsub("%s+$", ""))), width) end

-- The box you type in -------------------------------------------------------------------
--
-- It works like a text field on a web page: click to put the cursor somewhere, drag or hold
-- Shift to select, and what you type takes the place of what's selected.

local Box = {}
Box.__index = Box

-- `at`: characters before the cursor. `mark`: the same for the other end of what's selected,
-- or nil.
function M.box() return setmetatable({ chars = {}, at = 0, undone = {}, before = {} }, Box) end

local function join(chars, from, to)
  local out = {}
  for i = from, to do out[#out + 1] = chars[i][1] end
  return table.concat(out)
end

function Box:text() return join(self.chars, 1, #self.chars) end
function Box:empty() return not self:text():find("%S") end
function Box:set(text)
  self.chars = M.characters(text)
  self.at, self.mark = #self.chars, nil
  self.undone, self.before, self.doing = {}, {}, nil
end

-- What's selected: the characters before it, and up to its end; nil when nothing is.
function Box:selection()
  if not self.mark or self.mark == self.at then return nil end
  return math.min(self.mark, self.at), math.max(self.mark, self.at)
end
function Box:selected()
  local from, to = self:selection()
  return from and join(self.chars, from + 1, to) or nil
end

-- Remember how it was, for undo. Letters typed one after the other are one step.
function Box:remember(doing)
  if doing ~= "typing" or self.doing ~= doing then
    local chars = {}
    for i, c in ipairs(self.chars) do chars[i] = c end
    self.before[#self.before + 1] = { chars = chars, at = self.at }
    if #self.before > 100 then table.remove(self.before, 1) end
  end
  self.doing, self.undone = doing, {}
end
local function swap(self, from, to)
  local was = table.remove(from)
  if not was then return end
  to[#to + 1] = { chars = self.chars, at = self.at }
  self.chars, self.at, self.mark, self.doing = was.chars, was.at, nil, nil
end

function Box:cut(from, to)
  local left = {}
  for i, c in ipairs(self.chars) do
    if i <= from or i > to then left[#left + 1] = c end
  end
  self.chars, self.at, self.mark = left, from, nil
end

function Box:insert(text)
  text = text:gsub("\r\n?", "\n"):gsub("\t", "  "):gsub("[%z\1-\9\11-\31\127]", "")
  local new, from, to = M.characters(text), self:selection()
  self:remember(#new == 1 and not from and "typing" or "pasting")
  if from then self:cut(from, to) end
  self.mark = nil
  for _, c in ipairs(new) do
    self.at = self.at + 1
    table.insert(self.chars, self.at, c)
  end
end
-- Text after what's there, such as what was said.
function Box:join(text)
  local before = self:text():gsub("%s+$", "")
  self:set(before == "" and text or before .. " " .. text)
end

-- Where the word begins that `at` is in or after, or, with step 1, where it ends.
function Box:word(at, step)
  local function space(i) local c = self.chars[i]; return not c or c[1] == " " or c[1] == "\n" end
  local i = step < 0 and at or at + 1
  while i >= 1 and i <= #self.chars and space(i) do i = i + step end
  while i >= 1 and i <= #self.chars and not space(i) do i = i + step end
  return step < 0 and i or i - 1
end

-- A click put the cursor here. `how` is "extend" when it's to select up to here, "word" or
-- "all" to select that.
function Box:put(at, how)
  self.doing = nil
  at = math.max(0, math.min(#self.chars, at))
  if how == "extend" then
    self.mark, self.at = self.mark or self.at, at
  elseif how == "word" then -- the one that begins here, or goes on
    local c = self.chars[at + 1]
    self.mark = self:word(c and c[1]:find("%S") and at + 1 or at, -1)
    self.at = self:word(self.mark, 1)
  elseif how == "all" then
    self.mark, self.at = 0, #self.chars
  else
    self.mark, self.at = nil, at
  end
end

-- A key that edits or moves; returns whether it did. `extend` selects on the way, as with
-- Shift. `lines` are those on the screen, as wrap() makes them, for up and down.
local MOVES = { left = true, right = true, home = true, ["end"] = true, up = true, down = true, ["word left"] = true,
  ["word right"] = true }
local CUTS = { backspace = true, delete = true, ["cut word"] = true, ["cut line"] = true }
function Box:key(key, extend, lines)
  local from, to = self:selection()
  if key == "undo" then swap(self, self.before, self.undone); return true end
  if key == "redo" then swap(self, self.undone, self.before); return true end
  if key == "newline" then self:insert("\n"); return true end
  if key == "all" then self:put(0, "all"); return true end
  if not (MOVES[key] or CUTS[key]) then return false end

  local at = self.at
  local line -- the one the cursor is in
  for i, l in ipairs(lines or {}) do
    if at >= l.from - 1 then line = i end
  end
  local l = line and lines[line]
  if key == "left" or key == "backspace" then at = at - 1
  elseif key == "right" or key == "delete" then at = at + 1
  elseif key == "word left" or key == "cut word" then at = self:word(at, -1)
  elseif key == "word right" then at = self:word(at, 1)
  elseif key == "home" or key == "cut line" then at = l and l.from - 1 or 0
  elseif key == "end" then at = l and l.to or #self.chars
  else -- to the same place in the next line
    local next = lines and lines[(line or 1) + (key == "up" and -1 or 1)]
    if not next then at = key == "up" and 0 or #self.chars
    else at = math.min(next.to, next.from - 1 + at - (l.from - 1)) end
  end
  at = math.max(0, math.min(#self.chars, at))

  if CUTS[key] then
    if from then self:remember("cutting"); self:cut(from, to)
    elseif at ~= self.at then self:remember("cutting"); self:cut(math.min(at, self.at), math.max(at, self.at)) end
    return true
  end
  if extend then return self:put(at, "extend") or true end
  if from and key == "left" then at = from elseif from and key == "right" then at = to end
  self:put(at)
  return true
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

-- Where everything goes --------------------------------------------------------------------

local function clock(s) return string.format("%d:%02d", math.floor(s / 60), math.floor(s % 60)) end

-- What's in the middle comes in rows: { text =, x =, style =, id = and to = for a click,
-- now = it's the one marked, right = more, at the other end }. The conversation, and where
-- each section starts:
local function conversation(width, state, most)
  local rows, starts = {}, {}
  local c = state.colors
  local function you(text)
    local lines = wrapped(text:gsub("%s*\n%s*", " "), width - 2)
    for i = 1, math.min(#lines, most) do
      local line = lines[i].text
      if i == most and #lines > most then
        line = M.fit(line, width - 3)
        if line:sub(-#CUT) == CUT then line = line:sub(1, -#CUT - 1) end
        line = line:gsub("[%s,;:]+$", "") .. CUT
      end
      rows[#rows + 1] = { text = (i == 1 and ASK .. " " or "  ") .. line, x = 0, style = c.dim }
    end
    rows[#rows + 1] = {}
  end
  if (state.turn or {}).earlier then
    rows[1], rows[2] = { text = LESS .. " Earlier", x = 0, id = "earlier", style = c.dim }, {}
  end
  if state.sections and (state.prompt or "") ~= "" then you(state.prompt) end
  local function sent(after)
    for _, s in ipairs(state.said or {}) do
      if s.after == after then you(s.text) end
    end
  end
  sent(0)
  for i, text in ipairs(state.sections or {}) do
    starts[i] = #rows + 1
    local now = i == state.pos
    for _, l in ipairs(wrapped(text, width - 2)) do
      rows[#rows + 1] = { text = l.text, x = 2, id = "go", to = i, now = now, style = state.playing and not now and c.dim or "" }
    end
    rows[#rows + 1] = {}
    sent(i)
  end
  if (state.turn or {}).later then
    rows[#rows + 1] = { text = MORE .. " Later", x = 0, id = "later", style = c.dim }
  end
  if state.asks then
    for _, l in ipairs(wrapped("It waits for your answer in Rex: " .. state.asks, width - 2)) do
      rows[#rows + 1] = { text = l.text, x = 2, style = c.yellow }
    end
  elseif (state.doing or {}).state == "working" or (state.loading and #rows == 0) then
    rows[#rows + 1] = { text = DOT .. " " .. DOT .. " " .. DOT, x = 2, style = c.dim }
  end
  return rows, starts
end

-- And the agents to switch to.
local function choice(width, state)
  local rows, starts = {}, {}
  local c = state.colors
  local tint = { ["needs you"] = c.yellow, new = c.blue }
  for i, a in ipairs(state.agents) do
    local now, more = i == state.agents.at, a.detail or ""
    starts[i] = #rows + 1
    rows[#rows + 1] = { text = (M.fit(a.title, width - #more - 4)), x = 2, id = "pick", to = i, now = now, style = "\27[1m",
      right = more, tint = tint[more] or c.dim }
    if (a.subtitle or "") ~= "" then
      rows[#rows + 1] = { text = (M.fit(a.subtitle, width - 2)), x = 2, id = "pick", to = i, now = now, style = c.dim }
    end
    rows[#rows + 1] = { id = "pick", to = i }
  end
  return rows, starts
end

function M.lay(cols, rows, state)
  local c, out, spots = state.colors, {}, {}
  local width, left = math.min(cols - 2, 100), 2
  for y = 1, rows do out[y] = "" end
  local function put(x, y, style, text) out[y] = out[y] .. string.format("\27[%dG%s%s%s", x, style, text, PLAIN) end
  local function spot(id, x, y, w, h, to) spots[#spots + 1] = { id = id, x = x, y = y, w = w, h = h, to = to } end
  local talk = state.talk and state.talk.busy and state.talk or nil
  local ready = talk and (talk.state == "listening" or talk.state == "full")
  local agents = state.agents

  -- The name, and how it's going.
  local name, len = M.fit(agents and "Agents" or state.name or "", width - 14)
  put(left, 1, "\27[1m", name)
  local sign = agents and LESS or MORE
  put(left + len + 1, 1, state.elsewhere and c.blue or c.dim, state.elsewhere and (sign .. " " .. DOT) or sign)
  spot("panes", 1, 1, len + 6, 2)
  local right = left + width
  if state.small then
    right = right - 3
    put(right + 1, 1, c.dim, SMALL)
    spot("small", right, 1, 4, 2)
  end
  local how = agents and "" or state.asks and "Needs you" or (state.doing or {}).state == "working" and "Working" or state.fresh and "New reply" or ""
  put(right - #how, 1, state.asks and c.yellow or how == "New reply" and c.blue or c.dim, how)
  if how == "New reply" then spot("fresh", right - #how - 1, 1, #how + 1, 2) end

  -- From the bottom up: the box, the buttons, a line of news. The box has a border, blue
  -- while it's where you type.
  local no_box = state.compose and not talk and (state.composing or state.box:empty())
  local tall = rows >= 20 and 3 or 1
  local words = state.box:text()
  if talk and (talk.text or "") ~= "" then words = words:gsub("%s+$", "") .. (words:find("%S") and " " or "") .. talk.text end
  local hint = talk and (ready and "Listening" or talk.state == "writing" and "Writing it down" or "Starting") or state.hint or "Type a message"
  local sends = not talk and not no_box and not state.box:empty()
  local focus = state.focus and not talk and not agents
  local inner = width - (sends and 8 or 4)
  local chars = M.characters(words)
  local lines = M.wrap(chars, inner)
  local at -- the line with the cursor
  if not talk then
    for i, l in ipairs(lines) do
      if state.box.at >= l.from - 1 then at = i end
    end
  end
  local shown = math.min(#lines, rows >= 26 and 6 or 3)
  local first = math.max(1, math.min(at or #lines, #lines - shown + 1))
  if talk then first = #lines - shown + 1 end
  local y = rows - shown - 1
  if no_box then shown, y = 0, rows + 1 end
  local edge = focus and c.blue or c.line
  if not no_box then
    put(left, y, edge, ROUND[1] .. THIN:rep(width - 2) .. ROUND[2])
    put(left, y + shown + 1, edge, ROUND[3] .. THIN:rep(width - 2) .. ROUND[4])
  end
  local cursor
  local from, to = state.box:selection()
  if talk then from = nil end
  for i = 1, shown do
    local l = lines[first + i - 1]
    put(left, y + i, edge, SIDE)
    put(left + width - 1, y + i, edge, SIDE)
    if words == "" then
      put(left + 2, y + i, c.dim, hint)
    elseif from and from < l.to and to >= l.from then
      local a, b = math.max(from + 1, l.from), math.min(to, l.to)
      put(left + 2, y + i, c.text, join(chars, l.from, a - 1) .. c.press .. join(chars, a, b) .. "\27[49m" .. join(chars, b + 1, l.to))
    else
      put(left + 2, y + i, c.text, l.text)
    end
    if focus and at == first + i - 1 then
      local x = 0
      for k = l.from, math.min(state.box.at, l.to) do x = x + chars[k][2] end
      cursor = { math.min(left + 2 + x, left + 1 + inner), y + i }
    end
  end
  if sends then
    put(left + width - 5, y + shown, c.blue .. "\27[7;1m", " " .. UP .. " ")
    spot("post", left + width - 7, y, 8, shown + 2)
  end
  if not no_box then spot("box", left, y, width, shown + 2) end
  local field = { x = left + 2, y = y + 1, lines = lines, first = first, chars = chars }

  local list
  if talk then
    list = { { id = "cancel", text = CROSS .. " Cancel", len = 8 },
      { id = "keep", text = CHECK .. " Keep", len = 6, off = not ready },
      { id = "send", text = UP .. " Send", len = 6, style = c.blue, off = not ready } }
  else
    list = { { id = "prev", text = PREV, len = 1, w = 7 },
      { id = "play", text = state.playing and (PAUSE .. " Pause") or (PLAY .. " Play"), len = state.playing and 7 or 6, style = c.blue },
      { id = "next", text = NEXT, len = 1, w = 7 },
      { id = "talk", text = DOT .. " Talk", len = 6 },
      { id = "auto", text = "Auto", len = 4, w = 8, style = state.auto and c.blue or c.dim } }
    if no_box then
      table.insert(list, 1, { id = "write", text = PEN, len = 1, w = 5 })
      list[2].w, list[4].w, list[6].w = 5, 5, 6
    end
  end
  local fixed, open = 0, 0
  for _, b in ipairs(list) do fixed, open = fixed + (b.w or 0), open + (b.w and 0 or 1) end
  local each = math.min(20, math.floor((width - fixed) / math.max(1, open)))
  local x = left
  y = y - tall
  if state.url then -- one big link instead
    local text = PLAY .. " Tap here to listen"
    for i = 0, tall - 1 do
      local on = i == math.floor((tall - 1) / 2) and "  " .. text .. string.rep(" ", width - 21) or string.rep(" ", width)
      put(left, y + i, c.blue .. "\27[7;1m\27]8;;" .. state.url .. "\27\\", on .. "\27]8;;\27\\")
    end
    list = {}
  end
  for _, b in ipairs(list) do
    local w = b.w or each
    local pressed = state.pressed == b.id and c.press or ""
    if pressed ~= "" then
      for i = 0, tall - 1 do put(x, y + i, pressed, string.rep(" ", w)) end
    end
    put(x + math.floor((w - b.len) / 2), y + math.floor((tall - 1) / 2), pressed .. (b.off and c.off or b.style or "") .. "\27[1m", b.text)
    spot(b.id, x, y, w, tall)
    spots[#spots].off = b.off
    x = x + w
  end

  -- How far it is, how loud you are, or what went wrong.
  y = y - 1
  local n, pos = #(state.sections or {}), state.pos or 1
  if state.note then
    put(left, y, c.yellow, (M.fit(state.note, width)))
  elseif state.card and not talk then
    local x = left + width
    for _, b in ipairs({ { "card_yes", state.card.yes, c.blue .. "\27[7;1m" }, { "card_no", state.card.no, c.press } }) do
      local w = #b[2] + 4
      x = x - w
      for i = 0, tall - 1 do
        put(x, y - i, b[3], i == math.floor(tall / 2) and "  " .. b[2] .. "  " or string.rep(" ", w))
      end
      spot(b[1], x, y - tall + 1, w, tall)
      x = x - 2
    end
    y = y - tall
    local lines = M.wrap(M.characters(state.card.text), width)
    for i = #lines, 1, -1 do
      put(left, y, c.text, lines[i].text)
      y = y - 1
    end
    y = y + 1
  elseif talk then
    local bars = {}
    for d in (talk.meter or ""):sub(-math.min(40, width - 9)):gmatch("%d") do bars[#bars + 1] = BARS[tonumber(d)] end
    put(left, y, c.red, DOT .. PLAIN .. " " .. (talk.state == "full" and "Stopped" or clock(talk.seconds or 0)) .. " " .. c.blue .. table.concat(bars))
  elseif n > 0 then
    local over = pos > n
    local where = over and "" or " " .. pos .. "/" .. n
    local long = width - #where
    local done = math.floor(long * (over and 1 or (pos - 1) / n))
    put(left, y, c.blue, THICK:rep(done) .. PLAIN .. c.line .. THIN:rep(long - done) .. PLAIN .. c.dim .. where)
  end

  -- What's left is for the conversation, or the agents.
  local top, view = 3, y - 3
  local all, starts
  if agents then all, starts = choice(width, state) else all, starts = conversation(width, state, rows >= 30 and 3 or 2) end
  while #all > 0 and not all[#all].text do all[#all] = nil end
  local from = state.top
  if not from then -- where it reads, or at the end once you've sent something
    from = 1
    local mark = agents and agents.at or pos
    if not agents and (state.asks or #(state.said or {}) > 0) and not state.playing then
      from = #all - view + 1
    elseif starts[mark] and mark > 1 then
      from = starts[mark] - math.floor(view / 4)
    end
  end
  from = math.max(1, math.min(from, #all - view + 1))
  for i = 0, view - 1 do
    local r = all[from + i]
    if r and r.text then
      if r.now then put(left, top + i, c.blue, EDGE) end
      put(left + r.x, top + i, r.style, r.text)
      if (r.right or "") ~= "" then put(left + width - #r.right, top + i, r.tint, r.right) end
    end
    if r and r.id then spot(r.id, left, top + i, width, 1, r.to) end
  end
  if #all == 0 then
    put(left, top, c.dim, state.empty or state.sections == nil and "Play reads the last reply here" or "Nothing to read yet")
  end
  return { lines = out, spots = spots, cursor = cursor, box = field, height = #all, view = view, from = from }
end

-- What's at a cell.
function M.hit(spots, x, y)
  for _, s in ipairs(spots) do
    if x >= s.x and x < s.x + s.w and y >= s.y and y < s.y + s.h then return s end
  end
end

return M
