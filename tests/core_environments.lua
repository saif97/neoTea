-- Several machines at once: one list, every call to the right one, and trouble on one stays there.
-- Both have the same thread, project and request ids, as after copying ~/.t3 to a new machine.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local uv = vim.uv
-- Don't sit out the growing pauses between attempts.
local defer_fn = vim.defer_fn
vim.defer_fn = function(fn, ms) return defer_fn(fn, math.min(ms, 100)) end
local function wait(what, fn) assert(vim.wait(5000, fn, 5), what) end

local function machine(id, activity)
  local s = Server.new({ id = "id-" .. id, token = "token-" .. id })
  s.shell.projects = { { id = "p", title = "Demo" } }
  s.shell.threads = { { id = "t", projectId = "p", title = "On " .. id, status = "waiting", latestRunStartedAt = activity,
    pendingRuntimeRequest = { kind = "command" }, modelSelection = { model = "sample" } } }
  s.bounded.hasMoreHistory, s.bounded.historyCursor = true, "before"
  s.bounded.projection.visibleTurnItems = { { item = { id = "a", type = "user_message", text = "text " .. id } } }
  s.answer = function(method)
    if method == "server.getConfig" then return { settings = { defaultModelSelection = { model = "sample" } } } end
    if method == "orchestration.launchThread" then return { threadId = "new" } end
    if method == "orchestration.getTurnItem" then return { item = { type = "command_execution", input = "on " .. id } } end
    if method == "orchestration.getThreadProjection" then return { runs = {}, checkpoints = {} } end
    if method == "orchestration.getFullThreadDiff" then return { diff = "+" .. id } end
  end
  return s
end
local function paired(name, server, environment)
  vim.fn.mkdir(dir .. "/neotea", "p")
  vim.fn.writefile({ vim.json.encode({ environment = environment or server.id, token = server.token }) }, dir .. "/neotea/" .. name .. ".json")
end
local a, b = machine("a", "2026-01-01T00:00:00Z"), machine("b", "2026-01-02T00:00:00Z")
paired("a", a)
paired("b", b)

assert(not pcall(require("neotea").setup, { environments = { { name = "x" }, { name = "x", url = "http://y:1" } } }))
assert(not pcall(require("neotea").setup, { environments = { { url = "http://y:1" } } }))
require("neotea").setup({ environments = { { name = "a", url = a:url() }, { name = "b", url = b:url() } } })
local api = require("neotea.api")
local function state(name)
  for _, e in ipairs(api.environments()) do if e.name == name then return e end end
end
local function online(name) return function() return state(name).status == "online" end end
local function offline(name, message, status)
  wait(name .. ": " .. message, function() return state(name).status == (status or "offline") and (state(name).message or ""):find(message, 1, true) end)
end

