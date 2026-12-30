-- Choosing model, effort and permission mode, against two real sockets. Each machine has its own models, and a
-- change reaches only the machine and the thread it was made for.
local Server = dofile("tests/server.lua")
local dir = Server.sandbox()
local function wait(what, fn) assert(vim.wait(5000, fn, 5), what) end
local function check(what, got, want)
  assert(vim.deep_equal(got, want), what .. ": got " .. vim.inspect(got) .. ", want " .. vim.inspect(want))
end

local function levels(...)
  return vim.tbl_map(function(id) return { id = id, label = id } end, { ... })
end
local function model(slug, name, ...)
  local options = { ... }
  return { slug = slug, name = name, capabilities = { optionDescriptors = #options > 0 and { { id = "effort", type = "select",
    label = "Reasoning", options = levels(unpack(options)) } } or {} } }
end
local function machine(id, providers, thread_model)
  local s = Server.new({ id = "id-" .. id, token = "token-" .. id })
  s.shell.projects = { { id = "p", title = "Demo" } }
  s.shell.threads = { { id = "t", projectId = "p", title = "On " .. id, status = "completed", runtimeMode = "approval-required",
    modelSelection = thread_model } }
  s.answer = function(method)
    if method == "server.getConfig" then
      return { settings = { defaultModelSelection = { instanceId = "claudeAgent", model = "opus" }, defaultRuntimeMode = "full-access",
        providerModelPreferences = { claudeAgent = { hiddenModels = { "hidden" } } } }, providers = providers }
    end
    if method == "orchestration.launchThread" then return { threadId = "new" } end
    if s.refuse and method == "orchestration.dispatchCommand" then return s.refuse end
  end
  vim.fn.mkdir(dir .. "/neotea", "p")
  vim.fn.writefile({ vim.json.encode({ environment = s.id, token = s.token }) }, dir .. "/neotea/" .. id .. ".json")
  return s
end
local claude = { instanceId = "claudeAgent", driver = "claudeAgent", status = "ready", models = {
  model("opus", "Opus", "low", "high"), model("haiku", "Haiku"), model("hidden", "Hidden") } }
local codex = { instanceId = "codex", driver = "codex", status = "ready", models = { model("gpt", "GPT", "low", "xhigh") } }
local off = { instanceId = "cursor", driver = "cursor", status = "disabled", models = { model("auto", "Auto") } }
local a = machine("a", { claude, codex, off }, { instanceId = "claudeAgent", model = "opus", options = { { id = "effort", value = "low" } } })
local b = machine("b", { codex }, { instanceId = "codex", model = "gpt" })
require("neotea").setup({ environments = { { name = "a", url = a:url() }, { name = "b", url = b:url() } } })
local api = require("neotea.api")
api.start()
wait("both online", function()
  for _, e in ipairs(api.environments()) do if e.status ~= "online" then return false end end
  return #api.threads() == 2
end)
local at = {}
for _, t in ipairs(api.threads()) do at[t.host] = t.id end
local project = {}
for _, p in ipairs(api.projects()) do project[p.host] = p.id end

