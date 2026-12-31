-- The panes with an agent, for a list to pick from.

local util = require("roar.util")
local agents = require("roar.agents")
local turns = require("roar.agents.turns")
local words = require("roar.agents.words")

local M = {}

-- What a terminal without an agent runs, and where: "make · ~/Code/api".
local SHELLS = {}
for name in ("sh bash zsh fish nu dash ksh tcsh pwsh login"):gmatch("%S+") do SHELLS[name] = true end

function M.running(proc)
  local name = (proc.argv0 or proc.path or ""):match("([^/\\]+)$") or ""
  name = name:gsub("^%-", ""):gsub("%.exe$", "")
  if name == "" or SHELLS[name] then name = "Terminal" end
  local home, cwd = os.getenv("HOME") or "\0", proc.cwd or ""
  if cwd == home then cwd = "~"
  elseif cwd:sub(1, #home + 1) == home .. "/" then cwd = "~" .. cwd:sub(#home + 1) end
  if #cwd > 40 then cwd = "…/" .. (cwd:match("([^/]+/[^/]+)$") or cwd:match("([^/]+)$") or "") end
  return name .. (cwd ~= "" and " · " .. cwd or "")
end

-- What's worth going to first: what waits for your answer, what's new and done, what's still at
-- work, what you've heard, and terminals without an agent.
local function urgency(p)
  if p.plain then return 4 end
  if p.status == "blocked" then return 0 end
  if p.status == "busy" then return 2 end
  return p.new and 1 or 3
end

-- In that order, each with the latest on top.
function M.sort(panes)
  local nth = {}
  for i, p in ipairs(panes) do nth[p] = i end
  table.sort(panes, function(a, b)
    if urgency(a) ~= urgency(b) then return urgency(a) < urgency(b) end
    if a.since ~= b.since then return a.since > b.since end
    return nth[a] < nth[b]
  end)
  return panes
end

-- What an agent we know says: how its last message begins, and whether you've heard that.
local function look(p, a, proc, opts, markers)
  local status, since = a.status(proc, opts)
  p.agent, p.status, p.since = a.name, status or "idle", since or 0
  local glance = setmetatable({ glance = true }, { __index = opts })
  local ok, found, marker = pcall(agents.turns, a, proc, glance, false, markers)
  if not (ok and found) then return end
  local parts, _, turn = turns.latest(found, nil, opts.notes)
  if not parts then return end
  local last = turn.parts[parts[#parts].at]
  if p.status ~= "busy" then -- then it's a message, rather than a note
    for i = #parts, 1, -1 do
      local part = turn.parts[parts[i].at]
      if not part.note then
        last = part
        break
      end
    end
  end
  p.new = marker.id ~= parts[#parts].id
  p.text = words.opening(last.text, 72)
end

-- Every pane with an agent, in all sessions, sorted: { block =, session =, place = the
-- session's name, title =, agent = its name, status = "blocked" when it waits for your answer,
-- "busy" or "idle", since = when that began, new = it has written something you haven't heard,
-- text = its question, or how its last message begins }. An agent that has no file here is any
-- program that tells Rex what it's doing. With opts.terminals the other terminals come after
-- them, with plain = true.
function M.all(opts)
  opts = opts or {}
  local markers, out = util.recall("heard"), {}
  for _, p in ipairs(util.all_panes()) do
    local proc = agents.foreground(p.block, p.session)
    local doing = proc and util.doing(p.block, p.session)
    local a = agents.adapter(proc)
    if a then
      look(p, a, proc, opts, markers)
    elseif doing and doing.app and (doing.owner or {}).pid == proc.pid then -- it's still running
      p.agent, p.text = doing.app, doing.msg
      p.status, p.since = doing.state == "working" and "busy" or "idle", 0
    elseif proc and opts.terminals and p.terminal then
      p.plain, p.status, p.since, p.text = true, "idle", 0, M.running(proc)
    end
    if p.agent or p.plain then
      if doing and doing.state == "blocked" then p.status, p.text = "blocked", doing.msg or p.text end
      p.title = agents.title(p.block, p.session, proc)
      if p.title == "" then p.title = (proc.cwd or ""):match("([^/\\]+)[/\\]*$") or p.agent end
      out[#out + 1] = p
    end
  end
  return M.sort(out)
end

return M
