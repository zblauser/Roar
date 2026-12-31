-- The pages that are open. There can be several, on several devices, and one of them speaks: the
-- last one opened or tapped.

local util = require("roar.util")
local queue = require("roar.speech.queue")
local window = require("roar.window")

local GONE = 5     -- seconds without a word from a page after which it's gone
local LONGEST = 20 -- seconds a question for news stays open, so that neither side takes the other for gone

local Pages = {}
Pages.__index = Pages

function Pages.new(server)
  return setmetatable({
    server = server,
    open = {},          -- by the name each gives itself:
                        -- { seen =, on = its device, ready =, hidden =, asks =, sounding = }
    main = nil,         -- the one that speaks
    polls = {},         -- questions for news, waiting for some: [request] = { page =, since =, what it has }
    closed = {},        -- those that were closed; something they sent before may come in after
    away = nil,         -- one that went while it was reading, in case it's back: { page =, gen = }
    expects = nil,      -- a device where one is just being opened
    empty_since = os.time(), -- when the last one closed
    reported = nil,     -- what status.json has
  }, Pages)
end

function Pages:any() return next(self.open) ~= nil end

-- Is there nobody to make sounds for?
function Pages:nobody() return not self:any() and os.time() - self.empty_since > 8 end

function Pages:speaker() return self.main and self.open[self.main] end

function Pages:in_view()
  for _, page in pairs(self.open) do
    if not page.hidden then return true end
  end
  return false
end

function Pages:device(p) return self.open[p].on ~= "" and self.open[p].on or "a device" end

function Pages:speak_on(p)
  if self.main ~= p and self.main then self.open[self.main].sounding = nil end
  self.main = p
end

-- Tell the queue that this reading is being heard.
function Pages:beat() util.write(queue.dir() .. "/alive", self.server.sounds.gen .. " " .. os.time()) end

-- The page is playing, or has stopped.
function Pages:mark(p, sounding)
  self.open[p].sounding = sounding or nil
  if sounding then self:beat() else os.remove(queue.dir() .. "/alive") end
end

-- The one to speak when the one that did is gone: one that may, rather than not, and the last
-- one heard from.
local function next_best(open)
  local best
  for p, page in pairs(open) do
    local than = open[best]
    if not than or page.ready and not than.ready or page.ready == than.ready and page.seen > than.seen then best = p end
  end
  return best
end

-- A page that's gone while it was to read leaves the reading paused, unless it's for another one
-- that is just being opened there: a page may say goodbye late.
function Pages:drop(p)
  local sounds, on = self.server.sounds, self.open[p].on
  self.open[p] = nil
  for id, poll in pairs(self.polls) do
    if poll.page == p then self.polls[id] = nil end
  end
  if self.main ~= p then return end
  self.main = nil
  if sounds.play and window.opening(on) and not self:any() then
    self.expects = on
  elseif sounds.play and queue.gen(queue.dir()) == sounds.gen then
    self:beat() -- only what plays can be paused
    queue.pause()
    self.away = { page = p, gen = queue.gen(queue.dir()) }
  end
  self.main = next_best(self.open)
end

-- Is this the page that went away while it was reading, and has nothing happened since?
function Pages:was_reading(p)
  return self.away ~= nil and self.away.page == p and self.away.gen == queue.gen(queue.dir())
end

-- Write what window.status() tells the actions: every second, and as soon as a page opens,
-- closes, may make sound or asks for something.
function Pages:report(due)
  local web = self.server.web
  if not (web and web.port) then return end
  local open, said = {}, {}
  for _, page in pairs(self.open) do
    if page.on ~= "" then
      local o = open[page.on] or { hidden = true, ready = false, asks = 0 }
      open[page.on] = { hidden = o.hidden and page.hidden, ready = o.ready or page.ready, asks = o.asks + page.asks }
    end
  end
  for on, o in pairs(open) do said[#said + 1] = on .. tostring(o.hidden) .. tostring(o.ready) .. o.asks end
  table.sort(said)
  local ready = self.main ~= nil and self.open[self.main].ready == true
  local all = table.concat(said, "\n") .. tostring(ready)
  if all == self.reported and not due then return end
  self.reported = all
  util.swap_json(window.path("status.json"), {
    beat = os.time(), version = util.VERSION, url = web:url(), open = next(open) and open or nil, ready = ready,
  })
end

-- To be called every second. `held_up` is when this process hasn't got round to anything for a
-- while: then it hasn't read yet what the pages said meanwhile.
function Pages:each_second(held_up)
  local server, now = self.server, os.time()
  if held_up then
    for _, page in pairs(self.open) do page.seen = now end
  end
  local asking = {}
  for id, poll in pairs(self.polls) do
    asking[poll.page] = true
    if now - poll.since >= LONGEST then
      server.web:json(id, server.news:for_page(poll.page, poll))
      self.polls[id] = nil
    end
  end
  for p, page in pairs(self.open) do
    if asking[p] then page.seen = now end
    if now - page.seen > GONE then
      util.log("info", "page: no longer there on " .. self:device(p) .. (page.hidden and ", in the background" or ""))
      self:drop(p)
    end
  end
  if self.expects and (self:any() or not window.opening(self.expects)) then
    if not self:any() and server.sounds.play and queue.gen(queue.dir()) == server.sounds.gen then -- it never came
      self:beat()
      queue.pause()
    end
    self.expects = nil
  end
  if self:any() then self.empty_since = now end
  if self.main and self.open[self.main].sounding and server.sounds.play then self:beat() end
end

return Pages
