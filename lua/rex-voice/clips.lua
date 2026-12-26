-- rex-voice/clips.lua: speech made before it's needed, on a Mac.
--
-- `say` takes one to two seconds until it has a section, most of it to load the voice. So one
-- process, speak.js, makes them all here and keeps the voice loaded for a while. It makes the
-- one that Play begins with as soon as a reply is in view, and those that follow while you
-- listen. So a reading starts, and goes on, without a wait.
--
-- The voice pane and the player ask for texts with want(), and file() is the sound file of one
-- once there is one. This is also the script that want() starts to have them made. It runs as
--   rex do clips.lua make=true
-- and stops when there was nothing to do for two minutes.
--
-- In <state>/clips/:
--   settings.json     { voice, rate, mac = whether macOS speaks at all }, what a reading would
--                     use now
--   want-play.json, want-view.json
--                     { voice, rate, texts }: what's needed next. The player's come first
--   script            which of these scripts is the one, and
--   alive             when it last said so
--   same.json         for each voice and rate: does it sound the same as with `say`? With
--                     some of the system's voices it doesn't, and then `say` does it. And
--                     `system`, for telling when another one is chosen in its settings
--   <name>.aiff       the files, named after what's in them. They're gone an hour later

local here = (...) and tostring((...)):match("^(.*)%.[^.]+$")
local as_script = rex.args and rex.args.make and not here
if as_script then
  local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
  package.path = root .. "/?.lua;" .. package.path
end
local util = require(here and here .. ".util" or "util")

local M = {}

M.IDLE = 120  -- seconds without work until the script stops
M.KEEP = 3600 -- and until a file goes
M.TEST = "This is how it sounds, at this speed." -- to compare the two ways to make one

local function dir() return util.state_dir("clips") end

-- What a file is called: two checksums of its text, voice and rate.
function M.name(text, voice, rate)
  local s = (voice or "") .. "\n" .. (rate or "") .. "\n" .. text
  local a, b = 5381, 52711
  for i = 1, #s do
    local c = s:byte(i)
    a, b = (a * 33 + c) % 4294967291, (b * 65599 + c) % 4294967279
  end
  return string.format("%08x%08x", a, b)
end

local function key(s) return (s.voice or "") .. "|" .. (s.rate or "") end

-- Does speak.js do it for these settings? nil when that hasn't been found out yet, which the
-- script does when something is wanted.
function M.works(s)
  if not util.mac or s.mac == false then return false end
  local test = (util.read_json(dir() .. "/same.json") or {})[key(s)]
  return test and test.same
end

-- What a reading would use, for the voice pane, which doesn't know.
function M.tell(s, mac)
  if not util.mac then return end
  local now = { voice = s.voice ~= "" and s.voice or nil, rate = s.rate, mac = mac }
  local path = dir() .. "/settings.json"
  local was = util.read_json(path) or {}
  if was.voice ~= now.voice or was.rate ~= now.rate or was.mac ~= now.mac then util.swap_json(path, now) end
end
function M.settings() return util.read_json(dir() .. "/settings.json") end

-- The file of a text, or nil. The second value is true when it can't be made.
function M.file(text, s)
  local path = dir() .. "/" .. M.name(text, s.voice, s.rate) .. ".aiff"
  if util.exists(path) then return path end
  return nil, util.exists(path .. ".no")
end

-- Have these made, in this order. `who` is "play" or "view", and it's only about its last ones.
local started, last = 0, {}
function M.want(who, s, texts)
  local all = key(s) .. "\0" .. table.concat(texts, "\0")
  if last[who] ~= all then
    last[who] = all
    util.swap_json(dir() .. "/want-" .. who .. ".json", { voice = s.voice, rate = s.rate, texts = texts })
  end
  local works = M.works(s)
  if works == false or util.alive(dir() .. "/alive", 3) or os.time() - started < 5 then return end
  local missing = works == nil
  for _, text in ipairs(texts) do
    local file, no = M.file(text, s)
    missing = missing or not (file or no)
  end
  if missing then
    started = os.time()
    util.spawn("clips.lua", "make=true")
  end
end

-- Delete the files that are older than `seconds`, but for those named in `keep`.
function M.clean(seconds, keep)
  local r = rex.exec({ "find", dir(), "-type", "f", "-name", "*.aiff*", "-mmin", "+" .. math.floor(seconds / 60) }, { stderr = false })
  for path in ((r or {}).stdout or ""):gmatch("[^\n]+") do
    if not (keep or {})[path:match("([^/]+)%.aiff[^/]*$") or ""] then os.remove(path) end
  end
end

-- The script -----------------------------------------------------------------------

