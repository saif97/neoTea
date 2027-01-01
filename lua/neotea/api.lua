-- The contract between the core and the interface, and what a config may call. Callbacks and events run on the main loop.
-- In `cb(err, result)`, `err` is a string fit to show the user, or nil.
--
-- Thread and project ids are opaque and unique across machines. Every call finds its machine from the id, and there is
-- no default one. Request, entry and step ids are T3's own: they are unique within a thread only.
--
-- Threads of a machine that goes offline stay in the list as they last were. Calls on them fail at once with
-- "<name> is offline".
--
--   Environment = {
--     id,          -- opaque; the same as Thread.environment
--     name, url,   -- from setup(); no url means this machine, which needs no pairing
--     status,      -- "connecting"|"online"|"offline"|"unpaired"; unpaired = only a new :NeoteaPair helps (never paired, expired,
--                  -- revoked, or another server answers at that address)
--     message,     -- why it is offline or unpaired, fit to show
--     expires_at,  -- epoch seconds when a paired machine must be paired again
--   }
--
--   Thread = {
--     id, title, project_id, project,          -- project = title
--     branch, worktree,                        -- string?, boolean
--     environment, host,                       -- the environment's id and its name
--     status,       -- "working"|"needs"|"failed"|"done"|"idle"; done = finished and not yet visited
--     settled,      -- boolean
--     activity_at,  -- epoch seconds
--     model, effort, mode,                     -- display strings: "Opus 5.6", "medium", "Supervised"
--     provider,                                -- "claude"|"codex"|"cursor"|"other"
--     pr,           -- number?
--     context,      -- { used, max }?          (only while watched)
--     changes,      -- { added, removed }?     (when known) by this thread's own turns; see api.changes for the folder
--     parent,       -- id?: the thread that started this one, for a subagent
--     subagents,    -- { key, id, title, running, at }[], running ones first, then newest. at = started, or ended. No id if its
--                   -- thread is gone. (only while watched)
--     loaded,       -- boolean: entries are present
--     has_earlier,  -- boolean
--     active_run, active_status, -- id and status of the latest active, non-queued run in the thread stream, if any
--     queue_held,   -- true if any queued run is paused, including hidden runs
--     suggestion,   -- string?: the message T3 suggests next, for the latest run once it completed (only while watched)
--     queue,        -- QueueItem[] sorted by position then ordinal, nil when unwatched or disconnected
--     entries,      -- Entry[], oldest first
--   }
--
--   QueueItem = {
--     id, message, updated, -- run id, user message id, message updatedAt (if present)
--     text, held,           -- cleaned text, whether this run is paused
--     position, ordinal,    -- queue position (defaults to run ordinal), run ordinal
--     editable,             -- complete text unchanged by cleaning, no extra context
--     own_turn,             -- fresh context or an output schema requires a separate turn
--   }
--
--   Entry =
--       { kind = "user", id, text, at, attachments = { id, name, size, kind }[] }
--     | { kind = "assistant", id, text, at, streaming }
--     | { kind = "work", id, running, seconds, steps = Step[] }
--     | { kind = "approval", id, request_id, title, detail, notes, escapes, command, pending, outcome }
--         -- notes: optional lines for the app, reason, full access override and option warnings.
--         -- command: detail is a shell command. outcome: "approved"|"declined"|"closed", nil while pending
--     | { kind = "question", id, request_id, questions, pending, outcome }
--         -- questions: { id, header, text, options = { label, description, value, display_value, escapes }[], escapes, multiple, required, custom, minimum, maximum, answer }[]
--         -- value: opaque, sent back by api.answer. display_value: escaped when different from label. outcome: "answered"|"closed", nil while pending
--     | { kind = "error", id, title, text }
--     | { kind = "note", id, text }            -- "Context compacted (189K → 9.8K)", "Stopped"
--
--   -- On approvals, questions and options, escapes optionally maps each field name to
--   -- { first, last }[] of generated escapes, in 1-based inclusive bytes of the displayed string.
--
--   Step = { id, kind = "command"|"edit"|"read"|"search"|"tool"|"thinking"|"text", label, status, detail, diff, deferred }
--     -- status: T3's own, "pending"|"running"|"waiting"|"completed"|"failed"|"cancelled"|"interrupted"
--     -- deferred: T3 left the body out of the snapshot. Fetch it with api.step_detail when the step is unfolded.
--
-- A finished run shows as in T3's web client: the user's message, one folded `work` entry, the final reply. Text written
-- midway goes in the fold as a `text` step. A running run shows its text and steps in order. Ids are stable across
-- updates, so that folds can be keyed on them. Unknown item types become a `tool` step or are skipped.
--
--   Attachment = {
--     id, name, size, kind,   -- kind = "image"|"file"
--     path, host, environment,
--     state,                  -- "reading"|"uploading"|"ready"|"failed"
--     progress,               -- 0 to 1
--     error,                  -- why it failed, fit to show
--   }
--
--   Options = {
--     models,   -- { id, name, provider, kind, short, legacy, current }[]: ready providers that are on, no hidden models, in T3's order
--     efforts,  -- { id, name, current }[], or nil: the levels the model in effect really has, without prompt-injected ones
--     modes,    -- { id, name, description, unsafe, current }[]: what the provider supports, the safest first. unsafe = full access
--     model,    -- the model in effect, shaped like models[]: the thread's own, or the draft's, or T3's default
--   }
--
-- `current` marks what is really in effect: for a thread, what it has; for a new thread, only what its draft was given.
-- So T3's default mode is never presented as a pick.
local attachments = require("neotea.attachments")
local cache = require("neotea.cache")
local config = require("neotea.config")
local connection = require("neotea.connection")
local entries = require("neotea.entries")
local clean = entries.clean
local models = require("neotea.models")
local threads = require("neotea.threads")
local view = require("neotea.view")
local M = {}
local listeners = { environments = {}, threads = {}, thread = {}, attachment = {} }
-- Each one is { id, name, url, status, message, expires_at, store, link, session }. `session` is nil unless it is online.
local environments, stores, source = {}, {}, nil
-- `watched` is a public id. `current` is its view, with T3's own id and its environment.
local watched, current
local started = false

