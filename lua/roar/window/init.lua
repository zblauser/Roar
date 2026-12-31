-- The window: a page to read, hear and answer an agent in, on your phone or beside Rex.
--
-- A plugin runs on the server's computer, and a phone can't hear that. But when Rex on a phone
-- opens a localhost link, it connects to that port on the server by itself and shows the page in
-- a browser inside the app. So Roar serves one, from page/, which plays the readings and has the
-- buttons. It's a player of the queue, like speech/player.lua, and follows the same files, so
-- every action and key works on it too.
--
-- This is how the actions find the page. server.lua, run in the background, is what answers it.
-- In <state>/page/:
--   secret        starts every address, so that nothing else on this computer or in its browsers
--                 can ask for what's being read
--   port          the port of last time, so that a page left open finds us again
--   turn          the newest server's name; an older one that sees it stops
--   status.json   how it's going, once a second; see status()
--   pane.json     the pane the page is for: { block =, session = }
--   theme.json    the colors it wears; see theme.lua
--   phones.json   the devices that turned out to be iPhones, by their name in Rex
--   asked.json    when each device was told to open the page
--   clips/        the sections as audio files, in pieces where the voice takes its time
--   pictures/     those of the conversation, ready to be shown
--   uploads/      pictures you've sent from there, and from the voice pane

local util = require("roar.util")

local M = {}

function M.path(file) return util.state_dir("page") .. "/" .. file end
local path = M.path

local tidied

-- The folder for the pictures you send. They may still be of use to the agent for a while.
function M.uploads()
  local folder = util.mkdir(path("uploads"))
  if not tidied then
    tidied = true
    M.tidy(folder, 30)
  end
  return folder
end

-- Take out the files that are older than so many days.
function M.tidy(folder, days)
  rex.exec({ "find", folder, "-type", "f", "-mtime", "+" .. days, "-delete" }, { stdout = false, stderr = false })
end

function M.perl()
  return util.exists("/usr/bin/perl") and "/usr/bin/perl" or util.which("perl")
end

-- Why the page can't work here, or nil if it can. `engine` is the speech engine.
function M.missing(engine)
  if util.windows then return "It needs a server on macOS or Linux" end
  if not M.perl() then return "It needs Perl on the server" end
  if engine and not engine.to_file then return engine.name .. " can't make audio files" end
  return nil
end

-- The server ------------------------------------------------------------------------

M.HELD_UP = 15 -- seconds: a computer with a lot to do holds the server up for that long at most

-- The page's server, if it's running:
--   url      the page's address
--   open     the devices it's open on, by their name in Rex: { hidden = it's in the background,
--            ready =, asks = how many times it has asked for something }
--   ready    true when the one that speaks has been tapped: browsers let a page make sound only
--            after that
--   late     it's running, but hasn't got round to anything for some seconds
function M.status()
  local st = util.read_json(path("status.json"))
  local ago = type(st) == "table" and st.beat and os.time() - st.beat
  if not ago or ago > M.HELD_UP or st.version ~= util.VERSION then return nil end
  st.open, st.late = st.open or {}, ago > 2
  return st
end

-- Start it unless it's running; `claude_dir` is the setting. Returns its status, or nil and why not.
function M.serve(claude_dir)
  local st = M.status()
  if st then return st end
  local turn = os.time() .. "-" .. math.random(1e9)
  util.write(path("turn"), turn)
  local h, err = util.spawn("window", "--all", "turn=" .. turn, claude_dir and ("claude_dir=" .. claude_dir) or nil)
  if not h then return nil, err end
  for _ = 1, 60 do
    util.pause(0.1)
    st = M.status()
    if st then return st end
  end
  return nil, "the page's server didn't start"
end

-- Which pane the page is for: the one last read or talked to from a phone.
function M.show(block, session)
  if block then util.write_json(path("pane.json"), { block = block, session = session }) end
end

-- The page on a device --------------------------------------------------------------

-- What status() has on the page on this device; nil when none is open.
function M.on(device) return ((M.status() or {}).open or {})[device] end

-- Is it open where someone can see it, on this device or on any?
function M.in_view(device)
  for on, page in pairs((M.status() or {}).open or {}) do
    if (device == nil or on == device) and not page.hidden then return true end
  end
  return false
end

-- Does the page on this device hear what it's told? It may have been closed a moment ago, or
-- sleep in the background, so see if it asks for more after what's new was put there. `before` is
-- what on() said before that. While the server is held up there's no telling, so that time
-- doesn't count.
function M.answers(device, before)
  if not before or (before.hidden and not before.ready) then return false end
  local tries = 10
  for _ = 1, 60 do
    local st = M.status()
    local now = st and st.open[device]
    if not now then return false end
    if now.asks ~= before.asks then return true end
    if not st.late then tries = tries - 1 end
    if tries == 0 then return false end
    util.pause(0.15)
  end
  return false
end

-- Is this device an iPhone? Rex doesn't tell it from an iPad, and people give theirs names. The
-- page's browser says so, the first time it's there.
function M.is_iphone(device)
  return device:find("iPhone", 1, true) ~= nil or (util.read_json(path("phones.json")) or {})[device] == true
end

function M.note_iphone(device)
  if M.is_iphone(device) then return end
  local phones = util.read_json(path("phones.json")) or {}
  phones[device] = true
  util.write_json(path("phones.json"), phones)
end

-- Addresses -------------------------------------------------------------------------

local function escape(s)
  return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

-- The page's address for a device, named as Rex names it. With `talk` it starts listening right
-- away. With `door` it goes through door.html first, and "again" when that didn't work the last time.
function M.url(st, device, talk, door)
  local url = st.url .. "?on=" .. escape(device or "")
  if talk then url = url .. "&talk=1" end
  if door then url = url .. "&door=" .. (door == "again" and 2 or 1) end
  return url
end

-- Text in a terminal that opens an address when it's tapped.
function M.link(url, text) return "\27]8;;" .. url .. "\27\\" .. text .. "\27]8;;\27\\" end

-- What a tab with nothing but such a link runs. It closes once a page is open.
function M.link_command(url)
  local text = "\r\n\r\n  Rex didn't open the page here by itself.\r\n\r\n  "
    .. M.link(url, "\27[48;5;73;38;5;16m\27[1m  ▶ Tap here to listen  \27[0m") .. "\r\n"
  local script = 'printf %s "$1"; n=0; '
    .. 'while [ $n -lt 300 ] && ! grep -q "\\"open\\"" "$2"; do sleep 1; n=$((n+1)); done'
  return { "sh", "-c", script, "sh", text, path("status.json") }
end

-- Was this device told to open the page a while ago, and never did? Then it takes a link to
-- tap. Remembers this time for the next.
function M.asked(device)
  local before = util.read_json(path("asked.json")) or {}
  local ago = os.time() - (before[device] or 0)
  before[device] = os.time()
  util.write_json(path("asked.json"), before)
  return ago > 8 and ago < 3600
end

-- Is it about to? It was told to a moment ago.
function M.opening(device)
  local at = (util.read_json(path("asked.json")) or {})[device]
  return at ~= nil and os.time() - at <= 8
end

-- It has opened it.
function M.opened(device)
  local before = util.read_json(path("asked.json")) or {}
  if not before[device] then return end
  before[device] = nil
  util.write_json(path("asked.json"), before)
end

return M
