-- The settings to choose in the command palette: voice, speed, output and microphone.

local settings = require("roar.settings")
local notice = require("roar.actions.notice")
local play = require("roar.actions.play")
local queue = require("roar.speech.queue")
local render = require("roar.speech.render")
local kokoro = require("roar.speech.kokoro")
local audio = require("roar.speech.audio")
local listen = require("roar.talk.listen")

local M = {}

-- Rows to pick a device from: the system's own first, then each of `devices`, the one in use
-- marked. `saved` is its name, or how that starts; "" or nil is the system's. A device whose name
-- starts with `rex` is Rex's own, which gets `about` for a subtitle.
local function rows(first, devices, saved, rex_name, about)
  if saved == "" then saved = nil end
  first.id, first.detail = "system", saved == nil and "current" or nil
  local items = { first }
  for _, device in ipairs(devices or {}) do
    items[#items + 1] = {
      id = device.id, title = device.title,
      detail = saved and device.title:sub(1, #saved) == saved and "current" or nil,
      subtitle = device.title:sub(1, #rex_name) == rex_name and about or nil,
    }
  end
  return items
end

function M.output_rows(outputs, saved)
  return rows({ title = "System Output", subtitle = "Follows System Settings > Sound" }, outputs, saved,
    audio.SPEAKER_DEVICE, "The Rex device listening to the session, such as your phone")
end

function M.input_rows(inputs, saved)
  return rows({ title = "System Input", subtitle = "Follows System Settings > Sound > Input" }, inputs, saved,
    audio.MIC_DEVICE, "The mic of the Rex device talking to the session, such as your phone")
end

-- Have a row picked, and keep that as this setting. Returns it, "" for the system's own.
local function choose(key, list)
  local pick = rex.ui.pick(list)
  if not pick then return nil end
  if pick == "system" then pick = "" end
  settings.save(key, pick)
  return pick
end

function M.voice(ctx)
  local s = settings.get()
  local engine, err = render.engine(s)
  if not engine then return { ok = false, error = err } end
  local voices = engine.voices(s.locale)
  -- On a Mac the system's can be one the list doesn't have, such as a Siri voice.
  table.insert(voices, 1, {
    id = "system", title = "System Voice", subtitle = "The voice set in the system's speech settings",
    detail = (s.voice or "") == "" and "current" or nil,
  })
  local voice = choose("voice", { title = "Voice", placeholder = "Filter voices (Premium sound best)", items = voices })
  if not voice then return { ok = false } end
  -- When one of Kokoro's voices doesn't work, the one before does the reading.
  if kokoro.name(voice) and not kokoro.name(s.voice) then settings.save("fallback", s.voice or "") end
  queue.stop()
  local name = voice == "" and "the system voice" or voice:gsub(" %(.*$", "")
  play.sample(ctx, "This is " .. name .. ". Here is how a reply would sound when I read it to you.")
  return { ok = true, voice = voice }
end

function M.rate(ctx)
  local pick = rex.ui.pick {
    title = "Reading speed",
    items = {
      { id = "150", title = "Slow", detail = "150 wpm" },
      { id = "190", title = "Normal", detail = "190 wpm" },
      { id = "230", title = "Fast", detail = "230 wpm" },
      { id = "280", title = "Very fast", detail = "280 wpm" },
    },
  }
  if not pick then return { ok = false } end
  settings.save("rate", tonumber(pick))
  queue.stop()
  play.sample(ctx, "This is the new reading speed.")
  return { ok = true, rate = tonumber(pick) }
end

function M.output(ctx)
  local s = settings.get()
  local engine, err = render.engine(s)
  if not engine then return { ok = false, error = err } end
  if not engine.outputs then
    notice.show("Choosing an output works on macOS", "Here Roar reads through the system's output")
    return { ok = false, error = engine.name .. " can't choose an output" }
  end
  local device = choose("device", {
    title = "Read aloud through", placeholder = "Filter outputs", items = M.output_rows(engine.outputs(), s.device),
  })
  if not device then return { ok = false } end
  queue.stop()
  play.sample(ctx, "This is where I'll read to you.")
  return { ok = true, device = device }
end

function M.mic()
  local s = settings.get()
  local recorder, err = listen.recorder(s)
  if not recorder then
    notice.show("Nothing to record with", err)
    return { ok = false, error = err }
  end
  local inputs = recorder.inputs and recorder.inputs()
  if not inputs then
    notice.show("Choosing a microphone works on macOS", "Here Talk records the system's input")
    return { ok = false, error = recorder.name .. " can't list microphones" }
  end
  local rows = M.input_rows(inputs, s.mic)
  local mic = choose("mic", { title = "Talk into", placeholder = "Filter microphones", items = rows })
  return { ok = mic ~= nil, mic = mic }
end

return M
