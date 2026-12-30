local uv = vim.uv
local dir = vim.fn.tempname()
local original = vim.fn.stdpath
vim.fn.stdpath = function(key) return key == "state" and dir or original(key) end
local ws = require("neotea.ws")
local connection = require("neotea.connection")
local start, session = connection.start
function connection.start(status, ready)
  start(status, function(s, data) session = s; ready(s, data) end)
end
local api = require("neotea.api")
require("neotea").setup({ url = "http://localhost:1234", token_cmd = { "printf", "test" } })
local socket, attempt, requests = nil, 0, 0
local reject, broken
uv.getaddrinfo = function(_, _, _, cb) cb(nil, { { addr = "127.0.0.1" } }) end

-- Drive the actual transport without binding a port or accessing a T3 instance.
uv.new_tcp = function()
  local tcp = {}
  function tcp:connect(host, port, cb)
    assert(host == "127.0.0.1" and port == 1234)
    cb()
  end
  function tcp:close() self.closed = true end
  function tcp:write(data)
    if self == socket then requests = requests + 1; return end
    assert(data:find("x-t3-orchestration-protocol: 2", 1, true))
    assert(data:find("Authorization: Bearer test\r\n", 1, true))
    self.headers = data
  end
  function tcp:read_start(cb)
    local key = self.headers:match("Sec%-WebSocket%-Key: ([^\r]+)")
    if key then
      attempt = attempt + 1
      socket, self.read = self, cb
      cb(nil, "HTTP/1.1 101 Switching Protocols\r\nSec-WebSocket-Accept: " .. ws.accept(key) .. "\r\n\r\n")
      return
    end
    local body
    if self.headers:find("/shell", 1, true) then
      if reject then cb(nil, "HTTP/1.1 401 Unauthorized\r\n\r\n"); return end
      local thread = { id = "t", projectId = "p", title = "SURROGATE", status = "completed",
        latestRunCompletedAt = "2020-01-02T00:00:00Z", modelSelection = { model = "sample" } }
      local sub = vim.tbl_extend("force", thread, { id = "child", lineage = { relationshipToParent = "subagent" } })
      body = { snapshotSequence = 1, threads = { thread, sub }, projects = { { id = "p", title = "Demo" } } }
    else
      assert(self.headers:find("/threads/t/bounded", 1, true))
      if broken then cb(nil, "HTTP/1.1 500 Error\r\n\r\n"); return end
      body = { snapshotSequence = 2, projection = { runs = {}, providerThreads = {}, providerTurns = {},
        runtimeRequests = {}, visibleTurnItems = { { item = { id = "a", type = "user_message", text = tostring(attempt) } } } } }
    end
    local encoded = vim.json.encode(body):gsub("SURROGATE", [[\ud83d\ude00\ud83d\\ud83d\udc00]])
    cb(nil, "HTTP/1.1 200 OK\r\n\r\n" .. encoded)
    cb()
  end
  return tcp
end

local function loaded(n)
  assert(vim.wait(3000, function()
    local t = api.thread("t")
    return t and t.loaded and t.entries[1].text == tostring(n)
  end), vim.inspect(api.connection()))
  assert(#api.threads() == 1 and api.thread("t").project == "Demo")
  assert(api.connection().status == "online" and requests == 3 * n + (n == 2 and 1 or 0))
end
api.watch("t")
api.start()
api.start()
loaded(1)
assert(api.thread("t").title == [[😀�\ud83d�]])
local disconnected
api.send("t", "hello", function(err) disconnected = err; error("consumer error") end)
local first = socket
first.read()
assert(vim.wait(200, function() return disconnected and api.connection().status == "offline" end))
assert(api.thread("t").loaded and api.thread("t").entries[1].text == "1")
loaded(2)
local called
api.stop("t", function() called = true; error("consumer error") end)
local function finish(id, message)
  local exit = message and { _tag = "Failure", cause = { { error = { message = message } } } } or { _tag = "Success" }
  local json = vim.json.encode({ _tag = "Exit", requestId = id, exit = exit })
  socket.read(nil, string.char(129, 126, math.floor(#json / 256), #json % 256) .. json)
end
finish("4")
assert(vim.wait(200, function() return called end))
assert(api.connection().status == "online")
assert(first.closed and first ~= socket)
local ended
session.rpc("example.stream", {}, function(err) ended = err end, true)
finish("5", "Stream failed")
assert(vim.wait(250, function() return ended == "Stream failed" end))
session.rpc("example.stream", {}, function(err) ended = err end, true)
finish("6")
assert(vim.wait(250, function() return ended == "T3 stream ended" end))
assert(api.connection().status == "online")
local function chunk(id, item)
  local json = vim.json.encode({ _tag = "Chunk", requestId = id, values = { item } })
  socket.read(nil, string.char(129, 126, math.floor(#json / 256), #json % 256) .. json)
end
chunk("1", { kind = "snapshot", resolvedRepositoryIdentityRoots = {}, snapshot = { projects = {}, threads = {} } })
local reply = { type = "assistant_message", id = "reply", text = "Partial", streaming = true, runId = "r" }
local function event(kind, payload)
  chunk("3", { kind = "event", event = { type = kind, payload = payload } })
end
event("run.created", { id = "r", status = "running" })
event("turn-item.updated", reply)
assert(vim.wait(250, function() return #api.thread("t").entries == 2 end))
assert(api.thread("t").entries[2].streaming)
reply.text, reply.streaming = "Complete", false
event("turn-item.updated", reply)
event("run.updated", { id = "r", status = "completed" })
assert(vim.wait(250, function() return api.thread("t").entries[2].text == "Complete" end))
assert(#api.thread("t").entries == 2 and not api.thread("t").entries[2].streaming)
api.watch(nil)
assert(not api.thread("t").loaded)
broken = true
api.watch("t")
assert(vim.wait(250, function() return api.thread("t").entries[1] ~= nil end))
assert(api.thread("t").entries[1].kind == "error" and api.connection().status == "online")
socket.read(nil, "\129\3bad")
assert(vim.wait(200, function() return api.connection().status == "offline" end))
assert(api.connection().message:find("protocol 2"))
api.shutdown()
assert(socket.closed)
-- Cached credentials may be refreshed once. A rejected new token requires an explicit restart.
reject = true
local before = attempt
api.start()
assert(vim.wait(3000, function() return (api.connection().message or ""):find("newly issued") end))
vim.wait(1250)
assert(attempt == before + 2 and api.connection().status == "offline")
reject = false
api.start()
assert(vim.wait(1000, function() return api.connection().status == "online" end))
finish("1", "Shell failed")
assert(vim.wait(250, function() return api.connection().message == "Shell failed" end))
assert(api.connection().status == "offline" and socket.closed)
api.shutdown()
for _, host in ipairs({ "remote.example", "127.0.0.1.example", "127.0.0.256" }) do
  require("neotea").setup({ url = "http://" .. host })
  api.start()
  assert(api.connection().status == "offline" and api.connection().message:find("token_cmd"))
end
vim.fn.delete(dir, "rf")
