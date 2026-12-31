-- Speech engines, their voices, and the label of the pane that's read.

local t = ...
local check, has, lacks = t.check, t.has, t.lacks
local render = require("roar.speech.render")
local kokoro = require("roar.speech.kokoro")
local clips = require("roar.speech.clips")
local indicator = require("roar.speech.indicator")
local util = require("roar.util")

-- Indicator ---------------------------------------------------------------------------

local shown = indicator.format("playing", 3, 12, "shell")
check("indicator playing", shown, indicator.PLAY .. " 3/12 " .. indicator.DOT .. " shell")
check("indicator paused", indicator.format("paused", 1, 2, "x"), indicator.PAUSE .. " 1/2 " .. indicator.DOT .. " x")
check("indicator base strips prefix", indicator.base(shown), "shell")
check("indicator base keeps plain", indicator.base("my pane"), "my pane")
check("indicator base nil", indicator.base(nil), "")

local D = indicator.DOT
check("label base after listening", indicator.base(indicator.MIC .. " listening " .. D .. " agent"), "agent")
check("label base after writing", indicator.base(indicator.PEN .. " writing " .. D .. " agent"), "agent")
check("label base after both", indicator.base(indicator.MIC .. " listening " .. D .. " "
  .. indicator.PAUSE .. " 1/2 " .. D .. " agent"), "agent")
check("label base of an unnamed pane", indicator.base(indicator.MIC .. " listening"), "")
check("label base of an unnamed pane, reading", indicator.base(indicator.PLAY .. " 3/12 " .. D), "")
check("silence for an output", table.concat(render.engines.macos.hush("Studio Display", 10), "|"),
  "say|-a|Studio Display|[[slnc 10000]]")
-- `say` can't play into Rex Speaker, since macOS plays no system sounds there.
do
  local mac = render.engines.macos
  has(
    "silence for Rex Speaker", table.concat(mac.hush("Rex Speaker", 10), "|"),
    "play.js|com.superlogical.rex.speaker|-|10"
  )
  check(
    "Rex Speaker plays a file",
    tostring(mac.by_file("Rex Speaker")) .. tostring(mac.by_file("Studio Display") or false), "truefalse"
  )
  check("so does the system's output", tostring(mac.by_file(nil)) .. tostring(mac.by_file("")), "truetrue")
  has("on the output that's set", table.concat(mac.play("/a b.aiff", nil), "|"), "play.js|default|/a b.aiff")
  has(
    "and on Rex Speaker by its id", table.concat(mac.play("/a b.aiff", "Rex Speaker"), "|"),
    "play.js|com.superlogical.rex.speaker|/a b.aiff"
  )
  has("Rex Speaker: what plays it", table.concat(mac.play("a.aiff"), "|"), "osascript|-l|JavaScript|")
end

