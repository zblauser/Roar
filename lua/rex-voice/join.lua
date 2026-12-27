-- rex-voice/join.lua: connects a phone to Rex Speaker and Rex Microphone again.
--
-- Rex for iPhone connects to the session's speaker and microphone when a tab comes up on its
-- screen: when you open the app or come back to it, or tap a tab in the list of your sessions.
-- That takes it 1 to 3 seconds, up to 10 on a bad line, and the microphone always comes first.
-- From one tab straight to another, by Tab Overview or because a new one opens, it lets go of
-- them, and it stays like that until a tab comes up the next time (seen with Rex
-- 1.1.0-preview.4). It also connects when another pane of the same tab comes in view. So these
-- are the ways to have them back, once you want to hear or say something, and it isn't about to
-- connect by itself:
--
--   pane   a pane beside yours is in view for half a second. Only the server has to do something
--   list   to the list of your sessions, and into the tab again. That takes Remote Control, in
--          the phone's settings
--
-- What worked on a device is what's tried first there the next time.

local here = (...):match("^(.*)%.[^.]+$")
local function need(name) return require(here and (here .. "." .. name) or name) end
local util = need("util")
local audio = need("audio")

local M = {}

M.LABEL = "rex-voice" -- of the pane beside yours; bar.lua doesn't take it for one of yours
M.WAYS = { "pane", "list" }
M.SOON, M.SLOW = 1.5, 6 -- seconds until there's a sign that it connects by itself, and from then on

local function wait(seconds, done)
  local waited = 0
  while true do
    if done() then return true end
    if waited >= seconds then return false end
    util.pause(0.1)
    waited = waited + 0.1
  end
end

-- Whose pane is it now, and in which tab?
local function owner(o, block)
  local r = rex.call("session.list_blocks", { session_id = o.session })
  for _, b in ipairs((r and r.blocks) or {}) do
    if b.block_id == block then return b.owner end
  end
end
local function tab(o)
  local view = rex.call("session.view", { session_id = o.session })
  for _, w in ipairs((view and view.windows) or {}) do
    for _, layer in ipairs(w.layers or {}) do
      for _, b in ipairs(layer.blocks or {}) do
        if b.block_id == o.block then return w.window_id end
      end
    end
  end
end
local function connected(o) return audio.connected(o.session, o.flavor or audio.SPEAKER) end
local function perform(o, action, args)
  return rex.call("client.perform", { client_id = o.client, action = action, args = args, session_id = o.session, timeout_ms = 3000 })
end

-- What that other pane shows, in the middle of it, also when it gets another size.
-- bar.lua has the same for the moments before and after it.
local SCREEN = [[printf '\033[?25l'; n=0; while [ $n -lt 80 ]; do s=$(stty size)
  if [ "$s" != "$was" ]; then was=$s; set -- $s; printf '\033[2J\033[%d;%dH\033[2m%s\033[0m' $(($1 / 2)) $((($2 - ${#text}) / 2 + 1)) "$text"; fi
  n=$((n + 1)); sleep 0.1; done]]
M.TEXT = "Connecting the sound"

-- Does it connect by itself? Then another pane would only cover yours meanwhile. Without a sign
-- of it that's waited for as long as `o.wait` says. With its microphone there, the speaker is on
-- its way. But less than M.SOON says that it came straight from another tab: then it won't, and
-- a microphone that's still there is about to go. Returns how many seconds it took, or nil.
local function by_itself(o)
  local waited, mic = 0, nil -- since when that's there
  local sign = o.flavor ~= audio.MIC and (o.wait or M.SOON) >= M.SOON
  while not connected(o) do
    mic = sign and audio.connected(o.session, audio.MIC) and (mic or waited) or nil
    if waited >= (mic and mic + M.SLOW or o.wait or M.SOON) then return nil end
    util.pause(0.2)
    waited = waited + 0.2
  end
  return waited
end

local ways = {}

function ways.pane(o)
  local r, err = rex.call("session.new_split", { session_id = o.session, anchor_id = o.block, direction = "vertical", side = "after",
    focus = true, layout = { block = { flavor = "com.superlogical.terminal.shell", label = M.LABEL,
      options = { shell = "none", command = { "env", "text=" .. M.TEXT, "sh", "-c", SCREEN } } } } })
  local other = r and r.block_ids and r.block_ids[1]
  if not other then return false, err end
  wait(1.5, function() return owner(o, other) == o.client end) -- the phone has it in view
  util.pause(0.4)
  rex.call("session.focus_block", { session_id = o.session, block_id = o.block })
  rex.call("block.close", { session_id = o.session, block_id = other })
  util.pause(0.3) -- it lets go once more, for the pane that comes back
  return wait(2.5, function() return connected(o) end)
end

function ways.list(o)
  local can = {}
  for _, a in ipairs((rex.call("client.inspect", { client_id = o.client }) or {}).actions or {}) do can[a.name] = true end
  if not (can["client.sidebar.toggle"] and can["session.select"]) then return false, "it can't be asked to" end
  local window = tab(o)
  local r, err = perform(o, "client.sidebar.toggle")
  if not (window and r) then return false, err end
  if not wait(1.5, function() return owner(o, o.block) ~= o.client end) then
    perform(o, "client.sidebar.toggle") -- it was something else that opened
    return false, "the list didn't open"
  end
  util.pause(0.3)
  perform(o, "session.select", { session_id = o.session, window_id = window })
  return wait(3, function() return connected(o) end)
end

-- Have a device connect: `o` has the session, its client, the pane it has in view as `block`,
-- its name as `device`, `flavor` if it's for the microphone, and `wait` when it's known how long
-- it may take until it begins to connect by itself. Returns whether it did. A way that failed
-- twice in a row isn't tried again there, unless it's all there is.
function M.back(o)
  local took = by_itself(o)
  if took then
    if took > 0 then util.log("info", string.format("sound: %s is back by itself, after %.1f s", o.device, took)) end
    M.has(o.device, o.flavor)
    return true
  end
  local known = util.device(o.device)
  local failed, order, best = known.failed or {}, {}, known.way
  if best then order[1] = best end
  for _, way in ipairs(M.WAYS) do
    if way ~= best and (failed[way] or 0) < 2 then order[#order + 1] = way end
  end
  for _, way in ipairs(#order > 0 and order or M.WAYS) do
    if connected(o) then return true end
    local ok, worked, err = pcall(ways[way], o)
    if not ok then worked, err = false, worked end
    util.log("info", "sound: " .. o.device .. (worked and " is back" or " isn't back") .. " by way of the " .. way .. (err and (": " .. tostring(err)) or ""))
    if worked then
      failed[way] = nil
      util.note_device(o.device, { way = way, failed = failed })
      M.has(o.device, o.flavor)
      return true
    end
    failed[way] = (failed[way] or 0) + 1
    if way == best then best = false end -- it isn't what works there, after all
    util.note_device(o.device, { failed = failed, way = best or false })
  end
  return false
end

-- This device has played the speaker, or been the microphone. So it can.
function M.has(device, flavor) util.note_device(device, { [flavor == audio.MIC and "mic" or "speaker"] = "yes" }) end

M.ways = ways -- for the tests
return M
