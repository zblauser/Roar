-- The page and the voice pane wear your Rex theme.
--
-- Rex gives it to every terminal, and a pane's contents come with its palette: 0 to 15 are the
-- theme's colors, 16 is its background and 231 its text.

local M = {}

-- How bright a color is to the eye, from 0 to 1, and how well two of them stand apart, from 1
-- to 21, as the web's accessibility rules count it (WCAG 2).
local function luminance(hex)
  local sum = 0
  for i, share in ipairs({ 0.2126, 0.7152, 0.0722 }) do
    local v = tonumber(hex:sub(2 * i - 1, 2 * i), 16) / 255
    sum = sum + share * (v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4)
  end
  return sum
end

local function contrast(a, b)
  a, b = luminance(a), luminance(b)
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05)
end

-- The theme from a pane's `contents`, as Rex's format method gives them:
--   back, text, blue, red, yellow, green, purple   as "rrggbb"
--   on_blue    for text on blue
--   light      it's a light one
--   at         [color] = its number in the palette
-- false when "Use extended theme palette" is off: then 16 and 231 are xterm's own black and
-- white whatever the theme is. nil when there's nothing to tell it by.
function M.read(contents)
  local c = {}
  for i, r, g, b in (contents or ""):gmatch("\27%]4;(%d+);rgb:(%x%x)%x*/(%x%x)%x*/(%x%x)") do
    c[tonumber(i)] = r .. g .. b
  end
  if not (c[15] and c[16] and c[231]) then return nil end
  if c[17] == "00005f" then return false end

  -- The first of these that can be read on the background.
  local function pick(...)
    for _, i in ipairs({ ... }) do
      if c[i] and contrast(c[i], c[16]) >= 3 then return i end
    end
    return 231
  end
  local at = {
    blue = pick(4, 12, 6, 14), red = pick(1, 9), yellow = pick(3, 11), green = pick(2, 10), purple = pick(5, 13),
  }
  local theme = { light = luminance(c[16]) > luminance(c[231]), back = c[16], text = c[231], at = at }
  for name, i in pairs(at) do theme[name] = c[i] end
  theme.on_blue = contrast("ffffff", theme.blue) >= 3 and "ffffff" or theme.light and theme.text or theme.back
  return theme
end

local RULE = "@media (prefers-color-scheme: %s) { :root { --back: #%s; --text: #%s; --blue: #%s; --on-blue: #%s; "
  .. "--red: #%s; --yellow: #%s; --green: #%s; --purple: #%s } }\n"

-- Themes as the page's style. Devices may use different ones, so there's one for light and one
-- for dark, and the page goes by which of the two its device is in.
function M.style(themes)
  local out = ""
  for _, scheme in ipairs({ "dark", "light" }) do
    local t = themes[scheme]
    if t then
      local green, purple = t.green or t.text, t.purple or t.blue
      out = out .. RULE:format(scheme, t.back, t.text, t.blue, t.on_blue, t.red, t.yellow, green, purple)
    end
  end
  return out
end

return M
