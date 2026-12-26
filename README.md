<h1 align="center">rex-voice</h1>

<p align="center">
  <b>Hear your coding agents in <a href="https://www.superlogical.com/rex">Rex</a>. Talk back to them.</b>
</p>

<p align="center">
  One pane for all of them, on your computer and your phone.<br>
  It runs on your own machine: no cloud, no API keys.
</p>

<p align="center">
  <a href="https://github.com/zblauser/rex-voice/releases"><img alt="release" src="https://img.shields.io/github/v/tag/zblauser/rex-voice?label=release&color=5fb3b3"></a>
  <img alt="written in Lua" src="https://img.shields.io/badge/written%20in-Lua-2c2d72">
  <img alt="no cloud" src="https://img.shields.io/badge/cloud-none-3c414b">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-3c414b"></a>
</p>

<p align="center">
  <img src="docs/pane.png" width="860" alt="The voice pane, three times. Left: a reply being read under the question it answers, with the current paragraph lit, and below it how far it is and round buttons: the keyboard, Previous, Pause, Next and the microphone. Middle: the list of agents, with how their last message begins, and which one needs you, has something new or is working. Right: talking, with the words so far, the time, a wave, and buttons to cancel, keep and send.">
  <br>
  <sub>This is a terminal pane. macOS draws the interface, and Rex shows it with the Kitty graphics protocol.</sub>
</p>

- **Listen.** An agent's whole reply, or any command's output, read out loud by your system's own voice.
- **Talk.** Say what's next, watch the words appear, and send them.
- **Keep up.** See which agent needs you and which has something new, in every session, and switch with a click.
- **Go hands-free.** With auto-read on, a reply is read the moment it's done.
- **Walk away.** It works from Rex on an iPhone or iPad too, with nothing to install there.

## Install

1. Clone it into Rex's config folder:

   ```sh
   git clone https://github.com/zblauser/rex-voice ~/.config/rex/rex-voice
   ```

