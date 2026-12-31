-- The voice pane drawn with pictures, like an app's: the system's own
-- font, round buttons, speech bubbles. Rex shows pictures in a terminal pane, on a Mac and on
-- an iPhone or iPad.
--
-- paint.js draws them, with what macOS has for that, so it takes a server on a Mac. Anywhere
-- else, and with `look = "text"`, the pane is made of text (board.lua).
--
-- This says what to draw, as one table that goes to paint.js as JSON (painter.lua). What comes
-- back is { out = what to write to the terminal, spots =, field =, from =, height =, view = },
-- where all but `field` are as board.lay() has them.

local util = require("roar.util")
local media = require("roar.agents.media")

local M = {}

-- Takes every picture out of the terminal.
M.CLEAR = "\27_Ga=d,d=A,q=2\27\\"

-- A theme for a terminal that doesn't say what its colors are.
M.DARK = {
  back = "1e1e1e", text = "e6e6e6", blue = "4c9df3", on_blue = "ffffff", red = "ff6b6b",
  yellow = "e5c07b", green = "8cc570", purple = "c78bf0", light = false,
}
M.LIGHT = {
  back = "ffffff", text = "1c1c1e", blue = "1f6feb", on_blue = "ffffff", red = "d1242f",
  yellow = "9a6700", green = "1a7f37", purple = "8250df", light = true,
}

-- Size --------------------------------------------------------------------------------
--
-- `size` is that of all the cells together, in pixels.

local SIDE, WIDE = 270, 900 -- how wide the list at the side is, and from what width on it's there

-- Can it be drawn in this size?
function M.fits(cols, rows, size) return size.w >= cols * 4 and size.h >= rows * 8 end

local function cell(cols, rows, size)
  return math.floor(size.w / cols + 0.5), math.floor(size.h / rows + 0.5)
end

-- The pixels of a point. It goes by the size of your font in Rex, but keeps to what fits.
local function unit_of(cols, rows, cw, ch, touch)
  return math.min(ch / (touch and 15 or 17.5), cols * cw / 330, rows * ch / 330)
end

-- Is there room for the list of agents at the side?
function M.wide(cols, rows, size)
  local cw, ch = cell(cols, rows, size)
  return cols * cw >= WIDE * unit_of(cols, rows, cw, ch)
end

-- What scrolls ------------------------------------------------------------------------

local function present(text) return text ~= "" and text or nil end

-- What you sent, on one line, and not all of it when that's a lot.
local function yours(text)
  local sent
  text, sent = media.sent(text)
  if text == "" and #sent > 0 then return #sent > 1 and #sent .. " pictures" or "A picture" end
  text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  if #text <= 400 then return text end
  return text:sub(1, 400):gsub("[\128-\255]*$", ""):gsub("%s+%S*$", "") .. "…"
end

