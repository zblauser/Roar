-- Text in, sound out, through the speech engine the
-- machine already has. Nothing to install:
--
--   macos     `say`, built into macOS. Any voice added in System Settings >
--             Accessibility > Spoken Content > Manage Voices works, Premium
--             voices included. Kokoro's voices too, with kokoro.lua.
--   windows   the Windows speech engine (System.Speech, through PowerShell).
--             Voices come from Settings > Time & language > Speech.
--   espeak-ng, espeak, spd-say, festival
--             Linux: the first one installed is used.
--
-- An engine is a table with:
--   available()                      true if it can run here
--   argv(file, settings)             command that speaks the text in `file`
--                                    and exits when done
--   after_kill                       optional command to run after killing
--                                    argv early (to silence a daemon)
--   to_file(file, out, settings)     command that writes an audio file, or nil
--   ext                              the kind of file it writes for the page on
--                                    a phone; nil = wav
--   voices(locale)                   list of picker items { id, title, ... }
--   outputs()                        optional: the audio outputs speech can
--                                    be sent to, as picker items; with it,
--                                    argv honors settings.device
--   hush(device, seconds)            optional: command that plays silence to
--                                    an output, to keep it open
--   by_file(device, voice)           optional: true for an output, or a voice, that argv can't
--                                    speak with, or doesn't let go of; nil is the
--                                    system's own output. There to_file makes a file
--                                    of each section, of the kind `sound`, and
--   play(file, device)               is the command that plays it
--   clips(settings)                  optional: what clips.lua needs to make these files
--                                    ahead of time, nil if it can't
--
-- Add another engine to M.engines and name it in the `renderer` setting.

local util = require("roar.util")
local audio = require("roar.speech.audio")
local kokoro = require("roar.speech.kokoro")

local M = { engines = {} }

