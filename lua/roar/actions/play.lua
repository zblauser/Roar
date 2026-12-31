-- Has a reading played for whoever asked, on their device, and opens the window there.

local util = require("roar.util")
local settings = require("roar.settings")
local route = require("roar.route")
local notice = require("roar.actions.notice")
local queue = require("roar.speech.queue")
local audio = require("roar.speech.audio")
local join = require("roar.speech.join")
local window = require("roar.window")

local M = {}

-- An address in a tab of its own, as a link to tap.
local function open_link_tab(ctx, session, url)
  local r, err = rex.call("session.new_window", {
    session_id = ctx.at or session or ctx.session_id, focus = true, window_label = "Roar",
    layout = { block = {
      flavor = "com.superlogical.terminal.shell", label = join.LABEL,
      options = { shell = "none", command = window.link_command(url) },
    } },
  })
  if not r then util.log("warn", "page: " .. tostring(err)) end
  return r ~= nil
end

-- Have the asking device show the window for a pane, unless it's open there and still answers:
-- then what's new plays on it, also in the background. `there` is the last value of
-- route.playback(), if that said so. With `talk` it starts listening.
--
-- The device opens it once this action is over. The buttons and commands get the address in the
-- answer instead, since what they run isn't started by a device.
function M.window(ctx, block, session, there, talk)
  window.show(block, session)
  local status, err = window.serve(settings.get().claude_dir)
  if not status then
    util.log("warn", "page: " .. tostring(err))
    return { ok = false, error = err }
  end
  local device = there and there.on or route.device(ctx)
  if there and window.answers(device, there.before) then return { ok = true } end
  local asker = route.asker(ctx)
  local door = route.platform(ctx) == "ios"
  local url = window.url(status, device, talk, door)
  if ctx.buttons or route.is_script(ctx.client_id, asker) then return { ok = true, open = url } end
  if window.asked(device) then
    util.log("warn", "page: it didn't open on " .. device .. " last time, so here's a link")
    url = window.url(status, device, talk, door and "again")
    if open_link_tab(ctx, session, url) then return { ok = true } end
  end
  rex.client.queue(route.OPEN[1], { url = url })
  return { ok = true }
end

-- What to log about a reading: never what's in it.
local function summary(sections, where, device, err)
  local start = sections.start or 1
  return "read " .. #sections .. " sections"
    .. (start > 1 and " from " .. start or "")
    .. (sections.mode and " (" .. sections.mode .. ")" or "")
    .. " on the " .. where
    .. (where == "speaker" and device and ", " .. device or "")
    .. (err and ": " .. err or "")
end

-- Play sections, as reading.of() gives them, wherever the asking device plays sound. `how` is
-- "play", which replaces the queue, or goes on where that stopped when it's the same text; or
-- "append". `auto` is for auto-read, see route.playback().
function M.deliver(ctx, sections, how, block, session, auto)
  session = session or (ctx and ctx.session_id)
  local s, where, detail, _, there = route.playback(ctx, session, auto)
  if detail == audio.NOBODY then return { ok = false, waits = true } end
  if where == nil then return notice.no_sound(ctx, detail, session) end
  if where == "client" then
    local text = table.concat(sections, "\n", sections.start or 1)
    rex.client.queue(detail, { text = text, voice = s.voice, rate = s.rate })
    return { ok = true, played_on = "client", sections = #sections }
  end

  local pane = { block = block, session = session, prompt = sections.prompt, turn = sections.turn, ids = sections.ids }
  local ok, err
  if how == "append" then
    ok, err = queue.append(sections, s, pane)
  else
    ok, err = queue.play(sections, s, sections.key, pane, sections.start or 1)
  end
  util.log(ok and "info" or "warn", summary(sections, where, s.device, err))
  local shown = ok and there and M.window(ctx, block, session, there) or {}
  if shown.ok == false then ok, err = nil, shown.error end
  return { ok = ok ~= nil, played_on = where, sections = #sections, error = err, open = shown.open }
end

-- Go on with the reading that's paused. nil when the asking device can't play the queue: then
-- with why, unless it speaks by itself.
function M.resume(ctx, block, session)
  local s, where, detail, _, there = route.playback(ctx, session)
  if where == nil then return nil, detail end
  if not route.PLAYS[where] then return nil end
  local ok, err = queue.resume(s)
  local shown = ok and there and M.window(ctx, block, session, there) or {}
  return {
    ok = ok ~= nil and shown.ok ~= false, resumed = true, played_on = where,
    error = err or shown.error, open = shown.open,
  }
end

-- Let someone hear the setting they changed, if their device can play it.
function M.sample(ctx, text)
  local _, where = route.playback(ctx)
  if route.PLAYS[where] then return M.deliver(ctx, { text }, "play") end
  notice.show("Saved", "For when the server's computer reads")
end

-- The settings to play with when only the place in the queue changes; nil when the asking device
-- can't play, or a page would have to open there first.
function M.settings(ctx)
  local s, where, _, _, there = route.playback(ctx)
  return route.PLAYS[where] and not there and s or nil
end

return M
