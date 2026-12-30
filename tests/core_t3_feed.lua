-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
-- packages/client-runtime/src/work-log/threadFeed.test.ts
local check, finish = dofile("tests/t3.lua")
local entries, view = require("neotea.entries"), require("neotea.view")
local function at(n) return "2026-06-20T00:00:0" .. n .. ".000Z" end
local user = { id = "user", type = "user_message", runId = "run-1", startedAt = "2026-05-20T00:00:01.000Z" }
local command = { id = "command", type = "command_execution", runId = "run-2", input = "vp check",
  output = "ok", startedAt = at(2), completedAt = at(2) }
local done = { id = "assistant", type = "assistant_message", runId = "run-2", text = "Done", startedAt = at(3), completedAt = at(3) }
local rows = entries.build({ user, command, done }, {}, {})
check("times a run from its own rows when the prompt above it is another run's", rows[2].seconds, 1)
local function time(item, n) return vim.tbl_extend("force", item, { startedAt = at(n), completedAt = at(n) }) end
rows = entries.build({ time(user, 3), time(command, 1), time(done, 2) }, {}, {})
check("preserves authoritative V2 order instead of sorting reconstructed collections",
  { rows[1].id, rows[2].steps[1].id, rows[3].id }, { "user", "command", "assistant" })
local active = { ["run-2"] = { status = "running", startedAt = at(1) } }
local function stream(text)
  return entries.build({ user, command, vim.tbl_extend("force", done, { streaming = true, text = text }) }, active, {})
end
local first, later = stream("Done"), stream("Still working")
check("retains unchanged rows while the assistant streams",
  { first[1] == later[1], first[2].steps[1] == later[2].steps[1], first[3] ~= later[3] }, { true, true, true })

for _, case in ipairs({
  { "keeps historical plan detail accessible from its paged turn item",
    { type = "proposed_plan", markdown = "Full historical plan text" }, "Full historical plan text", false },
  { "marks compacted reasoning as expandable detail-fetch",
    { type = "reasoning", text = "Single-line reasoning preview…", textOmitted = true }, "Single-line reasoning preview…", true },
  { "fetches full detail for compacted subagent items",
    { type = "subagent", prompt = "", promptOmitted = true, result = "Preview result…", resultOmitted = true }, "Preview result…", true },
}) do
  local step = entries.step(case[2])
  check(case[1], { step.detail, step.deferred }, { case[3], case[4] })
end
check("labels a running command without command text by its status",
  entries.step({ type = "command_execution", status = "running", input = "", title = "Ran command" }).label, "Running command")
for _, level in ipairs({ "info", "warning", "error", false }) do
  local item = { id = "notice", type = "system_notice", level = level or nil, message = "Extension notice" }
  check("renders " .. tostring(level) .. " system notice severity / text only", entries.build({ item }, {}, {})[1].text, "Extension notice")
end

-- shows a compact command as one mobile divider before, during, and after compaction
-- Test shared row visibility only. A note has no mobile divider, icon or locale.
local prompt = { type = "user_message", id = "prompt", text = "/compact", runId = "run-2", idleCompaction = "onReturn" }
local stop = { type = "run_interrupt_result", id = "interrupt-result", status = "interrupted", runId = "run-2" }
local function compact(id, status) return { id = id, type = "compaction", status = status, runId = "run-2" } end
for _, case in ipairs({
  { "before", { prompt }, "prompt" },
  { "running", { prompt, compact("c", "running") }, "c" },
  { "completed", { prompt, compact("c", "completed") }, "c" },
  { "failed", { prompt, compact("c", "failed") }, "c" },
  { "shows a skipped compaction as one stopped row, without a separate interrupted row",
    { prompt, compact("c", "interrupted"), stop }, "c" },
  { "keeps the interrupted row for a compaction stopped before its provider started", { prompt, stop }, "prompt interrupt-result" },
  { "collapses adjacent non-failed compaction rows in the same run", { compact("c1", "completed"), compact("c2", "running") }, "c2" },
  { "keeps failures", { compact("c1", "failed"), compact("c2", "running") }, "c1 c2" },
}) do
  local feed = entries.build(case[2], active, {})
  check(case[1], table.concat(vim.tbl_map(function(e) return e.id end, feed), " "), case[3])
end

-- packages/client-runtime/src/state/orchestrationV2Projection.test.ts / compacted reasoning live settle
local full = "**Old heading**\n\n" .. ("Full live reasoning trace streamed to an open row. "):rep(10)
local corrected = "**Correct heading**\nFull live reasoning trace…"
for _, case in ipairs({
  { "keeps streamed text when the preview agrees", "**Old heading**\nFull live reasoning trace…", full },
  { "shows the preview when settled text was corrected", corrected, corrected },
}) do
  local v = { id = "thread" }
  view.snapshot(v, { projection = { visibleTurnItems = {}, runs = {}, runtimeRequests = {}, providerThreads = {}, providerTurns = {} } })
  for _, item in ipairs({
    { text = full, streaming = true, status = "running" },
    { text = case[2], streaming = false, status = "completed", textOmitted = true },
  }) do
    item.id, item.type = "reasoning-live-settle", "reasoning"
    view.update(v, { kind = "event", event = { type = "turn-item.updated", payload = item } })
  end
  check(case[1], { v.items[1].text, v.items[1].textOmitted }, { case[3], true })
end
finish()
