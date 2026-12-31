-- Everything Roar runs in the background starts here, each as a process of its own:
--
--   rex do lua/roar/main.lua [--all] script=NAME ...
--
-- Rex gives an action 30 seconds and no timers. So actions only change files, and what takes
-- longer is done by one of these, which follow the same files.

local SCRIPTS = {
  player = "roar.speech.player", -- speaks the queue, a section at a time
  maker = "roar.speech.maker",   -- has speech made before it's needed
  watch = "roar.speech.watch",   -- reads new replies aloud where auto-read is on
  talk = "roar.talk.session",    -- records, transcribes and types one message
  window = "roar.window.server", -- answers the page on a phone
  pane = "roar.pane.main",       -- draws the voice pane, or the strip of buttons
  helper = "roar.pane.helper",   -- waits for Rex so that the pane doesn't have to
}

local lua = debug.getinfo(1, "S").source:match("^@?(.*)[/\\]roar[/\\]main%.lua$") or "."
package.path = lua .. "/?.lua;" .. lua .. "/?/init.lua;" .. package.path

local args = rex.args or {}
local script = SCRIPTS[args.script] or error("no script " .. tostring(args.script))
return require(script).run(args)
