-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
-- packages/shared/src/orchestrationV2Timeline.test.ts / point and indexed visibility
-- Lua uses one indexed path. Stop requests pair results but have no row of their own.
local check, finish = dofile("tests/t3.lua")
local entries = require("neotea.entries")
local run, node = "run:timeline-visibility", "node:timeline-visibility"
local other, other_node = run .. ":other", node .. ":other"
local function stop(id, r, n)
  return { type = id == "result" and "run_interrupt_result" or "run_interrupt_request", id = id, runId = r, nodeId = n }
end
local result, request = stop("result", run, node), stop("request", run, node)
for _, case in ipairs({
  { "hides unpaired interruption results from superseded attempts", "running", "superseded", { result }, false },
  { "keeps paired superseded results", "running", "superseded", { request, result }, true },
  { "unless the run is rolled back", "rolled_back", "superseded", { request, result }, false },
  { "keeps interruption results from terminal attempts without a request", "interrupted", "interrupted", { result }, true },
}) do
  local rows = entries.build(case[4], { [run] = { status = case[2] } }, {}, nil, { [node] = { runId = run, status = case[3] } })
  check(case[1], #rows == 1, case[5])
end

-- keeps the correct transcript rows for $status runs (started $startedAt)
local function user(id, intent, r)
  return { type = "user_message", id = id, inputIntent = intent, runId = r, nodeId = node }
end
local items = {
  user("queued", "queued_turn", run), user("start", "turn_start", run), user("steer", "steer", run),
  user("promoted", "promoted_queued_to_steer", run), user("legacy", nil, run),
  { type = "assistant_message", id = "assistant", inputIntent = "queued_turn", runId = run, nodeId = node },
  request, result, user("null", "queued_turn"), user("missing", "queued_turn", other),
}
local rest = "start steer promoted legacy assistant result null missing"
local all = "queued " .. rest
for _, case in ipairs({
  { "preparing", all }, { "starting", all }, { "running", all }, { "waiting", all },
  { "completed", all }, { "interrupted", all }, { "failed", all }, { "queued", rest },
  { "cancelled", rest }, { "cancelled", all, "2026-11-23T06:11:54.535Z" }, { "rolled_back", "null missing" },
}) do
  local rows = entries.build(items, { [run] = { status = case[1], startedAt = case[3] } }, {})
  check(case[1] .. (case[3] or ""), table.concat(vim.tbl_map(function(e) return e.id end, rows), " "), case[2])
end

-- matches superseded roots and requests for $name results, in either order
local attempt = { status = "superseded", runId = run }
for _, case in ipairs({
  { "unpaired", run, node, false }, { "other run", other, node, true }, { "unknown root", run, "node:unknown", true },
  { "other request", run, node, false, other }, { "paired request", run, node, true, run },
}) do
  local answers = {}
  for i = 1, 2 do
    local pair = { stop("result", case[2], case[3]) }
    if case[5] then table.insert(pair, i, stop("request", case[5], other_node)) end
    answers[i] = #entries.build(pair, {}, {}, nil, { [node] = attempt, [other_node] = attempt }) == 1
  end
  check(case[1], answers, { case[4], case[4] })
end
finish()