local function add(argv, ...)
  for _, v in ipairs({ ... }) do argv[#argv + 1] = v end
  return argv
end

local function clamp(x, lo, hi)
  return math.max(lo, math.min(hi, math.floor(x + 0.5)))
end

-- macOS -------------------------------------------------------------------

local macos = { name = "macos", ext = "m4a", sound = "aiff" }

function macos.available() return util.mac end

local function say(settings, play)
  if kokoro.usable(settings.voice) then return kokoro.command(settings.voice, settings.rate, settings.fallback) end
  local argv, voice = { "say" }, settings.voice
  if kokoro.name(voice) then voice = settings.fallback end -- it has been deleted
  if voice and voice ~= "" then add(argv, "-v", voice) end
  if settings.rate then add(argv, "-r", tostring(settings.rate)) end
  -- An output device only means something when speaking, not saving a file.
  if play and settings.device and settings.device ~= "" then add(argv, "-a", settings.device) end
  return argv
end

function macos.argv(file, settings)
  return add(say(settings, true), "-f", file)
end

function macos.to_file(file, out, settings)
  local argv = add(say(settings), "-f", file, "-o", out)
  if out:find("%.m4a$") and argv[1] == "say" then add(argv, "--data-format=aac") end
  return argv
end

-- `say -a '?'` prints one output per line, "<id> <name>", on stderr. The
-- ids change from one run to the next, so outputs are kept by name.
function M.parse_outputs(text)
  local list, seen = {}, {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
    local name = line:match("^%s*%d+%s+(.-)%s*$")
    if name and name ~= "" and not seen[name] then
      seen[name] = true
      list[#list + 1] = { id = name, title = name }
    end
  end
  return list
end

-- `say` knows only the outputs the system plays its own sounds on, and Rex Speaker isn't
-- one of those.
function macos.outputs()
  local r = rex.exec({ "say", "-a", "?" })
  local list = M.parse_outputs(r and ((r.stderr or "") .. "\n" .. (r.stdout or "")) or "")
  if util.exists(audio.DRIVER) and not M.find_output(list, audio.SPEAKER_DEVICE) then
    list[#list + 1] = { id = audio.SPEAKER_DEVICE, title = audio.SPEAKER_DEVICE }
  end
  return list
end

-- The system's output can be Rex Speaker too. And `say` sometimes left its output open when it
-- was done, once for each section, until the Mac was restarted; play.js closes it.
local function system(device) return not device or device == "" end
function macos.by_file(device, voice)
  return system(device) or device == audio.SPEAKER_DEVICE or kokoro.usable(voice)
end

local function play(device, ...)
  local to = system(device) and "default" or device == audio.SPEAKER_DEVICE and audio.SPEAKER_ID or "name:" .. device
  return { "osascript", "-l", "JavaScript", util.root() .. "/speech/play.js", to, ... }
end
function macos.play(file, device) return play(device, file) end

function macos.clips(settings)
  return { voice = settings.voice ~= "" and settings.voice or nil, rate = settings.rate }
end

function macos.hush(device, seconds)
  if macos.by_file(device) then return play(device, "-", tostring(seconds)) end
  return { "say", "-a", device, "[[slnc " .. seconds * 1000 .. "]]" }
end

-- `say -v '?'` prints: Name<spaces>locale<spaces># sample sentence
function macos.voices(filter_locale)
  local r = rex.exec({ "say", "-v", "?" })
  local list = {}
  if not r or not r.ok then return list end
  for line in (r.stdout .. "\n"):gmatch("(.-)\n") do
    local name, locale = line:match("^(.-)%s+(%a%a_%w+)%s+#")
    if name and (not filter_locale or locale:find(filter_locale, 1, true)) then
      local quality = ""
      if name:find("Premium") then quality = "premium"
      elseif name:find("Enhanced") then quality = "enhanced" end
      list[#list + 1] = { id = name, title = name, subtitle = locale, detail = quality }
    end
  end
  -- Premium and Enhanced first: they sound the most human.
  local rank = { premium = 0, enhanced = 1, [""] = 2 }
  table.sort(list, function(a, b)
    if rank[a.detail] ~= rank[b.detail] then return rank[a.detail] < rank[b.detail] end
    return a.title < b.title
  end)
  for i, v in ipairs(kokoro.voices()) do table.insert(list, i, v) end
  return list
end

M.engines.macos = macos

-- Windows -----------------------------------------------------------------
--
-- PowerShell's -Command joins its arguments into one string, which breaks on
-- paths with spaces, so the script goes in a file and runs with -File.

local windows = { name = "windows" }

local PS1 = [[
param([string]$mode, [string]$file, [string]$rate, [string]$voice, [string]$out)
Add-Type -AssemblyName System.Speech
$s = New-Object System.Speech.Synthesis.SpeechSynthesizer
if ($mode -eq 'voices') {
  foreach ($v in $s.GetInstalledVoices()) { $i = $v.VoiceInfo; "$($i.Name)|$($i.Culture)" }
  exit 0
}
if ($rate) { $s.Rate = [int]$rate }
if ($voice) { $s.SelectVoice($voice) }
if ($mode -eq 'file') { $s.SetOutputToWaveFile($out) }
$s.Speak([IO.File]::ReadAllText($file))
]]

local function ps1()
  local path = util.state_dir() .. "/speak.ps1"
  if util.windows and util.read(path) ~= PS1 then util.write(path, PS1) end
  return path
end

local function powershell(mode, file, settings, out)
  local rate = settings.rate and tostring(clamp((settings.rate - 190) / 20, -10, 10)) or ""
  return { "powershell", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
    "-File", ps1(), mode, file or "", rate, settings.voice or "", out or "" }
end

function windows.available() return util.windows end
function windows.argv(file, settings) return powershell("speak", file, settings) end
function windows.to_file(file, out, settings) return powershell("file", file, settings, out) end

function windows.voices(filter_locale)
  local r = rex.exec(powershell("voices", nil, {}))
  local list = {}
  if not r or not r.ok then return list end
  local want = filter_locale and filter_locale:gsub("_", "-")
  for line in (r.stdout .. "\n"):gmatch("(.-)\r?\n") do
    local name, culture = line:match("^(.-)|(.*)$")
    if name and (not want or culture:find(want, 1, true)) then
      list[#list + 1] = { id = name, title = name, subtitle = culture }
    end
  end
  return list
end

M.engines.windows = windows

-- Linux -------------------------------------------------------------------

local function espeak(cmd)
  local e = { name = cmd }
  function e.available() return not util.windows and util.has(cmd) end
  local function base(settings)
    local argv = { cmd }
    if settings.rate then add(argv, "-s", tostring(settings.rate)) end
    if settings.voice and settings.voice ~= "" then add(argv, "-v", settings.voice) end
    return argv
  end
  function e.argv(file, settings) return add(base(settings), "-f", file) end
  function e.to_file(file, out, settings) return add(base(settings), "-f", file, "-w", out) end
  -- `espeak-ng --voices`: Pty Language Age/Gender VoiceName File Other
  function e.voices(filter_locale)
    local r = rex.exec({ cmd, "--voices" })
    local list = {}
    if not r or not r.ok then return list end
    local want = filter_locale and filter_locale:gsub("_", ""):lower()
    for line in r.stdout:gmatch("[^\n]+") do
      local lang, name = line:match("^%s*%d+%s+(%S+)%s+%S+%s+(%S+)")
      if lang and (not want or lang:lower():find(want, 1, true)) then
        list[#list + 1] = { id = lang, title = name:gsub("_", " "), subtitle = lang }
      end
    end
    return list
  end
  return e
end

M.engines["espeak-ng"] = espeak("espeak-ng")
M.engines.espeak = espeak("espeak")

-- speech-dispatcher: speaks through a daemon, so stopping needs `spd-say -S`.
local spd = { name = "spd-say", after_kill = { "spd-say", "-S" } }
function spd.available() return not util.windows and util.has("spd-say") end
function spd.argv(file, settings)
  local rate = settings.rate and tostring(clamp((settings.rate - 190) / 2, -100, 100)) or "0"
  return { "sh", "-c", 'exec spd-say -w -r "$2" -- "$(cat "$1")"', "sh", file, rate }
end
function spd.voices() return {} end
M.engines["spd-say"] = spd

local festival = { name = "festival" }
function festival.available() return not util.windows and util.has("festival") end
function festival.argv(file) return { "festival", "--tts", file } end
function festival.voices() return {} end
M.engines.festival = festival

-- ---------------------------------------------------------------------------

M.order = { "macos", "windows", "espeak-ng", "espeak", "spd-say", "festival" }

local picked
-- The engine named by settings.renderer, or the first one that works here.
function M.engine(settings)
  local name = settings and settings.renderer
  if name and name ~= "auto" and M.engines[name] then return M.engines[name] end
  if picked then return picked end
  for _, n in ipairs(M.order) do
    local e = M.engines[n]
    if e.available() then picked = e; return e end
  end
  return nil, "no speech engine found; on Linux install espeak-ng or speech-dispatcher"
end

-- `device` names an output in `list` the way `say -a` takes one: the
-- whole name or its start.
function M.find_output(list, device)
  for _, o in ipairs(list or {}) do
    if o.title == device or o.title:sub(1, #device) == device then return o end
  end
  return nil
end

-- The settings to speak with: an output device that isn't connected (the
-- headset is unplugged, say) is dropped, so speech falls back to the system
-- output instead of failing.
function M.usable(engine, settings)
  local device = settings.device
  if not device or device == "" or not engine.outputs then return settings end
  if M.find_output(engine.outputs(), device) then return settings end
  util.log("warn", "output " .. device .. " isn't connected; using the system output")
  local s = {}
  for k, v in pairs(settings) do s[k] = v end
  s.device = nil
  return s
end

-- Write `text` to a file and render it to `out` (waits until done).
function M.to_file(text, out, settings)
  local e, err = M.engine(settings)
  if not e then return nil, err end
  if not e.to_file then return nil, e.name .. " can't write audio files" end
  local src = util.state_dir() .. "/render.txt"
  util.write(src, text)
  local r, rerr = rex.exec(e.to_file(src, out, settings), { timeout = 300 })
  if not r then return nil, rerr end
  if not r.ok then return nil, r.stderr end
  return out
end

return M
