-- What's typed, clicked and scrolled in the pane, and what that does just now.

local util = require("roar.util")
local talk = require("roar.talk")
local terminal = require("roar.pane.terminal")
local board = require("roar.pane.board")
local attached = require("roar.pane.attached")

-- Letters for the strip, in case the keyboard is there; in the box they're what you type.
local KEYS = { [" "] = "play", p = "play", n = "next", t = "talk", o = "panes" }

local Input = {}
Input.__index = Input

function Input.new(pane)
  local self = setmetatable({
    pane = pane,
    last_click = {},   -- { x =, y =, at =, n = how many there were in the same place }
    drags = nil,       -- the terminal tells of movement while the button is down
    process = nil,     -- hands over what the terminal sends
    pixels = nil,      -- a size in pixels, whose other half is right behind it
    sizes = false,     -- the terminal says by itself when its size changes
  }, Input)
  self.read, self.wait = terminal.reader(function(what, ...) self["on_" .. what](self, ...) end)
  return self
end

-- The terminal hands over what's typed and clicked as it comes (see actions/open.lua), and cat passes
-- it on, so there's nothing to poll.
function Input:start()
  self.process = rex.exec.start({ "sh", "-c", "exec cat </dev/tty" }, { stdout = self.read, stderr = false })
end

function Input:is_over() return self.process and not self.process:running() end

-- Is a Talk going on that this pane shows?
local function talking(pane)
  local st = talk.status()
  return st and st.busy and (st.block == pane.target or not pane:roomy())
end

-- Movement while the button is down is only of use with a mouse. On a phone it could keep a
-- finger from scrolling.
function Input:watch_mouse()
  local pane = self.pane
  if pane.pictures:kept() then return end -- until somebody is there
  local wanted = pane:roomy() and not pane.devices:current().touch
  if wanted == self.drags then return end
  self.drags = wanted
  pane:put(wanted and terminal.DRAGS or terminal.NO_DRAGS)
end

-- Events, as terminal.reader has them -------------------------------------------------

function Input:on_size(cols, rows, by_itself)
  self.sizes = self.sizes or by_itself
  local pixels = self.pixels
  self.pixels = nil
  self.pane.size:said(cols, rows, pixels)
end

function Input:on_pixels(w, h) self.pixels = { w = w, h = h } end

function Input:on_light(is_light)
  self.pane.view.light, self.pane.view.themed_at = is_light, nil
  self.pane:show()
end

-- As in any text field: one click puts the cursor there, two select a word, three all of it, and
-- a drag what it goes over.
local function click_box(self, x, y, extend)
  local pane, last = self.pane, self.last_click
  pane.switcher.menu, pane.focus = nil, true
  if pane.view.laid then
    local again = last.x == x and last.y == y and pane.ticks - last.at <= 2
    local n = again and last.n % 3 + 1 or 1
    self.last_click = { x = x, y = y, at = pane.ticks, n = n }
    pane.box:put(pane.view.laid.place(x, y), extend and "extend" or n == 2 and "word" or n == 3 and "all" or nil)
  end
  pane:show()
end

function Input:on_click(x, y, shift)
  local pane = self.pane
  local spot = board.hit(pane.view.spots, x, y)
  if pane.size.dip then -- what you see has moved up by then, and by how much is up to the terminal
    local low = board.hit(pane.view.spots, x, y + pane.rows - pane.size.dip.rows)
    if not (spot and low and spot.id == low.id and spot.to == low.to) then return pane.keyboard:hide() end
  end
  if pane.devices:current().touch then
    local on = spot and spot.id or "nothing"
    util.log("info", string.format("voice pane: tap at %d,%d of %dx%d: %s", x, y, pane.cols, pane.rows, on))
    pane.pictures.tapped_at, pane.keyboard.touched = pane.clock and pane.clock(), pane.ticks
  end

  local id = spot and spot.id
  if id == "write" then
    if not talking(pane) then pane.keyboard:compose() end
    return
  end
  pane.keyboard.composing = false -- or the keyboard would never be put away again
  if id == "box" then
    if not talking(pane) then click_box(self, x, y, shift) end
    return
  end
  if pane.focus and id ~= "post" then
    pane.focus = false
    pane:show()
  end
  if not pane.focus then pane.keyboard:hide() end
  self:watch_mouse()
  if spot and id ~= "url" then pane.buttons:press(id, spot.off, spot.to) end -- a link opens by itself
