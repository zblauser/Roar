-- Read / Pause, and what else puts a reply in the queue: Unread Replies, Previous and Next Reply,
-- and having one ready to be read.

local util = require("roar.util")
local settings = require("roar.settings")
local reading = require("roar.reading")
local route = require("roar.route")
local clean = require("roar.text.clean")
local agents = require("roar.agents")
local notice = require("roar.actions.notice")
local play = require("roar.actions.play")
local queue = require("roar.speech.queue")
local audio = require("roar.speech.audio")
local join = require("roar.speech.join")
local render = require("roar.speech.render")
local window = require("roar.window")

local M = {}

-- What's playing comes first: pressing Read pauses it, or brings it to the device where that was
-- pressed. Returns the answer when that's all there is to do.
local function pause_or_take_over(ctx, block, s, switch)
  local playing, on_page = queue.playing()
  if not playing then return nil end
  if ctx.window and not on_page then
    queue.hand_over() -- it goes on in the window
    return nil
  end
  if s.turn or switch and queue.status(0).block ~= block then return nil end -- another one is wanted
  local where = ctx.page and "page" or route.sound(ctx.client_id, ctx.at or s.session)
  local here = where == nil or (where == "page") == on_page
  if here and switch then return { ok = true, already = true } end
  queue.pause()
  return here and { ok = true, paused = true } or nil
end

-- Read a pane, `mode` being how to find what; pressed again it pauses, and then goes on where it
-- stopped. What `args` may have:
--   switch   from the list of panes: this pane is to be read, whatever is being read now
--   turn     another reply than the last, by its id
--   part     the message to begin with
--   ready    only have it ready, see ready(); "newest" also instead of an older reply
function M.read(ctx, mode, args)
  ctx, args = ctx or {}, args or {}
  local block, s = args.block or ctx.block_id, settings.get()
  s.session = args.session or ctx.session_id
  s.turn = (args.part or args.turn) and { id = args.part or args.turn, from = args.part } or nil
  if args.ready then return M.ready(block, s, false, args.ready == "newest") end

  local done = pause_or_take_over(ctx, block, s, args.switch)
  if done then return done end

  -- Paused partway through this pane: carry on from there, unless it has answered you since.
  if mode == nil and not s.turn and queue.paused(block) and not queue.unheard()
      and not agents.went_on(block, s, queue.paused_since()) then
    local r, why = play.resume(ctx, block, s.session)
    if r then return r end
    if why then return notice.no_sound(ctx, why, s.session) end
  end

  local sections, err = reading.of(block, mode, s)
  if not sections then
    util.log("warn", "could not read the pane: " .. tostring(err))
    return { ok = false, error = err }
  end
  local r = play.deliver(ctx, sections, "play", block, s.session)
  if r.ok then agents.mark_heard(sections.marker) end
  r.mode, r.start = sections.mode, sections.start
  return r
end

-- A reading for the voice pane to show by itself, while the queue has another.
function M.look(sections)
  local texts = {}
  for i, text in ipairs(sections) do texts[i] = text end
  return {
    ok = false, busy = true, sections = texts, start = sections.start or 1,
    prompt = sections.prompt, turn = sections.turn, ids = sections.ids,
  }
end

-- Are you in the middle of a reading that a new one mustn't take the place of?
local function in_the_middle(block, s, went, newest)
  if queue.playing() then return true end
  local st = queue.status(0)
  local older = st.block == block and st.turn and st.turn.later and not (went or newest)
  if not queue.paused(st.block) or queue.unheard() and not older then return false end
  if st.block == block then return not agents.went_on(block, s, queue.paused_since()) end
  return not went
end

