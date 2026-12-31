-- The few things that differ between macOS, Linux and
-- Windows (home folder, state folder, making folders, finding `rex`), plus
-- small file helpers. Everything else in Roar is plain Lua.

local M = {}

-- The scripts in the background carry this, so that after an update new ones take
-- over from those that still run the old code.
M.VERSION = "0.3.1"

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

-- A setting of the system's, or nil. One that's empty counts as not set.
function M.env(name)
  local value = os.getenv(name)
  return value ~= "" and value or nil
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

-- The same in one step, for a file that others read while it's rewritten.
function M.swap_json(path, value)
  local ok, err = M.write(path .. ".new", rex.json.encode(value))
  if not ok then return nil, err end
  if M.windows then os.remove(path) end
  return os.rename(path .. ".new", path)
end

-- Make a folder, unless it's there. Returns it.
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

local function local_dir() return M.env("LOCALAPPDATA") or (M.home() .. "/AppData/Local") end
local function state_home()
  return M.windows and local_dir() or M.env("XDG_STATE_HOME") or M.home() .. "/.local/state"
end

local function data_home()
  return M.windows and local_dir() or M.env("XDG_DATA_HOME") or M.home() .. "/.local/share"
end

-- Where Roar keeps settings, the play queue and "heard" markers.
function M.state_dir(sub)
  local base = state_home() .. "/roar"
  return M.mkdir(sub and (base .. "/" .. sub) or base)
end

-- Where Roar keeps what it downloads or builds once, such as the speech
-- recognition model: big, and not worth keeping in the state folder.
function M.data_dir(sub)
  local base = data_home() .. "/roar"
  return sub and (base .. "/" .. sub) or base
end

-- A table that's kept in the state folder, as <name>.json; an empty one when there's none.
function M.recall(name)
  local value = M.read_json(M.state_dir() .. "/" .. name .. ".json")
  return type(value) == "table" and value or {}
end

function M.keep(name, value) M.write_json(M.state_dir() .. "/" .. name .. ".json", value) end

-- Until version 0.3 this was called rex-voice, and so were those folders. What's in them comes
-- along, as long as there's nothing in the new ones: a folder with something in it isn't replaced.
function M.move_in()
  if os.rename(state_home() .. "/rex-voice", state_home() .. "/roar") then
    os.remove(state_home() .. "/roar/page/status.json") -- the window's server of before, which ends now
  end
  os.rename(data_home() .. "/rex-voice", data_home() .. "/roar")
  local rec = M.data_dir("bin/rex-voice-rec")
  if M.exists(rec) and not M.exists(M.data_dir("bin/roar-rec")) then os.rename(rec, M.data_dir("bin/roar-rec")) end
end

-- Size of a file in bytes, 0 if it isn't there.
function M.size(path)
  local f = io.open(path, "rb")
  if not f then return 0 end
  local n = f:seek("end") or 0
  f:close()
  return n
end

-- Config has no timers, so waiting is a `sleep`.
function M.pause(seconds)
  local argv = { "sleep", tostring(seconds) }
  if M.windows then
    argv = { "powershell", "-NoProfile", "-Command", "Start-Sleep -Milliseconds " .. math.floor(seconds * 1000) }
  end
  rex.exec(argv, { stdout = false, stderr = false, timeout = seconds + 5 })
end

-- Is something still writing this file? Only costs time when it exists.
function M.growing(path)
  local before = M.size(path)
  if before == 0 then return false end
  M.pause(0.3)
  return M.size(path) > before
end

-- What Roar decided and why, for troubleshooting: in Rex's log, and in
-- <state>/log, which starts over when it gets long. Never what was said or
-- read.
function M.log(level, text)
  rex.log(level, "Roar: " .. text)
  local path = M.state_dir() .. "/log"
  local f = io.open(path, M.size(path) > 65536 and "wb" or "ab")
  if not f then return end
  f:write(os.date("%Y-%m-%d %H:%M:%S"), " ", level, " ", text, "\n")
  f:close()
end

