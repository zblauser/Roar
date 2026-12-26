-- rex-voice/phrases.lua: finds the pauses in a recording while it's being made.
--
-- whisper hears half a minute at a time, and given more it loses words. So Talk
-- has it write a recording down phrase by phrase, cut where you pause for
-- breath or thought. That way you can talk for as long as you like, see the
-- words as you go, and wait only for the last phrase when you're done.
--
--   local p = phrases.new(16000)
--   p:feed(bytes)              more of the recording: 16-bit mono samples
--   local a, b = p:next()      the next finished phrase, as samples from the
--                              start: after a, through b. nil if there's none
--   local a, b = p:next(true)  the same once the recording has ended: the rest
--
-- What counts as a pause depends on the room and the microphone, so the level
-- that tells speech from background is worked out from the recording itself.

local M = {}

local FRAME = 0.04 -- seconds per level

-- When to cut, in seconds.
M.PAUSE = 0.48     -- a pause this long ends a phrase
M.SHORT = 2        -- of at least this length;
M.LONG_PAUSE = 0.8 -- this long, it ends any phrase
M.LONG = 8         -- past this length, a breath will do
M.BREATH = 0.24
M.LONGEST = 20     -- past this one, the quietest spot of the last few seconds
M.LOOK_BACK = 8
M.EDGE = 0.24      -- silence to keep around a phrase

-- Levels are the mean size of the samples, of 32768. Speech is louder than
-- FAINT even on a poor microphone, and nothing CLEAR is background. There has to
-- be a bit of speech for a phrase: a key click isn't one.
M.FAINT = 40
M.CLEAR = 1000
M.SPEECH = 0.16

local Phrases = {}
Phrases.__index = Phrases

function M.new(rate)
  local self = setmetatable({}, Phrases)
  self.size = math.floor((rate or 16000) * FRAME) -- samples per level
  self.rate = rate or 16000
  self.rest = ""     -- bytes that don't fill a level yet
  self.level = {}    -- of every FRAME so far
  self.start = 0     -- the levels before this one are done with
  self.line = M.FAINT
  return self
end

-- The level that tells speech from background: midway, by ear, between the
-- quiet and the loud parts of the last 20 seconds.
local function dividing_line(level)
  local recent = {}
  for i = math.max(1, #level - 500), #level do recent[#recent + 1] = level[i] end
  if #recent == 0 then return M.FAINT end
  table.sort(recent)
  local loud = recent[math.ceil(#recent * 0.95)]
  local quiet = math.max(recent[math.ceil(#recent * 0.1)], loud / 100)
  return math.min(M.CLEAR, math.max(M.FAINT, 2 * quiet, math.sqrt(quiet * loud)))
end

function Phrases:feed(bytes)
  local s, width = self.rest .. bytes, self.size * 2
  local at = 1
  while #s - at + 1 >= width do
    local sum, n = 0, 0
    for i = at, at + width - 2, 8 do -- every fourth sample is plenty
      local lo, hi = s:byte(i, i + 1)
      local v = lo + hi * 256
      if v >= 32768 then v = 65536 - v end
      sum, n = sum + v, n + 1
    end
    self.level[#self.level + 1] = sum / n
    at = at + width
  end
  self.rest = s:sub(at)
  self.line = dividing_line(self.level)
end

function Phrases:seconds() return #self.level * FRAME end

-- How long it has been quiet.
function Phrases:quiet()
  local n = 0
  while n < #self.level and self.level[#self.level - n] < self.line do n = n + 1 end
  return n * FRAME
end

-- How loud it was in each of the last `n` fifths of a second, from 0 (silence)
-- to 7, for a meter.
function Phrases:meter(n)
  local out, each = {}, 5
  local last = math.floor(#self.level / each)
  for k = last - n + 1, last do
    local loud = 1
    for i = (k - 1) * each + 1, k * each do loud = math.max(loud, self.level[i] or 1) end
    local db = 20 * math.log10(loud / 32768)
    out[#out + 1] = math.max(0, math.min(7, math.floor((db + 56) / 5)))
  end
  return out
end

-- The quietest quarter of a second between two levels, by its middle.
local function quietest(level, from, to)
  local best, best_sum = to, math.huge
  for i = from, to - 5 do
    local sum = 0
    for k = i + 1, i + 6 do sum = sum + (level[k] or 0) end
    if sum < best_sum then best, best_sum = i + 3, sum end
  end
  return best
end

function Phrases:next(ended)
  local level, line = self.level, self.line
  local function count(seconds) return math.floor(seconds / FRAME + 0.5) end
  local now, edge = #level, count(M.EDGE)

  -- Speech so far, where it starts, and how long it has been quiet since.
  local speech, first, last = 0, nil, self.start
  for i = self.start + 1, now do
    if level[i] >= line then
      speech, first, last = speech + 1, first or i, i
    end
  end
  if speech < count(M.SPEECH) then
    -- Nothing said yet: let go of the silence, but keep the start of a word.
    if not first then self.start = math.max(self.start, now - edge) end
    return nil
  end
  local from = math.max(self.start, first - 1 - edge)
  local quiet, length = now - last, now - from

  local cut
  if ended then
    cut = math.min(now, last + edge)
  elseif quiet >= count(M.LONG_PAUSE) or (quiet >= count(M.PAUSE) and length >= count(M.SHORT)) then
    cut = last + edge
  elseif length >= count(M.LONG) and quiet >= count(M.BREATH) then
    cut = last + math.floor(quiet / 2)
  elseif length >= count(M.LONGEST) then
    cut = quietest(level, now - count(M.LOOK_BACK), now)
  end
  if not cut then return nil end
  self.start = cut
  return from * self.size, cut * self.size
end

return M