-- Events: "environments" (), "threads" (), "thread" (id) and "attachment" (attachment), when its state or progress
-- changed. Returns a function that unsubscribes.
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

-- Thread or nil. Also finds subagents' threads.
function M.thread(id)
  local env, own = route(id)
  return env and env.store:get(own)
end
-- Thread[] of all machines, newest activity first. No subagent, archived or deleted threads.
function M.threads() return threads.list(stores) end
-- { id, title, root, environment, host }[] of all machines, by title.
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
  if old and old.unsuggest then old.unsuggest() end
  if old and old.cancel then old.cancel() end
  if old and old.changed and old.server and old.sequence then cache.save(old.server, old.id, view.save(old)) end
  local thread = M.thread(watched)
  if thread then thread.queue, thread.suggestion = nil, nil end
  if thread and not keep then
    thread.context, thread.subagents, thread.loaded, thread.has_earlier, thread.entries = nil, nil, false, false, {}
  end
  if old and old.loading then pcall(old.loading, "Thread disconnected") end
end

local function refresh(v)
  local thread = v.env.store:get(v.id)
  if thread then view.build(v, thread) end
  v.changed = true
  emit("thread", v.public)
end

local function path(id) return "threads/" .. vim.uri_encode(id, "rfc3986") end

-- Show the copy we have of a thread. Whether there is one.
local function restore(v)
  local saved = v.server and cache.load(v.server, v.id)
  if not saved then return false end
  local thread = v.env.store:get(v.id)
  if not pcall(function()
    view.restore(v, saved)
    view.build(v, thread)
  end) then
    cache.forget(v.server, v.id)
    return false
  end
  return true
end

