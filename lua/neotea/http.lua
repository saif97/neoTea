-- The only place that opens a socket. There is no TLS, so it talks to this machine and to Tailscale peers,
-- whose traffic is already encrypted, and to nothing else.
-- `scope` is a table that holds what is under way. http.close(scope) ends all of it without callbacks.
local ws = require("neotea.ws")
local uv, wrap = vim.uv, vim.schedule_wrap
local M = {}

-- `ip` is a numeric address, never a name.
local function loopback(ip) return ip == "::1" or ip:find("^127%.%d+%.%d+%.%d+$") ~= nil end
local function allowed(ip)
  local b = tonumber(ip:match("^100%.(%d+)%.%d+%.%d+$"))
  return loopback(ip) or (b ~= nil and b >= 64 and b <= 127) or vim.startswith(ip, "fd7a:115c:a1e0:")
end

function M.close(scope)
  for cancel in pairs(scope) do
    scope[cancel] = nil
    cancel()
  end
end

-- Find the server. `cb(err, peers)`, one peer per allowed address.
function M.resolve(url, scope, cb)
  local authority = url:match("^http://([^/]+)/?$") or ""
  local host, port = authority:match("^([%w%.%-]+):?(%d*)$")
  if not host then host, port = authority:match("^%[([%x:]+)%]:?(%d*)$") end
  port = port == "" and 80 or tonumber(port)
  -- Don't repeat the url: a pairing link pasted there holds a secret.
  if not host or port > 65535 then return cb("Its url must look like http://host:port") end
  local request
  local function cancel() if request then uv.cancel(request) end end
  scope[cancel] = true
  local answer = wrap(function(err, found)
    if not scope[cancel] then return end
    scope[cancel] = nil
    if err or #found == 0 then return cb("Cannot find its address") end
    local peers = {}
    for _, item in ipairs(found) do
      if allowed(item.addr) then
        peers[#peers + 1] = { address = item.addr, port = port, authority = authority }
      end
    end
    if #peers == 0 then return cb("Refused to connect: its address is not a Tailscale one") end
    cb(nil, peers)
  end)
  -- Lookups share a queue of two, so an address must not wait there behind other machines' names.
  if host:find(":", 1, true) or host:find("^%d+%.%d+%.%d+%.%d+$") then return answer(nil, { { addr = host:lower() } }) end
  request = uv.getaddrinfo(host, nil, { socktype = "stream" }, answer)
end

-- `cb(err, status, body)`. `o.token` signs in, `o.proof` is the DPoP proof that goes with it. With `o.receive` this asks for a WebSocket: after `cb(nil, 101, socket)`,
-- `o.receive` gets each piece of data, and nil at the end.
-- With `o.source` = { size, type, next(cb) } this POSTs a body that is never held whole: `next` calls `cb(err, data)`
-- for each piece and `cb()` at the end, and the pieces must add up to `size`. One piece is in flight at a time.
-- `o.progress(sent)` follows. A transfer that moves nothing for 60 seconds fails.
function M.request(peer, path, o, cb)
  assert(allowed(peer.address))
  local sock, timer, scope = uv.new_tcp(), uv.new_timer(), o.scope
  local source = o.source
  local chunks, size, open = {}, 0, false
  local function cancel()
    timer:close()
    sock:close()
    if source and source.close then source.close() end
  end
  scope[cancel] = true
  local function finish(...)
    if not scope[cancel] then return end
    scope[cancel] = nil
    cancel()
    cb(...)
  end

  local key = o.receive and vim.base64.encode(uv.random(16))
  local head = { ((o.body or source) and "POST " or "GET ") .. path .. " HTTP/1.1", "Host: " .. peer.authority, "x-t3-orchestration-protocol: 2" }
  if o.token then head[#head + 1] = "Authorization: " .. (o.proof and "DPoP " or "Bearer ") .. o.token end
  if o.proof then head[#head + 1] = "DPoP: " .. o.proof end
  if source then
    vim.list_extend(head, { "Content-Type: " .. source.type, "Content-Length: " .. source.size })
  elseif o.body then
    vim.list_extend(head, { "Content-Type: application/x-www-form-urlencoded", "Content-Length: " .. #o.body })
  end
  vim.list_extend(head, key and { "Upgrade: websocket", "Connection: Upgrade", "Sec-WebSocket-Version: 13", "Sec-WebSocket-Key: " .. key }
    or { "Connection: close" })

  -- Give up on a silent address soon, so that there is time for the next one.
  timer:start(4000, 0, wrap(function() finish("Cannot connect to T3") end))
  local valid, started = pcall(sock.connect, sock, peer.address, peer.port, wrap(function(failed)
    if not scope[cancel] then return end
    if failed then return finish("Cannot connect to T3") end
    -- Others use 100.64.0.0/10 too. Through Tailscale, our own end has a Tailscale address as well.
    local here = sock:getsockname()
    if not loopback(peer.address) and not (here and allowed(here.ip)) then
      return finish("Refused to connect: this machine does not reach it through Tailscale")
    end
    local function wait()
      timer:start(source and 60000 or 30000, 0, wrap(function() finish(source and "The upload stalled" or "T3 took too long to answer") end))
    end
    wait()
    sock:write(table.concat(head, "\r\n") .. "\r\n\r\n" .. (source and "" or o.body or ""))
    if source then
      local sent = 0
      local function pump()
        source.next(wrap(function(err, data)
          if not scope[cancel] then return end
          if err then return finish(err) end
          if not data then
            if sent ~= source.size then return finish("The file changed while it was sent") end
            return -- now the answer
          end
          sent = sent + #data
          if sent > source.size then return finish("The file changed while it was sent") end
          sock:write(data, wrap(function(failed)
            if not scope[cancel] then return end
            if failed then return finish("The upload failed") end
            wait()
            if o.progress then o.progress(sent) end
            pump()
          end))
        end))
      end
      pump()
    end
    sock:read_start(wrap(function(_, data)
      if not scope[cancel] then return end
      if open then return o.receive(data) end
      chunks[#chunks + 1] = data
      size = size + #(data or "")
      if size > (key and 2^20 or 2^26) then return finish("T3 sent too much data") end
      if data and not key then return end
      local top, rest = table.concat(chunks):match("^(.-\r\n)\r\n(.*)$")
      if not top then return not data and finish("T3 closed the connection") end
      local status = tonumber(top:match("^HTTP/1%.%d (%d%d%d)"))
      if not status then return finish("Invalid T3 response") end
      if status ~= 101 or not key then return finish(nil, status, rest) end
      local at = top:lower():find("\r\nsec-websocket-accept:", 1, true)
      if not at or top:sub(at):match(": *([^\r]+)") ~= ws.accept(key) then return finish("Invalid T3 response") end
      open = true
      timer:stop()
      cb(nil, 101, sock)
      if rest ~= "" and scope[cancel] then o.receive(rest) end
    end))
  end))
  if not valid or not started then finish("Cannot connect to T3") end
end

return M
