-- A menu in a terminal, such as an agent asking for permission, read from its screen.

local M = {}

local function trim(s) return s:match("^%s*(.-)%s*$") end

-- The rows of a screen, without the sides of a box around them.
local function rows(text)
  local out = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    out[#out + 1] = (line:gsub("^%s*│", ""):gsub("│%s*$", ""):gsub("%s+$", ""))
  end
  return out
end

-- "❯ 1. Yes" as its number, its text, and whether it's marked.
local function option(row)
  local mark, key, text = row:match("^%s*(❯)%s*(%d)[.)]%s+(%S.*)$")
  if not key then
    mark, key, text = row:match("^%s*(>?)%s*(%d)[.)]%s+(%S.*)$")
  end
  return key, text, (mark or "") ~= ""
end

-- The options from row `i` on, and whether one of them is marked.
local function options_from(screen, i)
  local options, marked, gap = {}, false, 0
  for k = i, #screen do
    local row = screen[k]
    local key, text, at = option(row)
    if key and tonumber(key) == #options + 1 then
      options[#options + 1], gap = { key = key, text = text }, 0
      marked = marked or at
    elseif key or gap >= 4 then
      break
    elseif gap == 0 and row:find("^%s%s%s+%S") and not row:find("──", 1, true) then -- goes on below it
      local one = options[#options]
      one.more = (one.more and one.more .. " " or "") .. trim(row)
    else
      gap = gap + 1
    end
  end
  return options, marked
end

-- What's above row `at`, up to the line a box begins with.
local function above(screen, at)
  local out, indent = {}, 99
  for k = at - 1, math.max(1, at - 30), -1 do
    if screen[k]:find("───", 1, true) or screen[k]:find("^%s*╭") then break end
    table.insert(out, 1, screen[k])
  end
  for _, row in ipairs(out) do
    if row:find("%S") then indent = math.min(indent, #row:match("^ *")) end
  end
  for k, row in ipairs(out) do out[k] = row:sub(indent + 1) end
  return (table.concat(out, "\n"):gsub("^%s*\n", ""):gsub("%s+$", ""))
end

-- The last list on the screen that counts from 1 and has something marked, or nil:
--   about     what it asks
--   options   the answers: { key = "1", text =, more = }
function M.parse(text)
  local screen = rows(text or "")
  local found
  for i, row in ipairs(screen) do
    if option(row) == "1" then
      local options, marked = options_from(screen, i)
      if #options > 1 and marked then found = { at = i, options = options } end
    end
  end
  return found and { about = above(screen, found.at), options = found.options } or nil
end

-- The same with an `id`, to tell it from another one: an answer is only good for the menu it was
-- given to.
function M.read(text)
  local menu = text and M.parse(text)
  if not menu then return nil end
  local all = { menu.about }
  for _, one in ipairs(menu.options) do all[#all + 1] = one.key .. " " .. one.text end
  menu.id = table.concat(all, "\n")
  return menu
end

return M
