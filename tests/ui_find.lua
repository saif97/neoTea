-- Find a thread: the user's own vim.ui.select over all threads.
local t = dofile("tests/ui_helper.lua")
local pick = [[
  vim.ui.select = function(items, opts, cb)
    PICKED = { prompt = opts.prompt, kind = opts.kind, items = vim.tbl_map(opts.format_item, items), ids = vim.tbl_map(function(i) return i.id end, items) }
    if BEFORE then BEFORE() end
    cb(items[CHOICE])
  end
]]
local function list(n) n:lua("require('neotea_ui.layout').focus(ui.state, 'sidebar')") end
local function index(n, id) return vim.fn.index(n:lua("return PICKED.ids"), id) + 1 end

-- One machine: the lines, the order, and settled threads last
local n = t.start()
n:lua(pick)
n:open("t1")
n:lua("CHOICE = 1")
list(n) n:keys("\\/")
t.equal(n:lua("return PICKED.prompt"), "Find a thread", "the prompt")
t.equal(n:lua("return PICKED.kind"), "neotea_thread", "pickers can be set up by kind")
t.equal(n:lua("return PICKED.items[1]"), "Keep recipes readable when offline  ·  recipes  ·  Idle", "title, project and status")
local items, ids = n:lua("return PICKED.items"), n:lua("return PICKED.ids")
t.equal(ids[1], "t1", "newest first")
local first_settled
for i, id in ipairs(ids) do if id:match("^s%d") then first_settled = first_settled or i end end
t.check(first_settled and items[first_settled]:find("  ·  settled$"), "a settled thread says so")
for i = 1, first_settled - 1 do t.check(not items[i]:find("settled", 1, true), "no settled thread before the others") end
t.check(not items[1]:find("devbox", 1, true), "no machine with one machine")
t.equal(n:lua("return ui.state.id"), "t1", "the choice opened its thread")

-- The same from the conversation, and in the conversation / stays Neovim's own search
n:lua("PICKED = nil require('neotea_ui.layout').focus(ui.state, 'conversation')")
n:keys("/")
t.equal(n:lua("return PICKED == nil"), true, "/ in the conversation is not ours")
n:keys("<Esc>")
n:keys("\\/")
t.equal(n:lua("return PICKED ~= nil"), true, "find works in the conversation")
n:stop()

-- Choosing a settled thread unfolds the group
n = t.start()
n:lua(pick)
n:open("t1")
n:lacks("sidebar", "Settled thread number 1", "the group is folded")
n:lua("CHOICE = nil")
list(n) n:keys("\\/")
t.equal(n:lua("return ui.state.id"), "t1", "cancelling changes nothing")
n:lacks("sidebar", "Settled thread number 1", "and leaves the group folded")
n:lua("CHOICE = " .. index(n, "s1"))
list(n) n:keys("\\/")
t.equal(n:lua("return ui.state.id"), "s1", "a settled thread opens")
n:has("sidebar", "Settled thread number 1", "and its group unfolds")
n:stop()

-- One that disappeared before it was chosen
n = t.start()
n:lua(pick)
n:open("t1")
n:lua("CHOICE = 2 BEFORE = function() api.remove(PICKED.ids[2]) end")
list(n) n:keys("\\/")
t.equal(n:lua("return ui.state.id"), "t1", "nothing opens")
t.equal(n:lua("return ERRORS"), { "neotea: That thread is gone." }, "and it says so")
n:stop()

-- Titles from the server
n = t.start()
n:lua(pick)
n:lua("api.thread('t2').title = 'Evil\\27[31m\\nline\\0two\\r'")
n:open("t1")
n:lua("CHOICE = 1")
list(n) n:keys("\\/")
for _, item in ipairs(n:lua("return PICKED.items")) do
  t.check(not item:find("[%c]"), "no control characters in a line: " .. vim.inspect(item))
end
n:stop()

-- Several machines: every machine's threads, the machine named, and a filter that hides the choice
n = t.start(160, 60, "api.several()")
n:lua(pick)
n:open("t1")
n:lua("CHOICE = 3 ui.state.machines = { devbox = true }")
list(n) n:keys("\\/")
t.check(n:lua("return PICKED.items[1]"):find("Fix the grocery list import  ·  recipes  ·  laptop  ·  offline", 1, true),
  "with several machines the line names the machine: " .. n:lua("return PICKED.items[1]"))
t.check(vim.tbl_contains(n:lua("return PICKED.ids"), "laptop/t1"), "with a filter on, the other machine's threads are offered")
local items = n:lua("return PICKED.items")
t.check(vim.tbl_contains(items, "Ship the nightly backup  ·  recipes  ·  laptop  ·  offline"), "an offline machine's thread shows its state, not Needs you")
n:lua("api.set_connection('online', nil, 'laptop') PICKED = nil")
list(n) n:keys("\\/")
t.check(vim.tbl_contains(n:lua("return PICKED.items"), "Ship the nightly backup  ·  recipes  ·  laptop  ·  Needs you"), "online, it says Needs you")
n:lua("CHOICE = " .. index(n, "laptop/t1"))
list(n) n:keys("\\/")
t.equal(n:lua("return { ui.state.id, next(ui.state.machines) == nil }"), { "laptop/t1", true }, "choosing one the filter hides shows all machines")
n:lua("ui.state.machines, ui.state.projects = { devbox = true }, { ['laptop/p2'] = true } ui.show('t1')")
n:lua("CHOICE = " .. index(n, "laptop/t1"))
list(n) n:keys("\\/")
t.equal(n:lua("return ui.state.id"), "laptop/t1", "it opens")
t.check(vim.tbl_contains(n:lua("return vim.tbl_map(function(t) return t.id end, screen.threads(ui.state))"), "laptop/t1"),
  "and is in the list, whatever project was chosen on its machine")
n:stop()

-- The command opens neotea first
n = t.start()
n:lua(pick)
n:lua("CHOICE = 1 vim.opt.rtp:prepend(vim.uv.cwd()) vim.cmd.source('plugin/neotea.lua') vim.cmd('NeoteaFind')")
n:settle(600)
t.equal(n:lua("return { ui.state ~= nil, PICKED ~= nil }"), { true, true }, ":NeoteaFind opens neotea and asks")
n:stop()
t.finish()
