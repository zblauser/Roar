-- What a press does, by the button's id. Most run one of Roar's actions as if the device at the
-- pane had asked for it, and don't wait for it: a tap shows at once.
--
-- pane.waits[id] is since when a button's action has been under way.

local util = require("roar.util")
local queue = require("roar.speech.queue")
local talk = require("roar.talk")
local face = require("roar.pane.face")
local attached = require("roar.pane.attached")

local CONNECTING = "Connecting the sound"

local Buttons = {}
Buttons.__index = Buttons

function Buttons.new(pane)
  return setmetatable({
    pane = pane,
    pressed = nil,    -- shown pressed until something changes
    pressed_at = nil,
    last = nil,       -- the one before
    last_at = nil,
    steps = 0,        -- how many presses on Next and Previous are still being seen to
  }, Buttons)
end

function Buttons:let_go()
  if self.pressed and os.time() - self.pressed_at >= 4 and not self.pane.waits[self.pressed] then self.pressed = nil end
end

-- The action of button `id` is over, and `r` is what it said.
function Buttons:done(id, r)
  local pane = self.pane
  pane.waits[id] = nil
  if id == "next" or id == "prev" or id == "go" then pane.reply.aim = nil end
  if r.open then pane:open_page(r.open) end
  if r.ok == false and not r.no_sound and not r.keyboard then pane:tell(tostring(r.error)) end
  if pane.note == CONNECTING then pane.note = nil end
  pane.view:count_again()
  if self.pressed == id and id ~= "play" then self.pressed = nil end
end

-- Run an action for button `id`. `done` is for more than done() does.
function Buttons:ask(id, action, args, done)
  self.pane.waits[id] = self.pane.ticks
  self.pane:act(action, args, done or function(r) self:done(id, r) end)
end

-- It's not usual that Play takes a while.
function Buttons:tick()
  local since = self.pane.waits.play
  if since and not self.pane.waits.dont and self.pane.ticks - since == 8 then self.pane:tell(CONNECTING) end
end

-- What's in the pane itself. These leave a list that's open as it is, and go first. One that
-- returns false isn't for that just now.

local here = {}

function here.edit(pane)
  pane.switcher.editing, pane.conversation.top = not pane.switcher.editing, nil
end

-- One in the list of agents.
function here.pick(pane, to)
  local switcher = pane.switcher
  if not switcher.editing then return switcher:pick(to) end
  local one = switcher.menu and switcher.menu[to]
  switcher.picking, pane.conversation.top = one and { id = one.id, name = one.title }, nil
end

-- One in the list at the side.
function here.agent(pane, to)
  local one = (pane.switcher.side or {})[to]
  pane.switcher:close()
  pane.conversation.top = nil
  if one then pane.switcher:switch(one) end
end

here["end"] = function(pane) pane.conversation.top = nil end
function here.copy(pane, to) pane.conversation:copy(to) end
function here.answer(pane, to) pane.conversation:answer(to) end
function here.open(pane, to) pane.conversation:toggle(to) end
function here.unshot(pane, to) table.remove(pane.box.pictures, to) end
function here.older(pane) pane.conversation:scroll(-1) end

function here.link(pane, to)
  if not to:find("^https?://") and not to:find("^mailto:") then return end
  if pane.devices.at.far or not util.mac then
    pane.devices:open_url(to)
  else
    rex.exec.start({ "open", to }, { detach = true, stdout = false, stderr = false })
  end
end

-- A picture, or a file. Far from here the window shows them; a phone opens a link by itself.
local function look(pane, kind, to)
  if not pane.devices.at.far and util.mac then
    pane.conversation:quick_look(kind, to)
  elseif kind == "shot" or pane.view.laid and pane.view.laid.chat then
    pane:act("roar_window")
  end
end
function here.shot(pane, to) look(pane, "shot", to) end
function here.file(pane, to) look(pane, "file", to) end

-- One of the pictures for a chat; and back from those, by the chat's own.
function here.mark(pane, to)
  if not pane.switcher.picking then return false end
  pane.switcher:use_icon(face.ICONS[to] or "")
end
function here.icon(pane)
  if not pane.switcher.picking then return false end
  pane.switcher.picking, pane.conversation.top = nil, nil
end

-- What's for the agent the pane is for. `self` is the Buttons.

local on = {}

for _, id in ipairs({ "send", "type", "keep", "cancel" }) do
  on[id] = function(self) -- while you talk
    local pane = self.pane
    pane:show()
    talk.order(id, id == "send" and pane:roomy() and attached.message(pane.box) or nil, pane:roomy() and pane.id or nil)
  end
end

function on.panes(self)
  self.pane.switcher:toggle()
  if self.pane.switcher.menu or not self.pane.waits.panes then self.pressed = nil end
end

function on.grow(self) self.pane.size:grow() end
function on.small(self) self.pane.size:shrink() end

function on.post(self)
  self.pane:post()
  self:done("post", {})
end

-- Read the reply that's only in this pane so far, from a section on.
local function begin(pane, at, done)
  local alone = pane.reply.alone
  queue.pause()
  pane:act("roar_read", { turn = alone and alone.turn and alone.turn.id }, function(r)
    if not r.ok or at == r.start then return done(r) end
    pane:act("roar_sections", { section = at }, function() done(r) end)
  end)
end

