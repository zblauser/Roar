# Changelog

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
