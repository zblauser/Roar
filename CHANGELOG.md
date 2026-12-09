# Changelog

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
