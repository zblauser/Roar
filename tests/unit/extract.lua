-- What there is to read on a screen.

local t = ...
local check, has, lacks = t.check, t.has, t.lacks
local clean = require("roar.text.clean")
local extract = require("roar.text.extract")

-- Claude ------------------------------------------------------------------------------

local B, R, P = "⏺", "⎿", "❯"
local H = string.rep("─", 10) -- ──────────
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
  "✳ Cultivating…",
  "",
  H .. " rex-audio ─",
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

local mid_turn = claude_pane:gsub("✳ Cultivating", B .. " Read(file.lua)\n  " .. R .. "  Running\n✳ Cultivating")
local mid = extract.claude(mid_turn)
has("mid-turn falls back to prose", mid, "Two tests were")
lacks("mid-turn skips running tool", mid, "Read(")

local turn = extract.claude(claude_pane, true)
has("turn has narration", turn, "Looking at the pane")
lacks("turn skips tool output", turn, "some output")

check("claude reply cleaned", clean.clean(reply),
  "The pane shows a build that passed.\nTwo tests were skipped.")

-- Shell -------------------------------------------------------------------------------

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

-- The screen --------------------------------------------------------------------------

local on_screen = extract.above_input(claude_pane)
has("claude's screen", on_screen, "Two tests were")
lacks("claude's screen, without the input box", on_screen, "CAVEMAN")
check("a screen without one stays whole", extract.above_input("a\nb"), "a\nb")
do
  local rule = ("─"):rep(12)
  check(
    "another agent's box goes too, and what's under it",
    extract.above_input("Done.\n\n  " .. rule .. " engine\n> \n  " .. rule .. "\n  auto mode"), "Done.\n"
  )
  check("and one with sides", extract.above_input("Done.\n╭" .. rule .. "\n│ > Type here │\n╰" .. rule), "Done.")
  check(
    "a quote in the text isn't one", extract.above_input("It said\n> hello\nand left"), "It said\n> hello\nand left"
  )
end
check(
  "the end of a reply is on it",
  extract.shows(on_screen, "Long before.\n\nThe pane shows a build that **passed**.\n\nTwo tests were `skipped`."),
  true
)
check(
  "a link's address isn't",
  extract.shows("  Please see the docs\n  for more", "Please see [the docs](https://x.y/z) for more"), true
)
check("another reply isn't", extract.shows(on_screen, "I pushed the branch and opened a pull request."), false)
check("no reply isn't", extract.shows(on_screen, nil), false)
check(
  "with a list to pick from, that's to be read",
  extract.shows(on_screen .. "\n" .. P .. " 1. Yes\n  2. No", "Two tests were skipped."), false
)
