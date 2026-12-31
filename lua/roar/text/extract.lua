-- Pick what to read of a pane.
--
-- Modes:
--   auto    an agent's reply, from its own transcript; in other panes, last
--   last    output since the previous shell prompt, or the visible rows while a
--           program with more than that is running
--   screen  the visible rows, but an agent's reply whole when its end is among them
--   all     everything, scrollback included (capped by clean.max_chars)
--
-- Reading Claude Code's screen is for when its transcript can't be read.


local util = require("roar.util")

local M = {}

local BULLET = "⏺"   -- ⏺
local RESULT = "⎿"   -- ⎿
local PROMPT_GLYPH = "❯" -- ❯
local BOX = "\226[\148\149][\128-\191]"

local function lines_of(text)
  local t = {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do t[#t + 1] = line end
  while #t > 0 and t[#t]:find("^%s*$") do t[#t] = nil end
  return t
end

local function join(t, i, j)
  local out = {}
  for k = i, j do out[#out + 1] = t[k] end
  return table.concat(out, "\n")
end

local function starts_with(s, prefix)
  return s:sub(1, #prefix) == prefix
end

-- A pane's text, or only what's on its screen. Of a pane with a lot of it, the last
-- part: Rex refuses to send more than a megabyte at once.
local MOST = 900000
function M.pane_text(block_id, session, screen)
  local r, err = util.block_call("format", block_id, session, { format = "text", trim = true, unwrap = true,
    max_bytes = MOST, area = screen and { from = { tag = "active", x = 0, y = 0 } } or nil })
  if not r then return nil, err end
  if not r.id then return r.content or "" end
  local text, at = "", math.max(0, (r.total or 0) - MOST)
  repeat
    local more = util.block_call("blob_read", block_id, session, { id = r.id, offset = at, max_bytes = MOST })
    local data = more and more.data or ""
    text, at = text .. data, at + #data
  until data == "" or more.eof
  return (text:gsub("^[^\n]*\n", "", 1)) -- it may start in the middle of a line
end

-- The last `bytes` of a pane's text, from the start of a line.
function M.pane_tail(block_id, session, bytes)
  local r, err = util.block_call("format", block_id, session, {
    format = "text", trim = true, unwrap = true, max_bytes = bytes,
  })
  if not r then return nil, err end
  if not r.id then return r.content or "" end
  local more = util.block_call("blob_read", block_id, session, {
    id = r.id, offset = math.max(0, (r.total or 0) - bytes), max_bytes = bytes,
  })
  return ((more and more.data or r.content or ""):gsub("^[^\n]*\n", "", 1))
end

function M.pane_rows(block_id, session)
  local r = util.block_call("size", block_id, session)
  if r then return r.rows or (r.size and r.size.rows) end
  return nil
end

function M.runs_claude(block_id, session)
  local r = util.block_call("process", block_id, session)
  if not r then return false end
  local blob = rex.json.encode(r) or ""
  return blob:find("claude") ~= nil
end


-- Default prompt shapes: zsh/bash ($ % #), starship/p10k (❯), plain (>).
M.prompt_patterns = {
  "^[%w%._%-]+@[%w%._%-]+[^%$%%#]*[%$%%#] ", -- user@host ~/dir % cmd
  "^[%w%._%-]+@[%w%._%-]+[^%$%%#]*[%$%%#]$", -- user@host ~/dir %
  "^[%w%._%-~/:]*[%$%%#] ",                  -- ~/dir $ cmd, $ cmd
  "^[%w%._%-~/:]*[%$%%#]$",                  -- bare prompt
  "^" .. PROMPT_GLYPH,                       -- ❯ cmd (starship, p10k)
}

local function is_prompt(line, patterns)
  for _, p in ipairs(patterns) do
    if line:find(p) then return true end
  end
  return false
end

-- Output between the last two prompts. The final prompt is usually the empty
-- one the cursor sits on, so the output is the block above it. nil when there's no
-- prompt that it knows. The second value is true once the command has ended.
function M.last(text, patterns)
  patterns = patterns or M.prompt_patterns
  local t = lines_of(text)
  local ended = #t > 0 and is_prompt(t[#t], patterns)
  local stop, start = ended and #t or #t + 1, ended and 1 or nil
  for i = stop - 1, 1, -1 do
    if is_prompt(t[i], patterns) then start = i + 1; break end
  end
  if not start then return nil end
  return join(t, start, stop - 1), ended
end

local function is_box_line(line)
  return line:find("^%s*" .. BOX) ~= nil
end

-- The last line above an agent's input box, which starts at the last border with a prompt
-- under it, such as "> ". It may have a side as well.
local function above_input(t)
  for i = #t, 2, -1 do
    local line = t[i]:gsub("^%s*│", ""):gsub("^%s+", "")
    local prompt = starts_with(line, PROMPT_GLYPH) or starts_with(line, "›") or line:find("^>") and i > #t - 12
    if prompt and is_box_line(t[i - 1]) then return i - 2 end
  end
  return #t
end

local function is_tool_call(line)
  -- ⏺ Bash(...), ⏺ Read(...), ⏺ mcp__x__y(...)
  local rest = line:sub(#BULLET + 1):gsub("^%s+", "")
  return rest:find("^[%w_%.%-:]+%(") ~= nil
end

-- Claude Code: the prose after the last tool call of the latest turn.
-- With whole_turn = true, every prose block of the turn.
function M.claude(text, whole_turn)
  local t = lines_of(text)
  local bottom = above_input(t)

  -- The turn starts after the user's last message (a line starting with ❯ or >).
  local top = 1
  for i = bottom, 1, -1 do
    if starts_with(t[i], PROMPT_GLYPH .. " ") or starts_with(t[i], "> ") then
      top = i + 1
      break
    end
  end

  -- Split into ⏺ blocks.
  local blocks, cur = {}, nil
  for i = top, bottom do
    local line = t[i]
    if starts_with(line, BULLET) then
      cur = { tool = is_tool_call(line), lines = { line } }
      blocks[#blocks + 1] = cur
    elseif cur then
      if line:find("^%s*" .. RESULT) then cur.tool = cur.tool or false; cur.in_result = true end
      if not line:find("^%S") then
        cur.lines[#cur.lines + 1] = line
      else
        cur = nil -- spinner/status line ends the block
      end
    end
  end

  local picked = {}
  if whole_turn then
    for _, b in ipairs(blocks) do
      if not b.tool then picked[#picked + 1] = b end
    end
  else
    -- The newest run of prose blocks. Mid-turn the newest block is often a
    -- running tool call, so skip tool blocks at the end first.
    local i = #blocks
    while i >= 1 and blocks[i].tool do i = i - 1 end
    while i >= 1 and not blocks[i].tool do
      table.insert(picked, 1, blocks[i])
      i = i - 1
    end
  end

  local out = {}
  for _, b in ipairs(picked) do
    out[#out + 1] = table.concat(b.lines, "\n")
  end
  return table.concat(out, "\n\n")
end

-- An agent's screen without its input box and what's under it.
function M.above_input(text)
  local t = lines_of(text)
  return join(t, 1, above_input(t))
end

-- Is the end of a message on the screen? Told by its letters and digits, since the
-- screen wraps and decorates it. Not when there's a list to pick from under it, such
-- as Claude Code asking for permission: then that's what to read.
function M.shows(screen, message)
  if ("\n" .. screen):find("\n%s*" .. PROMPT_GLYPH .. " +%d+%. ") then return false end
  local function bare(s) return (s:gsub("%[([^%]]+)%]%b()", "%1"):gsub("[^%w]", "")) end
  local tail = bare(message or ""):sub(-40)
  return #tail >= 8 and bare(screen):find(tail, 1, true) ~= nil
end

-- What to read: { texts = { ... }, start = the one to begin with, mode = how it was
-- found, markdown = true for an agent's own words, prompt = what you had asked it, turn =
-- which of its replies it is, marker = what to record once it has been heard }, or nil and
-- why not. The texts before `start` were heard already.
function M.extract(mode, block_id, opts)
  opts = opts or {}
  local session = opts.session

  local own
  if mode ~= "all" then
    local reply, agent, marker = require("roar.agents").reply(block_id, opts)
    if reply then
      own = reply
      own.mode, own.markdown, own.marker = "reply:" .. agent, true, marker
      if mode ~= "screen" then return own end
    elseif opts.turn then
      return nil, agent
    else
      rex.log("debug", "Roar: no transcript, reading the screen (" .. tostring(agent) .. ")")
    end
  end

  local claude = own ~= nil or M.runs_claude(block_id, session)
  if mode == "auto" or mode == "reply" then mode = claude and "claude" or "last" end
  local text, err
  if mode ~= "screen" then
    text, err = M.pane_text(block_id, session)
    if not text then return nil, err end
    if mode == "claude" then
      text = M.claude(text, opts.notes == true)
    elseif mode == "last" then
      local output, ended = M.last(text, opts.prompt_patterns)
      -- A program that still runs, such as another agent, may have printed for hours.
      local rows = M.pane_rows(block_id, session) or 40
      if output and (ended or select(2, output:gsub("\n", "")) < rows) then
        text = output
      else
        mode = "screen"
      end
    else
      mode = "all"
    end
  end
  if mode == "screen" then
    text, err = M.pane_text(block_id, session, true)
    if not text then return nil, err end
    text = M.above_input(text)
    if own and M.shows(text, own.texts[#own.texts]) then return own end
  end
  return { texts = { text }, start = 1, mode = mode }
end

return M
