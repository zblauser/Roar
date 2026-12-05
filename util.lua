-- rex-voice/util.lua: the few things that differ between macOS, Linux and
-- Windows (home folder, state folder, making folders, finding `rex`), plus
-- small file helpers. Everything else in rex-voice is plain Lua.

local M = {}

M.windows = package.config:sub(1, 1) == "\\" or os.getenv("OS") == "Windows_NT"

local function exists(path)
  local f = io.open(path, "r")
  if f then f:close(); return true end
  return false
end
M.exists = exists

M.mac = not M.windows and exists("/System/Library/CoreServices/SystemVersion.plist")
M.os = M.windows and "windows" or (M.mac and "macos" or "linux")

function M.home()
  return os.getenv("HOME") or os.getenv("USERPROFILE") or "."
end

function M.read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("*a")
  f:close()
  return s
end

function M.write(path, s)
  local f, err = io.open(path, "wb")
  if not f then return nil, err end
  f:write(s)
  f:close()
  return true
end

function M.read_json(path)
  local s = M.read(path)
  return s and rex.json.decode(s) or nil
end

function M.write_json(path, value)
  return M.write(path, rex.json.encode(value, { indent = true }))
end

local made = {}
function M.mkdir(dir)
  if made[dir] then return dir end
  if M.windows then
    if not exists(dir .. "/.") then
      rex.exec({ "cmd", "/c", "mkdir", (dir:gsub("/", "\\")) }, { stdout = false, stderr = false })
    end
  else
    rex.exec({ "mkdir", "-p", dir }, { stdout = false, stderr = false })
  end
  made[dir] = true
  return dir
end

-- Where rex-voice keeps settings, the play queue and "heard" markers.
function M.state_dir(sub)
  local base
  if M.windows then
    base = (os.getenv("LOCALAPPDATA") or (M.home() .. "/AppData/Local")) .. "/rex-voice"
  else
    base = (os.getenv("XDG_STATE_HOME") or (M.home() .. "/.local/state")) .. "/rex-voice"
  end
  return M.mkdir(sub and (base .. "/" .. sub) or base)
end

-- The folder rex-voice is installed in (this file's folder).
function M.root()
  local src = debug.getinfo(1, "S").source:gsub("^@", "")
  return src:match("^(.*)[/\\][^/\\]+$") or "."
end

-- The rex command. Programs the server starts may get a bare PATH without
-- it, so look where Rex installs it first.
local rex_bin
function M.rex_bin()
  if rex_bin then return rex_bin end
  local exe = M.windows and "rex.exe" or "rex"
  local candidates = {}
  local dir = os.getenv("REX_BIN_DIR")
  if dir then candidates[#candidates + 1] = dir .. "/" .. exe end
  if M.mac then
    candidates[#candidates + 1] = M.home()
      .. "/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
  end
  for _, c in ipairs({ "/usr/bin/rex", "/usr/local/bin/rex", M.home() .. "/.local/bin/rex",
                       "/run/current-system/sw/bin/rex" }) do
    candidates[#candidates + 1] = c
  end
  for _, c in ipairs(candidates) do
    if exists(c) then rex_bin = c; return c end
  end
  rex_bin = exe -- hope it's on PATH
  return rex_bin
end

-- Run one of rex-voice's scripts (player.lua, watch.lua) in the background
-- with `rex do`. It keeps running after the action that started it returns.
function M.spawn(script, ...)
  local argv = { M.rex_bin(), "do", M.root() .. "/" .. script }
  for _, a in ipairs({ ... }) do argv[#argv + 1] = a end
  return rex.exec.start(argv, { detach = true })
end

-- A background script writes the time to a file every second or so; it
-- counts as running while that time is recent. No pids, so it works the same
-- on every OS.
function M.beat(path)
  M.write(path, tostring(os.time()))
end

function M.alive(path, within)
  local t = tonumber(M.read(path) or "")
  return t ~= nil and os.time() - t <= (within or 3)
end

-- Is a program on PATH?
function M.has(cmd)
  local r
  if M.windows then
    r = rex.exec({ "where", cmd }, { stdout = false, stderr = false })
  else
    r = rex.exec({ "sh", "-c", 'command -v "$1"', "sh", cmd }, { stdout = false, stderr = false })
  end
  return r ~= nil and r.ok
end

return M
