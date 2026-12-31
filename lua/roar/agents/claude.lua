-- Claude Code.
--
-- ~/.claude/sessions/<pid>.json names the session a running claude process is in, and says what
-- it's doing. ~/.claude/projects/<project>/<session>.jsonl is its transcript, with an entry for
-- each thing written, by you, by Claude or by its tools.

local util = require("roar.util")
local media = require("roar.agents.media")
local words = require("roar.agents.words")

local M = { name = "claude" }

local transcripts = {} -- [session] = its file

function M.detect(proc)
  if proc.argv0 == "claude" or proc.argv0 == "claude.exe" then return true end
  return (proc.path or ""):gsub("\\", "/"):find("/claude/versions/", 1, true) ~= nil
end

local function folder(opts)
  return opts and opts.claude_dir or util.env("CLAUDE_CONFIG_DIR") or util.home() .. "/.claude"
end

local function session(proc, opts)
  return util.read_json(folder(opts) .. "/sessions/" .. tostring(proc.pid) .. ".json")
end

-- It has more names for being idle, such as "shell" when a command it started still runs.
function M.status(proc, opts)
  local info = session(proc, opts)
  if not (info and info.status) then return nil end
  return info.status == "busy" and "busy" or "idle", (tonumber(info.statusUpdatedAt) or 0) / 1000
end

function M.log(proc, opts)
  local info = session(proc, opts)
  if not info then return nil, "no session file for pid " .. tostring(proc.pid) end
  local id = info.sessionId
  if not id then return nil, "session file has no sessionId" end
  if transcripts[id] and util.exists(transcripts[id]) then return transcripts[id], id end

  -- Claude names a project's folder after its directory, with every character that isn't a
  -- letter or digit turned into "-".
  local projects, cwd = folder(opts) .. "/projects", info.cwd or proc.cwd
  local path = cwd and projects .. "/" .. cwd:gsub("[^%w]", "-") .. "/" .. id .. ".jsonl"
  if not (path and util.exists(path)) then
    local r = not util.windows and rex.exec({ "find", projects, "-maxdepth", "2", "-name", id .. ".jsonl" })
    path = r and r.ok and r.stdout:match("([^\n]+)")
  end
  if not path then return nil, "no transcript for session " .. id end
  transcripts[id] = path
  return path, id
end

-- Entries -----------------------------------------------------------------------------

-- Claude Code writes down news for Claude as if you had typed it: the summary after it compacted
-- the conversation, a background task that ended, a wake-up, what a slash command printed. Newer
-- versions say who an entry is from, older ones only show it by how it starts.
local NEWS = { "<task-notification", "<command-name", "<local-command", "<bash-", "[Request interrupted" }

local function first_words(content)
  if type(content) == "table" then content = (content[1] or {}).text end
  return type(content) == "string" and content:gsub("^%s+", "") or ""
end

