-- The info card: what it asks the server for, subagents, and clicks.
local t = dofile("tests/ui_helper.lua")
local n = t.start(200, 56, [[
  api.against = { added = 440, removed = 83, base = "origin/main" }
  api.left = { { name = "Session", left = 62.4 } }
  local now = os.time()
  api.thread("t1").subagents = {
    { key = "a", id = "t2", title = "Bug review of cache", running = true, at = now - 180 },
    { key = "b", title = "Gone", running = false, at = now - 900 }, { key = "c", id = "t3", title = "Older", running = false, at = now - 7200 },
  }
  api.thread("t2").parent = "t1"
  PICKED = nil
  vim.ui.select = function(items, opts, done) PICKED = vim.tbl_map(opts.format_item, items) DONE = function(i) done(items[i]) end end
]])
n:open("t1")
n:has("card", "vs origin/main")
n:has("card", "+440 −83")
n:has("card", "62% left")
n:has("card", "Lineage · 1 running")
t.check(n:text("card"):find("Bug review of cache +3m"), "a running subagent and its age")
t.check(n:text("card"):find("Previous agents +2  ›"), "the others are counted")
n:has("card", "1.0 / 8.0 GB")

-- It asks once per period, and again when a run ends
local function asked(name) return #n:calls(name) end
t.equal({ asked("machine"), asked("changes"), asked("limits") }, { 1, 1, 1 }, "asked once")
n:lua("for _ = 1, 5 do redraw() end")
n:settle()
t.equal({ asked("machine"), asked("changes"), asked("limits") }, { 1, 1, 1 }, "drawing again asks nothing")
n:lua("local x = api.thread('t1') x.status = x.status == 'working' and 'idle' or 'working' api.emit('threads')")
n:settle(300)
t.equal({ asked("changes"), asked("limits") }, { 2, 1 }, "a run that starts or ends asks for the changes")

-- Clicks. The card never keeps the focus
n:click("card", "Bug review of cache")
n:settle(300)
t.equal({ n:lua("return ui.state.id"), n:focus() }, { "t2", "conversation" }, "a click opens the subagent")
n:has("card", "↰")
n:lacks("card", "Bug review", "nothing of the thread before")
t.equal(asked("machine"), 1, "the load of the same machine is kept")
n:click("card", "↰")
n:settle(300)
t.equal(n:lua("return ui.state.id"), "t1", "and one goes back to its parent")
n:click("card", "Memory")
t.equal(n:focus(), "conversation", "a click on a plain row changes nothing")

-- The same from the keyboard
n:keys("\\r")
t.equal(n:lua("return PICKED"), { "● Bug review of cache  3m", "  Older  2h" }, "the picker has those that can be opened")
n:lua("DONE(2)")
n:settle(300)
t.equal(n:lua("return ui.state.id"), "t3", "a choice opens it")
n:lua("ui.show('t1')")
n:settle(300)

-- Without an answer the rows go, and the thread's own count takes the place of the branch's
n:lua("api.fail.machine, api.fail.changes = 'devbox is offline', 'No' ui.state.details.asked = {} redraw()")
n:settle(300)
n:lacks("card", "Memory")
n:lacks("card", "vs origin")
n:has("card", "+148 −36")
n:lua("api.fail = {} ui.state.details.asked = {} redraw()")
n:settle(300)

-- A hidden card asks nothing
n:keys("\\i")
local before = asked("machine")
n:lua("ui.state.details.asked = {} redraw()")
n:settle(200)
t.equal(asked("machine"), before, "a hidden card asks nothing")
n:keys("\\D")
n:settle(200)
t.equal(n:lua("return { vim.bo.filetype, vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] }"), { "diff", "diff --git a/lua/draw.lua b/lua/draw.lua" }, "gD opens the changes")
n:stop()
t.finish()
