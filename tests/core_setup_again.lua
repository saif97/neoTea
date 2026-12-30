-- setup() running again, and another server taking a name, while neotea is open.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end
local said = {}
vim.notify = function(message) said[#said + 1] = message end
local function machine(id)
  local s = Server.new({ id = "id-" .. id, token = "token-" .. id })
  s.shell.threads = { { id = "t", title = "On " .. id, status = "waiting", modelSelection = { model = "m" } } }
  s.bounded.projection.visibleTurnItems = { { item = { id = "a", type = "user_message", text = "text " .. id } } }
  return s
end
local a, b = machine("a"), machine("b")
vim.fn.mkdir(dir .. "/neotea", "p")
for name, server in pairs({ a = a, b = b }) do
  vim.fn.writefile({ vim.json.encode({ environment = server.id, token = server.token }) }, dir .. "/neotea/" .. name .. ".json")
end
local neotea, api = require("neotea"), require("neotea.api")
local function use(...)
  neotea.setup({ environments = vim.tbl_map(function(e) return { name = e[1], url = e[2]:url() } end, { ... }) })
end
local function online(name)
  return function()
    for _, e in ipairs(api.environments()) do if e.name == name then return e.status == "online" end end
  end
end
-- Ids are made of a name and an address, so ask for them.
local A
local function id(name) for _, e in ipairs(api.environments()) do if e.name == name then return e.id end end end
local function text() local t = api.thread(A .. "/t"); return t and t.loaded and t.entries[1] and t.entries[1].text end

-- A listener may ask for the environments.
local depth, deepest = 0, 0
local off = api.on("environments", function()
  depth = depth + 1
  deepest = math.max(deepest, depth)
  if depth < 50 then api.environments() end
  depth = depth - 1
end)
use({ "a", a })
A = id("a")
api.start()
api.watch(A .. "/t")
wait("a", function() return online("a")() and text() == "text a" end)

-- The same list again changes nothing, and another list is connected to. The open thread stays open.
local connections = a.connections
use({ "a", a })
assert(online("a")() and text() == "text a" and a.connections == connections)
use({ "a", a }, { "b", b })
wait("both", function() return online("a")() and online("b")() and text() == "text a" end)
assert(#api.threads() == 2)
use({ "b", b })
wait("b", online("b"))
assert(#api.threads() == 1 and not api.thread(A .. "/t"))
assert(deepest < 5 and #said == 0, "nested " .. deepest)
off()
-- While neotea is closed, setup() connects nothing.
api.shutdown()
use({ "a", a })
connections = a.connections
assert(not online("a")())
vim.wait(100)
assert(a.connections == connections)

-- Another server is paired under a's name, and has a thread with the same id. Nothing of the old one may be answered there.
A = id("a")
api.start()
api.watch(A .. "/t")
wait("a", function() return online("a")() and text() == "text a" end)
a:stop()
local port, home = b.port, b
b:stop()
home.port = a.port
home:listen()
home.code = "CODE"
home.status["/api/orchestration/threads/t/bounded"] = 500
local stale
api.on("environments", function() if online("a")() and text() == "text a" then stale = true end end)
api.on("threads", function() if online("a")() and text() == "text a" then stale = true end end)
local paired
api.pair(A, "http://x/pair#token=CODE", function(err) paired = err or "yes" end)
wait("paired", function() return paired == "yes" and online("a")() end)
vim.wait(100)
assert(not stale and text() ~= "text a" and api.thread(A .. "/t").title == "On b")

-- setup() changes the list while a machine is being paired, and it is still listed: it comes online.
home.code, home.status = "CODE", {}
vim.fn.delete(dir .. "/neotea/" .. "a.json")
paired = nil
api.pair(A, "http://x/pair#token=CODE", function(err) paired = err or "yes" end)
use({ "a", a }, { "c", home })
api.environments()
wait("paired in a changed list", function() return paired end)
assert(paired == "yes", paired)
wait("a is online", online("a"))

-- setup() drops a machine while it is being paired: it must not connect.
home.code, home.status = "CODE", {}
paired = nil
api.pair(A, "http://x/pair#token=CODE", function(err) paired = err or "yes" end)
a.port = port
a:listen()
use({ "b", a })
api.environments()
local seen
wait("pairing ends", function() return paired end)
seen = home.connections
assert(paired:find("no longer in setup()", 1, true), paired)
vim.wait(200)
assert(home.connections == seen)

-- The options that are gone.
said = {}
neotea.setup({ url = "http://x:1" })
neotea.setup({ token_cmd = { "x" } })
assert(#said == 2 and said[1]:find("environments", 1, true) and said[2] == said[1])
api.shutdown()
a:stop()
home:stop()
vim.fn.delete(dir, "rf")
