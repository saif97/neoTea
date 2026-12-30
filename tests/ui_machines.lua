-- Several machines: devbox is online, the laptop is offline and the desktop is not paired.
local t = dofile("tests/ui_helper.lua")
local start = "api.several()"
local pick = [[
  vim.ui.select = function(items, opts, cb)
    PICKED = { prompt = opts.prompt, items = vim.tbl_map(opts.format_item, items) }
    cb(items[CHOICE])
  end
]]

-- The highlight groups that cover `text` in a window's buffer.
local function groups(n, name, text)
  return n:lua([[
    local name, text = ...
    local buf = ui.state.buf[name]
    for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
      local from = line:find(text, 1, true)
      if from then
        local out = {}
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, { i - 1, 0 }, { i - 1, -1 }, { details = true })) do
          if m[3] < from and m[4].end_col >= from and m[4].hl_group then out[#out + 1] = m[4].hl_group end
        end
        return out
      end
    end
  ]], name, text)
end
-- The row of the sidebar above the one that has `text`, which is where a thread says what it is doing.
local function above(n, text)
  return n:lua([[
    local lines = vim.api.nvim_buf_get_lines(ui.state.buf.sidebar, 0, -1, false)
    for i, line in ipairs(lines) do if line:find(..., 1, true) then return lines[i - 1] end end
  ]], text)
end
local function winbar(n) return n:lua("return vim.wo[ui.state.win.conversation].winbar"):gsub("%%#%w+#", "") end

-- Threads of all machines in one list, each with its machine, newest first
local n = t.start(160, 60, start)
n:open("t1")
n:has("sidebar", "All machines", "the top says all machines are shown")
n:has("sidebar", "Fix the grocery list import", "a laptop thread")
n:has("sidebar", "Keep recipes readable when offline", "a devbox thread")
local text = n:text("sidebar")
t.check(text:find("Fix the grocery", 1, true) < text:find("Keep recipes readable", 1, true), "newest first, across machines")
t.check(text:find("▤ laptop", 1, true) and text:find("▤ devbox", 1, true), "each thread names its machine")
n:stop()

-- One machine or all
n = t.start(160, 60, start)
n:open("t1")
n:lua(pick)
n:lua("CHOICE = 3")
n:keys("gm")
t.equal(n:lua("return PICKED"), { prompt = "Show threads from", items = { "● All machines", "  devbox", "  laptop  (offline)", "  desktop  (not paired)" } },
  "the user's picker gets all machines, and marks the one shown")
n:lua("CHOICE = 2")
n:keys("gm")
n:lua("CHOICE = 3")
n:keys("gm")
t.equal(n:lua("return PICKED.items[2]"), "● devbox", "the mark follows the choice")
n:has("sidebar", "▤  laptop", "the top says which machine is shown")
n:has("sidebar", "Fix the grocery list import", "its threads show")
n:lacks("sidebar", "Keep recipes readable when offline", "the others do not")
n:lua("api.emit('threads')")
n:settle()
n:lacks("sidebar", "Keep recipes readable when offline", "the choice holds when the list changes")
n:lua("ui.show('laptop/t1')")
n:keys("]")
t.equal(n:lua("return ui.state.id"), "laptop/t3", "the next thread is on the same machine")
n:lua("CHOICE = 2")
n:keys("gm")
n:has("sidebar", "▤  devbox", "another machine")
n:lacks("sidebar", "Fix the grocery list import", "and only its threads")
n:lua("CHOICE = nil")
n:keys("gm")
n:has("sidebar", "▤  devbox", "leaving the picker changes nothing")
n:lua("CHOICE = 1")
n:keys("gm")
n:has("sidebar", "Fix the grocery list import", "all machines again")
n:lua("CHOICE = 3")
n:keys("gm")
n:lua("ui.close()")
n:open("t1")
n:has("sidebar", "All machines", "closing neotea forgets the choice")
n:lua("api.set_connection('offline', 'gone')")
n:stop()

