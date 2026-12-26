-- rex-voice/listen.lua: voice in. Records what you say on the machine
-- running the Rex server and turns it into text there, so your voice never
-- leaves it.
--
-- Recorders capture a microphone into a 16 kHz mono WAV file, and finish the
-- file when they get SIGINT:
--   native    macOS: scripts/rec.c in the repo, built by get-whisper.sh
--   ffmpeg    Linux (PulseAudio), and macOS (AVFoundation) without the above
--   sox       SoX, any OS
--   arecord   Linux (ALSA)
--
-- Engines turn the WAV file into text:
--   whisper   whisper.cpp's whisper-cli with a ggml model. The
--             scripts/get-whisper.sh in the repo sets both up in rex-voice's
--             data folder (~/.local/share/rex-voice).
--
-- A recorder is a table with:
--   available()                   true if it can run here
--   argv(file, mic, seconds)      command that records into `file` until it
--                                 gets SIGINT or `seconds` pass; `mic` is an
--                                 input's name, nil for the system's input
--   inputs()                      optional: the microphones, as picker items
--
-- An engine is a table with:
--   available(settings)           true, or nil and why not
--   argv(file, settings, seconds, after)
--                                 command that prints what was said; `after`
--                                 is the text it follows, if any
--   text(stdout)                  the words, from what argv printed

local here = (...):match("^(.*)%.[^.]+$")
local util = require(here and (here .. ".util") or "util")

local M = { recorders = {}, engines = {} }

