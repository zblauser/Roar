-- What's being read, and what's there to read: the queue (speech/queue.lua) as this pane sees it.
--
-- The queue holds one reading, for every pane and device. When that's another pane's, or an
-- agent has written more while you're in the middle of something, this pane's own reply is kept
-- here, in `alone`, to be shown and to begin with.

local util = require("roar.util")
local agents = require("roar.agents")
local media = require("roar.agents.media")
local queue = require("roar.speech.queue")
local clips = require("roar.speech.clips")
local strip = require("roar.pane.strip")

local SECOND = 5 -- ticks of the pane's clock

local Reply = {}
Reply.__index = Reply

function Reply.new(pane)
  return setmetatable({
    pane = pane,
    reading = nil,     -- the queue's reading, as it was last seen
    count = 0,         -- how many sections it has
    queued = {},       -- their texts
    ids = {},          -- the messages they're from
    alone = nil,       -- this pane's reply: its sections, with pos, prompt, turn and ids
    seen = {},         -- [pane] = what was last in view of it: { sections =, prompt =, pos =, turn = }
    said = {},         -- what you sent, until it's in the agent's log: { text =, after =, n = }
    answering = nil,   -- which message of yours the reading answers
    shown = 0,         -- how many sections there are to see
    viewed = nil,      -- which reply they're of
    older = nil,       -- there's a later one
    fresh = false,     -- a new one waits
    auto = false,      -- auto-read is on for this pane
    aim = nil,         -- the section you're going to, until it's there
    getting = nil,     -- the pane whose reply is being looked up
    once_more = false, -- and to do that again after
    got = nil,         -- the last one whose was
    looked_at = 0,     -- when the agent's log was, in ticks
    voice = nil,       -- the settings Play would read with
    voiced_at = -100,
  }, Reply)
end

function Reply:reset()
  self.said, self.fresh, self.alone, self.older = {}, false, nil, nil
  self.answering, self.aim, self.getting = nil, nil, nil
end

-- For comparing what you sent with what's in a log, where an agent may have the pictures by themselves.
function Reply.like(s)
  return (media.sent((s or ""):gsub("%[Image #%d+%]", "")):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""):sub(1, 60))
end

-- What you sent up to the i-th message has arrived.
function Reply:arrived(i)
  for _ = 1, i do table.remove(self.said, 1) end
end

-- The reading in view answers `prompt`. What you sent is in the log by then, and also once it
-- answers something else, which you said in the agent's own pane.
function Reply:answers(prompt, turn)
  local before = self.answering
  self.answering = (turn or {}).id
  for i = #self.said, 1, -1 do
    if Reply.like(self.said[i].text) == Reply.like(prompt) then return self:arrived(i) end
  end
  if before and self.answering and before ~= self.answering then self.said = {} end
end

-- `r` is the answer of roar_read with ready = true. Keep it when the queue has something else.
function Reply:keep(r)
  self.alone = r.busy and queue.status(0).block ~= self.pane.target and r.sections or nil
  if self.alone then
    self.alone.prompt, self.alone.pos, self.alone.turn, self.alone.ids = r.prompt, r.start, r.turn, r.ids
  end
end

-- Put the agent's last reply in view, unless auto-read does it.
--   again    there may be something newer than what's being looked up right now
--   pick     you've just picked this pane: the arguments for roar_panes
--   newest   also when you've gone back to an older one, which stays otherwise
function Reply:get_ready(how)
  how = how or {}
  local pane = self.pane
  if not pane:roomy() or not pane.target then return end
  if self.getting == pane.target and not how.pick then
    self.once_more = how.newest and "newest" or self.once_more or how.again
    return
  end
  local whose = pane.target
  self.getting, self.once_more = whose, false
  local action = how.pick and "roar_panes" or "roar_read"
  pane:act(action, how.pick or { ready = how.newest and "newest" or true }, function(r)
    if pane.target ~= whose then return end -- you've gone on to another
    self.getting, self.got = nil, whose
    self:keep(r)
    if self.alone then self:answers(r.prompt, r.turn) end
    self.fresh = r.busy == true and not r.same and not self.auto and queue.status(0).block == pane.target
    if self.once_more then self:get_ready { newest = self.once_more == "newest" } end
  end)
end

-- You're on your way to another reply or section: until you're there it isn't known which.
function Reply:stepping()
  local waits = self.pane.waits
  return waits.earlier or waits.later or waits.prev or waits.next
end

-- The agent has just finished.
function Reply:look_again()
  if self:stepping() then return rex.after(0.2, function() self:look_again() end) end
  if self.older and self.alone then
    self.fresh = not self.auto
    return self.pane:show()
  end
  self:get_ready { again = true }
end

