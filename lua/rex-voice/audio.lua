-- rex-voice/audio.lua: the sound Rex carries between the server and a device.
--
-- From Rex 1.1 a session can have a speaker and a microphone: what programs
-- play into Rex Speaker comes out of the device listening to the session, and
-- what they record from Rex Microphone is what that device's own mic hears.

local M = {}

M.CREATOR = "com.superlogical.audio"
M.SPEAKER = M.CREATOR .. ".speaker"
M.MIC = M.CREATOR .. ".microphone"

-- What the two are called among the system's audio devices.
M.SPEAKER_DEVICE = "Rex Speaker"
M.MIC_DEVICE = "Rex Microphone"

-- And how a Mac tells the first one from the rest.
M.SPEAKER_ID = "com.superlogical.rex.speaker"

-- A Mac needs Rex's driver for them.
M.DRIVER = "/Library/Audio/Plug-Ins/HAL/Rex Microphone.driver/Contents/Info.plist"

M.NOT_LISTENING = "This device didn't connect to Rex Speaker"
-- For one that has, so all it takes is to have a tab come up on its screen (see join.lua).
M.LET_GO = "Swipe right to your sessions, then tap Voice"
M.NOT_TALKING = "This device's mic didn't connect to Rex Microphone"
M.NOBODY = "Nobody is listening"

-- Is a device sending its mic, or playing the speaker, right now?
function M.streaming(status)
  return status ~= nil and status.source ~= nil and status.source.streaming == true
end

-- The session's speaker or microphone: its status, plus block_id. One that a
-- device is using wins, then one that is ready. nil when the session has none,
-- which is how it is until a device offers its speaker or mic, or when Rex
-- predates them.
function M.status(session_id, flavor)
  if not session_id then return nil end
  local list = rex.call("session.list_blocks", { session_id = session_id })
  if not list then
    -- A background script must attach to the session first.
    rex.call("session.attach", { session_id = session_id })
    list = rex.call("session.list_blocks", { session_id = session_id })
  end
  local ready, any
  for _, b in ipairs((list and list.blocks) or {}) do
    if b.flavor == flavor then
      local st = rex.block.call(M.CREATOR, "status", { block_id = b.block_id, session_id = session_id })
      if type(st) == "table" then
        st.block_id = b.block_id
        if st.ready and M.streaming(st) then return st end
        if st.ready then ready = ready or st end
        any = any or st
      end
    end
  end
  return ready or any
end

-- Is sound flowing to or from a device?
function M.connected(session_id, flavor)
  local ok, st = pcall(M.status, session_id, flavor)
  return ok and M.streaming(st)
end

-- The device that plays the session's speaker now, by the id of its client, or nil. With `st`,
-- it's from that status, such as the one Rex's event about it brings. With `flavor`, the one
-- whose microphone it is.
M.CHANGED = "audio.status_changed"
function M.listener(session_id, st, flavor)
  if not st then
    local ok, now = pcall(M.status, session_id, flavor or M.SPEAKER)
    st = ok and now or nil
  end
  return M.streaming(st) and tostring(st.source.client_id) or nil
end

return M