-- With one machine there is nothing to choose
n = t.start()
n:lua(pick)
n:open("t1")
n:keys("gm")
t.equal(n:lua("return PICKED == nil"), true, "no picker")
n:lacks("sidebar", "All machines", "and no row for it")
local help = "return table.concat(vim.api.nvim_buf_get_lines(ui.state.popup.buf, 0, -1, false), '\\n')"
n:keys("?")
t.check(not n:lua(help):find("one machine, or of all", 1, true), "and no key in the help")
n:stop()
n = t.start(160, 60, start)
n:lua(pick)
n:open("t1")
n:keys("?")
t.check(n:lua(help):find("one machine, or of all", 1, true), "but with several, the help has it")
n:keys("q")
n:lua("CHOICE = 3")
n:click("sidebar", "All machines")
t.equal(n:lua("return PICKED ~= nil"), true, "a click on the row opens the picker too")
n:stop()

-- Machines that are not online
n = t.start(160, 60, start)
n:open("t1")
n:has("sidebar", "laptop", "the offline machine is listed")
n:has("sidebar", "offline", "with its state")
n:has("sidebar", "Connection refused", "and why")
n:has("sidebar", "not paired", "the unpaired one is listed")
n:has("sidebar", ":NeoteaPair desktop", "with the command that pairs it")
t.check(winbar(n):find("laptop offline", 1, true) and winbar(n):find("desktop not paired", 1, true),
  "the title row says so while a devbox thread is open, even with the thread list hidden: " .. winbar(n))
n:lua("api.set_connection('connecting', nil, 'laptop')")
n:settle()
n:has("sidebar", "connecting", "a machine that is connecting")
n:lacks("sidebar", "Connection refused", "has no reason yet")
n:lua("api.set_connection('unpaired', 'The pairing has expired or was revoked', 'laptop')")
n:settle()
n:has("sidebar", ":NeoteaPair laptop", "a pairing that ran out shows the command too")
n:lua("api.set_connection('online', nil, 'laptop') api.set_connection('online', nil, 'desktop')")
n:settle()
n:lacks("sidebar", "NeoteaPair", "nothing is listed once all are online")
n:lacks("sidebar", "not paired", "not even as a word")
t.check(not winbar(n):find("laptop offline", 1, true), "nor in the title row")
n:stop()

