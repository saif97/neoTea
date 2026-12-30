local config = require("neotea.config")
local connection = require("neotea.connection")
local entries = require("neotea.entries")
local clean = entries.clean
local models = require("neotea.models")
local threads = require("neotea.threads")
local view = require("neotea.view")
local M = {}
local listeners = { environments = {}, threads = {}, thread = {} }
-- Each one is { id, name, url, status, message, expires_at, store, link, session }. `session` is nil unless it is online.
local environments, stores, source = {}, {}, nil
-- `watched` is a public id. `current` is its view, with T3's own id and its environment.
local watched, current
local started = false

function M.on(event, fn)
  listeners[event][fn] = true
  return function() listeners[event][fn] = nil end
end

local function emit(event, ...)
  for fn in pairs(listeners[event]) do
    if not pcall(fn, ...) then vim.notify("Neotea " .. event .. " listener failed", vim.log.levels.ERROR) end
  end
end

-- The environment and T3's own id for a public id. Every call goes through this, and there is no default environment.
local function route(id)
  local name, own = (id or ""):match("^([^/]*)/(.+)$")
  for _, env in ipairs(environments) do
    if env.id == name then return env, own end
  end
end

local function online(id)
  local env, own = route(id)
  if not env then return nil, nil, "This is no longer in the list" end
  if not env.session then return nil, nil, env.name .. " is offline" end
  return env, own
end

function M.thread(id)
  local env, own = route(id)
  return env and env.store:get(own)
end
function M.threads() return threads.list(stores) end
function M.projects() return threads.projects(stores) end

local function random_id()
  return vim.text.hexencode(vim.uv.random(16)):lower()
end

local function dispatch(id, kind, fields, cb)
  local env, own, err = online(id)
  if not env then return cb(err) end
  fields.type, fields.commandId, fields.threadId = kind, random_id(), own
  env.session.rpc("orchestration.dispatchCommand", fields, cb)
end

local function visit(id, opened)
  local env, own = route(id)
  local r = env and env.store.rows[own]
  if not r or not env.store:get(own) then return end
  local at = r.updatedAt or r.latestRunCompletedAt or os.date("!%Y-%m-%dT%H:%M:%SZ")
  env.store:mark_visited(own, at)
  dispatch(id, "thread.visit", { visitedAt = at, opened = opened }, function() end)
end

local function close_view(keep)
  local old = current
  current = nil
  if old and old.cancel then old.cancel() end
  local thread = M.thread(watched)
  if thread then thread.queue = nil end
  if thread and not keep then
    thread.context, thread.loaded, thread.has_earlier, thread.entries = nil, false, false, {}
  end
  if old and old.loading then pcall(old.loading, "Thread disconnected") end
end

local function refresh(v)
  local thread = v.env.store:get(v.id)
  if thread then view.build(v, thread) end
  emit("thread", v.public)
end

local function path(id) return "threads/" .. vim.uri_encode(id, "rfc3986") end

local function subscribe()
  local env, own = online(watched)
  if not env or not env.store:get(own) or current then return end
  local v = { id = own, public = watched, env = env }
  current = v
  local function failed(message)
    v.failed = true
    local thread = env.store:get(v.id)
    thread.queue = nil
    if not thread.loaded then
      thread.entries = { { kind = "error", id = "load", title = "Could not load thread", text = message } }
    end
    emit("thread", v.public)
  end
  visit(v.public, true)
  local session = env.session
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
      if current ~= v or v.failed then return end
      if e then return failed(e) end
      if view.update(v, msg) then refresh(v) end
    end, true)
  end)
end

-- T3's id of the watched thread, if it is on this environment.
local function watched_on(env)
  local on, own = route(watched)
  return on == env and own or nil
end

local function shell_event(env, session, err, item)
  if err then return session.fail(err) end
  -- Repository enrichment arrives as a partial snapshot with no thread rows.
  if item.kind == "snapshot" and item.resolvedRepositoryIdentityRoots then return end
  if item.kind == "snapshot" then
    if watched_on(env) then close_view(true) end
    env.store:shell(item.snapshot, watched_on(env))
  else
    local changed, completed = env.store:update(item)
    if not changed then return end
    if completed and completed == watched_on(env) then visit(watched, false) end
  end
  if current and current.env == env and not env.store:get(current.id) then close_view() end
  subscribe()
  emit("threads")
end

