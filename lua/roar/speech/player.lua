-- The player: speaks the queue, one section at a time.
--
-- queue.lua starts it in the background, as `rex do main.lua script=player gen=N`. It runs the
-- speech engine once per section and watches the queue's files while that speaks:
--
--   pos changed   skip: stop this section, go to the new one
--   gen changed   retired, by a pause, a stop or a new reading: stop and exit
--
-- When the queue runs out it gives the pane its label back and exits.
--
-- A phone lets go of Rex Speaker as soon as you leave Rex there. What it would miss waits: the
-- reading stops at that word, and goes on from there once the phone is back.
--
-- For an output the engine can't speak into, each section becomes an audio file first. Where the
-- maker can (see clips.lua), it has made that already, and otherwise it's done here. The next one
-- is made while this one plays, so there's no gap.

local util = require("roar.util")
local queue = require("roar.speech.queue")
local indicator = require("roar.speech.indicator")
local audio = require("roar.speech.audio")
local clips = require("roar.speech.clips")
local kokoro = require("roar.speech.kokoro")

local FAILURES = 3 -- in a row, after which it stops

local Player = {}
Player.__index = Player

-- `spec` is speak.json, see queue.lua. Playing a section ends in one of these ways:
--   "done"
--   "failed"
--   "moved"     someone skipped
--   "retired"   see above
--   "left"      the device that listens is gone
--   "gone"      and didn't come back
function Player.new(gen, spec)
  local dir = queue.dir()
  return setmetatable({
    gen = gen,
    spec = spec,
    dir = dir,
    folder = spec.make and util.mkdir(dir .. "/clips"), -- for the files made here
    making = {},       -- [section] = the command that makes its file
    ends_itself = {},  -- [command] = true for one that isn't to be killed
    hush = nil,        -- the silence that keeps Rex Speaker open between sections
    listener = spec.held and spec.listener, -- the session with the speaker
    there = true,      -- a device plays it
    fast = spec.clips and clips.works(spec.clips), -- the maker does it
    why = nil,         -- what the last command that failed had to say
  }, Player)
end

function Player:is_current() return queue.gen(self.dir) == self.gen end

function Player:beat()
  if self:is_current() then util.write(self.dir .. "/alive", self.gen .. " " .. os.time()) end
end

function Player:pos() return tonumber(util.read(self.dir .. "/pos") or "") end

function Player:clip(i)
  return self.folder and self.folder .. "/" .. self.gen .. "-" .. i .. "." .. (self.spec.ext or "wav")
end

-- Commands ------------------------------------------------------------------------

-- A command of the spec for section i, with its file, or another one.
function Player:command(argv, i, file)
  local out = {}
  for k, v in ipairs(argv) do
    out[k] = v == "{file}" and queue.section_path(self.dir, i) or v == "{clip}" and (file or self:clip(i)) or v
  end
  return out
end

