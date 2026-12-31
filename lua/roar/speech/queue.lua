-- The play queue, from the actions' side.
--
-- Text is split into sections and written one per file. player.lua, run in
-- the background with `rex do`, speaks them in order. That's what makes
-- pause, resume and skipping instant: the actions only change files, and the
-- player notices within a fraction of a second.
--
-- State in <state>/player/:
--   queue/0001.txt ...   one section per file
--   pos                  the section playing, or next to play
--   gen                  bumped to retire the running player (pause, stop,
--                        new reading); a player whose gen is stale exits
--   alive                "<gen> <time>", rewritten by the player as it runs
--   speak.json           the engine command player.lua runs per section, with
--                        `make`, the one that makes its audio file first, if it takes
--                        one, and `clips`, for clips.lua, which does that faster; or, for
--                        the page on a phone, the one window/sounds.lua makes a section's audio
--                        file with
--   clips/               those files of player.lua
--   page                 the gen in which that page is to speak, instead of
--                        player.lua
--   key                  identifies what's queued, to resume the same reading
--   reading              a new name each time the queue is replaced, and "since <time>"
--                        while that's being done; see M.whole
--   block, session       the pane the queue was read from
--   prompt               what you had asked there, for the page to show
--   turn.json            which of the agent's replies it is, see agents.reply()
--   paused               present while paused, so play resumes and new
--                        replies wait instead of starting: since when, see utc()
--   at.json              how far it had got in the section it stopped in
--   away                 present, beside paused, while the player waits for a phone to
--                        be back: you left Rex on it, and with that its sound ended
--   ready.json           present, beside paused, while the queue is only there to be
--                        looked at: what to mark as heard once it plays
--   hold                 "<time> <file>": Talk is recording into that file,
--                        and nothing starts speaking until it's done
--   waiting              present when something would have started meanwhile

local util = require("roar.util")
local render = require("roar.speech.render")
local indicator = require("roar.speech.indicator")

local M = {}

function M.dir()
  local d = util.state_dir("player")
  util.mkdir(d .. "/queue")
  return d
end

function M.section_path(d, i)
  return string.format("%s/queue/%04d.txt", d, i)
end

-- The time as agents write it in their transcripts, "2026-12-23T16:37:12.345Z", to compare. Rex
-- before 1.1 has only whole seconds. There it's the end of this one, or what you asked a moment
-- before would seem to be newer.
local function utc()
  local now = (rex.time or {}).now and rex.time.now() or os.time() + 0.9995
  return os.date("!%Y-%m-%dT%H:%M:%S", math.floor(now)) .. string.format(".%03dZ", math.floor(now % 1 * 1000))
end

local function count(d)
  local n = 0
  while util.exists(M.section_path(d, n + 1)) do n = n + 1 end
  return n
end
M.count = count

local function pos(d)
  return tonumber(util.read(d .. "/pos") or "") or 1
end

local function gen(d)
  return tonumber(util.read(d .. "/gen") or "") or 0
end
M.gen = gen

local function bump(d)
  local g = gen(d) + 1
  util.write(d .. "/gen", tostring(g))
  return g
end

-- A player is running for the current gen and has checked in lately.
local function alive(d)
  local g, t = (util.read(d .. "/alive") or ""):match("^(%d+) (%d+)")
  return g ~= nil and tonumber(g) == gen(d) and os.time() - tonumber(t) <= 3
end

-- Does the page on a phone speak the queue, rather than player.lua?
local function on_page(d)
  return (util.read_json(d .. "/speak.json") or {}).page == true
end

-- Is something being read? The second value is true when the page on a phone
-- reads it.
function M.playing()
  local d = M.dir()
  if not alive(d) then return false end
  return true, on_page(d)
end

local function launch(d)
  local g = bump(d)
  os.remove(d .. "/paused")
  os.remove(d .. "/away")
  os.remove(d .. "/ready.json")
  if on_page(d) then return util.write(d .. "/page", tostring(g)) end -- window/sounds.lua is watching for it
  util.write(d .. "/alive", g .. " " .. os.time()) -- claim it before it starts
  local h, err = util.spawn("player", "gen=" .. g) -- a pause may come before it has begun
  if not h then return nil, err end
  return true