---------------------------------------------------------------- one list
api.start()
wait("both", function() return online("a")() and online("b")() and #a.calls == 1 and #b.calls == 1 end)
local list = api.threads()
assert(#list == 2 and list[1].title == "On b" and list[2].title == "On a" and list[1].id ~= list[2].id)
assert(list[1].environment == state("b").id and list[1].host == "b" and list[1].status == "needs" and list[2].status == "needs")
local projects = api.projects()
assert(#projects == 2 and projects[1].id ~= projects[2].id and projects[1].environment ~= projects[2].environment)
local at = { a = list[2].id, b = list[1].id }

---------------------------------------------------------------- every call reaches its own machine, and only that one
local function check(name, run, method, expected)
  local mine, other = name == "a" and a or b, name == "a" and b or a
  local before, theirs = #mine.calls, #other.calls
  local done, err, result
  run(at[name], function(...) done, err, result = true, ... end)
  wait(method, function() return done end)
  assert(not err, err)
  local call = mine.calls[#mine.calls]
  assert(#mine.calls > before and #other.calls == theirs, method .. " on " .. name .. " reached the other machine")
  assert(call.method == method, call.method)
  for key, value in pairs(expected) do assert(vim.deep_equal(call.args[key], value), method .. ": " .. key) end
  return result
end
local command = "orchestration.dispatchCommand"
for _, name in ipairs({ "a", "b", "a" }) do
  check(name, function(id, cb) api.send(id, "hi", cb) end, command, { type = "message.dispatch", threadId = "t", text = "hi" })
  check(name, function(id, cb) api.respond(id, "q", "accept", cb) end, command,
    { type = "runtime-request.respond", threadId = "t", requestId = "q", decision = "accept" })
  check(name, function(id, cb) api.answer(id, "q", { x = "y" }, cb) end, command, { threadId = "t", requestId = "q", answers = { x = "y" } })
  check(name, api.stop, command, { type = "thread.stop", threadId = "t" })
  check(name, function(id, cb) api.settle(id, true, cb) end, command, { type = "thread.settle", threadId = "t" })
  assert(check(name, function(id, cb) api.step_detail(id, "s", cb) end, "orchestration.getTurnItem", { threadId = "t" }).detail == "on " .. name)
  assert(check(name, api.diff, "orchestration.getFullThreadDiff", { threadId = "t" }) == "+" .. name)
  local project = api.thread(at[name]).project_id
  local created = check(name, function(_, cb) api.create({ project_id = project, text = "New" }, cb) end, "orchestration.launchThread", { projectId = "p" })
  assert(created == state(name).id .. "/new")
end
-- An id without a known machine goes nowhere.
local calls = #a.calls + #b.calls
for _, id in ipairs({ "t", "c/t", "", "a/", "/t" }) do
  local err
  api.send(id, "hi", function(e) err = e end)
  assert(err and not api.thread(id))
end
assert(#a.calls + #b.calls == calls)

---------------------------------------------------------------- only the watched thread streams
local function streams(server)
  return #vim.tbl_filter(function(c) return c.method == "orchestration.subscribeThread" end, server.calls)
end
local function text(name) local t = api.thread(at[name]); return t.loaded and t.entries[1].text end
api.watch(at.a)
wait("a loads", function() return text("a") == "text a" and streams(a) == 1 end)
assert(streams(b) == 0 and not api.thread(at.b).loaded)
api.watch(at.b)
wait("b loads", function() return text("b") == "text b" and streams(b) == 1 and a.interrupted == a.streams["orchestration.subscribeThread"] end)
assert(streams(a) == 1 and not api.thread(at.a).loaded)
local theirs = #a.calls
local earlier
api.load_earlier(at.a, function(err) earlier = err end)
assert(earlier == "No earlier history")
api.load_earlier(at.b, function(err) earlier = err or "loaded" end)
wait("earlier", function() return earlier == "loaded" end)
assert(#a.calls == theirs)

---------------------------------------------------------------- one machine in trouble, the other one streaming
local n = 0
local function streaming()
  n = n + 1
  b:push("orchestration.subscribeThread", { kind = "event", event = { type = "turn-item.updated",
    payload = { id = "live", type = "assistant_message", text = "part " .. n } } })
  wait("b streams", function() return api.thread(at.b).entries[2] and api.thread(at.b).entries[2].text == "part " .. n end)
  assert(state("b").status == "online" and b.connections == b.seen)
end
b.seen = b.connections
streaming()
a:stop()
offline("a", "")
local err
api.stop(at.a, function(e) err = e end)
assert(err == "a is offline" and api.thread(at.a))
streaming()
a:listen()
wait("a is back", online("a"))
streaming()
for _, trouble in ipairs({
  { "protocol 2", function() a.protocol = 1 end, function() a.protocol = 2 end },
  { "not a T3 server", function() a.body["/.well-known/t3/environment"] = "<html>" end, function() a.body = {} end },
  { "Invalid T3 response", function() a.body["/api/orchestration/shell"] = '{"projects":7}' end, function() a.body = {} end },
  { "HTTP error 503", function() a.status["/ws"] = 503 end, function() a.status = {} end },
}) do
  trouble[2]()
  a.socket:close()
  offline("a", trouble[1])
  streaming()
  trouble[3]()
  wait("a recovers from " .. trouble[1], online("a"))
end
a:write("garbage")
offline("a", "Invalid T3 response")
streaming()
wait("a is back", online("a"))
-- Rows with the wrong types don't break the merged lists.
a:push("orchestration.subscribeShell", { kind = "snapshot", snapshot = {
  projects = { { id = "p", title = 7 }, { id = 8 }, 9 },
  threads = { { id = "odd", title = "Odd", status = "idle", projectId = {}, modelSelection = { model = "m" } }, 5, { id = 6 },
    { id = "t", projectId = "p", title = "Still here", status = "idle", updatedAt = "soon", modelSelection = { model = "m" } } },
} })
wait("odd rows", function() return api.thread(at.a) and api.thread(at.a).title == "Still here" end)
assert(#api.threads() == 2 and #api.projects() == 2)
streaming()
-- One that accepts and never answers.
a.silent = true
a.socket:close()
wait("a hangs", function() return state("a").status == "connecting" end)
streaming()
a.silent = nil

---------------------------------------------------------------- another server at a paired address
api.shutdown()
a:stop()
a:listen()
a.id, a.received = "id-c", ""
api.start()
offline("a", "different T3 server", "unpaired")
assert(a.received ~= "" and not a.received:find("token", 1, true) and not a.received:find("Authorization", 1, true))
wait("b", online("b"))
local seen = a.connections
vim.wait(500)
assert(a.connections == seen, "it does not try again")

---------------------------------------------------------------- addresses
-- The name says nothing: what counts is the address it resolves to, each time.
api.shutdown()
a.id = "id-a"
local getaddrinfo, new_tcp = uv.getaddrinfo, uv.new_tcp
local resolved, tried = {}, {}
uv.getaddrinfo = function(_, _, _, cb)
  cb(nil, vim.tbl_map(function(ip) return { addr = ip } end, resolved))
  return {}
end
-- Note where a connection would go, and send the ones to loopback for real.
uv.new_tcp = function()
  local tcp = new_tcp()
  return setmetatable({}, { __index = function(_, method)
    return function(_, ...)
      if method == "connect" then
        local ip, port, cb = ...
        tried[#tried + 1] = ip
        if ip ~= "127.0.0.1" then return cb("ECONNREFUSED") end
        return tcp:connect(ip, port, cb)
      end
      return tcp[method](tcp, ...)
    end
  end })
end
require("neotea").setup({ environments = { { name = "a", url = "http://desktop.example.ts.net:" .. a.port } } })
local refused = { "10.0.0.1", "192.168.1.5", "172.17.0.1", "8.8.8.8", "100.63.255.255", "100.128.0.0", "0.0.0.0", "128.0.0.1",
  "169.254.1.1", "::", "fe80::1", "fd7a:115c:a1e1::1", "fd7a:115c::a1e0", "::ffff:100.64.0.1", "::ffff:127.0.0.1" }
a.received = ""
for _, ip in ipairs(refused) do
  resolved = { ip }
  api.start()
  offline("a", "not a Tailscale one")
  assert(#tried == 0, "connected to " .. ip)
  api.shutdown()
end
for _, ip in ipairs({ "100.64.0.0", "100.127.255.255", "fd7a:115c:a1e0::1", "127.8.9.1", "::1" }) do
  resolved, tried = { "192.168.1.5", ip }, {}
  api.start()
  offline("a", "Cannot connect")
  assert(vim.deep_equal(tried, { ip }), ip)
  api.shutdown()
end
-- A Tailscale name has two addresses, and T3 may listen on one of them.
resolved = { "fd7a:115c:a1e0::1", "127.0.0.1" }
api.start()
wait("second address", online("a"))
-- The name moves while connected: the next connection is refused.
resolved, tried = { "192.168.1.5" }, {}
a.socket:close()
offline("a", "not a Tailscale one")
assert(#tried == 0)
api.shutdown()
uv.getaddrinfo, uv.new_tcp = getaddrinfo, new_tcp

for _, url in ipairs({ "https://a.ts.net", "ftp://a", "a:1", "http://a:99999", "http://u:p@a:1", "http://a/pair#token=SECRET", "http://a\r\nX: y" }) do
  require("neotea").setup({ environments = { { name = "a", url = url } } })
  api.start()
  offline("a", "must look like")
  assert(not state("a").message:find("SECRET", 1, true))
  api.shutdown()
end
a:stop()
b:stop()
vim.fn.delete(dir, "rf")