-- As T3's apps do: show the copy we have at once, then ask only for what came after it. The server sends a new
-- snapshot instead if that is too much, or if its history is another one.
local function subscribe()
  local env, own = route(watched)
  local thread = env and env.store:get(own)
  if not thread or current then return end
  local v = { id = own, public = watched, env = env, server = env.server }
  if not env.session then
    if not thread.loaded and restore(v) then
      thread.queue = nil
      emit("thread", v.public)
    end
    return
  end
  current = v
  -- The next try starts from a snapshot, in case the copy is the reason.
  local function drop()
    v.sequence = nil
    if v.server then cache.forget(v.server, v.id) end
  end
  local function failed(message)
    drop()
    v.failed = true
    local now = env.store:get(v.id)
    now.queue, now.suggestion = nil, nil
    -- Below what is shown, which may be old.
    now.entries = vim.tbl_filter(function(e) return e.id ~= "load" end, now.entries)
    table.insert(now.entries, { kind = "error", id = "load", text = message,
      title = now.loaded and "Could not update thread" or "Could not load thread" })
    emit("thread", v.public)
  end
  visit(v.public, true)
  local session = env.session
  -- Null takes the last one back. Without this stream there is just no suggestion, so an error is no news.
  v.unsuggest = session.rpc("orchestration.subscribePromptSuggestion", { threadId = v.id }, function(_, suggestion)
    if current ~= v or v.failed then return end
    v.suggestion = suggestion
    local now = env.store:get(v.id)
    if not now or not v.index then return end -- not loaded yet: build() adds it
    local text = view.suggestion(v)
    if text == now.suggestion then return end
    now.suggestion = text
    emit("thread", v.public)
  end, true)
  local load
  local function follow(resumed)
    v.cancel = session.rpc("orchestration.subscribeThread", {
      threadId = v.id, afterSequence = v.sequence, eventLogId = v.log,
      acceptBoundedSnapshot = true, requestCompletionMarker = true,
    }, function(e, msg)
      if current ~= v or v.failed then return end
      if e and resumed then
        drop()
        return load()
      end
      if e then return failed(e) end
      if view.update(v, msg) then refresh(v) end
    end, true)
  end
  function load()
    session.get(path(v.id) .. "/bounded", function(err, data)
      if current ~= v then return end
      if err or not pcall(view.snapshot, v, data) then
        return failed(err or "Invalid T3 snapshot")
      end
      refresh(v)
      if current == v then follow() end
    end)
  end
  if restore(v) then
    emit("thread", v.public)
    if current ~= v then return end
    if view.resumable(v) then return follow(true) end
  end
  load()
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
  if item.kind == "thread.removed" and session.server then cache.forget(session.server, item.threadId) end
  subscribe()
  emit("threads")
end

---------------------------------------------------------------- attachments
-- Files of this Neovim for a message on one machine, `environment`. Whoever holds one lists it again when it asks for
-- more or sends. An upload goes only to its own machine.
-- The order is that of T3's web client: attachments.createUploadUrl, a POST of the bytes to the signed address (which takes
-- no token), at send assets.createUrl to see that T3 still has it, then the message. The send claims the uploads for the
-- thread. attachments.delete follows, which does nothing to a claimed one.
-- `state` is "reading", "uploading", "ready" or "failed".
local held = {} -- every attachment not yet sent or removed, so that none is left on a server
local UPLOAD = "^/api/attachments/upload/[%w%._-]+$"
local ASSET = "^/api/assets/[%w%._-]+/[^/\\?#%s%c]+$"

local function env_of(a)
  for _, env in ipairs(environments) do
    if env.id == a.environment then return env end
  end
end

local function change(a) emit("attachment", a) end

local function finish(a, state, err)
  a.state, a.error, a.cancel = state, err, nil
  if state == "ready" then a.progress = 1 end
  local waiting = a.waiting
  a.waiting = {}
  change(a)
  for _, fn in ipairs(waiting) do fn() end
end

-- Delete the upload on its machine, as T3's clients do. If the machine is not there, its own sweep does it.
local function release(a)
  local id, env = a.remote, env_of(a)
  a.remote = nil
  if id and env and env.session then env.session.rpc("attachments.delete", { attachmentId = id }, function() end) end
end

