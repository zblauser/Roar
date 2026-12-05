-- Load the plugin in a script, to try its actions without touching init.lua:
--   rex do ./tests/load.lua --action voice_render mode=claude path=/tmp/x.m4a
--   rex do ./tests/load.lua --action voice_read
local src = debug.getinfo(1, "S").source:gsub("^@", "")
local root = src:match("^(.*)/tests/[^/]+$") or "."
local parent, name = root:match("^(.*)/([^/]+)$")
package.path = parent .. "/?.lua;" .. parent .. "/?/init.lua;" .. package.path

require(name).setup { keys = false }
