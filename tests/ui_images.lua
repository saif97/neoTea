-- Pictures: only in a terminal that says it shows them, sent once, freed again, and with rows of their own.
local t = dofile("tests/ui_helper.lua")
local one = vim.fn.tempname() .. ".png"
vim.fn.writefile({ "x" }, one)
local n = t.start(160, 45, [[
  vim.env.TERM_PROGRAM, vim.env.KONSOLE_VERSION, vim.o.termguicolors = nil, nil, true
  SENT = {}
  vim.api.nvim_ui_send = function(data) SENT[#SENT + 1] = data end
  function answer(text) vim.api.nvim_exec_autocmds("TermResponse", { data = { sequence = text } }) end
]])
local function sent(pattern)
  return n:lua("P = ... return #vim.tbl_filter(function(s) return s:find(P) ~= nil end, SENT)", pattern)
end
local function shown() return select(2, table.concat(n:screen(), "\n"):gsub("\244\142\187\174", "")) end

n:open("t2")
t.equal(sent("a=q"), 1, "asks the terminal once")
t.equal({ sent("a=t"), shown(), #n:calls("image") }, { 0, 0, 0 }, "without an answer nothing is fetched or shown")
n:has("conversation", "screenshot.png", "the name shows")

n:lua([[answer("\27_Gi=7403;EINVAL:no\27\\")]])
n:settle(200)
t.equal(#n:calls("image"), 0, "a refusal is no yes")
n:lua([[answer("\27_Gi=7403;OK")]])
n:settle(300)
t.equal(n:calls("image"), { { "t2", "shot" } }, "then the image is fetched, and the plain file is not")
t.equal({ sent("a=t"), sent("a=p,U=1") }, { 1, 1 }, "sent and placed once")
t.check(n:lua([[
  for _, s in ipairs(SENT) do
    for part in s:gmatch("\27_G(.-)\27\\") do if #part > 4200 then return false end end
  end
  return true
]]), "in chunks the terminal takes")
-- 800 by 400 pixels at 8 by 16 a cell, no more than T3's 192 pixels high
local all = n:lua([[
  local cells, rows = 0, 0
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(ui.state.buf.conversation, -1, 0, -1, { details = true })) do
    local v = m[4].virt_text
    if v and v[1][1]:find("\244\142\187\174") then rows, cells = rows + 1, vim.api.nvim_strwidth(v[1][1]) end
  end
  return { cells, rows }
]])
t.equal(all, { 48, 12 }, "in proportion")
n:lacks("conversation", "▣ screenshot.png", "the picture stands in for the name")
n:has("conversation", "▣ notes.txt", "a plain file keeps its row")
n:has("conversation", "screenshot.png", "but a search finds it")
t.check(not n:text("conversation"):find("\244\142\187\174"), "the text holds no placeholders to yank")
n:lua("redraw() redraw()")
t.equal({ sent("a=t"), #n:calls("image") }, { 1, 1 }, "a redraw sends nothing")

-- A theme clears the colours, and the colour is what names the picture
n:lua("vim.cmd('hi clear') vim.api.nvim_exec_autocmds('ColorScheme', {})")
t.check(n:lua("for name, hl in pairs(vim.api.nvim_get_hl(0, {})) do if name:find('^NeoteaImage') then return hl.fg ~= nil end end"), "colours come back")

-- Several share T3's 320 pixel block. This gives the cells of each picture, row by row.
local function block(count)
  n:lua([[
    for _, e in ipairs(api.thread("t2").entries) do
      if e.kind == "user" then
        KEPT_FILES, e.attachments = KEPT_FILES or e.attachments, {}
        for i = 1, ... do e.attachments[i] = { id = "p" .. i, name = "p" .. i .. ".png", size = 5, kind = "image" } end
      end
    end
    redraw()
  ]], count)
  n:settle(400)
  return n:lua([[
    local out = {}
    for _, row in ipairs(ui.state.rows.conversation) do
      local widths = {}
      for _, s in ipairs(row) do if s.over then widths[#widths + 1] = vim.api.nvim_strwidth(s.over[1]) end end
      if #widths > 0 then out[#out + 1] = table.concat(widths, "+") end
    end
    return out
  ]])
end
local function rows(text, times) local out = {} for i = 1, times do out[i] = text end return out end
t.equal(block(2), rows("19+20", 12), "two side by side")
t.equal(block(3), rows("24+15", 12), "a large one and two beside it")
t.equal(block(4), rows("19+20", 12), "two by two")
t.equal(block(5), vim.list_extend(rows("19+20", 12), rows("40", 6)), "the odd one takes the whole width")
-- A click opens the one under the mouse, from a file of our own
n:lua("vim.ui.open = function(path) VIEWED = path end")
n:click("conversation", "p5.png")
n:settle(200)
t.equal(n:calls("image_file"), { { "t2", "p5" } }, "a click fetches that one")
t.equal(n:lua("return VIEWED"), "/tmp/p5.png", "and opens it")
local placed = sent("a=p")
n:lua("ui.state.cache = {} redraw()")
t.equal(sent("a=p"), placed, "drawing the block again sends nothing")
t.equal(#block(12), 5 * 6, "ten pictures at most")
n:has("conversation", "▣ p12.png", "the others by name")
n:lua("for _, e in ipairs(api.thread('t2').entries) do if e.kind == 'user' then e.attachments = KEPT_FILES end end VIEWED = nil redraw()")

-- Drafts: above the rows of the other attachments, and the message box makes room
n:open("t1")
t.check(sent("a=d,d=I") >= 1, "another thread frees them")
local function box() return n:lua("return vim.api.nvim_win_get_config(ui.state.win.input).row") end
local base = box()
n:lua("require('neotea').attach(...)", one)
n:settle(300)
t.equal(box(), base + 4, "four rows, as T3's 64 pixels")
t.check(shown() > 0, "the draft's picture is on the screen")
n:lua("require('neotea').attach('/tmp/notes.txt')")
n:settle(300)
t.equal(box(), base + 5, "a plain file has a row")
n:lua("vim.ui.open = function(path) VIEWED = path end")
n:keys("<Esc>", "\\l", "<CR>")
t.equal(n:lua("return VIEWED"), one, "the keys start at the first one")
n:keys("x")
n:settle(200)
t.equal(box(), base + 1, "removing it gives the room back")

-- A failure says why, and is tried again when a machine comes back
n:lua("api.image_error = 'devbox is offline'")
n:open("t2")
n:settle(200)
n:has("conversation", "Not shown: devbox is offline")
local tries = #n:calls("image")
n:lua("api.emit('environments')")
n:settle(200)
t.equal(#n:calls("image"), tries, "not for news of a machine that was up all along")
n:lua("api.image_error = nil api.set_connection('offline', 'gone', 'devbox')")
n:settle(200)
n:lua("api.set_connection('online', nil, 'devbox')")
n:settle(400)
n:lacks("conversation", "Not shown")
t.check(shown() > 0, "and then it shows")

-- A few at a time
n:lua([[
  local image = api.image
  api.image = function(id, a, cb) HELD = HELD or {} HELD[#HELD + 1] = function() image(id, a, cb) end end
  for _, e in ipairs(api.thread("t2").entries) do
    if e.kind == "user" then for i = 1, 5 do e.attachments[#e.attachments + 1] = { id = "more" .. i, name = "m.png", size = 5, kind = "image" } end end
  end
  redraw()
]])
t.equal(n:lua("return #HELD"), 3, "three load, the others wait")
n:lua("HELD[1]()")
n:settle(200)
t.equal(n:lua("return #HELD"), 4, "one done, the next starts")
n:lua("for i = 2, 4 do HELD[i]() end")
n:settle(200)
n:lua("HELD[5]()")
n:settle(200)
n:lua("for _, e in ipairs(api.thread('t2').entries) do if e.kind == 'user' then for _ = 1, 5 do table.remove(e.attachments) end end end redraw()")

-- Another terminal has none of them
n:lua("SENT = {} vim.api.nvim_exec_autocmds('UIEnter', {})")
t.equal(sent("a=q"), 1, "a new terminal is asked again")
n:lua([[answer("\27_Gi=7403;OK")]])
n:settle(300)
n:lua("for i = 6, #HELD do HELD[i]() end")
n:settle(200)
t.equal(sent("a=t"), 1, "and gets the picture")
n:lua("SENT = {} ui.close()")
t.equal(sent("a=d,d=I"), 1, "closing frees it")
n:stop()
os.remove(one)
t.finish()
