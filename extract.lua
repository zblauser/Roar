-- rex-voice/extract.lua
-- Pick which part of a pane's text to read.
--
-- Modes:
--   screen  the visible rows
--   last    output since the previous shell prompt
--   claude  Claude Code's latest reply (prose only, no tool calls)
--   all     everything, scrollback included (capped by clean.max_chars)
--   auto    claude when the pane runs Claude Code, otherwise last

local here = (...):match("^(.*)%.[^.]+$")
local function need(name) return require(here and (here .. "." .. name) or name) end

local M = {}

local TERMINAL = "com.superlogical.terminal"
local BULLET = "\226\143\186"   -- ⏺
local RESULT = "\226\142\191"   -- ⎿
local PROMPT_GLYPH = "\226\157\175" -- ❯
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

-- Read the whole pane as plain text. block_id may be nil (current block).
function M.pane_text(block_id)
  local args = { format = "text", trim = true, unwrap = true }
  if block_id then args.block_id = block_id end
  local r, err = rex.block.call(TERMINAL, "format", args)
  if not r then return nil, err end
  local text = r.text or r.content or r.data or ""
  -- Large panes come back in pieces; fetch the rest.
  local id = r.id
  local guard = 0
  while id and guard < 64 do
    guard = guard + 1
    local more = rex.block.call(TERMINAL, "blob_read", { id = id, offset = #text, block_id = block_id })
    if not more then break end
    local chunk = more.text or more.data or ""
    if chunk == "" then break end
    text = text .. chunk
    if more.eof or more.done then break end
  end
  return text
end

function M.pane_rows(block_id)
  local args = {}
  if block_id then args.block_id = block_id end
  local r = rex.block.call(TERMINAL, "size", args)
  if r then return r.rows or (r.size and r.size.rows) end
  return nil
end

function M.runs_claude(block_id)
  local args = {}
  if block_id then args.block_id = block_id end
  local r = rex.block.call(TERMINAL, "process", args)
  if not r then return false end
  local blob = rex.json.encode(r) or ""
  return blob:find("claude") ~= nil
end

-- Last `rows` lines: what is on screen when the pane is scrolled to the end.
function M.screen(text, rows)
  local t = lines_of(text)
  rows = rows or 40
  return join(t, math.max(1, #t - rows + 1), #t)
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
-- one the cursor sits on, so the reply is the block above it.
function M.last(text, patterns)
  patterns = patterns or M.prompt_patterns
  local t = lines_of(text)
  local stop = #t + 1
  if #t > 0 and is_prompt(t[#t], patterns) then stop = #t end
  local start = 1
  for i = stop - 1, 1, -1 do
    if is_prompt(t[i], patterns) then start = i + 1; break end
  end
  if start >= stop then return "" end
  return join(t, start, stop - 1)
end

local function is_box_line(line)
  return line:find("^%s*" .. BOX) ~= nil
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

  -- The input box starts at the last top border above the ❯ line.
  local bottom = #t
  for i = #t, 1, -1 do
    if starts_with(t[i], PROMPT_GLYPH) and i > 1 and is_box_line(t[i - 1]) then
      bottom = i - 2
      break
    end
  end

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

-- Returns the chosen text, the mode actually used, an error, the kind of
-- text ("markdown" from an agent transcript, or "screen"), and for agent
-- replies a marker to record once the reply has been heard.
function M.extract(mode, block_id, opts)
  opts = opts or {}

  -- An agent's own transcript beats the screen whenever there is one.
  if mode == "auto" or mode == "reply" or mode == "claude" then
    local agents = need("agents")
    local reply, source, marker = agents.reply(block_id, opts)
    if reply then return reply, "reply:" .. source, nil, "markdown", marker end
    rex.log("debug", "rex-voice: no transcript, reading the screen (" .. tostring(source) .. ")")
  end

  local text, err = M.pane_text(block_id)
  if not text then return nil, mode, err end
  if mode == "auto" or mode == "reply" then
    mode = M.runs_claude(block_id) and "claude" or "last"
  end
  if mode == "screen" then
    return M.screen(text, M.pane_rows(block_id)), mode
  elseif mode == "last" then
    return M.last(text, opts.prompt_patterns), mode
  elseif mode == "claude" then
    return M.claude(text, opts.whole_turn), mode
  elseif mode == "turn" then
    return M.claude(text, true), "claude"
  end
  return text, "all"
end

return M
