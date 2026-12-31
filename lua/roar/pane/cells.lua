-- Text in the cells of a terminal: how wide it is, how it breaks into lines, and its colors.

local M = {}

M.CUT = "…" -- at the end of what doesn't fit

-- A text's characters, each with its columns: one, or two for the wide ones of East Asia
-- and emoji. A line break has none.
function M.characters(text)
  local out, len = {}, 0
  for c in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    local w = c == "\n" and 0 or (#c >= 3 and c:byte() >= 227) and 2 or 1
    out[#out + 1] = { c, w }
    len = len + w
  end
  return out, len
end

-- A text in lines of `width` columns, broken between words where there are any:
-- { text =, w = its columns, from =, to = its characters }.
function M.wrap(chars, width)
  local lines, from = {}, 1
  while from do
    local i, w, space, to, after = from, 0, nil, nil, nil
    while not to do
      local c = chars[i]
      if not c then
        to = i - 1
      elseif c[1] == "\n" then
        to, after = i - 1, i + 1
      elseif w + c[2] > width and i > from then
        if c[1] == " " then to, after = i - 1, i + 1
        elseif space then to, after = space - 1, space + 1
        else to, after = i - 1, i end
      else
        if c[1] == " " and i > from then space = i end
        w, i = w + c[2], i + 1
      end
    end
    local text, used = {}, 0
    for k = from, to do text[#text + 1], used = chars[k][1], used + chars[k][2] end
    lines[#lines + 1] = { text = table.concat(text), w = used, from = from, to = to }
    from = after
  end
  return lines
end

-- A text in at most `width` columns, and how many it takes.
function M.fit(text, width)
  local chars, len = M.characters(text)
  if len <= width then return text, len end
  local out, used = {}, 0
  for _, c in ipairs(chars) do
    if used + c[2] > width - 1 then break end
    out[#out + 1], used = c[1], used + c[2]
  end
  return table.concat(out) .. M.CUT, used + 1
end

-- Some of the characters as text again.
function M.join(chars, from, to)
  local out = {}
  for i = from, to do out[#out + 1] = chars[i][1] end
  return table.concat(out)
end

-- The pane's colors as escape sequences. They are your theme's own, by their numbers in
-- the terminal: 0 to 15, and after those the shades Rex makes of them, of which 232 to 255
-- go from the background to the text. So each device shows the pane in the theme it
-- has, light or dark. `t` is that theme, from page.theme(), to pick those that stand out in
-- it. false means "Use extended theme palette" is off; then the shades are the same few
-- grays whatever the theme is, and `light` says which of them do.
function M.colors(t, light)
  local at = t and t.at or { blue = 4, red = 1, yellow = 3 }
  local function ink(i) return "\27[38;5;" .. i .. "m" end
  local box, press, dim, line, off = 233, 236, 248, 237, 241
  if t == false and light then box, press, dim, line, off = 255, 253, 243, 251, 248 end
  if t == false and not light then box, press, dim, line, off = 236, 239, 246, 239, 242 end
  return {
    box = "\27[48;5;" .. box .. "m", press = "\27[48;5;" .. press .. "m",
    text = "\27[39m", dim = ink(dim), line = ink(line), off = ink(off),
    blue = ink(at.blue), red = ink(at.red), yellow = ink(at.yellow),
  }
end

return M
