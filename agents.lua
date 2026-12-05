-- rex-voice/agents.lua
-- Read an agent's last reply from its own transcript instead of the screen.
--
-- The screen is a lossy copy: it wraps, scrolls away, and mixes the reply with
-- tool output. Agents write each reply to disk with exact boundaries and the
-- original markdown, which is what a "read aloud" button in a chat app reads.
--
-- An adapter is { name, detect(proc), reply(proc, opts) }. proc is the pane's
-- foreground process as the terminal's `process` method reports it:
-- { pid, name, argv0, path, cwd }. reply returns markdown text, or nil and a
-- reason, in which case rex-voice falls back to reading the screen.

local here = (...):match("^(.*)%.[^.]+$")
local util = require(here and (here .. ".util") or "util")

local M = { adapters = {} }

local TERMINAL = "com.superlogical.terminal"
local TAIL_BYTES = 2 * 1024 * 1024 -- how much of a transcript to scan

local home = util.home

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

-- The last `bytes` of a file, split into whole lines (oldest first).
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
  return lines
end

function M.foreground(block_id)
  local args = {}
  if block_id then args.block_id = block_id end
  local r = rex.block.call(TERMINAL, "process", args)
  return r and r.foreground
end

-- Claude Code -------------------------------------------------------------
--
-- ~/.claude/sessions/<pid>.json names the session a running claude process
-- is in; ~/.claude/projects/<project>/<sessionId>.jsonl is its transcript.
-- A reply is every assistant text block after the last message you typed.

local claude = { name = "claude" }
local transcript_cache = {}

function claude.detect(proc)
  if not proc then return false end
  if proc.argv0 == "claude" or proc.argv0 == "claude.exe" then return true end
  return (proc.path or ""):gsub("\\", "/"):find("/claude/versions/", 1, true) ~= nil
end

local function claude_dir(opts)
  return (opts and opts.claude_dir) or (home() .. "/.claude")
end

-- "busy" while Claude works on a turn, "idle" when it's waiting for you.
function claude.status(proc, opts)
  local info = util.read_json(claude_dir(opts) .. "/sessions/" .. tostring(proc.pid) .. ".json")
  return info and info.status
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

-- A user entry you typed, as opposed to a tool result fed back to the model.
local function is_prompt(entry)
  if entry.type ~= "user" or entry.isMeta or entry.isSidechain then return false end
  local content = entry.message and entry.message.content
  if type(content) == "string" then return true end
  if type(content) ~= "table" then return false end
  for _, part in ipairs(content) do
    if part.type == "tool_result" then return false end
  end
  return true
end

