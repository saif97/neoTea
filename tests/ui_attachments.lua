-- Attachments in the interface: a row above the message box, kept with its draft, sent with the message.
local t = dofile("tests/ui_helper.lua")
local n = t.start()
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
local function file(name, text)
  local path = dir .. "/" .. name
  vim.fn.writefile({ text }, path)
  return path
end
local notes, shot = file("notes.txt", "hello"), file("shot.png", "x")

n:lua("vim.cmd.runtime('plugin/neotea.lua')")
n:open("t1")
local base = n:lua("return vim.api.nvim_win_get_config(ui.state.win.input).row")
n:lua("api.sizes['" .. notes .. "'] = 2048")
-- The public function, and what the command does
n:lua("require('neotea').attach(...)", notes)
n:settle(200)
t.equal(n:calls("attach"), { { "t1", notes } }, "attached to the open thread")
n:has("composer", "notes.txt")
n:has("composer", "2 KB")
n:has("composer", "ready")
t.equal(n:focus(), "input", "back in the message box")

-- A path with a space, as completion writes it, reaches the api as it is
local spaced = file("my notes.txt", "x")
n:lua("vim.cmd('NeoteaAttach ' .. vim.fn.fnameescape(...))", spaced)
n:settle(200)
t.equal(n:calls("attach")[2], { "t1", spaced }, "an escaped space is one file")
-- No path: the file of the current buffer. Inside neotea there is none.
n:lua("vim.cmd('NeoteaAttach')")
t.equal(#n:calls("attach"), 2, "a buffer that is not a file attaches nothing")

-- The row sits above the message box: the box moves down with it
n:lua("require('neotea').attach(...)", shot)
n:settle(200)
t.equal(n:lua("return vim.api.nvim_win_get_config(ui.state.win.input).row"), base + 3, "a row for each, and the box moves down")
n:has("composer", "shot.png")

-- State shows: uploading with progress, then failed with its reason
n:lua([[
  A = ui.state and require("neotea_ui.drafts").attachments("t1")[3]
  A.state, A.progress = "uploading", 0.42
  api.emit("attachment", A)
]])
n:settle(200)
n:has("composer", "uploading 42%")
n:lua("A.state, A.error = 'failed', 'Upload rejected (507)' api.emit('attachment', A)")
n:settle(200)
n:has("composer", "failed: Upload rejected (507)")

-- Go there, open one with Enter, remove one
n:keys("<Esc>", "\\l")
t.equal(n:focus(), "composer", "gl goes to the rows")
n:lua("vim.cmd.tabedit = function(path) OPENED = path end")
n:keys("<CR>")
t.equal(n:lua("return OPENED"), notes, "Enter opens the file under the cursor")
n:keys("j", "x")
n:settle()
t.equal(n:calls("detach"), { { "my notes.txt" } }, "x removes the one under the cursor")
t.equal(#n:lua("return require('neotea_ui.drafts').attachments('t1')"), 2, "and only that one")
n:lua("vim.api.nvim_win_set_cursor(ui.state.win.composer, { 2, 0 })")
n:keys("x")
n:settle()
t.equal(n:calls("detach")[2], { "notes.txt" }, "the next one")
n:lua("vim.api.nvim_win_set_cursor(ui.state.win.composer, { 2, 0 })")
n:keys("x")
n:settle()
t.equal(n:focus(), "input", "with none left the message box has the cursor")
t.equal(n:lua("return vim.api.nvim_win_get_config(ui.state.win.input).row"), base, "and the rows are gone")
-- A click opens the file too, an image in the system's viewer
n:lua("vim.ui.open = function(path) VIEWED = path end require('neotea').attach(...)", shot)
n:settle(200)
n:click("composer", "shot.png")
t.equal(n:lua("return VIEWED"), shot, "a click opens an image in the system's viewer")
n:lua("D = require('neotea_ui.drafts') for _, a in ipairs(vim.list_slice(D.attachments('t1'))) do D.detached('t1', a) end redraw()")

-- The clipboard
n:lua("api.calls = {}")
n:keys("<Esc>", "\\y")
n:settle(200)
t.equal(n:calls("attach_clipboard"), { { "t1" } }, "gy takes the image on the clipboard")
n:has("composer", "clipboard.png")

-- Drafts keep their own: another thread has none, and this one has its again
n:keys("]t")
n:settle(200)
n:lacks("composer", "clipboard.png", "another thread has no attachments")
n:keys("[t")
n:settle(200)
n:has("composer", "clipboard.png", "and this one still has it")
-- Closing neotea keeps them with the draft
n:lua("ui.close()")
n:open("t1")
n:has("composer", "clipboard.png", "after closing and opening")

-- Sent together with the text; a failure keeps everything
n:lua("api.fail.send = 'No'")
n:keys("i", "with the picture", "<CR>")
n:settle(200)
t.equal(n:text("input"), "with the picture", "a failed send gives the text back")
n:has("composer", "clipboard.png", "and keeps the attachment")
local sent = n:calls("send")
t.equal({ sent[1][1], sent[1][2], #sent[1][3], sent[1][3][1].name }, { "t1", "with the picture", 1, "clipboard.png" }, "it was sent with it")
n:lua("api.fail.send = nil")
n:keys("<CR>")
n:settle(300)
n:lacks("composer", "clipboard.png", "after a send the draft has none")
n:has("conversation", "clipboard.png", "the conversation shows the sent one by name")
t.equal(n:text("input"), "", "and no text")

-- Only attachments: sends too
n:lua("api.calls = {}")
n:keys("<Esc>", "\\y")
n:settle(200)
n:keys("i", "<CR>")
n:settle(300)
t.equal(#n:calls("send"), 1, "an attachment alone is a message")
t.equal(n:calls("send")[1][2], "", "with no text")

-- A new thread takes them with its first message
n:lua("api.calls = {}")
n:open("new:p1")
n:keys("<Esc>", "\\y")
n:settle(200)
t.equal(n:calls("attach_clipboard"), { { "p1" } }, "a new thread asks for its project's machine")
n:keys("i", "start it", "<CR>")
n:settle(300)
local created = n:calls("create")[1][1]
t.equal({ created.text, #created.attachments, created.attachments[1].name }, { "start it", 1, "clipboard.png" }, "create carries them")

-- Names are the server's text
n:open("t2")
n:lua("for _, e in ipairs(api.thread('t2').entries) do if e.kind == 'user' then e.attachments = { { name = 'a\\27[31mb.png\\nc', size = 5, kind = 'image' } } e.id = e.id .. 'x' end end redraw()")
n:settle(200)
n:has("conversation", "ab.png c", "control characters are gone")

-- Enter while a file is still being taken sends nothing, and keeps the text
n:open("t1")
n:lua("api.calls = {} api.slow.attach_clipboard = 400")
n:keys("<Esc>", "\\y", "i", "wait for it", "<CR>")
t.equal(n:calls("send"), {}, "no message goes without the file it was meant to have")
t.equal(n:text("input"), "wait for it", "and the text stays")
n:settle(500)
n:keys("<CR>")
n:settle(300)
local with = n:calls("send")[1]
t.equal({ with[2], with[3][#with[3]].name }, { "wait for it", "clipboard.png" }, "once it is there, it goes with it")
n:lua("api.slow.attach_clipboard = nil")

-- An offline machine keeps the draft
n:lua("api.attach_state = 'uploading'")
n:open("t1")
n:keys("<Esc>", "\\y")
n:settle(200)
local asked = #n:calls("attach_clipboard")
n:lua("api.set_connection('offline', 'gone', 'devbox')")
n:settle(200)
n:keys("\\y")
n:settle()
t.equal(#n:calls("attach_clipboard"), asked, "nothing is attached to a machine that is off")
n:has("composer", "clipboard.png", "what was held stays")
n:stop()
vim.fn.delete(dir, "rf")
t.finish()
