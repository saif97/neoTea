-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
local threads = require("neotea.threads")
local store = threads.new({ id = "here", name = "Here" })
local check, finish = dofile("tests/t3.lua")
local function row(id, status, fields)
  return vim.tbl_extend("force", { id = id, status = status, title = id,
    modelSelection = { instanceId = "codex", model = "gpt-5.4" } }, fields or {})
end
local function status(root, ...)
  store:shell({ projects = {}, threads = { root, ... } })
  return store:get(root.id).status
end
local function at(time) return "2026-03-09T" .. time .. ":00.000Z" end
local function task(kind, awaited, action)
  return { { taskId = "background-work", kind = kind, awaited = awaited, needsUserAction = action } }
end
local question = { kind = "user_input", createdAt = "2026-06-20T00:00:00.000Z" }
local approval = { kind = "command", createdAt = question.createdAt }

-- apps/web/src/components/Sidebar.logic.test.ts / resolveThreadStatusPill
-- neotea has one connection indicator. Working includes waiting and preparing,
-- needs includes questions and approvals, and failed includes usage limits.
local function terminal(visited, tasks, extra)
  return vim.tbl_extend("force", { latestRunRequestedAt = at("10:00"), latestRunStartedAt = at("10:00"),
    latestRunCompletedAt = at("10:05"), lastVisitedAt = at(visited), pendingBackgroundTasks = tasks }, extra or {})
end
for _, case in ipairs({
  { "presents cached running work / connected", "running", {}, "working" },
  { "keeps cached requests / approval", "running", { pendingRuntimeRequest = approval }, "needs" },
  { "keeps cached requests / question", "running", { pendingRuntimeRequest = question }, "needs" },
  { "shows completed when there is an unseen completion and no active blocker", "completed", terminal("10:04"), "done" },
  { "shows failed, not completed, when the unseen run failed", "failed", terminal("10:04"), "failed" },
  { "failed while watching", "failed", terminal("10:04", task("monitor", true)), "failed" },
  { "blocked on another thread", "running", terminal("10:04", task("monitor", true), { blockedOnThreadWait = true }), "working" },
  { "opened failure", "failed", terminal("10:06"), "idle" },
  { "usage limit still holds", "failed", terminal("10:06", nil, { lastErrorClass = "usage_limit" }), "failed" },
  -- packages/client-runtime/src/state/threadInbox.test.ts / resolveThreadListStatus
  { "prioritizes awaiting input over a running runtime", "running", { blockedOnThreadWait = true, pendingRuntimeRequest = question }, "needs" },
  { "reports worktree setup as preparing", "preparing", {}, "working" },
  { "failed only while the latest run failed", "completed", { lastError = "persisted" }, "idle" },
}) do check(case[1], status(row("root", case[2], case[3])), case[4]) end

-- Sidebar.logic.test.ts / unseen completion with background work
-- packages/shared/src/orchestrationV2PendingBackgroundWork.test.ts / backgroundWorkHoldsCompletion
for _, case in ipairs({
  { "dev server", task("command"), "done" }, { "awaited command", task("command", true), "working" },
  { "a subagent", task("subagent"), "working" },
}) do
  local r = row("root", "completed", { latestRunCompletedAt = "2026-06-20T01:00:00.000Z",
    lastVisitedAt = "2026-06-20T00:59:00.000Z", pendingBackgroundTasks = case[2] })
  local before = status(r)
  r.pendingBackgroundTasks = {}
  check("presents a completed thread with a " .. case[1] .. " roster", { before, status(r) }, { case[3], "done" })
end

-- packages/client-runtime/src/state/threadSnoozed.test.ts / hasUnseenRunFailure
-- dates a failure by its run, falling back to the run's start when it never completed
local function failed_at(t) return "2026-04-10T09:" .. t .. ".000Z" end
for _, case in ipairs({
  { "05:00", nil, "failed" }, { "05:00", "06:00", "idle" }, { "10:00", "06:00", "failed" },
  { nil, "06:00", "idle" }, { nil, "00:30", "failed" },
}) do
  check("failure date " .. tostring(case[1]) .. " / " .. tostring(case[2]), status(row("root", "failed", {
    latestRunRequestedAt = failed_at("00:00"), latestRunStartedAt = failed_at("01:00"),
    latestRunCompletedAt = case[1] and failed_at(case[1]), lastVisitedAt = case[2] and failed_at(case[2]),
  })), case[3])
end

-- packages/client-runtime/src/state/threadShell.test.ts / v2 thread shell lists
local function child(id, parent, state, request, fields)
  return row(id, state, vim.tbl_extend("force", { lineage = { parentThreadId = parent, relationshipToParent = "subagent" },
    pendingRuntimeRequest = request }, fields or {}))
