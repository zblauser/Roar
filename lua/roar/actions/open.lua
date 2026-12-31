-- Opens and closes what Roar has in Rex: the voice pane, for all your agents, in a tab of its own
-- or beside another pane; and the strip of buttons, along the bottom of a tab, for the pane there.
-- Both are the same program, in pane/.
--
-- In <state>/:
--   voice.json    the voice panes there are, and when each was opened
--   bars.json     when each pane, or strip, last said that it works
--   picked.json   the pane the voice pane is for, when that was picked somewhere else

local util = require("roar.util")
local settings = require("roar.settings")
local route = require("roar.route")
local notice = require("roar.actions.notice")
local read = require("roar.actions.read")
local join = require("roar.speech.join")
local render = require("roar.speech.render")
local window = require("roar.window")

local M = {}

M.STRIP = join.LABEL -- the labels of their panes
M.PANE = "Roar"

local SHELL = "com.superlogical.terminal.shell"

-- The terminal hands over each key and click as it comes, Control-C too. The program begins again
-- when it says so, by the status 3 (see pane/renew.lua).
local RUN = 'stty -echo -icanon -icrnl -isig min 1 time 0; while "$0" "$@" 2>/dev/null; [ $? = 3 ]; do :; done'

-- What either pane runs. `block` is the pane it's for; `own` makes it the voice pane, which
-- belongs to no other.
function M.command(block, session, own)
  local s = settings.get()
  local command = {
    "sh", "-c", RUN, util.rex_bin(), "do", util.root() .. "/main.lua", "--all", "script=pane", "session=" .. session,
  }
  if block then command[#command + 1] = "block=" .. block end
  if own then command[#command + 1] = "own=true" end
  if s.look == "text" or s.look == "drawn" then command[#command + 1] = "look=" .. s.look end
  if s.claude_dir then command[#command + 1] = "claude_dir=" .. s.claude_dir end
  return command
end

local function pane_of(label, block, session, own)
  local options = { shell = "none", command = M.command(block, session, own) }
  return { block = { flavor = SHELL, label = label, options = options } }
end

local function works(block) return os.time() - (util.recall("bars")[block] or 0) <= 15 end

-- From now on the voice pane and the buttons are for this one.
function M.pick(block, session)
  util.keep("picked", { block = block, session = session, at = os.time() .. "-" .. math.random(1e9) })
end

local function close(block, session)
  local r, err = rex.call("block.close", { session_id = session, block_id = block })
  return r ~= nil, err
end

local function not_here(what)
  notice.show(what .. " needs macOS or Linux", "The keys and the command palette work here")
  return { ok = false, error = "not on Windows" }
end

-- The voice pane --------------------------------------------------------------------

-- Have the asking device show this pane, or whoever is looking at the session if a script asks.
local function go_to(ctx, session, tab, block)
  rex.call("session.focus_window", { session_id = session, window_id = tab })
  rex.call("session.focus_block", { session_id = session, block_id = block })
  if not ctx.buttons and route.offers(route.asker(ctx), { "session.select" }) then
    rex.client.queue("session.select", { session_id = session, window_id = tab })
  end
end

-- On an iPhone or iPad the window is the better of the two: a page is drawn and scrolled by the
-- device itself. So there that's what opens, unless the settings say how the pane is to look.
local function by_window(ctx, args)
  local s = settings.get()
  if args.side or s.look == "text" or s.look == "drawn" then return false end
  return route.platform(ctx) == "ios" and route.offers(route.asker(ctx), route.OPEN) ~= nil
    and window.missing((render.engine(s))) == nil
end

-- Every pane in a session's tabs: { block =, label =, tab = }.
local function panes_in(session)
  local out = {}
  for _, tab in ipairs((rex.call("session.view", { session_id = session }) or {}).windows or {}) do
    for _, layer in ipairs(tab.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        out[#out + 1] = { block = b.block_id, label = b.label, tab = tab.window_id }
      end
    end
  end
  return out
end

local function remember(block)
  local known, now = util.recall("voice"), {}
  for _, p in ipairs(util.all_panes()) do now[p.block] = known[p.block] end
  now[block] = os.time()
  util.keep("voice", now)
end

-- Open the voice pane, or go to the one this session has. It belongs to no other pane, so it stays
-- when those close, and Rex moves it anywhere: beside another one, into another tab or floating
-- over them. It begins with the pane this is asked from. args.side puts it beside that one
-- instead: "left", "right", "up" or "down". One that hangs, or that a restart of Rex left behind,
-- makes way for a new one.
function M.pane(ctx, args)
  ctx, args = ctx or {}, args or {}
  local block, session = args.block or ctx.block_id, args.session or ctx.session_id
  local ours = util.recall("voice")
  if by_window(ctx, args) then
    if ours[block] then
      local picked = util.recall("picked")
      block, session = picked.block, picked.session or session
    end
    return read.window(ctx, { block = block, session = session })
  end
  if util.windows then return not_here("The voice pane") end
  if not session then return { ok = false, error = "no session" } end

  for _, p in ipairs(panes_in(session)) do
    if p.block == block and (ours[block] or p.label == M.STRIP) then block = nil end -- it's for others
    if ours[p.block] and (works(p.block) or os.time() - ours[p.block] <= 10) then
      if block and block ~= p.block then M.pick(block, session) end
      go_to(ctx, session, p.tab, p.block)
      return { ok = true, block = p.block, already = true }
    elseif ours[p.block] then
      close(p.block, session)
    end
  end

  local layout, side, r, err = pane_of(M.PANE, block, session, true), block and args.side, nil, nil
  if side then
    r, err = rex.call("session.new_split", {
      session_id = session, anchor_id = block, focus = true, layout = layout,
      direction = (side == "up" or side == "down") and "vertical" or "horizontal",
      side = (side == "up" or side == "left") and "before" or "after",
    })
  else
    r, err = rex.call("session.new_window", {
      session_id = session, window_label = M.PANE, focus = true, layout = layout,
    })
  end
  if not r then
    util.log("warn", "voice pane: " .. tostring(err))
    return { ok = false, error = err }
  end
  local made = r.block_ids and r.block_ids[1]
  remember(made)
  if r.window_id and not side then go_to(ctx, session, r.window_id, made) end
  return { ok = true, block = made }
end

-- The strip -------------------------------------------------------------------------

function M.tab_of(block, session)
  for _, tab in ipairs((rex.call("session.view", { session_id = session }) or {}).windows or {}) do
    for _, layer in ipairs(tab.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == block then return tab end
      end
    end
  end
end

-- In a tab from session.view: the pane that is its strip, if any; what to put a new one under,
-- which is the whole of its layout; and how much of the tab's height `block` has.
function M.place(tab, block)
  local strip, anchor
  local height = 1
  local function look(node)
    if node.block_id == block and node.rect then height = node.rect[4] end
    if node.split then
      look(node.split.before)
      look(node.split.after)
    end
  end
  for _, layer in ipairs(tab.layers or {}) do
    for _, b in ipairs(layer.blocks or {}) do
      if b.label == M.STRIP then strip = b.block_id end
    end
    if layer.kind == "tiled" and layer.layout then
      anchor = layer.layout.split and layer.layout.split.split_id or layer.layout.block_id
      look(layer.layout)
    end
  end
  return strip, anchor, height
end

-- Are the buttons in view beside this pane? An iPhone shows one pane at a time.
function M.strip_in_view(ctx, block, session)
  local tab = M.tab_of(block, session)
  return tab ~= nil and M.place(tab, block) ~= nil and not window.is_iphone(route.device(ctx))
end

-- Open or close the strip. On an iPhone, which shows one pane at a time, it's the voice pane.
-- One that hangs, or is from a version before this one, makes way for a new one.
function M.toggle_strip(ctx, args)
  ctx, args = ctx or {}, args or {}
  local block, session = args.block or ctx.block_id, args.session or ctx.session_id
  if window.is_iphone(route.device(ctx)) then
    if not util.recall("voice")[block] then return M.pane(ctx, args) end
    local ok, err = close(block, session)
    return { ok = ok, buttons = false, error = err }
  end
  if util.windows then return not_here("The strip of buttons") end

  local tab = block and M.tab_of(block, session)
  local strip = tab and M.place(tab, block)
  if strip and strip ~= block and not works(strip) then
    close(strip, session)
    tab = M.tab_of(block, session)
    strip = tab and M.place(tab, block)
  end
  if not tab then return { ok = false, error = "no pane" } end
  if strip then
    local ok, err = close(strip, session)
    return { ok = ok, buttons = false, error = err }
  end

  local _, anchor, height = M.place(tab, block)
  local rows = (util.block_call("size", block, session) or {}).rows or 40
  local tall = rows / math.max(0.1, height) -- the tab's height, in rows
  local r, err = rex.call("session.new_split", {
    session_id = session, anchor_id = anchor, direction = "vertical", side = "after", focus = false,
    ratio = 1 - math.max(0.05, math.min(0.2, 6 / tall)), -- about right for three rows; pane/size.lua fits it
    layout = pane_of(M.STRIP, block, session),
  })
  if not r then
    util.log("warn", "buttons: " .. tostring(err))
    return { ok = false, error = err }
  end
  return { ok = true, buttons = true, block = r.block_ids and r.block_ids[1] }
end

return M
