local t = dofile("tests/ui_helper.lua")

-- The user's own Neovim is untouched while open, and restored after.
local snapshot = [[
  local out = { tabs = #vim.api.nvim_list_tabpages(), wins = #vim.api.nvim_list_wins(), bufs = #vim.api.nvim_list_bufs(), global = {} }
  for name, info in pairs(vim.api.nvim_get_all_options_info()) do
    local ok, value = pcall(vim.api.nvim_get_option_value, name, { scope = "global" })
    -- Neovim itself changes the global 'syntax' whenever any buffer gets a filetype.
    if ok and name ~= "syntax" then out.global[name] = tostring(value) end
  end
  out.hl = { vim.api.nvim_get_hl(0, { name = "Normal" }), vim.api.nvim_get_hl(0, { name = "Visual" }) }
  return out
]]
local n = t.start(160, 45)
n:lua("vim.o.number = true vim.cmd('vsplit')")
local before = n:lua(snapshot)
n:open()
local during = n:lua(snapshot)
t.equal(during.tabs, before.tabs + 1, "opens in a tab")
t.same(during.global, before.global, "global options while open")
t.equal(during.hl, before.hl, "user's highlights")
t.equal(n:lua("return vim.wo.number"), false, "no line numbers in neotea")
n:lua("ui.open()")
t.equal(n:lua("return #vim.api.nvim_list_tabpages()"), before.tabs + 1, "opening twice reuses the tab")
n:keys("q")
n:settle()
local after = n:lua(snapshot)
t.same(after.global, before.global, "global options after")
after.global, before.global = nil, nil
t.equal(after, before, "closing restores everything")
t.equal(n:lua("return vim.wo.number"), true, "user's window options")
t.equal(n:lua("return api.watched == nil"), true, "stops watching")
n:stop()

-- Closing by other means
for _, how in ipairs({ "vim.cmd('tabclose')", "vim.cmd('quit')", "vim.api.nvim_win_close(ui.state.win.input, true)" }) do
  n = t.start()
  n:open()
  n:lua(how)
  n:settle()
  t.equal(n:lua("return { ui.state == nil, #vim.api.nvim_list_tabpages(), #vim.api.nvim_list_bufs() }"), { true, 1, 1 }, "closed by " .. how)
  n:open()
  n:has("conversation", "Recipes now open", "opens again after " .. how)
  n:stop()
end
n = t.start()
n:open()
n:lua("vim.cmd('tabonly')")
n:keys("q")
n:settle()
t.equal(n:lua("return { ui.state == nil, #vim.api.nvim_list_tabpages() }"), { true, 1 }, "closing the last tab leaves Neovim running")
n:stop()

-- Nothing overflows or overlaps, at any size, with the sidebar and card forced on or off
for _, size in ipairs({ { 200, 56 }, { 120, 40 }, { 90, 30 }, { 80, 24 }, { 60, 20 } }) do
  n = t.start(size[1], size[2])
  n:open("t3")
  for _, side in ipairs({ true, false }) do
    for _, card in ipairs({ true, false }) do
      n:lua("ui.state.want_side, ui.state.want_card = ... screen.relayout(ui.state)", side, card)
      n:settle(50)
      local at = ("%dx%d side=%s card=%s"):format(size[1], size[2], side, card)
      t.equal(n:lua("return { ui.state.win.sidebar ~= nil, ui.state.win.card ~= nil }"), { side, card }, at)
      local wide = n:lua([[
        for name, win in pairs(ui.state.win) do
          for _, line in ipairs(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false)) do
            if name ~= "input" and vim.fn.strdisplaywidth(line) > vim.api.nvim_win_get_width(win) then return name .. ": " .. line end
          end
        end
        return ""
      ]])
      t.equal(wide, "", "overflow at " .. at)
      if size[2] >= 26 then
        local lines = vim.split(n:text("composer"), "\n")
        t.check(lines[7]:find("▤ buildbox.*%s%s⌥ [^ ]+$"), "footer keeps host and branch apart at " .. at .. ": " .. lines[7])
      end
    end
  end
  n:stop()
end

-- Resizing keeps the message box, its text and insert mode
n = t.start(200, 56)
n:open()
n:keys("i", "half a thought")
n:lua("vim.o.columns, vim.o.lines = 90, 30")
n:settle()
t.equal({ n:focus(), n:mode(), n:text("input") }, { "input", "i", "half a thought" }, "resize while typing")
t.equal(n:lua("return ui.state.win.sidebar == nil"), true, "sidebar hides when narrow")
n:stop()

-- The sidebar keeps the width the user gives it
n = t.start(200, 56)
n:open("t1")
local function side() return n:lua("return vim.api.nvim_win_get_width(ui.state.win.sidebar)") end
n:mouse("press", { 10, 46 })
n:mouse("drag", { 10, 60 })
n:mouse("release", { 10, 60 })
n:settle()
t.equal(side(), 60, "dragging the edge")
n:lua("require('neotea_ui.layout').focus(ui.state, 'sidebar')")
n:keys("5<C-w>>")
n:settle()
t.equal(side(), 65, "a window command")
n:lua("ui.key(ui.state.buf.sidebar, 'sidebar.toggle')")
n:settle()
n:lua("ui.key(ui.state.buf.conversation, 'sidebar.toggle')")
n:settle()
t.equal(side(), 65, "hiding and showing keeps it")
n:lua("vim.o.columns = 80")
n:settle()
n:lua("vim.o.columns = 200")
n:settle()
t.equal(side(), 65, "a smaller terminal does not change it")
n:lua("vim.api.nvim_win_set_width(ui.state.win.sidebar, 3)")
n:settle()
t.equal(side(), 10, "it cannot be lost by dragging it shut")
n:stop()

