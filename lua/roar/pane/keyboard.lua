-- A phone's on-screen keyboard, and Rex's own text field there.
--
-- A tap anywhere in a terminal brings up a phone's keyboard, which covers half of the pane. So
-- it's sent away again, unless you tapped the box. Rex has a setting that stops it from coming,
-- Open Keyboard Manually. That's yours, and for all of its panes, so it's only used once you've
-- said you want that here, and only while the device has this pane in view.

local util = require("roar.util")

local SECOND = 5 -- ticks of the pane's clock
local HIDE = "client.keyboard.hide"
local MANUALLY = "client.setting.keyboard.on_screen.open_manually"
local COMPOSER = "client.composer.open"

local Keyboard = {}
Keyboard.__index = Keyboard

function Keyboard.new(pane)
  return setmetatable({
    pane = pane,
    composing = false, -- the phone's own text field is open, as far as is known
    touched = -100,    -- when a finger last was here, in ticks
    refused = false,   -- the device doesn't let it be hidden, and you've been told
    hiding = false,    -- true while that's under way, "again" to do it once more after
    minded = nil,      -- the device whose keyboard stays closed by itself: { id =, name =, done = }
    raised = 0,        -- how many taps have brought it up
  }, Keyboard)
end

-- A phone has a text field of its own to write in, with autocorrect, dictation and photos. So
-- there it's a button that opens that, and no box.
function Keyboard:composes()
  local at = self.pane.devices:current(true)
  return at.touch and at.can[COMPOSER] and not at.no_field or false
end

-- Open that. If the device won't, there's the box.
function Keyboard:compose()
  local pane = self.pane
  if not pane.switcher.picking then pane.switcher.menu = nil end
  self.composing = true
  pane.devices:perform(COMPOSER, function()
    pane.devices.at.no_field, self.composing, pane.focus = true, false, true
    pane:tell("Remote Control in Settings brings a text field")
  end)
  pane:show()
end

local function hide_now(self)
  if self.refused or self.pane.focus or self.composing or self.minded and self.minded.done then return end
  if self.hiding then
    self.hiding = "again" -- over a slow network the first may have been too early
    return
  end
  self.hiding = true
  self.pane.devices:perform(HIDE, function()
    self.refused = true
    self.pane:tell("Remote Control in Settings hides the keyboard")
  end, function()
    local again = self.hiding == "again"
    self.hiding = false
    if again then hide_now(self) end
  end)
end

function Keyboard:hide()
  local at = self.pane.devices:current()
  if not (at.touch and at.can[HIDE]) then return end
  hide_now(self)
  rex.after(0.5, function() hide_now(self) end) -- in case it was still on its way
end

-- Turn Rex's setting on or off on a device. When this script is gone, `hand` turns it off (see
-- later.lua), and when the device was, that's done the next time it's there: see give_back().
local function set_manual(self, client, name, on, done)
  local pane = self.pane
  local function args(value)
    return {
      client_id = client, action = MANUALLY, args = { value = value }, session_id = pane.session, timeout_ms = 3000,
    }
  end
  if on then
    util.note_device(name, { manual = "yes" })
    pane.hand:will("client.perform", args(false))
  end
  local now = args(on)
  now.block_id = pane.id
  pane.hand:ask("call", "client.perform", now, function(r, err)
    if r and not on then util.note_device(name, { manual = "no" }) end
    if not r then util.log("info", "voice pane: the keyboard's setting: " .. tostring(err)) end
    if done then done(r ~= nil, err) end
  end)
end

-- Keep it closed on the device at the pane, if that's wanted there, and no longer on another.
function Keyboard:mind(done)
  local pane = self.pane
  local at = pane.devices:current(true)
  local wanted = pane.own and at.touch and at.can[MANUALLY] and util.device(at.name).keyboard == "yes"
  local minded = self.minded
  if minded and not (wanted and minded.id == at.id) then
    pane.hand:will()
    if pane.devices.state[minded.id] ~= "lost" then set_manual(self, minded.id, minded.name, false) end
    self.minded = nil
  end
  if not wanted or self.minded then return end
  local this = { id = at.id, name = at.name }
  self.minded = this
  set_manual(self, at.id, at.name, true, function(fine, err)
    this.done = fine
    if done then done(fine, err) end
  end)
end

-- A device that's back, and not here, may still have the setting on.
function Keyboard:give_back(client, name)
  if util.device(name).manual ~= "yes" then return end
  rex.after(3, function()
    local here = self.minded and self.minded.name == name
    if self.pane.devices.state[client] == "connected" and util.device(name).manual == "yes" and not here then
      set_manual(self, client, name, false)
    end
  end)
end

-- Would you rather have it stay closed here?
local function ask(self)
  local pane = self.pane
  local at = pane.devices:current(true)
  local said = util.device(at.name).keyboard
  if pane.card or self.refused or said == "yes" or said == "no" then return end
  if not (pane.own and at.can[MANUALLY]) then
    if not pane.note then pane:tell("Rex Settings, Keyboard: Open keyboard manually") end
    return
  end
  local function minded(fine, err)
    if fine then
      pane:tell("Done. The keyboard button still opens it")
    else
      util.note_device(at.name, { keyboard = "", manual = "no" }) -- so it can be asked again
      self.minded, self.refused = nil, true
      pane.hand:will()
      local refused = tostring(err):find("refused", 1, true)
      pane:tell(refused and "Remote Control in Settings allows that" or "The phone didn't answer")
    end
    hide_now(self)
    pane:show()
  end
  pane.card = {
    text = "Each tap here opens the keyboard. Keep it closed in this pane?",
    yes = "Keep it closed",
    no = "No",
    answer = function(yes)
      util.note_device(at.name, { keyboard = yes and "yes" or "no" })
      if yes then self:mind(minded) end
    end,
  }
end

-- The pane got lower. Right after a tap that's the keyboard, which goes away again within half a
-- second. Returns true when the pane should stay as it was for that moment, or everything in it
-- would go up and down with every tap. One that stays up longer is one you want.
function Keyboard:came_up()
  local pane = self.pane
  local at = pane.devices:current(true)
  if pane.ticks - self.touched > 2 * SECOND or pane.focus or self.composing or not at.touch then return false end
  self.raised = self.raised + 1
  util.log("info", "voice pane: a tap brought up the keyboard")
  hide_now(self)
  if self.raised >= 2 then ask(self) end
  return pane.devices.at.can[HIDE] and not self.refused
end

return Keyboard
