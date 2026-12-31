-- The pane drawn as pictures: paint.js makes them, and this gets them to the terminal.
--
-- Pictures stay in a terminal, so what's sent is only what changed, and a phone that was away
-- has them still when it's back. The work here is knowing when that's so: a device that's
-- loading its terminals would get all of them again, uncompressed, and one whose connection
-- dropped may have missed some.

local util = require("roar.util")
local face = require("roar.pane.face")
local painters = require("roar.pane.painter")
local terminal = require("roar.pane.terminal")

local SECOND = 5             -- ticks of the pane's clock
local WHOLE = 8              -- ticks without output before a connection dropped, so none was lost
local KEPT = 90 * SECOND     -- for how long they're kept for a device that's lost
local THIN = 60 * SECOND     -- out of view for that long, only what was in view stays
local SLOW = 5 * SECOND      -- without a picture by then the pane is made of text

local Pictures = {}
Pictures.__index = Pictures

function Pictures.new(pane)
  return setmetatable({
    pane = pane,
    painter = nil,     -- paint.js, see painter.lua
    -- What's in the terminal now, or false:
    --   cols, rows   how big it is
    --   on           the device it was drawn for, when that isn't this Mac
    --   whole        that device was lost, and has all of it
    --   since, left  since when it's lost, or has gone to another tab
    painted = false,
    begun = nil,       -- since when there's been something to draw, in ticks
    held = {},         -- what was drawn while the device was loading
    guessed = nil,     -- what the guesses at the next tap depend on, as it was last
    linked = false,    -- there's a link in the cells under them
    tapped_at = nil,   -- when a tap came, and when a device did: for the log
    came_at = nil,
  }, Pictures)
end

-- Is the pane drawn with pictures, as soon as a device has it in view? Not on a phone, unless
-- the settings say so: each row you scroll would be a new picture on its way there.
function Pictures:possible()
  local pane = self.pane
  local at = pane.devices.at
  if pane.look == "text" or not util.mac or self.painter and self.painter.dead then return false end
  if at.touch and at.far and pane.look ~= "drawn" then return false end
  return pane:roomy() and face.fits(pane.cols, pane.rows, pane.pixels)
end

function Pictures:drawable()
  return self.pane.seen and self:possible() and not self.pane.sound:covers()
end

-- Are there some, of this size, on this device, on one that isn't here, on any but this Mac?
function Pictures:fit(cols, rows) return self.painted and self.painted.cols == cols and self.painted.rows == rows end
function Pictures:are_on(id) return self.painted and self.painted.on == id end
function Pictures:are_on_another(id) return self:are_far() and self.painted.on ~= id end
function Pictures:are_far() return self.painted and self.painted.on ~= nil end

-- Are they a phone's that isn't here just now, with nobody else looking? Then nothing at all is
-- written.
function Pictures:kept()
  local devices = self.pane.devices
  return self:are_on_another(devices.at.id) and (not devices.at.id or devices:untouched())
end

-- Are they those of a device that's lost, and may be back with all of them?
function Pictures:dropped()
  local painted, devices = self.painted, self.pane.devices
  if not (painted and painted.whole and devices.state[painted.on] == "lost") then return false end
  if self.pane.ticks - painted.since >= KEPT then return false end
  local id = devices.at.id
  return not id or id == painted.on or devices:untouched()
end

-- A phone that has gone to another tab, or to the list, keeps its terminals for as long as it's
-- connected. So they stay, and when it's back it's all there at once.
function Pictures:stay()
  local painted, devices = self.painted, self.pane.devices
  return painted and painted.on ~= nil and devices.state[painted.on] == "connected" and self.pane:roomy()
    and not devices:is_loading()
end

function Pictures:connection_dropped(id)
  if not self:are_on(id) then return end
  self.painted.whole, self.painted.since = self.pane.ticks - self.pane.wrote_at >= WHOLE, self.pane.ticks
end

