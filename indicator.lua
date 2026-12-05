-- rex-voice/indicator.lua: shows what's being read in the pane's label,
-- so every Rex app viewing the session sees it:
--
--   ▶ 3/12 · shell     reading section 3 of 12
--   ⏸ 3/12 · shell     paused there
--   shell              done (the original label comes back)
--
-- player.lua updates the label as it moves from section to section; this
-- module picks the pane, remembers its own label, and handles pause and stop.
-- The pane is described by three files in the player's state folder:
--   ind_session, ind_block   which pane
--   ind_base                 its own label, JSON-escaped

local M = {}

local PLAY = "\226\150\182"   -- ▶
local PAUSE = "\226\143\184"  -- ⏸
local DOT = "\194\183"        -- ·
M.PLAY, M.PAUSE, M.DOT = PLAY, PAUSE, DOT

M.enabled = true

local function read(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

local function write(path, s)
  local f = io.open(path, "w")
  if not f then return end
  f:write(s)
  f:close()
end

-- A label with our prefix taken off, in case an earlier reading left one.
function M.base(label)
  label = label or ""
  return label:match("^" .. PLAY .. " %d+/%d+ " .. DOT .. " (.*)$")
      or label:match("^" .. PAUSE .. " %d+/%d+ " .. DOT .. " (.*)$")
      or label
end

function M.format(state, pos, n, base)
  local glyph = state == "paused" and PAUSE or PLAY
  return glyph .. " " .. pos .. "/" .. n .. " " .. DOT .. " " .. base
end

-- Session calls from a background script fail until the script attaches to
-- the session, so attach once and retry.
local function session_call(method, args)
  local r, err = rex.call(method, args)
  if not r and tostring(err):find("not attached", 1, true) then
    rex.call("session.attach", { session_id = args.session_id })
    r, err = rex.call(method, args)
  end
  return r, err
end

local function find_block(block_id, session_id)
  local sessions
  if session_id then
    sessions = { { session_id = session_id } }
  else
    local r = rex.call("session.list", {})
    sessions = (r and r.sessions) or {}
  end
  for _, s in ipairs(sessions) do
    local r = session_call("session.list_blocks", { session_id = s.session_id })
    for _, b in ipairs((r and r.blocks) or {}) do
      if b.block_id == block_id then return s.session_id, b.label or "" end
    end
  end
  return nil
end

local function set_label(session_id, block_id, label)
  return session_call("session.set_block_label", { session_id = session_id, block_id = block_id, label = label })
end

local function target(dir)
  local block = read(dir .. "/ind_block")
  if not block or block == "" then return nil end
  local base = rex.json.decode('"' .. (read(dir .. "/ind_base") or "") .. '"') or ""
  return read(dir .. "/ind_session"), block, base
end

-- Give the pane its own label back and forget it.
function M.clear(dir)
  local session, block, base = target(dir)
  if session then pcall(set_label, session, block, base) end
  os.remove(dir .. "/ind_session")
  os.remove(dir .. "/ind_block")
  os.remove(dir .. "/ind_base")
end

-- Point the indicator at the pane being read.
function M.attach(dir, block_id, session_id)
  if not M.enabled or not block_id then return end
  local _, old = target(dir)
  if old == block_id then return end
  M.clear(dir)
  local ok, session, label = pcall(find_block, block_id, session_id)
  if not ok or not session then return end
  local escaped = rex.json.encode(M.base(label)):sub(2, -2)
  write(dir .. "/ind_session", session)
  write(dir .. "/ind_block", block_id)
  write(dir .. "/ind_base", escaped)
end

-- Show `state` ("playing" or "paused") at section pos of n.
function M.show(dir, state, pos, n)
  local session, block, base = target(dir)
  if not session or n == 0 then return end
  pcall(set_label, session, block, M.format(state, math.min(pos, n), n, base))
end

return M
