-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
local entries = require("neotea.entries")
local check, finish = dofile("tests/t3.lua")
local function reply(id, text, extra)
  return vim.tbl_extend("force", { id = id, type = "assistant_message", text = text }, extra or {})
end
local function build(items, status)
  local input = {}
  for i, item in ipairs(items) do
    input[i] = vim.tbl_extend("force", { id = tostring(i), runId = "run-1" }, item)
  end
  return entries.build(input, { ["run-1"] = { status = status or "completed",
    startedAt = "2026-06-20T00:00:01.000Z", completedAt = "2026-06-20T00:00:03.000Z" } }, {})
end
local function visible(items)
  local ids = {}
  for _, e in ipairs(build(items)) do
    if e.kind == "assistant" then table.insert(ids, e.id) end
  end
  return table.concat(ids, " ")
end

-- packages/client-runtime/src/turnFoldReplies.test.ts
local work = { type = "command_execution", input = "ls" }
local reasoning = { type = "reasoning" }
local steer = { type = "user_message", inputIntent = "steer" }
local question = { type = "user_input_request", requestId = "q", questions = {}, questionAnswer = { answers = {} } }
local watch = { type = "dynamic_tool", toolName = "mcp__t3-code__watch_pull_request" }
local answer = "Closed #25391, #24213, and #16016 as fixed, plus #16252 since it no longer occurs, each with a reason comment; #25623 was already closed, and #25632 is now updated with main merged in at 0a511f7."
local final = reply("final", "Watching #25632.")
local async = reply("async-note", "Background job finished.", { delivery = "async" })
check("keeps the assistant context immediately before an answered question", visible({
  reply("early", "Checking the codebase."), work,
  reply("context", "The pin icon is just the hover button on the highlighted row."), reasoning,
  { type = "dynamic_tool", toolName = "AskUserQuestion" }, question, work, reply("final", "Sol round 2 is running."),
}), "context final")

-- "folds a brief background update only once a newer reply replaces it" requires
-- grouping separate wake runs with their launcher. neotea keeps runs independent.
local long = "## Findings\n\n- " .. answer .. "\n- " .. answer
for _, case in ipairs({
  -- keeps the answer when only housekeeping separates them
  { "watch", answer, { watch }, "answer final" },
  { "reasoning", answer, { reasoning }, "answer final" },
  { "note", answer, { watch, reply("note", "The watch is on.") }, "answer final" },
  { "offer", "Let me know if you want changes. " .. answer, { watch }, "answer final" },
  { "confident", "Now I'm confident the fix is right. " .. answer, { watch }, "answer final" },
  { "structured", "I'm reviewing the diff. Findings:\n\n- **Finding 1:** " .. answer .. "\n- **Finding 2:** " .. answer, { watch }, "answer final" },
  -- keeps a long answer when one tool call separates them
  { "one edit", long, { work }, "answer final" },
  { "paged", ("x"):rep(400), { work }, "answer final" },
  { "two edits", long, { work, work }, "final" },
  { "shorter", answer, { work }, "final" },
}) do
  local items = vim.list_extend({ reply("answer", case[2]) }, case[3])
  items[#items + 1] = final
  check("a short sign-off after an answer / " .. case[1], visible(items), case[4])
end

-- excludes delivery=async messages from terminal selection and keeps them inline
for _, case in ipairs({
  { "trailing", { reply("answer", answer), watch, final, async }, "answer final async-note" },
  { "only async", { work, async }, "async-note" },
  { "steer", { steer, async, reply("steer-ans", "Handled steer."), reply("confirm", "All set.") }, "async-note steer-ans confirm" },
}) do check("delivery=async / " .. case[1], visible(case[2]), case[3]) end

-- packages/shared/src/orchestrationV2Timeline.test.ts / looksLikeInterimNarration
-- Pad to the 120-character threshold so the classifier affects steer retention.
for _, case in ipairs({
  { "Let me check the changed files.", true }, { "I'm still running the build.", true },
  { "Let me know if you want changes.", false }, { "Let me summarise: the build passes.", false },
  { "No files were changed.", false },
}) do
  local before = reply("before", case[1] .. " " .. ("x"):rep(120))
  check(case[1] .. " is narration", visible({ before, steer, final }), case[2] and "final" or "before final")
end

-- packages/client-runtime/src/work-log/threadFeed.test.ts / buildThreadFeed
local user = { type = "user_message", id = "user" }
local done = reply("assistant", "Done")
local plan = reply("plan", "Round 2 scope covers the fold guard in client-runtime, the web and mobile timeline mappers, and the ACP closing-segment narration filter. Both reviewers get the same brief before we open the pull request.")
local approved, blank = reply("final", "Both reviewers approved."), reply("blank", "   ")
local progress = { user, reply("opening", "I will check the deployment configuration."), work,
  reply("middle", "The configuration is valid; checking the build next."), done }
for _, case in ipairs({
  { "hides a withdrawn reply after its replacement completes", { reply("draft", "", { status = "cancelled" }), done }, "assistant" },
  { "folds progress messages while keeping the final assistant answer visible", progress, "user work assistant" },
  { "same while active", progress, "user opening work middle assistant", "running" },
  { "folds progress even when a response has no tool calls", { user, reply("opening", "The result is ready."), done }, "user work assistant" },
  { "drops blank replies", { user, plan, approved, blank }, "user plan final" },
  { "treats subagent items as real work", { user, plan, { type = "subagent", result = "Approved" }, approved, blank }, "user work final" },
  { "keeps a substantive reply visible before a trailing watch_pull_request wrap-up",
    { user, work, reply("summary", answer), watch, reply("final", "Watching #25632. I'll continue when checks arrive.") }, "user work summary final" },
  { "splits a settled turn's work fold at a steer", { user, work, steer, work, reply("progress", "Done"), done },
    "user work 3 work assistant" },
}) do
  local rows = build(case[2], case[4])
  check(case[1], table.concat(vim.tbl_map(function(e) return e.steps and "work" or e.id end, rows), " "), case[3])
end
finish()
