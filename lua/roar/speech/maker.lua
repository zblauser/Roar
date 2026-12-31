-- The maker: has speech made before it's needed, on a Mac. See clips.lua, which starts it as
-- `rex do main.lua script=maker`. It ends when there was nothing to do for two minutes.
--
-- The system's voices are made by speak.js, which keeps the voice loaded, and Kokoro's by
-- roar-say. Either is a program that takes one text after the other on its input, and writes the
-- file of each.

local util = require("roar.util")
local clips = require("roar.speech.clips")
local kokoro = require("roar.speech.kokoro")

local IDLE = 120         -- seconds without work until it ends
local KEEP = 3600        -- and until a file goes
local SLOW = 30          -- seconds a text may take, or twice that with one of Kokoro's voices
local WEEK = 7 * 86400
local TEST = "This is how it sounds, at this speed."

local Maker = {}
Maker.__index = Maker

function Maker.new()
  local dir = clips.dir()
  return setmetatable({
    dir = dir,
    name = os.time() .. "-" .. math.random(1e9),
    programs = {},     -- "say", and one for each of Kokoro's voices and rate
    under_way = {},    -- [file] = { since =, own = its program, when that's one of Kokoro's }
    count = 0,         -- how many of those
    stopped = {},      -- [file] = true: once. If it's wanted again after that, it's made to the end
    busy_at = os.time(),
    tests = {},        -- [settings] = the test that's going on: see test()
    tested = util.read_json(dir .. "/same.json") or {},
    ticks = 0,
  }, Maker)
end

function Maker:is_done(name)
  local file = self.dir .. "/" .. name .. ".aiff"
  return util.exists(file) or util.exists(file .. ".no")
end

