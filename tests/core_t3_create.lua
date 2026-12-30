-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
local check, finish = dofile("tests/t3.lua")
local config, launch, shell, history, sent
local session = {}
function session.rpc(name, args, cb, stream)
  if stream then return end
  if name == "server.getConfig" then return cb(nil, config) end
  if name == "orchestration.launchThread" then launch = args; return cb(nil, { threadId = "new" }) end
  if args.type == "message.dispatch" then sent = args.text end
  cb(nil, {})
end
function session.get(path, cb)
  if path:find("/history", 1, true) then history = cb; return end
  cb(nil, { hasMoreHistory = true, historyCursor = "before", projection = {
    runs = {}, runtimeRequests = {}, providerThreads = {}, providerTurns = {}, visibleTurnItems = {},
  } })
end
package.loaded["neotea.connection"] = {
  new = function(_, _, ready) return { start = function() ready(session, shell) end, stop = function() end } end,
}
require("neotea").setup({ environments = { { name = "here" } } })
local api = require("neotea.api")
local function model(slug, instance) return { instanceId = instance or "codex", model = slug } end
local function create(project, settings, root, existing)
  project.id = "project-a"
  launch = nil
  config = { settings = settings, newProjectsRoot = root, providers = {
    { instanceId = "codex", status = "ready", models = { { slug = "catalog", isDefault = true } } },
  } }
  shell = { projects = { project }, threads = existing and { {
    id = "thread", title = "Thread", status = "completed", projectId = project.id, modelSelection = model("gpt-5.5"),
  } } or {} }
  api.start()
  api.create({ project_id = "here/" .. project.id, text = "Start" }, function(err) assert(not err, err) end)
  return { launch.workspaceStrategy.type, launch.modelSelection.model }
end

-- packages/shared/src/projectSettings.test.ts / resolveProjectSettings
-- A null resolved model lets the launch code use the ready catalog default.
local legacy = { defaultModelSelection = model("gpt-5.5"), defaultThreadEnvMode = "local" }
for _, case in ipairs({
  { "honours the aggregate's own fields", false, {}, { "root", "gpt-5.5" } },
  { "applies overrides per key", false, { defaultThreadEnvMode = "worktree" }, { "worktree", "gpt-5.5" } },
  { "only until the server has folded them", true, {}, { "root", "catalog" } },
}) do
  check(case[1], create(legacy, { projectSettingsFolded = case[2], projectSettingsOverrides = { ["project-a"] = case[3] } }), case[4])
end
check("keeps the environment default model when the override's provider is disabled", create({}, {
  providerInstances = { claudeAgent = { driver = "claudeAgent", enabled = false } },
  projectSettingsOverrides = { ["project-a"] = { defaultModelSelection = model("opus", "claudeAgent") } },
}), { "root", "catalog" })
for _, case in ipairs({
  { "hidden", { "gpt-5.6-terra", "gpt-5.6-sol" }, "gpt-6.1-sol" },
  { "visible", { "gpt-5.6-terra" }, "gpt-5.6-sol" },
}) do
  check("resolves a " .. case[1] .. " project default model against the environment default", create({}, {
    defaultModelSelection = model("gpt-6.1-sol"),
    providerInstances = { codex = { driver = "codex", config = { customModels = {} } } },
    providerModelPreferences = { codex = { hiddenModels = case[2] } },
    projectSettingsOverrides = { ["project-a"] = { defaultModelSelection = model("gpt-5.6-sol") } },
  }), { "root", case[3] })
end

-- packages/contracts/src/settings.test.ts / resolveProjectProviderInstanceEnabled
check("lets a project disable an instance the machine enabled", create({}, {
  providerInstances = { codex_work = { driver = "codex", enabled = true } },
  projectSettingsOverrides = { ["project-a"] = {
    defaultModelSelection = model("gpt-5.5", "codex_work"), providerInstances = { codex_work = { enabled = false } },
  } },
}), { "root", "catalog" })

-- projectSettings.test.ts / resolveNewThreadEnvMode / starts a new project's first thread in its checkout
-- keeps the configured default once the project has a thread or is not a new project
local folder, root = "/data/projects/pinball-stats", "/data/projects/"
for _, case in ipairs({
  { folder, root, "root" }, { [[C:\Data\Projects\Pinball-Stats]], "c:/data/projects", "root" },
  { "/data/projects", root, "worktree" }, { "/data/projects/a/nested", root, "worktree" },
  { "/data/projects-old/a", root, "worktree" }, { folder, nil, "worktree" }, { folder, root, "worktree", true },
}) do
  check("resolveNewThreadEnvMode / " .. case[1] .. " / " .. case[3],
    create({ workspaceRoot = case[1] }, { defaultThreadEnvMode = "worktree" }, case[2], case[4]), { case[3], "catalog" })
end

-- packages/client-runtime/src/state/threadCommands.test.ts / history loading
api.watch("here/thread")
local loaded = false
api.load_earlier("here/thread", function(err) assert(not err); loaded = true end)
api.send("here/thread", "Send while history loads", function(err) assert(not err) end)
local during = { loaded, sent }
history(nil, { items = {} })
check("sends a message on the thread while earlier history is loading", { during, loaded }, { { false, "Send while history loads" }, true })
finish()
