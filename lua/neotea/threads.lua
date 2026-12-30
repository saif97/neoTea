-- T3 thread rows to one store per machine, and the merged list. No I/O.
local entries = require("neotea.entries")
local clean = entries.clean
local models = require("neotea.models")
-- One store per environment. Inside a store, ids are T3's own. Ids on the threads and projects it gives out start with
-- the environment's id, so that no two environments can share one.
local M, Store = {}, {}
Store.__index = Store

function M.new(env)
  return setmetatable({ env = env, projects = {}, threads = {}, children = {}, rows = {}, visited = {} }, Store)
end

function Store:public(id) return self.env.id .. "/" .. id end
-- Subagents' threads can be opened, but the list leaves them out.
function Store:get(id) return self.threads[id] or self.children[id] end

-- All environments in one list, newest activity first.
function M.list(stores)
  local list = {}
  for _, store in ipairs(stores) do vim.list_extend(list, vim.tbl_values(store.threads)) end
  table.sort(list, function(a, b)
    if a.activity_at == b.activity_at then return a.id > b.id end
    return a.activity_at > b.activity_at
  end)
  return list
end

function M.projects(stores)
  local list = {}
  for _, store in ipairs(stores) do
    for id, p in pairs(store.projects) do
      table.insert(list, { id = store:public(id), title = clean(p.title), root = clean(p.workspaceRoot),
        environment = store.env.id, host = store.env.name })
    end
  end
  table.sort(list, function(a, b)
    if a.title == b.title then return a.id < b.id end
    return a.title < b.title
  end)
  return list
end

local function activity(r)
  local stamp = ""
  for _, key in ipairs({ "latestUserMessageAt", "latestRunRequestedAt", "latestRunStartedAt", "latestRunCompletedAt" }) do
    if type(r[key]) == "string" and r[key] > stamp then stamp = r[key] end
  end
  return entries.epoch(stamp ~= "" and stamp or r.updatedAt)
end

local function live(r)
  return r.activityRunStatus or entries.active[r.status] or r.activeRunId
end

local function needs(r)
  local request = r.pendingRuntimeRequest
  if request and request.kind and request.kind ~= "auth_refresh" then return request end
  for _, task in ipairs(type(r.pendingBackgroundTasks) == "table" and r.pendingBackgroundTasks or {}) do
    if type(task) == "table" and task.needsUserAction then return { kind = "user_input", userOnly = true } end
  end
end

local function waiting(r)
  for _, task in ipairs(type(r.pendingBackgroundTasks) == "table" and r.pendingBackgroundTasks or {}) do
    if type(task) == "table" and (task.awaited or task.kind == "subagent" or task.kind == "background_task") then
      return true
    end
  end
end

local function thread_status(r, visit)
  if needs(r) then return "needs" end
  if live(r) then return "working" end
  local completed = r.latestRunCompletedAt
  if r.latestRunQuiet then completed = r.lastResultAt end
  local seen = r.lastVisitedAt
  if visit and (not seen or visit > seen) then seen = visit end
  if r.status == "failed" then
    local failed = completed or r.latestRunStartedAt or r.latestRunRequestedAt
    if r.lastErrorClass == "usage_limit" or not seen or not failed or failed > seen then return "failed" end
  end
  if r.latestRunPermissionDenied and (not seen or not completed or completed > seen) then return "needs" end
  if waiting(r) then return "working" end
  if r.status == "completed" and completed and seen and completed > seen then
    return "done"
  end
  return "idle"
end

-- A child question wakes its coordinator in a later update. Give that run
-- a chance to answer unless the user stopped it or the question is user-only.
local function coordinator_pending(parent, request)
  local asked = request.createdAt
  if type(asked) ~= "string" then return false end
  if type(parent.latestRunRequestedAt) == "string" and parent.latestRunRequestedAt >= asked then return false end
  return not ((parent.status == "interrupted" or parent.status == "cancelled")
    and type(parent.latestRunCompletedAt) == "string" and parent.latestRunCompletedAt >= asked)
end

-- Keep child rows for request propagation, even though the list hides them.
function Store:statuses()
  local threads, rows = self.threads, self.rows
  for _, group in ipairs({ threads, self.children }) do
    for id, thread in pairs(group) do thread.status = thread_status(rows[id], self.visited[id]) end
  end
  for id, r in pairs(rows) do
    local lineage = r.lineage or {}
    local request = not threads[id] and needs(r)
    local background = request and request.kind ~= "user_input" and (tonumber(r.runningSubagentCount) or 0) > 0
    if request and (lineage.sideChat or (lineage.relationshipToParent == "subagent" and
      (live(r) or request.userOnly or background))) then
      local parent, seen = rows[lineage.parentThreadId], {}
      while parent and not seen[parent.id] do
        seen[parent.id] = true
        if request.kind == "user_input" and not request.userOnly and not lineage.sideChat
          and (live(parent) or (parent.id == lineage.parentThreadId and coordinator_pending(parent, request))) then break end
        if threads[parent.id] then threads[parent.id].status = "needs"; break end
        parent = rows[(parent.lineage or {}).parentThreadId]
      end
    end
  end
