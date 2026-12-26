-- rex-voice/page.lua: a window of its own, to read, hear and answer an agent in, on
-- your phone or beside Rex.
--
-- A plugin runs on the server's computer, and a phone can't hear that. But when
-- Rex on a phone opens a localhost link, it connects to that port on the server
-- by itself and shows the page in a browser inside the app. So rex-voice serves
-- one: page.html, which plays the readings and has the buttons.
--
-- The page is a player of the queue, like player.lua, and follows the same files
-- (see queue.lua), so every action and key works on it too.
--
-- As a module this is how the actions find the page. As a script, run in the
-- background with `rex do page.lua`, it's what answers it; http.pl is the web
-- server. In <state>/page/:
--   secret        starts every address, so that nothing else on this computer or
--                 in its browsers can ask for what's being read
--   port          the port of last time, so that a page left open finds us again
--   turn          the newest server's name; an older one that sees it stops
--   status.json   how it's going, once a second; see status()
--   pane.json     the pane the page is for: { block =, session = }
--   theme.json    the colors it wears; see theme()
--   phones.json   the devices that turned out to be iPhones, by their name in Rex
--   clips/        the sections as audio files

local name = ...
local module = type(name) == "string" and name:match("^(.*)%.[^.]+$") or nil
if type(name) ~= "string" then -- run as a script
  local root = debug.getinfo(1, "S").source:gsub("^@", ""):match("^(.*)[/\\][^/\\]+$") or "."
  package.path = root .. "/?.lua;" .. package.path
end
local function need(n) return require(module and (module .. "." .. n) or n) end
local util = need("util")

local M = {}

local function path(file) return util.state_dir("page") .. "/" .. file end

local function perl()
  return util.exists("/usr/bin/perl") and "/usr/bin/perl" or util.which("perl")
end

-- Why the page can't work here, or nil if it can. `engine` is the speech engine.
function M.missing(engine)
  if util.windows then return "It needs a server on macOS or Linux" end
  if not perl() then return "It needs Perl on the server" end
  if engine and not engine.to_file then return engine.name .. " can't make audio files" end
  return nil
end

-- The server of the page, if it's running:
--   url      the page's address
--   open     the devices it's open on, by their name in Rex: { hidden = it's in the
--            background, ready =, asks = how many times it has asked for something }
--   ready    true when the one that speaks has been tapped: browsers let a page
--            make sound only after that
--   late     it's running, but hasn't got round to anything for some seconds: a computer
--            with a lot to do holds it up now and then
M.HELD_UP = 15 -- seconds after which it's not that
function M.status()
  local st = util.read_json(path("status.json"))
  local ago = type(st) == "table" and st.beat and os.time() - st.beat
  if not ago or ago > M.HELD_UP or st.version ~= util.VERSION then return nil end
  st.open, st.late = st.open or {}, ago > 2
  return st
end

-- Is the page open where someone can see it, on this device or on any?
function M.in_view(device)
  for on, page in pairs((M.status() or {}).open or {}) do
    if (device == nil or on == device) and not page.hidden then return true end
  end
  return false
end

-- What status() has on the page on this device; nil when none is open.
function M.on(device) return ((M.status() or {}).open or {})[device] end

-- Does the page on this device hear what it's told? It may have been closed a moment ago,
-- or sleep in the background, so see if it asks for more after what's new was put there.
-- `before` is what on() said before that. While the server is held up there's no telling,
-- so that time doesn't count.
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

-- Which pane the page is for: the one last read or talked to from a phone.
function M.show(block, session)
  if block then util.write_json(path("pane.json"), { block = block, session = session }) end
end

-- Start the server unless it's running; `claude_dir` is the setting. Returns its status,
-- or nil and why not.
function M.serve(claude_dir)
  local st = M.status()
  if st then return st end
  local turn = os.time() .. "-" .. math.random(1e9)
  util.write(path("turn"), turn)
  local h, err = util.spawn("page.lua", "--all", "page=" .. turn, claude_dir and ("claude_dir=" .. claude_dir) or nil)
  if not h then return nil, err end
  for _ = 1, 60 do
    util.pause(0.1)
    st = M.status()
    if st then return st end
  end
  return nil, "the page's server didn't start"
end

