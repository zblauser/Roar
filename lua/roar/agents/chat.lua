-- A whole conversation, the way a chat app shows it.
--
-- turns.lua picks out what there is to read aloud. This has all of it: what you said, what the
-- agent answered, its tool calls folded into one line, pictures and files. It follows the agent's
-- own log, and once the end of that has been read, only what's new in it is:
--
--   local feed = chat.open(path, "claude")
--   feed:update()       read what's new; true when anything changed
--   feed.items          oldest first, see below
--   feed:since(v)       those that changed after version v, which is feed.v by then
--   feed:more()         read further back; false when there's nothing before that
--
-- An item has kind =, n = its place (later ones have higher numbers, and it keeps its own),
-- v = the version it changed last, at = when, in UTC, and
--   you    text =, pictures =                      what you said
--   say    text = markdown, id =, note =, bad =    what the agent wrote; id and note as in init.lua
--   work   steps = { { name =, what =, path =, bad = } }, till =, pictures =    tool calls in a row
--   files  files = { path, ... }, text =           what it handed to you
--   link   text =, url =                           a page it has published
--   ask    text =, options = { { label, more } }, answered =    a question with a list to pick from
--   mark   text =                                  a line across: a summary, a command, an interruption
-- pictures are { { id =, at =, size = where its line is in the log, k = which one in that,
-- type =, w =, h = } }. This only knows where they are; picture.pl takes them out.

local agents = require("roar.agents")

local M = {}

local MB = 1024 * 1024
M.WANT = 24 -- items to begin with, and to go back by
M.BACK = { MB, 4 * MB, 16 * MB, 64 * MB } -- how much of the log to look through for that

-- Following it ------------------------------------------------------------------------------

local Feed = {}
Feed.__index = Feed

-- The conversation in a log. `kind` is the agent's name.
function M.open(path, kind)
  local agent = agents.named(kind)
  if not agent then return nil end
  return setmetatable({ path = path, new_reader = agent.reader, items = {}, spare = {}, v = 0 }, Feed)
end

-- Read a piece of the log, whole lines of it, and give `each` what's in it.
local function lines_of(data, from, each)
  for at, line in data:gmatch("()([^\n]+)") do each(line, from + at - 1) end
end

