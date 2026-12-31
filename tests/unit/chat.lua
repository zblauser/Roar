-- A whole conversation, from the agent's log as it grows.

local t = ...
local check = t.check
local root = t.root
local chat = require("roar.agents.chat")
local media = require("roar.agents.media")
local util = require("roar.util")

-- Files a message names, which the window opens with a tap.
do
  local dir = util.state_dir("page")
  util.write(dir .. "/named one.lua", "x")
  util.write(dir .. "/two.md", "x")
  local item = {
    dir = dir,
    text = "In `two.md:12`, `./two.md`, [this](named%20one.lua#L3), `" .. dir .. "/two.md`; not `gone.md`, `two`, "
      .. "`rm *.md`, `../`, `" .. dir .. "`, `https://example.com/two.md` or two.md.",
  }
  local said = {}
  for i, one in ipairs(media.paths(item)) do said[i] = one.said .. "=" .. (one.at:match("[^/]+$")) end
  check(
    "files: what a message names, if it's there", table.concat(said, " "),
    "two.md:12=two.md ./two.md=two.md " .. dir .. "/two.md=two.md named%20one.lua#L3=named one.lua"
  )
  util.write(dir .. "/gone.md", "x")
  item.paths.at = 0
  check(
    "files: a later one comes after, so the others keep their numbers",
    #media.paths(item) == 5 and item.paths[5].said .. item.paths[1].said, "gone.mdtwo.md:12"
  )
  check("files: none without a folder to look in", #media.paths({ text = "`two.md`" }), 0)
  for _, name in ipairs({ "named one.lua", "two.md", "gone.md" }) do os.remove(dir .. "/" .. name) end
end

-- The conversation, from the agent's log as it grows.
if util.windows then return end
local path, k = os.tmpname(), 0
local function row(who, content, more)
  k = k + 1
  local entry = {
    type = who, uuid = "m" .. k, timestamp = string.format("2026-12-29T10:%02d:%02d.000Z", math.floor(k / 60), k % 60),
    message = { role = who, content = content },
  }
  for key, v in pairs(more or {}) do entry[key] = v end
  local f = io.open(path, "ab"); f:write(rex.json.encode(entry), "\n"); f:close()
end
local function kinds(items)
  local out = {}
  for i, item in ipairs(items) do out[i] = item.kind end
  return table.concat(out, " ")
end
local PNG = "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAEElEQVR4nGNkYPjPAAMsQAwABgkBAmV8nQIAAAAASUVORK5CYII="
row("user", "Show me <b>it</b> <system-reminder>not this</system-reminder>")
row("assistant", { { type = "text", text = "I'll look." } })
row(
  "assistant",
  { { type = "tool_use", id = "t1", name = "Bash", input = { command = "ls -la", description = "List the files" } } }
)
local feed = chat.open(path, "claude")
check("chat: read", feed:update(), true)
check("chat: what's in it", kinds(feed.items), "you say work")
check("chat: your words without what was added to them", feed.items[1].text, "Show me <b>it</b>")
check("chat: a step", feed.items[3].steps[1].what, "List the files")
check("chat: nothing new", feed:update(), false)
local v = feed.v
row("user", { { type = "tool_result", tool_use_id = "t1", is_error = true, content = { { type = "text", text = "no" },
  { type = "image", source = { type = "base64", media_type = "image/png", data = PNG } } } } })
check("chat: something new", feed:update(), true)
local changed, all = feed:since(v)
check("chat: only that is told", kinds(changed) .. " " .. tostring(all), "work false")
check("chat: it failed", changed[1].steps[1].bad, true)
local shot = (changed[1].pictures or {})[1] or {}
check("chat: a picture, and its size", (shot.w or "") .. "x" .. (shot.h or ""), "3x2")
check("chat: found by its name", feed:picture(shot.id), shot)
local made = rex.exec({
  "/usr/bin/perl", util.root() .. "/agents/picture.pl", path .. ".png", "100", path, tostring(shot.at),
  tostring(shot.size), tostring(shot.k),
})
check(
  "chat: and taken out of the log", (made.stdout or "") .. #(util.read(path .. ".png") or ""),
  "image/png\n" .. #PNG / 4 * 3 - 1
)
os.remove(path .. ".png")
row(
  "assistant",
  { { type = "tool_use", id = "t2", name = "SendUserFile", input = { files = { "/x/a.png" }, caption = "There" } } }
)
row("assistant", { { type = "text", text = "Done." } })
-- half a line isn't one yet
local f = io.open(path, "ab"); f:write('{"type":"user","uuid":"half",'); f:close()
feed:update()
check("chat: files, and the last words", kinds(feed.items):match("work (.*)$"), "files say")
f = io.open(path, "ab"); f:write(
  '"timestamp":"2026-12-29T10:30:00.000Z","message":{"role":"user","content":"Thanks"}}\n'
); f:close()
feed:update()
check("chat: a line that came in two parts", feed.items[#feed.items].text, "Thanks")
check(
  "chat: a file that was handed over", tostring(feed:gave("/x/a.png")) .. tostring(feed:gave("/x/b.png")), "truefalse"
)
-- a long one is read from its end
for i = 1, 900 do
  row("user", "Question " .. i); row("assistant", { { type = "text", text = ("Answer " .. i .. ". "):rep(200) } })
end
local long = chat.open(path, "claude")
long:update()
check("chat: not all of a long one", long:earlier() and #long.items < 900, true)
local first = long.items[1]
check("chat: from something you said", first.kind, "you")
long:more()
check("chat: what was before it comes before it", long.items[1].n < first.n and long.items[1].kind, "you")
local most = 0
while long:earlier() do
  local had = #long.items
  long:more()
  most = math.max(most, #long.items - had)
end
check("chat: a few at a time", most > 0 and most <= 3 * chat.WANT, true)
check("chat: up to the beginning", long.items[1].text, "Show me <b>it</b>")
check("chat: with nothing missing", #long.items, 6 + 1800)
local bits = chat.open(path, "claude")
bits:update()
while bits:earlier() do bits:more(nil, 64 * 1024) end
local same = #bits.items == #long.items
for i, item in ipairs(bits.items) do same = same and item.n == long.items[i].n and item.text == long.items[i].text end
check("chat: nor with a little of the log at a time", same, true)
-- another conversation in the same file
f = io.open(path, "wb"); f:close()
row("user", "Anew")
feed:update()
check("chat: a log that began again", kinds(feed.items) .. " " .. feed.items[1].text, "you Anew")
check("chat: all of it is told then", select(2, feed:since(v)), true)
os.remove(path)
