-- What may be chosen, from a settings answer shaped like T3 0.1.18's server.getConfig.
local models = require("neotea.models")
local function check(what, got, want)
  assert(vim.deep_equal(got, want), what .. ": got " .. vim.inspect(got) .. ", want " .. vim.inspect(want))
end
local function levels(...)
  local labels = { xhigh = "Extra High" }
  return vim.tbl_map(function(id) return { id = id, label = labels[id] or id:sub(1, 1):upper() .. id:sub(2) } end, { ... })
end
local function effort(id, ...)
  return { id = id, type = "select", label = "Reasoning", options = levels(...), currentValue = "medium" }
end

local server = {
  settings = {
    defaultModelSelection = { instanceId = "claudeAgent", model = "claude-opus-5-6" },
    defaultRuntimeMode = "full-access",
    providerInstances = { codex_work = { driver = "codex", enabled = false },
      codex = { config = { customModels = { "my-own", { slug = "tuned", name = "Tuned" } } } } },
    providerModelPreferences = { claudeAgent = { hiddenModels = { "claude-haiku-4-5" } },
      codex = { modelOrder = { "gpt-5.5", "gpt-5.4" } } },
  },
  providers = {
    { instanceId = "claudeAgent", driver = "claudeAgent", displayName = "Claude", status = "ready", models = {
      { slug = "claude-opus-5-6", name = "Claude Opus 5.6", isDefault = true, capabilities = { optionDescriptors = {
        { id = "effort", type = "select", label = "Reasoning", promptInjectedValues = { "ultrathink" },
          options = levels("low", "medium", "high", "ultrathink") },
        { id = "ultracode", type = "boolean", label = "Ultracode" } } } },
      { slug = "claude-haiku-4-5", name = "Claude Haiku 4.5", capabilities = { optionDescriptors = {} } },
      { slug = "claude-sonnet-4-5", name = "Claude Sonnet 4.5", isLegacy = true, capabilities = { optionDescriptors = {
        effort("effort", "low", "high") } } },
      { slug = "claude-sonnet-5-6", name = "Claude Sonnet 5.6", capabilities = { optionDescriptors = {
        effort("effort", "low", "medium") } } },
    } },
    { instanceId = "codex", driver = "codex", status = "ready", supportedRuntimeModes = { "approval-required", "full-access" },
      models = {
        { slug = "gpt-5.4", name = "GPT-5.4", capabilities = { optionDescriptors = { effort("reasoningEffort", "low", "medium") } } },
        { slug = "gpt-5.5", name = "GPT-5.5", isDefault = true, capabilities = { optionDescriptors = {
          { id = "serviceTier", type = "select", label = "Service Tier", options = levels("default", "priority") },
          effort("reasoningEffort", "low", "medium", "xhigh") } } },
      } },
    { instanceId = "codex_work", driver = "codex", status = "ready", models = { { slug = "gpt-5.5", name = "GPT-5.5" } } },
    { instanceId = "cursor", driver = "cursor", status = "disabled", models = { { slug = "auto", name = "Auto" } } },
    { instanceId = "opencode", driver = "opencode", status = "error", models = { { slug = "free", name = "Free" } } },
  },
}
local function scope(project_id, project) return models.scope(server, project_id or "p", project) end
local function names(list) return vim.tbl_map(function(m) return m.name end, list) end

-- Only ready providers that are on, without hidden models. Custom ones stay. The T3 order is kept.
check("catalog", names(models.catalog(scope())), { "Claude Opus 5.6", "Claude Sonnet 5.6", "GPT-5.5", "GPT-5.4", "my-own", "Tuned",
  "Claude Sonnet 4.5" })
check("a project turns a provider off", names(models.catalog(models.scope(vim.tbl_deep_extend("force", server, {
  settings = { projectSettingsOverrides = { p = { providerInstances = { claudeAgent = { enabled = false } } } } } }), "p"))),
  { "GPT-5.5", "GPT-5.4", "my-own", "Tuned" })
