-- The conversation as rows of text, and as things to draw.

local t = ...
local check, has = t.check, t.has
local scratch = t.scratch
local lines = require("roar.pane.lines")
local cells = require("roar.pane.cells")
local rows = require("roar.pane.rows")
local markdown = require("roar.text.markdown")
local drawn = require("roar.pane.drawn")
local util = require("roar.util")

-- The conversation as rows of text, for a phone.
local colors = cells.colors(nil)
local function plain(s) return ((s or ""):gsub("\27%]8;;.-\27\\", ""):gsub("\27%[[%d;]*m", "")) end
local function feed(items, earlier)
  for i, item in ipairs(items) do item.n, item.v = i, item.v or 1 end
  return { items = items, v = 1, path = "x", earlier = function() return earlier or false end }
end
local function shown(all)
  local out = {}
  for i, r in ipairs(all.rows) do out[i] = (" "):rep(r.x or 0) .. plain(r.text):gsub("%s+$", "") end
  return table.concat(out, "\n")
end
local function lay(items, o, l)
  o = o or {}
  o.colors = colors
  return (l or lines.new(rows)):lay(feed(items, o.earlier), o.width or 30, o)
end
check(
  "lines: what you said is at the right", shown(lay({ { kind = "you", text = "Hi there" } })),
  (" "):rep(20) .. "Hi there"
)
check(
  "lines: markdown",
  shown(lay({ { kind = "say", text = "# Title\nSome **bold** `code`.\n- one\n  - two\n\n1. first" } })),
  "Title\n\nSome bold code.\n\n• one\n  ◦ two\n1. first"
)
check(
  "lines: a paragraph in rows",
  shown(lay({ { kind = "say", text = "A line that is longer than there is room\nfor in it." } })),
  "A line that is longer than\nthere is room for in it."
)
local rule = ("─"):rep(8)
check(
  "lines: a table", shown(lay({ { kind = "say", text = "| a | b |\n|---|---|\n| one | two |" } })),
  "a    b\n" .. rule .. "\none  two"
)
local wide = lay({
  {
    kind = "say",
    text = "| name | what it does |\n|---|---|\n| the first of them | something that takes a good many words to say |",
  },
})
local most = 0
for _, r in ipairs(wide.rows) do most = math.max(most, (r.x or 0) + select(2, cells.characters(plain(r.text)))) end
check("lines: a wide table keeps to the pane", most <= 30, true)
local link = lay({ { kind = "say", text = "See [the docs](https://example.com/a) and [it](file.lua)" } })
has("lines: a link can be tapped", link.rows[1].text, "\27]8;;https://example.com/a\27\\")
check(
  "lines: nothing in a message is a command to the terminal",
  (lay({ { kind = "say", text = "a\27[2Jb \27]0;x\7c" } }).rows[1].text:gsub("\27%[[%d;]*m", "")):find("[%c]"), nil
)
local work = {
  kind = "work", at = "2026-12-29T10:00:00Z", till = "2026-12-29T10:00:11Z",
  steps = { { name = "Bash", what = "Run it" }, { name = "Read", what = "a.lua", bad = true } },
}
local l = lines.new(rows)
check("lines: work is one row", shown(lay({ work }, nil, l)), "› worked 11s · 2 steps")
l:toggle(1)
check(
  "lines: with its steps once it's open", shown(lay({ work }, nil, l)),
  "▾ worked 11s · 2 steps\n  Bash Run it\n  Read a.lua"
)
check(
  "lines: and while it goes on, what it does", shown(lay({ work }, { doing = { state = "working" } })), "● Read a.lua"
)
local pic = lay({
  {
    kind = "work", at = work.at, till = work.till, steps = work.steps,
    pictures = { { id = "1-1", w = 900, h = 450 } },
  },
})
check("lines: a picture is a line to tap", pic.rows[#pic.rows].id .. " " .. pic.rows[#pic.rows].to, "shot 1-1")
local read = lay(
  { { kind = "you", text = "Q" }, { kind = "say", id = "m1", text = "First one here.\n\nThen a second part\nof it." } },
  { texts = { "First one here.", "Then a second part of it." }, ids = { "m1", "m1" } }
)
check(
  "lines: where each section is", table.concat(read.sections[1], "-") .. " " .. table.concat(read.sections[2], "-"),
  "3-3 5-5"
)
check("lines: there's more before it", lay({ { kind = "you", text = "Q" } }, { earlier = true }).rows[1].id, "older")

check("lines: a file's address", rows.address("/a b/c#d.png"), "file:///a%20b/c%23d.png")

local function kinds(text)
  local out = {}
  for i, b in ipairs(markdown.blocks(text)) do
    out[i] = b.kind .. ":" .. (b.text or b.lines and table.concat(b.lines, "/") or b.rows and #b.rows or "")
  end
  return table.concat(out, " ")
end
check(
  "blocks: one of each",
  kinds("# Top\nSome\nwords\n> said\n> so\n- one\n  more\n1. two\n---\n| a | b |\n|---|--:|\n| 1 | 2 |"),
  "head:Top text:Some words quote:said so item:one more item:two rule: table:2"
)
local code = markdown.blocks("- so:\n  ```lua\n  if a then\n    b()\n  end\n  ```\n- next")
check(
  "blocks: code in a list, without the list's margin", code[2].lang .. "|" .. table.concat(code[2].lines, "/"),
  "lua|if a then/  b()/end"
)
check("blocks: code that's still being written", kinds("```sh\nls\n# no title"), "code:ls/# no title")
local todo = markdown.blocks("- [x] done\n- [ ] not yet\n- [a] link")
check(
  "blocks: what's done and what isn't", tostring(todo[1].done) .. tostring(todo[2].done) .. tostring(todo[3].done),
  "truefalsenil"
)

-- The same conversation where it's drawn.
local function things(items, o, l)
  local all = (l or lines.new(drawn)):lay(feed(items, (o or {}).earlier), 0, o or {})
  local out = {}
  for i, r in ipairs(all.rows) do out[i] = r end
  return out, all
end
local function kind(list)
  local out = {}
  for i, t in ipairs(list) do out[i] = (t.m and "+" or "") .. t.kind end
  return table.concat(out, " ")
end
local some = things(
  {
    { kind = "you", text = "Q" },
    { kind = "say", id = "m1", text = "# A\ntext\n- one\n\n| a | b |\n|---|--:|\n| 1 | 2 |\n\n```lua\nx = 1\n```" },
  },
  { foot = true }
)
check("drawn: a message's things", kind(some), "+you +head p li row row code foot")
check(
  "drawn: a table's columns",
  some[5].align .. tostring(some[5].first) .. tostring(some[5].last) .. tostring(some[6].last), "lrtruenil" .. "true"
)
check("drawn: code, and how to copy it", some[7].lang .. "|" .. some[7].text .. "|" .. some[7].to, "lua|x = 1|2:1")
check("drawn: what the voice begins with", some[8].id .. " " .. some[8].to, "hear m1")
local names = {}
for i, t in ipairs(some) do names[i] = t.k end
check("drawn: each has a name of its own", table.concat(names, " "), "1.1 2.1 2.2 2.3 2.4 2.5 2.6 2.7")
local styles = {}
for i, r in ipairs(drawn.runs("a **b `c`** *i* `d` [e](https://example.com)")) do
  styles[i] = r[1] .. ":" .. (r[2] or "") .. (r[3] and "@" or "")
end
check("drawn: bold, slanted, code and links", table.concat(styles, "|"), "a :|b :b|c:bc| :|i:i| :|d:c| :|e:l@")
check(
  "drawn: nothing that's a command to a terminal",
  things({ { kind = "say", text = "a\27[2Jb \27]0;x\7c" } })[1].r[1][1]:find("%c"), nil
)
local wl = lines.new(drawn)
check("drawn: work is one thing", kind(things({ work }, nil, wl)), "+work")
check("drawn: how long it took", things({ work }, nil, wl)[1].text, "worked 11s · 2 steps")
wl:toggle(1)
local steps = things({ work }, nil, wl)
check(
  "drawn: with its steps once it's open", kind(steps) .. tostring(steps[3].bad) .. tostring(steps[3].last),
  "+work step steptruetrue"
)
util.write(scratch .. "/table.csv", ("x"):rep(1234))
local cards = things({ { kind = "files", files = { scratch .. "/table.csv", scratch .. "/gone.pdf" } } })
check(
  "drawn: a file, and its size", cards[1].kind .. " " .. cards[1].icon .. " " .. cards[1].under,
  "card tablecells CSV · 1.2 KB"
)
check(
  "drawn: one that's gone can't be opened", tostring(cards[2].id) .. " " .. cards[2].under,
  "nil It isn't there any more"
)
local waits = things(
  { { kind = "say", text = "Hm" } },
  {
    asks = "Bash",
    menu = {
      about = "Run it?", options = { { key = "1", text = "Yes" }, { key = "2", text = "No", more = "and say why" } },
    },
  }
)
local last = waits[#waits]
check(
  "drawn: what it asks, and the answers",
  last.kind .. " " .. last.about .. " " .. last.options[1][1] .. last.options[1][2] .. " " .. last.options[2][3],
  "asks Run it? 1Yes and say why"
)
