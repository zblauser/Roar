-- rex-voice/player.lua: speaks the queue, one section at a time.
--
-- Started in the background by queue.lua as `rex do player.lua`. It runs the
-- speech engine once per section and watches the queue's files while it
-- speaks:
--   pos changed   skip: stop this section, go to the new one
--   gen changed   retired (pause, stop, or a new reading): stop and exit
-- When the queue runs out it gives the pane its label back and exits.

local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
package.path = root .. "/?.lua;" .. package.path

local util = require("util")
local queue = require("queue")
local indicator = require("indicator")

local d = queue.dir()
local mine = queue.gen(d)
local spec = util.read_json(d .. "/speak.json")
if not spec or not spec.argv then return "no speak.json" end

local function current() return queue.gen(d) == mine end
local function beat() if current() then util.write(d .. "/alive", mine .. " " .. os.time()) end end
local function pos() return tonumber(util.read(d .. "/pos") or "") end

local function command(file)
  local argv = {}
  for i, v in ipairs(spec.argv) do argv[i] = (v == "{file}") and file or v end
  return argv
end

local function silence(h)
  h:kill()
  if spec.after_kill then rex.exec(spec.after_kill, { stdout = false, stderr = false }) end
end

beat()
local retired = false
while current() do
  local i = pos()
  if not i then break end
  local file = queue.section_path(d, i)
  if not util.exists(file) then break end
  indicator.show(d, "playing", i, queue.count(d))
  if not current() then retired = true; break end

  local h = rex.exec.start(command(file), { stdout = false, stderr = false })
  if not h then break end
  local moved = false
  while true do
    if h:wait(0.15) then break end
    beat()
    if not current() then silence(h); retired = true; break end
    if pos() ~= i then silence(h); moved = true; break end
  end
  if retired then break end
  if not moved and pos() == i then util.write(d .. "/pos", tostring(i + 1)) end
end

-- A retired player leaves the label and files to whoever retired it.
if not retired and current() then
  indicator.clear(d)
  os.remove(d .. "/alive")
end
