-- rex-voice/queue.lua: the play queue, from the actions' side.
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
--   speak.json           the engine command player.lua runs per section
--   key                  identifies what's queued, to resume the same reading
--   block                the pane the queue was read from
--   paused               present while paused, so play resumes and new
--                        replies wait instead of starting

local here = (...):match("^(.*)%.[^.]+$")
local function need(name) return require(here and (here .. "." .. name) or name) end
local util = need("util")
local render = need("render")
local indicator = need("indicator")

local M = {}

function M.dir()
  local d = util.state_dir("player")
  util.mkdir(d .. "/queue")
  return d
end

function M.section_path(d, i)
  return string.format("%s/queue/%04d.txt", d, i)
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

function M.playing()
  return alive(M.dir())
end

local function start(settings)
  local d = M.dir()
  if alive(d) then return true end
  local engine, err = render.engine(settings)
  if not engine then return nil, err end
  util.write_json(d .. "/speak.json", {
    argv = engine.argv("{file}", settings),
    after_kill = engine.after_kill,
  })
  local g = bump(d)
  os.remove(d .. "/paused")
  util.write(d .. "/alive", g .. " " .. os.time()) -- claim it before it starts
  local h, serr = util.spawn("player.lua")
  if not h then return nil, serr end
  return true
end

-- Stop speaking, keeping the place so play can resume.
function M.pause()
  local d = M.dir()
  if not alive(d) then return false end
  bump(d)
  util.write(d .. "/paused", "1")
  indicator.show(d, "paused", math.min(pos(d), count(d)), count(d))
  return true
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

-- Stop and forget the queue.
function M.stop()
  local d = M.dir()
  bump(d)
  indicator.clear(d)
  for i = 1, count(d) do os.remove(M.section_path(d, i)) end
  os.remove(d .. "/pos")
  os.remove(d .. "/key")
  os.remove(d .. "/block")
  os.remove(d .. "/paused")
end

-- Replace the queue with `sections` and play from the top. When `key`
-- matches what is already queued and unfinished, resume instead.
-- `where` = { block = , session = } names the pane to show progress on.
function M.play(sections, settings, key, where)
  local d = M.dir()
  if key and util.read(d .. "/key") == key and pos(d) <= count(d) then
    return start(settings)
  end
  M.stop()
  if where then indicator.attach(d, where.block, where.session) end
  if where and where.block then util.write(d .. "/block", where.block) end
  for i, s in ipairs(sections) do util.write(M.section_path(d, i), s) end
  util.write(d .. "/pos", "1")
  if key then util.write(d .. "/key", key) end
  return start(settings)
end

-- Add sections after whatever is queued; start if nothing is playing.
-- While paused they just join the queue, to be heard on resume.
function M.append(sections, settings, where)
  local d = M.dir()
  local n = count(d)
  local paused = util.exists(d .. "/paused")
  if not alive(d) and not paused and pos(d) > n then
    -- Finished queue: start fresh so old sections don't replay.
    return M.play(sections, settings, nil, where)
  end
  for i, s in ipairs(sections) do util.write(M.section_path(d, n + i), s) end
  if not util.read(d .. "/pos") then util.write(d .. "/pos", tostring(n + 1)) end
  os.remove(d .. "/key")
  if paused then
    indicator.show(d, "paused", math.min(pos(d), count(d)), count(d))
    return true
  end
  if not alive(d) then return start(settings) end
  return true
end

-- Go to section `target` and keep playing from there.
function M.go(target, settings)
  local d = M.dir()
  local n = count(d)
  if n == 0 then return false end
  target = math.max(1, math.min(n, target))
  util.write(d .. "/pos", tostring(target))
  if not alive(d) then start(settings) end -- a running player notices pos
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

function M.status()
  local d = M.dir()
  return { playing = alive(d), pos = pos(d), count = count(d) }
end

return M
