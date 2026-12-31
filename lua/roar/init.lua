-- Roar: hear and answer the agents in your Rex panes.
--
--   require("roar").setup()
--
-- The command palette has the main actions under "Roar", and the rest in the list that
-- "Roar: More…" opens. README.md has the ways to install it, and docs/settings.md what
-- setup() takes.

local util = require("roar.util")
local settings = require("roar.settings")
local actions = require("roar.actions")
local indicator = require("roar.speech.indicator")

local M = {}

function M.setup(opts)
  pcall(util.move_in)
  settings.setup(opts)
  local s = settings.get()
  indicator.enabled = s.indicator ~= false
  pcall(util.setup_icons, s.icons)
  actions.setup(s.keys, s.commands == "all")
  return M
end

return M
