-- What the info card asks for, and subagents' threads, against real sockets.
local server = dofile("tests/server.lua")
local dir = server.sandbox()
local T1 = "2026-01-01T00:00:00.000Z"
local T2, T3 = "2026-01-01T01:00:00.000Z", "2026-01-01T02:00:00.000Z"
local function row(id, fields)
  return vim.tbl_extend("force", { id = id, title = id, status = "idle", projectId = "p", updatedAt = T1,
    providerInstanceId = "claudeAgent", modelSelection = { model = "sample", instanceId = "claudeAgent" } }, fields or {})
end
local function child(id) return row(id, { lineage = { relationshipToParent = "subagent", parentThreadId = "t" } }) end
local function agent(id, status, fields)
  return vim.tbl_extend("force", { id = "node-" .. id, title = id, status = status, childThreadId = id, startedAt = T1,
    updatedAt = T1, prompt = "long" }, fields or {})
end
local box = server.new({ id = "env-box", token = "TOKEN",
  shell = { snapshotSequence = 1, projects = { { id = "p", title = "P", workspaceRoot = "/work/p" } },
    threads = { row("t"), child("old"), child("new"), child("live"), row("w", { worktreePath = "/work/w" }) } } })
box.bounded.projection.subagents = { agent("old", "completed", { completedAt = T2 }), agent("live", "running"),
  agent("new", "failed", { completedAt = T3 }), agent("gone", "completed", { completedAt = T1 }) }
local replies = {
  ["server.getHostResources"] = { cpuUtilization = 0.5, availableMemoryBytes = 3, totalMemoryBytes = 8, diskFreeBytes = vim.NIL,
    diskTotalBytes = vim.NIL },
  ["server.getConfig"] = { providers = {
    { instanceId = "codex", usageLimits = { windows = { { label = "Other", usedPercent = 1 } } } },
    { instanceId = "claudeAgent", usageLimits = { windows = { { label = "Session", usedPercent = 38 }, { label = "Weekly", usedPercent = 120 } } } } } },
  ["review.getDiffPreview"] = { sources = { { kind = "branch-range", baseRef = "origin/main", diff = "+x",
    files = { { additions = 3, deletions = 1 }, { additions = 4, deletions = 0 } } } } },
}
box.answer = function(method) return replies[method] end
vim.fn.mkdir(dir .. "/neotea", "p")
local environment = { name = "box", url = box:url() }
require("neotea").setup({ environments = { environment } })
local env = require("neotea.config").environments[1]
vim.fn.writefile({ vim.json.encode({ environment = "env-box", token = "TOKEN", expires_at = os.time() + 9999 }) }, dir .. "/neotea/" .. env.file .. ".json")
local api = require("neotea.api")
local function wait(what, fn) assert(vim.wait(5000, fn, 5), "timed out: " .. what .. " " .. vim.inspect(api.environments())) end
local function id(own) return env.id .. "/" .. own end
local function ask(name, at, patch)
  local got
  api[name](at, function(err, value) got = { err = err, value = value } end, patch)
  wait(name, function() return got end)
  return got
end
api.start()
wait("online", function() return api.environments()[1].status == "online" end)

---------------------------------------------------------------- the card's numbers
assert(vim.deep_equal(ask("machine", id("t")).value, { cpu = 0.5, memory = { used = 5, total = 8 } }), "unknown values are left out")
assert(vim.deep_equal(ask("limits", id("t")).value, { { name = "Session", left = 62 }, { name = "Weekly", left = 0 } }))
assert(vim.deep_equal(ask("limits", id("p")).value, {}), "a project has no provider yet")
assert(vim.deep_equal(ask("changes", id("t")).value, { added = 7, removed = 1, base = "origin/main" }))
local function last() return box.calls[#box.calls].args end
assert(last().cwd == "/work/p" and last().metadataOnly == true)
assert(ask("changes", id("w"), true).value.patch == "+x" and last().cwd == "/work/w" and not last().metadataOnly)
replies["review.getDiffPreview"] = { sources = {} }
local none = ask("changes", id("t"))
assert(none.err == nil and none.value == nil, "nothing to compare with")
replies["review.getDiffPreview"] = "Not a git repository"
assert(ask("changes", id("t")).err == "Not a git repository")

---------------------------------------------------------------- subagents
local function listed() return vim.tbl_map(function(t) return t.title end, api.threads()) end
assert(#listed() == 2 and not vim.list_contains(listed(), "live"), "subagents stay out of the list")
assert(api.thread(id("live")).parent == id("t") and not api.thread(id("t")).parent)
api.watch(id("t"))
wait("loaded", function() return api.thread(id("t")).loaded end)
local function names() return vim.tbl_map(function(a) return a.title .. (a.running and "*" or "") end, api.thread(id("t")).subagents) end
assert(vim.deep_equal(names(), { "live*", "new", "old", "gone" }), vim.inspect(names()))
local all = api.thread(id("t")).subagents
assert(all[1].id == id("live") and all[4].id == nil, "one whose thread is gone can't be opened")
wait("stream", function() return box.streams["orchestration.subscribeThread"] end)
box:push("orchestration.subscribeThread", { kind = "event", sequence = 3,
  event = { type = "subagent.updated", payload = agent("live", "completed", { completedAt = "2026-01-01T03:00:00.000Z" }) } })
wait("it ends", function() return not api.thread(id("t")).subagents[1].running end)
assert(vim.deep_equal(names(), { "live", "new", "old", "gone" }))

-- A subagent opens like any thread, and keeps its entries when its row changes
api.watch(id("live"))
wait("subagent loaded", function() return api.thread(id("live")).loaded end)
assert(not api.thread(id("t")).subagents, "only the watched thread has them")
local renamed = child("live")
renamed.title = "renamed"
box:push("orchestration.subscribeShell", { kind = "thread.updated", location = "active", thread = renamed })
wait("renamed", function() return api.thread(id("live")).title == "renamed" end)
assert(api.thread(id("live")).loaded and #api.threads() == 2)
box:push("orchestration.subscribeShell", { kind = "project.updated", project = { id = "p", title = "Q" } })
wait("project renamed", function() return api.thread(id("live")).project == "Q" and api.thread(id("t")).project == "Q" end)
box:push("orchestration.subscribeShell", { kind = "thread.removed", threadId = "live" })
wait("removed", function() return not api.thread(id("live")) end)

api.shutdown()
assert(ask("machine", id("t")).err == "box is offline")
box:stop()
print("ok")
