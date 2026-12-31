local entries = require("neotea.entries")
local items = vim.json.decode(table.concat(vim.fn.readfile("tests/fixtures/items.json")))
local runs = {
  run1 = { status = "completed", startedAt = "2026-04-01T00:00:00Z", completedAt = "2026-04-01T00:01:12Z" },
  run5 = { status = "completed" },
}
local requests = { request1 = { status = "resolved", decision = "accept" }, request5 = { status = "pending" } }
local list = entries.build(items, runs, requests)
local function kinds(values)
  return table.concat(vim.tbl_map(function(v) return v.kind end, values), " ")
end
assert(kinds(list) == "user work approval assistant user work question user assistant")
assert(list[2].seconds == 72 and kinds(list[2].steps) == "read thinking text edit")
assert(list[2].steps[3].detail == "Checking" and list[4].text == "Done")
assert(list[3].outcome == "approved" and list[3].command == false and not list[3].pending)
assert(list[7].pending and list[7].questions[1].options[2].label == "Red")
assert(list[7].outcome == nil and list[7].questions[1].options[2].value == "Red")
local approval = { type = "approval_request", requestKind = "command", id = "cmd", requestId = "r" }
for decision, expected in pairs({ acceptAlways = "approved", acceptForSession = "approved", decline = "declined", cancel = "closed" }) do
  local c = entries.build({ approval }, {}, { r = { status = "resolved", decision = decision } })[1]
  assert(c.command and c.outcome == expected)
end
local pending = entries.build({ approval }, {}, { r = { status = "pending" } })[1]
assert(pending.pending and pending.outcome == nil)
for status, expected in pairs({ resolved = "answered", expired = "closed", cancelled = "closed" }) do
  assert(entries.build({ items[12] }, {}, { request5 = { status = status } })[1].outcome == expected)
end
runs.run1.status = "running"
items[7] = vim.tbl_extend("force", items[7], { streaming = true })
local live = entries.build(items, runs, requests)
assert(kinds(live) == "user work assistant approval work assistant user work question user assistant")
assert(live[2].id == list[2].id and live[2].running and live[6].streaming)
assert(live[6].id == list[4].id and live[5].id ~= live[2].id)
local misc = entries.build({
  { id = "1", type = "new_tool" },
  { id = "2", type = "compaction", beforeTokenCount = 189000, afterTokenCount = 9800 },
  { id = "3", type = "error", failure = { message = "\27[31merror\0\r\nline" } },
  { id = "4", type = "run_interrupt_result" },
}, {}, {})
assert(misc[1].steps[1].kind == "tool" and misc[2].text == "Context compacted (189K → 9.8K)")
assert(misc[3].text == "error\nline" and misc[4].text == "Stopped")

local cmd, edit = list[2].steps[1], list[2].steps[4]
assert(cmd.id == "item1" and cmd.deferred and edit.id == "item5" and edit.deferred)
assert(list[3].title == "The agent wants to change files")
local tool = entries.step({ type = "dynamic_tool", toolName = "mcp__t3-code__delegate_task", output = { ok = true } })
assert(tool.label == "t3-code: delegate task" and vim.json.decode(tool.detail).ok)
assert(entries.step({ type = "notification", summary = "Finished" }).label == "Finished")
local command = entries.step({ type = "command_execution", description = "Compile", input = "cd a\nmake", output = "ok" })
assert(command.label == "Compile" and command.detail == "cd a\nmake\n\nok")
assert(entries.step({ type = "command_execution", input = "cd a\nmake" }).label == "cd a")

