-- Until version 0.3 this plugin was called rex-voice. A config that still has
-- `require("rex-voice").setup()` goes on working with this: it loads lua/roar/.

local lua = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+[/\\][^/\\]+$") or "."
if not package.path:find(lua .. "/?.lua", 1, true) then
  package.path = lua .. "/?.lua;" .. lua .. "/?/init.lua;" .. package.path
end

return require("roar")
