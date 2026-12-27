-- Run with: rex do tests/run.lua   (from the rex-voice folder)
-- Uses Rex's own Lua, so it tests exactly what the plugin runs on.

local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/tests/[^/]+$") or "."
package.path = root .. "/lua/rex-voice/?.lua;" .. package.path

local clean = require("clean")
local extract = require("extract")

local passed, failed, report = 0, 0, {}

local function check(name, got, want)
  if got == want then
    passed = passed + 1
  else
    failed = failed + 1
    report[#report + 1] = name .. "\n    got:  " .. tostring(got) .. "\n    want: " .. tostring(want)
  end
end

local function has(name, got, needle)
  check(name, got:find(needle, 1, true) ~= nil and needle or got, needle)
end

local function lacks(name, got, needle)
  check(name, got:find(needle, 1, true) == nil and "absent" or got, "absent")
end

-- clean ------------------------------------------------------------------

check("plain sentence", clean.clean("hello world"), "hello world.")
check("keeps punctuation", clean.clean("Done!"), "Done!")

local boxed = table.concat({
  "\226\149\173\226\148\128\226\148\128\226\148\128\226\149\174", -- ╭───╮
  "\226\148\130 Build ok \226\148\130",                            -- │ Build ok │
  "\226\149\176\226\148\128\226\148\128\226\148\128\226\149\175", -- ╰───╯
}, "\n")
check("box drawing", clean.clean(boxed), "Build ok.")

check("check mark", clean.clean("\226\156\148 tests passed"), "done tests passed.")
check("cross mark", clean.clean("\226\156\151 lint"), "failed lint.")
check("arrow", clean.clean("a \226\134\146 b"), "a to b.")

local url = clean.clean("see https://www.example.com/docs/page?x=1 now")
check("url to host", url, "see a link to example.com now.")

local path = clean.clean("edited /Users/me/Code/project/src/main.lua today")
check("long path to basename", path, "edited main.lua today.")

check("short path kept", clean.clean("open ./README.md"), "open ./README.md.")

local hash = clean.clean("pinned 4f2a9c1e7b3d to main")
check("hash", hash, "pinned a hash to main.")

check("number kept", clean.clean("expected 302 but got 200"), "expected 302 but got 200.")

local uuid = clean.clean("session 01a22db2-5eeb-7add-a76a-db5d85378964 ok")
check("uuid", uuid, "session an I D ok.")

check("markdown", clean.clean("**Bold** and `code`"), "Bold and code.")
check("bullet", clean.clean("- first item"), "first item.")

local spinner = clean.clean("\226\156\179 Cultivating\226\128\166 (12s \194\183 esc to interrupt)\nreal text")
check("spinner line dropped", spinner, "real text.")

local code = clean.clean("Here is the fix:\nlocal x = { a = 1, b = 2 };\nThat is all.")
has("code summarized", code, "Some code.")
lacks("code dropped", code, "local x")

check("wrapped lines join", clean.clean("This is a long\nsentence over\nlines."), "This is a long sentence over lines.")
check("paragraphs", clean.clean("First part\n\nSecond part"), "First part.\nSecond part.")

local long = clean.clean(string.rep("Word. ", 2000), { max_chars = 100 })
has("cap", long, "The rest was cut off.")

-- extract: claude ----------------------------------------------------------

local B, R, P = "\226\143\186", "\226\142\191", "\226\157\175"
local H = string.rep("\226\148\128", 10) -- ──────────
local claude_pane = table.concat({
  P .. " read the pane please",
  "",
  B .. " Looking at the pane",
  "  first.",
  "",
  B .. " Bash(rex capture -s x)",
  "  " .. R .. "  some output",
  "     more output",
  "",
  B .. " The pane shows a",
  "  build that passed.",
  "",
  B .. " Two tests were",
  "  skipped.",
  "",
  "\226\156\179 Cultivating\226\128\166",
  "",
  H .. " rex-audio \226\148\128",
  P .. " ",
  H,
  "  [CAVEMAN]",
}, "\n")

local reply = extract.claude(claude_pane)
has("claude final prose", reply, "build that passed")
has("claude second block", reply, "Two tests were")
lacks("claude skips tool", reply, "rex capture")
lacks("claude skips earlier narration", reply, "Looking at")
lacks("claude skips footer", reply, "CAVEMAN")

local mid_turn = claude_pane:gsub("\226\156\179 Cultivating", B .. " Read(file.lua)\n  " .. R .. "  Running\n\226\156\179 Cultivating")
local mid = extract.claude(mid_turn)
has("mid-turn falls back to prose", mid, "Two tests were")
lacks("mid-turn skips running tool", mid, "Read(")

local turn = extract.claude(claude_pane, true)
has("turn has narration", turn, "Looking at the pane")
lacks("turn skips tool output", turn, "some output")

check("claude reply cleaned", clean.clean(reply),
  "The pane shows a build that passed.\nTwo tests were skipped.")

-- extract: shell -------------------------------------------------------------

local shell = table.concat({
  "me@imac ~ % make test",
  "ok   pkg/a  0.2s",
  "FAIL pkg/b  0.4s",
  "me@imac ~ % ",
}, "\n")
local last = extract.last(shell)
check("shell last output", last, "ok   pkg/a  0.2s\nFAIL pkg/b  0.4s")

check("a command that has ended", select(2, extract.last(shell)), true)
check("a command that's still running", select(2, extract.last("me@imac ~ % make\nbuilding")), false)
check("no prompt that it knows", extract.last("some\nprogram's\nscreen"), nil)

-- extract: the screen -----------------------------------------------------------

local on_screen = extract.above_input(claude_pane)
has("claude's screen", on_screen, "Two tests were")
lacks("claude's screen, without the input box", on_screen, "CAVEMAN")
check("a screen without one stays whole", extract.above_input("a\nb"), "a\nb")
do
  local rule = ("\226\148\128"):rep(12)
  check("another agent's box goes too, and what's under it", extract.above_input("Done.\n\n  " .. rule .. " engine\n> \n  " .. rule .. "\n  auto mode"), "Done.\n")
  check("and one with sides", extract.above_input("Done.\n\226\149\173" .. rule .. "\n\226\148\130 > Type here \226\148\130\n\226\149\176" .. rule), "Done.")
  check("a quote in the text isn't one", extract.above_input("It said\n> hello\nand left"), "It said\n> hello\nand left")
end
check("the end of a reply is on it", extract.shows(on_screen, "Long before.\n\nThe pane shows a build that **passed**.\n\nTwo tests were `skipped`."), true)
check("a link's address isn't", extract.shows("  Please see the docs\n  for more", "Please see [the docs](https://x.y/z) for more"), true)
check("another reply isn't", extract.shows(on_screen, "I pushed the branch and opened a pull request."), false)
check("no reply isn't", extract.shows(on_screen, nil), false)
check("with a list to pick from, that's to be read", extract.shows(on_screen .. "\n" .. P .. " 1. Yes\n  2. No", "Two tests were skipped."), false)

-- markdown -----------------------------------------------------------------

local md = table.concat({
  "## Result",
  "",
  "The build **passed**. See [the docs](https://example.com/x).",
  "",
  "```bash",
  "make test && echo ok",
  "```",
  "",
  "| Test | Status |",
  "| --- | --- |",
  "| login | failed |",
  "",
  "- first point",
  "- second point",
  "",
  "Call `rex.client.queue` next.",
}, "\n")
local spoken = clean.markdown(md)
has("md heading", spoken, "Result.")
has("md bold stripped", spoken, "The build passed.")
has("md link text", spoken, "See the docs.")
has("md code skipped", spoken, "bash code block skipped.")
lacks("md code body", spoken, "make test")
has("md table row", spoken, "login, failed.")
lacks("md table separator", spoken, "---")
has("md bullets", spoken, "first point.\nsecond point.")
has("md inline code kept", spoken, "rex.client.queue")
has("md code kept when asked", clean.markdown(md, { skip_code = false }), "make test")

-- agents: claude transcript -------------------------------------------------

local agents = require("agents")
local claude = agents.adapters[1]
local function entry(t) return rex.json.encode(t) end
local lines = {
  entry({ type = "user", message = { role = "user", content = "old question <system-reminder>noise</system-reminder>" } }),
  entry({ type = "assistant", uuid = "a1", message = { content = { { type = "text", text = "old answer" } } } }),
  entry({ type = "user", message = { role = "user", content = "read the pane" } }),
  entry({ type = "assistant", message = { content = { { type = "thinking", thinking = "hmm" } } } }),
  entry({ type = "assistant", uuid = "b1", message = { content = { { type = "text", text = "Checking first." } } } }),
  entry({ type = "assistant", message = { content = { { type = "tool_use", name = "Bash" } } } }),
  entry({ type = "user", message = { content = { { type = "tool_result", content = "tool output" } } } }),
  entry({ type = "user", isMeta = true, message = { content = "meta note" } }),
  entry({ type = "assistant", isSidechain = true, message = { content = { { type = "text", text = "subagent chatter" } } } }),
  entry({ type = "assistant", uuid = "b2", message = { content = { { type = "text", text = "All done." } } } }),
  entry({ type = "api-request" }),
}
-- A conversation, one line for each thing written, as Claude Code keeps it.
local function you(text, more)
  local t = { type = "user", message = { role = "user", content = text } }
  for k, v in pairs(more or {}) do t[k] = v end
  return entry(t)
end
local function says(id, text) return entry({ type = "assistant", uuid = id, message = { content = { { type = "text", text = text } } } }) end
local function does(name, id, input)
  return entry({ type = "assistant", uuid = "do", message = { content = { { type = "tool_use", name = name or "Bash", id = id, input = input } } } })
end
local function gets(id) return entry({ type = "user", message = { content = { { type = "tool_result", tool_use_id = id, content = "tool output" } } } }) end
-- What would be read of it: the parts, with a > where it begins.
local function reads(said, heard, notes)
  local parts, start = agents.latest(claude.turns_from_lines(said), heard, notes)
  local out = {}
  for i, part in ipairs(parts or {}) do out[i] = (i == start and "> " or "") .. part.text end
  return table.concat(out, " | ")
end

local turns = claude.turns_from_lines(lines)
check("turn count", #turns, 2)
check("turn prompt strips reminders", turns[1].prompt, "old question")
check("reply: all since your message", reads(lines), "> Checking first. | All done.")
check("reply: only the message, if you don't want the notes", reads(lines, nil, false), "> All done.")
check("reply: nothing yet", reads({ lines[1] }), "")
check("reply: nothing since your message, so the one before", reads({ you("a"), says("a1", "Answer."), you("b") }), "> Answer.")

local long = "Here is what I found. " .. string.rep("It goes on. ", 40)
check("reply: a long text before a tool call is a message too", reads({ you("a"), says("1", long), does(), gets(), says("2", "Saved.") }, nil, false),
  "> " .. long .. " | Saved.")
local at_work = { you("a"), says("1", "Looking."), does(), gets(), says("2", "Trying."), does(), gets() }
check("reply: at work, its notes are all there is", reads(at_work, nil, false), "> Looking. | Trying.")
check("reply: at work, on from what you heard", reads(at_work, "1"), "Looking. | > Trying.")
local for_long = { you("a") }
for i = 1, 9 do for_long[#for_long + 1], for_long[#for_long + 2], for_long[#for_long + 3] = says("n" .. i, "Note " .. i .. "."), does(), gets() end
check("reply: at work for long, without the notes, its last few", reads(for_long, nil, false), "> Note 5. | Note 6. | Note 7. | Note 8. | Note 9.")

local working = { you("Go"), says("1", long), does(), gets(), says("2", long .. " So it's done."), does(), gets(), says("3", long .. " That was all.") }
check("reply: begins right after your message, however long it is", select(2, agents.latest(claude.turns_from_lines(working))), 1)
check("reply: or where you left off", select(2, agents.latest(claude.turns_from_lines(working), "2")), 3)
check("reply: heard to the end, it's all of it once more", select(2, agents.latest(claude.turns_from_lines(working), "3")), 1)

-- What you type while it's at work is written down when it gets to it.
local function typed_meanwhile(text, human)
  return entry({ type = "attachment", uuid = "q", timestamp = "2026-12-24T02:31:04.150Z",
    attachment = { type = "queued_command", prompt = text, humanTurn = human, commandMode = "prompt" } })
end
check("reply: what you typed while it was at work begins a new one",
  reads({ you("a"), says("1", "Looking."), does(), gets(), typed_meanwhile("and the docs?", true), says("2", "Those too.") }), "> Those too.")
check("reply: what another agent wrote then doesn't",
  reads({ you("a"), says("1", "Looking."), does(), gets(), typed_meanwhile("<agent-message>hi</agent-message>"), says("2", "Done.") }), "> Looking. | Done.")

-- Back, a message of yours at a time.
do
  local talk = claude.turns_from_lines({ you("one"), says("1", "First."), says("2", "More."), you("two"), you("three"), says("3", "Third."), you("four"),
    says("4", "Fourth.") })
  local function step(id, by)
    local parts, turn = agents.turn(talk, id, by)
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
    for i, r in ipairs(list) do out[i] = ('{"ts":%d,"role":"%s","by":"deepseek","content":%s}'):format(1798019000 + i, r[1], rex.json.encode(r[2])) end
    return hako.turns_from_lines(out)
end
local night_shift = rows({ { "user", "Close it out" }, { "assistant", "Checking the tree first." }, { "tool", "git status" }, { "result", "clean" },
  { "assistant", "Closed out.\n\n1. Push it." }, { "system", "worked for 9s" } })
check("hako: a turn, as you said it", night_shift[1].prompt, "Close it out")
check("hako: when", night_shift[1].at, "2026-12-23T09:43:21Z")
check("hako: a line before a tool call is a note", night_shift[1].parts[1].note, true)
check("hako: its message isn't", night_shift[1].parts[2].note, nil)
check("hako: that's what is read, without the notes", agents.latest(night_shift, nil, false)[1].text, "Closed out.\n\n1. Push it.")
check("hako: calls inside a message aren't", rows({ { "user", "Go" }, { "assistant", "Done.\n<tool name=\"run\">rm x</tool>" } })[1].parts[1].text, "Done.\n")
check("hako: only a call is no message", #rows({ { "user", "Go" }, { "assistant", "<tool_call>{}</tool_call>" } })[1].parts, 0)
check("hako: what it answered before your message is another turn", #rows({ { "assistant", "Hello." }, { "user", "Go" }, { "assistant", "Done." } }), 2)
check("hako: is it one", tostring(hako.detect({ argv0 = "hako" })) .. tostring(hako.detect({ argv0 = "x", path = "/usr/local/bin/hako" })) .. tostring(hako.detect({ argv0 = "hakoniwa", path = "/bin/hakoniwa" })), "truetruefalse")
end

check("turn: when you said it", claude.turns_from_lines({ you("Go", { timestamp = "2026-12-23T16:39:05.000Z" }) })[1].at > "2026-12-23T16:37:12", true)

-- The list of panes: who waits for you, what's new and done, who's at work, then the rest.
local function titles(panes)
  local out = {}
  for i, p in ipairs(panes) do out[i] = p.title end
  return table.concat(out, " ")
end
check("panes: in what order", titles(agents.sort_panes({
  { title = "heard", status = "idle", since = 50 }, { title = "busy", status = "busy", since = 10, new = true },
  { title = "older", status = "idle", since = 20, new = true }, { title = "newest", status = "idle", since = 40, new = true },
})), "newest older busy heard")
check("panes: one that waits for you comes first", titles(agents.sort_panes({
  { title = "new", status = "idle", since = 90, new = true }, { title = "asks", status = "blocked", since = 0 } })), "asks new")
check("panes: as they come when it's all the same", titles(agents.sort_panes({
  { title = "a", status = "idle", since = 0 }, { title = "b", status = "idle", since = 0 }, { title = "c", status = "idle", since = 0 } })), "a b c")
check("opening: on one line, without its markdown", agents.opening("## Done\n\n- **All 14** tests `pass`, see [the log](http://x.y).", 72),
  "Done All 14 tests pass, see the log.")
check("opening: cut between words", agents.opening("One two three. Four five six.", 20), "One two three. Four\226\128\166")
check("opening: not after a comma", agents.opening("One two, three four", 11), "One two\226\128\166")
check("opening: of nothing", agents.opening(nil, 20), "")

-- What Claude Code writes as if you had typed it isn't a message of yours.
local answered = { you("a"), says("1", "Looking."), does(), gets(), says("2", "The answer.") }
local function after(...)
  local t = {}
  for i, l in ipairs(answered) do t[i] = l end
  for _, l in ipairs({ ... }) do t[#t + 1] = l end
  return t
end
check("reply: after the conversation was compacted",
  reads(after(you("This session is being continued from a previous one.", { isCompactSummary = true }))), "> Looking. | The answer.")
check("reply: after a slash command", reads(after(you("<command-name>/model</command-name>"),
  you("<local-command-stdout>Set model</local-command-stdout>"))), "> Looking. | The answer.")
check("reply: after you stopped it", reads(after(you({ { type = "text", text = "[Request interrupted by user]" } }))), "> Looking. | The answer.")
local noticed = after(you("<task-notification>done</task-notification>", { turnOrigin = "task_notification" }),
  says("3", "Checking it."), does(), gets(), says("4", "It passed."))
check("reply: a task in the background ended, so both messages", reads(noticed, nil, false), "> The answer. | It passed.")
check("reply: and only the second when you heard the first", reads(noticed, "2", false), "The answer. | > It passed.")
check("reply: all heard, so all of it again", reads(noticed, "4", false), "> The answer. | It passed.")
local finding = "This is what the check found. " .. string.rep("It goes on. ", 40)
local updated = after(you("<task-notification>done</task-notification>"), says("4", finding))
check("reply: a long last one isn't where it begins", reads(updated), "> Looking. | The answer. | " .. finding)
local quiet = after(you("<task-notification>1</task-notification>"), says("4", "All quiet."), you("<task-notification>2</task-notification>"), says("5", "Still quiet."))
check("reply: updates of a line come with the answer", reads(quiet), "> Looking. | The answer. | All quiet. | Still quiet.")
check("reply: heard a note, then came the message", reads(answered, "1"), "Looking. | > The answer.")
check("reply: older versions don't say who wrote it", reads(after(you("<task-notification>done</task-notification>"), says("4", "It passed."))),
  "> Looking. | The answer. | It passed.")
check("reply: a wake-up isn't yours", reads(after(you("check again", { turnOrigin = "scheduled" }), says("4", "All quiet."))),
  "> Looking. | The answer. | All quiet.")
check("reply: a message you queued is", reads(after(you("and the docs?", { turnOrigin = "human" }), says("4", "Done too."))), "> Done too.")
check("reply: a tag you typed is", reads(after(you("<div> looks wrong"), says("4", "Fixed."))), "> Fixed.")

local ask_you = { questions = { { question = "Which color?", options = { { label = "Red", description = "like a rose" }, { label = "Blue" } } } } }
local asking = { you("a"), says("1", "Two ways to go."), does("AskUserQuestion", "q1", ask_you) }
check("reply: a question to pick an answer for", reads(asking),
  "> Two ways to go. | Which color?\n- Option 1: Red. like a rose\n- Option 2: Blue")
asking[4], asking[5] = gets("q1"), says("2", "Blue it is.")
check("reply: not once it's answered", reads(asking), "> Two ways to go. | Blue it is.")

local function left(turns, heard, most, notes)
  local out = {}
  for i, t in ipairs(agents.not_heard(turns, heard, most, notes)) do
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
check("unread: what came after the part you heard", left(claude.turns_from_lines(noticed), "2", nil, false), "a: It passed.")
check("unread: notes while it's at work", left(claude.turns_from_lines(at_work), nil), "a: Looking. | Trying.")
check("unread: auto-read waits for the message", left(claude.turns_from_lines(at_work), nil, nil, "none"), "")
check("unread: with nothing heard, no more than the last reply", left(claude.turns_from_lines(updated), nil, nil, false), "a: The answer. | " .. finding)
check("unread: all of them after one you heard", left(claude.turns_from_lines(quiet), "1"), "a: The answer. | All quiet. | Still quiet.")
local many = {}
for i = 1, 8 do many[i] = { prompt = "q" .. i, parts = { { text = "t" .. i, id = "u" .. i, run = 1 } } } end
check("unread capped", left(many, "u1", 3), "q6: t6; q7: t7; q8: t8")
check("detect claude argv0", claude.detect({ argv0 = "claude" }), true)
check("detect claude path", claude.detect({ path = "/Users/x/.local/share/claude/versions/2.1.0" }), true)
check("detect not claude", claude.detect({ argv0 = "zsh", path = "/bin/zsh" }), false)

-- indicator -----------------------------------------------------------------

local indicator = require("indicator")
local shown = indicator.format("playing", 3, 12, "shell")
check("indicator playing", shown, indicator.PLAY .. " 3/12 " .. indicator.DOT .. " shell")
check("indicator paused", indicator.format("paused", 1, 2, "x"), indicator.PAUSE .. " 1/2 " .. indicator.DOT .. " x")
check("indicator base strips prefix", indicator.base(shown), "shell")
check("indicator base keeps plain", indicator.base("my pane"), "my pane")
check("indicator base nil", indicator.base(nil), "")

-- util / render -------------------------------------------------------------

local util = require("util")
util.log = function() end -- these run on your own Rex; keep its log out of it
check("util os", ({ macos = true, linux = true, windows = true })[util.os], true)
check("util state dir", util.state_dir():find("[/\\]rex%-voice$") ~= nil, true)
if os.setenv then
  os.setenv("REX_VOICE_TEST", "")
  check("a setting that's empty counts as not set", util.env("REX_VOICE_TEST"), nil)
  os.setenv("REX_VOICE_TEST", "a")
  check("and any other as it is", util.env("REX_VOICE_TEST"), "a")
end
-- What's written from here on goes into a folder of its own, not among your settings.
local scratch = util.state_dir("test")
-- A transcript is read again only when there's more in it.
do
  local path, parses = scratch .. "/chat.jsonl", 0
  local lines_read
  local function parse(lines, so_far) parses, lines_read = parses + 1, #lines; return claude.turns_from_lines(lines, so_far) end
  local function last() local t = agents.read_back(path, parse, {}); return t[#t].parts[#t[#t].parts].text end
  util.write(path, table.concat({ you("one"), says("1", "First.") }, "\n") .. "\n")
  local a, b = last(), last()
  check("chat: read once", a .. b .. parses, "First.First.1")
  util.write(path, table.concat({ you("one"), says("1", "First."), says("2", "Second.") }, "\n") .. "\n")
  check("chat: and again with more in it", last() .. parses, "Second.2")
  check("chat: but only what's new", lines_read, 1)
  local function add(text) local f = io.open(path, "ab"); f:write(text); f:close() end
  add(you("two") .. "\n" .. says("3", "Third.") .. "\n")
  check("chat: that goes on where it was", last() .. lines_read .. #agents.read_back(path, parse, {}), "Third.22")
  local whole = says("4", "Fourth.") .. "\n"
  add(whole:sub(1, 30))
  check("chat: a line that's only half there isn't one", last(), "Third.")
  add(whole:sub(31))
  check("chat: and once it's there, it is", last(), "Fourth.")
  util.write(path, table.concat({ you("new"), says("9", "From the start.") }, "\n") .. "\n")
  check("chat: another one in its place", last() .. #agents.read_back(path, parse, {}), "From the start.1")
  local function shape(turns)
    local out = {}
    for _, t in ipairs(turns) do
      out[#out + 1] = tostring(t.prompt)
      for _, p in ipairs(t.parts) do out[#out + 1] = table.concat({ p.text, p.id or "", p.run or "", tostring(p.note) }, "/") end
    end
    return table.concat(out, "|")
  end
  local bits, all = {}, { you("a"), says("1", "I look."), does(), says("2", "Then this."), says("3", "And that."), you("b"), says("4", "Yes."), does(), says("5", "Done.") }
  local so_far, turns
  for _, line in ipairs(all) do turns, so_far = claude.turns_from_lines({ line }, so_far) end
  check("chat: line by line it's the same as at once", shape(turns), shape((claude.turns_from_lines(all))))
end
local function apart(u)
  u.state_dir = function(sub) return u.mkdir(sub and (scratch .. "/" .. sub) or scratch) end
end
apart(util)
-- The files Claude Code keeps.
local folder = util.mkdir(scratch .. "/claude")
for _, sub in ipairs({ "/sessions", "/projects", "/projects/-x-y" }) do util.mkdir(folder .. sub) end
local function session(status) util.write_json(folder .. "/sessions/1.json", { sessionId = "s1", cwd = "/x y", status = status }) end
local function status(is) session(is); return claude.status({ pid = 1 }, { claude_dir = folder }) end
check("status busy", status("busy"), "busy")
check("status idle", status("idle"), "idle")
check("status: done, with a command still running", status("shell"), "idle")
check("status unknown", claude.status({ pid = 2 }, { claude_dir = folder }), nil)
local bulk = entry({ type = "user", message = { content = { { type = "tool_result", content = string.rep("x", 200000) } } } })
local file = { you("old"), says("0", "Old answer."), you("the task"), says("1", long) }
for _ = 1, 8 do file[#file + 1], file[#file + 2] = does(), bulk end
file[#file + 1] = says("2", "The end.")
util.write(folder .. "/projects/-x-y/s1.jsonl", table.concat(file, "\n") .. "\n")
local far = claude.turns({ pid = 1 }, { claude_dir = folder })
check("a turn that takes megabytes is read from its start", #agents.latest(far), 2)
check("and the message it answers is known", far[#far].prompt, "the task")
local changes = util.read(root .. "/CHANGELOG.md") or ""
check("the version is the changelog's", changes:match("\n## %[v([%d%.]+)%]"), util.VERSION)
local render = require("render")
local argv = render.engines.macos.argv("{file}", { voice = "Ava", rate = 200 })
check("macos argv", table.concat(argv, " "), "say -v Ava -r 200 -f {file}")
if util.mac then check("render picks macos", render.engine({}).name, "macos") end
local es = render.engines["espeak-ng"].argv("f.txt", { rate = 200, voice = "en-us" })
check("espeak argv", table.concat(es, " "), "espeak-ng -s 200 -v en-us -f f.txt")
check("render named engine", render.engine({ renderer = "espeak-ng" }).name, "espeak-ng")
local win = render.engines.windows.argv("C:/x y/f.txt", { rate = 230, voice = "Microsoft Zira Desktop" })
check("windows rate mapped", win[#win - 2], "2")
check("windows file arg intact", win[#win - 3], "C:/x y/f.txt")
check("agents project dir", ("/Users/me/Mobile Documents/com~apple"):gsub("[^%w]", "-"), "-Users-me-Mobile-Documents-com-apple")

-- output devices -------------------------------------------------------------

local dev = render.engines.macos.argv("{file}", { voice = "Ava", rate = 200, device = "Rex Speaker" })
check("macos argv with device", table.concat(dev, "|"), "say|-v|Ava|-r|200|-a|Rex Speaker|-f|{file}")
local nodev = render.engines.macos.argv("{file}", { rate = 200, device = "" })
check("macos argv empty device", table.concat(nodev, " "), "say -r 200 -f {file}")
local tofile = render.engines.macos.to_file("in.txt", "out.m4a", { device = "Rex Speaker" })
lacks("to_file ignores device", table.concat(tofile, " "), "-a")

local outs = render.parse_outputs("  234 Built-in Output\n  223 LEVN LE-HS016 Superior\n"
  .. "   71 Soundflower (2ch)\n  223 LEVN LE-HS016 Superior\nnot a device line\n")
check("outputs parsed", #outs, 3)
check("output name", outs[2].title, "LEVN LE-HS016 Superior")
check("output by prefix", (render.find_output(outs, "LEVN") or {}).title, "LEVN LE-HS016 Superior")
check("output by full name", (render.find_output(outs, "Soundflower (2ch)") or {}).title, "Soundflower (2ch)")
check("output missing", render.find_output(outs, "AirPods"), nil)

local fake = { name = "fake", outputs = function() return outs end }
check("usable keeps connected", render.usable(fake, { device = "LEVN" }).device, "LEVN")
check("usable drops unplugged", render.usable(fake, { device = "AirPods", rate = 1 }).device, nil)
check("usable keeps the rest", render.usable(fake, { device = "AirPods", rate = 1 }).rate, 1)
check("usable no outputs", render.usable({ name = "x" }, { device = "AirPods" }).device, "AirPods")

-- sections ---------------------------------------------------------------------------

package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path
local voice = require("rex-voice")
check("sections: one per paragraph", table.concat(voice.sections_of("One.\n\nTwo.\nThree."), "|"), "One.|Two.|Three.")
local lengthy = string.rep("This sentence has about fifty characters in it now. ", 40)
local pieces = voice.sections_of(lengthy)
check("sections: a long paragraph in pieces, cut between sentences", #pieces == 3 and pieces[1]:sub(-4) == "now." and pieces[2]:sub(1, 4), "This")
check("sections: with nothing lost", table.concat(pieces, " "), lengthy)
local wide = voice.sections_of(string.rep("\230\151\165", 700)) -- three bytes each, no spaces
check("sections: never cut in the middle of a character", #wide[1] % 3 == 0 and #table.concat(wide), 2100)

-- routing: where the sound comes out ---------------------------------------------

local audio = require("rex-voice.audio")
local remote = { client = { principal = { transport = "tailnet" } }, actions = {} }
local phone = { client = { principal = { transport = "tailscale" }, info = { kind = "app", label = "iPhone" } },
  actions = { { name = "client.palette.toggle" }, { name = "client.url.open" } } }
local here = { client = { principal = { transport = "unix" } }, actions = {} }
local listening = { ready = true, device = "Rex Speaker", source = { client_id = "client:phone", streaming = true } }
local broken = { ready = false, source = { client_id = "client:phone" },
  problems = { { code = "driver_not_installed", message = "Install the driver." } } }

check("route no client", voice.decide(nil, nil, nil), "server")
check("route no client, speaker listening", voice.decide(nil, nil, listening), "speaker")
check("route no client, speaker not ready", voice.decide(nil, nil, broken), "server")
check("route uninspectable client", voice.decide("client:x", nil, listening), "server")
check("route client speak action",
  voice.decide("client:x", { actions = { { name = "client.speak" } } }, nil), "client")
check("route app on this machine", voice.decide("client:mac", here, listening), "server")
local w, d = voice.decide("client:phone", remote, listening)
check("route phone listening", w, "speaker")
check("route phone listening device", d, "Rex Speaker")
check("route bare client id", voice.decide("phone", remote, listening), "speaker")
local w2, why = voice.decide("client:phone", remote, broken)
check("route phone speaker broken, no page", w2, nil)
check("route phone speaker broken says why", why, "Install the driver.")
check("route another of your devices listening", voice.decide("client:ipad", remote, listening), "speaker")
check("route phone to the page", voice.decide("client:phone", phone, nil, {}), "page")
check("route phone to the page when its speaker isn't ready", voice.decide("client:phone", phone, broken, {}), "page")
check("route phone to its speaker when it is", voice.decide("client:phone", phone, listening, {}), "speaker")
local w3, how = voice.decide("client:phone", phone, nil, { missing = "No Perl." })
check("route phone, page can't work", w3, nil)
check("route phone, says why it can't", how, "No Perl.")
has("route old app says so", select(2, voice.decide("client:phone", remote, nil, {})), "too old")
local idle = { ready = false, source = { client_id = "client:phone", streaming = false } }
local w4, why4 = voice.decide("client:phone", remote, idle)
check("route own speaker not ready", w4, nil)
has("route own speaker not ready says so", why4, "too old")
local cli = { client = { info = { kind = "cli" }, principal = { transport = "unix" } }, actions = {} }
check("route watcher, speaker listening", voice.decide("client:cli", cli, listening), "speaker")
check("route watcher, nobody listening", voice.decide("client:cli", cli, nil), "server")
check("route watcher, page open", voice.decide("client:cli", cli, nil, { ready = true }), "page")
check("route watcher, page open but never tapped", voice.decide("client:cli", cli, nil, { ready = false }), "server")
check("route mac app, page open on the phone", voice.decide("client:mac", here, nil, { ready = true }), "server")
local items = voice.output_items({ { id = "LEVN X", title = "LEVN X" }, { id = "Rex Speaker", title = "Rex Speaker" } }, "LEVN")
check("output picker system first", items[1].id, "system")
check("output picker marks current", items[2].detail, "current")
check("output picker system not current", items[1].detail, nil)
has("output picker explains Rex Speaker", items[3].subtitle or "", "phone")
check("output picker system current", voice.output_items({}, "")[1].detail, "current")
local mac = { client = { info = { kind = "app" }, principal = { transport = "unix" } }, actions = {} }
check("route mac app, phone listening", voice.decide("client:mac", mac, listening), "server")

-- the page on a phone ---------------------------------------------------------------

apart(require("rex-voice.util"))
local page = require("rex-voice.page")
check("page address", page.url({ url = "http://localhost:1/x/" }, "Zoe's iPhone"), "http://localhost:1/x/?on=Zoe%27s%20iPhone")
check("page address, to talk", page.url({ url = "http://localhost:1/x/" }, "iPad", true), "http://localhost:1/x/?on=iPad&talk=1")
check("page address, through the door", page.url({ url = "http://localhost:1/x/" }, "iPad", true, true), "http://localhost:1/x/?on=iPad&talk=1&door=1")
check("an iPhone by its name", page.phone("Zoe's iPhone"), true)
check("a name that says nothing", page.phone("carbon"), false)
util.mkdir(scratch .. "/page")
util.write_json(scratch .. "/page/phones.json", { carbon = true })
check("one that turned out to be an iPhone", page.phone("carbon"), true)
check("page as a link in a terminal", page.link("http://localhost:1/", "here"), "\27]8;;http://localhost:1/\27\\here\27]8;;\27\\")
check("page needs an engine that makes files", page.missing({ name = "x" }) ~= nil, true)
check("page works here", page.missing({ name = "x", to_file = function() end }), util.windows and page.missing() or nil)
check("page not asked for before", page.asked("test phone"), false)
check("page asked for a moment ago", page.asked("test phone"), false)
page.answered("test phone")
check("page opened, so nothing to make up for", (util.read_json(util.state_dir("page") .. "/asked.json") or {})["test phone"], nil)

-- It wears the theme of the pane, from what a terminal says of its palette.
local function palette(colors)
  local out = {}
  for i, c in pairs(colors) do
    out[#out + 1] = "\27]4;" .. i .. ";rgb:" .. c:sub(1, 2) .. "/" .. c:sub(3, 4) .. "/" .. c:sub(5, 6) .. "\27\\"
  end
  return table.concat(out) .. "the pane's text"
end
local dark = { [1] = "ff7b72", [3] = "d29922", [4] = "58a6ff", [6] = "39c5cf", [9] = "ffa198", [11] = "e3b341", [12] = "79c0ff",
  [14] = "56d4dd", [15] = "ffffff", [16] = "0d1117", [17] = "1e2b3e", [231] = "e6edf3" }
local light = { [1] = "cf222e", [3] = "4d2d00", [4] = "0969da", [6] = "1b7c83", [9] = "a40e26", [11] = "633c01", [12] = "218bff",
  [14] = "3192aa", [15] = "8c959f", [16] = "ffffff", [17] = "cee1f8", [231] = "1f2328" }
local night, day = page.theme(palette(dark)), page.theme(palette(light))
check("theme: a dark one", night.light, false)
check("theme: its colors", table.concat({ night.back, night.text, night.blue, night.red, night.yellow }, " "), "0d1117 e6edf3 58a6ff ff7b72 d29922")
check("theme: what stands on its blue", night.on_blue, "0d1117")
check("theme: a light one", day.light, true)
check("theme: white stands on a deep blue", day.on_blue, "ffffff")
dark[4] = "0a1a3a"
check("theme: another color where its blue can't be seen", page.theme(palette(dark)).blue, "79c0ff")
check("theme: and its number, for the terminal", page.theme(palette(dark)).at.blue, 12)
dark[4], dark[16], dark[17], dark[231] = "58a6ff", "000000", "00005f", "ffffff"
check("theme: xterm's own colors say nothing of it", page.theme(palette(dark)), false)
check("theme: nor does nothing", page.theme(nil), nil)
local both = page.style({ dark = night, light = day })
has("style: the dark one is for a device in dark mode", both, "@media (prefers-color-scheme: dark) { :root { --back: #0d1117;")
has("style: and the light one", both, "@media (prefers-color-scheme: light) { :root { --back: #ffffff;")
lacks("style: only what's known", page.style({ dark = night }), "light")

-- What Rex says a pane's program is doing.
local vutil = require("rex-voice.util")
local block_call, typed = vutil.block_call, {}
local function says_it(records)
  vutil.block_call = function(method, _, _, args)
    if method == "program_status" then return { records = records } end
    typed[#typed + 1] = args
    return {}
  end
end
says_it({ { state = "working", app = "claude-code" }, { id = "task", state = "blocked", kind = "permission", msg = "Allow it?" } })
check("doing: what matters most", vutil.doing("b", "s").state, "blocked")
check("typing: not into a menu", select(2, vutil.type_into("b", "s", "yes", true)), "It waits for your answer in Rex: Allow it?")
check("typing: nothing was typed", #typed, 0)
says_it({})
check("doing: nothing said", vutil.doing("b", "s"), nil)
check("typing: elsewhere it is", vutil.type_into("b", "s", "yes", true), true)
check("typing: with Return", #typed[1].parts, 2)
vutil.block_call = block_call
check("menu: Claude Code's questions", vutil.menu({ state = "blocked", kind = "question", app = "claude-code" }), true)
check("menu: a question that's to be typed", vutil.menu({ state = "blocked", kind = "question", app = "npm" }), false)
check("menu: not at work", vutil.menu({ state = "working" }), false)
check("menu: not without a word", vutil.menu(nil), false)

-- Ready to be looked at, and what may take the place of what.
local queue = require("rex-voice.queue")
require("rex-voice.indicator").enabled = false
local on_paper = { page = true, renderer = "paper" } -- so that nothing is heard
require("rex-voice.render").engines.paper = { name = "paper", argv = function() return {} end, to_file = function() return { "true" } end }
local reading_for, replies = voice.reading_for, {}
voice.reading_for = function(block) return replies[block] end
local function reply(text, prompt) return { text, start = 1, key = text, prompt = prompt, marker = { key = "t:" .. text, id = "1" } } end
replies.a, replies.b = reply("From a.", "Go on"), reply("From b.", "And you?")
local vagents = require("rex-voice.agents")
local went_on, answered = vagents.went_on, false
vagents.went_on = function() return answered end
check("ready: in view", voice.ready("a", {}).ok, true)
check("ready: with what you had asked", queue.status().prompt, "Go on")
check("ready: Play begins there", queue.paused("a"), true)
check("ready: since when, the way agents write it", (queue.paused_since() or ""):gsub("%d", "0"), "0000-00-00T00:00:00.000Z")
check("ready: it hasn't been heard", (queue.unheard() or {}).key, "t:From a.")
check("ready: another one takes its place", voice.ready("b", {}).ok and queue.sections()[1], "From b.")
queue.play(replies.b, on_paper, "From b.", { block = "b", prompt = "And you?" }, 1)
check("played: not only ready any more", queue.unheard(), nil)
util.write(queue.dir() .. "/paused", "1") -- as Pause leaves it
replies.b = reply("More from b.", "And you?")
check("in the middle of it, the next one waits", voice.ready("b", {}).busy, true)
check("so does another pane's", voice.ready("a", {}).busy, true)
check("unless you went there", voice.ready("a", {}, true).ok and queue.sections()[1], "From a.")
queue.play(replies.b, on_paper, "More from b.", { block = "b", prompt = "And you?" }, 1)
util.write(queue.dir() .. "/paused", "1")
replies.b, answered = reply("The answer.", "Do that"), true
check("or it has answered you since", voice.ready("b", {}).ok and queue.sections()[1], "The answer.")
answered = false
local function go_back() queue.ready({ "An older one." }, "older", { block = "b", turn = { id = "1", later = true } }, 1) end
go_back()
replies.b = reply("The newest.", "Go on")
check("an older one you went back to stays", tostring(voice.ready("b", {}).busy) .. queue.sections()[1], "trueAn older one.")
check("also when it's asked for by the pane", tostring(voice.read({}, nil, { block = "b", ready = true }).busy) .. queue.sections()[1], "trueAn older one.")
check("unless you want the newest", voice.read({}, nil, { block = "b", ready = "newest" }).ok and queue.sections()[1], "The newest.")
go_back()
check("or come from another pane", voice.ready("b", {}, true).ok and queue.sections()[1], "The newest.")
go_back()
answered = true
check("or it has answered you since you went back", voice.ready("b", {}).ok and queue.sections()[1], "The newest.")
go_back()
check("another pane's takes its place", voice.ready("a", {}).ok and queue.sections()[1], "From a.")
do
  local time, asked = rex.time, os.date("!%Y-%m-%dT%H:%M:%S.998Z")
  rex.time = nil -- before Rex 1.1
  go_back()
  check("with only whole seconds, what you asked in the same one was before", queue.paused_since() > asked, true)
  rex.time = time
end
vagents.went_on = went_on
queue.append({ "New." }, on_paper, { block = "b" })
check("auto-read doesn't wait for what's only ready", queue.sections()[1], "New.")
queue.stop()
check("stopped: nothing left", queue.status().prompt, nil)

-- The queue is files, and it takes a moment until they're all another reading's.
do
  local d, seen = queue.dir(), {}
  check("whole: nothing is queued", tostring(queue.whole().reading) .. queue.whole().count, "nil0")
  local write = vutil.write
  vutil.write = function(path, s) -- as another process sees it before each of them
    if path:find(d, 1, true) then seen[#seen + 1] = queue.whole() or false end
    return write(path, s)
  end
  queue.ready({ "One.", "Two." }, "k", { block = "b", prompt = "Go on", turn = { id = "7" } }, 2, {})
  local first = queue.whole()
  queue.ready({ "Else." }, "k2", { block = "b" }, 1)
  vutil.write = write
  local empty, half, old = 0, 0, 0
  for _, st in ipairs(seen) do
    if st and not st.reading then empty = empty + 1
    elseif st and st.reading ~= first.reading then half = half + 1
    elseif st then old = old + (st.count == 2 and st.pos == 2 and st.block == "b" and st.turn.id == "7" and st.prompt == "Go on" and 1 or -100) end
  end
  check("whole: it's looked at often enough", #seen > 10, true)
  check("whole: empty only before the first", empty, 1)
  check("whole: the one before, to the last", old, 1)
  check("whole: and never half of one", half, 0)
  check("whole: then the new one", queue.whole().reading ~= first.reading and queue.whole().count, 1)
  util.write(d .. "/reading", "since " .. os.time())
  check("whole: not while it's being replaced", queue.whole(), nil)
  util.write(d .. "/reading", "since " .. os.time() - 60)
  check("whole: whoever did that is gone", queue.whole().reading, nil)
  queue.stop()
  check("whole: stopped", tostring(queue.whole().reading) .. queue.whole().count, "nil0")
end

-- Where a reading stopped, and what happens while the device it plays on is gone.
do
  local d = queue.dir()
  local turn = { id = "7" }
  queue.play({ "One.", "Two." }, on_paper, "k", { block = "b", turn = turn }, 1)
  queue.keep_place(2, 4.5)
  check("place: not for another section", queue.place(1), 0)
  queue.keep_place(2, 4.5)
  check("place: where it stopped", queue.place(2), 4.5)
  check("place: once", queue.place(2), 0)
  queue.keep_place(1, 3)
  queue.play({ "Else." }, on_paper, "k2", { block = "b", turn = turn }, 1)
  check("place: not in another reading", queue.place(1), 0)
  queue.play({ "One.", "Two." }, on_paper, "k", { block = "b", turn = turn }, 1)
  local mine = util.read(d .. "/gen")
  util.write(d .. "/alive", mine .. " " .. os.time())
  queue.away()
  check("away: that's paused", tostring(queue.paused("b")) .. tostring(queue.playing()), "truefalse")
  check("away: by the same player still", util.read(d .. "/gen"), mine)
  queue.back()
  check("back: not any more", queue.paused("b"), false)
  queue.away()
  queue.pause()
  check("away, and Pause: then it doesn't go on by itself", tostring(util.exists(d .. "/away")) .. tostring(util.read(d .. "/gen") ~= mine) .. tostring(queue.paused("b")), "falsetruetrue")

  -- More of the reply that's being read.
  local same, more = queue.grow({ "One.", "Two.", "Three." }, "k+", { block = "b", turn = turn })
  check("more: it's added", tostring(same) .. tostring(more) .. #queue.sections(), "truetrue3")
  same, more = queue.grow({ "One.", "Two.", "Three." }, "k+", { block = "b", turn = turn })
  check("more: nothing new", tostring(same) .. tostring(more), "truefalse")
  check("more: not when it's changed", queue.grow({ "One!", "Two.", "Three.", "Four." }, "k", { block = "b", turn = turn }), false)
  check("more: nor from another turn", queue.grow({ "One.", "Two.", "Three.", "Four." }, "k", { block = "b", turn = { id = "8" } }), false)
  check("more: nor from another pane", queue.grow({ "One.", "Two.", "Three.", "Four." }, "k", { block = "c", turn = turn }), false)
  check("more: so it's as it was", #queue.sections(), 3)
  queue.stop()
end

-- What's known about a device.
do
  local writes, swap = 0, util.swap_json
  util.swap_json = function(...) writes = writes + 1; return swap(...) end
  util.note_device("a phone", { speaker = "yes" })
  util.note_device("a phone", { speaker = "yes" })
  util.note_device("", { speaker = "yes" })
  util.swap_json = swap
  check("device: noted, once", util.device("a phone").speaker .. writes, "yes1")
  util.note_device("a phone", { mic = "yes" })
  check("device: with what was known", util.device("a phone").speaker .. util.device("a phone").mic, "yesyes")
  check("device: nothing of another", next(util.device("a tablet")), nil)
  check("device: nor of one without a name", next(util.device(nil)), nil)
  local seconds = util.idle()
  check("idle: seconds, where it can be known", seconds == nil or type(seconds) == "number" and seconds >= 0, true)
end

-- Connecting a phone's sound again: what's tried, and in which order.
do
  local vjoin, vaudio = require("rex-voice.join"), require("rex-voice.audio")
  local jutil = require("rex-voice.util")
  local was, connected, log = { pane = vjoin.ways.pane, list = vjoin.ways.list }, vaudio.connected, jutil.log
  local on, tried, works = false, {}, {}
  vaudio.connected = function() return on end
  jutil.log = function() end
  for _, way in ipairs(vjoin.WAYS) do
    vjoin.ways[way] = function() tried[#tried + 1] = way; on = works[way] == true; return on end
  end
  local function back(device, flavor)
    on, tried = false, {}
    return tostring(vjoin.back({ session = "session:x", client = "client:x", device = device, block = "block:x", flavor = flavor, wait = 0 })) .. " " .. table.concat(tried, " ")
  end
  works = { list = true }
  check("sound: one way after the other", back("phone 1"), "true pane list")
  check("sound: noted that it can", jutil.device("phone 1").speaker, "yes")
  check("sound: what worked is first the next time", back("phone 1"), "true list")
  works = { pane = true }
  check("sound: and if it doesn't any more, the other", back("phone 1"), "true list pane")
  works = {}
  back("phone 1")
  check("sound: what doesn't work any more isn't what's known to", jutil.device("phone 1").way, false)
  works = {}
  check("sound: no way", back("phone 2") .. ", " .. back("phone 2"), "false pane list, false pane list")
  check("sound: that's not held against it", back("phone 2"), "false pane list")
  check("sound: nothing noted then", jutil.device("phone 2").speaker, nil)
  works = { pane = true }
  check("mic: the same way", back("phone 3", vaudio.MIC) .. tostring(jutil.device("phone 3").mic) .. tostring(jutil.device("phone 3").speaker), "true paneyesnil")
  vjoin.ways.pane = function() error("oh") end
  vjoin.ways.list = function() on = true; return true end
  check("sound: an error is only that way's", back("phone 4"):match("^%a+"), "true")
  -- Back in the app it connects by itself: the microphone first, the speaker some seconds later.
  local clock, pause = 0, jutil.pause
  jutil.pause = function(s) clock = clock + s end
  vjoin.ways.pane = function() tried[#tried + 1] = "pane"; on = true; return true end
  local function alone(mic, speaker, wait, flavor)
    on, clock, tried = false, 0, {}
    vaudio.connected = function(_, f) return on or clock > (f == vaudio.MIC and mic or speaker) - 0.01 end
    local ok = vjoin.back({ session = "session:x", client = "client:x", device = "phone 5", block = "block:x", flavor = flavor, wait = wait })
    return string.format("%s %.1f %s", tostring(ok), clock, table.concat(tried, " "))
  end
  check("sound: there already", alone(0, 0), "true 0.0 ")
  check("sound: by itself, so nothing is tried", alone(1, 2), "true 2.0 ")
  check("sound: on a bad line", alone(1, 6), "true 6.0 ")
  check("sound: it has only just joined", alone(4, 9, 5), "true 9.0 ")
  check("sound: no sign of that", alone(99, 99), "true 1.6 pane")
  check("sound: straight from another tab, where its microphone is still on", alone(0, 99, 0.4), "true 0.4 pane")
  check("sound: it's been waited for already", alone(0, 99, 0), "true 0.0 pane")
  check("sound: the microphone, and then nothing", alone(1, 99), "true 7.0 pane")
  check("mic: it doesn't wait for the speaker", alone(1, 99, nil, vaudio.MIC), "true 1.0 ")
  jutil.pause = pause
  for way, f in pairs(was) do vjoin.ways[way] = f end
  vaudio.connected, jutil.log = connected, log
end

-- Speech that's made before it's needed.
do
  local vclips, cutil = require("rex-voice.clips"), require("rex-voice.util")
  local s = { voice = "Ava", rate = 200 }
  check("clips: one name for one sound", vclips.name("Hi.", "Ava", 200), vclips.name("Hi.", "Ava", 200))
  check("clips: another for another voice, speed or text", vclips.name("Hi.", "Ava", 200) ~= vclips.name("Hi.", "Tom", 200)
    and vclips.name("Hi.", "Ava", 200) ~= vclips.name("Hi.", "Ava", 210) and vclips.name("Hi.", "Ava", 200) ~= vclips.name("Hi!", "Ava", 200), true)
  check("clips: not without macOS's own speech", vclips.works({ voice = "Ava", mac = false }), false)
  if cutil.mac then
    local cd = cutil.state_dir("clips")
    check("clips: not known yet whether it sounds the same", vclips.works(s), nil)
    local started, spawn = 0, cutil.spawn
    cutil.spawn = function() started = started + 1; return true end
    vclips.want("view", s, { "Hi.", "There." })
    check("clips: wanted, so they're made", started .. #(cutil.read_json(cd .. "/want-view.json") or {}).texts, "12")
    vclips.want("view", s, { "Hi." })
    check("clips: by one that's starting already", started, 1)
    cutil.spawn = spawn
    check("clips: not there yet", vclips.file("Hi.", s), nil)
    local path = cd .. "/" .. vclips.name("Hi.", "Ava", 200) .. ".aiff"
    cutil.write(path, "x")
    check("clips: now it is", vclips.file("Hi.", s), path)
    cutil.write(cd .. "/" .. vclips.name("No.", "Ava", 200) .. ".aiff.no", "")
    check("clips: one that can't be made", tostring(vclips.file("No.", s)) .. tostring(select(2, vclips.file("No.", s))), "niltrue")
    rex.exec({ "touch", "-t", "202001010000", path })
    vclips.clean(3600, { [vclips.name("Hi.", "Ava", 200)] = true })
    check("clips: an old one stays while it's wanted", cutil.exists(path), true)
    vclips.clean(3600, {})
    check("clips: and goes after that", cutil.exists(path), false)
    cutil.swap_json(cd .. "/same.json", { ["Ava|200"] = { same = true, at = os.time() } })
    check("clips: found out", vclips.works(s), true)
    vclips.tell({ voice = "", rate = 180 }, true)
    check("clips: the settings, for the voice pane", tostring(vclips.settings().voice) .. vclips.settings().rate, "nil180")
  end
end
voice.reading_for = reading_for
local orders = require("rex-voice.talk")
orders.order("send", "Before that.")
check("talk: what comes next, and what goes before it",
  table.concat({ (util.read_json(scratch .. "/talk/order") or {}).what or "", (util.read_json(scratch .. "/talk/order") or {}).before or "" }, " "), "send Before that.")

-- the buttons ---------------------------------------------------------------------

local bar = require("rex-voice.bar")
local idle_state = { playing = false, pos = 1, count = 0 }
local strip = bar.layout(80, 2, idle_state)
check("strip: play first", strip[1].id, "play")
check("strip: click play", (bar.hit(strip, 3, 1) or {}).id, "play")
check("strip: click next", (bar.hit(strip, strip[2].x + 4, 1) or {}).id, "next")
check("strip: click its second row", (bar.hit(strip, 3, 2) or {}).id, "play")
check("strip: click talk", (bar.hit(strip, strip[3].x, 1) or {}).id, "talk")
check("strip: small", strip[3].x + strip[3].w <= 40 and bar.layout(166, 10, idle_state)[1].h <= 3, true)
check("strip: click beside them", bar.hit(strip, 70, 1), nil)
has("strip: play turns into pause", bar.layout(80, 2, { playing = true, pos = 1, count = 3 })[1].text, "Pause")
check("fit: from ten rows", bar.share(0.2, 10) < 0.1 and bar.share(0.2, 10) > 0.08, true)
has("drawing shows progress", bar.draw(strip, 80, 2, { playing = true, pos = 3, count = 12 }), "3/12")
lacks("drawing has none when idle", bar.draw(strip, 80, 2, idle_state), "/")
local function typed(...)
  local got = {}
  local read = bar.reader(function(what, x, y, shift)
    got[#got + 1] = what .. " " .. tostring(x) .. (tonumber(y) and (" " .. y) or "") .. ((y == true or shift) and (what == "size" and " by itself" or " shift") or "")
  end)
  for _, chunk in ipairs({ ... }) do read(chunk) end
  return table.concat(got, "|")
end
check("input: a click", typed("\27[<0;5;1M\27[<0;5;1m"), "click 5 1")
check("input: a click in pieces", typed("\27[<0;", "5;1", "M"), "click 5 1")
check("input: two at once", typed("\27[<0;5;1M\27[<0;17;2M"), "click 5 1|click 17 2")
check("input: the wheel", typed("\27[<64;5;1M\27[<65;5;1M"), "wheel -1|wheel 1")
check("input: a drag isn't a click, and letting go isn't anything", typed("\27[<32;5;1M\27[<0;5;1m"), "drag 5 1")
check("input: a click with Shift", typed("\27[<4;5;1M"), "click 5 1 shift")
check("input: keys with Shift", typed("\27[1;2D\27[1;4C\27[1;2B"), "key left shift|key word right shift|key down shift")
check("input: undo, redo, copy and cut", typed("\26\25\3\24"), "key undo|key redo|key copy|key cut")
check("input: size", typed("\27[8;40;46t"), "size 46 40")
check("times: as Rex writes them", bar.time("2026-12-24T02:30:48.491494-05:00"), 1798097448)
check("times: in UTC", bar.time("2024-02-29T23:59:59Z"), 1709251199)
check("times: at the start of a year", bar.time("2027-01-01T00:00:00+01:00"), 1798758000)
check("times: now", math.abs(bar.now() - os.time()) <= 1, true)
check("times: not one", bar.time(nil), nil)
check("input: a new size, as it happens", typed("\27[48;44;53;704;424t"), "pixels 424 704|size 53 44 by itself")
check("input: a size in pixels, when asked", typed("\27[4;704;424t"), "pixels 424 704")
check("input: the theme", typed("\27[?997;2n\27[?997;1n"), "light true|light false")
check("input: keys and letters", typed("\27[A\27[D\27OCok\127\r"), "key up|key left|key right|text ok|key backspace|key enter")
check("input: by words", typed("\27[1;5D\27[1;3C\27\127\23"), "key word left|key word right|key cut word|key cut word")
check("input: new lines", typed("\n\27\r\27[13;2u"), "key newline|key newline|key newline")
check("input: a letter in two pieces", typed("caf\195", "\169!"), "text caf|text \195\169!")
check("input: a paste, with its lines", typed("\27[200~one\n", "two\27[201~\r"), "text one\ntwo|key enter")
do
  local got = {}
  local read, wait = bar.reader(function(what, x) got[#got + 1] = what .. " " .. tostring(x) end)
  read("\27")
  check("input: an escape may be the start of something", #got, 0)
  wait()
  check("input: or not", got[1], "key escape")
end
check("input: a click cut in two after its first byte", typed("\27", "[<0;5;1M"), "click 5 1")
check("input: escape, then a click", typed("\27", "\27[<0;5;1M"), "click 5 1")
check("input: a click after something odd", typed("\27]x", "\27[<0;5;1M"):match("click.*"), "click 5 1")

local talking = { playing = false, pos = 1, count = 0,
  talk = { busy = true, state = "listening", seconds = 72.4, meter = "0123456777", text = "Please run the tests and then push the branch" } }
local during = bar.layout(80, 3, talking)
check("talking: cancel, type, send", during[1].id .. during[2].id .. during[3].id, "canceltypesend")
check("talking: send is where talk was", during[3].x, strip[3].x)
check("talking: send waits for the microphone", bar.layout(80, 3, { talk = { busy = true, state = "starting" } })[3].off, true)
check("talking: and then it's there", during[3].off, false)
local drawn = bar.draw(during, 80, 3, talking)
has("talking: how long", drawn, "1:12")
has("talking: how loud", drawn, "\226\150\129\226\150\130\226\150\131")
has("talking: the last words", drawn, "branch")
check("talking: no line is too long", (function()
  for _, l in ipairs(bar.tail(talking.talk.text, 20, 9)) do if #l > 20 then return l end end
end)(), nil)
talking.talk = { busy = false, state = "failed", code = "silence", error = "Nothing came in from the system input" }
has("talk failed: says so", bar.draw(bar.layout(80, 3, talking), 80, 3, talking), "Didn't hear anything")
check("talk failed: buttons are back", bar.layout(80, 3, talking)[1].id, "play")
check("a narrow strip leaves the words out",
  bar.draw(bar.layout(40, 3, talking), 40, 3, talking):find("Didn't", 1, true), nil)
check("pressed shows at once", bar.draw(strip, 80, 3, { playing = false, pos = 1, count = 0, pressed = "play" })
  ~= bar.draw(strip, 80, 3, idle_state), true)
local named = { playing = true, pos = 3, count = 12, name = "docs site" }
local four = bar.layout(80, 3, named)
check("name: beside the buttons", (bar.hit(four, four[3].x + 13, 2) or {}).id, "panes")
check("and one to make the pane bigger", four[5].id, "grow")
has("name: shown", bar.draw(four, 80, 3, named), "docs site")
has("name: with the progress beside it", bar.draw(four, 80, 3, named), "3/12")
check("name: not on a narrow strip", #bar.layout(50, 3, named), 3)
check("name: a long one is cut", #bar.layout(80, 3, { count = 0, pos = 1, name = string.rep("long", 20) }) == 5
  and bar.layout(80, 3, { count = 0, pos = 1, name = string.rep("long", 20) })[4].w <= 18, true)
check("name: not while talking", #bar.layout(80, 3, { name = "docs site", talk = { busy = true, state = "listening" } }), 3)
local board = require("board")
check("fit: short enough", board.fit("api", 10), "api")
check("fit: cut", board.fit("mithraeum", 6), "mithr\226\128\166")
check("fit: wide letters", select(2, board.fit("\230\151\165\230\156\172\232\170\158", 5)), 5)
check("tail: the end of it", table.concat(bar.tail("one two three four five six", 9, 2), "|"), "four five|six")
check("tail: a word longer than the line", table.concat(bar.tail("abcdefghij", 4, 9), "|"), "abcd|efgh|ij")
check("tail: wide characters", table.concat(bar.tail("\230\151\165\230\156\172\232\170\158", 4, 9), "|"),
  "\230\151\165\230\156\172|\232\170\158")
check("tail: nothing", #bar.tail("", 10, 2), 0)
local b1, a1 = voice.bar_place({ layers = { { kind = "tiled", blocks = { { block_id = "b1", label = "agent" } },
  layout = { block_id = "b1", rect = { 0, 0, 1, 1 } } } } }, "b1")
check("bar goes under a lone pane", tostring(b1) .. " " .. tostring(a1), "nil b1")
local b2, a2, h2 = voice.bar_place({ layers = { { kind = "tiled", blocks = { { block_id = "b1", label = "agent" },
  { block_id = "b9", label = "rex-voice" } }, layout = { split = { split_id = "s1",
    before = { block_id = "b1", rect = { 0, 0, 1, 0.4 } }, after = { block_id = "b9", rect = { 0, 0.4, 1, 0.6 } } } } } } }, "b1")
check("bar goes under every pane, and is found again", tostring(b2) .. " " .. tostring(a2), "b9 s1")
check("bar knows how tall the pane is", h2, 0.4)

-- the pane with room for everything ------------------------------------------------

local function lines(text, width)
  local out = {}
  for i, l in ipairs(board.wrap(board.characters(text), width)) do out[i] = l.text end
  return table.concat(out, "|")
end
check("wrap: between words", lines("one two three four", 9), "one two|three|four")
check("wrap: a word that's too long", lines("abcdefgh ij", 5), "abcde|fgh|ij")
check("wrap: its own lines", lines("a\nb\n", 9), "a|b|")
check("wrap: just fits", lines("one two", 7), "one two")
check("wrap: nothing", lines("", 9), "")

local typing = board.box()
typing:insert("Hello wrld")
for _ = 1, 3 do typing:key("left") end
typing:insert("o")
check("box: typing in the middle", typing:text(), "Hello world")
typing:key("end"); typing:key("cut word")
check("box: a word less", typing:text(), "Hello ")
typing:insert("caf\195\169\r\nnext\27")
check("box: a paste, without what isn't text", typing:text(), "Hello caf\195\169\nnext")
typing:key("home"); typing:key("word right"); typing:key("delete")
check("box: by words", typing:text(), "Hellocaf\195\169\nnext")
typing:key("end"); typing:key("cut line")
check("box: empty", typing:empty(), true)
typing:join("Said."); typing:join("And more.")
check("box: what's said goes after what's there", typing:text(), "Said. And more.")
check("box: other keys aren't for it", typing:key("page up"), false)

-- As in a text field: select, replace, undo.
do
  local field = board.box()
  field:insert("The quick fox")
  field:put(6, "word")
  check("field: two clicks select a word", field:selected(), "quick")
  field:put(4, "word")
  check("field: also on its first letter", field:selected(), "quick")
  field:insert("slow")
  check("field: what you type takes its place", field:text() .. field.at, "The slow fox8")
  field:key("undo")
  check("field: undo", field:text(), "The quick fox")
  field:key("undo"); field:key("redo"); field:key("redo")
  check("field: redo", field:text(), "The slow fox")
  field:key("end")
  for letter in ("es."):gmatch(".") do field:insert(letter) end
  check("field: letters", field:text(), "The slow foxes.")
  field:key("undo")
  check("field: typed one after the other, they go together", field:text(), "The slow fox")
  field:put(0, "all")
  check("field: three clicks select it all", field:selected(), "The slow fox")
  field:key("left")
  check("field: an arrow goes to its start", field.at .. tostring(field:selection()), "0nil")
  field:key("word right", true); field:key("right", true)
  check("field: Shift selects", field:selected(), "The ")
  field:key("backspace")
  check("field: and backspace takes it out", field:text(), "slow fox")
  field:put(2); field:put(6, "extend")
  check("field: so does a drag", field:selected(), "ow f")
  field:put(3)
  check("field: a click ends it", field:selected(), nil)
  field:set("one two three four")
  local rows = board.wrap(field.chars, 9) -- one two|three|four
  field:put(5); field:key("down", false, rows)
  check("field: down, to the same place in the next line", field.at, 13)
  field:key("up", false, rows)
  check("field: up", field.at, 5)
  field:key("up", false, rows)
  check("field: up from the first line, to its start", field.at, 0)
  field:put(10); field:key("end", false, rows)
  check("field: the end of this line, not of it all", field.at, 13)
  field:key("cut line", false, rows)
  check("field: back to its start", field:text(), "one two  four")
  field:set("one two three four")
  local laid = { x = 3, y = 40, first = 1, lines = rows, chars = field.chars }
  check("field: where a click is", board.place(laid, 5, 40) .. " " .. board.place(laid, 3, 41) .. " " .. board.place(laid, 60, 42) .. " " .. board.place(laid, 1, 99), "2 8 18 14")
end
check("base64", bar.base64("a") .. bar.base64("ab") .. bar.base64("Hello, w\195\182rld"), "YQ==YWI=SGVsbG8sIHfDtnJsZA==")

local talked = { "The first part of a reply, which goes on for a bit longer than a line.", "The second one.", "Want me to go on?" }
local function on_board(cols, rows, more)
  local st = { name = "docs site", colors = board.colors(), box = board.box(), pos = 2, count = 3, sections = talked, prompt = "Go on", said = {} }
  for k, v in pairs(more or {}) do st[k] = v end
  return board.lay(cols, rows, st)
end
local function plain(b) return (table.concat(b.lines, "\n"):gsub("\27%[[%d;]*%a", ""):gsub("\27%]8;;[^\27]*\27\\", "")) end
local function where(b, id) for _, spot in ipairs(b.spots) do if spot.id == id then return spot end end end
local full = on_board(53, 44)
check("board: fits a phone, not a strip", tostring(board.fits(53, 44)) .. tostring(board.fits(184, 3)), "truefalse")
for _, piece in ipairs({ "docs site", "Go on", "The second one.", "Want me", "Play", "Talk", "Auto", "Type a message", "2/3" }) do has("board: has " .. piece, plain(full), piece) end
for _, id in ipairs({ "panes", "prev", "play", "next", "talk", "auto", "box" }) do
  local spot = where(full, id)
  check("board: " .. id .. " can be tapped", spot ~= nil and board.hit(full.spots, spot.x, spot.y).id, id)
end
check("board: a tap on a paragraph is for that one", board.hit(full.spots, 10, where(full, "go").y).to, 1)
check("board: nothing to send yet", where(full, "post"), nil)
local answer = board.box(); answer:insert("Yes, please")
check("board: now there is", where(on_board(53, 44, { box = answer }), "post") ~= nil, true)
check("board: no cursor when that isn't where you type", on_board(53, 44, { box = answer }).cursor, nil)
check("board: the cursor is after it", table.concat(on_board(53, 44, { box = answer, focus = true }).cursor, " "), "15 43")
do
  local b = on_board(53, 44, { box = answer, focus = true })
  check("board: and a click there finds it", board.place(b.box, 15, 43) .. " " .. board.place(b.box, 4, 43), "11 0")
  answer:put(1, "word")
  has("board: what's selected can be seen", table.concat(on_board(53, 44, { box = answer, focus = true }).lines, "\n"), "Yes,\27[49m")
  answer:put(99)
  local older = on_board(53, 44, { turn = { id = "1", earlier = true, later = true }, top = 1 })
  has("board: there's an earlier one", plain(older), "Earlier")
  check("board: to tap", where(older, "earlier") ~= nil, true)
  check("board: and a later one", where(on_board(53, 44, { turn = { id = "1", earlier = true, later = true } }), "later") ~= nil, true)
  lacks("board: only when there is", plain(full), "Earlier")
  has("board: no agents at all", plain(on_board(53, 44, { sections = false, empty = "Start an agent" })), "Start an agent")
end
do -- a phone has a text field of its own
  local b = on_board(53, 44, { compose = true })
  check("board: on a phone a button for that, and no box", tostring(where(b, "write") ~= nil) .. tostring(where(b, "box") ~= nil), "truefalse")
  check("board: the box is there once something is in it", where(on_board(53, 44, { compose = true, box = answer }), "box") ~= nil, true)
  local sending = on_board(53, 44, { compose = true, composing = true, box = answer })
  check("board: but not while that's being sent", tostring((where(sending, "box"))) .. tostring((where(sending, "post"))) .. #sending.lines, "nilnil44")
end
has("board: what you sent, and that it's at work", plain(on_board(53, 44, { said = { { text = "Do it", after = 3 } }, doing = { state = "working" } })), "Working")
has("board: what it asks", plain(on_board(53, 44, { asks = "Allow it?" })), "Allow it?")
local held = on_board(53, 44, { talk = { busy = true, state = "listening", seconds = 5, meter = "0123", text = "and the words" }, box = answer })
has("board, talking: what was typed and what's said", plain(held), "Yes, please and the words")
check("board, talking: cancel, keep, send", tostring(where(held, "cancel") and where(held, "keep") and where(held, "send") and not where(held, "play")), "true")
has("board: a link to the window", table.concat(on_board(53, 44, { url = "http://localhost:1/" }).lines), "\27]8;;http://localhost:1/")
for _, size in ipairs({ { 53, 50 }, { 53, 24 }, { 40, 14 }, { 34, 12 }, { 184, 24 } }) do
  local b = on_board(size[1], size[2], { box = answer })
  local low, wide = 0, 0
  for _, spot in ipairs(b.spots) do low, wide = math.max(low, spot.y + spot.h - 1), math.max(wide, spot.x + spot.w - 1) end
  check("board: all of it fits in " .. size[1] .. " by " .. size[2], low <= size[2] and wide <= size[1] and #b.lines == size[2] and b.view >= 1, true)
end
local tall = {}
for i = 1, 40 do tall[i] = "Paragraph " .. i .. "." end
has("board: what's read is in view", plain(on_board(53, 24, { sections = tall, pos = 30, count = 40 })), "Paragraph 30.")
has("board: scrolled by hand", plain(on_board(53, 24, { sections = tall, pos = 30, count = 40, top = 1 })), "Paragraph 1.")
do
  local asked = plain(on_board(53, 24, { prompt = string.rep("a long question ", 40) }))
  check("board: a long question is cut to two lines", select(2, asked:gsub("question", "")) <= 8 and asked:find("\226\128\166", 1, true) ~= nil, true)

  -- Its colors are numbers in the terminal's palette, so each device has them in its own theme.
  local everything = table.concat(on_board(53, 44, { playing = true, auto = true, box = answer, elsewhere = true, pressed = "play" }).lines)
  lacks("colors: none that are the same in every theme", everything, "48;2;")
  lacks("colors: nor for the text", everything, "38;2;")
  check("colors: its blue is the theme's", board.colors(night).blue, "\27[38;5;4m")
  check("colors: or another that can be seen", board.colors({ at = { blue = 12, red = 1, yellow = 3 } }).blue, "\27[38;5;12m")
  check("colors: without the extended palette, other grays when it's light", board.colors(false, true).box ~= board.colors(false, false).box, true)

  -- The list of agents to switch to.
  local choices = { at = 2, { id = "a", title = "api", detail = "needs you", subtitle = "Allow npm run migrate?" }, { id = "b", title = "docs site", subtitle = "Both pages are done." },
    { id = "c", title = "parser", detail = "working", subtitle = string.rep("It goes on and on. ", 10) } }
  local listed = on_board(53, 44, { agents = choices })
  for _, piece in ipairs({ "Agents", "api", "needs you", "Allow npm run migrate?", "docs site", "parser", "working", "Type a message" }) do has("agents: has " .. piece, plain(listed), piece) end
  lacks("agents: in place of the conversation", plain(listed), "The second one.")
  local function at_row(b, text) local n = 0; for line in (plain(b) .. "\n"):gmatch("(.-)\n") do n = n + 1; if line:find(text, 1, true) then return n end end end
  check("agents: a tap on one is for that one", board.hit(listed.spots, 9, at_row(listed, "parser")).to, 3)
  check("agents: also on the line under its name", board.hit(listed.spots, 30, at_row(listed, "Both pages")).to, 2)
  check("agents: the name closes it", board.hit(listed.spots, 3, 1).id, "panes")
  check("agents: no cursor meanwhile", listed.cursor, nil)
  local crowd = { at = 30 }
  for k = 1, 30 do crowd[k] = { id = k, title = "agent " .. k .. "!", subtitle = "Done." } end
  has("agents: with many, the marked one is in view", plain(on_board(53, 24, { agents = crowd })), "agent 30!")

  -- A question of its own.
  local card = { text = "Keep the keyboard closed in this pane?", yes = "Keep it closed", no = "No" }
  local asking = on_board(53, 44, { card = card })
  for _, piece in ipairs({ "Keep the keyboard closed", "Keep it closed", "No", "The second one." }) do has("card: has " .. piece, plain(asking), piece) end
  for _, id in ipairs({ "card_yes", "card_no", "play" }) do
    local spot = where(asking, id)
    check("card: a tap on " .. id, spot and board.hit(asking.spots, spot.x, spot.y).id, id)
  end
  check("card: not while you talk", where(on_board(53, 44, { card = card, talk = { busy = true, state = "listening" } }), "card_yes"), nil)
  check("card: it fits a small pane", #on_board(34, 12, { card = card }).lines, 12)
end

-- the same, drawn ---------------------------------------------------------------------

local face = require("face")
do
  local size = { w = 53 * 23, h = 44 * 46 }
  local function scene(more)
    local st = { name = "docs site", box = board.box(), pos = 2, count = 3, sections = talked, prompt = "Go  on\n", said = {}, light = true }
    for k, v in pairs(more or {}) do st[k] = v end
    return face.scene(53, 44, size, st)
  end
  local function kinds(sc)
    local out = {}
    for i, it in ipairs(sc.items) do out[i] = it.kind .. (it.to and ":" .. it.to or "") end
    return table.concat(out, " ")
  end
  check("drawn: only with cells of a known size", tostring(face.fits(53, 44, size)) .. tostring(face.fits(53, 44, { w = 0, h = 0 })), "truefalse")
  check("drawn: what you asked, and the reply", kinds(scene()), "you say:1 say:2 say:3")
  check("drawn: without line breaks in it", scene().items[1].text, "Go on")
  check("drawn: replies before and after", kinds(scene({ turn = { earlier = true, later = true } })), "pill:earlier you say:1 say:2 say:3 pill:later")
  check("drawn: what you sent, where you sent it", kinds(scene({ said = { { text = "Do it", after = 2 } }, doing = { state = "working" } })), "you say:1 say:2 you say:3 working")
  check("drawn: what it asks", kinds(scene({ asks = "Allow it?" })), "you say:1 say:2 say:3 asks")
  has("drawn: no agents at all", scene({ sections = false, prompt = "", empty = "Start an agent" }).items[1].text, "Start an agent")
  check("drawn: the agents", kinds(scene({ agents = { at = 2, { title = "a", subtitle = "" }, { title = "b" } } })), "agent:1 agent:2")
  check("drawn: a long question is cut", #scene({ prompt = string.rep("a long question ", 60) }).items[1].text <= 403, true)
  local words = board.box(); words:insert("hello there")
  check("drawn: the box is there on a computer", tostring(scene().field) .. tostring(scene({ compose = true }).field), "truefalse")
  check("drawn: and on a phone once it has something in it", tostring(scene({ compose = true, box = words }).field), "true")
  check("drawn: but not while that's being sent", tostring(scene({ compose = true, composing = true, box = words }).field), "false")
  check("drawn: a small pane has small type", face.scene(34, 12, { w = 34 * 8, h = 12 * 16 }, { box = words, colors = {} }).unit < 0.7, true)
  local field = { x = 100, y = 460, lh = 40, first = 1, lines = { { from = 1, to = 3, x = { 0, 20, 40, 60 } }, { from = 5, to = 6, x = { 0, 20, 40 } } } }
  local sc = { cw = 10, ch = 20 }
  check("drawn: a click finds its character", table.concat({ face.place(field, sc, 11, 24), face.place(field, sc, 14, 24), face.place(field, sc, 40, 24),
    face.place(field, sc, 1, 26), face.place(field, sc, 13, 99) }, " "), "0 2 3 4 5")

  check("icons: the same place twice is the same one", #face.ICONS > 40 and face.ICONS[1], "")
  check("icons: to pick from", kinds(scene({ picking = { id = "block:x", name = "hako" } })), "note icons")
  check("icons: with the box and the buttons out of the way", scene({ picking = { id = "block:x", name = "hako" } }).agents, true)
  do
    local real, dir = util.state_dir, os.tmpname()
    os.remove(dir)
    util.mkdir(dir)
    util.state_dir = function() return dir end
    check("icons: none by itself", util.icons()("b1", "api"), nil)
    util.setup_icons({ api = "server.rack" })
    check("icons: from setup, by name", util.icons()("b1", "api"), "server.rack")
    util.set_icon("b1", "api", "\240\159\166\138")
    check("icons: a chosen one comes first", util.icons()("b1", "api"), "\240\159\166\138")
    check("icons: under another name", util.icons()("b1", "api, again"), "\240\159\166\138")
    check("icons: in another pane", util.icons()("b2", "api"), "\240\159\166\138")
    util.set_icon("b1", "api", "")
    check("icons: back to the letter", util.icons()("b1", "api"), nil)
    util.setup_icons(nil)
    check("icons: setup{} without them", util.icons()("b9", "docs"), nil)
    util.state_dir = real
    rex.exec({ "rm", "-r", dir })
  end

  -- paint.js itself, as the pane has it.
  if util.mac then
    local dir = os.tmpname()
    os.remove(dir)
    util.mkdir(dir)
    util.write(dir .. "/99999-1.png", "left by one that was cut short")
    local function files()
      local n = 0
      for _ in rex.exec({ "ls", dir }).stdout:gmatch("[^\n]+") do n = n + 1 end
      return n
    end
    local answers = {}
    local ahead, may = {}, true
    local after, timers, now = rex.after, {}, 0 -- they don't run while a script waits, so here it's done by hand
    rex.after = function(seconds, f) timers[#timers + 1] = { at = now + seconds, f = f } end
    local painter = face.new(dir, function(r) answers[#answers + 1] = r end, function(out) ahead[#ahead + 1] = out end, function() return may end)
    local function draw(sc)
      local n = #answers
      painter.show(sc)
      for _ = 1, 200 do
        if #answers > n or painter.dead then break end
        painter.wait(0.05)
      end
      return answers[#answers] or { out = "", spots = {} }
    end
    local function ids(r)
      local out = {}
      for _, x in ipairs(r.spots) do out[x.id] = x end
      return out
    end
    local first = draw(scene())
    local tapped = ids(first)
    check("painter: three pictures, or more for a long one", select(2, first.out:gsub("a=t,", "")) >= 3, true)
    has("painter: it begins with an empty screen", first.out, "a=d,d=A")
    check("painter: everything can be tapped", tostring(tapped.panes and tapped.auto and tapped.prev and tapped.play and tapped.next and tapped.talk and tapped.box and tapped.go) ~= "nil", true)
    check("painter: nothing to send yet", tapped.post, nil)
    local inside = true
    for _, x in ipairs(first.spots) do inside = inside and x.x >= 1 and x.y >= 1 and x.x + x.w <= 54 and x.y + x.h <= 45 end
    check("painter: within the pane", inside, true)
    local typing = scene({ box = words, focus = true })
    typing.keep = 8e6 -- as for a phone
    typing = draw(typing)
    check("painter: only the bottom is drawn again for what's typed", tostring(typing.out:find("p=1,") or typing.out:find("p=1000,")), "nil")
    check("painter: what was drawn before isn't drawn again", select(2, draw(scene()).out:gsub("a=t,", "")), 0)
    local function resized(rows, more)
      local sc = scene(more)
      sc.rows, sc.keep = rows, 8e6
      return draw(sc).out
    end
    check("painter: nor in another size, as with a keyboard over it", select(2, resized(27):gsub("a=t,", "")) + select(2, resized(44):gsub("a=t,", "")), 0)
    has("painter: they only move", resized(27), "a=d,d=a,")
    draw(scene())
    painter.again()
    has("painter: nor when they have to be put in place again", resized(44), "a=p,")
    resized(44, { pos = 3 })
    check("painter: one that isn't in view is kept for a phone", select(2, resized(44):gsub("a=t,", "")), 0)
    local gone = draw(scene({ pos = 1 })).out
    has("painter: on the computer itself it isn't", gone, "a=d,d=I,")
    painter.forget()
    has("painter: when the terminal has none any more, all of them", draw(scene()).out, "a=d,d=A")
    check("painter: now there's something to send", ids(typing).post ~= nil, true)
    check("painter: it says where each character is", typing.field and #typing.field.lines[1].x, 12)
    check("painter: on a phone, a button for its text field", ids(draw(scene({ compose = true, touch = true }))).write ~= nil, true)
    check("painter: talking", tostring(ids(draw(scene({ talk = { busy = true, state = "listening", seconds = 3, meter = "0369", text = "hi" } }))).send ~= nil), "true")
    check("painter: the agents", (ids(draw(scene({ agents = { { title = "\240\159\166\138 fox", detail = "new" } } }))).pick or {}).to, 1)
    local grid = draw(scene({ picking = { id = "block:x", name = "hako" } }))
    local cells = 0
    for _, x in ipairs(grid.spots) do cells = cells + (x.id == "mark" and 1 or 0) end
    check("painter: a picture to tap for each icon in view", cells > 20 and cells <= #face.ICONS, true)
    check("painter: what another one left is gone", util.exists(dir .. "/99999-1.png"), false)

    -- What's likely to be wanted next, while there's nothing else to do.
    local function calm(seconds)
      for _ = 1, seconds * 20 do
        painter.wait(0.05)
        now = now + 0.05
        local all = timers
        timers = {}
        for _, t in ipairs(all) do
          if t.at <= now then t.f() else timers[#timers + 1] = t end
        end
      end
    end
    local function far(more)
      local sc = scene(more)
      sc.keep = 16e6
      return sc
    end
    local agents = { { title = "one" }, { title = "two", detail = "new" } }
    painter.pace = 1e9
    draw(scene({ pos = 2 }))
    painter.soon(function() return { far({ agents = agents }), far({ picking = { id = "block:x", name = "one" } }) } end)
    draw(far())
    calm(1.5)
    check("ahead: a device far away has them already", #ahead > 4 and select(2, table.concat(ahead):gsub("a=p,", "")), 0)
    check("ahead: so a tap on the list sends nothing", select(2, draw(far({ agents = agents })).out:gsub("a=t,", "")), 0)
    check("ahead: nor one on an icon", select(2, draw(far({ picking = { id = "block:x", name = "one" } })).out:gsub("a=t,", "")), 0)
    ahead, may = {}, false
    painter.soon(function() return { scene({ agents = { { title = "three" } } }) } end)
    draw(scene({ pos = 2 }))
    calm(1)
    local had = files()
    draw(scene({ agents = { { title = "three" } } }))
    check("ahead: with no device for them they're only drawn", tostring(#ahead) .. " " .. files() - had, "0 0")
    painter.forget()
    check("ahead: a terminal that has none of them gets them as they were drawn", select(2, draw(scene({ agents = { { title = "three" } } })).out:gsub("a=t,", "")) > 2 and files() - had, 0)
    painter.soon(function()
      local broken = scene()
      broken.items = 5
      return { broken }
    end)
    draw(scene({ pos = 3 }))
    calm(0.5)
    check("ahead: a guess that can't be drawn does no harm", tostring(painter.dead) .. select(2, draw(scene()).out:gsub("a=p,", "")), "nil" .. select(2, first.out:gsub("a=p,", "")))
    check("painter: no trouble", painter.dead, nil)
    painter.stop()
    rex.after = after
    for _ = 1, 40 do
      if files() == 0 then break end
      rex.exec({ "sleep", "0.05" })
    end
    check("painter: it takes its files with it", files(), 0)
    rex.exec({ "rm", "-r", dir })
  end
end

-- talk: the mic -----------------------------------------------------------------

local listen = require("rex-voice.listen")
local util = require("rex-voice.util")
local indicator = require("rex-voice.indicator")

check("audio ctx short reply", listen.audio_ctx(1.77), 192)
check("audio ctx sentence", listen.audio_ctx(8.47), 512)
check("audio ctx floor", listen.audio_ctx(0), 128)
check("audio ctx near full", listen.audio_ctx(27.9), 1472)
check("audio ctx long recording", listen.audio_ctx(28), nil)
check("audio ctx unknown length", listen.audio_ctx(nil), nil)

local wtext = listen.engines.whisper.text
check("whisper text joins lines", wtext(" Hello there.\n How are you?\n"), "Hello there. How are you?")
check("whisper text blank audio", wtext(" [BLANK_AUDIO]\n"), "")
check("whisper text noise only", wtext(" (keyboard clicking)\n"), "")
check("whisper text drops tags", wtext(" Run it [Music] now.\n"), "Run it now.")
check("whisper text stars", wtext(" *sigh*\n"), "")
check("whisper text empty", wtext(nil), "")

check("best model", listen.best_model({ "ggml-base.en.bin", "ggml-small.en-q5_1.bin", "notes.txt" }),
  "ggml-small.en-q5_1.bin")
check("best model turbo", listen.best_model({ "ggml-small.en.bin", "ggml-large-v3-turbo-q5_0.bin" }),
  "ggml-large-v3-turbo-q5_0.bin")
check("best model none", listen.best_model({}), nil)
check("best model unknown", listen.best_model({ "ggml-mystery.bin" }), nil)

local ws = { whisper_bin = "/w/whisper-cli", whisper_model = "/m/ggml-small.en.bin", language = "en" }
local real_arch = listen.arch
listen.arch = function() return "x86_64" end
local wa = table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|")
has("whisper argv model", wa, "/w/whisper-cli|-m|/m/ggml-small.en.bin|-f|t.wav|-l|en|-nt|-np|-bs|1")
has("whisper argv short window", wa, "-ac|384")
has("whisper argv prompt", wa, "--prompt|" .. listen.PROMPT)
check("whisper argv cpu on intel mac", wa:find("|-ng", 1, true) ~= nil, util.mac)

-- The names it's told, from the reply you answer.
local function names(text, before, after) return table.concat(listen.names(text, before, after), ", ") end
check("names: code, and words with something odd inside",
  names("The `sort_panes` part of agents.lua is done, and WebKit is fine with it since v0.1.12."), "sort_panes, agents.lua, WebKit, v0.1.12")
check("names: a capital in the middle of a sentence", names("Then I asked Qwen about it. The answer was no."), "Qwen")
check("names: not at the start of one", names("Done. Next is the push.\n\n- First the tests: All of them."), "")
check("names: the end of the text first", names("The Docker part is done.\n\nWant me to ask Zoe?"), "Zoe, Docker")
check("names: a path's last part, and no address", names("See `lua/rex-voice/page.lua` and https://example.com/Some/Page.html"), "page.lua")
check("names: no commands, code blocks or hashes", names("Run `rm -rf build && make all` first.\n```\nlocal FooBar = 1\n```\nThat was 4f2a9c1e7b3d."), "")
check("names: short commands are fine", names("Then run `rex config reload`."), "rex config reload")
check("names: each one once, yours around them", names("Ask hum, or Hum's `hum` file. It has the README.", { "hum" }, { "spel", "README" }), "hum, README, spel")
check("names: not too many", #names(string.rep("the FooBar1 and ", 1) .. (string.rep("x", 200)):gsub("x", function() return " aB" .. tostring({}):sub(-6) end)) <= listen.NAMES, true)
local told = table.concat(listen.engines.whisper.argv("x.wav", { names = "hako, spel", whisper_bin = "w", whisper_model = "m" }, 5), " ")
has("whisper is told them", told, "--prompt This is about hako, spel. Rex, rex do")
lacks("not with prompts turned off", table.concat(listen.engines.whisper.argv("x.wav", { names = "hako", listen_prompt = false, whisper_bin = "w", whisper_model = "m" }, 5), " "), "hako")
lacks("whisper argv long recording", table.concat(listen.engines.whisper.argv("t.wav", ws, 40), "|"), "-ac")
ws.listen_prompt = false
lacks("whisper argv no prompt", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"), "--prompt")
ws.listen_prompt, ws.language = "Hermes, numogram", "auto"
has("whisper argv own prompt", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"), "--prompt|Hermes, numogram")
has("whisper argv any language", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"), "-l|auto")
has("whisper argv words before", table.concat(listen.engines.whisper.argv("t.wav", ws, 5, "We fixed the parser."), "|"),
  "--prompt|Hermes, numogram We fixed the parser.")
local before = table.concat(listen.engines.whisper.argv("t.wav", ws, 5, string.rep("lengthy ", 90) .. "end."), "|")
has("whisper argv words before, from a whole word", before, "numogram lengthy lengthy")
check("whisper argv words before, not too many", #before < 400, true)
listen.arch = function() return "arm64" end
lacks("whisper argv gpu on apple silicon", table.concat(listen.engines.whisper.argv("t.wav", ws, 5), "|"), "-ng")
listen.arch = real_arch
check("engine keyboard", listen.engine({ listener = "keyboard" }), nil)

local function rec(name, mic)
  local argv = listen.recorders[name].argv("t.wav", mic, 60)
  return table.concat(argv, "|", 2)
end
check("native mic", rec("native", "LEVN"), "t.wav|60|LEVN")
check("native system input", rec("native"), "t.wav|60")
check("native comes first", listen.recorder_order[1], "native")
if util.mac then
  has("ffmpeg mic", rec("ffmpeg", "Soundflower (2ch)"), "-f|avfoundation|-i|:Soundflower (2ch)")
  has("ffmpeg system input", rec("ffmpeg"), "-i|:default")
  has("sox mic", rec("sox", "LEVN"), "-t|coreaudio|LEVN")
end
has("ffmpeg format", rec("ffmpeg"), "-ac|1|-ar|16000|-c:a|pcm_s16le|-flush_packets|1|-t|60|-y|t.wav")
has("sox system input", rec("sox"), "-q|-d|-c|1|-r|16000|-b|16|t.wav|trim|0|60")
has("arecord device", rec("arecord", "hw:1"), "-d|60|-D|hw:1|t.wav")

local devices = listen.parse_inputs(table.concat({
  "2026-12-21 ffmpeg[1:2] WARNING: Add NSCameraUseContinuityCameraDeviceType to your Info.plist",
  "[AVFoundation indev @ 0x7fa] AVFoundation video devices:",
  "[AVFoundation indev @ 0x7fa] [0] FaceTime HD Camera",
  "[AVFoundation indev @ 0x7fa] [1] Capture screen 0",
  "[AVFoundation indev @ 0x7fa] AVFoundation audio devices:",
  "[AVFoundation indev @ 0x7fa] [0] LEVN LE-HS016 Superior",
  "[AVFoundation indev @ 0x7fa] [1] Built-in Microphone",
  "[in#0 @ 0x7fa] Error opening input: Input/output error",
}, "\n"))
check("inputs parsed", #devices, 2)
check("inputs name", devices[2].title, "Built-in Microphone")

check("recorder reason", listen.reason("2026 ffmpeg[1] WARNING: Add NSCamera\n"
  .. "[AVFoundation indev @ 0x7ff6] Audio device not found\n"
  .. "[in#0 @ 0x7ff6] Error opening input: Input/output error\n"
  .. "Error opening input files: Input/output error\n"), "Audio device not found")
check("recorder reason generic", listen.reason("Error opening input files: Input/output error\n"),
  "Error opening input files: Input/output error")
check("recorder reason none", listen.reason(""), nil)

local function le16(n)
  if n < 0 then n = n + 65536 end
  return string.char(n % 256, math.floor(n / 256) % 256)
end
local function le32(n)
  return string.char(n % 256, math.floor(n / 256) % 256, math.floor(n / 65536) % 256,
    math.floor(n / 16777216) % 256)
end
local function header(opts)
  local fmt = "fmt " .. le32(16) .. le16(1) .. le16(opts.channels or 1) .. le32(opts.rate or 16000)
    .. le32(32000) .. le16(2) .. le16(16)
  return "RIFF" .. le32(0) .. "WAVE" .. fmt .. (opts.list and ("LIST" .. le32(5) .. "INFO5\0") or "") .. "data" .. le32(0)
end
check("wav: where the samples start", listen.wav_start(header({}) .. "xx"), 44)
check("wav: after a LIST chunk", listen.wav_start(header({ list = true }) .. "xx"), 58)
check("wav: not all there yet", listen.wav_start(header({}):sub(1, 40)), nil)
check("wav: another rate", listen.wav_start(header({ rate = 44100 })), false)
check("wav: stereo", listen.wav_start(header({ channels = 2 })), false)
check("wav: something else", listen.wav_start(string.rep("hello", 20)), false)
check("wav: one of ours", listen.wav("abcd"), "RIFF" .. le32(40) .. "WAVEfmt " .. le32(16) .. le16(1) .. le16(1)
  .. le32(16000) .. le32(32000) .. le16(2) .. le16(16) .. "data" .. le32(4) .. "abcd")

local whisper = listen.engines.whisper
check("result: the words", listen.result(whisper, { ok = true, stdout = " Hi there.\n" }), "Hi there.")
check("result: what went wrong", select(2, listen.result(whisper, { ok = false, code = 3, stderr = "x\nno model\n" })),
  "whisper: no model")

-- finding the pauses ----------------------------------------------------------------

local phrases = require("rex-voice.phrases")

-- Samples from { seconds, how loud } parts: a buzz, on top of a quiet one.
local function sound(parts)
  local out = {}
  for _, part in ipairs(parts) do
    local v = math.max(part[2], 8)
    out[#out + 1] = string.rep(le16(v) .. le16(-v) .. le16(-v) .. le16(v), math.floor(part[1] * 4000))
  end
  return table.concat(out)
end
-- Its phrases in seconds, fed `step` bytes at a time.
local function cuts(parts, step)
  local p, data, got = phrases.new(16000), sound(parts), {}
  local function take(ended)
    local a, b = p:next(ended)
    while a do
      got[#got + 1] = { a / 16000, b / 16000 }
      a, b = p:next(ended)
    end
  end
  for i = 1, #data, step or 3200 do p:feed(data:sub(i, i + (step or 3200) - 1)); take(false) end
  take(true)
  return got, p
end
local function spell(got)
  local t = {}
  for i, c in ipairs(got) do t[i] = string.format("%.1f-%.1f", c[1], c[2]) end
  return table.concat(t, " ")
end
local LOUD = 3000
check("pauses: two phrases", spell(cuts({ { 1, 0 }, { 3, LOUD }, { 1, 0 }, { 2, LOUD }, { 1, 0 } })), "0.8-4.2 4.8-7.2")
check("pauses: fed in odd pieces", spell(cuts({ { 1, 0 }, { 3, LOUD }, { 1, 0 }, { 2, LOUD }, { 1, 0 } }, 777)), "0.8-4.2 4.8-7.2")
check("pauses: silence is nothing", spell(cuts({ { 9, 0 } })), "")
check("pauses: a noisy room is nothing", spell(cuts({ { 9, 300 } })), "")
check("pauses: a key click is nothing", spell(cuts({ { 3, 0 }, { 0.08, LOUD }, { 3, 0 } })), "")
check("pauses: between words isn't one", spell(cuts({ { 1, LOUD }, { 0.16, 0 }, { 1, LOUD }, { 0.16, 0 }, { 1, LOUD } })), "0.0-3.3")
check("pauses: over a fan", spell(cuts({ { 1, 300 }, { 3, LOUD }, { 1, 300 }, { 2, LOUD }, { 1, 300 } })), "0.8-4.2 4.8-7.2")
check("pauses: a quiet voice", spell(cuts({ { 1, 0 }, { 3, 150 }, { 1, 0 }, { 2, 150 } })), "0.8-4.2 4.8-7.0")
check("pauses: long thinking is left out", spell(cuts({ { 3, LOUD }, { 20, 0 }, { 2, LOUD } })), "0.0-3.2 22.8-25.0")
local nonstop = cuts({ { 15, LOUD }, { 0.2, LOUD / 3 }, { 25, LOUD }, { 1, 0 } })
check("pauses: without any, it's cut at the quietest spot", nonstop[1][2] > 15 and nonstop[1][2] < 15.2, true)
check("pauses: and never gets too long", (function()
  local at = 0
  for _, c in ipairs(nonstop) do
    if c[2] - c[1] > 25 or c[1] > at + 0.01 then return spell(nonstop) end
    at = c[2]
  end
  return at >= 40.2
end)(), true)
local _, meter = cuts({ { 1, 0 }, { 1, LOUD } })
check("meter: quiet, then loud", table.concat(meter:meter(10)):find("^00000[5-7][5-7][5-7][5-7][5-7]$") ~= nil, true)
check("meter: how long", meter:seconds(), 2)
check("meter: not quiet now", meter:quiet(), 0)

-- putting it into words --------------------------------------------------------------

local scribe = require("rex-voice.scribe")

check("join: a sentence that goes on", scribe.join("Check the config file.", "is being read."), "Check the config file is being read.")
check("join: a new one", scribe.join("It works.", "Now push it."), "It works. Now push it.")
check("join: a question stays one", scribe.join("Does it work?", "because I doubt it."), "Does it work? because I doubt it.")
check("join: the first", scribe.join("", "Now push it."), "Now push it.")
check("stuck: once is enough", scribe.unstick("Do it. And tell me. And tell me. And tell me. And tell me."), "Do it. And tell me.")
check("stuck: three times may be meant", scribe.unstick("No, no, no, stop."), "No, no, no, stop.")
check("stuck: left alone", scribe.unstick("Run the unit tests, then push the branch."), "Run the unit tests, then push the branch.")
local function settled(before, after)
  local done, rest = scribe.settle(before, after)
  return tostring(done) .. "|" .. tostring(rest)
end
check("settle: it ended", settled("It works on my Mac.", "It works on my Mac. But not in Docker."), "It works on my Mac.|But not in Docker.")
check("settle: it goes on", settled("Check the config file.", "Check the config file is being read."), "nil|nil")
check("settle: now it ends", settled("It works on my Mac", "It works on my Mac. But not there."), "It works on my Mac.|But not there.")
check("settle: heard a bit differently", settled("OK so, it works on my Mac.", "Okay, so it works on my Mac. But not there."),
  "Okay, so it works on my Mac.|But not there.")
check("settle: a word more", settled("It works on Mac.", "Well, it works on Mac. But not there."), "Well, it works on Mac.|But not there.")
check("settle: nothing before", settled("", "It works. Yes."), "nil|nil")
check("settle: all changed", settled("One two three.", "Nothing like it. At all."), "nil|nil")

-- Nothing may get lost or come twice, however the pauses fall. Stand-in for
-- whisper: it writes the words of the phrases it hears, starts with a capital
-- and always ends with a full stop, as whisper does.
math.randomseed(7)
local lost
for round = 1, 60 do
  local s, said, spoken, at = scribe.new(), {}, {}, 0
  local function phrase()
    local words = {}
    for _ = 1, math.random(1, 30) do
      said[#said + 1] = "w" .. #said
      words[#words + 1] = said[#said] .. (math.random(5) == 1 and "." or "")
    end
    local a = at + math.random(0, 30000)
    at = a + #words * 6400
    spoken[a] = words
    s:phrase(a, at)
  end
  local jobs, more = 0, math.random(1, 25)
  while more > 0 or not s:done() do
    for _ = 1, math.random(0, 3) do if more > 0 then phrase(); more = more - 1 end end
    local job = s:job(more == 0)
    if job then
      local text = {}
      for _, r in ipairs(job.ranges) do for _, w in ipairs(spoken[r[1]]) do text[#text + 1] = w end end
      text = table.concat(text, " "):gsub("%.? *$", ".")
      -- a capital at the start and after each full stop
      text = ("." .. " " .. text):gsub("(%. )(%l)", function(p, c) return p .. c:upper() end):sub(3)
      if job.samples > scribe.MOST and #job.ranges > 1 then lost = "a job too long" end
      s:heard(job, text)
    end
    jobs = jobs + 1
    if jobs > 500 then lost = "it never ends"; break end
  end
  if s:text():lower():gsub("%.", "") ~= table.concat(said, " ") then
    lost = lost or ("round " .. round .. ": " .. s:text() .. "\n    said: " .. table.concat(said, " "))
  end
  if lost then break end
end
check("words: none lost, none twice", lost, nil)

local mic_ready = { ready = true, source = { client_id = "client:phone", streaming = false } }
local mic_broken = { ready = false, problems = { { code = "driver_not_installed", message = "Install the driver." } } }
check("talk no client records here", voice.decide_mic(nil, nil, nil), "here")
check("talk rex do records here", voice.decide_mic("client:cli", cli, mic_ready), "here")
check("talk mac app records here", voice.decide_mic("client:mac", mac, mic_ready), "here")
local tw, td = voice.decide_mic("client:phone", remote, mic_ready)
check("talk phone through rex", tw, "rex")
check("talk phone device", td, "Rex Microphone")
check("talk phone named device", select(2, voice.decide_mic("client:phone", remote,
  { ready = true, device = "Rex Microphone 2" })), "Rex Microphone 2")
local tb, tbw = voice.decide_mic("client:phone", remote, mic_broken)
check("talk phone mic broken", tb, nil)
check("talk phone mic broken says why", tbw, "Install the driver.")
local tn, tnw = voice.decide_mic("client:phone", remote, nil)
check("talk phone no mic", tn, nil)
check("talk phone says why", tnw, audio.NOT_TALKING)

local rows = voice.pane_items({
  { block = "1", session = "a", place = "work", title = "api", status = "idle", new = true, text = "Fixed." },
  { block = "2", session = "b", place = "home", title = "site", status = "busy", new = true, text = "Building." },
  { block = "3", session = "b", place = "home", title = "notes", status = "idle" } }, "3")
check("panes to pick: their state", table.concat({ rows[1].detail, rows[2].detail, rows[3].detail }, ", "), "new, working, this pane")
check("panes to pick: one that waits for you", voice.pane_items({ { block = "1", session = "a", title = "api", status = "blocked" } })[1].detail, "needs you")
check("panes to pick: with the session, as there are two", rows[1].subtitle, "work \194\183 Fixed.")
check("panes to pick: without, when there's one", voice.pane_items({ { block = "1", session = "a", place = "work", title = "api",
  status = "idle", text = "Fixed." } })[1].subtitle, "Fixed.")

-- What a phone is told: rows, since it doesn't show a prompt's title, and
-- short enough to fit one line on it.
check("connected", audio.streaming(listening), true)
check("offered, not connected", audio.streaming(idle), false)
check("no owner", audio.streaming({ ready = true }), false)
check("no block", audio.streaming(nil), false)
local todo = voice.steps({ audio = true, driver = false, offered = false })
check("both sides left", #todo, 2)
has("steps are numbered", todo[2].title, "2. ")
check("an old server can't say what the device has on", #voice.steps({ audio = false, driver = false, offered = false }), 2)
for i, row in ipairs(todo) do
  check("step " .. i .. " fits a phone", #row.title <= 45 and #row.subtitle <= 55, true)
end
todo = voice.steps({ audio = true, driver = true, offered = false })
check("only the phone's switch left", #todo == 1 and todo[1].title, "1. Turn on Microphone and Speaker here")
check("no steps left", #voice.steps({ audio = true, driver = true, offered = true }), 0)

local mics = voice.input_items({ { id = "LEVN X", title = "LEVN X" }, { id = "Rex Microphone", title = "Rex Microphone" } }, "LEVN")
check("mic picker system first", mics[1].id, "system")
check("mic picker marks current", mics[2].detail, "current")
has("mic picker explains Rex Microphone", mics[3].subtitle or "", "phone")
check("mic picker system current", voice.input_items({}, nil)[1].detail, "current")

local D = indicator.DOT
check("label base after listening", indicator.base(indicator.MIC .. " listening " .. D .. " agent"), "agent")
check("label base after writing", indicator.base(indicator.PEN .. " writing " .. D .. " agent"), "agent")
check("label base after both", indicator.base(indicator.MIC .. " listening " .. D .. " "
  .. indicator.PAUSE .. " 1/2 " .. D .. " agent"), "agent")
check("label base of an unnamed pane", indicator.base(indicator.MIC .. " listening"), "")
check("label base of an unnamed pane, reading", indicator.base(indicator.PLAY .. " 3/12 " .. D), "")
check("silence for an output", table.concat(render.engines.macos.hush("Studio Display", 10), "|"),
  "say|-a|Studio Display|[[slnc 10000]]")
-- `say` can't play into Rex Speaker, since macOS plays no system sounds there.
do
  local mac = render.engines.macos
  has("silence for Rex Speaker", table.concat(mac.hush("Rex Speaker", 10), "|"), "play.js|com.superlogical.rex.speaker|-|10")
  check("Rex Speaker plays a file", tostring(mac.by_file("Rex Speaker")) .. tostring(mac.by_file("Studio Display") or false), "truefalse")
  check("so does the system's output", tostring(mac.by_file(nil)) .. tostring(mac.by_file("")), "truetrue")
  has("on the output that's set", table.concat(mac.play("/a b.aiff", nil), "|"), "play.js|default|/a b.aiff")
  has("and on Rex Speaker by its id", table.concat(mac.play("/a b.aiff", "Rex Speaker"), "|"), "play.js|com.superlogical.rex.speaker|/a b.aiff")
  has("Rex Speaker: what plays it", table.concat(mac.play("a.aiff"), "|"), "osascript|-l|JavaScript|")
end
has("data dir", util.data_dir("models"), "rex-voice/models")

-- What takes a while, done by another process.
do
  local later = require("rex-voice.later")
  local work, got = later.new(), {}
  local function note(name) return function(r, err) got[#got + 1] = name .. " " .. (r and "yes" or tostring(err):sub(1, 40)) end end
  work.ask("call", "session.list", {}, note("one"))
  work.ask("call", "no.such.thing", {}, note("two"))
  work.ask("call", "session.list", {})
  work.ask("call", "session.list", {}, note("three"))
  check("later: it doesn't wait", #got .. " " .. work.open(), "0 4")
  for _ = 1, 100 do
    if work.open() == 0 then break end
    work.wait(0.05)
  end
  check("later: the answers, in order", #got .. " " .. tostring(got[1]) .. " " .. tostring(got[3]), "3 one yes three yes")
  has("later: and what went wrong", got[2] or "", "two ")
  work.stop()
  check("later: nothing is left open", work.open(), 0)

  local took
  work.ask("call", "session.list", {}, function(_, _, seconds) took = seconds end)
  for _ = 1, 100 do
    if work.open() == 0 then break end
    work.wait(0.05)
  end
  check("later: and how long it took", type(took) == "number" and took >= 0 and took < 5, true)
  local idle = later.IDLE
  later.IDLE = -1
  work.will("no.such.thing", {})
  work.rest()
  check("later: with a last thing to do it stays", pcall(work.wait, 0.05) and work.running(), true)
  work.will(nil)
  work.rest()
  check("later: without one it ends", work.running(), false)
  later.IDLE = idle
end

-- What Rex's command palette has, and the rest, which voice_more runs.
do
  local name, args = util.order("voice_read", { ready = true })
  check("order: one with its own name", name .. tostring(args.run) .. tostring(args.ready), "voice_readniltrue")
  local given = { pane = "block:x" }
  name, args = util.order("voice_panes", given)
  check("order: one without", name .. " " .. args.run .. " " .. args.pane .. " " .. tostring(given.run), "voice_more voice_panes block:x nil")
end

-- What the voice pane has until there are pictures in it.
do
  local lines = bar.quiet(53, 27, "contrib")
  check("quiet: as high as the pane", #lines, 27)
  has("quiet: the name", lines[2], "contrib")
  check("quiet: and nothing else", (table.concat(lines):gsub("\27%[[%d;]*m", ""):gsub("%s", "")), "contrib")
end

-- The list of agents, when a newer one comes while it's open.
do
  local function item(id, detail) return { id = id, detail = detail } end
  local out = bar.merged({ item("a"), item("b"), item("c") }, { item("d"), item("c", "new"), item("a") })
  local ids = {}
  for i, one in ipairs(out) do ids[i] = one.id .. (one.detail or "") end
  check("list: nothing moves under a finger", table.concat(ids, " "), "a cnew d")
end

-- ---------------------------------------------------------------------------

if not util.windows then rex.exec({ "rm", "-rf", scratch }) end
local summary = string.format("%d passed, %d failed", passed, failed)
if failed > 0 then
  return summary .. "\n\n" .. table.concat(report, "\n\n")
end
return summary
