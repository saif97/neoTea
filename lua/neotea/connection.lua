-- One machine's connection to T3: token, identity check, pairing, requests, streams, reconnecting. T3's own API: HTTP
-- snapshots plus Effect RPC over the /ws WebSocket. See packages/contracts in the T3 source.
local http, ws, entries, dpop = require("neotea.http"), require("neotea.ws"), require("neotea.entries"), require("neotea.dpop")
local uv = vim.uv
local M = {}
local token_dir = vim.fn.stdpath("state") .. "/neotea"
local ws_path = "/ws?orchestrationProtocol=2"
local scopes = { "orchestration:read", "orchestration:operate", "filesystem:read" }
local issue = { "t3", "auth", "session", "issue", "--token-only", "--label", "neotea", "--ttl", "30d",
  "--scope", scopes[1], "--scope", scopes[2], "--scope", scopes[3] }
local invalid = "Invalid T3 response (expected protocol 2)"

-- JavaScript may serialize an incomplete UTF-16 pair while a reply is streaming.
local lpeg = vim.lpeg
local prefix = lpeg.P("\\u") * lpeg.S("Dd")
local hex = lpeg.R("09", "af", "AF")
local high = prefix * lpeg.S("89ABab") * hex * hex
local low = prefix * lpeg.S("CDEFcdef") * hex * hex
local repair = lpeg.Cs((lpeg.P("\\\\") + high * low + (high + low) / "�" + 1)^0)
local json_opts = { luanil = { object = true } }
local function decode(body)
  local ok, value = pcall(vim.json.decode, body, json_opts)
  if not ok then value = vim.json.decode(repair:match(body), json_opts) end
  assert(type(value) == "table")
  return value
end