-- Entering the tab asks the api to look for pairings made elsewhere
n = t.start(160, 60, start)
n:open("t1")
local before = #n:calls("refresh")
n:lua("vim.cmd('tabprevious')")
n:settle(100)
n:lua("vim.cmd('tabnext')")
n:settle(100)
t.check(#n:calls("refresh") > before, "the tab was entered again")
n:stop()

-- A machine goes offline while its thread is open and a draft is typed
n = t.start(200, 60, start)
n:lua("api.set_connection('online', nil, 'laptop')")
n:open("laptop/t1")
t.check(above(n, "Fix the grocery list import"):find("Working", 1, true), "the laptop's thread is working: " .. above(n, "Fix the grocery list import"))
n:has("composer", "■", "with a stop button")
n:lua("api.set_connection('offline', 'Connection refused', 'laptop')")
n:settle(300)
n:lacks("composer", "■", "which is gone while it is offline")
n:lua("api.set_connection('online', nil, 'laptop')")
n:settle(300)
n:keys("i", "my draft")
n:settle()
n:lua("api.set_connection('offline', 'Connection refused', 'laptop')")
n:settle(300)
t.check(not above(n, "Fix the grocery list import"):find("Working", 1, true), "offline, its thread no longer claims to work")
t.check(vim.tbl_contains(groups(n, "sidebar", "Fix the grocery list import"), "NeoteaDim"), "and is dimmed")
t.check(not n:text("conversation"):find("Working", 1, true), "the conversation does not claim it either")
t.check(winbar(n):find("laptop offline", 1, true), "the title row says the machine is offline: " .. winbar(n))
n:has("card", "offline", "and so does the card")
local tick = "return vim.api.nvim_buf_get_changedtick(ui.state.buf.input)"
local before = n:lua(tick)
n:keys("<CR>")
t.equal({ n:text("input"), n:calls("send"), n:lua(tick) == before }, { "my draft", {}, true }, "sending keeps the draft, and does not touch it")
t.equal(n:lua("return ERRORS"), { "neotea: laptop is offline" }, "and says the machine is offline")
n:lua("ERRORS = {}")
n:keys("<C-c>")
t.equal({ n:calls("stop"), n:lua("return ERRORS") }, { {}, { "neotea: laptop is offline" } }, "so does stopping")
n:keys("<Esc>", "<Esc>")
n:lua("ERRORS = {} ui.show('laptop/t3')")
n:settle(550)
n:keys("a")
n:settle(450)
n:keys("a")
t.equal({ n:calls("respond"), n:lua("return ERRORS")[1] }, { {}, "neotea: laptop is offline" }, "and approving")
n:has("conversation", "make deploy-backup", "the request stays")
n:lua("api.set_connection('online', nil, 'laptop')")
n:lua("ui.show('laptop/t1')")
n:settle(300)
t.equal(n:text("input"), "my draft", "the draft is still there")
t.check(above(n, "Fix the grocery list import"):find("Working", 1, true), "when the machine is back, the thread works again")
n:keys("i", "<CR>")
t.equal(n:calls("send"), { { "laptop/t1", "my draft" } }, "and the draft goes out")
n:stop()

-- The card shows this computer's CPU, memory and disk only for threads on it
n = t.start(200, 60, start)
n:lua("api.set_connection('online', nil, 'laptop')")
n:open("t1")
n:has("card", "Memory", "a devbox thread: the load of devbox")
n:lua("ui.show('laptop/t1')")
n:settle(300)
n:has("card", "laptop", "the laptop's card")
n:has("card", "Memory", "shows the load too")
local asked = n:calls("machine")
t.equal(asked[#asked], { "laptop/t1" }, "which the laptop was asked for")
n:lua("api.set_connection('offline', nil, 'laptop') ui.state.details.asked = {} redraw()")
n:settle(300)
n:lacks("card", "Memory", "and none once it is offline")
n:stop()

-- A new thread on the right machine
n = t.start(200, 60, start)
n:lua("api.set_connection('online', nil, 'laptop')")
n:lua(pick)
n:open("t5")
n:lua("CHOICE = 1")
n:keys("gn")
t.equal(n:lua("return PICKED"), { prompt = "New thread in", items = { "photo-album (devbox)", "recipes (devbox)", "trail-maps (devbox)",
  "Harbor (devbox)", "recipes (laptop)", "notes (laptop)" } }, "projects are labelled with their machine, the open one first")
t.equal(n:lua("return ui.state.id"), "new:p4", "a thread in the first")
n:keys("<Esc>")
n:lua("CHOICE = 5")
n:keys("gn")
t.equal(n:lua("return ui.state.id"), "new:laptop/p1", "a thread in the laptop's recipes")
n:has("conversation", "New thread in recipes", "named by the project")
n:has("card", "laptop", "and the card names the machine")
t.check(winbar(n):find("laptop", 1, true), "and so does the title row")
n:keys("build it", "<CR>")
n:settle(100)
t.equal(n:calls("create"), { { { project_id = "laptop/p1", text = "build it" } } }, "the thread is created on the laptop")
n:settle(400)
t.equal(n:lua("return api.thread(ui.state.id).environment"), "laptop", "and it is there")
n:stop()

-- Only the shown machine's projects, and none of a machine that is not online
n = t.start(160, 60, start)
n:lua(pick)
n:open("t1")
n:lua("CHOICE = 3 ui.state.machine = 'laptop'")
n:keys("gn")
t.equal(n:lua("return PICKED == nil"), true, "the laptop is offline, so there is nothing to offer")
t.equal(n:lua("return ERRORS"), { "neotea: laptop is offline" }, "and it says why")
n:lua("api.set_connection('online', nil, 'laptop') ERRORS = {} CHOICE = 2")
n:keys("gn")
n:keys("<Esc>", "<Esc>")
t.equal(n:lua("return PICKED.items"), { "recipes (laptop)", "notes (laptop)" }, "when it is online, its projects only")
n:lua("ui.state.machine = nil api.set_connection('offline', 'gone', 'laptop') PICKED = nil CHOICE = 1")
n:keys("gn")
t.equal(n:lua("return PICKED.items"), { "recipes (devbox)", "trail-maps (devbox)", "Harbor (devbox)", "photo-album (devbox)" },
  "with all shown, an offline machine's projects are left out")
n:stop()
t.finish()
