local s, calls, sub = {}, {}, {}
local now, old = "2026-01-02T00:00:00.000Z", "2026-01-01T00:00:00.000Z"
local function row(id, fields)
  return vim.tbl_extend("force", { id = id, title = id, status = "completed", projectId = "p",
    updatedAt = now, modelSelection = { model = "sample", instanceId = "claudeAgent" } }, fields or {})
end
local project = { id = "p", title = "Project" }
local child = row("child", { lineage = { relationshipToParent = "subagent", parentThreadId = "t" },
  status = "waiting", pendingRuntimeRequest = { kind = "command" } })
local shell = { projects = { project }, snapshotSequence = 10, threads = {
  row("t", { status = "running" }), child, row("bad", { modelSelection = false }),
  row("side", { lineage = { sideChat = true } }), row("step", { lineage = { workflowStep = true } }),
  row("seen", { status = "failed", latestRunCompletedAt = old, lastVisitedAt = now }),
  row("unseen", { status = "failed", latestRunCompletedAt = now, lastVisitedAt = old }),
  row("never", { latestRunCompletedAt = now }), row("done", { latestRunCompletedAt = now, lastVisitedAt = old }),
  row("auth", { pendingRuntimeRequest = { kind = "auth_refresh" } }), row("renamed", { latestRunStartedAt = "2025-12-01T00:00:00Z" }),
} }
local function message(id, n) return { id = id, threadId = "t", ordinal = n, type = "user_message", text = id, runId = "r" } end
local data = { snapshotSequence = 12, latestLocalTurnOrdinal = 21, hasMoreHistory = true, historyCursor = "before",
  projection = { runs = { { id = "r", status = "running" } }, runtimeRequests = {}, providerThreads = {}, providerTurns = {},
    visibleTurnItems = { { item = message("first", 20) }, { item = { id = "bad", type = "command_execution" } } } } }
local history_error, bounded_error
function s.get(path, cb)
  if path:find("bounded") then return cb(bounded_error, data) end
  cb(history_error, { items = { { item = message("late", 10) }, { item = message("overlap", 12) } } })
