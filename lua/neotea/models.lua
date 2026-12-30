-- What may be chosen on one machine, and T3's defaults. Works on what `server.getConfig` returned. No I/O.
local clean = require("neotea.entries").clean
local M = {}

local kinds = { codex = "codex", claudeAgent = "claude", claude = "claude", cursor = "cursor" }
-- "claude", "codex", "cursor" or "other", for a provider instance.
function M.kind(instance) return kinds[instance] or "other" end

-- "claude-opus-5-6" -> "Opus 5.6", as in the message box.
function M.name(slug)
  local family, major, minor = slug:match("^claude%-(%a+)%-(%d+)%-(%d+)")
  if family then return family:gsub("^%l", string.upper) .. " " .. major .. "." .. minor end
  return clean(slug):gsub("^gpt%-", "GPT-")
end

-- Safest first. This is the order of the picker.
M.modes = {
  { id = "approval-required", name = "Supervised", description = "Asks before commands and file changes" },
  { id = "auto-accept-edits", name = "Auto accept edits", description = "Approves edits, asks before other actions" },
  { id = "auto", name = "Auto", description = "Supported providers approve routine actions, others still ask" },
  { id = "full-access", name = "Full access", description = "Runs commands and edits files without asking you", unsafe = true },
}
local function mode_of(id)
  for _, mode in ipairs(M.modes) do if mode.id == id then return mode end end
end
function M.mode_name(id) return mode_of(id) and mode_of(id).name or clean(id) end

---------------------------------------------------------------- defaults
local function enabled(settings, overrides, id)
  local instance = (settings.providerInstances or {})[id] or {}
  local override = (overrides.providerInstances or {})[id] or {}
  if override.enabled ~= nil then return override.enabled end
  return instance.enabled ~= false
end

local function project_model(settings, overrides, selection)
  if not selection then return end
  local id = selection.instanceId
  if not enabled(settings, overrides, id) then return end
  local prefs = (settings.providerModelPreferences or {})[id] or {}
  if not vim.list_contains(prefs.hiddenModels or {}, selection.model) then return selection end
  -- Custom models remain selectable even if the catalog entry is hidden.
  local instance = (settings.providerInstances or {})[id] or {}
  for _, custom in ipairs((instance.config or {}).customModels or {}) do
    if (type(custom) == "table" and custom.slug or custom) == selection.model then return selection end
  end
end

-- The settings that apply to one project, from the answer to server.getConfig. `project` is T3's row for it.
function M.scope(server, project_id, project)
  local settings = server.settings
  project = project or {}
  return { server = server, settings = settings, project = project,
    overrides = (settings.projectSettingsOverrides or {})[project_id] or {},
    legacy = not settings.projectSettingsFolded and project or {} }
end

local function ready(scope, provider)
  return provider.status == "ready" and enabled(scope.settings, scope.overrides, provider.instanceId)
end

-- The model a new thread starts with, or nil.
function M.default_model(scope)
  local settings, overrides = scope.settings, scope.overrides
  local model = project_model(settings, overrides, overrides.defaultModelSelection or scope.legacy.defaultModelSelection)
    or settings.defaultModelSelection
  if model and not enabled(settings, overrides, model.instanceId) then model = nil end
  if model then return model end
  for _, provider in ipairs(scope.server.providers) do
    if ready(scope, provider) then
      for _, m in ipairs(provider.models) do
        if m.isDefault then return { instanceId = provider.instanceId, model = m.slug } end
      end
    end
  end
end

-- The permission mode a new thread starts with.
function M.default_mode(scope) return scope.overrides.defaultRuntimeMode or scope.settings.defaultRuntimeMode end

---------------------------------------------------------------- the catalog
local function custom_models(scope, provider)
  local list = {}
  local instance = (scope.settings.providerInstances or {})[provider.instanceId] or {}
  for _, c in ipairs((instance.config or {}).customModels or {}) do
    local slug = type(c) == "table" and c.slug or c
    local known = false
    for _, m in ipairs(provider.models or {}) do known = known or m.slug == slug end
    if type(slug) == "string" and not known then
      list[#list + 1] = { slug = slug, name = type(c) == "table" and c.name or slug, isCustom = true,
        capabilities = type(c) == "table" and c.capabilities or nil }
    end
  end
  return list
end

