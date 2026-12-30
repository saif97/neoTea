-- Going back to a thread: its copy shows at once, and only what came after it is asked for.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(4000, fn, 5), what) end
local stream = "orchestration.subscribeThread"

local function machine(name)
  local s = Server.new({ id = "id-" .. name, token = "token-" .. name })
  s.shell.threads = { { id = "t", title = name, status = "completed", modelSelection = { model = "m" } } }
  s.bounded.snapshotSequence, s.bounded.eventLogId = 10, "log-" .. name
  s.bounded.projection.visibleTurnItems = { { item = { id = "a", type = "user_message", text = "text " .. name } } }
  vim.fn.mkdir(dir .. "/neotea", "p")
  vim.fn.writefile({ vim.json.encode({ environment = s.id, token = s.token }) }, dir .. "/neotea/" .. name .. ".json")
  return s
end
local a, b = machine("a"), machine("b")
local api, ids
local function open()
  for name in pairs(package.loaded) do if name:find("^neotea") then package.loaded[name] = nil end end
  require("neotea").setup({ environments = { { name = "a", url = a:url() }, { name = "b", url = b:url() } } })
  api, ids = require("neotea.api"), {}
  for _, e in ipairs(api.environments()) do ids[e.name] = e.id .. "/t" end
  api.start()
end
local function status(name) for _, e in ipairs(api.environments()) do if e.name == name then return e.status end end end
local function online() return status("a") == "online" and status("b") == "online" end
local function texts(name)
  local t = api.thread(ids[name])
  return t and t.loaded and table.concat(vim.tbl_map(function(e) return e.text end, t.entries), ", ") or nil
end
local function downloads(s) return select(2, s.received:gsub("GET /api/orchestration/threads/t/bounded", "")) end
local function follows(s) return vim.tbl_filter(function(c) return c.method == stream end, s.calls) end
local function event(s, sequence, text)
  s:push(stream, { kind = "event", sequence = sequence, event = { type = "turn-item.updated",
    payload = { id = "e" .. sequence, type = "user_message", text = text } } })
