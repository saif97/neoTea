local t = dofile("tests/ui_helper.lua")
local n = t.start(160, 45)
n:open("t3")
n:lua([[
  item = { id = "cmd", requestId = "r1", type = "approval_request", requestKind = "command",
    status = "pending", prompt = "go test", reason = "verify\27[2K", appName = "runner\7",
    fullAccessOverride = "ask_rule", options = { { label = "Allow always", warning = "future\27 requests" } } }
  function project()
    api.thread("t3").entries = require("neotea.entries").build({ item }, {}, {})
  end
  project()
  redraw()
]])
n:settle(450)
for _, text in ipairs({ "go test", [[verify\x1b[2K]], [[runner\x07]], "ask rule", [[Allow always: future\x1b requests]] }) do
  n:has("conversation", text)
end
for _, field in ipairs({ "reason", "appName", "prompt", "fullAccessOverride", "warning" }) do
  n:lua([[
    local key = ...
    item = vim.deepcopy(item)
    if key == "warning" then item.options[1].warning = "permanent"
    elseif key == "fullAccessOverride" then item[key] = "provider_check"
    else item[key] = "changed " .. key end
    project()
  ]], field)
  n:keys("a")
  n:settle(430)
  t.equal(n:calls("respond"), {}, "changed " .. field .. " blocks approval")
end
n:keys("a")
t.equal(#n:calls("respond"), 1, "approved after reading")
n:stop()
t.finish()
