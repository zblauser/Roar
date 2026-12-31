-- The sound of a phone that plays Rex Speaker, seen from the pane.
--
-- A phone lets go of Rex Speaker when you go straight from one tab to another (see
-- speech/join.lua). Once it's known how this one takes it again, it's made to as soon as it's
-- here, before the pane is drawn, so Play is only a tap. The same when a reading waits for the
-- phone, and that's here but its sound isn't.

local audio = require("roar.speech.audio")
local join = require("roar.speech.join")
local queue = require("roar.speech.queue")
local util = require("roar.util")
local later = require("roar.pane.later")
local Devices = require("roar.pane.devices")

local SECOND = 5 -- ticks of the pane's clock
local same = Devices.same

local Sound = {}
Sound.__index = Sound

function Sound.new(pane)
  return setmetatable({
    pane = pane,
    worker = later.new(), -- connecting takes seconds, so it has a helper of its own
    speaker = nil,    -- the client that plays Rex Speaker, as Rex tells
    mic = nil,        -- and the one that's the microphone
    holds = {},       -- [another pane here] = the client that has it
    let_go = {},      -- which one a client had last: { by =, at = }
    came = nil,       -- one has just come here: { at =, straight = from another tab, soon =, device = }
    in_place = nil,   -- the one that came straight from another tab, until it connects again
    joining = nil,    -- since when it's being connected
    left_off = false, -- the reading waits because you left Rex
  }, Sound)
end

-- While it's being connected there's nothing to see here for a moment, so nothing is drawn.
function Sound:covers()
  return self.came ~= nil and self.came.soon == true
    or self.joining ~= nil and self.pane.ticks - self.joining < SECOND
end

function Sound:is_on(client) return same(self.speaker, client) end

-- A device has this pane now.
function Sound:arrived(client)
  if self.joining then return end
  local straight = same(self.let_go.by, client) and self.pane.ticks - self.let_go.at <= 2
  for _, by in pairs(self.holds) do straight = straight or same(by, client) end
  self.came = { at = self.pane.ticks, straight = straight }
  self.in_place = straight and client or nil
end

-- For how many seconds it may yet begin to connect by itself, see join.lua. nil is as usual.
function Sound:patience()
  local id = self.pane.devices:current(true).id
  if same(self.in_place, id) then return 0.4 end -- a second tap on Play still gets here in that time
  local joined = self.pane.devices.joined[id or ""]
  return joined and math.max(join.SOON, 5 - (self.pane.ticks - joined) / SECOND) or nil
end

-- Is it time to connect the device that has just come? To be called with every tick.
function Sound:connect()
  local pane, came = self.pane, self.came
  if not came or self.joining then return end
  local who, waited = pane.devices:current(true), pane.ticks - came.at
  local known = came.device or util.device(who.name)
  came.device = known
  if not (pane.own and who.far and who.touch) or known.speaker ~= "yes" or not known.way then
    self.came = nil
    return
  end
  -- What's in view already stays as it is, and then Play sees to it.
  came.soon = came.straight and known.way == "pane" and not pane.pictures:fit(pane.cols, pane.rows)
  if came.soon and self:is_on(who.id) then -- for a moment that's how it was over there
    if waited >= 3 then
      self.came = nil
      pane:show()
    end
    return
  end
  if not came.soon then
    if self:is_on(who.id) then
      self.came = nil
      return
    end
    -- It does that by itself, some seconds after its mic.
    if waited < (same(self.mic, who.id) and 12 or 6) * SECOND then return end
    if not queue.status(0).away then
      self.came = nil
      return
    end
  end
  self.came, self.joining = nil, pane.ticks
  self.worker:ask("invoke", "roar_read", {
    connect = true, block = pane.target, session = pane.target_session, at = pane.session,
    client = who.id, buttons = true, from = pane.id, wait = 0,
  }, function()
    self.joining = nil
    pane:show()
  end)
end

-- What a reading does when you leave Rex: nothing of its sound gets through then, so it waits
-- (see player.lua). When you're back from that the first time, there's a way to go on hearing it.
function Sound:offer_window(status)
  if status.away then
    self.left_off = true
    return
  end
  if not self.left_off then return end
  local pane = self.pane
  local who = pane.devices:current(true)
  if not (pane.own and who.touch and self:is_on(who.id) and who.can["client.url.open"]) then return end
  self.left_off = false
  if pane.card or util.device(who.name).window then return end
  pane.card = {
    text = "Rex's sound stops when you leave the app. In a window it plays on.",
    yes = "Open the window",
    no = "No, thanks",
    answer = function(yes)
      util.note_device(who.name, { window = yes and "yes" or "no" })
      return yes and "window"
    end,
  }
end

-- Another pane of this session has another owner.
function Sound:owner_changed(ev)
  if ev.previous then self.let_go = { by = ev.previous, at = self.pane.ticks } end
  self.holds[ev.block_id] = ev.owner
end

function Sound:audio_changed(ev)
  local who, was = audio.listener(self.pane.session, ev.payload), self.speaker
  if ev.flavor == "speaker" then
    self.speaker = who
  else
    was, self.mic = self.mic, who
  end
  if not same(who, was) and same(who, self.in_place) then self.in_place = nil end
  if self:is_on(self.pane.devices.at.id) then join.has(self.pane.devices.at.name) end
end

function Sound:start(renewed)
  local pane = self.pane
  -- Rex before 1.1 has no speaker, and no such event.
  local ok = pcall(rex.on, audio.CHANGED, function(_, ev)
    if ev.session_id == pane.session then self:audio_changed(ev) end
  end)
  if ok then
    self.speaker, self.mic = audio.listener(pane.session), audio.listener(pane.session, nil, audio.MIC)
  end
  for _, b in ipairs((rex.call("session.list_blocks", { session_id = pane.session }) or {}).blocks or {}) do
    if b.block_id ~= pane.id then self.holds[b.block_id] = b.owner end
  end
  if pane.own and not renewed then -- it was opened from another tab
    self.came, self.in_place = { at = 0, straight = true }, pane.devices:current(true).id
    self:connect()
  end
end

return Sound