function on.play(self)
  local pane = self.pane
  if queue.playing() then
    pane.conversation:pause() -- whichever pane and device that's on
    return self:done("play", {})
  end
  local function done(r)
    local dont = pane.waits.dont
    pane.waits.dont = nil
    if dont and r.ok then queue.pause(true) end
    self:done("play", r)
    if r.no_sound and not dont then pane:command("roar_read") end
  end
  pane.waits.play, pane.conversation.top = pane.ticks, nil
  if pane.reply.alone then begin(pane, pane.reply.alone.pos, done) else self:ask("play", "roar_read", nil, done) end
end

-- The new reply that waits.
function on.fresh(self)
  queue.pause()
  self:ask("fresh", "roar_read_reply")
end

-- Another reply. When the queue has another pane's, it's only shown here.
local function turn(self, id)
  local pane, alone = self.pane, self.pane.reply.alone
  local look_only = alone and { turn = alone.turn.id, look = true }
  self:ask(id, "roar_" .. id, look_only or { show = true }, function(r)
    if look_only and r.sections then
      pane.reply:keep(r)
      r = {}
    end
    if r.ok ~= false then pane.conversation.top = nil end
    self:done(id, r)
  end)
end
function on.earlier(self) turn(self, "earlier") end
function on.later(self) turn(self, "later") end

local function step(self, id)
  local pane, reply = self.pane, self.pane.reply
  local by, alone = id == "next" and 1 or -1, reply.alone
  if alone and not queue.playing() then
    -- On from the last section of a reply that's only shown here, or back from its first.
    if alone.turn and id == "prev" and alone.pos <= 1 then return turn(self, "earlier") end
    if alone.turn and id == "next" and alone.pos >= #alone and alone.turn.later then return turn(self, "later") end
    alone.pos, pane.conversation.top = math.max(1, math.min(#alone, alone.pos + by)), nil
    return self:done(id, {})
  end
  local status = queue.status()
  local goal = (reply.aim or math.min(status.pos, status.count)) + by
  if status.block == pane.target and goal >= 1 and goal <= status.count then
    reply.aim, pane.conversation.top = goal, nil
  end
  self.steps = self.steps + 1
  self:ask(id, "roar_" .. id, nil, function(r)
    self.steps = self.steps - 1
    local further = self.steps > 0 and reply.aim
    self:done(id, r)
    reply.aim = further or nil
  end)
end
function on.next(self) step(self, "next") end
function on.prev(self) step(self, "prev") end

-- Read from this message on.
function on.hear(self, to)
  self.pane.conversation.top = nil
  self:ask("hear", "roar_read", { part = to })
end

-- Go to this section.
function on.go(self, to)
  local pane = self.pane
  pane.conversation.top, pane.reply.aim = nil, to
  if pane.reply.alone then
    pane.waits.go = pane.ticks
    return begin(pane, to, function(r) self:done("go", r) end)
  end
  self:ask("go", "roar_sections", { section = to }, function(r)
    if r.ok and not queue.playing() then self:ask("go", "roar_read") else self:done("go", r) end
  end)
end

function on.window(self) self:ask("window", "roar_read", { window = true }) end
function on.auto(self) self:ask("auto", "roar_auto") end

function on.talk(self)
  local pane = self.pane
  self:ask("talk", "roar_talk", { typing = pane:roomy() }, function(r)
    if r.keyboard and pane:roomy() then
      pane:tell("Tap the box, then your keyboard's microphone")
      r = {}
    elseif r.keyboard then
      pane:command("roar_talk", { "keyboard=true" })
    end
    self:done("talk", r)
  end)
end

-- Open the pictures to pick one from for this chat.
local function choose_icon(pane)
  pane.switcher.picking = { id = pane.target, name = pane.switcher.name }
  pane.conversation.top, pane.focus = nil, false
end

-- `off` is a button that's shown but can't be used yet, and `to` which one of several it is.
function Buttons:press(id, off, to)
  local pane, waits, switcher = self.pane, self.pane.waits, self.pane.switcher
  -- A click moves the keyboard to this pane. The strip hands it back first of all, so it's lit up
  -- no longer than it has to be; the voice pane keeps it, for its box.
  if not pane:roomy() and not pane.own then
    rex.call("session.focus_block", { session_id = pane.session, block_id = pane.home })
  end
  -- Send is where Talk is: a double click on either does it once.
  if off or id == "talk" and self.last == "send" and os.time() - self.last_at <= 1 then return end
  self.last, self.last_at = id, os.time()

  if id == "card_yes" or id == "card_no" then
    local card = pane.card
    pane.card = nil
    id = card and card.answer(id == "card_yes")
    if not id then return pane:show() end
  end
  if here[id] and here[id](pane, to) ~= false then return pane:show() end

  if switcher.menu and id ~= "panes" then switcher.menu, pane.conversation.top = nil, nil end
  if not pane.target and id ~= "panes" then
    pane:tell("No agent is running")
    return pane:show()
  end
  if id == "icon" then
    choose_icon(pane)
    return pane:show()
  end
  if id ~= "panes" then switcher.picking, switcher.editing = nil, false end
  if id == "play" and waits.play then -- it's only starting: then it stops as soon as it has
    waits.dont = not waits.dont or nil
    if waits.dont then queue.pause() end
    return pane:show()
  end
  if waits[id] and id ~= "panes" and id ~= "next" and id ~= "prev" then return end -- it's under way
  self.pressed, self.pressed_at = id, os.time()
  if on[id] then on[id](self, to) end
  pane:show()
end

return Buttons
