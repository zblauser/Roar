-- What a terminal sends when you type, click and paste, one event at a time.

local M = {}

local FINAL = { A = "up", B = "down", C = "right", D = "left", H = "home", F = "end" }
local TILDE = {
  ["1"] = "home", ["3"] = "delete", ["4"] = "end", ["7"] = "home", ["8"] = "end", ["13"] = "enter",
}
local CONTROL = {
  ["\r"] = "enter", ["\n"] = "newline", ["\127"] = "backspace", ["\8"] = "backspace",
  ["\1"] = "home", ["\5"] = "end", ["\2"] = "left", ["\6"] = "right", ["\4"] = "delete",
  ["\21"] = "cut line", ["\23"] = "cut word", ["\3"] = "copy", ["\24"] = "cut",
  ["\26"] = "undo", ["\25"] = "redo",
}
local META = { ["\r"] = "newline", ["\n"] = "newline", ["\127"] = "cut word", b = "word left", f = "word right" }

-- An escape sequence, `ESC [ body final`, as an event.
local function sequence(event, body, final)
  -- The mouse: button, column, row. Bit 4 is Shift, 32 is movement, 64 the wheel.
  local button, x, y = body:match("^<(%d+);(%d+);(%d+)$")
  if button then
    button, x, y = tonumber(button), tonumber(x), tonumber(y)
    if final ~= "M" then return end
    if button == 0 or button == 4 then return event("click", x, y, button == 4) end
    if button == 32 or button == 36 then return event("drag", x, y) end
    if button == 64 or button == 65 then return event("wheel", button == 64 and -1 or 1, x) end
    return
  end

  -- The size: "8" answers a question, and "48" comes by itself, with the pixels in the same one.
  if final == "t" then
    local rows, cols = body:match("^4?8;(%d+);(%d+)")
    local high, wide = body:match("^48;%d+;%d+;(%d+);(%d+)")
    if not high then high, wide = body:match("^4;(%d+);(%d+)") end
    if high then event("pixels", tonumber(wide), tonumber(high)) end
    if rows then return event("size", tonumber(cols), tonumber(rows), body:sub(1, 2) == "48") end
    return
  end

  if final == "n" then
    if body:find("^%?997;") then return event("light", body == "?997;2") end
    return
  end

  -- Keys, some with a modifier: 1 more than the sum of Shift 1, Option 2, Control 4, Command 8.
  local first, modifier = body:match("^(%d*);?(%d*)")
  if final == "u" then
    if first == "13" then event("key", (modifier ~= "" and modifier ~= "1") and "newline" or "enter") end
    return
  end
  local key = final == "~" and TILDE[first] or FINAL[final]
  if not key then return end
  local held = (tonumber(modifier) or 1) - 1
  if (key == "left" or key == "right") and held > 1 then key = "word " .. key end
  event("key", key, held % 2 == 1)
end

-- How many bytes of a character are missing at the end of `text`, and those that are there.
local function cut_character(text)
  local open = text:match("[\194-\244][\128-\191]*$")
  if not open then return 0 end
  local lead = open:byte()
  return (lead >= 240 and 4 or lead >= 224 and 3 or 2) - #open, open
end

-- Feed what the terminal sends to the first function this returns, in any pieces; `event` is
-- called with:
--   "click", x, y, shift    "drag", x, y    "wheel", rows, x
--   "size", cols, rows, by_itself
--   "pixels", w, h          the same in pixels, before the size when both are said
--   "text", text            typed or pasted
--   "key", name, shift      as box.new() knows them, and enter, escape, copy and cut
--   "light", is_light       the theme; it says so again when that changes
-- The second one is to be called now and then: an escape is only the key by that name when
-- nothing follows it.
function M.reader(event)
  local buf = ""

  -- Take one event off the front. Returns false when the rest of it is still on its way.
  local function take()
    local pasted, after = buf:match("^\27%[200~(.-)\27%[201~()")
    if pasted then
      buf = buf:sub(after)
      event("text", pasted)
      return true
    end
    if buf:find("^\27%[200~") then return false end

    local whole, body, final = buf:match("^(\27%[([%?<%d;]*)([%a~]))")
    if whole then
      buf = buf:sub(#whole + 1)
      sequence(event, body, final)
      return true
    end
    local arrow = buf:match("^\27O([ABCDHF])")
    if arrow then
      buf = buf:sub(4)
      event("key", FINAL[arrow])
      return true
    end
    if #buf < 32 and buf:find("^\27[%[O]?[%?<%d;]*$") then return false end

    local text = buf:match("^[ -~\128-\255]+")
    if text then
      local missing, open = cut_character(text)
      if missing > 0 and #text == #buf then
        if #text > #open then event("text", text:sub(1, -#open - 1)) end
        buf = open
        return false
      end
      buf = buf:sub(#text + 1)
      event("text", text)
      return true
    end

    local meta = buf:sub(1, 1) == "\27" and META[buf:sub(2, 2)]
    local key = meta or CONTROL[buf:sub(1, 1)]
    buf = buf:sub(meta and 3 or 2)
    if key then event("key", key) end
    return true
  end

  local function read(chunk)
    buf = buf .. chunk
    while buf ~= "" and take() do end
  end
  local function wait()
    if buf == "\27" then
      buf = ""
      event("key", "escape")
    end
  end
  return read, wait
end

local SIGNS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

function M.base64(text)
  return (text:gsub("..?.?", function(three)
    local a, b, c = three:byte(1, 3)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local out = ""
    for i = 0, 3 do
      local k = math.floor(n / 64 ^ (3 - i)) % 64 + 1
      out = out .. (i <= #three and SIGNS:sub(k, k) or "=")
    end
    return out
  end))
end

-- What puts a text on the clipboard of the device at the pane (OSC 52).
function M.clipboard(text) return "\27]52;c;" .. M.base64(text) .. "\27\\" end

-- A screen of its own, clicks and pastes, a thin cursor that's hidden for now. The terminal
-- says its size and whether the theme is a light one, now and whenever they change.
M.OPEN = "\27[?1049h\27[?1000h\27[?1006h\27[?2004h\27[?25l\27[6 q\27[?2048h\27[?2031h\27[?996n"
M.CLOSE = "\27[?1002l\27[?1049l"
M.ASK_SIZE = "\27[14t\27[18t"
-- Movement while the button is down, for selecting with the mouse.
M.DRAGS, M.NO_DRAGS = "\27[?1002h", "\27[?1002l\27[?1000h"
-- What's between these appears at once.
M.BEGIN, M.END = "\27[?2026h\27[?25l", "\27[?2026l"

return M
