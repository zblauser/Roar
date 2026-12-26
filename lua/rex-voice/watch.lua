-- rex-voice/watch.lua: the auto-read watcher.
--
-- Started in the background as `rex do watch.lua` while any pane has
-- auto-read on, and exits by itself when none does. Every second and a half
-- it looks at what the agent in each auto-read pane is doing; when one goes
-- from busy to idle, it runs voice_unread for that pane, which queues the
-- new reply after whatever is playing.
--
-- Agents report busy/idle through their adapter in agents.lua (Claude Code
-- today).

local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
package.path = root .. "/?.lua;" .. package.path

local util = require("util")
local agents = require("agents")

local state = util.state_dir()
local settings = util.read_json(state .. "/settings.json") or {}
local token = rex.args and rex.args.token
-- claude_dir from setup{} arrives as an argument; the palette's is in settings.json.
local claude_dir = (rex.args and rex.args.claude_dir) or settings.claude_dir
local opts = { claude_dir = claude_dir }

-- Rex writes every call to its log, so a pane's program is asked for only now
-- and then. In between, the agent's own files say whether it's busy.
local WITH_AGENT, WITHOUT = 60, 10 -- seconds from one time to the next
local panes = {} -- [block] = { session =, proc =, asked =, gone =, last = }

local function forget(block_id)
  panes[block_id] = nil
  local auto = util.read_json(state .. "/auto.json") or {}
  if auto.blocks and auto.blocks[block_id] then
    auto.blocks[block_id] = nil
    util.write_json(state .. "/auto.json", auto)
  end
end

-- "busy", "idle" or nil for the agent in a pane. `saved` is what auto.json has
-- for it: its session, or just `true` in older files.
local function status_of(block_id, p, saved)
  local status = agents.status(p.proc, opts)
  if os.time() - p.asked < (status and WITH_AGENT or WITHOUT) then return status end
  p.asked = os.time()
  p.session = p.session or (type(saved) == "string" and saved) or util.session_of(block_id)
  local proc, err
  if p.session then proc, err = agents.foreground(block_id, p.session) end
  if not p.session or tostring(err):find("status=404", 1, true) then
    p.session = util.session_of(block_id) -- moved to another session, or closed
    p.gone = p.session and 0 or p.gone + 1
    if p.gone >= 3 then forget(block_id) end
    return nil
  end
  if proc and p.proc and proc.pid ~= p.proc.pid then p.last = nil end
  p.proc, p.gone = proc, 0
  return agents.status(proc, opts)
end

local function tick()
  -- A newer watcher took over: leave it to that one.
  if token and util.read(state .. "/watch.token") ~= token then rex.stop(0); return end
  util.beat(state .. "/watch.alive")
  local auto = util.read_json(state .. "/auto.json") or {}
  local blocks = auto.blocks or {}
  if next(blocks) == nil then
    os.remove(state .. "/watch.alive")
    os.remove(state .. "/watch.token")
    rex.stop(0)
    return
  end
  for block_id, saved in pairs(blocks) do
    local p = panes[block_id] or { asked = 0, gone = 0 }
    panes[block_id] = p
    local ok, status = pcall(status_of, block_id, p, saved)
    if ok and status then
      local before = p.last
      p.last = status
      if before == "busy" and status == "idle" then
        local _, err = rex.invoke(util.order("voice_unread", { block = block_id, session = p.session, append = true, quiet = true }))
        if err then util.log("warn", "auto-read: " .. tostring(err)) end
      end
    end
  end
end

-- Forget panes that close. One that closed while no watcher ran is found out by
-- status_of.
rex.on("block_closed", function(_, ev) forget(ev.block_id) end)

tick()
rex.every(1.5, tick)