local function escape(s)
  return (s:gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function unescape(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- The page's address for a device, named as Rex names it. With `talk` it starts
-- listening right away, with `door` it goes through that first; see DOOR.
function M.url(st, device, talk, door)
  return st.url .. "?on=" .. escape(device or "") .. (talk and "&talk=1" or "") .. (door and "&door=1" or "")
end

-- Is this device an iPhone? Rex doesn't tell it from an iPad, and people give theirs
-- names. The page's browser says so, the first time it's there.
function M.phone(device)
  return device:find("iPhone", 1, true) ~= nil or (util.read_json(path("phones.json")) or {})[device] == true
end

-- How bright a color is to the eye, from 0 to 1, and how well two of them stand apart,
-- from 1 to 21, as the web's accessibility rules count it.
local function bright(hex)
  local sum = 0
  for i, share in ipairs({ 0.2126, 0.7152, 0.0722 }) do
    local v = tonumber(hex:sub(2 * i - 1, 2 * i), 16) / 255
    sum = sum + share * (v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4)
  end
  return sum
end
local function contrast(a, b)
  a, b = bright(a), bright(b)
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05)
end

-- The page wears your Rex theme. Rex gives it to every terminal, and a pane's contents
-- come with its palette: 0 to 15 are the theme's colors, 16 is its background and 231
-- its text. With "Use extended theme palette" off, those two are xterm's own black and
-- white whatever the theme is; then this is false, and the page keeps its own colors. It's
-- nil when there's nothing to tell it by. `at` has the numbers of the colors it picked.
function M.theme(contents)
  local c = {}
  for i, r, g, b in (contents or ""):gmatch("\27%]4;(%d+);rgb:(%x%x)%x*/(%x%x)%x*/(%x%x)") do c[tonumber(i)] = r .. g .. b end
  if not (c[15] and c[16] and c[231]) then return nil end
  if c[17] == "00005f" then return false end
  local function pick(...)
    for _, i in ipairs({ ... }) do
      if contrast(c[i], c[16]) >= 3 then return i end
    end
    return 231
  end
  local at = { blue = pick(4, 12, 6, 14), red = pick(1, 9), yellow = pick(3, 11) }
  local t = { light = bright(c[16]) > bright(c[231]), back = c[16], text = c[231], at = at,
    blue = c[at.blue], red = c[at.red], yellow = c[at.yellow] }
  t.on_blue = contrast("ffffff", t.blue) >= 3 and "ffffff" or t.light and t.text or t.back
  return t
end

-- Themes as the page's style. Devices may use different ones, so there's one for light
-- and one for dark, and the page goes by which of the two its device is in.
function M.style(themes)
  local out = ""
  for _, scheme in ipairs({ "dark", "light" }) do
    local t = themes[scheme]
    if t then
      out = out .. string.format("@media (prefers-color-scheme: %s) { :root { --back: #%s; --text: #%s; --blue: #%s; --on-blue: #%s; --red: #%s; --yellow: #%s } }\n",
        scheme, t.back, t.text, t.blue, t.on_blue, t.red, t.yellow)
    end
  end
  return out
end

-- Rex's own icon, for a phone's lock screen. The logo is Superlogical's, so it isn't in
-- this repo: it comes from the Rex on this Mac. A server on Linux has none.
local function rex_icon()
  if not util.mac then return nil end
  local set = path("rex.iconset")
  for _, from in ipairs({ { "/Applications/Rex.app/Contents/Resources/Assets.car", "App Icon" },
      { (util.rex_bin():gsub("/MacOS/rex$", "/Resources/App Icon.icns")) } }) do
    if util.exists(from[1]) then
      rex.exec({ "iconutil", "-c", "iconset", "-o", set, from[1], from[2] }, { stdout = false, stderr = false })
    end
    for _, size in ipairs({ "512x512", "128x128@2x" }) do
      if util.exists(set .. "/icon_" .. size .. ".png") then return set .. "/icon_" .. size .. ".png" end
    end
  end
end

-- Text in a terminal that opens an address when it's tapped.
function M.link(url, text) return "\27]8;;" .. url .. "\27\\" .. text .. "\27]8;;\27\\" end

-- Was this device told to open the page a while ago, and never did? Then it takes
-- a link to tap. Remembers this time for the next.
function M.asked(device)
  local before = util.read_json(path("asked.json")) or {}
  local ago = os.time() - (before[device] or 0)
  before[device] = os.time()
  util.write_json(path("asked.json"), before)
  return ago > 8 and ago < 3600
end

function M.answered(device)
  local before = util.read_json(path("asked.json")) or {}
  if not before[device] then return end
  before[device] = nil
  util.write_json(path("asked.json"), before)
end

-- What a tab with nothing but that link runs. It closes once a page is open.
function M.link_command(url)
  local text = "\r\n\r\n  Rex didn't open the page here by itself.\r\n\r\n  "
    .. M.link(url, "\27[48;5;73;38;5;16m\27[1m  \226\150\182 Tap here to listen  \27[0m") .. "\r\n"
  return { "sh", "-c", 'printf %s "$1"; n=0; while [ $n -lt 300 ] && ! grep -q "\"open\"" "$2"; do sleep 1; n=$((n+1)); done',
    "sh", text, path("status.json") }
end

-- The server -----------------------------------------------------------------------

-- Over the page an iPhone writes the host of its address. "localhost" says little there,
-- so the way in tries a name of its own under it. Since version 26 iOS knows by itself
-- that this is the same device; before, it would ask the network, which could send it
-- anywhere. So it's only for those, and only when what's there knocks back the way this
-- server does, by a picture of the size agreed on. Else it's localhost after all.
local DOOR = [[<!doctype html>
<meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="dark light">
<title>rex-voice</title>
<style>/*theme*/ body { background: var(--back) }</style>
<script>
const sign = [/*sign*/], plain = new URL(location), knock = new Image()
plain.searchParams.delete("door")
const named = new URL(plain)
named.hostname = "rex-voice.localhost"
let gone = false
const go = to => { if (!gone) { gone = true; location.replace(to) } }
knock.onload = () => go(knock.naturalWidth === sign[0] && knock.naturalHeight === sign[1] ? named : plain)
knock.onerror = () => go(plain)
if ((/Version\/(\d+)/.exec(navigator.userAgent) || [])[1] >= 26) knock.src = new URL("knock", named)
else go(plain)
setTimeout(go, 1000, plain)
</script>]]

M.PATIENCE = 900 -- seconds it stays when no page is open
local AT_ONCE = 2  -- sections being made side by side: most of the time goes into starting the voice

local TYPES = { m4a = "audio/mp4", wav = "audio/wav" }

local function random_name()
  local f = io.open("/dev/urandom", "rb")
  local bytes = f and f:read(16)
  if f then f:close() end
  if not bytes or #bytes < 16 then return nil end
  return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

local function run(turn)
  local queue, indicator, talk, agents = need("queue"), need("indicator"), need("talk"), need("agents")
  local d = queue.dir()
  local clips = util.mkdir(path("clips"))
  local html = util.read(util.root() .. "/page.html") or "rex-voice is missing page.html"
  local secret = util.read(path("secret"))
  if not secret or not secret:find("^%x+$") or #secret < 32 then
    secret = random_name()
    if not secret then return util.log("warn", "page: no random numbers for its address") end
    util.write(path("secret"), secret)
    rex.exec({ "chmod", "600", path("secret") })
  end

  local web, port
  local pages = {}        -- the open ones, by the name each gives itself:
                          -- { seen =, on = device, ready =, hidden =, asks =, sounding = }
  local main              -- the one that speaks: the last one opened or tapped
  local polls = {}        -- questions for news, waiting for some: [id] = { page =, since =, reading =, count = }
  local away              -- a page that went while it was reading, in case it's back
  local icon              -- the file with Rex's, once it was asked for; false when there's none
  local sign = { 1, 1 }   -- how the last one at the door knows this server; see DOOR
  local closed = {}       -- the ones that were closed; something they sent before may come in after
  local empty = os.time() -- since when no page is open

  local function send(id, status, kind, body) web:write(id .. " " .. status .. " " .. kind .. " " .. #body .. "\n" .. body) end
  local function json(id, value) send(id, 200, "application/json", rex.json.encode(value)) end

  -- The clips: each section as an audio file, the whole reading ahead of time. A phone
  -- in a pocket is soon out of reach, since Rex on it goes to sleep, and what the page
  -- has by then it plays to the end.

  local reading, gen, pos, count, play = "", 0, 1, 0, false
  local jobs = {}         -- the ones being made: { proc =, i =, part =, file =, reading = }
  local todo = {}         -- the sections to make next
  local got = {}          -- [section] = true when it's made or about to be
  local waiting = {}      -- [section] = the requests for it

  local function kind() return (util.read_json(d .. "/speak.json") or {}).ext or "wav" end
  local function clip(i) return clips .. "/" .. reading .. "-" .. i .. "." .. kind() end

  -- `failure` is what to say when there's none, as an error of ours unless `gone`:
  -- then it isn't being read any more.
  local function serve_clip(i, failure, gone)
    for _, id in ipairs(waiting[i] or {}) do
      if failure then
        send(id, gone and 404 or 500, "text/plain", failure)
      else
        web:write(id .. " 200 " .. (TYPES[kind()] or "audio/wav") .. " @" .. clip(i) .. "\n")
      end
    end
    waiting[i] = nil
  end

  -- Make section i, before or after what else is to be made.
  local function want(i, first)
    if i < 1 or i > count or (got[i] and not first) or util.exists(clip(i)) then return end
    for n = 1, AT_ONCE do
      if jobs[n] and jobs[n].i == i then return end
    end
    for k, have in ipairs(todo) do
      if have == i then table.remove(todo, k); break end
    end
    table.insert(todo, first and 1 or #todo + 1, i)
    got[i] = true
  end

  -- What a job that's over has made.
  local function finished(job)
    local r = job.proc:wait() or {}
    if job.reading ~= reading then
      os.remove(job.part)
    elseif r.ok and util.size(job.part) > 0 then
      os.rename(job.part, job.file)
      serve_clip(job.i)
    elseif not util.exists(queue.section_path(d, job.i)) then
      serve_clip(job.i, "Something else is being read", true)
    else
      util.log("warn", "page: couldn't make section " .. job.i .. ": " .. tostring((r.stderr or ""):match("([^\n]+)%s*$") or r.code))
      serve_clip(job.i, "The speech engine failed")
    end
  end

  -- Start on section i as job n, unless there's no need or no way.
  local function make(n, i)
    local spec, argv = util.read_json(d .. "/speak.json") or {}, {}
    local ext = spec.ext or "wav"
    local part = clips .. "/making" .. n .. "." .. ext
    for k, v in ipairs(spec.page and spec.argv or {}) do
      argv[k] = v == "{file}" and queue.section_path(d, i) or v == "{out}." .. ext and part or v
    end
    -- One that's there already, from clips.lua, only has to be made smaller.
    local ready = spec.clips and ext == "m4a" and need("clips").file(util.read(queue.section_path(d, i)) or "", spec.clips)
    if ready then argv = { "afconvert", "-f", "m4af", "-d", "aac", "-b", "32000", ready, part } end
    if not argv[1] or util.exists(clip(i)) then
      return serve_clip(i, not argv[1] and "It's being read elsewhere" or nil, true)
    end
    -- Rex stops what a callback started when it returns, unless it's detached.
    local proc = rex.exec.start(argv, { detach = true, stdout = false })
    if not proc then return serve_clip(i, "The speech engine didn't start") end
    jobs[n] = { proc = proc, i = i, part = part, file = clip(i), reading = reading }
  end

  local function work()
    for n = 1, AT_ONCE do
      local job = jobs[n]
      if job and not job.proc:running() then
        jobs[n] = nil
        finished(job)
      end
      while not jobs[n] and #todo > 0 do make(n, table.remove(todo, 1)) end
    end
  end

  local function delete_clips()
    for n = 1, AT_ONCE do
      if jobs[n] then jobs[n].proc:kill() end
    end
    todo, got = {}, {}
    rex.exec({ "find", clips, "-type", "f", "-delete" }, { stdout = false, stderr = false })
  end

  local function new_reading(now)
    delete_clips()
    for i in pairs(waiting) do serve_clip(i, "Something else is being read", true) end
    reading = now
  end

  -- What the page should know --------------------------------------------------------

  local pane, pane_seen, pane_json = {}, 0, nil
  local auto = false
  local themes = util.read_json(path("theme.json")) or {}
  local style = M.style(themes)

  local function look_at_theme()
    local r = util.block_call("format", pane.block, pane.session, { format = "vt", extra_palette = true,
      area = { from = "cursor", to = "cursor" } })
    local t = M.theme(r and r.content)
    if not t then return end
    themes[t.light and "light" or "dark"] = t
    local now = M.style(themes)
    if now ~= style then style = now; util.write_json(path("theme.json"), themes) end
  end

  -- The program in the pane, as agents.doing has it. Rex tells when that changes.
  local doing, asked = nil, 0
  local fresh = false -- it has a new reply, which waits because you're in the middle of something
  local others = {}   -- [another pane] = "done" or "blocked", since you last saw the list

  local function action(what, more)
    local args = { block = pane.block, session = pane.session, page = true }
    for k, v in pairs(more or {}) do args[k] = v end
    local r, err = rex.invoke(util.order(what, args))
    return r or { ok = false, error = tostring(err) }
  end

  -- With auto-read on, the watcher reads what's new. Without, it's put in view.
  local function get_ready() fresh = not auto and action("voice_read", { ready = true }).busy == true end

  local function look_at_program()
    local was = (doing or {}).state
    doing, asked = pane.block and agents.doing(pane.block, pane.session, rex.args) or nil, os.time()
    if was == "working" and (doing or {}).state ~= was then rex.after(1, get_ready) end -- once it's written down
  end

  local function look_at_pane()
    local now = util.read(path("pane.json")) or ""
    if now == pane_json and os.time() - pane_seen < 15 then return end
    if now ~= pane_json then doing, fresh = nil, false end
    pane_json, pane_seen = now, os.time()
    local p = rex.json.decode(now) or {}
    pane = { block = p.block, session = p.session, title = "" }
    if not pane.block then return end
    others[pane.block] = nil
    pane.title = agents.title(pane.block, pane.session)
    look_at_program()
    look_at_theme()
  end

  rex.on("terminal.program_status_changed", function(_, ev)
    if ev.block_id == pane.block then return look_at_program() end
    local state = (ev.record or {}).state
    others[ev.block_id] = (state == "done" or state == "blocked") and state or nil
  end)
  rex.on("terminal.program_status_removed", function(_, ev)
    others[ev.block_id] = nil
    if ev.block_id == pane.block then look_at_program() end
  end)
  rex.on("block_closed", function(_, ev) others[ev.block_id] = nil end)

  -- The Talk that's going on, or the last one for a moment, as the page shows it.
  local function talking()
    local t = talk.status()
    return t and { id = t.id, block = t.block, state = t.state, busy = t.busy, code = t.code, error = t.why or t.error, sent = t.sent,
      kept = t.kept, seconds = math.floor(t.seconds or 0), meter = t.meter, text = t.text } or nil
  end

  -- The pane that's being read may be another one than the page is for: auto-read reads
  -- any. This is its name.
  local from = {}
  local function look_at_reading()
    if from.reading == reading and os.time() - from.seen < 15 then return end
    local st = queue.status(0)
    from = { reading = reading, seen = os.time(), block = st.block, session = st.session,
      title = st.block and agents.title(st.block, st.session) or "", prompt = util.read(d .. "/prompt") }
  end

  -- Look at the files. Returns true when there's news. The version goes up with it,
  -- also from one server to the next.
  local version, shown, counted = os.time() * 10, nil, 0
  local place = {} -- how far into a section to begin, when it was left in the middle of that
  local elsewhere
  local function look()
    look_at_pane()
    local now, busy = queue.reading()
    if busy then return false end -- it's just being replaced
    now = now or ""
    local g = queue.gen(d)
    if now ~= reading then new_reading(now); counted, fresh = 0, false end
    if g ~= gen or counted ~= os.time() then count, counted = queue.count(d), os.time() end
    gen = g
    pos = tonumber(util.read(d .. "/pos") or "") or 1
    play = tonumber(util.read(d .. "/page") or "") == gen and pos <= count
    if play and place.gen ~= gen then place = { gen = gen, pos = pos, at = queue.place(pos) } end
    if place.pos ~= pos then place.at = nil end
    look_at_reading()
    if main and not play then pages[main].sounding = nil end
    local there = queue.playing() and not play
    local blocks = (util.read_json(util.state_dir() .. "/auto.json") or {}).blocks or {}
    auto = pane.block ~= nil and blocks[pane.block] ~= nil
    if play then
      for i = pos, count do want(i) end
    end
    elsewhere = nil
    for _, state in pairs(others) do elsewhere = elsewhere ~= "blocked" and state or elsewhere end
    local t, is = talking() or {}, doing or {}
    local all = table.concat({ reading, gen, pos, count, tostring(play), tostring(there), tostring(auto),
      main or "", tostring(main and pages[main].sounding), pane.block or "", pane.title or "", from.title or "", style,
      is.state or "", is.msg or "", tostring(fresh), elsewhere or "",
      t.id or "", t.state or "", t.seconds or "", t.meter or "", t.text or "" }, "\n")
    if all == shown then return false end
    version, shown = version + 1, all
    return true
  end

  local function news(p, knows)
    local turn = queue.status(0).turn or {}
    local n = { v = version, earlier = turn.earlier, later = turn.later, reading = reading, gen = gen, pos = pos, count = count, play = play, here = main == p,
      at = play and (place.at or 0) > 0 and place.at or nil,
      beside = main ~= nil and main ~= p and pages[main].on == pages[p].on, -- another page on the same device
      sounding = pages[p].sounding == true, there = queue.playing() and not play, auto = auto,
      pane = pane.title or "", block = pane.block, has_pane = pane.block ~= nil, talk = talking(),
      from = { block = from.block, title = from.title }, prompt = from.prompt, style = style,
      doing = (doing or {}).state, asks = util.menu(doing) and (doing.msg or "") or nil, fresh = fresh, elsewhere = elsewhere }
    if knows.reading ~= reading or knows.count ~= count then n.texts = queue.sections() end
    return n
  end

  local function tell()
    if not look() then return end
    for id, q in pairs(polls) do
      json(id, news(q.page, q))
      polls[id] = nil
    end
  end

  -- Pages come and go ----------------------------------------------------------------

  -- What status() tells the actions: written every second, and as soon as a page
  -- opens, closes, may make sound or asks for something.
  local reported
  local function report(due)
    if not port then return end
    local open, said = {}, {}
    for _, page in pairs(pages) do
      if page.on ~= "" then
        local o = open[page.on] or { hidden = true, ready = false, asks = 0 }
        open[page.on] = { hidden = o.hidden and page.hidden, ready = o.ready or page.ready, asks = o.asks + page.asks }
      end
    end
    for on, o in pairs(open) do
      said[#said + 1] = on .. tostring(o.hidden) .. tostring(o.ready) .. o.asks
    end
    table.sort(said)
    local ready = main ~= nil and pages[main].ready == true
    local all = table.concat(said, "\n") .. tostring(ready)
    if all == reported and not due then return end
    reported = all
    util.swap_json(path("status.json"), { beat = os.time(), version = util.VERSION,
      url = "http://localhost:" .. port .. "/" .. secret .. "/", open = next(open) and open or nil, ready = ready })
  end

  local function mark(p, sounding)
    pages[p].sounding = sounding or nil
    if sounding then
      util.write(d .. "/alive", gen .. " " .. os.time())
    else
      os.remove(d .. "/alive")
    end
  end

  -- The page to speak when the one that did is gone: one that may, rather than not,
  -- and the last one heard from.
  local function next_best()
    local best
    for p, page in pairs(pages) do
      local than = pages[best]
      if not than or (page.ready and not than.ready) or (page.ready == than.ready and page.seen > than.seen) then best = p end
    end
    return best
  end

  -- A page that's gone while it was to read leaves the reading paused.
  local function drop(p)
    pages[p] = nil
    for id, q in pairs(polls) do
      if q.page == p then polls[id] = nil end
    end
    if main ~= p then return end
    main = nil
    if play and queue.gen(d) == gen then
      util.write(d .. "/alive", gen .. " " .. os.time()) -- only what plays can be paused
      queue.pause()
      away = { page = p, gen = queue.gen(d) }
    end
    main = next_best()
  end

  local function device(p) return pages[p].on ~= "" and pages[p].on or "a device" end

  local function speak_on(p)
    if main ~= p and main then pages[main].sounding = nil end
    main = p
  end

  -- What was there to read counts as heard once you've answered it, or gone on to
  -- another pane.
  local function seen()
    local marker = from.block == pane.block and queue.unheard()
    if marker then agents.mark_heard(marker) end
  end

  -- What a page can ask for or tell.
  local orders = {}

  function orders.hello(p, o)
    local another = main ~= nil and main ~= p and pages[main].on == pages[p].on
    speak_on(p)
    M.answered(pages[p].on)
    if tostring(o.agent):find("(iPhone;", 1, true) and not M.phone(pages[p].on) then
      local phones = util.read_json(path("phones.json")) or {}
      phones[pages[p].on] = true
      util.write_json(path("phones.json"), phones)
    end
    util.log("info", "page: open on " .. device(p) .. (another and " as well" or "") .. ", at " .. tostring(o.host):sub(1, 40)
      .. ", " .. tostring(o.agent):sub(1, 160))
  end

  -- The page's reading section o.pos, or has stopped. Where to read is for Rex to
  -- say, except when the page went on by itself while it was out of reach.
  function orders.at(p, o)
    if o.reading ~= reading then return end
    local back = away and away.page == p and away.gen == queue.gen(d) and o.on
    away = nil
    if back then
      speak_on(p)
      queue.carry_on(o.pos)
      look()
    elseif o.meanwhile and main == p and play then
      util.write(d .. "/pos", tostring(o.pos))
      look()
    end
    if main ~= p or not play or o.pos ~= pos then return end
    mark(p, o.on)
    if o.on then indicator.show(d, "playing", pos, count) end
  end

  -- It has finished section o.pos, and goes on to the next by itself.
  function orders.ended(p, o)
    local mine = main == p or (away and away.page == p and away.gen == queue.gen(d))
    if not mine or o.reading ~= reading or not (o.pos == pos or (o.meanwhile and o.pos > pos)) then return end
    util.write(d .. "/pos", tostring(o.pos + 1))
    if o.pos + 1 > count then
      if main == p then mark(p, false) end
      indicator.clear(d)
    end
  end

  -- `again`: what this page was reading and paused, also when it was another pane's.
  function orders.play(p, o)
    speak_on(p)
    if queue.playing() and play then return end
    if o.again and queue.paused(from.block) then return action("voice_read", { block = from.block, session = from.session }) end
    return action("voice_read")
  end

  -- Where a page stopped, for if it goes on in the pane: a bit earlier than that.
  local function stopped(o, was)
    local at = o.pos == was and tonumber(o.at)
    if at and at > 1 then queue.keep_place(was, at - 1) end
  end

  function orders.pause(p, o)
    if play and not queue.playing() then mark(p, true) end -- it hadn't started yet
    local was = play and pos
    queue.pause()
    stopped(o, was)
    pages[p].sounding = nil
  end

  function orders.go(p, o)
    speak_on(p)
    return action("voice_sections", { section = tonumber(o.to) })
  end

  -- The reply before this one, or after it.
  function orders.turn(p, o)
    speak_on(p)
    return action(tonumber(o.step) == 1 and "voice_later" or "voice_earlier")
  end

  -- The new reply that waits.
  function orders.fresh(p)
    speak_on(p)
    queue.pause()
    return action("voice_read_reply")
  end

  -- The agents' panes, to pick another one from; and the one that was picked, which is
  -- read right away.
  function orders.panes()
    others = {}
    return action("voice_panes", { list = true })
  end
  function orders.pane(p, o)
    speak_on(p)
    if o.block ~= pane.block then seen() end
    return action("voice_panes", { pane = tostring(o.block), session = tostring(o.session) })
  end

  -- Go to the pane that's being read.
  function orders.follow() M.show(from.block, from.session) end

  function orders.here(p) speak_on(p) end
  -- It went to the background or came back. Each request says which.
  function orders.view(p, o)
    util.log("info", "page: " .. (pages[p].hidden and "in the background on " or "back in view on ") .. device(p)
      .. ", " .. tostring(o.sound):sub(1, 20))
  end

  -- Talk. The page records, and sends the sound to /mic as it goes.
  function orders.talk(p)
    speak_on(p)
    return action("voice_talk", { buttons = true })
  end
  function orders.send(_, o) talk.order("send", type(o.before) == "string" and o.before or nil) end
  function orders.keep() talk.order("keep") end
  function orders.cancel() talk.order("cancel") end

  -- What was typed on the page, for the pane it was typed for. When its answer got lost
  -- the page sends the same again, which isn't to be typed twice.
  local typed = {}
  function orders.words(_, o)
    if not pane.block or type(o.text) ~= "string" or not o.text:find("%S") then return end
    if o.block ~= pane.block then return { ok = false, error = "That's for another pane now" } end
    if typed.id ~= o.id then
      local ok, err = util.type_into(pane.block, pane.session, o.text, true)
      typed = { id = o.id, ok = ok, error = err }
      if ok then seen() end
    end
    return typed
  end

  function orders.auto() return action("voice_auto") end
  function orders.log(_, o) util.log("info", "page: " .. tostring(o.text):sub(1, 300)) end

  -- Requests ---------------------------------------------------------------------------

  local function ask(id, method, address, body)
    local file, query = address:match("^/([^?]*)%??(.*)$")
    local q = {}
    for k, v in (query or ""):gmatch("(%w+)=([^&]*)") do q[k] = unescape(v) end
    if file == "" then
      look_at_pane()
      local text = html
      if q.door then
        local a, b, c, d = (random_name() or ("0"):rep(32)):match("(%x%x)(%x%x)(%x%x)(%x%x)")
        sign = { 1 + tonumber(a .. b, 16) % 16000, 1 + tonumber(c .. d, 16) % 16000 }
        text = DOOR:gsub("/%*sign%*/", table.concat(sign, ", "))
      end
      return send(id, 200, "text/html;charset=utf-8", (text:gsub("/%*theme%*/", function() return style end)))
    elseif file == "knock" then
      return send(id, 200, "image/svg+xml",
        string.format('<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d"/>', sign[1], sign[2]))
    elseif file == "icon" then
      if icon == nil then icon = rex_icon() or false end
      if not icon then return send(id, 404, "text/plain", "Nothing here") end
      return web:write(id .. " 200 image/png @" .. icon .. "\n")
    end

    local which, i = (file or ""):match("^clip/([%d%-]+)/(%d+)$")
    if which then
      look()
      i = tonumber(i)
      if which ~= reading or i < 1 or i > count then return send(id, 404, "text/plain", "Something else is being read") end
      waiting[i] = waiting[i] or {}
      table.insert(waiting[i], id)
      if util.exists(clip(i)) then return serve_clip(i) end
      want(i, true)
      return work()
    end

    local p = q.p
    if not p or not p:find("^%w+$") or closed[p] then return send(id, 404, "text/plain", "Nothing here") end
    local page = pages[p] or { on = q.on or "", asks = 0 }
    pages[p] = page
    page.seen, page.ready, page.hidden = os.time(), q.ready == "1", q.hidden == "1"
    if file ~= "mic" then page.asks = page.asks + 1 end
    report()

    if file == "state" then
      if not main then main = p end
      tell()
      local knows = { page = p, since = os.time(), reading = q.reading, count = tonumber(q.count) }
      if tonumber(q.v) ~= version then return json(id, news(p, knows)) end
      polls[id] = knows
    elseif file == "mic" and method == "POST" then
      local t = talk.status()
      if t and t.id == q.talk and t.busy and t.state ~= "writing" then talk.hear(body) end
      send(id, 200, "text/plain", "")
    elseif file == "do" and method == "POST" then
      local o = rex.json.decode(body) or {}
      if o.what == "bye" then
        util.log("info", "page: closed on " .. device(p))
        closed[p] = true
        local was = play and main == p and pages[p].sounding and pos
        drop(p)
        stopped(o, was)
        report()
        tell()
        return send(id, 200, "text/plain", "")
      end
      tell() -- something may have been pressed in Rex a moment ago
      local r = orders[o.what] and orders[o.what](p, o) or {}
      tell()
      json(id, { v = version, id = r.id, keyboard = r.keyboard, panes = r.panes,
        error = r.ok == false and tostring(r.error) or nil })
    else
      send(id, 404, "text/plain", "Nothing here")
    end
  end

  -- What http.pl says: see there.
  local heard = ""
  local function hear(chunk)
    heard = heard .. chunk
    while true do
      local line, stop = heard:match("^([^\n]*)\n()")
      if not line then return end
      local id, method, address, length = line:match("^ask (%d+) (%S+) (%S+) (%d+)$")
      if id then
        length = tonumber(length)
        if #heard < stop - 1 + length then return end
        local body = heard:sub(stop, stop - 1 + length)
        heard = heard:sub(stop + length)
        local ok, err = pcall(ask, id, method, address, body)
        if not ok then
          util.log("warn", "page: " .. tostring(err))
          send(id, 500, "text/plain", "rex-voice stumbled")
        end
      else
        heard = heard:sub(stop)
        local gone = line:match("^gone (%d+)$")
        if gone then polls[gone] = nil end
        local at = line:match("^listening (%d+)$")
        if at then
          port = tonumber(at)
          util.write(path("port"), at)
          report()
        end
      end
    end
  end

  local function stop(why)
    util.log("info", "page: stopped, " .. why)
    delete_clips()
    if util.read(path("turn")) == turn then os.remove(path("status.json")) end
    web:close_stdin()
    rex.stop(0)
  end

  local ticked = os.time()
  local function each_second()
    local now = os.time()
    if now - ticked > 2 then -- it was held up, and hasn't read yet what the pages said meanwhile
      for _, page in pairs(pages) do page.seen = now end
    end
    ticked = now
    if util.read(path("turn")) ~= turn then return stop("a newer one took over") end
    if not web:running() then return stop("its web server ended") end
    if now % 10 == 0 and not rex.call("server.version", {}) then return stop("Rex stopped") end
    if fresh and pos > count and not queue.playing() then get_ready() end -- what it waited for is over
    -- An agent that doesn't tell Rex what it does is asked, in case it's done.
    if next(pages) and doing and not doing.app and now - asked >= 3 then look_at_program() end
    local asking = {}
    for id, q in pairs(polls) do
      asking[q.page] = true
      if now - q.since >= 20 then -- so that neither side takes the other for gone
        json(id, news(q.page, q))
        polls[id] = nil
      end
    end
    for p, page in pairs(pages) do
      if asking[p] then page.seen = now end
      if now - page.seen > 5 then
        util.log("info", "page: no longer there on " .. device(p) .. (page.hidden and ", in the background" or ""))
        drop(p)
      end
    end
    if next(pages) then empty = now elseif now - empty > M.PATIENCE then return stop("nobody was listening") end
    if main and pages[main].sounding and play then util.write(d .. "/alive", gen .. " " .. now) end
    report(true)
    tell()
  end

  local err
  web, err = rex.exec.start({ perl(), util.root() .. "/http.pl" }, { stdin = true, stdout = hear, stderr = false })
  if not web then return util.log("warn", "page: " .. tostring(err)) end
  web:write((tonumber(util.read(path("port")) or "") or 0) .. " " .. secret .. "\n")

  local second = 0
  rex.every(0.1, function()
    work()
    if os.time() ~= second then
      second = os.time()
      each_second()
    elseif next(pages) then
      tell()
    end
  end)
end

if rex.args and rex.args.page then return run(rex.args.page) end
return M
