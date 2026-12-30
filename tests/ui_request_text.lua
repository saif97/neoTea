local conversation = require("neotea_ui.components.conversation")
local entries = require("neotea.entries")
local draw = require("neotea_ui.draw")
local failures = {}
for _, case in ipairs(dofile("tests/request_text.lua")) do
  local name, raw, expected = case[1], case[2], case[3] or case[2]
  local cards = entries.build({
    { id = "a", type = "approval_request", requestKind = "command", title = raw, prompt = raw, status = "pending" },
    { id = "q", type = "user_input_request", status = "pending", questions = {
      { question = "[link](https://example.com) " .. raw, options = { { label = "ok", value = raw } } },
    } },
  }, {}, {})
  local rows = conversation.render({
    thread = { entries = cards }, text_width = 31, pad = 0, cache = {},
    answering = function() return false end, key = function() return "a" end,
    picks = function() return { chosen = {} } end,
  })
  local title, detail, question, command = "", "", "", false
  for _, row in ipairs(rows) do
    assert(draw.segs_width(row) <= 31)
    for _, s in ipairs(row) do
      if row.key == "a" then
        if s[2] == "NeoteaDim" and s[1] == "$ " then command = true end
        if s[2] == "NeoteaBold" or (s[2] == "NeoteaEscape" and not command) then title = title .. s[1] end
        if s[2] == "NeoteaBright" or (s[2] == "NeoteaEscape" and command) then detail = detail .. s[1] end
      end
      if row.key == "q" and s[2] then question = question .. s[1] end
    end
  end
  if title ~= expected or detail ~= expected or draw.clean(detail) ~= detail then
    failures[#failures + 1] = name
  end
  if not question:find("[link](https://example.com) " .. expected, 1, true)
    or not question:find("Value: " .. expected, 1, true) then
    failures[#failures + 1] = "option " .. name
  end
end
assert(#failures == 0, table.concat(failures, ", "))

-- Even a window narrower than the minimum text width must not credit a
-- clipped command as read. Use the real viewport and an isolated scratch buffer.
local requests = require("neotea_ui.requests")
local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
local rec = { first = 1, last = 1, seen = 0 }
local state = { win = { conversation = win }, buf = { conversation = buf }, shown = { a = rec },
  pad = 2, text_width = vim.api.nvim_win_get_width(win) }
requests.look(state)
assert(not rec.read_at, "clipped request counted as read")
state.text_width = state.text_width - 2
requests.look(state)
assert(rec.read_at, "fully visible request")

-- The strings look alike. Only the control byte generates a highlight.
local item = { id = "cmd", type = "approval_request", requestId = "r", status = "pending",
  prompt = "echo 你好\n" .. [[\x1b]] .. "\27", requestKind = "command" }
local first = entries.build({ item }, {}, {})[1]
local drawn = conversation.render({
  thread = { entries = { first } }, text_width = 18, pad = 0, cache = {},
  answering = function() return false end, key = function() return "a" end,
})
local plain, marked = "", ""
for _, row in ipairs(drawn) do
  for _, s in ipairs(row) do
    if s[2] == "NeoteaBright" then plain = plain .. s[1] end
    if s[2] == "NeoteaEscape" then marked = marked .. s[1] end
  end
end
assert(plain == [[echo 你好\x1b]] and marked == [[\x1b]], "highlight only generated escapes")
item.prompt = first.detail
local second = entries.build({ item }, {}, {})[1]
assert(first.detail == second.detail and not vim.deep_equal(first, second), "reset read state on a literal replacement")
