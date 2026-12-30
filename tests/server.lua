-- A small T3 server on loopback with real sockets, in the test's own process. Two of them make two machines.
-- Fields to set: id, token, code (a pairing code), expires_in, protocol, shell, bounded, status[path], body[path], silent.
-- It records `received` (every byte), `calls` (each RPC) and `connections`.
local ws = require("neotea.ws")
local uv = vim.uv
local new_tcp = uv.new_tcp -- a test may replace it for the client
local M = {}
M.__index = M

-- Give this process its own home, state and t3 command, so that nothing real is read or written.
function M.sandbox()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. "/.t3/userdata", "p")
  vim.fn.mkdir(dir .. "/bin", "p")
  local stdpath = vim.fn.stdpath
  vim.fn.stdpath = function(what) return what == "state" and dir or stdpath(what) end
  vim.env.HOME, vim.env.PATH = dir, dir .. "/bin:" .. vim.env.PATH
  return dir
end

function M.new(fields)
  local self = setmetatable(vim.tbl_extend("force", {
    protocol = 2, received = "", calls = {}, connections = 0, clients = {}, streams = {}, status = {}, body = {},
    shell = { snapshotSequence = 1, projects = {}, threads = {} },
    bounded = { snapshotSequence = 2, projection = { runs = {}, providerThreads = {}, providerTurns = {}, runtimeRequests = {},
      visibleTurnItems = {} } },
  }, fields), M)
  self:listen()
  return self
end

function M:url() return "http://127.0.0.1:" .. self.port end

local function reply(sock, status, body)
  sock:write(("HTTP/1.1 %d X\r\nContent-Length: %d\r\n\r\n%s"):format(status, #body, body), function()
    if not sock:is_closing() then sock:close() end
  end)
end

local function frame(text)
  local n = #text
  local size = n < 126 and string.char(n) or string.char(126, math.floor(n / 256), n % 256)
  return "\129" .. size .. text
end

function M:write(message)
  self.socket:write(frame(type(message) == "string" and message or vim.json.encode(message)))
end
-- Answer a stream the client opened, such as orchestration.subscribeThread.
function M:push(method, item) self:write({ _tag = "Chunk", requestId = self.streams[method], values = { item } }) end
function M:exit(id, message)
  self:write({ _tag = "Exit", requestId = id, exit = message and { _tag = "Failure", cause = { { error = { message = message } } } }
    or { _tag = "Success", value = vim.empty_dict() } })
end

function M:message(text)
  local msg = vim.json.decode(text)
  if msg._tag == "Ping" then return self:write({ _tag = "Pong" }) end
  if msg._tag == "Interrupt" then self.interrupted = msg.requestId end
  if msg._tag ~= "Request" then return end
  self.calls[#self.calls + 1] = { method = msg.tag, args = msg.payload, id = msg.id }
  if msg.tag:find("subscribe", 1, true) then self.streams[msg.tag] = msg.id; return end
  if self.answer then
    local value = self.answer(msg.tag, msg.payload)
    if value == false then return end
    -- A string is T3 refusing the call.
    if type(value) == "string" then return self:exit(msg.id, value) end
    if value then return self:write({ _tag = "Exit", requestId = msg.id, exit = { _tag = "Success", value = value } }) end
  end
  self:exit(msg.id)
end

function M:frames(data)
  self.buffer = (self.buffer or "") .. data
  while #self.buffer >= 6 do
    local b, n, at = self.buffer, self.buffer:byte(2) - 128, 3
    if n == 126 then n, at = b:byte(3) * 256 + b:byte(4), 5 end
    if #b < at + 3 + n then return end
    local mask, out = { b:byte(at, at + 3) }, {}
    for i = 1, n do out[i] = string.char(bit.bxor(b:byte(at + 3 + i), mask[(i - 1) % 4 + 1])) end
    self.buffer = b:sub(at + 4 + n)
    if b:byte(1) == 129 then self:message(table.concat(out)) end
  end
end

function M:request(sock, head, body)
  local path = head:match("^%u+ ([^ ?]+)")
  if self.status[path] then return reply(sock, self.status[path], "{}") end
  if self.body[path] then return reply(sock, 200, self.body[path]) end
  if path == "/.well-known/t3/environment" then
    return reply(sock, 200, vim.json.encode({ environmentId = self.id, orchestrationProtocolVersion = self.protocol }))
  end
  if path == "/oauth/token" then
    self.form = {}
    for name, value in body:gmatch("([^&=]+)=([^&]*)") do self.form[name] = vim.uri_decode(value) end
    if not self.code or self.form.subject_token ~= self.code then return reply(sock, 401, "{}") end
    self.code = nil
    return reply(sock, 200, vim.json.encode({ access_token = self.token, token_type = "Bearer", expires_in = self.expires_in or 2592000,
      scope = self.scope or self.form.scope }))
  end
  if head:match("\r\nAuthorization: Bearer ([^\r]+)") ~= self.token then return reply(sock, 401, "{}") end
  if path == "/ws" then
    self.socket, self.buffer = sock, nil
    return sock:write("HTTP/1.1 101 X\r\nSec-WebSocket-Accept: " .. ws.accept(head:match("Sec%-WebSocket%-Key: ([^\r]+)")) .. "\r\n\r\n")
  end
  local value = path:find("/shell", 1, true) and self.shell or path:find("/bounded", 1, true) and self.bounded or { items = {} }
  local text = vim.json.encode(value):gsub("SURROGATE", [[\ud83d\ude00\ud83d\\ud83d\udc00]])
  reply(sock, 200, text)
end

function M:listen()
  self.server = new_tcp()
  assert(self.server:bind("127.0.0.1", self.port or 0))
  self.port = self.server:getsockname().port
  assert(self.server:listen(16, vim.schedule_wrap(function()
    if self.server:is_closing() then return end
    local sock, seen, done = new_tcp(), "", false
    self.server:accept(sock)
    self.connections = self.connections + 1
    self.clients[sock] = true
    sock:read_start(vim.schedule_wrap(function(_, data)
      if not data then
        self.clients[sock] = nil
        if not sock:is_closing() then sock:close() end
        return
      end
      self.received = self.received .. data
      if self.silent then return end
      if done then return self:frames(data) end
      seen = seen .. data
      local head, body = seen:match("^(.-\r\n)\r\n(.*)$")
      if not head or #body < tonumber(head:match("Content%-Length: (%d+)") or 0) then return end
      done = true
      self:request(sock, head, body)
    end))
  end)))
end

-- The machine goes away. listen() brings it back on the same port.
function M:stop()
  self.server:close()
  for sock in pairs(self.clients) do if not sock:is_closing() then sock:close() end end
  self.clients = {}
end

return M