-- From the top down, with what a tap on it does.
local function conversation(state)
  local items, turn = {}, state.turn or {}
  local function add(kind, text, id, to) items[#items + 1] = { kind = kind, text = text, id = id, to = to } end
  local function you(text)
    text = yours(text)
    if text ~= "" then add("you", text) end
  end
  local function sent(after)
    for _, s in ipairs(state.said or {}) do
      if s.after == after then you(s.text) end
    end
  end

  if turn.earlier then add("pill", "Earlier", "earlier", "earlier") end
  if state.sections then you(state.prompt or "") end
  sent(0)
  for i, text in ipairs(state.sections or {}) do
    add("say", (text:gsub("%s+$", "")), "go", i)
    sent(i)
  end
  if turn.later then add("pill", "Later", "later", "later") end

  if state.asks then add("asks", "It waits for your answer in Rex: " .. state.asks)
  elseif (state.doing or {}).state == "working" or #items == 0 and state.loading then add("working")
  elseif #items == 0 then
    add("empty", state.empty or state.sections and "Nothing to read yet" or "Play reads the last reply here")
  end
  return items
end

-- The agents to switch to.
local function choice(agents, icon, editing)
  local items = {}
  for i, a in ipairs(agents) do
    items[i] = {
      kind = "agent", id = "pick", to = i, text = a.title, icon = icon(a.id, a.title),
      under = present(a.subtitle), detail = present(a.detail), edit = editing or nil,
    }
  end
  return items
end

-- The same for the side of a wide pane.
local function side_list(list, icon, first, cols)
  local items = {}
  for i, a in ipairs(list) do
    items[i] = {
      text = a.title, icon = icon(a.id, a.title), under = present(a.subtitle),
      detail = a.detail ~= "this pane" and present(a.detail) or nil,
    }
  end
  return { cols = cols, at = list.at, first = first or 0, items = items }
end

-- The pictures to pick from for a chat: "" is the first letter of its name, then emoji, and the
-- names of SF Symbols. Any other emoji can be typed.
M.ICONS = { "" }
for name in ([[
  🦊 🐙 🦖 🐝 🚀 🤖 👾 🧪 💀 🍕
  terminal.fill hammer.fill wrench.fill gearshape.fill cpu server.rack globe network lock.fill key.fill
  doc.text.fill book.fill pencil paintbrush.fill photo.fill megaphone.fill envelope.fill cart.fill chart.bar.fill
  magnifyingglass ladybug.fill lightbulb.fill bolt.fill flame.fill star.fill heart.fill moon.fill sun.max.fill
  cloud.fill sparkles leaf.fill music.note headphones gamecontroller.fill airplane house.fill briefcase.fill
  puzzlepiece.fill
]]):gmatch("%S+") do
  M.ICONS[#M.ICONS + 1] = name
end

local function icons(state)
  local how = state.compose and "Pick one, or type an emoji with the keyboard button." or "Pick one, or type an emoji."
  return {
    { kind = "note", text = how },
    { kind = "icons", id = "mark", list = M.ICONS, text = state.picking.name, now = state.icon or "" },
  }
end

-- The pane ----------------------------------------------------------------------------

-- Where each section of the reading is, for paint.js, which counts from 0. false: it isn't there.
function M.places(reads, sections)
  local out = {}
  if #(sections or {}) == 0 then return nil end -- JSON would make an object of an empty list
  for i = 1, #sections do out[i] = reads[i] and { reads[i][1] - 1, reads[i][2] - 1 } or false end
  return out
end

-- The pane for paint.js. `state` is what board.lay() gets, and on top of that:
--   theme     from theme.lua
--   light     it's a light one, for when that doesn't say
--   touch     the device is a phone or tablet
--   far       it's another one than this Mac
--   compose   it has a text field of its own to write in, so none is drawn
--   composing that's where the text in the box comes from, about to be sent
--   target    the pane it's for
--   picking   it's to pick a picture for a pane, { id =, name = }
--   editing   a tap in the list of agents is for that
--   window    there's a button to go on in a window of its own, which plays on without Rex
--   chat      the whole conversation, from lines.lua with drawn.lua, and of = which one it is
--   list      the agents for the side of a wide pane, as state.agents has them; first = how many
--             of them are scrolled away
--   copied    what has just been copied: a message's number, or that and the code's in it
--   came      a number that changes when there are more of its pictures
function M.scene(cols, rows, size, state)
  local cw, ch = cell(cols, rows, size)
  local unit = unit_of(cols, rows, cw, ch, state.touch)
  local talk = state.talk and state.talk.busy and state.talk or nil
  local from, to = state.box:selection()
  local pos, playing = state.pos or 1, state.playing or false
  local picking, agents = state.picking or nil, state.agents
  local icon = util.icons()
  local whose = picking or { id = state.target, name = state.name }
  state.icon = icon(whose.id, whose.name)

  local side
  if state.list and not state.touch and cols * cw >= WIDE * unit then
    side = side_list(state.list, icon, state.first, math.ceil(SIDE * unit / cw))
  end

  local chat = not agents and not picking and state.chat and #state.chat.rows > 0 and state.chat or nil
  local reads = chat and chat.sections or nil
  local lit = reads and (playing or pos > 1) and reads[pos] or nil

  local waits = state.asks ~= nil or #(state.said or {}) > 0 -- what's new is at the end
  local items
  if picking then items = icons(state)
  elseif agents then items = choice(agents, icon, state.editing)
  else items = chat and chat.rows or conversation(state) end

  return {
    cols = cols, rows = rows, cw = cw, ch = ch, unit = unit,
    theme = state.theme or state.light and M.LIGHT or M.DARK,
    desk = not state.touch or nil,
    keep = state.far and 16e6 or 0, -- of what's not in view: sending it again is only slow over the network

    -- at the top
    name = whose.name, icon = state.icon,
    asks = state.asks ~= nil, working = (state.doing or {}).state == "working", fresh = state.fresh or false,
    elsewhere = state.elsewhere or false, small = state.small or false, window = state.window or false,

    -- what scrolls
    items = items, side = side,
    agents = (agents or picking) and true or false, marked = agents and not picking and (agents.at or 1) or nil,
    picking = picking ~= nil, edit = state.editing or false,
    chat = chat ~= nil, of = chat and state.of or nil, came = chat and state.came or nil, copied = state.copied,
    lit = lit and { lit[1] - 1, lit[2] - 1 } or nil,
    reads = playing and reads and M.places(reads, state.sections) or nil,
    top = state.top ~= math.huge and state.top or nil,
    ["end"] = state.top == math.huge or waits and not playing,

    -- the player
    pos = pos, count = #(state.sections or {}), playing = playing, auto = state.auto or false,
    note = state.note, card = state.card, url = state.url, pressed = state.pressed,
    talk = talk and {
      state = talk.state, text = talk.text, seconds = math.floor(talk.seconds or 0), meter = talk.meter,
    } or nil,

    -- the box
    shots = state.box.pictures[1] and state.box.pictures or nil,
    text = state.box:text(), at = state.box.at, selection = from and { from, to } or nil,
    focus = state.focus or false, hint = "Message " .. (state.name or ""),
    field = not state.compose or not (state.composing or state.box:empty()), compose = state.compose or false,
  }
end

-- The character that a click on the field is at, from 0. `x` and `y` are a cell's.
function M.place(field, scene, x, y)
  local px, py = (x - 0.5) * scene.cw - field.x, (y - 0.5) * scene.ch - field.y
  local l = field.lines[math.max(1, math.min(#field.lines, field.first + math.floor(py / field.lh)))]
  local at = l.from - 1
  if not l.x then return py < 0 and at or l.to end -- it's out of view, as when you drag beyond the field
  while at < l.to do
    local a, b = l.x[at - l.from + 2], l.x[at - l.from + 3] or math.huge
    if px < (a + b) / 2 then break end
    at = at + 1
  end
  return at
end

return M
