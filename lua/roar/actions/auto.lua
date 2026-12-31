-- Auto-read: the switch, and the watcher (speech/watch.lua) that does it in the background while
-- any pane has it on.

local util = require("roar.util")
local settings = require("roar.settings")
local agents = require("roar.agents")
local route = require("roar.route")
local notice = require("roar.actions.notice")
local play = require("roar.actions.play")

local M = {}

-- Have the watcher run if there's anything to watch. Each one gets a token, which begins with the
-- version it runs, and ends when its own is no longer the current one: so there's never more than
-- one, and after an update a new one takes over.
--
-- This isn't done from setup(), which also runs on every `rex config check`: after a restart of
-- Rex the watcher comes back the first time any of Roar's actions runs.
function M.ensure_watcher()
  local blocks = util.recall("auto").blocks
  if not blocks or next(blocks) == nil then return end
  local dir, mine = util.state_dir(), util.VERSION .. "-"
  local running = util.alive(dir .. "/watch.alive", 5) and util.read(dir .. "/watch.token") or ""
  if running:sub(1, #mine) == mine then return end
  local token = mine .. os.time() .. "-" .. math.random(1e9)
  util.write(dir .. "/watch.token", token)
  util.beat(dir .. "/watch.alive") -- claim it before it starts
  local claude = settings.get().claude_dir
  util.spawn("watch", "--all", "token=" .. token, claude and "claude_dir=" .. claude or nil)
end

function M.toggle(ctx, args)
  ctx, args = ctx or {}, args or {}
  local block, session = args.block or ctx.block_id, args.session or ctx.session_id
  if not block then return { ok = false, error = "no pane" } end
  local auto = util.recall("auto")
  auto.blocks = auto.blocks or {}
  local on = not auto.blocks[block]
  auto.blocks[block] = on and (session or true) or nil -- the watcher runs outside any session
  util.keep("auto", auto)
  if on then -- what's there already isn't new
    local s = settings.get()
    s.session = session
    agents.catch_up(block, s)
  end
  M.ensure_watcher()

  if not (ctx.page or ctx.buttons) then -- those have a switch that shows it
    local _, where = route.playback(ctx, session)
    if route.PLAYS[where] then -- the confirmation is audio too
      local words = "Auto read " .. (on and "on" or "off") .. " for this pane."
      play.deliver(ctx, { words }, "append", block, session)
    elseif on then
      notice.show("Auto-read is on for this pane", "Replies play on the server's computer, not here")
    else
      notice.show("Auto-read is off for this pane")
    end
  end
  return { ok = true, auto = on, block = block }
end

return M
