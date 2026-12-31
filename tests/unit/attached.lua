-- Pictures pasted into the box of the voice pane.

local t = ...
local check = t.check
local attached = require("roar.pane.attached")
local box = require("roar.pane.box")
local media = require("roar.agents.media")
local Reply = require("roar.pane.reply")
local util = require("roar.util")
local window = require("roar.window")

local dir = util.mkdir(t.scratch .. "/with a space")
local one, two = dir .. "/rex-clipboard-1.png", dir .. "/Photo.JPEG"
util.write(one, "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\3\0\0\0\2\8\2")
util.write(two, "\255\216\255\192\0\17\8\0\2\0\3\3\1\34\0\2\17\1\3\17\1")
util.write(dir .. "/words.png", "not a picture")

local function found(text)
  local out = {}
  for i, p in ipairs(attached.found(text) or {}) do out[i] = p.path:match("[^/]+$") .. ":" .. p.ending end
  return table.concat(out, " ")
end
local function escaped(path) return (path:gsub(" ", "\\ ")) end

check("attached: a path as it is", found(one), "rex-clipboard-1.png:png")
check("attached: as a terminal gives it", found(escaped(two) .. " "), "Photo.JPEG:jpg")
check("attached: in quotes", found("'" .. one .. "'"), "rex-clipboard-1.png:png")
check("attached: as an address", found("file://" .. one), "rex-clipboard-1.png:png")
check(
  "attached: more than one", found(escaped(one) .. " " .. escaped(two)), "rex-clipboard-1.png:png Photo.JPEG:jpg"
)
check("attached: not with words", attached.found(escaped(one) .. " look at this"), nil)
check("attached: not in the middle of them", attached.found("see " .. one), nil)
check("attached: not one that isn't there", attached.found(dir .. "/none.png"), nil)
check("attached: nor one that's something else", attached.found(dir .. "/words.png"), nil)
check("attached: nor any other file", attached.found("/etc/hosts"), nil)
check("attached: nor what you type", attached.found("fine by me"), nil)

local taken = attached.take(one)
check("attached: it's a file of its own", taken and util.read(taken[1]), util.read(one))
check("attached: among those you've sent", taken[1]:sub(1, #window.uploads()), window.uploads())
check("attached: under a name the window knows", taken[1]:match("[^/]+$"):find("^[%w%-]+%.%w+$"), 1)
check("attached: words stay words", attached.take("words"), nil)

local b = box.new()
b.pictures = { taken[1], "/x/page/uploads/2.png" }
check("attached: a box with only a picture isn't empty", b:empty(), false)
check("attached: pictures alone", attached.message(b), taken[1] .. "\n/x/page/uploads/2.png")
b:insert("  look at\nthese ")
check(
  "attached: each on a line of its own, before the words", attached.message(b),
  taken[1] .. "\n/x/page/uploads/2.png\nlook at\nthese"
)
local words, paths = media.sent(attached.message(b))
check("attached: and told apart again", words .. "|" .. #paths, "look at\nthese|2")
check("attached: a message is known again without them", Reply.like(attached.message(b)), "look at these")
check("attached: as the agent has it", Reply.like("[Image #1] [Image #2] look at these"), "look at these")
check("attached: what you say after a picture", media.joined(taken[1] .. "\n", "Look."), taken[1] .. "\nLook.")
check("attached: and after words", media.joined(taken[1] .. "\nSee: ", "this."), taken[1] .. "\nSee: this.")
check("attached: and with nothing before", media.joined(" ", "Look.") .. media.joined(nil, "Yes."), "Look.Yes.")
b.at = 0
b:key("backspace")
check("attached: a backspace before the words takes out the last", #b.pictures .. b:text(), "1  look at\nthese ")
b:clear()
check("attached: all gone", b:empty() and #b.pictures, 0)
