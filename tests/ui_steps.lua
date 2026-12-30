-- Steps: folds follow their step, missing bodies are fetched, and a running run counts up.
local t = dofile("tests/ui_helper.lua")
local at = "return { vim.api.nvim_get_current_line(), vim.fn.winline() }"

local n = t.start(160, 60)
n:open("t1")
n:click("conversation", "Worked for 48s")
n:click("conversation", "Read src/recipes/api.ts")
n:has("conversation", "return get(id)")
n:lua([[
  table.insert(api.thread("t1").entries[2].steps, 1, { id = "new", kind = "command", label = "earlier step", status = "completed", detail = "SECRET" })
  api.emit("thread", "t1")
]])
n:settle()
n:has("conversation", "earlier step")
n:has("conversation", "return get(id)", "the open step stays open")
n:lacks("conversation", "SECRET", "and the others stay folded")
n:stop()

-- Fetching a body
n = t.start(160, 60)
n:lua("api.slow.step_detail = 200")
n:open("t2")
n:click("conversation", "Worked for 6m")
n:has("conversation", "pnpm test --run ▸", "a deferred step looks unfoldable")
n:click("conversation", "pnpm test --run")
n:has("conversation", "Loading…")
n:lua("vim.fn.search('All 24 tests')")
local before = n:lua("return vim.api.nvim_get_current_line()")
n:settle(250)
n:has("conversation", "24 passed (24)")
t.equal(n:lua("return vim.api.nvim_get_current_line()"), before, "the reply does not move the cursor")
n:click("conversation", "pnpm test --run")
n:click("conversation", "pnpm test --run")
n:has("conversation", "24 passed (24)")
t.equal(#n:calls("step_detail"), 1, "fetched once")
n:lua("vim.fn.search('Edited src')")
before = n:lua(at)
n:lua("local s = api.thread('t2').entries[2].steps[3] s.status = 'failed' api.emit('thread', 't2')")
n:settle(350)
t.equal(#n:calls("step_detail"), 2, "fetched again when the status changes")
t.equal(n:lua(at)[1], before[1], "with the cursor below, on its own step")
n:keys("<CR>")
n:settle(400)
n:has("conversation", "+new line", "a fetched diff")

-- A late reply for another thread, then a failure and a retry
n:lua("ui.state.bodies = {} ui.state.cache = {} redraw() ui.show('t1')")
n:settle(60)
n:keys("gg")
before = { n:text("conversation"), n:lua(at) }
n:settle(250)
t.equal({ n:text("conversation"), n:lua(at) }, before, "a late reply does not touch another thread")
n:lua("api.fail.step_detail, api.slow.step_detail, ui.state.bodies = 'T3 could not find it', 20, {} ui.show('t2')")
n:settle(200)
n:has("conversation", "T3 could not find it Fold and unfold", "a failed fetch says so")
local tries = #n:calls("step_detail")
n:lua("api.fail.step_detail = nil ui.state.cache = {} redraw()")
n:settle()
t.equal(#n:calls("step_detail"), tries, "and does not retry by itself")
n:click("conversation", "pnpm test --run")
n:click("conversation", "pnpm test --run")
n:settle()
n:has("conversation", "24 passed (24)", "unfolding again retries")
n:lua("ui.state.bodies = {} api.set_connection('offline', 'gone') ui.state.cache = {} redraw()")
n:settle()
n:has("conversation", "T3 is offline", "an answer that comes at once")
n:stop()

-- Megabytes of output or diff
n = t.start(160, 60)
n:open("t1")
n:lua([[
  local big = { ("line of output\n"):rep(70000), ("x"):rep(1000000), "@@ -1,70000 +0,0 @@\n" .. ("-removed line\n"):rep(70000) }
  local steps, folds = {}, {}
  ui.state.folds.t1 = folds
  for i, text in ipairs(big) do
    steps[i] = { id = "big" .. i, kind = "command", label = "big " .. i, status = "running", detail = i < 3 and text or "", diff = i == 3 and text or nil }
    folds["t1w:big" .. i] = true
  end
  steps[4] = { id = "small", kind = "command", label = "small", status = "completed", detail = ("ok\n"):rep(200) .. ("\n"):rep(500) }
  folds["t1w:small"], folds.t1w = true, true
  api.thread("t1").entries[2].steps = steps
]])
local ms = n:lua([[
  ui.state.cache = {}
  local start = vim.uv.hrtime()
  redraw()
  return (vim.uv.hrtime() - start) / 1e6
]])
t.check(ms < 60, "long bodies are cut before they are processed: " .. ms .. " ms")
t.equal(select(2, n:text("conversation"):gsub("… cut after 200 lines", "")), 3, "and say so, unless all of it fits")
n:stop()

-- Opening another thread frees what was fetched for the last one
n = t.start()
n:open("t2")
n:click("conversation", "Worked for 6m")
n:click("conversation", "pnpm test --run")
n:settle()
t.equal(n:lua("return vim.tbl_count(ui.state.bodies)"), 1, "a fetched body is kept")
n:lua("ui.show('t8')")
n:settle()
t.equal(n:lua("return { vim.tbl_count(ui.state.bodies), vim.tbl_count(ui.state.clocks) }"), { 0, 1 }, "until another thread opens")
n:lua("ui.show('t1')")
t.equal(n:lua("return vim.tbl_count(ui.state.clocks)"), 0, "clocks go too")
n:stop()

-- The running time
n = t.start()
n:open("t8")
n:has("conversation", "Working for 12s")
n:settle(2100)
local seconds = tonumber(n:text("conversation"):match("Working for (%d+)s"))
t.check(seconds >= 13 and seconds <= 15, "counts up between events: " .. seconds)
n:lua("api.thread('t8').entries[2].seconds = 30 api.emit('thread', 't8')")
n:settle()
n:has("conversation", "Working for 30s", "and follows the server")
n:stop()
t.finish()
