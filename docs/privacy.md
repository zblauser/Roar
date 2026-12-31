# Privacy

Roar sends nothing to anyone. It reads the pane and the agent's transcript from disk, speaks through your system's own
engine or Kokoro, and writes down what you say with whisper.cpp, all on the computer your Rex server runs on. Only
`get-whisper.sh` and `get-voices.sh` download anything, when you run them.

- **What you say:** a recording is deleted as soon as it's written down or cancelled. The microphone turns itself off
  when your device disconnects or Rex stops. If the pane closed before your words could be typed, they're kept in
  `~/.local/state/roar/talk/unsent.txt` until your next Talk.
- **What's read** is kept in `~/.local/state/roar` until the next reading. The sound files go once they're an hour old
  and new ones are made.
- **The log** never holds what was said or read.
- **Pictures** from the conversation are kept in `~/.local/state/roar/page` for a week, in the size they're shown in.
  Those you send from the window or the pane stay there for a month, since the agent gets their path. Of your other
  files, the window can only show those the agent handed to you, named in a message or worked on. A web page among
  them runs in a frame that can't get to the window or the network.
- **The window** is a page served to this computer only (`127.0.0.1`), at an address with a secret in it, while it's
  open and for a quarter of an hour after. A phone gets to it through Rex's own connection.
