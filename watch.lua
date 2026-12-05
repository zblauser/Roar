-- rex-voice/watch.lua: the auto-read watcher.
--
-- Started in the background as `rex do watch.lua` while any pane has
-- auto-read on, and exits by itself when none does. Every second and a half
-- it asks the agent in each auto-read pane what it's doing; when one goes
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
local last = {}

local function tick()
  util.beat(state .. "/watch.alive")
  local auto = util.read_json(state .. "/auto.json") or {}
  local blocks = auto.blocks or {}
  if next(blocks) == nil then
    os.remove(state .. "/watch.alive")
    rex.stop(0)
  end
  for block_id in pairs(blocks) do
    local ok, status = pcall(agents.status, block_id, settings)
    if not ok then status = nil end
    local before = last[block_id]
    last[block_id] = status
    if before == "busy" and status == "idle" then
      local _, err = rex.invoke("voice_unread", { block = block_id, append = true, quiet = true })
      if err then rex.log("warn", "rex-voice watch: " .. tostring(err)) end
    end
  end
end

-- Forget panes that close.
rex.on("block_closed", function(_, ev)
  local auto = util.read_json(state .. "/auto.json") or {}
  if auto.blocks and auto.blocks[ev.block_id] then
    auto.blocks[ev.block_id] = nil
    util.write_json(state .. "/auto.json", auto)
  end
  last[ev.block_id] = nil
end)

tick()
rex.every(1.5, tick)