-- A device has connected. Returns true when it was only lost and has them still. Otherwise
-- they're taken away at once, before they get to it.
function Pictures:returned(id, label, was_lost)
  local painted = self.painted
  if was_lost and self:are_on(id) and painted.whole then
    local away = (self.pane.ticks - painted.since) / SECOND
    util.log("info", string.format("voice pane: %s is back after %.0f s, and has its pictures", label or "it", away))
    return true
  end
  if painted then
    painted.whole = nil
    self.pane:put(face.CLEAR)
  end
  return false
end

-- Go on with what was drawn while a device was loading.
function Pictures:catch_up()
  local all = self.held
  self.held = {}
  for _, write in ipairs(all) do write() end
  self.pane:show()
end

function Pictures:hold(write) self.held[#self.held + 1] = write end

-- They're no longer in the terminal, or never got there.
function Pictures:forget()
  if self.painter then self.painter:forget() end
end

-- Take them away: gives what to write for that.
function Pictures:clear()
  self.painted, self.begun, self.held = false, nil, {}
  self:forget()
  util.log("info", "voice pane: pictures put away, " .. self:why())
  return face.CLEAR
end

function Pictures:why()
  local pane = self.pane
  if not self:possible() then return string.format("at %dx%d", pane.cols, pane.rows) end
  return pane.sound:covers() and "connecting the sound" or pane.devices:is_loading() and "a device is loading it"
    or not pane.devices.at.id and "no device has it" or "nobody at the Mac"
end

-- They have to be put in their places once more.
function Pictures:again()
  if self.painter then self.painter:again() end
end

-- How many bytes a second are sent ahead.
function Pictures:set_pace(pace)
  if self.painter then self.painter.pace = pace end
end

-- The device has gone to another tab.
function Pictures:out_of_view()
  self.painted.left = self.painted.left or self.pane.ticks
  if self.pane.ticks - self.painted.left >= THIN then self.painter:thin() end
end

function Pictures:in_view()
  if self.painted then self.painted.left = nil end
end

-- Has it taken too long for the first one?
function Pictures:late()
  return self.begun ~= nil and self.pane.ticks - self.begun >= SLOW
end

function Pictures:rest()
  if self.painter then self.painter:rest(not self.painted) end
end

-- Drawing -------------------------------------------------------------------------

-- What paint.js draws ahead goes to the terminal too.
local function send_ahead(self, out)
  if self:dropped() then return self:hold(function() self.pane:put(out) end) end
  if not (self.painted and (self:drawable() or self:stay())) then return self:forget() end
  self.pane:put(out)
end

function Pictures:get_painter()
  if not self.painter then
    self.painter = painters.new({
      dir = util.state_dir("face"),
      drawn = function(answer, scene) self:paint(answer, scene) end,
      ahead = function(out) send_ahead(self, out) end,
      may_send = function()
        return self.painted and self.pane.devices.at.far and self:drawable() and not self.pane.devices:is_loading()
      end,
    })
  end
  return self.painter
end

-- Have it running before there's something to draw, since that takes a moment.
function Pictures:prepare() self:get_painter():start() end

-- What the pane may look like after the next tap, the likeliest first. On a weak signal the
-- icons are only drawn, and sent once they're wanted.
local function guesses(self, state)
  local pane, switcher = self.pane, self.pane.switcher
  local menu = switcher.menu
  local quick = self.painter.pace > painters.PACE
  local all = {}
  local function add(agents, editing, picking)
    local s = {}
    for k, v in pairs(state) do s[k] = v end
    s.agents, s.editing, s.picking = agents, editing, picking
    s.top, s.note, s.pressed, s.url, s.elsewhere, s.focus = nil, nil, nil, nil, false, false
    s = face.scene(pane.cols, pane.rows, pane.pixels, s)
    s.file = (editing or picking) and not (quick or switcher.editing) or nil
    all[#all + 1] = s
  end
  if switcher.picking or state.talk or not pane.target then return all end
  local list = menu or not state.list and switcher:has_known() and switcher:items() or nil
  if menu then add(list, not switcher.editing) elseif list then add(list, false) end
  local one = menu and menu[menu.at or 1] or { id = pane.target, title = state.name }
  add(menu, menu ~= nil, { id = one.id, name = one.title })
  if list and not menu then add(list, true) end
  return all
end

-- Have `state` drawn. Returns true once there's a picture in the terminal.
function Pictures:draw(state)
  local pane, switcher = self.pane, self.pane.switcher
  local at = pane.devices.at
  state.theme, state.light, state.touch, state.far = pane.view.theme or nil, pane.view.light, at.touch, at.far
  self.begun = self.begun or pane.ticks
  local depends = ""
  for _, v in ipairs({
    switcher.known or 0, switcher.menu or 0, switcher.editing, switcher.picking or 0, state.talk ~= nil,
    pane.target or 0, state.name, pane.cols, pane.rows,
  }) do depends = depends .. tostring(v) .. " " end
  local painter = self:get_painter()
  if depends ~= self.guessed then
    self.guessed = depends
    painter:soon(function() return guesses(self, state) end)
  end
  painter:show(face.scene(pane.cols, pane.rows, pane.pixels, state))
  return self.painted
end

-- A link can't be a picture, so the button for it has the link in the cells under it.
local function with_link(self, out, scene, spots)
  local pane = self.pane
  if not scene.url then
    if not self.linked then return out end
    self.linked = false
    return "\27[H\27[2J" .. out
  end
  local y = pane.rows
  for _, spot in ipairs(spots) do
    if spot.id == "url" then y = spot.y end
  end
  for row = y, pane.rows do
    out = out .. string.format("\27[%d;1H\27]8;;%s\27\\%s\27]8;;\27\\", row, scene.url, string.rep(" ", pane.cols))
  end
  self.linked = true
  return out
end

local function log_times(self)
  local now = self.pane.clock
  if self.tapped_at then
    util.log("info", string.format("voice pane: drawn %.0f ms after that", (now() - self.tapped_at) * 1000))
  end
  if self.came_at then
    local name = self.pane.devices.at.name or "it"
    util.log("info", string.format("voice pane: drawn %.0f ms after %s came", (now() - self.came_at) * 1000, name))
  end
  self.tapped_at, self.came_at = nil, nil
end

-- `scene` has been drawn: `answer` is what paint.js says.
function Pictures:paint(answer, scene)
  local pane = self.pane
  if self:dropped() or pane.devices:is_loading() and self:drawable() then
    return self:hold(function() self:paint(answer, scene) end)
  end
  if not (self:drawable() or self:stay()) then
    self.held = {}
    return self:forget()
  end
  -- With another size by now the pictures are still good, though not their places.
  if pane.size.dip or scene.cols ~= pane.cols or scene.rows ~= pane.rows then
    for picture in answer.out:gmatch("\27_Ga=[td][^\27]*\27\\") do pane:put(picture) end
    return self:again()
  end

  if answer.moved then pane.conversation:moved(answer.moved) end
  if answer.wants then pane.conversation:get_pictures(answer.wants) end
  local field = answer.field
  pane.view:drawn(answer.spots, {
    from = answer.from, height = answer.height, view = answer.view, chat = scene.chat, side = scene.side,
    box = { lines = (field or {}).lines },
    place = function(x, y) return field and face.place(field, scene, x, y) or #pane.box.chars end,
  })
  local out = answer.out
  if not self.painted then out = "\27[0m\27[H\27[2J" .. out end
  out = with_link(self, out, scene, answer.spots)
  self.painted = { cols = pane.cols, rows = pane.rows, on = pane.devices.at.far and pane.devices.at.id or nil }
  log_times(self)

  -- The cursor is a picture too. The terminal's own is where that is, for a phone that keeps it
  -- in view.
  local place = ""
  if field and scene.focus then
    place = string.format("\27[%d;%dH", math.min(pane.rows, math.floor(field.y / scene.ch) + 2), 3)
  end
  if out == "" and place == "" then return end
  pane:put(terminal.BEGIN, out, place, terminal.END)
end

return Pictures
