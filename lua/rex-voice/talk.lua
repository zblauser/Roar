-- rex-voice/talk.lua: Talk, from the microphone to the words in a pane.
--
-- The voice_talk action starts this in the background, as `rex do talk.lua`:
-- Rex stops an action, and everything it started, after 30 seconds, and people
-- talk for longer. It records, has whisper write down what's said while it's
-- being said, and types it into the pane when told to.
--
-- The buttons and the action follow it, and tell it what to do, through files in
-- <state>/talk/:
--   spec.json     what to do; written by begin()
--   status.json   how it's going, several times a second; see status()
--   order         what comes next, as { what =, before = }: "send", "type" (without
--                 Return), "keep" (only write it down) or "cancel"; before is text to
--                 put in front of what was said
--   talk.wav      the recording, and
--   part.wav      the part of it whisper is listening to; both deleted at the end
--   names         names to expect, from what you answer
--   label.json    the pane's own label, to give back
--   unsent.txt    only when the words couldn't be typed: the words

local name = ...
local module = type(name) == "string" and name:match("^(.*)%.[^.]+$") or nil
if type(name) ~= "string" then -- run as a script
  local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
  package.path = root .. "/?.lua;" .. package.path
end
local function need(n) return require(module and (module .. "." .. n) or n) end
local util = need("util")
local indicator = need("indicator")

local M = {}

local function path(file) return util.state_dir("talk") .. "/" .. file end

function M.recording() return path("talk.wav") end

-- How long a Talk that stopped by itself waits to be sent, in seconds.
M.PATIENCE = 300

local BUSY = { starting = true, connecting = true, listening = true, full = true, writing = true }

-- How the current Talk is going, or how the last one went for a few seconds
-- after it. nil when there's nothing to tell.
--   id, block, session, source   which one, for which pane, from which microphone
--   state     "starting"     the microphone isn't giving any sound yet
--             "connecting"   waiting for the mic of the device that asked
--             "listening"
--             "full"         it stopped by itself, after max_talk seconds or because
--                            the device that asked is gone, and waits for an order
--             "writing"      whisper is on the last words
--             "done", "cancelled", or "failed" with code and error
--   busy      true until one of the last three
--   seconds   how much is recorded
--   meter     how loud, a digit from 0 to 7 for each of the last fifths of a second
--   text      the words so far
--   why       with "failed" and code "pane": why the words couldn't be typed there
--   sent      with "done": whether Return was pressed
--   kept      with "done": it was only to be written down, and text is all of it
function M.status()
  local st = util.read_json(path("status.json"))
  if type(st) ~= "table" or not st.beat then return nil end
  st.busy = BUSY[st.state] == true
  if os.time() - st.beat > (st.busy and 6 or 8) then return nil end
  return st
end

-- Tell a running Talk what to do.
function M.order(what, before) return util.swap_json(path("order"), { what = what, before = before }) end

-- Start one. spec has:
--   block, session    the pane to type into
--   settings          as given to setup{}, with the palette's changes
--   mic, source       the input's name (nil for the system's), and what to call it
--   phone             true when the mic is the asking device's, through Rex
--   at                the session that device is in, if it isn't the pane's
--   page              true when the page on a phone records: page.lua writes the
--                     sound into the file as it comes
--   client, buttons   the device that asked, and whether it has the buttons in
--                     view. If it disconnects, what was said so far waits at the
--                     buttons; without them it's thrown away
--   longest           seconds to record at most
function M.begin(spec)
  spec.id = os.time() .. "-" .. math.random(1e9)
  os.remove(path("order"))
  os.remove(path("names"))
  os.remove(path("talk.wav")) -- now, since the page sends sound before the script runs
  util.write_json(path("spec.json"), spec)
  util.swap_json(path("status.json"), { id = spec.id, state = "starting", block = spec.block,
    session = spec.session, source = spec.source, beat = os.time(), seconds = 0, meter = "", text = "" })
  local h, err = util.spawn("talk.lua", "talk=" .. spec.id)
  if not h then os.remove(path("status.json")); return nil, err end
  return spec.id
end

-- Names that may come up, for whisper to spell them right; see listen.names.
function M.expect(names) return util.write(path("names"), table.concat(names, ", ")) end

-- Sound from the page's own microphone, for the Talk that's going on: samples as
-- whisper reads them.
function M.hear(samples)
  local f = io.open(path("talk.wav"), "ab")
  if not f then return end
  if f:seek("end") == 0 then f:write(need("listen").wav("")) end -- its size isn't looked at
  f:write(samples)
  f:close()
