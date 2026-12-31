-- paint.js, running for as long as there's something to draw. It gets one picture of the pane at
-- a time, the newest one, and only what changed.
--
--   local painter = require("roar.pane.painter").new({
--     dir = folder,                        -- for the pictures
--     drawn = function(answer, scene) end, -- `scene` has been drawn, see face.lua
--     ahead = function(out) end,           -- more to write to the terminal, drawn ahead
--     may_send = function() end,           -- is there a device for that now?
--   })
--   painter:show(face.scene(...))
--
-- While nothing happens it draws what's likely to be wanted next, so that a tap doesn't wait for
-- it. `ahead` gets those pictures for a terminal that's to keep them, as one far away is: sending
-- them takes longer than drawing.

local util = require("roar.util")

local M = {}

M.PACE = 1e5 -- bytes a second, for what's sent ahead: a phone on a weak signal gets as much
M.CALM = 0.15 -- seconds without anything new, until it draws ahead

local HANGS = 20 -- seconds without an answer
local MANY = 5000 -- pictures, after which it has taken a lot of memory
local FAILS = 3 -- times in a row, and it's given up

local Painter = {}
Painter.__index = Painter

function M.new(o)
  return setmetatable({
    o = o, pace = M.PACE,
    dead = nil,        -- it can't be done here
    proc = nil,        -- paint.js
    buffer = "",       -- what it has said, up to the end of a line
    errors = "",
    busy = nil,        -- what it's at: { scene =, or ahead = true, since = }
    waiting = nil,     -- the scene that comes next
    drawn = 0,
    fails = 0,

    last = nil,        -- the scene it has, as JSON, without its items
    items = nil,       -- those: the things that scroll, as they were given last,
    items_json = nil,  -- as JSON,
    places = {},       -- and [thing] = where it is in them, from 0
    anew = false,      -- its pictures have to be put in their places once more
    thinned = nil,     -- it's out of view, and the terminal has only what was in it

    likely = nil,      -- gives what may be wanted next,
    likely_sent = nil, -- and what it knows of that, as JSON
    to_draw = false,   -- there may be more of that to draw,
    to_send = false,   -- or to send
    guesses = true,    -- until drawing one goes wrong
    resting = false,   -- the device is still getting the last picture
    calm = 0,          -- counts what happened, to know when nothing has
    due = false,
  }, Painter)
end

-- paint.js itself ---------------------------------------------------------------------

-- It takes a moment until it can draw, so it's begun as soon as it's clear that it will.
function Painter:start()
  if self.proc or self.dead then return end
  self.errors = ""
  local this
  this = rex.exec.start({ "osascript", "-l", "JavaScript", util.root() .. "/pane/paint.js", self.o.dir }, {
    stdin = true, detach = true,
    stdout = function(chunk)
      if this == self.proc then self:read(chunk) end
    end,
    stderr = function(chunk) self.errors = self.errors .. chunk end,
  })
  self.proc = this
  if not this then self.dead = true end
end

function Painter:stop()
  if self.proc then self.proc:close_stdin() end
  self.proc, self.busy, self.buffer, self.guesses = nil, nil, "", true
  self.likely_sent = nil
  self:forget()
end

function Painter:failed(why)
  util.log("warn", "voice pane: " .. why)
  self.fails = self.fails + 1
  if self.fails >= FAILS then self.dead = true end
end

function Painter:read(chunk)
  self.buffer = self.buffer .. chunk
  while true do
    local line, rest = self.buffer:match("^([^\n]*)\n(.*)$")
    if not line then return end
    self.buffer = rest
    self:answered(rex.json.decode(line), line)
    if self.waiting and not self.dead then self:send() end
    self:look_ahead()
  end
end

function Painter:answered(answer, line)
  local was = self.busy or {}
  self.busy = nil
  if was.ahead and answer and answer.ahead then
    if was.thin then self.o.ahead(answer.ahead) else self:drawn_ahead(answer, was.sends) end
  elseif not answer or answer.error then
    local why = "drawing it: " .. tostring(answer and answer.error or line)
    self:forget()
    if was.ahead then -- it's fine without those
      util.log("warn", "voice pane: " .. why)
      self.guesses = false
    else
      self:failed(why)
    end
  else
    self.fails, self.drawn = 0, self.drawn + 1
    if not was.scene then return end
    local waiting = self.waiting
    if answer.moved and waiting and waiting.top then -- that was made before this was known
      waiting.top = waiting.top + answer.moved
    end
    self.o.drawn(answer, was.scene)
    self:once_calm() -- what's waiting may be nothing new
  end
end

-- What to draw ------------------------------------------------------------------------