check("the thread's own hidden model stays", names(models.catalog(scope(), { instanceId = "claudeAgent", model = "claude-haiku-4-5" }))[2],
  "Claude Haiku 4.5")

-- The defaults are what create() has always used.
check("default model", models.default_model(scope()), { instanceId = "claudeAgent", model = "claude-opus-5-6" })
check("default mode", models.default_mode(scope()), "full-access")
check("a project's mode wins", models.default_mode(models.scope(vim.tbl_deep_extend("force", server, {
  settings = { projectSettingsOverrides = { p = { defaultRuntimeMode = "approval-required" } } } }), "p")), "approval-required")

local function option(list, name)
  for _, o in ipairs(list) do if o.name == name then return o end end
end

---------------------------------------------------------------- an open thread
local thread = { modelSelection = { instanceId = "claudeAgent", model = "claude-opus-5-6", options = { { id = "effort", value = "high" } } },
  runtimeMode = "approval-required" }
local o = models.options(scope(), thread)
check("the model in effect", option(o.models, "Claude Opus 5.6").current, true)
check("and only that", #vim.tbl_filter(function(m) return m.current end, o.models), 1)
check("only the levels it has, without prompt-injected ones", vim.tbl_map(function(e) return { e.name, e.current } end, o.efforts),
  { { "Low", false }, { "Medium", false }, { "High", true } })
check("every mode its provider offers, the safest first", names(o.modes),
  { "Supervised", "Auto accept edits", "Auto", "Full access" })
check("the current mode", vim.tbl_map(function(m) return m.current end, o.modes), { true, false, false, false })
check("full access is flagged", vim.tbl_map(function(m) return m.unsafe == true end, o.modes), { false, false, false, true })
check("a provider offers the modes it supports", names(models.options(scope(), vim.tbl_extend("force", thread, {
  modelSelection = { instanceId = "codex", model = "gpt-5.5" } })).modes), { "Supervised", "Full access" })
check("a model without levels has no effort list", models.options(scope(), { modelSelection = { instanceId = "codex", model = "my-own" },
  runtimeMode = "auto" }).efforts, nil)
-- The effort the model really has: its own default shows as current when nothing was set.
check("the default level", vim.tbl_map(function(e) return e.current end, models.options(scope(), { modelSelection = {
  instanceId = "codex", model = "gpt-5.5" }, runtimeMode = "auto" }).efforts), { false, true, false })

-- Changing the effort keeps the other options. A new model keeps what it has too, and says what it dropped.
local function id_of(list, name) return option(list, name).id end
local mine = { modelSelection = { instanceId = "claudeAgent", model = "claude-opus-5-6", options = {
  { id = "effort", value = "high" }, { id = "ultracode", value = true } } }, runtimeMode = "auto" }
check("effort", models.change(scope(), mine, "effort", option(models.options(scope(), mine).efforts, "Low").id),
  { instanceId = "claudeAgent", model = "claude-opus-5-6", options = { { id = "ultracode", value = true }, { id = "effort", value = "low" } } })
local all = models.options(scope(), mine).models
local sonnet, note = models.change(scope(), mine, "model", id_of(all, "Claude Sonnet 5.6"))
check("a model that has the effort keeps it, and the options it has", (models.change(scope(), mine, "model", id_of(all, "Claude Sonnet 4.5"))),
  { instanceId = "claudeAgent", model = "claude-sonnet-4-5", options = { { id = "effort", value = "high" } } })
check("or drops it and says so", { sonnet, note }, { { instanceId = "claudeAgent", model = "claude-sonnet-5-6" },
  "Claude Sonnet 5.6 has no effort high, so it uses its own." })
local gpt, other = models.change(scope(), mine, "model", id_of(all, "GPT-5.5"))
check("another provider starts clean", { gpt, other }, { { instanceId = "codex", model = "gpt-5.5" },
  "GPT-5.5 has no effort high, so it uses its own." })
check("no note without an effort", select(2, models.change(scope(), { modelSelection = { instanceId = "codex", model = "gpt-5.4" } }, "model",
  id_of(all, "GPT-5.5"))), nil)
check("a model that is gone", select(2, models.change(scope(), mine, "model", '["claudeAgent","claude-haiku-4-5"]')),
  "This model is not available on that machine")
check("an effort it does not have", select(2, models.change(scope(), mine, "effort", "max")), "Claude Opus 5.6 has no such effort")
check("a model without effort levels", select(2, models.change(scope(), { modelSelection = { instanceId = "codex", model = "my-own" } },
  "effort", "low")), "my-own has no effort levels")
check("the object form of options", models.options(scope(), { modelSelection = { instanceId = "claudeAgent", model = "claude-opus-5-6",
  options = { effort = "low" } }, runtimeMode = "auto" }).efforts[1].current, true)

---------------------------------------------------------------- a new thread
local fresh = models.options(scope(), nil, nil)
check("nothing is marked that was not given", #vim.tbl_filter(function(m) return m.current end, fresh.models), 0)
check("nor a mode", #vim.tbl_filter(function(m) return m.current end, fresh.modes), 0)
check("the model in effect is T3's default", fresh.model.name, "Claude Opus 5.6")
check("nor a level, though the model has its own", #vim.tbl_filter(function(e) return e.current end, fresh.efforts), 0)
local chosen = models.options(scope(), nil, { model = id_of(fresh.models, "GPT-5.5"), effort = "xhigh", mode = "full-access" })
check("the draft's choice", { option(chosen.models, "GPT-5.5").current, option(chosen.efforts, "Extra High") and
  option(chosen.efforts, "Extra High").current, option(chosen.modes, "Full access").current }, { true, true, true })
check("the efforts follow the chosen model", names(chosen.efforts), { "Low", "Medium", "Extra High" })

-- Without a choice create() is as before.
local model, mode = models.start(scope(), models.default_model(scope()), models.default_mode(scope()), {})
check("no choice", { model, mode }, { { instanceId = "claudeAgent", model = "claude-opus-5-6" }, "full-access" })
check("a model alone changes nothing else", { models.start(scope(), models.default_model(scope()), "approval-required",
  { model = id_of(fresh.models, "GPT-5.5") }) }, { { instanceId = "codex", model = "gpt-5.5" }, "approval-required" })
check("a mode alone changes nothing else", { models.start(scope(), models.default_model(scope()), "full-access", { mode = "auto" }) },
  { { instanceId = "claudeAgent", model = "claude-opus-5-6" }, "auto" })
check("an effort alone", { models.start(scope(), models.default_model(scope()), "auto", { effort = "low" }) },
  { { instanceId = "claudeAgent", model = "claude-opus-5-6", options = { { id = "effort", value = "low" } } }, "auto" })
check("all three", { models.start(scope(), models.default_model(scope()), "auto", { model = id_of(fresh.models, "GPT-5.5"),
  effort = "xhigh", mode = "full-access" }) },
  { { instanceId = "codex", model = "gpt-5.5", options = { { id = "reasoningEffort", value = "xhigh" } } }, "full-access" })
check("an effort the model has not", { models.start(scope(), models.default_model(scope()), "auto", { effort = "xhigh" }) },
  { nil, nil, "Claude Opus 5.6 has no such effort" })
check("a mode the provider has not", { models.start(scope(), models.default_model(scope()), "auto", { model = id_of(fresh.models, "GPT-5.5"),
  mode = "auto" }) }, { nil, nil, "codex does not offer Auto" })
check("a model that is gone", { models.start(scope(), models.default_model(scope()), "auto", { model = '["cursor","auto"]' }) },
  { nil, nil, "This model is not available on that machine" })
check("no default and no choice of a model", { models.start(scope(), nil, "auto", { mode = "auto" }) },
  { nil, nil, "No default model available in T3" })
print("ok")
