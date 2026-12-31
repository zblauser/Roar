-- After an update an open pane begins again with the new version, once you're in the middle of
-- nothing, and with what you've typed and not sent.
--
-- The files a process runs are from when it began. The shell that started it runs it once more
-- when it ends with the status AGAIN (see actions/open.lua).

local util = require("roar.util")
local talk = require("roar.talk")
local face = require("roar.pane.face")
local box = require("roar.pane.box")
local terminal = require("roar.pane.terminal")

local M = {}

M.AGAIN = 3

local function kept_path(pane) return util.state_dir() .. "/bar-" .. tostring(pane.id):gsub("%W", "") .. ".json" end

-- What this process and the programs it starts are made of.
local function edition()
  local out = {}
  for name in pairs(package.loaded) do
    local file = name:match("^roar%.(.+)$")
    if file then
      local path = util.root() .. "/" .. file:gsub("%.", "/")
      out[#out + 1] = name .. (util.read(path .. ".lua") or util.read(path .. "/init.lua") or "")
    end
  end
  table.sort(out)
  local function add(file) out[#out + 1] = util.read(util.root() .. "/" .. file) or "" end
  local others = { "agents/picture.pl", "window/look.js", "roar.svg", "roar-spook.svg", "pane/paint.js" }
  for _, file in ipairs(others) do add(file) end
  local parts = out[#out]:match("PARTS = %[(.-)%]") or ""
  for part in parts:gmatch('"(%l+)"') do add("pane/paint/" .. part .. ".js") end
  return table.concat(out)
end

-- Go on where the version before left off. Returns whether there was one.
function M.restore(pane)
  local path = kept_path(pane)
  local before = util.read_json(path)
  os.remove(path)
  if not before then return false end
  if before.target and util.session_of(before.target) then
    pane.target, pane.target_session = before.target, before.session
  end
  for id, draft in pairs(before.drafts or {}) do
    if type(draft) == "string" then draft = { text = draft } end -- as it was until 0.3.0
    local kept = box.new()
    kept:set(draft.text or "")
    for i, path in ipairs(draft.pictures or {}) do kept.pictures[i] = path end
    pane.switcher.drafts[id] = kept
  end
  pane.box = pane.switcher.drafts[pane.target or ""] or pane.box
  return true
end

local function busy(pane)
  local switcher = pane.switcher
  return pane.seen and (switcher.menu or switcher.picking or not pane.box:empty()) or pane.pictures:dropped()
    or (talk.status() or {}).busy or pane.work:open() > 0
end

-- Gives a function to be called every few seconds, which does it.
function M.new(pane)
  local started_with, newer = edition(), nil
  return function()
    local now = edition()
    local whole = now == newer -- all of it has been written
    newer = now ~= started_with and now or nil
    if not (newer and whole) or busy(pane) then return end
    if pane.target then
      local drafts = {}
      pane.switcher.drafts[pane.target] = pane.box
      for id, draft in pairs(pane.switcher.drafts) do
        if not draft:empty() then drafts[id] = { text = draft:text(), pictures = draft.pictures } end
      end
      util.write_json(kept_path(pane), {
        target = pane.target, session = pane.target_session, drafts = next(drafts) and drafts or nil,
      })
    end
    pane:put(pane.pictures.painted and face.CLEAR or "", terminal.CLOSE)
    rex.stop(M.AGAIN)
  end
end

return M
