-- rex-voice/scribe.lua: puts a recording into words while it's being made.
--
-- It takes the phrases that phrases.lua finds and says what whisper should
-- listen to next. That's always everything since the last sentence that is
-- settled, not only the newest phrase: people pause in the middle of sentences,
-- and heard by itself, half a sentence comes back as a whole one, with a
-- capital and a full stop. A sentence is settled once whisper has heard what
-- comes after it and still ends it there, or when a long pause follows it.
--
--   local s = scribe.new()
--   s:phrase(a, b)          a phrase of the recording ended (samples)
--   local job = s:job()     what to listen to now, or nil while there's little new:
--                           { ranges = { { a, b }, ... }, samples = n, after = text }
--   local job = s:job(true) the same, however little it is
--   s:heard(job, text)      what whisper made of it
--   s:text()                the words so far
--   s:done()                every phrase is in them

local M = {}

-- In samples, at 16000 a second:
M.MOST = 26 * 16000   -- the most one job may hold: whisper loses words past 30 seconds
M.LITTLE = 3 * 16000  -- less new speech than this can wait
M.ENOUGH = 10 * 16000 -- with this much heard, a full stop
M.PAUSE = 0.4 * 16000 -- and a pause like this, besides the silence kept around phrases, settle it

local Scribe = {}
Scribe.__index = Scribe

function M.new()
  return setmetatable({
    settled = "",   -- text that won't change any more
    phrases = {},   -- the phrases after it: { a, b }
    open = nil,     -- the last job's { phrases = how many, text = }
  }, Scribe)
end

function Scribe:phrase(a, b) self.phrases[#self.phrases + 1] = { a, b } end

-- Text in two parts, joined. A full stop before a word that goes on in lower
-- case wasn't one.
function M.join(a, b)
  if a == "" or b == "" then return a .. b end
  if b:find("^%l") then a = a:gsub("%.+$", "") end
  return a .. " " .. b
end

-- Whisper sometimes gets stuck and says the same words over and over. Nobody
-- does so four times in a row, so keep them once.
function M.unstick(text)
  local words = {}
  for w in text:gmatch("%S+") do words[#words + 1] = w end
  local function plain(i) return words[i] and words[i]:lower():gsub("[%p]+$", "") or nil end
  local out, i = {}, 1
  while i <= #words do
    local skip
    for len = 1, math.min(12, math.floor((#words - i + 1) / 4)) do
      local times, same = 1, true
      while same do
        for k = 0, len - 1 do
          if plain(i + k) ~= plain(i + times * len + k) then same = false; break end
        end
        if same then times = times + 1 end
      end
      if times >= 4 then
        for k = (times - 1) * len, times * len - 1 do out[#out + 1] = words[i + k] end
        skip = times * len
        break
      end
    end
    if skip then
      i = i + skip
    else
      out[#out + 1] = words[i]
      i = i + 1
    end
  end
  return table.concat(out, " ")
end

local function words_of(text)
  local list = {}
  for from, word, to in text:gmatch("()(%S+)()") do
    local plain = word:lower():gsub("[^%w\128-\255]", "")
    if plain ~= "" then list[#list + 1] = { plain = plain, word = word, last = to - 1, from = from } end
  end
  return list
end

-- `before` is what whisper heard up to some pause, `after` what it heard from
-- the same start to a later one. Where does the sentence that `before` ends in
-- stop in `after`? Returns that part of `after` and what follows it, or nil when
-- it goes on, or can't be found again.
function M.settle(before, after)
  local b, a = words_of(before), words_of(after)
  if #b == 0 then return nil end
  local function same(at)
    for k = 0, math.min(2, #b - 1) do
      if not a[at - k] or a[at - k].plain ~= b[#b - k].plain then return false end
    end
    return true
  end
  for off = 0, 4 do
    for _, at in ipairs({ #b + off, #b - off }) do
      if at >= 1 and at < #a and same(at) then
        local ends = a[at].word:find("[%.%?!][\"')]*$")
        if ends and not a[at + 1].word:find("^%l") then
          return after:sub(1, a[at].last), after:sub(a[at + 1].from)
        end
        return nil
      end
    end
  end
  return nil
end

-- How many of the phrases not settled yet fit into one job.
local function fitting(phrases)
  local n, samples = 0, 0
  for i, p in ipairs(phrases) do
    samples = samples + p[2] - p[1]
    if i > 1 and samples > M.MOST then break end
    n = i
  end
  return n
end

-- Let go of the first `n` phrases, with their text.
function Scribe:keep(text, n)
  self.settled = M.join(self.settled, text)
  local left = {}
  for i = n + 1, #self.phrases do left[#left + 1] = self.phrases[i] end
  self.phrases = left
end

local function length(phrases, from, to)
  local n = 0
  for i = from, to do n = n + phrases[i][2] - phrases[i][1] end
  return n
end

function Scribe:job(hurry)
  local all, open = self.phrases, self.open
  if open and #all > open.phrases then
    local pause = all[open.phrases + 1][1] - all[open.phrases][2]
    if fitting(all) == open.phrases -- no room to hear what comes next as well
        or (pause >= M.PAUSE and length(all, 1, open.phrases) >= M.ENOUGH and open.text:find("[%.%?!]$")) then
      self:keep(open.text, open.phrases)
      self.open, open, all = nil, nil, self.phrases
    end
  end
  local n, heard = fitting(all), open and open.phrases or 0
  if n == heard or (not hurry and length(all, heard + 1, n) < M.LITTLE) then return nil end
  local job = { ranges = {}, samples = length(all, 1, n), count = n, after = self.settled }
  for i = 1, n do job.ranges[i] = all[i] end
  return job
end

function Scribe:heard(job, text)
  text = M.unstick(text)
  local was, count = self.open, job.count
  local done, rest
  if was and was.phrases < count then done, rest = M.settle(was.text, text) end
  if done then
    self:keep(done, was.phrases)
    text, count = rest, count - was.phrases
  end
  self.open = { phrases = count, text = text }
end

function Scribe:text() return M.join(self.settled, self.open and self.open.text or "") end

function Scribe:done()
  return #self.phrases == 0 or (self.open ~= nil and self.open.phrases == #self.phrases)
end

return M