-- The program for these settings, and its key when it's one of Kokoro's.
function Maker:program(s)
  local own = kokoro.usable(s.voice) and clips.key(s) or nil
  local key = own or "say"
  if not self.programs[key] then
    local argv = { "osascript", "-l", "JavaScript", util.root() .. "/speech/speak.js" }
    if own then
      argv = kokoro.command(s.voice, s.rate)
      argv[#argv + 1] = "--lines"
    end
    self.programs[key] = rex.exec.start(argv, { stdin = true, detach = true, stdout = false, stderr = false })
  end
  return self.programs[key], own
end

function Maker:make(text, s, name)
  local program, own = self:program(s)
  if not program then return end
  self.under_way[name], self.count, self.busy_at = { since = os.time(), own = own }, self.count + 1, os.time()
  local out = self.dir .. "/" .. name .. ".aiff"
  local line = own and out .. "\t" .. text:gsub("%c", " ")
    or rex.json.encode({ text = text, out = out, voice = s.voice, rate = s.rate })
  program:write(line .. "\n")
end

-- Does it sound the same? ---------------------------------------------------------

local function delete(dir, pattern)
  rex.exec({ "find", dir, "-type", "f", "-name", pattern, "-delete" }, { stdout = false, stderr = false })
end

-- With another voice in the system's settings, what was made and found out with that is over.
function Maker:check_system_voice()
  local script = "defaults read com.apple.speech.voice.prefs; "
    .. "defaults read com.apple.Accessibility SpokenContentDefaultVoiceSelectionsByLanguage"
  local r = rex.exec({ "sh", "-c", script }, { stderr = false, timeout = 5 })
  local system = clips.name((r or {}).stdout or "")
  if self.tested.system == system then return end
  if self.tested.system then delete(self.dir, "*.aiff*") end
  self.tested = { system = system }
  util.swap_json(self.dir .. "/same.json", self.tested)
end

-- With some of the system's voices speak.js sounds different from `say`. So the same sentence is
-- made both ways: if the files are as long as each other, so is the speech.
function Maker:test(s)
  if kokoro.usable(s.voice) then return end -- nothing to compare it with
  local key = clips.key(s)
  local known = self.tested[key]
  if self.tests[key] or known and os.time() - (known.at or 0) < WEEK then return end
  local name = "test-" .. clips.name(TEST, s.voice, s.rate)
  local base = self.dir .. "/" .. name
  os.remove(base .. ".aiff")
  os.remove(base .. ".aiff.no")
  local argv = { "say", "-o", base .. "-say.aiff" }
  if s.voice then argv[#argv + 1], argv[#argv + 2] = "-v", s.voice end
  if s.rate then argv[#argv + 1], argv[#argv + 2] = "-r", tostring(s.rate) end
  argv[#argv + 1] = TEST
  self.tests[key] = { name = name, say = rex.exec.start(argv, { detach = true, stdout = false, stderr = false }) }
  self:make(TEST, s, name)
end

function Maker:look_at_tests()
  for key, t in pairs(self.tests) do
    if not t.over and self:is_done(t.name) and not (t.say and t.say:running()) then
      t.over = true
      local base = self.dir .. "/" .. t.name
      local a, b = util.size(base .. ".aiff"), util.size(base .. "-say.aiff")
      local same = a > 4096 and a == b
      self.tested[key] = { same = same, at = os.time() }
      util.swap_json(self.dir .. "/same.json", self.tested)
      local voice, rate = key:match("^(.*)|(.*)$")
      util.log("info", string.format("clips: the %s at %s words a minute %s",
        voice == "" and "system's voice" or "voice " .. voice, rate == "" and "its own" or rate,
        same and "is made ahead by speak.js" or "sounds different in speak.js, so say makes it"))
      for _, ending in ipairs({ ".aiff", ".aiff.no", "-say.aiff" }) do os.remove(base .. ending) end
    end
  end
end

-- Time ----------------------------------------------------------------------------

function Maker:stop(code)
  for _, program in pairs(self.programs) do program:close_stdin() end
  rex.stop(code or 0)
end

-- What's wanted, the player's first, and [file] = true for all of it.
function Maker:wants()
  local wants, files = {}, {}
  for _, who in ipairs({ "play", "page", "view" }) do
    local want = util.read_json(self.dir .. "/want-" .. who .. ".json") or {}
    if want.texts then wants[#wants + 1] = want end
    for _, text in ipairs(want.texts or {}) do files[clips.name(text, want.voice, want.rate)] = true end
  end
  return wants, files
end

-- See how those under way are doing. Returns false when one hangs.
function Maker:follow(wanted)
  for name, one in pairs(self.under_way) do
    if self:is_done(name) then
      self.under_way[name], self.count, self.busy_at = nil, self.count - 1, os.time()
    elseif one.own and not wanted[name] and not self.stopped[name] then -- you've skipped it, and what's next waits
      self.stopped[name] = true
      self.programs[one.own]:kill()
      self.programs[one.own], self.under_way[name], self.count = nil, nil, self.count - 1
    elseif os.time() - one.since > (one.own and 2 * SLOW or SLOW) then
      util.log("warn", "clips: that took too long")
      for _, program in pairs(self.programs) do program:kill() end
      return false
    end
  end
  return true
end

function Maker:tick()
  self.ticks = self.ticks + 1
  if self.ticks % 10 == 1 then
    if util.read(self.dir .. "/script") ~= self.name then return self:stop() end -- a newer one took over
    util.beat(self.dir .. "/alive")
  end
  for _, program in pairs(self.programs) do
    if not program:running() then return self:stop(1) end
  end
  local wants, wanted = self:wants()
  if not self:follow(wanted) then return self:stop(1) end
  self:look_at_tests()
  for _, want in ipairs(wants) do
    -- One under way and the next, so there's no gap, and no line to wait in. With Kokoro's voices
    -- the gap is nothing beside the work, and one that isn't needed any more is stopped.
    local most = kokoro.usable(want.voice) and 1 or 2
    self:test(want)
    local differs = (self.tested[clips.key(want)] or {}).same == false
    for _, text in ipairs(differs and {} or want.texts) do
      if self.count >= most then return end
      local name = clips.name(text, want.voice, want.rate)
      if not self.under_way[name] and not self:is_done(name) then self:make(text, want, name) end
    end
  end
  if self.count == 0 and os.time() - self.busy_at >= IDLE then self:stop() end
end

local M = {}

function M.run()
  local maker = Maker.new()
  util.write(maker.dir .. "/script", maker.name)
  util.beat(maker.dir .. "/alive")
  maker:check_system_voice()
  maker:tick()
  clips.clean(KEEP)
  rex.every(0.1, function() maker:tick() end)
end

return M