local function call(fn, ...)
  local args, done, err, result = { ... }, false
  args[#args + 1] = function(...) done, err, result = true, ... end
  fn(unpack(args))
  wait("a reply", function() return done end)
  return err, result
end
local function sent(s, since) return vim.list_slice(s.calls, since + 1) end
local function dispatched(s, since)
  return vim.tbl_map(function(c) return c.args end, vim.tbl_filter(function(c)
    return c.method == "orchestration.dispatchCommand" end, sent(s, since)))
end
local function id_of(list, name)
  for _, m in ipairs(list) do if m.name == name then return m.id end end
end

---------------------------------------------------------------- each machine offers its own
local err, o = call(api.options, at.a, {})
assert(not err, err)
check("machine a: no hidden model, no provider that is off", vim.tbl_map(function(m) return m.name end, o.models), { "Opus", "Haiku", "GPT" })
check("machine a: what the thread has", { o.model.name, vim.tbl_map(function(e) return { e.id, e.current } end, o.efforts) },
  { "Opus", { { "low", true }, { "high", false } } })
check("machine a: the mode in force", vim.tbl_map(function(m) return m.current end, o.modes), { true, false, false, false })
err, o = call(api.options, at.b, {})
assert(not err, err)
check("machine b: its own models", vim.tbl_map(function(m) return m.name end, o.models), { "GPT" })

---------------------------------------------------------------- a change reaches one thread on one machine
local function change(on, what, value)
  local ma, mb = #a.calls, #b.calls
  local e, note = call(api.choose, at[on], what, value)
  wait("the command", function() return #(on == "a" and a or b).calls > (on == "a" and ma or mb) end)
  check(what .. " leaves the other machine alone", #(on == "a" and b or a).calls, on == "a" and mb or ma)
  return e, note, dispatched(on == "a" and a or b, on == "a" and ma or mb)
end
local before = #a.calls
local e, note0, cmds = change("a", "mode", "full-access")
assert(not e, e)
check("a mode change has no note", note0, nil)
check("the mode", { cmds[1].type, cmds[1].threadId, cmds[1].runtimeMode }, { "thread.runtime-mode.set", "t", "full-access" })
check("and nothing else", #cmds, 1)

local _, note
e, note, cmds = change("a", "effort", "high")
assert(not e, e)
check("the effort", { cmds[1].type, cmds[1].modelSelection }, { "thread.model-selection.set",
  { instanceId = "claudeAgent", model = "opus", options = { { id = "effort", value = "high" } } } })
check("without any mode command", #cmds, 1)

e, note, cmds = change("a", "model", id_of(o.models, "GPT"))
assert(not e, e)
-- The fake server does not push the new effort back, so the thread still has "low", which GPT also has.
check("the model, with the effort it can keep", { cmds[1].type, cmds[1].modelSelection, note },
  { "thread.model-selection.set", { instanceId = "codex", model = "gpt", options = { { id = "effort", value = "low" } } }, nil })
check("changing the model never sends a mode", vim.tbl_filter(function(c) return c.type == "thread.runtime-mode.set" end, cmds), {})

err = call(api.choose, at.a, "model", (id_of(o.models, "GPT"):gsub("gpt", "hidden")))
check("a model that is not offered", err, "This model is not available on that machine")
err = call(api.choose, at.a, "mode", "nothing")
check("a mode that does not exist", err, "Unknown permission mode")
check("neither sent anything", #dispatched(a, before), 3)
err = call(api.choose, at.b, "effort", "high")
check("an effort the model has not", err, "GPT has no such effort")
err = call(api.choose, "nowhere/t", "mode", "auto")
check("a thread on no machine", err, "This is no longer in the list")

-- T3's own refusal, such as a change during a turn, is shown without the thread's internal name.
a.refuse = "Thread thread:project:p:t has an active turn. Stop the current turn to change the runtime mode."
check("a mode change during a turn", (call(api.choose, at.a, "mode", "auto")), "This thread has an active turn. Stop the current turn to change the runtime mode.")
a.refuse = "Thread thread:project:p:t has an active turn. Wait for it to finish, then retry the provider selection change."
check("a provider change during a turn", (call(api.choose, at.a, "model", id_of(o.models, "GPT"))),
  "This thread has an active turn. Wait for it to finish, then retry the provider selection change.")
a.refuse = nil

---------------------------------------------------------------- a new thread
local function launch(on, opts)
  local m = on == "a" and a or b
  local since = #m.calls
  opts.project_id, opts.text = project[on], "Hello"
  local e, id = call(api.create, opts)
  local launched
  for _, c in ipairs(sent(m, since)) do if c.method == "orchestration.launchThread" then launched = c.args end end
  return e, id, launched
end
local models_a = select(2, call(api.options, project.a, {})).models
local e2, id, args = launch("a", {})
assert(not e2, e2)
check("without a choice, as before", { args.modelSelection, args.runtimeMode }, { { instanceId = "claudeAgent", model = "opus" }, "full-access" })
e2, id, args = launch("a", { model = id_of(models_a, "GPT"), effort = "xhigh", mode = "approval-required" })
assert(not e2, e2)
check("with a choice", { args.modelSelection, args.runtimeMode }, { { instanceId = "codex", model = "gpt",
  options = { { id = "effort", value = "xhigh" } } }, "approval-required" })
e2, id, args = launch("a", { mode = "auto" })
check("only the mode", { args.modelSelection, args.runtimeMode }, { { instanceId = "claudeAgent", model = "opus" }, "auto" })
e2, id, args = launch("b", { model = id_of(models_a, "Opus") })
check("a model of the other machine is refused, and nothing is launched", { e2, args }, { "This model is not available on that machine", nil })
e2, id, args = launch("a", { effort = "xhigh" })
check("an effort the default model has not", { e2, args }, { "Opus has no such effort", nil })
check("the options of a new thread mark nothing", #vim.tbl_filter(function(m) return m.current end,
  select(2, call(api.options, project.a, {})).models), 0)
print("ok")
