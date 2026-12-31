-- The reading in the queue, and its sound for the page: each section as an audio file.
--
-- The whole reading is made ahead of time. A phone in a pocket is soon out of reach, since Rex on
-- it goes to sleep, and what the page has by then it plays to the end. With a voice that takes its
-- time a section is made in pieces, so that the first of them is there soon: "3.2" is the second
-- one of section 3.

local util = require("roar.util")
local queue = require("roar.speech.queue")
local clips = require("roar.speech.clips")
local kokoro = require("roar.speech.kokoro")
local window = require("roar.window")

local AT_ONCE = 2     -- being made side by side: most of the time goes into starting the voice
local AHEAD = 3       -- pieces the maker is asked for at a time
local PATIENCE = 20   -- seconds without one from there, after which each is made here after all
local TYPES = { m4a = "audio/mp4", wav = "audio/wav" }

local Sounds = {}
Sounds.__index = Sounds

function Sounds.new(server)
  return setmetatable({
    server = server,
    folder = util.mkdir(window.path("clips")),
    -- The queue, as it was last seen:
    reading = "", gen = 0, pos = 1, count = 0,
    play = false,       -- it's for the page to play
    place = {},         -- how far into a section to begin, when it was left in the middle of that
    counted_at = 0,
    spec = {},          -- how it's spoken: speak.json, and slow = it's a voice that takes its time
    spec_of = nil,
    cuts = {},          -- [section] = the texts of its pieces
    jobs = {},          -- being made: { proc =, i =, k =, part =, file =, reading =, slow = }
    todo = {},          -- to be made next: { section, piece }
    asked = {},         -- [piece] = true when it's made or about to be
    waiting = {},       -- [piece] = the requests for it
    came_at = 0,        -- when the last one came from the maker
    voice = nil, voiced_at = 0, -- the settings Play would read with
  }, Sounds)
end

function Sounds:how()
  local now = self.reading .. " " .. self.gen
  if now ~= self.spec_of then
    local spec = util.read_json(queue.dir() .. "/speak.json") or {}
    spec.slow = spec.page and spec.clips and kokoro.usable(spec.clips.voice) or false
    self.spec, self.spec_of = spec, now
  end
  return self.spec
end

function Sounds:kind() return self:how().ext or "wav" end

function Sounds:clip(i, k) return self.folder .. "/" .. self.reading .. "-" .. i .. "." .. k .. "." .. self:kind() end

function Sounds:pieces(i)
  if not self.cuts[i] then
    local text = util.read(queue.section_path(queue.dir(), i)) or ""
    local spec = self:how()
    self.cuts[i] = spec.slow and clips.pieces(text, spec.clips) or { text }
  end
  return self.cuts[i]
end

-- Answering -----------------------------------------------------------------------

-- Give a piece to those that wait for it. `failure` is what to say when there's none, as an
-- error of ours unless `gone`: then it isn't being read any more.
function Sounds:serve(i, k, failure, gone)
  local web, which = self.server.web, i .. "." .. k
  for _, id in ipairs(self.waiting[which] or {}) do
    if failure then
      web:refuse(id, gone and 404 or 500, failure)
    else
      web:file(id, TYPES[self:kind()] or "audio/wav", self:clip(i, k))
    end
  end
  self.waiting[which] = nil
end

function Sounds:request(id, reading, i, k)
  if reading ~= self.reading or i < 1 or i > self.count or k < 1 or k > #self:pieces(i) then
    return self.server.web:refuse(id, 404, "Something else is being read")
  end
  local which = i .. "." .. k
  self.waiting[which] = self.waiting[which] or {}
  table.insert(self.waiting[which], id)
  if util.exists(self:clip(i, k)) then return self:serve(i, k) end
  self:want(i, k, true)
  self:work()
end

-- Making --------------------------------------------------------------------------

