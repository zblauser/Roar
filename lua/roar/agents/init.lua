-- What an agent wrote, from its own log rather than from the screen.
--
-- The screen is a lossy copy: it wraps, scrolls away, and mixes the reply with what tools print.
-- Agents write each reply to disk with exact boundaries and the original Markdown, which is what a
-- "read aloud" button in a chat app reads. Of any other program Roar reads the screen.
--
-- Each agent has a file here, such as claude.lua. To add one, write another and put it in the list
-- below. It has
--
--   name                    what it's called
--   detect(proc)            is it this one? `proc` is the pane's foreground process as Rex reports
--                           it: { pid, name, argv0, path, cwd }
--   log(proc, opts)         the file with the conversation, and an id for that; or nil and why not
--   turns(lines, so_far)    what's in these lines of it, to be read aloud, and how far that got.
--                           With that as `so_far` the lines are the ones that come next
--   reader(add, touch)      the same, to be shown: a function that gets the lines one by one, with
--                           where each starts, and calls add(item) and touch(item), see chat.lua
--   status(proc, opts)      "busy" or "idle", and since when; nil when it's not known
--   title(proc)             what you called the conversation; may be left out
--
-- Turns come oldest first. A turn is your message and all the agent wrote before your next one:
--   { prompt = "...", at = "2026-12-23T16:37:12Z", whole = false when your message is further back,
--     parts = { { text = "markdown", id =, run =, note =, answered = } } }
-- Parts with the same run make up one message: what the agent wrote between two of its tool calls.
-- `note` marks a line about what it's doing, as opposed to a message for you, and `answered` a
-- question that you've answered.

local util = require("roar.util")
local tail = require("roar.agents.tail")
local turns = require("roar.agents.turns")

local M = {
  adapters = {
    require("roar.agents.claude"),
    require("roar.agents.hako"),
  },
}

-- The agent in a pane -----------------------------------------------------------------

-- The program a pane runs; nil, and why if Rex couldn't say.
function M.foreground(block, session)
  local r, err = util.block_call("process", block, session)
  return r and r.foreground, err
end

-- Whose process this is.
function M.adapter(proc)
  for _, a in ipairs(proc and M.adapters or {}) do
    if a.detect(proc) then return a end
  end
  return nil
end

-- The one with this name.
function M.named(name)
  for _, a in ipairs(M.adapters) do
    if a.name == name then return a end
  end
  return nil
end

local function find(block, session)
  local proc = M.foreground(block, session)
  if not proc then return nil, "no foreground process" end
  local a = M.adapter(proc)
  if not a then return nil, "no adapter for " .. tostring(proc.argv0 or proc.name) end
  return a, proc
end

function M.detect(block, session)
  local a = find(block, session)
  return a and a.name
end

-- What the agent running as `proc` is doing ("busy", "idle"), and since when; nil when it doesn't
-- say, or isn't an agent. Only reads the agent's files.
function M.status(proc, opts)
  local a = M.adapter(proc)
  if a then return a.status(proc, opts) end
  return nil
end

-- What the program in a pane is doing, as util.doing says it. Of an agent that doesn't
-- tell Rex, it's what its own files say.
function M.doing(block, session, opts)
  local now = util.doing(block, session)
  if now then return now end
  local status = M.status(M.foreground(block, session), opts)
  return status and { state = status == "busy" and "working" or "idle" } or nil
end

-- What a pane is called. An agent that only calls itself by its name, as in "hako", gets
-- that of its conversation as well: "hako/engine".
function M.title(block, session, proc)
  local title = util.title(block, session)
  local a = M.adapter(proc or M.foreground(block, session))
  if a and a.title and (title == "" or title == a.name) then
    local ok, own = pcall(a.title, proc or M.foreground(block, session))
    if ok and (own or "") ~= "" and own ~= a.name then title = a.name .. "/" .. own end
  end
  return title
end

-- The log of the conversation in a pane, its id, and whose it is; or nil and why not.
function M.log_of(block, session, opts)
  local a, proc = find(block, session)
  if not a then return nil, proc end
  local path, id = a.log(proc, opts)
  return path, id, a.name
end

-- What you've heard -------------------------------------------------------------------
--
-- heard.json has the id of the last part you heard of each conversation, by agent and
-- conversation. A marker is { key =, id = }.

local function load_markers() return util.recall("heard") end

function M.mark_heard(marker)
  if not marker or not marker.id then return end
  local markers = load_markers()
  markers[marker.key] = marker.id
  util.keep("heard", markers)
