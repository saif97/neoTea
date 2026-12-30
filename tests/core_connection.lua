-- One environment, this machine: signing in, streaming, bad data and reconnecting.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function file(path, lines) vim.fn.writefile(lines, dir .. path) end
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end

file("/bin/t3", { "#!/bin/sh", "echo \"$*\" >> " .. dir .. "/issued", "printf secret-token" })
vim.fn.setfperm(dir .. "/bin/t3", "rwx------")
local server = Server.new({ id = "server-1", token = "secret-token" })
file("/.t3/userdata/server-runtime.json", { vim.json.encode({ origin = server:url() }) })
file("/.t3/userdata/environment-id", { "server-1" })
local function issued() return #vim.fn.readfile(dir .. "/issued") end

local thread = { id = "t", projectId = "p", title = "SURROGATE", status = "completed",
  latestRunCompletedAt = "2020-01-02T00:00:00Z", modelSelection = { model = "sample" } }
server.shell.threads = { thread, vim.tbl_extend("force", thread, { id = "child", lineage = { relationshipToParent = "subagent" } }) }
server.shell.projects = { { id = "p", title = "Demo" } }
local function text(value)
  server.bounded.snapshotSequence = server.bounded.snapshotSequence + 1
  server.bounded.projection.visibleTurnItems = { { item = { id = "a", type = "user_message", text = value } } }
end

-- Token files from before several machines are removed, and nothing else is.
vim.fn.mkdir(dir .. "/neotea", "p")
local old = ("0a"):rep(32)
for _, name in ipairs({ old, old .. ".json", old:sub(2) }) do file("/neotea/" .. name, { "old" }) end
local api = require("neotea.api")
local here = api.environments()[1]
assert(#api.environments() == 1 and here.name == vim.uv.os_gethostname() and here.status == "offline" and not here.url)
local id = here.id .. "/t"
local function state() return api.environments()[1] end
local function online() return state().status == "online" end
local function offline(message)
  wait(message, function() return state().status == "offline" and (state().message or ""):find(message, 1, true) end)
end
local function first() local t = api.thread(id); return t and t.loaded and t.entries[1] and t.entries[1].text end

text("one")
api.watch(id)
api.start()
api.start()
wait("online", function() return online() and first() == "one" end)
assert(#api.threads() == 1 and api.thread(id).project == "Demo" and api.thread(id).title == [[😀�\ud83d�]])
assert(issued() == 1 and not vim.fn.readfile(dir .. "/issued")[1]:find("secret", 1, true))
assert(not vim.uv.fs_stat(dir .. "/neotea/" .. old))
for _, name in ipairs({ old .. ".json", old:sub(2) }) do assert(vim.uv.fs_unlink(dir .. "/neotea/" .. name)) end
local token = vim.fn.glob(dir .. "/neotea/*", false, true)
assert(vim.fn.readfile(dir .. "/issued")[1]:find("--scope filesystem:read", 1, true))
assert(#token == 1 and vim.fn.getfperm(token[1]) == "rw-------")
assert(vim.json.decode(vim.fn.readfile(token[1])[1]).environment == "server-1")
-- The first request asks who the server is and carries no token.
assert(server.received:match("^(.-)\r\n\r\n"):find("^GET /%.well%-known/t3/environment ")
  and not server.received:match("^(.-)\r\n\r\n"):find("Authorization", 1, true))

-- A lost connection fails what was sent, keeps what is shown and comes back.
server.answer = function() return false end
local failed
api.send(id, "hello", function(err) failed = err; error("consumer error") end)
wait("sent", function() return server.calls[#server.calls].args.type == "message.dispatch" end)
text("two")
server.answer = nil
server.socket:close()
wait("told", function() return failed end)
assert(state().status == "offline" and first() == "one")
wait("reconnected", function() return online() and first() == "two" end)
assert(issued() == 1)

-- Replies and streams. An error in a callback stays there.
local called
api.stop(id, function() called = true; error("consumer error") end)
wait("stopped", function() return called end)
server:push("orchestration.subscribeShell", { kind = "snapshot", resolvedRepositoryIdentityRoots = {}, snapshot = { projects = {}, threads = {} } })
local reply = { type = "assistant_message", id = "reply", text = "Partial", streaming = true, runId = "r" }
local function event(kind, payload) server:push("orchestration.subscribeThread", { kind = "event", event = { type = kind, payload = payload } }) end
event("run.created", { id = "r", status = "running" })
event("turn-item.updated", reply)
wait("partial", function() return #api.thread(id).entries == 2 end)
assert(api.thread(id).entries[2].streaming)
reply.text, reply.streaming = "Complete", false
event("turn-item.updated", reply)
event("run.updated", { id = "r", status = "completed" })
wait("complete", function() return api.thread(id).entries[2].text == "Complete" end)
assert(#api.thread(id).entries == 2 and not api.thread(id).entries[2].streaming and online())
api.watch(nil)
assert(not api.thread(id).loaded)
require("neotea.cache").forget("server-1", "t")
server.status["/api/orchestration/threads/t/bounded"] = 500
api.watch(id)
wait("thread error", function() return api.thread(id).entries[1] ~= nil end)
assert(api.thread(id).entries[1].kind == "error" and online())

-- An error text can't carry the token or control characters.
server.answer = function() return false end
local shown
api.settle(id, true, function(err) shown = err end)
wait("settle", function() return server.calls[#server.calls].args.type == "thread.settle" end)
server:exit(server.calls[#server.calls].id, "bad \27[31mred\nsecret-token")
wait("refused", function() return shown end)
assert(shown == "T3 rejected the request")
server.answer = nil

server:write("bad")
offline("protocol 2")
wait("back", online)
server:exit(server.streams["orchestration.subscribeShell"], "Shell \27[31mfailed")
offline("Shell failed")
wait("back", online)
local socket = server.socket
api.shutdown()
wait("closed", function() return socket:is_closing() end)

-- A rejected token is replaced once. A new one that is rejected too needs an explicit restart.
server.token = "other"
local before = server.connections
api.start()
offline("newly issued")
assert(issued() == 2)
local after = server.connections
vim.wait(1200)
assert(server.connections == after and after > before)
server.token = "secret-token"
api.start()
wait("restarted", online)
api.shutdown()

-- Another program on T3's port, or a T3 with another home, gets no token.
server.id, server.received = "server-2", ""
api.start()
offline("different T3 server")
assert(not server.received:find("secret", 1, true) and not server.received:find("Authorization", 1, true))
-- T3 was set up anew: its own files agree, so the old token is replaced without asking.
api.shutdown()
file("/.t3/userdata/environment-id", { "server-2" })
api.start()
wait("new home", online)
assert(issued() == 4)
api.shutdown()
server:stop()
vim.fn.delete(dir, "rf")
