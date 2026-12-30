local connection = require("neotea.connection")
local entries = require("neotea.entries")
local clean = entries.clean
local threads = require("neotea.threads")
local view = require("neotea.view")
local M = {}
local listeners = { connection = {}, threads = {}, thread = {} }
local state = { status = "offline" }
local session, watched, current

function M.on(event, fn)
  listeners[event][fn] = true
  return function() listeners[event][fn] = nil end
end

local function emit(event, ...)
  for fn in pairs(listeners[event]) do
    if not pcall(fn, ...) then vim.notify("Neotea " .. event .. " listener failed", vim.log.levels.ERROR) end
  end
end

function M.connection() return state end
function M.thread(id) return threads.get(id) end
function M.threads() return threads.list() end
function M.projects() return threads.projects() end

local function random_id()
  return vim.text.hexencode(vim.uv.random(16)):lower()
end

local function dispatch(id, kind, fields, cb)
  if not session then return cb("T3 is offline") end
  fields.type, fields.commandId, fields.threadId = kind, random_id(), id
  session.rpc("orchestration.dispatchCommand", fields, cb)
end

local function visit(id, opened)
  local r = threads.row(id)
  if not r or not threads.get(id) then return end
  local at = r.updatedAt or r.latestRunCompletedAt or os.date("!%Y-%m-%dT%H:%M:%SZ")
  threads.mark_visited(id, at)
  dispatch(id, "thread.visit", { visitedAt = at, opened = opened }, function() end)
end

local function close_view(keep)
  local old = current
  current = nil
  if old and old.cancel then old.cancel() end
  local thread = threads.get(watched)
  if thread and not keep then
    thread.context, thread.loaded, thread.has_earlier, thread.entries = nil, false, false, {}
  end
  if old and old.loading then pcall(old.loading, "Thread disconnected") end
end

local function refresh(v)
  view.build(v)
  emit("thread", v.id)
end

local function path(id) return "threads/" .. vim.uri_encode(id, "rfc3986") end

local function subscribe()
  if not watched or not session or not threads.get(watched) or current then return end
  local v = { id = watched }
  current = v
  local function failed(message)
    v.failed = true
    local thread = threads.get(v.id)
    if not thread.loaded then
      thread.entries = { { kind = "error", id = "load", title = "Could not load thread", text = message } }
      emit("thread", v.id)
    end
  end
  visit(v.id, true)
  session.get(path(v.id) .. "/bounded", function(err, data)
    if current ~= v then return end
    if err or not pcall(view.snapshot, v, data) then
      return failed(err or "Invalid T3 snapshot")
    end
    refresh(v)
    if current ~= v then return end
    v.cancel = session.rpc("orchestration.subscribeThread", {
      threadId = v.id, afterSequence = data.snapshotSequence, eventLogId = data.eventLogId,
      acceptBoundedSnapshot = true,
    }, function(e, msg)
      if e then return failed(e) end
      if current == v and view.update(v, msg) then refresh(v) end
    end, true)
  end)
end

local function shell_event(err, item)
  if err then return session.fail(err) end
  -- Repository enrichment arrives as a partial snapshot with no thread rows.
  if item.kind == "snapshot" and item.resolvedRepositoryIdentityRoots then return end
  if item.kind == "snapshot" then
    close_view(true)
    threads.shell(item.snapshot, session.host, watched)
  else
    local changed, completed = threads.update(item, session.host)
    if not changed then return end
    if completed and completed == watched then visit(completed, false) end
  end
  if current and not threads.get(current.id) then close_view() end
  subscribe()
  emit("threads")
end

function M.watch(id)
  if watched == id and (not current or not current.failed) then return end
  close_view()
  watched = id
  subscribe()
  emit("threads")
end

local function status(name, message)
  state = { status = name, message = message }
  if name == "offline" then session = nil; close_view(true) end
  emit("connection")
end

function M.start()
  connection.start(status, function(s, data)
    session = s
    threads.shell(data, s.host, watched)
    s.rpc("orchestration.subscribeShell", {
      afterSequence = data.snapshotSequence, eventLogId = data.eventLogId,
    }, shell_event, true)
    subscribe()
    emit("threads")
  end)
end

function M.shutdown()
  close_view()
  connection.shutdown()
  watched = nil
  status("offline")
end

function M.load_earlier(id, cb)
  local v = current
  if not v or v.id ~= id or not v.cursor then return cb("No earlier history") end
  if v.loading then return cb("Already loading history") end
  v.loading = cb
  session.get(path(id) .. "/history?cursor=" .. vim.uri_encode(v.cursor, "rfc3986"), function(err, data)
    if v ~= current then return end
    v.loading = nil
    if err or not pcall(view.history, v, data) then return pcall(cb, err or "Invalid history page") end
    refresh(v)
    pcall(cb, nil)
  end)
end

local utf8 = (vim.lpeg.utfR(0, 0xd7ff) + vim.lpeg.utfR(0xe000, 0x10ffff))^0 * -vim.lpeg.P(1)

