# Using Roar

## The voice pane

**Roar** in the command palette gives it a tab of its own. It belongs to no other pane, so it stays when those close.
Rex can put it anywhere: beside a pane, in another tab, or floating. It wears your Rex theme, light or dark.

<p align="center">
  <img src="pane.png" width="860" alt="The voice pane on a Mac. At the side, the list of agents: which one needs you, has something new or is working. Beside it the conversation with one of them: a question, the agent's work folded into one line, and the answer with colored code and a table. The paragraph being read is lit. Below it are Previous, Pause, Next and Auto, and a box to type in, with a microphone.">
</p>

- **Read.** The whole conversation is there, back to its first message, with the agent's work folded into one line you
  can open. A click opens a file, a picture or a link, and copies code or a whole answer.
- **Listen.** Play starts right after your last message, and the speaker under an answer starts there. The paragraph
  being read is lit, and a click on another one skips to it.
- **Answer.** The box is a text field. Or click the microphone and talk: **✓** leaves the words in the box to go over,
  and **↑** sends them. When an agent asks with a menu, its answers are buttons.
- **Show.** Paste a picture, or drop one on the pane, and it goes along with your message. The cross takes it out.
- **Watch.** You see what an agent writes and does while it's still at it, and a reading goes on with what it adds.
- **Switch.** A wide pane has your agents at the side, a narrow one behind the name at the top.
- **Tell them apart.** Click the picture beside the name to pick another one: a symbol, or any emoji.

While the box is empty, <kbd>Space</kbd> plays and pauses, <kbd>←</kbd> <kbd>→</kbd> skip, and <kbd>↑</kbd>
<kbd>↓</kbd> scroll.

On Linux and Windows, or with `look = "text"` in the [settings](settings.md), the pane is made of text.

## The buttons

**Roar: More…** > **Buttons On/Off** puts a slim strip along the bottom of a tab. It works the pane you were last in,
or an agent you pick by the name on it.

<p align="center">
  <img src="buttons.png" width="720" alt="The strip in three states. Idle: Play, Next, Talk, the agent's name and an arrow up. Reading: Pause, Next, Talk, the name, the arrow and 3/12. Listening: Cancel, Type and Send, with the time, a level meter and the last two lines of what was said.">
</p>

## Keys

| Mac | Windows, Linux | |
| :-- | :-- | :-- |
| <kbd>⌥⌘R</kbd> | <kbd>Ctrl+Alt+R</kbd> | **Read** the pane, pause, and go on where it stopped |
| <kbd>⌥⌘'</kbd> | <kbd>Ctrl+Alt+'</kbd> | **Talk** to the pane, and once more to send |
| <kbd>⌃⌥]</kbd> <kbd>⌃⌥[</kbd> | <kbd>Ctrl+Alt+]</kbd> <kbd>Ctrl+Alt+[</kbd> | Next or previous section |
| <kbd>⌃⌥U</kbd> | <kbd>Ctrl+Alt+U</kbd> | Read the replies you haven't heard yet |
| <kbd>⌃⌥P</kbd> | <kbd>Ctrl+Alt+P</kbd> | Read another pane, picked from a list |
| <kbd>⌃⌥W</kbd> | <kbd>Ctrl+Alt+W</kbd> | Open the pane in a window |
| <kbd>⌥⌘/</kbd> | <kbd>Ctrl+Alt+/</kbd> | List the sections and jump to one |
| <kbd>⌥⌘.</kbd> | <kbd>Ctrl+Alt+.</kbd> | Stop reading, or cancel a Talk |

On a Mac, <kbd>⌃⌥</kbd> works for all of them. [`keys`](settings.md) changes them.

The pane's label shows what's going on, on every device: `▶ 3/12` while it reads, `⏸ 3/12` when it's paused, and
`🎙️ listening` while you talk.

## Listening

<p align="center">
  <img src="demo.svg" width="720" alt="Roar reading a Claude Code reply aloud in a Rex pane: the pane's label counts sections, and captions show what is being said">
  <br>
  <sub>Recorded live in Rex. The captions show what was spoken.</sub>
</p>

- **An agent** is read from its own transcript: all it wrote since your last message, without tool calls and code.
- **Everything else** is read from the last shell prompt on, cleaned up for the ear. There are no box borders, spinners
  or status lines. `✓` is "done", a URL is "a link to example.com", and a commit hash is "a hash".
- **What you missed** comes oldest first, each with a reminder: "Reply 2 of 3. You asked…"
- **Auto-read** is per pane, under **Roar: More…**. If something is already playing, the new reply waits its turn.

### Voices

The voice is your computer's own. On a Mac, get a Premium one (Ava, Zoe, Evan…) in System Settings > Accessibility >
Spoken Content > System Voice > Manage Voices, since they sound far better than the default. Then pick it with **Roar:
More…** > **Choose Voice…**.

Kokoro's voices, from [`get-voices.sh`](install.md#kokoros-voices-scriptsget-voicessh), sound better still: Heart,
Bella, Michael and Fenrir, in English. They're made on your Mac too. One takes about 700 MB of memory while it reads
and for ten minutes after. It needs 2 to 5 seconds to begin with something new, or no time when the voice pane had it
in view already. When it doesn't work, the voice you had before reads instead.

## Talking

Press <kbd>⌥⌘'</kbd>, wait for **Listening**, and speak for as long as you like. Nothing is sent until you say so.
**Send** types it into the pane and presses Return, **Type** only types it, and **Cancel** throws the recording away.

It's written down while you're still talking, so after Send there are only the last words to wait for. whisper.cpp is
told the names in the reply you're answering, so `setPositionState` comes out as that. A reading pauses while you talk,
so Roar never hears itself.

While a program waits for you to pick something, such as an agent asking for permission, nothing is typed there, since
Return would pick for you.
