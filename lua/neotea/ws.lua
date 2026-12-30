-- WebSocket frames. No sockets.
local M = {}
local char, byte = string.char, string.byte
local band, bor, bxor, rol = bit.band, bit.bor, bit.bxor, bit.rol

local function uint(n, width)
  local s = ""
  for _ = 1, width do
    s, n = char(n % 256) .. s, math.floor(n / 256)
  end
  return s
end

-- RFC 6455 uses SHA-1 over exactly 60 bytes for a 16-byte client nonce.
function M.accept(key)
  local s = key .. "258EAFA5-E914-47DA-95CA-C5AB0DC85B11" .. char(128) .. string.rep("\0", 59) .. uint(480, 8)
  local h = { 0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0 }
  for offset = 1, 65, 64 do
    local a, b, c, d, e = unpack(h)
    local w = {}
    for i = 0, 79 do
      if i < 16 then
        local p = offset + 4 * i
        local x, y, z, t = byte(s, p, p + 3)
        w[i] = ((x * 256 + y) * 256 + z) * 256 + t
      else
        w[i] = rol(bxor(w[i - 3], w[i - 8], w[i - 14], w[i - 16]), 1)
      end
      local f, k
      if i < 20 then
        f, k = bor(band(b, c), band(bit.bnot(b), d)), 0x5a827999
      elseif i < 40 then
        f, k = bxor(b, c, d), 0x6ed9eba1
      elseif i < 60 then
        f, k = bor(band(b, c), band(b, d), band(c, d)), 0x8f1bbcdc
      else
        f, k = bxor(b, c, d), 0xca62c1d6
      end
      a, b, c, d, e = bit.tobit(rol(a, 5) + f + e + k + w[i]), a, rol(b, 30), c, d
    end
    for i, v in ipairs({ a, b, c, d, e }) do h[i] = (h[i] + v) % 2^32 end
  end
  for i, v in ipairs(h) do h[i] = uint(v, 4) end
  return vim.base64.encode(table.concat(h))
end

function M.frame(payload, opcode)
  local n, mask = #payload, vim.uv.random(4)
  local size = n < 126 and char(128 + n) or n < 65536 and char(254) .. uint(n, 2) or char(255) .. uint(n, 8)
  local i = 0
  local body = payload:gsub(".", function(ch)
    i = i % 4 + 1
    return char(bxor(byte(ch), byte(mask, i)))
  end)
  return char(128 + (opcode or 1)) .. size .. mask .. body
end

-- Only concatenate the payload when complete. Control frames can occur between fragments.
function M.reader(receive)
  local header, chunks, parts, size = "", {}, nil, 0
  local remaining, op, final
  return function(data)
    local p = 1
    while p <= #data do
      if not remaining then
        if #header > 0 then data, header = header .. data, "" end
        local first, n = byte(data, p, p + 1)
        local extra = n == 127 and 8 or n == 126 and 2 or 0
        if p + 1 + extra > #data then header = data:sub(p); return end
        op, final = first % 16, first >= 128
        assert(band(first, 112) == 0 and n < 128)
        if extra > 0 then
          n = 0
          for j = p + 2, p + 1 + extra do n = n * 256 + byte(data, j) end
        end
        assert(size + n <= 64 * 1024 * 1024)
        remaining, p = n, p + 2 + extra
      end
      local take = math.min(remaining, #data - p + 1)
      chunks[#chunks + 1] = data:sub(p, p + take - 1)
      remaining, p = remaining - take, p + take
      if remaining == 0 then
        local body = table.concat(chunks)
        remaining, chunks = nil, {}
        if op >= 8 then
          assert(op <= 10 and final and #body <= 125)
          receive(op, body)
        else
          assert((op == 1 and not parts) or (op == 0 and parts))
          parts, size = parts or {}, size + #body
          parts[#parts + 1] = body
          if final then
            receive(1, table.concat(parts))
            parts, size = nil, 0
          end
        end
      end
    end
  end
end

return M