2. Add this line to `~/.config/rex/init.lua` (create the file if you don't have one):

   ```lua
   require("rex-voice").setup()
   ```

3. Run `rex config reload`, and pick **Voice: Open** in the command palette. Or press <kbd>⌥⌘R</kbd> in any pane to have it read.

**To talk as well**, run this once. It sets up [whisper.cpp](https://github.com/ggml-org/whisper.cpp), an English model (190 MB) and a small recorder:

```sh
sh ~/.config/rex/rex-voice/scripts/get-whisper.sh
```

<details>
<summary><b>Amber, Windows, Linux, updating and removing</b></summary>

<br>

**[Amber](https://github.com/rawnly/amber)**, the Rex plugin manager, instead of cloning: add the plugin, then run `amber install`. Settings go in `opts = { ... }`.

```lua
amber.setup({
  plugins = {
    { "zblauser/rex-voice" },
  },
})
```

**Windows:** the config folder is `%APPDATA%\rex`.

```powershell
git clone https://github.com/zblauser/rex-voice "$env:APPDATA\rex\rex-voice"
```

**Linux:** reading needs one of `espeak-ng`, `espeak`, `spd-say` or `festival`. Talking needs `ffmpeg`, SoX or `arecord`.

**`get-whisper.sh`** uses the `whisper-cli` on your PATH if there is one, and otherwise builds it from source, which takes a minute or two and needs `git`, `cmake` and a C++ compiler. Everything goes in `~/.local/share/rex-voice`. For another model, name it: `sh scripts/get-whisper.sh large-v3-turbo-q5_0`. With Amber, the script is in the folder Amber keeps the plugin in.

**Update:** `git pull` in the folder (or `amber update`), then `rex config reload`.

**Remove:** delete the `require` line and the folder (with Amber, delete the entry, then `amber clean`). Delete `~/.local/share/rex-voice` and `~/.local/state/rex-voice` too.

</details>

## The voice pane

**Voice: Open** gives it a tab of its own. It belongs to no other pane, so it stays when those close, and Rex can put it anywhere: beside a pane, in another tab, or floating. It wears your Rex theme, light or dark.

- **Listen.** Play starts right after your last message. **Earlier** goes back a reply at a time, and what you went back to stays when a new one comes in. A click on a paragraph starts there.
- **Answer.** The box is a real text field. Or click the microphone and talk: **✓** leaves the words in the box to go over, **↑** sends them.
- **Watch.** You see what an agent writes while it's still at it, and a reading goes on with what it adds.
- **Switch.** Click the name at the top for all your agents. A dot there means that another one needs you or has something new. What you were typing waits for you.
- **Tell them apart.** Click the picture beside the name to pick another one: a symbol, or any emoji.
- **Keep your hands on the keyboard.** While the box is empty, <kbd>Space</kbd> plays and pauses, <kbd>←</kbd> <kbd>→</kbd> skip and <kbd>↑</kbd> <kbd>↓</kbd> scroll.

The drawn pane takes a Rex server on a Mac. On Linux and Windows, or with `look = "text"` in the [settings](#settings), the same pane is made of text.

**Only the buttons:** **Voice: More…** > **Buttons On/Off** puts a slim strip along the bottom of a tab. It works the pane you were last in, or an agent you pick by the name on it.

<p align="center">
  <img src="docs/buttons.png" width="720" alt="The strip in three states. Idle: Play, Next, Talk, the agent's name and an arrow up. Reading: Pause, Next, Talk, the name, the arrow and 3/12. Listening: Cancel, Type and Send, with the time, a level meter and the last two lines of what was said.">
</p>

## On your phone

1. In Rex on your iPhone or iPad, turn on **Remote Control** in Settings > General. With it, rex-voice opens a proper text field for you, with autocorrect and dictation, and puts the phone's keyboard away when a tap brings it up.
2. Pick **Voice: Open** in the command palette there.

There are two ways to hear it:

| | In the pane | In a window |
| :-- | :-- | :-- |
| **Needs** | [Rex Speaker](#rex-speaker), turned on once | nothing |
| **Play** | is heard right away | opens a page inside Rex. The first time, tap **Tap to listen** there |
| **When you leave Rex** | the reading waits, and goes on when you're back | it plays on like music, also with the phone locked |

Without Rex Speaker, Play opens the window. With it, the button beside the progress moves the reading there, from the same second.

<p align="center">
  <img src="docs/phone.png" width="860" alt="The window on a phone, three times. Left: the list of agents. One needs you, two have something new, one is at work. Middle: a reply being read under the question it answers, with the current paragraph lit, and below it the player and a box to type in. Right: talking, with the words so far in the box, a wave, the time, and buttons to cancel, keep and send.">
</p>

The window has the conversation, a box, the microphone and all your agents too. The lock screen shows the agent's name and the whole reply as one track, and the buttons on your headphones work. Closing the window pauses the reading; Play goes on from there. On a computer, <kbd>⌃⌥W</kbd> opens it in the browser, beside your sessions.

### Rex Speaker

Rex 1.1 can carry sound between the phone and your Mac. It's an experimental feature. With it, Talk hears the phone's microphone, and auto-read follows you to the phone.

<details>
<summary><b>How to turn it on</b></summary>

<br>

1. **On the Mac running the server**, update Rex, then update its server in Rex > Settings > Server. That restarts the server and ends everything running in your sessions.
2. **Still on the Mac**, turn on **Rex Microphone** in Rex > Settings > Developer > Experimental Features, and install its driver in the window that opens.
3. **On the phone**, turn on **Microphone and Speaker** in Rex > Settings > Developer Mode.

Rex for iPhone and iPad lets go of the sound when you go straight from one tab to another. rex-voice connects it again: the first time you press Play there, another pane shows for a moment.

</details>

## Keys

| Mac | Windows, Linux | |
| :-- | :-- | :-- |
| <kbd>⌥⌘R</kbd> | <kbd>Ctrl+Alt+R</kbd> | **Read** the pane, pause, and pick up where it stopped |
| <kbd>⌥⌘'</kbd> | <kbd>Ctrl+Alt+'</kbd> | **Talk** to the pane, and once more to send |
| <kbd>⌃⌥]</kbd> <kbd>⌃⌥[</kbd> | <kbd>Ctrl+Alt+]</kbd> <kbd>Ctrl+Alt+[</kbd> | Next or previous section |
| <kbd>⌃⌥U</kbd> | <kbd>Ctrl+Alt+U</kbd> | Read the replies you haven't heard yet |
| <kbd>⌃⌥P</kbd> | <kbd>Ctrl+Alt+P</kbd> | Read another pane, picked from a list |
| <kbd>⌃⌥W</kbd> | <kbd>Ctrl+Alt+W</kbd> | Open the pane in a window |
| <kbd>⌥⌘/</kbd> | <kbd>Ctrl+Alt+/</kbd> | List the sections and jump to one |
| <kbd>⌥⌘.</kbd> | <kbd>Ctrl+Alt+.</kbd> | Stop reading, or cancel a Talk |

On a Mac, <kbd>⌃⌥</kbd> works for all of them. The command palette has **Voice: Open**, **Voice: Read / Pause**, **Voice: Talk** and **Voice: More…**, which lists the rest: auto-read, voice, speed, output, microphone and so on.

The pane's label shows what's going on, on every device: `▶ 3/12` while it reads, `⏸ 3/12` when paused, `🎙️ listening` while you talk.

## Listen

<p align="center">
  <img src="docs/demo.svg" width="720" alt="rex-voice reading a Claude Code reply aloud in a Rex pane: the pane's label counts sections, and captions show what is being said">
  <br>
  <sub>Recorded live in Rex. A README can't play sound, so the captions show what was spoken.</sub>
</p>

- **Coding agents** are read from their own transcript, not from the screen: all they wrote since your last message, without tool calls and code blocks. Claude Code and [hako](https://github.com/mithraeums/hako-code) work today, and [an adapter](#adding-an-agent) adds another. Until then its pane is read from the screen.
- **Everything else** is read from the last shell prompt on, cleaned up for the ear: no box borders, spinners or status lines, `✓` is "done", a URL is "a link to example.com", and a commit hash is just "a hash".
- **What you missed** comes oldest first, each with a reminder: "Reply 2 of 3. You asked…"
- **Auto-read** is per pane, under **Voice: More…**. If something is already playing, the new reply waits its turn.

The voice is your computer's own. On a Mac, get a Premium one (Ava, Zoe, Evan…) in System Settings > Accessibility > Spoken Content > System Voice > Manage Voices: they sound far better than the default. Then pick it with **Voice: More…** > **Choose Voice…**.

## Talk

Press <kbd>⌥⌘'</kbd>, wait for **Listening**, and speak for as long as you like. Nothing is sent until you say so: **Send** types it into the pane and presses Return, **Type** only types it, and **Cancel** throws the recording away.

whisper.cpp writes it down while you're still talking, so after Send there are only the last words to wait for, a few seconds on a 2018 Intel Mac. It's told the names in the reply you're answering, so `setPositionState` comes out as that. A reading pauses while you talk, so rex-voice never hears itself.

While a program waits for you to pick something, such as Claude Code asking for permission, nothing is typed there: Return would pick for you.

## Settings

<details>
<summary><b>All optional. Show the defaults</b></summary>

<br>

```lua
require("rex-voice").setup {
  -- listening
  renderer = "auto",     -- or macos | windows | espeak-ng | espeak | spd-say | festival
  voice = nil,           -- nil = system voice, e.g. "Zoe (Premium)"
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
  whisper_model = nil,   -- a ggml model file; nil = the biggest in ~/.local/share/rex-voice/models
  whisper_bin = nil,     -- whisper-cli; nil = ~/.local/share/rex-voice/bin, then PATH
  recorder = "auto",     -- auto | native (macOS) | ffmpeg | sox | arecord
  max_talk = 600,        -- seconds before a recording stops by itself

  -- both
  commands = "few",      -- "all" = every action in the command palette, by its own name
  look = "auto",         -- "text" = the voice pane made of text instead of pictures
  icons = nil,           -- pictures for chats, by name: { api = "server.rack", docs = "🦊" }; SF Symbols or emoji
  indicator = true,      -- show progress in the pane's label
  keys = nil,            -- nil = the keys above, false = none, or your own:
  -- keys = { read = "ctrl+shift+r", talk = "ctrl+shift+t", stop = ..., next = ..., prev = ...,
  --          unread = ..., panes = ..., window = ..., sections = ..., pane = ..., bar = ..., auto = ...,
  --          voice = ..., output = ..., mic = ..., earlier = ..., later = ... },
}
```

What you pick in the palette (voice, speed, output, microphone) is remembered and wins over these.

</details>

## Troubleshooting

<details>
<summary><b>No sound, a phone's keyboard in the way, a dead key…</b></summary>

<br>

- **No sound?** Check that your computer speaks at all: `say hello` on a Mac, `espeak-ng hello` on Linux.
- **Wrong speakers?** Pick them with **Voice: More…** > **Choose Output…**. When they're unplugged, rex-voice uses the system output.
- **No sound on your phone?** With Rex Speaker, check that **Microphone and Speaker** is on in the phone's Rex settings. In the window, tap **Tap to listen**. **Voice: More…** > **What Works Here…** on the phone tells more.
- **The phone's keyboard comes up with every tap?** After the second time, the voice pane asks whether to keep it closed there. That takes **Remote Control**. Without it, turn on **Open keyboard manually** in Rex > Settings > Keyboard.
- **"Didn't hear anything"?** Pick another microphone with **Voice: More…** > **Choose Microphone…**, and check that System Settings > Privacy & Security > Microphone allows Rex Server.
- **Talk mishears a name?** Add it to `listen_prompt`.
- **A key does nothing?** Something else may have it. `rex keymap | grep voice` shows what rex-voice bound, and `keys` changes it.
- **It reads the screen instead of the reply?** The agent needs [an adapter](#adding-an-agent). If you moved Claude Code's data folder, set `claude_dir`.

</details>

Something else? `~/.local/state/rex-voice/log` says what rex-voice did and why. Please [open an issue](https://github.com/zblauser/rex-voice/issues) with its last few lines.

## Privacy

rex-voice sends nothing to anyone. It reads the pane and the agent's transcript from disk, speaks through your system's own engine, and writes down what you say with whisper.cpp, all on the computer your Rex server runs on. Only `get-whisper.sh` downloads anything, when you run it.

- **What you say:** a recording is deleted as soon as it's written down or cancelled. The microphone turns itself off when your device disconnects or Rex stops. If the pane closed before your words could be typed, they're kept in `~/.local/state/rex-voice/talk/unsent.txt` until your next Talk.
- **What's read** is kept in `~/.local/state/rex-voice` until the next reading. The sound files go once they're an hour old and new ones are made.
- **The log** never holds what was said or read.
- **The window** is a page served to this computer only (`127.0.0.1`), at an address with a secret in it, while it's open and for a quarter of an hour after. A phone gets to it through Rex's own connection.

## Adding an agent

<details>
<summary><b>An adapter is a small table. Show how</b></summary>

<br>

Adapters live in `lua/rex-voice/agents.lua`. Rex describes the pane's foreground process (`pid`, `argv0`, `path`, `cwd`), and the adapter finds that agent's transcript on disk.

```lua
local myagent = { name = "myagent" }

-- Is this pane running the agent?
function myagent.detect(proc) return proc.argv0 == "myagent" end

-- The conversation, oldest turn first, and a name for it, to remember what
-- you've heard; nil and a reason to fall back to reading the screen. A turn
-- is your message and all the agent wrote before your next one:
--   { prompt = "...", at = "2026-12-23T16:37:12Z", parts = { { text = "markdown", id = "...", run = 1 } } }
-- at is when you said it. Parts with the same run are one message, and one with
-- note = true is a line about its work, not a message for you.
function myagent.turns(proc, opts) ... end

-- Optional: "busy" or "idle", for auto-read, and since when, in seconds, for
-- the list of panes.
function myagent.status(proc, opts) ... end

-- Optional: what you called the conversation, for an agent whose panes are all
-- titled the same.
function myagent.title(proc) ... end

M.adapters[#M.adapters + 1] = myagent
```

The ones for Claude Code and hako in the same file are worked examples, and their transcript parsing is pure functions with tests. Pull requests for other agents are welcome.

Without an adapter, an agent that tells Rex what it's doing, through the [program status protocol](https://www.superlogical.com/rex/docs/build/program-status), is on the list of panes all the same.

</details>

## Under the hood

<details>
<summary><b>Twenty-three Lua files, a page and six scripts. Show the tour</b></summary>

<br>

The plugin is in `lua/rex-voice/`. The `init.lua` at the top only lets `require("rex-voice")` find it when it's cloned into the config folder.

| File | Job |
| :-- | :-- |
| `init.lua` | Setup, actions and keys, and which device should speak and listen |
| `agents.lua` | Finds the agents, their transcripts, what they told you, what you haven't heard, and whether they're busy |
| `extract.lua` | Picks what to read: the agent's reply, or the right part of the screen |
| `clean.lua` | Turns terminal text and markdown into something worth listening to |
| `render.lua` | The speech engines, one small table each, and the outputs they play to |
| `queue.lua` | The play queue: play, pause, resume, skip, append |
| `player.lua` | Background script that speaks the queue, a section at a time |
| `play.js` | Plays a section on a Mac, from any second of it, also into Rex Speaker, where `say` can't |
| `clips.lua` | Has speech made on a Mac before it's needed, so Play starts at once |
| `speak.js` | Makes it, with the voice kept loaded |
| `watch.lua` | Background script for auto-read; runs only while some pane has it on |
| `bar.lua` | The voice pane and the strip of buttons: what's clicked and typed |
| `face.lua` | What the voice pane shows, for `paint.js` to draw |
| `paint.js` | Draws it with macOS's own font and symbols, as pictures for the terminal |
| `board.lua` | The voice pane made of text, for where it can't be drawn, and the text field of both |
| `page.lua` | Background script for the window: what to play and show, and what was tapped or typed |
| `page.html` | The window itself, a page: plays the sound, shows the text, takes the mic and what you type |
| `http.pl` | The web server `page.lua` talks to that page through |
| `talk.lua` | Background script for Talk: records, has it written down, and types it into the pane |
| `listen.lua` | The recorders and whisper.cpp |
| `phrases.lua` | Finds the pauses in a recording while it's being made |
| `scribe.lua` | Decides what whisper listens to next, and when a sentence is settled |
| `audio.lua` | Rex Speaker and Rex Microphone: is a phone connected to them? |
| `join.lua` | Connects it to them again, once it has let go |
| `indicator.lua` | The `▶ 3/12` and `🎙️ listening` labels |
| `later.lua` | Has Rex do something without the voice pane waiting for it |
| `util.lua` | What differs between macOS, Linux and Windows, and small file helpers |
| `scripts/get-whisper.sh` | Sets up what Talk needs, in `~/.local/share/rex-voice` |
| `scripts/rec.c` | The recorder for macOS, which `get-whisper.sh` builds |

Rex gives an action 30 seconds and no timers, so the actions only change files, and small scripts started with `rex do` do what takes longer.

**The player** notices a pause or a skip within a fraction of a second. When the phone it plays on is gone, it remembers the second it stopped at and waits. The window is a second player for the same queue, so every key and action works on it too. It fetches a whole reply right away, because a phone in a pocket soon loses its connection, and plays silence between replies, because a phone puts a silent page to sleep.

**The voice pane** is one script that draws and takes the taps, and never waits: what takes a while is done by others. `paint.js` keeps the conversation in tiles, so scrolling moves pictures and draws none, and sends no picture twice. What the next tap may lead to is drawn while nothing happens, and goes to a phone ahead, no faster than a weak signal takes it. Then a tap only has to put it in place.

A phone that connects gets the pictures once it has loaded its terminals, half a second later, since Rex sends those that are already there uncompressed. One that drops out and is back within a minute has them still: Rex goes on where its terminal was, as long as nothing got lost on the way, so the pane writes nothing until then.

**Talk:** whisper hears half a minute at a time and loses words past that, so it's given the recording in phrases, cut where you pause. By itself, half a sentence comes back as a whole one, so each time it listens again from the last sentence that's settled: one that still ends in the same place once whisper has heard what comes after it.

</details>

<details>
<summary><b>Tests</b></summary>

<br>

```sh
rex do ./tests/run.lua        # unit tests, in Rex's own Lua
rex do ./tests/install.lua    # loads both ways: cloned, and through Amber

# End to end, on a throwaway Rex server and a silent output such as BlackHole
REXVOICE_E2E_DEVICE="BlackHole 2ch" sh tests/e2e.sh [path/to/rex]
```

The end-to-end test has a stand-in agent and a stand-in phone, reads, skips, clicks, types and talks with them, with and without the window, and leaves your own Rex server and settings alone.

</details>

Tested on macOS with Rex 1.0.2, 1.1.0-preview.3 and 1.1.0-preview.4. The Windows and Linux parts are written to their documented interfaces and haven't been tried there yet, so reports are welcome.

## License

[MIT](LICENSE). Rex and its logo are Superlogical's, who have no part in this plugin. The window shows the icon of the Rex on your Mac; it isn't in this repo.
