-- Kokoro's voices, on a Mac, once scripts/get-voices.sh has set them up.
--
-- They sound more human than the system's, and are made on this computer too. The work is done
-- by roar-say (scripts/say.c), which takes what `say` takes. It makes speech about twice as
-- fast as it's spoken on an older Mac, so clips.lua has it made in pieces, and the first one is
-- there within a second or two.

local util = require("roar.util")

local M = {}

M.VOICES = { -- as they're called in the settings, and by roar-say
  { id = "Heart (Kokoro)", name = "heart" },
  { id = "Bella (Kokoro)", name = "bella" },
  { id = "Michael (Kokoro)", name = "michael" },
  { id = "Fenrir (Kokoro)", name = "fenrir" },
}

local function program() return util.data_dir("bin/roar-say") end

function M.installed()
  return util.mac and util.exists(program()) and util.exists(util.data_dir("voices/kokoro/model.onnx"))
end

-- Is this one of them? Its name for roar-say, or nil.
function M.name(voice)
  for _, v in ipairs(voice and M.VOICES or {}) do
    if v.id == voice then return v.name end
  end
  return nil
end

-- And can it be used? A voice that was chosen and has been deleted since can't.
function M.usable(voice) return M.name(voice) ~= nil and M.installed() end

-- The command that speaks with it. `fallback` is the system's voice for when it fails.
function M.command(voice, rate, fallback)
  local argv = { program(), "-v", M.name(voice) }
  if rate then argv[#argv + 1] = "-r"; argv[#argv + 1] = tostring(rate) end
  if fallback and fallback ~= "" then argv[#argv + 1] = "-b"; argv[#argv + 1] = fallback end
  return argv
end

function M.voices()
  local list = {}
  for _, v in ipairs(M.installed() and M.VOICES or {}) do
    list[#list + 1] = { id = v.id, title = v.id, subtitle = "en_US", detail = "natural" }
  end
  return list
end

-- Pieces ------------------------------------------------------------------------------

local FIRST, MOST = 40, 200 -- characters: the least for a piece, and what's enough for one

-- A text's sentences. A long one is cut at a comma, if it has one in a good place.
local function sentences(text)
  local out, from = {}, 1
  local function add(s)
    while #s > MOST do
      local cut = s:sub(1, MOST):match("^.*[,;:]()%s")
      if not cut or cut < FIRST then break end
      out[#out + 1] = s:sub(1, cut - 1)
      s = s:sub(cut):match("^%s*(.*)$")
    end
    if s:find("%S") then out[#out + 1] = s end
  end
  for stop, next_ in text:gmatch("[%.!%?][\"')%]]*()%s+()") do
    if not text:sub(next_, next_):find("%l") then -- "e.g. this" goes on
      add(text:sub(from, stop - 1))
      from = next_
    end
  end
  add((text:sub(from):gsub("%s+$", "")))
  return out
end

-- The pieces a section is made in. The first one is short, so it's there soon, and those after it
-- are at most twice as long as the one before, as far as the sentences allow: then each is made
-- while the one before it plays.
function M.pieces(text)
  local out, now, enough = {}, nil, FIRST
  for _, s in ipairs(sentences(text)) do
    -- What you wait for is the first one: up to a comma will do.
    local before = #(now or "")
    local cut = #out == 0 and before < FIRST and before + #s > 2 * FIRST and s:sub(1, 2 * FIRST):match("^.*[,;:]()%s")
    if cut and cut + #(now or "") > FIRST then
      out[1] = (now and now .. " " or "") .. s:sub(1, cut - 1)
      now, enough, s = nil, 2 * #out[1], s:sub(cut):match("^%s*(.*)$")
    end
    if now and #now >= FIRST and #now + #s >= enough then
      out[#out + 1] = now
      enough = math.min(MOST, 2 * #now)
      now = nil
    end
    now = now and now .. " " .. s or s
  end
  if now then out[#out + 1] = now end
  return #out > 0 and out or { text }
end

-- How long one of its files is, in seconds: 24,000 samples of two bytes each, after the header.
function M.seconds(path) return math.max(0, (util.size(path) - 4096) / 48000) end

return M
