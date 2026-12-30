-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
-- packages/client-runtime/src/state/threadVisits.test.ts
local check, finish = dofile("tests/t3.lua")
local visits, session, stream, connection, ready = {}, {}
local function at(n) return ("2026-01-01T00:00:%02d.000Z"):format(n) end
local row = { id = "thread-completion", title = "Thread", status = "running", modelSelection = { model = "test" },
  updatedAt = at(10), lastVisitedAt = at(0) }
local shell = { projects = {}, threads = { row } }
function session.rpc(name, args, cb)
  if name == "orchestration.subscribeShell" then stream = cb end
  if args.type == "thread.visit" then
    table.insert(visits, { args.threadId, args.visitedAt, args.opened })
    cb("Rejected")
  end
end
function session.get(_, cb)
  cb(nil, { projection = { visibleTurnItems = {}, providerTurns = {}, providerThreads = {}, runs = {}, runtimeRequests = {} } })
end
package.loaded["neotea.connection"] = {
  new = function(_, status, online)
    connection, ready = status, online
    return { start = function() end, stop = function() end }
  end,
}
require("neotea").setup({ environments = { { name = "here" } } })
local api = require("neotea.api")
local function update(n, status, completed)
  row = vim.tbl_extend("force", row, { updatedAt = at(n), status = status, latestRunCompletedAt = completed })
  shell.threads[1] = row
  stream(nil, { kind = "thread.updated", location = "active", thread = row })
end
api.start()
api.watch("here/" .. row.id)
check("waits for the shell", #visits, 0)
ready(session, shell)
api.watch("here/" .. row.id)
update(11, "running")
update(12, "running")
-- No periodic visits in neotea. Check the immediate opens and completions.
check("records the open once, then throttles streaming visits", visits, { { row.id, at(10), true } })
connection("offline")
ready(session, shell)
check("retries a failed visit when the same shell returns after reconnect", visits[2], { row.id, at(12), true })
update(20, "completed", at(20))
check("sends an unseen completion without waiting for the throttle",
  { visits[3], api.thread("here/" .. row.id).status }, { { row.id, at(20), false }, "idle" })
api.watch(nil)
update(30, "completed", at(30))
check("drops a pending visit when the thread is no longer viewed", { #visits, api.thread("here/" .. row.id).status }, { 3, "done" })
finish()
