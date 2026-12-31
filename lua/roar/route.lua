-- Where the sound comes out, and which microphone it comes in from: those of the device that
-- asked. A phone and the Mac beside it can be in the same pane at once.

local util = require("roar.util")
local settings = require("roar.settings")
local audio = require("roar.speech.audio")
local join = require("roar.speech.join")
local clips = require("roar.speech.clips")
local render = require("roar.speech.render")
local window = require("roar.window")

local M = {}

-- What a Rex app can be asked to do. None can speak yet: this is the hook for when Rex adds that.
local SPEAK = { "client.speak", "client.audio.speak" }
local STOP = { "client.speak.stop", "client.audio.stop" }
M.OPEN = { "client.url.open" }

-- Connected in one of these ways, the app is on the server's own machine.
M.LOCAL = { unix = true, pipe = true, npipe = true, named_pipe = true }

-- Who asks -------------------------------------------------------------------------

-- What Rex knows about the device or command that asked, or nil.
function M.asker(ctx)
  return ctx and ctx.client_id and rex.call("client.inspect", { client_id = ctx.client_id }) or nil
end

local function info(inspect) return (inspect and inspect.client or {}).info or {} end
local function transport(inspect) return ((inspect and inspect.client or {}).principal or {}).transport or "" end

-- What Rex calls the device, and which system it has.
function M.device(ctx) return info(M.asker(ctx)).label or "" end
function M.platform(ctx) return info(M.asker(ctx)).platform end

-- The first of these actions that a device offers.
function M.offers(inspect, names)
  local have = {}
  for _, action in ipairs(inspect and inspect.actions or {}) do have[action.name] = true end
  for _, name in ipairs(names) do
    if have[name] then return name end
  end
end

-- Is there no person? A command-line client (rex do, the auto-read watcher) has no screen or
-- speakers of its own.
function M.is_script(client_id, inspect) return not client_id or info(inspect).kind == "cli" end

-- Sound ----------------------------------------------------------------------------

-- The decision, from what Rex reports: `inspect` is client.inspect's answer for the asking app,
-- `speaker` the session's speaker status, and `page` how the window is on that device:
-- { ready = it's open and may speak, missing = why there can't be one }.
--
--   "client"   the device's app can speak: the text is queued to it. With the action to use, and
--              the one to stop it.
--   "server"   the device is this computer, so speaking here is speaking on that device.
--   "speaker"  the device listens to the session's speaker (Rex Speaker, Rex 1.1+): the speech
--              plays into that, and Rex streams it there. With the name of its output.
--   "page"     the device can show the window, which plays the speech. Nothing to set up.
--   nil        there's no way to play on it, and why.
--
-- A script counts as this computer, unless a device has the window open or listens to the
-- session's speaker: then auto-read follows you to it.
function M.decide(client_id, inspect, speaker, page)
  local owner = speaker and speaker.source and speaker.source.client_id
  local output = speaker and speaker.device or audio.SPEAKER_DEVICE
  page = page or { missing = "no page" }
  if M.is_script(client_id, inspect) then
    if page.ready then return "page" end
    if owner and speaker.ready then return "speaker", output end
    return "server"
  end
  if not inspect then return "server" end
  local speak = M.offers(inspect, SPEAK)
  if speak then return "client", speak, M.offers(inspect, STOP) end
  if M.LOCAL[transport(inspect)] then return "server" end
  -- Every app connected to the server is one of your devices, so a speaker that's ready plays to
  -- you, whichever of them holds it.
  if speaker and speaker.ready then return "speaker", output end
  local missing = page.missing
  if not M.offers(inspect, M.OPEN) then missing = "The Rex on this device is too old for it" end
  if not missing then return "page" end
  local problem = speaker and speaker.problems and speaker.problems[1]
  return nil, problem and problem.message or missing
end

-- The same, asking Rex. The fourth value is true when a person asked, not a script. `no_speaker`
-- leaves Rex Speaker out of it.
function M.sound(client_id, session, no_speaker)
  local inspect = M.asker({ client_id = client_id })
  local person = inspect ~= nil and not M.is_script(client_id, inspect)
  local here = person and M.LOCAL[transport(inspect)]
  local s = settings.get()
  local speaker
  if not here and not no_speaker and s.speaker ~= false then
    local ok, status = pcall(audio.status, session, audio.SPEAKER)
    if ok then speaker = status end
  end
  local page = {}
  if person and not here then
    page.missing = window.missing((render.engine(s)))
  elseif not person then
    page.ready = (window.status() or {}).ready
  end
  local where, detail, extra = M.decide(client_id, inspect, speaker, page)
  return where, detail, extra, person
end

-- The places the play queue can play.
M.PLAYS = { server = true, speaker = true, page = true }

-- A device may connect its end of the speaker only once a program here uses it. Wait up to
-- `seconds` for its sound to flow.
local function connected(session, seconds)
  local waited = 0
  while not audio.connected(session, audio.SPEAKER) do
    if waited >= seconds then return false end
    util.pause(0.2)
    waited = waited + 0.2
  end
  return true
end

