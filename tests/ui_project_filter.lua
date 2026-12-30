-- Show the threads of one project, in the list and in find.
local t = dofile("tests/ui_helper.lua")
local pick = [[
  vim.ui.select = function(items, opts, cb)
    PICKED = { prompt = opts.prompt, items = vim.tbl_map(opts.format_item, items), projects = vim.tbl_map(function(i) return i.project_id end, items) }
    cb(items[CHOICE])
  end
]]
local function only_project(n, id, what)
  local projects = n:lua("return vim.tbl_map(function(t) return t.project_id end, screen.threads(ui.state))")
  t.check(#projects > 0, what .. ": there are threads")
  for _, p in ipairs(projects) do t.equal(p, id, what) end
end

-- One machine
local n = t.start()
n:lua(pick)
n:open("t1")
local all = n:lua("return #screen.threads(ui.state)")
n:lua("CHOICE = 2")
n:keys("\\P")
t.equal(n:lua("return PICKED.prompt"), "Show threads in", "the prompt")
t.equal(n:lua("return PICKED.items"), { "● All projects", "  recipes", "  trail-maps", "  Harbor", "  photo-album" }, "all projects, the one shown marked")
n:has("sidebar", "neotea · recipes", "the top names the project")
only_project(n, "p1", "only its threads are listed")
n:lua("api.emit('threads')")
n:settle()
n:has("sidebar", "neotea · recipes", "the choice holds when the list changes")

n:lua("CHOICE = nil")
n:keys("\\/")
t.equal(n:lua("return PICKED.prompt"), "Find a thread in recipes", "find says where it looks")
for _, p in ipairs(n:lua("return PICKED.projects")) do t.equal(p, "p1", "find offers only its threads") end

n:lua("PICKED = nil")
n:keys("\\n")
n:keys("<Esc>", "<Esc>")
t.equal(n:lua("return { ui.state.id, PICKED == nil }"), { "new:p1", true }, "a new thread starts in it without asking")

n:click("sidebar", "· recipes")
t.equal(n:lua("return PICKED.items[2]"), "● recipes", "a click on the name opens the picker, and the mark follows the choice")
n:lua("CHOICE = 1")
n:keys("\\P")
n:lacks("sidebar", "neotea · ", "all projects again")
t.equal(n:lua("return #screen.threads(ui.state)"), all, "and all threads")
n:stop()

-- Several machines: projects of the same name are told apart, and follow the machine shown
n = t.start(160, 60, "api.several()")
n:lua(pick)
n:open("t1")
n:lua("CHOICE = nil")
n:keys("\\P")
local items = n:lua("return PICKED.items")
t.check(vim.tbl_contains(items, "  recipes (devbox)") and vim.tbl_contains(items, "  recipes (laptop)"), "each names its machine")
n:lua("ui.state.machine = 'laptop' CHOICE = 2")
n:keys("\\P")
t.equal(n:lua("return PICKED.items"), { "● All projects", "  recipes (laptop)", "  notes (laptop)" }, "only the shown machine's projects")
n:has("sidebar", "neotea · laptop · recipes", "the top names both")
only_project(n, "laptop/p1", "only the laptop's recipes")
n:keys("\\n")
t.equal(n:lua("return { ui.state.id, ERRORS }"), { "t1", { "neotea: laptop is offline" } }, "no new thread on an offline machine")
n:lua("CHOICE = 1")
n:keys("\\M")
only_project(n, "laptop/p1", "showing all machines keeps the project")
n:lua("CHOICE = 2")
n:keys("\\M")
t.equal(n:lua("return screen.project(ui.state) == nil"), true, "showing another machine undoes it")
n:has("sidebar", "neotea · devbox", "and shows that machine")
n:stop()
t.finish()
