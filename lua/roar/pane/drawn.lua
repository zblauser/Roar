-- A conversation as things for paint.js to draw, on a computer.
--
-- lines.lua goes through the conversation; this makes the things of one message, see there for
-- what a maker has. Each has a kind =, k = a name it keeps, m = true for the first of a message, and
--   you     text, open, to = its message         work    text, open, busy, to = its message
--   p       r = text with styles, tint =         step    name, what, bad, to = its file
--   head    r, deep = 1 to 4                     pics    list = { { id or path, w, h, file } }, mine, big, more
--   li      r, sign, deep = 0 to 2, done         card    text, under, icon, id, to
--   quote   r                                    ask     r, options = { { label, more } }, answered
--   rule                                         mark    text
--   code    text, lang, to = its message:number  asks    text, about, options = { { key, text, more } }
--   row     cells = { r, ... }, align = "lr",    foot    to = the message for the voice, n = its number
--           first, last                          pill, working
-- where r is { { text, styles, address }, ... }, with the styles as letters: b bold, i slanted,
-- s struck through, c code, l a link, n the name of a file that's there.

local markdown = require("roar.text.markdown")
local chat = require("roar.agents.chat")
local media = require("roar.agents.media")
local util = require("roar.util")

local M = { make = {}, gap = false }

local safe = markdown.safe
local LETTERS = { [markdown.BOLD] = "b", [markdown.SLANT] = "i", [markdown.STRUCK] = "s" }

