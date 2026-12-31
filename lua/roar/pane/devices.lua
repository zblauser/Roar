-- The devices connected to Rex, and which of them has this pane in view.
--
-- Rex shows a pane on several devices, and the one that last touched it owns it: that one is
-- `current()`. A phone also comes and goes. When its connection drops it is "lost" for up to a
-- minute, and if it's back by then Rex goes on where its terminals were. Otherwise it loads
-- them all anew.

local util = require("roar.util")
local queue = require("roar.speech.queue")
local painters = require("roar.pane.painter")

local SECOND = 5              -- ticks of the pane's clock
local LOAD = 3 * SECOND       -- how long a device takes to load its terminals, if it doesn't answer
local AWAY = 600              -- seconds after which nobody is at a Mac that's untouched

local Devices = {}
Devices.__index = Devices

function Devices.new(pane)
  return setmetatable({
    pane = pane,
    at = {},      -- the one at the pane: { id =, name =, touch =, far =, can = { [action] = true }, seen = }
    state = {},   -- [client] = "connected" or "lost"
    loading = {}, -- [client] = { since =, till = } while it loads its terminals
    joined = {},  -- [client] = since when it's connected, in ticks
    idle = 0,     -- for how many seconds this Mac has been untouched
  }, Devices)
end

-- Are these two the same client? Rex writes them with and without a prefix.
function Devices.same(a, b)
  return a ~= nil and b ~= nil and a:match("[%x%-]+$") == b:match("[%x%-]+$")
end

-- A client that shows Rex on another computer, a phone or a tablet.
local function is_far_app(client)
  return (client.info or {}).kind == "app" and (client.principal or {}).transport ~= "unix"
end

-- The client that owns this pane, or nil.
function Devices:owner()
  local r = rex.call("session.list_blocks", { session_id = self.pane.session })
  for _, b in ipairs((r and r.blocks) or {}) do
    if b.block_id == self.pane.id and type(b.owner) == "string" and not b.owner:find("^client:[0-]+$") then
      return b.owner
    end
  end
end

-- The device at the pane and what it can be asked to do. With `recent`, what was known two
-- seconds ago will do, or ten with nobody here.
function Devices:current(recent)
  local at, ticks = self.at, self.pane.ticks
  if recent and at.seen and ticks - at.seen < (at.id and 2 or 10) * SECOND then return at end
  local id = self:owner()
  if id ~= at.id then
    local r = id and rex.call("client.inspect", { client_id = id }) or {}
    local client = r.client or {}
    local info = client.info or {}
    local far = (client.principal or {}).transport ~= "unix"
    at = { id = id, name = info.label, touch = info.platform == "ios", far = far, can = {} }
    for _, action in ipairs(r.actions or {}) do at.can[action.name] = true end
    self.at = at
  end
  at.seen = ticks
  return at
end

-- A Mac shows a tab as soon as the phone lets go of it, but nobody is looking there when it has
-- been untouched for long.
function Devices:untouched()
  return self.at.id ~= nil and not self.at.far and self.idle >= AWAY and not queue.playing()
end

-- Does somebody have this pane in view?
function Devices:watched()
  local at = self:current(true)
  return at.id ~= nil and self.state[at.id] ~= "lost" and not self:untouched()
end

-- Have the device do something in its app. Rex allows that with Remote Control on in the
-- device's settings; without it, `refused` is called.
function Devices:perform(action, refused, done, args)
  local pane, at = self.pane, self.at
  if not at.id then return done and done() end
  pane.hand:ask("call", "client.perform", {
    client_id = at.id, action = action, args = args, session_id = pane.session, block_id = pane.id, timeout_ms = 2000,
  }, function(r, err)
    if not r then
      util.log("info", "voice pane: " .. action .. ": " .. tostring(err))
      if tostring(err):find("refused", 1, true) then
        refused()
        pane:show()
      end
    end
    if done then done(r) end
  end)
end

-- Have it open an address. `done` gets nil when it didn't.
function Devices:open_url(address, done)
  local pane = self.pane
  pane.hand:ask("call", "client.perform", {
    client_id = self:owner(), action = "client.url.open", args = { url = address },
    session_id = pane.session, block_id = pane.id, timeout_ms = 4000,
  }, done)
end

-- Loading -------------------------------------------------------------------------

-- A device that has just connected loads its terminals, and Rex sends it all the pictures in
-- them, uncompressed, also those of a pane that isn't in view. That takes a phone many seconds.
-- So while one is at it there are no pictures in here, only a name.
function Devices:is_loading()
  for id, one in pairs(self.loading) do
    if self.pane.ticks < one.till then return true end
    self.loading[id] = nil
  end
  return false
end

-- An iPhone has asked for all of its terminals a third of a second after it connected, on a line
-- where it answers in a twentieth. So how fast it answers tells when it's done.
function Devices:measure(id)
  local pane, one = self.pane, self.loading[id]
  if not one or not self.at.can["client.keyboard.hide"] then return end
  pane.hand:ask("call", "client.perform", {
    client_id = id, action = "client.keyboard.hide", session_id = pane.session, block_id = pane.id, timeout_ms = 3000,
  }, function(_, _, took)
    if not took then return end
    pane.pictures:set_pace(painters.PACE * (took < 0.1 and 3 or 1))
    util.log("info", string.format("voice pane: %s answers in %.0f ms", self.at.name or "it", took * 1000))
    local ago = one.since and pane.clock() - one.since or 0
    rex.after(math.max(0, 0.35 + 4 * took - ago), function()
      if self.loading[id] ~= one then return end
      self.loading[id] = nil
      if not self:is_loading() then pane.pictures:catch_up() end
    end)
  end)
