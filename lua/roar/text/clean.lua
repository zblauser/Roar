-- Turn raw terminal text into something pleasant to listen to.
--
-- Rex runs Lua 5.1 with no utf8 library, so patterns are byte patterns, and a range of characters
-- is written as its bytes.

local M = {}

-- UTF-8 byte classes for whole Unicode blocks.
local BOX     = "\226[\148\149][\128-\191]"   -- U+2500..U+257F box drawing
local BLOCK   = "\226\150[\128-\159]"         -- U+2580..U+259F block elements
local BRAILLE = "\226[\160-\163][\128-\191]"  -- U+2800..U+28FF (spinners)

-- Symbols spoken as words, or dropped (""). Order matters only for overlap.
local SYMBOLS = {
  { "✓", " done " },
  { "✔", " done " },
  { "✗", " failed " },
  { "✘", " failed " },
  { "⚠", " warning: " },
  { "→", " to " },
  { "←", " from " },
  { "≥", " at least " },
  { "≤", " at most " },
  { "—", ", " },
  { "–", ", " },
  { "·", ", " },
  { "…", "." },
  { "⏺", "" }, -- Claude Code's bullet
  { "⎿", "" },
  { "•", "" },
  { "❯", "" },
  { "›", "" },
  { "●", "" },
  { "○", "" },
  { "◯", "" },
  { "▶", "" },
  { "■", "" },
  { "□", "" },
  { "⏵", "" },
}

-- Status/spinner glyphs that start a line which is UI chrome, not content.
local SPINNERS = { "✻", "✶", "✳", "✢", "✽", "·" }

local function trim(s)
  s = s:gsub("^%s+", "")
  s = s:gsub("%s+$", "")
  return s
end

