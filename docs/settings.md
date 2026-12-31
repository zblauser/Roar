# Settings

All of them are optional, and these are the defaults. What you pick in the command palette (voice, speed, output,
microphone) is remembered and wins over them.

```lua
require("roar").setup {
  -- listening
  renderer = "auto",     -- or macos | windows | espeak-ng | espeak | spd-say | festival
  voice = nil,           -- nil = system voice, e.g. "Zoe (Premium)" or "Heart (Kokoro)"
  rate = 190,            -- words per minute
  device = nil,          -- macOS: the output to read through, e.g. "AirPods"; nil = system output
  speaker = true,        -- use Rex Speaker for a phone, when that's set up, instead of the window
  mode = "auto",         -- what ⌥⌘R reads: auto | reply | last | screen | all
  skip_code = true,      -- say "Some code." instead of reading code
  max_chars = 50000,     -- where one message is cut off, about 45 minutes
  max_unread = 5,        -- how many of your messages back ⌃⌥U goes at most
  notes = true,          -- false = leave out the lines an agent writes between tool calls
  locale = "en_",        -- the languages Choose Voice… lists; "" = all of them
  claude_dir = nil,      -- Claude Code's data folder; nil = $CLAUDE_CONFIG_DIR or ~/.claude
  prompt_patterns = nil, -- Lua patterns for your shell prompt, if ⌥⌘R misses it
  drop_patterns = nil,   -- Lua patterns for lines that should never be read

  -- talking
  listener = "auto",     -- auto | whisper | keyboard (always the text box)
  mic = nil,             -- the microphone, e.g. "AirPods"; nil = system input
  send = true,           -- offer Send first; false = Type Only first
  language = "en",       -- the language you talk in; "auto" with a multilingual model
  listen_prompt = nil,   -- words to expect, e.g. "numogram, Hermes"; false = none
  whisper_model = nil,   -- a ggml model file; nil = the biggest in ~/.local/share/roar/models
  whisper_bin = nil,     -- whisper-cli; nil = ~/.local/share/roar/bin, then PATH
  recorder = "auto",     -- auto | native (macOS) | ffmpeg | sox | arecord
  max_talk = 600,        -- seconds before a recording stops by itself

  -- both
  commands = "few",      -- "all" = every action in the command palette, by its own name
  look = "auto",         -- "text" or "drawn": how the voice pane looks, and a phone gets it instead of the window
  icons = nil,           -- pictures for chats, by name: { api = "server.rack", docs = "🦊" }, SF Symbols or emoji
  indicator = true,      -- show progress in the pane's label
  keys = nil,            -- nil = the keys above, false = none, or your own:
  -- keys = { read = "ctrl+shift+r", talk = "ctrl+shift+t", stop = ..., next = ..., prev = ...,
  --          unread = ..., panes = ..., window = ..., sections = ..., pane = ..., bar = ..., auto = ...,
  --          voice = ..., output = ..., mic = ..., earlier = ..., later = ... },
}
```

`rex keymap | grep roar` shows the keys that are bound.
