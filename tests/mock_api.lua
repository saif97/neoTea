-- The whole of lua/neotea/api.lua with fake data. Load it with:
--   package.loaded["neotea.api"] = dofile("tests/mock_api.lua")
-- Tests read `calls`, set `fail[name] = "message"` or `slow[name] = ms`, and call emit() and stream().
-- Like the real one: entries load a moment after watch() and unload when it moves on, threads() is a fresh sorted
-- list, a created thread shows up after its callback, and calls fail at once while their machine is offline.
-- It has one machine, "devbox". several() adds two more: "laptop" (offline) and "desktop" (not paired). The
-- laptop has the same request, entry and step ids as devbox, and a project of the same name.
local M = { calls = {}, fail = {}, slow = {}, watched = nil, delay = 20, step_details = {} }
local listeners = {}
local environments = { { id = "devbox", name = "devbox", status = "online" } }
local state = environments[1]
local more = {
  { id = "laptop", name = "laptop", url = "http://laptop.example.ts.net:3773", status = "offline", message = "Connection refused" },
  { id = "desktop", name = "desktop", url = "http://desktop.example.ts.net:3773", status = "unpaired",
    message = "Not paired. Run t3 pair on that machine, then :NeoteaPair here" },
}
local now = os.time()

local projects = {
  { id = "p1", title = "recipes", root = "/home/dev/recipes" },
  { id = "p2", title = "trail-maps", root = "/home/dev/trail-maps" },
  { id = "p3", title = "Harbor", root = "/home/dev/harbor" },
  { id = "p4", title = "photo-album", root = "/home/dev/photo-album" },
}
for _, p in ipairs(projects) do p.environment, p.host = "devbox", "devbox" end
local threads, stored = {}, {}

