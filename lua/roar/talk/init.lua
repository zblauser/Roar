-- Talk, from the microphone to the words in a pane.
--
-- The roar_talk action begins one here, and session.lua does it in the background: Rex stops an
-- action, and everything it started, after 30 seconds, and people talk for longer. It records, has
-- whisper write down what's said while it's being said, and types it into the pane when told to.
--
-- The buttons and the action follow it, and tell it what to do, through files in <state>/talk/:
--   spec.json     what to do; written by begin()
--   status.json   how it's going, several times a second; see status()
--   order         what comes next, as { what =, before = }: "send", "type" (without
--                 Return), "keep" (only write it down) or "cancel"; before is text to
--                 put in front of what was said
--   talk.wav      the recording, and
--   part.wav      the part of it whisper is listening to; both deleted at the end
--   names         names to expect, from what you answer
--   label.json    the pane's own label, to give back
--   unsent.txt    only when the words couldn't be typed: the words

local util = require("roar.util")
local indicator = require("roar.speech.indicator")

local M = {}

function M.path(file) return util.state_dir("talk") .. "/" .. file end
local path = M.path

function M.recording() return path("talk.wav") end

local BUSY = { starting = true, connecting = true, listening = true, full = true, writing = true }

-- How the current Talk is going, or how the last one went for a few seconds
-- after it. nil when there's nothing to tell.
--   id, block, session, source   which one, for which pane, from which microphone
--   state     "starting"     the microphone isn't giving any sound yet
--             "connecting"   waiting for the mic of the device that asked
--             "listening"
--             "full"         it stopped by itself, after max_talk seconds or because
--                            the device that asked is gone, and waits for an order
--             "writing"      whisper is on the last words
--             "done", "cancelled", or "failed" with code and error
--   busy      true until one of the last three
--   seconds   how much is recorded
--   meter     how loud, a digit from 0 to 7 for each of the last fifths of a second
--   text      the words so far
--   why       with "failed" and code "pane": why the words couldn't be typed there
--   sent      with "done": whether Return was pressed
--   kept      with "done": it was only to be written down, and text is all of it
function M.status()
  local st = util.read_json(path("status.json"))
  if type(st) ~= "table" or not st.beat then return nil end
  st.busy = BUSY[st.state] == true
  if os.time() - st.beat > (st.busy and 6 or 8) then return nil end
  return st
end

-- Tell a running Talk what to do. `before` was typed already and goes ahead of the words. `by`
-- is who says so: only that one's box is concerned, since there may be several.
function M.order(what, before, by) return util.swap_json(path("order"), { what = what, before = before, by = by }) end

-- Start one. spec has:
--   block, session    the pane to type into
--   settings          as given to setup{}, with the palette's changes
--   mic, source       the input's name (nil for the system's), and what to call it
--   phone             true when the mic is the asking device's, through Rex
--   at                the session that device is in, if it isn't the pane's
--   page              true when the page on a phone records: window/server.lua writes the
--                     sound into the file as it comes
--   client, buttons   the device that asked, and whether it has the buttons in
--                     view. If it disconnects, what was said so far waits at the
--                     buttons; without them it's thrown away
--   longest           seconds to record at most
function M.begin(spec)
  spec.id = os.time() .. "-" .. math.random(1e9)
  os.remove(path("order"))
  os.remove(path("names"))
  os.remove(path("talk.wav")) -- now, since the page sends sound before the script runs
  util.write_json(path("spec.json"), spec)
  util.swap_json(path("status.json"), { id = spec.id, state = "starting", block = spec.block,
    session = spec.session, source = spec.source, beat = os.time(), seconds = 0, meter = "", text = "" })
  local h, err = util.spawn("talk", "id=" .. spec.id)
  if not h then os.remove(path("status.json")); return nil, err end
  return spec.id
end

-- Names that may come up, for whisper to spell them right; see listen.names.
function M.expect(names) return util.write(path("names"), table.concat(names, ", ")) end

-- Sound from the page's own microphone, for the Talk that's going on: samples as
-- whisper reads them.
function M.hear(samples)
  local f = io.open(path("talk.wav"), "ab")
  if not f then return end
  if f:seek("end") == 0 then f:write(require("roar.talk.listen").wav("")) end -- its size isn't looked at
  f:write(samples)
  f:close()
end

-- Clean up after a Talk that was killed: its files, and the pane's label.
function M.mend()
  if not util.exists(path("talk.wav")) and not util.exists(path("label.json")) then return end
  local st = M.status()
  if st and st.busy then return end
  os.remove(path("talk.wav"))
  os.remove(path("part.wav"))
  indicator.mend(path("label.json"))
end

return M