end

local function is_subagent(r)
  local lineage = r.lineage or {}
  return lineage.relationshipToParent == "subagent" and not lineage.sideChat and not lineage.workflowStep
end

local function shape(self, r, old)
  local id, parent = r.id, (r.lineage or {}).parentThreadId
  local selection = r.modelSelection
  local options = selection.options or {}
  local effort = options.reasoningEffort or options.effort
  for _, o in ipairs(options) do
    if o.id == "reasoningEffort" or o.id == "effort" then effort = o.value end
  end
  local pr = r.linkedPullRequest or r.branchPullRequest or (r.pullRequests or {})[1]
  old = old or {}
  return {
    id = self:public(id), environment = self.env.id, host = self.env.name, title = clean(r.title),
    project_id = r.projectId and self:public(r.projectId), project = clean((self.projects[r.projectId] or {}).title),
    parent = is_subagent(r) and parent and self:public(parent) or nil,
    branch = r.branch and clean(r.branch), worktree = r.worktreePath ~= nil, pr = pr and tonumber(pr.number),
    provider = models.kind(r.providerInstanceId or selection.instanceId),
    status = thread_status(r, self.visited[id]), settled = r.settledOverride == "settled",
    activity_at = activity(r), model = models.name(selection.model), effort = clean(effort),
    mode = models.mode_name(r.runtimeMode), context = old.context, changes = old.changes, subagents = old.subagents,
    queue = old.queue, active_run = old.active_run, active_status = old.active_status, queue_held = old.queue_held,
    suggestion = old.suggestion,
    loaded = old.loaded or false, has_earlier = old.has_earlier or false, entries = old.entries or {},
  }
end

function Store:add(r, old)
  local id, threads, rows = r.id, self.threads, self.rows
  assert(not r.updatedAt or type(r.updatedAt) == "string")
  assert(type(id) == "string" and type(r.title) == "string" and type(r.status) == "string")
  local lineage = r.lineage or {}
  self.children[id] = nil
  if r.archivedAt or r.deletedAt then
    threads[id], rows[id] = nil, nil
    return
  end
  assert(type(lineage) == "table" and (not r.pendingRuntimeRequest or type(r.pendingRuntimeRequest) == "table"))
  if lineage.relationshipToParent == "subagent" or lineage.sideChat or lineage.workflowStep then
    threads[id], rows[id] = nil, r
    if is_subagent(r) then
      local ok, child = pcall(shape, self, r, old)
      if ok then self.children[id] = child end
    end
    return
  end
  rows[id], threads[id] = r, shape(self, r, old)
end

-- `watched` is the thread whose loaded entries are kept.
function Store:shell(snapshot, watched)
  assert(type(snapshot.projects) == "table" and type(snapshot.threads) == "table")
  local previous = watched and self:get(watched)
  self.projects, self.threads, self.children, self.rows = {}, {}, {}, {}
  for _, project in ipairs(snapshot.projects) do
    if type(project) == "table" and type(project.id) == "string" then self.projects[project.id] = project end
  end
  for _, r in ipairs(snapshot.threads) do
    if type(r) == "table" then pcall(self.add, self, r, r.id == watched and previous or nil) end
  end
  self:statuses()
end

function Store:update(item)
  local threads, rows = self.threads, self.rows
  local completed
  if item.kind == "project.updated" then
    local id = item.project.id
    assert(type(id) == "string")
    self.projects[id] = item.project
    for _, group in ipairs({ threads, self.children }) do
      for _, thread in pairs(group) do
        if thread.project_id == self:public(id) then thread.project = clean(item.project.title) end
      end
    end
  elseif item.kind == "project.removed" then self.projects[item.projectId] = nil
  elseif item.kind == "thread.updated" and item.location == "active" then
    local r = item.thread
    local old = rows[r.id]
    self:add(r, self:get(r.id))
    if r.latestRunCompletedAt and old and old.latestRunCompletedAt ~= r.latestRunCompletedAt then
      completed = r.id
    end
  elseif item.kind == "thread.removed" or item.kind == "thread.updated" then
    local id = item.threadId or item.thread.id
    threads[id], self.children[id], rows[id] = nil, nil, nil
  else return end
  self:statuses()
  return true, completed
end

function Store:has_threads(project_id)
  for _, r in pairs(self.rows) do
    if r.projectId == project_id then return true end
  end
  return false
end

function Store:mark_visited(id, at)
  self.visited[id] = at
  self:statuses()
end

return M
