-- Agents' logs: what they wrote, and what you haven't heard of it.

local t = ...
local check = t.check
local scratch = t.scratch
local agents = require("roar.agents")
local panes = require("roar.agents.panes")
local tail = require("roar.agents.tail")
local turns_of = require("roar.agents.turns")
local words = require("roar.agents.words")
local util = require("roar.util")

local claude = agents.named("claude")
local function entry(t) return rex.json.encode(t) end
local lines = {
  entry(
    { type = "user", message = { role = "user", content = "old question <system-reminder>noise</system-reminder>" } }
  ),
  entry({ type = "assistant", uuid = "a1", message = { content = { { type = "text", text = "old answer" } } } }),
  entry({ type = "user", message = { role = "user", content = "read the pane" } }),
  entry({ type = "assistant", message = { content = { { type = "thinking", thinking = "hmm" } } } }),
  entry({ type = "assistant", uuid = "b1", message = { content = { { type = "text", text = "Checking first." } } } }),
  entry({ type = "assistant", message = { content = { { type = "tool_use", name = "Bash" } } } }),
  entry({ type = "user", message = { content = { { type = "tool_result", content = "tool output" } } } }),
  entry({ type = "user", isMeta = true, message = { content = "meta note" } }),
  entry(
    { type = "assistant", isSidechain = true, message = { content = { { type = "text", text = "subagent chatter" } } } }
  ),
  entry({ type = "assistant", uuid = "b2", message = { content = { { type = "text", text = "All done." } } } }),
  entry({ type = "api-request" }),
}
-- A conversation, one line for each thing written, as Claude Code keeps it.
local function you(text, more)
  local t = { type = "user", message = { role = "user", content = text } }
  for k, v in pairs(more or {}) do t[k] = v end
  return entry(t)
end
local function says(id, text)
  return entry({ type = "assistant", uuid = id, message = { content = { { type = "text", text = text } } } })
end
local function does(name, id, input)
  return entry({
    type = "assistant", uuid = "do",
    message = { content = { { type = "tool_use", name = name or "Bash", id = id, input = input } } },
  })
end
local function gets(id)
  return entry(
    { type = "user", message = { content = { { type = "tool_result", tool_use_id = id, content = "tool output" } } } }
  )
end
-- What would be read of it: the parts, with a > where it begins.
local function reads(said, heard, notes)
  local parts, start = turns_of.latest(claude.turns(said), heard, notes)
  local out = {}
  for i, part in ipairs(parts or {}) do out[i] = (i == start and "> " or "") .. part.text end
  return table.concat(out, " | ")
end

