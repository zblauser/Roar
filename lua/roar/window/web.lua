-- The web server behind the page: http.pl, and the lines it talks in (they're described there).

local util = require("roar.util")
local window = require("roar.window")

local Web = {}
Web.__index = Web

function Web.random_name()
  local f = io.open("/dev/urandom", "rb")
  local bytes = f and f:read(16)
  if f then f:close() end
  if not bytes or #bytes < 16 then return nil end
  return (bytes:gsub(".", function(c) return string.format("%02x", c:byte()) end))
end

-- What every address starts with. It stays, so that a page left open finds the next server too.
local function secret()
  local path = window.path("secret")
  local known = util.read(path)
  if known and known:find("^%x+$") and #known >= 32 then return known end
  local new = Web.random_name()
  if not new then return nil end
  util.write(path, new)
  rex.exec({ "chmod", "600", path })
  return new
end

-- `on` has what to do: request(id, method, address, body), gone(id) when the browser hung up
-- before it had an answer, and listening(). Returns nil and why when it can't be started.
function Web.start(on)
  local self = setmetatable({ on = on, buf = "", port = nil, secret = secret() }, Web)
  if not self.secret then return nil, "no random numbers for its address" end
  local err
  self.process, err = rex.exec.start({ window.perl(), util.root() .. "/window/http.pl" }, {
    stdin = true, stderr = false, stdout = function(chunk) self:read(chunk) end,
  })
  if not self.process then return nil, tostring(err) end
  self.process:write((tonumber(util.read(window.path("port")) or "") or 0) .. " " .. self.secret .. "\n")
  return self
end

function Web:url() return "http://localhost:" .. self.port .. "/" .. self.secret .. "/" end

function Web:running() return self.process:running() end

function Web:stop() self.process:close_stdin() end

function Web:send(id, status, kind, body)
  self.process:write(id .. " " .. status .. " " .. kind .. " " .. #body .. "\n" .. body)
end

function Web:json(id, value) self:send(id, 200, "application/json", rex.json.encode(value)) end

function Web:file(id, kind, path) self.process:write(id .. " 200 " .. kind .. " @" .. path .. "\n") end

function Web:refuse(id, status, why) self:send(id, status, "text/plain", why) end

local function answer(self, id, method, address, body)
  local ok, err = pcall(self.on.request, id, method, address, body)
  if ok then return end
  util.log("warn", "page: " .. tostring(err))
  self:refuse(id, 500, "Roar stumbled")
end

function Web:read(chunk)
  self.buf = self.buf .. chunk
  while true do
    local line, after = self.buf:match("^([^\n]*)\n()")
    if not line then return end
    local id, method, address, length = line:match("^ask (%d+) (%S+) (%S+) (%d+)$")
    if id then
      local stop = after + tonumber(length)
      if #self.buf < stop - 1 then return end
      local body = self.buf:sub(after, stop - 1)
      self.buf = self.buf:sub(stop)
      answer(self, id, method, address, body)
    else
      self.buf = self.buf:sub(after)
      local gone, port = line:match("^gone (%d+)$"), line:match("^listening (%d+)$")
      if gone then self.on.gone(gone) end
      if port then
        self.port = tonumber(port)
        util.write(window.path("port"), port)
        self.on.listening()
      end
    end
  end
end

return Web
