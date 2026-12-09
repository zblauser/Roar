-- rex-voice/clean.lua
-- Turn raw terminal text into something pleasant to listen to.
--
-- Rex runs Lua 5.1 with no utf8 library, so every non-ASCII symbol below is
-- written as its UTF-8 bytes (decimal escapes). Patterns are byte patterns.

local M = {}

-- UTF-8 byte classes for whole Unicode blocks.
local BOX     = "\226[\148\149][\128-\191]"   -- U+2500..U+257F box drawing
local BLOCK   = "\226\150[\128-\159]"         -- U+2580..U+259F block elements
local BRAILLE = "\226[\160-\163][\128-\191]"  -- U+2800..U+28FF (spinners)

-- Symbols spoken as words, or dropped (""). Order matters only for overlap.
local SYMBOLS = {
  { "\226\156\147", " done " },      -- ✓
  { "\226\156\148", " done " },      -- ✔
  { "\226\156\151", " failed " },    -- ✗
  { "\226\156\152", " failed " },    -- ✘
  { "\226\154\160", " warning: " },  -- ⚠
  { "\226\134\146", " to " },        -- →
  { "\226\134\144", " from " },      -- ←
  { "\226\137\165", " at least " },  -- ≥
  { "\226\137\164", " at most " },   -- ≤
  { "\226\128\148", ", " },          -- —
  { "\226\128\147", ", " },          -- –
  { "\194\183",     ", " },          -- ·
  { "\226\128\166", "." },           -- …
  { "\226\143\186", "" },            -- ⏺ (Claude Code bullet)
  { "\226\142\191", "" },            -- ⎿
  { "\226\128\162", "" },            -- •
  { "\226\157\175", "" },            -- ❯
  { "\226\128\186", "" },            -- ›
  { "\226\151\143", "" },            -- ●
  { "\226\151\139", "" },            -- ○
  { "\226\151\175", "" },            -- ◯
  { "\226\150\182", "" },            -- ▶
  { "\226\150\160", "" },            -- ■
  { "\226\150\161", "" },            -- □
  { "\226\143\181", "" },            -- ⏵
}

-- Status/spinner glyphs that start a line which is UI chrome, not content.
local SPINNERS = {
  "\226\156\187", "\226\156\182", "\226\156\179", "\226\156\162", -- ✻ ✶ ✳ ✢
  "\226\156\189", "\194\183",                                     -- ✽ ·
}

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

-- Markdown from an agent transcript. Structure is exact here, so code blocks
-- are skipped by their fences rather than guessed at, and tables are read a
-- row at a time.
function M.markdown(text, opts)
  opts = opts or {}
  local skip_code = opts.skip_code ~= false
  local out = {}
  local fence = nil       -- the fence string while inside a code block
  local fence_lang = ""

  local function emit(s) out[#out + 1] = s end

  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do
    local open = line:match("^%s*(```+)") or line:match("^%s*(~~~+)")
    if fence then
      if open and open:sub(1, 1) == fence:sub(1, 1) and #open >= #fence
         and line:gsub("^%s*[`~]+", "") == "" then
        fence = nil
        emit("")
      elseif not skip_code then
        emit(line)
      end
    elseif open then
      fence = open
      fence_lang = trim(line:gsub("^%s*[`~]+", ""))
      if skip_code then
        emit("")
        local lang = fence_lang:match("^([%w%+#%-]+)")
        emit(lang and (lang .. " code block skipped.") or "Code block skipped.")
        emit("")
      end
    elseif line:find("^%s*|") then
      -- Table row. Skip the |---|---| separator; read cells as a list.
      if not line:find("^[%s|:%-]+$") then
        local cells = {}
        for cell in line:gmatch("|([^|]*)") do
          cell = trim(cell)
          if cell ~= "" then cells[#cells + 1] = cell end
        end
        emit("")
        emit(table.concat(cells, ", ") .. ".")
        emit("")
      end
    else
      local l = line
      l = l:gsub("!%[([^%]]*)%]%b()", "")          -- images
      l = l:gsub("%[([^%]]+)%]%b()", "%1")         -- [text](url)
      l = l:gsub("^%s*>%s?", "")                   -- > quote
      if l:find("^%s*#+%s") then                   -- heading: own sentence
        emit("")
        emit(close_sentence(trim(l:gsub("^%s*#+%s+", ""))))
        emit("")
      elseif l:find("^%s*[%-%*%+]%s") or l:find("^%s*%d+[%.%)]%s") then
        emit("")                                   -- list item: own sentence
        emit(close_sentence(trim(l)))
      elseif l:find("^%s*[%-%*_][%-%*_][%-%*_]+%s*$") then
        emit("")                                   -- horizontal rule
      else
        emit(l)
      end
    end
  end

  local plain = table.concat(out, "\n")
  return M.clean(plain, { skip_code = false, max_chars = opts.max_chars, drop_patterns = opts.drop_patterns })
end

return M
