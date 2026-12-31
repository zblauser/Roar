-- The page: its address, its colors, and the menus it shows.

local t = ...
local check, has, lacks = t.check, t.has, t.lacks
local scratch = t.scratch
local root = t.root
local window = require("roar.window")
local theme = require("roar.window.theme")
local menu = require("roar.window.menu")
local util = require("roar.util")

check(
  "page address", window.url({ url = "http://localhost:1/x/" }, "Zoe's iPhone"),
  "http://localhost:1/x/?on=Zoe%27s%20iPhone"
)
check(
  "page address, to talk", window.url({ url = "http://localhost:1/x/" }, "iPad", true),
  "http://localhost:1/x/?on=iPad&talk=1"
)
check(
  "page address, through the door", window.url({ url = "http://localhost:1/x/" }, "iPad", true, true),
  "http://localhost:1/x/?on=iPad&talk=1&door=1"
)
check("an iPhone by its name", window.is_iphone("Zoe's iPhone"), true)
check("a name that says nothing", window.is_iphone("carbon"), false)
util.mkdir(scratch .. "/page")
util.write_json(scratch .. "/page/phones.json", { carbon = true })
check("one that turned out to be an iPhone", window.is_iphone("carbon"), true)
check(
  "page as a link in a terminal", window.link("http://localhost:1/", "here"),
  "\27]8;;http://localhost:1/\27\\here\27]8;;\27\\"
)
check("page needs an engine that makes files", window.missing({ name = "x" }) ~= nil, true)
check(
  "page works here", window.missing({ name = "x", to_file = function() end }), util.windows and window.missing() or nil
)
check("page not asked for before", window.asked("test phone"), false)
check("page asked for a moment ago", window.asked("test phone"), false)
window.opened("test phone")
check(
  "page opened, so nothing to make up for",
  (util.read_json(util.state_dir("page") .. "/asked.json") or {})["test phone"], nil
)

-- It wears the theme of the pane, from what a terminal says of its palette.
local function palette(colors)
  local out = {}
  for i, c in pairs(colors) do
    out[#out + 1] = "\27]4;" .. i .. ";rgb:" .. c:sub(1, 2) .. "/" .. c:sub(3, 4) .. "/" .. c:sub(5, 6) .. "\27\\"
  end
  return table.concat(out) .. "the pane's text"
end
local dark = {
  [1] = "ff7b72", [3] = "d29922", [4] = "58a6ff", [6] = "39c5cf", [9] = "ffa198", [11] = "e3b341", [12] = "79c0ff",
  [14] = "56d4dd", [15] = "ffffff", [16] = "0d1117", [17] = "1e2b3e", [231] = "e6edf3",
}
local light = {
  [1] = "cf222e", [3] = "4d2d00", [4] = "0969da", [6] = "1b7c83", [9] = "a40e26", [11] = "633c01", [12] = "218bff",
  [14] = "3192aa", [15] = "8c959f", [16] = "ffffff", [17] = "cee1f8", [231] = "1f2328",
}
local night, day = theme.read(palette(dark)), theme.read(palette(light))
check("theme: a dark one", night.light, false)
check(
  "theme: its colors", table.concat({ night.back, night.text, night.blue, night.red, night.yellow }, " "),
  "0d1117 e6edf3 58a6ff ff7b72 d29922"
)
check("theme: what stands on its blue", night.on_blue, "0d1117")
check("theme: a light one", day.light, true)
check("theme: white stands on a deep blue", day.on_blue, "ffffff")
check(
  "theme: with no green or purple of its own, code goes without", table.concat({ night.green, night.purple }, " "),
  "e6edf3 e6edf3"
)
dark[2], dark[5] = "3fb950", "bc8cff"
check(
  "theme: and has them otherwise", theme.read(palette(dark)).green .. theme.read(palette(dark)).purple, "3fb950bc8cff"
)
dark[4] = "0a1a3a"
check("theme: another color where its blue can't be seen", theme.read(palette(dark)).blue, "79c0ff")
check("theme: and its number, for the terminal", theme.read(palette(dark)).at.blue, 12)
dark[4], dark[16], dark[17], dark[231] = "58a6ff", "000000", "00005f", "ffffff"
check("theme: xterm's own colors say nothing of it", theme.read(palette(dark)), false)
check("theme: nor does nothing", theme.read(nil), nil)
local both = theme.style({ dark = night, light = day })
has(
  "style: the dark one is for a device in dark mode", both,
  "@media (prefers-color-scheme: dark) { :root { --back: #0d1117;"
)
has("style: and the light one", both, "@media (prefers-color-scheme: light) { :root { --back: #ffffff;")
lacks("style: only what's known", theme.style({ dark = night }), "light")

local function told(m)
  if not m then return "none" end
  local out = {}
  for i, o in ipairs(m.options) do out[i] = o.key .. "=" .. o.text .. (o.more and " (" .. o.more .. ")" or "") end
  return m.about .. "|" .. table.concat(out, "|")
end
local RULE = ("─"):rep(30)
local may_it = "1. An old list\n2. of things\n" .. RULE
  .. "\n Bash command\n\n   rm -rf build\n   Remove the build folder\n\n Do you want to proceed?"
  .. "\n ❯ 1. Yes\n   2. Yes, and don't ask again\n   3. No (esc)\n\n Esc to cancel"
check("menu: may it run this", told(menu.parse(may_it)),
  "Bash command\n\n  rm -rf build\n  Remove the build folder\n\nDo you want to proceed?"
    .. "|1=Yes|2=Yes, and don't ask again|3=No (esc)")
check(
  "menu: a question with descriptions",
  told(
    menu.parse(
      RULE
        .. "\nWhich one?\n\n  1. Red\n     Like a rose\n❯ 2. Blue\n     Like the sea\n" .. RULE
        .. "\n  3. Chat about this"
    )
  ),
  "Which one?|1=Red (Like a rose)|2=Blue (Like the sea)|3=Chat about this"
)
check(
  "menu: in a box", told(menu.parse("╭" .. RULE .. "╮\n│ Go on?     │\n│ ❯ 1. Yes   │\n│   2. No    │")),
  "Go on?|1=Yes|2=No"
)
check("menu: a list isn't one", told(menu.parse("Do this:\n1. Eat\n2. Sleep\n> ")), "none")
check("menu: nor is one row", told(menu.parse("> 1. Only this")), "none")

-- What's new is told to the pages that wait, also when it was seen while another request was
-- answered: that one had to look as well.
do
  local News = require("roar.window.news")
  local told = {}
  local server = { pages = { polls = {} }, web = { json = function(_, id) told[#told + 1] = id end } }
  local news = setmetatable({ server = server, version = 1, told = 1 }, { __index = News })
  function news.look() return false end
  function news.for_page() return {} end
  server.pages.polls[7] = { page = "p" }
  news:tell()
  check("nothing new, nothing told", #told, 0)
  news.version = 2
  news:tell()
  check("what another request saw is told", told[1], 7)
  check("and it waits no longer", next(server.pages.polls), nil)
end
