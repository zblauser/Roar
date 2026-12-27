# Changelog

## [v0.2.1] - 2026-12-27

- iPhone and iPad with Rex Speaker: Play right after you come back to Rex waits for the phone, which connects its sound by itself within a few seconds. Before, another pane covered yours meanwhile, and on a slow line that kept the sound from coming back.
- A way to connect the sound that has stopped working on a device is forgotten, instead of being tried each time you come to the pane.
- Rex 1.0: an earlier reply you've gone back to right after asking something stays in view when the agent is done.

## [v0.2.0] - 2026-12-26

**A voice pane**

- **Voice: Open** opens a tab with everything in it: the conversation, the player, a box to type in, and all your agents, in every session. It belongs to no other pane: when the one it's for closes, it goes on with another.
- It looks like an app and wears your Rex theme. macOS draws it, and Rex shows the pictures in the terminal. On Linux and Windows, or with `look = "text"`, it's made of text.
- What an agent writes shows up while it's still at work, and a reading goes on with it. On a Mac the speech is made ahead, so Play starts at once.
- It answers at once: what you may tap next is drawn, and on your phone, before you tap it. Come back to Rex within a minute and it's all still there.
- The box works like a text field on a web page. On an iPhone or iPad a button opens Rex's own, and the pane can keep the phone's keyboard closed while you're in it.
- Every chat has a picture, to tell them apart: click it to pick a symbol or any emoji. The `icons` setting does it by name.
- **Buttons On/Off** is the small version: a strip with Play, Next and Talk along the bottom of a tab.

**Talk back**

- **Voice: Talk** (⌥⌘') is a mic for Rex. Talk for as long as you like, and **Send** types it into the pane and presses Return. whisper.cpp writes it down on your own computer while you speak, and then the recording is deleted.
- It's told the names in the reply you're answering, so they come out right: 29 of 34 on 16 test recordings, against 13 without.
- `scripts/get-whisper.sh` sets it up: whisper.cpp, an English model and a small recorder for the Mac.
- Nothing is typed while a program waits for you to pick something, such as Claude Code asking for permission. Return would have picked.

**On your phone**

- Readings play on the iPhone or iPad you ask from, and Talk hears its microphone, with nothing to install there.
- With Rex 1.1's experimental Rex Speaker, the sound comes right from the pane. Leave the app and the reading waits for you. Back within five minutes it goes on by itself, from the same second.
- Without it, or with the button beside the progress, a window inside Rex plays the reading, also with the phone locked: one track on the lock screen, with the agent's name.

**In a window**

- **Open in Its Own Window** (⌃⌥W) shows an agent beside your sessions, to read, hear and answer: in the browser on a computer, inside Rex on a phone.

**What's read**

- A reply is read whole, always, from right after your last message. Before, the reading could start halfway, stop at 6,000 characters or read the raw screen: after Claude Code compacted the conversation, after a slash command or a stop, and when a background task ended. On 793 real turns the old version missed the end 124 times, this one never.
- Previous, from the first section, goes back to the reply before that, and so on through the conversation. It stays there when the agent answers, and says that there's a new reply.
- A question with answers to pick from is read too.
- **Read Another Pane…** (⌃⌥P) lists the agents of every session: first those that wait for you, then those with something new.
- [hako](https://github.com/mithraeums/hako-code) is read from its own transcript, like Claude Code. Any agent that tells Rex what it's doing is on the list too.
- `notes = false` leaves out the lines an agent writes between tool calls. `max_chars` counts for each message now, and is 50,000 unless you set it.

**Changed**

- The command palette has four entries: **Voice: Open**, **Read / Pause**, **Talk** and **More…**, which lists the rest. `commands = "all"` brings each one back under its own name, and a script runs one with `rex do voice_more run=voice_next`.
- On a Mac, next, previous and unread are ⌃⌥], ⌃⌥[ and ⌃⌥U now. Rex for Mac uses the same keys with ⌥⌘ itself.
- **Choose Output…** and **Choose Microphone…**, with the `device` and `mic` settings, for headphones and such. When an output isn't connected, the system's is used.
- **What Works Here…** shows what's left to turn on, on the device you're holding.

**Fixed**

- A pane with more than a megabyte of scrollback gave an error.
- Auto-read filled Rex's log, kept asking about panes that had closed, didn't see a `claude_dir` given to `setup{}`, and waited while a command that Claude Code had started was still running.
- Skipping from a device that can't play started the reading on the server's computer.
- A pause right after Play was lost, and it read on.
- On a Mac, `say` could leave the sound output open after each section. A small script plays the readings now.
- After an update, `rex config reload` replaces the scripts in the background too.

## [v0.1.1] - 2026-12-08

- Installs with [Amber](https://github.com/rawnly/amber), the Rex plugin manager, as well as by cloning into Rex's config folder. The plugin moved to `lua/rex-voice/`; a clone keeps working with the same `require("rex-voice").setup()` line.
- Auto-read works again: the watcher runs outside any session, so it couldn't see a pane until it named the pane's session. Panes in any session work, and so do actions run with `rex do -s SESSION -b BLOCK`.
- Pause and resume work for every reading: ⌥⌘R after a pause picks up at the same section, including auto-read and unread replies, which used to start over. New replies that arrive while paused wait in the queue.
- The spoken "Auto read on" confirmation shows in the pane's label too.
- Never more than one auto-read watcher: a newer one retires an older one.
- Finds Claude Code's data through `CLAUDE_CONFIG_DIR` when it's set.
- "Talk to Pane" no longer errors when no pane is focused.
- Only writes the Windows speech script on Windows.
- README: Amber install, update and removal, troubleshooting, privacy, and how to add an agent adapter.
- New test, `tests/install.lua`, loads the plugin both ways it can be installed.

## [v0.1.0] - 2026-12-04

First release.

- Read the focused pane aloud: an agent's last reply, the last command's output, or the screen.
- Claude Code replies are read from its transcript, with code blocks skipped; other programs are read from the screen with terminal noise cleaned out.
- Pause, resume, next and previous section, a section list to jump around, and stop.
- Read unread replies, oldest first, each introduced with what you asked.
- Auto-read: a pane's new agent replies are read as soon as the agent finishes.
- Progress in the pane's label (`▶ 3/12`).
- Speaks through the system's own engine: `say` on macOS, Windows speech, or espeak-ng / espeak / spd-say / festival on Linux.
- Default keys for Mac (⌥⌘) and Windows/Linux (Ctrl+Alt) keyboards.