local function starts_with(s, prefix)
  return s:sub(1, #prefix) == prefix
end

-- Strip escape sequences in case the text came from a raw stream.
function M.strip_ansi(s)
  s = s:gsub("\27%[[%d;?]*[%a@`~]", "")      -- CSI
  s = s:gsub("\27%][^\7\27]*\7", "")         -- OSC ... BEL
  s = s:gsub("\27%][^\27]*\27\\", "")        -- OSC ... ST
  s = s:gsub("\27[%(%)][%w]", "")            -- charset
  s = s:gsub("\27.", "")                     -- anything else
  s = s:gsub("[\1-\8\11\12\14-\31\127]", "") -- stray control bytes
  return s
end

-- A line is decoration when nothing but box/block/dash/space remains.
local function is_decoration(line)
  local rest = line:gsub(BOX, ""):gsub(BLOCK, ""):gsub("[%s%-=_%+|*~]", "")
  return rest == ""
end

local function is_chrome(line, opts)
  local t = trim(line)
  if t == "" then return false end
  for _, g in ipairs(SPINNERS) do
    if starts_with(t, g) then return true end
  end
  if t:find("esc to interrupt", 1, true) then return true end
  if t:find("ctrl%+o to expand") then return true end
  if t:find("^%.%.%. %+%d+ lines") or t:find("^%+%d+ lines") then return true end
  for _, pat in ipairs(opts.drop_patterns or {}) do
    if t:find(pat) then return true end
  end
  return false
end

-- Lines that look like code or data. Only ASCII "code punctuation" counts, so
-- symbols such as box borders, check marks and markdown markers don't.
local function looks_like_code(line)
  local t = trim(line)
  if #t < 8 then return false end
  local ascii = t:gsub("[\128-\255]", "")
  if #ascii == 0 then return false end
  local codeish = select(2, ascii:gsub("[{}%[%]();=<>&|\\$]", ""))
  if codeish / #ascii > 0.12 then return true end
  if t:find("[;{]$") or t:find("^}") then return true end
  return false
end

-- Replace things that are painful to hear character by character.
local function soften_tokens(s)
  -- URLs: say the host only.
  s = s:gsub("https?://([%w%.%-]+)[^%s%)%]>\"']*", function(host)
    host = host:gsub("^www%.", "")
    return "a link to " .. host
  end)
  -- UUIDs.
  s = s:gsub("%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x", "an I D")
  -- Long hex words (commit hashes, digests): 7+ hex digits, mixing letters
  -- and digits, so plain numbers and words like "defaced" survive.
  s = s:gsub("%w+", function(w)
    if #w >= 7 and not w:find("[^%x]") and w:find("%a") and w:find("%d") then
      return "a hash"
    end
    return w
  end)
  -- Paths with 3+ segments: keep the last one.
  s = s:gsub("([~%.]?/[%w%._%-~]+/[%w%._%-~/]+)", function(p)
    local slashes = select(2, p:gsub("/", ""))
    if slashes < 2 then return p end
    local last = p:gsub("/+$", ""):match("([^/]+)$") or p
    return last
  end)
  -- Common terminal/markdown punctuation.
  s = s:gsub("%*%*(.-)%*%*", "%1")          -- **bold**
  for _ = 1, 2 do                           -- *so*, but not 2 * 3 * 4; twice for two beside each other
    s = (" " .. s .. " "):gsub("([%s%(\"'])%*([^%s%*][^%*\n]*)%*([%s%p])", function(before, text, after)
      if not text:find("%s$") then return before .. text .. after end
    end):sub(2, -2)
  end
  s = s:gsub("`([^`]*)`", "%1")             -- `code`
  s = s:gsub("^%s*#+%s+", "")               -- # heading
  s = s:gsub("^%s*[%-%*]%s+", "")           -- - bullet
  s = s:gsub("^%s*%d+[%.%)]%s+", "")        -- 1. numbered
  s = s:gsub("&&", " and ")
  s = s:gsub("%s*%->%s*", " to ")
  s = s:gsub("%s*=>%s*", " to ")
  s = s:gsub("[|]", ", ")
  s = s:gsub("[<>{}%[%]\\^]", " ")
  s = s:gsub("_", " ")
  return s
end

-- Add a full stop to a paragraph that ends without punctuation, so the voice
-- pauses instead of running two lines together.
local function close_sentence(p)
  if p == "" then return p end
  if p:find("[%.!%?:;,]$") then return p end
  return p .. "."
end

-- opts:
--   skip_code   (bool, default true)  drop code-looking lines
--   max_chars   (number, default 4000)
--   drop_patterns (list of Lua patterns) extra lines to drop
function M.clean(text, opts)
  opts = opts or {}
  local skip_code = opts.skip_code ~= false
  local max_chars = opts.max_chars or 4000

  text = M.strip_ansi(text or "")
  text = text:gsub("\r\n", "\n"):gsub("\r", "\n")

  local paragraphs, current = {}, {}
  local skipped_code = false

  local function flush()
    if #current > 0 then
      local p = trim(table.concat(current, " "))
      p = p:gsub("%s+", " ")
      if p ~= "" then paragraphs[#paragraphs + 1] = close_sentence(p) end
      current = {}
    end
  end

  for line in (text .. "\n"):gmatch("(.-)\n") do
    if is_decoration(line) or is_chrome(line, opts) then
      flush()
    elseif skip_code and looks_like_code(line) then
      flush()
      if not skipped_code then
        paragraphs[#paragraphs + 1] = "Some code."
        skipped_code = true
      end
    else
      skipped_code = false
      local l = line:gsub(BOX, " "):gsub(BLOCK, " "):gsub(BRAILLE, "")
      for _, pair in ipairs(SYMBOLS) do
        l = l:gsub(pair[1], pair[2])
      end
      l = soften_tokens(l)
      if trim(l) == "" then flush() else current[#current + 1] = trim(l) end
    end
  end
  flush()

  local out = table.concat(paragraphs, "\n")
  out = out:gsub(" +([%.,;:!%?])(%s)", "%1%2")
  out = out:gsub(" +([%.,;:!%?])$", "%1")
  out = out:gsub("([%.,;:!%?])%1+", "%1")
  out = out:gsub("%.,", ".")
  out = out:gsub(",%.", ".")
  out = out:gsub("  +", " ")
  if #out > max_chars then
    local cut = out:sub(1, max_chars)
    cut = cut:match("^(.*[%.!%?])%s") or cut
    out = cut .. "\nThe rest was cut off."
  end
  return trim(out)
end

-- Markdown from an agent transcript. Its structure is exact, so code blocks are skipped by their
-- fences rather than guessed at, and tables are read a row at a time.

local function table_row(line)
  if line:find("^[%s|:%-]+$") then return end -- the line under its head
  local cells = {}
  for cell in line:gmatch("|([^|]*)") do
    if trim(cell) ~= "" then cells[#cells + 1] = trim(cell) end
  end
  return { "", table.concat(cells, ", ") .. ".", "" }
end

-- What to say for a line outside of code: a heading and an item are sentences of their own.
local function prose(line)
  line = line:gsub("!%[([^%]]*)%]%b()", "")  -- ![a picture](of)
  line = line:gsub("%[([^%]]+)%]%b()", "%1") -- [a link](to)
  line = line:gsub("^%s*>%s?", "")           -- > a quote
  if line:find("^%s*#+%s") then return { "", close_sentence(trim(line:gsub("^%s*#+%s+", ""))), "" } end
  if line:find("^%s*[%-%*%+]%s") or line:find("^%s*%d+[%.%)]%s") then return { "", close_sentence(trim(line)) } end
  if line:find("^%s*[%-%*_][%-%*_][%-%*_]+%s*$") then return { "" } end -- a rule
  return { line }
end

local function code_begins(line)
  local language = trim(line:gsub("^%s*[`~]+", "")):match("^([%w%+#%-]+)")
  return { "", language and language .. " code block skipped." or "Code block skipped.", "" }
end

function M.markdown(text, opts)
  opts = opts or {}
  local skip_code = opts.skip_code ~= false
  local out = {}
  local fence -- what the code block began with, inside one

  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
    local marks = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    local says
    if fence then
      local ends = marks and marks:sub(1, 1) == fence:sub(1, 1) and #marks >= #fence
        and line:gsub("^%s*[`~]+", "") == ""
      if ends then fence = nil end
      says = ends and { "" } or not skip_code and { line }
    elseif marks then
      fence = marks
      says = skip_code and code_begins(line)
    elseif line:find("^%s*|") then
      says = table_row(line)
    else
      says = prose(line)
    end
    for _, one in ipairs(says or {}) do out[#out + 1] = one end
  end

  local plain = table.concat(out, "\n")
  return M.clean(plain, { skip_code = false, max_chars = opts.max_chars, drop_patterns = opts.drop_patterns })
end

return M
