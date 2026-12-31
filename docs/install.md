# Installing Roar

[The README](../README.md#install) has the short way: clone it, add one line, reload. This is the rest.

## Amber

With [Amber](https://github.com/rawnly/amber), the Rex plugin manager, add the plugin instead of cloning it, and run
`amber install`. Settings go in `opts = { ... }`.

```lua
amber.setup({
  plugins = {
    { "zblauser/roar" },
  },
})
```

The scripts for talking and for Kokoro's voices are in the folder where Amber keeps the plugin.

## Windows

The config folder is `%APPDATA%\rex`:

```powershell
git clone https://github.com/zblauser/roar "$env:APPDATA\rex\roar"
```

## Linux

Reading needs one of `espeak-ng`, `espeak`, `spd-say` or `festival`. Talking needs `ffmpeg`, SoX or `arecord`.

## Talking: `scripts/get-whisper.sh`

It uses the `whisper-cli` on your `PATH`. Without one it builds whisper.cpp from source, which takes a minute or two
and needs `git`, `cmake` and a C++ compiler. It also gets a model and, on a Mac, builds a small recorder. Everything
goes in `~/.local/share/roar`.

The model is English and 190 MB. For another one, name it:

```sh
sh scripts/get-whisper.sh large-v3-turbo-q5_0
```

## Kokoro's voices: `scripts/get-voices.sh`

It sets up [Kokoro](https://huggingface.co/hexgrad/Kokoro-82M) and what runs it, 400 MB, on a Mac. It needs a C
compiler (`xcode-select --install`). Then pick **Heart** in **Roar: More…** > **Choose Voice…**.

## Updating

Run `git pull` in the folder, or `amber update`, and then `rex config reload`. An open voice pane starts using the new
version by itself.

## Removing

Delete the `require` line and the folder. With Amber, delete the entry and run `amber clean`. Then delete what Roar
kept: `~/.local/share/roar` and `~/.local/state/roar`.

## Coming from rex-voice

That's what Roar was called until version 0.3. Your line `require("rex-voice").setup()` goes on working, and your
settings, voices and models move along by themselves. The actions are called `roar_…` now instead of `voice_…`, which
matters only if you use them by name, in scripts or shortcuts.