local turns = claude.turns(lines)
check("turn count", #turns, 2)
check("turn prompt strips reminders", turns[1].prompt, "old question")
check("reply: all since your message", reads(lines), "> Checking first. | All done.")
check("reply: only the message, if you don't want the notes", reads(lines, nil, false), "> All done.")
check("reply: nothing yet", reads({ lines[1] }), "")
check(
  "reply: nothing since your message, so the one before", reads({ you("a"), says("a1", "Answer."), you("b") }),
  "> Answer."
)

local long = "Here is what I found. " .. string.rep("It goes on. ", 40)
check(
  "reply: a long text before a tool call is a message too",
  reads({ you("a"), says("1", long), does(), gets(), says("2", "Saved.") }, nil, false),
  "> " .. long .. " | Saved."
)
local at_work = { you("a"), says("1", "Looking."), does(), gets(), says("2", "Trying."), does(), gets() }
check("reply: at work, its notes are all there is", reads(at_work, nil, false), "> Looking. | Trying.")
check("reply: at work, on from what you heard", reads(at_work, "1"), "Looking. | > Trying.")
local for_long = { you("a") }
for i = 1, 9 do
  for_long[#for_long + 1], for_long[#for_long + 2], for_long[#for_long + 3] = says(
    "n" .. i, "Note " .. i .. "."
  ), does(), gets()
end
check(
  "reply: at work for long, without the notes, its last few", reads(for_long, nil, false),
  "> Note 5. | Note 6. | Note 7. | Note 8. | Note 9."
)

local working = {
  you("Go"), says("1", long), does(), gets(), says("2", long .. " So it's done."), does(), gets(),
  says("3", long .. " That was all."),
}
check(
  "reply: begins right after your message, however long it is", select(2, turns_of.latest(claude.turns(working))), 1
)
check("reply: or where you left off", select(2, turns_of.latest(claude.turns(working), "2")), 3)
check("reply: heard to the end, it's all of it once more", select(2, turns_of.latest(claude.turns(working), "3")), 1)

-- What you type while it's at work is written down when it gets to it.
local function typed_meanwhile(text, human)
  return entry({ type = "attachment", uuid = "q", timestamp = "2026-12-24T02:31:04.150Z",
    attachment = { type = "queued_command", prompt = text, humanTurn = human, commandMode = "prompt" } })
end
check("reply: what you typed while it was at work begins a new one",
  reads(
    { you("a"), says("1", "Looking."), does(), gets(), typed_meanwhile("and the docs?", true), says("2", "Those too.") }
  ),
  "> Those too.")
check("reply: what another agent wrote then doesn't",
  reads({
    you("a"), says("1", "Looking."), does(), gets(), typed_meanwhile("<agent-message>hi</agent-message>"),
    says("2", "Done."),
  }),
  "> Looking. | Done.")

-- Back, a message of yours at a time.
do
  local talk = claude.turns({
    you("one"), says("1", "First."), says("2", "More."), you("two"), you("three"), says("3", "Third."),
    you("four"), says("4", "Fourth."),
  })
  local function step(id, by)
    local parts, turn = turns_of.step(talk, id, by)
    local out = {}
    for i, p in ipairs(parts or {}) do out[i] = p.text end
    return (turn and turn.prompt or "") .. ": " .. table.concat(out, " | ")
  end
  check("turn: the one before", step("4", -1), "three: Third.")
  check("turn: past one that got no answer, from its start", step("3", -1), "one: First. | More.")
  check("turn: nothing before the first", step("1", -1), ": ")
  check("turn: forward", step("2", 1), "three: Third.")
  check("turn: nothing after the last", step("4", 1), ": ")
  check("turn: this one", step("2", 0), "one: First. | More.")
  check("turn: of a part that's gone", step("x", -1), ": ")
end
-- hako writes a row for each thing.
do
  local hako
  for _, a in ipairs(agents.adapters) do if a.name == "hako" then hako = a end end
  local function rows(list)
    local out = {}
    for i, r in ipairs(list) do
      out[i] = (
        '{"ts":%d,"role":"%s","by":"deepseek","content":%s}'
      ):format(1798019000 + i, r[1], rex.json.encode(r[2]))
    end
    return hako.turns(out)
end
local night_shift = rows({
  { "user", "Close it out" }, { "assistant", "Checking the tree first." }, { "tool", "git status" },
  { "result", "clean" }, { "assistant", "Closed out.\n\n1. Push it." }, { "system", "worked for 9s" },
})
check("hako: a turn, as you said it", night_shift[1].prompt, "Close it out")
check("hako: when", night_shift[1].at, "2026-12-23T09:43:21Z")
check("hako: a line before a tool call is a note", night_shift[1].parts[1].note, true)
check("hako: its message isn't", night_shift[1].parts[2].note, nil)
check(
  "hako: that's what is read, without the notes", turns_of.latest(night_shift, nil, false)[1].text,
  "Closed out.\n\n1. Push it."
)
check(
  "hako: calls inside a message aren't",
  rows({ { "user", "Go" }, { "assistant", "Done.\n<tool name=\"run\">rm x</tool>" } })[1].parts[1].text, "Done.\n"
)
check(
  "hako: only a call is no message",
  #rows({ { "user", "Go" }, { "assistant", "<tool_call>{}</tool_call>" } })[1].parts, 0
)
check(
  "hako: what it answered before your message is another turn",
  #rows({ { "assistant", "Hello." }, { "user", "Go" }, { "assistant", "Done." } }), 2
)
check(
  "hako: is it one",
  tostring(hako.detect({ argv0 = "hako" }))
    .. tostring(hako.detect({ argv0 = "x", path = "/usr/local/bin/hako" }))
    .. tostring(hako.detect({ argv0 = "hakoniwa", path = "/bin/hakoniwa" })),
  "truetruefalse"
)
end

check(
  "turn: when you said it",
  claude.turns({ you("Go", { timestamp = "2026-12-23T16:39:05.000Z" }) })[1].at > "2026-12-23T16:37:12", true
)

-- The list of panes: who waits for you, what's new and done, who's at work, then the rest.
local function titles(panes)
  local out = {}
  for i, p in ipairs(panes) do out[i] = p.title end
  return table.concat(out, " ")
end
check("panes: in what order", titles(panes.sort({
  { title = "heard", status = "idle", since = 50 }, { title = "busy", status = "busy", since = 10, new = true },
  { title = "older", status = "idle", since = 20, new = true },
  { title = "newest", status = "idle", since = 40, new = true },
})), "newest older busy heard")
check("panes: one that waits for you comes first", titles(panes.sort({
  { title = "new", status = "idle", since = 90, new = true },
  { title = "asks", status = "blocked", since = 0 } })), "asks new")
check("panes: as they come when it's all the same", titles(panes.sort({
  { title = "a", status = "idle", since = 0 }, { title = "b", status = "idle", since = 0 },
  { title = "c", status = "idle", since = 0 } })), "a b c")
check(
  "opening: on one line, without its markdown",
  words.opening("## Done\n\n- **All 14** tests `pass`, see [the log](http://x.y).", 72),
  "Done All 14 tests pass, see the log."
)
check("opening: cut between words", words.opening("One two three. Four five six.", 20), "One two three. Four…")
check("opening: not after a comma", words.opening("One two, three four", 11), "One two…")
check("opening: of nothing", words.opening(nil, 20), "")

-- What Claude Code writes as if you had typed it isn't a message of yours.
local answered = { you("a"), says("1", "Looking."), does(), gets(), says("2", "The answer.") }
local function after(...)
  local t = {}
  for i, l in ipairs(answered) do t[i] = l end
  for _, l in ipairs({ ... }) do t[#t + 1] = l end
  return t
end
check("reply: after the conversation was compacted",
  reads(after(you("This session is being continued from a previous one.", { isCompactSummary = true }))),
  "> Looking. | The answer.")
check("reply: after a slash command", reads(after(you("<command-name>/model</command-name>"),
  you("<local-command-stdout>Set model</local-command-stdout>"))), "> Looking. | The answer.")
check(
  "reply: after you stopped it", reads(after(you({ { type = "text", text = "[Request interrupted by user]" } }))),
  "> Looking. | The answer."
)
local noticed = after(you("<task-notification>done</task-notification>", { turnOrigin = "task_notification" }),
  says("3", "Checking it."), does(), gets(), says("4", "It passed."))
check(
  "reply: a task in the background ended, so both messages", reads(noticed, nil, false), "> The answer. | It passed."
)
check("reply: and only the second when you heard the first", reads(noticed, "2", false), "The answer. | > It passed.")
check("reply: all heard, so all of it again", reads(noticed, "4", false), "> The answer. | It passed.")
local finding = "This is what the check found. " .. string.rep("It goes on. ", 40)
local updated = after(you("<task-notification>done</task-notification>"), says("4", finding))
check("reply: a long last one isn't where it begins", reads(updated), "> Looking. | The answer. | " .. finding)
local quiet = after(
  you("<task-notification>1</task-notification>"), says("4", "All quiet."),
  you("<task-notification>2</task-notification>"), says("5", "Still quiet.")
)
check(
  "reply: updates of a line come with the answer", reads(quiet), "> Looking. | The answer. | All quiet. | Still quiet."
)
check("reply: heard a note, then came the message", reads(answered, "1"), "Looking. | > The answer.")
check(
  "reply: older versions don't say who wrote it",
  reads(after(you("<task-notification>done</task-notification>"), says("4", "It passed."))),
  "> Looking. | The answer. | It passed."
)
check(
  "reply: a wake-up isn't yours",
  reads(after(you("check again", { turnOrigin = "scheduled" }), says("4", "All quiet."))),
  "> Looking. | The answer. | All quiet."
)
check(
  "reply: a message you queued is",
  reads(after(you("and the docs?", { turnOrigin = "human" }), says("4", "Done too."))), "> Done too."
)
check("reply: a tag you typed is", reads(after(you("<div> looks wrong"), says("4", "Fixed."))), "> Fixed.")

local ask_you = {
  questions = {
    { question = "Which color?", options = { { label = "Red", description = "like a rose" }, { label = "Blue" } } },
  },
}
local asking = { you("a"), says("1", "Two ways to go."), does("AskUserQuestion", "q1", ask_you) }
check("reply: a question to pick an answer for", reads(asking),
  "> Two ways to go. | Which color?\n- Option 1: Red. like a rose\n- Option 2: Blue")
asking[4], asking[5] = gets("q1"), says("2", "Blue it is.")
check("reply: not once it's answered", reads(asking), "> Two ways to go. | Blue it is.")

local function left(turns, heard, most, notes)
  local out = {}
  for i, t in ipairs(turns_of.not_heard(turns, heard, most, notes)) do
    local texts = {}
    for k, p in ipairs(t.parts) do texts[k] = p.text end
    out[i] = t.prompt .. ": " .. table.concat(texts, " | ")
  end
  return table.concat(out, "; ")
end
check("unread without marker = latest only", left(turns, nil), "read the pane: Checking first. | All done.")
check("unread after first reply", left(turns, "a1"), "read the pane: Checking first. | All done.")
check("unread all heard", left(turns, "b2"), "")
check("unread marker scrolled away = latest", left(turns, "gone"), "read the pane: Checking first. | All done.")
check("unread: what came after the part you heard", left(claude.turns(noticed), "2", nil, false), "a: It passed.")
check("unread: notes while it's at work", left(claude.turns(at_work), nil), "a: Looking. | Trying.")
check("unread: auto-read waits for the message", left(claude.turns(at_work), nil, nil, "none"), "")
check(
  "unread: with nothing heard, no more than the last reply", left(claude.turns(updated), nil, nil, false),
  "a: The answer. | " .. finding
)
check(
  "unread: all of them after one you heard", left(claude.turns(quiet), "1"),
  "a: The answer. | All quiet. | Still quiet."
)
local many = {}
for i = 1, 8 do many[i] = { prompt = "q" .. i, parts = { { text = "t" .. i, id = "u" .. i, run = 1 } } } end
check("unread capped", left(many, "u1", 3), "q6: t6; q7: t7; q8: t8")
check("detect claude argv0", claude.detect({ argv0 = "claude" }), true)
check("detect claude path", claude.detect({ path = "/Users/x/.local/share/claude/versions/2.1.0" }), true)
check("detect not claude", claude.detect({ argv0 = "zsh", path = "/bin/zsh" }), false)

-- A transcript is read again only when there's more in it.
do
  local path, parses = scratch .. "/chat.jsonl", 0
  local lines_read
  local function parse(lines, so_far) parses, lines_read = parses + 1, #lines; return claude.turns(lines, so_far) end
  local function last() local t = tail.read_back(path, parse, {}); return t[#t].parts[#t[#t].parts].text end
  util.write(path, table.concat({ you("one"), says("1", "First.") }, "\n") .. "\n")
  local a, b = last(), last()
  check("chat: read once", a .. b .. parses, "First.First.1")
  util.write(path, table.concat({ you("one"), says("1", "First."), says("2", "Second.") }, "\n") .. "\n")
  check("chat: and again with more in it", last() .. parses, "Second.2")
  check("chat: but only what's new", lines_read, 1)
  local function add(text) local f = io.open(path, "ab"); f:write(text); f:close() end
  add(you("two") .. "\n" .. says("3", "Third.") .. "\n")
  check("chat: that goes on where it was", last() .. lines_read .. #tail.read_back(path, parse, {}), "Third.22")
  local whole = says("4", "Fourth.") .. "\n"
  add(whole:sub(1, 30))
  check("chat: a line that's only half there isn't one", last(), "Third.")
  add(whole:sub(31))
  check("chat: and once it's there, it is", last(), "Fourth.")
  util.write(path, table.concat({ you("new"), says("9", "From the start.") }, "\n") .. "\n")
  check("chat: another one in its place", last() .. #tail.read_back(path, parse, {}), "From the start.1")
  local function shape(turns)
    local out = {}
    for _, t in ipairs(turns) do
      out[#out + 1] = tostring(t.prompt)
      for _, p in ipairs(t.parts) do
        out[#out + 1] = table.concat({ p.text, p.id or "", p.run or "", tostring(p.note) }, "/")
      end
    end
    return table.concat(out, "|")
  end
  local bits, all = {}, {
    you("a"), says("1", "I look."), does(), says("2", "Then this."), says("3", "And that."), you("b"),
    says("4", "Yes."), does(), says("5", "Done."),
  }
  local so_far, turns
  for _, line in ipairs(all) do turns, so_far = claude.turns({ line }, so_far) end
  check("chat: line by line it's the same as at once", shape(turns), shape((claude.turns(all))))
end

-- The files Claude Code keeps.
local folder = util.mkdir(scratch .. "/claude")
for _, sub in ipairs({ "/sessions", "/projects", "/projects/-x-y" }) do util.mkdir(folder .. sub) end
local function session(status)
  util.write_json(folder .. "/sessions/1.json", { sessionId = "s1", cwd = "/x y", status = status })
end
local function status(is) session(is); return claude.status({ pid = 1 }, { claude_dir = folder }) end
check("status busy", status("busy"), "busy")
check("status idle", status("idle"), "idle")
check("status: done, with a command still running", status("shell"), "idle")
check("status unknown", claude.status({ pid = 2 }, { claude_dir = folder }), nil)
local bulk = entry(
  { type = "user", message = { content = { { type = "tool_result", content = string.rep("x", 200000) } } } }
)
local file = { you("old"), says("0", "Old answer."), you("the task"), says("1", long) }
for _ = 1, 8 do file[#file + 1], file[#file + 2] = does(), bulk end
file[#file + 1] = says("2", "The end.")
util.write(folder .. "/projects/-x-y/s1.jsonl", table.concat(file, "\n") .. "\n")
local far = agents.turns(claude, { pid = 1 }, { claude_dir = folder })
check("a turn that takes megabytes is read from its start", #turns_of.latest(far), 2)
check("and the message it answers is known", far[#far].prompt, "the task")

check(
  "terminals: a shell, and where", panes.running({ argv0 = "-zsh", cwd = os.getenv("HOME") .. "/x" }), "Terminal · ~/x"
)
check("terminals: a program", panes.running({ argv0 = "/usr/bin/vim", cwd = "/etc" }), "vim · /etc")
