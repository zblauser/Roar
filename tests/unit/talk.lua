-- Talk: recorders, whisper, pauses and sentences.

local t = ...
local check, has, lacks = t.check, t.has, t.lacks
local scratch = t.scratch
local talk = require("roar.talk")
local listen = require("roar.talk.listen")
local phrases = require("roar.talk.phrases")
local scribe = require("roar.talk.scribe")
local indicator = require("roar.speech.indicator")
local util = require("roar.util")

-- The mic -----------------------------------------------------------------------------

check("audio ctx short reply", listen.audio_ctx(1.77), 192)
check("audio ctx sentence", listen.audio_ctx(8.47), 512)
check("audio ctx floor", listen.audio_ctx(0), 128)
check("audio ctx near full", listen.audio_ctx(27.9), 1472)
check("audio ctx long recording", listen.audio_ctx(28), nil)
check("audio ctx unknown length", listen.audio_ctx(nil), nil)

local wtext = listen.engines.whisper.text
check("whisper text joins lines", wtext(" Hello there.\n How are you?\n"), "Hello there. How are you?")
check("whisper text blank audio", wtext(" [BLANK_AUDIO]\n"), "")
check("whisper text noise only", wtext(" (keyboard clicking)\n"), "")
check("whisper text drops tags", wtext(" Run it [Music] now.\n"), "Run it now.")
check("whisper text stars", wtext(" *sigh*\n"), "")
check("whisper text empty", wtext(nil), "")

check("best model", listen.best_model({ "ggml-base.en.bin", "ggml-small.en-q5_1.bin", "notes.txt" }),
  "ggml-small.en-q5_1.bin")
check("best model turbo", listen.best_model({ "ggml-small.en.bin", "ggml-large-v3-turbo-q5_0.bin" }),
  "ggml-large-v3-turbo-q5_0.bin")
check("best model none", listen.best_model({}), nil)
check("best model unknown", listen.best_model({ "ggml-mystery.bin" }), nil)

local ws = { whisper_bin = "/w/whisper-cli", whisper_model = "/m/ggml-small.en.bin", language = "en" }
local real_arch = listen.arch
listen.arch = function() return "x86_64" end
local wa = table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|")
has("whisper argv model", wa, "/w/whisper-cli|-m|/m/ggml-small.en.bin|-f|t.wav|-l|en|-nt|-np|-bs|1")
has("whisper argv short window", wa, "-ac|384")
has("whisper argv prompt", wa, "--prompt|" .. listen.PROMPT)
check("whisper argv cpu on intel mac", wa:find("|-ng", 1, true) ~= nil, util.mac)

-- The names it's told, from the reply you answer.
local function names(text, before, after) return table.concat(listen.names(text, before, after), ", ") end
check("names: code, and words with something odd inside",
  names("The `sort_panes` part of agents.lua is done, and WebKit is fine with it since v0.1.12."),
  "sort_panes, agents.lua, WebKit, v0.1.12")