end

-- Clean up after a Talk that was killed: its files, and the pane's label.
function M.mend()
  if not util.exists(path("talk.wav")) and not util.exists(path("label.json")) then return end
  local st = M.status()
  if st and st.busy then return end
  os.remove(path("talk.wav"))
  os.remove(path("part.wav"))
  indicator.mend(path("label.json"))
end

-- The recorder when it's the page that records: it has stopped when nothing came
-- for a few seconds, as when the phone is locked or out of reach.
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

-- The Talk itself ---------------------------------------------------------------

local function run(id)
  local listen, queue, audio = need("listen"), need("queue"), need("audio")
  local found, words = need("phrases").new(listen.RATE), need("scribe").new()
  local spec = util.read_json(path("spec.json"))
  if type(spec) ~= "table" or spec.id ~= id then return end
  local settings = spec.settings or {}
  local engine, recorder = listen.engine(settings), listen.recorder(settings)
  local file, part = path("talk.wav"), path("part.wav")
  indicator.enabled = settings.indicator ~= false

  local state, since, asked = "starting", os.time(), os.time()
  local wanted, before    -- "send", "type" or "keep", once someone has said so
  local job               -- { proc =, what = } while whisper listens
  local trouble, tries = nil, 0
  local first, taken = nil, 0 -- where the samples start in the file; bytes of them seen
  local note = function() end

  local rec, rec_error
  if spec.page then
    rec = page_recorder(file, spec.longest)
  elseif engine and recorder then
    rec, rec_error = rex.exec.start(recorder.argv(file, spec.mic, spec.longest))
  end

  local function show(more)
    local st = { id = id, state = state, block = spec.block, session = spec.session, source = spec.source,
      beat = os.time(), seconds = found:seconds(), meter = table.concat(found:meter(40)), text = words:text(),
      how = engine and engine.name }
    for k, v in pairs(more or {}) do st[k] = v end
    util.swap_json(path("status.json"), st)
  end

  -- Who has left, asked every few seconds: "server" when Rex stopped, and with it
  -- the pane; "client" when the device that asked disconnected, as a phone does
  -- when it locks. The microphone mustn't stay on for nobody.
  local function gone()
    if os.time() - asked < 3 then return nil end
    asked = os.time()
    if not rex.call("server.version", {}) then return "server" end
    if not spec.client then return nil end
    local r, err = rex.call("client.inspect", { client_id = spec.client })
    return not r and tostring(err):find("status=404", 1, true) and "client" or nil
  end

  -- End the recording, so that its file is complete.
  local function stop()
    if rec:running() then
      rec:kill("INT")
      if not rec:wait(3) then rec:kill("KILL") end
    end
  end

  local over = false
  local function finish(how, more)
    local code = (more or {}).code
    over, state = true, how
    if rec and rec:running() then rec:kill() end
    if job then job.proc:kill() end
    os.remove(file)
    os.remove(part)
    os.remove(path("names"))
    note()
    queue.release()
    show(more)
    if how ~= "done" then util.log("info", "talk: " .. (code == "pane" and "couldn't type into the pane" or (more or {}).error or how)) end
  end
  local function fail(code, text) finish("failed", { code = code, error = text }) end

  -- Hear what was recorded since the last time.
  local function hear()
    local f = io.open(file, "rb")
    if not f then return end
    if not first then first = listen.wav_start(f:read(4096) or "") end
    if first then
      f:seek("set", first + taken)
      local more = f:read("*a") or ""
      more = more:sub(1, #more - #more % 2)
      taken = taken + #more
      found:feed(more)
    end
    f:close()
  end

  local function phrases(ended)
    local a, b = found:next(ended)
    while a do
      words:phrase(a, b)
      a, b = found:next(ended)
    end
  end

  -- Have whisper listen to a job from the scribe.
  local function start(what)
    local f = io.open(file, "rb")
    if not f then return end
    local samples = {}
    for i, r in ipairs(what.ranges) do
      f:seek("set", first + r[1] * 2)
      samples[i] = f:read((r[2] - r[1]) * 2) or ""
    end
    f:close()
    util.write(part, listen.wav(table.concat(samples)))
    settings.names = util.read(path("names"))
    local proc, err = rex.exec.start(engine.argv(part, settings, what.samples / listen.RATE, what.after), { timeout = 300 })
    if proc then
      job = { proc = proc, what = what }
    else
      trouble, tries = tostring(err), tries + 1
    end
  end

  local function deliver()
    local text = words:text()
    if text == "" then
      if trouble then return fail("engine", trouble) end
      if #words.phrases == 0 then return fail("silence", "Nothing came in from " .. spec.source) end
      return fail("words", "Try again, closer to the mic")
    end
    util.log("info", string.format("talk: wrote down %.1f s from %s", found:seconds(), spec.source))
    if wanted == "keep" then return finish("done", { kept = true, error = trouble }) end
    if before and before:find("%S") then text = before:gsub("%s+$", "") .. " " .. text end
    -- With something missing, leave Return to you.
    local send = wanted == "send" and not trouble
    local ok, err = util.type_into(spec.block, spec.session, text, send)
    if not ok then
      util.write(path("unsent.txt"), text)
      return finish("failed", { code = "pane", why = err, error = tostring(err) .. ". Your words are in " .. path("unsent.txt") })
    end
    os.remove(path("unsent.txt"))
    finish("done", { sent = send, error = trouble })
  end

  local function tick()
    if over then return end
    local left = gone()
    if left == "server" then return finish("cancelled", { error = "Rex stopped" }) end
    if left == "client" and not spec.buttons and state ~= "writing" then
      return finish("cancelled", { error = "the device disconnected" })
    end
    local order = util.read_json(path("order"))
    if order then
      os.remove(path("order"))
      if order.what == "cancel" then return finish("cancelled") end
      if not wanted then wanted, before = order.what, order.before end
    end

    if state == "starting" then
      if not (rec and rec:running()) then
        local r = rec and rec:wait() or {}
        return fail("mic", listen.reason(r.stderr) or tostring(rec_error or "The recorder stopped"))
      end
      -- A microphone can take a second or two to start (Bluetooth, say).
      if util.size(file) < 2048 and os.time() - since < 5 then return end
      state, since = spec.phone and "connecting" or "listening", os.time()
      note = indicator.note(spec.block, spec.session, indicator.MIC .. " " .. state, path("label.json"))
      show()
    elseif state == "connecting" then
      if audio.connected(spec.at or spec.session, audio.MIC) then
        state = "listening"
        note(indicator.MIC .. " listening")
      elseif os.time() - since >= 8 then
        local known = util.device((((spec.client and rex.call("client.inspect", { client_id = spec.client }) or {}).client or {}).info or {}).label)
        return fail("phone", (known.mic or known.speaker == "yes") and audio.LET_GO or audio.NOT_TALKING)
      end
    end

    if state == "listening" then
      hear()
      if first == false then return fail("mic", "The recorder's file isn't 16 kHz mono") end
      phrases(false)
      if left == "client" then stop() end
      if not rec:running() then state, since = "full", os.time() end
    elseif state == "full" and os.time() - since >= M.PATIENCE then
      return finish("cancelled", { error = "nobody sent it" })
    end

    if wanted and (state == "listening" or state == "full") then
      if spec.phone then util.pause(0.4) end -- the last word may still be on its way
      stop()
      hear()
      phrases(true)
      queue.release()
      state, tries = "writing", 0
      note(indicator.PEN .. " writing")
      -- Don't wait for whisper to finish something that isn't the end.
      local last = words:job(true)
      if job and last and last.count ~= job.what.count then
        job.proc:kill()
        job = nil
      end
      show()
    end

    if job and not job.proc:running() then
      local text, err = listen.result(engine, job.proc:wait())
      if text then
        words:heard(job.what, text)
        trouble, tries = nil, 0
      else
        trouble, tries = err, tries + 1
      end
      job = nil
    end
    if not job and first and tries < 3 then
      -- When you stop to breathe, there may be more; when you fall silent, get
      -- the last words ready.
      local what = words:job(state == "writing" or found:quiet() >= 0.8)
      if what then start(what) end
    end
    if state == "writing" and not job and (words:done() or tries >= 3) then return deliver() end
  end

  -- A loop rather than a timer: Rex stops what a timer started as soon as the
  -- timer's function returns, and whisper takes longer than that.
  local n = 0
  while not over do
    local ok, err = pcall(tick)
    if not ok and not over then fail("talk", tostring(err)) end
    n = n + 1
    if not over then
      if n % 2 == 0 then show() end
      rex.sleep(0.1)
    end
  end

  -- Long enough for the buttons and the action to see how it went.
  rex.sleep(6)
  if (util.read_json(path("status.json")) or {}).id == id then
    os.remove(path("status.json"))
    os.remove(path("spec.json"))
  end
end

if rex.args and rex.args.talk then return run(rex.args.talk) end
return M
