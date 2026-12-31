-- Load the plugin in a script, to try its actions without touching init.lua:
--   rex do ./tests/load.lua --action roar_render mode=reply path=/tmp/x.m4a
--   rex do ./tests/load.lua --action roar_read
local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/tests/[^/]+$") or "."
package.path = root .. "/lua/?.lua;" .. root .. "/lua/?/init.lua;" .. package.path

require("roar").setup { keys = false, commands = "all" }
