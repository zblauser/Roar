-- One Talk, from its first sound to the words in the pane. It runs in the background, as
-- `rex do main.lua script=talk id=NAME`; talk/init.lua says how it's begun, followed and ordered.

local util = require("roar.util")
local listen = require("roar.talk.listen")
local phrases = require("roar.talk.phrases")
local scribe = require("roar.talk.scribe")
local talk = require("roar.talk")
local queue = require("roar.speech.queue")
local audio = require("roar.speech.audio")
local indicator = require("roar.speech.indicator")

local PATIENCE = 300 -- seconds one that stopped by itself waits to be sent
local TRIES = 3      -- times whisper may fail in a row

local Session = {}
Session.__index = Session

-- The recorder when it's the page that records: it has stopped when nothing came for a few
-- seconds, as when the phone is locked or out of reach.
local function page_recorder(file, longest)
  local size, since, on, began = 0, os.time(), true, os.time()
  return {
    running = function()
      local now = util.size(file)
      if now ~= size then size, since = now, os.time() end
      if os.time() - since > 4 or os.time() - began >= longest then on = false end
      return on
    end,
    kill = function() on = false end,
    wait = function() return { stderr = "No sound came from the phone" } end,
  }
end

-- `spec` is what was given to talk.begin().
function Session.new(spec)
  local settings = spec.settings or {}
  local self = setmetatable({
    spec = spec,
    settings = settings,
    engine = listen.engine(settings),
    file = talk.recording(),
    found = phrases.new(listen.RATE), -- the phrases in the sound
    words = scribe.new(),             -- and what they say
    state = "starting",               -- see talk.status()
    since = os.time(),                -- how long it's been in that
    over = false,
    wanted = nil,                     -- "send", "type" or "keep", once someone has said so,
    before = nil, by = nil,           -- with what goes in front, and who that was: see talk.order()
    job = nil,                        -- { proc =, what = } while whisper listens
    trouble = nil, tries = 0,         -- what went wrong with that, how often in a row
    first = nil, taken = 0,           -- where the samples start in the file; bytes of them heard
    asked_at = os.time(),             -- when it last looked who has left
    note = function() end,            -- changes the pane's label
  }, Session)
  if spec.page then
    self.recorder = page_recorder(self.file, spec.longest)
  else
    local recorder = self.engine and listen.recorder(settings)
    if recorder then
      self.recorder, self.recorder_error = rex.exec.start(recorder.argv(self.file, spec.mic, spec.longest))
    end
  end
  return self
end

function Session:enter(state) self.state, self.since = state, os.time() end

function Session:show(more)
  local spec = self.spec
  local st = {
    id = spec.id, state = self.state, block = spec.block, session = spec.session, source = spec.source,
    beat = os.time(), seconds = self.found:seconds(), meter = table.concat(self.found:meter(40)),
    text = self.words:text(), how = self.engine and self.engine.name, by = self.by,
  }
  for k, v in pairs(more or {}) do st[k] = v end
  util.swap_json(talk.path("status.json"), st)
end

-- The end --------------------------------------------------------------------------

function Session:finish(how, more)
  local code = (more or {}).code
  self.over = true
  self:enter(how)
  if self.recorder and self.recorder:running() then self.recorder:kill() end
  if self.job then self.job.proc:kill() end
  os.remove(self.file)
  os.remove(talk.path("part.wav"))
  os.remove(talk.path("names"))
  self.note()
  queue.release()
  self:show(more)
  if how == "failed" or how == "cancelled" and more then
    util.log("info", "talk: " .. (code == "pane" and "couldn't type into the pane" or more.error or how))
  end
end

function Session:fail(code, text) self:finish("failed", { code = code, error = text }) end

