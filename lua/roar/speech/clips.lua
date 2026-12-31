-- Speech made before it's needed, on a Mac.
--
-- `say` takes one to two seconds until it has a section, most of it to load the voice. So one
-- process, speak.js, makes them all here and keeps the voice loaded for a while. It makes the
-- one that Play begins with as soon as a reply is in view, and those that follow while you
-- listen. So a reading starts, and goes on, without a wait.
--
-- Kokoro's voices (kokoro.lua) are made here as well, by roar-say, and in pieces.
--
-- The voice pane and the player ask for texts with want(), and file() is the sound file of one
-- once there is one. want() starts maker.lua to have them made.
--
-- In <state>/clips/:
--   settings.json     { voice, rate, mac = whether macOS speaks at all }, what a reading would
--                     use now
--   want-play.json, want-view.json
--                     { voice, rate, texts }: what's needed next. The player's come first
--   script            which maker is the one, and
--   alive             when it last said so
--   same.json         for each voice and rate: does it sound the same as with `say`? With
--                     some of the system's voices it doesn't, and then `say` does it. And
--                     `system`, for telling when another one is chosen in its settings
--   <name>.aiff       the files, named after what's in them. They're gone an hour later

local util = require("roar.util")
local kokoro = require("roar.speech.kokoro")

local M = {}

local function dir() return util.state_dir("clips") end
M.dir = dir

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

-- What tells settings apart.
local function key(s) return (s.voice or "") .. "|" .. (s.rate or "") end
M.key = key

-- Does speak.js do it for these settings? nil when that hasn't been found out yet, which the
-- script does when something is wanted.
function M.works(s)
  if not util.mac or s.mac == false then return false end
  if kokoro.usable(s.voice) then return true end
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

-- What a section is made in, for these settings: it's one piece, but for Kokoro's voices.
function M.pieces(text, s) return kokoro.usable(s.voice) and kokoro.pieces(text) or { text } end

-- The file of a text, or nil. The second value is true when it can't be made.
function M.file(text, s)
  local path = dir() .. "/" .. M.name(text, s.voice, s.rate) .. ".aiff"
  if util.exists(path) then return path end
  return nil, util.exists(path .. ".no")
end

-- Have these made, in this order. `who` is "play", "page" for the window, or "view" for the voice
-- pane, and it's only about its last ones.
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
    util.spawn("maker")
  end
end

-- Delete the files that are older than `seconds`, but for those named in `keep`.
function M.clean(seconds, keep)
  local minutes = "+" .. math.floor(seconds / 60)
  local r = rex.exec({ "find", dir(), "-type", "f", "-name", "*.aiff*", "-mmin", minutes }, { stderr = false })
  for path in ((r or {}).stdout or ""):gmatch("[^\n]+") do
    if not (keep or {})[path:match("([^/]+)%.aiff[^/]*$") or ""] then os.remove(path) end
  end
end

return M
