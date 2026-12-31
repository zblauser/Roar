-- A voice pane that was open when rex-voice became Roar begins again with this file.

local lua = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+[/\\][^/\\]+$") or "."
rex.args.script = "pane"
return dofile(lua .. "/roar/main.lua")