function Painter:show(scene)
  local was_thin = self.thinned
  self.thinned, self.waiting = false, scene
  if self.dead or self.busy then return end
  if self.proc and not self.proc:running() then
    self:failed("paint.js ended: " .. self.errors:sub(1, 300))
    self:stop()
    if self.dead then return end
  end
  self:start()
  if self.dead then return end
  self:send()
  if was_thin then self:once_calm() else self:look_ahead() end -- it may be as it was
end

-- The things that scroll as JSON, or nil when it has them already. Of those it knows from the time
-- before it only gets the numbers, so one more line in a conversation of a thousand is one line.
function Painter:news_of(items)
  if items == self.items then return nil end
  local out, places, known, moved = {}, {}, 0, #items ~= #(self.items or {})
  for i, item in ipairs(items) do
    local at = self.places[item]
    known = known + (at and 1 or 0)
    moved = moved or at ~= i - 1
    out[i], places[item] = at or item, i - 1
  end
  local json = moved and rex.json.encode(out) or nil
  local same = not moved or known == 0 and json == self.items_json
  self.items, self.places, self.items_json = items, places, known == 0 and json or nil
  return not same and json or nil
end

function Painter:send()
  local scene = self.waiting
  self.waiting = nil
  local new = {}
  for k, v in pairs(scene) do new[k] = v end
  new.items = nil
  local rest, items = rex.json.encode(new), self:news_of(scene.items)
  if not items and rest == self.last and not self.anew then return end
  new.anew = self.last == nil or nil -- a new one doesn't know what the terminal has
  new.again, self.anew = self.anew or nil, false
  self.last = rest
  self.busy = { scene = scene, since = os.time() }
  local json = rex.json.encode(new)
  self.proc:write((items and '{"items":' .. items .. "," .. json:sub(2) or json) .. "\n")
end

-- The terminal has none of it any more.
function Painter:forget() self.last, self.items, self.items_json, self.places = nil, nil, nil, {} end

-- The terminal has it all, but not in its places.
function Painter:again() self.anew = true end

-- Ahead -------------------------------------------------------------------------------

-- The pane may look like one of `scenes()` after the next tap, the likeliest first.
function Painter:soon(scenes) self.likely, self.to_draw, self.to_send = scenes, true, true end

function Painter:once_calm()
  self.calm, self.due, self.to_draw, self.to_send = self.calm + 1, true, true, true
  local mine = self.calm
  rex.after(M.CALM, function()
    if mine ~= self.calm then return end
    self.due = false
    self:look_ahead()
  end)
end

-- Is it there, with a picture drawn, and nothing to do?
function Painter:idle()
  return self.proc and self.last and not (self.dead or self.thinned or self.busy or self.waiting)
end

function Painter:look_ahead()
  if not self.guesses or self.due or not self:idle() then return end
  local sends = self.to_send and not self.resting and self.o.may_send()
  if not (sends or self.to_draw) then return end
  local ask = '{"ahead":true' .. (sends and "" or ',"file":true')
  if self.likely then
    local scenes = self.likely()
    local text = #scenes > 0 and rex.json.encode(scenes) or "[]"
    if text ~= self.likely_sent then ask, self.likely_sent = ask .. ',"soon":' .. text, text end
    self.likely = nil
  end
  self.busy = { ahead = true, sends = sends, since = os.time() }
  self.proc:write(ask .. "}\n")
end

-- One more picture is there, or there was none left.
function Painter:drawn_ahead(answer, sent)
  if not answer.more then
    self.to_draw = false
    if sent then self.to_send = false end
  elseif answer.ahead ~= "" then
    self.o.ahead(answer.ahead)
    -- The next one comes no sooner than a phone on a weak signal has this one, or a tap would
    -- wait behind them. Until then they're only drawn.
    self.resting = true
    rex.after((answer.size or 0) / self.pace, function()
      self.resting = false
      self:look_ahead()
    end)
  end
end

-- Now and then ------------------------------------------------------------------------

-- It's out of view for now. What was in view stays in the terminal, and the rest goes, since a
-- phone has only so much memory for an app you've left. It may have to be called again.
function Painter:thin()
  if not self:idle() then return end
  self.thinned, self.busy = true, { ahead = true, thin = true, since = os.time() }
  self.proc:write('{"ahead":true,"thin":true}\n')
end

-- One that hangs is replaced, and so is one that has drawn a lot, while the terminal has none of
-- its pictures (`unused`): it has taken more and more memory.
function Painter:rest(unused)
  if self.busy and os.time() - self.busy.since >= HANGS then
    if self.proc then self.proc:kill() end
    self:failed("paint.js doesn't answer")
    self:stop()
  elseif unused and self.proc and not self.busy and self.drawn >= MANY then
    self.drawn = 1
    self:stop()
    self:start()
  end
end

function Painter:wait(seconds) -- for the tests
  if self.proc then self.proc:wait(seconds) end
end

return M
