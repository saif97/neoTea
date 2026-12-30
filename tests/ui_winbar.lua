-- Another plugin that writes the winbar, as lualine does on a timer, keeps it: two writers make it flicker.
local t = dofile("tests/ui_helper.lua")

local n = t.start(160, 45, [[
  WARNED = {}
  vim.notify = function(message, level) if level == vim.log.levels.WARN then WARNED[#WARNED + 1] = message end end
]])
local function winbar() return n:lua("return vim.wo[ui.state.win.conversation].winbar") end
local function write(text) n:lua("vim.wo[ui.state.win.conversation][0].winbar = ...", text) end
local function warned() return n:lua("return #WARNED") end

n:open("t1")
local first = winbar()
n:lua("ui.show('t2')")
local title = winbar()
t.check(first ~= "" and title ~= "" and title ~= first, "the title row follows the open thread")
t.equal(warned(), 0, "our own changes give no warning")

write("THEIRS")
n:lua("redraw() redraw() ui.show('t1')")
t.equal(winbar(), "THEIRS", "another plugin's winbar stays")
write("THEIRS 2")
n:lua("redraw()")
t.equal(winbar(), "THEIRS 2", "also when it changes")
t.equal(warned(), 1, "one warning")
t.check(n:lua("return WARNED[1]"):find("title row", 1, true) ~= nil, "that names the title row")

write("")
n:lua("ui.show('t2')")
t.equal(winbar(), title, "the title comes back once the other plugin clears it")

n:stop()
t.finish()