local function run()
  local d = dir()
  local me = os.time() .. "-" .. math.random(1e9)
  util.write(d .. "/script", me)
  util.beat(d .. "/alive")
  local maker = rex.exec.start({ "osascript", "-l", "JavaScript", util.root() .. "/speak.js" },
    { stdin = true, detach = true, stdout = false, stderr = false })
  if not maker then return rex.stop(1) end
  local under_way, count = {}, 0 -- [name] = since when
  local busy = os.time()

  local function done(name) return util.exists(d .. "/" .. name .. ".aiff") or util.exists(d .. "/" .. name .. ".aiff.no") end
  local function ask(text, s, name)
    under_way[name], count, busy = os.time(), count + 1, os.time()
    maker:write(rex.json.encode({ text = text, out = d .. "/" .. name .. ".aiff", voice = s.voice, rate = s.rate }) .. "\n")
  end

  -- The same sentence made both ways. If the files are as long as each other, so is the speech.
  -- With another voice in the system's settings, what was made and found out with that is over.
  local tests, tested = {}, util.read_json(d .. "/same.json") or {}
  local chosen = rex.exec({ "sh", "-c", "defaults read com.apple.speech.voice.prefs; defaults read com.apple.Accessibility SpokenContentDefaultVoiceSelectionsByLanguage" },
    { stderr = false, timeout = 5 })
  chosen = M.name((chosen or {}).stdout or "")
  if tested.system ~= chosen then
    if tested.system then rex.exec({ "find", d, "-type", "f", "-name", "*.aiff*", "-delete" }, { stdout = false, stderr = false }) end
    tested = { system = chosen }
    util.swap_json(d .. "/same.json", tested)
  end
  local function test(s)
    local k = key(s)
    if tests[k] or tested[k] and os.time() - (tested[k].at or 0) < 7 * 86400 then return end
    local name = "test-" .. M.name(M.TEST, s.voice, s.rate)
    local other = d .. "/" .. name .. "-say.aiff"
    os.remove(d .. "/" .. name .. ".aiff")
    os.remove(d .. "/" .. name .. ".aiff.no")
    local argv = { "say", "-o", other }
    if s.voice then argv[#argv + 1] = "-v"; argv[#argv + 1] = s.voice end
    if s.rate then argv[#argv + 1] = "-r"; argv[#argv + 1] = tostring(s.rate) end
    argv[#argv + 1] = M.TEST
    tests[k] = { name = name, other = other, say = rex.exec.start(argv, { detach = true, stdout = false, stderr = false }) }
    ask(M.TEST, s, name)
  end
  local function look_at_tests()
    for k, t in pairs(tests) do
      if not t.over and done(t.name) and not (t.say and t.say:running()) then
        t.over = true
        local a, b = util.size(d .. "/" .. t.name .. ".aiff"), util.size(t.other)
        tested[k] = { same = a > 4096 and a == b, at = os.time() }
        util.swap_json(d .. "/same.json", tested)
        local voice, rate = k:match("^(.*)|(.*)$")
        util.log("info", string.format("clips: the %s at %s words a minute %s", voice == "" and "system's voice" or "voice " .. voice, rate == "" and "its own" or rate,
          tested[k].same and "is made ahead by speak.js" or "sounds different in speak.js, so say makes it"))
        for _, end_ in ipairs({ ".aiff", ".aiff.no", "-say.aiff" }) do os.remove(d .. "/" .. t.name .. end_) end
      end
    end
  end

  local function stop(code)
    maker:close_stdin()
    rex.stop(code or 0)
  end

  local n = 0
  local function tick()
    n = n + 1
    if n % 10 == 1 then
      if util.read(d .. "/script") ~= me then return stop() end -- a newer one took over
      util.beat(d .. "/alive")
    end
    if not maker:running() then return stop(1) end
    for name, since in pairs(under_way) do
      if done(name) then
        under_way[name], count, busy = nil, count - 1, os.time()
      elseif os.time() - since > 30 then
        util.log("warn", "clips: that took too long")
        maker:kill()
        return stop(1)
      end
    end
    look_at_tests()
    for _, who in ipairs({ "play", "view" }) do
      local want = util.read_json(d .. "/want-" .. who .. ".json") or {}
      if want.texts then test(want) end
      for _, text in ipairs((tested[key(want)] or {}).same ~= false and want.texts or {}) do
        if count >= 2 then return end -- one under way and the next, so there's no gap, and no line to wait in
        local name = M.name(text, want.voice, want.rate)
        if not under_way[name] and not done(name) then ask(text, want, name) end
      end
    end
    if count == 0 and os.time() - busy >= M.IDLE then stop() end
  end
  tick()
  M.clean(M.KEEP)
  rex.every(0.1, tick)
end

if as_script then return run() end
return M
