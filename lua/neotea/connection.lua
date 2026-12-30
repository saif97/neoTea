local config, ws = require("neotea.config"), require("neotea.ws")
local uv = vim.uv
local M = {}
local current, retry, delay = nil, nil, 500
local token_dir = vim.fn.stdpath("state") .. "/neotea"
local ws_path = "/ws?orchestrationProtocol=2"
local issue = { "t3", "auth", "session", "issue", "--token-only", "--label", "neotea", "--ttl", "30d",
  "--scope", "orchestration:read", "--scope", "orchestration:operate" }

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

local function close(session, reason)
  current = nil
  if session.job and not session.job:is_closing() then session.job:kill(15) end
  if session.dns then uv.cancel(session.dns) end
  session.timer:close()
  for sock in pairs(session.sockets) do sock:close() end
  for _, request in pairs(session.pending) do
    if not request.stream then pcall(request.cb, reason) end
  end
end

function M.shutdown()
  if retry then retry:close(); retry = nil end
  if current then close(current, "T3 disconnected") end
end

local function connect(status, ready)
  local s = { sockets = {}, pending = {}, timer = uv.new_timer() }
  current = s
  status("connecting")
  local function fail(message, permanent)
    if current ~= s then return end
    if not permanent then
      retry = vim.defer_fn(function()
        retry = nil
        connect(status, ready)
      end, delay)
      delay = math.min(30000, delay * 2)
    end
    close(s, message)
    status("offline", message)
  end

  s.fail = fail

  -- All callbacks are serialized on Neovim's loop. Ignore jobs from an old connection.
  local function guard(fn)
    return vim.schedule_wrap(function(...)
      if current == s and not pcall(fn, ...) then fail("Invalid T3 response (expected protocol 2)") end
    end)
  end

  local origin = config.origin() or ""
  local authority = origin:match("^http://([%w%.%-%[%]:_]+)$")
  if not authority then return fail("Start T3 or configure an http:// origin") end
  local host, port = authority:match("^(.-):(%d+)$")
  host = (host or authority):gsub("^%[(.*)%]$", "%1")
  port = tonumber(port) or 80
  local a, b, c = host:match("^127%.(%d+)%.(%d+)%.(%d+)$")
  local loopback = host == "localhost" or host == "::1" or
    (a and tonumber(a) <= 255 and tonumber(b) <= 255 and tonumber(c) <= 255)
  if not loopback and not config.token_cmd then
    return fail("Configure token_cmd for a non-loopback T3 URL", true)
  end
  s.host = loopback and uv.os_gethostname() or host
  if host == "localhost" then host = "127.0.0.1" end
  local cmd = config.token_cmd or issue
  if type(cmd) == "string" then cmd = { vim.o.shell, vim.o.shellcmdflag, cmd } end
  local file = token_dir .. "/" .. vim.fn.sha256(origin .. vim.json.encode(cmd))
  local token, address, socket, last = nil, nil, nil, uv.now()
  local serial, fresh, online_at = 0, false, nil
  local function send(message)
    socket:write(ws.frame(vim.json.encode(message)))
  end

  function s.rpc(method, payload, cb, stream)
    if current ~= s then pcall(cb, "T3 disconnected"); return end
    serial = serial + 1
    local id = tostring(serial)
    s.pending[id] = { cb = cb, stream = stream }
    send({ _tag = "Request", id = id, tag = method, payload = payload, headers = {} })
    return function()
      if s == current and s.pending[id] then
        s.pending[id] = nil
        send({ _tag = "Interrupt", requestId = id, interruptors = {} })
      end
    end
  end

  local function receive(op, body)
    if current ~= s then return end
    last = uv.now()
    if op == 8 then return fail("T3 closed the connection") end
    if op == 9 then return socket:write(ws.frame(body, 10)) end
    if op == 10 then return end
    local msg = decode(body)
    if msg._tag == "Pong" then return end
    assert(msg._tag == "Chunk" or msg._tag == "Exit")
    local req = s.pending[msg.requestId]
    if not req then return end
    if msg._tag == "Chunk" then
      send({ _tag = "Ack", requestId = msg.requestId })
      for _, item in ipairs(msg.values) do pcall(req.cb, nil, item) end
    else
      s.pending[msg.requestId] = nil
      if not req.stream and msg.exit._tag == "Success" then return pcall(req.cb, nil, msg.exit.value) end
      local cause = (msg.exit.cause or {})[1] or {}
      local message = (cause.error or {}).message or (req.stream and "T3 stream ended" or "T3 rejected the request")
      if message:find(token, 1, true) then message = "T3 rejected the request" end
      pcall(req.cb, (message:gsub("%c", " ")):sub(1, 300))
    end
  end

  local function request(path, cb)
    local upgrade = path == ws_path
    local key = upgrade and vim.base64.encode(uv.random(16))
    local sock = uv.new_tcp()
    local function finish(err, data)
      if not s.sockets[sock] then return end
      if upgrade then return fail(err) end
      s.sockets[sock] = nil
      sock:close()
      cb(err, data)
    end
    s.sockets[sock] = { started = uv.now(), finish = finish }
    local headers = "GET " .. path .. " HTTP/1.1\r\nHost: " .. authority ..
      "\r\nx-t3-orchestration-protocol: 2\r\nAuthorization: Bearer " .. token .. "\r\n"
    if upgrade then
      headers = headers .. "Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: " .. key .. "\r\n"
    else
      headers = headers .. "Connection: close\r\n"
    end
    local chunks, buffer, reader = {}, "", nil
    sock:connect(address, port, guard(function(err)
      if not s.sockets[sock] then return end
      if err then return finish("Cannot connect to T3") end
      sock:write(headers .. "\r\n")
      sock:read_start(guard(function(read_err, data)
        if not s.sockets[sock] then return end
        if read_err then return finish("T3 socket read failed") end
        if not data then
          if upgrade or buffer then return finish("T3 disconnected") end
          local ok, result = pcall(decode, table.concat(chunks))
          if not ok then return finish("Invalid T3 response (expected protocol 2)") end
          return finish(nil, result)
        end
        if buffer then
          buffer = buffer .. data
          local pos = buffer:find("\r\n\r\n", 1, true)
          if not pos then return end
          local head = buffer:sub(1, pos + 1)
          data, buffer = buffer:sub(pos + 4), nil
          local code = head:match("^HTTP/%d%.%d (%d+)")
          if code == "401" then
            uv.fs_unlink(file)
            if fresh then return fail("T3 rejected a newly issued token. Check token_cmd and reconnect.", true) end
            return fail("T3 authentication expired, reissuing token")
          end
          if code == "426" then return fail("T3 protocol mismatch (expected version 2)") end
          if code ~= (upgrade and "101" or "200") then return finish("T3 HTTP error " .. (code or "unknown")) end
          if upgrade then
            local accept = head:lower():find("\r\nsec%-websocket%-accept:")
            assert(accept and head:sub(accept):match(": *([^\r]+)") == ws.accept(key))
            reader, socket = ws.reader(receive), sock
            cb()
          end
        end
        if reader then reader(data) else chunks[#chunks + 1] = data end
      end))
    end))
  end

  function s.get(path, cb) request("/api/orchestration/" .. path, cb) end

  local function authenticate(value)
    token = value
    s.dns = uv.getaddrinfo(host, nil, { socktype = "stream" }, guard(function(err, addresses)
      s.dns = nil
      if err or not addresses[1] then return fail("Cannot resolve T3 host") end
      address = addresses[1].addr
      request(ws_path, function()
        s.get("shell", function(err, snapshot)
          if err then return fail(err) end
          ready(s, snapshot)
          fresh, online_at = false, uv.now()
          status("online")
        end)
      end)
    end))
  end
  local tick = uv.now()
  s.timer:start(5000, 5000, guard(function()
    local now = uv.now()
    if online_at and now - online_at >= 15000 then delay = 500 end
    -- A suspended editor could not send pings. Give the server another tick to reply.
    if now - tick > 10000 then last = now end
    tick = now
    if now - last > 15000 then return fail("T3 connection timed out") end
    for sock, request in pairs(s.sockets) do
      if sock ~= socket and now - request.started > 30000 then
        request.finish("T3 request timed out")
        if current ~= s then return end
      end
    end
    if socket then send({ _tag = "Ping" }) end
  end))
  if vim.fn.filereadable(file) == 1 then
    local cached = vim.fn.readfile(file, "", 1)[1]
    if cached and cached:match("^%S+$") then return authenticate(cached) end
  end
  local ok, job = pcall(vim.system, cmd, { timeout = 10000 }, guard(function(result)
    s.job = nil
    local value = vim.trim(result.stdout or "")
    if result.code ~= 0 or not value:match("^%S+$") then return fail("Failed to issue T3 token") end
    vim.fn.mkdir(token_dir, "p", 448)
    local fd, tmp = uv.fs_mkstemp(file .. ".XXXXXX")
    if not fd then return fail("Cannot store T3 token") end
    local n = uv.fs_write(fd, value, 0)
    uv.fs_close(fd)
    if n ~= #value or not uv.fs_rename(tmp, file) then
      uv.fs_unlink(tmp)
      return fail("Cannot store T3 token")
    end
    fresh = true
    authenticate(value)
  end))
  if not ok then return fail("Cannot run T3 token command") end
  s.job = job
end

function M.start(status, ready)
  if current or retry then return end
  delay = 500
  connect(status, ready)
end

return M