local function thread(id, project, title, fields)
  local t = vim.tbl_extend("force", {
    id = id, project_id = projects[project].id, project = projects[project].title, title = title,
    branch = "main", worktree = false, environment = projects[project].environment, host = projects[project].host, status = "idle", settled = false, activity_at = now - 86400 * (#threads - 1),
    provider = "claude", model = "Opus 5.6", effort = "medium", mode = "Supervised", loaded = false, has_earlier = false, entries = {},
  }, fields or {})
  threads[#threads + 1] = t
  stored[id] = { entries = t.entries, context = t.context, has_earlier = t.has_earlier }
  t.entries, t.context, t.has_earlier = {}, nil, false
  return t
end

thread("t1", 1, "Keep recipes readable when offline", {
  activity_at = now - 180, context = { used = 84000, max = 1000000 }, changes = { added = 148, removed = 36 }, entries = {
    { kind = "user", id = "t1u", text = "recipes go blank when i lose signal. can we keep them around?", at = now - 300, attachments = {} },
    { kind = "work", id = "t1w", running = false, seconds = 48, steps = {
      { kind = "read", label = "Read src/recipes/page.ts", status = "completed" },
      { kind = "read", label = "Read src/recipes/api.ts", status = "completed", detail = "export function load(id) {\n  return get(id)\n}" },
      { kind = "text", label = "The page **always waits** for the network. Next, a cache.", status = "completed", detail = "" },
      { kind = "command", label = "git log --oneline -1", status = "completed", detail = "\27[32m a1b2c3d\27[0m Add search" },
      { kind = "command", label = "npm test", status = "failed", detail = "1 test failed: shows a saved recipe" },
      { kind = "edit", label = "Edited src/recipes/store.ts", status = "completed", diff = "@@ -1,2 +1,2 @@\n const saved = open()\n-export {}\n+export { saved }" },
      { kind = "thinking", label = "Thinking", status = "completed", detail = "Pictures can come later." },
      { kind = "search", label = "Searched for load(", status = "completed" },
      { kind = "tool", label = "browser: open page", status = "completed" },
    } },
    { kind = "assistant", id = "t1a", streaming = false, at = now - 180, text = [[
**Recipes now open without a connection.** A saved copy shows right away, then updates once you're back online:

- **Saved on the device.** The last 200 recipes you opened stay in a small local store, so opening one never waits for the network.
- **Clearly marked.** The page says when a copy is older than a day, and offers to refresh it.

The store lives in `src/recipes/store.ts`, so the page only asks for a recipe and doesn't care where it comes from.

```diff
 export async function open(id) {
-  return show(await fetchRecipe(id))
+  const saved = await store.get(id)
+  if (saved) show(saved)
+  return show(await store.refresh(id))
 }
```

## What happens when you open a recipe

1. **Show:** draw the saved copy, if there is one.
2. **Fetch:** ask the server for a newer one.
3. **Replace:** swap it in without moving the page.

All 42 tests pass. Pictures still need a connection. Should I save those too?]] },
  },
})

thread("t2", 2, "https://example.com/gpx add an elevation chart", {
  status = "done", activity_at = now - 3600, changes = { added = 412, removed = 58 }, context = { used = 210000, max = 1000000 }, entries = {
    { kind = "user", id = "t2u", at = now - 4000, attachments = { { id = "shot", name = "screenshot.png", size = 123456, kind = "image" }, { name = "notes.txt", size = 2048, kind = "file" } },
      text = "https://example.com/gpx add an elevation chart to each trail, so i can see where the climbs are" },
    { kind = "work", id = "t2w", running = false, seconds = 362, steps = {
      { kind = "tool", label = "Fetched example.com/gpx", status = "completed" },
      { kind = "edit", label = "Wrote src/trails/ElevationChart.tsx", status = "completed" },
      { kind = "command", label = "pnpm test --run", status = "completed", detail = "", deferred = true },
      { kind = "edit", label = "Edited src/trails/index.ts", status = "completed", deferred = true },
    } },
    { kind = "assistant", id = "t2a", streaming = false, at = now - 3600, text = [[
Every trail now has an elevation chart. Move along it to see the same spot on the map.

```diff
 export function elevation(points) {
-  return points.map((p) => p.height)
+  if (points.length < 2) return { error: "not enough points" }
+  return smooth(points.map((p) => p.height))
 }
```

All 24 tests pass.]] },
  },
})

local approval = { kind = "approval", id = "t3q", request_id = "r1", title = "Claude wants to run a command",
  detail = "go test ./internal/... -run TestServiceTimeout", command = true, pending = true }
thread("t3", 3, "Let each service set its own timeout", {
  status = "needs", activity_at = now - 82800, host = "buildbox", branch = "service-timeouts", worktree = true, pr = 57,
  changes = { added = 96, removed = 14 }, context = { used = 52000, max = 1000000 }, entries = {
    { kind = "user", id = "t3u", text = "let me set a timeout for each service", at = now - 83000, attachments = {} },
    { kind = "work", id = "t3w", running = false, seconds = 160, steps = {
      { kind = "edit", label = "Edited internal/config/service.go", status = "completed" },
      { kind = "edit", label = "Edited internal/proxy/dial.go", status = "completed" },
      { kind = "edit", label = "Edited docs/config.md", status = "completed" },
    } },
    { kind = "assistant", id = "t3a", streaming = false, at = 0,
      text = "Each service now takes a `timeout` setting, which falls back to the global default. I'd like to run the tests before pushing." },
    approval,
  },
})

thread("t4", 1, "Choose how updates reach the app", { status = "needs", provider = "codex", model = "GPT-6 Codex", effort = "xhigh", entries = {
  { kind = "user", id = "t4u", text = "plan the live updates", at = now - 500, attachments = {} },
  { kind = "question", id = "t4q", request_id = "r2", pending = true, questions = {
    { id = "transport", header = "Transport", text = "Which **transport** should we use?", multiple = false, options = {
      { label = "WebSocket", description = "Instant, but one more thing to keep running", value = "websocket-value" }, { label = "Polling", description = "Simple, but a little behind", value = "polling-value" } } },
    { id = "checks", header = "Checks", text = "Which checks should run?", multiple = true, options = {
      { label = "Unit", description = "", value = "unit-value" }, { label = "UI", description = "", value = "ui-value" }, { label = "Lint", description = "", value = "lint-value" } } },
  } },
} })

thread("t5", 4, "Pick a colour for the header", { status = "needs", entries = {
  { kind = "question", id = "t5q", request_id = "r3", pending = true, questions = {
    { id = "colour", header = "", text = "Which colour?", multiple = false, options = { { label = "Green", description = "", value = "green-value" }, { label = "Blue", description = "", value = "blue-value" } } },
  } },
} })

thread("t6", 4, "Deploy the gallery", { status = "failed", effort = "low", entries = {
  { kind = "user", id = "t6u", text = "deploy it", at = now - 90000, attachments = {} },
  { kind = "note", id = "t6n", text = "Context compacted (189K → 9.8K)" },
  { kind = "error", id = "t6e", title = "Provider error", text = "The model is overloaded. Try again in a minute." },
  { kind = "note", id = "t6s", text = "Stopped" },
  { kind = "approval", id = "t6q", request_id = "r0", title = "Claude wants to run a command", notes = "Reason: Clean\\tbuild",
    escapes = { notes = { { 14, 15 } } }, detail = "rm -rf dist", command = true, pending = false, outcome = "declined" },
} })

M.markdown = [[
# Heading one
Text with **bold `code` inside**, *italic*, ~~struck~~, snake_case_name and `a | b`.
A soft break joins this line.

### Links
See [the docs](https://neovim.io/doc) or https://example.com/a/very/long/path/that/does/not/fit/on/one/line/at/all/because/it/keeps/going/and/going?with=query&and=more.
A [local file](/etc/hosts:3) is not a link you can open.

- one
  - nested **two**
    - nested three with enough words in it to wrap onto a second line when the window is narrow
  - back to two

    ```lua
    local x = "code in a list" -- comment
    ```
- [ ] open task
- [x] done task
1. first
2. second
10. tenth

> A quote that says something.
>
> - with a list

| Name | What it does | Size |
|:-----|--------------|-----:|
| `draw.lua` | Writes rows to a buffer and keeps the cursor and scroll position on the rows they were on | 300 |
| `keys.lua` | Maps keys | 80 |

---

```lua
local function add(a, b)
  return a + b -- the sum of two numbers, in a comment long enough that it cannot fit on a single line of the conversation at any size
end
```

```
no language: 日本語のテキスト and Ünïcödé
```

日本語の長い文章は単語の間に空白がないので、どこでも折り返せる必要があります。日本語の長い文章は単語の間に空白がないので、どこでも折り返せる必要があります。

Averyveryverylongwordwithoutanyspacesinitatallthatkeepsgoingandgoinguntilitiswiderthantheconversationcolumnofanywindowsizewetest.]]
thread("t7", 1, "Write the style guide", { effort = "high", entries = {
  { kind = "user", id = "t7u", at = now - 700, attachments = {}, text = "show me `everything`\n```lua\nprint('typed')\n```" },
  { kind = "assistant", id = "t7a", streaming = false, at = now - 600, text = M.markdown },
} })

thread("t8", 1, "Test the importer", { status = "working", entries = {
  { kind = "user", id = "t8u", text = "write the tests", at = now - 60, attachments = {} },
  { kind = "work", id = "t8w", running = true, seconds = 12, steps = {
    { kind = "text", label = "I'll start with the drawing helper.", status = "completed", detail = "" },
    { kind = "read", label = "Read lua/draw.lua", status = "completed" },
    { kind = "command", label = "make test", status = "running" },
  } },
  { kind = "assistant", id = "t8a", text = "Two of the", streaming = true, at = now },
} })

threads[#threads - 2].branch = nil

---------------------------------------------------------------- the api
local function find(id)
  for i, t in ipairs(threads) do if t.id == id then return t, i end end
end

function M.emit(event, ...)
  for _, fn in ipairs(vim.tbl_values(listeners[event] or {})) do fn(...) end
end

-- Add the laptop and the desktop. Threads and projects of the laptop are copies of devbox ones with the same
-- entry, request and step ids, so that nothing may be told apart by those alone.
local function entries_of(id)
  local t = find(id)
  return vim.deepcopy(t.loaded and t.entries or stored[id].entries)
end

function M.several()
  if #environments > 1 then return end
  vim.list_extend(environments, more)
  local first = #projects + 1
  for i, p in ipairs({ { "laptop/p1", "recipes", "/home/me/recipes" }, { "laptop/p2", "notes", "/home/me/notes" } }) do
    projects[first + i - 1] = { id = p[1], title = p[2], root = p[3], environment = "laptop", host = "laptop" }
  end
  local function copy(from, id, project, title, fields)
    return thread(id, first + project - 1, title, vim.tbl_extend("force", { entries = entries_of(from) }, fields))
  end
  local t1 = copy("t1", "laptop/t1", 1, "Fix the grocery list import", { status = "working", activity_at = now - 30 })
  stored[t1.id].entries[1].text = "the grocery list import drops the last line"
  local t3 = copy("t3", "laptop/t3", 1, "Ship the nightly backup", { status = "needs", activity_at = now - 600 })
  stored[t3.id].entries[#stored[t3.id].entries].detail = "make deploy-backup"
  copy("t4", "laptop/t4", 2, "Choose how notes sync", { status = "needs", activity_at = now - 7200 })
  thread("laptop/n1", first + 1, "Tidy the notes folders", { activity_at = now - 90000 })
  M.emit("environments")
  M.emit("threads")
end

local long = {}
for i = 1, 100 do
  vim.list_extend(long, {
    { kind = "user", id = "l" .. i .. "u", text = "message " .. i, at = now - 9000, attachments = {} },
    { kind = "work", id = "l" .. i .. "w", running = false, seconds = i, steps = {
      { kind = "read", label = "Read file" .. i, status = "completed" }, { kind = "command", label = "make " .. i, status = "completed", detail = "ok" } } },
    { kind = "assistant", id = "l" .. i .. "a", streaming = false, at = now - 9000,
      text = "Reply " .. i .. " with **bold** and `code`.\n\n- one item that is fairly long\n- another\n\n```lua\nlocal n = " .. i .. "\nreturn n\n```" },
  })
end
thread("long", 2, "Speed up the trail search", { status = "working", has_earlier = true, entries = long })

for i = 1, 39 do
  thread("s" .. i, i % 4 + 1, "Settled thread number " .. i, { settled = true, activity_at = now - 86400 * i })
end

-- `id` is a machine, devbox when left out.
function M.set_connection(status, message, id)
  local env = state
  for _, e in ipairs(environments) do if e.id == id then env = e end end
  env.status, env.message = status, message
  M.emit("environments")
end

for _, t in ipairs(threads) do
  for _, e in ipairs(stored[t.id].entries) do
    for i, s in ipairs(e.steps or {}) do s.id = e.id .. "-step" .. i end
  end
end
M.step_details["t2w-step3"] = { detail = "Tests  24 passed (24)\nDone in 3.1s" }
M.step_details["t2w-step4"] = { diff = "@@ -1 +1 @@\n-old line\n+new line" }

-- The machine a thread or project is on.
local function env_of(id)
  local t = find(id)
  local on = t and t.environment
  for _, p in ipairs(projects) do if p.id == id then on = p.environment end end
  for _, e in ipairs(environments) do if e.id == (on or id) then return e end end
  return state
end

-- Record the call, then answer later: with fail[name], or whatever `work` returns. `on` is a thread or project id.
local function call(name, args, cb, work, on)
  local env = on and env_of(on) or state
  if env.status ~= "online" then return cb((env.url and env.name or "T3") .. " is offline") end
  M.calls[#M.calls + 1] = { name = name, args = args }
  vim.defer_fn(function()
    if M.fail[name] then return cb(M.fail[name]) end
    cb(nil, work and work())
  end, M.slow[name] or M.delay)
end

local function touch(t)
  M.emit("thread", t.id)
  M.emit("threads")
end

function M.start() M.calls[#M.calls + 1] = { name = "start" } end
function M.shutdown() listeners = {} end
function M.started() return true end
function M.refresh() M.calls[#M.calls + 1] = { name = "refresh", args = {} } end
function M.environments() return environments end
function M.reconnect(environment_id) M.calls[#M.calls + 1] = { name = "reconnect", args = { environment_id } } end
function M.forget(environment_id, cb)
  M.calls[#M.calls + 1] = { name = "forget", args = { environment_id } }
  cb()
end
function M.pair(environment_id, link, cb) call("pair", { environment_id, link }, cb) end
function M.threads()
  local list = vim.list_extend({}, threads)
  table.sort(list, function(a, b)
    if a.activity_at == b.activity_at then return a.id < b.id end
    return a.activity_at > b.activity_at
  end)
  return list
end
-- For tests: take a thread away, or put one in.
function M.remove(id)
  local t, i = find(id)
  table.remove(threads, i)
  M.emit("threads")
  return t
end
function M.projects() return projects end
function M.thread(id) return (find(id)) end

local function unload(id)
  local t = id and find(id)
  if not t or not t.loaded then return end
  stored[id] = { entries = t.entries, context = t.context, has_earlier = t.has_earlier }
  t.loaded, t.entries, t.context, t.has_earlier = false, {}, nil, false
end

local function load(id)
  vim.defer_fn(function()
    local t = find(id)
    if M.watched ~= id or not t or t.loaded then return end
    t.loaded, t.entries, t.context, t.has_earlier = true, stored[id].entries, stored[id].context, stored[id].has_earlier
    M.emit("thread", id)
  end, M.slow.watch or M.delay)
end

function M.watch(id)
  if M.watched == id then return end
  unload(M.watched)
  M.watched = id
  local t = id and find(id)
  if t and t.status == "done" then
    t.status = "idle"
    M.emit("threads")
  end
  if t then load(id) end
end

function M.step_detail(id, step_id, cb)
  call("step_detail", { id, step_id }, cb, function() return M.step_details[step_id] or {} end, id)
end

function M.on(event, fn)
  listeners[event] = listeners[event] or {}
  local key = {}
  listeners[event][key] = fn
  return function() listeners[event][key] = nil end
end

function M.load_earlier(id, cb)
  call("load_earlier", { id }, cb, function()
    local t = find(id)
    for i = 1, 10 do
      table.insert(t.entries, 1, { kind = "user", id = "early" .. i, text = "earlier " .. i, at = 0, attachments = {} })
    end
    t.has_earlier = false
    touch(t)
  end, id)
end

-- Add text to a streaming reply, starting one if needed.
function M.stream(id, text)
  local t = find(id)
  local last = t.entries[#t.entries]
  if not last or not last.streaming then
    last = { kind = "assistant", id = id .. "-live" .. #t.entries, text = "", streaming = true, at = os.time() }
    t.entries[#t.entries + 1] = last
  end
  last.text = last.text .. text
  M.emit("thread", id)
end

function M.finish(id)
  local t = find(id)
  t.status = "done"
  for _, e in ipairs(t.entries) do
    if e.streaming then e.streaming = false end
    if e.kind == "work" then e.running = false end
  end
  touch(t)
end

local reply = "This is a **pretend reply** streaming in, so you can judge how live text feels.\n\n- The view follows while you are at the bottom.\n- `Ctrl-c` stops it.\n\nNo agent ran."
local function run(t)
  t.status, t.activity_at = "working", os.time()
  touch(t)
  local words = vim.split(reply, " ", { plain = true })
  local function say(i)
    if t.status ~= "working" then return end
    if not words[i] then return M.finish(t.id) end
    M.stream(t.id, (i > 1 and " " or "") .. words[i])
    vim.defer_fn(function() say(i + 1) end, 35)
  end
  vim.defer_fn(function() say(1) end, 300)
end

local function add_user(t, text, attachments)
  t.entries[#t.entries + 1] = { kind = "user", id = t.id .. "-sent" .. #t.entries, text = text, at = os.time(),
    attachments = vim.tbl_map(function(a) return { id = a.id, name = a.name, size = a.size, kind = a.kind } end, attachments or {}) }
end

function M.send(id, text, cb, attachments)
  call("send", attachments and { id, text, attachments } or { id, text }, cb, function()
    local t = find(id)
    add_user(t, text, attachments)
    run(t)
  end, id)
end

function M.complete(id, choice, prefix, query, cb)
  call("complete", { id, choice, prefix, query }, cb, function()
    return { { word = prefix .. ({ ["@"] = "lua/main.lua", ["/"] = "compact", ["$"] = "review" })[prefix] } }
  end, id)
end

function M.queue(id, text, cb, attachments)
  call("queue", attachments and { id, text, attachments } or { id, text }, cb, function()
    local t = find(id)
    t.queue = { { id = "queued1", text = text, editable = true } }
    touch(t)
  end, id)
end

function M.queued(id, run, action, value, cb)
  call("queued", { id, run, action, value }, cb, function()
    local t = find(id)
    if action == "edit" then t.queue[1].text = value else t.queue = {} end
    touch(t)
  end, id)
end

function M.stop(id, cb)
  call("stop", { id }, cb, function()
    local t = find(id)
    M.finish(id)
    t.status = "idle"
    t.entries[#t.entries + 1] = { kind = "note", id = id .. "-stop" .. #t.entries, text = "Stopped" }
    touch(t)
  end, id)
end

-- The entries of a thread, also while it is not watched.
function M.entries(id)
  local t = find(id)
  return t.loaded and t.entries or stored[id].entries
end

local function settle_request(id, request_id, outcome)
  local t = find(id)
  for _, e in ipairs(M.entries(id)) do
    if e.request_id == request_id then e.pending, e.outcome = false, outcome end
  end
  if outcome == "declined" then
    t.status = "idle"
    touch(t)
  else
    run(t)
  end
end

function M.respond(id, request_id, decision, cb)
  call("respond", { id, request_id, decision }, cb, function() settle_request(id, request_id, decision == "accept" and "approved" or "declined") end, id)
end

function M.answer(id, request_id, answers, cb)
  call("answer", { id, request_id, answers }, cb, function() settle_request(id, request_id, "answered") end, id)
end

-- Three models on every machine. `efforts` is what a model really offers.
local levels = { { id = "low", name = "Low" }, { id = "medium", name = "Medium" }, { id = "high", name = "High" } }
local catalog = {
  { id = "opus", name = "Claude Opus 5.6", provider = "Claude", kind = "claude", short = "Opus 5.6", efforts = levels },
  { id = "haiku", name = "Claude Haiku 4.5", provider = "Claude", kind = "claude", short = "Haiku 4.5" },
  { id = "gpt", name = "GPT-6 Codex", provider = "Codex", kind = "codex", short = "GPT-6 Codex",
    efforts = vim.list_extend(vim.deepcopy(levels), { { id = "xhigh", name = "Extra High" } }) },
}
local modes = {
  { id = "approval-required", name = "Supervised", description = "Asks before commands and file changes" },
  { id = "auto-accept-edits", name = "Auto accept edits", description = "Approves edits, asks before other actions" },
  { id = "auto", name = "Auto", description = "Supported providers approve routine actions, others still ask" },
  { id = "full-access", name = "Full access", description = "Runs commands and edits files without asking you", unsafe = true },
}
local function model_of(short) for _, m in ipairs(catalog) do if m.short == short then return m end end end
local function item(m, current)
  return { id = m.id, name = m.name, provider = m.provider, kind = m.kind, short = m.short, current = current }
end
local function with_effort(m, effort)
  for _, level in ipairs(m and m.efforts or {}) do if level.id == effort then return effort end end
end

-- What is chosen is marked current: for a thread, what it has. For a new thread, only what its draft was given.
function M.options(id, choice, cb)
  call("options", { id, choice }, cb, function()
    local t, choice = find(id), choice or {}
    local now = t and model_of(t.model) or model_of("Opus 5.6")
    for _, m in ipairs(catalog) do if m.id == choice.model then now = m end end
    local effort = t and t.effort or choice.effort
    local mode = t and t.mode or choice.mode
    local out = { models = {}, modes = {}, model = item(now, true) }
    for _, m in ipairs(catalog) do out.models[#out.models + 1] = item(m, (t ~= nil or choice.model ~= nil) and m == now) end
    for _, level in ipairs(now.efforts or {}) do
      out.efforts = out.efforts or {}
      out.efforts[#out.efforts + 1] = vim.tbl_extend("force", {}, level, { current = level.id == effort })
    end
    for _, m in ipairs(modes) do
      out.modes[#out.modes + 1] = vim.tbl_extend("force", {}, m, { current = m.name == mode or m.id == mode })
    end
    return out
  end, id)
end

-- The thread takes the new values at once. A new model keeps the effort only if it has it.
function M.choose(id, what, value, cb)
  call("choose", { id, what, value }, cb, function()
    local t = find(id)
    if what == "model" then
      for _, m in ipairs(catalog) do
        if m.id == value then
          t.model, t.provider, t.effort = m.short, m.kind, with_effort(m, t.effort)
        end
      end
    elseif what == "effort" then
      t.effort = value
    else
      for _, m in ipairs(modes) do if m.id == value then t.mode = m.name end end
    end
    touch(t)
  end, id)
end

function M.create(opts, cb)
  call("create", { opts }, cb, function()
    local project
    for i, p in ipairs(projects) do if p.id == opts.project_id then project = i end end
    local on = projects[project].environment
    local id = (on == "devbox" and "" or on .. "/") .. "created" .. #threads
    vim.defer_fn(function()
      local t = thread(id, project, opts.text, { activity_at = os.time() })
      local m = opts.model and model_of(({ opus = "Opus 5.6", haiku = "Haiku 4.5", gpt = "GPT-6 Codex" })[opts.model])
      if m then t.model, t.provider, t.effort = m.short, m.kind, nil end
      if opts.effort then t.effort = opts.effort end
      for _, mode in ipairs(modes) do if mode.id == opts.mode then t.mode = mode.name end end
      add_user(t, opts.text, opts.attachments)
      stored[id].entries, t.entries = t.entries, {}
      M.emit("threads")
      if M.watched == id then load(id) end
      vim.defer_fn(function() run(t) end, 2 * M.delay)
    end, 2 * M.delay)
    return id
  end, opts.project_id)
end

-- Attachments are made ready at once. A test sets `attach_state` for others, then changes the attachment and emits
-- "attachment". `sizes[path]` is a file's size.
M.sizes = {}
local attached = 0
local function attachment(id, path)
  attached = attached + 1
  local env = env_of(id)
  return { id = "att" .. attached, path = path, name = vim.fs.basename(path), size = M.sizes[path] or 1234,
    kind = path:match("%.png$") and "image" or "file", environment = env.id, host = env.name,
    state = M.attach_state or "ready", progress = (M.attach_state or "ready") == "ready" and 1 or 0 }
end

function M.attach(id, path, _, cb)
  call("attach", { id, path }, cb, function() return attachment(id, path) end, id)
end

function M.attach_clipboard(id, _, cb)
  call("attach_clipboard", { id }, cb, function() return attachment(id, "/tmp/clipboard.png") end, id)
end

-- The head of a PNG of 800 by 400 pixels, which is all that the interface reads. `image_error` makes it fail.
M.png = "\137PNG\r\n\26\n\0\0\0\rIHDR\0\0\3\32\0\0\1\144" .. ("x"):rep(9000)
function M.image(id, a, cb)
  M.calls[#M.calls + 1] = { name = "image", args = { id, a.id } }
  vim.schedule(function() cb(M.image_error, not M.image_error and M.png or nil) end)
end

function M.image_file(id, a, cb) call("image_file", { id, a.id }, cb, function() return "/tmp/" .. a.id .. ".png" end, id) end

function M.detach(a) M.calls[#M.calls + 1] = { name = "detach", args = { a.name } } end

function M.settle(id, settled, cb)
  call("settle", { id, settled }, cb, function()
    local t = find(id)
    t.settled = settled
    touch(t)
  end, id)
end

M.patch = [[
diff --git a/lua/draw.lua b/lua/draw.lua
index 1111111..2222222 100644
--- a/lua/draw.lua
+++ b/lua/draw.lua
@@ -1,3 +1,3 @@
 local M = {}
--- a removed comment that looks like a header
+-- a new comment
 return M
diff --git a/notes.md b/notes.md
new file mode 100644
index 0000000..3333333
--- /dev/null
+++ b/notes.md
@@ -0,0 +1 @@
+Hello
]]
-- What the info card asks for. A test sets these to change the answers.
M.load = { cpu = 0.25, memory = { used = 2 ^ 30, total = 8 * 2 ^ 30 }, disk = { used = 10 * 2 ^ 30, total = 20 * 2 ^ 30 } }
M.left, M.against = {}, nil
function M.machine(id, cb) call("machine", { id }, cb, function() return M.load end, id) end
function M.limits(id, cb) call("limits", { id }, cb, function() return M.left end, id) end
function M.changes(id, cb, patch)
  call("changes", { id, patch }, cb, function()
    return M.against and vim.tbl_extend("force", M.against, { patch = patch and M.patch or nil })
  end, id)
end
function M.diff(id, cb) call("diff", { id }, cb, function() return find(id).changes and M.patch or "" end, id) end

return M
