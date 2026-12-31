# Architecture

Roar is plain Lua on Rex's own API, and small scripts in what macOS comes with: JavaScript for Automation to draw and
to play sound, and Perl for a web server. It has no packages to install. A C compiler is only needed for the recorder
and Kokoro's voices, which the scripts in [`scripts/`](../scripts) set up.

## The shape of it

Rex gives an action 30 seconds and no timers. So the actions only change files in `~/.local/state/roar`, and what takes
longer is done by processes that follow those files. They all start in [`main.lua`](../lua/roar/main.lua), as
`rex do main.lua script=NAME`, and end by themselves when there's nothing left to do.

```
 palette, keys                    ┌─ player   speaks the queue, a section at a time
 voice pane      ──▶  actions  ──▶├─ maker    makes speech before it's needed
 window                  │        ├─ watch    reads new replies, where auto-read is on
                         ▼        ├─ talk     records, writes down, types into the pane
              ~/.local/state/roar └─ window   serves the page to a phone
```

There's no process that has to be up for the others to work. Each can be killed at any time, and a newer version takes
over from an older one that's still running.

## Where things are

| `lua/roar/` | |
| :-- | :-- |
| `init.lua`, `settings.lua` | `setup`, and what was chosen since |
| `route.lua` | Which device asked, and so where the sound comes out and which microphone is heard |
| `reading.lua` | What there is to read in a pane, in sections |
| `main.lua` | Where the background processes start |
| [`actions/`](../lua/roar/actions) | What the palette, the keys, the pane, the window and scripts run |
| [`agents/`](../lua/roar/agents) | The agents' logs: a file for each agent, and what they have in common |
| [`text/`](../lua/roar/text) | Text made fit for the ear, picked from the screen, and Markdown taken apart |
| [`speech/`](../lua/roar/speech) | The queue, the player, the voices, and Rex Speaker |
| [`talk/`](../lua/roar/talk) | Recording, finding pauses, and whisper.cpp |
| [`pane/`](../lua/roar/pane) | The voice pane and the strip of buttons |
| [`window/`](../lua/roar/window) | The page for a phone, and its server |

Every file begins with what it's for.

## Reading an agent's log

A log can be hundreds of megabytes long, and an agent adds to it all the time. [`tail.lua`](../lua/roar/agents/tail.lua)
reads its end once, and from then on only what's new. [`chat.lua`](../lua/roar/agents/chat.lua) keeps the conversation
as items with a version, so the pane and the window ask for what changed since the version they have. Going further back
reads the piece before.

## The voice pane

It's one script that draws and takes the clicks, and it never waits. What takes a while is done by a helper, over a pipe
([`later.lua`](../lua/roar/pane/later.lua)).

**Drawing.** [`face.lua`](../lua/roar/pane/face.lua) says what the pane shows, and
[`paint.js`](../lua/roar/pane/paint.js) draws it with AppKit, in the system's font and symbols. The pictures go to the
terminal with the [Kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/):

- The conversation is in tiles of 12 rows. Scrolling places the tiles the terminal has somewhere else.
- A tile has 16 colors, all between the theme's background and text, so a PNG takes half a byte for a pixel before it's
  compressed. What has other colors, such as code, a photo or the paragraph being read, is drawn again on a patch
  above it.
- A tile that was sent stays in the terminal, and is shown again instead of being sent again.
- The painter is told of each thing in the conversation once, and measures it once. After that it only gets its number,
  so a new line costs the same after ten messages and after a thousand.
- While nothing happens, what the next click may lead to is drawn, and sent ahead to a device that's far away, no faster
  than its connection takes it.

Measured with a conversation of 260 items on a 2019 iMac (Core i3), in a pane of 110 by 46 cells on a Retina display:

| | Time | Sent |
| :-- | --: | --: |
| Starting, and the first picture | 1.3 s | 89 KB |
| Scrolling three rows, to something new | 25 ms | 18 KB |
| Scrolling three rows, over what was seen | 7 ms | 0.9 KB |
| Nothing changed | 5 ms | 0 |

**As text**, on Linux and Windows, [`board.lua`](../lua/roar/pane/board.lua) lays out rows. The terminal moves those it
has when you scroll, and only the new ones are written.

**A phone that drops out** and is back within a minute has its pictures still, since Rex goes on where its terminal was.
So the pane writes nothing until it knows ([`devices.lua`](../lua/roar/pane/devices.lua)).

**After an update** an open pane starts again with the new version, once you're in the middle of nothing, and with what
you've typed and not sent ([`renew.lua`](../lua/roar/pane/renew.lua)).

## Speech

[`queue.lua`](../lua/roar/speech/queue.lua) splits a reply into sections and writes one file for each. The player speaks
them in order and notices a pause or a skip within a fraction of a second. When the phone it plays on is gone, it keeps
the second it stopped at and waits.

On a Mac the sections are made before they're needed, by one process that keeps the voice loaded
([`clips.lua`](../lua/roar/speech/clips.lua)). Kokoro's voices are made in smaller pieces, so the first words are there
soon.

## Talk

whisper.cpp hears half a minute at a time and loses words past that. So a recording is cut into phrases where you pause,
while it's being made ([`phrases.lua`](../lua/roar/talk/phrases.lua)). By itself, half a sentence comes back as a whole
one. So each time whisper hears everything again from the last sentence that's settled, which is one that still ends in
the same place once it has heard what comes after ([`scribe.lua`](../lua/roar/talk/scribe.lua)).

Nothing is typed into a pane while a program there waits for you to pick something, since Return would pick for you.

## The window

When Rex on a phone opens a `localhost` link, it carries that port from the server's computer and shows the page inside
the app. So Roar serves one. [`http.pl`](../lua/roar/window/http.pl) listens on `127.0.0.1`, answers only addresses that
begin with a secret, and hands each request to [`server.lua`](../lua/roar/window/server.lua).

The page is one request of about 35 KB, with what it shows first already in it. It asks for news with what it has, and
gets an answer once there's something new. It fetches a whole reply right away, because a phone in a pocket soon loses
its connection, and it plays silence between replies, because a phone puts a silent page to sleep.

Files an agent made are shown as text, or in a frame that can't get to the page or the network.
