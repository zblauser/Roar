-- Talk, and what the person who asked gets to see of it: nothing where the buttons are in view,
-- since they show how it goes, and else a list with Send, Type Only and Cancel. With nothing to
-- record or to hear it with, or no way to hear the asking device, it's a text box for the
-- keyboard's own dictation. The work is done in the background: see talk/.

local util = require("roar.util")
local settings = require("roar.settings")
local agents = require("roar.agents")
local extract = require("roar.text.extract")
local route = require("roar.route")
local talk = require("roar.talk")
local listen = require("roar.talk.listen")
local notice = require("roar.actions.notice")
local open = require("roar.actions.open")
local play = require("roar.actions.play")
local read = require("roar.actions.read")
local queue = require("roar.speech.queue")
local audio = require("roar.speech.audio")
local indicator = require("roar.speech.indicator")
local join = require("roar.speech.join")

local M = {}

-- What the background needs to know of the settings.
local SETTINGS = { "listener", "recorder", "language", "whisper_bin", "whisper_model", "listen_prompt", "indicator" }

-- How it would listen, with nothing recorded: { engine =, recorder =, mic = its name, where =,
-- why = there's none }. `where` is "here", "rex" for the asking device's own mic through Rex, or
-- "page" for the page that asks, which records by itself.
function M.listening(ctx, session, s)
  local engine, why = listen.engine(s)
  if ctx.page then return { engine = engine, where = engine and "page", why = why } end
  local recorder, rwhy = listen.recorder(s)
  if not (engine and recorder) then return { engine = engine, recorder = recorder, why = why or rwhy } end
  local where, detail = route.mic(ctx.client_id, ctx.at or session)
  local l = { engine = engine, recorder = recorder, where = where }
  if not where then
    l.why = detail
  elseif where == "rex" then
    l.mic = util.mac and detail or nil -- on Linux it's the default input
  else
    l.mic = s.mic ~= "" and s.mic or nil
  end
  return l
end

-- The mic key on a phone's keyboard, or the Mac's dictation shortcut.
local function by_keyboard(block, session, send)
  local text, why = rex.ui.input {
    title = "Say it", placeholder = "Tap the mic key and speak", confirm = send and "Send" or "Type",
  }
  if not text or text == "" then return { ok = false, how = "keyboard", error = why } end
  local ok, err = util.type_into(block, session, text, send)
  return { ok = ok, heard = text, sent = send, how = "keyboard", error = err }
end

-- Names that may come up when you talk to this pane: those of your panes, and of what you answer.
local function names(block, s)
  local own, others = {}, {}
  for _, p in ipairs(util.all_panes()) do
    local title = agents.title(p.block, p.session)
    if not title:find("%s.*%s") then -- a name, not a sentence
      for part in title:gmatch("[^/]+") do table.insert(p.block == block and own or others, part) end
    end
  end
  local found = extract.extract("auto", block, s)
  return listen.names(found and table.concat(found.texts, "\n") or "", own, others)
end

-- Follow Talk `id` until done(status), for up to `seconds`.
local function follow(id, seconds, done)
  local waited = 0
  while true do
    local st = talk.status()
    if not st or st.id ~= id then return nil end
    if done(st) or waited >= seconds then return st end
    util.pause(0.1)
    waited = waited + 0.1
  end
end

-- Ask what to do with it, while it listens.
local function ask(send, longest)
  local rows = {
    { id = "send", title = "Send", subtitle = "Types it into the pane and presses Return" },
    { id = "type", title = "Type Only", subtitle = "Types it, to edit before sending" },
  }
  if not send then rows[1], rows[2] = rows[2], rows[1] end
  rows[1].subtitle = indicator.MIC .. " Listening. " .. rows[1].subtitle -- a phone shows no title
  rows[3] = { id = "cancel", title = "Cancel", subtitle = "Throws the recording away" }
  local choice = rex.ui.pick {
    title = indicator.MIC .. " Listening…", placeholder = "Speak, then pick", items = rows,
    timeout = math.min(3600, longest + 300),
  }
  return (choice == "send" or choice == "type") and choice or "cancel"
end

local FAILED = {
  silence = "Didn't hear anything", words = "Didn't catch that", pane = "Couldn't type it into the pane",
}

local function result(st, l, source, quiet)
  if not st then return { ok = false, error = "it stopped" } end
  if st.busy then return { ok = true, state = st.state } end -- it'll get there
  if st.state == "failed" and not quiet then
    local title = st.code == "mic" and "Can't record from " .. source or FAILED[st.code] or "Talk didn't work"
    local other = st.code == "silence" and l.where == "here"
      and { { title = "Try another microphone", subtitle = "Roar: More… has Choose Microphone" } }
    notice.show(title, st.error, other or nil)
  end
  return {
    ok = st.state == "done", cancelled = st.state == "cancelled" or nil, heard = st.text, sent = st.sent,
    how = st.how, seconds = st.seconds, error = st.error,
  }
end

-- Start listening. Returns the Talk's id, or nil and why not.
local function begin(ctx, block, session, s, l, source, buttons)
  local client = ctx.client_id
  if buttons and route.is_script(client, route.asker(ctx)) then client = nil end -- it's gone once it's given
  local given = {}
  for _, key in ipairs(SETTINGS) do given[key] = s[key] end

  if queue.playing() then queue.pause() end -- don't record the reading
  queue.hold(talk.recording())              -- nor one that starts meanwhile
  local id, err = talk.begin {
    block = block, session = session, at = ctx.at or session, client = client, buttons = buttons, settings = given,
    mic = l.mic, source = source, phone = l.where == "rex", page = l.where == "page",
    longest = tonumber(s.max_talk) or 600,
  }
  if not id then
    queue.release()
    return nil, err
  end
  s.session = session
  local ok, found = pcall(names, block, s) -- it's recording by now
  if ok then talk.expect(found) end
  if l.where == "rex" and ctx.client_id and not audio.connected(ctx.at or session, audio.MIC) then
    join.back({
      session = ctx.at or session, client = ctx.client_id, device = route.device(ctx), block = ctx.from or ctx.block_id,
      flavor = audio.MIC, wait = ctx.wait,
    })
  end
  return id
end

-- Start listening; asked again, send what was said. What `args` may have:
--   enter      press Return after it, or not, whatever the settings say
--   seconds    for scripts: listen for that long and wait for the words
--   keyboard   use the keyboard's dictation
--   typing     there's a text box already, so don't open the window for want of a microphone
--   buttons    the buttons ask: they show how it goes
function M.talk(ctx, args)
  ctx, args = ctx or {}, args or {}
  local s = settings.get()
  local send = s.send ~= false
  if args.enter ~= nil then send = args.enter end

  local now = talk.status()
  if now and now.busy then
    if args.seconds then return { ok = false, error = "already listening" } end
    if now.state == "listening" or now.state == "full" then talk.order(send and "send" or "type") end
    return { ok = true, state = now.state }
  end
  local block, session = args.block or ctx.block_id, args.session or ctx.session_id
  if not block then return { ok = false, error = "no pane" } end
  if args.keyboard then return by_keyboard(block, session, send) end
  local function without_mic(why)
    if args.buttons then return { ok = false, keyboard = true, error = why } end
    util.log("info", "talk: a text box, because " .. tostring(why))
    if args.seconds then return { ok = false, error = why } end
    return by_keyboard(block, session, send)
  end

  local l = M.listening(ctx, session, s)
  if not l.where and l.engine and not args.seconds and not args.typing
      and route.sound(ctx.client_id, session, true) == "page" then
    -- What Rex can't bring here from that device's microphone, the page can.
    s.session = session
    read.ready(block, s, true) -- to have what you answer in view
    local shown = play.window(ctx, block, session, nil, true)
    if shown.ok then return shown end
  end
  if not l.where then return without_mic(l.why) end

  local source = l.where == "page" and "the phone's mic" or l.where == "rex" and "this device's mic"
    or l.mic or "the system input"
  local buttons = args.buttons or not args.seconds and open.strip_in_view(ctx, block, session)
  local id, err = begin(ctx, block, session, s, l, source, buttons)
  if not id then return { ok = false, error = err } end
  if args.buttons then return { ok = true, id = id } end

  local st = follow(id, 20, function(st) return st.state ~= "starting" and st.state ~= "connecting" end)
  if st and st.code == "phone" then return without_mic(st.error) end
  if st and st.busy then
    if buttons then return { ok = true, state = st.state } end
    if args.seconds then
      util.pause(args.seconds)
      talk.order(send and "send" or "type")
    else
      local choice = ask(send, tonumber(s.max_talk) or 600)
      st = talk.status()
      if not (st and st.id == id and st.busy) then return { ok = true } end -- it was sent from somewhere else
      talk.order(choice)
    end
    st = follow(id, 20, function(now) return not now.busy end)
  end
  return result(st, l, source, args.seconds)
end

return M
