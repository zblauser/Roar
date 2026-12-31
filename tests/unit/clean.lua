-- What's made of terminal text and markdown to be read aloud.

local t = ...
local check, has, lacks = t.check, t.has, t.lacks
local clean = require("roar.text.clean")

-- Clean -------------------------------------------------------------------------------

check("plain sentence", clean.clean("hello world"), "hello world.")
check("keeps punctuation", clean.clean("Done!"), "Done!")

check("emphasis", clean.clean("It is *so* *and* _so_, *really so*."), "It is so and so, really so.")
check("no emphasis", clean.clean("2 * 3 * 4 and *.lua"), "2 * 3 * 4 and *.lua.")

local boxed = table.concat({
  "╭───╮", -- ╭───╮
  "│ Build ok │",                            -- │ Build ok │
  "╰───╯", -- ╰───╯
}, "\n")
check("box drawing", clean.clean(boxed), "Build ok.")

check("check mark", clean.clean("✔ tests passed"), "done tests passed.")
check("cross mark", clean.clean("✗ lint"), "failed lint.")
check("arrow", clean.clean("a → b"), "a to b.")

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

local spinner = clean.clean("✳ Cultivating… (12s · esc to interrupt)\nreal text")
check("spinner line dropped", spinner, "real text.")

local code = clean.clean("Here is the fix:\nlocal x = { a = 1, b = 2 };\nThat is all.")
has("code summarized", code, "Some code.")
lacks("code dropped", code, "local x")

check("wrapped lines join", clean.clean("This is a long\nsentence over\nlines."), "This is a long sentence over lines.")
check("paragraphs", clean.clean("First part\n\nSecond part"), "First part.\nSecond part.")

local long = clean.clean(string.rep("Word. ", 2000), { max_chars = 100 })
has("cap", long, "The rest was cut off.")

-- Markdown ----------------------------------------------------------------------------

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
