-- A conversation, laid out from top to bottom.
--
--   local l = lines.new(maker)
--   local all = l:lay(feed, width, o)
--   all.rows       what the maker made of it: rows of text, or things to draw
--   all.sections   [section of the reading] = { its first row, its last }
--   all.edition    another number each time the rows are other ones
--
-- The maker is rows.lua for text, or drawn.lua for paint.js. It has
--   make = { [kind of message] = function(item, width, o, put) }, which calls put(row, words) as
--         many times as it takes; `words` begins a block, for finding it by what the voice reads
--   gap   there's an empty row after each message
--   older(width, o), asks(width, o), busy(width, o), giving the rows for: there's more before it;
--         what the agent asks you; and it's at work
--
-- o = { colors = cells.colors(),
--       texts, ids = the reading's sections and the messages they're from,
--       doing = what the agent is doing, asks = its question, said = what isn't in the log yet,
--       sizes = function(path) giving a picture's { w =, h = }, shot = function(picture) giving the
--       file it's to be in, menu = the answers to pick from, see window/menu.lua }
--
-- Each message is laid out once and kept until something in it changes, so going through a
-- conversation of thousands of rows costs next to nothing.

local markdown = require("roar.text.markdown")

local M = {}

local safe = markdown.safe
local editions = 0

local Lines = {}
Lines.__index = Lines

function M.new(maker)
  return setmetatable({
    maker = maker,
    open = {},      -- [message's number] = true, for what's unfolded
    kept = {},      -- [the same] = its rows, see lay_one
    places = {},    -- [message's id] = { from = the row before it, of = its rows }
    all = nil,      -- what lay() gave last,
    made_from = nil, -- and what that depends on
  }, Lines)
end

-- Open or close what's folded.
function Lines:toggle(n) self.open[n] = not self.open[n] or nil end

function Lines:lay_again(feed) return self:lay(feed, self.width, self.o) end

-- A copy of a message that's safe to write to a terminal.
local function cleaned(item)
  local clean = {}
  for k, v in pairs(item) do clean[k] = type(v) == "string" and safe(v) or v end
  if item.steps then
    clean.steps = {}
    for i, s in ipairs(item.steps) do
      clean.steps[i] = { name = safe(s.name), what = safe(s.what), bad = s.bad, path = s.path }
    end
  end
  if item.options then
    clean.options = {}
    for i, s in ipairs(item.options) do clean.options[i] = { safe(s[1]), s[2] and safe(s[2]) or nil } end
  end
  return clean
end

local function letters(s) return (s:lower():gsub("[%s%p%c]+", "")) end

-- A message's rows, and its blocks: { letters =, from =, to = its rows }.
local function lay_one(maker, item, width, o)
  local rows, blocks = {}, {}
  maker.make[item.kind](cleaned(item), width, o, function(row, words)
    rows[#rows + 1] = row
    if words then blocks[#blocks + 1] = { letters = letters(words), from = #rows } end
    if #blocks > 0 and not row.blank and row.id == nil then blocks[#blocks].to = #rows end
  end)
  return { rows = rows, blocks = blocks }
end

-- The messages you can listen to: the last words of each turn.
local function last_words(items, working)
  local last, after = {}, nil
  for i = #items, 1, -1 do
    local kind = items[i].kind
    if kind == "say" and (after == nil and not working or after == "you") then last[i] = true end
    if kind ~= "mark" then after = kind end
  end
  return last
end

-- What the rows depend on, other than their looks.
local function depends(self, feed, o, working)
  local opened, said = {}, {}
  for n in pairs(self.open) do opened[#opened + 1] = n end
  table.sort(opened)
  for i, s in ipairs(o.said or {}) do said[i] = s.text end
  return table.concat({
    feed.v, tostring(working), o.asks or "", tostring(feed:earlier()), table.concat(opened, ","),
    table.concat(said, "\0"), (o.menu or {}).id or "",
  }, "\1")
end

function Lines:lay(feed, width, o)
  self.width, self.o = width, o
  local c = o.colors or {}
  local look = table.concat({ feed.path or "", width, c.dim or "", c.blue or "", c.box or "" }, " ")
  if look ~= self.look then self.kept, self.look, self.all = {}, look, nil end
  local working = (o.doing or {}).state == "working"
  local made_from = depends(self, feed, o, working)
  if not self.all or self.made_from ~= made_from then
    editions = editions + 1
    self.all = { rows = self:lay_all(feed, width, o, working), sections = {}, edition = editions }
    self.made_from, self.reading = made_from, nil
  end
  local reading = table.concat(o.texts or {}, "\0")
  if self.reading ~= reading or self.reading_ids ~= o.ids then
    self.reading, self.reading_ids = reading, o.ids
    self.all.sections = self:find(o.texts or {}, o.ids or {})
  end
  return self.all
end

function Lines:lay_all(feed, width, o, working)
  local maker, items, said = self.maker, feed.items, o.said or {}
  local rows, places, kept = {}, {}, {}
  local function put(some, gap)
    for _, r in ipairs(some) do rows[#rows + 1] = r end
    if gap and maker.gap then rows[#rows + 1] = {} end
  end

  if feed:earlier() then put(maker.older(width, o)) end
  local last = last_words(items, working)
  for i, item in ipairs(items) do
    local open, foot = self.open[item.n], last[i]
    local busy = i == #items and working and item.kind == "work"
    local key = item.v .. (open and "o" or "") .. (foot and "f" or "") .. (busy and "b" or "")
    local one = self.kept[item.n]
    if not (one and one.key == key and one.item == item) then
      one = lay_one(maker, item, width, {
        colors = o.colors, sizes = o.sizes, shot = o.shot, menu = o.menu, open = open, foot = foot, busy = busy,
      })
      one.key, one.item = key, item
    end
    kept[item.n] = one
    if #one.rows > 0 then
      if item.id then places[item.id] = { from = #rows, of = one } end
      put(one.rows, true)
    end
  end
  for i, s in ipairs(said) do
    local own = { colors = o.colors, sizes = o.sizes }
    put(lay_one(maker, { kind = "you", text = s.text, n = "said" .. i }, width, own).rows, true)
  end

  local newest = items[#items]
  if o.asks then
    put(maker.asks(width, o))
  elseif working and not (newest and newest.kind == "work" and #said == 0) then
    put(maker.busy(width, o))
  end
  while #rows > 0 and next(rows[#rows]) == nil do rows[#rows] = nil end
  self.kept, self.places = kept, places
  return rows
end

-- The first of these blocks, from `from` on, with the letters that `text` begins with.
local function block_with(blocks, text, from)
  local words = letters(text)
  for _, n in ipairs({ 24, 10 }) do
    local some = words:sub(1, n)
    if #some >= 4 then
      for k = from, #blocks do
        if blocks[k].letters:find(some, 1, true) then return k end
      end
    end
  end
end

-- Where each section of the reading is: its message, and in that the paragraph with its letters.
function Lines:find(texts, ids)
  local sections, whose, from = {}, nil, 1
  for i, text in ipairs(texts) do
    local id = ids[i]
    local place = id and self.places[id]
    local blocks = place and place.of.blocks or {}
    if #blocks > 0 then
      if id ~= whose then whose, from = id, 1 end
      from = math.min(block_with(blocks, text, from) or from, #blocks)
      local block = blocks[from]
      sections[i] = { place.from + block.from, place.from + (block.to or block.from) }
    end
  end
  return sections
end

return M
