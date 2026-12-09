-- Check that rex-voice loads both ways people install it:
--   rex do ./tests/install.lua
--
-- 1. Cloned into Rex's config folder: require("rex-voice") finds the
--    repo's own init.lua, which loads lua/rex-voice/.
-- 2. Through Amber, the Rex plugin manager: it resolves `rex-voice` and
--    `rex-voice.*` from lua/ with its own searcher, never through the repo
--    root. The searcher below follows Amber's loader.lua.

local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/tests/[^/]+$") or "."
local parent, name = root:match("^(.*)/([^/]+)$")
local original_path = package.path
local results = {}

local function forget()
  for k in pairs(package.loaded) do
    if k == "rex-voice" or k:find("^rex%-voice%.") then package.loaded[k] = nil end
  end
end

local function check(label, ok, mod)
  local good = ok and type(mod) == "table" and type(mod.setup) == "function"
  results[#results + 1] = (good and "PASS  " or "FAIL  ") .. label .. (good and "" or ("  " .. tostring(mod)))
  return good
end

-- 1. Plain clone: Rex's config folder is on package.path as <dir>/?.lua and
-- <dir>/?/init.lua, and the repo folder is named rex-voice.
forget()
package.path = parent .. "/?.lua;" .. parent .. "/?/init.lua;" .. original_path
local ok1 = true
if name ~= "rex-voice" then
  results[#results + 1] = "SKIP  plain clone (folder is " .. name .. ", not rex-voice)"
else
  local ok, mod = pcall(require, "rex-voice")
  ok1 = check("plain clone: require(\"rex-voice\")", ok, mod)
end

-- 2. Amber: no package.path changes, one searcher for main and main.*.
forget()
package.path = original_path
local main, lua_dir = "rex-voice", root .. "/lua"
local function exists(p) local f = io.open(p, "r"); if f then f:close() end; return f ~= nil end
local function searcher(module)
  if module ~= main and module:sub(1, #main + 1) ~= main .. "." then return nil end
  local rel = module:gsub("%.", "/")
  for _, p in ipairs({ lua_dir .. "/" .. rel .. ".lua", lua_dir .. "/" .. rel .. "/init.lua" }) do
    if exists(p) then return assert(loadfile(p)) end
  end
  return "\n\tno file for " .. module .. " under " .. lua_dir
end
table.insert(package.loaders, 2, searcher)
local ok, mod = pcall(require, main)
table.remove(package.loaders, 2)
local ok2 = check("amber: require(\"rex-voice\") from lua/", ok, mod)

forget()
package.path = original_path
print(table.concat(results, "\n"))
return (ok1 and ok2) and "install: all passed" or "install: FAILED"
