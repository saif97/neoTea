-- The message T3 suggests next: shown in the empty message box, and used with Tab.
local t = dofile("tests/ui_helper.lua")
local n = t.start()
n:open("t2")
local function shows(text) return table.concat(n:screen(), "\n"):find(text, 1, true) ~= nil end
local function suggest(text)
  n:lua("local t = api.thread('t2') t.status, t.suggestion = 'idle', ... api.emit('thread', 't2')", text)
  n:settle()
end
suggest("run the tests\nthen commit")
t.check(shows("run the tests then commit"), "the hint is on one line")
t.equal(n:text("input"), "", "a hint is not text")

n:keys("i", "<Tab>")
t.equal(n:text("input"), "run the tests\nthen commit", "Tab uses all of it")
t.equal(n:calls("send"), {}, "and sends nothing")
n:keys("!")
t.equal({ n:text("input"), n:mode() }, { "run the tests\nthen commit!", "i" }, "typing goes on at its end")

-- With text in the box, Tab is Neovim's own
n:keys("<Esc>", "i", "<C-u>", "x", "<Tab>")
t.check(n:text("input"):find("x\t", 1, true), "a plain Tab: " .. n:text("input"))
n:lua("vim.api.nvim_buf_set_lines(ui.state.buf.input, 0, -1, false, {})")

-- Not while it is out of place
n:lua("api.thread('t2').status = 'working' redraw()")
t.check(not shows("run the tests then"), "hidden while the agent works")
suggest("again")
t.check(shows("again"), "shown once it is done")
n:lua("api.slow.send = 400")
n:keys("i", "hello", "<CR>")
t.equal(n:text("input"), "", "the box is empty while sending")
n:keys("<Tab>")
t.check(not n:text("input"):find("again", 1, true), "not used while a message is on its way")
n:stop()

-- A normal-mode Tab still moves on
n = t.start()
n:open("t2")
n:lua("local t = api.thread('t2') t.status, t.suggestion = 'idle', 'later' redraw()")
n:keys("i", "<Esc>")
local before = n:focus()
n:keys("<Tab>")
t.check(n:focus() ~= before, "Tab changes the area")
n:stop()

-- Another key falls back to what that key does
n = t.start(nil, nil, "setup({ ui = { keys = { suggestion = '<C-e>' } } })")
n:open("t2")
n:keys("i", "a", "<C-e>", "b")
t.equal(n:text("input"), "ab", "no Tab from another key")
n:stop()
t.finish()
