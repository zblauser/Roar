-- The strip of buttons along the bottom of a tab: Play, Next, Talk and the name of the pane
-- they work. While you talk it shows how loud you are and the words so far, and the buttons
-- are Cancel, Type and Send.
--
-- This only lays it out and draws it. `state` has:
--   playing, pos, count   from the player
--   talk                  the status of a Talk that's going on, see roar.talk
--   name                  what the pane they work is called
--   note, link            a line to show instead of the progress
--   pressed               the button to show pressed
--   colors                from cells.colors()

local board = require("roar.pane.board")
local cells = require("roar.pane.cells")

local M = {}

-- Rex shows no pane lower than three rows, which is a good height for a button.
M.ROWS = 3

local PLAIN = "\27[0m"
local BARS = { [0] = " ", "▁", "▂", "▃", "▄", "▅", "▆", "▇" }
local USUAL = cells.colors()

-- What to say when a Talk didn't work out, by its code.
M.FAILED = {
  silence = "Didn't hear anything",
  words = "Didn't catch that",
  mic = "Can't record",
  pane = "Couldn't type it into the pane",
}

local function talk_buttons(state, c)
  local ready = state.talk.state == "listening" or state.talk.state == "full"
  return {
    { id = "cancel", text = "✕ Cancel", len = 8, style = c.text },
    { id = "type", text = "✎ Type", len = 6, style = ready and c.text or c.off, off = not ready },
    -- Where Talk was, so the same spot starts and sends.
    { id = "send", text = "✓ Send", len = 6, style = ready and c.blue or c.off, off = not ready },
  }
end

local function play_buttons(state, c, cols)
  local play = state.playing and { text = "⏸ Pause", len = 7 } or { text = "▶ Play", len = 6 }
  local list = {
    { id = "play", text = play.text, len = play.len, style = c.blue },
    { id = "next", text = "⏭ Next", len = 6, style = c.text },
    { id = "talk", text = "● Talk", len = 6, style = c.text },
  }
  -- The pane's name, as wide as it takes, with room for a few words beside it.
  local room = math.min(32, math.max(14, cols - 62)) - 4
  if state.name and cols >= 38 + room + 9 then
    local name, len = cells.fit(state.name, room)
    list[4] = { id = "panes", text = name .. " ▾", len = len + 2, style = c.text, w = math.max(11, len + 4) }
    list[5] = { id = "grow", text = "▲", len = 1, style = c.dim, w = 5 }
  end
  return list
end

-- The buttons and where each goes: { id, text, len, style, off, x, y, w, h }, counted from 1.
function M.layout(cols, rows, state)
  local c = state.colors or USUAL
  local talking = state.talk and state.talk.busy
  local list = talking and talk_buttons(state, c) or play_buttons(state, c, cols)
  local x = 2
  for _, b in ipairs(list) do
    b.x, b.y, b.w, b.h = x, 1, b.w or 11, math.min(rows, M.ROWS)
    x = x + b.w + 1
  end
  return list
end

M.hit = board.hit

-- The end of a text, as at most `n` lines of `width` columns.
function M.tail(text, width, n)
  local lines = text:find("%S") and cells.wrap(cells.characters(text), width) or {}
  local out = {}
  for i = math.max(1, #lines - n + 1), #lines do
    out[#out + 1] = lines[i].text
  end
  return out
end

local function clock(seconds)
  return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

-- What to say while a Talk is going on: one line, then a longer text.
local function talk_news(t, c, width)
  local text = t.text or ""
  if t.state == "starting" then return c.dim .. "Starting the microphone" end
  if t.state == "connecting" then return c.dim .. "Connecting to this device's mic" end
  if t.state == "writing" then return "✎ Writing it down", text end
  local time = c.red .. "●" .. PLAIN .. " " .. clock(t.seconds)
  if t.state == "full" then return time .. "  Stopped. Send it?", text end
  local meter = (t.meter or ""):sub(-math.max(0, math.min(24, width - 8)))
  local bars = meter:gsub("%d", function(d) return BARS[tonumber(d)] end)
  return time .. "  " .. c.blue .. bars, text ~= "" and text or "Listening"
end

-- What to say beside the buttons, the same way; nothing when there's nothing to say.
local function news(state, width)
  local c, t = state.colors or USUAL, state.talk
  if t and t.busy then return talk_news(t, c, width) end
  if t and t.state == "done" then return "✓" .. (t.sent and " Sent" or " Typed"), t.text end
  if t and t.state == "failed" then return M.FAILED[t.code] or "Talk didn't work", t.error end
  if state.link then return state.link end
  if state.note then return state.note end
  if state.count > 0 and state.pos <= state.count then return c.dim .. state.pos .. "/" .. state.count end
end

-- What to write to the terminal to show it.
function M.draw(buttons, cols, rows, state)
  local out = { "\27[H\27[2J" }
  local function at(x, y, text)
    out[#out + 1] = string.format("\27[%d;%dH%s%s", y, x, text, PLAIN)
  end
  for _, b in ipairs(buttons) do
    local style = b.style
    if b.id == state.pressed then
      style = (state.colors or USUAL).press .. style
      for y = b.y, b.y + b.h - 1 do at(b.x, y, style .. string.rep(" ", b.w)) end
    end
    at(b.x + math.floor((b.w - b.len) / 2), b.y + math.floor((b.h - 1) / 2), style .. "\27[1m" .. b.text)
  end

  local last = buttons[#buttons]
  local x, y = last.x + last.w + 2, 1
  local width = cols - x
  if width < 4 then return table.concat(out) end
  local line, text = news(state, width)
  if line and not text then y = math.min(rows, 2) end -- level with the buttons' own text
  if line then at(x, y, line) end
  if text and width >= 12 then
    for i, l in ipairs(M.tail(text, width, math.min(rows - 1, 8))) do at(x, y + i, l) end
  end
  return table.concat(out)
end

-- The share of the tab a strip should have, when `share` of it came to `rows` rows: the space
-- around the text takes about three more.
function M.share(share, rows)
  return math.max(0.02, math.min(0.3, share * (M.ROWS + 3) / (rows + 3)))
end

return M
