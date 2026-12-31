# Contributing to Roar

What helps most:

- **Bug reports.** Say what you did, on which device, and add the last lines of `~/.local/state/roar/log`. The log never
  holds what was said or read.
- **[An adapter](docs/adapters.md)** for another agent.
- **Linux and Windows.** Those parts are written, and nobody has tried them yet.

For anything bigger, please open an issue first, so we can talk it over before you spend time on it.

## Running it from a clone

Rex loads the folder `~/.config/rex/roar`, so work there, or link your clone to it:

```sh
ln -s "$PWD" ~/.config/rex/roar
```

An open voice pane takes over a change within seconds. After a change to an action or to `setup`, run
`rex config reload`. What runs in the background goes on with the version it started with, so turn auto-read off and on,
or close the window, to have it start again.

[The architecture](docs/architecture.md) says what's where.

## Testing

```sh
luajit tests/lint.lua         # every script parses, no stray globals, no line over 120 characters
rex do ./tests/run.lua        # unit tests, in Rex's own Lua
rex do ./tests/install.lua    # it loads both ways: cloned, and through Amber

# End to end, on a Rex server of its own, with sound into a silent output such as BlackHole
ROAR_E2E_DEVICE="BlackHole 2ch" sh tests/e2e.sh [path/to/rex]
```

`rex do ./tests/run.lua only=board` runs one area. The end-to-end test has a stand-in agent and a stand-in phone, which
it reads, skips, clicks, types and talks with. It leaves your own Rex server and settings alone.

A pull request should pass the first three, and come with a test for what it changes. GitHub runs only the first, since
the others need Rex.

## Style

- Two spaces, lines of at most 120 characters, and no globals.
- A file begins with what it's for. Comments say why, not what.
- No new dependencies. If macOS, Lua and Rex can't do it, it's an optional script in `scripts/`.
- Nothing leaves the computer, and the log never holds what was said or read.
