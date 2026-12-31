-- Which agent the pane is for, and the list of the others to switch to.
--
-- The voice pane belongs to no other pane: when the one it's for closes it goes on with
-- another. The strip of buttons works the pane you were last in.

local util = require("roar.util")
local agents = require("roar.agents")
local join = require("roar.speech.join")
local box = require("roar.pane.box")
local face = require("roar.pane.face")

local SECOND = 5 -- ticks of the pane's clock

local Switcher = {}
Switcher.__index = Switcher

local function picked_elsewhere() return util.read_json(util.state_dir() .. "/picked.json") or {} end

function Switcher.new(pane)
  return setmetatable({
    pane = pane,
    name = nil,        -- what the pane it's for is called
    named_at = nil,    -- and when that was looked up
    doing = nil,       -- what its program says it's doing, see agents.doing
    asked_at = 0,      -- and when that was looked up
    drafts = {},       -- [pane] = the box with what you were typing there
    others = {},       -- [another pane] = "done" or "blocked", since you last saw the list
    known = nil,       -- the agents as they were last listed
    listed_at = 0,     -- in ticks
    news = false,      -- one of them has changed since
    menu = nil,        -- the list while it's open; menu.at is the marked one
    editing = false,   -- a tap in it is for giving an agent a picture
    picking = nil,     -- or it's the pictures to pick from, for { id =, name = }
    side = nil,        -- the list at the side of a wide pane
    first = 0,         -- how many of those are above the ones in view
    asking = nil,      -- Rex's own list, for the strip: { proc =, out = } while it's open
    picked_at = picked_elsewhere().at,
  }, Switcher)
end

