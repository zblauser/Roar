-- Roar's actions: what the command palette, the keys, the voice pane, the window and scripts run.
--
-- An action gets `ctx`, which says who asks, and its arguments. Rex fills in the first three:
--   client_id    the device, or the command
--   session_id, block_id
--                the pane it's for
--   at           the session the device is in, when that's another one
--   from         the pane it has in view, when that's another one
--   buttons      the voice pane or the strip asks, for whoever pressed something there. They can't
--                show a list or a text box, so they get told in the answer what else to do
--   page         the window asks, on the device that shows it
--   window       the reading is to go to the window
--   wait         seconds the device may still take to connect its sound

local util = require("roar.util")
local settings = require("roar.settings")
local reading = require("roar.reading")
local talk = require("roar.talk")
local render = require("roar.speech.render")
local auto = require("roar.actions.auto")
local check = require("roar.actions.check")
local choose = require("roar.actions.choose")
local open = require("roar.actions.open")
local panes = require("roar.actions.panes")
local read = require("roar.actions.read")
local skip = require("roar.actions.skip")
local speak = require("roar.actions.talk")

local M = {}

-- Some have no Option-Command one: Rex for Mac itself uses those. Keys belong to the app you type
-- in, not to the server, so there's one for a Mac and one for everything else.
M.KEYS = {
  read     = { "alt+cmd+r", "ctrl+alt+r" },
  stop     = { "alt+cmd+.", "ctrl+alt+." },
  next     = { "ctrl+alt+]" },
  prev     = { "ctrl+alt+[" },
  unread   = { "ctrl+alt+u" },
  sections = { "alt+cmd+/", "ctrl+alt+/" },
  talk     = { "alt+cmd+'", "ctrl+alt+'" },
  panes    = { "ctrl+alt+p" },
  window   = { "ctrl+alt+w" },
}

-- What any of them takes: who asks, as above, and for which pane. `client` is the device that
-- pressed one of the buttons.
local COMMON = {
  block = "string?", session = "string?", client = "string?", at = "string?", from = "string?",
  buttons = "boolean?", page = "boolean?", window = "boolean?", wait = "number?",
}

