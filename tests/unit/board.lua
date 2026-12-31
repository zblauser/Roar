-- The voice pane made of text.

local t = ...
local check, has, lacks = t.check, t.has, t.lacks
local board = require("roar.pane.board")
local box = require("roar.pane.box")
local cells = require("roar.pane.cells")
local terminal = require("roar.pane.terminal")

check("fit: short enough", cells.fit("api", 10), "api")
check("fit: cut", cells.fit("mithraeum", 6), "mithr…")
check("fit: wide letters", select(2, cells.fit("日本語", 5)), 5)

local function lines(text, width)
  local out = {}
  for i, l in ipairs(cells.wrap(cells.characters(text), width)) do out[i] = l.text end
  return table.concat(out, "|")
end
check("wrap: between words", lines("one two three four", 9), "one two|three|four")
check("wrap: a word that's too long", lines("abcdefgh ij", 5), "abcde|fgh|ij")
check("wrap: its own lines", lines("a\nb\n", 9), "a|b|")
check("wrap: just fits", lines("one two", 7), "one two")
check("wrap: nothing", lines("", 9), "")

local typing = box.new()
typing:insert("Hello wrld")
for _ = 1, 3 do typing:key("left") end
typing:insert("o")
check("box: typing in the middle", typing:text(), "Hello world")
typing:key("end"); typing:key("cut word")
check("box: a word less", typing:text(), "Hello ")
typing:insert("café\r\nnext\27")
check("box: a paste, without what isn't text", typing:text(), "Hello café\nnext")
typing:key("home"); typing:key("word right"); typing:key("delete")
check("box: by words", typing:text(), "Hellocafé\nnext")
typing:key("end"); typing:key("cut line")
check("box: empty", typing:empty(), true)
typing:join("Said."); typing:join("And more.")
check("box: what's said goes after what's there", typing:text(), "Said. And more.")
check("box: other keys aren't for it", typing:key("page up"), false)

-- As in a text field: select, replace, undo.
do
  local field = box.new()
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
  local rows = cells.wrap(field.chars, 9) -- one two|three|four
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
  check(
    "field: where a click is",
    board.place(laid, 5, 40)
      .. " " .. board.place(laid, 3, 41) .. " " .. board.place(laid, 60, 42) .. " " .. board.place(laid, 1, 99),
    "2 8 18 14"
  )
end
check(
  "base64", terminal.base64("a") .. terminal.base64("ab") .. terminal.base64("Hello, wörld"),
  "YQ==YWI=SGVsbG8sIHfDtnJsZA=="
)

local talked = {
  "The first part of a reply, which goes on for a bit longer than a line.", "The second one.", "Want me to go on?",
}
local function on_board(cols, rows, more)
  local st = {
    name = "docs site", colors = cells.colors(), box = box.new(), pos = 2, count = 3, sections = talked,
    prompt = "Go on", said = {},
  }
  for k, v in pairs(more or {}) do st[k] = v end
  return board.lay(cols, rows, st)
end
local function plain(b)
  return (table.concat(b.lines, "\n"):gsub("\27%[[%d;]*%a", ""):gsub("\27%]8;;[^\27]*\27\\", ""))
end
local function where(b, id) for _, spot in ipairs(b.spots) do if spot.id == id then return spot end end end
local full = on_board(53, 44)
check("board: fits a phone, not a strip", tostring(board.fits(53, 44)) .. tostring(board.fits(184, 3)), "truefalse")
for _, piece in ipairs(
  { "docs site", "Go on", "The second one.", "Want me", "Play", "Talk", "Auto", "Type a message", "2/3" }
) do
  has("board: has " .. piece, plain(full), piece)
end
for _, id in ipairs({ "panes", "prev", "play", "next", "talk", "auto", "box" }) do
  local spot = where(full, id)
  check("board: " .. id .. " can be tapped", spot ~= nil and board.hit(full.spots, spot.x, spot.y).id, id)
end
check("board: a tap on a paragraph is for that one", board.hit(full.spots, 10, where(full, "go").y).to, 1)
check("board: nothing to send yet", where(full, "post"), nil)
local answer = box.new(); answer:insert("Yes, please")
check("board: now there is", where(on_board(53, 44, { box = answer }), "post") ~= nil, true)
check("board: no cursor when that isn't where you type", on_board(53, 44, { box = answer }).cursor, nil)
check(
  "board: the cursor is after it", table.concat(on_board(53, 44, { box = answer, focus = true }).cursor, " "), "15 43"
)
do
  local b = on_board(53, 44, { box = answer, focus = true })
  check("board: and a click there finds it", board.place(b.box, 15, 43) .. " " .. board.place(b.box, 4, 43), "11 0")
  answer:put(1, "word")
  has(
    "board: what's selected can be seen", table.concat(on_board(53, 44, { box = answer, focus = true }).lines, "\n"),
    "Yes,\27[49m"
  )
  answer:put(99)
  local older = on_board(53, 44, { turn = { id = "1", earlier = true, later = true }, top = 1 })
  has("board: there's an earlier one", plain(older), "Earlier")
  check("board: to tap", where(older, "earlier") ~= nil, true)
  check(
    "board: and a later one",
    where(on_board(53, 44, { turn = { id = "1", earlier = true, later = true } }), "later") ~= nil, true
  )
  lacks("board: only when there is", plain(full), "Earlier")
  has(
    "board: no agents at all", plain(on_board(53, 44, { sections = false, empty = "Start an agent" })),
    "Start an agent"
  )