-- Does the device that asks play what goes into Rex Speaker? One may connect only when something
-- starts to play, so on a Mac play silence until it does; otherwise the first words would be lost.
-- On Linux, Rex Speaker becomes the output once a device is connected, so there it has to be
-- already. A phone that lets go of it between tabs is made to take it again, see join.lua.
-- `name` is the device's, "" for a script, and `output` Rex Speaker's.
local failed = {} -- [name] = when all of that didn't help
local function speaker_opens(session, output, name, ctx)
  if connected(session, 0) then return true end
  local ago = os.time() - (failed[name] or 0)
  if not util.mac or ago < 10 or util.device(name).speaker == "no" then return false end
  rex.exec.start(render.engines.macos.hush(output, 15), { stdout = false, stderr = false, detach = true })
  local ok
  if name == "" then
    ok = connected(session, ago < 1800 and 1 or 4)
  else
    local pane = ctx.from or ctx.block_id
    if pane then
      ok = join.back({ session = session, client = ctx.client_id, device = name, block = pane, wait = ctx.wait })
    else
      ok = connected(session, join.SOON)
    end
    if not ok and not util.device(name).speaker then util.note_device(name, { speaker = "no" }) end
  end
  failed[name] = not ok and os.time() or nil
  if not ok then util.log("info", name .. " didn't connect to " .. output) end
  return ok
end

-- Where you last had something read: "server", "speaker" or "page".
local function listened(where)
  if util.recall("listener").where ~= where then util.keep("listener", { where = where }) end
end

local PATIENCE = 1800 -- seconds for which auto-read's replies start by themselves once a phone is back

-- Has anybody touched this computer in the last two minutes? Only a Mac says.
function M.somebody_here()
  local seconds = util.idle()
  return not seconds or seconds < 120
end

-- With which voice Play would read, for what's made before it's pressed.
function M.tell_clips(s) clips.tell(s, (render.engine(s) or {}).clips ~= nil) end

-- Read into Rex Speaker. Linux makes that the default output while someone listens, so only macOS
-- names it.
local function into_speaker(s, output, session) s.device, s.streaming, s.listener = output, true, session end

-- The settings to play with for whoever asks, and where: as decide() says. The last value is for
-- when a page plays it on the asking device: { on = its name, before = window.on(it) }.
--
-- A device that has played Rex Speaker has its sound there, also when it lets go of that for a
-- moment: no window opens on it, unless you ask for one, which is ctx.window.
--
-- `auto` is for auto-read. When you last listened on a phone, which isn't there now, and nobody is
-- at this computer, it has nobody to read to here. What's new waits for the phone then: in the
-- queue if that plays Rex Speaker, or else as unheard, which is nil, audio.NOBODY.
function M.playback(ctx, session, auto)
  ctx = ctx or {}
  local s = settings.get()
  M.tell_clips(s)
  session = ctx.at or session or ctx.session_id
  if ctx.page then -- it's the page that asks
    s.page = true
    listened("page")
    return s, "page"
  end

  local where, detail, extra, person = M.sound(ctx.client_id, session, ctx.window)
  if where == "speaker" then
    local name = person and M.device(ctx) or ""
    if speaker_opens(session, detail, name, ctx) then
      if util.mac then into_speaker(s, detail, session) end
    elseif person and util.device(name).speaker == "yes" then
      return s, nil, audio.LET_GO
    elseif person then
      where = M.sound(ctx.client_id, session, true)
      detail = audio.NOT_LISTENING
    else
      where = "server" -- auto-read, with nobody listening elsewhere
    end
  end

  if person and where then
    listened(where)
  elseif auto and where == "server" then
    local last = util.recall("listener").where
    if last and last ~= "server" and not M.somebody_here() then
      if last ~= "speaker" then return s, nil, audio.NOBODY end
      into_speaker(s, audio.SPEAKER_DEVICE, session)
      s.patience, where = PATIENCE, last
    end
  end
  s.page = where == "page"
  if not (s.page and person) then return s, where, detail, extra end
  local name = M.device(ctx)
  return s, where, detail, extra, { on = name, before = window.on(name) }
end

-- Microphone -----------------------------------------------------------------------

-- Where Talk records, from what Rex reports; `mic` is the session's microphone status:
--   "here"         a microphone of this computer: the `mic` setting, or the system input
--   "rex", device  the session's microphone (Rex 1.1+), which brings the asking device's own to
--                  the server: your phone's
--   nil, why       neither; the keyboard's own dictation does instead
function M.decide_mic(client_id, inspect, mic)
  if not inspect or M.is_script(client_id, inspect) or M.LOCAL[transport(inspect)] then return "here" end
  if mic and mic.ready then return "rex", mic.device or audio.MIC_DEVICE end
  local problem = mic and mic.problems and mic.problems[1]
  return nil, problem and problem.message or audio.NOT_TALKING
end

function M.mic(client_id, session)
  local inspect = M.asker({ client_id = client_id })
  local ok, mic
  if M.decide_mic(client_id, inspect) ~= "here" then ok, mic = pcall(audio.status, session, audio.MIC) end
  return M.decide_mic(client_id, inspect, ok and mic or nil)
end

return M
