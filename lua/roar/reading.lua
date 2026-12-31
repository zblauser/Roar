-- What there is to read in a pane, in sections: the unit for skipping. That's one per paragraph,
-- or several for a long one.

local clean = require("roar.text.clean")
local extract = require("roar.text.extract")

local LONG = 800 -- characters in a section: the voice takes a second more to start for every 700

local M = {}

-- Where to cut a line that's too long: after a sentence, or a word, or at least a character.
local function cut_at(line)
  local start = line:sub(1, LONG)
  local cut = start:match("^.*[%.!%?]()%s") or start:match("^.*%S()%s")
  if cut then return cut end
  cut = LONG
  while cut > 1 and line:byte(cut) >= 128 and line:byte(cut) < 192 do cut = cut - 1 end
  return cut
end

function M.sections(text)
  local out = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    while #line > LONG do
      local cut = cut_at(line)
      out[#out + 1] = line:sub(1, cut - 1)
      line = line:sub(cut):match("^%s*(.*)$")
    end
    if line:find("%S") then out[#out + 1] = line end
  end
  return out
end

function M.first_words(s, n)
  local words = {}
  for w in s:gmatch("%S+") do
    words[#words + 1] = w
    if #words >= n then
      words[#words + 1] = "..."
      break
    end
  end
  return table.concat(words, " ")
end

-- What would be read for a pane, as a list of sections with:
--   start    the one to begin with
--   mode     how it was found
--   prompt   what you had asked an agent there
--   marker   to remember that it was heard
--   turn     which of the agent's replies it is
--   key      the same for the same text
--   ids      the message each section is from, by its name in agents/chat.lua
-- Or nil and why there's nothing. `s` is the settings, and s.turn asks for another reply than the
-- last one: see agents.reply().
function M.of(block, mode, s)
  local found, err = extract.extract(mode or s.mode, block, s)
  if not found then return nil, err end
  local out = {
    start = 1, mode = found.mode, marker = found.marker, turn = found.turn,
    prompt = found.prompt and M.first_words(found.prompt, 100), ids = found.ids and {},
  }
  for i, text in ipairs(found.texts) do
    if i == found.start then out.start = #out + 1 end
    for _, section in ipairs(M.sections(found.markdown and clean.markdown(text, s) or clean.clean(text, s))) do
      out[#out + 1] = section
      if out.ids then out.ids[#out] = found.ids[i] end
    end
  end
  if #out == 0 then out[1] = "Nothing to read yet." end
  out.start = math.min(out.start, #out)
  local text = table.concat(out, "\n")
  out.key = #text .. ":" .. text:sub(1, 200)
  return out
end

return M
