# Adding an agent

Agents write their conversations to disk, and an adapter knows where and in what form. With one, Roar shows the whole
conversation of an agent, reads what it wrote since your last message, and knows whether it's at work. Without one, a
reading comes from the screen. An agent that tells Rex what it's doing, through the
[program status protocol](https://www.superlogical.com/rex/docs/build/program-status), is on the list of agents all the
same.

An adapter is one file in [`lua/roar/agents/`](../lua/roar/agents), and its name in the list at the top of
[`init.lua`](../lua/roar/agents/init.lua) there:

```lua
local M = {
  adapters = {
    require("roar.agents.claude"),
    require("roar.agents.hako"),
    require("roar.agents.myagent"),
  },
}
```

[`hako.lua`](../lua/roar/agents/hako.lua) is the short one to start from, with 120 lines.
[`claude.lua`](../lua/roar/agents/claude.lua) has more to tell apart.

## What's in it

```lua
local M = { name = "myagent" }

-- Is a pane running it? `proc` is the pane's foreground process: { pid, name, argv0, path, cwd }.
function M.detect(proc) return proc.argv0 == "myagent" end

-- The file with the conversation, and an id for it. Or nil, and why not.
function M.log(proc, opts) end

-- What's in these lines of it, to be read aloud: the turns, and how far that got. The lines that
-- come next are given with that as `so_far`.
function M.turns(lines, so_far) end

-- The same, to be shown. It returns a function that gets the lines one by one, each with where it
-- starts in the file, and calls add(item) for something new and touch(item) for a change.
function M.reader(add, touch) end

-- "busy" or "idle", and since when in seconds. nil when it's not known.
function M.status(proc, opts) end

-- What you called the conversation. This one may be left out.
function M.title(proc) end

return M
```

### Turns, to be read aloud

A turn is your message and all the agent wrote before your next one. The oldest comes first:

```lua
{
  prompt = "Why is the port ignored?",
  at = "2026-12-23T16:37:12Z",
  parts = {
    { text = "Let me look.", id = "1", run = 1, note = true },
    { text = "Fixed. The parser read…", id = "2", run = 2 },
  },
}
```

Parts with the same `run` are one message: what the agent wrote between two of its tool calls. `note` marks a line about
what it's doing, as opposed to a message for you. `answered` marks a question you've answered already.

### Items, to be shown

The top of [`chat.lua`](../lua/roar/agents/chat.lua) describes them: what you said, what the agent said, its work with
the steps in it, pictures and files.

## Testing it

The parsing is pure functions: lines in, tables out. So the tests need neither the agent nor its files. Add yours to
[`tests/unit/agents.lua`](../tests/unit/agents.lua) and [`tests/unit/chat.lua`](../tests/unit/chat.lua), next to the ones
for hako.