---------------------------------------------------------------- tokens
-- One file per environment: { environment = T3's id of the server it is for, token, expires_at }. A pairing that renews
-- itself also has `key`, our private key, and `token_expires_at`: its tokens last an hour, and `expires_at` is when it
-- lapses if not renewed.
local function token_file(env) return token_dir .. "/" .. env.file .. ".json" end
local function read(path) return table.concat(vim.fn.readfile(path), "\n") end

-- Epoch seconds that os.date can show, or nil.
local function time(value)
  return type(value) == "number" and value > 0 and value < 1e11 and value or nil
end

-- Until December 2026 the files held a bare token and were named by a hash. Those tokens work for 30 days.
local function delete_old_tokens()
  for name in vim.fs.dir(token_dir) do
    if #name == 64 and name:find("^%x+$") then uv.fs_unlink(token_dir .. "/" .. name) end
  end
end

local function load(env)
  local ok, saved = pcall(function() return decode(read(token_file(env))) end)
  if ok and type(saved.environment) == "string" and type(saved.token) == "string" and saved.token:match("^[%w%p]+$") then
    return saved
  end
end

local function save(env, saved)
  local text = vim.json.encode(saved)
  vim.fn.mkdir(token_dir, "p", 448)
  local fd, tmp = uv.fs_mkstemp(token_file(env) .. ".XXXXXX") -- mode 0600
  if not fd then return false end
  local n = uv.fs_write(fd, text, 0)
  uv.fs_close(fd)
  if n == #text and uv.fs_rename(tmp, token_file(env)) then return true end
  uv.fs_unlink(tmp)
  return false
end

local window = 30 * 86400 -- T3's RENEWABLE_SESSION_WINDOW
local margin = 600 -- renew this long before a token ends

-- What T3 answers to /oauth/token, checked.
local function granted(reply)
  local got = decode(reply)
  assert((got.token_type == "Bearer" or got.token_type == "DPoP") and got.access_token:match("^[%w%p]+$"))
  assert(type(got.expires_in) == "number")
  return got
end

local function form(fields)
  local body = {}
  for name, value in pairs(fields) do body[#body + 1] = name .. "=" .. value end
  return table.concat(body, "&")
end

local exchange = "urn:ietf:params:oauth:grant-type:token-exchange"
local access_token = "urn:ietf:params:oauth:token-type:access_token"
local clocks = "T3 refused our proof because the two machines' clocks differ"

-- The address and T3's id of the server on this machine, from its own files.
local function this_machine()
  local dir = vim.fn.expand("~/.t3/userdata/")
  local ok, url, id = pcall(function()
    return decode(read(dir .. "server-runtime.json")).origin, vim.trim(read(dir .. "environment-id"))
  end)
  if ok and type(url) == "string" and id ~= "" then return url, id end
end

---------------------------------------------------------------- one connection
-- Find a server and ask who it is, without sending it anything secret. `cb(err, peer, id)`.
local function reach(url, scope, cb)
  http.resolve(url, scope, function(err, peers)
    if err then return cb(err) end
    local function try(i)
      http.request(peers[i], "/.well-known/t3/environment", { scope = scope }, function(failed, status, body)
        local ok, server = pcall(decode, body or "")
        local t3 = status == 200 and ok and type(server.environmentId) == "string"
        if not t3 and peers[i + 1] then return try(i + 1) end
        if failed or status ~= 200 then return cb(failed or "T3 HTTP error " .. status) end
        if not t3 then return cb("This is not a T3 server") end
        if server.orchestrationProtocolVersion ~= 2 then return cb("Its T3 version does not fit this neotea (expected protocol 2)") end
        local renews = type(server.capabilities) == "table" and server.capabilities.accessTokenRenewal == true
        cb(nil, peers[i], server.environmentId, renews)
      end)
    end
    try(1)
  end)
end

-- `lost(message, permanent, lasted, unpaired)` runs once, when the connection fails. `unpaired` means that only a new
-- pairing helps.
local function open(env, ready, online, lost)
  local s, alive, scope, pending, serial = {}, true, {}, {}, 0
  local timer, job, socket, token, fresh, online_at = uv.new_timer(), nil, nil, nil, false, nil
  local last = uv.now()

  function s.close(reason)
    if not alive then return end
    alive = false
    http.close(scope)
    timer:close()
    if job and not job:is_closing() then job:kill(15) end
    for _, request in pairs(pending) do
      if not request.stream then pcall(request.cb, reason) end
    end
  end

  local function fail(message, permanent, unpaired)
    if not alive then return end
    s.close(message)
    lost(message, permanent, online_at and uv.now() - online_at >= 15000, unpaired)
  end
  s.fail = fail

  -- An error while handling one server's data ends its connection, and only that.
  local function guard(fn)
    return function(...)
      if alive and not pcall(fn, ...) then fail(invalid) end
    end
  end

  local prove, renewing, tried = nil, false, 0

  local function rejected(body)
    local saved = load(env)
    if saved and saved.token ~= token then return fail("T3 rejected an old token, using the new one") end
    if saved and saved.key then
      -- Only renewing can tell whether the pairing is still good, so nothing is thrown away here.
      if type(body) == "string" and body:find("time_window", 1, true) then return fail(clocks) end
      env.stale = token
      return fail("T3 rejected the token, renewing it")
    end
    uv.fs_unlink(token_file(env))
    if env.url then
      env.expires_at = nil
      return fail("The pairing has expired or was revoked. Run t3 pair on that machine, then :NeoteaPair here", true, true)
    end
    if fresh then return fail("T3 rejected a newly issued token", true) end
    fail("T3 authentication expired, reissuing token")
  end

  local function send(message) socket:write(ws.frame(vim.json.encode(message))) end

  function s.rpc(method, payload, cb, stream)
    if not alive then pcall(cb, "T3 disconnected"); return end
    serial = serial + 1
    local id = tostring(serial)
    pending[id] = { cb = cb, stream = stream }
    send({ _tag = "Request", id = id, tag = method, payload = payload, headers = {} })
    return function()
      if alive and pending[id] then
        pending[id] = nil
        send({ _tag = "Interrupt", requestId = id, interruptors = {} })
      end
    end
  end

  local function receive(op, body)
    if not alive then return end
    last = uv.now()
    if op == 8 then return fail("T3 closed the connection") end
    if op == 9 then return socket:write(ws.frame(body, 10)) end
    if op == 10 then return end
    local msg = decode(body)
    if msg._tag == "Pong" then return end
    assert(msg._tag == "Chunk" or msg._tag == "Exit")
    local req = pending[msg.requestId]
    if not req then return end
    if msg._tag == "Chunk" then
      send({ _tag = "Ack", requestId = msg.requestId })
      for _, item in ipairs(msg.values) do pcall(req.cb, nil, item) end
    else
      -- The reply is the server's, so it may be anything. Whatever it is, the caller gets an answer.
      local exit = type(msg.exit) == "table" and msg.exit or {}
      local success = not req.stream and exit._tag == "Success"
      local default = req.stream and "T3 stream ended" or "T3 rejected the request"
      local ok, message = pcall(function()
        local text = ((((exit.cause or {})[1] or {}).error or {}).message)
        if type(text) ~= "string" then return default end
        if text:find(token, 1, true) then return "T3 rejected the request" end
        return (entries.clean(text):gsub("%s+", " ")):sub(1, 300)
      end)
      pending[msg.requestId] = nil
      if success then return pcall(req.cb, nil, exit.value) end
      -- The third value is T3's name for the error, if it gave one.
      local tag = ((((exit.cause or {})[1] or {}).error or {})._tag)
      pcall(req.cb, ok and message or default, nil, type(tag) == "string" and tag or nil)
    end
  end

  -- The server has shown that it is the one this token is for.
  local function enter(peer, id)
    s.peer = peer
    function s.get(path, cb)
      local full = "/api/orchestration/" .. path
      local proof = prove and prove("GET", peer.authority, full, token)
      http.request(peer, full, { scope = scope, token = token, proof = proof }, guard(function(err, status, body)
        if status == 401 then return rejected(body) end
        if err or status ~= 200 then return cb(err or "T3 HTTP error " .. status) end
        local ok, data = pcall(decode, body)
        if not ok then return cb(invalid) end
        cb(nil, data)
      end))
    end
    -- Send a file to the upload address T3 gave out, which is signed, so no token goes with it. `source` is for
    -- http.request. Returns a function that cancels it, after which `cb` is not called. `cb(err)`.
    function s.upload(url, source, progress, cb)
      local mine = {}
      local function stop() http.close(mine) end
      scope[stop] = true
      http.request(peer, url, { scope = mine, source = source, progress = progress }, guard(function(err, status, body)
        scope[stop] = nil
        if err then return cb(err) end
        if status == 204 then return cb() end
        local detail = vim.trim((entries.clean(body or ""):gsub("%s+", " ")):sub(1, 200))
        cb(("Upload rejected (%d)%s"):format(status, detail ~= "" and ": " .. detail or ""))
      end))
      return function()
        scope[stop] = nil
        stop()
      end
    end
    -- Get a file from an address T3 gave out, which is signed too. `cb(err, bytes)`.
    function s.download(url, cb)
      http.request(peer, url, { scope = scope }, guard(function(err, status, body)
        if err or status ~= 200 then return cb(err or "T3 HTTP error " .. status) end
        cb(nil, body)
      end))
    end
    local reader = ws.reader(receive)
    local proof = prove and prove("GET", peer.authority, ws_path, token)
    http.request(peer, ws_path, { scope = scope, token = token, proof = proof, receive = guard(function(data)
      if not data then return fail("T3 disconnected") end
      reader(data)
    end) }, guard(function(err, status, sock)
      if status == 401 then return rejected(sock) end
      if err or status ~= 101 then return fail(err or "T3 HTTP error " .. status) end
      socket = sock
      s.get("shell", function(e, snapshot)
        if e then return fail(e) end
        s.server = id
        ready(s, snapshot)
        if not alive then return end
        fresh, online_at = false, uv.now()
        online()
      end)
    end))
  end

  -- Trade the token, expired or not, for a fresh one on the same pairing. `cb(saved)` once it is stored.
  local function renew(peer, saved, cb)
    renewing, tried = true, uv.now()
    local body = form({ grant_type = exchange, subject_token = saved.token, subject_token_type = access_token,
      requested_token_type = access_token })
    local proof = prove("POST", peer.authority, "/oauth/token")
    http.request(peer, "/oauth/token", { scope = scope, body = body, proof = proof }, guard(function(err, status, reply)
      renewing = false
      if status == 401 then
        if reply:find("time_window", 1, true) then return cb(nil, clocks) end
        token = saved.token
        -- Another Neovim may have renewed or paired meanwhile.
        local now = load(env)
        if now and now.token ~= token then return fail("T3 rejected an old token, using the new one") end
        uv.fs_unlink(token_file(env))
        env.expires_at, env.renews = nil, nil
        return fail("The pairing has expired or was revoked. Run t3 pair on that machine, then :NeoteaPair here", true, true)
      end
      if err or status ~= 200 then return cb(nil, err or "Cannot renew the token: T3 HTTP error " .. status) end
      local got = granted(reply)
      assert(got.token_type == "DPoP")
      local now = os.time()
      local fresher = { environment = saved.environment, key = saved.key, token = got.access_token,
        token_expires_at = now + got.expires_in, expires_at = now + window }
      if not save(env, fresher) then return cb(nil, "Cannot store T3 token") end
      env.expires_at = fresher.expires_at
      cb(fresher)
    end))
  end

  -- While connected: T3 keeps the socket open only if the token is renewed before it ends.
  local function keep_fresh(peer)
    if renewing or uv.now() - tried < 30000 then return end
    local saved = load(env)
    if not saved or not saved.key then return end
    -- Renewed or paired by another Neovim.
    token = saved.token
    env.expires_at = time(saved.expires_at)
    if (time(saved.token_expires_at) or 0) - os.time() > margin then return end
    renew(peer, saved, function(fresher) if fresher then token = fresher.token end end)
  end

  -- Only for this machine, where the t3 command can issue a token.
  local function new_token(id, cb)
    local ok, started = pcall(vim.system, issue, { timeout = 10000 }, vim.schedule_wrap(guard(function(result)
      job = nil
      local value = vim.trim(result.stdout or "")
      if result.code ~= 0 or not value:match("^[%w%p]+$") then return fail("Failed to issue T3 token") end
      if not save(env, { environment = id, token = value, file_search = true }) then return fail("Cannot store T3 token") end
      fresh = true
      cb(value)
    end)))
    if not ok then return fail("Cannot run t3 to issue a token") end
    job = started
  end

  function s.run()
    local tick = uv.now()
    timer:start(5000, 5000, vim.schedule_wrap(guard(function()
      local now = uv.now()
      -- A suspended editor could not send pings. Give the server another tick to reply.
      if now - tick > 10000 then last = now end
      tick = now
      if now - last > 15000 then return fail("T3 connection timed out") end
      if socket then send({ _tag = "Ping" }) end
      if socket and prove then keep_fresh(s.peer) end
    end)))

    local saved, url, id = load(env), env.url, nil
    if url then
      if not saved then return fail("Not paired. Run t3 pair on that machine, then :NeoteaPair here", true, true) end
      id, env.expires_at, env.renews = saved.environment, time(saved.expires_at), saved.key ~= nil or nil
      if saved.key then
        local why = dpop.unavailable()
        if why then return fail("This pairing needs OpenSSL 3 to sign with. " .. why, true) end
        local ok, made = pcall(dpop.prover, saved.key)
        if not ok then return fail("The saved key is damaged. Pair again with :NeoteaPair", true, true) end
        prove = made
      end
    else
      url, id = this_machine()
      if not url then return fail("Start T3 on this machine") end
      -- Renew local tokens issued before file search, or before T3 was set up anew.
      if saved and (saved.environment ~= id or not saved.file_search) then saved = nil end
    end
    reach(url, scope, guard(function(err, peer, found)
      if err then return fail(err) end
      if found ~= id then
        return fail("A different T3 server answers here than before, so neotea did not sign in. "
          .. (env.url and "If you expected that, pair again with :NeoteaPair" or "Restart T3 on this machine"), true, env.url ~= nil)
      end
      local function go(value)
        token = value
        enter(peer, id)
      end
      if not saved then return new_token(id, go) end
      local stale = env.stale == saved.token
      env.stale = nil
      if not prove or not stale and (time(saved.token_expires_at) or 0) - os.time() > margin then return go(saved.token) end
      renew(peer, saved, function(fresher, problem)
        if not fresher then return fail(problem) end
        go(fresher.token)
      end)
    end))
  end
  return s
end

---------------------------------------------------------------- the module
-- Keeps one environment connected. `status(name, message)`, `ready(session, snapshot)`.
function M.new(env, status, ready)
  delete_old_tokens()
  local session, retry, delay
  local function connect()
    retry = nil
    status("connecting")
    session = open(env, ready, function() status("online") end, function(message, permanent, lasted, unpaired)
      session = nil
      if lasted then delay = 500 end
      if not permanent then
        retry = vim.defer_fn(connect, delay)
        delay = math.min(30000, delay * 2)
      end
      status(unpaired and "unpaired" or "offline", message)
    end)
    session.run()
  end
  return {
    start = function()
      if session or retry then return end
      delay = 500
      connect()
    end,
    stop = function()
      if retry then retry:close() end
      local old = session
      session, retry = nil, nil
      if old then old.close("T3 disconnected") end
    end,
  }
end

-- Whether a pairing is saved for this machine, as one made in another Neovim would be.
function M.paired(env) return load(env) ~= nil end

-- Why pairings here cannot renew themselves, or nil.
M.no_renewal = dpop.unavailable

-- Trade a one-time link from `t3 pair` for a token of our own. `cb(err)`.
function M.pair(env, link, cb)
  if not env.url then return cb("This machine needs no pairing") end
  local code = vim.uri_decode(link):match("[#?&]token=(%w+)")
  if not code then return cb("That is not a link from t3 pair") end
  local scope = {}
  local function step(fn)
    return function(err, ...)
      if err then return cb(err) end
      local ok, problem = pcall(fn, ...)
      if not ok or problem then
        http.close(scope)
        cb(ok and problem or invalid)
      end
    end
  end
  reach(env.url, scope, step(function(peer, id, renews)
    local body = form({
      grant_type = exchange, subject_token = code, subject_token_type = "urn:t3:params:oauth:token-type:environment-bootstrap",
      requested_token_type = access_token, scope = table.concat(scopes, "%20"), client_label = "neotea",
    })
    -- Bind the token to a key of our own, so that it renews. Only for a T3 that renews: others would end it in an hour.
    local key, proof
    if renews and not dpop.unavailable() then
      key = dpop.generate()
      proof = dpop.prover(key)("POST", peer.authority, "/oauth/token")
    end
    http.request(peer, "/oauth/token", { scope = scope, body = body, proof = proof }, step(function(status, reply)
      if status == 401 and reply:find("time_window", 1, true) then return clocks end
      if status == 401 then return "T3 refused the link. It was used, has expired, or is from another machine" end
      if status ~= 200 then return "T3 did not accept the link (HTTP " .. status .. ")" end
      local got = granted(reply)
      local bound = got.token_type == "DPoP"
      assert(key or not bound)
      for _, name in ipairs(scopes) do
        if not vim.list_contains(vim.split(got.scope, " "), name) then return "The link must allow " .. table.concat(scopes, " and ") end
      end
      local now = os.time()
      local saved = { environment = id, token = got.access_token, expires_at = now + got.expires_in }
      if bound then saved.key, saved.token_expires_at, saved.expires_at = key, saved.expires_at, now + window end
      if not save(env, saved) then return "Cannot store T3 token" end
      vim.schedule(cb)
    end))
  end))
end

return M