local function upload(a)
  local env = env_of(a)
  release(a)
  if not env or not env.session then return finish(a, "failed", ((env or {}).name or "The machine") .. " is offline") end
  a.state, a.progress, a.error = "uploading", 0, nil
  change(a)
  local input = { name = a.name, mimeType = a.mime, sizeBytes = a.size }
  if a.kind == "file" then input.type = "file" end
  local job, stop = {}, nil
  a.job = job
  a.cancel = function()
    a.job = nil
    if stop then stop() end
  end
  local function over(err)
    if a.job ~= job then return end
    a.job = nil
    if err then release(a) end
    finish(a, err and "failed" or "ready", err)
  end
  env.session.rpc("attachments.createUploadUrl", input, function(err, minted)
    local id = type(minted) == "table" and minted.attachmentId
    local url = type(minted) == "table" and minted.relativeUrl
    local valid = not err and type(id) == "string" and id:match("^[%w_-]+$") and #id <= 256 and type(url) == "string"
      and url:match(UPLOAD) and not url:find("/%.%.?$")
    -- Taken off while T3 was making the address: T3 does not keep one that is not used.
    if a.job ~= job then
      if valid and env.session then env.session.rpc("attachments.delete", { attachmentId = id }, function() end) end
      return
    end
    if not valid then return over(err or "Invalid T3 response") end
    a.remote = id
    stop = env.session.upload(url, attachments.source(a), function(sent)
      if a.job ~= job then return end
      a.progress = sent / a.size
      change(a)
    end, over)
  end)
end

-- The machine went away: what was on its way did not arrive.
local function lost(env)
  for a in pairs(held) do
    if a.environment == env.id and a.state == "uploading" then
      if a.cancel then a.cancel() end
      a.remote = nil
      finish(a, "failed", env.name .. " went offline")
    end
  end
end

-- The biggest plain file the machine takes, as it says, or nil.
local function file_limit(server)
  local caps = type(server.environment) == "table" and server.environment.capabilities
  local files = type(caps) == "table" and caps.fileAttachments
  local max = type(files) == "table" and tonumber(files.maxUploadBytes)
  return max and math.min(max, attachments.max.direct)
end

-- Read a file for a thread, or for a project that has no thread yet. `current` is what the draft holds. Refusals come
-- first, with T3's words: `cb(err)`. Then `cb(nil, attachment)` at once, and the file is read and sent behind it.
function M.attach(id, path, current, cb)
  local env, _, offline = online(id)
  if not env then return cb(offline) end
  local session = env.session
  session.rpc("server.getConfig", vim.empty_dict(), function(err, server)
    if err then return cb(err) end
    if env.session ~= session then return cb(env.name .. " went offline") end
    local file, why = attachments.inspect(path, file_limit(server))
    if not file then return cb(why) end
    for _, a in ipairs(current) do
      if a.path == file.path then return cb(("'%s' is already attached."):format(file.name)) end
    end
    why = attachments.check(current, file)
    if why then return cb(why) end
    local a = vim.tbl_extend("force", file, { id = random_id(), environment = env.id, host = env.name, state = "reading",
      progress = 0, waiting = {} })
    held[a] = true
    cb(nil, a)
    change(a)
    a.cancel = attachments.hash(a, function(e, hash)
      a.cancel = nil
      if e then return finish(a, "failed", e) end
      a.hash = hash
      upload(a)
    end)
  end)
end

-- The image on the clipboard, for the same.
function M.attach_clipboard(id, current, cb)
  local env, _, offline = online(id)
  if not env then return cb(offline) end
  attachments.clipboard(function(err, path)
    if err then return cb(err) end
    M.attach(id, path, current, function(e, a)
      if a then a.temp = true elseif e then vim.uv.fs_unlink(path) end
      cb(e, a)
    end)
  end)
end

-- The bytes of an image in a message of thread `id`, from its machine.
local function fetch(id, a, cb)
  local env, _, offline = online(id)
  if not env then return cb(offline) end
  local session = env.session
  session.rpc("assets.createUrl", { resource = { _tag = "attachment", attachmentId = a.id } }, function(err, made)
    if err then return cb(err) end
    local url = type(made) == "table" and made.relativeUrl
    if type(url) ~= "string" or not url:match(ASSET) then return cb("Invalid T3 response") end
    session.download(url, cb)
  end)
end

-- The picture in an image attachment, as PNG: one of a draft, which is a file here, or one in a message of thread `id`.
-- `cb(err, png)`.
function M.image(id, a, cb)
  local function got(err, bytes)
    if err then return cb(err) end
    attachments.png(bytes, cb)
  end
  if a.path then return attachments.read_image(a.path, got) end
  fetch(id, a, got)
