-- What to read of a conversation.
--
-- That's in turns, oldest first. A turn is your message and all the agent wrote before your next
-- one, see init.lua.

local M = {}

local FEW = 5 -- notes that are still read while an agent is at work, with notes = false

-- Where in a turn the part with this id is.
local function place(turn, id)
  for i = #turn.parts, 1, -1 do
    if id and turn.parts[i].id == id then return i end
  end
  return nil
end

-- Which turn that is.
function M.with(turns, id)
  for i = #turns, 1, -1 do
    if place(turns[i], id) then return i end
  end
  return nil
end

-- Do these go back to the message that the latest reply answers? Or, with the id of a
-- part, to the message before the one that part is about?
function M.complete(turns, before)
  local below = before == nil
  for i = #turns, 1, -1 do
    if below and #turns[i].parts > 0 then return turns[i].whole end
    below = below or place(turns[i], before) ~= nil
  end
  return false
end

-- The parts of a turn to read: all of them, in order, except a question you've answered.
-- With notes = false only the messages, and the last few notes that come after them, since
-- then the agent is still at work. With "none" not even those.
local function worth(turn, notes)
  local out, last = {}, 0
  for i, p in ipairs(turn.parts) do
    if not p.note and not p.answered then last = i end
  end
  last = math.max(last, #turn.parts - FEW)
  for i, p in ipairs(turn.parts) do
    local wanted = not p.note or (notes ~= false and notes ~= "none") or (notes == false and i > last)
    if wanted and not p.answered then out[#out + 1] = { text = p.text, id = p.id, run = p.run, at = i } end
  end
  return out
end

-- What the agent wrote since your last message, the part to begin with, and the turn. It
-- begins right after your message or, if you've heard some of it, with what came after
-- that: `heard` is the id of the last part you heard. When there's nothing new it's all of
-- it once more. When nothing has been written since your message, it's about the one before.
function M.latest(turns, heard, notes)
  for i = #turns, 1, -1 do
    local parts = worth(turns[i], notes)
    if #parts > 0 then
      local at = place(turns[i], heard) or 0
      for k, p in ipairs(parts) do
        if p.at > at then return parts, k, turns[i] end
      end
      return parts, 1, turns[i]
    end
  end
  return nil
end

-- The turn `step` turns after the one with this part, or before it if that's negative, not
-- counting those with nothing to read: its parts and the turn, or nil.
function M.step(turns, id, step, notes)
  local i = M.with(turns, id)
  if not i then return nil end
  while step ~= 0 do
    i = i + (step < 0 and -1 or 1)
    if not turns[i] then return nil end
    if #worth(turns[i], notes) > 0 then step = step + (step < 0 and 1 or -1) end
  end
  return worth(turns[i], notes), turns[i]
end

-- The turns with parts you haven't heard, oldest first, each { prompt =, at =, parts = }: the
-- last `most` of them at the most. Without `heard`, or when it's too long ago to be found,
-- it's what `latest` begins with.
function M.not_heard(turns, heard, most, notes)
  local from = M.with(turns, heard)
  if not from then
    local parts, start, turn = M.latest(turns, nil, notes)
    if not parts then return {} end
    local rest = {}
    for k = start, #parts do rest[#rest + 1] = parts[k] end
    return { { prompt = turn.prompt, at = turn.at, parts = rest } }
  end
  local out = {}
  for i = from, #turns do
    local at, new = place(turns[i], heard) or 0, {}
    for _, p in ipairs(worth(turns[i], notes)) do
      if p.at > at then new[#new + 1] = p end
    end
    if #new > 0 then out[#out + 1] = { prompt = turns[i].prompt, at = turns[i].at, parts = new } end
  end
  while #out > (most or 5) do table.remove(out, 1) end
  return out
end

return M
