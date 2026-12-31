-- What Works Here: what Roar can do on the device that asks, and what's left to turn on. For a
-- script it's the result.

local util = require("roar.util")
local settings = require("roar.settings")
local route = require("roar.route")
local notice = require("roar.actions.notice")
local talk = require("roar.actions.talk")
local audio = require("roar.speech.audio")

local READY = {
  server = "On this computer",
  speaker = "On this device, through Rex Speaker",
  page = "On a page that opens here in Rex",
  client = "On this device",
}

local function talk_rows(l, where)
  local rows = {}
  local function row(title, subtitle) rows[#rows + 1] = { title = title, subtitle = subtitle } end
  if l.where == "rex" then
    row("Talk: ready", "With this device's own mic")
  elseif l.where then
    row("Talk: ready", "With " .. (l.mic or "the system input"))
  elseif where == "page" and l.engine then
    row("Talk: ready", "On a page that opens here, with this device's own mic")
  else
    row("Talk: opens a text box", "Speak with the keyboard's mic key")
  end
  if where == "server" and not l.engine then
    row("Speech recognition isn't set up", "On the server: sh scripts/get-whisper.sh")
  elseif where == "server" and not l.recorder then
    row("Nothing to record with", "On the server: "
      .. (util.mac and "sh scripts/get-whisper.sh" or "install ffmpeg, SoX or arecord"))
  end
  return rows
end

local M = {}

function M.check(ctx, args)
  ctx = ctx or {}
  local s, session = settings.get(), args and args.session or ctx.session_id
  local _, where, detail = route.playback(ctx, session)
  local _, _, _, person = route.sound(ctx.client_id, session)
  local l = talk.listening(ctx, session, s)
  local r = {
    ok = where ~= nil and (l.where ~= nil or where == "page" and l.engine ~= nil),
    reads_on = where, no_sound = where == nil and detail or nil,
    talk_from = l.where, no_mic = l.why, mic = l.mic or l.where and "system input" or nil,
    engine = l.engine and l.engine.name, model = l.engine and l.engine.model and l.engine.model(s),
    recorder = l.recorder and l.recorder.name, version = util.VERSION,
  }
  if not person then return r end
  local rows = talk_rows(l, where)
  if where then
    notice.show("Reading aloud: ready", READY[where], rows)
  else
    local steps = notice.steps_left(session, audio.SPEAKER, audio.MIC)
    for _, step in ipairs(steps) do rows[#rows + 1] = step end
    notice.show("Reading aloud: not here yet", #steps > 0 and "What's left to turn on is below" or detail, rows)
  end
  return r
end

return M
