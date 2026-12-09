-- rex-voice, cloned into Rex's config folder.
--
-- `require("rex-voice")` finds this file when the repo is cloned to
-- ~/.config/rex/rex-voice. The plugin itself lives in lua/rex-voice/, the
-- layout plugin managers such as Amber load directly; this file points Lua
-- there and loads it.

local here = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
local lua = here .. "/lua"
if not package.path:find(lua .. "/?.lua", 1, true) then
  package.path = lua .. "/?.lua;" .. lua .. "/?/init.lua;" .. package.path
end

return assert(loadfile(lua .. "/rex-voice/init.lua"))("rex-voice")
