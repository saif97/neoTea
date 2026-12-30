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
  local title, detail, question = "", "", ""
  for _, row in ipairs(rows) do
    assert(draw.segs_width(row) <= 31)
    for _, s in ipairs(row) do
      if row.key == "a" and s[2] == "NeoteaBold" then title = title .. s[1] end
      if row.key == "a" and s[2] == "NeoteaBright" then detail = detail .. s[1] end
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
