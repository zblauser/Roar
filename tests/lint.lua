-- What can be checked without Rex:
--
--   luajit tests/lint.lua
--
-- Every script parses, Lua uses no globals but its own and Rex's, and lines stay within 120
-- characters. JavaScript is checked by macOS's own engine, or by node where there's one.

local WIDTH = 120
local JSC = "/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc"
local GLOBALS = {}
for name in ([[
  rex _G arg assert debug dofile error io ipairs loadfile math next os package pairs pcall print require
  select setmetatable string table tonumber tostring type unpack xpcall
]]):gmatch("%S+") do GLOBALS[name] = true end

local root = arg[0]:match("^(.*)/tests/[^/]+$") or "."
local problems, count = {}, 0

local function problem(file, line, what)
  problems[#problems + 1] = file .. (line and ":" .. line or "") .. ": " .. what
end

local function read(file)
  local f = assert(io.open(root .. "/" .. file))
  local text = f:read("*a")
  f:close()
  return text
end

local function quote(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

-- What a command prints, errors too, and whether it went well.
local function run(...)
  local argv = {}
  for i, a in ipairs({ ... }) do argv[i] = quote(a) end
  local p = io.popen(table.concat(argv, " ") .. " 2>&1; printf '\\n%s' $?")
  local out, code = p:read("*a"):match("^(.*)\n(%d+)$")
  p:close()
  return out, code == "0"
end

-- One word can't be broken, however long it is.
local function check_lines(file, text)
  local n = 0
  for line in (text .. (text:sub(-1) == "\n" and "" or "\n")):gmatch("(.-)\n") do
    n = n + 1
    local _, characters = line:gsub("[^\128-\191]", "")
    local longest = 0
    for word in line:gmatch("%S+") do longest = math.max(longest, #word) end
    if characters > WIDTH and longest < 80 then problem(file, n, characters .. " characters") end
    if line:find("%s$") then problem(file, n, "blanks at the end") end
    if line:find("\t") then problem(file, n, "a tab") end
  end
  if text:sub(-1) ~= "\n" then problem(file, n, "no newline at the end") end
end

local function check_lua(file)
  local ok, err = loadfile(root .. "/" .. file)
  if not ok then return problem(file, nil, err) end
  for op, name in run("luajit", "-bl", root .. "/" .. file):gmatch('(G[GS]ET)[^\n]-"([^"\n]+)"') do
    if op == "GSET" then problem(file, nil, "sets a global, " .. name)
    elseif not GLOBALS[name] then problem(file, nil, "uses a global, " .. name) end
  end
end

local function check_javascript(name, text)
  local path = os.tmpname()
  os.rename(path, path .. ".js")
  path = path .. ".js"
  local f = assert(io.open(path, "w"))
  f:write((text:gsub("^#![^\n]*", "")))
  f:close()
  local jsc = io.open(JSC)
  local out, ok
  if jsc then
    jsc:close()
    out = run(JSC, "-e", "try { checkSyntax('" .. path .. "') } catch (e) { print(e.line + ': ' + e) }")
    ok = out == ""
  else
    out, ok = run("node", "--check", path)
  end
  os.remove(path)
  if not ok then problem(name, nil, out) end
end

local together = {} -- the parts of one script, by their folder: they share their names
local files, in_git = run("git", "-C", root, "ls-files", "-co", "--exclude-standard")
if not in_git then
  files = run("find", root, "-type", "f"):gsub("[^\n]+", function(path) return path:sub(#root + 2) end)
end
for file in files:gmatch("[^\n]+") do
  local kind = file:match("%.(%w+)$")
  local exists = io.open(root .. "/" .. file)
  if exists then exists:close() end
  if exists and (kind == "lua" or kind == "js" or kind == "css" or kind == "pl" or kind == "sh") then
    count = count + 1
    local text = read(file)
    check_lines(file, text)
    if kind == "lua" then
      check_lua(file)
    elseif kind == "js" then
      check_javascript(file, text)
      local folder = file:match("^(.*/paint)/") or file:match("^(.*/page)/")
      if folder then together[folder] = (together[folder] or "") .. text end
    elseif kind ~= "css" then
      local out, ok = run(kind == "pl" and "perl" or "sh", kind == "pl" and "-c" or "-n", root .. "/" .. file)
      if not ok then problem(file, nil, out) end
    end
  end
end
for folder, text in pairs(together) do check_javascript(folder, text) end

if count == 0 then problem("tests/lint.lua", nil, "found nothing to check") end
for _, line in ipairs(problems) do print(line) end
print(count .. " files, " .. #problems .. " problems")
os.exit(#problems == 0 and 0 or 1)