end

-- Is Talk recording? It has a few seconds to start; after that its file has
-- to be growing, because a Talk that was cut short leaves its hold behind.
local function held(d)
  local since, file = (util.read(d .. "/hold") or ""):match("^(%d+) (.+)$")
  if not since then return false end
  if os.time() - tonumber(since) < 6 or util.growing(file) then return true end
  os.remove(d .. "/hold")
  return false
end

function M.held() return held(M.dir()) end

local function start(settings)
  local d = M.dir()
  if alive(d) then return true end
  local engine, err = render.engine(settings)
  if not engine then return nil, err end
  if settings.page then
    if not engine.to_file then return nil, engine.name .. " can't make audio files" end
    local ext = engine.ext or "wav"
    util.write_json(d .. "/speak.json", {
      page = true, ext = ext, argv = engine.to_file("{file}", "{out}." .. ext, settings),
      clips = engine.clips and engine.clips(settings) or nil,
    })
  else
    if not settings.streaming then settings = render.usable(engine, settings) end -- that one is there
    local by_file = engine.by_file and engine.by_file(settings.device, settings.voice)
    util.write_json(d .. "/speak.json", {
      argv = by_file and engine.play("{clip}", settings.device) or engine.argv("{file}", settings),
      make = by_file and engine.to_file("{file}", "{clip}", settings) or nil,
      ext = by_file and engine.sound or nil,
      clips = by_file and engine.clips and engine.clips(settings) or nil,
      after_kill = engine.after_kill,
      held = by_file or nil,
      -- A device may listen to Rex Speaker only while something plays into it:
      -- silence keeps it there from one section to the next.
      hush = settings.streaming and engine.hush and engine.hush(settings.device, 600) or nil,
      -- The session whose speaker it is, how long that device can be gone before this is
      -- paused, and how long it then goes on by itself when it's back.
      listener = settings.streaming and settings.listener or nil,
      away = M.AWAY, patience = settings.patience or M.PATIENCE,
      waits = settings.patience and true or nil, -- it's known to be gone
    })
  end
  if held(d) then
    util.write(d .. "/waiting", "1")
    return true
  end
  return launch(d)
end

-- Keep the player quiet while Talk records into `file`, so the reading isn't
-- recorded; release() starts whatever asked to play meanwhile.
function M.hold(file)
  util.write(M.dir() .. "/hold", os.time() .. " " .. file)
end

function M.release()
  local d = M.dir()
  os.remove(d .. "/hold")
  if not util.exists(d .. "/waiting") then return end
  os.remove(d .. "/waiting")
  if pos(d) <= count(d) and not alive(d) then launch(d) end
end

-- Carry on in the same way as before, from section `target`. window/orders.lua does so when
-- a phone that was out of reach is back.
function M.carry_on(target)
  local d = M.dir()
  util.write(d .. "/pos", tostring(target))
  return launch(d)
end

-- Stop speaking, keeping the place so play can resume.
function M.pause(starting) -- `starting`: it was only just begun, so its player may not have checked in yet
  local d = M.dir()
  if not alive(d) and not (starting and pos(d) <= count(d)) then
    if util.exists(d .. "/away") then bump(d); os.remove(d .. "/away") end -- then nothing goes on by itself
    return false
  end
  bump(d)
  util.write(d .. "/paused", utc())
  indicator.show(d, "paused", math.min(pos(d), count(d)), count(d))
  return true
end

-- The same for another to go on from there at once: what plays into Rex Speaker takes a moment
-- to say where it stopped.
function M.hand_over()
  local d = M.dir()
  os.remove(d .. "/at.json")
  if not M.pause() or not (util.read_json(d .. "/speak.json") or {}).held then return end
  for _ = 1, 16 do
    if util.exists(d .. "/at.json") then return end
    util.pause(0.05)
  end
end

