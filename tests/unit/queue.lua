-- The queue, and what may take the place of what in it.

local t = ...
local check = t.check
local queue = require("roar.speech.queue")
local render = require("roar.speech.render")
local indicator = require("roar.speech.indicator")
local agents = require("roar.agents")
local read = require("roar.actions.read")
local reading = require("roar.reading")
local util = require("roar.util")

-- Ready to be looked at, and what may take the place of what.
require("roar.speech.indicator").enabled = false
local on_paper = { page = true, renderer = "paper" } -- so that nothing is heard
require("roar.speech.render").engines.paper = {
  name = "paper", argv = function() return {} end, to_file = function() return { "true" } end,
}
local reading_for, replies = reading.of, {}
reading.of = function(block) return replies[block] end
local function reply(text, prompt)
  return { text, start = 1, key = text, prompt = prompt, marker = { key = "t:" .. text, id = "1" } }
end
replies.a, replies.b = reply("From a.", "Go on"), reply("From b.", "And you?")
local went_on, answered = agents.went_on, false
agents.went_on = function() return answered end
check("ready: in view", read.ready("a", {}).ok, true)
check("ready: with what you had asked", queue.status().prompt, "Go on")
check("ready: Play begins there", queue.paused("a"), true)
check(
  "ready: since when, the way agents write it", (queue.paused_since() or ""):gsub("%d", "0"),
  "0000-00-00T00:00:00.000Z"
)
check("ready: it hasn't been heard", (queue.unheard() or {}).key, "t:From a.")
check("ready: another one takes its place", read.ready("b", {}).ok and queue.sections()[1], "From b.")
queue.play(replies.b, on_paper, "From b.", { block = "b", prompt = "And you?" }, 1)
check("played: not only ready any more", queue.unheard(), nil)
util.write(queue.dir() .. "/paused", "1") -- as Pause leaves it
replies.b = reply("More from b.", "And you?")
check("in the middle of it, the next one waits", read.ready("b", {}).busy, true)
check("so does another pane's", read.ready("a", {}).busy, true)
check("unless you went there", read.ready("a", {}, true).ok and queue.sections()[1], "From a.")
queue.play(replies.b, on_paper, "More from b.", { block = "b", prompt = "And you?" }, 1)
util.write(queue.dir() .. "/paused", "1")
replies.b, answered = reply("The answer.", "Do that"), true
check("or it has answered you since", read.ready("b", {}).ok and queue.sections()[1], "The answer.")
answered = false
local function go_back()
  queue.ready({ "An older one." }, "older", { block = "b", turn = { id = "1", later = true } }, 1)
end
go_back()
replies.b = reply("The newest.", "Go on")
check(
  "an older one you went back to stays", tostring(read.ready("b", {}).busy) .. queue.sections()[1], "trueAn older one."
)
check(
  "also when it's asked for by the pane",
  tostring(read.read({}, nil, { block = "b", ready = true }).busy) .. queue.sections()[1], "trueAn older one."
)
check(
  "unless you want the newest", read.read({}, nil, { block = "b", ready = "newest" }).ok and queue.sections()[1],
  "The newest."
)
go_back()
check("or come from another pane", read.ready("b", {}, true).ok and queue.sections()[1], "The newest.")
go_back()
answered = true
check("or it has answered you since you went back", read.ready("b", {}).ok and queue.sections()[1], "The newest.")
go_back()
check("another pane's takes its place", read.ready("a", {}).ok and queue.sections()[1], "From a.")
do
  local time, asked = rex.time, os.date("!%Y-%m-%dT%H:%M:%S.998Z")
  rex.time = nil -- before Rex 1.1
  go_back()
  check("with only whole seconds, what you asked in the same one was before", queue.paused_since() > asked, true)
  rex.time = time
end
agents.went_on = went_on
queue.append({ "New." }, on_paper, { block = "b" })
check("auto-read doesn't wait for what's only ready", queue.sections()[1], "New.")
queue.stop()
check("stopped: nothing left", queue.status().prompt, nil)

