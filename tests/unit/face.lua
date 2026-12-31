-- The voice pane as it's drawn.

local t = ...
local check, has = t.check, t.has
local face = require("roar.pane.face")
local box = require("roar.pane.box")
local util = require("roar.util")

local talked = {
  "The first part of a reply, which goes on for a bit longer than a line.", "The second one.", "Want me to go on?",
}

do
  local size = { w = 53 * 23, h = 44 * 46 }
  local function scene(more)
    local st = {
      name = "docs site", box = box.new(), pos = 2, count = 3, sections = talked, prompt = "Go  on\n", said = {},
      light = true,
    }
    for k, v in pairs(more or {}) do st[k] = v end
    return face.scene(53, 44, size, st)
  end
  local function kinds(sc)
    local out = {}
    for i, it in ipairs(sc.items) do out[i] = it.kind .. (it.to and ":" .. it.to or "") end
    return table.concat(out, " ")
  end
  check(
    "drawn: only with cells of a known size",
    tostring(face.fits(53, 44, size)) .. tostring(face.fits(53, 44, { w = 0, h = 0 })), "truefalse"
  )
  check("drawn: what you asked, and the reply", kinds(scene()), "you say:1 say:2 say:3")
  check("drawn: without line breaks in it", scene().items[1].text, "Go on")
  check(
    "drawn: replies before and after", kinds(scene({ turn = { earlier = true, later = true } })),
    "pill:earlier you say:1 say:2 say:3 pill:later"
  )
  check(
    "drawn: what you sent, where you sent it",
    kinds(scene({ said = { { text = "Do it", after = 2 } }, doing = { state = "working" } })),
    "you say:1 say:2 you say:3 working"
  )
  check("drawn: what it asks", kinds(scene({ asks = "Allow it?" })), "you say:1 say:2 say:3 asks")
  has(
    "drawn: no agents at all", scene({ sections = false, prompt = "", empty = "Start an agent" }).items[1].text,
    "Start an agent"
  )
  check(
    "drawn: the agents", kinds(scene({ agents = { at = 2, { title = "a", subtitle = "" }, { title = "b" } } })),
    "agent:1 agent:2"
  )
  check(
    "drawn: a long question is cut", #scene({ prompt = string.rep("a long question ", 60) }).items[1].text <= 403, true
  )
  local words = box.new(); words:insert("hello there")
  check(
    "drawn: the box is there on a computer", tostring(scene().field) .. tostring(scene({ compose = true }).field),
    "truefalse"
  )
  check(
    "drawn: and on a phone once it has something in it", tostring(scene({ compose = true, box = words }).field), "true"
  )
  check(
    "drawn: but not while that's being sent", tostring(scene({ compose = true, composing = true, box = words }).field),
    "false"
  )
  check(
    "drawn: a small pane has small type",
    face.scene(34, 12, { w = 34 * 8, h = 12 * 16 }, { box = words, colors = {} }).unit < 0.7, true
  )
  local field = {
    x = 100, y = 460, lh = 40, first = 1,
    lines = { { from = 1, to = 3, x = { 0, 20, 40, 60 } }, { from = 5, to = 6, x = { 0, 20, 40 } } },
  }
  local sc = { cw = 10, ch = 20 }
  local found = {}
  for i, at in ipairs({ { 11, 24 }, { 14, 24 }, { 40, 24 }, { 1, 26 }, { 13, 99 } }) do
    found[i] = face.place(field, sc, at[1], at[2])
  end
  check("drawn: a click finds its character", table.concat(found, " "), "0 2 3 4 5")
  local out_of_view = { x = 100, y = 460, lh = 40, first = 1, lines = { { from = 1, to = 3 }, { from = 5, to = 6 } } }
  check("drawn: and one in a line that isn't in view", type(face.place(out_of_view, sc, 14, 24)), "number")

  check("icons: the same place twice is the same one", #face.ICONS > 40 and face.ICONS[1], "")
  check("icons: to pick from", kinds(scene({ picking = { id = "block:x", name = "hako" } })), "note icons")
  check(
    "icons: with the box and the buttons out of the way",
    scene({ picking = { id = "block:x", name = "hako" } }).agents, true
  )
  do
    local real, dir = util.state_dir, os.tmpname()
    os.remove(dir)
    util.mkdir(dir)
    util.state_dir = function() return dir end
    check("icons: none by itself", util.icons()("b1", "api"), nil)
    util.setup_icons({ api = "server.rack" })
    check("icons: from setup, by name", util.icons()("b1", "api"), "server.rack")
    util.set_icon("b1", "api", "🦊")
    check("icons: a chosen one comes first", util.icons()("b1", "api"), "🦊")
    check("icons: under another name", util.icons()("b1", "api, again"), "🦊")
    check("icons: in another pane", util.icons()("b2", "api"), "🦊")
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
    local painter = require("roar.pane.painter").new({
      dir = dir,
      drawn = function(r) answers[#answers + 1] = r end,
      ahead = function(out) ahead[#ahead + 1] = out end,
      may_send = function() return may end,
    })
    local function draw(sc)
      local n = #answers
      painter:show(sc)
      for _ = 1, 200 do
        if #answers > n or painter.dead then break end
        painter:wait(0.05)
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
    check(
      "painter: everything can be tapped",
      tostring(
        tapped.panes
          and tapped.auto and tapped.prev and tapped.play and tapped.next and tapped.talk and tapped.box and tapped.go
      ) ~= "nil",
      true
    )
    check("painter: nothing to send yet", tapped.post, nil)
    local inside = true
    for _, x in ipairs(first.spots) do
      inside = inside and x.x >= 1 and x.y >= 1 and x.x + x.w <= 54 and x.y + x.h <= 45
    end
    check("painter: within the pane", inside, true)
    local typing = scene({ box = words, focus = true })
    typing.keep = 8e6 -- as for a phone
    typing = draw(typing)
    check(
      "painter: only the bottom is drawn again for what's typed",
      tostring(typing.out:find("p=1,") or typing.out:find("p=1000,")), "nil"
    )
    check("painter: what was drawn before isn't drawn again", select(2, draw(scene()).out:gsub("a=t,", "")), 0)
    local function resized(rows, more)
      local sc = scene(more)
      sc.rows, sc.keep = rows, 8e6
      return draw(sc).out
    end
    check(
      "painter: nor in another size, as with a keyboard over it",
      select(2, resized(27):gsub("a=t,", "")) + select(2, resized(44):gsub("a=t,", "")), 0
    )
    has("painter: they only move", resized(27), "a=d,d=a,")
    draw(scene())
    painter:again()
    has("painter: nor when they have to be put in place again", resized(44), "a=p,")
    resized(44, { pos = 3 })
    check("painter: one that isn't in view is kept for a phone", select(2, resized(44):gsub("a=t,", "")), 0)
    local gone = draw(scene({ pos = 1 })).out
    has("painter: on the computer itself it isn't", gone, "a=d,d=I,")
    painter:forget()
    has("painter: when the terminal has none any more, all of them", draw(scene()).out, "a=d,d=A")
    check("painter: now there's something to send", ids(typing).post ~= nil, true)
    check("painter: it says where each character is", typing.field and #typing.field.lines[1].x, 12)
    check(
      "painter: on a phone, a button for its text field",
      ids(draw(scene({ compose = true, touch = true }))).write ~= nil, true
    )
    check(
      "painter: talking",
      tostring(
        ids(
          draw(scene({ talk = { busy = true, state = "listening", seconds = 3, meter = "0369", text = "hi" } }))
        ).send ~= nil
      ),
      "true"
    )
    check(
      "painter: the agents", (ids(draw(scene({ agents = { { title = "🦊 fox", detail = "new" } } }))).pick or {}).to, 1
    )
    local grid = draw(scene({ picking = { id = "block:x", name = "hako" } }))
    local cells = 0
    for _, x in ipairs(grid.spots) do cells = cells + (x.id == "mark" and 1 or 0) end
    check("painter: a picture to tap for each icon in view", cells > 20 and cells <= #face.ICONS, true)
    check("painter: what another one left is gone", util.exists(dir .. "/99999-1.png"), false)

    -- What's likely to be wanted next, while there's nothing else to do.
    local function calm(seconds)
      for _ = 1, seconds * 20 do
        painter:wait(0.05)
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
    painter:soon(
      function() return { far({ agents = agents }), far({ picking = { id = "block:x", name = "one" } }) } end
    )
    draw(far())
    calm(1.5)
    check(
      "ahead: a device far away has them already", #ahead > 4 and select(2, table.concat(ahead):gsub("a=p,", "")), 0
    )
    check(
      "ahead: so a tap on the list sends nothing", select(2, draw(far({ agents = agents })).out:gsub("a=t,", "")), 0
    )
    check(
      "ahead: nor one on an icon",
      select(2, draw(far({ picking = { id = "block:x", name = "one" } })).out:gsub("a=t,", "")), 0
    )
    ahead, may = {}, false
    painter:soon(function() return { scene({ agents = { { title = "three" } } }) } end)
    draw(scene({ pos = 2 }))
    calm(1)
    local had = files()
    draw(scene({ agents = { { title = "three" } } }))
    check("ahead: with no device for them they're only drawn", tostring(#ahead) .. " " .. files() - had, "0 0")
    painter:forget()
    check(
      "ahead: a terminal that has none of them gets them as they were drawn",
      select(2, draw(scene({ agents = { { title = "three" } } })).out:gsub("a=t,", "")) > 2 and files() - had, 0
    )
    painter:soon(function()
      local broken = scene()
      broken.items = 5
      return { broken }
    end)
    draw(scene({ pos = 3 }))
    calm(0.5)
    check(
      "ahead: a guess that can't be drawn does no harm",
      tostring(painter.dead) .. select(2, draw(scene()).out:gsub("a=p,", "")),
      "nil" .. select(2, first.out:gsub("a=p,", ""))
    )
    check("painter: no trouble", painter.dead, nil)
    painter:stop()
    rex.after = after
    for _ = 1, 40 do
      if files() == 0 then break end
      rex.exec({ "sleep", "0.05" })
    end
    check("painter: it takes its files with it", files(), 0)

    -- It's told of each thing once.
    local told = {}
    painter.proc = { write = function(_, s) told[#told + 1] = s end }
    local a, b2, c = { kind = "p", text = "a" }, { kind = "p", text = "b" }, { kind = "p", text = "c" }
    local function tell(items)
      told = {}
      painter.waiting = { items = items, cols = 1 }
      painter:send()
      return (told[1] or ""):match('"items":(%[.-%]),"') or told[1] and "none" or "nothing"
    end
    painter:forget()
    check("painter: all of them at first", select(2, tell({ a, b2 }):gsub("kind", "")), 2)
    check("painter: nothing new", tell({ a, b2 }), "nothing")
    check("painter: only what's new, and where the others were", (tell({ a, b2, c }):gsub("{.-}", "new")), "[0,1,new]")
    local z = { kind = "p", text = "z" }
    check("painter: what came before", (tell({ z, a, b2, c }):gsub("{.-}", "new")), "[new,0,1,2]")
    check("painter: one less", tell({ a, b2, c }), "[1,2,3]")
    painter:forget()
    check("painter: all again when it knows none", select(2, tell({ a, b2, c }):gsub("kind", "")), 3)
    painter.proc = nil
    rex.exec({ "rm", "-r", dir })
  end
end
