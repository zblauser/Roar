-- What setup{} was given, and what was chosen since in the command palette, which is kept in
-- <state>/settings.json and counts more.

local util = require("roar.util")

local M = {}

M.defaults = {
  -- Reading
  renderer = "auto",     -- auto | macos | windows | espeak-ng | espeak | spd-say | festival
  voice = nil,           -- nil = the system voice
  rate = 190,            -- words per minute
  locale = "en_",        -- filter for the voice picker; nil = every language
  device = nil,          -- macOS: the output to read through, e.g. "AirPods"; nil = the system output
  speaker = true,        -- Rex 1.1+: read through Rex Speaker to a device listening to the session
  mode = "auto",         -- auto | reply | last | screen | all
  skip_code = true,
  notes = true,          -- false: leave out the lines an agent writes between tool calls
  max_chars = 50000,     -- where one message is cut off: about 45 minutes
  max_unread = 5,        -- how many of your messages back unread replies go at most
  prompt_patterns = nil, -- Lua patterns for the start of a shell prompt
  drop_patterns = nil,   -- and for lines never to read
  claude_dir = nil,      -- where Claude Code keeps its data; nil = ~/.claude
  -- Talk
  listener = "auto",     -- auto | whisper | keyboard: how it turns what you say into text
  recorder = "auto",     -- auto | native (macOS) | ffmpeg | sox | arecord
  mic = nil,             -- the microphone it records here, e.g. "AirPods"; nil = the system input
  language = "en",       -- the language you talk in; "auto" with a multilingual model
  whisper_bin = nil,     -- whisper-cli; nil = Roar's data folder, then PATH
  whisper_model = nil,   -- a ggml model file; nil = the biggest in ~/.local/share/roar/models
  listen_prompt = nil,   -- words to expect, such as project names; nil = Roar's list, false = none
  send = true,           -- press Return after typing what you said
  max_talk = 600,        -- seconds; a recording stops by itself after this
  -- Rex
  look = "auto",         -- the voice pane is drawn on a computer, and text on a phone, where
                         -- that's faster; or "text" or "drawn" everywhere
  icons = nil,           -- pictures for chats, by name: { api = "server.rack", docs = "🦊" }
  indicator = true,      -- show "▶ 3/12" in the pane's label while reading
  commands = "few",      -- few | all: with all, every action is in the palette by its own name
  keys = nil,            -- nil = the default keys, see actions/init.lua; false = none; or your own
}

local given = {}

function M.setup(opts)
  given = {}
  for k, v in pairs(M.defaults) do given[k] = v end
  for k, v in pairs(opts or {}) do given[k] = v end
end

-- A copy of the settings as they are now, for the caller to add to.
function M.get()
  local s = {}
  for k, v in pairs(given) do s[k] = v end
  for k, v in pairs(util.recall("settings")) do s[k] = v end
  return s
end

function M.save(key, value)
  local saved = util.recall("settings")
  saved[key] = value
  util.keep("settings", saved)
end

return M