-- "agent", "you", or "news"; nil for what's for Claude alone.
function M.from(entry)
  if entry.type == "assistant" then return "agent" end
  if entry.isCompactSummary then return "news" end
  if entry.turnOrigin then return entry.turnOrigin == "human" and "you" or "news" end
  local content = entry.message and entry.message.content
  if entry.isMeta or not content then return nil end
  local first = first_words(content)
  for _, start in ipairs(NEWS) do
    if first:sub(1, #start) == start then return "news" end
  end
  return "you"
end

-- A line of the transcript: who it's from, the entry, and its content. What a tool gave back is
-- most of a transcript, so that's "result" without looking into it.
local function read(line)
  local function has(s) return line:find(s, 1, true) ~= nil end
  if has('"queued_command"') then -- what you said while it was at work, once it got to that
    local entry = has('"humanTurn":true') and rex.json.decode(line)
    local said = entry and entry.type == "attachment" and entry.attachment or {}
    if said.type == "queued_command" and said.humanTurn then return "you", entry, said.prompt end
    return nil
  end
  local user = has('"type":"user"')
  if user and has('"type":"tool_result"') then return not has('"isSidechain":true') and "result" or nil end
  if not user and not has('"type":"assistant"') then return nil end
  local entry = rex.json.decode(line)
  if not entry or entry.isSidechain or entry.type ~= "user" and entry.type ~= "assistant" then return nil end
  local content = entry.message and entry.message.content
  local who = M.from(entry)
  if who == "agent" and type(content) ~= "table" then return nil end
  return who, entry, content
end

local function list(value) return type(value) == "table" and value or {} end

-- The questions it asks with a list to pick from: { text =, options = { { label, more } } }.
local function questions(part)
  local out = {}
  if part.name ~= "AskUserQuestion" then return out end
  for i, q in ipairs(list(list(part.input).questions)) do
    local options = {}
    for k, option in ipairs(list(q.options)) do options[k] = { tostring(option.label or ""), option.description } end
    out[i] = { text = tostring(q.question or ""), options = options }
  end
  return out
end

-- To be read aloud --------------------------------------------------------------------

local Turns = {}
Turns.__index = Turns

function Turns:begin(prompt, whole, entry)
  self.turn = { prompt = prompt, parts = {}, whole = whole, at = entry.timestamp }
  self.turns[#self.turns + 1] = self.turn
end

function Turns:next_run() self.run, self.fresh = self.run + 1, {} end

function Turns:add(text, entry)
  local part = { text = text, id = entry.uuid, run = self.run }
  self.turn.parts[#self.turn.parts + 1] = part
  return part
end

-- A question, as text.
local function aloud(part)
  local out = {}
  for _, q in ipairs(questions(part)) do
    out[#out + 1] = q.text
    for i, option in ipairs(q.options) do
      local label, more = unpack(option)
      out[#out + 1] = "- Option " .. i .. ": " .. label .. (more and more ~= "" and ". " .. more or "")
    end
  end
  return table.concat(out, "\n")
end

function Turns:agent(entry, content)
  if not self.turn then self:begin("", false, entry) end -- your message is further back
  for _, part in ipairs(content) do
    if part.type == "text" and tostring(part.text):find("%S") then
      self.fresh[#self.fresh + 1] = self:add(part.text, entry)
    elseif part.type == "tool_use" then
      local question = aloud(part)
      if question ~= "" then
        self.asked[part.id or ""], self.open = self:add(question, entry), self.open + 1
      else
        for _, before in ipairs(self.fresh) do before.note = words.is_note(before.text) or nil end
      end
      self:next_run()
    end
  end
end

-- What a tool gave back only matters after a question.
function Turns:result(line)
  if self.open == 0 then return end
  for id in line:gmatch('"tool_use_id":"([^"]+)"') do
    local question = self.asked[id]
    if question and not question.answered then question.answered, self.open = true, self.open - 1 end
  end
end

function M.turns(lines, so_far)
  local st = so_far or setmetatable({
    turns = {}, turn = nil,
    run = 1,        -- goes up with each tool call
    fresh = {},     -- what it wrote since the last one
    asked = {},     -- [tool call] = the question it asks
    open = 0,       -- how many of those wait for an answer
  }, Turns)
  for _, line in ipairs(lines) do
    local who, entry, content = read(line)
    if who == "agent" then
      st:agent(entry, content)
    elseif who == "result" then
      st:result(line)
    elseif who then
      if who == "you" then st:begin(words.prompt(content), true, entry) end
      st:next_run()
    end
  end
  return st.turns, st
end

-- To be shown -------------------------------------------------------------------------

local ARTIFACT = "https://claude%.ai/[%w%-_/%%%.]*artifact[%w%-_/%%%.]*"
local PUBLISHES = { Artifact = true, ["create from type"] = true }

-- What a tool call is about, in a few words: what the agent says it's for, or the file.
local ABOUT = { "description", "title", "summary", "query", "pattern", "url", "command", "prompt", "name", "to" }

local function about(input)
  if type(input) ~= "table" then return "" end
  local what
  for _, key in ipairs(ABOUT) do what = what or input[key] end
  local path = input.file_path or input.notebook_path or (not what and input.path) or nil
  if type(path) == "string" then what = path:match("([^/\\]+)[/\\]*$") end
  if type(what) ~= "string" then -- any other short one, always the same
    local keys = {}
    for k, v in pairs(input) do
      if type(v) == "string" and #v < 200 then keys[#keys + 1] = tostring(k) end
    end
    table.sort(keys)
    what = input[keys[1]]
  end
  what = tostring(what or ""):gsub("%s+", " "):gsub("^ ", "")
  if #what > 120 then what = what:sub(1, 120):gsub("[\192-\255][\128-\191]*$", "") .. "…" end
  return what
end

local Reader = {}
Reader.__index = Reader

function Reader:put(item)
  if self.work then self.work.till = self.work.till or item.at end
  self.work = nil
  return self.add(item)
end

function Reader:you(line, at, entry, content)
  local text = words.said(content)
  local pictures = media.pictures_in(line, at)
  if text ~= "" or pictures then
    self:put({ kind = "you", at = entry.timestamp, id = entry.uuid, text = text, pictures = pictures })
  end
end

function Reader:news(entry, content)
  local first = first_words(content)
  local text = entry.isCompactSummary and "Summarized up to here"
    or first:find("^%[Request interrupted") and "Stopped"
    or first:match("<command%-name>%s*(/[^<%s]+)")
  if text then self:put({ kind = "mark", at = entry.timestamp, text = text }) end
end

function Reader:step(part, entry)
  for _, item in ipairs(self.fresh) do
    if words.is_note(item.text) and not item.note then
      item.note = true
      self.touch(item)
    end
  end
  self.work = self.work or self.add({ kind = "work", at = entry.timestamp, steps = {} })
  local step = { name = words.tool(part.name), what = about(part.input) }
  local path = list(part.input).file_path
  if type(path) == "string" and path:find("^[/~%a]") then step.path = path end
  self.work.steps[#self.work.steps + 1], self.work.till = step, nil
  if part.id then self.calls[part.id] = { work = self.work, step = step, title = list(part.input).title } end
  self.touch(self.work)
end

function Reader:tool(part, entry)
  local input = list(part.input)
  local asks = questions(part)
  for _, q in ipairs(asks) do
    q.kind, q.at, q.id = "ask", entry.timestamp, entry.uuid
    self.asked[part.id or ""] = self:put(q)
  end
  if #asks > 0 then return end
  if part.name == "SendUserFile" and type(input.files) == "table" then
    self:put({ kind = "files", at = entry.timestamp, files = input.files, text = input.caption })
  else
    self:step(part, entry)
  end
end

function Reader:agent(entry, content)
  for _, part in ipairs(content) do
    if part.type == "text" and tostring(part.text):find("%S") then
      self.fresh[#self.fresh + 1] = self:put({
        kind = "say", at = entry.timestamp, id = entry.uuid, text = part.text, dir = entry.cwd,
        bad = entry.isApiErrorMessage or nil,
      })
    elseif part.type == "tool_use" then
      self:tool(part, entry)
      self.fresh = {}
    end
  end
end

function Reader:result(line, at)
  local id = line:match('"tool_use_id":"([^"]+)"')
  local call, question = self.calls[id or ""], self.asked[id or ""]
  if question and not question.answered then
    question.answered = true
    self.touch(question)
  end
  if not call then return end
  self.calls[id] = nil

  local work, step = call.work, call.step
  work.till = line:match('"timestamp":"([^"]+)"') or work.till
  if #line < 65536 and line:find('"is_error":true', 1, true) then
    step.bad = true
    self.touch(work)
  end
  local pictures = media.pictures_in(line, at)
  if pictures then
    work.pictures = work.pictures or {}
    for _, p in ipairs(pictures) do work.pictures[#work.pictures + 1] = p end
    self.touch(work)
  end
  local url = (PUBLISHES[step.name] or step.name:find("^publish")) and line:match(ARTIFACT)
  if url then self.add({ kind = "link", at = work.till, url = url, text = call.title or "Artifact" }) end
end

function M.reader(add, touch)
  local st = setmetatable({
    add = add, touch = touch,
    work = nil,   -- the tool calls in a row
    fresh = {},   -- what was written since the last
    calls = {},   -- [tool call] = what's to be known of it once it's done
    asked = {},   -- [tool call] = the question it asks
  }, Reader)
  return function(line, at)
    local who, entry, content = read(line)
    if who == "agent" then
      st:agent(entry, content)
    elseif who == "result" then
      st:result(line, at)
    elseif who then
      if who == "you" then st:you(line, at, entry, content) else st:news(entry, content) end
      st.fresh = {}
    end
  end
end

return M