end
local settings = { defaultModelSelection = { model = "sample" }, defaultThreadEnvMode = "worktree" }
local responses = {
  ["server.getConfig"] = { settings = settings },
  ["orchestration.launchThread"] = { threadId = "new" },
  ["orchestration.getTurnItem"] = { item = { type = "command_execution", input = "echo OK", output = "OK" } },
  ["orchestration.getThreadProjection"] = {
    runs = { { id = "a", status = "completed" }, { id = "b", status = "failed" }, { id = "c", status = "rolled_back" } },
    checkpoints = { { runId = "a", status = "ready", appRunOrdinal = 1 }, { runId = "b", status = "ready", appRunOrdinal = 2 },
      { runId = "c", status = "ready", appRunOrdinal = 3 }, { status = "ready", appRunOrdinal = 4 } },
  },
  ["orchestration.getFullThreadDiff"] = { diff = "+OK" },
}
function s.rpc(name, args, cb, stream)
  if stream then sub[name] = cb; return end
  if args.commandId then assert(#args.commandId == 32 and args.commandId:match("^[0-9a-f]+$")) end
  calls[#calls + 1] = args
  if args.type == "thread.visit" then return cb("Read only") end
  cb(nil, responses[name])
end
package.loaded["neotea.connection"] = { new = function(env, status, ready)
  s.env = env
  return { start = function() ready(s, shell); status("online") end, stop = function() end }
end }
require("neotea").setup({ environments = { { name = "my/box" } } })
local api = require("neotea.api")
local function id(own) return "my%2fbox/" .. own end
local function t() return api.thread(id("t")) end
local function update(kind, payload)
  sub["orchestration.subscribeThread"](nil, { kind = "event", event = { type = kind, payload = payload } })
end
local function change(r) sub["orchestration.subscribeShell"](nil, { kind = "thread.updated", location = "active", thread = r }) end
api.start()
assert(#api.threads() == 7 and not api.thread(id("side")) and api.thread(id("child")).parent == id("t") and not api.thread(id("step")))
assert(api.thread(id("seen")).status == "idle" and api.thread(id("unseen")).status == "failed")
assert(api.thread(id("never")).status == "idle" and api.thread(id("done")).status == "done")
assert(api.thread(id("auth")).status == "idle" and api.threads()[7].id == id("renamed"))
assert(t().status == "needs" and t().provider == "claude" and t().host == "my/box" and t().environment == "my%2fbox")
assert(api.projects()[1].id == t().project_id and api.projects()[1].environment == t().environment)
for _, provider in ipairs({ "codex", "cursor", "other" }) do
  change(row("t", { status = "running", providerInstanceId = provider == "other" and "custom" or provider }))
  assert(t().provider == provider)
end
child.pendingRuntimeRequest = nil
change(child)
assert(t().status == "working")
bounded_error = "HTTP 500"
api.watch(id("t"))
assert(t().entries[1].kind == "error" and api.environments()[1].status == "online")
bounded_error = nil
api.watch(id("t"))
assert(calls[#calls].type == "thread.visit" and calls[#calls].opened)
assert(t().loaded and #t().entries == 1)
local late = message("late", 10)
late.runId = "old"
update("turn-item.updated", late)
assert(#t().entries == 1)
update("turn-item.updated", message("overlap", 12))
update("turn-item.updated", message("next", 25))
update("turn-item.updated", message("middle", 23))
assert(t().entries[3].id == "middle")
history_error = "HTTP 400"
local result
local function done(err, value) result = err or value or true end
api.load_earlier(id("t"), done)
assert(result == history_error and #t().entries == 4 and t().has_earlier)
history_error = nil
api.load_earlier(id("t"), done)
assert(result == true and #t().entries == 5 and t().entries[1].id == "late" and t().entries[2].id == "overlap")
update("run.updated", { id = "r", status = "rolled_back" })
assert(#t().entries == 0)
sub["orchestration.subscribeThread"](nil, vim.tbl_extend("force", data, { kind = "snapshot" }))
assert(#t().entries == 1)
change(row("t", { latestRunCompletedAt = now }))
assert(calls[#calls].type == "thread.visit" and not calls[#calls].opened and calls[#calls].visitedAt)
update("turn-item.updated", { id = "q", type = "user_input_request", requestId = "q1", questions = {
  { id = "color", options = { { label = "Blue", value = "B" } } },
} })
local option = t().entries[2].questions[1].options[1]
assert(option.label == "Blue" and option.value == "B")
api.answer(id("t"), "q1", { color = { option.value, "custom" } }, done)
assert(vim.deep_equal(calls[#calls].answers.color, { "B", "custom" }))
api.answer(id("t"), "q1", { color = "Blue" }, done)
assert(calls[#calls].answers.color == "Blue")
api.step_detail(id("t"), "cmd", done)
assert(result.detail == "echo OK\n\nOK" and calls[#calls].itemId == "cmd")
api.diff(id("t"), done)
assert(result == "+OK" and calls[#calls].toTurnCount == 1)
local function launch(mode)
  api.create({ project_id = id("p"), text = "Hi" }, done)
  assert(result == id("new") and calls[#calls].projectId == "p" and calls[#calls].workspaceStrategy.type == mode and calls[#calls].generateTitle)
  if mode == "worktree" then assert(calls[#calls].workspaceStrategy.baseRef == "HEAD") end
end
launch("worktree")
project.defaultThreadEnvMode = "local"
launch("root")
settings.projectSettingsOverrides = { p = { defaultThreadEnvMode = "worktree" } }
launch("worktree")
local before = #calls
api.send(id("t"), "\233", done)
assert(result:find("UTF-8", 1, true) and #calls == before)

update("provider-thread.updated", { contextUsage = { usedTokens = 37, maxTokens = 100, updatedAt = now } })
update("provider-turn.updated", { tokenUsage = { usedTokens = 20, maxTokens = 100, updatedAt = old } })
local checkpoint = { id = "c", appRunOrdinal = 1, status = "ready", filesTotal = { additions = 3, deletions = 2 } }
update("checkpoint.captured", checkpoint)
update("checkpoint.captured", checkpoint)
assert(t().context.used == 37 and t().changes.added == 3 and t().changes.removed == 2)
local previous = t()
change(row("t", { title = "Renamed" }))
assert(t().title == "Renamed" and t().entries == previous.entries and t().context == previous.context)
-- T3 decides whether to start a queued message. There is no steer intent.
api.queue(id("t"), "later", done)
local queued = calls[#calls]
assert(queued.type == "message.dispatch" and queued.threadId == "t" and queued.text == "later")
assert(queued.dispatchMode.type == "queue_after_active" and queued.deliveryIntent == nil)
api.send(id("t"), "now", done)
assert(calls[#calls].dispatchMode.type == "start_immediately" and calls[#calls].deliveryIntent == "auto")
update("run.created", { id = "q2", status = "queued", userMessageId = "m2", ordinal = 2, queuePosition = 1 })
update("message.updated", { id = "m2", role = "user", text = "first" })
update("message.updated", { id = "m1", role = "user", text = "second" })
update("run.created", { id = "q1", status = "queued", userMessageId = "m1", ordinal = 1, queuePosition = 2 })
assert(#t().queue == 2 and t().queue[1].text == "first" and t().queue[2].text == "second")
api.queued(id("t"), "q1", "edit", "changed", done)
assert(calls[#calls].type == "queued-run.edit" and calls[#calls].text == "changed" and not calls[#calls].attachments)
api.queued(id("t"), "q2", "steer", "r", done)
assert(calls[#calls].type == "queued-message.promote-to-steer" and calls[#calls].targetRunId == "r" and calls[#calls].queuedRunId == "q2")
update("run.updated", { id = "q2", status = "running" })
assert(#t().queue == 1 and t().queue[1].id == "q1")
for _, action in ipairs({ "start", "cancel" }) do
  api.queued(id("t"), "q1", action, nil, done)
  assert(calls[#calls].type == "queued-run." .. action and calls[#calls].runId == "q1")
end
update("run.updated", { id = "q1", status = "cancelled" })
assert(#t().queue == 0)

-- Bounded snapshots retain queued messages even outside the visible timeline.
local function snapshot(projection)
  sub["orchestration.subscribeThread"](nil, vim.tbl_extend("force", data, { kind = "snapshot", projection = projection }))
end
local pending = vim.tbl_extend("force", data.projection, {
  runs = {
    { id = "active", status = "running", ordinal = 1 },
    { id = "later", status = "queued", userMessageId = "b", ordinal = 3, queuePosition = 2 },
    { id = "first", status = "queued", userMessageId = "a", ordinal = 2, queueHeld = true },
    { id = "auto", status = "queued", userMessageId = "c", ordinal = 4 },
  },
  messages = {
    { id = "a", role = "user", text = "one", context = { guest = {} } },
    { id = "b", role = "user", text = "two" },
    { id = "c", role = "user", text = "notice", notification = {} },
  },
})
snapshot(pending)
assert(#t().queue == 2 and t().queue[1].id == "first" and t().queue_held)
assert(not t().queue[1].editable and t().queue[2].editable and t().active_run == "active")
change(row("t", { activeRunId = "stale" }))
assert(t().active_run == "active" and t().queue_held and #t().queue == 2)
update("message.updated", { id = "b", role = "user", text = "edited" })
assert(t().queue[2].text == "edited")
update("run.updated", { id = "active", status = "completed", ordinal = 1 })
assert(not t().active_run and t().queue_held)
snapshot(data.projection)
assert(#t().queue == 0 and not t().queue_held)
update("run.created", pending.runs[2])
assert(#t().queue == 0, "snapshot discards stale message records")
update("message.updated", pending.messages[2])
assert(t().queue[1].text == "two")
local stale = sub["orchestration.subscribeThread"]
stale("Stream ended")
assert(not t().queue, "cannot modify a disconnected queue")
api.watch(id("t"))
snapshot(pending)
stale("Late error")
assert(#t().queue == 2, "old stream errors cannot clear a replacement queue")
snapshot(data.projection)

project.workspaceRoot = "/project"
change(row("t", { worktreePath = "/checkout" }))
responses["projects.searchEntries"] = { entries = { { path = "a b.lua" }, { path = "bad\npath" } } }
api.complete(id("t"), {}, "@", "a", done)
assert(calls[#calls].cwd == "/checkout" and calls[#calls].query == "a" and #result == 1 and result[1].word == "@a b.lua")
api.complete(id("p"), {}, "@", "a", done)
assert(calls[#calls].cwd == "/project")
responses["server.refreshProviders"] = { providers = {
  { instanceId = "other", skills = { { name = "alternate", enabled = true } } },
  { instanceId = "claudeAgent", workspaceSnapshots = {
    { cwd = "/checkout", skills = { { name = "review", enabled = true }, { name = "disabled", enabled = false },
      { name = "internal", enabled = true, userInvocable = false } }, slashCommands = { { name = "compact" }, { name = "help" } } }
  } },
} }
api.complete(id("t"), {}, "$", "", done)
assert(calls[#calls].instanceId == "claudeAgent" and #result == 1 and result[1].word == "$review")
api.complete(id("t"), {}, "/", "co", done)
assert(#result == 1 and result[1].word == "/compact")

-- The running provider can differ from the model selection. A draft has only a project and a picker choice.
change(row("t", { providerInstanceId = "other" }))
api.complete(id("t"), {}, "$", "", done)
assert(calls[#calls].instanceId == "other" and calls[#calls].cwd == "/project" and result[1].word == "$alternate")
settings.projectSettingsOverrides.p.defaultModelSelection = { instanceId = "claudeAgent", model = "sample" }
responses["server.getConfig"].providers = { { instanceId = "other", status = "ready", models = { { slug = "alt" } } } }
api.complete(id("p"), {}, "/", "", done)
assert(calls[#calls].instanceId == "claudeAgent" and calls[#calls].cwd == "/project" and #result == 0)
api.options(id("p"), {}, done)
api.complete(id("p"), { model = result.models[1].id }, "$", "", done)
assert(calls[#calls].instanceId == "other" and calls[#calls].cwd == "/project" and #result == 1)

local rpc, reply = s.rpc
s.rpc = function(_, _, cb) reply = cb end
api.complete(id("t"), {}, "$", "", done)
change(row("t", { worktreePath = "/checkout" }))
reply(nil, responses["server.refreshProviders"])
assert(result == "Workspace changed")
s.env.url = "http://box:1234"
local pair
api.complete(id("t"), {}, "@", "", function(err, _, prompt) result, pair = err, prompt end)
reply("The authenticated token is missing required scope: filesystem:read.")
assert(pair and result:find(":NeoteaPair my/box", 1, true))
s.rpc, s.env.url = rpc, nil

previous = t()
local reload
s.get = function(_, cb) reload = cb end
sub["orchestration.subscribeShell"](nil, { kind = "snapshot", snapshot = shell })
assert(t().loaded and t().has_earlier and t().entries == previous.entries and t().changes == previous.changes)
reload(nil, data)
assert(t().loaded and t().entries ~= previous.entries and not t().context)
sub["orchestration.subscribeThread"]("Stream ended")
assert(api.environments()[1].status == "online" and t().loaded)
reload = nil
api.watch(id("t"))
assert(reload)
