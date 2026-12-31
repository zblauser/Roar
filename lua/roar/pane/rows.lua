-- A conversation as rows of text, for the voice pane on a phone.
--
-- Pictures of it look better, but each row you scroll is then a new one that has to get to the
-- phone. As text a row takes a hundredth of that. lines.lua goes through the conversation; this
-- makes the rows of one message, see there for what a maker has. A row is
--
--   { text =, x =, style =, id = and to = for a tap, blank = there's nothing in it }

local cells = require("roar.pane.cells")
local markdown = require("roar.text.markdown")
local chat = require("roar.agents.chat")

local M = { make = {}, gap = true }

local safe, spans, BOLD = markdown.safe, markdown.spans, markdown.BOLD
local PLAIN, UNLINK = "\27[0m", "\27]8;;\27\\"
local DOT, SHUT, OPEN = "●", "›", "▾"
local BULLETS, DONE, TODO = { "•", "◦", "▪" }, "☑", "☐"
local EDGE, THIN = "▎", "─"
local PLAY, UP, FILE = "▶", "▴", "▤"

-- A file's address. A phone gets the file and shows it when you tap that.
function M.address(path)
  return "file://" .. path:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end)
end

local function link(to) return "\27]8;;" .. to:gsub("%c", "") .. "\27\\" end

