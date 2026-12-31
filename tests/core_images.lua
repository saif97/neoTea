-- The picture in an attachment: from T3 through a signed address or from a file here, as PNG.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(20000, fn, 5), what) end
local function equal(got, want, what)
  assert(vim.deep_equal(got, want), what .. ": " .. vim.inspect(got) .. " ~= " .. vim.inspect(want))
end
local function write(path, content, mode)
  local fd = assert(vim.uv.fs_open(path, "w", mode or 420))
  vim.uv.fs_write(fd, content)
  vim.uv.fs_close(fd)
  return path
end

local png, jpeg = "\137PNG\r\n\26\n\0\1\2" .. ("p"):rep(100), "\255\216\255\0j"
local url = "/api/assets/abc.DEF-_1/a%20shot.png"
local s = Server.new({ id = "id-a", token = "token-a" })
s.body[url] = png
s.shell.projects = { { id = "p", title = "Demo" } }
s.shell.threads = { { id = "t", projectId = "p", title = "T", status = "completed", modelSelection = { model = "sample" } } }
s.answer = function(method) if method == "assets.createUrl" then return { relativeUrl = url, expiresAt = 1 } end end
vim.fn.mkdir(dir .. "/neotea", "p")
write(dir .. "/neotea/a.json", vim.json.encode({ environment = s.id, token = s.token }))
require("neotea").setup({ environments = { { name = "a", url = s:url() } } })
local api = require("neotea.api")
api.start()
wait("online", function() return api.environments()[1].status == "online" and #api.threads() == 1 end)
local id = api.threads()[1].id
local function image(a)
  local got
  api.image(id, a, function(...) got = { ... } end)
  wait("an answer", function() return got end)
  return got
end

equal(image({ id = "att" }), { nil, png }, "the bytes, whole")
equal(s.calls[#s.calls].args, { resource = { _tag = "attachment", attachmentId = "att" } }, "asked for by id")
local asked = s.received:match("GET /api/assets/.-\r\n\r\n")
assert(asked and not asked:find("Authorization", 1, true) and not asked:find("token-a", 1, true), "no token goes to the address")

-- An address that is not one of T3's assets is not fetched
for _, bad in ipairs({ "http://evil/api/assets/a/b", "/api/other/a/b", "/api/assets/a/b?c", "/api/assets/a/b c", "/api/assets/a/b\r\nX: y", "" }) do
  local before = #s.received
  url = bad
  equal(image({ id = "att" }), { "Invalid T3 response" }, "refused " .. bad)
  assert(not s.received:sub(before + 1):find("GET /", 1, true), "and not fetched")
end
url = "/api/assets/a/b"
s.status[url] = 404
equal(image({ id = "att" }), { "T3 HTTP error 404" }, "an expired address")
s.status[url] = nil

-- One of a draft is a file here
local calls = #s.calls
equal(image({ id = "x", path = write(dir .. "/a.png", png) }), { nil, png }, "a file")
equal(#s.calls, calls, "asks no server")
equal(image({ id = "x", path = dir .. "/none.png" }), { "Cannot read the file" }, "a file that is gone")

-- Other formats are converted, by a tool that is told the format
local path = vim.env.PATH
vim.fn.mkdir(dir .. "/none")
vim.env.PATH = dir .. "/none"
s.body[url] = jpeg
local opened
api.image_file(id, { id = "att", name = "photo.png" }, function(...) opened = { ... } end)
wait("a file", function() return opened end)
assert(not opened[1] and opened[2]:find("%.jpeg$"), "a file is named for its bytes: " .. vim.inspect(opened))
equal(vim.fn.readblob(opened[2]), jpeg, "and holds them as they were sent")
equal(image({ id = "att" }), { "install ImageMagick to show JPEG images" }, "without a tool")
vim.env.PATH = path
local cat = vim.fn.exepath("cat")
vim.fn.mkdir(dir .. "/im")
write(dir .. "/out.png", png)
write(dir .. "/im/magick", ("#!/bin/sh\necho \"$@\" > %s/args\n%s > %s/in\n%s %s/out.png\n"):format(dir, cat, dir, cat, dir), 493)
vim.env.PATH = dir .. "/im"
equal(image({ id = "att" }), { nil, png }, "ImageMagick")
equal(vim.fn.readfile(dir .. "/args"), { "jpeg:-[0] -thumbnail 1200x1120> png:-" }, "the format is named")
equal(vim.fn.readblob(dir .. "/in"), jpeg, "and it reads the image from its input")
vim.fn.mkdir(dir .. "/mac")
write(dir .. "/mac/sips", ("#!/bin/sh\n%s %s/out.png > \"$6\"\n"):format(cat, dir), 493)
vim.env.PATH = dir .. "/mac"
equal(image({ id = "att" }), { nil, png }, "sips on a Mac")
write(dir .. "/mac/sips", "#!/bin/sh\nexit 1\n", 493)
equal(image({ id = "att" }), { "could not convert it" }, "a tool that fails")
s.body[url] = "<svg/>"
equal(image({ id = "att" }), { "not an image neotea can show" }, "anything else goes to no tool")
vim.env.PATH = path
api.shutdown()
s:stop()
print("ok")