end

function Input:on_drag(x, y)
  local pane = self.pane
  if not (pane.focus and pane.view.laid) or talking(pane) then return end
  pane.box:put(pane.view.laid.place(x, y), "extend")
  pane:show()
end

function Input:on_wheel(rows, x) self.pane.conversation:scroll(rows, x) end

-- Pictures that are pasted go beside the text; see attached.lua. Was it that?
local function add_pictures(pane, text)
  local files = attached.take(text)
  for _, file in ipairs(files or {}) do table.insert(pane.box.pictures, file) end
  if files then pane.switcher.menu, pane.focus = nil, not pane.keyboard.composing end
  return files ~= nil
end

function Input:on_text(text)
  local pane = self.pane
  if pane.size.dip then return end -- a finger that was after a button has met the keyboard
  local roomy, busy = pane:roomy(), talking(pane)
  if pane.switcher.picking then -- any emoji, or the name of a symbol
    local icon = text:match("^%s*(.-)%s*$"):sub(1, 40)
    if icon ~= "" then
      pane.switcher:use_icon(icon)
      pane:show()
    end
  elseif busy then
    if roomy then return end
    if text == " " or text == "t" then pane.buttons:press("send") end
    if text == "c" then pane.buttons:press("cancel") end
  elseif not roomy then
    if KEYS[text] then pane.buttons:press(KEYS[text]) end
  elseif text == " " and pane.box:text() == "" then -- nobody begins a message with one
    pane.buttons:press("play")
  elseif #text > 4 and add_pictures(pane, text) then
    pane:show()
  else
    pane.switcher.menu, pane.focus = nil, not pane.keyboard.composing
    pane.box:insert(text)
    if pane.keyboard.composing then -- Return is right behind it
      rex.after(0.4, function() pane:show() end)
    else
      pane:show()
    end
  end
end

-- While something is open over the conversation, some keys are for that. Returns true for those.
local function key_for_list(pane, name)
  local switcher = pane.switcher
  local menu = switcher.menu
  if name == "escape" and (switcher.picking or switcher.editing) then
    if switcher.picking then
      switcher.picking, pane.conversation.top = nil, nil
    else
      switcher.editing = false
    end
  elseif menu and (name == "up" or name == "down") then
    menu.at = math.max(1, math.min(#menu, (menu.at or 0) + (name == "up" and -1 or 1)))
    pane.conversation.top = nil
  elseif menu and name == "enter" and switcher.editing then
    pane.buttons:press("pick", nil, menu.at)
  elseif menu and (name == "enter" or name == "escape") then
    switcher:pick(name == "enter" and menu.at or nil)
  else
    return false
  end
  pane:show()
  return true
end

-- With the box empty the arrows are for the reading.
local WHEN_EMPTY = {
  up = function(pane) pane.conversation:scroll(-1) end,
  down = function(pane) pane.conversation:scroll(1) end,
  left = function(pane) pane.buttons:press("prev") end,
  right = function(pane) pane.buttons:press("next") end,
}

function Input:on_key(name, shift)
  local pane, box = self.pane, self.pane.box
  if key_for_list(pane, name) then return end
  if talking(pane) then
    if name == "enter" then pane.buttons:press("send") elseif name == "escape" then pane.buttons:press("cancel") end
    return
  end
  if not pane:roomy() then return end
  if name == "enter" then
    pane.buttons:press("post")
    if pane.keyboard.composing then
      pane.keyboard.composing = false
      pane.keyboard:hide()
    end
  elseif name == "escape" then
    pane.focus = false
    pane:show()
  elseif name == "copy" or name == "cut" then
    local text = box:selected()
    if not text then return end
    pane:put(terminal.clipboard(text))
    if name == "cut" then
      box:key("delete")
      pane:show()
    end
  elseif WHEN_EMPTY[name] and box:text() == "" then
    WHEN_EMPTY[name](pane)
  elseif box:key(name, shift, pane.view.laid and pane.view.laid.box.lines) then
    pane.focus = true
    pane:show()
  end
end

return Input
