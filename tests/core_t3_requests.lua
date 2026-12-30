-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
local check, finish = dofile("tests/t3.lua")
local entries = require("neotea.entries")
-- packages/client-runtime/src/state/threadRequests.test.ts
-- names the characters of an approval that a screen would not draw. Use Lua
-- escapes instead of T3 spans. Show tabs explicitly and never elide the middle.
local char = vim.fn.nr2char
for _, case in ipairs({
  { "line breaks", "echo one\rtwo\r\n\tthree", "echo one\\x0dtwo\\x0d\n\\tthree" },
  { "controls", "a\b\27[2K\0\127\194\133\11\12", [[a\x08\x1b[2K\x00\x7f\u{85}\x0b\x0c]] },
  { "format", "a" .. char(0x2028) .. "b" .. char(0x2029) .. "c" .. char(0x202e) .. "d" .. char(0x2067)
      .. "e" .. char(0x200b) .. "f" .. char(0x200d) .. "g" .. char(0xe0072),
    [[a\u{2028}b\u{2029}c\u{202e}d\u{2067}e\u{200b}f\u{200d}g\u{e0072}]] },
  { "selectors", "a" .. char(0xfe00) .. " a" .. char(0xe0100) .. " é" .. char(0x34f) .. " " .. char(0x3164)
      .. " a" .. char(0x180b) .. " " .. char(0x180e) .. " " .. char(0x61c),
    [[a\u{fe00} a\u{e0100} é\u{34f} \u{3164} a\u{180b} \u{180e} \u{61c}]] },
  { "drawn", "git commit -m 'café é 漢字 نمی'\n\tgit push", "git commit -m 'café é 漢字 نمی'\n\\tgit push" },
  { "empty", "", "" },
}) do
  local e = entries.build({ { id = "a", type = "approval_request", prompt = case[2] } }, {}, {})[1]
  check("names undrawn characters / " .. case[1], e.detail, case[3])
end
local approval = { id = "a", type = "approval_request", requestId = "r", requestKind = "command" }
local closed = entries.build({ approval }, {}, { r = { status = "pending", responseCapability = { type = "not_resumable" } } })[1]
check("skips approvals the provider can no longer answer", closed.pending, false)
local q = { id = "next", header = "Next", question = "What should happen next?", required = true, allowCustomAnswer = false,
  options = { { label = "Continue", value = "  continue  ", description = "Resume work" } } }
local question = { id = "question", type = "user_input_request", requestId = "r", questions = { q } }
local request = { status = "pending", kind = "user_input", responseCapability = { type = "message" } }
local e = entries.build({ question }, {}, { r = request })[1]
check("keeps message responses available after the originating runtime exits",
  { e.pending, e.questions[1].options[1].value }, { true, "  continue  " })

-- packages/client-runtime/src/state/threadDetail.test.ts / keeps pending requests
-- through streamed text and follows an edit to the pending question
local view = require("neotea.view")
local v = { id = "thread" }
request.id = "r"
local function ask(text)
  return vim.tbl_extend("force", question, { questions = { vim.tbl_extend("force", q, { question = text }) } })
end
view.snapshot(v, { projection = { visibleTurnItems = { { item = ask("Go?") } }, runs = {},
  runtimeRequests = { request }, providerThreads = {}, providerTurns = {} } })
local seen = {}
for _, update in ipairs({
  { id = "assistant", type = "assistant_message", streaming = true, text = "Hello" },
  { id = "assistant", type = "assistant_message", streaming = true, text = "Hello world" }, ask("Go now?"),
}) do
  view.update(v, { kind = "event", event = { type = "turn-item.updated", payload = update } })
  local pending = entries.build(v.items, v.runs, v.requests)[1]
  seen[#seen + 1] = pending.pending and pending.questions[1].text
end
check("pending question during streaming", seen, { "Go?", "Go?", "Go now?" })

-- packages/client-runtime/src/work-log/userInput.test.ts
local numbered = { id = "q1", question = "What should happen next?", options = {
  { label = "Add focused tests", value = "1" }, { label = "Refactor the module", value = "2" },
} }
question.questions = { numbered }
for _, case in ipairs({ { "1", "Add focused tests" }, { { "1", "2" }, "Add focused tests, Refactor the module" } }) do
  question.questionAnswer = { requestId = "r", answers = { q1 = case[1] } }
  e = entries.build({ question }, {}, {})[1]
  check("shows the picked option labels, not the submitted values / " .. case[2], e.questions[1].answer, case[2])
end

-- threadRequests.test.ts / matches a full projection through streamed rows, request changes and answers
question.questions = { q }
question.questionAnswer = { requestId = "r", answers = { next = "Explicit" } }
local resolved = { r = { status = "resolved", answers = { next = "From request" } } }
local explicit = entries.build({ question }, {}, resolved)[1]
question.questionAnswer = nil
local fallback = entries.build({ question }, {}, resolved)[1]
check("explicit answer wins, then falls back to the resolved request",
  { explicit.questions[1].answer, fallback.questions[1].answer }, { "Explicit", "From request" })

-- packages/client-runtime/src/work-log/threadFeed.test.ts
question.questions = {
  { id = "color", options = { { label = "Submit empty value", value = "" } } },
  { id = "sizes", options = {}, multiSelect = true },
}
question.questionAnswer = { requestId = "r", answers = { color = "", sizes = {} } }
local reply = { type = "user_message", id = "answer", messageId = "async-answer:r" }
local feed = entries.build({ question, reply }, {}, {})
check("keeps async answers in question history instead of user bubbles",
  { #feed, feed[1].questions[1].answer, feed[1].questions[2].answer, #entries.build({ reply }, {}, {}) },
  { 1, "Submit empty value", "None selected", 1 })
finish()
