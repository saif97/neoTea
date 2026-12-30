-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
local check, finish = dofile("tests/t3.lua")
local view, entries = require("neotea.view"), require("neotea.entries")
local function item(n, run, name)
  return { type = "command_execution", id = name or "item-" .. n, ordinal = n + 1,
    threadId = "thread", runId = run, input = "cmd-" .. n, output = "out-" .. n, status = "completed" }
end
local function rows(items)
  local result = {}
  for _, value in ipairs(items) do
    local r = type(value) == "number" and item(value) or value
    result[#result + 1] = { sourceThreadId = r.threadId, sourceItemId = r.id, item = r, visibility = "local" }
  end
  return result
end
local function snapshot(items, runs, requests)
  local v = { id = "thread" }
  view.snapshot(v, { hasMoreHistory = true, historyCursor = "before", projection = {
    runs = runs or {}, runtimeRequests = requests or {}, providerTurns = {}, providerThreads = {},
    visibleTurnItems = rows(items),
  } })
  return v
end
local function event(v, payload)
  view.update(v, { kind = "event", event = { type = payload.type and "turn-item.updated" or "run.updated", payload = payload } })
end
local function ids(v)
  return table.concat(vim.tbl_map(function(i) return i.id end, v.items), " ")
end
local function visible(v)
  local result = {}
  for _, e in ipairs(entries.build(v.items, v.runs, v.requests)) do
    if e.steps then
      for _, s in ipairs(e.steps) do table.insert(result, s.id) end
    else table.insert(result, e.id) end
  end
  return table.concat(result, " ")
end
-- packages/client-runtime/src/state/threadHistoryMerge.test.ts
for _, case in ipairs({
  { "fills activity around partial messages in canonical order and preserves live edits", { 1, 3, 4 }, { 0, 1, 2, 3 }, 1, "item-0 item-1 item-2 item-3 item-4" },
  { "prepends older rows and dedupes by source identity", { 2, 3 }, { 0, 1, 2 }, 2, "item-0 item-1 item-2 item-3" },
  { "retains merged older rows when a live turn-item update arrives", { 2, 3 }, { 0, 1 }, 3, "item-0 item-1 item-2 item-3", true },
}) do
  local v, changed = snapshot(case[2]), item(case[4])
  changed.title, changed.output = "newer live title", "streamed"
  if not case[6] then event(v, changed) end
  view.history(v, { items = rows(case[3]) })
  if case[6] then event(v, changed) end
  check(case[1], { ids(v), v.items[v.index[changed.id]] == changed, v.cursor }, { case[5], true })
end

-- fills inherited activity without confusing identical item IDs from different source threads
local function inherited(n)
  local row = rows({ n })[1]
  row.sourceThreadId, row.visibility = "fork-source", "inherited"
  return row
end
local preview = inherited(1)
preview.item.title = "newer inherited title"
local v = snapshot({})
view.history(v, { items = { preview, rows({ 1 })[1] } })
for _ = 1, 2 do view.history(v, { items = { inherited(0), inherited(1) } }) end
event(v, item(1))
check("fills inherited activity", vim.tbl_map(function(i) return { i.threadId, i.input, i.title } end, v.items), {
  { "fork-source", "cmd-0" }, { "fork-source", "cmd-1", "newer inherited title" }, { "thread", "cmd-1" },
})

-- keeps a pending question actionable when paging a %s run. Rolled-back rows
-- stay hidden. neotea has no out-of-transcript request tray.
for _, status in ipairs({ "completed", "rolled_back" }) do
  local run = "question-run"
  local card = { id = "item-question", runId = run, type = "user_input_request", requestId = "request-question",
    threadId = "thread", status = "running", responseMode = "message",
    questions = { { id = "scope", header = "Scope", question = "Which scope?", options = {} } } }
  v = snapshot({ 5 }, { { id = run, status = status } }, { { id = card.requestId, status = "pending" } })
  view.history(v, { items = rows({ 0, item(1, run), card }) })
  local projected = entries.build(v.items, v.runs, v.requests)
  check("pending question / " .. status, { visible(v), v.requests[card.requestId].status, projected[3] and projected[3].pending },
    status == "completed" and { "item-0 item-1 item-question item-5", "pending", true } or { "item-0 item-5", "pending" })
end

-- packages/client-runtime/src/state/orchestrationV2Projection.test.ts
local function command(id, ordinal, run) return item(ordinal - 1, run or "run", "item-" .. id) end
local running = { id = "run", status = "running" }
v = snapshot({ command("queued-future", 300) }, { running })
event(v, command("active-assistant", 201))
check("inserts live turn items by authoritative ordinal", ids(v), "item-active-assistant item-queued-future")

local parent = command("inherited", 0)
parent.threadId = "parent"
v = snapshot({ parent, command("a", 1), command("b", 2), command("c", 2) }, { running })
for _, case in ipairs({ { 2, "item-a item-b item-c" }, { 3, "item-b item-c item-a" } }) do
  local moved = command("a", case[1])
  event(v, moved)
  check("moves an updated item to its new ordinal / " .. case[1],
    { ids(v), v.items[v.index[moved.id]] == moved }, { "item-inherited " .. case[2], true })
end

local queued, steer = "run-queued", "run-steer"
local finished = { id = steer, status = "completed" }
local function window(status)
  return snapshot({ command("steer-user", 3000001, steer), command("steer-reply", 3000002, steer) },
    { { id = queued, status = status }, finished })
end
v = window("queued")
event(v, command("queued-user", 2000001, queued))
event(v, { id = queued, status = "running" })
event(v, command("queued-reply", 2000002, queued))
event(v, { id = queued, status = "completed" })
check("shows a queued run that starts after a newer steer raised the watermark", ids(v),
  "item-queued-user item-queued-reply item-steer-user item-steer-reply")
v = window("running")
event(v, command("running-reply", 2000003, queued))
check("keeps a running run's item when the window starts after its earlier items", ids(v),
  "item-running-reply item-steer-user item-steer-reply")
for _, case in ipairs({
  { "keeps an item of a run already in the window", steer, "item-first item-late item-later" },
  { "drops an item of a finished run outside the window", "run", "item-first item-later" },
}) do
  v = snapshot({ command("first", 3000001, steer), command("later", 3000003, steer) }, { finished, { id = "run", status = "completed" } })
  event(v, command("late", 3000002, case[2]))
  check(case[1] .. " that arrives below the watermark", ids(v), case[3])
end

-- hides a steer that fell back to the queue until its run starts
local prompt = { type = "user_message", id = "item-steer", inputIntent = "steer", ordinal = 101, runId = "run", threadId = "thread" }
local held = vim.tbl_extend("force", prompt, { runId = queued, inputIntent = "queued_turn", status = "pending" })
local start = { id = queued, status = "starting" }
local dispatched = vim.tbl_extend("force", held, { status = "completed" })
for _, case in ipairs({
  { "item first", { dispatched, start }, "item-steer item-reply" },
  { "run first", { start, dispatched }, "item-steer item-reply" },
  { "cancelled", { { id = queued, status = "cancelled" } }, "item-reply" },
}) do
  v = snapshot({ prompt, command("reply", 102) }, { running })
  event(v, { id = queued, status = "queued" })
  event(v, held)
  local before = visible(v)
  for _, e in ipairs(case[2]) do event(v, e) end
  check("requeued steer / " .. case[1], { before, visible(v) }, { "item-reply", case[3] })
end
local inherited_row = inherited(1)
inherited_row.item.runId = "run"
v = snapshot({ command("local", 2) }, { running })
view.history(v, { items = { inherited_row } })
event(v, { id = "run", status = "rolled_back" })
check("removes only hidden local items while preserving inherited rows", #entries.build(v.items, v.runs, {}), 1)
finish()