-- Save the reading as an audio file.
local function save_reading(ctx, args)
  local s = settings.get()
  s.session = args.session or ctx.session_id
  local sections, err = reading.of(args.block or ctx.block_id, args.mode, s)
  if not sections then return { ok = false, error = err } end
  local text = table.concat(sections, "\n", sections.start)
  local path, why = render.to_file(text, args.path or util.state_dir() .. "/last.m4a", s)
  return { ok = path ~= nil, path = path, mode = sections.mode, chars = #text, error = why, text = text }
end

local function reads(mode)
  return function(ctx, args)
    if args.connect then return read.connect(ctx, args) end
    return read.read(ctx, args.mode or mode, args)
  end
end

local READ = { mode = "string?", ready = "boolean?", turn = "string?", part = "string?", connect = "boolean?" }
local TURN = { turn = "string?", look = "boolean?", show = "boolean?" }

-- In the order in which "Roar: More…" lists them. The ones with `main` are in the command palette
-- by themselves. `key` is the name in the `keys` setting.
local ACTIONS = {
  {
    name = "roar", key = "pane", main = true, title = "Roar",
    description = "Hear, answer and switch between all your agents, in a pane of its own",
    args = { side = "string?" }, run = open.pane,
  },
  {
    name = "roar_read", key = "read", main = true, title = "Read / Pause",
    description = "An agent's whole reply, or the last command's output. Again to pause and go on.",
    args = READ, run = reads(),
  },
  {
    name = "roar_talk", key = "talk", main = true, title = "Talk",
    description = "Say it, and it's typed into the pane",
    args = { enter = "boolean?", seconds = "number?", keyboard = "boolean?", typing = "boolean?" }, run = speak.talk,
  },
  {
    name = "roar_panes", key = "panes", title = "Read Another Pane…",
    description = "Pick any agent, in any session. New replies come first.",
    args = { pane = "string?", list = "boolean?", show = "boolean?" }, run = panes.pick,
  },
  {
    name = "roar_unread", key = "unread", title = "Read Unread Replies",
    description = "The replies in this pane you haven't heard yet",
    args = { append = "boolean?", quiet = "boolean?" }, run = read.unread,
  },
  {
    name = "roar_read_reply", title = "Read Agent's Last Reply",
    description = "From its start, also when you paused halfway",
    args = READ, run = reads("reply"),
  },
  {
    name = "roar_auto", key = "auto", title = "Auto-Read This Pane On/Off",
    description = "Read each new reply here as soon as it's there",
    run = auto.toggle,
  },
  { name = "roar_stop", key = "stop", title = "Stop", run = skip.stop },
  { name = "roar_next", key = "next", title = "Next Section", run = function(ctx) return skip.skip(ctx, 1) end },
  { name = "roar_prev", key = "prev", title = "Previous Section", run = function(ctx) return skip.skip(ctx, -1) end },
  {
    name = "roar_sections", key = "sections", title = "Sections… (Where Am I)",
    args = { section = "integer?" }, run = skip.pick,
  },
  {
    name = "roar_earlier", key = "earlier", title = "Previous Reply",
    description = "All the agent wrote before your last message, up to the one before",
    args = TURN, run = function(ctx, args) return read.turn(ctx, -1, args) end,
  },
  {
    name = "roar_later", key = "later", title = "Next Reply",
    description = "Forward again, after Previous Reply",
    args = TURN, run = function(ctx, args) return read.turn(ctx, 1, args) end,
  },
  {
    name = "roar_read_last", title = "Read Last Command Output",
    description = "From the last shell prompt on",
    args = READ, run = reads("last"),
  },
  {
    name = "roar_read_screen", title = "Read Screen",
    description = "Only the rows you can see now",
    args = READ, run = reads("screen"),
  },
  {
    name = "roar_window", key = "window", title = "Open in Its Own Window",
    description = "Read, hear and answer your agents beside Rex",
    run = read.window,
  },
  {
    name = "roar_bar", key = "bar", title = "Buttons On/Off",
    description = "Play, Next and Talk along the bottom of this tab",
    run = open.toggle_strip,
  },
  { name = "roar_choose", key = "voice", title = "Choose Voice…", run = choose.voice },
  { name = "roar_rate", title = "Reading Speed…", run = choose.rate },
  { name = "roar_output", key = "output", title = "Choose Output…", run = choose.output },
  { name = "roar_mic", key = "mic", title = "Choose Microphone…", run = choose.mic },
  {
    name = "roar_render", title = "Save Reading as Audio File",
    args = { mode = "string?", path = "string?" }, run = save_reading,
  },
  {
    name = "roar_check", title = "What Works Here…",
    description = "What Roar can do on this device, and what's left to turn on",
    run = check.check,
  },
}

-- Keys -----------------------------------------------------------------------------

local SIGNS = { cmd = "⌘", ctrl = "⌃", alt = "⌥", shift = "⇧" }

local function list(keys) return type(keys) == "string" and { keys } or keys or {} end

-- How the first of these keys that suits a device looks there, for the list.
function M.key_text(keys, platform)
  if platform == "ios" then return nil end
  for _, key in ipairs(list(keys)) do
    if platform == "macos" then
      return (key:gsub("[^+]+", function(part) return SIGNS[part] or part:upper() end):gsub("%+", ""))
    elseif not key:find("cmd", 1, true) then
      return (key:gsub("%a+", function(word) return word:sub(1, 1):upper() .. word:sub(2) end))
    end
  end
end

-- Registering ----------------------------------------------------------------------

-- Who really asks, when the buttons or the page do that for someone.
local function asked_by(ctx, args)
  ctx = ctx or {}
  if args.client then
    return {
      client_id = args.client, session_id = args.session or ctx.session_id, block_id = args.block or ctx.block_id,
      at = args.at, from = args.from, buttons = args.buttons, window = args.window, wait = args.wait,
    }
  end
  if args.page then return { page = true, session_id = args.session, block_id = args.block } end
  return ctx
end

local function run(action, ctx, args)
  args = args or {}
  pcall(auto.ensure_watcher)
  pcall(talk.mend)
  return action.run(asked_by(ctx, args), args)
end

local function args_of(action)
  local args = {}
  for k, v in pairs(COMMON) do args[k] = v end
  for k, v in pairs(action.args or {}) do args[k] = v end
  return args
end

-- "Roar: More…", the list of all that isn't in the palette by itself. With run=NAME it runs that
-- one, for the pane, the window, the watcher and you: `rex do roar_more run=roar_next`. That keeps
-- the palette short, since Rex puts every action there.
local function more(actions, keys)
  local args = { run = "string?" }
  for _, action in ipairs(ACTIONS) do
    for k, v in pairs(args_of(action)) do args[k] = v end
  end
  local function pick(ctx)
    local client = ctx and ctx.client_id and rex.call("client.inspect", { client_id = ctx.client_id }) or {}
    local platform = ((client.client or {}).info or {}).platform
    local items = {}
    for _, action in ipairs(ACTIONS) do
      if not action.main then
        items[#items + 1] = {
          id = action.name, title = action.title, subtitle = action.description,
          detail = M.key_text(keys[action.key], platform),
        }
      end
    end
    return rex.ui.pick { title = "Roar", placeholder = "Filter", items = items }
  end
  return {
    name = "roar_more",
    title = "Roar: More…",
    description = "Other panes and replies, auto-read, voice, speed, sound and microphone",
    args = args,
    run = function(ctx, given)
      local name = given and given.run
      if not name then
        name, given = pick(ctx), nil
        if not name then return { ok = false } end
      end
      if not actions[name] then return { ok = false, error = "no action " .. tostring(name) } end
      return run(actions[name], ctx, given)
    end,
  }
end

-- Give Rex the actions and keys. With `all` every action is in the palette by its own name.
function M.setup(keys, all)
  if keys == nil then keys = M.KEYS end
  keys = keys or {}
  local actions = {}
  for _, action in ipairs(ACTIONS) do
    actions[action.name] = action
    local by_name = action.main or all
    if by_name then
      rex.action {
        name = action.name,
        title = action.title == "Roar" and "Roar" or "Roar: " .. action.title,
        description = action.description,
        args = args_of(action),
        run = function(ctx, args) return run(action, ctx, args) end,
      }
    end
    for _, key in ipairs(list(keys[action.key])) do
      rex.bind(key, by_name and action.name or function(ctx) return run(action, ctx) end)
    end
  end
  rex.action(more(actions, keys))
end

return M
