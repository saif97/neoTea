-- A machine that is unpaired here picks up a pairing made elsewhere when asked, and not before.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end
local server = Server.new({ id = "id-far", token = "far-token" })
require("neotea").setup({ environments = { { name = "far", url = server:url() } } })
local api = require("neotea.api")
local function far() return api.environments()[1] end

api.refresh()
assert(far().status == "offline" and server.connections == 0, "closed: nothing happens")
api.start()
wait("unpaired", function() return far().status == "unpaired" end)
api.refresh()
vim.wait(200)
assert(far().status == "unpaired" and server.connections == 0, "without a token nothing is tried")

-- Another Neovim pairs: it saves the token.
vim.fn.mkdir(dir .. "/neotea", "p")
vim.fn.writefile({ vim.json.encode({ environment = "id-far", token = "far-token" }) }, dir .. "/neotea/far.json")
vim.wait(300)
assert(far().status == "unpaired", "not by itself")
api.refresh()
wait("online", function() return far().status == "online" end)
api.shutdown()
server:stop()
vim.fn.delete(dir, "rf")
