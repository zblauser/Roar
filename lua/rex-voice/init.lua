-- rex-voice: read Rex panes aloud, locally.
--
--   require("rex-voice").setup()
--
-- The command palette has the main actions under "Voice:", and the rest in the list that
-- "Voice: More…" opens. See the README for install options and settings.

local base = ...
local function need(name) return require(base .. "." .. name) end
local clean = need("clean")
local extract = need("extract")
local render = need("render")
local player = need("queue")
local agents = need("agents")
local indicator = need("indicator")
local util = need("util")
local listen = need("listen")
local audio = need("audio")
local join = need("join")
local clips = need("clips")
local talk = need("talk")
local page = need("page")

local M = {}

M.defaults = {
  renderer = "auto",    -- auto | macos | windows | espeak-ng | espeak | spd-say | festival
  voice = nil,          -- nil = the system voice
  rate = 190,           -- words per minute
  device = nil,         -- macOS: the output to read through, e.g. "AirPods"; nil = the system output
  speaker = true,       -- Rex 1.1+: read through Rex Speaker to a device listening to the session
  listener = "auto",    -- auto | whisper | keyboard: how Talk turns what you say into text
  recorder = "auto",    -- auto | native (macOS) | ffmpeg | sox | arecord
  mic = nil,            -- the microphone Talk records here, e.g. "AirPods"; nil = the system input
  language = "en",      -- the language you talk in; "auto" with a multilingual model
  whisper_bin = nil,    -- whisper-cli; nil = rex-voice's data folder, then PATH
  whisper_model = nil,  -- a ggml model file; nil = the biggest in ~/.local/share/rex-voice/models
  listen_prompt = nil,  -- words to expect, such as project names; nil = rex-voice's list, false = none
  send = true,          -- Talk presses Return after typing what you said
  max_talk = 600,       -- seconds; a recording stops by itself after this
  commands = "few",     -- few | all: what the command palette has; with all, every action by its own name
  mode = "auto",        -- auto | reply | last | screen | all
  claude_dir = nil,     -- where Claude Code keeps its data; default ~/.claude
  skip_code = true,
  max_chars = 50000,    -- where one message is cut off: about 45 minutes
  max_unread = 5,       -- how many of your messages back unread replies go at most
  notes = true,         -- false: leave out the lines an agent writes between tool calls
  locale = "en_",       -- filter for the voice picker; nil = every language
  prompt_patterns = nil,
  drop_patterns = nil,
  look = "auto",        -- auto | text: the voice pane made of text, instead of drawn
  icons = nil,          -- pictures for chats, by name: { api = "server.rack", docs = "\240\159\166\138" }
  indicator = true,     -- show "▶ 3/12" in the pane's label while reading
  keys = nil,           -- nil = the default keys below; false = none; or your own table
}

-- Some have no alt+cmd one: Rex for Mac itself uses those.
M.DEFAULT_KEYS = {
  read     = { "alt+cmd+r", "ctrl+alt+r" },   -- read / pause / resume
  stop     = { "alt+cmd+.", "ctrl+alt+." },   -- stop and clear
  next     = { "ctrl+alt+]" },                -- next section
  prev     = { "ctrl+alt+[" },                -- previous section
  unread   = { "ctrl+alt+u" },                -- replies you haven't heard
  sections = { "alt+cmd+/", "ctrl+alt+/" },   -- where am I / jump
  talk     = { "alt+cmd+'", "ctrl+alt+'" },   -- the mic: talk to the pane; again to send
  panes    = { "ctrl+alt+p" },                -- read another pane, from a list
  window   = { "ctrl+alt+w" },                -- read, hear and answer it in a window of its own
}

M.settings = {}

local function copy(t)
  local out = {}
  for k, v in pairs(t) do out[k] = v end
  return out
end

local function state_dir()
  return util.state_dir()
end

-- Choices made in the palette (voice, rate) persist here, so they survive a
-- config reload without editing init.lua.
local function load_json(name)
  local value = util.read_json(state_dir() .. "/" .. name)
  return type(value) == "table" and value or {}
end

local function save_json(name, value)
  util.write_json(state_dir() .. "/" .. name, value)
end

local function save(key, value)
  local saved = load_json("settings.json")
  saved[key] = value
  save_json("settings.json", saved)
  M.settings[key] = value
end

local function current()
  local s = copy(M.settings)
  for k, v in pairs(load_json("settings.json")) do s[k] = v end
  return s
end

