-- The strip of buttons, and what the voice pane reads from the terminal.

local t = ...
local check, has, lacks = t.check, t.has, t.lacks
local util = require("roar.util")
local strip = require("roar.pane.strip")
local terminal = require("roar.pane.terminal")
local devices = require("roar.pane.devices")
local switcher = require("roar.pane.switcher")
local view = require("roar.pane.view")
local later = require("roar.pane.later")
local open = require("roar.actions.open")

local idle_state = { playing = false, pos = 1, count = 0 }
local three = strip.layout(80, 2, idle_state)
check("strip: play first", three[1].id, "play")
check("strip: click play", (strip.hit(three, 3, 1) or {}).id, "play")
check("strip: click next", (strip.hit(three, three[2].x + 4, 1) or {}).id, "next")
check("strip: click its second row", (strip.hit(three, 3, 2) or {}).id, "play")
check("strip: click talk", (strip.hit(three, three[3].x, 1) or {}).id, "talk")
check("strip: small", three[3].x + three[3].w <= 40 and strip.layout(166, 10, idle_state)[1].h <= 3, true)
check("strip: click beside them", strip.hit(three, 70, 1), nil)
has("strip: play turns into pause", strip.layout(80, 2, { playing = true, pos = 1, count = 3 })[1].text, "Pause")
check("fit: from ten rows", strip.share(0.2, 10) < 0.1 and strip.share(0.2, 10) > 0.08, true)
has("drawing shows progress", strip.draw(three, 80, 2, { playing = true, pos = 3, count = 12 }), "3/12")
lacks("drawing has none when idle", strip.draw(three, 80, 2, idle_state), "/")
local function typed(...)
  local got = {}
  local read = terminal.reader(function(what, x, y, shift)
    got[#got + 1] = what
      .. " " .. tostring(x) .. (tonumber(y) and (" " .. y) or "")
      .. ((y == true or shift) and (what == "size" and " by itself" or " shift") or "")
  end)
  for _, chunk in ipairs({ ... }) do read(chunk) end
  return table.concat(got, "|")
end
check("input: a click", typed("\27[<0;5;1M\27[<0;5;1m"), "click 5 1")
check("input: a click in pieces", typed("\27[<0;", "5;1", "M"), "click 5 1")
check("input: two at once", typed("\27[<0;5;1M\27[<0;17;2M"), "click 5 1|click 17 2")
check("input: the wheel", typed("\27[<64;5;1M\27[<65;5;1M"), "wheel -1 5|wheel 1 5")
check("input: a drag isn't a click, and letting go isn't anything", typed("\27[<32;5;1M\27[<0;5;1m"), "drag 5 1")
check("input: a click with Shift", typed("\27[<4;5;1M"), "click 5 1 shift")
check("input: keys with Shift", typed("\27[1;2D\27[1;4C\27[1;2B"), "key left shift|key word right shift|key down shift")
check("input: undo, redo, copy and cut", typed("\26\25\3\24"), "key undo|key redo|key copy|key cut")
check("input: size", typed("\27[8;40;46t"), "size 46 40")
check("times: as Rex writes them", devices.time("2026-12-24T02:30:48.491494-05:00"), 1798097448)
check("times: in UTC", devices.time("2024-02-29T23:59:59Z"), 1709251199)
check("times: at the start of a year", devices.time("2027-01-01T00:00:00+01:00"), 1798758000)
check("times: now", math.abs(devices.now() - os.time()) <= 1, true)
check("times: not one", devices.time(nil), nil)
check("input: a new size, as it happens", typed("\27[48;44;53;704;424t"), "pixels 424 704|size 53 44 by itself")
check("input: a size in pixels, when asked", typed("\27[4;704;424t"), "pixels 424 704")
check("input: the theme", typed("\27[?997;2n\27[?997;1n"), "light true|light false")
check(
  "input: keys and letters", typed("\27[A\27[D\27OCok\127\r"),
  "key up|key left|key right|text ok|key backspace|key enter"
)
check("input: by words", typed("\27[1;5D\27[1;3C\27\127\23"), "key word left|key word right|key cut word|key cut word")
check("input: new lines", typed("\n\27\r\27[13;2u"), "key newline|key newline|key newline")
check("input: a letter in two pieces", typed("caf\195", "\169!"), "text caf|text é!")
check("input: a paste, with its lines", typed("\27[200~one\n", "two\27[201~\r"), "text one\ntwo|key enter")
do
  local got = {}
  local read, wait = terminal.reader(function(what, x) got[#got + 1] = what .. " " .. tostring(x) end)
  read("\27")
  check("input: an escape may be the start of something", #got, 0)
  wait()
  check("input: or not", got[1], "key escape")
end
check("input: a click cut in two after its first byte", typed("\27", "[<0;5;1M"), "click 5 1")
check("input: escape, then a click", typed("\27", "\27[<0;5;1M"), "click 5 1")
check("input: a click after something odd", typed("\27]x", "\27[<0;5;1M"):match("click.*"), "click 5 1")

local talking = { playing = false, pos = 1, count = 0,
  talk = {
    busy = true, state = "listening", seconds = 72.4, meter = "0123456777",
    text = "Please run the tests and then push the branch",
  } }
local during = strip.layout(80, 3, talking)
check("talking: cancel, type, send", during[1].id .. during[2].id .. during[3].id, "canceltypesend")
check("talking: send is where talk was", during[3].x, three[3].x)
check(
  "talking: send waits for the microphone", strip.layout(80, 3, { talk = { busy = true, state = "starting" } })[3].off,
  true
)
check("talking: and then it's there", during[3].off, false)
local drawn = strip.draw(during, 80, 3, talking)
has("talking: how long", drawn, "1:12")
has("talking: how loud", drawn, "▁▂▃")
has("talking: the last words", drawn, "branch")
check("talking: no line is too long", (function()
  for _, l in ipairs(strip.tail(talking.talk.text, 20, 9)) do if #l > 20 then return l end end
end)(), nil)
talking.talk = { busy = false, state = "failed", code = "silence", error = "Nothing came in from the system input" }
has("talk failed: says so", strip.draw(strip.layout(80, 3, talking), 80, 3, talking), "Didn't hear anything")
check("talk failed: buttons are back", strip.layout(80, 3, talking)[1].id, "play")
check("a narrow strip leaves the words out",
  strip.draw(strip.layout(40, 3, talking), 40, 3, talking):find("Didn't", 1, true), nil)
check("pressed shows at once", strip.draw(three, 80, 3, { playing = false, pos = 1, count = 0, pressed = "play" })
  ~= strip.draw(three, 80, 3, idle_state), true)
local named = { playing = true, pos = 3, count = 12, name = "docs site" }
local four = strip.layout(80, 3, named)
check("name: beside the buttons", (strip.hit(four, four[3].x + 13, 2) or {}).id, "panes")
check("and one to make the pane bigger", four[5].id, "grow")
has("name: shown", strip.draw(four, 80, 3, named), "docs site")
has("name: with the progress beside it", strip.draw(four, 80, 3, named), "3/12")
check("name: not on a narrow strip", #strip.layout(50, 3, named), 3)
check("name: a long one is cut", #strip.layout(80, 3, { count = 0, pos = 1, name = string.rep("long", 20) }) == 5
  and strip.layout(80, 3, { count = 0, pos = 1, name = string.rep("long", 20) })[4].w <= 18, true)
check(
  "name: not while talking", #strip.layout(80, 3, { name = "docs site", talk = { busy = true, state = "listening" } }),
  3
)

check("tail: the end of it", table.concat(strip.tail("one two three four five six", 9, 2), "|"), "four five|six")
check("tail: a word longer than the line", table.concat(strip.tail("abcdefghij", 4, 9), "|"), "abcd|efgh|ij")
check("tail: wide characters", table.concat(strip.tail("日本語", 4, 9), "|"),
  "日本|語")
check("tail: nothing", #strip.tail("", 10, 2), 0)
local b1, a1 = open.place({ layers = { { kind = "tiled", blocks = { { block_id = "b1", label = "agent" } },
  layout = { block_id = "b1", rect = { 0, 0, 1, 1 } } } } }, "b1")
check("bar goes under a lone pane", tostring(b1) .. " " .. tostring(a1), "nil b1")
local b2, a2, h2 = open.place({ layers = { { kind = "tiled", blocks = { { block_id = "b1", label = "agent" },
  { block_id = "b9", label = "Roar buttons" } }, layout = { split = { split_id = "s1",
    before = { block_id = "b1", rect = { 0, 0, 1, 0.4 } }, after = {
      block_id = "b9", rect = { 0, 0.4, 1, 0.6 },
    } } } } } }, "b1")
check("bar goes under every pane, and is found again", tostring(b2) .. " " .. tostring(a2), "b9 s1")
check("bar knows how tall the pane is", h2, 0.4)

-- What takes a while, done by another process.
do
  local work, got = later.new(), {}
  local function note(name)
    return function(r, err) got[#got + 1] = name .. " " .. (r and "yes" or tostring(err):sub(1, 40)) end
  end
  work:ask("call", "session.list", {}, note("one"))
  work:ask("call", "no.such.thing", {}, note("two"))
  work:ask("call", "session.list", {})
  work:ask("call", "session.list", {}, note("three"))
  check("later: it doesn't wait", #got .. " " .. work:open(), "0 4")
  for _ = 1, 100 do
    if work:open() == 0 then break end
    work:wait(0.05)
  end
  check(
    "later: the answers, in order", #got .. " " .. tostring(got[1]) .. " " .. tostring(got[3]), "3 one yes three yes"
  )
  has("later: and what went wrong", got[2] or "", "two ")
  work:stop()
  check("later: nothing is left open", work:open(), 0)

  local took
  work:ask("call", "session.list", {}, function(_, _, seconds) took = seconds end)
  for _ = 1, 100 do
    if work:open() == 0 then break end
    work:wait(0.05)
  end
  check("later: and how long it took", type(took) == "number" and took >= 0 and took < 5, true)
  local patience, answers = later.PATIENCE, {}
  later.PATIENCE = 0
  work:ask("call", "session.list", {}, function() error("on purpose") end)
  work:ask("call", "session.list", {}, function(_, err) answers[#answers + 1] = err end)
  work:rest()
  later.PATIENCE = patience
  check("later: what never answers is given up", work:open() .. " " .. tostring(answers[1]), "0 no answer")
  work:ask("call", "session.list", {}, function(r) answers[#answers + 1] = r and "yes" end)
  for _ = 1, 100 do
    if work:open() == 0 then break end
    work:wait(0.05)
  end
  check("later: and the next one is answered", answers[2], "yes")

  local idle = later.IDLE
  later.IDLE = -1
  work:will("no.such.thing", {})
  work:rest()
  check("later: with a last thing to do it stays", pcall(work.wait, work, 0.05) and work:running(), true)
  work:will(nil)
  work:rest()
  check("later: without one it ends", work:running(), false)
  later.IDLE = idle
end

-- What the voice pane has until there are pictures in it.
do
  local lines = view.quiet(53, 27, "contrib")
  check("quiet: as high as the pane", #lines, 27)
  has("quiet: the name", lines[2], "contrib")
  check("quiet: and nothing else", (table.concat(lines):gsub("\27%[[%d;]*m", ""):gsub("%s", "")), "contrib")
end

-- The list of agents, when a newer one comes while it's open.
do
  local function item(id, detail) return { id = id, detail = detail } end
  local out = switcher.merged({ item("a"), item("b"), item("c") }, { item("d"), item("c", "new"), item("a") })
  local ids = {}
  for i, one in ipairs(out) do ids[i] = one.id .. (one.detail or "") end
  check("list: nothing moves under a finger", table.concat(ids, " "), "a cnew d")
end

-- An empty list is an object in JSON, which paint.js can't go through: so there's always something.
do
  local drawn = require("roar.pane.drawn")
  local things = {}
  local text = "| | |\n|---|---|\n| a | |\n\n- \n- b"
  drawn.make.say({ n = 1, text = text }, nil, {}, function(t) things[#things + 1] = t end)
  local empty = 0
  for _, t in ipairs(things) do
    for _, runs in ipairs(t.cells or { t.r }) do
      if #runs == 0 then empty = empty + 1 end
    end
  end
  check("drawn: no part of a message is an empty list", #things > 2 and empty, 0)
end

-- Until the first picture is there the pane has only its name. When that takes too long it's text,
-- from the same conversation, and while nobody looks it isn't late.
do
  local put, nothing = {}, function() end
  local pane = {
    id = "test", cols = 80, rows = 30, pixels = { w = 1600, h = 1200 }, ticks = 0, settled = true, size = {},
    target = "block:a", waits = {}, box = require("roar.pane.box").new(), seen = true, wrote_at = 0,
    put = function(_, ...) put[#put + 1] = table.concat({ ... }) end, roomy = function() return true end,
    devices = { at = {}, watched = function(self) return self.here end, is_loading = nothing, here = true },
    buttons = { let_go = nothing }, sound = { offer_window = nothing, covers = nothing },
    keyboard = { composes = nothing }, reply = { fill = nothing, said = {} },
    switcher = { look = nothing, beside = nothing, others = {}, name = "contrib" },
  }
  pane.conversation = require("roar.pane.conversation").new(pane)
  pane.conversation.follow = nothing
  pane.conversation.feed = {
    v = 1, path = "/a.jsonl", earlier = function() return false end,
    items = { { kind = "say", n = 1, v = "1", id = "a", text = "Hello there" } },
  }
  pane.pictures = require("roar.pane.pictures").new(pane)
  pane.pictures.draw = function(self) self.begun = self.begun or pane.ticks end -- and it never gets there
  pane.view = view.new(pane)
  pane.view.themed_at, pane.view.colors = os.time(), require("roar.pane.cells").colors()

  local function shows(ticks, here)
    pane.ticks, pane.devices.here, put = ticks, here, {}
    pane.view.written = {}
    local fine, why = pcall(pane.view.show, pane.view)
    local out = table.concat(put)
    return not fine and why or out:find("Hello there", 1, true) and "text" or out:find("contrib", 1, true) and "name"
  end
  -- Wheel steps that come fast are shown together, but the first one at once.
  do
    local after, timers, shown = rex.after, {}, 0
    rex.after = function(_, f) timers[#timers + 1] = f end
    local laid, show = pane.view.laid, pane.show
    pane.view.laid = { chat = true, from = 50, last = 90, view = 20, height = 110 }
    pane.show = function() shown = shown + 1 end
    local talk = pane.conversation
    for _ = 1, 5 do talk:scroll(-3) end
    local at_once = shown
    for _ = 1, 4 do
      local all = timers
      timers = {}
      for _, f in ipairs(all) do f() end
    end
    check("scroll: at once, and the others together", at_once .. " " .. shown .. " " .. tostring(talk.top), "1 2 35")
    rex.after, pane.view.laid, pane.show, talk.top = after, laid, show, nil
  end
  if util.mac then
    check("no picture yet: only the name", shows(1, true), "name")
    check("no picture for long: the conversation as text", shows(40, true), "text")
    check("no picture, and nobody looks: only the name", shows(400, false), "name")
    check("no picture, back again: it isn't late yet", shows(401, true), "name")
  end
end