local more = entries.build({
  { id = "c", type = "command_execution", input = "ls", runId = "fork",
    startedAt = "2024-06-01T10:20:00Z", completedAt = "2024-06-01T10:20:01Z" },
  { id = "a", type = "assistant_message", runId = "fork", text = ("answer "):rep(24) },
  { id = "s", type = "user_message", runId = "fork", inputIntent = "steer" },
  { id = "b", type = "assistant_message", runId = "fork", text = "Answer" },
  { id = "n", type = "assistant_message", runId = "fork", text = "Update", delivery = "async" },
  { id = "bad", type = "error" },
  { id = "q", type = "user_message", runId = "q", inputIntent = "queued_turn" },
  { id = "x", type = "user_message", runId = "x", inputIntent = "queued_turn" },
  { id = "z", type = "assistant_message", runId = "z" },
}, { q = { status = "queued" }, x = { status = "cancelled" }, z = { status = "rolled_back" } }, {})
assert(kinds(more) == "work assistant user assistant assistant" and more[1].seconds == 1)
local stopped = { id = "result", type = "run_interrupt_result", runId = "r", nodeId = "node" }
local attempts = { node = { runId = "r", status = "superseded" } }
assert(#entries.build({ stopped }, {}, {}, nil, attempts) == 0)
local stop = { id = "stop", type = "run_interrupt_request", runId = "r" }
assert(#entries.build({ stop, stopped }, {}, {}, nil, attempts) == 1)

local batch = {}
for i = 1, 300 do batch[i] = { type = "command_execution", id = tostring(i), input = "ls", runId = "run1" } end
local epoch, parsed = entries.epoch, 0
entries.epoch = function(stamp) parsed = parsed + 1; return epoch(stamp) end
runs.run1 = { status = "completed", startedAt = "2026-04-01T00:00:00Z", completedAt = "2026-04-01T00:00:30Z" }
assert(entries.build(batch, runs, {})[1].seconds == 30 and parsed == 2)
runs.run1 = vim.tbl_extend("force", runs.run1, { completedAt = "2026-04-01T00:00:42Z" })
assert(entries.build(batch, runs, {})[1].seconds == 42)
entries.epoch = epoch

assert(entries.clean("one\rtwo\r\nthree\nfour") == "one\ntwo\nthree\nfour")

-- Streaming replaces only the last item. Don't re-read every settled reply.
local replies = {}
for i = 1, 300 do
  replies[i] = { id = tostring(i), runId = "r" .. i, type = "assistant_message", text = ("word "):rep(200) }
end
entries.build(replies, {}, {})
local chars, scans = vim.fn.strchars, 0
vim.fn.strchars = function(text) scans = scans + 1; return chars(text) end
replies[300] = vim.tbl_extend("force", replies[300], { text = "Still working" })
local refreshed = entries.build(replies, {}, {})
vim.fn.strchars = chars
assert(scans == 1 and refreshed[300].text == "Still working")

-- T3's interim narration rule before a steer, including structured answers.
for opener, visible in pairs({
  ["I'll leave the flag off because"] = true, ["I'm keeping the old cache"] = true,
  ["Let me look at"] = false, ["Now I’m currently checking"] = false,
  ["Let me briefly explain"] = true, ["Let me take a moment to be clear"] = true,
  ["I'll run the tests.\n- First"] = true, ["I'll run the tests.\n1. First"] = true,
}) do
  local result = entries.build({
    { id = "a", type = "assistant_message", runId = "r", text = opener .. (" word"):rep(32) },
    { id = "s", type = "user_message", runId = "r", inputIntent = "steer" },
    { id = "b", type = "assistant_message", runId = "r", text = "Done" },
  }, {}, {})
  assert((result[1].kind == "assistant") == visible, opener)
end

-- A message names what it carried. The names are the server's, and a file past the usual cap has its real size apart.
local sent = entries.build({ { id = "u", type = "user_message", runId = "r", text = "see", attachments = {
  { type = "image", id = "i", name = "shot\27[31m.png\nx", mimeType = "image/png", sizeBytes = 5 },
  { type = "file", id = "f", name = "big.bin", mimeType = "application/octet-stream", sizeBytes = 52428800, fullSizeBytes = 300000000 },
  { type = "video", id = "v", name = "clip.mp4", mimeType = "video/mp4", sizeBytes = 9 },
  { type = "file", id = "n" }, "junk",
} } }, { r = { status = "completed" } }, {})
assert(vim.deep_equal(sent[1].attachments, {
  { id = "i", name = "shot.png x", size = 5, kind = "image" }, { id = "f", name = "big.bin", size = 300000000, kind = "file" },
  { id = "v", name = "clip.mp4", size = 9, kind = "file" },
}), vim.inspect(sent[1].attachments))
assert(vim.deep_equal(list[1].attachments, {}))
