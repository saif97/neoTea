-- A reply that is not what T3 sends still ends the request it answers, and the connection goes on.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end
local server = Server.new({ id = "id-a", token = "token-a" })
server.shell.projects = { { id = "p", title = "Demo" } }
server.shell.threads = { { id = "t", projectId = "p", title = "One", status = "idle", modelSelection = { model = "m" } } }
vim.fn.mkdir(dir .. "/neotea", "p")
vim.fn.writefile({ vim.json.encode({ environment = "id-a", token = "token-a" }) }, dir .. "/neotea/a.json")
require("neotea").setup({ environments = { { name = "a", url = server:url() } } })
local api = require("neotea.api")
api.start()
wait("online", function() return api.environments()[1].status == "online" and #api.threads() == 1 end)
local id = api.threads()[1].id
wait("subscribed", function() return server.streams["orchestration.subscribeShell"] end)
server.answer = function(tag) if tag == "orchestration.dispatchCommand" then return false end end

local cases = {
  { "a message that is a number", { _tag = "Failure", cause = { { error = { message = 5 } } } } },
  { "a message that is a table", { _tag = "Failure", cause = { { error = { message = {} } } } } },
  { "an error that is text", { _tag = "Failure", cause = { { error = "boom" } } } },
  { "a cause that is text", { _tag = "Failure", cause = "boom" } },
  { "an exit that is a number", 5 },
  { "a message with the token in it", { _tag = "Failure", cause = { { error = { message = "bad token-a here" } } } } },
}
for _, case in ipairs(cases) do
  local seen = #server.calls
  local answered
  api.settle(id, true, function(err) answered = err or "none" end)
  wait("the request", function() return #server.calls > seen end)
  server:write({ _tag = "Exit", requestId = server.calls[#server.calls].id, exit = case[2] })
  wait(case[1], function() return answered end)
  assert(answered == "T3 rejected the request", case[1] .. ": " .. answered)
  assert(api.environments()[1].status == "online", case[1] .. ": the connection stays")
end
api.shutdown()
server:stop()
vim.fn.delete(dir, "rf")