local function connect(env)
  return connection.new(env, function(status, message)
    env.status, env.message = status, message
    if status == "offline" or status == "unpaired" then
      env.session = nil
      if current and current.env == env then close_view(true) end
    end
    emit("environments")
  end, function(session, snapshot)
    -- Keep the open thread's entries, unless another server has taken this name: they are not from it.
    env.store:shell(snapshot, env.server == session.server and watched_on(env) or nil)
    env.session, env.server = session, session.server
    session.rpc("orchestration.subscribeShell", {
      afterSequence = snapshot.snapshotSequence, eventLogId = snapshot.eventLogId,
    }, function(err, item) shell_event(env, session, err, item) end, true)
    subscribe()
    emit("threads")
  end)
end

local function stop()
  close_view()
  for _, env in ipairs(environments) do
    env.link.stop()
    env.session, env.status, env.message = nil, "offline", nil
  end
end

-- Take the list from setup(). If setup() ran again with another list while we are connected, connect to that one.
local function configure()
  if source == config.environments then return end
  local same = vim.deep_equal(source, config.environments)
  source = config.environments
  if same then return end
  stop()
  environments, stores = {}, {}
  for i, e in ipairs(source) do
    local env = { id = e.id, file = e.file, name = e.name, url = e.url, status = "offline" }
    env.store, env.link = threads.new(env), connect(env)
    environments[i], stores[i] = env, env.store
  end
  if started then
    M.start()
    emit("threads")
  end
end

function M.environments()
  configure()
  return vim.tbl_map(function(env)
    return { id = env.id, name = env.name, url = env.url, status = env.status, message = env.message, expires_at = env.expires_at }
  end, environments)
end

function M.started() return started end

function M.start()
  started = true
  configure()
  for _, env in ipairs(environments) do env.link.start() end
end

function M.shutdown()
  stop()
  started, watched = false, nil
  emit("environments")
end

function M.watch(id)
  configure()
  if watched == id and (not current or not current.failed) then return end
  close_view()
  watched = id
  subscribe()
  emit("threads")
end

-- A machine that asked for a pairing may have got one since, from another Neovim. Try it again if a token is saved.
function M.refresh()
  configure()
  if not started then return end
  for _, env in ipairs(environments) do
    if env.status == "unpaired" and connection.paired(env) then env.link.start() end
  end
end

function M.pair(environment_id, link, cb)
  configure()
  local env = route(environment_id .. "/pair")
  if not env then return cb("There is no such environment") end
  connection.pair(env, link, function(err)
    if err then return cb(err) end
    -- setup() may have run since. The machine is the same if it still has this id and address, even as another table.
    configure()
    local now
    for _, e in ipairs(environments) do
      if e.id == env.id and e.url == env.url then now = e end
    end
    if not now then return cb("This machine is no longer in setup()") end
    now.expires_at = env.expires_at or now.expires_at
    now.link.stop()
    now.session = nil
    if current and current.env == now then close_view(true) end
    now.link.start()
    cb()
  end)
end

function M.load_earlier(id, cb)
  local v = current
  if not v or v.public ~= id or not v.cursor then return cb("No earlier history") end
  if v.loading then return cb("Already loading history") end
  v.loading = cb
  v.env.session.get(path(v.id) .. "/history?cursor=" .. vim.uri_encode(v.cursor, "rfc3986"), function(err, data)
    if v ~= current then return end
    v.loading = nil
    if err or not pcall(view.history, v, data) then return pcall(cb, err or "Invalid history page") end
    refresh(v)
    pcall(cb, nil)
  end)
end

local utf8 = (vim.lpeg.utfR(0, 0xd7ff) + vim.lpeg.utfR(0xe000, 0x10ffff))^0 * -vim.lpeg.P(1)

local function message(id, text, queued, cb)
  if not utf8:match(text) then return cb("Message is not valid UTF-8") end
  dispatch(id, "message.dispatch", {
    createdBy = "user", creationSource = "web", text = text, messageId = random_id(), attachments = {},
    deliveryIntent = not queued and "auto" or nil,
    dispatchMode = { type = queued and "queue_after_active" or "start_immediately" },
  }, cb)
end

function M.send(id, text, cb) message(id, text, false, cb) end
function M.queue(id, text, cb) message(id, text, true, cb) end