-- Spans of text in lines of `width` columns: { text = with its styles, w = the columns it takes }.
local function wrapped(list, width)
  local chars = {}
  for _, one in ipairs(list) do
    for _, ch in ipairs((cells.characters(one[1]))) do
      ch[3], ch[4] = one[2], one[3]
      chars[#chars + 1] = ch
    end
  end
  local out = {}
  for _, l in ipairs(cells.wrap(chars, math.max(4, width))) do
    local s, style, to = {}, "", nil
    for k = l.from, l.to do
      local ch = chars[k]
      if ch[4] ~= to then
        to = ch[4]
        s[#s + 1] = link(to or "")
      end
      if ch[3] ~= style then
        style = ch[3]
        s[#s + 1] = PLAIN .. style
      end
      s[#s + 1] = ch[1]
    end
    if to then s[#s + 1] = UNLINK end
    if style ~= "" then s[#s + 1] = PLAIN end
    out[#out + 1] = { text = table.concat(s), w = l.w }
  end
  return out
end

-- Markdown ----------------------------------------------------------------------------

-- How wide each of `n` columns is: as wide as it needs to be, and with room for less the widest
-- ones give way. Then how much that is in all.
local function columns(rows, n, room, c)
  local wide, all = {}, 0
  for k = 1, n do
    wide[k] = 1
    for _, r in ipairs(rows) do
      local w = 0
      for _, one in ipairs(spans(r[k] or "", "", c)) do w = w + select(2, cells.characters(one[1])) end
      wide[k] = math.max(wide[k], w)
    end
    all = all + wide[k]
  end
  while all > room do
    local most = 1
    for k = 2, n do
      if wide[k] > wide[most] then most = k end
    end
    if wide[most] <= 4 then break end
    wide[most], all = wide[most] - 1, all - 1
  end
  return wide, all
end

local function tabled(rows, width, c, put)
  local n = 0
  for _, r in ipairs(rows) do n = math.max(n, #r) end
  local gaps = 2 * (n - 1)
  local wide, all = columns(rows, n, width - gaps, c)
  local line = c.line .. THIN:rep(math.min(width, all + gaps)) .. PLAIN
  for i, r in ipairs(rows) do
    local cols, high = {}, 1
    for k = 1, n do
      cols[k] = wrapped(spans(r[k] or "", i == 1 and BOLD or "", c), wide[k])
      high = math.max(high, #cols[k])
    end
    for y = 1, high do
      local s = {}
      for k = 1, n do
        local one = cols[k][y] or { text = "", w = 0 }
        s[#s + 1] = one.text .. (k < n and (" "):rep(math.max(0, wide[k] - one.w) + 2) or "")
      end
      put(table.concat(s), 0, y == 1 and table.concat(r, " ") or nil)
    end
    if i == 1 or i < #rows and high > 1 then put(line, 0) end
  end
end

local blocks = {}

function blocks.code(b, width, _, c, put)
  local words = "" -- a block for the voice begins at its first row
  for _, l in ipairs(b.lines) do
    for _, one in ipairs(cells.wrap(cells.characters(l), width - 2)) do
      put(c.box .. " " .. one.text .. (" "):rep(math.max(0, width - 1 - one.w)) .. PLAIN, 0, words)
      words = nil
    end
  end
end

function blocks.rule(_, width, _, c, put) put(c.line .. THIN:rep(width) .. PLAIN, 0) end

function blocks.quote(b, width, _, c, put)
  for k, one in ipairs(wrapped(spans(b.text, c.dim, c), width - 2)) do
    put(c.line .. EDGE .. PLAIN .. " " .. one.text, 0, k == 1 and b.text or nil)
  end
end

function blocks.item(b, width, base, c, put)
  local sign = b.sign or BULLETS[b.deep + 1]
  if b.done ~= nil then sign = b.done and DONE or TODO end
  local x = 2 * b.deep + select(2, cells.characters(sign)) + 1
  for k, one in ipairs(wrapped(spans(b.text, base, c), width - x)) do
    if k == 1 then put(c.dim .. sign .. PLAIN .. " " .. one.text, 2 * b.deep, b.text)
    else put(one.text, x) end
  end
end

function blocks.table(b, width, _, c, put) tabled(b.rows, width, c, put) end

function blocks.text(b, width, base, c, put)
  for k, l in ipairs(wrapped(spans(b.text, base, c), width)) do put(l.text, 0, k == 1 and b.text or nil) end
end

function blocks.head(b, width, base, c, put) blocks.text(b, width, base .. BOLD, c, put) end

local function formatted(text, width, base, c, put)
  local last
  for _, b in ipairs(markdown.blocks(text)) do
    if last and not (b.kind == "item" and last == "item") then put("", 0) end
    last = b.kind
    blocks[b.kind](b, width, base, c, put)
  end
end

-- Messages ----------------------------------------------------------------------------
--
-- Each of these calls put(text, x, words, id, to, style) for a row. `words` begins a block, for
-- finding it by what the voice reads.

local make = {}

-- A picture is a line to tap: the window shows them.
local function picture(put, p, o, x)
  local size = p.w and "  " .. p.w .. "×" .. p.h or ""
  local id = p.path and "file" or "shot"
  put(FILE .. " " .. (p.name or "Picture") .. size, x or 0, nil, id, p.path or p.id, o.colors.blue)
end

local function name_of(step) return (step.name or "") .. " " .. (step.what or "") end

function make.you(item, width, o, put)
  local c = o.colors
  for _, p in ipairs(item.pictures or {}) do
    picture(put, p, o, 1)
    put("", 0)
  end
  local own = 0 -- a picture sent from the window has its path in the message
  local text = item.text:gsub("%s*%S*/page/uploads/[%w%-]+%.%l+", function()
    own = own + 1
    return ""
  end):match("^%s*(.-)%s*$")
  if own > 0 then
    text = (text .. "\n" .. FILE .. (own > 1 and " " .. own .. " pictures" or " Picture")):match("^%s*(.*)$")
  end
  if text == "" then return end

  local lines = cells.wrap(cells.characters(text), math.floor(width * 0.84) - 4)
  local most = #lines
  if not o.open and #lines > 14 then most = 12 end
  local w = 0
  for k = 1, most do w = math.max(w, lines[k].w) end
  for k = 1, most do
    put(c.box .. "  " .. lines[k].text .. (" "):rep(w - lines[k].w + 2) .. PLAIN, width - w - 4)
  end
  if most < #lines then
    put(c.dim .. SHUT .. " " .. (#lines - most) .. " more lines", width - w - 2, nil, "open", item.n)
  end
end

function make.say(item, width, o, put)
  local c = o.colors
  formatted(item.text, width, item.bad and c.red or item.note and c.dim or "", c, put)
  if o.foot and item.id then
    put("", 0)
    put(c.dim .. PLAY .. " Listen", 0, nil, "hear", item.id)
  end
end

function make.work(item, width, o, put)
  local c, steps = o.colors, item.steps or {}
  local function fold(text) put(text .. PLAIN, 0, nil, "open", item.n) end
  if o.busy then
    fold(c.blue .. DOT .. PLAIN .. " " .. c.dim .. (cells.fit(name_of(steps[#steps] or {}), width - 2)))
  else
    fold(c.dim .. (o.open and OPEN or SHUT) .. " " .. chat.worked(item))
  end
  for _, s in ipairs(o.open and steps or {}) do
    put((s.bad and c.red or "") .. (cells.fit(name_of(s), width - 2)) .. PLAIN, 2, nil, "open", item.n)
  end
  local pictures = item.pictures or {}
  local first = o.open and 1 or math.max(1, #pictures - 1) -- the last two; the others with the steps
  if first > 1 then fold(c.dim .. "+" .. (first - 1) .. " more pictures") end
  for k = first, #pictures do
    put("", 0)
    picture(put, pictures[k], o)
  end
end

function make.files(item, width, o, put)
  local c = o.colors
  for _, path in ipairs(item.files or {}) do
    local name = safe(path):match("([^/\\]+)$") or "file"
    local size = o.sizes and o.sizes(path)
    if size then
      picture(put, { path = path, name = name, w = size.w, h = size.h }, o)
    else
      local text = FILE .. " " .. (cells.fit(name, width - 2))
      put(link(M.address(path)) .. c.blue .. text .. PLAIN .. UNLINK, 0, nil, "file", path)
    end
  end
  if (item.text or "") == "" then return end
  for _, l in ipairs(wrapped(spans(item.text, c.dim, c), width)) do put(l.text, 0) end
end

function make.link(item, width, o, put)
  local text = FILE .. " " .. (cells.fit(item.text or item.url, width - 2))
  put(link(item.url) .. o.colors.blue .. text .. PLAIN .. UNLINK, 0, nil, "url")
end

function make.ask(item, width, o, put)
  local c = o.colors
  for _, l in ipairs(wrapped(spans(item.text, item.answered and c.dim or BOLD, c), width)) do put(l.text, 0) end
  for k, option in ipairs(item.options or {}) do
    for j, l in ipairs(wrapped(spans(tostring(option[1]), item.answered and c.dim or "", c), width - 5)) do
      if j == 1 then put(c.dim .. k .. "." .. PLAIN .. " " .. l.text, 2) else put(l.text, 5) end
    end
  end
end

function make.mark(item, width, o, put)
  local c = o.colors
  local text, len = cells.fit(item.text, width - 6)
  local side = math.floor((width - len - 2) / 2)
  put(c.line .. THIN:rep(side) .. c.dim .. " " .. text .. " " .. c.line .. THIN:rep(width - side - len - 2) .. PLAIN, 0)
end

for kind, of in pairs(make) do
  M.make[kind] = function(item, width, o, put)
    of(item, width, o, function(text, x, words, id, to, style)
      put({
        text = (style or "") .. text .. (style and PLAIN or ""), x = x or 0, style = "",
        id = id, to = to, blank = text == "" or nil,
      }, words)
    end)
  end
end

function M.older(_, o)
  return { { text = o.colors.dim .. UP .. " Earlier" .. PLAIN, x = 0, style = "", id = "older" }, {} }
end

function M.asks(width, o)
  local rows = {}
  local question = { { "It waits for your answer in Rex: " .. safe(o.asks), o.colors.yellow } }
  for i, l in ipairs(wrapped(question, width)) do rows[i] = { text = l.text, x = 0, style = "" } end
  return rows
end

function M.busy(_, o)
  return { { text = DOT .. " " .. DOT .. " " .. DOT, x = 0, style = o.colors.dim } }
end

return M
