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
  "zachary@imac ~ % make test",
  "ok   pkg/a  0.2s",
  "FAIL pkg/b  0.4s",
  "zachary@imac ~ % ",
}, "\n")
local last = extract.last(shell)
check("shell last output", last, "ok   pkg/a  0.2s\nFAIL pkg/b  0.4s")

check("screen rows", extract.screen("a\nb\nc\nd", 2), "c\nd")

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
local r = claude.reply_from_lines(lines)
check("transcript reply", r, "Checking first.\n\nAll done.")
check("transcript nothing yet", claude.reply_from_lines({ lines[1] }), nil)

local turns = claude.turns_from_lines(lines)
check("turn count", #turns, 2)
check("turn prompt strips reminders", turns[1].prompt, "old question")
check("turn last uuid", turns[2].last, "b2")

local u = claude.unread_from_turns(turns, nil)
check("unread without marker = latest only", #u == 1 and u[1].last, "b2")
u = claude.unread_from_turns(turns, "a1")
check("unread after first reply", #u == 1 and u[1].last, "b2")
u = claude.unread_from_turns(turns, "b2")
check("unread all heard", #u, 0)
u = claude.unread_from_turns(turns, "gone")
check("unread marker scrolled away = latest", #u == 1 and u[1].last, "b2")
local many = {}
for i = 1, 8 do many[i] = { prompt = "q" .. i, texts = { "t" .. i }, last = "u" .. i } end
u = claude.unread_from_turns(many, "u1", 5)
check("unread capped", #u == 5 and u[1].last, "u4")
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
check("util os", ({ macos = true, linux = true, windows = true })[util.os], true)
check("util state dir", util.state_dir():find("[/\\]rex%-voice$") ~= nil, true)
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

-- ---------------------------------------------------------------------------

local summary = string.format("%d passed, %d failed", passed, failed)
if failed > 0 then
  return summary .. "\n\n" .. table.concat(report, "\n\n")
end
return summary