end
local root = row("root", "completed")
local reviewer = child("review", "root", "running")
local fork = row("fork", "completed", { lineage = { parentThreadId = "root", relationshipToParent = "fork" } })
status(root, reviewer, fork)
check("publishes whole families and keeps only the parent and forks in navigation",
  { #threads.list({ store }), store.threads.fork ~= nil, store.threads.review == nil }, { 2, true, true })
local before, now = "2026-06-19T23:00:00.000Z", question.createdAt
for _, case in ipairs({
  { "running", nil, nil, "working" }, { "completed", before, nil, "idle" },
  { "queued", now, nil, "working" }, { "completed", now, nil, "needs" }, { "interrupted", before, now, "needs" },
}) do
  check("flags a live subagent question once its coordinator stops / " .. case[1] .. tostring(case[2]),
    status(row("root", case[1], { latestRunRequestedAt = case[2], latestRunCompletedAt = case[3] }),
      child("child", "root", "running", question)), case[4])
end
for _, state in ipairs({ "running", "completed" }) do
  local user_only = { kind = "user_input", blocking = true, userOnly = true, createdAt = now }
  check("flags the parent while a subagent waits on a user-only card / " .. state,
    status(root, child("child", "root", state, user_only)), "needs")
end
for _, request in ipairs({ question, { kind = "user_input", blocking = false }, approval }) do
  local side = row("side-chat", "running", { pendingRuntimeRequest = request,
    lineage = { sideChat = true, relationshipToParent = "fork", parentThreadId = "root" } })
  check("rolls a side chat's questions and approvals up to its parent row / " .. request.kind, status(root, side), "needs")
end
for _, case in ipairs({
  { nil, "needs" }, { "2026-12-07T11:00:00.000Z", "needs" }, { "2026-12-07T12:00:00.000Z", "working" },
}) do
  check("needs the user after the provider blocked tool calls, until they open the thread / " .. tostring(case[1]),
    status(row("root", "completed", { latestRunPermissionDenied = true, pendingBackgroundTasks = task("subagent"),
      latestRunCompletedAt = "2026-12-07T11:30:00.000Z", lastVisitedAt = case[1] })), case[2])
end
local waiting = row("root", "completed", { pendingBackgroundTasks = task("subagent") })
local login = { pendingBackgroundTasks = task("command", true, true) }
check("asks for input while the agent waits on work only the user can finish", status(row("root", "completed", login)), "needs")
check("brings a parent back from Working while a hidden child waits on the user to act",
  status(waiting, child("deploy", "root", "completed", nil, login)), "needs")
for _, case in ipairs({
  { "live", "running", approval, nil, "needs" }, { "background", "completed", approval, 1, "needs" },
  { "ended", "completed", approval, nil, "working" }, { "coordinator running", "running", question, nil, "working" },
  { "coordinator stopped", "running", question, nil, "needs", child("review", "root", "completed", nil, { latestRunRequestedAt = now }) },
}) do
  check("brings a parent back from Working while a nested subagent waits for approval / " .. case[1],
    status(waiting, case[6] or reviewer, child("review-helper", "review", case[2], case[3], { runningSubagentCount = case[4] })), case[5])
end

-- packages/client-runtime/src/state/threadSort.test.ts
local function sorted(rows)
  store:shell({ projects = {}, threads = rows })
  return table.concat(vim.tbl_map(function(t) return (t.id:gsub("^here/", "")) end, threads.list({ store })), " ")
end
local function stamp(id, t) return row(id, "completed", { updatedAt = t, createdAt = t }) end
local input = { stamp("a", at("10:00")), stamp("z", at("10:00")), stamp("invalid-a", "invalid"), stamp("invalid-z", "invalid") }
local order = sorted(input)
check("preserves references, input order and descending id ties for updated_at",
  { order, threads.list({ store })[1] == store:get("z"), input[1].id }, { "z a invalid-z invalid-a", true, "a" })
check("counts a turn completion as activity for auto-settled threads", sorted({
  row("message-only", "completed", { latestUserMessageAt = at("10:04") }),
  row("completed-later", "completed", { latestUserMessageAt = at("10:00"), latestRunCompletedAt = at("10:30") }),
}), "completed-later message-only")
-- Deliberate: the list ranks by activity, not T3's optional last-user-authored sort
-- ("user-wrote agent-posted") or persisted settlement timestamp (10:00).
check("orders last user message by what the user wrote / activity order here", sorted({
  row("agent-posted", "completed", { latestUserAuthoredMessageAt = at("10:00"), latestUserMessageAt = at("10:30") }),
  row("user-wrote", "completed", { latestUserAuthoredMessageAt = at("10:10"), latestUserMessageAt = at("10:10") }),
}), "agent-posted user-wrote")
status(row("settled", "completed", { settledAt = at("10:00"), latestUserMessageAt = at("11:00"), updatedAt = at("12:00") }))
check("prefers the persisted settlement stamp over later activity / activity here", store:get("settled").activity_at,
  require("neotea.entries").epoch(at("11:00")))
finish()