-- While it's at work, what it has written so far is there to read. Its log is looked at every
-- second and a half, which takes a few thousandths of one.
function Reply:keep_up()
  local pane, switcher = self.pane, self.pane.switcher
  if not pane.seen or pane.ticks - self.looked_at < 8 or (switcher.doing or {}).state ~= "working" then return end
  if self.older or self.getting or self:stepping() then return end
  if switcher.menu or switcher.picking or not pane:roomy() then return end
  self.looked_at = pane.ticks
  self:get_ready()
end

-- What you've sent is part of the conversation, and what it answers counts as heard.
function Reply:sent(text)
  self.said[#self.said + 1] = { text = text, after = self.shown, n = self.pane.conversation:last() }
  self.pane.conversation.top = nil
  local marker = queue.status(0).block == self.pane.target and queue.unheard()
  if marker then agents.mark_heard(marker) end
end

-- A Talk is over: its words go where they belong. `t` is its last status.
function Reply:talk_ended(t)
  local pane = self.pane
  if t.code == "phone" and not pane:roomy() then return pane:command("roar_talk", { "keyboard=true" }) end
  if t.block ~= pane.target then return end
  -- When they were kept or sent in the window, this box has nothing to do with it.
  local mine = t.by == pane.id
  if t.state == "done" and t.kept then
    if mine then pane.box:join(t.text or "") end
  elseif t.state == "done" and t.sent and pane:roomy() then
    if mine then pane.box:clear() end
    self:sent(t.said or t.text or "")
  elseif t.state == "failed" and pane:roomy() then
    if t.code == "pane" and (mine or not t.by) then pane.box:join(t.text or "") end
    pane:tell(t.why or strip.FAILED[t.code] or t.error)
  end
end

-- See what's in the queue. Returns whether that's this pane's.
function Reply:look(status)
  local ours = status.block == self.pane.target
  if status.reading == self.reading and status.count == self.count then return ours end
  local new = status.reading ~= self.reading
  self.reading, self.count = status.reading, status.count
  self.queued, self.ids = queue.sections(), queue.ids()
  if ours then
    self.alone = nil
    if new then
      local was = self.answering
      self:answers(status.prompt, status.turn)
      -- Otherwise it's the same reply with more in it, and what's in view stays.
      if self.answering ~= was or not was then self.pane.conversation.top = nil end
    end
  elseif new and not self.alone then -- it was this pane's, and now it's another one's
    local was = self.older and self.seen[self.pane.target]
    if was then
      self:keep { busy = true, sections = was.sections, prompt = was.prompt, start = was.pos, turn = was.turn }
    else
      self:get_ready()
    end
  end
  return ours
end

-- Give `state` the sections to see, and where the reading is.
function Reply:fill(state, status)
  local target = self.pane.target
  local autos = (util.read_json(util.state_dir() .. "/auto.json") or {}).blocks or {}
  self.auto = autos[target] ~= nil
  local ours = target and self:look(status)
  if self.fresh and not status.playing and status.pos > status.count then self:get_ready() end

  local alone = self.alone
  if ours then
    state.sections, state.prompt, state.turn = self.queued, status.prompt, status.turn
  elseif alone then
    state.sections, state.prompt, state.pos, state.turn = alone, alone.prompt, alone.pos, alone.turn
  end
  if state.sections then
    if self.aim then state.pos = math.max(1, math.min(#state.sections, self.aim)) end
    self.seen[target] = { sections = state.sections, prompt = state.prompt, pos = state.pos, turn = state.turn }
  elseif self.getting and self.seen[target] then -- as it was, until it's known how it is
    local was = self.seen[target]
    state.sections, state.prompt, state.pos, state.turn = was.sections, was.prompt, was.pos, was.turn
  end
  state.loading = target ~= nil and not state.sections and (self.getting ~= nil or self.got ~= target)
  state.auto = self.auto
  self:make_ahead(state)

  local turn = state.turn or {}
  if turn.id ~= self.viewed and not turn.later then self.fresh = false end -- you've come to the newest
  self.viewed, self.older = turn.id, turn.later
  self.shown = #(state.sections or {})
  for _, s in ipairs(self.said) do s.after = math.min(s.after, self.shown) end
  state.said, state.fresh = self.said, self.fresh
  return ours
end

-- What Play begins with is made while you look at it, so it starts at once (see speech/clips.lua).
function Reply:make_ahead(state)
  local pane, at = self.pane, self.pane.devices.at
  if not (util.mac and pane.seen and state.sections) or state.playing or state.talk then return end
  if pane.ticks - self.voiced_at >= 5 * SECOND then
    self.voice, self.voiced_at = clips.settings(), pane.ticks
  end
  local voice = self.voice
  if not (voice and voice.mac) or at.far and util.device(at.name).speaker == "no" then return end
  local i = state.pos <= #state.sections and state.pos or 1
  local first, after = state.sections[i], state.sections[i + 1]
  local texts = clips.pieces(first, voice)
  if #first < 80 and after then texts[#texts + 1] = clips.pieces(after, voice)[1] end
  clips.want("view", voice, { texts[1], texts[2] })
end

return Reply