-- What plays into Rex Speaker mustn't be killed (see play.js). It ends by itself once its input
-- is closed, also when this script is gone.
function Player:start(argv, from)
  if not self.spec.held then return rex.exec.start(argv, { stdout = false }) end
  if from and from > 0 then argv[#argv + 1] = string.format("from=%.2f", from) end
  argv[#argv + 1] = "held"
  local h = rex.exec.start(argv, { stdin = true, detach = true })
  if h then self.ends_itself[h] = true end
  return h
end

-- Returns how far it got, in seconds, where that's known.
function Player:silence(h)
  if self.ends_itself[h] then
    h:close_stdin()
    -- On a busy Mac that can take a while. It's silent soon all the same, and nothing waits for it.
    local r = h:wait(1)
    return r and tonumber(((r.stdout or ""):gsub("%s", "")))
  end
  h:kill()
  if self.spec.after_kill then rex.exec(self.spec.after_kill, { stdout = false, stderr = false }) end
end

function Player:keep_open()
  if self.spec.hush and not (self.hush and self.hush:running()) then
    self.hush = self:start(self:command(self.spec.hush))
  end
end

-- Wait for a command that's about section i. Returns how that ended, and unless that's "done" or
-- "failed" it was stopped, with how far it got.
function Player:follow(h, i)
  while true do
    local r = h:wait(0.15)
    if r and r.ok ~= false then return "done" end
    if r then -- failed, or stopped as its text went away
      self.why = tostring(r.stderr or ""):gsub("%s+", " "):sub(1, 200)
      return self:is_current() and "failed" or "retired"
    end
    self:beat()
    if not self:is_current() then return "retired", self:silence(h) end
    if self:pos() ~= i then
      self:silence(h)
      return "moved"
    end
    if self.listener then self:look_for_device(0.001) end
    if not self.there then return "left", self:silence(h) end
  end
end

-- The device ----------------------------------------------------------------------

function Player:listen()
  if not self.listener then return end
  rex.call("session.attach", { session_id = self.listener })
  if pcall(rex.on, audio.CHANGED, function() end) then
    self.there = audio.connected(self.listener, audio.SPEAKER)
  else
    self.listener = nil -- Rex before 1.1
  end
end

-- Rex says whenever a device begins or stops to play Rex Speaker. This script does one thing after
-- the other, so it asks for what came in meanwhile, which takes no call to the server.
function Player:look_for_device(seconds)
  local function ours(ev) return ev.flavor == "speaker" and ev.session_id == self.listener end
  if not rex.wait(audio.CHANGED, ours, seconds) then return end
  while rex.wait(audio.CHANGED, nil, 0.001) do end -- only how it is now matters
  self.there = audio.connected(self.listener, audio.SPEAKER)
end

-- Remember where to go on in section i: a bit earlier than it stopped, since the last words may
-- not have been heard.
local function keep_place(i, seconds, earlier)
  local from = seconds and math.max(0, seconds - earlier) or 0
  queue.keep_place(i, from)
  return from
end

-- The device is gone, and the reading got to `seconds` in section i. For a moment that's nothing:
-- it also lets go when you go from one tab to another. After that the reading is paused, and for
-- some minutes it goes on by itself once the device is back. `known`: it has been gone for longer.
-- Returns "back" and where to go on, "retired", or "gone".
function Player:wait_for_device(i, seconds, known)
  local since, paused = os.time(), false
  local from = keep_place(i, seconds, 1)
  if self.hush then
    self:silence(self.hush)
    self.hush = nil
  end
  while self:is_current() do
    self:look_for_device(0.25)
    local gone = os.time() - since
    if self.there and not queue.held() then
      if paused then
        queue.back()
        util.log("info", "player: the device is back")
      end
      self:beat()
      return "back", self:pos() == i and from or 0
    elseif paused then
      if gone >= self.spec.patience then return "gone" end
    elseif known or gone >= self.spec.away then
      paused, from = true, keep_place(i, seconds, 3)
      queue.away()
      util.log("info", "player: the device is gone, so this waits for it")
    else
      self:beat()
    end
  end
  return "retired"
end

-- Speaking ------------------------------------------------------------------------

-- Make the file of section i here.
function Player:make(i)
  if not self.spec.make or self.making[i] or not util.exists(queue.section_path(self.dir, i)) then return end
  self.making[i] = rex.exec.start(self:command(self.spec.make, i), { stdout = false, stderr = false })
end

-- Have the maker do section i from its piece k on, and the next two. The answer is like a command
-- that ends once the file of the first is there.
function Player:make_ahead(i, k)
  local spec, texts = self.spec.clips, {}
  for section = i, i + 2 do
    local text = util.read(queue.section_path(self.dir, section))
    for n, piece in ipairs(text and clips.pieces(text, spec) or {}) do
      if (section > i or n >= k) and #texts < 4 then texts[#texts + 1] = piece end
    end
  end
  clips.want("play", spec, texts)
  local patience, since = kokoro.usable(spec.voice) and 30 or 6, os.time()
  return {
    kill = function() end,
    wait = function(coming)
      local file, no = clips.file(texts[1], spec)
      if file or no then
        coming.file = file
        return { ok = file ~= nil }
      end
      if os.time() - since > patience then
        self.fast = false
        return { ok = false }
      end
      rex.sleep(0.05)
    end,
  }
end

-- Speak a section that's made in several pieces, from some seconds into it. Returns how that
-- ended and how far it got, or nil and that when the maker has failed.
function Player:speak_pieces(i, pieces, from)
  local before = 0 -- how long the pieces are that have been
  for k = 1, #pieces do
    local coming = self:make_ahead(i, k)
    local how = self:follow(coming, i)
    if how == "failed" then return nil, from end
    if how ~= "done" then return how, math.max(from, before) end
    local long = kokoro.seconds(coming.file)
    if from < before + long then
      local h = self:start(self:command(self.spec.argv, i, coming.file), from - before)
      if not h then return "failed" end
      local seconds
      how, seconds = self:follow(h, i)
      if how ~= "done" then return how, before + (seconds or math.max(0, from - before)) end
    end
    before = before + long
    from = math.max(from, before)
  end
  return "done"
end

-- Speak section i, from some seconds into it. Returns how that ended, and how far it got.
function Player:speak(i, from)
  local pieces = self.fast and clips.pieces(util.read(queue.section_path(self.dir, i)) or "", self.spec.clips) or {}
  local file
  if #pieces > 1 then
    local how, seconds = self:speak_pieces(i, pieces, from)
    if how then return how, seconds end
    from = seconds -- the rest of it another way
  elseif self.fast then
    local coming = self:make_ahead(i, 1)
    local how = self:follow(coming, i)
    if how ~= "done" and how ~= "failed" then return how, from end
    file = coming.file
  end
  if self.spec.make and not file then
    self:make(i)
    local how = self.making[i] and self:follow(self.making[i], i) or "failed"
    if how ~= "done" then
      self.making[i] = nil -- it's only half there
      return how, from
    end
  end
  local h = self:start(self:command(self.spec.argv, i, file), from)
  if not self.fast then self:make(i + 1) end
  if not h then return "failed" end
  local how, seconds = self:follow(h, i)
  return how, seconds or from
end

-- Speak all there is. Returns how the last section ended.
function Player:play()
  local how
  local failures = 0
  local from = queue.place(self:pos()) -- the last one may have stopped in the middle
  while self:is_current() do
    self:keep_open()
    local i, seconds = self:pos(), nil
    if not i or not util.exists(queue.section_path(self.dir, i)) then return how end
    indicator.show(self.dir, "playing", i, queue.count(self.dir))
    if not self:is_current() then return "retired" end

    if self.there then
      how, seconds = self:speak(i, from)
    else
      how, seconds = "left", from
    end
    from = 0
    if how == "retired" and seconds and queue.paused_since() then keep_place(i, seconds, 1) end
    if how == "left" then
      how, from = self:wait_for_device(i, seconds, self.spec.waits)
      self.spec.waits = nil
    end
    if how == "retired" or how == "gone" then return how end

    if how == "failed" then
      -- The sound may only just have come back, or its file have gone: made anew it mostly works.
      failures = failures + 1
      local why = (self.why or "") ~= "" and " (" .. self.why .. ")" or ""
      util.log("warn", "player: couldn't play section " .. i .. why .. (failures < FAILURES and ", trying again" or ""))
      if failures >= FAILURES then return how end
      self.making[i] = nil
      from = seconds or 0
      rex.sleep(0.4 * failures)
    else
      failures = 0
    end
    if how == "done" and self:pos() == i then util.write(self.dir .. "/pos", tostring(i + 1)) end
  end
  return how
end

function Player:finish(how)
  if self.hush and self.hush:running() then self:silence(self.hush) end
  for _, h in pairs(self.making) do
    if h:running() then h:kill() end
  end
  if self.spec.clips and self.fast == nil then clips.want("play", self.spec.clips, {}) end -- to know it the next time
  if self.folder then
    local argv = { "find", self.folder, "-type", "f", "-name", self.gen .. "-*", "-delete" }
    rex.exec(argv, { stdout = false, stderr = false })
  end
  -- A retired player leaves the label and files to whoever retired it, and one whose device is
  -- gone leaves it paused.
  if how == "gone" then
    queue.give_up()
  elseif how ~= "retired" and self:is_current() then
    indicator.clear(self.dir)
    os.remove(self.dir .. "/alive")
  end
end

local M = {}

function M.run(args)
  local spec = util.read_json(queue.dir() .. "/speak.json")
  if not (spec and spec.argv) then return "no speak.json" end
  local player = Player.new(tonumber(args.gen) or queue.gen(queue.dir()), spec)
  player:listen()
  player:beat()
  player:finish(player:play())
  rex.stop(0) -- it has a handler, so it wouldn't end by itself
end

return M