local function add(argv, ...)
  for _, v in ipairs({ ... }) do argv[#argv + 1] = v end
  return argv
end

local found = {} -- only what's there: the rest may be installed any time
local function find(names)
  for _, name in ipairs(type(names) == "table" and names or { names }) do
    found[name] = found[name] or util.which(name)
    if found[name] then return found[name] end
  end
  return nil
end

local machine
function M.arch()
  if machine == nil then
    local r = rex.exec({ "uname", "-m" })
    machine = ((r and r.ok and r.stdout) or ""):gsub("%s+", "")
  end
  return machine
end

-- macOS's own audio system --------------------------------------------------

local native = { name = "native" }
local REC = "rex-voice-rec"

function native.available() return util.mac and find(REC) ~= nil end

function native.argv(file, mic, seconds)
  return add({ find(REC) or REC, file, tostring(seconds or 300) }, mic)
end

function native.inputs()
  local r = native.available() and rex.exec({ find(REC), "--list" })
  local list = {}
  for name in ((r and r.stdout) or ""):gmatch("[^\n]+") do list[#list + 1] = { id = name, title = name } end
  return list
end

M.recorders.native = native

-- ffmpeg ------------------------------------------------------------------
--
-- On a Mac a recording now and then comes out as noise (4 of 52 in a test,
-- against none of 64 with the native recorder), so there it's the fallback.

local ffmpeg = { name = "ffmpeg" }

function ffmpeg.available() return not util.windows and find("ffmpeg") ~= nil end

function ffmpeg.argv(file, mic, seconds)
  local argv = { find("ffmpeg") or "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin" }
  if util.mac then
    add(argv, "-f", "avfoundation", "-i", ":" .. (mic or "default"))
  else
    add(argv, "-f", "pulse", "-i", mic or "default")
  end
  -- Write each packet as it comes, so the file shows when sound arrives.
  return add(argv, "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-flush_packets", "1",
    "-t", tostring(seconds or 300), "-y", file)
end

-- `ffmpeg -f avfoundation -list_devices true -i ""` lists, on stderr:
--   [AVFoundation indev @ 0x7f...] AVFoundation audio devices:
--   [AVFoundation indev @ 0x7f...] [0] Built-in Microphone
function M.parse_inputs(text)
  local list, audio, seen = {}, false, {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
    if line:find("audio devices:", 1, true) then
      audio = true
    elseif line:find("video devices:", 1, true) then
      audio = false
    elseif audio then
      local name = line:match("%] %[%d+%] (.-)%s*$")
      if name and name ~= "" and not seen[name] then
        seen[name] = true
        list[#list + 1] = { id = name, title = name }
      end
    end
  end
  return list
end

function ffmpeg.inputs()
  if not util.mac then return nil end
  local r = rex.exec({ find("ffmpeg") or "ffmpeg", "-hide_banner",
    "-f", "avfoundation", "-list_devices", "true", "-i", "" })
  if not r then return {} end
  return M.parse_inputs((r.stderr or "") .. "\n" .. (r.stdout or ""))
end

M.recorders.ffmpeg = ffmpeg

-- SoX ---------------------------------------------------------------------

local sox = { name = "sox" }

function sox.available() return find("sox") ~= nil end

function sox.argv(file, mic, seconds)
  local argv = { find("sox") or "sox", "-q" }
  if mic and util.mac then add(argv, "-t", "coreaudio", mic) else add(argv, "-d") end
  return add(argv, "-c", "1", "-r", "16000", "-b", "16", file, "trim", "0", tostring(seconds or 300))
end

M.recorders.sox = sox

-- ALSA --------------------------------------------------------------------

local arecord = { name = "arecord" }

function arecord.available() return util.os == "linux" and find("arecord") ~= nil end

function arecord.argv(file, mic, seconds)
  local argv = { find("arecord") or "arecord", "-q", "-f", "S16_LE", "-r", "16000", "-c", "1",
    "-t", "wav", "-d", tostring(seconds or 300) }
  if mic then add(argv, "-D", mic) end
  return add(argv, file)
end

M.recorders.arecord = arecord

M.recorder_order = { "native", "ffmpeg", "sox", "arecord" }

function M.recorder(settings)
  local name = settings and settings.recorder
  if name and name ~= "auto" and M.recorders[name] then return M.recorders[name] end
  for _, n in ipairs(M.recorder_order) do
    if M.recorders[n].available() then return M.recorders[n] end
  end
  return nil, "no recorder: " .. (util.mac and "run scripts/get-whisper.sh" or "install ffmpeg, SoX or arecord")
end

-- whisper.cpp -------------------------------------------------------------

local whisper = { name = "whisper" }

-- Bigger models hear better and take longer. Unless the settings name one,
-- the biggest model in the models folder is used.
M.MODEL_RANK = { "large-v3-turbo", "large-v3", "large-v2", "large-v1", "large",
  "medium.en", "medium", "small.en", "small", "base.en", "base", "tiny.en", "tiny" }

function M.models_dir() return util.data_dir("models") end

-- The best of a folder's file names, such as ggml-small.en-q5_1.bin.
function M.best_model(names)
  local best, best_rank
  for _, n in ipairs(names or {}) do
    local size = n:match("^ggml%-(.-)%.bin$")
    if size then
      size = size:gsub("%-q%d_%d$", ""):gsub("%-q%d$", "")
      for rank, want in ipairs(M.MODEL_RANK) do
        if size == want and (not best_rank or rank < best_rank) then
          best, best_rank = n, rank
        end
      end
    end
  end
  return best
end

local function model_files()
  local r = rex.exec({ "sh", "-c", 'ls -1 "$1" 2>/dev/null', "sh", M.models_dir() }, { stderr = false })
  local names = {}
  for line in ((r and r.stdout) or ""):gmatch("[^\n]+") do names[#names + 1] = line end
  return names
end

function whisper.bin(settings)
  if settings.whisper_bin and settings.whisper_bin ~= "" then return settings.whisper_bin end
  return find({ "whisper-cli", "whisper-cpp" })
end

function whisper.model(settings)
  if settings.whisper_model and settings.whisper_model ~= "" then return settings.whisper_model end
  local best = M.best_model(model_files())
  return best and (M.models_dir() .. "/" .. best) or nil
end

function whisper.available(settings)
  if not whisper.bin(settings) then return nil, "whisper-cli isn't installed" end
  if not whisper.model(settings) then return nil, "no whisper model in " .. M.models_dir() end
  return true
end

-- Words to expect, so whisper writes "rex do" rather than "Rex2". Set
-- listen_prompt to your own (project names, say), or false for none.
M.PROMPT = "Rex, rex do, Claude, Claude Code, README, git, GitHub, Lua."

-- whisper also spells names right that it has just seen: "hako" rather than "hacko",
-- "setPositionState" rather than "set position state". So while you answer an agent it's
-- told those of the text you answer: `code`, and words with a capital, a digit, a dot or
-- an underscore inside, or a capital in the middle of a sentence. The end of the text
-- comes first, since that's mostly what you answer, and names in `before` and `after`,
-- such as your panes', go around them. A few work better than many.
M.NAMES = 160 -- letters, at most
function M.names(text, before, after)
  local names, seen, length = {}, {}, 0
  local most = M.NAMES
  local function add(name)
    name = name:gsub("^[^%w\128-\255]+", ""):gsub("[^%w\128-\255]+$", "")
    if #name < 2 or #name > 30 or not name:find("%a") or name:find("[^%w%s%._%-\128-\255]") or seen[name:lower()]
      or length + #name > most then return end
    seen[name:lower()] = true
    names[#names + 1], length = name, length + #name + 2
  end
  for _, name in ipairs(before or {}) do add(name) end
  most = M.NAMES * 0.7
  local lines = {}
  for line in ((text or ""):gsub("```.-```", "\n") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  for i = #lines, 1, -1 do
    local line = lines[i]:gsub("%S+://%S+", " "):gsub("`([^`]+)`", function(code)
      code = code:match("([^/]+)/*$") or code -- of a path, the last part
      if select(2, code:gsub("%s+", "")) <= 2 then add(code) end
      return " x "
    end)
    local starts = true -- a sentence, where a capital says nothing
    for word in line:gmatch("%S+") do
      local w = word:gsub("^[%p]+", ""):gsub("[%p]+$", ""):gsub("'%a+$", "")
      if w:find("%l%u") or w:find("%u%u") or w:find("%w_%w") or w:find("%a%.%l%l") or (w:find("^%a") and w:find("%d"))
          or (not starts and w:find("^%u%l%l")) then
        if not w:find("^%x+$") then add(w) end -- a hash isn't a name
      end
      if w ~= "" then starts = word:find("[%.%?!:][%p]*$") ~= nil end
    end
  end
  most = M.NAMES
  for _, name in ipairs(after or {}) do add(name) end
  return names
end

-- whisper listens in 30-second windows. A shorter recording needs only part
-- of one (50 frames a second, in steps of 64), which is several times
-- faster: about a second for a sentence on a 2018 Intel Mac.
function M.audio_ctx(seconds)
  if not seconds or seconds >= 28 then return nil end
  local frames = math.ceil((seconds + 1.5) * 50 / 64) * 64
  return math.max(128, math.min(1500, frames))
end

function whisper.argv(file, settings, seconds, after)
  local argv = { whisper.bin(settings) or "whisper-cli", "-m", whisper.model(settings) or "",
    "-f", file, "-l", settings.language or "en", "-nt", "-np", "-bs", "1" }
  local ctx = M.audio_ctx(seconds)
  if ctx then add(argv, "-ac", tostring(ctx)) end
  -- On an Intel Mac whisper.cpp's GPU path is many times slower than its CPU.
  if util.mac and M.arch() == "x86_64" then add(argv, "-ng") end
  local prompt = settings.listen_prompt
  if prompt == nil then prompt = M.PROMPT end
  if prompt and settings.names and settings.names ~= "" then prompt = "This is about " .. settings.names .. ". " .. prompt end
  -- The end of what came before, from the start of a word.
  local before = (after or ""):sub(-160)
  if #before < #(after or "") then before = before:gsub("^%S*%s*", "") end
  prompt = ((prompt or "") .. " " .. before):match("^%s*(.-)%s*$")
  if prompt ~= "" then add(argv, "--prompt", prompt) end
  return argv
end

-- whisper marks what isn't speech: [BLANK_AUDIO], (keyboard clicking).
function whisper.text(out)
  local words = {}
  for line in ((out or "") .. "\n"):gmatch("(.-)\n") do
    line = line:gsub("%[[^%]]*%]", "")
    line = line:gsub("^%s*%([^%)]*%)%s*$", ""):gsub("^%s*%*[^%*]*%*%s*$", "")
    line = line:match("^%s*(.-)%s*$")
    if line ~= "" then words[#words + 1] = line end
  end
  return (table.concat(words, " "):gsub("%s+", " "))
end

M.engines.whisper = whisper

-- The engine to use, or nil and why there's none. listener = "keyboard"
-- means none: the keyboard's own dictation instead.
function M.engine(settings)
  local name = (settings and settings.listener) or "auto"
  if name == "keyboard" then return nil, "listener is set to keyboard" end
  local e = M.engines[name] or whisper
  local ok, why = e.available(settings)
  if ok then return e end
  return nil, why
end

-- What a finished run of an engine heard: the words, or nil and what went
-- wrong. `r` is the process's result.
function M.result(engine, r)
  if not r then return nil, "couldn't run " .. engine.name end
  if not r.ok then
    local last = (r.stderr or ""):match("([^\n]+)%s*$") or ("exit " .. tostring(r.code))
    return nil, engine.name .. ": " .. last
  end
  return engine.text(r.stdout)
end

-- WAV files -----------------------------------------------------------------------

M.RATE = 16000 -- samples a second, 16-bit mono: what whisper reads

local function u16(s, i) local a, b = s:byte(i, i + 1); return a + b * 256 end
local function u32(s, i) return u16(s, i) + u16(s, i + 2) * 65536 end

-- How many bytes come before the samples in a recording, given its beginning.
-- nil until that's all there; false when it isn't 16 kHz 16-bit mono.
function M.wav_start(head)
  if #head < 44 then return nil end
  if head:sub(1, 4) ~= "RIFF" or head:sub(9, 12) ~= "WAVE" then return false end
  local pos = 13
  while pos + 7 <= #head do
    local id, body = head:sub(pos, pos + 3), pos + 8
    if id == "data" then return body - 1 end
    local size = u32(head, pos + 4)
    if id == "fmt " then
      if body + 15 > #head then return nil end
      if u16(head, body + 2) ~= 1 or u32(head, body + 4) ~= M.RATE or u16(head, body + 14) ~= 16 then return false end
    end
    pos = body + size + size % 2
  end
  return nil
end

-- A WAV file with these samples.
function M.wav(samples)
  local function le(value, bytes)
    local out = {}
    for i = 1, bytes do
      out[i] = string.char(value % 256)
      value = math.floor(value / 256)
    end
    return table.concat(out)
  end
  return table.concat({ "RIFF", le(36 + #samples, 4), "WAVEfmt ", le(16, 4), le(1, 2), le(1, 2),
    le(M.RATE, 4), le(M.RATE * 2, 4), le(2, 2), le(16, 2), "data", le(#samples, 4), samples })
end

-- The most telling line of what a recorder printed when it stopped: ffmpeg
-- says "Audio device not found" before its generic "Error opening input".
function M.reason(stderr)
  local fallback
  for line in ((stderr or "") .. "\n"):gmatch("(.-)\n") do
    line = line:gsub("^%[[^%]]* @ 0x%x+%]%s*", ""):match("^%s*(.-)%s*$")
    if line ~= "" and not line:find("WARNING:", 1, true) then
      if not line:find("^Error opening") then return line end
      fallback = fallback or line
    end
  end
  return fallback
end

return M
