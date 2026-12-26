-- rex-voice/agents.lua
-- Read an agent's last reply from its own transcript instead of the screen.
--
-- The screen is a lossy copy: it wraps, scrolls away, and mixes the reply with
-- tool output. Agents write each reply to disk with exact boundaries and the
-- original markdown, which is what a "read aloud" button in a chat app reads.
--
-- An adapter is { name, detect(proc), status(proc, opts), turns(proc, opts, back_to) },
-- and may have title(proc), what you called the conversation.
-- proc is the pane's foreground process as the terminal's `process` method
-- reports it: { pid, name, argv0, path, cwd }. turns returns the conversation and
-- a name for it, or nil and a reason, in which case rex-voice falls back to
-- reading the screen. Oldest first, a turn is your message and all the agent
-- wrote before your next one:
--   { prompt = "...", at = "2026-12-23T16:37:12Z", parts = { { text = "markdown", id = , run = , note = } } }
-- at is when you said it, in UTC. Parts with the same run make up one message: what the
-- agent wrote between two of its tool calls. note marks a line about what it's doing,
-- as opposed to a message for you.

local here = (...):match("^(.*)%.[^.]+$")
local util = require(here and (here .. ".util") or "util")

local M = { adapters = {} }

local MB = 1024 * 1024

local home = util.home
local read_file = util.read