end

-- An image in a message as it was sent, in a temporary file. `cb(err, path)`.
function M.image_file(id, a, cb)
  fetch(id, a, function(err, bytes)
    if err then return cb(err) end
    cb(attachments.save_image(bytes))
  end)
end

-- Take one off: stop it, and delete it from its machine.
function M.detach(a)
  if not held[a] then return end
  held[a], a.dead = nil, true
  if a.cancel then a.cancel() end
  release(a)
  if a.temp then vim.uv.fs_unlink(a.path) end
end

-- Wait until none is being read or sent.
local function settled(list, cb)
  local function check()
    for _, a in ipairs(list) do
      if a.state == "reading" or a.state == "uploading" then
        a.waiting[#a.waiting + 1] = check
        return
      end
    end
    cb()
  end
  check()
end

local function each(list, fn, done, i)
  i = i or 1
  if not list[i] then return done() end
  fn(list[i], function(err)
    if err then return done(err) end
    each(list, fn, done, i + 1)
  end)
end

local function wire(a)
  local item = { type = a.kind, id = a.remote, name = a.name, mimeType = a.mime, sizeBytes = a.size }
  -- Older clients and servers refuse a size past the usual cap, so T3 writes the real one apart.
  if a.kind == "file" and a.size > attachments.max.file then item.sizeBytes, item.fullSizeBytes = attachments.max.file, a.size end
  return item
end

-- Make what a send needs of its attachments and give their wire form: retry the failed, wait for the rest, refuse a
-- file that changed, and see that T3 still has each upload. `cb(err, items)`; nothing is changed on failure but the states.
local function prepare(env, list, cb)
  if #list == 0 then return cb(nil, {}) end
  for _, a in ipairs(list) do
    if a.environment ~= env.id then
      return cb(("'%s' was attached for %s, not %s."):format(a.name, a.host, env.name))
    end
  end
  local why = attachments.check(list)
  if why then return cb(why) end
  for _, a in ipairs(list) do
    if a.state == "failed" and not a.changed then upload(a) end
  end
  local function problem(a)
    return ("Attachment '%s' failed to upload: %s"):format(a.name, a.error or "unknown error")
  end
  local function ready(check)
    settled(list, function()
      for _, a in ipairs(list) do
        if a.state ~= "ready" then return cb(problem(a)) end
      end
      check()
    end)
  end
  ready(function()
    each(list, function(a, nxt)
      attachments.changed(a, function(changed)
        if not changed then return nxt() end
        a.changed = true
        release(a)
        finish(a, "failed", "it changed since you attached it. Remove it and attach it again")
        nxt(problem(a))
      end)
    end, function(err)
      if err then return cb(err) end
      -- An upload T3 no longer has is made again, from the same file.
      local missing = false
      each(list, function(a, nxt)
        local current = env_of(a)
        if not current or not current.session then return nxt(env.name .. " is offline") end
        current.session.rpc("assets.createUrl", { resource = { _tag = "attachment", attachmentId = a.remote } }, function(e, _, tag)
          if tag == "AssetAttachmentNotFoundError" then
            missing = true
            upload(a)
          elseif e then
            return nxt("Attachment '" .. a.name .. "' could not be checked: " .. e)
          end
          nxt()
        end)
      end, function(e)
        if e then return cb(e) end
        local function done()
          local items = {}
          for _, a in ipairs(list) do items[#items + 1] = wire(a) end
          cb(nil, items)
        end
        if missing then return ready(done) end
        done()
      end)
    end)
  end)
end

-- After a send T3 holds its own copy.
local function consumed(list) for _, a in ipairs(list) do M.detach(a) end end

local function connect(env)
  return connection.new(env, function(status, message)
    env.status, env.message = status, message
    if status == "offline" or status == "unpaired" then
      env.session = nil
      lost(env)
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
    lost(env)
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

-- Environment[] in the order of setup().
function M.environments()
  configure()
  return vim.tbl_map(function(env)
    return { id = env.id, name = env.name, url = env.url, status = env.status, message = env.message, expires_at = env.expires_at }
  end, environments)
end

-- Whether start() ran and shutdown() has not.
function M.started() return started end

-- Connect. Safe to call twice.
function M.start()
  started = true
  configure()
  for _, env in ipairs(environments) do env.link.start() end
end

-- Close sockets, timers and jobs.
function M.shutdown()
  -- Nothing here outlives Neovim, so what is on a machine for it is deleted, while the sockets are still open.
  for a in pairs(held) do M.detach(a) end
  stop()
  started, watched = false, nil
  emit("environments")
end

-- Keep this thread's entries live. Replaces the previous watch; nil stops.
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

-- Drop the connection and start a new one, which reads the token again.
local function restart(env)
  env.link.stop()
  env.session = nil
  lost(env)
  if current and current.env == env then close_view(true) end
  env.link.start()
end

-- Connect to a machine again, now.
function M.reconnect(environment_id)
  configure()
  local env = route(environment_id .. "/-")
  if env and started then restart(env) end
end

-- Delete the token of a paired machine and disconnect. `cb(err)`.
function M.forget(environment_id, cb)
  configure()
  local env = route(environment_id .. "/-")
  if not env then return cb("There is no such environment") end
  local err = connection.forget(env)
  if err then return cb(err) end
  if started then restart(env) end
  cb()
end

-- Trade a link from `t3 pair` for a token, then connect.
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
    restart(now)
    cb()
  end)
end

function M.load_earlier(id, cb)
  local v = current
  if not v or v.public ~= id or not v.cursor then return cb("No earlier history") end
  if v.loading then return cb("Already loading history") end
  v.loading = cb
  local index = v.index -- a new one comes with each snapshot
  v.env.session.get(path(v.id) .. "/history?cursor=" .. vim.uri_encode(v.cursor, "rfc3986"), function(err, data)
    if v ~= current then return end
    v.loading = nil
    if v.index ~= index then return pcall(cb, "The history changed, try again") end
    if err or not pcall(view.history, v, data) then return pcall(cb, err or "Invalid history page") end
    refresh(v)
    pcall(cb, nil)
  end)
end

local utf8 = (vim.lpeg.utfR(0, 0xd7ff) + vim.lpeg.utfR(0xe000, 0x10ffff))^0 * -vim.lpeg.P(1)

-- `list` is the attachments to send with it: it waits for their uploads, and keeps all of them if it fails.
local function message(id, text, queued, cb, list)
  if not utf8:match(text) then return cb("Message is not valid UTF-8") end
  list = list or {}
  local env, _, offline = online(id)
  if not env then return cb(offline) end
  prepare(env, list, function(err, items)
    if err then return cb(err) end
    dispatch(id, "message.dispatch", {
      createdBy = "user", creationSource = "web", messageId = random_id(), attachments = items,
      text = #items > 0 and not text:find("%S") and attachments.only or text,
      deliveryIntent = not queued and "auto" or nil,
      dispatchMode = { type = queued and "queue_after_active" or "start_immediately" },
    }, function(e, result)
      if not e then consumed(list) end
      cb(e, result)
    end)
  end)
end

-- Start a turn, or steer the running one. queue() leaves the message for after it, on an existing thread.
function M.send(id, text, cb, list) message(id, text, false, cb, list) end
function M.queue(id, text, cb, list) message(id, text, true, cb, list) end

-- `run` is the id of a queue item. "edit" takes the new text, "steer" the id of the active run, "start" and "cancel" nil.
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

-- `decision` is "accept" or "decline".
function M.respond(id, request_id, decision, cb)
  dispatch(id, "runtime-request.respond", { requestId = request_id, decision = decision }, cb)
end

-- `answers` maps a question's id to an option's value or typed text, or to a list of them.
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

-- `id` and `choice` are as for options(). `prefix` is "@", "/" or "$", and `query` leaves it out. Returns { word, menu? }[].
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
-- The result is Options, above.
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

-- T3 wants the new thread's id from us when its first message has uploads, since it claims them for that thread.
local function uuid()
  local b = { vim.uv.random(16):byte(1, 16) }
  b[7], b[9] = b[7] % 16 + 64, b[9] % 64 + 128
  return (("%02x"):rep(16):format(unpack(b)):gsub("^(........)(....)(....)(....)", "%1-%2-%3-%4-"))
end

local function launch(env, project_id, opts, items, cb)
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
      threadId = #items > 0 and uuid() or nil,
      interactionMode = "default",
      workspaceStrategy = mode == "worktree" and { type = "worktree", baseRef = "HEAD" } or { type = "root" },
      generateTitle = true,
      title = vim.fn.strcharpart(vim.trim(opts.text):match("[^\n]+") or "New thread", 0, 80),
      initialMessage = { text = #items > 0 and not opts.text:find("%S") and attachments.only or opts.text, attachments = items },
    }, function(e, result) cb(e, result and env.store:public(result.threadId)) end)
  end)
