-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
-- Exercise the real mapping and submit action. ui_requests.lua covers the read gate.
local check, finish = dofile("tests/t3.lua")
local entries = require("neotea.entries")
local sent, card
package.loaded["neotea.api"] = { answer = function(_, _, answers) sent = answers end,
  thread = function() return { environment = "e" } end, environments = function() return { { id = "e", status = "online" } } end }
local requests = require("neotea_ui.requests")
requests.confirm = function() return card end
require("neotea_ui.screen").redraw = function() end
require("neotea_ui.layout").notify = function() end
local actions = require("neotea_ui.actions")
local function answer(questions, picks)
  sent = nil
  card = entries.build({ { id = "q", type = "user_input_request", requestId = "r", questions = questions, status = "pending" } }, {}, {})[1]
  requests.set_busy(requests.key("request", "thread", "r"), nil)
  actions.answer({ state = { id = "thread", picks = { thread = { q = vim.deepcopy(picks) } }, cache = {} } }, "q")
  return sent
end
local function pick(indices, other)
  local draft = { chosen = {}, other = other }
  for _, i in ipairs(indices) do draft.chosen[i] = true end
  return draft
end
-- packages/client-runtime/src/state/pendingUserInput.test.ts
local scope = { id = "scope", options = { { label = "Orchestration-first" }, { label = "Node.js" } } }
local native = { id = "result", allowCustomAnswer = false, options = {
  { value = " first\t", label = "Result" }, { value = "second", label = "Result" },
} }
local multi = vim.tbl_extend("force", native, { multiSelect = true })
local limited = vim.tbl_extend("force", multi, { maxSelections = 1 })
local extras = { id = "extras", multiSelect = true, options = { { label = "Lint" }, { label = "Tests" }, { label = "CI" } } }
local custom = "Keep the existing envelope for one release"
for _, case in ipairs({
  { "prefers a custom answer over selected options", { scope }, { scope = pick({ 1 }, custom) }, { scope = custom } },
  { "lets an optional text question stay blank", { { id = "notes", required = false, options = {} } }, {}, { notes = "" } },
  { "requires non-blank text", { { id = "notes", options = {} } }, {}, nil },
  { "selects options with the same label independently", { multi }, { result = pick({ 1, 2 }) }, { result = { " first\t", "second" } } },
  { "rejects too many selections", { limited }, { result = pick({ 1, 2 }) }, nil },
  { "removes options with the same label independently", { limited }, { result = pick({ 2 }) }, { result = { "second" } } },
  { "submits raw option values", { native }, { result = pick({ 1 }) }, { result = " first\t" } },
  { "rejects arbitrary text when the provider only accepts offered options", { native }, { result = pick({}, "Other") }, nil },
  { "ignores a stale draft", { native }, { result = pick({ 2 }, "stale draft") }, { result = "second" } },
  { "returns a canonical answer map for complete prompts", { scope, { id = "compat", options = {} } },
    { scope = pick({ 1 }), compat = pick({}, custom) }, { scope = "Orchestration-first", compat = custom } },
  { "answers a multi-select question with no options checked as an empty list", { scope, extras },
    { scope = pick({ 2 }) }, { scope = "Node.js", extras = {} } },
  { "requires an explicit choice", { scope, vim.tbl_extend("force", extras, { required = true }) }, { scope = pick({ 2 }) }, nil },
  -- apps/web/src/pendingUserInput.test.ts
  { "preserves option values and exact answer text", { scope }, { scope = pick({}, "  Edited answer\n") }, { scope = "  Edited answer\n" } },
  { "advances past an unselected optional single choice", { { id = "extras", required = false, allowCustomAnswer = false,
      options = { { label = "true" }, { label = "false" } } }, scope }, { scope = pick({ 1 }) }, { scope = "Orchestration-first" } },
}) do check(case[1], answer(case[2], case[3]), case[4]) end
finish()