-- The items in bytes `from` to `to`, and where their first line begins.
local function piece(self, f, from, to)
  f:seek("set", from)
  local data = f:read(to - from) or ""
  if from > 0 then -- the first line is only a part of one
    local cut = data:find("\n", 1, true) or #data
    data, from = data:sub(cut + 1), from + cut
  end
  local items = {}
  local function add(item) items[#items + 1] = item; return item end
  lines_of(data, from, self.new_reader(add, function() end))
  return items, from
end

-- As far back from `to` as it takes for `want` items, or for any at all once that's `most` bytes.
local function further(self, f, to, want, most)
  local items, from = {}, to
  for _, bytes in ipairs(M.BACK) do
    items, from = piece(self, f, math.max(0, to - bytes), to)
    if #items >= want or from == 0 or most and bytes >= most and #items > 0 then break end
  end
  return items, from
end

local function last_bytes(f, at) -- to know the log by
  f:seek("set", math.max(0, at - 100))
  return at == 0 and "" or f:read(math.min(100, at)) or ""
end

-- Where the last whole line ends in a file of `size` bytes; nil when that's too long a line.
local function whole_lines(f, size)
  local start = math.max(0, size - 65536)
  f:seek("set", start)
  local cut = (f:read("*a") or ""):match(".*()\n")
  if cut then return start + cut end
  return start == 0 and 0 or nil
end

-- Begin with the end of the log, up to `size`: see how far back it takes for enough of it. update()
-- goes through that once more with the reader that stays, which is cheap, and so there's no second
-- way to put it together.
function Feed:begin(f, size)
  self.last, self.first = 0, 1
  self.reader = self.new_reader(function(item)
    self.last = self.last + 1
    item.n, item.v = self.last, self.v + 1
    self.items[#self.items + 1] = item
    return item
  end, function(item) item.v = self.v + 1 end)
  local _, from = further(self, f, size, M.WANT)
  self.from, self.read = from, from
end

-- What's new since the last time. The first time it's the end of the log.
function Feed:update()
  local f = io.open(self.path, "rb")
  if not f then return false end
  local changed = self:read_on(f)
  f:close()
  return changed
end

function Feed:read_on(f)
  local size = f:seek("end")
  if self.read and (size < self.read or last_bytes(f, self.read) ~= self.mark) then -- it's another one now
    self.read, self.items, self.spare, self.anew = nil, {}, {}, self.v + 1
  end
  if self.read == size then return false end
  local v, first = self.v + 1, not self.read
  if first then
    size = whole_lines(f, size)
    if not size then return false end
    self:begin(f, size)
  end
  if size > self.read then
    f:seek("set", self.read)
    local data = f:read(size - self.read) or ""
    local whole = data:match(".*()\n") -- a line that isn't all there yet waits for the next time
    if whole then
      lines_of(data:sub(1, whole), self.read, self.reader)
      self.read = self.read + whole
    end
  end
  self.mark = last_bytes(f, self.read)

  local changed = first
  for i = #self.items, 1, -1 do
    changed = changed or self.items[i].v == v
  end
  if changed then self.v = v end
  return changed
end

-- Is there more before what it has?
function Feed:earlier() return (self.from or 0) > 0 or #self.spare > 0 end

-- Go back by about `want` items, to something you said if that's near. A piece of the log can have
-- hundreds, and laying out all of them would take a while, so the others are spare until the next
-- time. For the same reason `most` is how many bytes to go through at once, if a few items will do.
function Feed:more(want, most)
  want = want or M.WANT
  if not self:earlier() then return false end
  if #self.spare == 0 then
    local f = io.open(self.path, "rb")
    if not f then return false end
    self.spare, self.from = further(self, f, self.from, want, most)
    f:close()
  end
  local spare, items = self.spare, {}
  local begin = math.max(1, #spare - want + 1)
  for k = begin, math.max(1, begin - want), -1 do
    if spare[k] and spare[k].kind == "you" then
      begin = k
      break
    end
  end
  if begin <= want / 2 then begin = 1 end -- too few to come back for
  for i = begin, #spare do items[#items + 1], spare[i] = spare[i], nil end
  self.v = self.v + 1
  for i, item in ipairs(items) do item.n, item.v = self.first - #items + i - 1, self.v end
  self.first = self.first - #items
  for _, item in ipairs(self.items) do items[#items + 1] = item end
  self.items = items
  return true
end

function Feed:since(v)
  if self.anew and v < self.anew then v = 0 end
  if v == 0 then return self.items, true end
  local out = {}
  for _, item in ipairs(self.items) do
    if item.v > v then out[#out + 1] = item end
  end
  return out, false
end

-- The picture with this id, if it's one of this conversation's.
function Feed:picture(id)
  for i = #self.items, 1, -1 do
    for _, p in ipairs(self.items[i].pictures or {}) do
      if p.id == id then return p end
    end
  end
end

-- Has the agent handed you this file?
function Feed:gave(path)
  for i = #self.items, 1, -1 do
    for _, one in ipairs(self.items[i].files or {}) do
      if one == path then return true end
    end
  end
  return false
end

-- For the panes -------------------------------------------------------------------------------

local feeds, held = {}, 0 -- by path, so going from one agent to another and back is no work

-- The conversation in a pane, or nil and why not. It has been read up to now.
function M.of(block, session, opts)
  local path, id, kind = agents.log_of(block, session, opts)
  if not path then return nil, id end
  local feed = feeds[path]
  if not feed then
    feed = M.open(path, kind)
    if not feed then return nil, "no chat for " .. tostring(kind) end
    if held >= 12 then feeds, held = {}, 0 end
    feeds[path], held = feed, held + 1
    feed.id = id
  end
  return feed, feed:update()
end

-- Times -------------------------------------------------------------------------------

-- A time of a log in seconds, all of them counted from the same day.
local function seconds(at)
  local y, m, d, h, min, s = tostring(at or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):([%d%.]+)")
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m <= 2 then y, m = y - 1, m + 12 end
  local leap = math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
  local days = 365 * y + leap + math.floor((153 * (m - 3) + 2) / 5) + d
  return days * 86400 + tonumber(h) * 3600 + tonumber(min) * 60 + tonumber(s)
end

-- How long something took, as "11s", "4m" or "1h 5m"; nil when that isn't known.
function M.took(from, to)
  local a, b = seconds(from), seconds(to)
  if not (a and b) or b < a then return nil end
  local s = math.floor(b - a + 0.5)
  if s < 60 then return math.max(1, s) .. "s" end
  if s < 3600 then return math.floor(s / 60) .. "m" end
  return math.floor(s / 3600) .. "h " .. math.floor(s % 3600 / 60) .. "m"
end

-- What a stretch of its work was: "worked 4m · 12 steps".
function M.worked(item)
  local took, steps = M.took(item.at, item.till), #(item.steps or {})
  return "worked" .. (took and " " .. took or "") .. " · " .. steps .. (steps == 1 and " step" or " steps")
end

return M
