-- The size of the pane, which the terminal says.
--
-- A new pane has a few sizes in its first moment, and a phone's keyboard makes it lower for
-- half a second (see keyboard.lua). Neither is worth drawing it for.

local strip = require("roar.pane.strip")

local DIP = 5 -- ticks: for how long a keyboard that comes up may be one nobody wants

local Size = {}
Size.__index = Size

function Size.new(pane)
  return setmetatable({
    pane = pane,
    dip = nil,     -- a phone's keyboard is up for a moment: { since =, rows =, pixels = }
    slim = true,   -- a strip as low as it goes, rather than one you made taller
    tries = 0,     -- how often it has been made lower
  }, Size)
end

-- Give the pane another share of its tab: `share(s)` for the one it has.
local function take(pane, share)
  local _, layer = pane:tab()
  local split = layer and layer.layout and layer.layout.split
  if not (split and split.after and split.after.block_id == pane.id) then return end
  for _, b in ipairs(layer.blocks) do
    if b.block_id ~= pane.id then
      rex.call("session.resize_pane", {
        session_id = pane.session, direction = "vertical", before_block_id = b.block_id, after_block_id = pane.id,
        ratio = 1 - share(1 - split.ratio),
      })
      return
    end
  end
end

-- Make a strip as low as it goes. What share of the tab that is depends on the device's font, so
-- try and see. Once it's there, a taller one is what you want.
function Size:fit()
  local pane = self.pane
  if pane.own then return end
  if pane.rows <= strip.ROWS then self.tries = 5 end
  if not self.slim or self.tries >= 5 then return end
  if pane:roomy() and (self.tries > 0 or pane.cols < 70) then return end -- a phone has it in full
  self.tries = self.tries + 1
  take(pane, function(share) return strip.share(share, pane.rows) end)
end

function Size:grow()
  self.slim = false
  self.pane:show()
  take(self.pane, function() return 0.5 end)
end

function Size:shrink()
  self.slim, self.tries = true, 0
  self.pane:show()
  self:fit()
end

-- There's another size to show it in.
local function changed(self, had_room)
  local pane = self.pane
  pane.view.written = {}
  if not pane:roomy() then pane.switcher.menu, pane.focus = nil, false end
  pane:show()
  pane.input:watch_mouse()
  if pane:roomy() and not had_room then -- after the frame, which is there at once
    pane.switcher:look_at_program()
    pane.reply:get_ready { newest = true }
    pane:show()
    if pane.devices.at.id then pane.switcher:refresh() end
  end
  self:fit()
end

-- The first sizes are over, or none has come.
function Size:settle()
  local pane = self.pane
  if pane.settled then return end
  if pane.cols == 0 then pane.cols, pane.rows = 80, strip.ROWS end
  pane.settled = true
  changed(self, false)
end

function Size:take(cols, rows, pixels)
  local pane = self.pane
  self.dip = nil
  if pixels then pane.pixels = pixels end
  pane.pictures:again()
  local had_room, first = pane:roomy(), pane.cols == 0
  if cols ~= pane.cols then self.tries, pane.view.themed_at = 0, nil end -- another device, or a new layout
  if cols == pane.cols and rows > pane.rows and self.tries >= 5 then self.slim = false end -- you made it taller
  pane.cols, pane.rows = cols, rows
  if first then rex.after(0.1, function() self:settle() end) end
  if pane.settled then changed(self, had_room) end
end

-- The terminal has said it.
function Size:said(cols, rows, pixels)
  local pane = self.pane
  pixels = pixels or pane.pixels
  if cols ~= pane.cols or rows ~= pane.rows then
    local lower = cols == pane.cols and rows < pane.rows * 0.75 and pane.settled
    if lower and (self.dip or pane.keyboard:came_up()) then
      self.dip = { since = (self.dip or {}).since or pane.ticks, rows = rows, pixels = pixels }
    else
      self:take(cols, rows, pixels)
    end
  elseif self.dip then -- the keyboard is gone again
    self.dip, pane.view.written = nil, {}
    pane.pictures:again()
    pane:show()
  elseif pixels.w ~= pane.pixels.w or pixels.h ~= pane.pixels.h then -- another font
    pane.pixels = pixels
    if pane.settled then pane:show() end
  end
end

-- To be called with every tick.
function Size:tick()
  local dip = self.dip
  if dip and self.pane.ticks - dip.since >= DIP then self:take(self.pane.cols, dip.rows, dip.pixels) end
end

return Size
