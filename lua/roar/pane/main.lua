-- The voice pane, and the strip of buttons. One program is both:
--
--   rex do main.lua --all script=pane session=ID [block=ID] [own=true] [look=text|drawn]
--
-- With own=true it's the voice pane, which has it all, for all your agents: the conversation,
-- the player, a box to type in and the list of agents. It belongs to no other pane, so it can be
-- anywhere. Without, it's a strip along the bottom of a tab. Made taller, that's the voice pane too.
--
-- Nothing in here waits for an answer from Rex, so a tap shows at once whatever else is going
-- on. What takes a while is done by helpers (see later.lua).
--
-- It's split by what there is to look after. Each part keeps its own state, and finds the others
-- through the pane:
--
--   devices        who has the pane in view, and how they're connected
--   sound          Rex Speaker on a phone
--   keyboard       a phone's on-screen keyboard
--   switcher       the agent the pane is for, and the list of the others
--   reply          what's being read, and what's new
--   conversation   the agent's log: layout, pictures, menus, scrolling
--   size           how big the pane is
--   view           puts it all together, as text or, with pictures, drawn by paint.js
--   buttons        what a press does
--   input          what's typed, clicked and scrolled

local util = require("roar.util")
local later = require("roar.pane.later")
local board = require("roar.pane.board")
local box = require("roar.pane.box")
local attached = require("roar.pane.attached")
local terminal = require("roar.pane.terminal")
local renew = require("roar.pane.renew")

local TICK = 0.2 -- seconds
local SECOND = 5 -- ticks

local Pane = {}
Pane.__index = Pane

function Pane.new(args)
  local pane = setmetatable({
    id = os.getenv("REX_BLOCK"),
    session = args.session,
    own = args.own,
    look = args.look,
    opts = args,
    home = args.block,                -- the pane you were last in
    target = args.block,              -- the one this works, and its session
    target_session = args.session,
    cols = 0, rows = 0,
    pixels = { w = 0, h = 0 },
    ticks = 0,                        -- since it began
    clock = (rex.time or {}).monotonic,
    settled = false,                  -- the terminal's size is known
    seen = false,                     -- a device has it in view
    box = box.new(),                -- what's being typed
    focus = false,                    -- and that's where you type now
    note = nil, note_at = nil,        -- a few words about what didn't work
    card = nil,                       -- a question to you: { text =, yes =, no =, answer = function }
    waits = {},                       -- [button] = since when its action has been under way
    wrote_at = -100,                  -- when something was last written to the terminal
    work = later.new(),               -- runs Roar's own actions
    hand = later.new(args.session),   -- has the device do something
  }, Pane)
  for _, part in ipairs({
    "devices", "sound", "keyboard", "switcher", "reply", "conversation", "size", "pictures", "view", "buttons", "input",
  }) do pane[part] = require("roar.pane." .. part).new(pane) end
  return pane
end

-- Is there room for more than the strip?
function Pane:roomy() return board.fits(self.cols, self.rows) end

function Pane:show() self.view:show() end

function Pane:tell(text) self.note, self.note_at = text, os.time() end

function Pane:put(...)
  io.write(...)
  io.flush()
  self.wrote_at = self.ticks
end