end

-- `opts.model`, `opts.effort` and `opts.mode` are ids from options(). With none, T3's defaults are used.
-- `opts.attachments` go with the first message, as for send().
-- What the machine does not offer is refused before anything is sent. The result is the new thread's id.
function M.create(opts, cb)
  if not utf8:match(opts.text) then return cb("Message is not valid UTF-8") end
  local env, project_id, offline = online(opts.project_id)
  if not env then return cb(offline) end
  local list = opts.attachments or {}
  prepare(env, list, function(err, items)
    if err then return cb(err) end
    if not env.session then return cb(env.name .. " is offline") end
    launch(env, project_id, opts, items, function(e, id)
      if not e then consumed(list) end
      cb(e, id)
    end)
  end)
end

-- { detail, diff } of a step with `deferred`.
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

-- Unified patch text for the whole thread.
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

---------------------------------------------------------------- details
-- Each takes the id of a thread, or of a project for a thread that does not exist yet. `machine` also takes a machine's.

-- The load of its machine: `cpu` from 0 to 1, `memory` and `disk` as { used, total } in bytes. Nil for what T3 can't tell.
function M.machine(id, cb)
  local env, _, offline = online(id:find("/") and id or id .. "/-")
  if not env then return cb(offline) end
  env.session.rpc("server.getHostResources", vim.empty_dict(), function(err, r)
    if err then return cb(err) end
    local function amount(free, total)
      free, total = tonumber(free), tonumber(total)
      return free and total and total > 0 and { used = math.max(0, total - free), total = total } or nil
    end
    cb(nil, { cpu = tonumber(r.cpuUtilization), memory = amount(r.availableMemoryBytes, r.totalMemoryBytes),
      disk = amount(r.diskFreeBytes, r.diskTotalBytes) })
  end)