-- A line of Markdown as { text, styles, address }, ... `file` gives the path of a file it names.
-- There's always one: JSON would make an object of an empty list.
function M.runs(text, file)
  local out = {}
  local c = { code = "c", blue = "l", named = "n", file = file }
  for _, one in ipairs(markdown.spans(text, "", c)) do
    local style = one[2]:gsub("\27%[%dm", LETTERS)
    out[#out + 1] = { one[1], style ~= "" and style or nil, one[3] }
  end
  return out[1] and out or { { "" } }
end

-- Files -------------------------------------------------------------------------------

-- How big a file is, for people.
local function big(bytes)
  if bytes < 1000 then return bytes .. " bytes" end
  for _, unit in ipairs({ "KB", "MB", "GB" }) do
    bytes = bytes / 1000
    if bytes < 1000 or unit == "GB" then
      return (string.format(bytes < 10 and "%.1f" or "%.0f", bytes):gsub("%.0$", "")) .. " " .. unit
    end
  end
end

local ICONS = {} -- [a file's ending] = the system's symbol for it
for icon, endings in pairs({
  ["music.note"] = "mp3 m4a aac wav aif aiff flac ogg oga opus caf",
  film = "mp4 m4v mov webm",
  photo = "png jpg jpeg gif webp heic svg",
  tablecells = "csv tsv xls xlsx numbers",
  ["doc.richtext"] = "pdf doc docx rtf odt pages",
  globe = "html htm",
  ["doc.zipper"] = "zip gz tgz tar xz dmg",
}) do
  for ending in endings:gmatch("%S+") do ICONS[ending] = icon end
end

local function card(path)
  local name = safe(path):match("([^/\\]+)$") or "file"
  local ending = name:match("%.(%w+)$")
  local there = util.exists(path)
  local under = "It isn't there any more"
  if there then under = (ending and ending:upper() .. " · " or "") .. big(util.size(path) or 0) end
  return {
    kind = "card", text = name, under = under, icon = ICONS[(ending or ""):lower()] or "doc.text",
    id = there and "file" or nil, to = there and path or nil,
  }
end

local function pictures(list, o, more)
  local out = { kind = "pics", list = {} }
  for i, p in ipairs(list) do
    out.list[i] = { id = p.id, path = p.path, w = p.w, h = p.h, file = p.path or o.shot and o.shot(p) or nil }
  end
  for k, v in pairs(more or {}) do out[k] = v end
  return out
end

-- Messages ----------------------------------------------------------------------------

local make = {}

function make.you(item, o, put)
  local own = {} -- a picture sent from the window has its path in the message
  for _, p in ipairs(item.pictures or {}) do own[#own + 1] = p end
  local text = item.text:gsub("%s*(%S*/page/uploads/[%w%-]+%.%l+)", function(path)
    local size = o.sizes and o.sizes(path) or {}
    if #own == 0 or own[1].path then own[#own + 1] = { path = path, w = size.w, h = size.h } end
    return ""
  end):match("^%s*(.-)%s*$")
  if #own > 0 then put(pictures(own, o, { mine = true })) end
  if text ~= "" then put({ kind = "you", text = text, open = o.open or nil, id = "open", to = item.n }) end
end

local function tabled(b, file, put)
  local n, align = 0, ""
  for _, r in ipairs(b.rows) do n = math.max(n, #r) end
  for k = 1, n do align = align .. (b.right[k] and "r" or "l") end
  for i, r in ipairs(b.rows) do
    local cells = {}
    for k = 1, n do cells[k] = M.runs(r[k] or "", file) end
    local first, last = i == 1 or nil, i == #b.rows or nil
    put({ kind = "row", cells = cells, align = align, first = first, last = last }, table.concat(r, " "))
  end
end

local KINDS = { text = "p", item = "li" } -- the others have the same name here

function make.say(item, o, put)
  local tint = item.bad and "red" or item.note and "dim" or nil
  local at = {}
  if o.files ~= false then
    for _, p in ipairs(media.paths(item)) do at[p.said] = p.at end
  end
  local function file(said) return at[said] end
  local codes = 0
  for _, b in ipairs(markdown.blocks(item.text)) do
    if b.kind == "code" then
      codes = codes + 1
      local lang = b.lang ~= "" and b.lang or nil
      put({ kind = "code", text = table.concat(b.lines, "\n"), lang = lang, to = item.n .. ":" .. codes }, "")
    elseif b.kind == "rule" then
      put({ kind = "rule" }, "")
    elseif b.kind == "table" then
      tabled(b, file, put)
    else
      put({
        kind = KINDS[b.kind] or b.kind, r = M.runs(b.text, file), tint = tint,
        deep = b.kind == "head" and math.min(b.deep, 4) or b.deep, sign = b.sign or nil, done = b.done,
      }, b.text)
    end
  end
  if o.foot and item.id then put({ kind = "foot", id = "hear", to = item.id, n = item.n }) end
end

function make.work(item, o, put)
  local steps = item.steps or {}
  if o.busy then
    local step = steps[#steps] or {}
    local what = (step.what or "") ~= "" and " " .. step.what or ""
    put({ kind = "work", id = "open", to = item.n, busy = true, text = (step.name or "") .. what })
  else
    put({ kind = "work", id = "open", to = item.n, open = o.open or nil, text = chat.worked(item) })
  end
  for i, s in ipairs(o.open and steps or {}) do
    local path = s.path and util.exists(s.path) and s.path or nil
    put({
      kind = "step", name = s.name, what = s.what, bad = s.bad, last = i == #steps or nil,
      id = path and "file" or nil, to = path,
    })
  end

  local all, some = item.pictures or {}, {}
  if #all == 0 then return end
  local first = o.open and 1 or math.max(1, #all - 2) -- the last three; the others with the steps
  for k = first, #all do some[#some + 1] = all[k] end
  put(pictures(some, o, { more = first > 1 and first - 1 or nil, to = item.n }))
end

function make.files(item, o, put)
  for _, path in ipairs(item.files or {}) do
    local size = o.sizes and util.exists(path) and o.sizes(path)
    if size then put(pictures({ { path = path, w = size.w, h = size.h } }, o, { big = true })) else put(card(path)) end
  end
  if (item.text or "") ~= "" then put({ kind = "p", r = M.runs(item.text), tint = "dim" }) end
end

function make.link(item, _, put)
  local url = item.url:gsub("%c", "")
  local host = url:match("^%a+://([^/]+)")
  put({ kind = "card", id = "link", to = url, text = item.text or url, under = host or url, icon = "globe" })
end

function make.ask(item, _, put)
  local options = {}
  for i, one in ipairs(item.options or {}) do options[i] = { (one[1]:gsub("[`*]", "")), one[2] } end
  put({ kind = "ask", r = M.runs(item.text), options = options[1] and options, answered = item.answered })
end

function make.mark(item, _, put) put({ kind = "mark", text = item.text }) end

-- Each thing gets a name that it keeps: its message's number and its place in that.
for kind, of in pairs(make) do
  M.make[kind] = function(item, _, o, put)
    local n = 0
    of(item, o, function(thing, words)
      n = n + 1
      thing.k, thing.m = tostring(item.n) .. "." .. n, n == 1 or nil
      put(thing, words)
    end)
  end
end

-- The rest ----------------------------------------------------------------------------

function M.older() return { { kind = "pill", id = "older", to = "earlier", text = "Earlier", k = "older" } } end

function M.busy() return { { kind = "working", k = "working", m = true } } end

-- What it waits for, with the answers to pick from when they're known.
function M.asks(_, o)
  local menu = o.menu or {}
  local ask = { kind = "asks", k = "asks", m = true, text = "It waits for your answer" }
  if #(menu.options or {}) == 0 then
    ask.text = ask.text .. " in Rex" .. (o.asks ~= "" and ": " .. safe(o.asks) or "")
    return { ask }
  end
  ask.options = {}
  for i, one in ipairs(menu.options) do
    ask.options[i] = { one.key, safe(one.text), one.more and safe(one.more) or nil }
  end
  local about = safe(menu.about):gsub("^%s*\n", ""):gsub("%s+$", "")
  if #about > 1500 then about = about:sub(1, 1500):gsub("[\192-\255]?[\128-\191]*$", "") .. "…" end
  if about ~= "" then ask.about = about end
  return { ask }
end

return M
