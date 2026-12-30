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
