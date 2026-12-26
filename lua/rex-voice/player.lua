-- rex-voice/player.lua: speaks the queue, one section at a time.
--
-- Started in the background by queue.lua as `rex do player.lua`. It runs the
-- speech engine once per section and watches the queue's files while it
-- speaks:
--   pos changed   skip: stop this section, go to the new one
--   gen changed   retired (pause, stop, or a new reading): stop and exit
-- When the queue runs out it gives the pane its label back and exits.
--
-- A phone lets go of Rex Speaker as soon as you leave Rex there. What it would miss waits: the
-- reading stops at that word, and goes on from there once the phone is back.
--
-- For an output the engine can't speak into, each section becomes an audio file first. Where
-- clips.lua can, it has made that already, and otherwise it's done here (`make` in speak.json).
-- The next one is made while this one plays, so there's no gap.

local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
package.path = root .. "/?.lua;" .. package.path

local util = require("util")
local queue = require("queue")
local indicator = require("indicator")
local audio = require("audio")
local clips = require("clips")

local d = queue.dir()
local mine = tonumber((rex.args or {}).gen) or queue.gen(d)
local spec = util.read_json(d .. "/speak.json")
if not spec or not spec.argv then return "no speak.json" end

local function current() return queue.gen(d) == mine end
local function beat() if current() then util.write(d .. "/alive", mine .. " " .. os.time()) end end
local function pos() return tonumber(util.read(d .. "/pos") or "") end

local folder = spec.make and util.mkdir(d .. "/clips")
local function clip(i) return folder and (folder .. "/" .. mine .. "-" .. i .. "." .. (spec.ext or "wav")) end

local function command(argv, i, file)
  local out = {}
  for k, v in ipairs(argv) do
    out[k] = v == "{file}" and queue.section_path(d, i) or v == "{clip}" and (file or clip(i)) or v
  end
  return out
end