-- Text -> sections, the unit for skipping: one per paragraph, or several for one
-- that's longer than this. The voice takes a second more to start for every 700
-- characters.
local LONG = 800
function M.sections_of(text)
  local out = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    while #line > LONG do
      local start = line:sub(1, LONG)
      local cut = start:match("^.*[%.!%?]()%s") or start:match("^.*%S()%s")
      if not cut then -- no space in sight: at least not in the middle of a character
        cut = LONG
        while cut > 1 and line:byte(cut) >= 128 and line:byte(cut) < 192 do cut = cut - 1 end
      end
      out[#out + 1] = line:sub(1, cut - 1)
      line = line:sub(cut):match("^%s*(.*)$")
    end
    if line:find("%S") then out[#out + 1] = line end
  end
  return out
end
local sections_of = M.sections_of

local function first_words(s, n)
  local words = {}
  for w in s:gmatch("%S+") do
    words[#words + 1] = w
    if #words >= n then words[#words + 1] = "..."; break end
  end
  return table.concat(words, " ")
end

-- What would be read for a pane: its sections, with `start`, the one to begin with,
-- `mode`, how it was found, `prompt`, what you had asked an agent there, `marker`, to
-- remember that it was heard, `turn`, which of the agent's replies it is, and `key`, the
-- same for the same text; or nil and why not. s.turn asks for another reply, see
-- agents.reply().
-- Exposed for tests and scripts.
function M.reading_for(block_id, mode, s)
  s = s or current()
  local found, err = extract.extract(mode or s.mode, block_id, s)
  if not found then return nil, err end
  local out = { start = 1, mode = found.mode, marker = found.marker, turn = found.turn, prompt = found.prompt and first_words(found.prompt, 100) }
  for i, text in ipairs(found.texts) do
    if i == found.start then out.start = #out + 1 end
    for _, section in ipairs(sections_of(found.markdown and clean.markdown(text, s) or clean.clean(text, s))) do
      out[#out + 1] = section
    end
  end
  if #out == 0 then out[1] = "Nothing to read yet." end
  out.start = math.min(out.start, #out)
  local text = table.concat(out, "\n")
  out.key = #text .. ":" .. text:sub(1, 200)
  return out
end

-- Where should the sound come out? On the device that asked.
--
--   "client"   the device's Rex app has a speak action (see CLIENT_SPEAK);
--              the text is queued to that device, which speaks it itself.
--   "server"   the device is the Rex app on the machine running the server,
--              so speaking here is speaking on that device.
--   "speaker"  the device listens to the session's speaker (Rex Speaker,
--              Rex 1.1+): the speech plays into Rex Speaker on this machine
--              and Rex streams it to the device, a phone for example.
--   "page"     the device can show a page: a phone, an iPad, another computer.
--              page.lua serves it and it plays the speech. Nothing to set up.
--   nil        no way to play on the device; the second value says why.
--
-- No app asking (auto-read's watcher, or rex do from a command line) counts
-- as "server", unless a device has the page open or is listening to the
-- session's speaker: then the reading follows you to it.

-- Client actions that would let a Rex app speak, in order of preference. None
-- exists yet; this is the hook for when Rex adds one.
M.CLIENT_SPEAK = { "client.speak", "client.audio.speak" }
M.CLIENT_STOP = { "client.speak.stop", "client.audio.stop" }
M.CLIENT_OPEN = { "client.url.open" }
M.LOCAL_TRANSPORTS = { unix = true, pipe = true, npipe = true, named_pipe = true }

local function offered(actions, names)
  local have = {}
  for _, a in ipairs(actions or {}) do have[a.name] = true end
  for _, n in ipairs(names) do
    if have[n] then return n end
  end
  return nil
end

-- A command-line client (rex do, the auto-read watcher) has no screen or
-- speakers of its own.
local function headless(client_id, inspect)
  if not client_id then return true end
  local info = inspect and (inspect.client or {}).info or {}
  return info.kind == "cli"
end

-- A device may connect its end of the speaker only once a program here uses it.
-- Wait up to `seconds` for its sound to flow.
local function connected(session_id, seconds)
  local waited = 0
  while true do
    if audio.connected(session_id, audio.SPEAKER) then return true end
    if waited >= seconds then return false end
    util.pause(0.2)
    waited = waited + 0.2
  end
end

-- The decision itself, from what Rex reports: `inspect` is client.inspect's
-- answer for the asking app, `speaker` the session's speaker status, `sheet`
-- the page: { ready = it's open and may speak, missing = why there can't be one }.
-- Kept free of calls so the tests can feed it answers.
function M.decide(client_id, inspect, speaker, sheet)
  local owner = speaker and speaker.source and speaker.source.client_id
  local device = speaker and speaker.device or audio.SPEAKER_DEVICE
  sheet = sheet or { missing = "no page" }
  if headless(client_id, inspect) then
    if sheet.ready then return "page" end
    if owner and speaker.ready then return "speaker", device end
    return "server"
  end
  if not inspect then return "server" end
  local speak = offered(inspect.actions, M.CLIENT_SPEAK)
  if speak then return "client", speak, offered(inspect.actions, M.CLIENT_STOP) end
  local principal = (inspect.client or {}).principal or {}
  -- Connected over a local socket or pipe: the app is on the server's own
  -- machine, so the server's speakers are the device's speakers.
  if M.LOCAL_TRANSPORTS[principal.transport or ""] then return "server" end
  -- Every app connected to the server is one of your devices, so a speaker
  -- that's ready plays to you, whichever of them holds it.
  if speaker and speaker.ready then return "speaker", device end
  local missing = sheet.missing
  if not offered(inspect.actions, M.CLIENT_OPEN) then missing = "The Rex on this device is too old for it" end
  if not missing then return "page" end
  local problem = speaker and speaker.problems and speaker.problems[1]
  return nil, problem and problem.message or missing
end

-- decide(), asking Rex. The fourth value is true when someone at a device
-- asked, rather than a script. `no_speaker` leaves Rex Speaker out of it.
function M.route(client_id, session_id, no_speaker)
  local inspect = client_id and rex.call("client.inspect", { client_id = client_id }) or nil
  local principal = inspect and ((inspect.client or {}).principal or {}) or {}
  local person = inspect ~= nil and not headless(client_id, inspect)
  -- The Mac app on this machine plays here; anyone else may be listening
  -- through Rex Speaker.
  local here = person and M.LOCAL_TRANSPORTS[principal.transport or ""]
  local speaker
  if not here and not no_speaker and current().speaker ~= false then
    local ok, st = pcall(audio.status, session_id, audio.SPEAKER)
    if ok then speaker = st end
  end
  local sheet = {}
  if person and not here then
    sheet.missing = page.missing((render.engine(current())))
  elseif not person then
    sheet.ready = (page.status() or {}).ready
  end
  local where, detail, extra = M.decide(client_id, inspect, speaker, sheet)
  return where, detail, extra, person
end

-- What Rex knows about the device or command that asked.
local function asker(ctx)
  return ctx and ctx.client_id and rex.call("client.inspect", { client_id = ctx.client_id }) or nil
end

local function device_name(ctx)
  return (((asker(ctx) or {}).client or {}).info or {}).label or ""
end

-- Does the device that asks play what goes into Rex Speaker? One may connect only when
-- something starts to play, so on a Mac play silence until it does; otherwise the first words
-- would be lost. On Linux, Rex Speaker becomes the output once a device is connected, so there
-- it has to be already. A phone that lets go of it between tabs is made to take it again, see
-- join.lua; `client` is its id, `on` its name, `pane` the one it has in view, and `wait` for how
-- long it may still connect by itself. For a script there's none of these.
local tried = {} -- [device's name] = when all of that didn't help
local function speaker_open(session_id, device, client, on, pane, wait)
  if connected(session_id, 0) then return true end
  local ago = os.time() - (tried[on] or 0)
  if not util.mac or ago < 10 or util.device(on).speaker == "no" then return false end
  local hush = render.engines.macos.hush(device, 15)
  rex.exec.start(hush, { stdout = false, stderr = false, detach = true })
  local ok
  if on == "" then
    ok = connected(session_id, ago < 1800 and 1 or 4)
  else
    ok = pane and join.back({ session = session_id, client = client, device = on, block = pane, wait = wait })
      or not pane and connected(session_id, join.SOON)
    if not ok and not util.device(on).speaker then util.note_device(on, { speaker = "no" }) end
  end
  tried[on] = not ok and os.time() or nil
  if not ok then util.log("info", on .. " didn't connect to " .. device) end
  return ok
end

-- With which voice Play would read, for what's made before it's pressed.
local function tell_clips(s) clips.tell(s, (render.engine(s) or {}).clips ~= nil) end

-- Where you last had something read: "server", "speaker" or "page".
local function listened(where)
  if load_json("listener.json").where ~= where then save_json("listener.json", { where = where }) end
end
-- Has anybody touched this computer in the last two minutes? Only a Mac says.
function M.somebody_here()
  local seconds = util.idle()
  return not seconds or seconds < 120
end
M.PATIENCE = 1800 -- for how many seconds auto-read's replies start by themselves once the phone is back

-- The places the play queue can play.
local PLAYS = { server = true, speaker = true, page = true }

-- The settings to play with, sending speech to Rex Speaker when that's where
-- the asking device listens. Linux makes Rex Speaker the default output while
-- someone listens, so only macOS names the device. The last value is for
-- show_page, when the asking device plays on a page: { on = its name, before = what
-- was known of the page there }.
--
-- A device that has played Rex Speaker has its sound there, also when it lets go of that for
-- a moment: no window opens on it, unless you ask for one, which is ctx.window.
--
-- `auto` is for auto-read. When you last listened on a phone, which isn't there now, and nobody
-- is at this computer, it has nobody to read to here. What's new waits for the phone then,
-- in the queue if that plays Rex Speaker, or else as unheard: that's nil, audio.NOBODY.
local function playback(ctx, session, auto)
  local s = current()
  tell_clips(s)
  session = (ctx and ctx.at) or session or (ctx and ctx.session_id)
  if ctx and ctx.page then -- it's the page that asks
    s.page = true
    listened("page")
    return s, "page"
  end
  local where, detail, extra, person = M.route(ctx and ctx.client_id, session, ctx and ctx.window)
  if where == "speaker" then
    local name = person and device_name(ctx) or ""
    if speaker_open(session, detail, ctx and ctx.client_id, name, person and (ctx.from or ctx.block_id), ctx and ctx.wait) then
      if util.mac then s.device, s.streaming, s.listener = detail, true, session end
    elseif person and util.device(name).speaker == "yes" then
      return s, nil, audio.LET_GO
    elseif person then
      where = M.route(ctx.client_id, session, true)
      detail = audio.NOT_LISTENING
    else
      where = "server" -- auto-read, with nobody listening elsewhere
    end
  end
  if person and where then
    listened(where)
  elseif auto and where == "server" then
    local last = load_json("listener.json").where
    if last and last ~= "server" and not M.somebody_here() then
      if last ~= "speaker" then return s, nil, audio.NOBODY end
      s.device, s.streaming, s.listener, s.patience, where = audio.SPEAKER_DEVICE, true, session, M.PATIENCE, last
    end
  end
  s.page = where == "page"
  if not (s.page and person) then return s, where, detail, extra end
  local on = device_name(ctx)
  return s, where, detail, extra, { on = on, before = page.on(on) }
end

-- The output picker's rows: the system output first, then each device, the
-- one in use marked. `device` is the saved name (or its start), "" or nil
-- for the system output.
function M.output_items(outputs, device)
  if device == "" then device = nil end
  local items = { {
    id = "system", title = "System Output",
    subtitle = "Follows System Settings > Sound",
    detail = device == nil and "current" or nil,
  } }
  for _, o in ipairs(outputs or {}) do
    local item = { id = o.id, title = o.title }
    if device and o.title:sub(1, #device) == device then item.detail = "current" end
    if o.title:sub(1, #audio.SPEAKER_DEVICE) == audio.SPEAKER_DEVICE then
      item.subtitle = "The Rex device listening to the session, such as your phone"
    end
    items[#items + 1] = item
  end
  return items
end

-- Where Talk records, from what Rex reports (`mic` is the session's
-- microphone status):
--   "here"         a microphone of the server's machine: the `mic` setting,
--                  or the system input. For the Mac app on that machine, and
--                  for rex do.
--   "rex", device  the session's microphone (Rex 1.1+), which brings the
--                  asking device's own mic to the server: your phone's.
--   nil, why       neither; the keyboard's own dictation does instead.
function M.decide_mic(client_id, inspect, mic)
  if headless(client_id, inspect) or not inspect then return "here" end
  local principal = (inspect.client or {}).principal or {}
  if M.LOCAL_TRANSPORTS[principal.transport or ""] then return "here" end
  if mic and mic.ready then return "rex", mic.device or audio.MIC_DEVICE end
  local problem = mic and mic.problems and mic.problems[1]
  return nil, problem and problem.message or audio.NOT_TALKING
end

function M.mic_route(client_id, session_id)
  local inspect = client_id and rex.call("client.inspect", { client_id = client_id }) or nil
  local mic
  if inspect and not headless(client_id, inspect) then
    local principal = (inspect.client or {}).principal or {}
    if not M.LOCAL_TRANSPORTS[principal.transport or ""] then
      local ok, st = pcall(audio.status, session_id, audio.MIC)
      if ok then mic = st end
    end
  end
  return M.decide_mic(client_id, inspect, mic)
end

-- The microphone picker's rows: the system input first, then each
-- microphone, the one in use marked.
function M.input_items(inputs, mic)
  if mic == "" then mic = nil end
  local items = { {
    id = "system", title = "System Input",
    subtitle = "Follows System Settings > Sound > Input",
    detail = mic == nil and "current" or nil,
  } }
  for _, o in ipairs(inputs or {}) do
    local item = { id = o.id, title = o.title }
    if mic and o.title:sub(1, #mic) == mic then item.detail = "current" end
    if o.title:sub(1, #audio.MIC_DEVICE) == audio.MIC_DEVICE then
      item.subtitle = "The mic of the Rex device talking to the session, such as your phone"
    end
    items[#items + 1] = item
  end
  return items
end

-- A pick is the only message box a Lua action has. A phone doesn't show a
-- pick's title, so the rows say it all, in lines short enough for its width.
local function notice(title, subtitle, rows)
  local items = { { id = "1", title = title, subtitle = subtitle } }
  for _, row in ipairs(rows or {}) do
    items[#items + 1] = { id = tostring(#items + 1), title = row.title, subtitle = row.subtitle }
  end
  return rex.ui.pick { title = "rex-voice", placeholder = "Pick any row to close", items = items }
end

-- What it takes for Rex to carry sound between this server and another
-- device, such as your phone: a row for each step that's left.
--   facts.audio    the server can do it (Rex 1.1 or later)
--   facts.driver   Rex's audio driver is installed (only Macs need it)
--   facts.offered  the device offers its mic and speaker to the session
function M.steps(facts)
  local rows = {}
  local function step(done, title, subtitle)
    if not done then rows[#rows + 1] = { title = (#rows + 1) .. ". " .. title, subtitle = subtitle } end
  end
  step(facts.audio, "Update the server to Rex 1.1",
    util.mac and "On the Mac: Rex > Settings > Server" or "Update Rex there, then restart its server")
  step(facts.driver, "Turn on Rex Microphone on the Mac", "Rex > Settings > Developer > Experimental Features")
  -- An older server can't say whether the device's switch is on.
  if facts.audio then
    step(facts.offered, "Turn on Microphone and Speaker here", "Rex > Settings > Developer Mode")
  end
  return rows
end

-- The steps left for the session's devices to use the given flavors, and
-- whether any of them is on the server.
local function steps_left(session_id, ...)
  local facts = { audio = false, driver = not util.mac or util.exists(audio.DRIVER), offered = true }
  for _, c in ipairs((rex.call("block_creator.list", {}) or {}).creators or {}) do
    if c.name == audio.CREATOR then facts.audio = true end
  end
  for _, flavor in ipairs({ ... }) do
    local ok, st = pcall(audio.status, session_id, flavor)
    if not (ok and st and st.source) then facts.offered = false end
  end
  return M.steps(facts), not (facts.audio and facts.driver)
end

-- Say so on the device that asked. The buttons can't open a message from where
-- they run, so they get told, and ask again in a way that can.
local function cant_play(ctx, reason, session_id)
  local result = { ok = false, no_sound = true, error = "no audio on this device" }
  if reason == audio.LET_GO then
    result.no_sound, result.let_go, result.error = nil, true, reason
    if ctx.buttons then return result end
    notice("Swipe right to your sessions", "Then tap this tab again. That connects the sound", {
      { title = "Or listen in a window", subtitle = "Voice: More\226\128\166 has Open in Its Own Window" } })
    return result
  end
  if ctx and ctx.buttons then return result end
  util.log("warn", "no sound on this device: " .. tostring(reason))
  local steps, server = steps_left(session_id, audio.SPEAKER)
  local intro = server and ("Rex needs this on the " .. (util.mac and "Mac" or "server") .. " first:")
    or "What's left to turn on:"
  notice("No sound on this device yet", #steps > 0 and intro or reason, steps)
  return result
end

-- Have the asking device show the page for a pane, unless `there`, the last value of
-- playback(), says it's there and it still answers: then what's new plays on it, also in
-- the background. The device opens it itself once this action is over; the buttons and
-- commands are told the address instead, since what they run isn't started by a device.
-- With `talk_now` the page starts listening.
local function show_page(ctx, block, session, there, talk_now)
  page.show(block, session)
  local st, err = page.serve(current().claude_dir)
  if not st then
    util.log("warn", "page: " .. tostring(err))
    return { ok = false, error = err }
  end
  local device = there and there.on or device_name(ctx)
  if there and page.answers(device, there.before) then return { ok = true } end
  local url = page.url(st, device, talk_now, (((asker(ctx) or {}).client or {}).info or {}).platform == "ios")
  if ctx.buttons or headless(ctx.client_id, asker(ctx)) then return { ok = true, open = url } end
  if page.asked(device) then
    util.log("warn", "page: it didn't open on " .. device .. " last time, so here's a link")
    local r, werr = rex.call("session.new_window", { session_id = ctx.at or session or ctx.session_id, focus = true, window_label = "rex-voice",
      layout = { block = { flavor = "com.superlogical.terminal.shell", label = "rex-voice",
        options = { shell = "none", command = page.link_command(url) } } } })
    if r then return { ok = true } end
    util.log("warn", "page: " .. tostring(werr))
  end
  rex.client.queue(M.CLIENT_OPEN[1], { url = url })
  return { ok = true }
end

-- Send sections to wherever the asking device plays sound, from section `start` on.
-- how = "play" (replace the queue, resuming if `key` matches) or "append". The
-- sections' own fields are as in reading_for.
local function deliver(ctx, sections, how, block, session, auto)
  local start, key = sections.start or 1, sections.key
  session = session or (ctx and ctx.session_id)
  local s, where, detail, _, there = playback(ctx, session, auto)
  if detail == audio.NOBODY then return { ok = false, waits = true } end
  if where == nil then return cant_play(ctx, detail, session) end
  if where == "client" then
    rex.client.queue(detail, { text = table.concat(sections, "\n", start), voice = s.voice, rate = s.rate })
    return { ok = true, played_on = "client", sections = #sections }
  end
  local pane = { block = block, session = session, prompt = sections.prompt, turn = sections.turn }
  local ok, err
  if how == "append" then
    ok, err = player.append(sections, s, pane)
  else
    ok, err = player.play(sections, s, key, pane, start)
  end
  util.log(ok and "info" or "warn", "read " .. #sections .. " sections" .. (start > 1 and (" from " .. start) or "")
    .. (sections.mode and (" (" .. sections.mode .. ")") or "") .. " on the " .. where
    .. (where == "speaker" and s.device and (", " .. s.device) or "") .. (err and (": " .. err) or ""))
  local shown = ok and there and show_page(ctx, block, session, there) or {}
  if shown.ok == false then ok, err = nil, shown.error end
  return { ok = ok ~= nil, played_on = where, sections = #sections, error = err, open = shown.open }
end

-- Let someone hear the setting they changed, if their device can play it.
local function sample(ctx, text)
  local _, where = playback(ctx)
  if PLAYS[where] then return deliver(ctx, { text }, "play") end
  notice("Saved", "For when the server's computer reads")
end

local function block_of(ctx, args)
  return (args and args.block) or (ctx and ctx.block_id)
end

-- The pane's session: given with the block, or the one the action ran in.
local function session_of(ctx, args)
  return (args and args.session) or (ctx and ctx.session_id)
end

-- Play/pause: pressing read while speaking pauses; pressing it again on the
-- same reply resumes where it stopped. What's playing on another device comes
-- to the one where you press it. With args.switch, from the list of panes, the pane
-- is to be read, whatever is being read now. args.turn is another reply than the last, by
-- its id. args.ready doesn't read; see ready().
function M.read(ctx, mode, args)
  local s = current()
  local block = block_of(ctx, args)
  s.session = session_of(ctx, args)
  s.turn = args and args.turn and { id = args.turn } or nil
  if args and args.ready then return M.ready(block, s, false, args.ready == "newest") end
  local switch = args and args.switch
  local playing, on_page = player.playing()
  if playing and ctx and ctx.window and not on_page then
    player.hand_over() -- it goes on in the window
  elseif playing and not (switch and player.status(0).block ~= block) then
    local where = ctx and ctx.page and "page" or M.route(ctx and ctx.client_id, (ctx and ctx.at) or s.session)
    local here = where == nil or (where == "page") == on_page
    if here and switch then return { ok = true, already = true } end
    player.pause()
    if here then return { ok = true, paused = true } end
  end
  -- Paused partway through this pane: carry on from there, unless it has answered you since.
  if mode == nil and not s.turn and player.paused(block) and not player.unheard() and not agents.went_on(block, s, player.paused_since()) then
    local ps, where, detail, _, there = playback(ctx, s.session)
    if PLAYS[where] then
      local ok, err = player.resume(ps)
      local shown = ok and there and show_page(ctx, block, s.session, there) or {}
      return { ok = ok ~= nil and shown.ok ~= false, resumed = true, played_on = where,
        error = err or shown.error, open = shown.open }
    end
    if where == nil then return cant_play(ctx, detail, s.session) end
  end
  local reading, err = M.reading_for(block, mode, s)
  if not reading then
    util.log("warn", "could not read the pane: " .. tostring(err))
    return { ok = false, error = err }
  end
  local r = deliver(ctx, reading, "play", block, s.session)
  if r.ok then agents.mark_heard(reading.marker) end
  r.mode, r.start = reading.mode, reading.start
  return r
end

-- Have the device that asks play Rex Speaker again, for the voice pane: you came there straight
-- from another tab, so it let go of that (see join.lua).
function M.connect(ctx, args)
  local session = ctx.at or session_of(ctx, args)
  if audio.connected(session, audio.SPEAKER) then return { ok = true, already = true } end
  return { ok = join.back({ session = session, client = ctx.client_id, device = device_name(ctx), block = ctx.from or ctx.block_id, wait = ctx.wait }) }
end

-- Put a pane's last reply where the page shows it and Play begins, without reading it.
-- It doesn't take the place of a reading you're in the middle of, unless that's over:
-- the agent has answered you since, or you just went to this pane from another (`went`).
-- Nor that of an older reply of this pane which you've gone back to, except with `newest`.
-- Then the answer has busy = true, and the reply for the voice pane to show by itself. When
-- that's what you're in the middle of, with more written since, the reading goes on with that.
function M.ready(block, s, went, newest)
  tell_clips(s)
  local reading, err = M.reading_for(block, nil, s)
  if not reading then return { ok = false, error = err, busy = player.playing() or nil } end
  local busy = player.playing()
  local st = player.status(0)
  local there = st.block
  local older = there == block and st.turn and st.turn.later and not (went or newest)
  if not busy and player.paused(there) and (older or not player.unheard()) then
    local over = went
    if there == block then over = agents.went_on(block, s, player.paused_since()) end
    busy = not over
  end
  if busy then
    local r, more = M.look(reading), nil
    r.same, more = player.grow(reading, reading.key, { block = block, turn = reading.turn })
    if more then agents.mark_heard(reading.marker) end -- it will be, as part of what you hear now
    return r
  end
  player.ready(reading, reading.key, { block = block, session = s.session, prompt = reading.prompt, turn = reading.turn },
    reading.start, reading.marker)
  return { ok = true, sections = #reading }
end

-- A reading for the voice pane to show by itself.
function M.look(reading)
  local sections = {}
  for i, text in ipairs(reading) do sections[i] = text end
  return { ok = false, busy = true, sections = sections, start = reading.start or 1, prompt = reading.prompt, turn = reading.turn }
end

-- The page by itself, on any device: a pane's last reply to read, hear and answer in a
-- window of its own, beside your sessions.
function M.window(ctx, args)
  local s = current()
  local block = block_of(ctx, args)
  s.session = session_of(ctx, args)
  local missing = page.missing((render.engine(s)))
  if missing then
    notice("The window can't open here", missing)
    return { ok = false, error = missing }
  end
  if block then M.ready(block, s, true) end
  return show_page(ctx, block, s.session)
end

-- Every agent reply you haven't heard, oldest first. With several, each
-- starts with what you asked, so it makes sense when you come back.
function M.unread(ctx, args)
  local s = current()
  local block = block_of(ctx, args)
  s.session = session_of(ctx, args)
  if args and args.quiet and not s.notes then s.notes = "none" end -- auto-read waits for the message
  local replies, source, marker = agents.unread(block, s)
  if not replies then
    return { ok = false, error = source }
  end
  if #replies == 0 then
    if not (args and args.quiet) then deliver(ctx, { "Nothing new." }, "play") end
    return { ok = true, unread = 0 }
  end
  local sections = { mode = "unread", prompt = #replies == 1 and first_words(replies[1].prompt, 100) or nil }
  for i, r in ipairs(replies) do
    if #replies > 1 then
      local intro = "Reply " .. i .. " of " .. #replies .. "."
      if r.prompt ~= "" then
        intro = intro .. " You asked: " .. clean.clean(first_words(r.prompt, 14), { skip_code = false })
      end
      sections[#sections + 1] = intro
    end
    for _, text in ipairs(r.texts) do
      for _, section in ipairs(sections_of(clean.markdown(text, s))) do sections[#sections + 1] = section end
    end
  end
  local how = (args and args.append) and "append" or "play"
  -- It waits behind something you paused, but not if you've said something here since.
  local since, at = player.paused_since(), replies[#replies].at
  if since and at and at > since then how = "play" end
  local res = deliver(ctx, sections, how, block, s.session, args and args.quiet and args.append)
  if res.ok then agents.mark_heard(marker) end
  res.unread = #replies
  return res
end

-- Other panes -----------------------------------------------------------------

local STATE = { blocked = "needs you", busy = "working", new = "new" }

-- The rows for the list of panes, from agents.panes(). Their sessions are named only
-- when there are several. `here` is the pane it's opened from.
function M.pane_items(panes, here)
  local first, several = panes[1], false
  for _, p in ipairs(panes) do several = several or p.session ~= first.session end
  local items = {}
  for i, p in ipairs(panes) do
    local more = {}
    if several and p.place ~= "" then more[1] = p.place end
    if p.text and p.text ~= "" then more[#more + 1] = p.text end
    items[i] = { id = p.block, title = p.title, subtitle = table.concat(more, " \194\183 "), icon = "terminal",
      detail = STATE[p.status] or (p.new and STATE.new) or (p.block == here and "this pane") or nil }
  end
  return items
end

-- Would the asking device be heard from as things are, without a window to open first?
-- And does it play on a page?
local function audible(ctx, session)
  local where = M.route(ctx.client_id, ctx.at or session)
  if where ~= "page" then return PLAYS[where] == true, false end
  local device = device_name(ctx)
  local there = page.on(device)
  return there ~= nil and there.ready == true and page.answers(device, there), true
end

-- From now on the voice pane and the buttons are for this one.
local function pick_pane(block, session)
  save_json("picked.json", { block = block, session = session, at = os.time() .. "-" .. math.random(1e9) })
end

-- Read any agent's pane without going there: every one of them, in all sessions, as a
-- list to pick from. The voice pane works the picked one from then on. args.pane is one
-- that was picked already, args.list returns the list. With args.show it's only put in
-- view, unless something is being read here: then that goes on with this one.
function M.panes(ctx, args)
  args = args or {}
  local block, session = args.pane, args.session
  if block then
    session = session or util.session_of(block)
  else
    local s = current()
    s.terminals = true
    local ours, panes = load_json("voice.json"), {}
    for _, p in ipairs(agents.panes(s)) do
      if not ours[p.block] and p.label ~= M.BAR then panes[#panes + 1] = p end
    end
    if args.list then
      local items = M.pane_items(panes, block_of(ctx, args))
      for i, p in ipairs(panes) do items[i].session = p.session end
      return { ok = true, panes = panes, items = items }
    end
    if #panes == 0 then
      notice("No agent is running", "Claude Code's panes show up here")
      return { ok = false, error = "no agents" }
    end
    block = rex.ui.pick { title = "Read which pane?", placeholder = "Filter panes", items = M.pane_items(panes, block_of(ctx, args)) }
    if not block then return { ok = false } end
    for _, p in ipairs(panes) do
      if p.block == block then session = p.session end
    end
  end
  pick_pane(block, session)
  if ctx and (ctx.page or ctx.buttons) then page.show(block, session) end
  -- The device that asks stays in its own session.
  ctx = { page = ctx and ctx.page, buttons = ctx and ctx.buttons, client_id = ctx and ctx.client_id,
    at = ctx and (ctx.at or ctx.session_id), session_id = session, block_id = block }
  local read = true
  if ctx.buttons then -- to look at another agent is no reason to open a window
    local can, on_page = audible(ctx, session)
    local playing, there = player.playing()
    read = can and (not args.show or (playing and there == on_page))
  end
  local r
  if read then
    r = M.read(ctx, nil, { block = block, session = session, switch = true })
  else
    local s = current()
    s.session = session
    r = M.ready(block, s, true)
  end
  r.block, r.session = block, session
  return r
end

-- Talk ------------------------------------------------------------------------

-- How Talk would listen, with nothing recorded: the speech engine and the
-- recorder, where the sound comes from ("here", "rex" for the asking device's
-- own mic through Rex, see decide_mic, or "page" for the page that asks, which
-- records by itself), and why not when something's missing.
local function listening(ctx, session, s)
  local engine, why = listen.engine(s)
  if ctx and ctx.page then return { engine = engine, where = engine and "page", why = why } end
  local recorder, rwhy = listen.recorder(s)
  local where, device = M.mic_route(ctx and ctx.client_id, ctx and ctx.at or session)
  local l = { engine = engine, recorder = recorder, where = where }
  if not (engine and recorder) then
    l.where, l.why = nil, why or rwhy
  elseif not where then
    l.why = device
  elseif where == "rex" then
    l.mic = util.mac and device or nil -- on Linux it's the default input
  else
    l.mic = s.mic ~= "" and s.mic or nil
  end
  return l
end

-- The keyboard's own dictation, into a text box: the mic key on a phone's
-- keyboard, or the Mac's dictation shortcut.
local function talk_keyboard(block, session, send)
  local text, why = rex.ui.input {
    title = "Say it",
    placeholder = "Tap the mic key and speak",
    confirm = send and "Send" or "Type",
  }
  if not text or text == "" then return { ok = false, how = "keyboard", error = why } end
  local ok, err = util.type_into(block, session, text, send)
  return { ok = ok, heard = text, sent = send, how = "keyboard", error = err }
end

local function tab_of(block, session)
  local view = rex.call("session.view", { session_id = session })
  for _, w in ipairs((view and view.windows) or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == block then return w end
      end
    end
  end
  return nil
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

local function on_iphone(ctx) return page.phone(device_name(ctx)) end

-- Are the buttons in view beside this pane? An iPhone shows one pane at a time.
local function buttons_in_view(ctx, block, session)
  local tab = tab_of(block, session)
  return tab ~= nil and M.bar_place(tab, block) ~= nil and not on_iphone(ctx)
end

-- Names that may come up when you talk to this pane: those of your panes, and of what
-- you answer.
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

-- What talk.lua needs to know of the settings.
local TALK_SETTINGS = { "listener", "recorder", "language", "whisper_bin", "whisper_model", "listen_prompt", "indicator" }

-- Talk: start listening; asked again, send what was said. talk.lua does the work
-- in the background. Here is what the person who asked gets to see: nothing where
-- the buttons are in view, since they show how it goes, and else a list with Send,
-- Type Only and Cancel. With no recorder or engine, or no way to hear the asking
-- device, a text box for the keyboard's own dictation; with args.typing there's one
-- already. For scripts, args.seconds listens for that long and waits for the words.
function M.talk(ctx, args)
  args = args or {}
  local s = current()
  local send = s.send ~= false
  if args.enter ~= nil then send = args.enter end
  local now = talk.status()
  if now and now.busy then
    if args.seconds then return { ok = false, error = "already listening" } end
    if now.state == "listening" or now.state == "full" then talk.order(send and "send" or "type") end
    return { ok = true, state = now.state }
  end
  local block, session = block_of(ctx, args), session_of(ctx, args)
  if not block then return { ok = false, error = "no pane" } end

  local function keyboard(why)
    if args.buttons then return { ok = false, keyboard = true, error = why } end
    util.log("info", "talk: a text box, because " .. tostring(why))
    if args.seconds then return { ok = false, error = why } end
    return talk_keyboard(block, session, send)
  end
  if args.keyboard then return talk_keyboard(block, session, send) end
  local l = listening(ctx, session, s)
  if not l.where and l.engine and not args.seconds and not args.typing and M.route(ctx and ctx.client_id, session, true) == "page" then
    -- What Rex can't bring here from that device's microphone, the page can.
    s.session = session
    M.ready(block, s, true) -- to have what you answer in view
    local shown = show_page(ctx, block, session, nil, true)
    if shown.ok then return shown end
  end
  if not l.where then return keyboard(l.why) end
  local source = l.where == "page" and "the phone's mic" or l.where == "rex" and "this device's mic"
    or l.mic or "the system input"
  local buttons = args.buttons or (not args.seconds and buttons_in_view(ctx, block, session))
  local client = ctx and ctx.client_id
  if buttons and headless(client, asker(ctx)) then client = nil end -- a command, gone once it's given
  local longest = tonumber(s.max_talk) or 600
  local settings = {}
  for _, k in ipairs(TALK_SETTINGS) do settings[k] = s[k] end

  if player.playing() then player.pause() end -- don't record the reading
  player.hold(talk.recording()) -- nor one that starts meanwhile
  local id, err = talk.begin {
    block = block, session = session, client = client, buttons = buttons, settings = settings,
    mic = l.mic, source = source, phone = l.where == "rex", page = l.where == "page", longest = longest,
    at = ctx and ctx.at or session,
  }
  if not id then
    player.release()
    return { ok = false, error = err }
  end
  s.session = session
  local ok, found = pcall(names, block, s) -- it's recording by now
  if ok then talk.expect(found) end
  if l.where == "rex" and ctx.client_id and not audio.connected(ctx.at or session, audio.MIC) then
    join.back({ session = ctx.at or session, client = ctx.client_id, device = device_name(ctx), block = ctx.from or ctx.block_id,
      flavor = audio.MIC, wait = ctx.wait })
  end
  if args.buttons then return { ok = true, id = id } end

  local st = follow(id, 20, function(st) return st.state ~= "starting" and st.state ~= "connecting" end)
  if st and st.code == "phone" then return keyboard(st.error) end
  if st and st.busy then
    if buttons then return { ok = true, state = st.state } end
    if args.seconds then
      util.pause(args.seconds)
      talk.order(send and "send" or "type")
    else
      local rows = {
        { id = "send", title = "Send", subtitle = "Types it into the pane and presses Return" },
        { id = "type", title = "Type Only", subtitle = "Types it, to edit before sending" },
      }
      if not send then rows[1], rows[2] = rows[2], rows[1] end
      rows[1].subtitle = indicator.MIC .. " Listening. " .. rows[1].subtitle -- a phone shows no title
      rows[3] = { id = "cancel", title = "Cancel", subtitle = "Throws the recording away" }
      local choice = rex.ui.pick {
        title = indicator.MIC .. " Listening…",
        placeholder = "Speak, then pick",
        timeout = math.min(3600, longest + talk.PATIENCE),
        items = rows,
      }
      -- It may have been sent from somewhere else meanwhile.
      st = talk.status()
      if not (st and st.id == id and st.busy) then return { ok = true } end
      talk.order((choice == "send" or choice == "type") and choice or "cancel")
    end
    st = follow(id, 20, function(st) return not st.busy end)
  end
  if not st then return { ok = false, error = "it stopped" } end
  if st.busy then return { ok = true, state = st.state } end -- it'll get there
  if st.state == "failed" and not args.seconds then
    local title = ({ mic = "Can't record from " .. source, silence = "Didn't hear anything",
      words = "Didn't catch that", pane = "Couldn't type it into the pane" })[st.code] or "Talk didn't work"
    notice(title, st.error, st.code == "silence" and l.where == "here"
      and { { title = "Try another microphone", subtitle = "Voice: More… has Choose Microphone" } } or nil)
  end
  return { ok = st.state == "done", cancelled = st.state == "cancelled" or nil, heard = st.text, sent = st.sent,
    how = st.how, seconds = st.seconds, error = st.error }
end

-- What works on the asking device and what's left to turn on, as a list
-- there; for a script, as its result.
function M.check(ctx, args)
  local s = current()
  local session = session_of(ctx, args)
  local _, where, detail = playback(ctx, session)
  local _, _, _, person = M.route(ctx and ctx.client_id, session)
  local l = listening(ctx, session, s)
  local model = l.engine and l.engine.model and l.engine.model(s)
  local r = {
    ok = where ~= nil and (l.where ~= nil or where == "page" and l.engine ~= nil),
    reads_on = where, no_sound = where == nil and detail or nil,
    talk_from = l.where, no_mic = l.why, mic = l.mic or (l.where and "system input") or nil,
    engine = l.engine and l.engine.name, model = model, recorder = l.recorder and l.recorder.name,
    version = util.VERSION,
  }
  if not person then return r end
  local rows = {}
  local function row(title, subtitle) rows[#rows + 1] = { title = title, subtitle = subtitle } end
  if l.where == "rex" then
    row("Talk: ready", "With this device's own mic")
  elseif l.where then
    row("Talk: ready", "With " .. (l.mic or "the system input"))
  elseif where == "page" and l.engine then
    row("Talk: ready", "On a page that opens here, with this device's own mic")
  else
    row("Talk: opens a text box", "Speak with the keyboard's mic key")
  end
  if where ~= "server" then -- a phone's text box needs neither
  elseif not l.engine then row("Speech recognition isn't set up", "On the server: sh scripts/get-whisper.sh")
  elseif not l.recorder then
    row("Nothing to record with", util.mac and "On the server: sh scripts/get-whisper.sh"
      or "On the server: install ffmpeg, SoX or arecord")
  end
  if where == nil then
    local steps = steps_left(session, audio.SPEAKER, audio.MIC)
    for _, step in ipairs(steps) do rows[#rows + 1] = step end
    notice("Reading aloud: not here yet", #steps > 0 and "What's left to turn on is below" or detail, rows)
    return r
  end
  notice("Reading aloud: ready", where == "server" and "On this computer"
    or where == "speaker" and "On this device, through Rex Speaker"
    or where == "page" and "On a page that opens here in Rex" or "On this device", rows)
  return r
end

function M.stop(ctx)
  local now = talk.status()
  if now and now.busy then talk.order("cancel") end
  local where, _, stop_action = M.route(ctx and ctx.client_id, ctx and ctx.session_id)
  if where == "client" and stop_action then
    rex.client.queue(stop_action, {})
  end
  player.stop()
  return { ok = true }
end

-- Next/previous. Starts the player again if it had finished, unless the
-- asking device can't play: then it only moves the place.
local function play_settings(ctx)
  local s, where, _, _, there = playback(ctx)
  if PLAYS[where] and not there then return s end
  return nil
end

-- What was only there to be looked at counts as heard once it plays.
local function settings_to_play(ctx)
  local s, marker = play_settings(ctx), player.unheard()
  if s and marker then agents.mark_heard(marker) end
  return s
end

-- Before the first section comes the reply to your message before that, and after the last
-- one of an older reply the one that followed.
function M.skip(delta, ctx)
  local st = player.status()
  if st.turn and st.count > 0 and (delta < 0 and st.pos <= 1 or delta > 0 and st.pos >= st.count) then
    local r = M.turn(ctx, delta)
    if r.ok then return r end
  end
  local pos, n = player.skip(delta, settings_to_play(ctx))
  if not pos then return { ok = false, error = "nothing queued" } end
  return { ok = true, section = pos, of = n }
end

-- The reply before the one in the queue, or after it when `step` is 1, from its start: all
-- the agent wrote between two of your messages. With args.show it's only read if something
-- is being read already. With args.turn and args.look it's the one before or after that
-- reply of this pane, for the voice pane to show by itself.
function M.turn(ctx, step, args)
  args = args or {}
  local st = args.turn and { block = block_of(ctx, args), session = session_of(ctx, args), turn = { id = args.turn } } or player.status(0)
  if not (st.block and st.turn) then return { ok = false, error = "Nothing to go back in" } end
  local s = current()
  s.session, s.turn = st.session, { id = st.turn.id, step = step }
  local reading, err = M.reading_for(st.block, "reply", s)
  if not reading then return { ok = false, error = err } end
  if args.look then return M.look(reading) end
  if (player.playing() or not args.show) and play_settings(ctx) then
    local r = deliver(ctx, reading, "play", st.block, st.session)
    if r.ok then agents.mark_heard(reading.marker) end
    return r
  end
  player.pause()
  player.ready(reading, reading.key, { block = st.block, session = st.session, prompt = reading.prompt, turn = reading.turn }, 1, reading.marker)
  return { ok = true, sections = #reading }
end

-- Every queued section in the palette, the current one marked; picking one
-- plays from there. Doubles as "where am I?". With a number it goes there.
function M.pick_section(ctx, args)
  if args and args.section then
    local pos, n = player.go(args.section, settings_to_play(ctx))
    return { ok = pos ~= false, section = pos or nil, of = n, error = not pos and "nothing queued" or nil }
  end
  local list = player.sections()
  if #list == 0 then
    notice("Nothing to skip through", "Voice: Read / Pause starts a reading")
    return { ok = false, error = "nothing queued" }
  end
  local st = player.status()
  local now = math.min(st.pos, #list)
  local items = {}
  for i, text in ipairs(list) do
    local mark = ""
    if i == now then mark = st.playing and (indicator.PLAY .. " ") or (indicator.PAUSE .. " ") end
    items[i] = {
      id = tostring(i),
      title = mark .. first_words(text, 16),
      detail = i .. "/" .. #list,
    }
  end
  local pick = rex.ui.pick {
    title = (st.playing and "Reading " or "Paused at ") .. now .. " of " .. #list,
    placeholder = "Pick a section to read from",
    items = items,
  }
  if not pick then return { ok = false } end
  local pos, n = player.go(tonumber(pick), settings_to_play(ctx))
  return { ok = pos ~= false, section = pos, of = n }
end

-- Buttons --------------------------------------------------------------------

M.BAR = "rex-voice" -- the label of the buttons' pane
M.PANE = "Voice"    -- and of the voice pane

-- The command either runs: bar.lua, with the terminal set to hand over each key and click
-- as it comes, Control-C too. It begins again when bar.lua says so, by the status 3.
-- `block` is the pane it's for; `own` makes it the voice pane, which belongs to no other.
function M.bar_command(block, session, own)
  local command = { "sh", "-c", 'stty -echo -icanon -icrnl -isig min 1 time 0; while "$0" "$@" 2>/dev/null; [ $? = 3 ]; do :; done',
    util.rex_bin(), "do", util.root() .. "/bar.lua", "--all" }
  if block then command[#command + 1] = "block=" .. block end
  command[#command + 1] = "session=" .. session
  if own then command[#command + 1] = "own=true" end
  if current().look == "text" then command[#command + 1] = "look=text" end
  return command
end

-- Is the pane with these buttons alive? bar.lua says so all the time.
local function bar_works(block) return os.time() - (load_json("bars.json")[block] or 0) <= 15 end

-- A tab from session.view: the pane that is its buttons, if any, what to put
-- new ones under (the whole of its layout), and how much of the tab's height
-- `block` has.
function M.bar_place(window, block)
  local bar, anchor
  local height = 1
  local function find(node)
    if node.block_id == block and node.rect then height = node.rect[4] end
    if node.split then find(node.split.before); find(node.split.after) end
  end
  for _, layer in ipairs(window.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      if b.label == M.BAR then bar = b.block_id end
    end
    if layer.kind == "tiled" and layer.layout then
      anchor = layer.layout.split and layer.layout.split.split_id or layer.layout.block_id
      find(layer.layout)
    end
  end
  return bar, anchor, height
end

-- Have the asking device show this tab, or whoever is looking at the session if a script
-- asks.
local function go_to_tab(ctx, session, window, block)
  rex.call("session.focus_window", { session_id = session, window_id = window })
  rex.call("session.focus_block", { session_id = session, block_id = block })
  if ctx and not ctx.buttons and offered((asker(ctx) or {}).actions, { "session.select" }) then
    rex.client.queue("session.select", { session_id = session, window_id = window })
  end
end

-- The voice pane: everything, for all your agents, in a tab of its own. It belongs to no
-- other pane, so it stays when those close, and Rex moves it anywhere: beside another one,
-- into another tab or floating over them. If the session has one already, this goes there.
-- It begins with the pane this is asked from. args.side puts it beside that one instead:
-- "left", "right", "up" or "down". One that hangs, or that a restart of Rex left behind,
-- makes way for a new one.
function M.open_pane(ctx, args)
  local block, session = block_of(ctx, args), session_of(ctx, args)
  if util.windows then
    notice("The voice pane needs macOS or Linux", "The keys and the command palette work here")
    return { ok = false, error = "not on Windows" }
  end
  if not session then return { ok = false, error = "no session" } end
  local ours = load_json("voice.json") -- the ones this has opened, and when
  local view, err = rex.call("session.view", { session_id = session })
  for _, w in ipairs((view and view.windows) or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == block and (ours[block] or b.label == M.BAR) then block = nil end -- it's for others
        if ours[b.block_id] and (bar_works(b.block_id) or os.time() - ours[b.block_id] <= 10) then
          if block and block ~= b.block_id then pick_pane(block, session) end
          go_to_tab(ctx, session, w.window_id, b.block_id)
          return { ok = true, block = b.block_id, already = true }
        elseif ours[b.block_id] then
          rex.call("block.close", { session_id = session, block_id = b.block_id })
        end
      end
    end
  end
  local layout = { block = { flavor = "com.superlogical.terminal.shell", label = M.PANE,
    options = { shell = "none", command = M.bar_command(block, session, true) } } }
  local side = block and args and args.side
  local r
  if side then
    r, err = rex.call("session.new_split", { session_id = session, anchor_id = block, focus = true, layout = layout,
      direction = (side == "up" or side == "down") and "vertical" or "horizontal", side = (side == "up" or side == "left") and "before" or "after" })
  else
    r, err = rex.call("session.new_window", { session_id = session, window_label = M.PANE, focus = true, layout = layout })
  end
  if not r then
    util.log("warn", "voice pane: " .. tostring(err))
    return { ok = false, error = err }
  end
  local made = r.block_ids and r.block_ids[1]
  local there = {}
  for _, p in ipairs(util.all_panes()) do there[p.block] = ours[p.block] end
  there[made] = os.time()
  save_json("voice.json", there)
  if r.window_id and not side then go_to_tab(ctx, session, r.window_id, made) end
  return { ok = true, block = made }
end

-- Open or close the buttons, a strip along the bottom of the tab. An iPhone shows one pane
-- at a time, so there it's the voice pane. One that hangs, or is from a version before this
-- one, makes way for a new one.
function M.toggle_bar(ctx, args)
  if on_iphone(ctx) then
    local block = block_of(ctx, args)
    if not load_json("voice.json")[block] then return M.open_pane(ctx, args) end
    local r, err = rex.call("block.close", { session_id = session_of(ctx, args), block_id = block })
    return { ok = r ~= nil, buttons = false, error = err }
  end
  local block, session = block_of(ctx, args), session_of(ctx, args)
  if util.windows then
    notice("The buttons need macOS or Linux", "The keys and the command palette work here")
    return { ok = false, error = "not on Windows" }
  end
  local tab = block and tab_of(block, session)
  if not tab then return { ok = false, error = "no pane" } end
  local bar, anchor, height = M.bar_place(tab, block)
  local works = bar and bar_works(bar)
  if bar and bar ~= block and not works then
    rex.call("block.close", { session_id = session, block_id = bar })
    tab = tab_of(block, session)
    if not tab then return { ok = false, error = "no pane" } end
    bar, anchor, height = M.bar_place(tab, block)
  end
  if bar then
    local r, err = rex.call("block.close", { session_id = session, block_id = bar })
    return { ok = r ~= nil, buttons = false, error = err }
  end
  local size = util.block_call("size", block, session) or {}
  local tall = (size.rows or 40) / math.max(0.1, height) -- the tab's height, in rows
  -- About right for three rows and the space around them; bar.lua fits it.
  local r, err = rex.call("session.new_split", {
    session_id = session, anchor_id = anchor, direction = "vertical", side = "after",
    ratio = 1 - math.max(0.05, math.min(0.2, 6 / tall)),
    focus = false,
    layout = { block = { flavor = "com.superlogical.terminal.shell", label = M.BAR,
      options = { shell = "none", command = M.bar_command(block, session) } } },
  })
  if not r then
    util.log("warn", "buttons: " .. tostring(err))
    return { ok = false, error = err }
  end
  return { ok = true, buttons = true, block = r.block_ids and r.block_ids[1] }
end

-- Auto-read ------------------------------------------------------------------
--
-- A small watcher script (watch.lua) runs in the background while any pane
-- has auto-read on. When the agent in such a pane goes from busy to idle, it
-- queues the new reply.

local function watcher_alive()
  return util.alive(state_dir() .. "/watch.alive", 5)
end

-- The watcher exits by itself once no pane has auto-read on. Each one gets
-- a token, which starts with the version it runs; a watcher whose token is no
-- longer current exits, so there is never more than one.
local function ensure_watcher()
  local auto = load_json("auto.json")
  if not auto.blocks or next(auto.blocks) == nil then return end
  local mine = util.VERSION .. "-"
  local running = watcher_alive() and util.read(state_dir() .. "/watch.token") or ""
  if running:sub(1, #mine) ~= mine then
    local token = mine .. tostring(os.time()) .. "-" .. tostring(math.random(1e9))
    util.write(state_dir() .. "/watch.token", token)
    util.beat(state_dir() .. "/watch.alive") -- claim it before it starts
    -- The watcher is its own process: hand it the setting it can't see.
    local dir = current().claude_dir
    util.spawn("watch.lua", "--all", "token=" .. token, dir and ("claude_dir=" .. dir) or nil)
  end
end

-- Not started from setup(), which also runs on every `rex config check`:
-- after a restart of Rex the watcher comes back the first time any voice
-- action runs.
M.revive_watcher = ensure_watcher

function M.toggle_auto(ctx, args)
  local block = block_of(ctx, args)
  if not block then return { ok = false, error = "no pane" } end
  local auto = load_json("auto.json")
  auto.blocks = auto.blocks or {}
  local on = not auto.blocks[block]
  -- Remember the pane's session: the watcher runs outside any session.
  auto.blocks[block] = on and (session_of(ctx, args) or true) or nil
  save_json("auto.json", auto)
  if on then -- what's there already isn't new
    local s = current()
    s.session = session_of(ctx, args)
    agents.catch_up(block, s)
  end
  ensure_watcher()
  if ctx and (ctx.page or ctx.buttons) then return { ok = true, auto = on, block = block } end -- its switch shows it
  local session = session_of(ctx, args)
  local _, where = playback(ctx, session)
  if PLAYS[where] then
    -- Say it out loud: the confirmation is audio too.
    deliver(ctx, { on and "Auto read on for this pane." or "Auto read off for this pane." }, "append", block, session)
  elseif on then
    notice("Auto-read is on for this pane", "Replies play on the server's computer, not here")
  else
    notice("Auto-read is off for this pane")
  end
  return { ok = true, auto = on, block = block }
end

-- Actions ----------------------------------------------------------------------

-- How the first of an action's keys that suits a device looks there, for the list.
local SIGNS = { cmd = "\226\140\152", ctrl = "\226\140\131", alt = "\226\140\165", shift = "\226\135\167" } -- ⌘ ⌃ ⌥ ⇧
function M.key_text(keys, platform)
  if type(keys) == "string" then keys = { keys } end
  if not keys or platform == "ios" then return nil end
  local mac = platform == "macos"
  for _, key in ipairs(keys) do
    if mac or not key:find("cmd", 1, true) then
      if not mac then return (key:gsub("%a+", function(w) return w:sub(1, 1):upper() .. w:sub(2) end)) end
      local out = ""
      for part in key:gmatch("[^+]+") do out = out .. (SIGNS[part] or part:upper()) end
      return out
    end
  end
end

-- The list that "Voice: More…" opens, in this order.
M.MORE = { "voice_panes", "voice_unread", "voice_read_reply", "voice_auto", "voice_stop", "voice_next", "voice_prev", "voice_sections",
  "voice_earlier", "voice_later", "voice_read_last", "voice_read_screen", "voice_window", "voice_bar", "voice_choose", "voice_rate",
  "voice_output", "voice_mic", "voice_render", "voice_check" }

function M.setup(opts)
  local actions, keys = {}, nil -- [name] = its spec
  local define = function(spec)
    actions[spec.name] = spec
    if util.ACTIONS[spec.name] or M.settings.commands == "all" then return rex.action(spec) end
  end
  local rex_action = function(spec)
    local run = spec.run
    spec.run = function(ctx, args)
      if args and args.client then
        -- The buttons run actions for whoever pressed them.
        ctx = { client_id = args.client, session_id = args.session or (ctx and ctx.session_id), at = args.at,
          block_id = args.block or (ctx and ctx.block_id), buttons = args.buttons, from = args.from, window = args.window, wait = args.wait }
      elseif args and args.page then
        -- So does the page (page.lua), on the device that shows it.
        ctx = { page = true, session_id = args.session, block_id = args.block }
      end
      pcall(M.revive_watcher)
      pcall(talk.mend)
      return run(ctx, args)
    end
    return define(spec)
  end
  M.settings = copy(M.defaults)
  for k, v in pairs(opts or {}) do M.settings[k] = v end
  indicator.enabled = M.settings.indicator ~= false
  pcall(util.setup_icons, M.settings.icons)

  local function read_action(name, title, mode, description)
    rex_action {
      name = name,
      title = title,
      description = description,
      args = { mode = "string?", block = "string?", session = "string?", at = "string?", client = "string?",
        buttons = "boolean?", from = "string?", page = "boolean?", ready = "boolean?", turn = "string?", window = "boolean?", connect = "boolean?", wait = "number?" },
      run = function(ctx, args)
        if args and args.connect then return M.connect(ctx, args) end
        return M.read(ctx, (args and args.mode) or mode, args)
      end,
    }
  end

  read_action("voice_read", "Voice: Read / Pause", nil,
    "An agent's whole reply, or the last command's output. Again to pause and go on.")
  read_action("voice_read_reply", "Voice: Read Agent's Last Reply", "reply", "From its start, also when you paused halfway")
  read_action("voice_read_last", "Voice: Read Last Command Output", "last", "From the last shell prompt on")
  read_action("voice_read_screen", "Voice: Read Screen", "screen", "Only the rows you can see now")

  -- `at` is the session of the device that asks, when the pane is in another one.
  rex_action {
    name = "voice_panes",
    title = "Voice: Read Another Pane\226\128\166",
    description = "Pick any agent, in any session. New replies come first.",
    args = { pane = "string?", list = "boolean?", show = "boolean?", block = "string?", session = "string?", at = "string?",
      client = "string?", buttons = "boolean?", from = "string?", page = "boolean?" },
    run = function(ctx, args) return M.panes(ctx, args) end,
  }

  rex_action {
    name = "voice_unread",
    title = "Voice: Read Unread Replies",
    description = "The replies in this pane you haven't heard yet",
    args = { block = "string?", session = "string?", append = "boolean?", quiet = "boolean?" },
    run = function(ctx, args) return M.unread(ctx, args) end,
  }

  rex_action {
    name = "voice_next",
    title = "Voice: Next Section",
    args = { block = "string?", session = "string?", at = "string?", client = "string?", buttons = "boolean?", from = "string?" },
    run = function(ctx) return M.skip(1, ctx) end,
  }

  rex_action {
    name = "voice_prev",
    title = "Voice: Previous Section",
    args = { block = "string?", session = "string?", at = "string?", client = "string?", buttons = "boolean?", from = "string?" },
    run = function(ctx) return M.skip(-1, ctx) end,
  }

  local function turn_action(name, title, step, description)
    rex_action {
      name = name,
      title = title,
      description = description,
      args = { turn = "string?", look = "boolean?", show = "boolean?", block = "string?", session = "string?", at = "string?",
        client = "string?", buttons = "boolean?", from = "string?", page = "boolean?" },
      run = function(ctx, args) return M.turn(ctx, step, args) end,
    }
  end
  turn_action("voice_earlier", "Voice: Previous Reply", -1, "All the agent wrote before your last message, up to the one before")
  turn_action("voice_later", "Voice: Next Reply", 1, "Forward again, after Previous Reply")

  rex_action {
    name = "voice_sections",
    title = "Voice: Sections… (Where Am I)",
    args = { section = "integer?", block = "string?", session = "string?", at = "string?", client = "string?",
      buttons = "boolean?", from = "string?", page = "boolean?" },
    run = function(ctx, args) return M.pick_section(ctx, args) end,
  }

  rex_action {
    name = "voice_stop",
    title = "Voice: Stop",
    run = function(ctx) return M.stop(ctx) end,
  }

  rex_action {
    name = "voice_auto",
    title = "Voice: Auto-Read This Pane On/Off",
    description = "Read each new reply here as soon as it's there",
    args = { block = "string?", session = "string?", at = "string?", client = "string?", buttons = "boolean?", from = "string?", page = "boolean?" },
    run = function(ctx, args) return M.toggle_auto(ctx, args) end,
  }

  rex_action {
    name = "voice_choose",
    title = "Voice: Choose Voice…",
    run = function(ctx)
      local s = current()
      local engine, eerr = render.engine(s)
      if not engine then return { ok = false, error = eerr } end
      local list = engine.voices(s.locale)
      -- First row: whatever voice the system is set to. On a Mac that can
      -- be one the list doesn't show, such as a Siri voice.
      table.insert(list, 1, {
        id = "system", title = "System Voice",
        subtitle = "The voice set in the system's speech settings",
        detail = (s.voice == nil or s.voice == "") and "current" or nil,
      })
      local pick = rex.ui.pick {
        title = "Voice",
        placeholder = "Filter voices (Premium sound best)",
        items = list,
      }
      if not pick then return { ok = false } end
      if pick == "system" then pick = "" end
      save("voice", pick)
      player.stop()
      local name = pick == "" and "the system voice" or pick
      sample(ctx, "This is " .. name .. ". Here is how a reply would sound when I read it to you.")
      return { ok = true, voice = pick }
    end,
  }

  rex_action {
    name = "voice_output",
    title = "Voice: Choose Output…",
    run = function(ctx)
      local s = current()
      local engine, eerr = render.engine(s)
      if not engine then return { ok = false, error = eerr } end
      if not engine.outputs then
        notice("Choosing an output works on macOS", "Here rex-voice reads through the system's output")
        return { ok = false, error = engine.name .. " can't choose an output" }
      end
      local pick = rex.ui.pick {
        title = "Read aloud through",
        placeholder = "Filter outputs",
        items = M.output_items(engine.outputs(), s.device),
      }
      if not pick then return { ok = false } end
      if pick == "system" then pick = "" end
      save("device", pick)
      player.stop()
      sample(ctx, "This is where I'll read to you.")
      return { ok = true, device = pick }
    end,
  }

  rex_action {
    name = "voice_rate",
    title = "Voice: Reading Speed…",
    run = function(ctx)
      local pick = rex.ui.pick {
        title = "Reading speed",
        items = {
          { id = "150", title = "Slow", detail = "150 wpm" },
          { id = "190", title = "Normal", detail = "190 wpm" },
          { id = "230", title = "Fast", detail = "230 wpm" },
          { id = "280", title = "Very fast", detail = "280 wpm" },
        },
      }
      if not pick then return { ok = false } end
      save("rate", tonumber(pick))
      player.stop()
      sample(ctx, "This is the new reading speed.")
      return { ok = true, rate = tonumber(pick) }
    end,
  }

  -- The mic: turn what you say into text on the server and type it into the
  -- pane. Run it again to send. seconds = N listens for N seconds.
  rex_action {
    name = "voice_talk",
    title = "Voice: Talk",
    description = "Say it, and it's typed into the pane",
    args = { enter = "boolean?", seconds = "number?", keyboard = "boolean?", block = "string?", session = "string?",
      at = "string?", client = "string?", buttons = "boolean?", from = "string?", page = "boolean?", typing = "boolean?", wait = "number?" },
    run = function(ctx, args) return M.talk(ctx, args) end,
  }

  rex_action {
    name = "voice_pane",
    title = "Voice: Open",
    description = "Hear, answer and switch between all your agents, in a pane of its own",
    args = { side = "string?", block = "string?", session = "string?" },
    run = function(ctx, args) return M.open_pane(ctx, args) end,
  }

  rex_action {
    name = "voice_bar",
    title = "Voice: Buttons On/Off",
    description = "Play, Next and Talk along the bottom of this tab",
    args = { block = "string?", session = "string?" },
    run = function(ctx, args) return M.toggle_bar(ctx, args) end,
  }

  rex_action {
    name = "voice_window",
    title = "Voice: Open in Its Own Window",
    description = "Read, hear and answer your agents beside Rex",
    args = { block = "string?", session = "string?" },
    run = function(ctx, args) return M.window(ctx, args) end,
  }

  rex_action {
    name = "voice_check",
    title = "Voice: What Works Here…",
    description = "What rex-voice can do on this device, and what's left to turn on",
    args = { session = "string?" },
    run = function(ctx, args) return M.check(ctx, args) end,
  }

  rex_action {
    name = "voice_mic",
    title = "Voice: Choose Microphone…",
    run = function()
      local s = current()
      local recorder, rerr = listen.recorder(s)
      if not recorder then
        notice("Nothing to record with", rerr)
        return { ok = false, error = rerr }
      end
      local inputs = recorder.inputs and recorder.inputs()
      if not inputs then
        notice("Choosing a microphone works on macOS", "Here Talk records the system's input")
        return { ok = false, error = recorder.name .. " can't list microphones" }
      end
      local pick = rex.ui.pick {
        title = "Talk into",
        placeholder = "Filter microphones",
        items = M.input_items(inputs, s.mic),
      }
      if not pick then return { ok = false } end
      if pick == "system" then pick = "" end
      save("mic", pick)
      return { ok = true, mic = pick }
    end,
  }

  rex_action {
    name = "voice_render",
    title = "Voice: Save Reading as Audio File",
    args = { mode = "string?", path = "string?", block = "string?", session = "string?" },
    run = function(ctx, args)
      args = args or {}
      local s = current()
      s.session = session_of(ctx, args)
      local reading, err = M.reading_for(block_of(ctx, args), args.mode, s)
      if not reading then return { ok = false, error = err } end
      local text = table.concat(reading, "\n", reading.start)
      local path = args.path or (state_dir() .. "/last.m4a")
      local out, rerr = render.to_file(text, path, s)
      return { ok = out ~= nil, path = out, mode = reading.mode, chars = #text, error = rerr, text = text }
    end,
  }

  -- What can also be run by name, as the pane, the window and the watcher do, and you can
  -- from a shell: rex do voice_more run=voice_next
  local bind = {
    read = "voice_read", stop = "voice_stop", next = "voice_next", prev = "voice_prev",
    unread = "voice_unread", auto = "voice_auto", talk = "voice_talk", voice = "voice_choose",
    sections = "voice_sections", output = "voice_output", mic = "voice_mic", bar = "voice_bar", pane = "voice_pane",
    panes = "voice_panes", window = "voice_window", earlier = "voice_earlier", later = "voice_later",
  }
  local more = { run = "string?" }
  for _, spec in pairs(actions) do
    for k, v in pairs(spec.args or {}) do more[k] = v end
  end
  rex.action {
    name = "voice_more",
    title = "Voice: More\226\128\166",
    description = "Other panes and replies, auto-read, voice, speed, sound and microphone",
    args = more,
    run = function(ctx, args)
      local name = args and args.run
      if not name then
        local seen = ctx and ctx.client_id and rex.call("client.inspect", { client_id = ctx.client_id })
        local platform = (((seen or {}).client or {}).info or {}).platform
        local short = {}
        for k, action in pairs(bind) do short[action] = M.key_text(keys[k], platform) end
        local items = {}
        for i, id in ipairs(M.MORE) do
          local spec = actions[id]
          items[i] = { id = id, title = (spec.title:gsub("^Voice: ", "")), subtitle = spec.description, detail = short[id] }
        end
        name = rex.ui.pick { title = "Voice", placeholder = "Filter", items = items }
        if not name then return { ok = false } end
        args = nil
      end
      if not actions[name] then return { ok = false, error = "no action " .. tostring(name) } end
      return actions[name].run(ctx, args)
    end,
  }

  -- Keys belong to the app you type in, not the server, so the defaults
  -- cover both: Option-Command on a Mac, Ctrl-Alt everywhere else.
  keys = M.settings.keys
  if keys == nil then keys = M.DEFAULT_KEYS end
  if keys == false then keys = {} end
  for k, action in pairs(bind) do
    local key = keys[k]
    if type(key) == "string" then key = { key } end
    for _, kk in ipairs(key or {}) do
      rex.bind(kk, (util.ACTIONS[action] or M.settings.commands == "all") and action or function(ctx) return actions[action].run(ctx) end)
    end
  end

  return M
end

return M
