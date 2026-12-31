-- Read Another Pane: any agent's, in any session, without going there.

local util = require("roar.util")
local settings = require("roar.settings")
local agents = require("roar.agents")
local all_panes = require("roar.agents.panes")
local route = require("roar.route")
local notice = require("roar.actions.notice")
local open = require("roar.actions.open")
local read = require("roar.actions.read")
local queue = require("roar.speech.queue")
local window = require("roar.window")

local M = {}

local STATUS = { blocked = "needs you", busy = "working", new = "new" }

-- The rows for the list, from agents/panes.lua. Their sessions are named only when there are
-- several. `here` is the pane it's opened from.
function M.rows(panes, here)
  local several = false
  for _, p in ipairs(panes) do several = several or p.session ~= panes[1].session end
  local items = {}
  for i, p in ipairs(panes) do
    local about = {}
    if several and p.place ~= "" then about[1] = p.place end
    if p.text and p.text ~= "" then about[#about + 1] = p.text end
    items[i] = {
      id = p.block, title = p.title, subtitle = table.concat(about, " · "), icon = "terminal",
      detail = STATUS[p.status] or p.new and STATUS.new or p.block == here and "this pane" or nil,
    }
  end
  return items
end

-- Would the asking device be heard from as things are, without a window to open first? And does
-- it play on a page?
local function audible(ctx, session)
  local where = route.sound(ctx.client_id, ctx.at or session)
  if where ~= "page" then return route.PLAYS[where] == true, false end
  local device = route.device(ctx)
  local there = window.on(device)
  return there ~= nil and there.ready == true and window.answers(device, there), true
end

-- Every agent's pane but Roar's own.
local function others()
  local s, ours, panes = settings.get(), util.recall("voice"), {}
  s.terminals = true
  for _, p in ipairs(all_panes.all(s)) do
    if not ours[p.block] and p.label ~= open.STRIP then panes[#panes + 1] = p end
  end
  return panes
end

-- Read one that's picked from the list; from then on the voice pane is for that one. args.pane is
-- one that was picked already, and args.list returns the list. With args.show it's only put in
-- view, unless something is being read here: then that goes on with this one.
function M.pick(ctx, args)
  ctx, args = ctx or {}, args or {}
  local block, session, here = args.pane, args.session, args.block or ctx.block_id
  if block then
    session = session or util.session_of(block)
  else
    local panes = others()
    local items = M.rows(panes, here)
    if args.list then
      for i, p in ipairs(panes) do items[i].session = p.session end
      return { ok = true, panes = panes, items = items }
    end
    if #panes == 0 then
      notice.show("No agent is running", "Claude Code's panes show up here")
      return { ok = false, error = "no agents" }
    end
    block = rex.ui.pick { title = "Read which pane?", placeholder = "Filter panes", items = items }
    if not block then return { ok = false } end
    for _, p in ipairs(panes) do
      if p.block == block then session = p.session end
    end
  end

  open.pick(block, session)
  if ctx.page or ctx.buttons then window.show(block, session) end
  -- The device that asks stays in its own session.
  ctx = {
    page = ctx.page, buttons = ctx.buttons, client_id = ctx.client_id, at = ctx.at or ctx.session_id,
    session_id = session, block_id = block,
  }
  local aloud = true
  if ctx.buttons then -- to look at another agent is no reason to open a window
    local can, on_page = audible(ctx, session)
    local playing, there = queue.playing()
    aloud = can and (not args.show or playing and there == on_page)
  end
  if ctx.page and not agents.detect(block, session) and not (util.doing(block, session) or {}).app then
    aloud = false -- a terminal is shown
  end
  local r
  if aloud then
    r = read.read(ctx, nil, { block = block, session = session, switch = true })
  else
    local s = settings.get()
    s.session = session
    r = read.ready(block, s, true)
  end
  r.block, r.session = block, session
  return r
end

return M
