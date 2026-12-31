-- Pictures and files in a conversation.

local M = {}

-- Pictures ----------------------------------------------------------------------------

-- Four letters of base64 are three bytes.
local ALPHABET = {}
for i, c in ipairs({ ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"):byte(1, 64) }) do
  ALPHABET[c] = i - 1
end

-- The size of a PNG from its first bytes, in base64. Only a PNG has that at a fixed place.
local function png_size(data)
  if data:sub(1, 8) ~= "iVBORw0K" then return nil end
  local bytes = {}
  for i = 1, 32, 4 do
    local n = 0
    for k = i, i + 3 do
      local value = ALPHABET[data:byte(k) or 0]
      if not value then return nil end
      n = n * 64 + value
    end
    for _, unit in ipairs({ 65536, 256, 1 }) do bytes[#bytes + 1] = math.floor(n / unit) % 256 end
  end
  local function long(i) return ((bytes[i] * 256 + bytes[i + 1]) * 256 + bytes[i + 2]) * 256 + bytes[i + 3] end
  return long(17), long(21)
end

-- The pictures in a line of the log, which starts at byte `at` of it. They're most of a line of
-- half a megabyte, so it's searched rather than decoded. Some are in there twice.
function M.pictures_in(line, at)
  if not line:find('"type":"image"', 1, true) then return nil end
  local out, seen, k, from = {}, {}, 0, 1
  while true do
    local a, b = line:find('"source":%b{}', from)
    if not a then break end
    from = b + 1
    local source = line:sub(a, b)
    local data, kind = source:match('"data":"([^"]+)"'), source:match('"media_type":"image/(%w+)"')
    if data and kind then
      k = k + 1
      local mark = #data .. data:sub(-60)
      if not seen[mark] then
        seen[mark] = true
        local w, h = png_size(data)
        if not w then w, h = line:match('"displayWidth":(%d+),"displayHeight":(%d+)') end
        out[#out + 1] = {
          id = string.format("%d-%d", at, k), at = at, size = #line, k = k,
          type = kind, w = tonumber(w), h = tonumber(h),
        }
      end
    end
  end
  return #out > 0 and out or nil
end

-- Two bytes of `s` as a number, the low one first or last.
local function two(s, at, low)
  local a, b = s:byte(at, at + 1)
  return b and (low and b * 256 + a or a * 256 + b)
end

-- A JPEG is in parts, and one of them says its size.
local function jpeg_size(f)
  local at = 2
  for _ = 1, 200 do
    f:seek("set", at)
    local part = f:read(9)
    if not part or #part < 9 or part:byte(1) ~= 255 then return nil end
    local kind = part:byte(2)
    if kind >= 192 and kind <= 207 and kind ~= 196 and kind ~= 200 and kind ~= 204 then
      return two(part, 8), two(part, 6)
    end
    at = at + 2 + two(part, 3)
  end
end

-- How big a picture in a file is, as { w =, h = }; nil when it's none, or gone.
function M.measure(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local head = f:read(32) or ""
  local w, h
  if head:sub(1, 4) == "\137PNG" then w, h = two(head, 19), two(head, 23)
  elseif head:sub(1, 4) == "GIF8" then w, h = two(head, 7, true), two(head, 9, true)
  elseif head:sub(1, 2) == "\255\216" then w, h = jpeg_size(f) end
  f:close()
  return w and h and w > 0 and h > 0 and { w = w, h = h } or nil
end

-- A picture that was sent from the voice pane or the window is in the message by its path. Gives what
-- else there is, and those paths.
function M.sent(text)
  local paths = {}
  text = text:gsub("%s*(%S*/page/uploads/[%w%-]+%.%l+)", function(path)
    paths[#paths + 1] = path
    return ""
  end)
  return text:match("^%s*(.-)%s*$"), paths
end

-- What was in the box, and then what you said. A path at its end keeps its line.
function M.joined(before, said)
  before = (before or ""):gsub("%s+$", "")
  if before == "" then return said end
  return before .. (before:find("/page/uploads/[%w%-]+%.%l+$") and "\n" or " ") .. said
end

-- Files -------------------------------------------------------------------------------

local function is_file(path)
  local f = io.open(path, "rb")
  if not f then return false end
  local _, folder = f:read(1)
  f:close()
  return not folder
end

-- The path of a file as a message says it, from the folder the agent was in, and with a line's
-- number after it or not; nil when it can't be one.
local function path_of(said, dir)
  if #said > 300 or said:find("[%c*?|<>]") or said:find("^%a[%w+.-]*://") then return nil end
  local path = said:gsub("^file://", ""):gsub("#L%d.*$", ""):gsub(":%d+[%d:,-]*$", ""):gsub("%%20", " ")
  if not (path:find("/", 1, true) or path:find("%.%w+$")) or path:find("/$") then return nil end
  if path:sub(1, 2) == "~/" then return (os.getenv("HOME") or "") .. path:sub(2) end
  if path:sub(1, 1) == "/" then return path end
  return dir and dir .. "/" .. path:gsub("^%./", "") or nil
end

-- The files a message names that are there, as { said = how it's written, at = the path }: in `code`
-- or as a link.
function M.paths(item)
  local out, seen = item.paths or {}, {}
  if out.at and os.time() - out.at < 30 then return out end
  out.at = os.time()
  for _, one in ipairs(out) do seen[one.said] = true end -- they keep their numbers, and new ones come after
  local function look(said)
    if seen[said] or #out >= 24 then return end
    seen[said] = true
    local path = path_of(said, item.dir)
    if path and is_file(path) then out[#out + 1] = { said = said, at = path } end
  end
  for said in (item.text or ""):gmatch("`([^`\n]+)`") do look(said) end
  for said in (item.text or ""):gmatch("%]%(([^%s()]+)%)") do look(said) end
  item.paths = out
  return out
end

return M