-- Have this piece made, `first` or after what else is to be.
function Sounds:want(i, k, first)
  local which = i .. "." .. k
  if self.asked[which] and not first or util.exists(self:clip(i, k)) then return end
  for n = 1, AT_ONCE do
    local job = self.jobs[n]
    if job and job.i == i and job.k == k then return end
    -- You've gone on to another section. With a slow voice what's under way can wait.
    if job and first and job.slow and not self.waiting[job.i .. "." .. job.k] then
      job.proc:kill()
      os.remove(job.part)
      self.jobs[n] = nil
      table.insert(self.todo, 1, { job.i, job.k })
    end
  end
  for n, piece in ipairs(self.todo) do
    if piece[1] == i and piece[2] == k then
      table.remove(self.todo, n)
      break
    end
  end
  table.insert(self.todo, first and 1 or #self.todo + 1, { i, k })
  self.asked[which] = true
end

-- Start on a piece as job n, unless there's no need or no way.
local function make(self, n, i, k)
  local spec, ext, text = self:how(), self:kind(), self:pieces(i)[k]
  local part = self.folder .. "/making" .. n .. "." .. ext
  local file = queue.section_path(queue.dir(), i)
  if #self:pieces(i) > 1 then
    file = self.folder .. "/making" .. n .. ".txt"
    util.write(file, text or "")
  end
  local argv = {}
  for at, v in ipairs(spec.page and spec.argv or {}) do
    argv[at] = v == "{file}" and file or v == "{out}." .. ext and part or v
  end
  -- One the maker has made already only has to be made smaller.
  local ready = spec.clips and ext == "m4a" and clips.file(text or "", spec.clips)
  if ready then argv = { "afconvert", "-f", "m4af", "-d", "aac", "-b", "32000", ready, part } end

  if not (argv[1] and text) then return self:serve(i, k, "It's being read elsewhere", true) end
  if util.exists(self:clip(i, k)) then return self:serve(i, k) end
  -- Rex stops what a callback started when it returns, unless it's detached.
  local proc = rex.exec.start(argv, { detach = true, stdout = false })
  if not proc then return self:serve(i, k, "The speech engine didn't start") end
  self.jobs[n] = {
    proc = proc, i = i, k = k, part = part, file = self:clip(i, k), reading = self.reading,
    slow = spec.slow and not ready,
  }
end

-- What a job that's over has made.
local function finished(self, job)
  local r = job.proc:wait() or {}
  if job.reading ~= self.reading then
    os.remove(job.part)
  elseif r.ok and util.size(job.part) > 0 then
    os.rename(job.part, job.file)
    self:serve(job.i, job.k)
  elseif not util.exists(queue.section_path(queue.dir(), job.i)) then
    self:serve(job.i, job.k, "Something else is being read", true)
  else
    local why = (r.stderr or ""):match("([^\n]+)%s*$") or r.code
    util.log("warn", "page: couldn't make section " .. job.i .. ": " .. tostring(why))
    self:serve(job.i, job.k, "The speech engine failed")
  end
end

-- Has the maker dealt with this one?
local function is_made(self, piece)
  local file, no = clips.file(self:pieces(piece[1])[piece[2]] or "", self.spec.clips)
  return file or no
end

-- A slow voice takes seconds just to start, so its pieces come from the maker, which has it ready
-- (see speech/clips.lua), a few at a time; here they are only made smaller. Returns whether to
-- wait for it.
local function ask_maker(self)
  if not self:how().slow or clips.works(self.spec.clips) == false or #self.todo == 0 then
    self.came_at = os.time()
    return false
  end
  local texts = {}
  for _, piece in ipairs(self.todo) do
    if #texts < AHEAD and not is_made(self, piece) then texts[#texts + 1] = self:pieces(piece[1])[piece[2]] end
  end
  if #texts > 0 then clips.want("page", self.spec.clips, texts) end
  return os.time() - self.came_at < PATIENCE
end

local function next_piece(self, only_made)
  for n, piece in ipairs(self.todo) do
    if not only_made or is_made(self, piece) then
      self.came_at = os.time()
      return table.remove(self.todo, n)
    end
  end
end

-- Go on with what there is to do. With no page there's nobody to do it for, until one is back.
function Sounds:work()
  local rests = self.server.pages:nobody()
  if rests then
    self.came_at = os.time()
    if self:how().slow and #self.todo > 0 then clips.want("page", self.spec.clips, {}) end
  end
  local waits = not rests and ask_maker(self)
  for n = 1, AT_ONCE do
    local job = self.jobs[n]
    if job and not job.proc:running() then
      self.jobs[n] = nil
      finished(self, job)
    end
    while not rests and not self.jobs[n] and (n == 1 or waits or not self:how().slow) do
      local piece = next_piece(self, waits)
      if not piece then break end
      make(self, n, piece[1], piece[2])
    end
  end
end

-- What Play begins with is made while you look at it, so it starts at once.
function Sounds:make_ahead()
  if self.play or not util.mac or self.count == 0 or self.server.pages:nobody() then return end
  if self:how().slow and #self.todo > 0 then return end -- one request would take the place of the other
  if os.time() - self.voiced_at >= 5 then self.voice, self.voiced_at = clips.settings(), os.time() end
  if not (self.voice and self.voice.mac) then return end
  local i = self.pos <= self.count and self.pos or 1
  local texts = clips.pieces(util.read(queue.section_path(queue.dir(), i)) or "", self.voice)
  clips.want("page", self.voice, { texts[1], texts[2] })
end

function Sounds:delete()
  for n = 1, AT_ONCE do
    if self.jobs[n] then self.jobs[n].proc:kill() end
  end
  self.todo, self.asked, self.cuts = {}, {}, {}
  rex.exec({ "find", self.folder, "-type", "f", "-delete" }, { stdout = false, stderr = false })
end

-- The queue -----------------------------------------------------------------------

-- See what's in the queue. Returns nil while it's just being replaced, or true, and whether
-- it's another reading than before.
function Sounds:look()
  local now, busy = queue.reading()
  if busy then return nil end
  now = now or ""
  local dir, new = queue.dir(), now ~= self.reading
  if new then
    self:delete()
    for which in pairs(self.waiting) do
      local i, k = which:match("^(%d+)%.(%d+)$")
      self:serve(i, k, "Something else is being read", true)
    end
    self.reading, self.counted_at = now, 0
  end
  local gen = queue.gen(dir)
  if gen ~= self.gen then self.cuts = {} end
  if gen ~= self.gen or self.counted_at ~= os.time() then
    self.count, self.counted_at = queue.count(dir), os.time()
  end
  self.gen = gen
  self.pos = tonumber(util.read(dir .. "/pos") or "") or 1
  self.play = tonumber(util.read(dir .. "/page") or "") == gen and self.pos <= self.count
  if self.play and self.place.gen ~= gen then
    self.place = { gen = gen, pos = self.pos, at = queue.place(self.pos) }
  end
  if self.place.pos ~= self.pos then self.place.at = nil end
  return true, new
end

function Sounds:want_all()
  if not self.play then return end
  for i = self.pos, self.count do
    for k = 1, #self:pieces(i) do self:want(i, k) end
  end
end

return Sounds
