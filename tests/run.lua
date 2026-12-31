-- The unit tests:
--
--   rex do ./tests/run.lua [only=NAME]
--
-- They run on Rex's own Lua, so on exactly what the plugin runs on. tests/unit/ has them, by what
-- they are about.

local root = debug.getinfo(1, "S").source:match("^@?(.*)/tests/[^/]+$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

local util = require("roar.util")

local AREAS = {
  "clean", "extract", "agents", "chat", "util", "speech", "route", "queue", "window", "talk", "pane",
  "attached", "board", "face", "lines",
}

local passed, failures = 0, {}

local function check(name, got, want)
  if got == want then
    passed = passed + 1
  else
    failures[#failures + 1] = name .. "\n    got:  " .. tostring(got) .. "\n    want: " .. tostring(want)
  end
end

-- What they write goes into a folder of its own, not among your settings, and nothing into the
-- log of the Rex they run on.
local scratch = util.state_dir("test")
util.log = function() end
util.state_dir = function(sub) return util.mkdir(sub and scratch .. "/" .. sub or scratch) end

local t = {
  root = root,
  scratch = scratch,
  check = check,
  has = function(name, text, part) check(name, text:find(part, 1, true) and part or text, part) end,
  lacks = function(name, text, part) check(name, text:find(part, 1, true) and text or "absent", "absent") end,
}

for _, area in ipairs(AREAS) do
  local only = (rex.args or {}).only
  if not only or only == area then
    local run = assert(loadfile(root .. "/tests/unit/" .. area .. ".lua"))
    local ok, err = xpcall(function() run(t) end, debug.traceback)
    if not ok then failures[#failures + 1] = area .. " stopped: " .. tostring(err) end
  end
end

if not util.windows then rex.exec({ "rm", "-rf", scratch }) end
table.insert(failures, 1, string.format("%d passed, %d failed", passed, #failures))
return table.concat(failures, "\n\n")