-- The queue is files, and it takes a moment until they're all another reading's.
do
  local d, seen = queue.dir(), {}
  check("whole: nothing is queued", tostring(queue.whole().reading) .. queue.whole().count, "nil0")
  local write = util.write
  util.write = function(path, s) -- as another process sees it before each of them
    if path:find(d, 1, true) then seen[#seen + 1] = queue.whole() or false end
    return write(path, s)
  end
  queue.ready({ "One.", "Two." }, "k", { block = "b", prompt = "Go on", turn = { id = "7" } }, 2, {})
  local first = queue.whole()
  queue.ready({ "Else." }, "k2", { block = "b" }, 1)
  util.write = write
  local empty, half, old = 0, 0, 0
  for _, st in ipairs(seen) do
    if st and not st.reading then empty = empty + 1
    elseif st and st.reading ~= first.reading then half = half + 1
    elseif st then old = old + (
      st.count == 2 and st.pos == 2 and st.block == "b" and st.turn.id == "7" and st.prompt == "Go on" and 1 or -100
    ) end
  end
  check("whole: it's looked at often enough", #seen > 10, true)
  check("whole: empty only before the first", empty, 1)
  check("whole: the one before, to the last", old, 1)
  check("whole: and never half of one", half, 0)
  check("whole: then the new one", queue.whole().reading ~= first.reading and queue.whole().count, 1)
  util.write(d .. "/reading", "since " .. os.time())
  check("whole: not while it's being replaced", queue.whole(), nil)
  util.write(d .. "/reading", "since " .. os.time() - 60)
  check("whole: whoever did that is gone", queue.whole().reading, nil)
  queue.stop()
  check("whole: stopped", tostring(queue.whole().reading) .. queue.whole().count, "nil0")
end

-- Where a reading stopped, and what happens while the device it plays on is gone.
do
  local d = queue.dir()
  local turn = { id = "7" }
  queue.play({ "One.", "Two." }, on_paper, "k", { block = "b", turn = turn }, 1)
  queue.keep_place(2, 4.5)
  check("place: not for another section", queue.place(1), 0)
  queue.keep_place(2, 4.5)
  check("place: where it stopped", queue.place(2), 4.5)
  check("place: once", queue.place(2), 0)
  queue.keep_place(1, 3)
  queue.play({ "Else." }, on_paper, "k2", { block = "b", turn = turn }, 1)
  check("place: not in another reading", queue.place(1), 0)
  queue.play({ "One.", "Two." }, on_paper, "k", { block = "b", turn = turn }, 1)
  local mine = util.read(d .. "/gen")
  util.write(d .. "/alive", mine .. " " .. os.time())
  queue.away()
  check("away: that's paused", tostring(queue.paused("b")) .. tostring(queue.playing()), "truefalse")
  check("away: by the same player still", util.read(d .. "/gen"), mine)
  queue.back()
  check("back: not any more", queue.paused("b"), false)
  queue.away()
  queue.pause()
  check(
    "away, and Pause: then it doesn't go on by itself",
    tostring(util.exists(d .. "/away")) .. tostring(util.read(d .. "/gen") ~= mine) .. tostring(queue.paused("b")),
    "falsetruetrue"
  )

  -- More of the reply that's being read.
  local same, more = queue.grow({ "One.", "Two.", "Three." }, "k+", { block = "b", turn = turn })
  check("more: it's added", tostring(same) .. tostring(more) .. #queue.sections(), "truetrue3")
  same, more = queue.grow({ "One.", "Two.", "Three." }, "k+", { block = "b", turn = turn })
  check("more: nothing new", tostring(same) .. tostring(more), "truefalse")
  check(
    "more: not when it's changed",
    queue.grow({ "One!", "Two.", "Three.", "Four." }, "k", { block = "b", turn = turn }), false
  )
  check(
    "more: nor from another turn",
    queue.grow({ "One.", "Two.", "Three.", "Four." }, "k", { block = "b", turn = { id = "8" } }), false
  )
  check(
    "more: nor from another pane",
    queue.grow({ "One.", "Two.", "Three.", "Four." }, "k", { block = "c", turn = turn }), false
  )
  check("more: so it's as it was", #queue.sections(), 3)
  queue.stop()
end