end

-- Coming and going ----------------------------------------------------------------

function Devices:lost(id)
  if self.state[id] == "lost" then return end
  self.state[id] = "lost"
  self.pane.pictures:connection_dropped(id)
end

-- What Rex says about a client: one that's new, or connected in another way than before.
function Devices:changed(client)
  local pane = self.pane
  local id, now = client.client_id or "", client.connection_state or "connected"
  local was = self.state[id]
  if now == "lost" then self:lost(id) end
  self.state[id] = now
  if was == now or not is_far_app(client) then return end
  if now ~= "connected" then return pane:show() end

  self.joined[id] = pane.ticks
  local label = client.info.label
  local has_them = pane.pictures:returned(id, label, was == "lost")
  if pane.own then pane.keyboard:give_back(id, label) end
  if has_them then return pane.pictures:catch_up() end
  self.loading[id] = { since = pane.clock and pane.clock(), till = pane.ticks + LOAD }
  pane.hand:start() -- this takes a moment, and the device may be on its way here
  if pane.own and pane.pictures:possible() then pane.pictures:prepare() end
  pane:show()
end

function Devices:left(id)
  self.state[id], self.loading[id], self.joined[id] = nil, nil, nil
  if self.pane.pictures:are_on(id) then self.pane:show() end
end

-- Rex has no event for a connection that drops, or is back, unless the device had this pane in
-- view. So this asks.
function Devices:refresh()
  local all = rex.call("client.list", { kinds = { "app" } }) or {}
  for _, client in ipairs(all.clients or {}) do self:changed(client) end
end

-- To be called every second.
function Devices:each_second()
  local lost = false
  for _, state in pairs(self.state) do lost = lost or state == "lost" end
  if lost or self.pane.pictures:are_on_another(self.at.id) and self.pane.ticks % 50 < SECOND then self:refresh() end

  if not util.mac then return end
  if not (self.at.id and not self.at.far) then
    self.idle = 0
  elseif self.idle >= AWAY or self.pane.ticks % 25 < SECOND then
    self:look_at_the_mac()
  end
end

function Devices:look_at_the_mac()
  util.idle(function(seconds)
    local was = self.idle
    self.idle = seconds
    if was >= AWAY and seconds < AWAY then
      self.pane.input:watch_mouse()
      self.pane:show()
    end
  end)
end

-- Another device has the pane now: `ev` is Rex's event for that.
function Devices:owner_changed(ev)
  self.at.seen = nil
  self:current()
  -- While a phone's pictures are in here, a Mac counts as untouched until it's known, or they
  -- would be drawn anew for it.
  self.idle = self.pane.pictures:are_far() and AWAY or 0
  if util.mac and self.at.id and not self.at.far then self:look_at_the_mac() end
  if ev.previous and ev.reason == "lost" then self:lost(ev.previous) end
  if ev.previous and ev.reason == "disconnect" then self.state[ev.previous] = nil end -- it won't be back as the same
  if ev.owner and self.state[ev.owner] ~= "connected" then self:refresh() end
end

-- Those that are here when the pane begins. A Mac loads much too fast for that to matter.
function Devices:start()
  local pane = self.pane
  for _, client in ipairs((rex.call("client.list", {}) or {}).clients or {}) do
    local id = client.client_id or ""
    self.state[id] = client.connection_state or "connected"
    if self.state[id] == "connected" then
      local since = is_far_app(client) and Devices.time(client.connected_at)
      local ago = since and math.max(0, Devices.now() - since - 1) -- both are in whole seconds
      self.joined[id] = ago and -SECOND * ago
      if ago and ago < LOAD / SECOND then
        self.loading[id] = { since = pane.clock and pane.clock() - ago, till = LOAD }
      end
      if pane.own then pane.keyboard:give_back(id, (client.info or {}).label) end
    end
  end
end

-- The seconds since 1970 for a time as Rex writes it: 2026-12-24T02:30:48.49-05:00.
function Devices.time(text)
  local y, m, d, h, min, s, zone = tostring(text):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)[%d.]*(.*)$")
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m <= 2 then y, m = y - 1, m + 12 end -- the year begins in March, so a leap day is its last
  local leaps = math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
  local days = 365 * y + leaps + math.floor((153 * (m - 3) + 2) / 5) + d - 719469
  local sign, zh, zm = zone:match("^([+-])(%d+):(%d+)$")
  local offset = sign and (tonumber(zh) * 3600 + tonumber(zm) * 60) * (sign == "-" and -1 or 1) or 0
  return days * 86400 + tonumber(h) * 3600 + tonumber(min) * 60 + tonumber(s) - offset
end

function Devices.now() return Devices.time(os.date("!%Y-%m-%dT%H:%M:%SZ")) end

return Devices