-- Type the words into the pane, or whatever was to be done with them.
function Session:deliver()
  local text, source = self.words:text(), self.spec.source
  if text == "" then
    if self.trouble then return self:fail("engine", self.trouble) end
    if #self.words.phrases == 0 then return self:fail("silence", "Nothing came in from " .. source) end
    return self:fail("words", "Try again, closer to the mic")
  end
  util.log("info", string.format("talk: wrote down %.1f s from %s", self.found:seconds(), source))
  if self.wanted == "keep" then return self:finish("done", { kept = true, error = self.trouble }) end
  if self.before and self.before:find("%S") then text = self.before:gsub("%s+$", "") .. " " .. text end

  local send = self.wanted == "send" and not self.trouble -- with something missing, Return is yours to press
  local unsent = talk.path("unsent.txt")
  local ok, err = util.type_into(self.spec.block, self.spec.session, text, send)
  if not ok then
    util.write(unsent, text)
    local where = ". Your words are in " .. unsent
    return self:finish("failed", { code = "pane", why = err, error = tostring(err) .. where })
  end
  os.remove(unsent)
  self:finish("done", { sent = send, said = text, error = self.trouble })
end

-- Sound ----------------------------------------------------------------------------

-- End the recording, so that its file is complete.
function Session:stop_recording()
  if not self.recorder:running() then return end
  self.recorder:kill("INT")
  if not self.recorder:wait(3) then self.recorder:kill("KILL") end
end

