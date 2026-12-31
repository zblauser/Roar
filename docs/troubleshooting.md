# Troubleshooting

**Roar: More…** > **What Works Here…** says what Roar can do on the device you're at, and what's left to turn on.

- **No sound?** Check that your computer speaks at all: `say hello` on a Mac, `espeak-ng hello` on Linux.
- **Wrong speakers?** Pick them with **Roar: More…** > **Choose Output…**. When they're unplugged, Roar uses the
  system output.
- **No sound on your phone?** With Rex Speaker, check that **Microphone and Speaker** is on in the phone's Rex
  settings. In the window, tap **Tap to listen**. **Roar: More…** > **What Works Here…** on the phone tells more.
- **The phone's keyboard comes up with every tap?** After the second time, the voice pane asks whether to keep it
  closed there. That takes **Remote Control**. Without it, turn on **Open keyboard manually** in Rex > Settings >
  Keyboard.
- **"Didn't hear anything"?** Pick another microphone with **Roar: More…** > **Choose Microphone…**, and check that
  System Settings > Privacy & Security > Microphone allows Rex Server.
- **Talk mishears a name?** Add it to `listen_prompt`.
- **A key does nothing?** Something else may have it. `rex keymap | grep roar` shows what Roar bound, and `keys`
  changes it.
- **It reads the screen instead of the reply?** The agent needs [an adapter](adapters.md). If you moved Claude Code's
  data folder, set `claude_dir`.

Something else? `~/.local/state/roar/log` says what Roar did and why, and never holds what was said or read. Please
[open an issue](https://github.com/zblauser/roar/issues) with its last few lines.
