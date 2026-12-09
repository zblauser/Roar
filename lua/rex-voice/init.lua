-- rex-voice: read Rex panes aloud, locally.
--
--   require("rex-voice").setup()
--
-- Every action also shows up in the command palette under "Voice:". See the
-- README for install options and settings.

local base = ...
local function need(name) return require(base .. "." .. name) end
local clean = need("clean")
local extract = need("extract")
local render = need("render")
local player = need("queue")
local agents = need("agents")
local indicator = need("indicator")
local util = need("util")

local M = {}

M.defaults = {
  renderer = "auto",    -- auto | macos | windows | espeak-ng | espeak | spd-say | festival
  voice = nil,          -- nil = the system voice
  rate = 190,           -- words per minute
  mode = "auto",        -- auto | reply | last | screen | all
  claude_dir = nil,     -- where Claude Code keeps its data; default ~/.claude
  skip_code = true,
  max_chars = 6000,
  max_unread = 5,       -- most replies "Read Unread" will queue
  locale = "en_",       -- filter for the voice picker; nil = every language
  prompt_patterns = nil,
  drop_patterns = nil,
  indicator = true,     -- show "▶ 3/12" in the pane's label while reading
  keys = nil,           -- nil = the default keys below; false = none; or your own table
}

M.DEFAULT_KEYS = {
  read     = { "alt+cmd+r", "ctrl+alt+r" },   -- read / pause / resume
  stop     = { "alt+cmd+.", "ctrl+alt+." },   -- stop and clear
  next     = { "alt+cmd+]", "ctrl+alt+]" },   -- next section
  prev     = { "alt+cmd+[", "ctrl+alt+[" },   -- previous section
  unread   = { "alt+cmd+u", "ctrl+alt+u" },   -- replies you haven't heard
  sections = { "alt+cmd+/", "ctrl+alt+/" },   -- where am I / jump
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

-- Text -> sections (one per paragraph), the unit for skipping.
local function sections_of(text)
  local out = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    if line:find("%S") then out[#out + 1] = line end
  end
  if #out == 0 then out[1] = "Nothing to read." end
  return out
end

local function first_words(s, n)
  local words = {}
  for w in s:gmatch("%S+") do
    words[#words + 1] = w
    if #words >= n then words[#words + 1] = "..."; break end
  end
  return table.concat(words, " ")
end

-- Text that would be spoken for a block. Exposed for tests and scripts.
function M.text_for(block_id, mode, s)
  s = s or current()
  local raw, used, err, kind, marker = extract.extract(mode or s.mode, block_id, s)
  if not raw then return nil, used, err end
  if kind == "markdown" then return clean.markdown(raw, s), used, nil, marker end
  return clean.clean(raw, s), used, nil, marker
end

-- Where should the sound come out? On the device that asked.
--
--   "client"  the device's Rex app has a speak action (see CLIENT_SPEAK);
--             the text is queued to that device, which speaks it itself.
--   "server"  the device is the Rex app on the machine running the server,
--             so speaking here is speaking on that device.
--   nil       the device can't play audio yet (for example the iOS app today).
--
-- No client (rex do, or the auto-read watcher) counts as "server".

-- Client actions that would let a Rex app speak, in order of preference. None
-- exists yet; this is the hook for when Rex adds one.
M.CLIENT_SPEAK = { "client.speak", "client.audio.speak" }
M.CLIENT_STOP = { "client.speak.stop", "client.audio.stop" }
M.LOCAL_TRANSPORTS = { unix = true, pipe = true, npipe = true, named_pipe = true }

local function offered(actions, names)
  local have = {}
  for _, a in ipairs(actions or {}) do have[a.name] = true end
  for _, n in ipairs(names) do
    if have[n] then return n end
  end
  return nil
end

function M.route(client_id)
  if not client_id then return "server" end
  local r = rex.call("client.inspect", { client_id = client_id })
  if not r then return "server" end
  local speak = offered(r.actions, M.CLIENT_SPEAK)
  if speak then return "client", speak, offered(r.actions, M.CLIENT_STOP) end
  local c = r.client or {}
  local info, principal = c.info or {}, c.principal or {}
  -- Connected over a local socket or pipe: the app is on the server's own
  -- machine, so the server's speakers are the device's speakers.
  if M.LOCAL_TRANSPORTS[principal.transport or ""] then
    return "server"
  end
  return nil, info.platform
end

local function cant_play(platform)
  local where = platform and (" on " .. platform) or ""
  rex.log("warn", "rex-voice: this device can't play audio yet" .. where)
  -- A pick with one row is the only message box a Lua action has.
  rex.ui.pick {
    title = "rex-voice: this device can't play audio yet",
    items = { { id = "ok", title = "OK", subtitle = "Rex needs to add audio playback to this app" } },
  }
end

-- Send sections to wherever the asking device plays sound.
-- how = "play" (replace the queue, resuming if `key` matches) or "append".
local function deliver(ctx, sections, how, key, block, session)
  local s = current()
  local where, detail = M.route(ctx and ctx.client_id)
  if where == nil then
    cant_play(detail)
    return { ok = false, error = "no audio on this device" }
  end
  if where == "client" then
    rex.client.queue(detail, { text = table.concat(sections, "\n"), voice = s.voice, rate = s.rate })
    return { ok = true, played_on = "client", sections = #sections }
  end
  local pane = { block = block, session = session or (ctx and ctx.session_id) }
  local ok, err
  if how == "append" then
    ok, err = player.append(sections, s, pane)
  else
    ok, err = player.play(sections, s, key, pane)
  end
  if not ok then rex.log("warn", "rex-voice: " .. tostring(err)) end
  return { ok = ok ~= nil, played_on = "server", sections = #sections, error = err }
end

local function block_of(ctx, args)
  return (args and args.block) or (ctx and ctx.block_id)
end

-- The pane's session: given with the block, or the one the action ran in.
local function session_of(ctx, args)
  return (args and args.session) or (ctx and ctx.session_id)
end

-- Play/pause: pressing read while speaking pauses; pressing it again on the
-- same reply resumes where it stopped.
function M.read(ctx, mode, args)
  if player.playing() then
    player.pause()
    return { ok = true, paused = true }
  end
  local s = current()
  local block = block_of(ctx, args)
  s.session = session_of(ctx, args)
  -- Paused partway through this pane: carry on from there.
  if mode == nil and player.paused(block) then
    local where, detail = M.route(ctx and ctx.client_id)
    if where == "server" then
      local ok, err = player.resume(s)
      return { ok = ok ~= nil, resumed = true, error = err }
    end
    if where == nil then cant_play(detail); return { ok = false, error = "no audio on this device" } end
  end
  local text, used, err, marker = M.text_for(block, mode, s)
  if not text then
    rex.log("warn", "rex-voice: could not read the pane: " .. tostring(err))
    return { ok = false, error = err }
  end
  local key = tostring(#text) .. ":" .. text:sub(1, 200)
  local r = deliver(ctx, sections_of(text), "play", key, block, s.session)
  if r.ok and marker then agents.mark_heard(marker.key, marker.uuid) end
  r.mode = used
  return r
end

-- Every agent reply you haven't heard, oldest first. With several, each
-- starts with what you asked, so it makes sense when you come back.
function M.unread(ctx, args)
  local s = current()
  local block = block_of(ctx, args)
  s.session = session_of(ctx, args)
  local replies, source, marker = agents.unread(block, s)
  if not replies then
    return { ok = false, error = source }
  end
  if #replies == 0 then
    if not (args and args.quiet) then deliver(ctx, { "Nothing new." }, "play") end
    return { ok = true, unread = 0 }
  end
  local sections = {}
  for i, r in ipairs(replies) do
    if #replies > 1 then
      local intro = "Reply " .. i .. " of " .. #replies .. "."
      if r.prompt ~= "" then
        intro = intro .. " You asked: " .. clean.clean(first_words(r.prompt, 14), { skip_code = false })
      end
      sections[#sections + 1] = intro
    end
    for _, sec in ipairs(sections_of(clean.markdown(r.text, s))) do
      sections[#sections + 1] = sec
    end
  end
  local how = (args and args.append) and "append" or "play"
  local res = deliver(ctx, sections, how, nil, block, s.session)
  if res.ok then agents.mark_heard(marker.key, marker.uuid) end
  res.unread = #replies
  return res
end

function M.stop(ctx)
  local where, _, stop_action = M.route(ctx and ctx.client_id)
  if where == "client" and stop_action then
    rex.client.queue(stop_action, {})
  end
  player.stop()
  return { ok = true }
end

function M.skip(delta)
  local pos, n = player.skip(delta, current())
  if not pos then return { ok = false, error = "nothing queued" } end
  return { ok = true, section = pos, of = n }
end

-- Every queued section in the palette, the current one marked; picking one
-- plays from there. Doubles as "where am I?".
function M.pick_section()
  local list = player.sections()
  if #list == 0 then
    rex.ui.pick { title = "Nothing queued", items = { { id = "ok", title = "OK" } } }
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
  local pos, n = player.go(tonumber(pick), current())
  return { ok = pos ~= false, section = pos, of = n }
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
-- a token; a watcher whose token is no longer current exits, so there is
-- never more than one.
local function ensure_watcher()
  local auto = load_json("auto.json")
  if auto.blocks and next(auto.blocks) ~= nil and not watcher_alive() then
    local token = tostring(os.time()) .. "-" .. tostring(math.random(1e9))
    util.write(state_dir() .. "/watch.token", token)
    util.beat(state_dir() .. "/watch.alive") -- claim it before it starts
    util.spawn("watch.lua", "--all", "token=" .. token)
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
  ensure_watcher()
  -- Say it out loud: the confirmation is audio too.
  deliver(ctx, { on and "Auto read on for this pane." or "Auto read off for this pane." }, "append",
    nil, block, session_of(ctx, args))
  return { ok = true, auto = on, block = block }
end

-- Actions ----------------------------------------------------------------------

function M.setup(opts)
  local define = rex.action
  local rex_action = function(spec)
    local run = spec.run
    spec.run = function(ctx, args)
      pcall(M.revive_watcher)
      return run(ctx, args)
    end
    return define(spec)
  end
  M.settings = copy(M.defaults)
  for k, v in pairs(opts or {}) do M.settings[k] = v end
  indicator.enabled = M.settings.indicator ~= false

  local function read_action(name, title, mode)
    rex_action {
      name = name,
      title = title,
      args = { mode = "string?", block = "string?", session = "string?" },
      run = function(ctx, args)
        return M.read(ctx, (args and args.mode) or mode, args)
      end,
    }
  end

  read_action("voice_read", "Voice: Read / Pause", nil)
  read_action("voice_read_reply", "Voice: Read Agent's Last Reply", "reply")
  read_action("voice_read_last", "Voice: Read Last Command Output", "last")
  read_action("voice_read_screen", "Voice: Read Screen", "screen")

  rex_action {
    name = "voice_unread",
    title = "Voice: Read Unread Replies",
    args = { block = "string?", session = "string?", append = "boolean?", quiet = "boolean?" },
    run = function(ctx, args) return M.unread(ctx, args) end,
  }

  rex_action {
    name = "voice_next",
    title = "Voice: Next Section",
    run = function() return M.skip(1) end,
  }

  rex_action {
    name = "voice_prev",
    title = "Voice: Previous Section",
    run = function() return M.skip(-1) end,
  }

  rex_action {
    name = "voice_sections",
    title = "Voice: Sections… (Where Am I)",
    run = function() return M.pick_section() end,
  }

  rex_action {
    name = "voice_stop",
    title = "Voice: Stop",
    run = function(ctx) return M.stop(ctx) end,
  }

  rex_action {
    name = "voice_auto",
    title = "Voice: Auto-Read This Pane On/Off",
    args = { block = "string?", session = "string?" },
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
      deliver(ctx, { "This is " .. name .. ". Here is how a reply would sound when I read it to you." }, "play")
      return { ok = true, voice = pick }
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
      deliver(ctx, { "This is the new reading speed." }, "play")
      return { ok = true, rate = tonumber(pick) }
    end,
  }

  -- Voice input for now: the prompt's text field takes the keyboard's
  -- dictation. A native mic in Rex would replace this.
  rex_action {
    name = "voice_talk",
    title = "Voice: Talk to Pane…",
    args = { enter = "boolean?" },
    run = function(ctx, args)
      local text = rex.ui.input {
        title = "Say it",
        placeholder = "Dictate, then Send",
        confirm = "Send",
      }
      if not text or text == "" then return { ok = false } end
      if not ctx or not ctx.block_id then return { ok = false, error = "no pane" } end
      local send_enter = not (args and args.enter == false)
      rex.block.call("com.superlogical.terminal", "write", {
        block_id = ctx.block_id,
        data = text .. (send_enter and "\r" or ""),
      })
      return { ok = true, chars = #text }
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
      local text, used, err = M.text_for(block_of(ctx, args), args.mode, s)
      if not text then return { ok = false, error = err } end
      local path = args.path or (state_dir() .. "/last.m4a")
      local out, rerr = render.to_file(text, path, s)
      return { ok = out ~= nil, path = out, mode = used, chars = #text, error = rerr, text = text }
    end,
  }

  -- Keys belong to the app you type in, not the server, so the defaults
  -- cover both: Option-Command on a Mac, Ctrl-Alt everywhere else.
  local keys = M.settings.keys
  if keys == nil then keys = M.DEFAULT_KEYS end
  if keys == false then keys = {} end
  local bind = {
    read = "voice_read", stop = "voice_stop", next = "voice_next", prev = "voice_prev",
    unread = "voice_unread", auto = "voice_auto", talk = "voice_talk", voice = "voice_choose",
    sections = "voice_sections",
  }
  for k, action in pairs(bind) do
    local key = keys[k]
    if type(key) == "string" then key = { key } end
    for _, kk in ipairs(key or {}) do rex.bind(kk, action) end
  end

  return M
end

return M
