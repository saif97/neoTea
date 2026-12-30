local t = dofile("tests/ui_helper.lua")
local view = "local w = ui.state.win.conversation return vim.api.nvim_win_call(w, function() return { vim.fn.line('w0'), vim.fn.line('.'), vim.fn.col('.') } end)"
local at_end = "local w, b = ui.state.win.conversation, ui.state.buf.conversation return vim.fn.line('w$', w) == vim.api.nvim_buf_line_count(b)"

local n = t.start(160, 45)
n:open("long")
t.equal(n:lua(at_end), true, "opens at the end")
n:lua("api.stream('long', ('more words here '):rep(40) .. '\\n\\n' .. ('and more '):rep(80))")
n:settle()
t.equal(n:lua(at_end), true, "follows the end")

-- Scrolled up
n:keys("200G", "zz", "5l")
local before = n:lua(view)
for i = 1, 5 do n:lua("api.stream('long', '\\n\\nparagraph ' .. ...)", i) n:settle(60) end
n:has("conversation", "paragraph 5")
t.equal(n:lua(view), before, "a redraw while scrolled up keeps the view")

-- Scrolled up, message box focused, with a draft
n:keys("i", "my draft")
n:lua("api.stream('long', '\\n\\nparagraph 6')")
n:settle()
t.equal({ n:lua(view), n:text("input"), n:mode(), n:focus() }, { before, "my draft", "i", "input" }, "a redraw while typing")
n:keys("<Esc>", "<Esc>")

-- Folding above keeps the line on screen
local line = n:lua("return vim.api.nvim_get_current_line()")
n:lua("ui.state.folds.long = {} for i = 1, 20 do ui.state.folds.long['l' .. i .. 'w'] = true end ui.state.cache = {} redraw()")
t.equal(n:lua("return vim.api.nvim_get_current_line()"), line, "the cursor stays on its row when rows above grow")

-- Visual selection
n:keys("V", "3j")
local selection = "return { vim.fn.mode(), vim.fn.getregion(vim.fn.getpos('v'), vim.fn.getpos('.'), { type = 'V' }) }"
local selected = n:lua(selection)
n:lua("api.stream('long', '\\n\\nparagraph 7')")
n:settle()
t.equal(n:lua(selection), selected, "a selection survives streaming")
n:lua("api.load_earlier('long', function() end)")
n:settle()
n:has("conversation", "earlier 3")
t.equal(n:lua(selection), selected, "a selection survives rows added above")
n:keys("<Esc>")

-- A selection at the end stops following
n:keys("G", "v", "2k")
selected = n:lua(selection)
n:lua("api.stream('long', '\\n\\nparagraph 8')")
n:settle()
t.equal(n:lua("return vim.fn.mode()"), "v", "still selecting at the end")
n:keys("<Esc>", "G")
n:lua("api.stream('long', '\\n\\nparagraph 9')")
n:settle()
t.equal(n:lua(at_end), true, "follows again")

-- Another tab: nothing is drawn, and it catches up on return
n:lua("vim.cmd('tabnext')")
n:lua("api.stream('long', '\\n\\nparagraph 10')")
n:settle()
t.equal(n:lua("return #vim.api.nvim_tabpage_list_wins(0)"), 1, "the other tab is left alone")
n:lua("vim.cmd('tabnext')")
n:settle()
n:has("conversation", "paragraph 10")

-- A reconnect unloads the thread for a moment
n:keys("200G", "zz")
before = n:lua(view)
n:lua([[
  local t = api.thread("long")
  KEPT, t.entries, t.loaded = t.entries, {}, false
  api.set_connection("connecting")
]])
n:settle()
n:has("conversation", "message 50", "a reconnect keeps the text on screen")
n:lua("local t = api.thread('long') t.entries, t.loaded = KEPT, true api.set_connection('online')")
n:settle()
t.equal(n:lua(view), before, "and the place in it")
n:lua("local t = api.thread('t1') t.loaded, KEPT, t.entries = false, t.entries, {} ui.show('t1')")
n:has("conversation", "Loading…", "another thread shows that it is loading")
n:lua("local t = api.thread('t1') t.loaded, t.entries = true, KEPT ui.show('long')")
n:settle()

-- Load earlier by key
n:lua("api.thread('long').has_earlier = true redraw()")
n:keys("\\o")
t.equal(n:last_call().name, "load_earlier", "gp loads earlier messages")

-- Events inside the open thread leave the list alone, and slow redraws space themselves out
local drawn = "local ticks = {} SIDE = ui.state.parts.sidebar.render ui.state.parts.sidebar.render = function(ctx) DRAWN = (DRAWN or 0) + 1 return SIDE(ctx) end"
n:settle()
n:lua("ui.state.timer:stop() " .. drawn)
n:lua("api.emit('thread', 'long')")
n:settle()
t.equal(n:lua("return DRAWN or 0"), 0, "a thread event does not draw the list")
n:lua("api.emit('thread', 'long') api.emit('threads') api.emit('thread', 'long')")
n:settle()
t.equal(n:lua("return DRAWN"), 1, "a list event among them does")
n:lua("ui.state.draw_ms = 100 api.stream('long', '\\n\\nafter a slow draw')")
n:settle(200)
n:lacks("conversation", "after a slow draw", "the next draw waits longer after a slow one")
n:settle(300)
n:has("conversation", "after a slow draw", "but it comes")
t.check(n:lua("return ui.state.draw_ms") < 50, "and the wait shrinks again")

-- Speed, on 300 entries with a streaming reply
local ms = n:lua([[
  local function time(fn) local s = vim.uv.hrtime() fn() vim.cmd.redraw() return (vim.uv.hrtime() - s) / 1e6 end
  local out = { entries = #screen.thread(ui.state).entries, lines = vim.api.nvim_buf_line_count(ui.state.buf.conversation), worst = 0, total = 0 }
  out.first = time(function() ui.state.cache = {} redraw() end)
  for i = 1, 100 do
    local last = screen.thread(ui.state).entries[#screen.thread(ui.state).entries]
    last.text = last.text .. " another few words"
    local took = time(redraw)
    out.worst, out.total = math.max(out.worst, took), out.total + took
  end
  return out
]])
print(("%d entries, %d lines: full draw %.0f ms, streaming redraw %.1f ms average, %.1f ms worst"):format(
  ms.entries, ms.lines, ms.first, ms.total / 100, ms.worst))
t.check(ms.entries >= 300 and ms.total / 100 < 25, "streaming redraw is under 25 ms")
n:stop()
t.finish()
