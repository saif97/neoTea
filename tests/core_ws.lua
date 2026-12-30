local ws = require("neotea.ws")
assert(ws.accept("dGhlIHNhbXBsZSBub25jZQ==") == "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")

for _, n in ipairs({ 0, 1, 125, 126, 65535, 65536 }) do
  local text = ("a\0b\n"):rep(math.ceil(n / 4)):sub(1, n)
  local frame = ws.frame(text)
  local len = n < 126 and 0 or n < 65536 and 2 or 8
  assert(frame:byte() == 129 and frame:byte(2) == 128 + (len == 0 and n or len == 2 and 126 or 127))
  local mask = frame:sub(3 + len, 6 + len)
  local payload = frame:sub(7 + len)
  assert(#payload == n)
  for i = 1, n do
    assert(bit.bxor(payload:byte(i), mask:byte((i - 1) % 4 + 1)) == text:byte(i))
  end
  local received
  local read = ws.reader(function(op, body) assert(op == 1); received = body end)
  local plain = string.char(129, frame:byte(2)-128) .. frame:sub(3, 2+len) .. text
  for i = 1, #plain, 127 do read(plain:sub(i, i+126)) end
  assert(received == text)
end

local got = {}
local read = ws.reader(function(op, text) table.insert(got, { op, text }) end)
read("\1\3one\137\1?\128\3two\129\1x\136\0")
assert(vim.deep_equal(got, { { 9, "?" }, { 1, "onetwo" }, { 1, "x" }, { 8, "" } }))
for _, frame in ipairs({ "\128\0", "\137\128", "\9\0", "\193\0" }) do
  assert(not pcall(ws.reader(function() end), frame))
end