end

-- What is left of the limits of its provider, as { name, left } with `left` from 0 to 100. Empty if T3 has no numbers.
function M.limits(id, cb)
  local env, _, instance, offline = completion_target(id)
  if not env then return cb(offline) end
  env.session.rpc("server.getConfig", vim.empty_dict(), function(err, server)
    if err then return cb(err) end
    local out = {}
    for _, provider in ipairs(server.providers or {}) do
      local limits = provider.instanceId == instance and provider.usageLimits
      for _, w in ipairs(type(limits) == "table" and limits.windows or {}) do
        local used = tonumber(w.usedPercent)
        if used then out[#out + 1] = { name = clean(w.label), left = math.max(0, math.min(100, 100 - used)) } end
      end
    end
    cb(nil, out)
  end)
end

-- What its folder has against the base branch, committed or not: { added, removed, base, patch }, or nil where there is
-- nothing to compare with. `patch` is there only if asked for.
function M.changes(id, cb, patch)
  local env, cwd, _, offline = completion_target(id)
  if not env then return cb(offline) end
  if not cwd then return cb("No project folder") end
  env.session.rpc("review.getDiffPreview", { cwd = cwd, sourceKind = "branch-range", metadataOnly = not patch or nil },
    function(err, r)
      if err then return cb(err) end
      for _, source in ipairs(r.sources or {}) do
        if source.kind == "branch-range" and source.baseRef then
          local out = { added = 0, removed = 0, base = clean(source.baseRef), patch = patch and clean(source.diff) or nil }
          for _, f in ipairs(source.files or {}) do
            out.added, out.removed = out.added + f.additions, out.removed + f.deletions
          end
          return cb(nil, out)
        end
      end
      cb()
    end)
end

vim.api.nvim_create_autocmd("VimLeavePre", { callback = M.shutdown })
return M
