-- Check that Roar loads both ways people install it:
--   rex do ./tests/install.lua
--
-- 1. Cloned into Rex's config folder: require("roar") finds the
--    repo's own init.lua, which loads lua/roar/.
-- 2. Through Amber, the Rex plugin manager: it resolves `roar` and
--    `roar.*` from lua/ with its own searcher, never through the repo
--    root. The searcher below follows Amber's loader.lua.
--
-- Until version 0.3 it was called rex-voice, and both have to go on working by that name.

local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/tests/[^/]+$") or "."
local parent, name = root:match("^(.*)/([^/]+)$")
local original_path = package.path
local results = {}

local function forget()
  for k in pairs(package.loaded) do
    if k == "roar" or k:find("^roar%.") then package.loaded[k] = nil end
  end
end

local function check(label, ok, mod)
  local good = ok and type(mod) == "table" and type(mod.setup) == "function"
  results[#results + 1] = (good and "PASS  " or "FAIL  ") .. label .. (good and "" or ("  " .. tostring(mod)))
  return good
end

-- 1. Plain clone: Rex's config folder is on package.path as <dir>/?.lua and
-- <dir>/?/init.lua, and the repo folder is named roar, or rex-voice when it was cloned before.
forget()
package.path = parent .. "/?.lua;" .. parent .. "/?/init.lua;" .. original_path
local ok1 = true
if name ~= "roar" and name ~= "rex-voice" then
  results[#results + 1] = "SKIP  plain clone (folder is " .. name .. ", not roar)"
else
  package.loaded["rex-voice"] = nil
  local ok, mod = pcall(require, name)
  ok1 = check("plain clone: require(\"" .. name .. "\")", ok, mod)
end

-- 2. Amber: no package.path changes, one searcher for main and main.*.
local main, lua_dir = "roar", root .. "/lua"
local function exists(p) local f = io.open(p, "r"); if f then f:close() end; return f ~= nil end
local function searcher(module)
  if module ~= main and module:sub(1, #main + 1) ~= main .. "." then return nil end
  local rel = module:gsub("%.", "/")
  for _, p in ipairs({ lua_dir .. "/" .. rel .. ".lua", lua_dir .. "/" .. rel .. "/init.lua" }) do
    if exists(p) then return assert(loadfile(p)) end
  end
  return "\n\tno file for " .. module .. " under " .. lua_dir
end
local ok2 = true
for _, called in ipairs({ "roar", "rex-voice" }) do
  forget()
  package.loaded["rex-voice"] = nil
  package.path, main = original_path, called
  table.insert(package.loaders, 2, searcher)
  local ok, mod = pcall(require, main)
  table.remove(package.loaders, 2)
  ok2 = check("amber: require(\"" .. called .. "\") from lua/", ok, mod) and ok2
end

forget()
package.path = original_path
print(table.concat(results, "\n"))
return (ok1 and ok2) and "install: all passed" or "install: FAILED"
