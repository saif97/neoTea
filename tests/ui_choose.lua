-- Choosing the model, the effort and the permission mode, by key and by click, with the user's own picker.
local t = dofile("tests/ui_helper.lua")

-- A picker that takes the item with `WANT` in its text at once, or holds the question until `release`.
local function start(first)
  local n = t.start(160, 50, first)
  n:lua([[
    SEEN, MSGS, WANT, HOLD, HELD = {}, {}, nil, false, nil
    vim.notify = function(message) MSGS[#MSGS + 1] = message end
    vim.ui.select = function(items, opts, cb)
      SEEN[#SEEN + 1] = { prompt = opts.prompt, items = vim.tbl_map(opts.format_item, items) }
      if HOLD then HELD = { items = items, opts = opts, cb = cb } return end
      for _, item in ipairs(items) do
        if WANT and opts.format_item(item):find(WANT, 1, true) then return cb(item) end
      end
      if WANT then error("nothing like " .. WANT .. " in " .. vim.inspect(SEEN[#SEEN].items)) end
    end
  ]])
  return n
end
local function seen(n) return n:lua("return SEEN[#SEEN]") end
local function messages(n) return n:lua("return MSGS") end
local function composer(n) return n:text("composer") end
local function chose(n) return n:calls("choose") end
local function release(n, text)
  n:lua([[
    local text = ...
    local held = HELD
    HELD = nil
    for _, item in ipairs(held.items) do
      if held.opts.format_item(item):find(text, 1, true) then return held.cb(item) end
    end
  ]], text)
  n:settle(60)
end
local function press(n, keys, want)
  n:lua("WANT = ...", want)
  n:keys(keys)
  n:settle()
end

---------------------------------------------------------------- an open thread
local n = start()
n:open("t1")
n:has("composer", "Opus 5.6")
n:has("composer", "Supervised")
press(n, "\\m")
t.equal(seen(n), { prompt = "Model", items = { "● Claude  Claude Opus 5.6", "  Claude  Claude Haiku 4.5", "  Codex  GPT-6 Codex" } },
  "go offers the models, and marks the one in use")
press(n, "\\m", "Haiku")
t.equal(chose(n), { { "t1", "model", "haiku" } }, "the pick goes to the open thread")
n:has("composer", "Haiku 4.5", "the message box shows the new model")
n:has("composer", "Supervised", "and still the same mode")

press(n, "\\e")
t.equal(messages(n), { "neotea: This model has no effort levels." }, "a model without levels says so")
press(n, "\\m", "Opus")
press(n, "\\e", "High")
t.equal(seen(n), { prompt = "Effort", items = { "  Low", "  Medium", "  High" } }, "ge offers the levels the model has, none in use")
t.equal(chose(n)[#chose(n)], { "t1", "effort", "high" }, "and sets the one picked")
press(n, "\\e")
t.equal(seen(n).items[3], "● High", "which then shows as the one in use")

press(n, "\\p", "Auto accept")
t.equal(seen(n), { prompt = "Permission mode", items = { "● Supervised — Asks before commands and file changes",
  "  Auto accept edits — Approves edits, asks before other actions",
  "  Auto — Supported providers approve routine actions, others still ask",
  "  ⚠ Full access — Runs commands and edits files without asking you" } },
  "the modes: the safest first, and full access says what it does")
t.equal(chose(n)[#chose(n)], { "t1", "mode", "auto-accept-edits" }, "the picker sets the mode")
n:has("composer", "Auto accept edits")
t.equal(#chose(n), 4, "one call for each choice")
n:stop()

-- Full access is only ever chosen: never first, never picked for you, never changed by anything else.
n = start()
n:lua("api.thread('t1').mode = 'Full access'")
n:open("t1")
press(n, "\\p")
t.equal(seen(n).items[1], "  Supervised — Asks before commands and file changes", "the first is still the safest")
t.check(seen(n).items[4]:find("● ⚠ Full access", 1, true), "and the mode in use is marked")
t.equal(chose(n), {}, "opening the picker changes nothing")
press(n, "\\m", "Haiku")
press(n, "\\m", "Opus")
press(n, "\\e", "Low")
t.equal(vim.tbl_map(function(c) return c[2] end, chose(n)), { "model", "model", "effort" }, "models and efforts send no mode")
t.equal(n:lua("return api.thread('t1').mode"), "Full access", "and the mode is as it was")
n:stop()

-- Clicking a value opens the same picker.
n = start()
n:open("t1")
for _, case in ipairs({ { "Opus 5.6", "Model" }, { "▂▄", "Effort" }, { "Supervised", "Permission mode" } }) do
  n:lua("SEEN = {}")
  n:click("composer", case[1])
  n:settle()
  t.equal(n:lua("return SEEN[1] and SEEN[1].prompt"), case[2], "clicking " .. case[1])
end
n:stop()

---------------------------------------------------------------- it is for the thread that was open
-- The picker is open and you move to another thread: the answer is not sent to it.
n = start()
n:open("t1")
n:lua("HOLD = true")
n:keys("\\p")
n:settle()
n:keys("]t")
n:settle()
t.check(n:lua("return ui.state.id") ~= "t1", "moved to another thread")
release(n, "Full access")
t.equal(chose(n), {}, "nothing was sent")
t.equal(messages(n), { "neotea: The thread changed, so nothing was changed." }, "and it says so")
n:stop()

-- The same ids on another machine are another thread.
n = start("api.several() api.set_connection('online', nil, 'laptop')")
n:open("t1")
n:lua("HOLD = true")
n:keys("\\m")
n:settle()
n:lua("ui.show('laptop/t1')")
n:settle(300)
release(n, "GPT")
t.equal(chose(n), {}, "a choice made on devbox does not reach the laptop")
t.equal(messages(n), { "neotea: The thread changed, so nothing was changed." }, "and it says so")
-- A thread on a machine that is not online cannot be changed at all.
n:lua("MSGS, HOLD, WANT = {}, false, 'GPT' api.set_connection('offline', 'gone', 'laptop')")
n:keys("\\m")
n:settle()
t.equal({ chose(n), messages(n) }, { {}, { "neotea: laptop is offline" } }, "an offline machine says so")
n:stop()

-- The thread goes away while the picker is open.
n = start()
n:open("t1")
n:lua("HOLD = true")
n:keys("\\p")
n:settle()
n:lua("api.remove('t1')")
n:settle()
release(n, "Auto")
t.equal(chose(n), {}, "a thread that is gone gets nothing")
n:stop()

-- A failed change is reported, and the key works again.
n = start()
n:open("t1")
n:lua("api.fail.choose = 'The server said no'")
press(n, "\\m", "Haiku")
t.equal(messages(n), { "neotea: The server said no" }, "an error is shown")
n:has("composer", "Opus 5.6", "and nothing changes on screen")
n:lua("api.fail.choose = nil")
press(n, "\\m", "Haiku")
t.equal(#chose(n), 2, "and it can be tried again")
n:stop()

-- One request at a time: pressing again while the options are on their way does nothing.
n = start()
n:open("t1")
n:lua("api.slow.options = 300")
n:keys("\\m", "\\m")
n:settle(500)
t.equal(#n:calls("options"), 1, "one request")
n:stop()

---------------------------------------------------------------- a new thread
local function new_thread()
  local m = start()
  m:open("t1")
  m:lua("WANT = 'recipes'")
  m:keys("\\n")
  m:lua("WANT = nil")
  m:settle()
  m:keys("<Esc>")
  return m
end
n = new_thread()
t.equal(n:lua("return ui.state.id"), "new:p1", "a new thread in recipes")
t.check(not composer(n):find("Opus", 1, true), "it shows no model before one is chosen, as before")
press(n, "\\m", "GPT")
t.equal(seen(n).items, { "  Claude  Claude Opus 5.6", "  Claude  Claude Haiku 4.5", "  Codex  GPT-6 Codex" }, "nothing is marked in a draft")
n:has("composer", "GPT-6 Codex", "the draft shows what was chosen")
t.equal(chose(n), {}, "and nothing is sent to a thread that does not exist")
press(n, "\\p", "Full access")
n:has("composer", "Full access")
press(n, "\\e", "Extra High")
t.equal(seen(n).items, { "  Low", "  Medium", "  High", "  Extra High" }, "the levels of the chosen model")
n:keys("i", "build it", "<CR>")
n:settle(100)
t.equal(n:calls("create"), { { { project_id = "p1", text = "build it", model = "gpt", effort = "xhigh", mode = "full-access" } } },
  "create gets what was chosen")
n:settle(400)
t.equal(n:lua("local t = api.thread(ui.state.id) return { t.model, t.effort, t.mode }"), { "GPT-6 Codex", "xhigh", "Full access" },
  "and the thread has it")
n:stop()

-- Only what was chosen is sent. A model alone sends no mode, and no choice sends nothing extra.
n = new_thread()
press(n, "\\m", "Haiku")
n:keys("i", "one", "<CR>")
n:settle(100)
t.equal(n:calls("create"), { { { project_id = "p1", text = "one", model = "haiku" } } }, "a model alone")
n:stop()
n = new_thread()
n:keys("i", "two", "<CR>")
n:settle(100)
t.equal(n:calls("create"), { { { project_id = "p1", text = "two" } } }, "no choice, as before")
n:stop()

-- The choice stays with its draft, and a failed create keeps it.
n = new_thread()
press(n, "\\p", "Supervised")
n:lua("api.fail.create = 'Nope'")
n:keys("i", "three", "<CR>")
n:settle(100)
n:has("composer", "Supervised", "a failed create keeps the choice")
n:lua("api.fail.create = nil ui.show('t2')")
n:settle()
n:has("composer", "Opus 5.6", "another thread shows its own values")
n:lua("ui.show('new:p1')")
n:settle()
n:has("composer", "Supervised", "the draft has its choice when you come back")
n:keys("i", "<CR>")
n:settle(100)
t.equal(n:calls("create")[1], { { project_id = "p1", text = "three", mode = "approval-required" } }, "and sends it")
n:stop()

-- An effort chosen before a model pins T3's default model, so it means what the picker showed.
n = new_thread()
press(n, "\\e", "High")
t.equal(seen(n).items, { "  Low", "  Medium", "  High" }, "the levels of the default model")
n:has("composer", "Opus 5.6")
n:keys("i", "four", "<CR>")
n:settle(100)
t.equal(n:calls("create")[1], { { project_id = "p1", text = "four", model = "opus", effort = "high" } }, "create pins it")
n:stop()
n = new_thread()
press(n, "\\e", "High")
press(n, "\\m", "Haiku")
n:keys("i", "five", "<CR>")
n:settle(100)
t.equal(n:calls("create")[1], { { project_id = "p1", text = "five", model = "haiku" } }, "another model drops the effort")
n:stop()
t.finish()