-- A user's 'winwidth' and 'winheight' do not stretch our windows on focus, or count as a chosen width
for _, columns in ipairs({ 150, 200 }) do
  n = t.start(columns, 50)
  n:open("t1")
  n:lua("vim.o.winwidth, vim.o.winheight = 120, 999")
  n:settle()
  n:lua("RESIZED = 0 vim.api.nvim_create_autocmd('WinResized', { callback = function() RESIZED = RESIZED + 1 end })")
  for _, name in ipairs({ "sidebar", "conversation", "composer", "conversation", "sidebar" }) do
    n:lua("require('neotea_ui.layout').focus(ui.state, ...)", name)
    n:settle(60)
  end
  t.equal({ n:lua("return RESIZED"), side() }, { 0, 46 }, "focus with a big 'winwidth' at " .. columns)
  n:stop()
end

-- The card shows only known values, and gc works at every width
n = t.start(120, 40)
n:open("t6")
t.equal(n:lua("return ui.state.win.card == nil"), true, "card hidden at 120 columns")
n:keys("\\i")
n:lacks("card", "⌥")
n:lacks("card", "Changes")
n:lacks("card", "Context")
n:has("card", "Memory")
n:keys("\\i")
t.equal(n:lua("return ui.state.win.card == nil"), true, "threadPanel.toggle hides the card")
n:stop()

-- Big disks fit in the card too
n = t.start(200, 56)
n:open()
for size, wanted in pairs({ [19.5] = "9.8 / 19.5 GB", [256] = "128 / 256 GB", [2048] = "1.0 / 2.0 TB" }) do
  n:lua("local total = ... * 2 ^ 30 ui.state.details.machine = { disk = { used = total / 2, total = total } } screen.draw(ui.state, 'card')", size)
  local row = n:text("card"):match("Disk[^\n]*")
  t.check(row:find(wanted, 1, true) and select(2, row:gsub("━", "")) == 11, "disk of " .. size .. " GB: " .. row)
end
n:stop()

-- User settings
n = t.start(160, 45, [[
  setup({ ui = {
    highlights = { NeoteaUserBg = { bg = "#112233" }, NeoteaMuted = { link = "Comment" } },
    keys = { close = "Q", help = false, ["thread.settle"] = { "X", "gX" } },
    components = { card = { render = function() return { { { "my card", "NeoteaMuted" } } } end }, sidebar = { render = function() error("broken") end } },
    sidebar_width = 30,
  } })
]])
n:open()
t.equal(n:text("card"), "my card", "replaced component")
n:has("sidebar", "broken", "a broken component shows its error")
t.equal(side(), 30, "sidebar_width")
t.equal(n:lua("return { vim.api.nvim_get_hl(0, { name = 'NeoteaUserEdge' }).fg, vim.api.nvim_get_hl(0, { name = 'NeoteaMuted' }).link }"),
  { 0x112233, "Comment" }, "highlights, with the edge following its fill")
n:keys("g?", "<Esc>")
t.equal(n:lua("return ui.state.popup == nil"), true, "unmapped key")
t.equal(n:lua([[return vim.fn.maparg("\\s", "n")]]), "", "the default key is gone")
n:keys("gX")
t.equal(n:calls("settle"), { { "t1", true } }, "a T3 action on two keys")
n:keys("Q")
n:settle()
t.equal(n:lua("return ui.state == nil"), true, "remapped key")
n:stop()

-- The user's local leader starts our commands, and the labels show it
n = t.start(160, 60, "vim.g.maplocalleader = ' '")
n:open("t1")
n:keys("i", "<Esc>", "g?")
local help = n:text("popup")
t.check(help:find("Space n +new thread"), "help shows the leader as a key")
local at = 0
for _, group in ipairs({ "Everywhere", "Outside the message box", "Thread list", "Conversation", "Message box", "Attachments" }) do
  local found = help:find("\n  " .. group .. "\n", 1, true)
  t.check(found and found > at, "help has the group " .. group .. " in its place")
  at = found or at
end
n:keys("g?")
t.equal(n:lua("return ui.state.popup == nil"), true, "g? closes the help")
n:keys("<Esc>", " s")
t.equal(n:calls("settle"), { { "t1", true } }, "and it runs the command")
n:stop()

-- Neovim's own keys are left alone
n = t.start()
n:open("t1")
for _, key in ipairs({ "?", "/", "ge", "gg", "]]", "[[", "n", "v", "y" }) do
  t.equal(n:lua("return vim.fn.maparg(..., 'n')", key), "", "conversation leaves " .. key)
end
n:keys("i", "<Esc>")
for _, key in ipairs({ "?", "/", "ge", "gw", "gq", "]s", "x", "d", "g~" }) do
  t.equal(n:lua("return vim.fn.maparg(..., 'n')", key), "", "message box leaves " .. key)
end
n:stop()
t.finish()
