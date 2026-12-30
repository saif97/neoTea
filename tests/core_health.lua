-- :checkhealth with neotea closed connects every machine, also when one was paired a moment ago.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end
local a = Server.new({ id = "id-a", token = "token-a" })
local b = Server.new({ id = "id-b", token = "token-b", code = "CODE" })
vim.fn.mkdir(dir .. "/neotea", "p")
vim.fn.writefile({ vim.json.encode({ environment = "id-a", token = "token-a" }) }, dir .. "/neotea/a.json")
require("neotea").setup({ environments = { { name = "a", url = a:url() }, { name = "b", url = b:url() } } })
local api = require("neotea.api")
assert(not api.started())

-- Pairing connects b alone. a was never started.
local done
api.pair(api.environments()[2].id, "http://x/pair#token=CODE", function(err) done = err or "yes" end)
wait("paired", function() return done end)
assert(done == "yes" and not api.started() and api.environments()[1].status == "offline")

local report = {}
for _, kind in ipairs({ "start", "ok", "info", "warn", "error" }) do
  vim.health[kind] = function(text) report[#report + 1] = kind .. " " .. text end
end
require("neotea.health").check()
local text = table.concat(report, "\n")
assert(text:find("ok a: online", 1, true) and text:find("ok b: online", 1, true) and not text:find("error", 1, true), text)
assert(not api.started() and api.environments()[1].status == "offline", "and leaves it closed")

-- Open neotea is left open.
api.start()
wait("online", function() return api.environments()[1].status == "online" end)
report = {}
require("neotea.health").check()
assert(api.started() and api.environments()[1].status == "online")
api.shutdown()
a:stop()
b:stop()
vim.fn.delete(dir, "rf")
