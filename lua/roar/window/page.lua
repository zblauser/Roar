-- The window's page in one piece, so that it's there after one request.
local util = require("roar.util")

local M = {}

-- In this order. They share their names, as if they were one script.
local SCRIPTS = {
  "start", "sound", "server", "answer", "talk", "panes", "buttons", "lock",
  "elements", "markdown", "files", "chat", "reading", "draw",
}

function M.read()
  local function part(name) return util.read(util.root() .. "/window/page/" .. name) or "" end
  local scripts = {}
  for i, name in ipairs(SCRIPTS) do scripts[i] = part(name .. ".js") end
  return (part("index.html")
    :gsub("/%*style%*/", function() return part("style.css") end)
    :gsub("/%*script%*/", function() return "\n" .. table.concat(scripts, "\n") end))
end

return M
