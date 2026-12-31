-- The end of a log, which can be hundreds of megabytes long.
--
-- What was found there holds until there's more in it, so going from one agent to another and
-- back is no work. And then only what's new is read: that's how you can follow an agent that's
-- writing.

local turns = require("roar.agents.turns")

local M = {}

local MB = 1024 * 1024
local MARK = 200 -- bytes to know a file by
local MOST = 60 -- logs to keep

-- The last `bytes` of a file, split into whole lines (oldest first), and whether that's all
-- of it. Then where they begin, how long the file is, and its last bytes.
function M.lines(path, bytes)
  local f = io.open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  local start = math.max(0, size - bytes)
  f:seek("set", start)
  local data = f:read("*a") or ""
  f:close()
  local lines = {}
  for line in data:gmatch("[^\n]+") do lines[#lines + 1] = line end
  if start > 0 then table.remove(lines, 1) end -- the first is only a part of one
  return lines, start == 0, start, start + #data, data:sub(-MARK)
end

local parsed, held = {}, 0 -- [bytes:path] = what was found

-- Read what has come after what's `known`. false when that doesn't go on from there.
local function go_on(known, path, parse, bytes)
  local f = io.open(path, "rb")
  if not f then return false end
  local size = f:seek("end")
  local function before(at)
    f:seek("set", math.max(0, at - MARK))
    return at == 0 and "" or f:read(math.min(MARK, at)) or ""
  end
  if known.parse ~= parse or known.size > size or known.mark ~= before(known.size) then
    f:close()
    return false
  end
  if known.size == size then
    f:close()
    return true
  end
  local near = known.so_far and size - known.from < 2 * bytes + MB
  local more = near and f:read("*a") -- it's right there after before()
  local whole = more and more:sub(-1) == "\n"
  if whole then
    local lines = {}
    for line in more:gmatch("[^\n]+") do lines[#lines + 1] = line end
    known.turns, known.so_far = parse(lines, known.so_far)
    known.size = known.size + #more
    known.mark = before(known.size)
  end
  f:close()
  return whole or false
end

local function parse_tail(path, parse, bytes)
  local key = bytes .. ":" .. path
  local known = parsed[key]
  if known and go_on(known, path, parse, bytes) then return known.turns, known.all end

  local lines, all, from, size, mark = M.lines(path, bytes)
  if not lines then return nil end
  if not known then held = held + 1 end
  if held > MOST then parsed, held = {}, 1 end
  local found, so_far = parse(lines)
  if mark:sub(-1) ~= "\n" then so_far = nil end -- its last line isn't all there yet
  parsed[key] = { size = size, mark = mark, from = from, parse = parse, turns = found, so_far = so_far, all = all }
  return found, all
end

-- The conversation in a file, read by `parse` from as far back as it takes for the latest reply,
-- or for the part with this id. With opts.glance its end is enough, with opts.turn it's the turn
-- before that one too. `all` in the result says whether that's the whole file.
function M.read_back(path, parse, opts, id)
  local found
  for _, bytes in ipairs({ opts.glance and MB / 4 or MB, 4 * MB, 16 * MB, opts.turn and 64 * MB or nil }) do
    local all
    found, all = parse_tail(path, parse, bytes)
    if not found then return nil, "cannot read " .. path end
    found.all = all
    if opts.glance and turns.latest(found) then break end
    local there = not id or bytes > MB -- you may have heard that long ago
      or turns.with(found, id) ~= nil
    if all or there and turns.complete(found, opts.turn and opts.turn.id) then break end
  end
  return found
end

return M
