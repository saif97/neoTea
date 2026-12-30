-- Opening, closing and late answers, whatever else is going on in Neovim.
local t = dofile("tests/ui_helper.lua")
local bufs = "return #vim.api.nvim_list_bufs()"

-- A late diff
for _, away in ipairs({ "ui.show('t6')", "vim.cmd('tabnext')", "ui.close()", "ui.close() ui.open() ui.show('t1')", "vim.api.nvim_input('i')" }) do
  local n = t.start()
  n:lua("api.slow.diff = 100")
  n:open("t1")
  n:keys("\\d")
  n:lua(away)
  n:settle(150)
  t.equal(n:lua("return vim.fn.bufexists('neotea:diff')"), 0, "a late diff stays away after " .. away)
  n:stop()
end

-- Opening fails: everything is rolled back, and it can open again
for name, case in pairs({
  autocmd = { "vim.api.nvim_create_autocmd('BufEnter', { pattern = 'neotea:conversation', command = 'tabprevious' })", "vim.cmd('autocmd! BufEnter')" },
  component = { "setup({ ui = { components = { composer = 5 } } })", "setup()" },
  server = { "START, api.start = api.start, function() error('no server') end", "api.start = START" },
}) do
  local n = t.start()
  n:lua("vim.wo.number = true " .. case[1])
  n:lua("ui.open()")
  n:settle()
  t.equal(n:lua("return { ui.state == nil, #vim.api.nvim_list_tabpages(), #vim.api.nvim_list_bufs(), vim.wo.number, vim.wo.winfixbuf }"),
    { true, 1, 1, true, false }, "rolled back: " .. name)
  t.check((n:lua("return ERRORS")[1] or ""):find("could not open"), "says so: " .. name)
  n:lua(case[2])
  n:open("t1")
  n:has("conversation", "Recipes now open", "opens after a failure: " .. name)
  n:stop()
end

-- Broken parts and settings are survivable
local n = t.start(200, 50, [[
  vim.o.ambiwidth = "double"
  setup({ ui = { components = {
    conversation = { title = function() error("broken") end },
    composer = { layout = function() error("broken") end, placeholder = function() error("broken") end },
    card = { render = function() return { { { "two\nlines" } } } end },
  } } })
]])
n:open("t1")
n:has("conversation", "Recipes now open", "opens with broken hooks and ambiwidth=double")
-- The card wraps the error, which names the checkout's path, so the words can fall on two rows.
t.check(n:text("card"):gsub("%s+", " "):find("line break", 1, true), 'card shows "line break"')
n:stop()

-- The user's own augroup and highlights
n = t.start(nil, nil, [[
  vim.api.nvim_create_autocmd("FileType", { group = vim.api.nvim_create_augroup("neotea", {}), callback = function() end })
  setup({ ui = { highlights = { Normal = { bg = "#ff0000" } } } })
]])
n:open()
n:lua("ui.close()")
t.equal(n:lua("return #vim.api.nvim_get_autocmds({ group = 'neotea' })"), 1, "the user's neotea augroup is left alone")
t.check(n:lua("return vim.api.nvim_get_hl(0, { name = 'Normal' }).bg or 0") ~= 0xff0000, "only neotea's highlights can be set")
n:stop()

-- Closing and opening in one go, with popups open
n = t.start()
n:open("t1")
n:keys("g?")
n:lua("vim.cmd('tabclose') ui.open()")
n:settle()
t.equal(n:lua("return { ui.state ~= nil, #vim.api.nvim_list_tabpages(), vim.fn.bufexists('neotea:help') }"), { true, 2, 0 }, "reopening at once")
n:keys("g?")
n:lua("vim.cmd('quit')")
n:lua("vim.o.columns = 150")
n:settle()
t.equal(n:lua("return { ui.state ~= nil and ui.state.popup == nil, vim.fn.bufexists('neotea:help') }"), { true, 0 }, "closing help with :quit")
n:keys("q")
n:settle()
t.equal(n:lua(bufs), 1, "no buffers are left")
n:stop()

-- Threads that arrive while another tab is open, and the last thread going away
n = t.start(nil, nil, "THREADS, api.threads = api.threads, function() return {} end")
n:open()
n:lua("vim.cmd('tabnext') api.threads = THREADS api.emit('threads')")
n:settle()
n:lua("vim.cmd('tabnext')")
n:settle()
n:has("conversation", "Recipes now open", "catches up when its tab is entered")
n:lua("for _, x in ipairs(api.threads()) do api.remove(x.id) end")
n:settle()
n:has("conversation", "This thread is gone", "the last thread goes away")
n:keys("a", "\\s", "<C-c>", "\\d", "<CR>")
n:stop()

-- Settle and stop act on what is shown
n = t.start()
n:open("t1")
n:keys("<S-Tab>", "gg", "\\s")
t.equal(n:calls("settle"), {}, "settle over empty space does nothing")
n:lua("require('neotea_ui.layout').reveal(ui.state, 'sidebar', 't2')")
n:settle()
n:lua("api.thread('t2').settled = true")
n:keys("\\s")
t.equal(n:calls("settle"), {}, "settle does not undo a change that was not on screen yet")
n:lua("api.thread('t2').settled = false redraw()")
n:settle(450)
n:lua("require('neotea_ui.layout').reveal(ui.state, 'sidebar', 't2')")
n:settle()
n:keys("\\s", "\\s")
n:settle(60)
n:keys("\\s")
t.equal(n:calls("settle"), { { "t2", true } }, "settle again does not take the thread that moved up")
n:stop()
n = t.start()
n:lua("api.slow.stop = 200")
n:open("t8")
n:keys("<C-c>", "<C-c>")
t.equal(n:calls("stop"), { { "t8" } }, "one stop per press")
n:lua("ui.show('t1')")
n:settle()
n:lua("api.thread('t1').status = 'working'")
n:keys("<C-c>")
t.equal(n:calls("stop"), { { "t8" }, { "t1" } }, "stops the open thread, not the one shown before")
n:stop()

-- gx opens only what was drawn as a web link
n = t.start()
n:lua("vim.ui.open = function(url) OPENED[#OPENED + 1] = url end OPENED = {}")
n:open("t7")
n:lua("api.thread('t7').entries[2].text = 'file:///tmp/a.txt and [docs](https://neovim.io/doc) and /etc/hosts' api.emit('thread', 't7')")
n:settle()
for _, word in ipairs({ "file:", "docs", "etc" }) do
  n:lua("vim.fn.cursor(1, 1) vim.fn.search(...)", word)
  n:keys("gx", "v", "gx", "<Esc>")
end
t.equal(n:lua("return OPENED"), { "https://neovim.io/doc", "https://neovim.io/doc" }, "gx")
n:stop()

-- A replaced popup has a size, focus, Enter and clicks
n = t.start(nil, nil, [[
  setup({ ui = { components = { help = { width = 30, render = function(ctx)
    CTX = { ctx.height ~= nil, ctx.focused }
    return { { { "go to t2" }, act = { "open", "t2" } }, { { "count" }, act = function() COUNT = (COUNT or 0) + 1 end } }
  end } } } })
]])
n:open("t1")
n:keys("g?", "j", "<CR>")
t.equal(n:lua("return { CTX, COUNT }"), { { true, true }, 1 }, "Enter in a popup")
n:keys("k", "<CR>")
t.equal(n:lua("return { ui.state.id, ui.state.popup == nil }"), { "t2", true }, "a popup row opens a thread")
n:keys("<S-Tab>", "j", "l")
t.equal(n:lua("return ui.state.id"), "t3", "l opens a thread from the list")
n:stop()
t.finish()
