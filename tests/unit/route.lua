-- Where the sound comes out, which microphone it comes in from, and what a phone is told.

local t = ...
local check, has = t.check, t.has
local route = require("roar.route")
local reading = require("roar.reading")
local audio = require("roar.speech.audio")
local join = require("roar.speech.join")
local choose = require("roar.actions.choose")
local notice = require("roar.actions.notice")
local panes = require("roar.actions.panes")
local util = require("roar.util")

-- Sections ----------------------------------------------------------------------------

check("sections: one per paragraph", table.concat(reading.sections("One.\n\nTwo.\nThree."), "|"), "One.|Two.|Three.")
local lengthy = string.rep("This sentence has about fifty characters in it now. ", 40)
local pieces = reading.sections(lengthy)
check(
  "sections: a long paragraph in pieces, cut between sentences",
  #pieces == 3 and pieces[1]:sub(-4) == "now." and pieces[2]:sub(1, 4), "This"
)
check("sections: with nothing lost", table.concat(pieces, " "), lengthy)
local wide = reading.sections(string.rep("日", 700)) -- three bytes each, no spaces
check("sections: never cut in the middle of a character", #wide[1] % 3 == 0 and #table.concat(wide), 2100)

-- Where the sound comes out -----------------------------------------------------------

local remote = { client = { principal = { transport = "tailnet" } }, actions = {} }
local phone = { client = { principal = { transport = "tailscale" }, info = { kind = "app", label = "iPhone" } },
  actions = { { name = "client.palette.toggle" }, { name = "client.url.open" } } }
local here = { client = { principal = { transport = "unix" } }, actions = {} }
local listening = { ready = true, device = "Rex Speaker", source = { client_id = "client:phone", streaming = true } }
local broken = { ready = false, source = { client_id = "client:phone" },
  problems = { { code = "driver_not_installed", message = "Install the driver." } } }

check("route no client", route.decide(nil, nil, nil), "server")
check("route no client, speaker listening", route.decide(nil, nil, listening), "speaker")
check("route no client, speaker not ready", route.decide(nil, nil, broken), "server")
check("route uninspectable client", route.decide("client:x", nil, listening), "server")
check("route client speak action",
  route.decide("client:x", { actions = { { name = "client.speak" } } }, nil), "client")
check("route app on this machine", route.decide("client:mac", here, listening), "server")
local w, d = route.decide("client:phone", remote, listening)
check("route phone listening", w, "speaker")
check("route phone listening device", d, "Rex Speaker")
check("route bare client id", route.decide("phone", remote, listening), "speaker")
local w2, why = route.decide("client:phone", remote, broken)
check("route phone speaker broken, no page", w2, nil)
check("route phone speaker broken says why", why, "Install the driver.")
check("route another of your devices listening", route.decide("client:ipad", remote, listening), "speaker")
check("route phone to the page", route.decide("client:phone", phone, nil, {}), "page")
check("route phone to the page when its speaker isn't ready", route.decide("client:phone", phone, broken, {}), "page")
check("route phone to its speaker when it is", route.decide("client:phone", phone, listening, {}), "speaker")
local w3, how = route.decide("client:phone", phone, nil, { missing = "No Perl." })
check("route phone, page can't work", w3, nil)
check("route phone, says why it can't", how, "No Perl.")
has("route old app says so", select(2, route.decide("client:phone", remote, nil, {})), "too old")
local idle = { ready = false, source = { client_id = "client:phone", streaming = false } }
local w4, why4 = route.decide("client:phone", remote, idle)
check("route own speaker not ready", w4, nil)
has("route own speaker not ready says so", why4, "too old")
local cli = { client = { info = { kind = "cli" }, principal = { transport = "unix" } }, actions = {} }
check("route watcher, speaker listening", route.decide("client:cli", cli, listening), "speaker")
check("route watcher, nobody listening", route.decide("client:cli", cli, nil), "server")
check("route watcher, page open", route.decide("client:cli", cli, nil, { ready = true }), "page")
check("route watcher, page open but never tapped", route.decide("client:cli", cli, nil, { ready = false }), "server")
check("route mac app, page open on the phone", route.decide("client:mac", here, nil, { ready = true }), "server")
local items = choose.output_rows(
  { { id = "LEVN X", title = "LEVN X" }, { id = "Rex Speaker", title = "Rex Speaker" } }, "LEVN"
)
check("output picker system first", items[1].id, "system")
check("output picker marks current", items[2].detail, "current")
check("output picker system not current", items[1].detail, nil)
has("output picker explains Rex Speaker", items[3].subtitle or "", "phone")
check("output picker system current", choose.output_rows({}, "")[1].detail, "current")
local mac = { client = { info = { kind = "app" }, principal = { transport = "unix" } }, actions = {} }
check("route mac app, phone listening", route.decide("client:mac", mac, listening), "server")

local mic_ready = { ready = true, source = { client_id = "client:phone", streaming = false } }
local mic_broken = { ready = false, problems = { { code = "driver_not_installed", message = "Install the driver." } } }
check("talk no client records here", route.decide_mic(nil, nil, nil), "here")
check("talk rex do records here", route.decide_mic("client:cli", cli, mic_ready), "here")
check("talk mac app records here", route.decide_mic("client:mac", mac, mic_ready), "here")
local tw, td = route.decide_mic("client:phone", remote, mic_ready)
check("talk phone through rex", tw, "rex")
check("talk phone device", td, "Rex Microphone")
check("talk phone named device", select(2, route.decide_mic("client:phone", remote,
  { ready = true, device = "Rex Microphone 2" })), "Rex Microphone 2")
local tb, tbw = route.decide_mic("client:phone", remote, mic_broken)
check("talk phone mic broken", tb, nil)
check("talk phone mic broken says why", tbw, "Install the driver.")
local tn, tnw = route.decide_mic("client:phone", remote, nil)
check("talk phone no mic", tn, nil)
check("talk phone says why", tnw, audio.NOT_TALKING)

local rows = panes.rows({
  { block = "1", session = "a", place = "work", title = "api", status = "idle", new = true, text = "Fixed." },
  { block = "2", session = "b", place = "home", title = "site", status = "busy", new = true, text = "Building." },
  { block = "3", session = "b", place = "home", title = "notes", status = "idle" } }, "3")
check(
  "panes to pick: their state", table.concat({ rows[1].detail, rows[2].detail, rows[3].detail }, ", "),
  "new, working, this pane"
)
check(
  "panes to pick: one that waits for you",
  panes.rows({ { block = "1", session = "a", title = "api", status = "blocked" } })[1].detail, "needs you"
)
check("panes to pick: with the session, as there are two", rows[1].subtitle, "work · Fixed.")
rows = panes.rows({
  { block = "1", session = "a", place = "work", title = "api", status = "idle", text = "Fixed." },
})
check("panes to pick: without, when there's one", rows[1].subtitle, "Fixed.")

-- What a phone is told: rows, since it doesn't show a prompt's title, and
-- short enough to fit one line on it.
check("connected", audio.streaming(listening), true)
check("offered, not connected", audio.streaming(idle), false)
check("no owner", audio.streaming({ ready = true }), false)
check("no block", audio.streaming(nil), false)
local todo = notice.steps({ audio = true, driver = false, offered = false })
check("both sides left", #todo, 2)
has("steps are numbered", todo[2].title, "2. ")
check(
  "an old server can't say what the device has on", #notice.steps({ audio = false, driver = false, offered = false }),
  2
)
for i, row in ipairs(todo) do
  check("step " .. i .. " fits a phone", #row.title <= 45 and #row.subtitle <= 55, true)
end
todo = notice.steps({ audio = true, driver = true, offered = false })
check("only the phone's switch left", #todo == 1 and todo[1].title, "1. Turn on Microphone and Speaker here")
check("no steps left", #notice.steps({ audio = true, driver = true, offered = true }), 0)

local mics = choose.input_rows(
  { { id = "LEVN X", title = "LEVN X" }, { id = "Rex Microphone", title = "Rex Microphone" } }, "LEVN"
)
check("mic picker system first", mics[1].id, "system")
check("mic picker marks current", mics[2].detail, "current")
has("mic picker explains Rex Microphone", mics[3].subtitle or "", "phone")
check("mic picker system current", choose.input_rows({}, nil)[1].detail, "current")

-- Connecting a phone's sound again: what's tried, and in which order.
do
  local was, connected, log = { pane = join.ways.pane, list = join.ways.list }, audio.connected, util.log
  local on, tried, works = false, {}, {}
  audio.connected = function() return on end
  util.log = function() end
  for _, way in ipairs(join.WAYS) do
    join.ways[way] = function() tried[#tried + 1] = way; on = works[way] == true; return on end
  end
  local function back(device, flavor)
    on, tried = false, {}
    return tostring(
      join.back(
        { session = "session:x", client = "client:x", device = device, block = "block:x", flavor = flavor, wait = 0 }
      )
    ) .. " " .. table.concat(tried, " ")
  end
  works = { list = true }
  check("sound: one way after the other", back("phone 1"), "true pane list")
  check("sound: noted that it can", util.device("phone 1").speaker, "yes")
  check("sound: what worked is first the next time", back("phone 1"), "true list")
  works = { pane = true }
  check("sound: and if it doesn't any more, the other", back("phone 1"), "true list pane")
  works = {}
  back("phone 1")
  check("sound: what doesn't work any more isn't what's known to", util.device("phone 1").way, false)
  works = {}
  check("sound: no way", back("phone 2") .. ", " .. back("phone 2"), "false pane list, false pane list")
  check("sound: that's not held against it", back("phone 2"), "false pane list")
  check("sound: nothing noted then", util.device("phone 2").speaker, nil)
  works = { pane = true }
  check(
    "mic: the same way",
    back("phone 3", audio.MIC) .. tostring(util.device("phone 3").mic) .. tostring(util.device("phone 3").speaker),
    "true paneyesnil"
  )
  join.ways.pane = function() error("oh") end
  join.ways.list = function() on = true; return true end
  check("sound: an error is only that way's", back("phone 4"):match("^%a+"), "true")
  -- Back in the app it connects by itself: the microphone first, the speaker some seconds later.
  local clock, pause = 0, util.pause
  util.pause = function(s) clock = clock + s end
  join.ways.pane = function() tried[#tried + 1] = "pane"; on = true; return true end
  local function alone(mic, speaker, wait, flavor)
    on, clock, tried = false, 0, {}
    audio.connected = function(_, f) return on or clock > (f == audio.MIC and mic or speaker) - 0.01 end
    local ok = join.back(
      {
        session = "session:x", client = "client:x", device = "phone 5", block = "block:x", flavor = flavor, wait = wait,
      }
    )
    return string.format("%s %.1f %s", tostring(ok), clock, table.concat(tried, " "))
  end
  check("sound: there already", alone(0, 0), "true 0.0 ")
  check("sound: by itself, so nothing is tried", alone(1, 2), "true 2.0 ")
  check("sound: on a bad line", alone(1, 6), "true 6.0 ")
  check("sound: it has only just joined", alone(4, 9, 5), "true 9.0 ")
  check("sound: no sign of that", alone(99, 99), "true 1.6 pane")
  check("sound: straight from another tab, where its microphone is still on", alone(0, 99, 0.4), "true 0.4 pane")
  check("sound: it's been waited for already", alone(0, 99, 0), "true 0.0 pane")
  check("sound: the microphone, and then nothing", alone(1, 99), "true 7.0 pane")
  check("mic: it doesn't wait for the speaker", alone(1, 99, nil, audio.MIC), "true 1.0 ")
  util.pause = pause
  for way, f in pairs(was) do join.ways[way] = f end
  audio.connected, util.log = connected, log
end
