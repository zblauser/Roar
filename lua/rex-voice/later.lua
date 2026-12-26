-- rex-voice/later.lua: has Rex do something without waiting for it.
--
-- A script does one thing at a time: while it waits for an answer from Rex it can't take a
-- tap or draw anything. Reading a long chat takes a few tenths of a second, a phone may need
-- one to answer, and Rex Speaker several. So the voice pane asks another process, which is
-- this same file run as a script, and goes on:
--
--   local work = M.new()
--   work.ask("invoke", "voice_read", args, function(result, err, took) ... end)
--   work.ask("call", "client.perform", args)
--
-- One of these does what it's asked in order. It starts when it's needed and ends when it
-- hasn't been for a while. With work.will(what, args) it makes that call when the script that
-- asked is gone, however that ended; without arguments there's nothing to do then any more.

local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
if not package.path:find(root .. "/?.lua", 1, true) then package.path = root .. "/?.lua;" .. package.path end

if rex.args and rex.args.later then
  if rex.args.session then rex.call("session.attach", { session_id = rex.args.session }) end
  local will
  local clock = (rex.time or {}).monotonic or os.time
  for line in io.lines() do
    local ask = rex.json.decode(line) or {}
    if ask.how == "will" then
      will = ask.what and ask or nil
    else
      local began = clock()
      local fine, r, err = pcall(ask.how == "call" and rex.call or rex.invoke, ask.what, ask.args)
      if not fine then r, err = nil, r end
      if r == nil then r, err = nil, tostring(err or "no answer") end
      io.write(rex.json.encode({ id = ask.id, result = r, error = err and tostring(err) or nil, took = clock() - began }), "\n")
      io.flush()
    end
  end
  if will then pcall(rex.call, will.what, will.args) end
  return
end

local util = require("util")

local M = {}

M.IDLE = 60 -- seconds without a question after which it ends

function M.new(session)
  local self = {}
  local proc, buf, id, used = nil, "", 0, 0
  local open, count = {}, 0 -- [id] = what to do with the answer
  local will                -- there's something to do once this one is gone

  local function answered(which, r, err, took)
    local done = open[which]
    if done == nil then return end
    open[which], count = nil, count - 1
    if done then done(r, err, took) end
  end
  local function lost(why)
    proc, buf = nil, ""
    local all = {}
    for which in pairs(open) do all[#all + 1] = which end
    table.sort(all)
    for _, which in ipairs(all) do answered(which, nil, why) end
  end
  local function read(chunk)
    buf = buf .. chunk
    while true do
      local line, rest = buf:match("^([^\n]*)\n(.*)$")
      if not line then return end
      buf = rest
      local r = rex.json.decode(line)
      if type(r) == "table" and r.id then answered(r.id, r.result, r.error, r.took) end
    end
  end

  -- Have it running, so the first question doesn't wait for it to start.
  function self.start()
    used = os.time()
    if proc and proc:running() then return true end
    if proc then lost("it ended") end
    local this
    local argv = { util.rex_bin(), "--timeout", "1m", "do", root .. "/later.lua", "later=true" }
    if session then argv[#argv + 1] = "session=" .. session end
    this = rex.exec.start(argv, { stdin = true, detach = true, stderr = false,
      stdout = function(chunk) if this == proc then read(chunk) end end })
    proc = this
    return proc ~= nil
  end
  function self.ask(how, what, args, done)
    if not self.start() then return done and done(nil, "it didn't start") end
    id, count = id + 1, count + 1
    open[id] = done or false
    proc:write(rex.json.encode({ id = id, how = how, what = what, args = args }) .. "\n")
  end
  function self.will(what, args)
    if not what and not will or not self.start() then return end
    will = what ~= nil
    proc:write(rex.json.encode({ how = "will", what = what, args = args }) .. "\n")
  end
  -- How many answers are still to come.
  function self.open() return count end
  -- To be called now and then.
  function self.rest()
    if proc and not proc:running() then
      lost("it ended")
    elseif proc and count == 0 and not will and os.time() - used >= M.IDLE then
      proc:close_stdin()
      proc = nil
    end
  end
  function self.wait(seconds) if proc then proc:wait(seconds) end end -- for the tests
  function self.running() return proc ~= nil and proc:running() end
  function self.stop()
    if proc then proc:close_stdin() end
    proc = nil
  end
  return self
end

return M
