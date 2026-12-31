-- Has Rex do something without waiting for it.
--
-- A script does one thing at a time: while it waits for an answer from Rex it can't take a tap or
-- draw anything. Reading a long chat takes a few tenths of a second, a phone may need one to
-- answer, and Rex Speaker several. So the voice pane asks another process, pane/helper.lua, and goes on:
--
--   local work = later.new()
--   work:ask("invoke", "roar_read", args, function(result, err, took) ... end)
--   work:ask("call", "client.perform", args)
--
-- One of these does what it's asked in order. It starts when it's needed and ends when it hasn't
-- been for a while. With work:will(what, args) it makes that call when the script that asked is
-- gone, however that ended; without arguments there's nothing to do then any more.

local util = require("roar.util")

local M = {}

M.IDLE = 60     -- seconds without a question after which it ends
M.PATIENCE = 90 -- seconds without an answer after which there won't be one: Rex itself gives up after 60

local Later = {}
Later.__index = Later

-- `session` is the one it may do things in, if that isn't its own.
function M.new(session)
  return setmetatable({
    session = session,
    process = nil,
    unread = "",      -- what came from it and isn't a whole line yet
    last_id = 0,
    used_at = 0,
    heard_at = 0,     -- when the last answer came, or the first question since
    waiting = {},     -- [id] = what to do with the answer, or false
    count = 0,        -- how many of those there are
    has_will = false,
  }, Later)
end

local function answered(self, id, result, err, took)
  local done = self.waiting[id]
  if done == nil then return end
  self.waiting[id], self.count = nil, self.count - 1
  if not done then return end
  local fine, why = pcall(done, result, err, took) -- the next answer is still to be read
  if not fine then util.log("warn", "voice pane: with an answer: " .. tostring(why)) end
end

-- None of the answers will come.
local function lost(self, why)
  self.process, self.unread = nil, ""
  local ids = {}
  for id in pairs(self.waiting) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do answered(self, id, nil, why) end
end

local function read(self, chunk)
  self.unread = self.unread .. chunk
  while true do
    local line, rest = self.unread:match("^([^\n]*)\n(.*)$")
    if not line then return end
    self.unread, self.heard_at = rest, os.time()
    local r = rex.json.decode(line)
    if type(r) == "table" and r.id then answered(self, r.id, r.result, r.error, r.took) end
  end
end

local function write(self, message) self.process:write(rex.json.encode(message) .. "\n") end

-- Have it running, so the first question doesn't wait for it to start.
function Later:start()
  self.used_at = os.time()
  if self.process and self.process:running() then return true end
  if self.process then lost(self, "it ended") end
  local argv = { util.rex_bin(), "--timeout", "1m", "do", util.root() .. "/main.lua", "script=helper" }
  if self.session then argv[#argv + 1] = "session=" .. self.session end
  local this
  this = rex.exec.start(argv, {
    stdin = true, detach = true, stderr = false,
    stdout = function(chunk) if this == self.process then read(self, chunk) end end,
  })
  self.process = this
  return this ~= nil
end

function Later:ask(how, what, args, done)
  if not self:start() then return done and done(nil, "it didn't start") end
  if self.count == 0 then self.heard_at = os.time() end
  self.last_id, self.count = self.last_id + 1, self.count + 1
  self.waiting[self.last_id] = done or false
  write(self, { id = self.last_id, how = how, what = what, args = args })
end

function Later:will(what, args)
  if not what and not self.has_will or not self:start() then return end
  self.has_will = what ~= nil
  write(self, { how = "will", what = what, args = args })
end

-- How many answers are still to come.
function Later:open() return self.count end

-- To be called now and then.
function Later:rest()
  if not self.process then return end
  if not self.process:running() then
    lost(self, "it ended")
  elseif self.count > 0 and os.time() - self.heard_at >= M.PATIENCE then
    util.log("warn", "voice pane: no answer to " .. self.count .. " questions")
    self.process:close_stdin() -- it does its last thing, should it ever get there
    lost(self, "no answer")
  elseif self.count == 0 and not self.has_will and os.time() - self.used_at >= M.IDLE then
    self:stop()
  end
end

function Later:stop()
  if self.process then self.process:close_stdin() end
  self.process = nil
end

-- For the tests.
function Later:wait(seconds) if self.process then self.process:wait(seconds) end end
function Later:running() return self.process ~= nil and self.process:running() end

return M
