-- Telling something to the person who asked, on their device. A list to pick from is the only
-- message box an action has. A phone doesn't show a list's title, so the rows say it all, in lines
-- short enough for its width.

local util = require("roar.util")
local audio = require("roar.speech.audio")

local M = {}

-- `rows` are more of them: { title =, subtitle = }.
function M.show(title, subtitle, rows)
  local items = { { id = "1", title = title, subtitle = subtitle } }
  for _, row in ipairs(rows or {}) do
    items[#items + 1] = { id = tostring(#items + 1), title = row.title, subtitle = row.subtitle }
  end
  return rex.ui.pick { title = "Roar", placeholder = "Pick any row to close", items = items }
end

-- What it takes for Rex to carry sound between this server and another device, such as your
-- phone: a row for each step that's left.
--   facts.audio    the server can do it (Rex 1.1 or later)
--   facts.driver   Rex's audio driver is installed (only Macs need it)
--   facts.offered  the device offers its mic and speaker to the session
function M.steps(facts)
  local rows = {}
  local function step(done, title, subtitle)
    if not done then rows[#rows + 1] = { title = (#rows + 1) .. ". " .. title, subtitle = subtitle } end
  end
  step(facts.audio, "Update the server to Rex 1.1",
    util.mac and "On the Mac: Rex > Settings > Server" or "Update Rex there, then restart its server")
  step(facts.driver, "Turn on Rex Microphone on the Mac", "Rex > Settings > Developer > Experimental Features")
  -- An older server can't say whether the device's switch is on.
  if facts.audio then step(facts.offered, "Turn on Microphone and Speaker here", "Rex > Settings > Developer Mode") end
  return rows
end

-- The steps left for the session's devices to use these flavors, and whether any of them is on
-- the server.
function M.steps_left(session, ...)
  local facts = { audio = false, driver = not util.mac or util.exists(audio.DRIVER), offered = true }
  for _, creator in ipairs((rex.call("block_creator.list", {}) or {}).creators or {}) do
    if creator.name == audio.CREATOR then facts.audio = true end
  end
  for _, flavor in ipairs({ ... }) do
    local ok, status = pcall(audio.status, session, flavor)
    if not (ok and status and status.source) then facts.offered = false end
  end
  return M.steps(facts), not (facts.audio and facts.driver)
end

-- The device that asked can't play. The buttons can't open a message from where they run, so they
-- get told, and ask again in a way that can.
function M.no_sound(ctx, reason, session)
  if reason == audio.LET_GO then
    if not ctx.buttons then
      M.show("Swipe right to your sessions", "Then tap this tab again. That connects the sound", {
        { title = "Or listen in a window", subtitle = "Roar: More… has Open in Its Own Window" },
      })
    end
    return { ok = false, let_go = true, error = reason }
  end
  if not ctx.buttons then
    util.log("warn", "no sound on this device: " .. tostring(reason))
    local steps, server = M.steps_left(session, audio.SPEAKER)
    local intro = server and "Rex needs this on the " .. (util.mac and "Mac" or "server") .. " first:"
      or "What's left to turn on:"
    M.show("No sound on this device yet", #steps > 0 and intro or reason, steps)
  end
  return { ok = false, no_sound = true, error = "no audio on this device" }
end

return M