end
-- Watch a thread and wait for its next subscription, if it is shown before that.
local function go(name, s, shown)
  local n = #follows(s)
  api.watch(ids[name])
  assert(texts(name) == shown, ("%s shows %s, not %s"):format(name, texts(name), shown))
  wait(name .. " follows", function() return #follows(s) == n + 1 end)
  return follows(s)[n + 1].args
end

open()
wait("online", online)
go("a", a, nil)
event(a, 11, "eleven")
wait("event", function() return texts("a") == "text a, eleven" end)

-- To the other machine and back.
go("b", b, nil)
assert(not api.thread(ids.a).loaded)
local args = go("a", a, "text a, eleven")
assert(args.afterSequence == 11 and args.eventLogId == "log-a" and downloads(a) == 1)
event(a, 11, "a repeat")
event(a, 12, "twelve")
wait("catches up", function() return texts("a") == "text a, eleven, twelve" end)

-- After a restart it comes from the disk. The file is private and doesn't show whose it is.
api.shutdown()
local files = vim.fn.glob(dir .. "/neotea/threads/*", false, true)
assert(#files == 2 and vim.fn.getfperm(files[1]) == "rw-------" and vim.fn.getfperm(dir .. "/neotea/threads") == "rwx------")
open()
wait("online", online)
args = go("a", a, "text a, eleven, twelve")
assert(args.afterSequence == 12 and downloads(a) == 1)

-- An event we can't take leaves a gap, so that copy isn't kept and the last good one is resumed.
a:push(stream, { kind = "event", sequence = 13, event = { type = "turn-item.updated", payload = { id = {}, ordinal = {}, type = "x" } } })
a:push(stream, { kind = "event", sequence = 14, event = 7 })
event(a, 15, "fifteen")
wait("goes on", function() return (texts("a") or ""):find("fifteen", 1, true) end)
go("b", b, "text b")
assert(go("a", a, "text a, eleven, twelve").afterSequence == 12)

-- Offline machines show their copy too.
go("b", b, "text b")
a:stop()
wait("offline", function() return status("a") == "offline" end)
api.watch(ids.a)
assert(texts("a") == "text a, eleven, twelve")
local n = #follows(a)
a:listen()
wait("resumes", function() return #follows(a) == n + 1 end)
assert(follows(a)[n + 1].args.afterSequence == 12 and downloads(a) == 1)

-- A subagent at work: show the copy, but load a snapshot.
a:push(stream, { kind = "event", sequence = 13, event = { type = "turn-item.updated",
  payload = { id = "s", type = "subagent", status = "running", prompt = "look" } } })
wait("subagent", function() return #api.thread(ids.a).entries > 3 end)
go("b", b, "text b")
n = #follows(a)
api.watch(ids.a)
assert(api.thread(ids.a).loaded)
wait("snapshot", function() return downloads(a) == 2 and texts("a") == "text a" end)

-- A stream that fails starts over from a snapshot.
wait("follows", function() return #follows(a) == n + 1 end)
a:exit(a.streams[stream], "Stream broke")
wait("says so", function() return texts("a") == "text a, Stream broke" end)
n = #follows(a)
api.watch(ids.a)
wait("loads", function() return #follows(a) == n + 1 end)
assert(downloads(a) == 3 and texts("a") == "text a")

-- A copy that can't be resumed is dropped, and a snapshot is loaded without being asked to.
go("b", b, "text b")
go("a", a, "text a")
n = #follows(a)
a:exit(a.streams[stream], "Cannot replay")
wait("loads by itself", function() return #follows(a) == n + 1 end)
assert(downloads(a) == 4 and texts("a") == "text a")
go("b", b, "text b")
go("a", a, "text a")
a.status["/api/orchestration/threads/t/bounded"] = 500
a:exit(a.streams[stream], "Cannot replay")
wait("says that it is old", function() return texts("a") == "text a, T3 HTTP error 500" end)
assert(#vim.fn.glob(dir .. "/neotea/threads/*", false, true) == 1, "only b's copy is left")
a.status, n = {}, #follows(a)
api.watch(ids.a)
wait("loads", function() return #follows(a) == n + 1 and texts("a") == "text a" end)

-- Earlier messages that arrive after a new snapshot don't belong to it.
local history = "/api/orchestration/threads/t/history"
a.body[history] = vim.json.encode({ items = { { item = { id = "old", type = "user_message", text = "old" } } } })
a.bounded.hasMoreHistory, a.bounded.historyCursor, a.hold = true, "C5", history
a:push(stream, vim.tbl_extend("force", a.bounded, { kind = "snapshot" }))
wait("has earlier", function() return api.thread(ids.a).has_earlier end)
local answer
api.load_earlier(ids.a, function(err) answer = err or "loaded" end)
wait("asked", function() return a.release end)
a.bounded.snapshotSequence, a.bounded.projection.visibleTurnItems[1].item.text = 20, "newer"
a:push(stream, vim.tbl_extend("force", a.bounded, { kind = "snapshot" }))
wait("newer", function() return texts("a") == "newer" end)
a.release()
wait("answer", function() return answer end)
assert(answer == "The history changed, try again" and texts("a") == "newer")
api.load_earlier(ids.a, function(err) answer = err or "loaded" end)
wait("loads", function() return answer == "loaded" and texts("a") == "old, newer" end)

-- A deleted thread leaves nothing behind, and neither does a broken file.
go("b", b, "text b")
assert(#vim.fn.glob(dir .. "/neotea/threads/*", false, true) == 2)
a:push("orchestration.subscribeShell", { kind = "thread.removed", threadId = "t" })
wait("removed", function() return not api.thread(ids.a) end)
files = vim.fn.glob(dir .. "/neotea/threads/*", false, true)
assert(#files == 1)
api.shutdown()
for _, bad in ipairs({ "{", '{"version":0,"sequence":1,"items":[]}', '{"version":1,"sequence":1,"items":7}' }) do
  vim.fn.writefile({ bad }, files[1])
  open()
  wait("online", online)
  go("b", b, nil)
  wait("loads past " .. bad, function() return texts("b") == "text b" end)
  api.shutdown()
end

-- Another server under the same name doesn't get the copy.
b:stop()
b.id = "id-c"
vim.fn.writefile({ vim.json.encode({ environment = "id-c", token = b.token }) }, dir .. "/neotea/b.json")
b:listen()
open()
wait("online", online)
go("b", b, nil)
api.shutdown()

-- What a copy holds, without a server.
local view = require("neotea.view")
local v = { id = "t" }
local empty = { snapshotSequence = 5, projection = { runs = {}, runtimeRequests = {}, providerThreads = {}, providerTurns = {},
  visibleTurnItems = {} } }
local function update(sequence, kind, payload)
  view.update(v, { kind = "event", sequence = sequence, event = { type = kind, payload = payload } })
end
local function checkpoint(sequence, id, status)
  update(sequence, "checkpoint.captured", { id = id, appRunOrdinal = 1, status = status, files = { { additions = 5, deletions = 2 } } })
end
view.snapshot(v, empty)
checkpoint(6, "one", "ready")
checkpoint(7, "two", "ready")
view.update(v, { kind = "synchronized", eventLogId = "new-log" })
local saved = vim.json.decode(vim.json.encode(view.save(v)), { luanil = { object = true } })
for _ = 1, 2 do -- the second time, what the first one did to its view must not show
  v = { id = "t" }
  view.restore(v, saved)
  assert(v.sequence == 7 and v.log == "new-log" and #v.items == 0 and vim.deep_equal(v.changes, { added = 10, removed = 4 }))
  update(8, "turn-item.updated", { id = "x", type = "user_message", text = "x" })
  checkpoint(9, "one", "stale")
  assert(#v.items == 1 and vim.deep_equal(v.changes, { added = 5, removed = 2 }))
  checkpoint(10, "two", "stale")
  assert(v.changes == nil)
end
-- Half a snapshot can't be resumed.
assert(not pcall(view.update, v, { kind = "snapshot", snapshotSequence = 99, projection = { visibleTurnItems = {} } }))
update(100, "turn-item.updated", { id = "y", type = "user_message", text = "y" })
assert(v.sequence == nil)

-- Too large to keep, and too old.
local cache = require("neotea.cache")
cache.save("x", "big", { sequence = 1 })
local count = #vim.fn.glob(dir .. "/neotea/threads/*", false, true)
cache.save("x", "big", { text = ("x"):rep(4 * 1024 * 1024) })
assert(#vim.fn.glob(dir .. "/neotea/threads/*", false, true) == count - 1 and cache.load("x", "big").text)
local old = dir .. "/neotea/threads/old.json"
vim.fn.writefile({}, old)
vim.uv.fs_utime(old, 1, 1)
package.loaded["neotea.cache"] = nil
require("neotea.cache").save("x", "y", { sequence = 1 })
assert(not vim.uv.fs_stat(old))
a:stop()
b:stop()
vim.fn.delete(dir, "rf")
