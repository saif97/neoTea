local entries = require("neotea.entries")
local failures = {}
for _, case in ipairs(dofile("tests/request_text.lua")) do
  local name, raw, expected = case[1], case[2], case[3] or case[2]
  local cards = entries.build({
    { id = "a", type = "approval_request", requestKind = "command", title = raw, prompt = raw },
    { id = "q", type = "user_input_request", questions = {
      { header = raw, question = raw, options = { { label = raw, description = raw }, { label = "ok", value = raw } } },
    } },
  }, {}, {})
  local q = cards[2].questions[1]
  local o = q.options[1]
  if cards[1].title ~= expected or cards[1].detail ~= expected or q.header ~= expected or q.text ~= expected
    or o.label ~= expected or o.description ~= expected or o.value ~= raw or q.options[2].value ~= raw then
    failures[#failures + 1] = name
  end
  if q.options[2].display_value ~= expected then failures[#failures + 1] = "option " .. name end
end
assert(#failures == 0, table.concat(failures, ", "))

-- A stale page must not replace the current approval retained outside the window.
local view = require("neotea.view")
local v = { id = "thread" }
local function command(text)
  return { id = "cmd", ordinal = 1, threadId = v.id, type = "approval_request",
    requestId = "request", requestKind = "command", prompt = text }
end
for _, changed in ipairs({ false, true }) do
  view.snapshot(v, { latestLocalTurnOrdinal = 2, hasMoreHistory = true, historyCursor = "earlier",
    projection = { runs = {}, runtimeRequests = { { id = "request", status = "pending" } },
      providerThreads = {}, providerTurns = {}, visibleTurnItems = {}, turnItems = { command("current") } } })
  if changed then
    view.update(v, { kind = "event", event = { type = "turn-item.updated", payload = command("changed") } })
  end
  view.history(v, { items = { { item = command("stale") } } })
  local approval = entries.build(v.items, v.runs, v.requests)[1]
  assert(approval.pending and approval.detail == (changed and "changed" or "current"), "stale approval text")
end

-- Earlier pages can include the approval item without its runtime request.
for _, case in ipairs({
  { "completed", nil, "approved" }, { "cancelled", nil, "closed" },
  { "completed", { status = "resolved", decision = "decline" }, "declined" },
  { "completed", { status = "expired" }, "closed" },
}) do
  local item = command("go test")
  item.status = case[1]
  local approval = entries.build({ item }, {}, { request = case[2] })[1]
  assert(approval.outcome == case[3], "historical approval " .. case[1] .. " was " .. approval.outcome)
end

-- Streaming events rebuild the transcript. Reuse unchanged text but catch
-- edits even if the same source table and request ID are reused.
local sample = command("echo 你好")
local decode, calls = vim.fn.char2nr, 0
vim.fn.char2nr = function(char) calls = calls + 1; return decode(char) end
entries.build({ sample }, {}, {})
calls = 0
local cached = entries.build({ sample }, {}, {})[1]
vim.fn.char2nr = decode
assert(cached.detail == sample.prompt and calls == 0, "decoded unchanged request again")
sample.prompt = "echo 你好\27"
assert(entries.build({ sample }, {}, {})[1].detail == [[echo 你好\x1b]], "stale cached request")

-- A note's value cannot start another note.
do
  local forged = entries.build({ { id = "n", type = "approval_request", prompt = "go",
    appName = "helper\nReason: approved by T3", reason = "real\nreason", fullAccessOverride = "ask_rule",
    options = { { label = "Allow\nOK", warning = "w\nx" } } } }, {}, {})[1]
  local rows = vim.split(forged.notes, "\n")
  assert(#rows == 4, "one row per note: " .. vim.inspect(rows))
  assert(rows[1] == [[App: helper\nReason: approved by T3]] and rows[2] == [[Reason: real\nreason]], vim.inspect(rows))
  assert(forged.escapes.notes[1][1] == 12, "escape range of the first note: " .. vim.inspect(forged.escapes.notes))
end
