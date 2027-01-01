-- A pairing bound to a key of our own, which renews itself. The signatures are checked against T3 itself by hand.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end
local openssl = require("neotea.openssl")
if openssl.unavailable() then
  print("skipped: " .. openssl.unavailable())
  return vim.fn.delete(dir, "rf")
end

-- A key survives being saved, and what it signs is 64 bytes.
local saved_key = openssl.generate()
local key = openssl.key(saved_key)
assert(#key.x == 32 and #key.y == 32 and openssl.key(saved_key).x == key.x and #key.sign("hello") == 64)
assert(openssl.generate() ~= saved_key and not pcall(openssl.key, vim.base64.encode("junk")))

local server = Server.new({ id = "id-far", token = "first", code = "CODE1", renews = true })
require("neotea").setup({ environments = { { name = "far", url = server:url() } } })
local api = require("neotea.api")
local function far() return api.environments()[1] end
local file = dir .. "/neotea/far.json"
local function saved() return vim.json.decode(vim.fn.readfile(file)[1]) end
local function write(fields) vim.fn.writefile({ vim.json.encode(fields) }, file) end
local function restart()
  api.shutdown()
  server.proofs = {}
  api.start()
end

api.start()
local done, err
api.pair(far().id, server:url() .. "/pair#token=CODE1", function(e) done, err = true, e end)
wait("paired", function() return done end)
assert(not err, err)
wait("online", function() return far().status == "online" end)
assert(far().renews and far().expires_at > os.time() + 29 * 86400)
assert(vim.fn.getfperm(file) == "rw-------" and saved().key and saved().token_expires_at <= os.time() + 3600)
-- Every request is signed, and the private key never leaves.
assert(not server.received:find(saved().key, 1, true) and not server.received:find("Bearer", 1, true))
local jti, paths = {}, {}
for _, proof in ipairs(server.proofs) do
  assert(proof.header.typ == "dpop+jwt" and proof.header.alg == "ES256" and not proof.header.jwk.d)
  assert(proof.payload.htu == server:url() .. proof.path and not jti[proof.payload.jti])
  assert((proof.path == "/oauth/token") == (proof.payload.ath == nil) and proof.payload.htm == (proof.path == "/oauth/token" and "POST" or "GET"))
  jti[proof.payload.jti], paths[proof.path] = true, true
end
assert(paths["/oauth/token"] and paths["/ws"] and paths["/api/orchestration/shell"])

-- A token that has ended is renewed before it is used.
local record = saved()
record.token_expires_at = os.time() - 1
write(record)
server.next_token = "second"
restart()
wait("renewed", function() return far().status == "online" and saved().token == "second" end)
assert(server.form.subject_token == "first" and saved().key == record.key)
assert(server.proofs[1].path == "/oauth/token")

-- A token T3 refuses is renewed, and the pairing is kept.
api.shutdown()
server.token, server.status["/api/orchestration/shell"] = "second", 401
api.start()
wait("refused", function() return far().status == "offline" end)
server.status["/api/orchestration/shell"], server.next_token = nil, "third"
wait("renewed again", function() return far().status == "online" and saved().token == "third" end)

-- Clocks that differ lose nothing.
record = saved()
record.token_expires_at = 1
write(record)
server.refusal = '{"dpopFailureReason":"time_window"}'
restart()
wait("clocks", function() return (far().message or ""):find("clocks differ", 1, true) end)
assert(far().status == "offline" and vim.fn.filereadable(file) == 1)

-- A pairing T3 no longer renews is over.
server.refusal = "{}"
restart()
wait("unpaired", function() return far().status == "unpaired" and far().message:find("expired or was revoked", 1, true) end)
assert(vim.fn.filereadable(file) == 0)

-- A T3 that does not renew gets a plain pairing.
server.renews, server.refusal, server.code, server.proofs = nil, nil, "CODE2", {}
done = nil
api.pair(far().id, server:url() .. "/pair#token=CODE2", function(e) done, err = true, e end)
wait("paired", function() return done end)
assert(not err, err)
wait("online", function() return far().status == "online" end)
assert(not saved().key and not far().renews and #server.proofs == 0)

api.shutdown()
server:stop()
vim.fn.delete(dir, "rf")
