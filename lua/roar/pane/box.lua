-- The box you type in. It works like a text field on a web page: click to put the cursor
-- somewhere, drag or hold Shift to select, and what you type takes the place of what's selected.

local cells = require("roar.pane.cells")

local M = {}

local Box = {}
Box.__index = Box

-- `at`: characters before the cursor. `mark`: the same for the other end of what's selected,
-- or nil. `pictures`: the files that go along, see attached.lua.
function M.new() return setmetatable({ chars = {}, at = 0, undone = {}, before = {}, pictures = {} }, Box) end

function Box:text() return cells.join(self.chars, 1, #self.chars) end
function Box:empty() return #self.pictures == 0 and not self:text():find("%S") end
function Box:set(text)
  self.chars = cells.characters(text)
  self.at, self.mark = #self.chars, nil
  self.undone, self.before, self.doing = {}, {}, nil
end

function Box:clear()
  self:set("")
  self.pictures = {}
end

-- What's selected: the characters before it, and up to its end; nil when nothing is.
function Box:selection()
  if not self.mark or self.mark == self.at then return nil end
  return math.min(self.mark, self.at), math.max(self.mark, self.at)
end

function Box:selected()
  local from, to = self:selection()
  return from and cells.join(self.chars, from + 1, to) or nil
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
  local new, from, to = cells.characters(text), self:selection()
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
  local function space(i)
    local c = self.chars[i]
    return not c or c[1] == " " or c[1] == "\n"
  end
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
local MOVES = {
  left = true, right = true, up = true, down = true, home = true, ["end"] = true,
  ["word left"] = true, ["word right"] = true,
}
local CUTS = { backspace = true, delete = true, ["cut word"] = true, ["cut line"] = true }
function Box:key(key, extend, lines)
  if key == "undo" then swap(self, self.before, self.undone)
  elseif key == "redo" then swap(self, self.undone, self.before)
  elseif key == "newline" then self:insert("\n")
  elseif key == "all" then self:put(0, "all")
  elseif MOVES[key] or CUTS[key] then self:go(key, extend, lines)
  else return false end
  return true
end

function Box:go(key, extend, lines)
  local from, to = self:selection()
  local at = self.at
  if key == "backspace" and at == 0 and not from then return table.remove(self.pictures) end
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
    if not from and at ~= self.at then from, to = math.min(at, self.at), math.max(at, self.at) end
    if from then
      self:remember("cutting")
      self:cut(from, to)
    end
    return
  end
  if extend then return self:put(at, "extend") end
  if from and key == "left" then at = from end
  if from and key == "right" then at = to end
  self:put(at)
end

return M
