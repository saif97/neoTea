local t = dofile("tests/ui_helper.lua")
local n = t.start(120, 32)
n:open("t3")
n:lua([[
  local S = ui.state
  local line = vim.fn.search("go test")
  local pos = vim.fn.screenpos(S.win.conversation, line, S.pad + 5)
  assert(pos.row > 0)
  cover = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, {
    relative = "editor", row = pos.row - 1, col = pos.col - 1, height = 1, width = 18, focusable = false,
  })
  notices, echoes = {}, {}
  vim.notify = function(text) table.insert(notices, text) end
  vim.api.nvim_echo = function(chunks) table.insert(echoes, chunks[1][1]) end
]])
n:settle()
n:keys("a", "a", "a", "a")
t.equal(n:calls("respond"), {}, "an unrelated float covers the command")
t.equal(n:lua("return echoes"), { "neotea: A float covers the request." }, "one explanation, however long the key is held")
t.equal(n:lua("return notices"), {}, "not through a notification another plugin may draw")
n:lua([[
  vim.api.nvim_win_set_config(cover, { relative = "editor", row = 0, col = 0 })
  redraw()
]])
n:settle(450)
n:keys("a")
t.equal(#n:calls("respond"), 1, "a float outside the card does not block approval")
n:stop()

-- A float that comes and goes between key presses still resets what was read.
n = t.start(120, 32)
n:open("t3")
n:lua([[
  local S = ui.state
  local line = vim.fn.search("go test")
  local pos = vim.fn.screenpos(S.win.conversation, line, S.pad + 5)
  cover = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, {
    relative = "editor", row = pos.row - 1, col = pos.col - 1, height = 1, width = 18, focusable = false,
  })
]])
n:settle(1300)
n:lua("vim.api.nvim_win_close(cover, true)")
n:keys("a")
t.equal(n:calls("respond"), {}, "a float shown between presses is noticed by the timer")
n:stop()

n = t.start(80, 20)
n:open("t3")
n:lua([[
  api.thread("t3").entries[4].detail = ("read each line\n"):rep(60)
  redraw()
]])
n:lua([[ echoes = {}; vim.api.nvim_echo = function(chunks) table.insert(echoes, chunks[1][1]) end ]])
n:keys("G", "a")
local function seen() return n:lua("return ui.state.shown.t3q.seen") end
local first = seen()
t.check(first > 0, "revealed the first page")
n:keys("a", "a", "a", "a", "a", "a")
t.equal(seen(), first, "rapid repeats cannot page past unread text")
t.equal(n:lua("return echoes"), { "neotea: Read the request, then press the key again." }, "a held key hints once")
n:settle(450)
n:keys("a")
t.check(seen() > first, "a deliberate press reveals the second page")
t.equal(n:calls("respond"), {}, "holding accept cannot rush through the request")
n:stop()
t.finish()