-- The list `new` in the order of `old`, so nothing moves under a finger.
function Switcher.merged(old, new)
  local left, out = {}, {}
  for _, item in ipairs(new) do left[item.id] = item end
  for _, item in ipairs(old) do
    out[#out + 1], left[item.id] = left[item.id], nil
  end
  for _, item in ipairs(new) do
    if left[item.id] then out[#out + 1] = item end
  end
  return out
end

function Switcher:look_at_program()
  local pane = self.pane
  if not pane.target then
    self.doing = nil
    return
  end
  local was = (self.doing or {}).state
  self.doing, self.asked_at = agents.doing(pane.target, pane.target_session, pane.opts), os.time()
  if was == "working" and (self.doing or {}).state ~= was then
    rex.after(1, function() pane.reply:look_again() end) -- once it's written down
  end
end

-- Another pane's program has said what it's doing.
function Switcher:heard_from(block, state)
  self.others[block] = (state == "done" or state == "blocked") and state or nil
  self.news = true
end

-- From now on it's for this pane. `pick` has the arguments of roar_panes when you've just
-- picked it, and `title` is what it's called, if that's known.
function Switcher:go_to(block, session, pick, title)
  local pane = self.pane
  if block == pane.target then return end
  if pane.target then self.drafts[pane.target] = pane.box end
  pane.box = self.drafts[block or ""] or box.new()
  pane.target, pane.target_session, pane.focus = block, session, false
  self.name, self.named_at, self.doing = title, title and os.time(), nil
  self:close()
  pane.reply:reset()
  pane.conversation:reset()
  if not block then return end
  self.others[block] = nil
  if pane:roomy() then
    self:look_at_program()
    pane.reply:get_ready { pick = pick }
  end
end

-- The pane it was for has closed. The strip goes back to the one you're in, the voice pane to
-- the agent that's most worth it, or to any terminal. With none at all it waits.
function Switcher:target_closed()
  local pane = self.pane
  if pane.target then self.drafts[pane.target] = nil end
  if not pane.own then
    if pane.home ~= pane.target then self:go_to(pane.home, pane.session) end
    return
  end
  if pane.waits.lost then return end
  pane.waits.lost = pane.ticks
  local whose = pane.target
  local action, args = util.order("roar_panes", { list = true, block = pane.id, session = pane.session })
  pane.work:ask("invoke", action, args, function(r)
    pane.waits.lost = nil
    if pane.target ~= whose then return end -- you've picked one meanwhile
    local item = ((r or {}).items or {})[1] or {}
    self:go_to(item.id, item.session)
    pane:show()
  end)
end

-- Go with the pane you were last in.
function Switcher:follow()
  local pane = self.pane
  local window, layer = pane:tab()
  if not window then return end
  local beside = 0
  for _, b in ipairs(layer.blocks) do
    if b.block_id ~= pane.id then
      beside = beside + 1
      if b.block_id == window.focused_block_id and b.block_id ~= pane.home and b.label ~= join.LABEL then
        pane.home = b.block_id
        self:go_to(pane.home, pane.session)
      end
    end
  end
  if beside == 0 and not pane.own then rex.stop(0) end -- every pane it worked has closed
end

-- Look up what changes by itself: the pane that was picked from a list (see actions/panes.lua), and
-- what it's called.
function Switcher:look()
  local pane = self.pane
  local picked = picked_elsewhere()
  if picked.at and picked.at ~= self.picked_at then
    self.picked_at = picked.at
    self:go_to(picked.block, picked.session)
  end
  if not pane.target then
    self.name = nil
  elseif not self.named_at or os.time() - self.named_at >= (pane.seen and 30 or 120) then
    self.name, self.named_at = agents.title(pane.target, pane.target_session), os.time()
  end
end

-- The list ------------------------------------------------------------------------

-- The agents that are known, in the order of `old`, with `id` marked.
function Switcher:items(old, id)
  local target = self.pane.target
  local items = Switcher.merged(old or {}, self.known)
  for i, item in ipairs(items) do
    if item.id == (id or target) then items.at = i end
    if (item.detail or "") == "" or item.detail == "this pane" then -- another one may have been when it was listed
      local copy = {}
      for k, v in pairs(item) do copy[k] = v end
      copy.detail = item.id == target and "this pane" or nil
      items[i] = copy
    end
  end
  return items
end

function Switcher:has_known() return self.known ~= nil and #self.known > 0 end

-- Bring the list up to date.
function Switcher:refresh()
  local pane, waits = self.pane, self.pane.waits
  if waits.list then return end
  waits.list, self.listed_at = pane.ticks, pane.ticks
  pane:act("roar_panes", { list = true }, function(r)
    waits.list, self.known = nil, r.items or {}
    if self.menu then
      local items = self:items(self.menu, (self.menu[self.menu.at or 0] or {}).id)
      self.menu = #items > 0 and items or nil
    elseif waits.panes and self:has_known() then
      self:open()
    end
    if waits.panes and not self:has_known() then pane:tell("No agent is running") end
    waits.panes = nil
  end)
end

function Switcher:open()
  self.menu, self.others = self:items(), {}
  self.pane.conversation.top, self.pane.focus = nil, false
end

function Switcher:close()
  self.menu, self.picking, self.editing = nil, nil, false
end

-- The agent's name was pressed: open the list, or close it. The strip has no room for one, so
-- there it's Rex's.
function Switcher:toggle()
  local pane = self.pane
  self.picking, self.editing = nil, false
  if self.menu then
    self.menu, pane.conversation.top, pane.waits.panes = nil, nil, nil
    return
  end
  if pane:roomy() then -- as it was last, and in a moment as it is
    pane.waits.panes = pane.ticks
    if self:has_known() then self:open() end
    return self:refresh()
  end
  if self.asking and self.asking.proc:running() then return end
  local asking = { out = "" }
  asking.proc = pane:command("roar_panes", { "buttons=true" }, function(chunk) asking.out = asking.out .. chunk end)
  self.asking = asking.proc and asking
  self.others = {}
end

-- Go to one of the list, or with none only close it.
function Switcher:pick(i)
  local pane = self.pane
  local to = self.menu and self.menu[i or 0]
  self.menu, pane.conversation.top, pane.waits.panes = nil, nil, nil
  if to then self:switch(to) end
end

function Switcher:switch(item)
  if item.id == self.pane.target then return end
  self:go_to(item.id, item.session, { pane = item.id, show = true }, item.title)
end

-- With room for it the list is always there, at the side. Gives it to `state`.
function Switcher:beside(state)
  local pane = self.pane
  if not pane.own or pane.devices.at.touch or not pane.pictures:possible() then return end
  if not face.wide(pane.cols, pane.rows, pane.pixels) then return end
  if pane.ticks - self.listed_at > (self.news and 2 or 15) * SECOND or not self.known then
    self.news = false
    self:refresh()
  end
  if not self:has_known() then return end
  self.side = self:items(self.side)
  state.list, state.first = self.side, self.first
end

-- Give the chat it's for a picture: see icons() in util.lua.
function Switcher:use_icon(icon)
  util.set_icon(self.picking.id, self.picking.name or "", icon)
  self.picking, self.pane.conversation.top = nil, nil
end

-- To be called with every tick.
function Switcher:tick()
  local pane, asking = self.pane, self.asking
  if not asking or asking.proc:running() then return end
  self.asking, pane.buttons.pressed = nil, nil
  local r = rex.json.decode(asking.out) or {}
  if r.open then pane:open_page(r.open) end
  if r.error then pane:tell(tostring(r.error)) end
  pane:show()
end

return Switcher
