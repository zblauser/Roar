<p align="center"><img src="lua/roar/roar.svg" width="96" alt=""></p>
<h1 align="center">Roar</h1>
<p align="center">
  Hear your coding agents in <a href="https://www.superlogical.com/rex">Rex</a>, and talk back to them.
</p>
<p align="center">
  <a href="#install">Install</a> ·
  <a href="#use">Use</a> ·
  <a href="#on-your-phone">Phone</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="CONTRIBUTING.md">Contributing</a>
</p>

## About

Roar is a voice plugin for the Rex terminal, called rex-voice until version 0.3. It reads an agent's replies aloud,
and types what you say into the agent's pane. One pane shows the whole conversation and all your agents, and which of
them needs you. It works the same from Rex on your phone, with nothing to install there.

Everything runs on the computer your sessions run on. There's no cloud service, no account and no API key.

<p align="center">
  <img src="docs/demo.gif" width="860" alt="The voice pane, in motion. A question is typed to an agent, its work shows as one line, and then the answer. It's read aloud, and the paragraph being read is lit. Then the microphone: the words appear while they're said, and are sent. At the side is the list of agents, and one of them needs you.">
  <br>
  <sub>This is a terminal pane, shown with the Kitty graphics protocol. The conversation is made up.</sub>
</p>

- **Listen** to an agent's whole reply, or to any command's output. With auto-read on, a reply is read as it comes in.
- **Talk** for as long as you like. The words appear while you speak, and are typed into the pane when you say so.
- **Read** the conversation as a chat, with its headings, tables, colored code, pictures and files.
- **Switch** between agents in every session. What you were typing waits for you.
- **Answer** what an agent asks, such as whether it may run a command, with a click.

## Install

Clone it into Rex's config folder:

```sh
git clone https://github.com/zblauser/roar ~/.config/rex/roar
```

Add this line to `~/.config/rex/init.lua`, and run `rex config reload`:

```lua
require("roar").setup()
```

Listening works right away, with your system's voice. Two scripts set up the rest, if you want it:

```sh
cd ~/.config/rex/roar
sh scripts/get-whisper.sh   # to talk: whisper.cpp and an English model, 190 MB
sh scripts/get-voices.sh    # a more human voice on a Mac: Kokoro, 400 MB
```

[More about installing](docs/install.md): the Amber plugin manager, Windows and Linux, updating, removing, and coming
from rex-voice.

## Use

Pick **Roar** in the command palette for the voice pane, or press a key in any pane:

| Mac | Windows, Linux | |
| :-- | :-- | :-- |
| <kbd>⌥⌘R</kbd> | <kbd>Ctrl+Alt+R</kbd> | **Read** the pane, pause, and go on |
| <kbd>⌥⌘'</kbd> | <kbd>Ctrl+Alt+'</kbd> | **Talk** to the pane, and once more to send |
| <kbd>⌃⌥]</kbd> <kbd>⌃⌥[</kbd> | <kbd>Ctrl+Alt+]</kbd> <kbd>Ctrl+Alt+[</kbd> | Next or previous section |
| <kbd>⌃⌥U</kbd> | <kbd>Ctrl+Alt+U</kbd> | Read what you haven't heard yet |

**Roar: More…** in the palette has the rest: auto-read, voice, speed, output and microphone. [Using Roar](docs/usage.md)
goes through all of it.

## On your phone

Pick **Roar** in the command palette of Rex on your iPhone or iPad. It opens the same conversation in a window inside
Rex, with the phone's own speaker, microphone and keyboard. The lock screen and your headphones' buttons work it too.

<p align="center">
  <img src="docs/phone.png" width="860" alt="The window on a phone, three times. Left: the list of agents. One needs you, two have something new, one is at work. Middle: the conversation, with the paragraph that's being read lit, and below it the player and a box to type in. Right: talking, with the words so far in the box, a wave, the time, and buttons to cancel, keep and send.">
</p>

[Roar on a phone](docs/phone.md) has a quicker way to open it, and what to turn on.

## How it works

- **It reads the log, not the screen.** Agents write their replies to disk, with exact boundaries and the original
  Markdown. Roar follows that file and reads only what's new in it. It knows Claude Code and
  [hako](https://github.com/mithraeums/hako-code), and [an adapter](docs/adapters.md) adds another. Any other program
  is read from the screen, cleaned up for the ear.
- **The pane is a program in a terminal.** AppKit draws the interface into tiles of 16 colors, and the terminal shows
  them with the Kitty graphics protocol. Scrolling moves the tiles it has. On a 2019 iMac that takes 7 ms and less than
  1 KB a step, and 25 ms and 18 KB where something new comes into view. No picture is sent twice.
- **Speech is made ahead**, a section at a time, so Play starts at once, and skipping back doesn't make it again.
- **Your words are written down while you talk.** whisper.cpp loses words past half a minute, so it gets the recording
  in phrases, cut where you pause, and hears each one again until its end is settled.
- **The phone gets a small web page** from a server that listens on `127.0.0.1` only. Rex carries it there through the
  connection it has already.
- **It's plain Lua**, and small scripts for what macOS comes with. There are no packages to install and nothing to
  build, unless you want to talk or have Kokoro's voices.

[The architecture](docs/architecture.md) has the details, and where to find what in the code.

## Limits

- The drawn pane takes a Rex server on a Mac. On Linux and Windows it's made of text.
- Linux and Windows haven't been tried yet. Those parts follow what their tools document, so reports are welcome.
- The whole conversation is there for Claude Code and hako. For other agents there's only the reading.
- On an iPhone the window works while Rex is open. iOS puts Rex to sleep half a minute after you leave it. What was
  being read plays on.
- Kokoro takes 700 MB of memory while it reads, and 2 to 5 seconds to begin with something it hasn't made yet.

## Documentation

| | |
| :-- | :-- |
| [Installing](docs/install.md) | Amber, Windows and Linux, updating, removing |
| [Using Roar](docs/usage.md) | The voice pane, listening, voices, talking, all keys |
| [On a phone](docs/phone.md) | The window, Rex Speaker, the keyboard |
| [Settings](docs/settings.md) | What `setup` takes |
| [Troubleshooting](docs/troubleshooting.md) | No sound, a dead key, and where the log is |
| [Privacy](docs/privacy.md) | What's kept, where, and for how long |
| [Architecture](docs/architecture.md) | How it's put together, and what each file does |
| [Adding an agent](docs/adapters.md) | What an adapter needs |

## Contributing

Bug reports, adapters for other agents, and trying it on Linux or Windows help most. [CONTRIBUTING.md](CONTRIBUTING.md)
says how to run it from a clone and how to test it.

## License

[MIT](LICENSE). Rex and its logo belong to Superlogical, who have no part in this plugin.