-- The folder with Roar's files, this one's.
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
    candidates[#candidates + 1] = M.home() .. "/Library/Application Support/com.superlogical.rex"
      .. "/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex"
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

-- Run one of the scripts of main.lua in the background, with these flags and arguments. It keeps
-- running after the action that started it returns.
function M.spawn(script, ...)
  local argv = { M.rex_bin(), "do", M.root() .. "/main.lua", ... }
  argv[#argv + 1] = "script=" .. script
  -- What it prints would go to whoever started it. If that's another script and it's over by
  -- then, the first line printed ends this one too, and each log line is printed.
  if not M.windows then
    argv = { "/bin/sh", "-c", 'exec "$@" >/dev/null 2>&1', "sh", unpack(argv) }
  end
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

-- Call a method on a terminal pane. Naming the pane's session lets this
-- reach panes in any session; a background script must attach to the
-- session before it may, so on that error attach once and retry.
local TERMINAL = "com.superlogical.terminal"
function M.block_call(method, block_id, session_id, args)
  args = args or {}
  if block_id then args.block_id = block_id end
  if session_id then args.session_id = session_id end
  local r, err = rex.block.call(TERMINAL, method, args)
  if not r and session_id and tostring(err):find("not attached", 1, true) then
    rex.call("session.attach", { session_id = session_id })
    r, err = rex.block.call(TERMINAL, method, args)
  end
  return r, err
end

-- What a pane's program says it's doing, through Rex's program status protocol
-- (OSC 7501): { state =, kind =, msg =, app = }, or nil when it doesn't say. With
-- several records, such as a task's, it's the one that matters most. "blocked" means
-- it waits for you, with kind "permission", "question" or "auth", and msg asks.
local URGENT = { blocked = 1, working = 2, error = 3, done = 4 }
function M.doing(block, session)
  local r = M.block_call("program_status", block, session)
  local most
  for _, record in ipairs((r and r.records) or {}) do
    if not most or (URGENT[record.state] or 5) < (URGENT[most.state] or 5) then most = record end
  end
  return most
end

-- Is there a menu in the way, so that Return would pick from it rather than send?
-- Claude Code asks its questions with one too; elsewhere they want to be typed.
function M.menu(doing)
  return doing ~= nil and doing.state == "blocked" and not (doing.kind == "question" and doing.app ~= "claude-code")
end

-- Put text into a pane as a paste, then press Return if `send`, in one
-- write so nothing lands between them. A Rex without the input method gets
-- it typed instead.
function M.type_into(block, session, text, send)
  local doing = M.doing(block, session)
  if M.menu(doing) then return false, "It waits for your answer in Rex" .. (doing.msg and (": " .. doing.msg) or "") end
  local parts = { { paste = text } }
  if send then parts[2] = { key = "enter" } end
  local r, err = M.block_call("input", block, session, { parts = parts })
  if not r then
    r, err = M.block_call("write", block, session, { data = text .. (send and "\r" or "") })
  end
  return r ~= nil, err
end

-- What's known of your devices, by their name in Rex, in <state>/devices.json:
--   speaker    "yes": it has played Rex Speaker; "no": it was asked to, and doesn't
--   mic        "yes": it has been Rex Microphone
--   way        what connects it to those again, and
--   failed     how often each way didn't; see join.lua
--   keyboard   "yes": you want its keyboard to stay closed in the voice pane; "no": you don't
local function devices() return M.read_json(M.state_dir() .. "/devices.json") or {} end
function M.device(name) return devices()[name or ""] or {} end
function M.note_device(name, what)
  if not name or name == "" then return end
  local all = devices()
  local one, news = all[name] or {}, false
  for k, v in pairs(what) do news, one[k] = news or one[k] ~= v, v end
  if not news then return end
  all[name] = one
  M.swap_json(M.state_dir() .. "/devices.json", all)
end

-- Every pane of every session: { block =, session =, place = the session's name, label =,
-- terminal = whether it's one }.
function M.all_panes()
  local out = {}
  local r = rex.call("session.list", {})
  for _, s in ipairs((r and r.sessions) or {}) do
    local blocks = rex.call("session.list_blocks", { session_id = s.session_id })
    if not blocks then
      rex.call("session.attach", { session_id = s.session_id })
      blocks = rex.call("session.list_blocks", { session_id = s.session_id })
    end
    for _, b in ipairs((blocks and blocks.blocks) or {}) do
      out[#out + 1] = { block = b.block_id, session = s.session_id, place = s.label or "", label = b.label,
        terminal = tostring(b.flavor):sub(1, #TERMINAL) == TERMINAL }
    end
  end
  return out
end

-- The session a pane belongs to.
function M.session_of(block_id)
  for _, p in ipairs(M.all_panes()) do
    if p.block == block_id then return p.session end
  end
  return nil
end

-- Every action of Rex's is in the command palette, so there are only these, and roar_more runs
-- the others, by the name in `run` (see actions/init.lua). This is an action to be run by
-- its own name, with its arguments: gives the ones to run it with.
M.ACTIONS = { roar = true, roar_read = true, roar_talk = true, roar_more = true }
function M.order(name, args)
  if M.ACTIONS[name] then return name, args end
  local with = { run = name }
  for k, v in pairs(args or {}) do with[k] = v end
  return "roar_more", with
end

-- What a pane is called. Claude Code's title starts with a spinner.
function M.title(block_id, session_id)
  local t = M.block_call("title", block_id, session_id) or {}
  return ((t.title or ""):gsub("^[^%w%p%s]+%s+", ""))
end

-- For how many seconds nobody has touched this Mac. With `done` it's told that a bit later;
-- without, this waits for it, and gives nil where it isn't known.
function M.idle(done)
  local argv = { "sh", "-c", "PATH=$PATH:/usr/sbin exec ioreg -c IOHIDSystem -d 4 -r -k HIDIdleTime" }
  local function seconds(out)
    local ns = out:match('"HIDIdleTime" = (%d+)%D')
    return ns and math.floor(tonumber(ns) / 1e9)
  end
  if not done then
    local r = M.mac and rex.exec(argv, { stderr = false, timeout = 3 })
    return r and seconds(r.stdout or "") or nil
  end
  local out = ""
  rex.exec.start(argv, { detach = true, stderr = false, stdout = function(chunk)
    out = out .. chunk
    local n = done and seconds(out)
    if n then done(n); done = nil end
  end })
end

-- The pictures of the chats in the voice pane: an emoji, or the name of one of Apple's SF
-- Symbols. icons.json has those chosen in the pane, `own`, for a pane and for its name, so it
-- outlives both a new name and a new pane; and those from setup{}, by name.
function M.icons()
  local t = M.read_json(M.state_dir() .. "/icons.json") or {}
  local own, setup = t.own or {}, t.setup or {}
  return function(block, title)
    local icon = own[block or ""] or own["name " .. (title or "")] or setup[title or ""]
    return icon ~= "" and icon or nil
  end
end
function M.set_icon(block, title, icon)
  local path = M.state_dir() .. "/icons.json"
  local t = M.read_json(path) or {}
  t.own = t.own or {}
  t.own[block], t.own["name " .. title] = icon, icon -- "" is its letter, whatever setup{} says
  M.swap_json(path, t)
end
function M.setup_icons(icons)
  local path = M.state_dir() .. "/icons.json"
  local t = M.read_json(path) or {}
  if next(icons or {}) == nil and next(t.setup or {}) == nil then return end
  t.setup = icons or {}
  M.swap_json(path, t)
end

-- The full path of a program: Roar's own bin folder first, then PATH,
-- then where Homebrew and user installs put things, since the server's PATH
-- is often bare. nil if it isn't anywhere.
function M.which(name)
  if M.windows then return M.has(name) and name or nil end
  local own = M.data_dir("bin") .. "/" .. name
  if exists(own) then return own end
  local r = rex.exec({ "sh", "-c", 'command -v "$1"', "sh", name }, { stderr = false })
  local path = r and r.ok and (r.stdout or ""):match("^%s*(/%S.-)%s*$")
  if path then return path end
  for _, dir in ipairs({ "/opt/homebrew/bin", "/usr/local/bin", M.home() .. "/.local/bin" }) do
    if exists(dir .. "/" .. name) then return dir .. "/" .. name end
  end
  return nil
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