local argv = render.engines.macos.argv("{file}", { voice = "Ava", rate = 200 })
check("macos argv", table.concat(argv, " "), "say -v Ava -r 200 -f {file}")
if util.mac then check("render picks macos", render.engine({}).name, "macos") end
local es = render.engines["espeak-ng"].argv("f.txt", { rate = 200, voice = "en-us" })
check("espeak argv", table.concat(es, " "), "espeak-ng -s 200 -v en-us -f f.txt")
check("render named engine", render.engine({ renderer = "espeak-ng" }).name, "espeak-ng")
local win = render.engines.windows.argv("C:/x y/f.txt", { rate = 230, voice = "Microsoft Zira Desktop" })
check("windows rate mapped", win[#win - 2], "2")
check("windows file arg intact", win[#win - 3], "C:/x y/f.txt")
check(
  "agents project dir", ("/Users/me/Mobile Documents/com~apple"):gsub("[^%w]", "-"),
  "-Users-me-Mobile-Documents-com-apple"
)

-- Output devices ----------------------------------------------------------------------

local dev = render.engines.macos.argv("{file}", { voice = "Ava", rate = 200, device = "Rex Speaker" })
check("macos argv with device", table.concat(dev, "|"), "say|-v|Ava|-r|200|-a|Rex Speaker|-f|{file}")
local nodev = render.engines.macos.argv("{file}", { rate = 200, device = "" })
check("macos argv empty device", table.concat(nodev, " "), "say -r 200 -f {file}")
local tofile = render.engines.macos.to_file("in.txt", "out.m4a", { device = "Rex Speaker" })
lacks("to_file ignores device", table.concat(tofile, " "), "-a")

local outs = render.parse_outputs("  234 Built-in Output\n  223 LEVN LE-HS016 Superior\n"
  .. "   71 Soundflower (2ch)\n  223 LEVN LE-HS016 Superior\nnot a device line\n")
check("outputs parsed", #outs, 3)
check("output name", outs[2].title, "LEVN LE-HS016 Superior")
check("output by prefix", (render.find_output(outs, "LEVN") or {}).title, "LEVN LE-HS016 Superior")
check("output by full name", (render.find_output(outs, "Soundflower (2ch)") or {}).title, "Soundflower (2ch)")
check("output missing", render.find_output(outs, "AirPods"), nil)

local fake = { name = "fake", outputs = function() return outs end }
check("usable keeps connected", render.usable(fake, { device = "LEVN" }).device, "LEVN")
check("usable drops unplugged", render.usable(fake, { device = "AirPods", rate = 1 }).device, nil)
check("usable keeps the rest", render.usable(fake, { device = "AirPods", rate = 1 }).rate, 1)
check("usable no outputs", render.usable({ name = "x" }, { device = "AirPods" }).device, "AirPods")

-- Kokoro's voices.
do
  check("kokoro: its name for the program", kokoro.name("Heart (Kokoro)"), "heart")
  check(
    "kokoro: the system's voices aren't its", tostring(kokoro.name("Zoe (Premium)")) .. tostring(kokoro.name(nil)),
    "nilnil"
  )

  local function pieces(text) return table.concat(kokoro.pieces(text), "|") end
  check("pieces: a short one stays whole", pieces("Found it."), "Found it.")
  check("pieces: nothing to say", pieces(""), "")
  check(
    "pieces: short sentences go together",
    pieces("Yes. It works. The tests pass on every version there is. Now it goes live."),
    "Yes. It works. The tests pass on every version there is.|Now it goes live."
  )
  check(
    "pieces: not after an abbreviation",
    pieces("It reads other formats, e.g. those made by the phone, and says so. Then it stops."),
    "It reads other formats, e.g. those made by the phone, and says so.|Then it stops."
  )
  check("pieces: versions stay whole", pieces("It runs on 1.1.0 and on 1.0.2, as before, with nothing changed. Good."),
    "It runs on 1.1.0 and on 1.0.2, as before, with nothing changed.|Good.")
  check("pieces: the first one can end at a comma",
    pieces(
      "I found it. The pane forgot its pictures each time your phone went away, and then it loaded all of them again."
    ),
    "I found it. The pane forgot its pictures each time your phone went away,|and then it loaded all of them again.")
  local long = ("one two three four five, "):rep(30) .. "six."
  local all = kokoro.pieces(long)
  local most = 0
  for _, one in ipairs(all) do most = math.max(most, #one) end
  check("pieces: a long sentence is cut at a comma", #all > 1 and most <= 200, true)
  check("pieces: nothing is lost", table.concat(all, " "), long)

  local mac, exists = util.mac, util.exists
  util.mac, util.exists = true, function() return true end
  local s = { voice = "Heart (Kokoro)", rate = 190, fallback = "Zoe (Premium)" }
  local macos = render.engines.macos
  local made = table.concat(macos.to_file("in.txt", "out.m4a", s), " ")
  has("kokoro: made by its own program", made, "bin/roar-say -v heart -r 190 -b Zoe (Premium) -f in.txt -o out.m4a")
  lacks("kokoro: which knows nothing of data formats", made, "--data-format")
  check("kokoro: always as a file", macos.by_file("Studio Display", s.voice), true)
  has("kokoro: on any output", table.concat(macos.play("a.aiff", "Studio Display"), " "), "name:Studio Display a.aiff")
  check("kokoro: made ahead", clips.works(s), true)
  check(
    "kokoro: in pieces",
    #clips.pieces("Yes. It works. The tests pass on every version there is. Now it goes live.", s), 2
  )
  check("kokoro: the system's voices in one", #clips.pieces("One. Two. Three.", { voice = "Ava" }), 1)
  util.exists = function(path) return not path:find("roar%-say") end
  has(
    "kokoro: deleted, so it's the voice from before", table.concat(macos.to_file("in.txt", "out.aiff", s), " "),
    "say -v Zoe (Premium)"
  )
  check("kokoro: and not in the list", #kokoro.voices(), 0)
  util.mac, util.exists = mac, exists
end

-- Speech that's made before it's needed.
do
  local s = { voice = "Ava", rate = 200 }
  check("clips: one name for one sound", clips.name("Hi.", "Ava", 200), clips.name("Hi.", "Ava", 200))
  local one = clips.name("Hi.", "Ava", 200)
  check("clips: another for another voice", clips.name("Hi.", "Tom", 200) ~= one, true)
  check("clips: another for another speed", clips.name("Hi.", "Ava", 210) ~= one, true)
  check("clips: another for another text", clips.name("Hi!", "Ava", 200) ~= one, true)
  check("clips: not without macOS's own speech", clips.works({ voice = "Ava", mac = false }), false)
  if util.mac then
    local cd = util.state_dir("clips")
    check("clips: not known yet whether it sounds the same", clips.works(s), nil)
    local started, spawn = 0, util.spawn
    util.spawn = function() started = started + 1; return true end
    clips.want("view", s, { "Hi.", "There." })
    check("clips: wanted, so they're made", started .. #(util.read_json(cd .. "/want-view.json") or {}).texts, "12")
    clips.want("view", s, { "Hi." })
    check("clips: by one that's starting already", started, 1)
    util.spawn = spawn
    check("clips: not there yet", clips.file("Hi.", s), nil)
    local path = cd .. "/" .. clips.name("Hi.", "Ava", 200) .. ".aiff"
    util.write(path, "x")
    check("clips: now it is", clips.file("Hi.", s), path)
    util.write(cd .. "/" .. clips.name("No.", "Ava", 200) .. ".aiff.no", "")
    check(
      "clips: one that can't be made", tostring(clips.file("No.", s)) .. tostring(select(2, clips.file("No.", s))),
      "niltrue"
    )
    rex.exec({ "touch", "-t", "202001010000", path })
    clips.clean(3600, { [clips.name("Hi.", "Ava", 200)] = true })
    check("clips: an old one stays while it's wanted", util.exists(path), true)
    clips.clean(3600, {})
    check("clips: and goes after that", util.exists(path), false)
    util.swap_json(cd .. "/same.json", { ["Ava|200"] = { same = true, at = os.time() } })
    check("clips: found out", clips.works(s), true)
    clips.tell({ voice = "", rate = 180 }, true)
    check(
      "clips: the settings, for the voice pane", tostring(clips.settings().voice) .. clips.settings().rate, "nil180"
    )
  end
end
