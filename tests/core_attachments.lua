-- Attachments against real sockets: T3's limits, the machine an upload goes to, a file that changes, a failed upload kept
-- and tried again, a large file streamed, removal, and the clipboard. Two machines, as in core_environments.lua.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local uv = vim.uv
local MiB = 1024 * 1024
local defer_fn = vim.defer_fn
vim.defer_fn = function(fn, ms) return defer_fn(fn, math.min(ms, 100)) end
local function wait(what, fn) assert(vim.wait(20000, fn, 5), what) end
local function equal(got, want, what)
  assert(vim.deep_equal(got, want), what .. ": " .. vim.inspect(got) .. " ~= " .. vim.inspect(want))
end

local function machine(id)
  local s = Server.new({ id = "id-" .. id, token = "token-" .. id, minted = 0, deleted = {}, limit = 1 * MiB })
  s.shell.projects = { { id = "p", title = "Demo" } }
  s.shell.threads = { { id = "t", projectId = "p", title = "On " .. id, status = "completed", modelSelection = { model = "sample" } } }
  s.answer = function(method, args)
    if method == "server.getConfig" then
      return { settings = { defaultModelSelection = { model = "sample" } },
        environment = { capabilities = s.limit and { fileAttachments = { maxUploadBytes = s.limit } } or {} } }
    end
    if method == "attachments.createUploadUrl" then
      s.minted = s.minted + 1
      s.sizes = s.sizes or {}
      s.sizes[#s.sizes + 1] = args
      return { attachmentId = ("pending_%s_%d"):format(id, s.minted), relativeUrl = ("/api/attachments/upload/t%d.sig"):format(s.minted),
        expiresAt = 1 }
    end
    if method == "attachments.delete" then s.deleted[#s.deleted + 1] = args.attachmentId; return {} end
    if method == "assets.createUrl" then return s.missing and { refuse = "Attachment was not found.", tag = "AssetAttachmentNotFoundError" } or {} end
    if method == "orchestration.launchThread" then return { threadId = "new" } end
  end
  return s
end
local function count(server, method)
  local n = 0
  for _, c in ipairs(server.calls) do if c.method == method then n = n + 1 end end
  return n
end
local function last(server, method)
  for i = #server.calls, 1, -1 do if server.calls[i].method == method then return server.calls[i].args end end
end
local function paired(name, server)
  vim.fn.mkdir(dir .. "/neotea", "p")
  vim.fn.writefile({ vim.json.encode({ environment = server.id, token = server.token }) }, dir .. "/neotea/" .. name .. ".json")
end
local a, b = machine("a"), machine("b")
paired("a", a)
paired("b", b)
require("neotea").setup({ environments = { { name = "a", url = a:url() }, { name = "b", url = b:url() } } })
local api = require("neotea.api")
local attachments = require("neotea.attachments")
api.start()
wait("both online", function()
  for _, e in ipairs(api.environments()) do if e.status ~= "online" then return false end end
  return #api.threads() == 2
end)
local at = {}
for _, t in ipairs(api.threads()) do at[t.title:sub(-1)] = t.id end
local projects = {}
for _, p in ipairs(api.projects()) do projects[p.host] = p.id end

local work = dir .. "/files"
vim.fn.mkdir(work, "p")
local function file(name, content)
  local path = work .. "/" .. name
  vim.fn.writefile({}, path)
  local fd = uv.fs_open(path, "w", 420)
  uv.fs_write(fd, content)
  uv.fs_close(fd)
  return path
end
local png = "\137PNG\r\n\26\n" .. ("x"):rep(100)
local function sparse(name, size, head)
  local path = work .. "/" .. name
  local fd = uv.fs_open(path, "w", 420)
  uv.fs_write(fd, head or "")
  uv.fs_ftruncate(fd, size)
  uv.fs_close(fd)
  return path
end

-- `attach` and what it says: the refusal, or the attachment
local function attach(id, path, current)
  local done, err, item
  api.attach(id, path, current or {}, function(...) done, err, item = true, ... end)
  wait("attach " .. path, function() return done end)
  return err, item
end
local function final(item)
  wait("upload ends", function() return item.state == "ready" or item.state == "failed" end)
  return item.state
end
local function send(id, text, list)
  local done, err
  api.send(id, text, function(e) done, err = true, e end, list)
  wait("send", function() return done end)
  return err
end

---------------------------------------------------------------- T3's limits, before anything is sent
local function refused(why, id, path, current, message)
  local before = count(a, "attachments.createUploadUrl") + #a.uploads + count(b, "attachments.createUploadUrl") + #b.uploads
  local err, item = attach(id, path, current)
  equal({ err, item }, { message }, why)
  equal(count(a, "attachments.createUploadUrl") + #a.uploads + count(b, "attachments.createUploadUrl") + #b.uploads, before,
    why .. ": sent nothing")
end
refused("a missing file", at.a, work .. "/none.txt", nil, "'none.txt' does not exist.")
refused("a folder", at.a, work, nil, "'files' is not a file.")
refused("an empty file", at.a, file("empty.txt", ""), nil, "'empty.txt' is empty.")
refused("a file past the machine's limit", at.a, sparse("big.bin", 2 * MiB), nil, "'big.bin' exceeds the 1 MB attachment limit.")
refused("an image past 10 MB", at.a, sparse("huge.png", 10 * MiB + 1, png), nil, "'huge.png' exceeds the 10 MB attachment limit.")
a.limit = nil
refused("a file for a machine that takes none", at.a, file("note.txt", "hi"), nil,
  "This server does not accept file attachments right now. Remove the files to send.")
a.limit = 1 * MiB
local many = {}
for i = 1, 100 do many[i] = { path = "/x" .. i, kind = "file", size = 1 } end
refused("a hundred and first", at.a, file("one.txt", "1"), many, "You can attach up to 100 files per message or question response.")
local images = {}
for i = 1, 8 do images[i] = { path = "/i" .. i, kind = "image", size = 10 * MiB } end
refused("images past 80 MiB", at.a, file("more.png", png), images,
  "Images can total up to 80 MiB per message or question response. Use smaller images or send fewer at once.")
-- Exactly at the limits is fine.
equal(attachments.check(vim.list_slice(many, 1, 99), { kind = "file", size = 1 }), nil, "a hundred are allowed")
equal(attachments.check(images, nil), nil, "80 MiB of images is allowed")
-- A path with spaces and shell characters is one file name: nothing runs it.
local odd = file("a b;$(touch pwned) `x`.txt", "odd")
local err, odd_item = attach(at.a, odd)
assert(not err, err)
equal(final(odd_item), "ready", "a name with shell characters uploads")
assert(not uv.fs_stat(work .. "/pwned") and not uv.fs_stat("pwned"), "no shell ran")
equal(a.sizes[#a.sizes].name, "a b;$(touch pwned) `x`.txt", "its name goes as it is")
api.detach(odd_item)

---------------------------------------------------------------- reading stops when it should
local stopped
attachments.hash({ path = "/dev/zero", size = 2 * MiB }, function(e) stopped = e end)
wait("the hash stops past the size", function() return stopped end)
equal(stopped, "The file changed while it was read", "a file that grew past its size is not read to the end")
local ended = false
local cancel = attachments.hash({ path = sparse("cancel.bin", 128 * MiB), size = 128 * MiB }, function() ended = true end)
vim.wait(30)
cancel()
vim.wait(1500)
assert(not ended, "a cancelled hash goes on and calls back")
if uv.fs_stat("/proc/self/fd") then
  local function handles() return #vim.fn.readdir("/proc/self/fd") end
  local before = handles()
  local small = file("handle.txt", "handle")
  for _ = 1, 20 do
    local source = attachments.source({ path = small, size = 7, mime = "text/plain", hash = "x" })
    source.next(function() end)
    source.close() -- while the file is still being opened
  end
  vim.wait(200)
  equal(handles(), before, "closing while the file is being opened leaves no handle")
end
os.remove(work .. "/cancel.bin")

-- A file that changes to other bytes of the same size just before it goes up never counts as sent, though T3 answers
-- as soon as it has the last byte
local swapped = {}
local off = api.on("attachment", function(item)
  if item.name:find("^swap") and item.state == "uploading" and item.progress == 0 and not swapped[item] then
    swapped[item] = true
    local f = uv.fs_open(item.path, "w", 420)
    uv.fs_write(f, ("B"):rep(64))
    uv.fs_close(f)
  end
end)
local up_before = #a.uploads
for i = 1, 20 do
  local _, swap = attach(at.a, file("swap" .. i .. ".txt", ("A"):rep(64)))
  equal({ final(swap), swap.error }, { "failed", "The file changed while it was sent" }, "swapped file " .. i)
end
off()
equal(#a.uploads, up_before, "none of those bytes went out")

---------------------------------------------------------------- an image and a file go to their own machine only
local before_a, before_b = count(a, "attachments.createUploadUrl"), count(b, "attachments.createUploadUrl")
local err1, picture = attach(at.a, file("shot.png", png))
local err2, text = attach(at.a, file("notes.txt", "hello notes"), { picture })
assert(not err1 and not err2, tostring(err1 or err2))
equal({ picture.kind, text.kind, picture.state, picture.host, picture.environment == api.environments()[1].id }, { "image", "file", "reading", "a", true },
  "starts in reading")
equal({ final(picture), final(text) }, { "ready", "ready" }, "both upload")
equal(count(a, "attachments.createUploadUrl") - before_a, 2, "a minted two")
equal(count(b, "attachments.createUploadUrl") - before_b, 0, "b minted none")
equal(#b.uploads, 0, "b got no bytes")
equal(#a.uploads, 2 + 1, "a got the bytes (with the odd name)")
local got = a.uploads[#a.uploads]
equal({ got.size, got.type, got.first }, { 11, "text/plain", "hello notes" }, "the bytes and their type")
equal(a.sizes[#a.sizes - 1], { name = "shot.png", mimeType = "image/png", sizeBytes = #png }, "an image is minted without a type")
equal(a.sizes[#a.sizes], { type = "file", name = "notes.txt", mimeType = "text/plain", sizeBytes = 11 }, "a file says so")
assert(not got.head:find("Authorization", 1, true) and not got.head:find("token-a", 1, true), "an upload carries no token")

-- A message on the other machine does not take them
equal(send(at.b, "wrong place", { picture, text }), "'shot.png' was attached for a, not b.", "refused on the other machine")
equal(count(b, "orchestration.dispatchCommand"), 0, "b dispatched nothing")
equal({ picture.state, text.state }, { "ready", "ready" }, "and they stay")

-- Sent: T3 gets the list, in its own form, and the uploads are cleared away on the server
equal(send(at.a, "look", { picture, text }), nil, "send")
local sent = last(a, "orchestration.dispatchCommand")
equal(sent.text, "look", "text")
equal(sent.attachments, {
  { type = "image", id = picture.remote or sent.attachments[1].id, name = "shot.png", mimeType = "image/png", sizeBytes = #png },
  { type = "file", id = sent.attachments[2].id, name = "notes.txt", mimeType = "text/plain", sizeBytes = 11 },
}, "the wire form")
assert(sent.attachments[1].id:find("^pending_a_") and sent.attachments[2].id:find("^pending_a_"))
wait("cleared", function() return vim.tbl_contains(a.deleted, sent.attachments[1].id) and vim.tbl_contains(a.deleted, sent.attachments[2].id) end)
-- Attachments only: T3's own text
equal(send(at.a, "", { (select(2, attach(at.a, file("only.txt", "x")))) }), nil, "only an attachment")
equal(last(a, "orchestration.dispatchCommand").text, attachments.only, "T3's text for it")

---------------------------------------------------------------- a file that changed since it was attached is refused
local path = file("edit.txt", "first version")
local _, edit = attach(at.a, path)
equal(final(edit), "ready", "uploaded")
local dispatched = count(a, "orchestration.dispatchCommand")
local edit_remote = edit.remote
local fd = uv.fs_open(path, "w", 420)
uv.fs_write(fd, "other stuff!!")
uv.fs_close(fd)
uv.fs_utime(path, os.time() + 60, os.time() + 60)
local why = send(at.a, "go", { edit })
assert(why and why:find("changed since you attached it", 1, true), tostring(why))
equal({ edit.state, count(a, "orchestration.dispatchCommand") }, { "failed", dispatched }, "kept, and nothing sent")
wait("its upload is deleted", function() return vim.tbl_contains(a.deleted, edit_remote) end)
local deleted = #a.deleted
-- It does not mend itself: the file has to be attached again.
why = send(at.a, "go", { edit })
assert(why and why:find("changed since you attached it", 1, true), tostring(why))
api.detach(edit)
-- A touch that changes nothing is fine
path = file("same.txt", "same content")
local _, same = attach(at.a, path)
final(same)
uv.fs_utime(path, os.time() + 90, os.time() + 90)
equal(send(at.a, "touched", { same }), nil, "same content, new time")
-- A different size is a change too
path = file("grow.txt", "short")
local _, grow = attach(at.a, path)
final(grow)
file("grow.txt", "much longer than before")
assert(send(at.a, "grew", { grow }):find("changed since you attached it", 1, true))
api.detach(grow)
-- And a file that changes while it goes up fails that upload, and what went up is deleted
path = file("racy.txt", ("r"):rep(3 * MiB))
a.limit = 4 * MiB
local rewrote
local off = api.on("attachment", function(item)
  -- After the first piece has gone out and before the last is read
  if item.name == "racy.txt" and item.state == "uploading" and item.progress > 0 and not rewrote then
    rewrote = true
    local f = uv.fs_open(path, "r+", 420)
    uv.fs_write(f, "CHANGED", 2 * MiB + 5)
    uv.fs_close(f)
  end
end)
local _, racy = attach(at.a, path)
equal(final(racy), "failed", "the upload fails")
off()
equal(racy.error, "The file changed while it was sent", "and says why")
wait("racy upload is deleted", function() return vim.tbl_contains(a.deleted, a.sizes and "pending_a_" .. a.minted) end)
a.limit = 1 * MiB
api.detach(racy)

---------------------------------------------------------------- a failed upload is kept and tried again
a.upload_status = 507
local _, flaky = attach(at.a, file("flaky.txt", "keep me"))
equal(final(flaky), "failed", "refused by T3")
equal(flaky.error, "Upload rejected (507): Not enough disk space for this file.", "T3's reason")
local minted_for_flaky = a.deleted[#a.deleted]
assert(minted_for_flaky:find("^pending_a_"), "what was minted is deleted")
dispatched = count(a, "orchestration.dispatchCommand")
why = send(at.a, "try", { flaky })
assert(why and why:find("Attachment 'flaky.txt' failed to upload: Upload rejected (507)", 1, true), tostring(why))
equal({ flaky.state, count(a, "orchestration.dispatchCommand") }, { "failed", dispatched }, "still there, nothing sent")
a.upload_status = nil
equal(send(at.a, "again", { flaky }), nil, "the next send retries it")
local retried = last(a, "orchestration.dispatchCommand")
equal({ retried.text, #retried.attachments, retried.attachments[1].name }, { "again", 1, "flaky.txt" }, "and sends it")

---------------------------------------------------------------- T3 no longer has an upload: it is made again
local _, old = attach(at.a, file("old.txt", "old one"))
final(old)
local old_remote = old.remote
local ask, asked = a.answer, 0
a.answer = function(method, args)
  if method == "assets.createUrl" then
    asked = asked + 1
    if asked == 1 then return { refuse = "Attachment was not found.", tag = "AssetAttachmentNotFoundError" } end
  end
  return ask(method, args)
end
local uploads_before = #a.uploads
equal(send(at.a, "after a day", { old }), nil, "sent")
a.answer = ask
equal(#a.uploads - uploads_before, 1, "uploaded once more")
local new_id = last(a, "orchestration.dispatchCommand").attachments[1].id
assert(new_id ~= old_remote and new_id:find("^pending_a_"), "sent with the new id: " .. new_id)
wait("the old one is deleted", function() return vim.tbl_contains(a.deleted, old_remote) end)

---------------------------------------------------------------- a new thread takes them with its first message
local _, first = attach(projects.a, file("first.txt", "for a new thread"))
local created
api.create({ project_id = projects.a, text = "start", attachments = { first } }, function(e, id) created = { e, id } end)
wait("created", function() return created end)
assert(not created[1], created[1])
local launch = last(a, "orchestration.launchThread")
equal({ launch.initialMessage.text, #launch.initialMessage.attachments, launch.initialMessage.attachments[1].name }, { "start", 1, "first.txt" },
  "the first message")
assert(launch.threadId and launch.threadId:match("^%x+%-%x+%-4%x+%-[89ab]%x+%-%x+$") and #launch.threadId == 36,
  "T3 claims uploads for a thread id the client chose")
-- Not another machine's project
local _, stray = attach(projects.a, file("stray.txt", "for a"))
final(stray)
created = nil
api.create({ project_id = projects.b, text = "no", attachments = { stray } }, function(e) created = { e } end)
wait("refused", function() return created end)
equal(created[1], "'stray.txt' was attached for a, not b.", "a draft's files do not cross machines")
equal(count(b, "orchestration.launchThread"), 0, "b started nothing")
api.detach(stray)

---------------------------------------------------------------- removal deletes
local _, gone = attach(at.a, file("gone.txt", "bye"))
final(gone)
deleted = #a.deleted
local remote = gone.remote
api.detach(gone)
wait("deleted", function() return #a.deleted == deleted + 1 end)
equal(a.deleted[#a.deleted], remote, "removed from the server")
-- Removed while it is still being read
local _, early = attach(at.a, file("early.txt", "x"))
local uploads_now, minted_now = #a.uploads, a.minted
api.detach(early)
vim.wait(300)
equal({ #a.uploads, a.minted }, { uploads_now, minted_now }, "removed while reading: nothing is sent")
-- Removed while it goes up
a.limit, a.stall_uploads = 4 * MiB, true
local _, slow = attach(at.a, sparse("slow.bin", 3 * MiB))
wait("sent, not answered", function() return slow.state == "uploading" and #a.uploads > uploads_now end)
local slow_remote = slow.remote
api.detach(slow)
wait("deleted too", function() return vim.tbl_contains(a.deleted, slow_remote) end)
a.limit, a.stall_uploads = 1 * MiB, nil

---------------------------------------------------------------- a machine that is off keeps the draft and takes nothing new
b.limit, b.stall_uploads = 4 * MiB, true
local _, over = attach(at.b, sparse("over.bin", 3 * MiB))
wait("sent, not answered", function() return over.state == "uploading" and #b.uploads == 1 end)
b:stop()
wait("b is seen off", function() return api.environments()[2].status ~= "online" end)
equal({ over.state, type(over.error) }, { "failed", "string" }, "what was on its way did not arrive")
local off_err, off_item = attach(at.b, file("late.txt", "late"))
equal({ off_err, off_item }, { "b is offline" }, "no new attachment for a machine that is off")
equal(send(at.b, "now", { over }), "b is offline", "and no message")
equal(over.state, "failed", "the draft is kept")
b.stall_uploads = nil
b:listen()
wait("b is back", function() return api.environments()[2].status == "online" end)
equal(send(at.b, "now", { over }), nil, "retried once it is back")
equal({ #b.uploads, last(b, "orchestration.dispatchCommand").attachments[1].name }, { 2, "over.bin" }, "to b")

---------------------------------------------------------------- the biggest file is read in pieces, never whole
a.limit = 2048 * MiB
local big = sparse("large.bin", 256 * MiB)
collectgarbage()
local base, peak = collectgarbage("count"), 0
local timer = uv.new_timer()
timer:start(0, 10, function() peak = math.max(peak, collectgarbage("count")) end)
local _, large = attach(at.a, big)
equal(final(large), "ready", "256 MiB goes up")
timer:close()
local size = a.uploads[#a.uploads]
equal({ size.count, size.size }, { 256 * MiB, 256 * MiB }, "all of it arrived")
assert(peak - base < 40 * 1024, ("memory grew by %d KB"):format(peak - base))
-- The wire form of a file past T3's usual cap
equal(send(at.a, "large", { large }), nil, "sent")
local item = last(a, "orchestration.dispatchCommand").attachments[1]
equal({ item.sizeBytes, item.fullSizeBytes }, { 50 * MiB, 256 * MiB }, "T3's way to name a big file")
os.remove(big)
a.limit = 1 * MiB

---------------------------------------------------------------- the list of machines changes under an upload
a.limit, a.stall_uploads = 4 * MiB, true
local sent_before = #a.uploads
local _, midway = attach(at.a, sparse("midway.bin", 3 * MiB))
wait("on its way", function() return midway.state == "uploading" and #a.uploads > sent_before end)
local waiting
api.send(at.a, "x", function(e) waiting = { e } end, { midway })
require("neotea").setup({ environments = { { name = "b", url = b:url() }, { name = "a", url = a:url() } } })
api.environments()
wait("the send does not wait forever", function() return waiting end)
equal(midway.state, "failed", "the upload is lost")
assert(waiting[1]:find("failed to upload", 1, true), waiting[1])
a.stall_uploads = nil
api.detach(midway)
wait("both are back", function()
  for _, e in ipairs(api.environments()) do if e.status ~= "online" then return false end end
  return true
end)
a.limit = 1 * MiB

---------------------------------------------------------------- the clipboard
local function clipboard(id)
  local done, e, item
  api.attach_clipboard(id, {}, function(...) done, e, item = true, ... end)
  wait("clipboard", function() return done end)
  return e, item
end
local bin = dir .. "/bin"
local saved = vim.env.PATH
vim.env.PATH = bin
equal((clipboard(at.a)), attachments.no_tool, "no tool installed")
local function tool(name, body)
  local path = bin .. "/" .. name
  vim.fn.writefile({ "#!/bin/sh", "PATH=/usr/bin:/bin", 'echo "$0 $*" >> "' .. dir .. '/tool.log"', body }, path)
  uv.fs_chmod(path, 493)
end
local image = [[printf '\211PNG\r\n\032\n'; head -c 200 /dev/zero]]
tool("pngpaste", image)
local e, shot = clipboard(at.a)
assert(not e, e)
assert(shot.name:find("^clipboard%-.*%.png$") and shot.kind == "image" and shot.temp, shot.name)
local first_file = shot.path
equal(final(shot), "ready", "the clipboard image goes up")
equal(vim.fn.readfile(dir .. "/tool.log"), { bin .. "/pngpaste -" }, "the command is a list of arguments")
tool("xclip", image)
tool("wl-paste", image)
clipboard(at.a)
equal(vim.fn.readfile(dir .. "/tool.log")[2], bin .. "/wl-paste --type image/png", "wl-paste comes first")
os.remove(bin .. "/wl-paste")
clipboard(at.a)
equal(vim.fn.readfile(dir .. "/tool.log")[3], bin .. "/xclip -selection clipboard -t image/png -o", "then xclip")
tool("pngpaste", "exit 1")
os.remove(bin .. "/xclip")
e = clipboard(at.a)
equal(e, "The clipboard has no image (using pngpaste)", "nothing to take")
tool("pngpaste", [[head -c 11000000 /dev/zero]])
e = clipboard(at.a)
equal(e, "The clipboard image exceeds the 10 MB attachment limit.", "too big")
-- What every Mac has. It writes to the file it is given last, and prints nothing.
os.remove(bin .. "/pngpaste")
tool("osascript", 'for path; do :; done; { ' .. image .. '; } > "$path"')
local mac
e, mac = clipboard(at.a)
assert(not e, e)
equal({ mac.kind, mac.size, final(mac) }, { "image", 208, "ready" }, "osascript needs nothing installed")
api.detach(mac)
tool("osascript", "exit 1")
equal((clipboard(at.a)), "The clipboard has no image (using osascript)", "nothing to take on a Mac")
tool("osascript", 'for path; do :; done; head -c 11000000 /dev/zero > "$path"')
equal((clipboard(at.a)), "The clipboard image exceeds the 10 MB attachment limit.", "too big on a Mac")
local left = #vim.fn.glob(vim.fn.stdpath("state") .. "/neotea/clipboard/*.png", false, true)
api.detach(shot)
equal(uv.fs_stat(first_file), nil, "the clipboard file goes when the attachment does")
equal(#vim.fn.glob(vim.fn.stdpath("state") .. "/neotea/clipboard/*.png", false, true), left - 1, "and no other")
vim.env.PATH = saved

---------------------------------------------------------------- ending neotea clears what is held
local _, last_one = attach(at.a, file("last.txt", "last"))
final(last_one)
local remote_last = last_one.remote
api.shutdown()
wait("deleted at the end", function() return vim.tbl_contains(a.deleted, remote_last) end)
print("ok")
vim.cmd("qa!")
