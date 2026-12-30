local entries = require("neotea.entries")
local clean = entries.clean
local M = {}
local projects, threads, visited = {}, {}, {}
local rows = {}
local providers = { codex = "codex", claudeAgent = "claude", claude = "claude", cursor = "cursor" }
local modes = { ["approval-required"] = "Supervised", ["auto-accept-edits"] = "Auto accept edits",
  auto = "Auto", ["full-access"] = "Full access" }

function M.get(id) return threads[id] end

function M.list()
  local list = vim.tbl_values(threads)
  table.sort(list, function(a, b)
    if a.activity_at == b.activity_at then return a.id > b.id end
    return a.activity_at > b.activity_at
  end)
  return list
end

function M.projects()
  local list = {}
  for id, p in pairs(projects) do
    table.insert(list, { id = id, title = clean(p.title), root = clean(p.workspaceRoot) })
  end
  table.sort(list, function(a, b) return a.title < b.title end)
  return list
end

local function model_name(slug)
  local family, major, minor = slug:match("^claude%-(%a+)%-(%d+)%-(%d+)")
  if family then return family:gsub("^%l", string.upper) .. " " .. major .. "." .. minor end
  return clean(slug):gsub("^gpt%-", "GPT-")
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

local function thread_status(r)
  if needs(r) then return "needs" end
  if live(r) then return "working" end
  local completed = r.latestRunCompletedAt
  if r.latestRunQuiet then completed = r.lastResultAt end
  local seen = r.lastVisitedAt
  if visited[r.id] and (not seen or visited[r.id] > seen) then seen = visited[r.id] end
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
local function statuses()
  for id, thread in pairs(threads) do thread.status = thread_status(rows[id]) end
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

local function row(r, host, old)
  local id = r.id
  assert(not r.updatedAt or type(r.updatedAt) == "string")
  assert(type(id) == "string" and type(r.title) == "string" and type(r.status) == "string")
  local lineage = r.lineage or {}
  if r.archivedAt or r.deletedAt then
    threads[id], rows[id] = nil, nil
    return
  end
  assert(type(lineage) == "table" and (not r.pendingRuntimeRequest or type(r.pendingRuntimeRequest) == "table"))
  if lineage.relationshipToParent == "subagent" or lineage.sideChat or lineage.workflowStep then
    threads[id], rows[id] = nil, r
    return
  end
  local selection = r.modelSelection
  local options = selection.options or {}
  local effort = options.reasoningEffort or options.effort
  for _, o in ipairs(options) do
    if o.id == "reasoningEffort" or o.id == "effort" then effort = o.value end
  end
  local pr = r.linkedPullRequest or r.branchPullRequest or (r.pullRequests or {})[1]
  old = old or {}
  local thread = {
    id = id, title = clean(r.title), project_id = r.projectId, project = clean((projects[r.projectId] or {}).title),
    branch = r.branch and clean(r.branch), worktree = r.worktreePath ~= nil, pr = pr and pr.number,
    provider = providers[r.providerInstanceId or selection.instanceId] or "other",
    host = host, status = thread_status(r), settled = r.settledOverride == "settled",
    activity_at = activity(r), model = model_name(selection.model), effort = clean(effort),
    mode = modes[r.runtimeMode] or clean(r.runtimeMode), context = old.context, changes = old.changes,
    loaded = old.loaded or false, has_earlier = old.has_earlier or false, entries = old.entries or {},
  }
  rows[id], threads[id] = r, thread
end

function M.shell(snapshot, host, watched)
  assert(type(snapshot.projects) == "table" and type(snapshot.threads) == "table")
  local previous = threads[watched]
  projects, threads, rows = {}, {}, {}
  for _, project in ipairs(snapshot.projects) do
    if type(project) == "table" and type(project.id) == "string" then projects[project.id] = project end
  end
  for _, r in ipairs(snapshot.threads) do
    if type(r) == "table" then pcall(row, r, host, r.id == watched and previous or nil) end
  end
  statuses()
end

function M.update(item, host)
  local completed
  if item.kind == "project.updated" then
    projects[item.project.id] = item.project
    for _, thread in pairs(threads) do
      if thread.project_id == item.project.id then thread.project = clean(item.project.title) end
    end
  elseif item.kind == "project.removed" then projects[item.projectId] = nil
  elseif item.kind == "thread.updated" and item.location == "active" then
    local r = item.thread
    local old = rows[r.id]
    row(r, host, threads[r.id])
    if r.latestRunCompletedAt and old and old.latestRunCompletedAt ~= r.latestRunCompletedAt then
      completed = r.id
    end
  elseif item.kind == "thread.removed" or item.kind == "thread.updated" then
    local id = item.threadId or item.thread.id
    threads[id], rows[id] = nil, nil
  else return end
  statuses()
  return true, completed
end

function M.row(id) return rows[id] end
function M.project(id) return projects[id] end

function M.has_threads(project_id)
  for _, r in pairs(rows) do
    if r.projectId == project_id then return true end
  end
  return false
end

function M.mark_visited(id, at)
  visited[id] = at
  statuses()
end

return M
