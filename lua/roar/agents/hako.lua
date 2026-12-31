-- hako, https://github.com/mithraeums/hako-code.
--
-- ~/.hako/projects/<folder>/sessions/<id>.jsonl is a chat, with a row for each thing written. A
-- hako that runs has a file in agents/<id>/ beside it, named by its process: its name, model and
-- what it's doing.

local util = require("roar.util")
local tail = require("roar.agents.tail")
local words = require("roar.agents.words")

local M = { name = "hako" }

local files = {} -- [process] = its file

function M.detect(proc)
  return proc.argv0 == "hako" or (proc.path or ""):find("/hako$") ~= nil
end

local function file_of(proc)
  local known = files[proc.pid]
  if known and util.exists(known) then return known end
  local dir = util.home() .. "/.hako/projects/" .. (proc.cwd or ""):gsub("/", "-") .. "/agents"
  local argv = { "find", dir, "-mindepth", "2", "-maxdepth", "2", "-name", tostring(proc.pid) }
  local r = rex.exec(argv, { stderr = false })
  files[proc.pid] = r and r.stdout and r.stdout:match("([^\n]+)") or nil
  return files[proc.pid]
end

function M.log(proc)
  local file = file_of(proc)
  if not file then return nil, "no session for pid " .. tostring(proc.pid) end
  local dir, id = file:match("^(.*)/agents/([^/]+)/[^/]+$")
  return dir .. "/sessions/" .. id .. ".jsonl", id
end

function M.status(proc)
  local file = file_of(proc)
  local state = file and (util.read(file) or ""):match("^[^\t]*\t[^\t]*\t[^\t]*\t(%a+)")
  return state and (state == "busy" and "busy" or "idle"), 0
end

-- What you called the chat, with :rename.
function M.title(proc)
  local path = M.log(proc)
  local lines = path and tail.lines(path, 4 * 1024 * 1024) or {}
  for i = #lines, 1, -1 do
    if lines[i]:find('"role":"meta"', 1, true) then return (rex.json.decode(lines[i]) or {}).name end
  end
end

-- A row of the chat, and when it's from. Some models write their tool calls into the message;
-- `text` is without those.
local function read(line)
  local role = line:match('"role":"(%l+)"')
  local row = (role == "user" or role == "assistant" or role == "tool") and rex.json.decode(line)
  if not row then return nil end
  local content = tostring(row.content or "")
  local text = content:gsub("<tool_call>.-</tool_call>", ""):gsub("<tool .-</tool>", "")
  return {
    role = role, content = content, text = text:gsub("<write_file.-</write_file>", ""),
    id = tostring(row.ts) .. "-" .. #content,
    at = tonumber(row.ts) and os.date("!%Y-%m-%dT%H:%M:%SZ", row.ts) or nil,
  }
end

function M.turns(lines, so_far)
  local st = so_far or { turns = {}, run = 1, fresh = {} }
  local function begin(row)
    local yours = row.role == "user"
    st.turn = { prompt = yours and words.prompt(row.content) or "", parts = {}, whole = yours, at = row.at }
    st.turns[#st.turns + 1] = st.turn
    st.run, st.fresh = st.run + 1, {}
  end
  for _, line in ipairs(lines) do
    local row = read(line)
    if row and row.role == "tool" then
      for _, before in ipairs(st.fresh) do before.note = words.is_note(before.text) or nil end
      st.run, st.fresh = st.run + 1, {}
    elseif row then
      if row.role == "user" or not st.turn then begin(row) end
      if row.role == "assistant" and row.text:find("%S") then
        local part = { text = row.text, id = row.id, run = st.run }
        st.turn.parts[#st.turn.parts + 1], st.fresh[#st.fresh + 1] = part, part
      end
    end
  end
  return st.turns, st
end

function M.reader(add, touch)
  local work, fresh = nil, {} -- the tool calls in a row, and what was written since the last
  local function put(item)
    work = nil
    return add(item)
  end
  return function(line)
    local row = read(line)
    if not row then return end
    if row.role == "user" then
      local text = words.said(row.content)
      if text ~= "" then put({ kind = "you", at = row.at, text = text }) end
      fresh = {}
    elseif row.role == "assistant" then
      if not row.text:find("%S") then return end
      if work then work.till = row.at end
      fresh[#fresh + 1] = put({ kind = "say", at = row.at, id = row.id, text = row.text })
    else
      for _, item in ipairs(fresh) do
        if words.is_note(item.text) then
          item.note = true
          touch(item)
        end
      end
      fresh = {}
      work = work or put({ kind = "work", at = row.at, steps = {} })
      work.steps[#work.steps + 1] = { name = words.tool(row.content:match("^%S+")), what = "" }
      work.till = row.at
      touch(work)
    end
  end
end

return M