function M.send(id, text, cb)
  if not utf8:match(text) then return cb("Message is not valid UTF-8") end
  dispatch(id, "message.dispatch", {
    createdBy = "user", creationSource = "web", text = text, messageId = random_id(), attachments = {},
    deliveryIntent = "auto", dispatchMode = { type = "start_immediately" },
  }, cb)
end

function M.stop(id, cb) dispatch(id, "thread.stop", {}, cb) end

function M.settle(id, settled, cb)
  if settled then dispatch(id, "thread.settle", {}, cb)
  else dispatch(id, "thread.unsettle", { reason = "user" }, cb) end
end

function M.respond(id, request_id, decision, cb)
  dispatch(id, "runtime-request.respond", { requestId = request_id, decision = decision }, cb)
end

function M.answer(id, request_id, answers, cb)
  for _, answer in pairs(answers) do
    for _, text in ipairs(type(answer) == "table" and answer or { answer }) do
      if not utf8:match(text) then return cb("Answer is not valid UTF-8") end
    end
  end
  dispatch(id, "runtime-request.respond", { requestId = request_id, answers = answers }, cb)
end

-- These paths belong to the server, which may use Windows separators.
local function project_path(path)
  if path:match("^%a:[/\\]") then path = path:lower():gsub("\\", "/") end
  return vim.fs.normalize(path, { expand_env = false })
end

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

function M.create(opts, cb)
  if not utf8:match(opts.text) then return cb("Message is not valid UTF-8") end
  if not session then return cb("T3 is offline") end
  session.rpc("server.getConfig", vim.empty_dict(), function(err, config)
    if err then return cb(err) end
    local settings = config.settings
    local overrides = (settings.projectSettingsOverrides or {})[opts.project_id] or {}
    local project = threads.project(opts.project_id) or {}
    local legacy = not settings.projectSettingsFolded and project or {}
    local model = project_model(settings, overrides, overrides.defaultModelSelection or legacy.defaultModelSelection)
      or settings.defaultModelSelection
    if model and not enabled(settings, overrides, model.instanceId) then model = nil end
    local mode = overrides.defaultThreadEnvMode or legacy.defaultThreadEnvMode
    -- T3 uses the checkout for the first thread of a newly named project.
    if not mode and project.workspaceRoot and config.newProjectsRoot and
        vim.fs.dirname(project_path(project.workspaceRoot)) == project_path(config.newProjectsRoot) then
      if not threads.has_threads(opts.project_id) then mode = "local" end
    end
    mode = mode or settings.defaultThreadEnvMode
    if not model then
      for _, provider in ipairs(config.providers) do
        if provider.status == "ready" and enabled(settings, overrides, provider.instanceId) then
          for _, m in ipairs(provider.models) do
            if m.isDefault then model = { instanceId = provider.instanceId, model = m.slug }; break end
          end
        end
        if model then break end
      end
    end
    if not model then return cb("No default model available in T3") end
    session.rpc("orchestration.launchThread", {
      commandId = random_id(), projectId = opts.project_id, modelSelection = model,
      runtimeMode = overrides.defaultRuntimeMode or settings.defaultRuntimeMode,
      interactionMode = "default",
      workspaceStrategy = mode == "worktree" and { type = "worktree", baseRef = "HEAD" } or { type = "root" },
      generateTitle = true,
      title = vim.fn.strcharpart(vim.trim(opts.text):match("[^\n]+") or "New thread", 0, 80),
      initialMessage = { text = opts.text, attachments = {} },
    }, function(e, result) cb(e, result and result.threadId) end)
  end)
end

function M.step_detail(id, step_id, cb)
  if not session then return cb("T3 is offline") end
  local item = current and current.id == id and current.index and current.items[current.index[step_id]]
  session.rpc("orchestration.getTurnItem", {
    threadId = item and item.threadId or id, itemId = item and item.sourceItemId or step_id,
  }, function(err, data)
    if err then return cb(err) end
    local ok, step = pcall(entries.step, data.item)
    if not ok then return cb("Step detail unavailable") end
    cb(nil, { detail = step.detail, diff = step.diff })
  end)
end

function M.diff(id, cb)
  if not session then return cb("T3 is offline") end
  session.rpc("orchestration.getThreadProjection", { threadId = id, fields = { "runs", "checkpoints" },
    omitCheckpointFiles = true }, function(err, data)
    if err then return cb(err) end
    -- 0.1.17 rejects failed runs even when they have a ready checkpoint.
    local eligible, count = {}, 0
    for _, run in ipairs(data.runs) do
      eligible[run.id] = run.status == "completed" or run.status == "interrupted" or run.status == "cancelled"
    end
    for _, cp in ipairs(data.checkpoints) do
      if eligible[cp.runId] and (cp.status == "ready" or cp.status == "missing") then
        count = math.max(count, cp.appRunOrdinal or 0)
      end
    end
    session.rpc("orchestration.getFullThreadDiff", { threadId = id, toTurnCount = count }, function(e, result)
      if e then return cb(e) end
      local patches = { clean(result.diff) }
      for _, repo in ipairs(result.repositories or {}) do table.insert(patches, clean(repo.diff)) end
      cb(nil, table.concat(patches, "\n"))
    end)
  end)
end

vim.api.nvim_create_autocmd("VimLeavePre", { callback = M.shutdown })
return M
