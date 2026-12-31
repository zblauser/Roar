-- What differs from one system to the other, and what Rex says of a pane.

local t = ...
local check, has = t.check, t.has
local scratch = t.scratch
local root = t.root
local util = require("roar.util")

util.log = function() end -- these run on your own Rex; keep its log out of it
check("util os", ({ macos = true, linux = true, windows = true })[util.os], true)
check("util state dir", scratch:find("[/\\]roar[/\\]test$") ~= nil, true)
if os.setenv then
  os.setenv("ROAR_TEST", "")
  check("a setting that's empty counts as not set", util.env("ROAR_TEST"), nil)
  os.setenv("ROAR_TEST", "a")
  check("and any other as it is", util.env("ROAR_TEST"), "a")
end
-- What's written from here on goes into a folder of its own, not among your settings.
local scratch = util.state_dir("test")

local changes = util.read(root .. "/CHANGELOG.md") or ""
check("the version is the changelog's", changes:match("\n## %[v([%d%.]+)%]"), util.VERSION)

has("data dir", util.data_dir("models"), "roar/models")
if not util.windows then -- what it kept while it was called rex-voice
  local env, home = util.env, scratch .. "/before"
  util.env = function(name)
    return ({ XDG_STATE_HOME = home .. "/state", XDG_DATA_HOME = home .. "/share" })[name] or env(name)
  end
  util.mkdir(home .. "/state/rex-voice")
  util.mkdir(home .. "/share/rex-voice/bin")
  util.write(home .. "/state/rex-voice/voice", "Heart")
  util.write(home .. "/share/rex-voice/bin/rex-voice-rec", "rec")
  util.move_in()
  check("moved in: the settings", util.read(home .. "/state/roar/voice"), "Heart")
  check("moved in: the recorder, by its new name", util.read(home .. "/share/roar/bin/roar-rec"), "rec")
  util.mkdir(home .. "/state/rex-voice")
  util.write(home .. "/state/rex-voice/voice", "another")
  util.move_in()
  check("moved in: only once", util.read(home .. "/state/roar/voice"), "Heart")
  util.env = env
end

-- What Rex says a pane's program is doing.
local block_call, typed = util.block_call, {}
local function says_it(records)
  util.block_call = function(method, _, _, args)
    if method == "program_status" then return { records = records } end
    typed[#typed + 1] = args
    return {}
  end
end
says_it({
  { state = "working", app = "claude-code" },
  { id = "task", state = "blocked", kind = "permission", msg = "Allow it?" },
})
check("doing: what matters most", util.doing("b", "s").state, "blocked")
check(
  "typing: not into a menu", select(2, util.type_into("b", "s", "yes", true)),
  "It waits for your answer in Rex: Allow it?"
)
check("typing: nothing was typed", #typed, 0)
says_it({})
check("doing: nothing said", util.doing("b", "s"), nil)
check("typing: elsewhere it is", util.type_into("b", "s", "yes", true), true)
check("typing: with Return", #typed[1].parts, 2)
util.block_call = block_call
check("menu: Claude Code's questions", util.menu({ state = "blocked", kind = "question", app = "claude-code" }), true)
check("menu: a question that's to be typed", util.menu({ state = "blocked", kind = "question", app = "npm" }), false)
check("menu: not at work", util.menu({ state = "working" }), false)
check("menu: not without a word", util.menu(nil), false)

-- What's known about a device.
do
  local writes, swap = 0, util.swap_json
  util.swap_json = function(...) writes = writes + 1; return swap(...) end
  util.note_device("a phone", { speaker = "yes" })
  util.note_device("a phone", { speaker = "yes" })
  util.note_device("", { speaker = "yes" })
  util.swap_json = swap
  check("device: noted, once", util.device("a phone").speaker .. writes, "yes1")
  util.note_device("a phone", { mic = "yes" })
  check("device: with what was known", util.device("a phone").speaker .. util.device("a phone").mic, "yesyes")
  check("device: nothing of another", next(util.device("a tablet")), nil)
  check("device: nor of one without a name", next(util.device(nil)), nil)
  local seconds = util.idle()
  check("idle: seconds, where it can be known", seconds == nil or type(seconds) == "number" and seconds >= 0, true)
end

-- What Rex's command palette has, and the rest, which roar_more runs.
do
  local name, args = util.order("roar_read", { ready = true })
  check("order: one with its own name", name .. tostring(args.run) .. tostring(args.ready), "roar_readniltrue")
  local given = { pane = "block:x" }
  name, args = util.order("roar_panes", given)
  check(
    "order: one without", name .. " " .. args.run .. " " .. args.pane .. " " .. tostring(given.run),
    "roar_more roar_panes block:x nil"
  )
end
