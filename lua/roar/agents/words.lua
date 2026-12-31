-- The words in an agent's log, made fit for people.

local M = {}

-- An agent writes a line before most of its tool calls ("Checking the log."), and its message once
-- it's done. Those lines are notes. Of 4,000 of them 99 in 100 were shorter than this; what's
-- longer is a message too.
local NOTE = 300
function M.is_note(text) return #text <= NOTE end

-- What you wrote can come in parts, some of them pictures.
local function joined(content, between)
  if type(content) ~= "table" then return type(content) == "string" and content or "" end
  local out = {}
  for _, part in ipairs(content) do
    if part.type == "text" and part.text then out[#out + 1] = part.text end
  end
  return table.concat(out, between)
end

-- What the program around the agent added, such as <system-reminder>...</system-reminder>.
local function without_extras(text) return (text:gsub("<(%l+%-[%w%-_]+)[^>]*>.-</%1>", "")) end

-- What you wrote, on one line.
function M.prompt(content)
  return (without_extras(joined(content, " ")):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""))
end

-- What you wrote, with its lines, and with what you pasted as a few words of it.
function M.said(content)
  local text = joined(content, "\n"):gsub("<pasted_content[^>]*>%s*(.-)%s*</pasted_content[^>]*>", function(pasted)
    local lines = select(2, pasted:gsub("\n", "\n")) + 1
    return "\n[" .. (lines > 1 and lines .. " pasted lines" or "Pasted") .. ": " .. M.opening(pasted, 60) .. "]\n"
  end)
  text = without_extras(text):gsub("%[Image #%d+%]", "")
  return (text:gsub("[ \t]+\n", "\n"):gsub("\n\n\n+", "\n\n"):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- How a message begins, on one line of up to `most` characters, without its markdown.
function M.opening(text, most)
  local s = tostring(text or ""):gsub("```.-```", " "):gsub("%[([^%]]*)%]%([^%)]*%)", "%1")
  s = s:gsub("\n%s*[#>%-*+|]+%s", "\n"):gsub("^%s*[#>%-*+|]+%s", ""):gsub("[*`]", "")
  s = s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
  if #s <= most then return s end
  s = s:sub(1, most)
  s = s:match("^(.*%S)%s") or s:gsub("[\192-\255][\128-\191]*$", "")
  return s:gsub("[%.,:;]$", "") .. "…"
end

-- A tool's name: mcp__claude-artifacts__publish_version is "publish version" to a person.
function M.tool(name)
  name = tostring(name or "tool")
  if not name:find("^mcp__") then return name end
  local own = name:match("__([^_].*)$")
  return own and (own:gsub("^.*__", ""):gsub("_", " ")) or name
end

return M