-- This pane's tab, as session.view has it, and its layer.
function Pane:tab()
  local view = rex.call("session.view", { session_id = self.session })
  for _, window in ipairs((view and view.windows) or {}) do
    for _, layer in ipairs(window.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == self.id then return window, layer end
      end
    end
  end
end

-- Run one of Roar's actions as if the device at the pane had asked for it. `done` gets what it says.
function Pane:act(action, more, done)
  local args = {
    block = self.target, session = self.target_session, at = self.session,
    client = self.devices:owner(), buttons = true, from = self.id,
  }
  if action == "roar_read" or action == "roar_talk" then args.wait = self.sound:patience() end
  for k, v in pairs(more or {}) do args[k] = v end
  action, args = util.order(action, args)
  self.work:ask("invoke", action, args, function(r, err)
    if done then done(r or { ok = false, error = tostring(err) }) end
    self:show()
  end)
end

-- The same as a command, for an action that shows a message or a text box: those need one.
function Pane:command(action, args, hear)
  local by, more = util.order(action, {})
  local argv = {
    util.rex_bin(), "--timeout", "1h", "do", "--json", by, "-s", self.target_session, "-b", self.target,
    "at=" .. self.session,
  }
  if more.run then argv[#argv + 1] = "run=" .. more.run end
  for _, a in ipairs(args or {}) do argv[#argv + 1] = a end
  local client = self.devices:owner()
  if client then argv[#argv + 1] = "client=" .. client end
  return rex.exec.start(argv, { detach = true, stdout = hear or false, stderr = false })
end

-- Have the device show the window, which has the sound there. Without Remote Control in its
-- settings Rex doesn't do that by itself, and there's a link to tap.
function Pane:open_page(address)
  self.devices:open_url(address, function(r)
    if r then return end
    self.view.url, self.view.url_at = address, os.time()
    self:show()
  end)
end

-- Type what's in the box into the agent's pane.
function Pane:post()
  local text = attached.message(self.box)
  if text == "" then return end
  if not self.target then return self:tell("No agent is running") end
  local ok, err = util.type_into(self.target, self.target_session, text, true)
  if not ok then return self:tell(err) end
  self.box:clear()
  if self.reply.older then -- it isn't about that one
    self.reply:get_ready { newest = true }
    self:show()
  end
  self.reply:sent(text)
end

-- Tell that this pane works, for actions/open.lua.
function Pane:beat()
  local path, now = util.state_dir() .. "/bars.json", os.time()
  local all = { [self.id] = now }
  for id, at in pairs(util.read_json(path) or {}) do
    if now - at < 60 and id ~= self.id then all[id] = at end
  end
  util.swap_json(path, all)
end

-- Events --------------------------------------------------------------------------

function Pane:on_owner_changed(ev)
  local devices, sound = self.devices, self.sound
  if ev.block_id and ev.block_id ~= self.id then
    if ev.session_id == self.session then sound:owner_changed(ev) end
    return
  end
  devices:owner_changed(ev)
  if self.clock and ev.owner and not self.pictures.painted then self.pictures.came_at = self.clock() end
  if ev.owner and not devices.same(ev.owner, ev.previous) then
    sound:arrived(ev.owner)
    sound:connect()
  end
  self.keyboard:mind()
  if devices:current().id then -- so the first tap doesn't wait for these
    devices:measure(devices.at.id)
    self.work:start()
    if devices.at.far then self.hand:start() end
    if self:roomy() then self.switcher:refresh() end
  end
  self:show()
end

function Pane:on_block_closed(ev)
  self.switcher.others[ev.block_id], self.sound.holds[ev.block_id] = nil, nil
  if ev.block_id == self.target then
    self.switcher:target_closed()
    self:show()
  end
end

function Pane:listen()
  rex.on("session_view_changed", function(ctx)
    if ctx.session_id == self.session then self.switcher:follow() end
  end)
  rex.on("terminal.program_status_changed", function(_, ev)
    if ev.block_id ~= self.target then
      self.switcher:heard_from(ev.block_id, (ev.record or {}).state)
    elseif self:roomy() then
      self.switcher:look_at_program()
    end
  end)
  rex.on("block_owner_changed", function(_, ev) self:on_owner_changed(ev) end)
  rex.on("block_closed", function(_, ev) self:on_block_closed(ev) end)
  rex.on("client_left", function(_, ev) self.devices:left(ev.client_id or (ev.client or {}).client_id or "") end)
  local function changed(_, ev) self.devices:changed(ev.client or {}) end
  rex.on("client_joined", changed)
  rex.on("client_changed", changed)
end

-- Time ----------------------------------------------------------------------------

function Pane:tick()
  self.input.wait()
  self.ticks = self.ticks + 1
  self.sound:connect()
  self.reply:keep_up()
  if next(self.devices.loading) and not self.devices:is_loading() then self.pictures:catch_up() end
  self.size:tick()
  self.switcher:tick()
  self.buttons:tick()
  if self.view:is_lively() then self:show() end
end

function Pane:each_second()
  if self.input:is_over() then rex.stop(0) end
  self.size:settle()
  self.devices:each_second()
  -- An agent that doesn't tell Rex what it does is asked, in case it's done.
  local switcher = self.switcher
  if self:roomy() and switcher.doing and not switcher.doing.app and os.time() - switcher.asked_at >= 3 then
    switcher:look_at_program()
  end
end

function Pane:each_five_seconds()
  local switcher, touched = self.switcher, self.ticks - self.keyboard.touched
  if not self.input.sizes and not self.pictures:dropped() then self:put(terminal.ASK_SIZE) end
  self:beat()
  self.pictures:rest()
  -- While you're at it on a phone, the list is kept as it is now, so it's right when you open it.
  local at_it = touched > 3 * SECOND and touched < 300 * SECOND
  if self.devices.at.far and self.seen and self:roomy() and at_it and self.ticks - switcher.listed_at > 40 * SECOND then
    switcher:refresh()
  end
  self.work:rest()
  self.hand:rest()
  self.sound.worker:rest()
  self.renew() -- before the next question goes out: it waits until there's none
  -- A session that closes takes its panes with it.
  if self.own and (self.seen or self.ticks % 75 < 25) and not (self.target and util.session_of(self.target)) then
    switcher:target_closed()
    self:show()
  end
end

local M = {}

function M.run(args)
  local pane = Pane.new(args)
  local renewed = renew.restore(pane)
  pane.renew = renew.new(pane)
  pane.input:start()
  pane:beat()
  pane:put(terminal.OPEN)
  rex.call("session.attach", { session_id = pane.session })

  pane:listen()
  pane.sound:start(renewed)
  pane.devices:start()
  if pane.own then pane.keyboard:mind() end
  rex.every(TICK, function() pane:tick() end)
  rex.every(0.5, function() pane:show() end)
  rex.every(1, function() pane:each_second() end)
  rex.every(5, function() pane:each_five_seconds() end)

  pane.switcher:follow()
  if pane.own and not pane.target then pane.switcher:target_closed() end
  if pane.own and util.mac and pane.look ~= "text" and pane.devices:current().id then
    pane.pictures:prepare()
    pane.devices:measure(pane.devices.at.id)
  end
  pane:put(terminal.ASK_SIZE)
  pane:show()
end

return M