-- For player.lua: the device it plays on is gone, it's back, or it was gone for too long.
M.AWAY, M.PATIENCE = 3, 300 -- seconds until the first, and from there to the last
function M.away()
  local d = M.dir()
  util.write(d .. "/away", tostring(gen(d)))
  util.write(d .. "/paused", utc())
  os.remove(d .. "/alive")
  indicator.show(d, "paused", math.min(pos(d), count(d)), count(d))
end
function M.back()
  local d = M.dir()
  os.remove(d .. "/away")
  os.remove(d .. "/paused")
end
function M.give_up() os.remove(M.dir() .. "/away") end

-- Where to go on in section `i`, in seconds from its start. place() is for whoever plays it
-- next, and forgets it.
function M.keep_place(i, seconds)
  local d = M.dir()
  util.write_json(d .. "/at.json", { reading = util.read(d .. "/reading"), section = i, seconds = seconds })
end
function M.place(i)
  local d = M.dir()
  local at = util.read_json(d .. "/at.json")
  os.remove(d .. "/at.json")
  return at and at.section == i and at.reading == util.read(d .. "/reading") and at.seconds or 0
end

-- Since when something is paused, see utc(), or nil.
function M.paused_since()
  local d = M.dir()
  return not alive(d) and pos(d) <= count(d) and util.read(d .. "/paused") or nil
end

-- Paused partway through a reading of `block`'s pane?
function M.paused(block)
  local d = M.dir()
  if not util.exists(d .. "/paused") or pos(d) > count(d) then return false end
  return (util.read(d .. "/block") or "") == (block or "")
end

-- Pick up a paused reading at the section it stopped in.
function M.resume(settings)
  return start(settings)
end

-- `reading` is the last file to be written, or removed, and says until then that it isn't over.
local function empty(d)
  util.write(d .. "/reading", "since " .. os.time())
  bump(d)
  indicator.clear(d)
  for i = 1, count(d) do os.remove(M.section_path(d, i)) end
  for _, file in ipairs({
    "pos", "key", "block", "session", "prompt", "turn.json", "ids.json", "paused", "ready.json", "waiting", "away",
    "at.json",
  }) do
    os.remove(d .. "/" .. file)
  end
end

-- Stop and forget the queue.
function M.stop()
  local d = M.dir()
  empty(d)
  os.remove(d .. "/reading")
end

-- `marker` is for a queue that's only there to be looked at.
local function put(d, sections, key, where, from, marker)
  empty(d)
  if where then indicator.attach(d, where.block, where.session) end
  for _, name in ipairs({ "block", "session", "prompt" }) do
    if where and where[name] then util.write(d .. "/" .. name, where[name]) end
  end
  if where and where.turn then util.write_json(d .. "/turn.json", where.turn) end
  if where and where.ids then util.write_json(d .. "/ids.json", where.ids) end
  for i, s in ipairs(sections) do util.write(M.section_path(d, i), s) end
  util.write(d .. "/pos", tostring(from or 1))
  if key then util.write(d .. "/key", key) end
  if marker then
    util.write_json(d .. "/ready.json", marker)
    util.write(d .. "/paused", utc())
  end
  util.write(d .. "/reading", os.time() .. "-" .. math.random(1e9))
end

-- Replace the queue with `sections` and play from section `from`, or the top. When
-- `key` matches what is already queued and unfinished, resume instead.
-- `where` = { block =, session =, prompt =, turn =, ids = } names the pane to show progress on,
-- what you had asked there, which reply this is, and the message each section is from.
function M.play(sections, settings, key, where, from)
  local d = M.dir()
  if key and util.read(d .. "/key") == key and pos(d) <= count(d) then
    return start(settings)
  end
  put(d, sections, key, where, from)
  return start(settings)
end

-- Put `sections` in the queue to be looked at, as if paused at `from`. `marker` is
-- for when it's played after all; see unheard().
function M.ready(sections, key, where, from, marker)
  local d = M.dir()
  if key and util.read(d .. "/key") == key then return end
  put(d, sections, key, where, from, marker or {})
end