-- Hear what was recorded since the last time. `ended` when nothing comes after it.
function Session:hear(ended)
  local f = io.open(self.file, "rb")
  if f then
    if not self.first then self.first = listen.wav_start(f:read(4096) or "") end
    if self.first then
      f:seek("set", self.first + self.taken)
      local more = f:read("*a") or ""
      more = more:sub(1, #more - #more % 2)
      self.taken = self.taken + #more
      self.found:feed(more)
    end
    f:close()
  end
  local a, b = self.found:next(ended)
  while a do
    self.words:phrase(a, b)
    a, b = self.found:next(ended)
  end
end

-- Words ----------------------------------------------------------------------------

-- Have whisper listen to a job from the scribe.
function Session:start(what)
  local f = io.open(self.file, "rb")
  if not f then return end
  local samples = {}
  for i, range in ipairs(what.ranges) do
    f:seek("set", self.first + range[1] * 2)
    samples[i] = f:read((range[2] - range[1]) * 2) or ""
  end
  f:close()
  local part = talk.path("part.wav")
  util.write(part, listen.wav(table.concat(samples)))
  self.settings.names = util.read(talk.path("names"))
  local argv = self.engine.argv(part, self.settings, what.samples / listen.RATE, what.after)
  local proc, err = rex.exec.start(argv, { timeout = 300 })
  if proc then
    self.job = { proc = proc, what = what }
  else
    self.trouble, self.tries = tostring(err), self.tries + 1
  end
end

-- Take what whisper has made of a job, and give it the next one.
function Session:write()
  local job = self.job
  if job and not job.proc:running() then
    local text, err = listen.result(self.engine, job.proc:wait())
    if text then
      self.words:heard(job.what, text)
      self.trouble, self.tries = nil, 0
    else
      self.trouble, self.tries = err, self.tries + 1
    end
    self.job = nil
  end
  if self.job or not self.first or self.tries >= TRIES then return end
  -- When you stop to breathe, there may be more; when you fall silent, get the last words ready.
  local what = self.words:job(self.state == "writing" or self.found:quiet() >= 0.8)
  if what then self:start(what) end
end

-- Time -----------------------------------------------------------------------------

-- Who has left, asked every few seconds: "server" when Rex stopped, and with it the pane; "client"
-- when the device that asked disconnected, as a phone does when it locks. The microphone mustn't
-- stay on for nobody.
function Session:who_left()
  if os.time() - self.asked_at < 3 then return nil end
  self.asked_at = os.time()
  if not rex.call("server.version", {}) then return "server" end
  if not self.spec.client then return nil end
  local r, err = rex.call("client.inspect", { client_id = self.spec.client })
  return not r and tostring(err):find("status=404", 1, true) and "client" or nil
end

function Session:take_order()
  local order = util.read_json(talk.path("order"))
  if not order then return end
  os.remove(talk.path("order"))
  if order.what == "cancel" then
    self.by = order.by
    local where = self.by == "page" and "in the window" or self.by and "in the voice pane" or "with a button in Rex"
    util.log("info", string.format("talk: thrown away after %d s, %s", self.found:seconds(), where))
    self:finish("cancelled")
  elseif not self.wanted then
    self.wanted, self.before, self.by = order.what, order.before, order.by
  end
end

-- What there is to do in each state, every tenth of a second. `left` is who just did.
local on = {}

function on.starting(self)
  local recorder = self.recorder
  if not (recorder and recorder:running()) then
    local r = recorder and recorder:wait() or {}
    return self:fail("mic", listen.reason(r.stderr) or tostring(self.recorder_error or "The recorder stopped"))
  end
  -- A microphone can take a second or two to start (Bluetooth, say).
  if util.size(self.file) < 2048 and os.time() - self.since < 5 then return end
  self:enter(self.spec.phone and "connecting" or "listening")
  local text = indicator.MIC .. " " .. self.state
  self.note = indicator.note(self.spec.block, self.spec.session, text, talk.path("label.json"))
  self:show()
end

function on.connecting(self)
  local spec = self.spec
  if audio.connected(spec.at or spec.session, audio.MIC) then
    self:enter("listening")
    self.note(indicator.MIC .. " listening")
  elseif os.time() - self.since >= 8 then
    local client = spec.client and (rex.call("client.inspect", { client_id = spec.client }) or {}).client or {}
    local known = util.device((client.info or {}).label)
    self:fail("phone", (known.mic or known.speaker == "yes") and audio.LET_GO or audio.NOT_TALKING)
  end
end

function on.listening(self, left)
  self:hear(false)
  if self.first == false then return self:fail("mic", "The recorder's file isn't 16 kHz mono") end
  if left == "client" then self:stop_recording() end
  if not self.recorder:running() then self:enter("full") end
end

function on.full(self)
  if os.time() - self.since >= PATIENCE then self:finish("cancelled", { error = "nobody sent it" }) end
end

-- Someone has said what's to be done with it: hear the rest, and write that down.
function Session:begin_writing()
  if self.spec.phone then util.pause(0.4) end -- the last word may still be on its way
  self:stop_recording()
  self:hear(true)
  queue.release()
  self:enter("writing")
  self.tries = 0
  self.note(indicator.PEN .. " writing")
  -- Don't wait for whisper to finish something that isn't the end.
  local job, last = self.job, self.words:job(true)
  if job and last and last.count ~= job.what.count then
    job.proc:kill()
    self.job = nil
  end
  self:show()
end

function Session:tick()
  local left = self:who_left()
  if left == "server" then return self:finish("cancelled", { error = "Rex stopped" }) end
  if left == "client" and not self.spec.buttons and self.state ~= "writing" then
    return self:finish("cancelled", { error = "the device disconnected" })
  end
  self:take_order()
  if self.over then return end
  -- From one state to the next at once, so no sound is left for later.
  for _, state in ipairs({ "starting", "connecting", "listening", "full" }) do
    if self.state == state then on[state](self, left) end
    if self.over then return end
  end
  if self.wanted and (self.state == "listening" or self.state == "full") then self:begin_writing() end
  self:write()
  if self.state == "writing" and not self.job and (self.words:done() or self.tries >= TRIES) then self:deliver() end
end

local M = {}

function M.run(args)
  local spec = util.read_json(talk.path("spec.json"))
  if type(spec) ~= "table" or spec.id ~= args.id then return end
  indicator.enabled = (spec.settings or {}).indicator ~= false
  local session = Session.new(spec)

  -- A loop rather than a timer: Rex stops what a timer started as soon as the timer's function
  -- returns, and whisper takes longer than that.
  local ticks = 0
  while not session.over do
    local ok, err = pcall(session.tick, session)
    if not ok and not session.over then session:fail("talk", tostring(err)) end
    ticks = ticks + 1
    if not session.over then
      if ticks % 2 == 0 then session:show() end
      rex.sleep(0.1)
    end
  end

  rex.sleep(6) -- for the buttons and the action to see how it went
  if (util.read_json(talk.path("status.json")) or {}).id == spec.id then
    os.remove(talk.path("status.json"))
    os.remove(talk.path("spec.json"))
  end
end

return M