-- Every model on this machine that may be chosen, in T3's order: ready providers only, no hidden models. `keep` is a
-- selection that stays listed even when hidden. Legacy models come last. Each is
-- { instance, slug, name, provider, kind, legacy, model = T3's entry }.
function M.catalog(scope, keep)
  local out = {}
  for _, provider in ipairs(scope.server.providers or {}) do
    if ready(scope, provider) then
      local id = provider.instanceId
      local prefs = (scope.settings.providerModelPreferences or {})[id] or {}
      local rank = {}
      for i, slug in ipairs(prefs.modelOrder or {}) do rank[slug] = rank[slug] or i end
      local list = {}
      for _, m in ipairs(vim.list_extend(vim.list_slice(provider.models or {}), custom_models(scope, provider))) do
        local kept = keep and keep.instanceId == id and keep.model == m.slug
        if m.isCustom or kept or not vim.list_contains(prefs.hiddenModels or {}, m.slug) then
          list[#list + 1] = { order = rank[m.slug] or math.huge, at = #list, entry = m }
        end
      end
      table.sort(list, function(a, b)
        if a.order ~= b.order then return a.order < b.order end
        return a.at < b.at
      end)
      for _, l in ipairs(list) do
        local m = l.entry
        out[#out + 1] = { instance = id, slug = m.slug, name = clean(m.name or m.slug),
          provider = clean(provider.displayName or provider.driver or id), kind = M.kind(id), legacy = m.isLegacy == true,
          model = m }
      end
    end
  end
  local current, old = {}, {}
  for _, m in ipairs(out) do table.insert(m.legacy and old or current, m) end
  return vim.list_extend(current, old)
end

-- An id for a catalog entry that the interface hands back without looking inside.
local function item_id(m) return vim.json.encode({ m.instance, m.slug }) end
local function find(catalog, id)
  local ok, key = pcall(vim.json.decode, id or "")
  if not ok or type(key) ~= "table" then return end
  for _, m in ipairs(catalog) do
    if m.instance == key[1] and m.slug == key[2] then return m end
  end
end

---------------------------------------------------------------- options of a model
local effort_ids = { "reasoningEffort", "effort", "reasoning", "variant", "reasoning_effort", "thinking_level",
  "thought_level", "thinking" }

local function descriptors(m) return m and m.model.capabilities and m.model.capabilities.optionDescriptors or {} end

-- The select that sets reasoning: one its agent marked, or one with a known id.
local function reasoning(m)
  local selects = vim.tbl_filter(function(d) return d.type == "select" end, descriptors(m))
  for _, d in ipairs(selects) do if d.role == "reasoning" then return d end end
  for _, id in ipairs(effort_ids) do
    for _, d in ipairs(selects) do if d.id == id then return d end end
  end
end

-- T3 sends options as a list of { id, value } or as a map from id to value.
local function option_list(options)
  local list = {}
  if type(options) ~= "table" then return list end
  if options[1] ~= nil then
    for _, o in ipairs(options) do
      if type(o) == "table" and type(o.id) == "string" then list[#list + 1] = { id = o.id, value = o.value } end
    end
  else
    for id, value in pairs(options) do
      if type(id) == "string" then list[#list + 1] = { id = id, value = value } end
    end
    table.sort(list, function(a, b) return a.id < b.id end)
  end
  return list
end

local function value_of(options, id)
  for _, o in ipairs(option_list(options)) do if o.id == id then return o.value end end
end

local function accepts(d, value)
  if d.type == "boolean" then return type(value) == "boolean" end
  for _, o in ipairs(d.options or {}) do if o.id == value then return true end end
  return false
end

-- The levels a model offers, { id, name, current }[], or nil if it has none. `options` are the selection's.
local function efforts(m, options)
  local d = reasoning(m)
  if not d then return end
  local now = value_of(options, d.id) or d.currentValue
  local levels = {}
  for _, o in ipairs(d.options or {}) do
    if not vim.list_contains(d.promptInjectedValues or {}, o.id) then
      levels[#levels + 1] = { id = o.id, name = clean(o.label or o.id), current = o.id == now or (now == nil and o.isDefault == true) }
    end
  end
  return #levels > 0 and levels or nil
end

-- The reasoning value in a list of options, whatever the model.
local function effort_in(options)
  for _, id in ipairs(effort_ids) do
    local value = value_of(options, id)
    if type(value) == "string" then return id, value end
  end
end

-- The options of the old selection that the new model also has, with a value it accepts, and a short note
-- if the effort could not stay.
local function carry(m, options)
  local out = {}
  for _, o in ipairs(option_list(options)) do
    for _, d in ipairs(descriptors(m)) do
      if d.id == o.id and accepts(d, o.value) then out[#out + 1] = o end
    end
  end
  local id, value = effort_in(options)
  if id and not value_of(out, id) then
    return out, ("%s has no effort %s, so it uses its own."):format(m.name, clean(value))
  end
  return out
end

local function selection(m, options)
  local s = { instanceId = m.instance, model = m.slug }
  if options and #options > 0 then s.options = options end
  return s
end

local function replace(options, id, value)
  local out = vim.tbl_filter(function(o) return o.id ~= id end, option_list(options))
  out[#out + 1] = { id = id, value = value }
  return out
end

---------------------------------------------------------------- what the interface may show and send
local function modes_of(scope, instance)
  local supported
  for _, provider in ipairs(scope.server.providers or {}) do
    if provider.instanceId == instance then supported = provider.supportedRuntimeModes end
  end
  local out = {}
  for _, mode in ipairs(M.modes) do
    if not supported or #supported == 0 or vim.list_contains(supported, mode.id) then out[#out + 1] = mode end
  end
  return out
end

local function locate(catalog, now)
  for _, m in ipairs(catalog) do
    if now and m.instance == now.instanceId and m.slug == now.model then return m end
  end
end

local function entry(m, current)
  return { id = item_id(m), name = m.name, provider = m.provider, kind = m.kind, short = M.name(m.slug),
    legacy = m.legacy, current = current }
end

-- Choices for one thread, or for one not yet created, whose `choice` is { model, effort, mode } as handed out here.
-- `thread` is T3's row, or nil. Result: { models, efforts, modes, model }. `model` is the one in effect, which for a
-- new thread is T3's default until a model is chosen. Only what is really in effect is marked `current`: a new
-- thread marks nothing it has not been given.
function M.options(scope, thread, choice)
  choice = choice or {}
  local now, options, mode, marked
  if thread then
    now, options, mode, marked = thread.modelSelection, thread.modelSelection.options, thread.runtimeMode, true
  else
    local picked = find(M.catalog(scope), choice.model)
    now = picked and { instanceId = picked.instance, model = picked.slug } or M.default_model(scope)
    mode, marked = choice.mode, picked ~= nil
  end
  local catalog = M.catalog(scope, now)
  local shown = locate(catalog, now)
  if not thread and choice.effort and reasoning(shown) then options = { { id = reasoning(shown).id, value = choice.effort } } end
  local out = { models = {}, modes = {}, efforts = efforts(shown, options), model = shown and entry(shown, true) }
  -- A new thread has no effort until one is chosen, whatever the model would use.
  if not thread and not choice.effort then
    for _, level in ipairs(out.efforts or {}) do level.current = false end
  end
  for _, m in ipairs(catalog) do out.models[#out.models + 1] = entry(m, marked and m == shown) end
  for _, m in ipairs(modes_of(scope, now and now.instanceId)) do
    out.modes[#out.modes + 1] = { id = m.id, name = m.name, description = m.description, unsafe = m.unsafe, current = m.id == mode }
  end
  return out
end

-- The model selection a thread gets from a choice: `what` is "model" or "effort", `value` an id from options().
-- Returns it and maybe a note to show, or nil and what to say.
function M.change(scope, thread, what, value)
  local now = thread.modelSelection
  local catalog = M.catalog(scope, now)
  local shown = locate(catalog, now)
  if what == "model" then
    local m = find(catalog, value)
    if not m then return nil, "This model is not available on that machine" end
    if m == shown then return selection(m, option_list(now.options)) end
    local options, note = carry(m, now.options)
    return selection(m, options), note
  end
  local d = reasoning(shown)
  if not d then return nil, (shown and shown.name or "This model") .. " has no effort levels" end
  for _, level in ipairs(efforts(shown, now.options) or {}) do
    if level.id == value then return selection(shown, replace(now.options, d.id, value)) end
  end
  return nil, shown.name .. " has no such effort"
end

-- What a new thread is created with. `choice` is { model, effort, mode } as handed out by options(), or empty.
-- Without a choice this gives back the defaults it was handed. Returns the model selection and the permission
-- mode, or nil, nil and what to say.
function M.start(scope, model, mode, choice)
  if not (choice.model or choice.effort or choice.mode) then return model, mode end
  local catalog = M.catalog(scope)
  local m = choice.model and find(catalog, choice.model)
  if choice.model then
    if not m then return nil, nil, "This model is not available on that machine" end
    model = selection(m)
  elseif model then
    m = locate(catalog, model)
  else
    return nil, nil, "No default model available in T3"
  end
  if choice.effort then
    local d = reasoning(m)
    local ok = false
    for _, level in ipairs(efforts(m) or {}) do ok = ok or level.id == choice.effort end
    if not d or not ok then return nil, nil, (m and m.name or "This model") .. " has no such effort" end
    model = selection(m, replace(model.options, d.id, choice.effort))
  end
  if choice.mode then
    local ok = false
    for _, allowed in ipairs(modes_of(scope, model.instanceId)) do ok = ok or allowed.id == choice.mode end
    if not ok then return nil, nil, (m and m.provider or "This provider") .. " does not offer " .. M.mode_name(choice.mode) end
    mode = choice.mode
  end
  return model, mode
end

return M
