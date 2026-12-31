-- The watcher: reads new replies aloud in the panes that have auto-read on.
--
-- It's started in the background, as `rex do main.lua --all script=watch token=NAME`, while there
-- are such panes, and ends when there are none. Every second and a half it looks at what the agent
-- in each of them is doing. When one goes from busy to idle, it runs roar_unread for that pane,
-- which queues the new reply after whatever is playing.

local util = require("roar.util")
local agents = require("roar.agents")

local EVERY = 1.5 -- seconds
-- Rex writes every call to its log, so a pane's program is asked for only now and then. In
-- between, the agent's own files say whether it's busy.
local WITH_AGENT, WITHOUT = 60, 10 -- seconds from one time to the next

local Watcher = {}
Watcher.__index = Watcher

function Watcher.new(args)
  local dir = util.state_dir()
  local saved = util.read_json(dir .. "/settings.json") or {}
  return setmetatable({
    dir = dir,
    token = args.token,
    opts = { claude_dir = args.claude_dir or saved.claude_dir },
    panes = {}, -- [block] = { session =, proc =, asked =, gone = how often it wasn't there, last = its status }
  }, Watcher)
end

function Watcher:blocks() return (util.read_json(self.dir .. "/auto.json") or {}).blocks or {} end

function Watcher:forget(block)
  self.panes[block] = nil
  local auto = util.read_json(self.dir .. "/auto.json") or {}
  if auto.blocks and auto.blocks[block] then
    auto.blocks[block] = nil
    util.write_json(self.dir .. "/auto.json", auto)
  end
end

-- "busy", "idle" or nil for the agent in a pane. `saved` is what auto.json has for it: its
-- session, or just `true` in older files.
function Watcher:status_of(block, pane, saved)
  local status = agents.status(pane.proc, self.opts)
  if os.time() - pane.asked < (status and WITH_AGENT or WITHOUT) then return status end
  pane.asked = os.time()
  pane.session = pane.session or type(saved) == "string" and saved or util.session_of(block)
  local proc, err
  if pane.session then proc, err = agents.foreground(block, pane.session) end
  if not pane.session or tostring(err):find("status=404", 1, true) then
    pane.session = util.session_of(block) -- moved to another session, or closed
    pane.gone = pane.session and 0 or pane.gone + 1
    if pane.gone >= 3 then self:forget(block) end
    return nil
  end
  if proc and pane.proc and proc.pid ~= pane.proc.pid then pane.last = nil end
  pane.proc, pane.gone = proc, 0
  return agents.status(proc, self.opts)
end

function Watcher:tick()
  if self.token and util.read(self.dir .. "/watch.token") ~= self.token then -- a newer one took over
    return rex.stop(0)
  end
  util.beat(self.dir .. "/watch.alive")
  local blocks = self:blocks()
  if next(blocks) == nil then
    os.remove(self.dir .. "/watch.alive")
    os.remove(self.dir .. "/watch.token")
    return rex.stop(0)
  end
  for block, saved in pairs(blocks) do
    local pane = self.panes[block] or { asked = 0, gone = 0 }
    self.panes[block] = pane
    local ok, status = pcall(self.status_of, self, block, pane, saved)
    if ok and status then
      local before = pane.last
      pane.last = status
      if before == "busy" and status == "idle" then
        local args = { block = block, session = pane.session, append = true, quiet = true }
        local _, err = rex.invoke(util.order("roar_unread", args))
        if err then util.log("warn", "auto-read: " .. tostring(err)) end
      end
    end
  end
end

local M = {}

function M.run(args)
  local watcher = Watcher.new(args)
  -- One that closed while no watcher ran is found out by status_of().
  rex.on("block_closed", function(_, ev) watcher:forget(ev.block_id) end)
  watcher:tick()
  rex.every(EVERY, function() watcher:tick() end)
end

return M