check("names: a capital in the middle of a sentence", names("Then I asked Qwen about it. The answer was no."), "Qwen")
check("names: not at the start of one", names("Done. Next is the push.\n\n- First the tests: All of them."), "")
check("names: the end of the text first", names("The Docker part is done.\n\nWant me to ask Zoe?"), "Zoe, Docker")
check(
  "names: a path's last part, and no address", names("See `lua/roar/page.lua` and https://example.com/Some/Page.html"),
  "page.lua"
)
check(
  "names: no commands, code blocks or hashes",
  names("Run `rm -rf build && make all` first.\n```\nlocal FooBar = 1\n```\nThat was 4f2a9c1e7b3d."), ""
)
check("names: short commands are fine", names("Then run `rex config reload`."), "rex config reload")
check(
  "names: each one once, yours around them",
  names("Ask hum, or Hum's `hum` file. It has the README.", { "hum" }, { "spel", "README" }), "hum, README, spel"
)
check(
  "names: not too many",
  #names(
    string.rep("the FooBar1 and ", 1)
      .. (string.rep("x", 200)):gsub("x", function() return " aB" .. tostring({}):sub(-6) end)
  ) <= listen.NAMES,
  true
)
local told = table.concat(
  listen.engines.whisper.argv("x.wav", { names = "hako, spel", whisper_bin = "w", whisper_model = "m" }, 5), " "
)
has("whisper is told them", told, "--prompt This is about hako, spel. Rex, rex do")
lacks(
  "not with prompts turned off",
  table.concat(
    listen.engines.whisper.argv(
      "x.wav", { names = "hako", listen_prompt = false, whisper_bin = "w", whisper_model = "m" }, 5
    ),
    " "
  ),
  "hako"
)
lacks("whisper argv long recording", table.concat(listen.engines.whisper.argv("t.wav", ws, 40), "|"), "-ac")
ws.listen_prompt = false
lacks("whisper argv no prompt", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"), "--prompt")
ws.listen_prompt, ws.language = "Hermes, numogram", "auto"
has(
  "whisper argv own prompt", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"),
  "--prompt|Hermes, numogram"
)
has("whisper argv any language", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"), "-l|auto")
has("whisper argv words before", table.concat(listen.engines.whisper.argv("t.wav", ws, 5, "We fixed the parser."), "|"),
  "--prompt|Hermes, numogram We fixed the parser.")
local before = table.concat(listen.engines.whisper.argv("t.wav", ws, 5, string.rep("lengthy ", 90) .. "end."), "|")
has("whisper argv words before, from a whole word", before, "numogram lengthy lengthy")
check("whisper argv words before, not too many", #before < 400, true)
listen.arch = function() return "arm64" end
lacks("whisper argv gpu on apple silicon", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"), "-ng")
listen.arch = real_arch
check("engine keyboard", listen.engine({ listener = "keyboard" }), nil)

local function rec(name, mic)
  local argv = listen.recorders[name].argv("t.wav", mic, 60)
  return table.concat(argv, "|", 2)
end
check("native mic", rec("native", "LEVN"), "t.wav|60|LEVN")
check("native system input", rec("native"), "t.wav|60")
check("native comes first", listen.recorder_order[1], "native")
if util.mac then
  has("ffmpeg mic", rec("ffmpeg", "Soundflower (2ch)"), "-f|avfoundation|-i|:Soundflower (2ch)")
  has("ffmpeg system input", rec("ffmpeg"), "-i|:default")
  has("sox mic", rec("sox", "LEVN"), "-t|coreaudio|LEVN")
end
has("ffmpeg format", rec("ffmpeg"), "-ac|1|-ar|16000|-c:a|pcm_s16le|-flush_packets|1|-t|60|-y|t.wav")
has("sox system input", rec("sox"), "-q|-d|-c|1|-r|16000|-b|16|t.wav|trim|0|60")
has("arecord device", rec("arecord", "hw:1"), "-d|60|-D|hw:1|t.wav")

local devices = listen.parse_inputs(table.concat({
  "2026-12-21 ffmpeg[1:2] WARNING: Add NSCameraUseContinuityCameraDeviceType to your Info.plist",
  "[AVFoundation indev @ 0x7fa] AVFoundation video devices:",
  "[AVFoundation indev @ 0x7fa] [0] FaceTime HD Camera",
  "[AVFoundation indev @ 0x7fa] [1] Capture screen 0",
  "[AVFoundation indev @ 0x7fa] AVFoundation audio devices:",
  "[AVFoundation indev @ 0x7fa] [0] LEVN LE-HS016 Superior",
  "[AVFoundation indev @ 0x7fa] [1] Built-in Microphone",
  "[in#0 @ 0x7fa] Error opening input: Input/output error",
}, "\n"))
check("inputs parsed", #devices, 2)
check("inputs name", devices[2].title, "Built-in Microphone")

check("recorder reason", listen.reason("2026 ffmpeg[1] WARNING: Add NSCamera\n"
  .. "[AVFoundation indev @ 0x7ff6] Audio device not found\n"
  .. "[in#0 @ 0x7ff6] Error opening input: Input/output error\n"
  .. "Error opening input files: Input/output error\n"), "Audio device not found")
check("recorder reason generic", listen.reason("Error opening input files: Input/output error\n"),
  "Error opening input files: Input/output error")
check("recorder reason none", listen.reason(""), nil)

local function le16(n)
  if n < 0 then n = n + 65536 end
  return string.char(n % 256, math.floor(n / 256) % 256)
end
local function le32(n)
  return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256,
    math.floor(n / 16777216) % 256)
end
local function header(opts)
  local fmt = "fmt " .. le32(16) .. le16(1) .. le16(opts.channels or 1) .. le32(opts.rate or 16000)
    .. le32(32000) .. le16(2) .. le16(16)
  return "RIFF"
    .. le32(0) .. "WAVE" .. fmt .. (opts.list and ("LIST" .. le32(5) .. "INFO5\0") or "") .. "data" .. le32(0)
end
check("wav: where the samples start", listen.wav_start(header({}) .. "xx"), 44)
check("wav: after a LIST chunk", listen.wav_start(header({ list = true }) .. "xx"), 58)
check("wav: not all there yet", listen.wav_start(header({}):sub(1, 40)), nil)
check("wav: another rate", listen.wav_start(header({ rate = 44100 })), false)
check("wav: stereo", listen.wav_start(header({ channels = 2 })), false)
check("wav: something else", listen.wav_start(string.rep("hello", 20)), false)
check("wav: one of ours", listen.wav("abcd"), "RIFF" .. le32(40) .. "WAVEfmt " .. le32(16) .. le16(1) .. le16(1)
  .. le32(16000) .. le32(32000) .. le16(2) .. le16(16) .. "data" .. le32(4) .. "abcd")

local whisper = listen.engines.whisper
check("result: the words", listen.result(whisper, { ok = true, stdout = " Hi there.\n" }), "Hi there.")
check("result: what went wrong", select(2, listen.result(whisper, { ok = false, code = 3, stderr = "x\nno model\n" })),
  "whisper: no model")

-- Finding the pauses ------------------------------------------------------------------

-- Samples from { seconds, how loud } parts: a buzz, on top of a quiet one.
local function sound(parts)
  local out = {}
  for _, part in ipairs(parts) do
    local v = math.max(part[2], 8)
    out[#out + 1] = string.rep(le16(v) .. le16(-v) .. le16(-v) .. le16(v), math.floor(part[1] * 4000))
  end
  return table.concat(out)
end
-- Its phrases in seconds, fed `step` bytes at a time.
local function cuts(parts, step)
  local p, data, got = phrases.new(16000), sound(parts), {}
  local function take(ended)
    local a, b = p:next(ended)
    while a do
      got[#got + 1] = { a / 16000, b / 16000 }
      a, b = p:next(ended)
    end
  end
  for i = 1, #data, step or 3200 do p:feed(data:sub(i, i + (step or 3200) - 1)); take(false) end
  take(true)
  return got, p
end
local function spell(got)
  local t = {}
  for i, c in ipairs(got) do t[i] = string.format("%.1f-%.1f", c[1], c[2]) end
  return table.concat(t, " ")
end
local LOUD = 3000
check("pauses: two phrases", spell(cuts({ { 1, 0 }, { 3, LOUD }, { 1, 0 }, { 2, LOUD }, { 1, 0 } })), "0.8-4.2 4.8-7.2")
check(
  "pauses: fed in odd pieces", spell(cuts({ { 1, 0 }, { 3, LOUD }, { 1, 0 }, { 2, LOUD }, { 1, 0 } }, 777)),
  "0.8-4.2 4.8-7.2"
)
check("pauses: silence is nothing", spell(cuts({ { 9, 0 } })), "")
check("pauses: a noisy room is nothing", spell(cuts({ { 9, 300 } })), "")
check("pauses: a key click is nothing", spell(cuts({ { 3, 0 }, { 0.08, LOUD }, { 3, 0 } })), "")
check(
  "pauses: between words isn't one", spell(cuts({ { 1, LOUD }, { 0.16, 0 }, { 1, LOUD }, { 0.16, 0 }, { 1, LOUD } })),
  "0.0-3.3"
)
check(
  "pauses: over a fan", spell(cuts({ { 1, 300 }, { 3, LOUD }, { 1, 300 }, { 2, LOUD }, { 1, 300 } })),
  "0.8-4.2 4.8-7.2"
)
check("pauses: a quiet voice", spell(cuts({ { 1, 0 }, { 3, 150 }, { 1, 0 }, { 2, 150 } })), "0.8-4.2 4.8-7.0")
check("pauses: long thinking is left out", spell(cuts({ { 3, LOUD }, { 20, 0 }, { 2, LOUD } })), "0.0-3.2 22.8-25.0")
local nonstop = cuts({ { 15, LOUD }, { 0.2, LOUD / 3 }, { 25, LOUD }, { 1, 0 } })
check("pauses: without any, it's cut at the quietest spot", nonstop[1][2] > 15 and nonstop[1][2] < 15.2, true)
check("pauses: and never gets too long", (function()
  local at = 0
  for _, c in ipairs(nonstop) do
    if c[2] - c[1] > 25 or c[1] > at + 0.01 then return spell(nonstop) end
    at = c[2]
  end
  return at >= 40.2
end)(), true)
local _, meter = cuts({ { 1, 0 }, { 1, LOUD } })
check("meter: quiet, then loud", table.concat(meter:meter(10)):find("^00000[5-7][5-7][5-7][5-7][5-7]$") ~= nil, true)
check("meter: how long", meter:seconds(), 2)
check("meter: not quiet now", meter:quiet(), 0)

-- Putting it into words ---------------------------------------------------------------

check(
  "join: a sentence that goes on", scribe.join("Check the config file.", "is being read."),
  "Check the config file is being read."
)
check("join: a new one", scribe.join("It works.", "Now push it."), "It works. Now push it.")
check(
  "join: a question stays one", scribe.join("Does it work?", "because I doubt it."),
  "Does it work? because I doubt it."
)
check("join: the first", scribe.join("", "Now push it."), "Now push it.")
check(
  "stuck: once is enough", scribe.unstick("Do it. And tell me. And tell me. And tell me. And tell me."),
  "Do it. And tell me."
)
check("stuck: three times may be meant", scribe.unstick("No, no, no, stop."), "No, no, no, stop.")
check(
  "stuck: left alone", scribe.unstick("Run the unit tests, then push the branch."),
  "Run the unit tests, then push the branch."
)
local function settled(before, after)
  local done, rest = scribe.settle(before, after)
  return tostring(done) .. "|" .. tostring(rest)
end
check(
  "settle: it ended", settled("It works on my Mac.", "It works on my Mac. But not in Docker."),
  "It works on my Mac.|But not in Docker."
)
check("settle: it goes on", settled("Check the config file.", "Check the config file is being read."), "nil|nil")
check(
  "settle: now it ends", settled("It works on my Mac", "It works on my Mac. But not there."),
  "It works on my Mac.|But not there."
)
check(
  "settle: heard a bit differently",
  settled("OK so, it works on my Mac.", "Okay, so it works on my Mac. But not there."),
  "Okay, so it works on my Mac.|But not there."
)
check(
  "settle: a word more", settled("It works on Mac.", "Well, it works on Mac. But not there."),
  "Well, it works on Mac.|But not there."
)
check("settle: nothing before", settled("", "It works. Yes."), "nil|nil")
check("settle: all changed", settled("One two three.", "Nothing like it. At all."), "nil|nil")

-- Nothing may get lost or come twice, however the pauses fall. Stand-in for
-- whisper: it writes the words of the phrases it hears, starts with a capital
-- and always ends with a full stop, as whisper does.
math.randomseed(7)
local lost
for round = 1, 60 do
  local s, said, spoken, at = scribe.new(), {}, {}, 0
  local function phrase()
    local words = {}
    for _ = 1, math.random(1, 30) do
      said[#said + 1] = "w" .. #said
      words[#words + 1] = said[#said] .. (math.random(5) == 1 and "." or "")
    end
    local a = at + math.random(0, 30000)
    at = a + #words * 6400
    spoken[a] = words
    s:phrase(a, at)
  end
  local jobs, more = 0, math.random(1, 25)
  while more > 0 or not s:done() do
    for _ = 1, math.random(0, 3) do if more > 0 then phrase(); more = more - 1 end end
    local job = s:job(more == 0)
    if job then
      local text = {}
      for _, r in ipairs(job.ranges) do for _, w in ipairs(spoken[r[1]]) do text[#text + 1] = w end end
      text = table.concat(text, " "):gsub("%.? *$", ".")
      -- a capital at the start and after each full stop
      text = ("." .. " " .. text):gsub("(%. )(%l)", function(p, c) return p .. c:upper() end):sub(3)
      if job.samples > scribe.MOST and #job.ranges > 1 then lost = "a job too long" end
      s:heard(job, text)
    end
    jobs = jobs + 1
    if jobs > 500 then lost = "it never ends"; break end
  end
  if s:text():lower():gsub("%.", "") ~= table.concat(said, " ") then
    lost = lost or ("round " .. round .. ": " .. s:text() .. "\n    said: " .. table.concat(said, " "))
  end
  if lost then break end
end
check("words: none lost, none twice", lost, nil)

talk.order("send", "Before that.")
check("talk: what comes next, and what goes before it",
  table.concat(
    {
      (util.read_json(scratch .. "/talk/order") or {}).what or "",
      (util.read_json(scratch .. "/talk/order") or {}).before or "",
    },
    " "
  ),
  "send Before that.")
talk.order("keep", nil, "page")
check("talk: and whose box it's about", (util.read_json(scratch .. "/talk/order") or {}).by, "page")
