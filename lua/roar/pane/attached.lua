-- Pictures that go along with what's in the box.
--
-- When you paste a picture into a terminal, or drop one there, what comes is the path of a file. An
-- agent makes a picture of that only when it has a line of its own, not with your words beside it. So
-- it's kept apart from those (box.pictures), and message() puts it all together.

local util = require("roar.util")
local media = require("roar.agents.media")
local window = require("roar.window")

local M = {}

local BYTES = 40 * 1024 * 1024 -- of one
local MOST = 20 -- at once
local LONGEST = 8000 -- characters
local ENDINGS = { png = "png", jpg = "jpg", jpeg = "jpg", gif = "gif" }

-- The picture a path is of, and its ending; nil when there's none.
local function picture(path)
  path = path:gsub("^file://", ""):gsub("^~/", util.home() .. "/")
  local ending = ENDINGS[(path:match("%.(%w+)$") or ""):lower()]
  if ending and path:sub(1, 1) == "/" and media.measure(path) then return { path = path, ending = ending } end
end

local function unescaped(path) return (path:gsub("\\(.)", "%1")) end

-- The pictures a text is the paths of, or nil when there's anything else in it. A path comes as it
-- is, in quotes, or with a backslash before each space, as those of more than one file do.
function M.found(text)
  local said = #text < LONGEST and text:match("^%s*(['\"~/f].-)%s*$")
  if not said then return nil end
  local one = picture(said) or picture(unescaped(said))
    or picture(said:match("^'(.*)'$") or said:match('^"(.*)"$') or "")
  if one then return { one } end
  local all = {}
  for path in said:gsub("\\(%s)", "\\\0"):gmatch("%S+") do
    local next_one = picture(unescaped((path:gsub("%z", " "))))
    if not next_one or #all == MOST then return nil end
    all[#all + 1] = next_one
  end
  return all
end

-- What was pasted, if it's pictures, as files that stay: the one Rex makes is gone after a while.
-- They are where those from the window are, so the conversation shows them the same way.
function M.take(text)
  local out = {}
  for i, one in ipairs(M.found(text) or {}) do
    if util.size(one.path) > BYTES then return nil end
    local file
    repeat
      local name = string.format("%s-%06x.%s", os.date("%Y%m%d-%H%M%S"), math.random(0, 0xffffff), one.ending)
      file = window.uploads() .. "/" .. name
    until not util.exists(file)
    if not util.write(file, util.read(one.path) or "") then return nil end
    out[i] = file
  end
  return #out > 0 and out or nil
end

-- All there is in a box, to be typed into the agent's pane. The pictures come first, so that what you
-- say goes on after your words.
function M.message(box)
  local lines, text = {}, box:text():match("^%s*(.-)%s*$")
  for i, path in ipairs(box.pictures) do lines[i] = path end
  if text ~= "" then lines[#lines + 1] = text end
  return table.concat(lines, "\n")
end

return M