-- The reply in the queue may have got longer since. With `sections` being all of it, what's new
-- goes at the end. Returns whether it's the same reply, by the id in `where.turn`, and if there
-- was anything new.
function M.grow(sections, key, where)
  local d = M.dir()
  local turn = util.read_json(d .. "/turn.json")
  if not (turn and where.turn) or turn.id ~= where.turn.id then return false end
  if util.read(d .. "/block") ~= where.block then return false end
  local n = count(d)
  for i = 1, n do
    if util.read(M.section_path(d, i)) ~= sections[i] then return false end
  end
  if #sections == n then return true, false end
  for i = n + 1, #sections do util.write(M.section_path(d, i), sections[i]) end
  if where.ids then util.write_json(d .. "/ids.json", where.ids) end
  util.write(d .. "/key", key)
  if util.exists(d .. "/paused") then indicator.show(d, "paused", math.min(pos(d), #sections), #sections) end
  return true, true
end

-- The marker of a queue that's ready and hasn't been played; nil for any other.
function M.unheard() return util.read_json(M.dir() .. "/ready.json") end

-- Add sections after whatever is queued; start if nothing is playing.
-- While paused they just join the queue, to be heard on resume.
function M.append(sections, settings, where)
  local d = M.dir()
  local n = count(d)
  local paused = util.exists(d .. "/paused")
  if not alive(d) and (M.unheard() or (not paused and pos(d) > n)) then
    -- Finished, or only there to be looked at: start fresh so old sections don't play.
    return M.play(sections, settings, nil, where)
  end
  for i, s in ipairs(sections) do util.write(M.section_path(d, n + i), s) end
  local ids = M.ids()
  for i = #ids + 1, n do ids[i] = false end
  for i = 1, #sections do ids[n + i] = where and where.ids and where.ids[i] or false end
  util.write_json(d .. "/ids.json", ids)
  if not util.read(d .. "/pos") then util.write(d .. "/pos", tostring(n + 1)) end
  os.remove(d .. "/key")
  if paused then
    indicator.show(d, "paused", math.min(pos(d), count(d)), count(d))
    return true
  end
  if not alive(d) then return start(settings) end
  return true
end

-- Go to section `target` and keep playing from there. With no `settings`
-- (the asking device can't play) it only moves the place.
function M.go(target, settings)
  local d = M.dir()
  local n = count(d)
  if n == 0 then return false end
  target = math.max(1, math.min(n, target))
  os.remove(d .. "/at.json") -- from its beginning
  util.write(d .. "/pos", tostring(target))
  if settings and not alive(d) then start(settings) end -- a running player notices pos
  return target, n
end

-- Move by `delta` sections.
function M.skip(delta, settings)
  local d = M.dir()
  return M.go(math.min(pos(d), count(d)) + delta, settings)
end

-- The queued sections' text, for the section picker.
function M.sections()
  local d = M.dir()
  local out = {}
  for i = 1, count(d) do out[i] = util.read(M.section_path(d, i)) or "" end
  return out
end

-- The messages they are from, by their names in agents/chat.lua; false where that isn't known.
function M.ids() return util.read_json(M.dir() .. "/ids.json") or {} end

-- What the player is doing. `n` is the number of sections, if known.
function M.status(n)
  local d = M.dir()
  return {
    playing = alive(d), away = util.exists(d .. "/away"), pos = pos(d), count = n or count(d),
    block = util.read(d .. "/block"), session = util.read(d .. "/session"),
    prompt = util.read(d .. "/prompt"), turn = util.read_json(d .. "/turn.json"),
  }
end

-- The name of what's queued, or nil. The second value is true while that's just being
-- replaced, which is over in a moment, unless whoever did it was cut short.
function M.reading()
  local name = util.read(M.dir() .. "/reading")
  local since = (name or ""):match("^since (%d+)$")
  if not since then return name, false end
  return nil, os.time() - tonumber(since) < 3
end

-- M.status() with that name as `reading`, or nil while it's being replaced: then what's there
-- isn't all of it, and it's best to look again in a moment.
function M.whole(n)
  local name, busy = M.reading()
  if busy then return nil end
  local st = M.status(n)
  local after, busy_now = M.reading()
  if busy_now or after ~= name then return nil end
  st.reading = name
  return st
end

return M