-- What plays into Rex Speaker mustn't be killed (see play.js). It ends by itself once its input
-- is closed, also when this script is gone.
local asked = {} -- [command] = it ends that way
local function start(argv, from)
  if not spec.held then return rex.exec.start(argv, { stdout = false, stderr = false }) end
  if from and from > 0 then argv[#argv + 1] = string.format("from=%.2f", from) end
  argv[#argv + 1] = "held"
  local h = rex.exec.start(argv, { stdin = true, detach = true, stderr = false })
  if h then asked[h] = true end
  return h
end
local function silence(h) -- returns how far it got, in seconds, where that's known
  if asked[h] then
    -- On a busy Mac that can take a while. It's still not to be killed then: it's silent soon,
    -- and nothing waits for it.
    h:close_stdin()
    local r = h:wait(1)
    return r and tonumber(((r.stdout or ""):gsub("%s", "")))
  end
  h:kill()
  if spec.after_kill then rex.exec(spec.after_kill, { stdout = false, stderr = false }) end
end

-- Silence that keeps Rex Speaker open between sections; it ends with this
-- script.
local hush
local function keep_open()
  if spec.hush and not (hush and hush:running()) then
    hush = start(command(spec.hush))
  end
end

-- Does a device play Rex Speaker? Rex says so whenever that changes. This script does one thing
-- after the other, so it asks for what came in meanwhile, which takes no call to the server.
local listener = spec.held and spec.listener -- the session with the speaker
local there = true
local function listens() there = audio.connected(listener, audio.SPEAKER) end
local function changed(seconds)
  if rex.wait(audio.CHANGED, function(ev) return ev.flavor == "speaker" and ev.session_id == listener end, seconds) then
    while rex.wait(audio.CHANGED, nil, 0.001) do end -- only how it is now matters
    listens()
  end
end
if listener then
  rex.call("session.attach", { session_id = listener })
  if pcall(rex.on, audio.CHANGED, function() end) then listens() else listener = nil end
end

-- Wait for a command that's about section i. Returns "done", "failed", "moved" when
-- someone skipped, "retired", or "left" when the device is gone, and how far it got; for
-- the last three it was stopped.
local function follow(h, i)
  while true do
    local r = h:wait(0.15)
    if r and r.ok ~= false then return "done" end
    if r then return current() and "failed" or "retired" end -- stopped, its text went away
    beat()
    if not current() then return "retired", silence(h) end
    if pos() ~= i then silence(h); return "moved" end
    if listener then changed(0.001) end
    if not there then return "left", silence(h) end
  end
end

-- Where to go on in section i: a bit earlier than it stopped, since the last words may not have
-- been heard. queue.keep_place() has it for whoever plays this next.
local function keep(i, seconds, earlier)
  local from = seconds and math.max(0, seconds - earlier) or 0
  queue.keep_place(i, from)
  return from
end

-- The device is gone, and the reading got to `seconds` in section i. For a moment that's
-- nothing: it also lets go when you go from one tab to another. After that the reading is
-- paused, and for some minutes it goes on by itself once the device is back. Returns "back"
-- and where to go on, "retired", or "gone". `known`: it has been gone for longer.
local function wait_for_it(i, seconds, known)
  local since, paused = os.time(), false
  local from = keep(i, seconds, 1)
  if hush then silence(hush); hush = nil end
  while current() do
    changed(0.25)
    local gone = os.time() - since
    if there and not queue.held() then
      if paused then
        queue.back()
        util.log("info", "player: the device is back")
      end
      beat()
      return "back", pos() == i and from or 0
    elseif paused then
      if gone >= spec.patience then return "gone" end
    elseif known or gone >= spec.away then
      paused, from = true, keep(i, seconds, 3)
      queue.away()
      util.log("info", "player: the device is gone, so this waits for it")
    else
      beat()
    end
  end
  return "retired"
end

local making = {} -- [section] = the command that makes its file
local function make(i)
  if not spec.make or making[i] or not util.exists(queue.section_path(d, i)) then return end
  making[i] = rex.exec.start(command(spec.make, i), { stdout = false, stderr = false })
end

-- The same from clips.lua, for this section and the next two. The answer is like a command that
-- ends once the file is there.
local fast = spec.clips and clips.works(spec.clips)
local function ahead(i)
  local texts = {}
  for k = i, i + 2 do texts[#texts + 1] = util.read(queue.section_path(d, k)) end
  clips.want("play", spec.clips, texts)
  local coming, since = { kill = function() end }, os.time()
  function coming:wait()
    local file, no = clips.file(texts[1], spec.clips)
    if file or no then self.file = file; return { ok = file ~= nil } end
    if os.time() - since > 6 then fast = false; return { ok = false } end
    rex.sleep(0.05)
  end
  return coming
end

-- Speak section i, from some seconds into it. Returns what follow() does.
local function speak(i, from)
  local file
  if fast then
    local coming = ahead(i)
    local how = follow(coming, i)
    if how ~= "done" and how ~= "failed" then return how, from end
    file = coming.file
  end
  if spec.make and not file then
    make(i)
    local made = making[i] and follow(making[i], i) or "failed"
    if made ~= "done" then
      making[i] = nil -- it's only half there
      return made, from
    end
  end
  local h = start(command(spec.argv, i, file), from)
  if not fast then make(i + 1) end
  if not h then return "failed" end
  local how, seconds = follow(h, i)
  return how, seconds or from
end

beat()
local how
local from = queue.place(pos()) -- the last one may have stopped in the middle
while current() do
  keep_open()
  local i, seconds = pos(), nil
  if not i or not util.exists(queue.section_path(d, i)) then break end
  indicator.show(d, "playing", i, queue.count(d))
  if not current() then how = "retired"; break end

  if there then
    how, seconds = speak(i, from)
  else
    how, seconds = "left", from
  end
  from = 0
  if how == "retired" and seconds and queue.paused_since() then keep(i, seconds, 1) end
  if how == "left" then
    how, from = wait_for_it(i, seconds, spec.waits)
    spec.waits = nil
  end
  if how == "retired" or how == "gone" then break end
  if how == "failed" then
    util.log("warn", "player: couldn't play section " .. i)
    break
  end
  if how == "done" and pos() == i then util.write(d .. "/pos", tostring(i + 1)) end
end

if hush and hush:running() then silence(hush) end
for _, h in pairs(making) do
  if h:running() then h:kill() end
end
if spec.clips and fast == nil then clips.want("play", spec.clips, {}) end -- to know it the next time
if folder then rex.exec({ "find", folder, "-type", "f", "-name", mine .. "-*", "-delete" }, { stdout = false, stderr = false }) end

-- A retired player leaves the label and files to whoever retired it, and one whose device is
-- gone leaves it paused.
if how == "gone" then
  queue.give_up()
elseif how ~= "retired" and current() then
  indicator.clear(d)
  os.remove(d .. "/alive")
end
rex.stop(0) -- it has a handler, so it wouldn't end by itself