end

-- The turns of the conversation that `proc` is in, and a marker for the last part you heard of it;
-- or nil and why not. With `back` it goes back to that part. `markers` when you have those already.
function M.turns(a, proc, opts, back, markers)
  local path, id = a.log(proc, opts)
  if not path then return nil, a.name .. ": " .. tostring(id) end
  local key = a.name .. ":" .. id
  local heard = (markers or load_markers())[key]
  local found, err = tail.read_back(path, a.turns, opts, back and heard or nil)
  if not found then return nil, a.name .. ": " .. err end
  return found, { key = key, id = heard }
end

local function conversation(block, opts, back)
  local a, proc = find(block, opts.session)
  if not a then return nil, proc end
  local found, marker = M.turns(a, proc, opts, back)
  return found, marker, a.name
end

-- What to read ------------------------------------------------------------------------

-- The turn that was asked for, see reply(): its parts, the one to begin with, and the turn.
local function pick(found, ask, heard, notes)
  if not ask then return turns.latest(found, heard, notes) end
  local step = ask.step or 0
  local parts, turn = turns.step(found, ask.id, step, notes)
  if not parts then return nil, step < 0 and "Nothing before that" or "Nothing after that" end
  for i, p in ipairs(parts) do
    if ask.from and p.id == ask.from then return parts, i, turn end
  end
  return parts, 1, turn
end

-- The reply to read in a pane, the agent's name, and a marker for mark_heard once it has been
-- queued; or nil and why, when there's no agent or its log can't be read. The reply is
--   { texts = { "markdown", ... }, ids = what chat.lua knows each by, start = the one to begin with,
--     prompt = what you had asked, turn = { id =, earlier =, later = there's one before it, or after } }
-- and has no texts when the agent hasn't written anything yet.
--
-- It's the latest one, unless opts.turn = { id =, step = } asks for the one that many turns
-- after a turn it named before. Then it's nil if there's none. With `from` in there it begins
-- with the part of that id.
function M.reply(block, opts)
  opts = opts or {}
  local found, marker, name = conversation(block, opts)
  if not found then return nil, marker end
  local parts, start, turn = pick(found, opts.turn, marker.id, opts.notes)
  if not parts then
    if opts.turn then return nil, start end
    return { texts = {}, start = 1 }, name, { key = marker.key }
  end

  local texts, ids, id = {}, {}, turn.parts[1].id
  for i, p in ipairs(parts) do texts[i], ids[i] = p.text, p.id or false end
  local later = turns.step(found, id, 1, opts.notes) ~= nil
  local earlier = turns.step(found, id, -1, opts.notes) ~= nil or not (found.all or found[1] ~= turn)
  -- an old one isn't what you heard last
  local last = not later and parts[#parts].id or nil
  return {
    texts = texts, ids = ids, start = start, prompt = turn.prompt,
    turn = { id = id, earlier = earlier, later = later },
  }, name, { key = marker.key, id = last }
end

-- What you haven't heard yet, oldest first, as { prompt, at, texts, ids } tables, the agent's name,
-- and a marker for the newest; or nil and why.
function M.unread(block, opts)
  opts = opts or {}
  local found, marker, name = conversation(block, opts, true)
  if not found then return nil, marker end
  local out, id = {}, nil
  for i, turn in ipairs(turns.not_heard(found, marker.id, opts.max_unread, opts.notes)) do
    local one = { prompt = turn.prompt, at = turn.at, texts = {}, ids = {} }
    for k, p in ipairs(turn.parts) do one.texts[k], one.ids[k], id = p.text, p.id or false, p.id end
    out[i] = one
  end
  return out, name, { key = marker.key, id = id }
end

-- Take all that's there as heard.
function M.catch_up(block, opts)
  local found, marker = conversation(block, opts or {})
  for i = #(found or {}), 1, -1 do
    local parts = found[i].parts
    if #parts > 0 then return M.mark_heard({ key = marker.key, id = parts[#parts].id }) end
  end
end

-- Has the agent in a pane answered something you said after `when`, a time in UTC as
-- queue.paused_since gives it? Then what you paused there is over.
function M.went_on(block, opts, when)
  local found = conversation(block, setmetatable({ glance = true }, { __index = opts or {} }))
  local _, _, turn = turns.latest(found or {})
  return turn ~= nil and turn.at ~= nil and turn.at > when
end

return M