-- The last `bytes` of a file, split into whole lines (oldest first), and whether that's all
-- of it. Then where they begin, how long the file is, and its last bytes, to know it by.
local function tail_lines(path, bytes)
  local f = io.open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  local start = math.max(0, size - bytes)
  f:seek("set", start)
  local data = f:read("*a") or ""
  f:close()
  local lines = {}
  for line in data:gmatch("[^\n]+") do lines[#lines + 1] = line end
  if start > 0 then table.remove(lines, 1) end -- first line is partial
  return lines, start == 0, start, start + #data, data:sub(-200)
end

-- The program a pane runs; nil, and why if Rex couldn't say.
function M.foreground(block_id, session)
  local r, err = util.block_call("process", block_id, session)
  return r and r.foreground, err
end

-- Claude Code -------------------------------------------------------------
--
-- ~/.claude/sessions/<pid>.json names the session a running claude process
-- is in; ~/.claude/projects/<project>/<sessionId>.jsonl is its transcript,
-- with an entry for each thing written, by you, by Claude or by its tools.

local claude = { name = "claude" }
local transcript_cache = {}

function claude.detect(proc)
  if not proc then return false end
  if proc.argv0 == "claude" or proc.argv0 == "claude.exe" then return true end
  return (proc.path or ""):gsub("\\", "/"):find("/claude/versions/", 1, true) ~= nil
end

local function claude_dir(opts)
  return (opts and opts.claude_dir) or util.env("CLAUDE_CONFIG_DIR") or (home() .. "/.claude")
end

-- "busy" while Claude works on a turn, "idle" when it's waiting for you, and since when.
-- It has more names for the second, such as "shell" when a command it started still runs.
function claude.status(proc, opts)
  local info = util.read_json(claude_dir(opts) .. "/sessions/" .. tostring(proc.pid) .. ".json")
  local status = info and info.status
  if not status then return nil end
  return status == "busy" and "busy" or "idle", (tonumber(info.statusUpdatedAt) or 0) / 1000
end

local function claude_transcript(proc, opts)
  local dir = claude_dir(opts)
  local meta = read_file(dir .. "/sessions/" .. tostring(proc.pid) .. ".json")
  if not meta then return nil, "no session file for pid " .. tostring(proc.pid) end
  local info = rex.json.decode(meta)
  local sid = info and info.sessionId
  if not sid then return nil, "session file has no sessionId" end
  local cached = transcript_cache[sid]
  if cached then
    local f = io.open(cached, "r")
    if f then f:close(); return cached, sid end
  end
  -- Claude names a project's folder after its directory, with every
  -- character that isn't a letter or digit turned into "-".
  local path
  local cwd = info.cwd or proc.cwd
  if cwd then
    local guess = dir .. "/projects/" .. cwd:gsub("[^%w]", "-") .. "/" .. sid .. ".jsonl"
    if util.exists(guess) then path = guess end
  end
  if not path and not util.windows then
    local r = rex.exec({ "find", dir .. "/projects", "-maxdepth", "2", "-name", sid .. ".jsonl" })
    path = r and r.ok and r.stdout:match("([^\n]+)")
  end
  if not path then return nil, "no transcript for session " .. sid end
  transcript_cache[sid] = path
  return path, sid
end

-- An entry's text, with what the harness added taken out, such as
-- <system-reminder>...</system-reminder>.
local function prompt_text(content)
  if type(content) == "table" then
    local parts = {}
    for _, part in ipairs(content) do
      if part.type == "text" and part.text then parts[#parts + 1] = part.text end
    end
    content = table.concat(parts, " ")
  end
  if type(content) ~= "string" then return "" end
  content = content:gsub("<([%w%-_]+)[^>]*>.-</%1>", "")
  return (content:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- Claude Code writes down news for Claude as if you had typed it: the summary after
-- it compacted the conversation, a background task that ended, a wake-up, what a
-- slash command printed. Newer versions say who an entry is from, older ones only
-- show it by how it starts.
local NEWS = { "<task-notification", "<command-name", "<local-command", "<bash-", "[Request interrupted" }

-- "agent", "you", "news", or "result" for what a tool gave back.
local function from(entry)
  if entry.type == "assistant" then return "agent" end
  local content = entry.message and entry.message.content
  local first = content
  if type(content) == "table" then
    for _, part in ipairs(content) do
      if part.type == "tool_result" then return "result" end
    end
    first = (content[1] or {}).text
  end
  if entry.isCompactSummary then return "news" end
  if entry.turnOrigin then return entry.turnOrigin == "human" and "you" or "news" end
  if entry.isMeta or not content then return nil end
  first = tostring(first or ""):gsub("^%s+", "")
  for _, start in ipairs(NEWS) do
    if first:sub(1, #start) == start then return "news" end
  end
  return "you"
end

-- A question Claude asks with a list to pick from, as text.
local function question(input)
  local out = {}
  for _, q in ipairs(type(input) == "table" and type(input.questions) == "table" and input.questions or {}) do
    out[#out + 1] = tostring(q.question or "")
    for i, option in ipairs(type(q.options) == "table" and q.options or {}) do
      local label, more = tostring(option.label or ""), option.description
      out[#out + 1] = "- Option " .. i .. ": " .. label .. (more and more ~= "" and (". " .. more) or "")
    end
  end
  return table.concat(out, "\n")
end

-- Claude writes a line before most tool calls ("Checking the log."), and its message
-- once it's done. Those lines are notes. Of 4,000 of them 99 in 100 were shorter than
-- this; what's longer is a message too.
local NOTE = 300

-- The turns in a transcript's lines, and how far it got. With that as `so_far` the lines are
-- the ones that come next. Kept free of files, so it can be tested.
function claude.turns_from_lines(lines, so_far)
  local st = so_far or { turns = {}, run = 1, fresh = {}, asked = {}, open = 0 }
  local turns, cur, run = st.turns, st.cur, st.run
  local fresh = st.fresh -- what it wrote since the last tool call
  local asked, open = st.asked, st.open -- [tool call] = the question it asks, and how many wait for an answer
  local function turn(prompt, whole, entry)
    cur = { prompt = prompt, parts = {}, whole = whole, at = entry.timestamp }
    turns[#turns + 1] = cur
  end
  local function add(text, entry)
    local part = { text = text, id = entry.uuid, run = run }
    cur.parts[#cur.parts + 1] = part
    return part
  end
  for _, line in ipairs(lines) do
    -- Cheap filter before decoding: only user and assistant entries matter.
    if line:find('"queued_command"', 1, true) and line:find('"humanTurn":true', 1, true) then
      local entry = rex.json.decode(line) -- what you said while it was at work, once it got to it
      local said = entry and entry.type == "attachment" and entry.attachment or {}
      if said.type == "queued_command" and said.humanTurn then
        turn(prompt_text(said.prompt), true, entry)
        run, fresh = run + 1, {}
      end
    elseif open == 0 and line:find('"type":"tool_result"', 1, true) then
      -- What a tool gave back is most of a transcript, and only matters after a question.
    elseif line:find('"type":"assistant"', 1, true) or line:find('"type":"user"', 1, true) then
      local entry = rex.json.decode(line)
      local content = entry and entry.message and entry.message.content
      local who = entry and (entry.type == "user" or entry.type == "assistant") and not entry.isSidechain and from(entry)
      if who == "you" then
        turn(prompt_text(content), true, entry)
        run, fresh = run + 1, {}
      elseif who == "news" then
        run, fresh = run + 1, {}
      elseif who == "result" then
        for _, part in ipairs(content) do
          local q = asked[part.tool_use_id or ""]
          if q and not q.answered then q.answered, open = true, open - 1 end
        end
      elseif who == "agent" and type(content) == "table" then
        if not cur then turn("", false, entry) end -- your message is further back
        for _, part in ipairs(content) do
          if part.type == "text" and tostring(part.text):find("%S") then
            fresh[#fresh + 1] = add(part.text, entry)
          elseif part.type == "tool_use" then
            local text = part.name == "AskUserQuestion" and question(part.input) or ""
            if text ~= "" then
              asked[part.id or ""], open = add(text, entry), open + 1
            else
              for _, before in ipairs(fresh) do before.note = #before.text <= NOTE or nil end
            end
            run, fresh = run + 1, {}
          end
        end
      end
    end
  end
  st.cur, st.run, st.fresh, st.open = cur, run, fresh, open
  return turns, st
end

-- Where in a turn the part with this id is.
local function place(turn, id)
  for i = #turn.parts, 1, -1 do
    if id and turn.parts[i].id == id then return i end
  end
  return nil
end

-- Do these go back to the message that the latest reply answers? Or, with the id of a
-- part, to the message before the one that part is about?
local function complete(turns, before)
  local below = before == nil
  for i = #turns, 1, -1 do
    if below and #turns[i].parts > 0 then return turns[i].whole end
    below = below or place(turns[i], before) ~= nil
  end
  return false
end

-- What was found in the end of a file last time holds until there's more in it, so going from
-- one agent to another and back is no work. And then only what's new is read, if `parse` can go
-- on from where it was: that's how you can follow an agent that's writing.
local parsed, held = {}, 0
local function parse_tail(path, parse, bytes)
  local f = io.open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  local function ending(at) -- the last bytes before a place, to know it by
    f:seek("set", math.max(0, at - 200))
    return at == 0 and "" or f:read(math.min(200, at)) or ""
  end
  local key = bytes .. ":" .. path
  local known = parsed[key]
  if known and (known.parse ~= parse or known.size > size or known.mark ~= ending(known.size)) then known = nil end
  if known and known.size < size then
    local more = known.so_far and size - known.from < 2 * bytes + MB and f:read("*a") -- it's right there after ending()
    if more and more:sub(-1) == "\n" then
      local lines = {}
      for line in more:gmatch("[^\n]+") do lines[#lines + 1] = line end
      known.turns, known.so_far = parse(lines, known.so_far)
      known.size = known.size + #more
      known.mark = ending(known.size)
    else
      known = nil
    end
  end
  f:close()
  if known then return known.turns, known.all end
  local lines, all, from, now, mark = tail_lines(path, bytes)
  if not lines then return nil end
  if not parsed[key] then held = held + 1 end
  if held > 60 then parsed, held = {}, 1 end
  local turns, so_far = parse(lines)
  if mark:sub(-1) ~= "\n" then so_far = nil end -- its last line isn't all there yet
  parsed[key] = { size = now, mark = mark, from = from, parse = parse, turns = turns, so_far = so_far, all = all }
  return turns, all
end

-- The conversation in a file, read by `parse` from as far back as it takes for that, or for
-- the part with this id. With opts.glance its end is enough, with opts.turn it's the turn
-- before that one too. `all` in the result says whether that's the whole file.
function M.read_back(path, parse, opts, id)
  local turns
  for _, bytes in ipairs({ opts.glance and MB / 4 or MB, 4 * MB, 16 * MB, opts.turn and 64 * MB or nil }) do
    local all
    turns, all = parse_tail(path, parse, bytes)
    if not turns then return nil, "cannot read " .. path end
    turns.all = all
    if opts.glance and M.latest(turns) then break end
    local found = not id or bytes > MB -- you may have heard that long ago
    for _, turn in ipairs(found and {} or turns) do found = found or place(turn, id) ~= nil end
    if all or (found and complete(turns, opts.turn and opts.turn.id)) then break end
  end
  return turns
end

function claude.turns(proc, opts, back_to)
  local path, sid = claude_transcript(proc, opts)
  if not path then return nil, sid end
  local turns, err = M.read_back(path, claude.turns_from_lines, opts, back_to and back_to(sid))
  return turns, turns and sid or err
end

M.adapters[#M.adapters + 1] = claude

-- hako ----------------------------------------------------------------------
--
-- https://github.com/mithraeums/hako-code. ~/.hako/projects/<folder>/sessions/<id>.jsonl
-- is a chat, with a row for each thing written. A hako that runs has a file in
-- agents/<id>/ beside it, named by its process: its name, model and what it's doing.

local hako = { name = "hako" }
local hako_files = {}

function hako.detect(proc)
  if not proc then return false end
  return proc.argv0 == "hako" or (proc.path or ""):find("/hako$") ~= nil
end

local function hako_file(proc)
  local known = hako_files[proc.pid]
  if known and util.exists(known) then return known end
  local dir = home() .. "/.hako/projects/" .. (proc.cwd or ""):gsub("/", "-") .. "/agents"
  local r = rex.exec({ "find", dir, "-mindepth", "2", "-maxdepth", "2", "-name", tostring(proc.pid) }, { stderr = false })
  hako_files[proc.pid] = r and r.stdout and r.stdout:match("([^\n]+)") or nil
  return hako_files[proc.pid]
end

local function hako_chat(proc)
  local file = hako_file(proc)
  if not file then return nil, "no session for pid " .. tostring(proc.pid) end
  local dir, id = file:match("^(.*)/agents/([^/]+)/[^/]+$")
  return dir .. "/sessions/" .. id .. ".jsonl", id
end

function hako.status(proc)
  local file = hako_file(proc)
  local state = file and (read_file(file) or ""):match("^[^\t]*\t[^\t]*\t[^\t]*\t(%a+)")
  return state and (state == "busy" and "busy" or "idle"), 0
end

-- What you called the chat, with :rename.
function hako.title(proc)
  local path = hako_chat(proc)
  local lines = path and tail_lines(path, 4 * MB) or {}
  for i = #lines, 1, -1 do
    if lines[i]:find('"role":"meta"', 1, true) then return (rex.json.decode(lines[i]) or {}).name end
  end
end

-- Some models write their tool calls into the message.
local function without_calls(text)
  return (text:gsub("<tool_call>.-</tool_call>", ""):gsub("<tool .-</tool>", ""):gsub("<write_file.-</write_file>", ""))
end

function hako.turns_from_lines(lines, so_far)
  local st = so_far or { turns = {}, run = 1, fresh = {} }
  local turns, cur, run, fresh = st.turns, st.cur, st.run, st.fresh
  for _, line in ipairs(lines) do
    local role = line:match('"role":"(%l+)"')
    local row = (role == "user" or role == "assistant") and rex.json.decode(line)
    if row and (role == "user" or not cur) then
      cur = { prompt = role == "user" and prompt_text(row.content) or "", parts = {}, whole = role == "user",
        at = tonumber(row.ts) and os.date("!%Y-%m-%dT%H:%M:%SZ", row.ts) or nil }
      turns[#turns + 1] = cur
      run, fresh = run + 1, {}
    end
    if row and role == "assistant" then
      local text = without_calls(tostring(row.content))
      if text:find("%S") then
        local part = { text = text, id = tostring(row.ts) .. "-" .. #row.content, run = run }
        cur.parts[#cur.parts + 1], fresh[#fresh + 1] = part, part
      end
    elseif role == "tool" then
      for _, before in ipairs(fresh) do before.note = #before.text <= NOTE or nil end
      run, fresh = run + 1, {}
    end
  end
  st.cur, st.run, st.fresh = cur, run, fresh
  return turns, st
end

function hako.turns(proc, opts, back_to)
  local path, id = hako_chat(proc)
  if not path then return nil, id end
  local turns, err = M.read_back(path, hako.turns_from_lines, opts, back_to and back_to(id))
  return turns, turns and id or err
end

M.adapters[#M.adapters + 1] = hako

-- What to read ---------------------------------------------------------------

-- With notes = false, the last few are still read while an agent is at work.
local FEW = 5

-- The parts of a turn to read: all of them, in order, except a question you've answered.
-- With notes = false only the messages, and the last few notes that come after them, since
-- then the agent is still at work. With "none" not even those.
local function worth(turn, notes)
  local out, last = {}, 0
  for i, p in ipairs(turn.parts) do
    if not p.note and not p.answered then last = i end
  end
  last = math.max(last, #turn.parts - FEW)
  for i, p in ipairs(turn.parts) do
    if not p.answered and (not p.note or (notes ~= false and notes ~= "none") or (i > last and notes == false)) then
      out[#out + 1] = { text = p.text, id = p.id, run = p.run, at = i }
    end
  end
  return out
end

-- What the agent wrote since your last message, the part to begin with, and the turn. It
-- begins right after your message or, if you've heard some of it, with what came after
-- that: `heard` is the id of the last part you heard. When there's nothing new it's all of
-- it once more. When nothing has been written since your message, it's about the one before.
function M.latest(turns, heard, notes)
  for i = #turns, 1, -1 do
    local parts = worth(turns[i], notes)
    if #parts > 0 then
      local at = place(turns[i], heard) or 0
      for k, p in ipairs(parts) do
        if p.at > at then return parts, k, turns[i] end
      end
      return parts, 1, turns[i]
    end
  end
  return nil
end

-- The turn `step` turns after the one with this part, or before it if that's negative, not
-- counting those with nothing to read: its parts and the turn, or nil.
function M.turn(turns, id, step, notes)
  local i
  for k, turn in ipairs(turns) do
    if place(turn, id) then i = k end
  end
  if not i then return nil end
  while step ~= 0 do
    i = i + (step < 0 and -1 or 1)
    if not turns[i] then return nil end
    if #worth(turns[i], notes) > 0 then step = step + (step < 0 and 1 or -1) end
  end
  return worth(turns[i], notes), turns[i]
end

-- The turns with parts you haven't heard, oldest first, each { prompt =, parts = }: the
-- last `most` of them at the most. Without `heard`, or when it's too long ago to be found,
-- it's what `latest` begins with.
function M.not_heard(turns, heard, most, notes)
  local from
  for i, turn in ipairs(turns) do
    if place(turn, heard) then from = i end
  end
  if not from then
    local parts, start, turn = M.latest(turns, nil, notes)
    if not parts then return {} end
    local rest = {}
    for k = start, #parts do rest[#rest + 1] = parts[k] end
    return { { prompt = turn.prompt, at = turn.at, parts = rest } }
  end
  local out = {}
  for i = from, #turns do
    local at, new = place(turns[i], heard) or 0, {}
    for _, p in ipairs(worth(turns[i], notes)) do
      if p.at > at then new[#new + 1] = p end
    end
    if #new > 0 then out[#out + 1] = { prompt = turns[i].prompt, at = turns[i].at, parts = new } end
  end
  while #out > (most or 5) do table.remove(out, 1) end
  return out
end

local function adapter_for(block_id, session)
  local proc = M.foreground(block_id, session)
  if not proc then return nil, nil, "no foreground process" end
  for _, a in ipairs(M.adapters) do
    if a.detect(proc) then return a, proc end
  end
  return nil, proc, "no adapter for " .. tostring(proc.argv0 or proc.name)
end

-- "Last heard" markers: { [adapter:conversation] = id of the last part heard }.
local function markers_path()
  return util.state_dir() .. "/heard.json"
end

local function load_markers()
  local s = read_file(markers_path())
  return (s and rex.json.decode(s)) or {}
end

function M.mark_heard(marker)
  if not marker or not marker.id then return end
  local m = load_markers()
  m[marker.key] = marker.id
  util.write(markers_path(), rex.json.encode(m))
end

-- The conversation in a pane: its turns, the agent's name, and { key =, id = }, the
-- last part you heard; or nil and why not. With `back` it goes back to that part.
local function conversation(block_id, opts, back)
  local a, proc, err = adapter_for(block_id, opts.session)
  if not a then return nil, err end
  local markers = load_markers()
  local function heard(name) return markers[a.name .. ":" .. tostring(name)] end
  local turns, name = a.turns(proc, opts, back and heard)
  if not turns then return nil, a.name .. ": " .. tostring(name) end
  return turns, a.name, { key = a.name .. ":" .. tostring(name), id = heard(name) }
end

-- The reply to read in a pane: { texts = { "markdown", ... }, start = the one to begin
-- with, prompt = what you had asked, turn = { id = the name of this turn, earlier =, later =
-- there's one before it, or after } }, the agent's name, and a marker for mark_heard once
-- it has been queued. No texts when it hasn't written anything yet. nil and a reason when
-- there's no agent, or its transcript can't be read.
--
-- It's the latest one, unless opts.turn = { id =, step = } asks for the one that many turns
-- after a turn it named before. Then it's nil if there's none.
function M.reply(block_id, opts)
  opts = opts or {}
  local turns, name, marker = conversation(block_id, opts)
  if not turns then return nil, name end
  local ask, parts, start, turn = opts.turn, nil, 1, nil
  if ask then
    parts, turn = M.turn(turns, ask.id, ask.step or 0, opts.notes)
    if not parts then return nil, (ask.step or 0) < 0 and "Nothing before that" or "Nothing after that" end
  else
    parts, start, turn = M.latest(turns, marker.id, opts.notes)
  end
  if not parts then return { texts = {}, start = 1 }, name, { key = marker.key } end
  local texts, id = {}, turn.parts[1].id
  for i, p in ipairs(parts) do texts[i] = p.text end
  local later = M.turn(turns, id, 1, opts.notes) ~= nil
  return { texts = texts, start = start, prompt = turn.prompt,
    turn = { id = id, earlier = M.turn(turns, id, -1, opts.notes) ~= nil or not (turns.all or turns[1] ~= turn), later = later } },
    name, { key = marker.key, id = not later and parts[#parts].id or nil } -- an old one isn't what you heard last
end

-- Has the agent in a pane answered something you said after `when`, a time in UTC as
-- queue.paused_since gives it? Then what you paused there is over.
function M.went_on(block_id, opts, when)
  local turns = conversation(block_id, setmetatable({ glance = true }, { __index = opts or {} }))
  local _, _, turn = M.latest(turns or {})
  return turn ~= nil and turn.at ~= nil and turn.at > when
end

-- What you haven't heard yet, oldest first, as { prompt, at, texts } tables, and a marker
-- for the newest; or nil and a reason.
function M.unread(block_id, opts)
  opts = opts or {}
  local turns, name, marker = conversation(block_id, opts, true)
  if not turns then return nil, name end
  local out, id = {}, nil
  for i, turn in ipairs(M.not_heard(turns, marker.id, opts.max_unread, opts.notes)) do
    out[i] = { prompt = turn.prompt, at = turn.at, texts = {} }
    for k, p in ipairs(turn.parts) do out[i].texts[k], id = p.text, p.id end
  end
  return out, name, { key = marker.key, id = id }
end

-- Take all that's there as heard.
function M.catch_up(block_id, opts)
  local turns, _, marker = conversation(block_id, opts or {})
  for i = #(turns or {}), 1, -1 do
    local parts = turns[i].parts
    if #parts > 0 then return M.mark_heard({ key = marker.key, id = parts[#parts].id }) end
  end
end

-- How a message begins, on one line of up to `most` characters, without its markdown.
function M.opening(text, most)
  local s = tostring(text or ""):gsub("```.-```", " "):gsub("%[([^%]]*)%]%([^%)]*%)", "%1")
  s = s:gsub("\n%s*[#>%-*+|]+%s", "\n"):gsub("^%s*[#>%-*+|]+%s", ""):gsub("[*`]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  if #s <= most then return s end
  s = s:sub(1, most)
  s = s:match("^(.*%S)%s") or s:gsub("[\192-\255][\128-\191]*$", "")
  return s:gsub("[%.,:;]$", "") .. "\226\128\166" -- …
end

-- What a pane is called. An agent that only calls itself by its name, as in "hako", gets
-- that of its conversation as well: "hako/engine".
function M.title(block_id, session, proc)
  local title = util.title(block_id, session)
  proc = proc or M.foreground(block_id, session)
  for _, a in ipairs(proc and M.adapters or {}) do
    if a.title and a.detect(proc) and (title == "" or title == a.name) then
      local ok, own = pcall(a.title, proc)
      if ok and (own or "") ~= "" and own ~= a.name then title = a.name .. "/" .. own end
    end
  end
  return title
end

-- What the program in a pane is doing, as util.doing says it. Of an agent that doesn't
-- tell Rex, it's what its own files say.
function M.doing(block_id, session, opts)
  local now = util.doing(block_id, session)
  if now then return now end
  local status = M.status(M.foreground(block_id, session), opts)
  return status and { state = status == "busy" and "working" or "idle" } or nil
end

-- For a list to pick from: what's worth going to first. What waits for your answer comes
-- before what's new and done, then what's still at work, then what you've heard, each
-- with the latest on top.
local function urgency(p) return p.plain and 4 or p.status == "blocked" and 0 or p.status == "busy" and 2 or p.new and 1 or 3 end
function M.sort_panes(panes)
  for i, p in ipairs(panes) do p.nth = i end
  table.sort(panes, function(a, b)
    if urgency(a) ~= urgency(b) then return urgency(a) < urgency(b) end
    if a.since ~= b.since then return a.since > b.since end
    return a.nth < b.nth
  end)
  for _, p in ipairs(panes) do p.nth = nil end
  return panes
end

-- Every pane with an agent, in all sessions, sorted: { block =, session =, place = the
-- session's name, title =, status = "blocked" when it waits for your answer, "busy" or
-- "idle", since = when that began, new = it has written something you haven't heard,
-- text = its question, or how its last message begins }. Without an adapter an agent is
-- any program that tells Rex what it's doing. With opts.terminals the other terminals come
-- after them, with plain = true.
function M.panes(opts)
  opts = opts or {}
  local markers, out = load_markers(), {}
  for _, p in ipairs(util.all_panes()) do
    local proc = M.foreground(p.block, p.session)
    local doing = proc and util.doing(p.block, p.session)
    for _, a in ipairs(proc and M.adapters or {}) do
      if a.detect(proc) then
        local status, since
        if a.status then status, since = a.status(proc, opts) end
        p.status, p.since = status or "idle", since or 0
        local ok, turns, name = pcall(a.turns, proc, setmetatable({ glance = true }, { __index = opts }))
        local parts, _, turn = M.latest(ok and turns or {}, nil, opts.notes)
        if parts then
          local last = turn.parts[parts[#parts].at]
          for i = #parts, 1, -1 do -- a message rather than a note, unless it's at work
            if p.status ~= "busy" and not turn.parts[parts[i].at].note then last = turn.parts[parts[i].at]; break end
          end
          p.new = markers[a.name .. ":" .. tostring(name)] ~= parts[#parts].id
          p.text = M.opening(last.text, 72)
        end
        p.agent = a.name
        break
      end
    end
    if not p.agent and doing and doing.app and (doing.owner or {}).pid == proc.pid then -- it's still running
      p.agent, p.status, p.since, p.text = doing.app, doing.state == "working" and "busy" or "idle", 0, doing.msg
    end
    p.plain = not p.agent and opts.terminals and p.terminal and proc ~= nil or nil
    if p.plain then p.status, p.since, p.text = "idle", 0, "Terminal" end
    if p.agent or p.plain then
      if doing and doing.state == "blocked" then p.status, p.text = "blocked", doing.msg or p.text end
      p.title = M.title(p.block, p.session, proc)
      if p.title == "" then p.title = (proc.cwd or ""):match("([^/\\]+)[/\\]*$") or p.agent end
      out[#out + 1] = p
    end
  end
  return M.sort_panes(out)
end

function M.detect(block_id, session)
  local proc = M.foreground(block_id, session)
  if not proc then return nil end
  for _, a in ipairs(M.adapters) do
    if a.detect(proc) then return a.name end
  end
  return nil
end

-- What the agent running as `proc` is doing ("busy", "idle"), for auto-read;
-- nil when it doesn't say, or isn't an agent. Only reads the agent's files.
function M.status(proc, opts)
  if not proc then return nil end
  for _, a in ipairs(M.adapters) do
    if a.detect(proc) then return a.status and a.status(proc, opts) or nil end
  end
  return nil
end

return M
