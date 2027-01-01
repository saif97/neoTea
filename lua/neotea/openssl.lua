-- All the FFI there is: a P-256 key and ES256 signatures, by the system's OpenSSL 3. Loaded only when needed.
-- A wrong declaration or an unchecked return here can crash Neovim. Check every one.
local M = {}
local ffi, C, why

-- Pointers are void*, so that another plugin's typedefs cannot clash with ours.
local declarations = [[
unsigned long OpenSSL_version_num(void);
void *EVP_PKEY_Q_keygen(void *libctx, const char *propq, const char *type, ...);
void EVP_PKEY_free(void *key);
int i2d_PrivateKey(void *key, unsigned char **out);
void *d2i_AutoPrivateKey(void **key, const unsigned char **in, long length);
int EVP_PKEY_get_octet_string_param(const void *key, const char *name, unsigned char *out, size_t max, size_t *length);
void *EVP_MD_CTX_new(void);
void EVP_MD_CTX_free(void *ctx);
const void *EVP_sha256(void);
int EVP_DigestSignInit(void *ctx, void **pctx, const void *md, void *engine, void *key);
int EVP_DigestSign(void *ctx, unsigned char *out, size_t *length, const unsigned char *data, size_t size);
void *d2i_ECDSA_SIG(void **sig, const unsigned char **in, long length);
const void *ECDSA_SIG_get0_r(const void *sig);
const void *ECDSA_SIG_get0_s(const void *sig);
void ECDSA_SIG_free(void *sig);
int BN_bn2binpad(const void *number, unsigned char *out, int size);
]]

-- Only versioned names: on macOS, loading a bare libcrypto ends the process.
local names = {
  Linux = { "libcrypto.so.3" },
  OSX = { "libcrypto.3.dylib", "/opt/homebrew/opt/openssl@3/lib/libcrypto.3.dylib", "/usr/local/opt/openssl@3/lib/libcrypto.3.dylib" },
  Windows = { "libcrypto-3-x64", "libcrypto-3-arm64", "libcrypto-3" },
}

local function find()
  local ok, loaded = pcall(require, "ffi")
  if not ok then return nil, "This Neovim is built without LuaJIT's FFI" end
  ffi = loaded
  if not pcall(ffi.cdef, declarations) then return nil, "Cannot declare OpenSSL's functions" end
  for _, name in ipairs(names[ffi.os] or names.Linux) do
    local found, lib = pcall(ffi.load, name)
    if found then
      local read, version = pcall(function() return tonumber(lib.OpenSSL_version_num()) end)
      if read and math.floor(version / 2^28) == 3 then return lib end
    end
  end
  return nil, "OpenSSL 3 is not installed"
end

-- Why there is no cryptography here, or nil if there is.
function M.unavailable()
  if not C and not why then C, why = find() end
  return why
end

local function new(pointer, free)
  assert(pointer ~= nil, "OpenSSL failed")
  return ffi.gc(pointer, free)
end

-- A new private key, as base64 of its DER.
function M.generate()
  assert(not M.unavailable())
  local key = new(C.EVP_PKEY_Q_keygen(nil, nil, "EC", ffi.cast("const char *", "P-256")), C.EVP_PKEY_free)
  local length = C.i2d_PrivateKey(key, nil)
  assert(length > 0, "OpenSSL failed")
  local der = ffi.new("unsigned char[?]", length)
  assert(C.i2d_PrivateKey(key, ffi.new("unsigned char *[1]", der)) == length, "OpenSSL failed")
  return vim.base64.encode(ffi.string(der, length))
end

-- The key from generate(): `{ x, y, sign }`, the public point's 32-byte halves and `sign(data)`, which returns the
-- 64 bytes of an ES256 signature. Raises if this is no such key.
function M.key(saved)
  assert(not M.unavailable())
  local der = vim.base64.decode(saved)
  local at = ffi.new("const unsigned char *[1]", ffi.cast("const unsigned char *", der))
  local key = new(C.d2i_AutoPrivateKey(nil, at, #der), C.EVP_PKEY_free)
  local point, length = ffi.new("unsigned char[65]"), ffi.new("size_t[1]")
  assert(C.EVP_PKEY_get_octet_string_param(key, "encoded-pub-key", point, 65, length) == 1
    and tonumber(length[0]) == 65 and point[0] == 4, "Not a P-256 key")
  local function sign(data)
    local ctx = new(C.EVP_MD_CTX_new(), C.EVP_MD_CTX_free)
    assert(C.EVP_DigestSignInit(ctx, nil, C.EVP_sha256(), nil, key) == 1, "OpenSSL failed")
    -- A DER signature over P-256 is at most 72 bytes.
    local der_sig, size = ffi.new("unsigned char[80]"), ffi.new("size_t[1]", 80)
    assert(C.EVP_DigestSign(ctx, der_sig, size, data, #data) == 1, "OpenSSL failed")
    local from = ffi.new("const unsigned char *[1]", der_sig)
    local sig = new(C.d2i_ECDSA_SIG(nil, from, size[0]), C.ECDSA_SIG_free)
    local raw = ffi.new("unsigned char[64]")
    assert(C.BN_bn2binpad(C.ECDSA_SIG_get0_r(sig), raw, 32) == 32, "OpenSSL failed")
    assert(C.BN_bn2binpad(C.ECDSA_SIG_get0_s(sig), raw + 32, 32) == 32, "OpenSSL failed")
    return ffi.string(raw, 64)
  end
  return { x = ffi.string(point + 1, 32), y = ffi.string(point + 33, 32), sign = sign }
end

return M