local function assistant_text(entry)
  if entry.type ~= "assistant" or entry.isSidechain then return nil end
  local content = entry.message and entry.message.content
  if type(content) ~= "table" then return nil end
  local parts = {}
  for _, part in ipairs(content) do
    if part.type == "text" and part.text and part.text ~= "" then
      parts[#parts + 1] = part.text
    end
  end
  if #parts == 0 then return nil end
  return table.concat(parts, "\n\n")
end

local function prompt_text(entry)
  local content = entry.message and entry.message.content
  if type(content) == "table" then
    local parts = {}
    for _, part in ipairs(content) do
      if part.type == "text" and part.text then parts[#parts + 1] = part.text end
    end
    content = table.concat(parts, " ")
  end
  if type(content) ~= "string" then return "" end
  -- Drop harness-added blocks such as <system-reminder>...</system-reminder>.
  content = content:gsub("<([%w%-_]+)[^>]*>.-</%1>", "")
  return (content:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- Turns, oldest first: { prompt = "...", texts = { "..." }, last = uuid }.
-- A turn is your message and everything the agent wrote before your next.
-- Pure function over transcript lines, so it can be tested without files.
function claude.turns_from_lines(lines)
  local turns, cur = {}, nil
  for _, line in ipairs(lines) do
    -- Cheap filter before decoding: only user and assistant entries matter.
    if line:find('"type":"assistant"', 1, true) or line:find('"type":"user"', 1, true) then
      local entry = rex.json.decode(line)
      if entry then
        if is_prompt(entry) then
          cur = { prompt = prompt_text(entry), texts = {}, last = nil }
          turns[#turns + 1] = cur
        else
          local text = assistant_text(entry)
          if text then
            if not cur then
              cur = { prompt = "", texts = {}, last = nil }
              turns[#turns + 1] = cur
            end
            cur.texts[#cur.texts + 1] = text
            cur.last = entry.uuid or cur.last
          end
        end
      end
    end
  end
  return turns
end

function claude.reply_from_lines(lines)
  local turns = claude.turns_from_lines(lines)
  local last = turns[#turns]
  if not last or #last.texts == 0 then return nil, "no reply yet" end
  return table.concat(last.texts, "\n\n"), last
end

local function load_turns(proc, opts)
  local path, sid = claude_transcript(proc, opts)
  if not path then return nil, sid end
  local lines = tail_lines(path, TAIL_BYTES)
  if not lines then return nil, "cannot read " .. path end
  return claude.turns_from_lines(lines), sid
end

function claude.reply(proc, opts)
  local turns, sid = load_turns(proc, opts)
  if not turns then return nil, sid end
  local last = turns[#turns]
  if not last or #last.texts == 0 then return nil, "no reply yet" end
  return table.concat(last.texts, "\n\n"), sid, last
end

-- Turns with replies you haven't heard. `marker` is the uuid of the last
-- reply entry you heard. Without a marker, or when it scrolled out of the
-- scanned window, only the latest reply counts as unread.
function claude.unread_from_turns(turns, marker, max)
  local out = {}
  local seen = marker == nil
  local found = false
  for _, t in ipairs(turns) do
    if #t.texts > 0 then
      if seen then out[#out + 1] = t end
      if marker and t.last == marker then seen, found = true, true end
    end
  end
  if marker and not found then
    out = {}
    local last = turns[#turns]
    if last and #last.texts > 0 then out[1] = last end
  elseif not marker then
    out = { out[#out] }
  end
  max = max or 5
  while #out > max do table.remove(out, 1) end
  return out
end

-- marker_for(sid) returns the last-heard marker for that session.
function claude.unread(proc, opts, marker_for)
  local turns, sid = load_turns(proc, opts)
  if not turns then return nil, sid end
  return claude.unread_from_turns(turns, marker_for(sid), opts and opts.max_unread), sid
end

M.adapters[#M.adapters + 1] = claude

-- --------------------------------------------------------------------------

local function adapter_for(block_id)
  local proc = M.foreground(block_id)
  if not proc then return nil, nil, "no foreground process" end
  for _, a in ipairs(M.adapters) do
    if a.detect(proc) then return a, proc end
  end
  return nil, proc, "no adapter for " .. tostring(proc.argv0 or proc.name)
end

-- "Last heard" markers: { [adapter:session] = uuid of the last reply heard }.
local function markers_path()
  return util.state_dir() .. "/heard.json"
end

local function load_markers()
  local s = read_file(markers_path())
  return (s and rex.json.decode(s)) or {}
end

function M.mark_heard(key, uuid)
  if not key or not uuid then return end
  local m = load_markers()
  m[key] = uuid
  local f = io.open(markers_path(), "w")
  if f then f:write(rex.json.encode(m)); f:close() end
end

-- Returns markdown text, the adapter name, and a marker to pass to
-- mark_heard once it has been queued; or nil and a reason.
function M.reply(block_id, opts)
  local a, proc, err = adapter_for(block_id)
  if not a then return nil, err end
  local text, sid, turn = a.reply(proc, opts)
  if not text then return nil, a.name .. ": " .. tostring(sid) end
  return text, a.name, { key = a.name .. ":" .. tostring(sid), uuid = turn and turn.last }
end

-- Replies not heard yet, oldest first, as { prompt, text } tables, plus a
-- marker for the newest; or nil and a reason.
function M.unread(block_id, opts)
  local a, proc, err = adapter_for(block_id)
  if not a then return nil, err end
  if not a.unread then return nil, a.name .. ": no unread support" end
  local markers = load_markers()
  local turns, sid = a.unread(proc, opts, function(s)
    return markers[a.name .. ":" .. tostring(s)]
  end)
  if not turns then return nil, a.name .. ": " .. tostring(sid) end
  local key = a.name .. ":" .. tostring(sid)
  local out = {}
  for _, t in ipairs(turns) do
    out[#out + 1] = { prompt = t.prompt, text = table.concat(t.texts, "\n\n") }
  end
  local newest = turns[#turns]
  return out, a.name, { key = key, uuid = newest and newest.last }
end

function M.detect(block_id)
  local proc = M.foreground(block_id)
  if not proc then return nil end
  for _, a in ipairs(M.adapters) do
    if a.detect(proc) then return a.name end
  end
  return nil
end


-- What the agent in a pane is doing ("busy", "idle"), for auto-read; nil when
-- the agent doesn't say.
function M.status(block_id, opts)
  local a, proc = adapter_for(block_id)
  if not a or not a.status then return nil end
  return a.status(proc, opts)
end

return M
