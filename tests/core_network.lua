-- Slow names, silent addresses and routes outside Tailscale. Names and routes are faked, the servers are real.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local uv = vim.uv
local function wait(what, ms, fn) assert(vim.wait(ms, fn, 5), what) end
local a = Server.new({ id = "id-a", token = "token-a" })
local other = Server.new({ id = "id-b", token = "token-b" })
vim.fn.mkdir(dir .. "/neotea", "p")
for _, name in ipairs({ "a", "dead1", "dead2", "dead3" }) do
  vim.fn.writefile({ vim.json.encode({ environment = "id-a", token = "token-a" }) }, dir .. "/neotea/" .. name .. ".json")
end

local names, asked = {}, 0 -- names[host] is a list of addresses. Other names are never answered.
uv.getaddrinfo = function(host, _, _, cb)
  asked = asked + 1
  if names[host] then cb(nil, vim.tbl_map(function(ip) return { addr = ip } end, names[host])) end
  return {}
end
uv.cancel = function() end
-- routes[ip] says what is behind a Tailscale address: { server, from = our own address }, or nothing at all.
local routes, new_tcp = {}, uv.new_tcp
uv.new_tcp = function()
  local tcp, route = new_tcp(), nil
  return setmetatable({}, { __index = function(_, method)
    return function(_, ...)
      if method == "connect" then
        local ip, port, cb = ...
        if ip:find("^127%.") then return tcp:connect(ip, port, cb) end
        route = routes[ip]
        return route and tcp:connect("127.0.0.1", route[1].port, cb) or true
      end
      if method == "getsockname" and route then return route.from and { ip = route.from } end
      return tcp[method](tcp, ...)
    end
  end })
end

local api = require("neotea.api")
local function state(name) for _, e in ipairs(api.environments()) do if e.name == name then return e end end end
local function use(url) require("neotea").setup({ environments = { { name = "a", url = url } } }) end
local function offline(message)
  wait(message, 6000, function() return state("a").status == "offline" and (state("a").message or ""):find(message, 1, true) end)
end

-- Names nobody answers for don't hold up a machine given by its address.
require("neotea").setup({ environments = { { name = "dead1", url = "http://dead1:1" }, { name = "dead2", url = "http://dead2:1" },
  { name = "dead3", url = "http://dead3:1" }, { name = "a", url = a:url() } } })
api.start()
wait("an address needs no lookup", 1000, function() return state("a").status == "online" end)
assert(asked == 3 and state("dead1").status == "connecting")
api.shutdown()
-- The address is still checked, however it is written.
for url, message in pairs({ ["http://192.168.1.5:1"] = "not a Tailscale one", ["http://[::ffff:100.64.0.1]:1"] = "must look like",
  ["http://[fe80::1]:1"] = "not a Tailscale one", ["http://127.0.0.999:1"] = "Cannot connect", ["http://[fd7a:115c:a1e0:1:2]:1"] = "Cannot connect" }) do
  uv.new_tcp, routes = new_tcp, uv.new_tcp
  use(url)
  api.start()
  offline(message)
  api.shutdown()
  uv.new_tcp, routes = routes, {}
end
assert(asked == 3)

-- The first address drops everything: try the second before the attempt is over.
names.desk = { "fd7a:115c:a1e0::1", "100.64.0.1" }
routes = { ["100.64.0.1"] = { a, from = "100.64.0.9" } }
use("http://desk:" .. a.port)
api.start()
wait("the second address", 7000, function() return state("a").status == "online" end)
api.shutdown()

-- The first address answers, but it is no T3.
other.body["/.well-known/t3/environment"] = "<html>"
routes["fd7a:115c:a1e0::1"] = { other, from = "fd7a:115c:a1e0::9" }
api.start()
wait("the T3 behind the second address", 2000, function() return state("a").status == "online" end)
assert(not other.received:find("Authorization", 1, true))
api.shutdown()

-- A Tailscale address reached some other way, for instance with Tailscale off: nothing is sent there.
names.desk = { "100.64.0.1" }
for _, from in ipairs({ "192.168.1.7", "10.0.0.2", "172.17.0.2", false }) do
  routes = { ["100.64.0.1"] = { a, from = from or nil } }
  vim.wait(100) -- the last bytes of the connection before
  a.received = ""
  api.start()
  offline("through Tailscale")
  vim.wait(100)
  assert(a.received == "", "sent bytes from " .. tostring(from) .. ": " .. a.received:sub(1, 80):gsub("%c", "."))
  api.shutdown()
end
a:stop()
other:stop()
vim.fn.delete(dir, "rf")
