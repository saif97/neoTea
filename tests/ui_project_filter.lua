-- Show the threads of some projects, in the list, in find and for a new thread.
local t = dofile("tests/ui_helper.lua")
-- CHOICES are taken one by one, then the picker is cancelled. PICKED is the last one that opened.
local pick = [[
  CHOICES = {}
  vim.ui.select = function(items, opts, cb)
    PICKED = { prompt = opts.prompt, items = vim.tbl_map(opts.format_item, items), projects = vim.tbl_map(function(i) return i.project_id end, items) }
    cb(items[table.remove(CHOICES, 1)])
  end
]]
local function choose(n, keys, ...)
  n:lua("CHOICES = ...", { ... })
  n:keys(keys)
end
local function listed(n, ids, what)
  local seen = {}
  for _, p in ipairs(n:lua("return vim.tbl_map(function(t) return t.project_id end, screen.threads(ui.state))")) do seen[p] = true end
  local got = vim.tbl_keys(seen)
  table.sort(got)
  t.equal(got, ids, what)
end
local function first_offered(n) return n:lua("return PICKED.items[1]") end

-- One project
local n = t.start()
n:lua(pick)
n:open("t1")
local all = n:lua("return #screen.threads(ui.state)")
choose(n, "\\P")
t.equal(n:lua("return PICKED.prompt"), "Show threads in (Esc when done)", "the prompt")
t.equal(n:lua("return PICKED.items"), { "● All projects", "  recipes", "  trail-maps", "  Harbor", "  photo-album" }, "all projects, all shown")
choose(n, "\\P", 2)
t.equal(n:lua("return PICKED.items"), { "  All projects", "● recipes", "  trail-maps", "  Harbor", "  photo-album" }, "the picker opens again with the choice marked")
n:has("sidebar", "neotea · recipes", "the top names the project")
listed(n, { "p1" }, "only its threads are listed")
n:lua("api.emit('threads')")
n:settle()
listed(n, { "p1" }, "the choice holds when the list changes")
choose(n, "\\/")
t.equal(n:lua("return PICKED.prompt"), "Find a thread in recipes", "find says where it looks")
for _, p in ipairs(n:lua("return PICKED.projects")) do t.equal(p, "p1", "find offers only its threads") end
n:lua("PICKED = nil")
n:keys("\\n")
n:keys("<Esc>", "<Esc>")
t.equal(n:lua("return { ui.state.id, PICKED == nil }"), { "new:p1", true }, "a new thread starts in it without asking")

-- A second one, then without the first
n:lua("ui.show('t1')")
n:click("sidebar", "· recipes")
t.equal(n:lua("return PICKED.items[2]"), "● recipes", "a click on the name opens the picker")
choose(n, "\\P", 3, 4)
n:has("sidebar", "neotea · 3 projects", "several in one go, and the top counts them")
listed(n, { "p1", "p2", "p3" }, "the threads of all three")
choose(n, "\\/")
t.equal(n:lua("return PICKED.prompt"), "Find a thread in 3 projects", "find looks in all three")
choose(n, "\\n")
t.equal(n:lua("return PICKED.items"), { "recipes", "trail-maps", "Harbor" }, "a new thread asks which, the open thread's first")
choose(n, "\\P", 2)
listed(n, { "p2", "p3" }, "choosing one again removes it")
n:lua("api.thread('t3').activity_at = os.time() + 60")
local latest = n:lua("return screen.threads(ui.state)[1].project")
choose(n, "\\n")
t.equal(first_offered(n), latest, "when the open thread's is not shown, the one with the latest thread is first")
choose(n, "\\P", 1)
t.check(n:lua("return PICKED.items[1]"):find("  All projects", 1, true) == 1, "all projects closes the picker")
n:lacks("sidebar", "neotea · ", "all projects again")
t.equal(n:lua("return #screen.threads(ui.state)"), all, "and all threads")
n:stop()

-- Several machines: projects of the same name are told apart, and count only while their machine is shown
n = t.start(160, 60, "api.several()")
n:lua(pick)
n:open("t1")
choose(n, "\\P")
local items = n:lua("return PICKED.items")
t.check(vim.tbl_contains(items, "  recipes (devbox)") and vim.tbl_contains(items, "  recipes (laptop)"), "each names its machine")
n:lua("ui.state.projects = { p1 = true, ['laptop/p1'] = true } redraw()")
listed(n, { "laptop/p1", "p1" }, "the same project on two machines")
n:lua("ui.state.machines = { laptop = true } redraw()")
choose(n, "\\P")
t.equal(n:lua("return PICKED.items"), { "  All projects", "● recipes (laptop)", "  notes (laptop)" }, "only the shown machine's projects")
n:has("sidebar", "neotea · laptop · recipes", "the top names both")
listed(n, { "laptop/p1" }, "the other machine's project does not count")
n:keys("\\n")
t.equal(n:lua("return { ui.state.id, ERRORS }"), { "t1", { "neotea: laptop is offline" } }, "no new thread on an offline machine")
n:lua("ui.state.machines.devbox = true redraw()")
n:settle()
n:has("sidebar", "neotea · 2 machines · 2 projects", "both machines")
listed(n, { "laptop/p1", "p1" }, "and both projects again")
n:stop()
t.finish()
