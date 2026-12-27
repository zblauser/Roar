-- rex-voice/bar.lua: the voice pane, and the buttons.
--
-- The voice pane has it all, for all your agents: the conversation, the player, a box to
-- type in and the list of agents. board.lua lays that out. It belongs to no other pane, so
-- it can be anywhere, and when the one it's for closes it goes on with another.
-- "Voice: Open" opens it, as `rex do bar.lua block=ID session=ID own=true`.
--
-- "Voice: Buttons On/Off" is the same without own=true: a strip along the bottom of a tab,
-- to click or tap: Play, which is Pause while it reads, Next, Talk, and the name of the
-- pane they work: the one you were last in, or another one you pick by that name, from a
-- list of all agents. While you talk it shows how loud you are and the words so far, and
-- its buttons are Cancel, Type and Send. Made taller, it's the voice pane too.
--
-- Clicks arrive as the escape sequences a terminal sends for the mouse. A click also
-- moves the keyboard to the pane, so the strip hands it back before anything else.

local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
if not package.path:find(root .. "/?.lua", 1, true) then package.path = root .. "/?.lua;" .. package.path end
local board = require("board")
local face = require("face")
local later = require("later")
local join = require("join")
local clips = require("clips")
local audio = require("audio")

local M = {}

local PLAY, PAUSE, NEXT, DOT = "\226\150\182", "\226\143\184", "\226\143\173", "\226\151\143" -- ▶ ⏸ ⏭ ●
local CROSS, PEN, CHECK = "\226\156\149", "\226\156\142", "\226\156\147" -- ✕ ✎ ✓
local MENU, GROW = "\226\150\190", "\226\150\178" -- ▾ ▲
local BARS = { [0] = " ", "\226\150\129", "\226\150\130", "\226\150\131", "\226\150\132", "\226\150\133",
  "\226\150\134", "\226\150\135" } -- ▁ to ▇
local PLAIN = "\27[0m"
local MANUALLY = "client.setting.keyboard.on_screen.open_manually"
local USUAL = board.colors()

-- Rex shows no pane lower than three rows, which is a good size for a button.
M.ROWS = 3

-- Where each button goes in a strip of this size: { id, text, style, x, y, w, h },
-- counted from 1. `state` has playing, pos and count from the player, talk, the status of
-- a Talk that's going on, name, the pane's, and colors, from board.colors().
function M.layout(cols, rows, state)
  local list
  local c = state.colors or USUAL
  local talking = state.talk and state.talk.busy
  if talking then
    local ready = state.talk.state == "listening" or state.talk.state == "full"
    list = {
      { id = "cancel", text = CROSS .. " Cancel", len = 8, style = c.text },
      { id = "type", text = PEN .. " Type", len = 6, style = ready and c.text or c.off, off = not ready },
      { id = "send", text = CHECK .. " Send", len = 6, style = ready and c.blue or c.off, off = not ready }, -- where Talk was
    }
  else
    list = {
      { id = "play", text = state.playing and (PAUSE .. " Pause") or (PLAY .. " Play"),
        len = state.playing and 7 or 6, style = c.blue },
      { id = "next", text = NEXT .. " Next", len = 6, style = c.text },
      { id = "talk", text = DOT .. " Talk", len = 6, style = c.text },
    }
    -- The pane's name, as wide as it takes, with room for a few words beside it.
    local room = math.min(32, math.max(14, cols - 62)) - 4
    if state.name and cols >= 38 + room + 9 then
      local name, len = board.fit(state.name, room)
      list[4] = { id = "panes", text = name .. " " .. MENU, len = len + 2, style = c.text, w = math.max(11, len + 4) }
      list[5] = { id = "grow", text = GROW, len = 1, style = c.dim, w = 5 }
    end
  end
  local x = 2
  for _, b in ipairs(list) do
    b.x, b.y, b.w, b.h = x, 1, b.w or 11, math.min(rows, M.ROWS)
    x = x + b.w + 1
  end
  return list
end

M.hit = board.hit