-- Put a pane's last reply where the page shows it and Play begins, without reading it. It doesn't
-- take the place of a reading you're in the middle of, unless that's over: the agent has answered
-- you since, or you just went to this pane from another (`went`). Nor that of an older reply of
-- this pane which you've gone back to, except with `newest`.
--
-- Then the answer has busy = true, and the reply for the voice pane to show by itself. When that's
-- what you're in the middle of, with more written since, the reading goes on with that.
function M.ready(block, s, went, newest)
  route.tell_clips(s)
  local sections, err = reading.of(block, nil, s)
  if not sections then return { ok = false, error = err, busy = queue.playing() or nil } end
  if in_the_middle(block, s, went, newest) then
    local r, more = M.look(sections), nil
    r.same, more = queue.grow(sections, sections.key, { block = block, turn = sections.turn, ids = sections.ids })
    if more then agents.mark_heard(sections.marker) end -- it will be, as part of what you hear now
    return r
  end
  queue.ready(sections, sections.key, {
    block = block, session = s.session, prompt = sections.prompt, turn = sections.turn, ids = sections.ids,
  }, sections.start, sections.marker)
  return { ok = true, sections = #sections }
end

-- Have the device that asks play Rex Speaker again, for the voice pane: you came there straight
-- from another tab, so it let go of that (see join.lua).
function M.connect(ctx, args)
  local session = ctx.at or args.session or ctx.session_id
  if audio.connected(session, audio.SPEAKER) then return { ok = true, already = true } end
  return { ok = join.back({
    session = session, client = ctx.client_id, device = route.device(ctx), block = ctx.from or ctx.block_id,
    wait = ctx.wait,
  }) }
end

-- The window by itself, on any device: a pane's last reply to read, hear and answer, beside your
-- sessions.
function M.window(ctx, args)
  args = args or {}
  local block, s = args.block or ctx.block_id, settings.get()
  s.session = args.session or ctx.session_id
  local missing = window.missing((render.engine(s)))
  if missing then
    notice.show("The window can't open here", missing)
    return { ok = false, error = missing }
  end
  if block then M.ready(block, s, true) end
  return play.window(ctx, block, s.session)
end

-- Every agent reply you haven't heard, oldest first. With several, each starts with what you
-- asked, so it makes sense when you come back.
local function unread_sections(replies, s)
  local out = { ids = {}, mode = "unread" }
  local function add(text, id)
    out[#out + 1] = text
    out.ids[#out] = id
  end
  if #replies == 1 then out.prompt = reading.first_words(replies[1].prompt, 100) end
  for i, reply in ipairs(replies) do
    if #replies > 1 then
      local intro = "Reply " .. i .. " of " .. #replies .. "."
      if reply.prompt ~= "" then
        intro = intro .. " You asked: " .. clean.clean(reading.first_words(reply.prompt, 14), { skip_code = false })
      end
      add(intro, false)
    end
    for k, text in ipairs(reply.texts) do
      for _, section in ipairs(reading.sections(clean.markdown(text, s))) do add(section, reply.ids[k]) end
    end
  end
  return out
end

-- With args.append they go after what's in the queue, and with args.quiet nothing is said when
-- there are none: that's how the auto-read watcher asks.
function M.unread(ctx, args)
  ctx, args = ctx or {}, args or {}
  local block, s = args.block or ctx.block_id, settings.get()
  s.session = args.session or ctx.session_id
  if args.quiet and not s.notes then s.notes = "none" end -- auto-read waits for the message
  local replies, why, marker = agents.unread(block, s)
  if not replies then return { ok = false, error = why } end
  if #replies == 0 then
    if not args.quiet then play.deliver(ctx, { "Nothing new." }, "play") end
    return { ok = true, unread = 0 }
  end
  local how = args.append and "append" or "play"
  -- It waits behind something you paused, but not if you've said something here since.
  local since, at = queue.paused_since(), replies[#replies].at
  if since and at and at > since then how = "play" end
  local r = play.deliver(ctx, unread_sections(replies, s), how, block, s.session, args.quiet and args.append)
  if r.ok then agents.mark_heard(marker) end
  r.unread = #replies
  return r
end

-- The reply before the one in the queue, or after it when `step` is 1, from its start: all the
-- agent wrote between two of your messages. With args.show it's only read if something is being
-- read already. With args.turn and args.look it's the one before or after that reply of this
-- pane, for the voice pane to show by itself.
function M.turn(ctx, step, args)
  ctx, args = ctx or {}, args or {}
  local from = queue.status(0)
  if args.turn then
    from = { block = args.block or ctx.block_id, session = args.session or ctx.session_id, turn = { id = args.turn } }
  end
  if not (from.block and from.turn) then return { ok = false, error = "Nothing to go back in" } end
  local s = settings.get()
  s.session, s.turn = from.session, { id = from.turn.id, step = step }
  local sections, err = reading.of(from.block, "reply", s)
  if not sections then return { ok = false, error = err } end
  if args.look then return M.look(sections) end
  if (queue.playing() or not args.show) and play.settings(ctx) then
    local r = play.deliver(ctx, sections, "play", from.block, from.session)
    if r.ok then agents.mark_heard(sections.marker) end
    return r
  end
  queue.pause()
  queue.ready(sections, sections.key, {
    block = from.block, session = from.session, prompt = sections.prompt, turn = sections.turn,
  }, 1, sections.marker)
  return { ok = true, sections = #sections }
end

return M