function M.queued(id, run, action, text, cb)
  if action == "edit" then
    if not text:find("%S") or not utf8:match(text) then return cb("Invalid queued message") end
    return dispatch(id, "queued-run.edit", { runId = run, text = text }, cb)
  elseif action == "cancel" then
    return dispatch(id, "queued-run.cancel", { runId = run }, cb)
  elseif action == "start" then
    return dispatch(id, "queued-run.start", { runId = run }, cb)
  elseif action == "steer" then
    return dispatch(id, "queued-message.promote-to-steer", { queuedRunId = run, targetRunId = text }, cb)
  end
  cb("Unknown queue action")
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

-- T3's row for a thread or, for a new thread, its project. The id is public, and the machine must be online.
local function target(id)
  local env, own, err = online(id)
  if not env then return nil, nil, err end
  local row = env.store.rows[own]
  local project_id = row and row.projectId or own
  if not row and not env.store.projects[own] then return nil, nil, "This is no longer in the list" end
  return env, row, project_id
end

local function completion_target(id)
  local env, row, project_id = target(id)
  if not env then return nil, nil, nil, project_id end
  local project = env.store.projects[project_id]
  local cwd = (row and row.worktreePath) or (project and project.workspaceRoot)
  local instance = row and (row.providerInstanceId or row.modelSelection.instanceId)
  return env, cwd, instance, project_id
end

