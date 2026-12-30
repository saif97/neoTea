-- The message T3 suggests next, against real sockets.
local server = dofile("tests/server.lua")
local dir = server.sandbox()
local stream, events = "orchestration.subscribePromptSuggestion", "orchestration.subscribeThread"
local function row(id)
  return { id = id, title = id, status = "idle", projectId = "p", updatedAt = "2026-01-01T00:00:00.000Z",
    modelSelection = { model = "sample", instanceId = "claudeAgent" } }
end
local box = server.new({ id = "env-box", token = "TOKEN",
  shell = { snapshotSequence = 1, projects = { { id = "p", title = "P" } }, threads = { row("t"), row("u") } } })
local function run(id, ordinal, status) return { id = id, ordinal = ordinal, status = status } end
box.bounded.projection.runs = { run("r1", 1, "completed"), run("r2", 2, "completed"), run("r3", 3, "rolled_back") }
vim.fn.mkdir(dir .. "/neotea", "p")
require("neotea").setup({ environments = { { name = "box", url = box:url() } } })
local env = require("neotea.config").environments[1]
vim.fn.writefile({ vim.json.encode({ environment = "env-box", token = "TOKEN", expires_at = os.time() + 9999 }) },
  dir .. "/neotea/" .. env.file .. ".json")
local api = require("neotea.api")
local function wait(what, fn) assert(vim.wait(5000, fn, 5), "timed out: " .. what) end
local id = env.id .. "/t"
local function is(want) wait("suggestion " .. tostring(want), function() return api.thread(id).suggestion == want end) end
local seq = 2
local function event(kind, payload)
  seq = seq + 1
  box:push(events, { kind = "event", sequence = seq, event = { type = kind, payload = payload } })
end

api.start()
wait("online", function() return api.environments()[1].status == "online" end)

-- One that comes before the thread has loaded
box.hold = "/api/orchestration/threads/t/bounded"
api.watch(id)
wait("stream", function() return box.streams[stream] and box.release end)
box:push(stream, { runId = "r2", text = " run\27[31m the tests\n" })
vim.wait(50)
box.release()
is("run the tests")

-- Taken back, malformed, or for another run
box:push(stream, vim.NIL)
is(nil)
box:push(stream, { runId = "r2", text = "again" })
is("again")
box:push(stream, { runId = "r2", text = 5 })
is(nil)
box:push(stream, { runId = "r2", text = "again" })
is("again")
box:push(stream, { runId = "r1", text = "old" })
is(nil)
box:push(stream, { runId = "r2", text = "again" })
is("again")

-- The next turn ends it, and one for that turn waits until it has completed
event("run.created", run("r4", 4, "running"))
is(nil)
box:push(stream, { runId = "r4", text = "next" })
vim.wait(50)
assert(not api.thread(id).suggestion, "the run still works")
event("run.updated", run("r4", 4, "completed"))
is("next")

-- A new row for the thread keeps it, and a stream that ends breaks nothing
local renamed = row("t")
renamed.title = "renamed"
box:push("orchestration.subscribeShell", { kind = "thread.updated", location = "active", thread = renamed })
wait("renamed", function() return api.thread(id).title == "renamed" end)
assert(api.thread(id).suggestion == "next")
box:exit(box.streams[stream], "no such method")
vim.wait(50)
assert(api.environments()[1].status == "online" and #api.thread(id).entries == 0, "no error shows")

-- Leaving the thread drops it
api.watch(env.id .. "/u")
assert(not api.thread(id).suggestion)
api.shutdown()
box:stop()
print("ok")
