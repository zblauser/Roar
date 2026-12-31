-- Markdown, as an agent writes it, taken apart to be shown. (clean.lua is for reading it aloud.)
--
--   markdown.blocks(text)          its headings, paragraphs, lists, code and tables
--   markdown.spans(text, base, c)  the styles within one of those
--   markdown.safe(text)            without anything a terminal would act on

local M = {}

-- What's in a log can be anything, a terminal's commands too. Those are never passed on.
function M.safe(s)
  s = tostring(s or "")
  s = s:gsub("\27%][^\7\27]*\27?\\?\7?", ""):gsub("\27%[[%d;:?]*[%a]", "")
  return (s:gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", ""))
end

-- Within a line -----------------------------------------------------------------------
--
-- Each of these looks at the text from a mark on. It gives how much of it there is, and a function
-- that adds it with add(text, style, address), or with within(text, style) when there can be more
-- styles in it.

M.BOLD, M.SLANT, M.STRUCK = "\27[1m", "\27[3m", "\27[9m"

local function code(rest, c, add)
  local tick, s = rest:match("^(`+)(.-[^`])%1%f[^`]")
  if not s then return end
  return #tick * 2 + #s, function()
    s = s:gsub("^ (.*) $", "%1")
    local file = c.file and c.file(s)
    add(s, file and c.named or c.code, file)
  end
end

local function link(rest, c, add)
  local label, to = rest:match("^!?%[([^%]]*)%]%(<?([^%s%)>]+)[^%)]*%)")
  if not label then return end
  return #rest:match("^!?%[[^%]]*%]%([^%)]*%)"), function()
    label = (label ~= "" and label or to):gsub("[`%*]", "")
    if to:find("^https?://") or to:find("^mailto:") then return add(label, c.blue, to) end
    local file = c.file and c.file(to)
    add(label, file and c.named or c.code, file)
  end
end

local function address(rest, c, add)
  local to = rest:match("^https?://[^%s<>%)%]\"]+"):gsub("[%.,;:!%?']+$", "")
  return #to, function() add(to:gsub("^https?://", ""):gsub("^www%.", ""):gsub("/$", ""), c.blue, to) end
end

-- What begins with the character at the start of `rest`, if anything does.
local function styled(rest, before, c, add, within)
  local ch = rest:sub(1, 1)
  if ch == "`" then return code(rest, c, add) end
  if rest:find("^%*%*[^%s]") then
    local s = rest:match("^%*%*(.-[^%s])%*%*")
    if s then return #s + 4, function() within(s, M.BOLD) end end
  elseif rest:find("^~~[^%s]") then
    local s = rest:match("^~~(.-)~~")
    if s then return #s + 4, function() within(s, M.STRUCK) end end
  elseif (ch == "*" or ch == "_") and before:find("[%s%p]") then
    local s = rest:match(ch == "*" and "^%*([^%s%*][^%*]*)%*" or "^_([^%s_][^_]*)_%f[^%w_]")
    if s and not s:find("%s$") then return #s + 2, function() within(s, M.SLANT) end end
  elseif rest:find("^!?%[") then
    return link(rest, c, add)
  elseif rest:find("^https?://") and not before:find("%w") then
    return address(rest, c, add)
  end
end

-- A line as { text, style, address } after each other, on top of the style `base`. `c` has the
-- styles code, blue (a link) and named, for the path of a file that c.file(said) knows.
function M.spans(text, base, c)
  local out, from, at = {}, 1, 1
  local function add(s, style, to)
    if s ~= "" then out[#out + 1] = { s, base .. (style or ""), to } end
  end
  local function within(s, style)
    for _, one in ipairs(M.spans(s, base .. style, c)) do out[#out + 1] = one end
  end
  while at <= #text do
    local i = text:find("[`%*_~%[h!]", at)
    if not i then break end
    local rest = text:sub(i)
    local size, does = styled(rest, i > 1 and text:sub(i - 1, i - 1) or " ", c, add, within)
    if size then
      add(text:sub(from, i - 1))
      does()
      at = i + size
      from = at
    else
      at = i + #(rest:match("^`+") or " ")
    end
  end
  add(text:sub(from))
  return out
end

-- Blocks ------------------------------------------------------------------------------

local RULE = "^%s*([%-%*_])%s*%1%s*%1[%s%-%*_]*$"

local function is_fence(line) return line:find("^%s*```") or line:find("^%s*~~~") end

-- The cells of a table's row.
local function cells(line)
  line = line:gsub("^%s*|", ""):gsub("|%s*$", ""):gsub("\\|", "\1")
  local out = {}
  for one in (line .. "|"):gmatch("(.-)|") do out[#out + 1] = one:gsub("\1", "|"):match("^%s*(.-)%s*$") end
  return out
end

-- Is it the line under a table's head?
local function splits(line)
  return line and line:find("-", 1, true) and line:find("|", 1, true) and not line:find("[^%s|:%-]")
end

-- An item of a list: how far in it is, its sign, and its text.
local function item_of(line)
  local indent, sign, text = line:match("^(%s*)([%-%*%+])%s+(.*)$")
  if not sign then indent, sign, text = line:match("^(%s*)(%d+[%.%)])%s+(.*)$") end
  if sign then return #indent, sign, text end
end

-- Does something other than a paragraph begin here?
local function begins(lines, i)
  local l = lines[i]
  return is_fence(l) or l:find("^%s?%s?%s?#+%s") or l:find("^%s*>") or item_of(l) ~= nil or l:find(RULE)
    or l:find("|", 1, true) and splits(lines[i + 1])
end

-- These take what begins at line `i`, and give it with the line after it.
local take = {}

function take.code(lines, i)
  local indent, sign, lang = lines[i]:match("^(%s*)([`~]+)%s*([%w_+#.-]*)")
  local some = {}
  i = i + 1
  while i <= #lines and lines[i]:match("^%s*([`~]+)%s*$") ~= sign do
    some[#some + 1] = lines[i]:sub(1, #indent):find("%S") and lines[i] or lines[i]:sub(#indent + 1)
    i = i + 1
  end
  return { kind = "code", lines = some, lang = lang }, i + 1
end

function take.quote(lines, i)
  local some = {}
  while i <= #lines and lines[i]:find("^%s*>") do
    some[#some + 1] = (lines[i]:gsub("^%s*>%s?", ""))
    i = i + 1
  end
  return { kind = "quote", text = table.concat(some, " ") }, i
end

function take.table(lines, i)
  local rows, right = { cells(lines[i]) }, {}
  for k, one in ipairs(cells(lines[i + 1])) do right[k] = one:find("^%-+:$") ~= nil or nil end
  i = i + 2
  while i <= #lines and lines[i]:find("|", 1, true) do
    rows[#rows + 1] = cells(lines[i])
    i = i + 1
  end
  return { kind = "table", rows = rows, right = right }, i
end

local function trimmed(s) return s:match("^%s*(.-)%s*$") end

-- `text` with the lines that go on with it.
local function whole(text, lines, i)
  text = trimmed(text)
  while i <= #lines and lines[i]:find("%S") and not begins(lines, i) do
    text = text .. " " .. trimmed(lines[i])
    i = i + 1
  end
  return text, i
end

function take.item(lines, i)
  local indent, sign, text = item_of(lines[i])
  text, i = whole(text, lines, i + 1)
  local mark, rest = text:match("^%[([ xX])%]%s+(.*)$")
  local done
  if mark then done = mark ~= " " end
  return {
    kind = "item", text = rest or text, done = done,
    sign = sign:find("%d") and sign:gsub("%)", ".") or false,
    deep = indent < 2 and 0 or indent < 5 and 1 or 2,
  }, i
end

function take.text(lines, i)
  local text
  text, i = whole(lines[i], lines, i + 1)
  return { kind = "text", text = text }, i
end

-- A message as its blocks: { kind =, text = ... } with
--   head   deep = 1 and up       item   sign = its number, or false for a bullet; deep = 0 to 2,
--   text, quote, rule                   done = true or false for one of a list of things to do
--   code   lines =, lang =       table  rows = { { cell, ... } }, the first is its head;
--                                       right = { [column] = true }
function M.blocks(text)
  local lines, out = {}, {}
  for l in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = (l:gsub("\r", ""):gsub("\t", "    ")) end
  local i = 1
  while i <= #lines do
    local l = lines[i]
    local kind
    if not l:find("%S") then kind = nil
    elseif is_fence(l) then kind = "code"
    elseif l:find("^%s?%s?%s?#+%s") then kind = "head"
    elseif l:find(RULE) then kind = "rule"
    elseif l:find("^%s*>") then kind = "quote"
    elseif item_of(l) then kind = "item"
    elseif l:find("|", 1, true) and splits(lines[i + 1]) then kind = "table"
    else kind = "text" end

    if take[kind] then
      out[#out + 1], i = take[kind](lines, i)
    else
      if kind == "head" then
        local deep, words = l:match("^%s*(#+)%s+(.-)%s*#*%s*$")
        out[#out + 1] = { kind = "head", text = words, deep = #deep }
      elseif kind == "rule" then
        out[#out + 1] = { kind = "rule" }
      end
      i = i + 1
    end
  end
  return out
end

return M