-- The paths and provider catalog belong to this thread's machine, even for a local Neovim.
function M.complete(id, choice, prefix, query, cb)
  local env, cwd, provider, project_id = completion_target(id)
  if not env then return cb(project_id) end
  if not cwd then return cb("No project folder") end
  local session = env.session
  local function stale()
    local current, path, instance = completion_target(id)
    return current ~= env or session ~= env.session or path ~= cwd or instance ~= provider
  end
  if prefix == "@" then
    return session.rpc("projects.searchEntries", { cwd = cwd, query = query, limit = 80, kind = "file" }, function(err, result)
      if stale() then return cb("Workspace changed") end
      if err and env.url and err:find("filesystem:read", 1, true) then
        return cb("Pair again for file search with :NeoteaPair " .. env.name, nil, true)
      end
      if err then return cb(err) end
      local out = {}
      for _, file in ipairs(result.entries or {}) do
        if type(file.path) == "string" and not file.path:find("%c") then
          out[#out + 1] = { word = "@" .. file.path }
        end
      end
      cb(nil, out)
    end)
  end
  local function catalog(instance)
    if not instance or stale() then return cb("Provider unavailable") end
    session.rpc("server.refreshProviders", { instanceId = instance, cwd = cwd, workspaceSnapshotsOnDemand = true },
      function(err, result)
        if stale() then return cb("Workspace changed") end
        if err then return cb(err) end
        local out = {}
        for _, provider in ipairs(result.providers or {}) do
          if provider.instanceId == instance then
            local source = provider
            for _, snapshot in ipairs(provider.workspaceSnapshots or {}) do
              if snapshot.cwd == cwd then source = snapshot break end
            end
            local skills = prefix == "$"
            local key = skills and "skills" or "slashCommands"
            for _, item in ipairs(source[key] or provider[key] or {}) do
              local name = clean(item.name)
              if name ~= "" and not name:find("%s") and vim.startswith(name:lower(), query:lower())
                and (not skills or (item.enabled and item.userInvocable ~= false)) then
                out[#out + 1] = { word = prefix .. name, menu = clean(item.shortDescription or item.description):gsub("%s+", " ") }
              end
            end
          end
        end
        cb(nil, out)
      end)
  end
  if provider then return catalog(provider) end
  session.rpc("server.getConfig", vim.empty_dict(), function(err, server)
    if err then return cb(err) end
    local scope = models.scope(server, project_id, env.store.projects[project_id])
    local model, _, why = models.start(scope, models.default_model(scope), nil, { model = choice.model })
    if why then return cb(why) end
    catalog(model and model.instanceId)
  end)
end

-- What may be chosen on the machine of a thread, or of a project for a thread not created yet. `choice` is what the
-- draft of that new thread holds: { model, effort, mode }, as handed out here. Ids are opaque and go to choose() and create().
-- models[] = { id, name, provider, kind, short, legacy, current }
-- efforts[] = { id, name, current }      -- nil when the model in effect has none
-- modes[]   = { id, name, description, unsafe, current }
-- model     = the model in effect, shaped like models[]
function M.options(id, choice, cb)
  local env, row, project_id = target(id)
  if not env then return cb(project_id) end
  env.session.rpc("server.getConfig", vim.empty_dict(), function(err, server)
    if err then return cb(err) end
    if not pcall(function()
      cb(nil, models.options(models.scope(server, project_id, env.store.projects[project_id]), row, choice))
    end) then cb("Invalid T3 settings") end
  end)
end

-- T3 names the thread in its refusals: "Thread thread:project:... has an active turn. Stop the current turn to ...".
local function short(err)
  return err and (err:gsub("^Thread %S+ ", "This thread "))
end

-- Change the model, its effort or the permission mode of a thread. `value` is an id from options().
-- cb(err, note): the note says what else changed, such as an effort the new model does not have.
function M.choose(id, what, value, cb)
  local env, row, project_id = target(id)
  if not env then return cb(project_id) end
  if not row then return cb("This is no longer in the list") end
  if what == "mode" then
    if not vim.tbl_contains(vim.tbl_map(function(m) return m.id end, models.modes), value) then
      return cb("Unknown permission mode")
    end
    return dispatch(id, "thread.runtime-mode.set", { runtimeMode = value }, function(e) cb(short(e)) end)
  end
  env.session.rpc("server.getConfig", vim.empty_dict(), function(err, server)
    if err then return cb(err) end
    local scope = models.scope(server, project_id, env.store.projects[project_id])
    local ok, selection, note = pcall(models.change, scope, row, what, value)
    if not ok then return cb("Invalid T3 settings") end
    if not selection then return cb(note) end
    dispatch(id, "thread.model-selection.set", { modelSelection = selection }, function(e) cb(short(e), not e and note or nil) end)
  end)
end

-- `opts.model`, `opts.effort` and `opts.mode` are ids from options(). With none, T3's defaults are used.
function M.create(opts, cb)
  if not utf8:match(opts.text) then return cb("Message is not valid UTF-8") end
  local env, project_id, offline = online(opts.project_id)
  if not env then return cb(offline) end
  local session = env.session
  session.rpc("server.getConfig", vim.empty_dict(), function(err, server)
    if err then return cb(err) end
    local project = env.store.projects[project_id] or {}
    local scope = models.scope(server, project_id, project)
    local settings = scope.settings
    local mode = scope.overrides.defaultThreadEnvMode or scope.legacy.defaultThreadEnvMode
    -- T3 uses the checkout for the first thread of a newly named project.
    if not mode and project.workspaceRoot and server.newProjectsRoot and
        vim.fs.dirname(project_path(project.workspaceRoot)) == project_path(server.newProjectsRoot) then
      if not env.store:has_threads(project_id) then mode = "local" end
    end
    mode = mode or settings.defaultThreadEnvMode
    local model, runtime, why = models.start(scope, models.default_model(scope), models.default_mode(scope), opts)
    if why then return cb(why) end
    if not model then return cb("No default model available in T3") end
    session.rpc("orchestration.launchThread", {
      commandId = random_id(), projectId = project_id, modelSelection = model, runtimeMode = runtime,
      interactionMode = "default",
      workspaceStrategy = mode == "worktree" and { type = "worktree", baseRef = "HEAD" } or { type = "root" },
      generateTitle = true,
      title = vim.fn.strcharpart(vim.trim(opts.text):match("[^\n]+") or "New thread", 0, 80),
      initialMessage = { text = opts.text, attachments = {} },
    }, function(e, result) cb(e, result and env.store:public(result.threadId)) end)
  end)
end

function M.step_detail(id, step_id, cb)
  local env, own, offline = online(id)
  if not env then return cb(offline) end
  local item = current and current.public == id and current.index and current.items[current.index[step_id]]
  env.session.rpc("orchestration.getTurnItem", {
    threadId = item and item.threadId or own, itemId = item and item.sourceItemId or step_id,
  }, function(err, data)
    if err then return cb(err) end
    local ok, step = pcall(entries.step, data.item)
    if not ok then return cb("Step detail unavailable") end
    cb(nil, { detail = step.detail, diff = step.diff })
  end)
end

function M.diff(id, cb)
  local env, own, offline = online(id)
  if not env then return cb(offline) end
  local session = env.session
  session.rpc("orchestration.getThreadProjection", { threadId = own, fields = { "runs", "checkpoints" },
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
    session.rpc("orchestration.getFullThreadDiff", { threadId = own, toTurnCount = count }, function(e, result)
      if e then return cb(e) end
      local patches = { clean(result.diff) }
      for _, repo in ipairs(result.repositories or {}) do table.insert(patches, clean(repo.diff)) end
      cb(nil, table.concat(patches, "\n"))
    end)
  end)
end

vim.api.nvim_create_autocmd("VimLeavePre", { callback = M.shutdown })
return M