-- The end of a text as at most `n` lines of `width` columns.
function M.tail(text, width, n)
  local lines, out = text:find("%S") and board.wrap(board.characters(text), width) or {}, {}
  for i = math.max(1, #lines - n + 1), #lines do out[#out + 1] = lines[i].text end
  return out
end

local function clock(seconds)
  return string.format("%d:%02d", math.floor(seconds / 60), math.floor(seconds % 60))
end

-- What to say when a Talk didn't work out.
local FAILED = { silence = "Didn't hear anything", words = "Didn't catch that", mic = "Can't record",
  pane = "Couldn't type it into the pane" }

-- What to say beside the buttons: one line, then a longer text.
local function news(state, width)
  local c = state.colors or USUAL
  local t = state.talk
  if t and t.busy then
    local text = t.text or ""
    if t.state == "starting" then return c.dim .. "Starting the microphone" end
    if t.state == "connecting" then return c.dim .. "Connecting to this device's mic" end
    if t.state == "writing" then return PEN .. " Writing it down", text end
    if t.state == "full" then
      return c.red .. DOT .. PLAIN .. " " .. clock(t.seconds) .. "  Stopped. Send it?", text
    end
    local bars = {}
    for d in (t.meter or ""):sub(-math.max(0, math.min(24, width - 8))):gmatch("%d") do
      bars[#bars + 1] = BARS[tonumber(d)]
    end
    return c.red .. DOT .. PLAIN .. " " .. clock(t.seconds) .. "  " .. c.blue .. table.concat(bars),
      text ~= "" and text or "Listening"
  end
  if t and t.state == "done" then return CHECK .. (t.sent and " Sent" or " Typed"), t.text end
  if t and t.state == "failed" then return FAILED[t.code] or "Talk didn't work", t.error end
  if state.link then return state.link end
  if state.note then return state.note end
  if state.count > 0 and state.pos <= state.count then return c.dim .. state.pos .. "/" .. state.count end
end

-- What to write to draw the strip. state.pressed is the button to show pressed.
function M.draw(buttons, cols, rows, state)
  local s = { "\27[H\27[2J" }
  local function at(x, y, text) s[#s + 1] = string.format("\27[%d;%dH%s%s", y, x, text, PLAIN) end
  for _, b in ipairs(buttons) do
    local style = b.style
    if b.id == state.pressed then
      style = (state.colors or USUAL).press .. style
      for y = b.y, b.y + b.h - 1 do at(b.x, y, style .. string.rep(" ", b.w)) end
    end
    at(b.x + math.floor((b.w - b.len) / 2), b.y + math.floor((b.h - 1) / 2), style .. "\27[1m" .. b.text)
  end
  local last = buttons[#buttons]
  local x, y = last.x + last.w + 2, 1
  local width = cols - x
  if width < 4 then return table.concat(s) end
  local line, text = news(state, width)
  if line and not text then y = math.min(rows, 2) end -- beside the buttons' own text
  if line then at(x, y, line) end
  if text and width >= 12 then
    for i, l in ipairs(M.tail(text, width, math.min(rows - 1, 8))) do at(x, y + i, l) end
  end
  return table.concat(s)
end

-- Input in, one event at a time out:
--   "click", x, y, with Shift    "drag", x, y    "wheel", rows
--   "size", cols, rows, true when the terminal says so by itself
--   "pixels", the same in pixels, before the size when both are said
--   "text", what was typed or pasted
--   "key", name, with Shift      as board.box() knows them, and enter, escape, copy, cut
--   "light", true    the theme is a light one, or false; it says so when that changes
-- The second value is to be called now and then: an escape by itself is only the key
-- when nothing follows it.
local FINAL = { A = "up", B = "down", C = "right", D = "left", H = "home", F = "end" }
local TILDE = { ["1"] = "home", ["7"] = "home", ["3"] = "delete", ["4"] = "end", ["8"] = "end", ["13"] = "enter" }
local CONTROL = { ["\r"] = "enter", ["\n"] = "newline", ["\127"] = "backspace", ["\8"] = "backspace", ["\1"] = "home",
  ["\5"] = "end", ["\2"] = "left", ["\6"] = "right", ["\4"] = "delete", ["\21"] = "cut line", ["\23"] = "cut word",
  ["\3"] = "copy", ["\24"] = "cut", ["\26"] = "undo", ["\25"] = "redo" }
local META = { ["\r"] = "newline", ["\n"] = "newline", ["\127"] = "cut word", b = "word left", f = "word right" }

function M.reader(event)
  local buf = ""
  local function sequence(body, final)
    local b, x, y = body:match("^<(%d+);(%d+);(%d+)$")
    local h, w = body:match("^4?8;(%d+);(%d+)")
    local high, wide = body:match("^48;%d+;%d+;(%d+);(%d+)")
    if not high then high, wide = body:match("^4;(%d+);(%d+)") end
    local first, mod = body:match("^(%d*);?(%d*)")
    if (b == "0" or b == "4") and final == "M" then return event("click", tonumber(x), tonumber(y), b == "4") end
    if (b == "32" or b == "36") and final == "M" then return event("drag", tonumber(x), tonumber(y)) end
    if (b == "64" or b == "65") and final == "M" then return event("wheel", b == "64" and -1 or 1) end -- Rex sends one for each row
    if high and final == "t" then event("pixels", tonumber(wide), tonumber(high)) end
    if h and final == "t" then return event("size", tonumber(w), tonumber(h), body:sub(1, 2) == "48") end
    if final == "n" and body:find("^%?997;") then return event("light", body == "?997;2") end
    if b or final == "M" or final == "m" then return end
    if final == "u" and first == "13" then return event("key", (mod ~= "" and mod ~= "1") and "newline" or "enter") end
    local key = final == "~" and TILDE[first] or FINAL[final]
    local held = (tonumber(mod) or 1) - 1 -- 1 is Shift, the others are Option, Control and Command
    if (key == "left" or key == "right") and held > 1 then key = "word " .. key end
    if key then event("key", key, held % 2 == 1) end
  end
  local function read(chunk)
    buf = buf .. chunk
    while buf ~= "" do
      local pasted, rest = buf:match("^\27%[200~(.-)\27%[201~()")
      local whole, body, final = buf:match("^(\27%[([%?<%d;]*)([%a~]))")
      local arrow = buf:match("^\27O([ABCDHF])")
      local text = buf:match("^[ -~\128-\255]+")
      if pasted then
        buf = buf:sub(rest)
        event("text", pasted)
      elseif buf:find("^\27%[200~") then
        return -- the rest of it is on its way
      elseif whole then
        buf = buf:sub(#whole + 1)
        sequence(body, final)
      elseif arrow then
        buf = buf:sub(4)
        event("key", FINAL[arrow])
      elseif #buf < 32 and buf:find("^\27[%[O]?[%?<%d;]*$") then
        return -- so is this
      elseif text then
        local open = text:match("[\194-\244][\128-\191]*$") -- a character that isn't all here yet
        local need = open and (open:byte() >= 240 and 4 or open:byte() >= 224 and 3 or 2) or 0
        if open and #open < need and #text == #buf then
          if #text > #open then event("text", text:sub(1, -#open - 1)) end
          buf = open
          return
        end
        buf = buf:sub(#text + 1)
        event("text", text)
      else
        local meta = buf:sub(1, 1) == "\27" and META[buf:sub(2, 2)]
        local key = meta or CONTROL[buf:sub(1, 1)]
        buf = buf:sub(meta and 3 or 2)
        if key then event("key", key) end
      end
    end
  end
  return read, function()
    if buf == "\27" then buf = ""; event("key", "escape") end
  end
end

-- The share of the tab a strip should have, when `share` of it came to `rows`
-- rows: the space around the text takes about three more.
function M.share(share, rows)
  return math.max(0.02, math.min(0.3, share * (M.ROWS + 3) / (rows + 3)))
end

-- The pane while there's no picture in it yet: a name, about where the picture has it. Or
-- only `text`, in the middle, as the pane beside it has it (see join.lua).
function M.quiet(cols, rows, name, text)
  local lines = {}
  for y = 1, rows do lines[y] = "" end
  if text then
    lines[math.floor(rows / 2)] = string.rep(" ", math.max(0, math.floor((cols - #text) / 2))) .. "\27[2m" .. text .. PLAIN
    return lines
  end
  lines[math.min(rows, 2)] = "       \27[1m" .. board.fit(name or "", math.max(4, cols - 14)) .. PLAIN
  return lines
end

-- Text as the clipboard's escape sequence wants it.
local SIGNS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
function M.base64(text)
  return (text:gsub("..?.?", function(three)
    local a, b, c = three:byte(1, 3)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local out = ""
    for i = 0, 3 do
      local k = math.floor(n / 64 ^ (3 - i)) % 64 + 1
      out = out .. (i <= #three and SIGNS:sub(k, k) or "=")
    end
    return out
  end))
end

-- The list of agents, `new`, in the order that it had, `old`, so nothing moves under a finger.
function M.merged(old, new)
  local at, out = {}, {}
  for _, item in ipairs(new) do at[item.id] = item end
  for _, item in ipairs(old) do
    out[#out + 1], at[item.id] = at[item.id], nil
  end
  for _, item in ipairs(new) do
    if at[item.id] then out[#out + 1] = item end
  end
  return out
end

-- The pane itself ----------------------------------------------------------------

-- Letters for the strip, in case the keyboard is there; in the box they're what you type.
local KEYS = { [" "] = "play", p = "play", n = "next", t = "talk", o = "panes" }

-- In fifths of a second: how long a device takes to load its terminals, if it doesn't answer, and
-- how long nothing was written before a connection dropped, so none of it was lost.
local LOADS, WHOLE = 15, 8
local DIP = 5 -- and for how long a keyboard that comes up may be one nobody wants
local WAIT = "Connecting the sound"

local function run(home, session, own, look_of_it)
  local util, queue, talk, page, agents = require("util"), require("queue"), require("talk"), require("page"), require("agents")
  local here = os.getenv("REX_BLOCK")
  local d = queue.dir()
  local target, its_session = home, session -- the pane it's for, and `home`, the one you were last in
  local before_path = util.state_dir() .. "/bar-" .. tostring(here):gsub("%W", "") .. ".json"
  local before = util.read_json(before_path) -- it's this pane once more, with a newer version; see renew()
  os.remove(before_path)
  if before and before.target and util.session_of(before.target) then target, its_session = before.target, before.session end
  local name, named                         -- what it's called, and when that was looked up
  local picked = (util.read_json(util.state_dir() .. "/picked.json") or {}).at
  local cols, rows, spots, drawn = 0, 0, {}, {} -- the terminal says how big it is
  local settled = false -- a new pane has a few sizes in its first moment
  local show, paint     -- draw it all, further down
  local linked          -- there's a link in view
  local composing = false -- a phone's own text field is open, as far as is known
  local beats = 0       -- fifths of a second since it began
  local colors, colored     -- from your theme, and when that was looked up
  local light = false       -- it's a light one
  local pressed, pressed_at -- the button in use, shown pressed until something changes
  local note, note_at       -- a few words about what didn't work
  local url, url_at         -- the window's address, to be tapped
  local mine                -- the Talk these buttons started, until it's over
  local over                -- the last one whose end was seen to

  -- The rest is for the board.
  local box, drafts = board.box(), {}   -- what's being typed, one for each pane
  for pane, text in pairs((before or {}).drafts or {}) do
    drafts[pane] = board.box()
    drafts[pane]:set(text)
  end
  box = drafts[target or ""] or box
  local focus = false                   -- it's where you type now
  local said = {}                       -- what you sent, until the reading has it
  local top, top_at                     -- the row it was scrolled to by hand, or math.huge for the end, and when
  local laid                            -- what board.lay() said last
  local doing, asked = nil, 0           -- what the agent is doing, and when that was looked up
  local fresh, others = false, {}       -- a reply that waits, and other panes with something new
  local reading, queued, count = nil, {}, 0
  local alone                           -- this pane's reply, while the queue has another one's
  local shown = 0                       -- how many sections there are to see
  local viewed, older                   -- which reply they're of, and whether there's a later one
  local menu                            -- the agents to switch to, while the list is open
  local editing = false                 -- a tap in it is for giving one a picture
  local picking                         -- or it's the pictures to pick from, for the pane { id =, name = }
  local card                            -- a question that waits for an answer: { text =, yes =, no =, answer = function }
  local dip                             -- a phone's keyboard is up for a moment: see came_up()

  -- Nothing here waits for an answer: a tap shows at once, whatever else is going on. What
  -- takes a while is done by three others (see later.lua): one for rex-voice's own actions, one
  -- for what the device is to do, and one to connect its sound.
  local work, hand, ears = later.new(), later.new(session), later.new()
  local waits = {}                      -- [button] = since when its action is under way
  local aim                             -- the section you're going to, until it's there
  local getting, once_more              -- the pane whose reply is being looked up, and to do that again
  local got                             -- and the last one whose was
  local readings = {}                   -- what was last in view of each pane
  local known                           -- the agents as they were last listed

  -- With room it's drawn with pictures, where that works (see face.lua).
  local pixels = { w = 0, h = 0 }
  local theme
  local painter, painted, begun         -- it, whether they're what's in view now, and since when
  local held = {}                       -- what it has drawn already, for when the device has loaded this

  local seen = false                    -- a device has it in view (see watched)
  local there, loading = {}, {}         -- [device] = how it's connected, and that it loads its terminals: { since =, till = in beats }

  -- And the sound of a phone (see connect).
  local hears, talks                    -- the device that plays Rex Speaker, and the one that's the microphone, as Rex tells
  local holds, let_go = {}, {}          -- [other pane here] = the device that has it, and what one had last
  local came                            -- one has just come here: { at = when, straight = from another tab }
  local in_place                        -- the one that came straight from another tab, until it connects again
  local joined = {}                     -- [device] = since when it's connected to Rex, in beats
  local joining                         -- since when it's being connected
  local look_who                        -- see how the devices are connected

  local function roomy() return board.fits(cols, rows) end
  -- How long it takes until a tap shows, for the log.
  local clock, tapped = (rex.time or {}).monotonic, nil
  local came_at = clock and clock() -- when a device got to see this pane, until it's drawn there

  -- A phone whose connection has dropped may be back as the same device within a minute, and then
  -- Rex goes on with its terminals where they were: it has all of its pictures still. But only if
  -- nothing was lost on the way. So when nothing had been written for a while, they stay, and
  -- nothing is until it's back or gone. Otherwise they're put away, since it loads all there is.
  local wrote = -100 -- when something was last
  local function put(...)
    io.write(...)
    io.flush()
    wrote = beats
  end
  local at -- the device at the buttons, see hands()
  local function dropped()
    return painted and painted.whole and there[painted.on] == "lost" and beats - painted.since < 450 and (not at.id or at.id == painted.on)
  end
  local function drops(id)
    if there[id] == "lost" then return end
    there[id] = "lost"
    if painted and painted.on == id then painted.whole, painted.since = beats - wrote >= WHOLE, beats end
  end

  -- Is it drawn with pictures, as soon as a device has it in view?
  local function pictured()
    if look_of_it == "text" or not util.mac or (painter and painter.dead) then return false end
    return roomy() and face.fits(cols, rows, pixels)
  end
  -- While it's being connected there's nothing to see here for a moment, so nothing is drawn.
  local function covered() return came ~= nil and came.soon == true or joining ~= nil and beats - joining < 5 end
  local function drawable() return seen and pictured() and not covered() end
  local function tell(text) note, note_at = text, os.time() end

  -- This strip's tab, as session.view has it, and its layer.
  local function tab()
    local view = rex.call("session.view", { session_id = session })
    for _, w in ipairs((view and view.windows) or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.block_id == here then return w, layer end
        end
      end
    end
  end

  -- Who is at the buttons: the device this pane answers to.
  local function device()
    local r = rex.call("session.list_blocks", { session_id = session })
    for _, b in ipairs((r and r.blocks) or {}) do
      if b.block_id == here and type(b.owner) == "string" and not b.owner:find("^client:[0-]+$") then return b.owner end
    end
  end

  -- What that device is, and what it can be asked to do.
  at = {}
  local function hands(recent) -- `recent`: as it was two seconds ago will do, or with nobody here, ten
    if recent and at.seen and beats - at.seen < (at.id and 10 or 50) then return at end
    local id = device()
    if id ~= at.id then
      local r = id and rex.call("client.inspect", { client_id = id }) or {}
      local who = r.client or {}
      at = { id = id, touch = (who.info or {}).platform == "ios", can = {}, far = (who.principal or {}).transport ~= "unix",
        name = (who.info or {}).label }
      for _, a in ipairs(r.actions or {}) do at.can[a.name] = true end
    end
    at.seen = beats
    return at
  end

  -- A device that has just connected loads its terminals, and Rex sends it all the pictures that
  -- are in them, uncompressed, also of a pane that isn't in view. That takes a phone many
  -- seconds. So while one is at that there are none in here, and there's only a name.
  local function loads()
    for id, one in pairs(loading) do
      if beats < one.till then return true end
      loading[id] = nil
    end
    return false
  end
  local function catch_up() -- with what was drawn meanwhile
    local all = held
    held = {}
    for _, write in ipairs(all) do write() end
    show()
  end
  -- An iPhone has asked for all of them a third of a second after it connected, on a line where it
  -- answers in a twentieth.
  local function measure(id)
    local one = loading[id]
    if not one or not at.can["client.keyboard.hide"] then return end
    hand.ask("call", "client.perform", { client_id = id, action = "client.keyboard.hide", session_id = session, block_id = here,
      timeout_ms = 3000 }, function(_, _, took)
      if not took then return end
      if painter then painter.pace = face.PACE * (took < 0.1 and 3 or 1) end
      util.log("info", string.format("voice pane: %s answers in %.0f ms", at.name or "it", took * 1000))
      rex.after(math.max(0, 0.35 + 4 * took - (one.since and clock() - one.since or 0)), function()
        if loading[id] == one then loading[id] = nil; if not loads() then catch_up() end end
      end)
    end)
  end
  -- Is a device showing this pane? A Mac that has had it in view untouched for long isn't being
  -- looked at.
  local idle = 0
  local function watched()
    local who = hands(true)
    return who.id ~= nil and there[who.id] ~= "lost" and (who.far or idle < 600 or queue.playing())
  end
  -- A phone that has gone to another tab, or to the list, keeps its terminals for as long as it's
  -- connected. So the pictures stay as they are, and when it's back it's all there at once. After a
  -- minute only what was in view does.
  local function stays()
    return painted and painted.on ~= nil and there[painted.on] == "connected" and roomy() and not loads()
  end
  local function why() -- for the log
    if not pictured() then return string.format("at %dx%d", cols, rows) end
    return covered() and "connecting the sound" or loads() and "a device is loading it" or not at.id and "no device has it" or "nobody at the Mac"
  end

  -- Have it do something in its app. Rex allows that with Remote Control on in the
  -- device's settings; without, `refused` is called.
  local function perform(action, refused, done, args)
    if not at.id then return done and done() end
    hand.ask("call", "client.perform", { client_id = at.id, action = action, args = args, session_id = session, block_id = here,
      timeout_ms = 2000 }, function(r, err)
      if not r then
        util.log("info", "voice pane: " .. action .. ": " .. tostring(err))
        if tostring(err):find("refused", 1, true) then refused(); show() end
      end
      if done then done(r) end
    end)
  end

  -- A phone that comes here straight from another tab has let go of Rex Speaker (see join.lua).
  -- Once it's known how it takes that again, it's made to right away, before this is drawn, so
  -- Play is only a tap. What's in view already stays as it is, and then Play sees to it. The
  -- same when a reading waits for the phone, and that's here but its sound isn't.
  local function same(a, b) return a ~= nil and b ~= nil and a:match("[%x%-]+$") == b:match("[%x%-]+$") end
  local function arrived(client)
    if joining then return end
    local straight = same(let_go.by, client) and beats - let_go.at <= 2
    for _, by in pairs(holds) do straight = straight or same(by, client) end
    came = { at = beats, straight = straight }
    in_place = straight and client or nil
  end
  -- For how many seconds it may yet begin to connect by itself, see join.lua. nil is as usual.
  local function patience()
    local id = hands(true).id
    if same(in_place, id) then return 0.4 end -- a second tap on Play still gets here in that time
    return joined[id or ""] and math.max(join.SOON, 5 - (beats - joined[id]) / 5) or nil
  end
  local function connect()
    if not came or joining then return end
    local who, waited = hands(true), beats - came.at
    local d = came.device or util.device(who.name)
    came.device = d
    if not (own and who.far and who.touch) or d.speaker ~= "yes" or not d.way then came = nil; return end
    came.soon = came.straight and d.way == "pane" and not (painted and painted.cols == cols and painted.rows == rows)
    if came.soon and same(hears, who.id) then -- for a moment that's how it was over there
      if waited >= 3 then came = nil; show() end
      return
    end
    if not came.soon then
      if same(hears, who.id) then came = nil; return end
      if waited < (same(talks, who.id) and 60 or 30) then return end -- it does that by itself, some seconds after its mic
      if not queue.status(0).away then came = nil; return end
    end
    came, joining = nil, beats
    ears.ask("invoke", "voice_read", { connect = true, block = target, session = its_session, at = session, client = who.id,
      buttons = true, from = here, wait = 0 }, function() joining = nil; show() end)
  end

  -- A phone has a text field of its own to write in, Rex's, so there it's a button that opens
  -- that, and no box. One is enough.
  local function composes() return hands(true).touch and at.can["client.composer.open"] and not at.no_field or false end

  local touched = -100 -- when a finger last was
  local hide_keyboard, mind, free, came_up
  do
    -- A tap anywhere in a terminal brings up a phone's keyboard. Away with it, unless you
    -- tapped the box. Once more a moment later, in case it was still on its way.
    local told, hiding = false, false
    local minding -- the device whose keyboard stays closed by itself: see mind()
    local hide_now
    function hide_now()
      if told or focus or composing or minding and minding.done then return end
      if hiding then hiding = "again"; return end -- over a slow network the first may have been too early
      hiding = true
      perform("client.keyboard.hide", function()
        told = true
        tell("Remote Control in Settings hides the keyboard")
      end, function()
        local more = hiding == "again"
        hiding = false
        if more then hide_now() end
      end)
    end
    function hide_keyboard()
      if not (hands().touch and at.can["client.keyboard.hide"]) then return end
      hide_now()
      rex.after(0.5, hide_now)
    end

    -- Rex has a setting that stops this: Open Keyboard Manually. It's for all of its panes, and
    -- it's yours. So once you've said you want that here, it's on only while the device has this
    -- pane in view. When this script is gone, the other one turns it off (see later.lua), and
    -- when the device was, that's done the next time it's there.
    local function manually(client, name, on, done)
      local args = { client_id = client, action = MANUALLY, args = { value = on }, session_id = session, block_id = here, timeout_ms = 3000 }
      if on then
        util.note_device(name, { manual = "yes" })
        hand.will("client.perform", { client_id = client, action = MANUALLY, args = { value = false }, session_id = session, timeout_ms = 3000 })
      end
      hand.ask("call", "client.perform", args, function(r, err)
        if r and not on then util.note_device(name, { manual = "no" }) end
        if not r then util.log("info", "voice pane: the keyboard's setting: " .. tostring(err)) end
        if done then done(r ~= nil, err) end
      end)
    end
    function mind(done)
      local who = hands(true)
      local wanted = own and who.touch and who.can[MANUALLY] and util.device(who.name).keyboard == "yes"
      if minding and not (wanted and minding.id == who.id) then
        hand.will()
        if there[minding.id] ~= "lost" then manually(minding.id, minding.name, false) end -- or once it's back: see free()
        minding = nil
      end
      if not wanted or minding then return end
      local this = { id = who.id, name = who.name }
      minding = this
      manually(who.id, who.name, true, function(fine, err)
        this.done = fine
        if done then done(fine, err) end
      end)
    end
    -- A device that's back, and not here, may still have it on.
    function free(client, name)
      if util.device(name).manual ~= "yes" then return end
      rex.after(3, function()
        if there[client] == "connected" and util.device(name).manual == "yes" and not (minding and minding.name == name) then manually(client, name, false) end
      end)
    end

    local function ask_about_keyboard()
      local who = hands(true)
      local said = util.device(who.name).keyboard
      if card or told or said == "yes" or said == "no" then return end
      if not (own and who.can[MANUALLY]) then
        if not note then tell("Rex Settings, Keyboard: Open keyboard manually") end
        return
      end
      card = { text = "Each tap here opens the keyboard. Keep it closed in this pane?", yes = "Keep it closed", no = "No",
        answer = function(yes)
          util.note_device(who.name, { keyboard = yes and "yes" or "no" })
          if not yes then return end
          mind(function(fine, err)
            if fine then tell("Done. The keyboard button still opens it")
            else
              util.note_device(who.name, { keyboard = "", manual = "no" }) -- so it can be asked again
              minding, told = nil, true
              hand.will()
              tell(tostring(err):find("refused", 1, true) and "Remote Control in Settings allows that" or "The phone didn't answer")
            end
            hide_now()
            show()
          end)
        end }
    end

    -- The pane got lower right after a tap, so that did bring up the keyboard. It's sent away
    -- again, and is gone in about half a second. For that moment the pane stays as it was: drawn
    -- anew for each size, everything would go up and down with every tap. A keyboard that stays
    -- up longer is one you want.
    local raised = 0
    function came_up()
      if beats - touched > 10 or focus or composing or not hands(true).touch then return false end
      raised = raised + 1
      util.log("info", "voice pane: a tap brought up the keyboard")
      hide_now()
      if raised >= 2 then ask_about_keyboard() end
      return at.can["client.keyboard.hide"] and not told
    end
  end

  -- What a reading does when you leave Rex: nothing of its sound gets through then, so it waits
  -- (see player.lua). When you're back from that the first time, there's a way to go on hearing it.
  local ask_about_window
  do
    local left_off
    function ask_about_window(st)
      if st.away then left_off = true; return end
      local who = left_off and hands(true)
      if not who or not (own and who.touch and same(hears, who.id) and who.can["client.url.open"]) then return end
      left_off = nil
      if card or util.device(who.name).window then return end
      card = { text = "Rex's sound stops when you leave the app. In a window it plays on.", yes = "Open the window", no = "No, thanks",
        answer = function(yes)
          util.note_device(who.name, { window = yes and "yes" or "no" })
          return yes and "window"
        end }
    end
  end

  -- Run an action as if the device at the buttons had asked for it. A message or
  -- a text box needs an action started by a command. `done` gets what it says.
  local function act(action, more, done)
    local args = { block = target, session = its_session, at = session, client = device(), buttons = true, from = here }
    if action == "voice_read" or action == "voice_talk" then args.wait = patience() end
    for k, v in pairs(more or {}) do args[k] = v end
    action, args = util.order(action, args)
    work.ask("invoke", action, args, function(r, err)
      done(r or { ok = false, error = tostring(err) })
      show()
    end)
  end
  local function command(action, args, hear)
    local by, more = util.order(action, {})
    local argv = { util.rex_bin(), "--timeout", "1h", "do", "--json", by, "-s", its_session, "-b", target, "at=" .. session }
    if more.run then argv[#argv + 1] = "run=" .. more.run end
    for _, a in ipairs(args or {}) do argv[#argv + 1] = a end
    local who = device()
    if who then argv[#argv + 1] = "client=" .. who end
    return rex.exec.start(argv, { detach = true, stdout = hear or false, stderr = false })
  end

  -- What you sent is in the reading, from what that answers on. So it is once that answers
  -- something else, which you said in the agent's own pane.
  local answering
  local function answered(prompt, turn)
    local function like(s) return (s or ""):gsub("%s+", " "):sub(1, 60) end
    local before = answering
    answering = (turn or {}).id
    for i = #said, 1, -1 do
      if like(said[i].text) == like(prompt) then
        for _ = 1, i do table.remove(said, 1) end
        return
      end
    end
    if before and answering and before ~= answering then said = {} end
  end

  -- With auto-read on, the watcher reads what's new. Without, it's put in view. `r` is the
  -- answer to that, when it was part of something else.
  local auto = false
  local function keep(r)
    alone = r.busy and queue.status(0).block ~= target and r.sections or nil -- or the queue has one of this pane's, which is in view
    if alone then alone.prompt, alone.pos, alone.turn = r.prompt, r.start, r.turn end
  end
  -- `again`: there may be something newer than what's being looked up right now. `pick` is for
  -- when you've just picked this pane. An older reply you've gone back to stays, except with
  -- `newest`.
  local function get_ready(again, pick, newest)
    if not roomy() or not target then return end
    if getting == target and not pick then once_more = newest and "newest" or once_more or again; return end
    local whose = target
    getting, once_more = target, false
    act(pick and "voice_panes" or "voice_read", pick or { ready = newest and "newest" or true }, function(r)
      if target ~= whose then return end -- you've gone on to another
      getting, got = nil, whose
      keep(r)
      if alone then answered(r.prompt, r.turn) end
      fresh = r.busy == true and not r.same and not auto and queue.status(0).block == target
      if once_more then get_ready(nil, nil, once_more == "newest") end
    end)
  end
  -- You're on your way to another reply or section: until you're there it isn't known which.
  local function stepping() return waits.earlier or waits.later or waits.prev or waits.next end
  local function look_again()
    if stepping() then return rex.after(0.2, look_again) end
    if older and alone then fresh = not auto; return show() end
    get_ready(true)
  end
  local function look_at_program()
    if not target then doing = nil; return end
    local was = (doing or {}).state
    doing, asked = agents.doing(target, its_session, {}), os.time()
    if was == "working" and (doing or {}).state ~= was then rex.after(1, look_again) end -- once it's written down
  end

  -- While the agent's at work, what it has written so far is there to read. Its transcript is
  -- looked at every second and a half, which takes a few thousandths of one.
  local looked = 0
  local function keep_up()
    if not seen or beats - looked < 8 or (doing or {}).state ~= "working" or older or menu or picking or getting or not roomy() then return end
    if stepping() then return end
    looked = beats
    get_ready()
  end

  -- From now on it's for this pane. `pick` is for get_ready.
  local function go_to(block, its, pick, title)
    if block == target then return end
    if target then drafts[target] = box end
    box = drafts[block or ""] or board.box()
    target, its_session, name, named, focus = block, its, title, title and os.time(), false
    said, top, doing, fresh, alone, menu, older, answering = {}, nil, nil, false, nil, nil, nil, nil
    aim, getting, picking, editing = nil, nil, nil, false
    if block then others[block] = nil end
    if roomy() and target then
      look_at_program()
      get_ready(false, pick)
    end
  end

  -- The pane it was for has closed. The buttons go back to the one you're in, the voice pane
  -- to the agent that's most worth it, or to any terminal. With none at all it waits.
  local function lost()
    if target then drafts[target] = nil end
    if not own then return home ~= target and go_to(home, session) end
    if waits.lost then return end
    waits.lost = beats
    local whose = target
    local action, args = util.order("voice_panes", { list = true, block = here, session = session })
    work.ask("invoke", action, args, function(r)
      waits.lost = nil
      if target ~= whose then return end -- you've picked one meanwhile
      local item = ((r or {}).items or {})[1] or {}
      go_to(item.id, item.session)
      show()
    end)
  end

  -- The pane you were last in.
  local function follow()
    local w, layer = tab()
    if not w then return end
    local beside = 0
    for _, b in ipairs(layer.blocks) do
      if b.block_id ~= here then beside = beside + 1 end
      if b.block_id == w.focused_block_id and b.block_id ~= here and b.block_id ~= home and b.label ~= join.LABEL then
        home = b.block_id
        go_to(home, session)
      end
    end
    if beside == 0 and not own then rex.stop(0) end -- every pane it worked has closed
  end

  -- Or the one picked from the list of agents since then (see M.panes in init.lua).
  local function look()
    local p = util.read_json(util.state_dir() .. "/picked.json") or {}
    if p.at and p.at ~= picked then
      picked = p.at
      go_to(p.block, p.session)
    end
    local old = seen and 30 or 120 -- seconds
    if not target then name = nil
    elseif not named or os.time() - named >= old then name, named = agents.title(target, its_session), os.time() end
    if not colored or os.time() - colored >= old then
      local r = util.block_call("format", here, session, { format = "vt", extra_palette = true, area = { from = "cursor", to = "cursor" } })
      theme = page.theme(r and r.content)
      colors, colored = board.colors(theme, light), os.time()
    end
  end

  -- The agents to pick from: on the board, or as Rex's own list, which is { proc =, out = its
  -- answer } while it's open.
  local list
  local listed = 0 -- when
  local function as_menu(old, id) -- in the order of `old`, with `id` marked
    local items = M.merged(old or {}, known)
    for i, item in ipairs(items) do
      if item.id == (id or target) then items.at = i end
      if (item.detail or "") == "" or item.detail == "this pane" then -- it may have been another one's when it was listed
        local one = {}
        for k, v in pairs(item) do one[k] = v end
        one.detail = item.id == target and "this pane" or nil
        items[i] = one
      end
    end
    return items
  end
  local function list_them()
    if waits.list then return end
    waits.list, listed = beats, beats
    act("voice_panes", { list = true }, function(r)
      waits.list, known = nil, r.items or {}
      if menu then
        local items = as_menu(menu, (menu[menu.at or 0] or {}).id)
        menu = #items > 0 and items or nil
      elseif waits.panes and #known > 0 then
        menu, top, others, focus = as_menu(), nil, {}, false
      end
      if #known == 0 and waits.panes then tell("No agent is running") end
      waits.panes = nil
    end)
  end
  local function choose()
    picking, editing = nil, false
    if menu then menu, top, waits.panes = nil, nil, nil; return end
    if roomy() then -- as it was last, and in a moment as it is
      waits.panes = beats
      if known and #known > 0 then menu, top, others, focus = as_menu(), nil, {}, false end
      return list_them()
    end
    if list and list.proc:running() then return end
    local l = { out = "" }
    l.proc = command("voice_panes", { "buttons=true" }, function(chunk) l.out = l.out .. chunk end)
    list = l.proc and l
    others = {}
  end
  local function switch(i)
    local to = menu and menu[i or 0]
    menu, top, waits.panes = nil, nil, nil
    if not to or to.id == target then return end
    go_to(to.id, to.session, { pane = to.id, show = true }, to.title)
  end

  -- Have the device at the buttons show the window, which has the sound there (see
  -- page.lua). When a command asks for it, Rex does so only with Remote Control on in
  -- the device's settings. Without that there's a link to tap.
  local function open_page(address)
    hand.ask("call", "client.perform", { client_id = device(), action = "client.url.open", args = { url = address },
      session_id = session, block_id = here, timeout_ms = 4000 }, function(r)
      if not r then url, url_at = address, os.time(); show() end
    end)
  end

  -- What you've sent is part of the conversation, and what it answers counts as heard.
  local function sent(text)
    said[#said + 1] = { text = text, after = shown }
    top = nil
    local marker = queue.status(0).block == target and queue.unheard()
    if marker then agents.mark_heard(marker) end
  end

  -- A Talk is over: its words go where they belong.
  local function heard(t)
    over = t.id
    if t.id == mine then mine = nil end
    if t.code == "phone" and not roomy() then return command("voice_talk", { "keyboard=true" }) end -- its own mic isn't to be had
    if t.block ~= target then return end
    if t.state == "done" and t.kept then
      box:join(t.text or "")
    elseif t.state == "done" and t.sent and roomy() then
      box:join(t.text or "")
      sent(box:text())
      box:set("")
    elseif t.state == "failed" and roomy() then
      if t.code == "pane" then box:join(t.text or "") end
      tell(t.why or FAILED[t.code] or t.error)
    end
  end

  -- What's on the board: the reading, if it's this pane's.
  local function read_queue(st)
    if st.reading ~= reading or st.count ~= count then
      local new = st.reading ~= reading
      reading, count, queued = st.reading, st.count, queue.sections()
      if st.block == target then
        alone = nil
        if new then
          local was = answering
          answered(st.prompt, st.turn)
          if answering ~= was or not was then top = nil end -- or else it's the same one, with more in it
        end
      elseif new and not alone then -- it was this pane's, and now it's another one's
        local was = older and readings[target]
        if was then
          keep({ busy = true, sections = was.sections, prompt = was.prompt, start = was.pos, turn = was.turn })
        else
          get_ready()
        end
      end
    end
    return st.block == target
  end

  local ahead
  do
    -- What Play begins with is made while you look at it, so it starts at once (see clips.lua).
    local voice, voiced = nil, -100
    function ahead(state)
      if not (util.mac and seen and state.sections) or state.playing or state.talk then return end
      if beats - voiced >= 25 then voice, voiced = clips.settings(), beats end
      if not (voice and voice.mac) or at.far and util.device(at.name).speaker == "no" then return end
      local i = state.pos <= #state.sections and state.pos or 1
      local one = state.sections[i]
      clips.want("view", voice, { one, #one < 80 and state.sections[i + 1] or nil })
    end
  end

  -- The pane has been drawn: `r` is paint.js's answer for `scene`.
  function paint(r, scene)
    if dropped() or loads() and drawable() then held[#held + 1] = function() paint(r, scene) end; return end
    if not (drawable() or stays()) then
      held = {}
      return painter.forget()
    end
    if dip or scene.cols ~= cols or scene.rows ~= rows then -- it has another size by now, but the pictures are good
      for new in r.out:gmatch("\27_Ga=[td][^\27]*\27\\") do put(new) end
      return painter.again()
    end
    spots = r.spots
    laid = { from = r.from, height = r.height, view = r.view, box = { lines = (r.field or {}).lines },
      place = function(x, y) return r.field and face.place(r.field, scene, x, y) or #box.chars end }
    local out = r.out
    if not painted then out = "\27[0m\27[H\27[2J" .. out end
    if scene.url then -- the button for it is a picture; the link is in the cells under that
      local y = rows
      for _, s in ipairs(spots) do if s.id == "url" then y = s.y end end
      for i = y, rows do out = out .. string.format("\27[%d;1H\27]8;;%s\27\\%s\27]8;;\27\\", i, scene.url, string.rep(" ", cols)) end
      linked = true
    elseif linked then
      linked = false
      out = "\27[H\27[2J" .. out
    end
    painted, drawn = { cols = cols, rows = rows, on = at.far and at.id or nil }, {}
    if tapped then util.log("info", string.format("voice pane: drawn %.0f ms after that", (clock() - tapped) * 1000)) end
    if came_at then util.log("info", string.format("voice pane: drawn %.0f ms after %s came", (clock() - came_at) * 1000, at.name or "it")) end
    tapped, came_at = nil, nil
    -- The cursor is a picture too. The terminal's own is where that is, for a phone that keeps
    -- it in view.
    local place = ""
    if r.field and scene.focus then place = string.format("\27[%d;%dH", math.min(rows, math.floor(r.field.y / scene.ch) + 2), 3) end
    if out == "" and place == "" then return end
    put("\27[?2026h\27[?25l", out, place, "\27[?2026l")
  end

  -- What there is to show in a pane that has room for all of it.
  local function fill(state, st, t)
    auto = ((util.read_json(util.state_dir() .. "/auto.json") or {}).blocks or {})[target] ~= nil
    local ours = target and read_queue(st)
    if fresh and not st.playing and st.pos > st.count then get_ready() end
    if ours then
      state.sections, state.prompt, state.turn = queued, st.prompt, st.turn
    elseif alone then
      state.sections, state.prompt, state.pos, state.turn = alone, alone.prompt, alone.pos, alone.turn
    end
    if state.sections then
      if aim then state.pos = math.max(1, math.min(#state.sections, aim)) end
      readings[target] = { sections = state.sections, prompt = state.prompt, pos = state.pos, turn = state.turn }
    elseif getting and readings[target] then -- as it was, until it's known how it is
      local r = readings[target]
      state.sections, state.prompt, state.pos, state.turn = r.sections, r.prompt, r.pos, r.turn
    end
    state.loading = target ~= nil and not state.sections and (getting ~= nil or got ~= target)
    ahead(state)
    local turn = state.turn or {}
    if turn.id ~= viewed and not turn.later then fresh = false end -- you've come to the newest
    viewed, older = turn.id, turn.later
    shown = #(state.sections or {})
    for _, s in ipairs(said) do s.after = math.min(s.after, shown) end
    if st.playing and not ours and st.block then state.note = note or "Reading " .. agents.title(st.block, st.session) end
    if t and t.block ~= target then state.talk = nil end
    state.agents = menu
    state.box, state.said, state.doing, state.auto, state.fresh, state.url = box, said, doing, auto, fresh, url
    state.elsewhere = next(others) ~= nil
    state.focus = focus
    state.empty = not target and "Start an agent in any pane, and it shows up here" or nil
    state.asks = util.menu(doing) and (doing.msg or "") or nil
    state.small = cols >= 70 and not own
    if top and os.time() - top_at >= 20 and st.playing then top = nil end
    state.top = top
    state.target, state.picking, state.editing = target, picking, editing
    state.card = card and { text = card.text, yes = card.yes, no = card.no } or nil
    state.window = own and at.touch and at.far and at.can["client.url.open"] or false
    state.compose, state.composing = composes(), composing
  end
  local get_painter, picture
  do
    -- What it may look like after the next tap, the likeliest first. On a weak signal the icons
    -- are only drawn, and sent once they're wanted.
    local function guesses(state)
      local all, list = {}, menu or known and #known > 0 and as_menu() or nil
      local quick = painter.pace > face.PACE
      local function add(agents_, editing_, picking_)
        local s = {}
        for k, v in pairs(state) do s[k] = v end
        s.agents, s.editing, s.picking = agents_, editing_, picking_
        s.top, s.note, s.pressed, s.url, s.elsewhere, s.focus = nil, nil, nil, nil, false, false
        s = face.scene(cols, rows, pixels, s)
        s.file = (editing_ or picking_) and not (quick or editing) or nil
        all[#all + 1] = s
      end
      if picking or state.talk or not target then return all end
      local one = menu and menu[menu.at or 1] or { id = target, title = state.name }
      if menu then add(list, not editing) elseif list then add(list, false) end
      add(menu, menu ~= nil, { id = one.id, name = one.title })
      if list and not menu then add(list, true) end
      return all
    end
    local guessed -- what that depends on, as it was the last time
    function get_painter()
      painter = painter or face.new(util.state_dir("face"), function(...) paint(...) end, function(out)
        if dropped() then held[#held + 1] = function() put(out) end; return end
        if not (painted and (drawable() or stays())) then return painter.forget() end
        put(out)
      end, function() return painted and at.far and drawable() and not loads() end)
      return painter
    end
    -- Have it drawn as pictures. Returns true once there are some.
    function picture(state)
      state.theme, state.light, state.touch = theme or nil, light, at.touch
      begun = begun or beats
      state.far = at.far
      local on = ""
      for _, v in ipairs({ known or 0, menu or 0, editing, picking or 0, state.talk ~= nil, target or 0, state.name, cols, rows }) do on = on .. tostring(v) .. " " end
      if on ~= guessed then guessed = on; get_painter().soon(function() return guesses(state) end) end
      get_painter().show(face.scene(cols, rows, pixels, state))
      return painted
    end
  end

  local n, counted, was = 0, 0, nil -- counting the sections opens every one's file, so not each time
  local held_up = false
  function show()
    if not settled or dip then return end
    seen = watched()
    if dropped() then return end
    if os.time() - counted >= 2 then n, counted = queue.count(d), os.time() end
    look()
    local st = queue.whole(n)
    if not st then -- what's in view stays until the queue is whole again
      if not held_up then held_up = true; rex.after(0.02, function() held_up = false; show() end) end
      return
    end
    local t = talk.status()
    if t and not t.busy and t.id ~= over then heard(t) end
    local mode = tostring(st.playing) .. ((t or {}).state or "")
    if mode ~= was then was, pressed = mode, nil end
    if pressed and os.time() - pressed_at >= 4 and not waits[pressed] then pressed = nil end
    if note and os.time() - note_at >= 5 then note = nil end
    if url and (os.time() - url_at >= 120 or page.in_view()) then url = nil end
    ask_about_window(st)
    local state = { name = not target and "No agents" or name ~= "" and name or "Terminal",
      playing = (st.playing or waits.play ~= nil) and not waits.dont, -- it takes a moment to start, and a tap shows at once
      pos = st.pos, count = st.count,
      talk = t, colors = colors, pressed = pressed, note = note }
    local lines, cursor
    local away -- what takes the pictures away
    local stay = not drawable() and stays()
    if painted and (loads() or not drawable()) and not stay then
      away, painted, drawn, begun, held = face.CLEAR, false, {}, nil, {}
      if painter then painter.forget() end
      util.log("info", "voice pane: pictures put away, " .. why())
    end
    if roomy() then
      fill(state, st, t)
      if stay then
        painted.left = painted.left or beats
        return beats - painted.left >= 300 and painter.thin()
      end
      if painted then painted.left = nil end
      if drawable() and picture(state) then return end
      if pictured() and not (begun and beats - begun >= 25) then
        -- It's about to be a picture, or nobody looks. What's in the terminal shows for a moment
        -- when you come back to it, so that's only a name, where the picture has it too.
        lines = M.quiet(cols, rows, state.name, covered() and join.TEXT)
      else
        laid = board.lay(cols, rows, state)
        local field = laid.box
        laid.place = function(x, y) return board.place(field, x, y) end
        spots, lines, cursor = laid.spots, laid.lines, not (state.talk and state.talk.busy) and laid.cursor
      end
    else
      if st.block ~= target then state.pos, state.count = 1, 0 end -- some other pane's reading
      if url then state.link = page.link(url, (colors or USUAL).blue .. "\27[7;1m Tap here to listen ") end
      spots, laid = M.layout(cols, rows, state), nil
      lines = { M.draw(spots, cols, rows, state) }
    end
    -- Only what's different, and all of it at once.
    local out = { away }
    if #lines ~= #drawn then
      out[#out + 1], drawn = "\27[H\27[2J", {}
    end
    for y, line in ipairs(lines) do
      if line ~= drawn[y] then out[#out + 1] = (roomy() and string.format("\27[%d;1H\27[2K", y) or "") .. line end
    end
    local place = cursor and string.format("\27[%d;%dH\27[?25h", cursor[2], cursor[1]) or "\27[?25l"
    if #out == 0 and place == drawn.place then return end
    drawn = lines
    drawn.place = place
    put("\27[?2026h\27[?25l", table.concat(out), place, "\27[?2026l")
  end

  local function post()
    local text = box:text():gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return end
    if not target then return tell("No agent is running") end
    local ok, err = util.type_into(target, its_session, text, true)
    if not ok then return tell(err) end
    box:set("")
    if older then get_ready(nil, nil, true); show() end -- it isn't about that one
    sent(text)
  end

  -- Rex's own text field on a phone or tablet has autocorrect, dictation and photos, and
  -- hands over what you wrote when you send it. If the device won't open it, there's the box.
  local function compose()
    if not picking then menu = nil end
    composing = true
    perform("client.composer.open", function()
      at.no_field, composing, focus = true, false, true
      tell("Remote Control in Settings brings a text field")
    end)
    show()
  end

  local click_box, watch_mouse
  do
    -- Clicks in the box work as in a text field: one puts the cursor there, two select a
    -- word, three all of it, and a drag what it goes over.
    local last_click = {}
    function click_box(x, y, extend)
      menu, focus = nil, true
      if laid then
        local again = last_click.x == x and last_click.y == y and beats - last_click.at <= 2
        last_click = { x = x, y = y, at = beats, n = again and last_click.n % 3 + 1 or 1 }
        box:put(laid.place(x, y), extend and "extend" or last_click.n == 2 and "word" or last_click.n == 3 and "all" or nil)
      end
      show()
    end

    -- Movement while the button is down is only of use there. On a phone it could keep a
    -- finger from scrolling.
    local drags
    function watch_mouse()
      local now = roomy() and not hands().touch
      if now == drags then return end
      drags = now
      put(now and "\27[?1002h" or "\27[?1002l\27[?1000h")
    end
  end

  -- Put what's selected on the clipboard of the device at the pane.
  local function copy()
    local text = box:selected()
    if not text then return false end
    put("\27]52;c;" .. M.base64(text) .. "\27\\")
    return true
  end

  -- Give the pane another share of the tab: `share` of what it has.
  local function take(share)
    local _, layer = tab()
    local split = layer and layer.layout and layer.layout.split
    if not split or not split.after or split.after.block_id ~= here then return end
    for _, b in ipairs(layer.blocks) do
      if b.block_id ~= here then
        rex.call("session.resize_pane", { session_id = session, direction = "vertical", before_block_id = b.block_id,
          after_block_id = here, ratio = 1 - share(1 - split.ratio) })
        return
      end
    end
  end

  -- Make a strip as low as it goes. What share of the tab that is depends on the
  -- device's font, so try and see. Once it's there, a taller one is what you want.
  local slim, tries = true, 0
  local function fit()
    if own then return end
    if rows <= M.ROWS then tries = 5 end
    if not slim or tries >= 5 or roomy() and (tries > 0 or cols < 70) then return end -- a phone has it in full
    tries = tries + 1
    take(function(share) return M.share(share, rows) end)
  end

  -- A picture for the chat it's for: see M.icons in util.lua.
  local function use_icon(icon)
    util.set_icon(picking.id, picking.name or "", icon)
    picking, top = nil, nil
  end

  local press
  do
    -- Read the reply that's only on the board so far, from a section on.
    local function begin(at, done)
      queue.pause()
      act("voice_read", { turn = (alone or {}).turn and alone.turn.id }, function(r)
        if not r.ok or at == r.start then return done(r) end
        act("voice_sections", { section = at }, function() done(r) end)
      end)
    end

    local last, last_at
    local steps = 0 -- how many taps on Next and Previous are still being seen to
    function press(id, off, to)
      -- First of all, so the strip is lit up no longer than it has to be. The board
      -- keeps the keyboard, for its box.
      if not roomy() and not own then rex.call("session.focus_block", { session_id = session, block_id = home }) end
      -- Send is where Talk is: a double click on either does it once.
      if off or (id == "talk" and last == "send" and os.time() - last_at <= 1) then return end
      last, last_at = id, os.time()
      if id == "card_yes" or id == "card_no" then
        local was = card
        card = nil
        id = was and was.answer(id == "card_yes")
        if not id then return show() end
      end
      if id == "edit" then editing, top = not editing, nil; return show() end
      if id == "pick" and editing then
        local one = menu and menu[to]
        picking, top = one and { id = one.id, name = one.title }, nil
        return show()
      end
      if id == "pick" then switch(to); return show() end
      if id == "mark" and picking then use_icon(face.ICONS[to] or ""); return show() end
      if id == "icon" and picking then picking, top = nil, nil; return show() end
      if menu and id ~= "panes" then menu, top = nil, nil end
      if not target and id ~= "panes" then tell("No agent is running"); return show() end
      if id == "icon" then picking, top, focus = { id = target, name = name }, nil, false; return show() end
      if id ~= "panes" then picking, editing = nil, false end
      if id == "play" and waits.play then -- it's only starting: then it stops as soon as it has
        waits.dont = not waits.dont or nil
        if waits.dont then queue.pause() end
        return show()
      end
      if waits[id] and id ~= "panes" and id ~= "next" and id ~= "prev" then return end -- it's under way
      pressed, pressed_at = id, os.time()
      -- Once it's done, with what that said.
      local function over_with(r)
        waits[id] = nil
        if id == "next" or id == "prev" or id == "go" then aim = nil end
        if r.open then open_page(r.open) end
        if r.ok == false and not r.no_sound and not r.keyboard then tell(tostring(r.error)) end
        if note == WAIT then note = nil end
        n, counted = 0, 0
        if pressed == id and id ~= "play" then pressed = nil end
      end
      local function ask(action, more, done)
        waits[id] = beats
        act(action, more, done or over_with)
      end
      if id == "send" or id == "type" or id == "keep" or id == "cancel" then
        show()
        return talk.order(id, id == "send" and roomy() and box:text() or nil)
      end
      if id == "panes" then
        choose()
        if menu or not waits.panes then pressed = nil end
        return show()
      end
      if id == "grow" then slim = false; show(); return take(function() return 0.5 end) end
      if id == "small" then slim, tries = true, 0; show(); return fit() end
      -- In a reply that's only on the board, on from its last section or back from its first.
      if alone and alone.turn and not queue.playing() and (id == "prev" and alone.pos <= 1 or id == "next" and alone.pos >= #alone) then
        waits[id] = nil
        local which = id == "prev" and "earlier" or alone.turn.later and "later"
        if which then id = which end
      end
      if id == "post" then
        post()
        over_with({})
      elseif id == "earlier" or id == "later" then
        local look = alone and { turn = alone.turn.id, look = true }
        ask("voice_" .. id, look or { show = true }, function(r)
          if look and r.sections then keep(r); r = {} end
          if r.ok ~= false then top = nil end
          over_with(r)
        end)
      elseif (id == "next" or id == "prev") and alone and not queue.playing() then
        alone.pos, top = math.max(1, math.min(#alone, alone.pos + (id == "next" and 1 or -1))), nil
        over_with({})
      elseif id == "play" and queue.playing() then
        queue.pause() -- what it says, whichever pane and device that's on
        over_with({})
      elseif id == "play" then
        local function done(r)
          local dont = waits.dont
          waits.dont = nil
          if dont and r.ok then queue.pause(true) end
          over_with(r)
          if r.no_sound and not dont then command("voice_read") end
        end
        waits.play = beats
        if alone then begin(alone.pos, done) else ask("voice_read", nil, done) end
      elseif id == "fresh" then
        queue.pause()
        ask("voice_read_reply")
      elseif id == "next" or id == "prev" then
        local st = queue.status()
        local goal = (aim or math.min(st.pos, st.count)) + (id == "next" and 1 or -1)
        if st.block == target and goal >= 1 and goal <= st.count then aim, top = goal, nil end
        steps = steps + 1
        ask("voice_" .. id, nil, function(r)
          steps = steps - 1
          local further = steps > 0 and aim
          over_with(r)
          aim = further or nil
        end)
      elseif id == "go" then
        top, aim = nil, to
        if alone then
          waits.go = beats
          begin(to, over_with)
        else
          ask("voice_sections", { section = to }, function(r)
            if r.ok and not queue.playing() then ask("voice_read") else over_with(r) end
          end)
        end
      elseif id == "window" then -- the reading goes on there
        ask("voice_read", { window = true })
      elseif id == "auto" then
        ask("voice_auto")
      elseif id == "talk" then
        ask("voice_talk", { typing = roomy() }, function(r)
          mine = r.id
          if r.keyboard and roomy() then
            tell("Tap the box, then your keyboard's microphone")
            r = {}
          elseif r.keyboard then
            command("voice_talk", { "keyboard=true" })
          end
          over_with(r)
        end)
      end
      show()
    end
  end

  local function scroll(by)
    if not laid then return end
    local last = math.max(1, laid.height - laid.view + 1)
    top = math.max(1, (top == math.huge and last or top or laid.from) + by)
    if top >= last then top = math.huge end -- at the end it stays there when there's more
    top_at = os.time()
    show()
  end

  -- There's another size to draw it in.
  local function resized(had_room)
    drawn = {}
    if not roomy() then menu, focus = nil, false end
    show()
    watch_mouse()
    if roomy() and not had_room then -- after the frame, which is there at once
      look_at_program()
      get_ready(nil, nil, true)
      show()
      if at.id then list_them() end
    end
    fit()
  end
  local function begin_to_show()
    if settled then return end
    if cols == 0 then cols, rows = 80, M.ROWS end
    settled = true
    resized(false)
  end

  local said_pixels -- the size is right behind it
  local function take_size(x, y, all)
    dip = nil
    if all then pixels = all end
    if painter then painter.again() end
    local had_room, first = roomy(), cols == 0
    if x ~= cols then tries, colored = 0, nil end -- another device, or a new layout
    if x == cols and y > rows and tries >= 5 then slim = false end -- you made it taller
    cols, rows = x, y
    if first then rex.after(0.1, begin_to_show) end
    if settled then resized(had_room) end
  end
  local function size(x, y)
    local all = said_pixels or pixels
    said_pixels = nil
    if x == cols and y == rows then
      local font = all.w ~= pixels.w or all.h ~= pixels.h
      if dip then -- the keyboard is gone again
        dip, drawn = nil, {}
        if painter then painter.again() end
        show()
      elseif font then
        pixels = all
        if settled then show() end
      end
    elseif x == cols and y < rows * 0.75 and settled and (dip or came_up()) then
      dip = { since = (dip or {}).since or beats, rows = y, pixels = all }
    else
      take_size(x, y, all)
    end
  end

  local tells -- the terminal says by itself when its size changes
  local read, wait = M.reader(function(what, x, y, shift)
    local st = talk.status()
    local talking = st and st.busy and (st.block == target or not roomy())
    local lines = laid and laid.box.lines
    if what == "size" then
      tells = tells or shift
      size(x, y)
    elseif what == "light" then
      light, colored = x, nil
      show()
    elseif what == "pixels" then
      said_pixels = { w = x, h = y }
    elseif dip and what == "text" then
      return -- a finger that was after a button has met the keyboard
    elseif what == "click" then
      local b = M.hit(spots, x, y)
      if dip then -- what you see has moved up by then, and by how much is up to the terminal
        local low = M.hit(spots, x, y + rows - dip.rows)
        if not (b and low and b.id == low.id and b.to == low.to) then return hide_keyboard() end
      end
      if hands().touch then
        util.log("info", string.format("voice pane: tap at %d,%d of %dx%d: %s", x, y, cols, rows, b and b.id or "nothing"))
        tapped = clock and clock()
        touched = beats
      end
      if not (b and b.id == "write") then composing = false end -- or the keyboard would never be put away again
      if b and b.id == "write" then return not talking and compose() end
      if b and b.id == "box" then
        if not talking then click_box(x, y, shift) end
        return
      end
      if focus and not (b and b.id == "post") then focus = false; show() end
      if not focus then hide_keyboard() end
      watch_mouse()
      if b and b.id ~= "url" then press(b.id, b.off, b.to) end -- a link opens by itself
    elseif what == "drag" then
      if focus and laid and not talking then
        box:put(laid.place(x, y), "extend")
        show()
      end
    elseif what == "wheel" then
      scroll(x)
    elseif picking and what == "text" then
      local icon = x:match("^%s*(.-)%s*$"):sub(1, 40)
      if icon ~= "" then use_icon(icon); show() end
    elseif picking and what == "key" and x == "escape" then
      picking, top = nil, nil
      show()
    elseif editing and what == "key" and x == "escape" then
      editing = false
      show()
    elseif menu and what == "key" and (x == "up" or x == "down") then
      menu.at, top = math.max(1, math.min(#menu, (menu.at or 0) + (x == "up" and -1 or 1))), nil
      show()
    elseif menu and what == "key" and (x == "enter" or x == "escape") then
      if x == "enter" and editing then press("pick", nil, menu.at) else switch(x == "enter" and menu.at or nil); show() end
    elseif talking then
      if what == "key" and x == "enter" or what == "text" and not roomy() and (x == " " or x == "t") then press("send")
      elseif x == "escape" or what == "text" and not roomy() and x == "c" then press("cancel") end
    elseif not roomy() then
      if what == "text" and KEYS[x] then press(KEYS[x]) end
    elseif what == "text" and x == " " and box:text() == "" then -- nobody begins a message with one
      press("play")
    elseif what == "text" then
      menu, focus = nil, not composing
      box:insert(x)
      if composing then rex.after(0.4, function() show() end) else show() end -- Return is right behind it
    elseif x == "enter" then
      press("post")
      if composing then composing = false; hide_keyboard() end
    elseif x == "escape" then
      focus = false
      show()
    elseif x == "copy" then
      copy()
    elseif x == "cut" then
      if copy() then box:key("delete"); show() end
    elseif box:text() == "" and (x == "up" or x == "down") then
      scroll(x == "up" and -1 or 1)
    elseif box:text() == "" and (x == "left" or x == "right") then
      press(x == "left" and "prev" or "next")
    elseif box:key(x, y, lines) then
      focus = true
      show()
    end
  end)

  -- The terminal hands over what's typed and clicked as it comes (see
  -- bar_command in init.lua); cat passes it on, so there's nothing to poll.
  local input = rex.exec.start({ "sh", "-c", "exec cat </dev/tty" }, { stdout = read, stderr = false })

  -- That it works, for toggle_bar in init.lua.
  local function beat()
    local path, now = util.state_dir() .. "/bars.json", os.time()
    local all = { [here] = now }
    for pane, at in pairs(util.read_json(path) or {}) do
      if now - at < 60 and pane ~= here then all[pane] = at end
    end
    util.swap_json(path, all)
  end
  beat()

  -- The files this runs are from when it began. Once there's a newer version, and you're
  -- in the middle of nothing, it begins again with that (see bar_command in init.lua), and
  -- with what you've typed and not sent.
  local renew
  do
    local function edition()
      local out = {}
      for _, name in ipairs({ "bar.lua", "board.lua", "face.lua", "later.lua", "paint.js", "agents.lua", "page.lua", "queue.lua", "talk.lua", "util.lua", "join.lua", "clips.lua", "audio.lua" }) do
        out[#out + 1] = util.read(root .. "/" .. name) or ""
      end
      return table.concat(out)
    end
    local started_with, newer = edition(), nil
    function renew()
      local now = edition()
      local whole = now == newer -- all of it has been written
      newer = now ~= started_with and now or nil
      if not (newer and whole) or seen and (menu or picking or not box:empty()) or dropped() or (talk.status() or {}).busy or work.open() > 0 then return end
      if target then
        local kept = {}
        drafts[target] = box
        for pane, one in pairs(drafts) do
          if not one:empty() then kept[pane] = one:text() end
        end
        util.write_json(before_path, { target = target, session = its_session, drafts = next(kept) and kept or nil })
      end
      put(painted and face.CLEAR or "", "\27[?1002l\27[?1049l")
      rex.stop(3)
    end
  end

  -- A screen of its own, clicks, pastes, no cursor, which is a thin one. The terminal says its
  -- size now and whenever that changes, and the same about the theme being light or dark.
  local function ask_size() put("\27[14t\27[18t") end
  put("\27[?1049h\27[?1000h\27[?1006h\27[?2004h\27[?25l\27[6 q\27[?2048h\27[?2031h\27[?996n")
  rex.call("session.attach", { session_id = session })
  rex.on("session_view_changed", function(ctx) if ctx.session_id == session then follow() end end)
  rex.on("terminal.program_status_changed", function(_, ev)
    if ev.block_id == target then return roomy() and look_at_program() end
    local state = (ev.record or {}).state
    others[ev.block_id] = (state == "done" or state == "blocked") and state or nil
  end)
  rex.on("block_owner_changed", function(_, ev)
    if ev.block_id and ev.block_id ~= here then
      if ev.session_id ~= session then return end
      if ev.previous then let_go = { by = ev.previous, at = beats } end
      holds[ev.block_id] = ev.owner
      return
    end
    at.seen, idle = nil, 0
    if ev.previous and ev.reason == "lost" then drops(ev.previous) end
    if ev.previous and ev.reason == "disconnect" then there[ev.previous] = nil end -- it won't be back as the same
    if ev.owner and there[ev.owner] ~= "connected" then look_who() end
    if clock and ev.owner and not painted then came_at = clock() end
    if ev.owner and not same(ev.owner, ev.previous) then arrived(ev.owner); connect() end
    mind()
    if hands().id then -- so the first tap doesn't wait for these
      measure(at.id)
      work.start()
      if at.far then hand.start() end
      if roomy() then list_them() end
    end
    show()
  end)
  -- Rex before 1.1 has no speaker, and no such event.
  if pcall(rex.on, audio.CHANGED, function(_, ev)
    if ev.session_id ~= session then return end
    local who, was = audio.listener(session, ev.payload), hears
    if ev.flavor == "speaker" then hears = who else was, talks = talks, who end
    if not same(who, was) and same(who, in_place) then in_place = nil end
    if same(hears, at.id) then join.has(at.name) end
  end) then
    hears, talks = audio.listener(session), audio.listener(session, nil, audio.MIC)
  end
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = session }) or {}).blocks or {}) do
    if b.block_id ~= here then holds[b.block_id] = b.owner end
  end
  if own and not before then -- it was opened from another tab
    came, in_place = { at = 0, straight = true }, hands(true).id
    connect()
  end
  -- Devices come and go. One whose connection drops is "lost" for a minute (see dropped), and any
  -- other loads its terminals when it connects. A Mac is much too fast for that to matter.
  local function far_app(who) return (who.info or {}).kind == "app" and (who.principal or {}).transport ~= "unix" end
  for _, who in ipairs((rex.call("client.list", {}) or {}).clients or {}) do
    there[who.client_id or ""] = who.connection_state or "connected"
    if there[who.client_id] == "connected" then
      local since = far_app(who) and M.time(who.connected_at)
      local ago = since and math.max(0, M.now() - since - 1) -- both are in whole seconds
      joined[who.client_id] = ago and -5 * ago
      if ago and ago < LOADS / 5 then loading[who.client_id] = { since = clock and clock() - ago, till = LOADS } end
      if own then free(who.client_id, (who.info or {}).label) end
    end
  end
  if own then mind() end
  local function joins(_, ev)
    local who = ev.client or {}
    local id, now = who.client_id or "", who.connection_state or "connected"
    local was = there[id]
    if now == "lost" then drops(id) end
    there[id] = now
    if was == now or not far_app(who) then return end
    if now ~= "connected" then return show() end
    joined[id] = beats
    local has = was == "lost" and painted and painted.on == id and painted.whole
    if painted and not has then painted.whole = nil; put(face.CLEAR) end -- at once, before it gets to them
    if own then free(id, who.info.label) end
    if has then
      util.log("info", string.format("voice pane: %s is back after %.0f s, and has its pictures", who.info.label or "it", (beats - painted.since) / 5))
      return catch_up()
    end
    loading[id] = { since = clock and clock(), till = beats + LOADS }
    hand.start() -- these take a moment, and it may be on its way here
    if own and pictured() then get_painter().start() end
    show()
  end
  rex.on("client_left", function(_, ev)
    local id = ev.client_id or (ev.client or {}).client_id or ""
    there[id], loading[id], joined[id] = nil, nil, nil
    if painted and painted.on == id then show() end
  end)
  -- Rex has no event for a connection that drops, or is back, unless the device had this in view.
  function look_who()
    for _, who in ipairs((rex.call("client.list", { kinds = { "app" } }) or {}).clients or {}) do joins(nil, { client = who }) end
  end
  rex.every(1, function()
    local lost = false
    for _, how in pairs(there) do lost = lost or how == "lost" end
    if lost or painted and painted.on and not at.id and beats % 50 < 5 then look_who() end
  end)
  rex.on("client_joined", joins)
  rex.on("client_changed", joins)
  rex.on("block_closed", function(_, ev)
    others[ev.block_id], holds[ev.block_id] = nil, nil
    if ev.block_id == target then lost(); show() end
  end)
  rex.every(0.2, function()
    wait()
    beats = beats + 1
    connect()
    keep_up()
    if next(loading) and not loads() then catch_up() end
    if dip and beats - dip.since >= DIP then take_size(cols, dip.rows, dip.pixels) end
    if list and not list.proc:running() then
      local r = rex.json.decode(list.out) or {}
      list, pressed = nil, nil
      if r.open then open_page(r.open) end
      if r.error then tell(tostring(r.error)) end
      show()
    end
    if waits.play and not waits.dont and beats - waits.play == 8 then tell(WAIT) end -- it's not usual that this takes a while
    if pressed or note or url or (was and was ~= "false") then show() end
  end)
  rex.every(0.5, show)
  rex.every(5, function()
    if not tells and not dropped() then ask_size() end
    beat()
    if painter then painter.rest(not painted) end
    -- While you're at it, the list is kept as it is now, so it's right when you open it.
    if at.far and seen and roomy() and beats - touched < 1500 and beats - touched > 15 and beats - listed > 200 then list_them() end
    work.rest()
    hand.rest()
    ears.rest()
    if own and (seen or beats % 75 < 25) and not (target and util.session_of(target)) then lost(); show() end -- a session that closes takes its panes with it
    renew()
  end)
  if util.mac then
    rex.every(1, function()
      if not (at.id and not at.far) then idle = 0 elseif idle >= 600 or beats % 25 < 5 then util.idle(function(n) idle = n end) end
    end)
  end
  rex.every(1, function()
    if input and not input:running() then rex.stop(0) end
    begin_to_show()
    -- An agent that doesn't tell Rex what it does is asked, in case it's done.
    if roomy() and doing and not doing.app and os.time() - asked >= 3 then look_at_program() end
  end)
  follow()
  if own and not target then lost() end
  if own and util.mac and look_of_it ~= "text" and hands().id then
    get_painter().start()
    measure(at.id)
  end
  ask_size()
  show()
end

-- The seconds since 1970 for a time as Rex writes it: 2026-12-24T02:30:48.49-05:00.
function M.time(text)
  local y, m, d, h, min, s, zone = tostring(text):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)[%d.]*(.*)$")
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m <= 2 then y, m = y - 1, m + 12 end
  local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400) + math.floor((153 * (m - 3) + 2) / 5) + d - 719469
  local sign, zh, zm = zone:match("^([+-])(%d+):(%d+)$")
  local off = sign and (tonumber(zh) * 3600 + tonumber(zm) * 60) * (sign == "-" and -1 or 1) or 0
  return days * 86400 + tonumber(h) * 3600 + tonumber(min) * 60 + tonumber(s) - off
end
function M.now() return M.time(os.date("!%Y-%m-%dT%H:%M:%SZ")) end

-- As a script it shows the pane; required, as the tests do, it only defines it.
if rex.args and rex.args.session then return run(rex.args.block, rex.args.session, rex.args.own, rex.args.look) end
return M
