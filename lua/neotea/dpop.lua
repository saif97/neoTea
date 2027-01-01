-- DPoP proofs (RFC 9449): what T3 asks for before it takes or renews a token bound to our key.
local openssl = require("neotea.openssl")
local M = {}

local function b64(bytes) return (vim.base64.encode(bytes):gsub("+", "-"):gsub("/", "_"):gsub("=", "")) end

M.unavailable, M.generate = openssl.unavailable, openssl.generate

-- `prove(method, authority, path, token)` for a saved key. `token` is nil on /oauth/token. Raises on a bad key.
function M.prover(saved)
  local key = openssl.key(saved)
  local header = b64(vim.json.encode({ typ = "dpop+jwt", alg = "ES256", jwk = { kty = "EC", crv = "P-256", x = b64(key.x), y = b64(key.y) } }))
  return function(method, authority, path, token)
    -- As T3 writes the address it was asked at: lower case, without the default port or a query.
    local htu = "http://" .. authority:lower():gsub(":80$", "") .. path:gsub("[?#].*", "")
    local payload = { htm = method, htu = htu, iat = os.time(), jti = b64(vim.uv.random(16)),
      ath = token and b64(vim.text.hexdecode(vim.fn.sha256(token))) }
    local signed = header .. "." .. b64(vim.json.encode(payload))
    return signed .. "." .. b64(key.sign(signed))
  end
end

return M
