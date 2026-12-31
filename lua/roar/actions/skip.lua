-- Going through what's in the queue: Next, Previous, Sections and Stop.

local reading = require("roar.reading")
local route = require("roar.route")
local agents = require("roar.agents")
local talk = require("roar.talk")
local notice = require("roar.actions.notice")
local play = require("roar.actions.play")
local read = require("roar.actions.read")
local queue = require("roar.speech.queue")
local indicator = require("roar.speech.indicator")

local M = {}

-- The settings to go on with; without, only the place moves. What was only there to be looked at
-- counts as heard once it plays.
local function settings_to_play(ctx)
  local s, marker = play.settings(ctx), queue.unheard()
  if s and marker then agents.mark_heard(marker) end
  return s
end

-- Before the first section comes the reply to your message before that, and after the last one of
-- an older reply the one that followed.
function M.skip(ctx, delta)
  local st = queue.status()
  if st.turn and st.count > 0 and (delta < 0 and st.pos <= 1 or delta > 0 and st.pos >= st.count) then
    local r = read.turn(ctx, delta)
    if r.ok then return r end
  end
  local pos, count = queue.skip(delta, settings_to_play(ctx))
  if not pos then return { ok = false, error = "nothing queued" } end
  return { ok = true, section = pos, of = count }
end

local function go(ctx, section)
  local pos, count = queue.go(section, settings_to_play(ctx))
  if not pos then return { ok = false, error = "nothing queued" } end
  return { ok = true, section = pos, of = count }
end

-- Every queued section as a list, the current one marked; picking one plays from there. It's also
-- how to see where you are. args.section goes there without asking.
function M.pick(ctx, args)
  if args and args.section then return go(ctx, args.section) end
  local sections = queue.sections()
  if #sections == 0 then
    notice.show("Nothing to skip through", "Roar: Read / Pause starts a reading")
    return { ok = false, error = "nothing queued" }
  end
  local st = queue.status()
  local now = math.min(st.pos, #sections)
  local items = {}
  for i, text in ipairs(sections) do
    local mark = i == now and (st.playing and indicator.PLAY or indicator.PAUSE) .. " " or ""
    items[i] = { id = tostring(i), title = mark .. reading.first_words(text, 16), detail = i .. "/" .. #sections }
  end
  local pick = rex.ui.pick {
    title = (st.playing and "Reading " or "Paused at ") .. now .. " of " .. #sections,
    placeholder = "Pick a section to read from",
    items = items,
  }
  return pick and go(ctx, tonumber(pick)) or { ok = false }
end

function M.stop(ctx)
  ctx = ctx or {}
  local now = talk.status()
  if now and now.busy then talk.order("cancel") end
  local where, _, stop = route.sound(ctx.client_id, ctx.session_id)
  if where == "client" and stop then rex.client.queue(stop, {}) end
  queue.stop()
  return { ok = true }
end

return M
