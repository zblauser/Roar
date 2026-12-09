# rex-voice

Your [Rex](https://www.superlogical.com/rex) server reads to you. Press a key and the pane you're looking at is read out loud: an agent's last reply, a command's output, whatever is on screen. Turn on auto-read and every agent reply is read the moment it finishes.

Pure Lua, running inside Rex. It speaks through the speech engine your computer already has, so there's nothing else to install, no network and no tokens.

## Install

Tested with Rex 1.0.2-preview.2 on macOS.

**Clone into Rex's config folder:**

```sh
# macOS and Linux
git clone https://github.com/zblauser/rex-voice ~/.config/rex/rex-voice

# Windows (PowerShell)
git clone https://github.com/zblauser/rex-voice "$env:APPDATA\rex\rex-voice"
```

Then add one line to `init.lua` in that same folder (create the file if you don't have one):

```lua
require("rex-voice").setup()
```

and run `rex config reload`. That's it.

**Or with [Amber](https://github.com/rawnly/amber)**, the Rex plugin manager:

```lua
amber.setup({
  plugins = {
    { "zblauser/rex-voice" },
  },
})
```

then `amber install`. Settings go in `opts = { ... }`. Use one way or the other, not both.

**Update:** `git pull` in the folder (or `amber update`), then `rex config reload`.
**Remove:** delete the `require` line and the folder (with Amber: delete the entry, then `amber clean`).

## Keys

| Mac | Windows / Linux | Does |
| --- | --- | --- |
| ⌥⌘R | Ctrl+Alt+R | Read the pane. Press again to pause, and again to pick up where it stopped |
| ⌥⌘] / ⌥⌘[ | Ctrl+Alt+] / [ | Next / previous section (a paragraph, list item or heading) |
| ⌥⌘/ | Ctrl+Alt+/ | List the sections, see where you are, jump to one |
| ⌥⌘U | Ctrl+Alt+U | Read the agent replies you haven't heard yet |
| ⌥⌘. | Ctrl+Alt+. | Stop |

While it reads, the pane's label shows where it is: `▶ 3/12 · shell`, or `⏸ 3/12 · shell` when paused. Every Rex app viewing the session sees it. The label goes back to normal when it's done.

Everything is also in the command palette under **Voice:**, including **Auto-Read This Pane On/Off**, **Choose Voice…** and **Reading Speed…**.

## What it reads

**Coding agents:** like the read-aloud button in a chat app. It reads the agent's last reply from the agent's own transcript, not from the screen, so it gets the whole reply with exact boundaries, leaves out tool calls, and skips code blocks ("bash code block skipped."). Claude Code is supported today; other agents are read from the screen until they get an adapter (see [Adding an agent](#adding-an-agent)).

**Everything else:** output since the last shell prompt, read with an ear for terminals. It skips box borders, spinners and status lines, says `✓` as "done", reads a URL as "a link to example.com", shortens long paths to the file name, and says "a hash" and "an ID" instead of spelling out commit hashes and UUIDs.

**Unread replies:** when you come back to a pane, ⌥⌘U reads every reply you missed, oldest first. Each one starts with "Reply 2 of 3. You asked: …" so you know which one you're hearing.

**Auto-read:** turn it on for a pane from the palette, and each new agent reply is read when the agent finishes. If something is already playing, the new reply waits its turn.

## Voices

rex-voice uses whatever speech engine your computer has:

| System | Engine | Better voices |
| --- | --- | --- |
| macOS | `say` | System Settings > Accessibility > Spoken Content > System Voice > Manage Voices. The Premium voices (Ava, Zoe, Evan…) sound far better than the defaults. |
| Windows | Windows speech (SAPI) | Settings > Time & language > Speech > Add voices |
| Linux | `espeak-ng`, `espeak`, `spd-say` or `festival`, whichever is installed | Install one with your package manager, e.g. `espeak-ng` |

Then pick one with **Voice: Choose Voice…**. The first row, **System Voice**, follows your system setting, which on a Mac can be a Siri voice the list doesn't show. Voice and speed are saved for next time.

## Where the sound comes out

On the device where you pressed the key.

- **The Rex app on the same computer as the server:** that computer speaks.
- **A Rex app that can play audio itself** (a `client.speak` action): rex-voice sends it the text and that device speaks. No Rex app has this yet; rex-voice will use it as soon as one does.
- **Anything else, such as the iPhone app today:** you get a "this device can't play audio yet" notice, instead of sound coming out of a computer in another room.

## Settings

All optional:

```lua
require("rex-voice").setup {
  renderer = "auto",     -- or macos | windows | espeak-ng | espeak | spd-say | festival
  voice = nil,           -- nil = system voice, e.g. "Zoe (Premium)"
  rate = 190,            -- words per minute
  mode = "auto",         -- what ⌥⌘R reads: auto | reply | last | screen | all
  skip_code = true,      -- say "Some code." instead of reading code
  max_unread = 5,        -- most replies ⌥⌘U reads at once
  indicator = true,      -- progress in the pane's label
  claude_dir = nil,      -- Claude Code's data folder; default $CLAUDE_CONFIG_DIR or ~/.claude
  prompt_patterns = nil, -- Lua patterns for your shell prompt, if "last" misses it
  drop_patterns = nil,   -- Lua patterns for lines that should never be read
  keys = nil,            -- nil = the keys above, false = none, or your own:
  -- keys = { read = "ctrl+shift+r", stop = "ctrl+shift+s", next = ..., prev = ...,
  --          unread = ..., sections = ..., auto = ..., talk = ..., voice = ... },
}
```

## Privacy

Nothing leaves your machine. rex-voice reads the pane and the agent's transcript from disk, speaks through your system's own engine, and makes no network calls. Its state (settings, the play queue, which replies you've heard) is kept in `~/.local/state/rex-voice` (`%LOCALAPPDATA%\rex-voice` on Windows).

## Troubleshooting

- **No sound:** check that your engine speaks on its own (`say hello` on a Mac, `espeak-ng hello` on Linux). Then try **Voice: Read Screen** from the palette.
- **A key does nothing:** another binding may have it. `rex keymap | grep voice` shows what rex-voice bound; pick your own with the `keys` setting.
- **It reads the screen instead of the agent's reply:** the agent needs an adapter (Claude Code has one). If you moved Claude Code's data folder, set `claude_dir` or `CLAUDE_CONFIG_DIR`.
- **"This device can't play audio yet":** you pressed the key in a Rex app on another device, such as the iPhone. See [Where the sound comes out](#where-the-sound-comes-out).

## Adding an agent

An agent adapter is a small table in `lua/rex-voice/agents.lua`. Rex tells it the pane's foreground process (`pid`, `argv0`, `path`, `cwd`); the adapter finds that agent's transcript on disk.

```lua
local myagent = { name = "myagent" }

-- Is this pane running the agent?
function myagent.detect(proc) return proc.argv0 == "myagent" end

-- The last reply as markdown, plus a session id and a turn with a `last`
-- id (used to remember what you've heard). nil and a reason to fall back
-- to reading the screen.
function myagent.reply(proc, opts) ... end

-- Optional: replies you haven't heard, for ⌥⌘U.
function myagent.unread(proc, opts, marker_for) ... end

-- Optional: "busy" or "idle", for auto-read.
function myagent.status(proc, opts) ... end

M.adapters[#M.adapters + 1] = myagent
```

The Claude Code adapter in the same file is the worked example, and its transcript parsing is a pure function with tests. Pull requests for other agents are welcome.

## How it works

| File | Job |
| --- | --- |
| `init.lua` | Lets `require("rex-voice")` find the plugin when cloned into the config folder |
| `lua/rex-voice/init.lua` | Setup, actions, keys, and deciding which device should play |
| `lua/rex-voice/agents.lua` | Agent adapters: find an agent's transcript, its last reply, unread replies, busy/idle |
| `lua/rex-voice/extract.lua` | Pick what to read from the screen when there's no transcript |
| `lua/rex-voice/clean.lua` | Turn terminal text and markdown into something worth listening to |
| `lua/rex-voice/render.lua` | The speech engines, one small table each |
| `lua/rex-voice/queue.lua` | The play queue: play, pause, resume, skip, append |
| `lua/rex-voice/player.lua` | Background script (`rex do player.lua`) that speaks the queue a section at a time |
| `lua/rex-voice/watch.lua` | Background script for auto-read; runs only while some pane has it on |
| `lua/rex-voice/indicator.lua` | The `▶ 3/12` pane label |
| `lua/rex-voice/util.lua` | The few things that differ between macOS, Linux and Windows |

Rex config has no timers, so the actions only change files, and two small background scripts started with `rex do` do the timed work: the player notices a pause or skip within a fraction of a second, and the auto-read watcher starts when a pane turns auto-read on and exits when none has it.

## Tests

```sh
rex do ./tests/run.lua        # unit tests, in Rex's own Lua
rex do ./tests/install.lua    # loads both ways: cloned into the config folder, and through Amber
rex do ./tests/load.lua --action voice_render mode=reply path=/tmp/reply.m4a
```

macOS is tested. The Windows and Linux engines are written to their documented interfaces but not yet tried on those systems; reports welcome.

## License

MIT. See [LICENSE](LICENSE).
