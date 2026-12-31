-- Roar as a phone uses it, without a phone: run by tests/e2e.sh.
--
--   rex do ./tests/phone.lua session=ID block=ID device="BlackHole 2ch" [mic=true]
--
-- Only what Rex would say about the phone is made up: that an app on another
-- device asks, whether it connects its speaker and mic, and what its owner
-- picks. The device stands in for Rex Speaker and Rex Microphone, so the
-- sound, the recording, whisper and the typing into the pane are real.
-- mic=true includes Talk through the mic (needs scripts/get-whisper.sh).

local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/tests/[^/]+$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local real, a = rex, rex.args or {}
local AUDIO = "com.superlogical.audio"
local phone = {}    -- what the phone does; set per test
local shown = {}    -- the prompts it was shown
local started = os.time()

local function status(kind)
  local p = phone[kind]
  if not p then return nil end
  -- Like the real one, it connects a moment after a program uses the device.
  p.asked = p.asked or os.time()
  local streaming = p.connects ~= nil and os.time() - p.asked >= p.connects
  return { ready = true, device = a.device, source = { client_id = "client:phone", streaming = streaming } }
end

_G.rex = setmetatable({
  call = function(method, args)
    if method == "client.inspect" then
      if phone.leaves and os.time() - started >= phone.leaves then return nil, "not found (status=404)" end
      return {
        client = {
          info = { kind = "app", platform = "ios", label = "phone" }, principal = { transport = "tailscale" },
        },
        actions = phone.opens and { { name = "client.url.open" } } or {},
      }
    end
    local r, err = real.call(method, args)
    if method == "session.list_blocks" and r then
      for _, kind in ipairs({ "speaker", "microphone" }) do
        if phone[kind] then
          r.blocks[#r.blocks + 1] = { block_id = kind, flavor = AUDIO .. "." .. kind }
        end
      end
    end
    return r, err
  end,
  block = setmetatable({
    call = function(creator, method, args)
      if creator == AUDIO then return status(args.block_id) end
      return real.block.call(creator, method, args)
    end,
  }, { __index = real.block }),
  client = setmetatable({
    queue = function(name, args) phone.opens[#phone.opens + 1] = { name = name, url = args.url } end,
  }, { __index = real.client }),
  ui = {
    pick = function(o)
      shown[#shown + 1] = o
      if phone.picks then return phone.picks(o) end
    end,
    input = function(o)
      shown[#shown + 1] = o
      return phone.types
    end,
  },
}, { __index = real })

-- Talk runs in a process of its own, which needs the same make-believe: this file again, with id=ID.
if a.id then
  phone.microphone, phone.leaves = { connects = tonumber(a.connects) }, tonumber(a.leaves)
  require("roar.talk.session").run(a)
  return
end

local util = require("roar.util")
local spawn, leaves = util.spawn, nil
util.spawn = function(script, ...)
  if script ~= "talk" then return spawn(script, ...) end
  return real.exec.start({ util.rex_bin(), "do", src, "device=" .. a.device,
    "connects=" .. tostring((phone.microphone or {}).connects), "leaves=" .. tostring(leaves), ... }, { detach = true })
end
local queue = require("roar.speech.queue")
local listen = require("roar.talk.listen")
require("roar.speech.audio").DRIVER = "/nowhere" -- the same with and without it on this Mac
require("roar").setup { keys = false, device = a.device, mic = a.device }
local reader = require("roar.actions.read")
local talking = require("roar.actions.talk")
local auto = require("roar.actions.auto")
local skip = require("roar.actions.skip")
local ctx = { client_id = "client:phone", session_id = a.session, block_id = a.block }

local out = {}
local function check(name, good, got)
  out[#out + 1] = (good and "PASS  " or "FAIL  ")
    .. name .. (good and "" or ("\n      got " .. rex.json.encode(got or "nothing")))
end
local function rows(o)
  local t = {}
  for _, i in ipairs((o or {}).items or {}) do t[#t + 1] = i.title .. " / " .. (i.subtitle or "") end
  return table.concat(t, "\n")
end
local function reset(p) phone, shown = p, {} end

-- No speaker or mic: say what to turn on, and offer the keyboard's dictation.
reset { types = "typed on the phone" }
local r = reader.read(ctx, "screen")
check("phone, nothing on: no sound elsewhere", r.ok == false and not queue.playing(), r)
check(
  "phone, nothing on: the rows say what to do", rows(shown[1]):find("Turn on Rex Microphone on the Mac", 1, true),
  shown
)
r = talking.talk(ctx, { enter = false })
check("phone, nothing on: talk is a text box", r.ok and r.how == "keyboard", r)
shown = {}
auto.toggle(ctx)
check(
  "phone, nothing on: auto-read says where it plays",
  rows(shown[1]):find("on the server's computer, not here", 1, true), shown
)
shown = {}
auto.toggle(ctx)
check(
  "phone, nothing on: auto-read off says so", #shown == 1 and rows(shown[1]):find("Auto-read is off", 1, true), shown
)

-- The buttons can't open a message or a text box from where they run: they're
-- told instead, and nothing is shown.
shown = {}
local pressed = { client_id = ctx.client_id, session_id = a.session, block_id = a.block, buttons = true }
r = reader.read(pressed, "screen", { buttons = true })
check("phone's buttons, nothing on: play is told", r.ok == false and r.no_sound == true and #shown == 0, { r, shown })
r = talking.talk(pressed, { buttons = true })
check("phone's buttons, nothing on: talk is told", r.ok == false and r.keyboard == true and #shown == 0, { r, shown })
r = talking.talk(ctx, { keyboard = true, enter = false })
check("phone's buttons: and ask for the text box", r.ok and r.how == "keyboard" and #shown == 1, { r, shown })

-- A speaker that connects once something plays.
reset { speaker = { connects = 1 } }
r = reader.read(ctx, "screen")
check("phone's speaker: reads into it", r.ok and r.played_on == "speaker" and queue.playing(), r)
local spec = util.read_json(queue.dir() .. "/speak.json") or {}
check("phone's speaker: kept open between sections", (spec.hush or {})[3] == a.device or not util.mac, spec)
skip.stop(ctx)

-- One that never does: a message, and nothing read to an empty room.
reset { speaker = {} }
r = reader.read(ctx, "screen")
check("phone's speaker never connects: says so", r.ok == false and #shown == 1 and not queue.playing(), { r, shown })

-- A phone that opens links, as Rex on one does: the page. curl is its browser.
reset { opens = {} }
r = reader.read(ctx, "screen")
check("phone that opens links: reads on the page", r.ok and r.played_on == "page" and #shown == 0, { r, shown })
local opened = phone.opens[1] or {}
check("the phone is told to open it", #phone.opens == 1 and opened.name == "client.url.open", phone.opens)
local address = (opened.url or ""):match("^(http://localhost:%d+/%x+/)%?on=phone&door=1$") or "http://localhost:1/"
local function ask(what, body)
  local argv = { "curl", "-s", "-m", "20", address .. what }
  if body then
    argv[#argv + 1], argv[#argv + 2] = "--data-binary", type(body) == "string" and body or rex.json.encode(body)
  end
  return (rex.exec(argv) or {}).stdout or ""
end
local tab = "first" -- each page has a name of its own
local function press(what, more)
  local o = { what = what }
  for k, v in pairs(more or {}) do o[k] = v end
  return rex.json.decode(ask("do?p=" .. tab .. "&on=phone&ready=1", o)) or {}
end
check("the page is there", ask(""):find('id="text"', 1, true), ask(""):sub(1, 200))
check(
  "through a door that tries its own name",
  ask("?door=1"):find("roar.localhost", 1, true) and ask("knock"):find("^<svg"), ask("?door=1"):sub(1, 200)
)
check(
  "nothing without its secret",
  (rex.exec({ "curl", "-s", (address:gsub("%x+/$", "0/")) }) or {}).stdout == "Nothing here\n"
)
press("hello", { agent = "curl" })
local state = rex.json.decode(ask("state?p=" .. tab .. "&on=phone&v=0")) or {}
check(
  "it's told what to read", state.play and state.here and state.pos == 1 and #(state.texts or {}) == state.count, state
)
local clip = ask("clip/" .. tostring(state.reading) .. "/1.1")
check("it gets the sound", #clip > 2000 and (clip:sub(5, 8) == "ftyp" or clip:sub(1, 4) == "RIFF"), #clip)
press("at", { reading = state.reading, pos = 1, on = true })
check("then it's what plays", queue.playing() and select(2, queue.playing()) == true, queue.status())
r = reader.read(ctx)
check("Play on the phone pauses it", r.paused and #phone.opens == 1 and not queue.playing(), { r, phone.opens })
press("play")
state = rex.json.decode(ask("state?p=" .. tab .. "&on=phone&v=0")) or {}
check("Play on the page goes on", state.play == true, state)
local icon = ask("icon")
check(
  "the icon picked for Rex", icon:find("^data:image/jpeg;base64,") ~= nil or not util.exists("/Applications/Rex.app"),
  icon:sub(1, 60)
)
local pick = rex.exec({ "defaults", "read", "com.superlogical.rex", "Workspace.appIcon" }).stdout or ""
local logo = util.read(util.root() .. "/roar.svg")
local own = util.read(util.root() .. "/roar-" .. pick:match("%w*") .. ".svg")
check("its logo, in that icon's colors", ask("roar.svg") == (own or logo), ask("roar.svg"))

-- Its box: what's typed there goes into the pane, once, but not into a menu there.
local TERMINAL = "com.superlogical.terminal"
local function pane(method, args)
  args.block_id, args.session_id = a.block, a.session
  return real.block.call(TERMINAL, method, args) or {}
end
local function times(text) return select(2, (pane("format", { format = "text" }).content or ""):gsub(text, "")) end
press("words", { text = "typed in the window", block = a.block, id = 1 })
press("words", { text = "typed in the window", block = a.block, id = 1 }) -- as when the answer to it got lost
util.pause(0.5)
-- cat repeats it
check(
  "what's typed on the page goes into the pane, once", times("typed in the window") == 2, times("typed in the window")
)
pane("write", { data = "\27]7501;state=blocked:kind=permission:msg=QWxsb3cgaXQ/\27\\\r" }) -- cat says so to Rex
util.pause(0.5)
state = rex.json.decode(ask("state?p=" .. tab .. "&on=phone&v=0")) or {}
check("it says when the pane asks something", state.asks == "Allow it?", state)
r = press("words", { text = "sure", block = a.block, id = 2 })
util.pause(0.5)
check("and types nothing into a menu", tostring(r.error):find("Allow it?", 1, true) and times("sure") == 0, r)
pane("write", { data = "\27]7501;state=clear\27\\\r" })

press("bye")
state = queue.status()
check("a page that's closed leaves it paused", not state.playing and util.exists(queue.dir() .. "/paused"), state)
press("at", { reading = 1, pos = 1, on = true }) -- sent before it closed, in after
phone.opens = {}
reader.read(ctx)
check("Play then opens it again", #phone.opens == 1, phone.opens)
tab = "second"
press("hello", { agent = "curl" }) -- so that it's known to have opened
press("bye")
skip.stop(ctx)

-- The page by itself, in a window of its own.
reset { opens = {} }
r = reader.window(ctx)
check(
  "its own window opens", r.ok and #phone.opens == 1 and not (phone.opens[1].url or ""):find("talk=1", 1, true),
  { r, phone.opens }
)
tab = "window"
press("hello", { agent = "curl" })
state = rex.json.decode(ask("state?p=" .. tab .. "&on=phone&v=0")) or {}
check(
  "with the text to read, and nothing playing",
  state.play == false and #(state.texts or {}) > 0 and not queue.playing(), state
)
check("where Play begins", queue.paused(a.block) and queue.unheard() ~= nil, queue.status())
press("bye")
skip.stop(ctx)

-- What works here.
reset { speaker = { connects = 0 }, microphone = { connects = 0 } }
r = require("roar.actions.check").check(ctx)
check("what works here, all on", r.reads_on == "speaker" and #shown == 1, r)

if a.mic then
  -- The mic connects two seconds after the recorder starts. Then someone
  -- speaks, a reply comes in to be read aloud, and they pick Send.
  local said = "Please run the unit tests, then push the branch."
  reset { microphone = { connects = 2 }, speaker = { connects = 0 }, picks = function(o)
    if not rows(o):find("Listening", 1, true) then return nil end
    reader.read(ctx, "screen")
    phone.held = queue.status().count > 0 and not queue.playing()
    rex.exec({ "say", "-a", a.device, said })
    return "send"
  end }
  r = talking.talk(ctx, {})
  check("phone's mic: hears what was said", r.ok and (r.heard or ""):lower():find("unit tests", 1, true), r)
  check("phone's mic: turned into text here", r.how == "whisper" and r.sent == true, r)
  check("nothing is read aloud while it listens", phone.held, queue.status())
  check("what came in meanwhile is read after", queue.playing(), queue.status())
  local left = util.exists(util.state_dir("talk") .. "/talk.wav") or util.exists(util.state_dir("talk") .. "/part.wav")
  check("the recording is deleted", not left, left)
  skip.stop(ctx)

  -- The phone locks while someone talks with the buttons: its mic goes off, and
  -- what was said waits there.
  local talk = require("roar.talk")
  local function wait(seconds, done)
    for _ = 1, seconds * 5 do
      local st = talk.status() or {}
      if done(st) then return st end
      rex.sleep(0.2)
    end
    return talk.status() or {}
  end
  reset { microphone = { connects = 0 } }
  leaves = 7
  r = talking.talk(pressed, { buttons = true })
  wait(8, function(st) return st.state == "listening" end)
  rex.exec({ "say", "-a", a.device, "Yellow submarine." })
  local st = wait(12, function(st) return st.state == "full" end)
  check("phone locks: its mic goes off", st.state == "full" and st.id == r.id, st)
  talk.order("type")
  st = wait(60, function(st) return not st.busy end)
  check(
    "phone locks: what was said can still be sent", st.state == "done" and st.text:lower():find("submarine", 1, true),
    st
  )
  leaves = nil

  -- The page has the phone's own mic. curl sends what `say` wrote to a file.
  reset { opens = {} }
  r = talking.talk(ctx, {})
  opened = phone.opens[1] or {}
  check(
    "phone that opens links: Talk opens the page",
    r.ok and (opened.url or ""):find("&talk=1", 1, true) and #shown == 0, { r, shown }
  )
  address = (opened.url or ""):match("^(http://localhost:%d+/%x+/)") or address
  local file, piece = util.state_dir() .. "/said.wav", util.state_dir() .. "/piece"
  rex.exec({ "say", "-o", file, "--data-format=LEI16@16000", said })
  local sound = util.read(file) or ""
  sound = sound:sub((listen.wav_start(sound) or 0) + 1)
  tab = "third"
  press("hello", { agent = "curl" })
  local id = press("talk").id
  for from = 1, #sound, 32000 do
    util.write(piece, sound:sub(from, from + 31999))
    ask("mic?p=" .. tab .. "&on=phone&talk=" .. tostring(id), "@" .. piece)
  end
  press("send", { before = "Typed first." })
  st = wait(60, function(st) return not st.busy end)
  check("the page's mic: hears what was said", st.id == id and st.state == "done" and st.sent
    and (st.text or ""):lower():find("unit tests", 1, true), st)
  util.pause(0.5)
  check(
    "the page's mic: what was typed first goes with it", times("Typed first%. Please run") >= 1, times("Typed first")
  )
  local before = times("Please")
  util.pause(7) -- until its last news is gone
  id = press("talk").id
  for from = 1, #sound, 32000 do
    util.write(piece, sound:sub(from, from + 31999))
    ask("mic?p=" .. tab .. "&on=phone&talk=" .. tostring(id), "@" .. piece)
  end
  press("keep")
  st = wait(60, function(st) return not st.busy end)
  check("the page's mic: only written down, to go over first", st.id == id and st.kept
    and (st.text or ""):lower():find("unit tests", 1, true) and times("Please") == before, st)
  os.remove(file)
  os.remove(piece)
  press("bye")

  -- A mic that never connects: the keyboard instead, and no silence typed.
  reset { microphone = {}, types = "typed on the phone" }
  r = talking.talk(ctx, { enter = false })
  check("phone's mic never connects: a text box", r.ok and r.how == "keyboard", r)
end

print(table.concat(out, "\n"))
