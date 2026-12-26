-- rex-voice/face.lua: the voice pane drawn with pictures, like an app's: the system's own
-- font, round buttons, speech bubbles. Rex shows pictures in a terminal pane, on a Mac and on
-- an iPhone or iPad.
--
-- paint.js draws them, with what macOS has for that, so it takes a server on a Mac. Anywhere
-- else, and with `look = "text"`, the pane is made of text (board.lua). This is what tells
-- paint.js what to draw:
--
--   local face = M.new(folder, function(drawn) ... end)
--   face.show(M.scene(cols, rows, size, state))
--
-- and `drawn` is its answer: { out = what to write to the terminal, spots =, field =, from =,
-- height =, view = } where all but `field` are as board.lay() has them.

local util = require("util")

local M = {}

-- A theme for a terminal that doesn't say what its colors are.
M.DARK = { back = "1e1e1e", text = "e6e6e6", blue = "4c9df3", on_blue = "ffffff", red = "ff6b6b", yellow = "e5c07b", light = false }
M.LIGHT = { back = "ffffff", text = "1c1c1e", blue = "1f6feb", on_blue = "ffffff", red = "d1242f", yellow = "9a6700", light = true }

-- What scrolls, from the top down, with what a tap on it does.
local function conversation(state)
  local items = {}
  local function add(kind, text, id, to) items[#items + 1] = { kind = kind, text = text, id = id, to = to } end
  local function you(text)
    text = text:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if #text > 400 then text = text:sub(1, 400):gsub("[\128-\255]*$", ""):gsub("%s+%S*$", "") .. "\226\128\166" end
    if text ~= "" then add("you", text) end
  end
  if (state.turn or {}).earlier then add("pill", "Earlier", "earlier", "earlier") end
  if state.sections then you(state.prompt or "") end
  local function sent(after)
    for _, s in ipairs(state.said or {}) do
      if s.after == after then you(s.text) end
    end
  end
  sent(0)
  for i, text in ipairs(state.sections or {}) do
    add("say", (text:gsub("%s+$", "")), "go", i)
    sent(i)
  end
  if (state.turn or {}).later then add("pill", "Later", "later", "later") end
  if state.asks then add("asks", "It waits for your answer in Rex: " .. state.asks)
  elseif (state.doing or {}).state == "working" then add("working") end
  if #items == 0 and state.loading then add("working") end
  if #items == 0 then add("empty", state.empty or not state.sections and "Play reads the last reply here" or "Nothing to read yet") end
  return items
end

local function choice(agents, icon, editing)
  local items = {}
  for i, a in ipairs(agents) do
    items[i] = { kind = "agent", id = "pick", to = i, text = a.title, icon = icon(a.id, a.title), under = a.subtitle ~= "" and a.subtitle or nil,
      detail = a.detail ~= "" and a.detail or nil, edit = editing or nil }
  end
  return items
end

-- The pictures to pick from for a chat, by their names in SF Symbols, or as emoji; "" is the
-- first letter of its name. Any other emoji can be typed.
M.ICONS = { "" }
for _, emoji in ipairs({ "\240\159\166\138", "\240\159\144\153", "\240\159\166\150", "\240\159\144\157", "\240\159\154\128",
  "\240\159\164\150", "\240\159\145\190", "\240\159\167\170", "\240\159\146\128", "\240\159\141\149" }) do -- 🦊 🐙 🦖 🐝 🚀 🤖 👾 🧪 💀 🍕
  M.ICONS[#M.ICONS + 1] = emoji
end
for name in ([[terminal.fill hammer.fill wrench.fill gearshape.fill cpu server.rack globe network lock.fill key.fill
  doc.text.fill book.fill pencil paintbrush.fill photo.fill megaphone.fill envelope.fill cart.fill chart.bar.fill
  magnifyingglass ladybug.fill lightbulb.fill bolt.fill flame.fill star.fill heart.fill moon.fill sun.max.fill cloud.fill
  sparkles leaf.fill music.note headphones gamecontroller.fill airplane house.fill briefcase.fill puzzlepiece.fill]]):gmatch("%S+") do
  M.ICONS[#M.ICONS + 1] = name
end
local function pictures(state)
  return { { kind = "note", text = state.compose and "Pick one, or type an emoji with the keyboard button." or "Pick one, or type an emoji." },
    { kind = "icons", id = "mark", list = M.ICONS, text = state.picking.name, now = state.icon or "" } }
end

-- Can it be drawn in this size? `size` is that of all the cells together, in pixels.
function M.fits(cols, rows, size) return size.w >= cols * 4 and size.h >= rows * 8 end

-- The pane for paint.js. `state` is what board.lay() gets, and on top of that:
--   theme     from page.theme()
--   light     it's a light one, for when that doesn't say
--   touch     the device is a phone or tablet
--   compose   it has a text field of its own to write in, so none is drawn
--   target    the pane it's for
--   picking   it's to pick a picture for a pane, { id =, name = }
--   editing   a tap in the list of agents is for that
--   card      a question that waits for an answer, { text =, yes =, no = }
--   window    there's a button to go on in a window of its own, which plays on without Rex
--   composing that's where the text in the box comes from, about to be sent
function M.scene(cols, rows, size, state)
  local talk = state.talk and state.talk.busy and state.talk or nil
  local from, to = state.box:selection()
  local icon = util.icons()
  local whose = state.picking or { id = state.target, name = state.name }
  state.icon = icon(whose.id, whose.name)
  local cw, ch = math.floor(size.w / cols + 0.5), math.floor(size.h / rows + 0.5)
  return {
    cols = cols, rows = rows, cw = cw, ch = ch,
    -- It goes by the size of your font in Rex, but keeps to what fits.
    unit = math.min(ch / (state.touch and 15 or 17.5), cols * cw / 330, rows * ch / 330),
    theme = state.theme or state.light and M.LIGHT or M.DARK,
    name = whose.name, asks = state.asks ~= nil, working = (state.doing or {}).state == "working", fresh = state.fresh or false,
    auto = state.auto or false, elsewhere = state.elsewhere or false, small = state.small or false,
    icon = state.icon, picking = state.picking ~= nil and state.picking ~= false, edit = state.editing or false, card = state.card, window = state.window or false,
    items = state.picking and pictures(state) or state.agents and choice(state.agents, icon, state.editing) or conversation(state),
    agents = (state.agents or state.picking) and true or false, marked = state.agents and not state.picking and (state.agents.at or 1) or nil,
    pos = state.pos or 1, count = #(state.sections or {}), playing = state.playing or false,
    ["end"] = state.top == math.huge or (state.asks ~= nil or #(state.said or {}) > 0) and not state.playing,
    top = state.top ~= math.huge and state.top or nil,
    text = state.box:text(), at = state.box.at, selection = from and { from, to } or nil, focus = state.focus or false,
    field = not state.compose or not (state.composing or state.box:empty()), compose = state.compose or false,
    hint = "Message " .. (state.name or ""), note = state.note, url = state.url, pressed = state.pressed,
    keep = state.far and 16e6 or 0, -- of what's not in view: sending it again is only slow over the network
    talk = talk and { state = talk.state, text = talk.text, seconds = math.floor(talk.seconds or 0), meter = talk.meter } or nil,
  }
end

-- The character that a click on the field is at, from 0. `x` and `y` are a cell's.
function M.place(field, scene, x, y)
  local px, py = (x - 0.5) * scene.cw - field.x, (y - 0.5) * scene.ch - field.y
  local l = field.lines[math.max(1, math.min(#field.lines, field.first + math.floor(py / field.lh)))]
  local at = l.from - 1
  while at < l.to do
    local a, b = l.x[at - l.from + 2], l.x[at - l.from + 3] or math.huge
    if px < (a + b) / 2 then break end
    at = at + 1
  end
  return at
end

M.PACE = 1e5 -- bytes a second, for what's sent ahead: a phone on a weak signal gets as much
M.CALM = 0.15 -- seconds

-- paint.js, running for as long as there's something to draw. It gets one picture of the
-- pane at a time, the newest one, and only what changed.
--
-- While nothing happens it draws what's likely to be wanted next, so that a tap doesn't wait for
-- it. `more` gets those pictures for a terminal that's to keep them, as one far away is: sending
-- them takes longer than drawing. `may()` says whether there's a device for them now.
function M.new(dir, answer, more, may)
  local face = { drawn = 0, pace = M.PACE }
  local proc, buf, busy, waiting = nil, "", nil, nil
  local last, last_items, fails = nil, nil, 0
  local calm, due = 0, false
  local likely, likely_sent -- gives what may be wanted next, and what it knows of that, as JSON
  local to_draw, to_send = false, false -- there may be more of that to do
  local resting = false -- the device is still getting the last picture
  local guesses = true -- until drawing one goes wrong
  local again   -- its pictures have to be put in their places once more
  local thin    -- it's out of view, and the terminal has only what was in it
  local function send()
    local scene, items = waiting, rex.json.encode(waiting.items)
    waiting = nil
    local copy = {}
    for k, v in pairs(scene) do copy[k] = v end
    copy.items = nil
    local rest = rex.json.encode(copy)
    if items == last_items and rest == last and not again then return end
    if items ~= last_items then copy.items = scene.items end
    copy.anew = last == nil or nil -- a new one doesn't know what the terminal has
    copy.again, again = again, nil
    last, last_items, busy = rest, items, { scene = scene, since = os.time() }
    proc:write(rex.json.encode(copy) .. "\n")
  end
  local function look_ahead()
    if not more or not guesses or thin or not proc or busy or waiting or due or not last or face.dead then return end
    local sends = to_send and not resting and may()
    if not (sends or to_draw) then return end
    local ask = '{"ahead":true' .. (sends and "" or ',"file":true')
    if likely then
      local scenes = likely()
      local text = #scenes > 0 and rex.json.encode(scenes) or "[]"
      if text ~= likely_sent then ask, likely_sent = ask .. ',"soon":' .. text, text end
      likely = nil
    end
    busy = { ahead = true, sends = sends, since = os.time() }
    proc:write(ask .. "}\n")
  end
  local function once_calm()
    calm, due, to_draw, to_send = calm + 1, true, true, true
    local mine = calm
    rex.after(M.CALM, function()
      if mine == calm then due = false; look_ahead() end
    end)
  end
  -- One more picture is there, or there was none left.
  local function got_ahead(r, sent)
    if not r.more then
      to_draw = false
      if sent then to_send = false end
    elseif r.ahead ~= "" then
      more(r.ahead)
      -- The next one comes no sooner than a phone on a weak signal has this one, or a tap would
      -- wait behind them. Until then they're only drawn.
      resting = true
      rex.after((r.size or 0) / face.pace, function() resting = false; look_ahead() end)
    end
  end
  local function read(chunk)
    buf = buf .. chunk
    while true do
      local line, rest = buf:match("^([^\n]*)\n(.*)$")
      if not line then return end
      buf = rest
      local r = rex.json.decode(line)
      local was = busy or {}
      local scene = was.scene
      busy = nil
      if was.ahead and r and r.ahead then
        if was.thin then more(r.ahead) else got_ahead(r, was.sends) end
      elseif not r or r.error then
        util.log("warn", "voice pane: drawing it: " .. tostring(r and r.error or line))
        last, last_items = nil, nil
        if was.ahead then guesses = false else fails = fails + 1 end -- it's fine without them
        if fails >= 3 then face.dead = true end
      else
        fails, face.drawn = 0, face.drawn + 1
        if scene then
          answer(r, scene)
          once_calm() -- what's waiting may be nothing new
        end
      end
      if waiting and not face.dead then send() end
      look_ahead()
    end
  end
  local function stop()
    if proc then proc:close_stdin() end
    proc, busy, buf, last, last_items, likely_sent, guesses = nil, nil, "", nil, nil, nil, true
  end
  local errors = ""
  -- It takes a moment until it can draw, so it's begun as soon as it's clear that it will.
  function face.start()
    if proc or face.dead then return end
    errors = ""
    local this
    this = rex.exec.start({ "osascript", "-l", "JavaScript", M.root .. "/paint.js", dir }, { stdin = true, detach = true,
      stdout = function(chunk) if this == proc then read(chunk) end end, stderr = function(chunk) errors = errors .. chunk end })
    proc = this
    if not proc then face.dead = true end
  end
  function face.show(scene)
    local back = thin
    thin, waiting = false, scene
    if face.dead or busy then return end
    if proc and not proc:running() then
      fails = fails + 1
      util.log("warn", "voice pane: paint.js ended: " .. errors:sub(1, 300))
      stop()
      if fails >= 3 then face.dead = true; return end
      waiting = scene
    end
    face.start()
    if face.dead then return end
    send()
    if back then once_calm() else look_ahead() end -- it may be as it was
  end
  -- The pane may look like one of `scenes()` after the next tap, the likeliest first.
  function face.soon(scenes) likely, to_draw, to_send = scenes, true, true end
  -- It's out of view for now. What was in view stays in the terminal, and the rest goes, since a
  -- phone has only so much memory for an app you've left. It may have to be called again.
  function face.thin()
    if thin or not more or not proc or busy or waiting or not last or face.dead then return end
    thin, busy = true, { ahead = true, thin = true, since = os.time() }
    proc:write('{"ahead":true,"thin":true}\n')
  end
  -- To be called now and then. One that hangs is replaced, and so is one that has drawn a lot,
  -- while the terminal has none of its pictures (`idle`): it has taken more and more memory.
  function face.rest(idle)
    if busy and os.time() - busy.since >= 20 then
      util.log("warn", "voice pane: paint.js doesn't answer")
      fails = fails + 1
      if proc then proc:kill() end
      stop()
      if fails >= 3 then face.dead = true end
    elseif idle and proc and not busy and face.drawn >= 5000 then
      face.drawn = 1
      stop()
      face.start()
    end
  end
  function face.forget() last, last_items = nil, nil end -- the terminal has none of it any more
  function face.again() again = true end
  function face.stop() stop() end
  function face.wait(seconds) if proc then proc:wait(seconds) end end -- for the tests
  return face
end

M.CLEAR = "\27_Ga=d,d=A,q=2\27\\"
M.root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."

return M
