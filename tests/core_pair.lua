-- Pairing with another machine, through the api and through :NeoteaPair.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end
local server = Server.new({ id = "id-far", token = "far-token", code = "CODE123" })
require("neotea").setup({ environments = { { name = "far away", url = server:url() }, { name = "here" } } })
local api = require("neotea.api")
local function far() return api.environments()[1] end
local file = dir .. "/neotea/far%20away.json"
local said = {}
vim.notify = function(message) said[#said + 1] = message end

local function pair(link)
  local done, err
  api.pair(far().id, link, function(e) done, err = true, e end)
  wait("an answer", function() return done end)
  assert(not (err or ""):find("CODE", 1, true) and not (err or ""):find("far-token", 1, true))
  return err
end
local function link(code) return "http://192.168.1.5:3773/pair#token=" .. code end

-- Without a pairing nothing is asked of the server.
api.start()
wait("unpaired", function() return far().status == "unpaired" end)
assert(server.connections == 0 and far().message:find("Not paired", 1, true))
-- :checkhealth says what to run.
package.loaded["neotea.health"] = nil
local report = {}
for _, kind in ipairs({ "start", "ok", "info", "warn", "error" }) do
  vim.health[kind] = function(text, advice) report[#report + 1] = kind .. " " .. text .. (advice and " | " .. advice or "") end
end
require("neotea.health").check()
assert(table.concat(report, "\n"):find("error far away: Not paired.* | Run :NeoteaPair far away"), table.concat(report, "\n"))
report = {}

assert(pair("http://far:1/pair"):find("not a link", 1, true) and server.connections == 0)
assert(pair(link("WRONG")):find("refused the link", 1, true))
assert(vim.fn.filereadable(file) == 0)
-- A link that allows less than neotea needs.
server.scope = "orchestration:read"
assert(pair(link("CODE123")):find("orchestration:operate", 1, true) and vim.fn.filereadable(file) == 0)
server.scope, server.code = nil, "CODE123"

-- The address comes from setup(), and only the code from the link.
assert(not pair(link("CODE123")))
assert(server.form.scope == "orchestration:read orchestration:operate filesystem:read" and server.form.subject_token == "CODE123")
assert(vim.fn.getfperm(file) == "rw-------")
local saved = vim.json.decode(vim.fn.readfile(file)[1])
assert(saved.environment == "id-far" and saved.token == "far-token" and saved.expires_at > os.time() + 29 * 86400)
wait("online", function() return far().status == "online" end)
assert(far().expires_at == saved.expires_at)
-- A second use fails, and the pairing there was stays.
assert(pair(link("CODE123")):find("It was used, has expired", 1, true))
assert(far().status == "online" and vim.fn.filereadable(file) == 1)

-- Revoked on the other machine: say so, forget the token and stop trying.
server.token = "changed"
server.socket:close()
wait("revoked", function() return far().status == "unpaired" and far().message:find("expired or was revoked", 1, true) end)
assert(vim.fn.filereadable(file) == 0 and not far().expires_at)
local seen = server.connections
vim.wait(1200)
assert(server.connections == seen)

-- The command hides the link and keeps it out of every history. The app's own kind of link works too.
vim.cmd("runtime plugin/neotea.lua")
assert(vim.deep_equal(vim.fn.getcompletion("NeoteaPair ", "cmdline"), { "far away" }))
server.code = "CODE456"
local prompt
local inputsecret = vim.fn.inputsecret
vim.fn.inputsecret = function(text)
  prompt = text
  return "t3code://pair?pairingUrl=http%3A%2F%2F192.168.1.5%3A3773%2Fpair%23token%3DCODE456"
end
vim.cmd("NeoteaPair far away")
vim.fn.inputsecret = inputsecret
wait("paired", function() return far().status == "online" and #said > 0 end)
assert(prompt:find("far away", 1, true) and said[1]:find("paired with far away", 1, true))

-- A link typed as an argument leaves the command history at once.
said = {}
vim.api.nvim_feedkeys(vim.keycode(":echo 'kept'<CR>:NeoteaPair http://a:1/pair#token=CODE789<CR>:NeoteaPair t3code://pair?pairingUrl=x%23token%3DCODE789<CR>"), "tx", false)
local history = vim.fn.execute("history all")
assert(history:find("kept", 1, true) and not history:find("CODE", 1, true), history)
assert(#said == 2 and said[1]:find("without the link", 1, true))

-- An end date that no calendar has is dropped, from the server and from the file.
for _, seconds in ipairs({ 1e300, -1e12 }) do
  server.code, server.expires_in = "CODE999", seconds
  assert(not pair(link("CODE999")) and not far().expires_at)
  wait("online", function() return far().status == "online" end)
end
for _, value in ipairs({ "1e300", '"soon"', "-5", "[]" }) do
  api.shutdown()
  vim.fn.writefile({ ('{"environment":"id-far","token":"changed","expires_at":%s}'):format(value) }, file)
  api.start()
  wait("online", function() return far().status == "online" end)
  assert(not far().expires_at, value)
end
server.code, server.expires_in = "CODE999", nil
assert(not pair(link("CODE999")))
wait("online", function() return far().status == "online" end)

-- :checkhealth names each machine.
require("neotea.health").check()
local text = table.concat(report, "\n")
assert(text:find("ok far away: online", 1, true) and text:find("info far away: pair again before 20", 1, true)
  and text:find("error here: ", 1, true), text)
assert(far().status == "online", "the check leaves an open connection alone")

-- Forgetting deletes the token and disconnects. Connecting again reads what is saved.
local id = far().id
api.reconnect(id)
wait("online again", function() return far().status == "online" end)
local forgot
api.forget(id, function(err) assert(not err, err) forgot = true end)
assert(forgot and vim.fn.filereadable(file) == 0 and not far().expires_at)
wait("forgotten", function() return far().status == "unpaired" end)
api.forget(api.environments()[2].id, function(err) assert(err:find("needs no pairing", 1, true), err) forgot = false end)
assert(forgot == false)

for _, secret in ipairs({ "CODE", "far-token", "changed" }) do
  assert(not (table.concat(said, "\n") .. text .. vim.fn.execute("messages") .. vim.fn.execute("history all")):find(secret, 1, true), secret)
end
api.shutdown()
server:stop()
vim.fn.delete(dir, "rf")
