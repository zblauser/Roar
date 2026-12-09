-- rex-voice/render.lua: text in, sound out, through the speech engine the
-- machine already has. Nothing to install:
--
--   macos     `say`, built into macOS. Any voice added in System Settings >
--             Accessibility > Spoken Content > Manage Voices works, Premium
--             voices included.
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
--   voices(locale)                   list of picker items { id, title, ... }
--
-- Add another engine to M.engines and name it in the `renderer` setting.

local here = (...):match("^(.*)%.[^.]+$")
local util = require(here and (here .. ".util") or "util")

local M = { engines = {} }

local function add(argv, ...)
  for _, v in ipairs({ ... }) do argv[#argv + 1] = v end
  return argv
end

local function clamp(x, lo, hi)
  return math.max(lo, math.min(hi, math.floor(x + 0.5)))
end

-- macOS -------------------------------------------------------------------

local macos = { name = "macos" }

function macos.available() return util.mac end

local function say(settings)
  local argv = { "say" }
  if settings.voice and settings.voice ~= "" then add(argv, "-v", settings.voice) end
  if settings.rate then add(argv, "-r", tostring(settings.rate)) end
  return argv
end

function macos.argv(file, settings)
  return add(say(settings), "-f", file)
end

function macos.to_file(file, out, settings)
  local argv = add(say(settings), "-f", file, "-o", out)
  if out:find("%.m4a$") then add(argv, "--data-format=aac") end
  return argv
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