end
do -- a phone has a text field of its own
  local b = on_board(53, 44, { compose = true })
  check(
    "board: on a phone a button for that, and no box",
    tostring(where(b, "write") ~= nil) .. tostring(where(b, "box") ~= nil), "truefalse"
  )
  check(
    "board: the box is there once something is in it",
    where(on_board(53, 44, { compose = true, box = answer }), "box") ~= nil, true
  )
  local sending = on_board(53, 44, { compose = true, composing = true, box = answer })
  check(
    "board: but not while that's being sent",
    tostring((where(sending, "box"))) .. tostring((where(sending, "post"))) .. #sending.lines, "nilnil44"
  )
end
has(
  "board: what you sent, and that it's at work",
  plain(on_board(53, 44, { said = { { text = "Do it", after = 3 } }, doing = { state = "working" } })), "Working"
)
has("board: what it asks", plain(on_board(53, 44, { asks = "Allow it?" })), "Allow it?")
local held = on_board(
  53, 44,
  { talk = { busy = true, state = "listening", seconds = 5, meter = "0123", text = "and the words" }, box = answer }
)
has("board, talking: what was typed and what's said", plain(held), "Yes, please and the words")
check(
  "board, talking: cancel, keep, send",
  tostring(where(held, "cancel") and where(held, "keep") and where(held, "send") and not where(held, "play")), "true"
)
has(
  "board: a link to the window", table.concat(on_board(53, 44, { url = "http://localhost:1/" }).lines),
  "\27]8;;http://localhost:1/"
)
for _, size in ipairs({ { 53, 50 }, { 53, 24 }, { 40, 14 }, { 34, 12 }, { 184, 24 } }) do
  local b = on_board(size[1], size[2], { box = answer })
  local low, wide = 0, 0
  for _, spot in ipairs(b.spots) do
    low, wide = math.max(low, spot.y + spot.h - 1), math.max(wide, spot.x + spot.w - 1)
  end
  check(
    "board: all of it fits in " .. size[1] .. " by " .. size[2],
    low <= size[2] and wide <= size[1] and #b.lines == size[2] and b.view >= 1, true
  )
end
local tall = {}
for i = 1, 40 do tall[i] = "Paragraph " .. i .. "." end
has(
  "board: what's read is in view", plain(on_board(53, 24, { sections = tall, pos = 30, count = 40 })), "Paragraph 30."
)
has(
  "board: scrolled by hand", plain(on_board(53, 24, { sections = tall, pos = 30, count = 40, top = 1 })),
  "Paragraph 1."
)
do
  local asked = plain(on_board(53, 24, { prompt = string.rep("a long question ", 40) }))
  check(
    "board: a long question is cut to two lines",
    select(2, asked:gsub("question", "")) <= 8 and asked:find("…", 1, true) ~= nil, true
  )

  -- Its colors are numbers in the terminal's palette, so each device has them in its own theme.
  local everything = table.concat(
    on_board(53, 44, { playing = true, auto = true, box = answer, elsewhere = true, pressed = "play" }).lines
  )
  lacks("colors: none that are the same in every theme", everything, "48;2;")
  lacks("colors: nor for the text", everything, "38;2;")
  check("colors: its blue is the theme's", cells.colors({ at = { blue = 4, red = 1, yellow = 3 } }).blue, "\27[38;5;4m")
  check(
    "colors: or another that can be seen", cells.colors({ at = { blue = 12, red = 1, yellow = 3 } }).blue,
    "\27[38;5;12m"
  )
  check(
    "colors: without the extended palette, other grays when it's light",
    cells.colors(false, true).box ~= cells.colors(false, false).box, true
  )

  -- The list of agents to switch to.
  local choices = {
    at = 2,
    { id = "a", title = "api", detail = "needs you", subtitle = "Allow npm run migrate?" },
    { id = "b", title = "docs site", subtitle = "Both pages are done." },
    { id = "c", title = "parser", detail = "working", subtitle = string.rep("It goes on and on. ", 10) },
  }
  local listed = on_board(53, 44, { agents = choices })
  for _, piece in ipairs(
    { "Agents", "api", "needs you", "Allow npm run migrate?", "docs site", "parser", "working", "Type a message" }
  ) do
    has("agents: has " .. piece, plain(listed), piece)
  end
  lacks("agents: in place of the conversation", plain(listed), "The second one.")
  local function at_row(b, text)
    local n = 0; for line in (
      plain(b) .. "\n"
    ):gmatch("(.-)\n") do n = n + 1; if line:find(text, 1, true) then return n end end
  end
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
  for _, piece in ipairs({ "Keep the keyboard closed", "Keep it closed", "No", "The second one." }) do
    has("card: has " .. piece, plain(asking), piece)
  end
  for _, id in ipairs({ "card_yes", "card_no", "play" }) do
    local spot = where(asking, id)
    check("card: a tap on " .. id, spot and board.hit(asking.spots, spot.x, spot.y).id, id)
  end
  check(
    "card: not while you talk",
    where(on_board(53, 44, { card = card, talk = { busy = true, state = "listening" } }), "card_yes"), nil
  )
  check("card: it fits a small pane", #on_board(34, 12, { card = card }).lines, 12)
end
