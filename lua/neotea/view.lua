-- One thread's snapshot, events and history pages to its content. No I/O.
local entries = require("neotea.entries")
local M = {}

-- T3 keeps queued messages outside the visible transcript until their turn starts.
local function queue(v)
  local out, active, held = {}, nil, false
  for _, r in pairs(v.runs) do
    if r.status == "queued" then
      held = held or r.queueHeld == true
      local m = (v.messages or {})[r.userMessageId]
      if m and not m.notification and not m.delegatedCompletion and not m.workflowScript then
        local text = entries.clean(m.text)
        out[#out + 1] = {
          id = r.id, message = m.id, updated = m.updatedAt, text = text, held = r.queueHeld or false,
          position = r.queuePosition or r.ordinal, ordinal = r.ordinal,
          editable = not m.context and not m.textOmitted and text == m.text,
          own_turn = r.freshContext or r.outputSchema ~= nil,
        }
      end
    elseif entries.active[r.status] and (not active or (r.ordinal or 0) > (active.ordinal or 0)) then
      active = r
    end
  end
  table.sort(out, function(a, b)
    if a.position == b.position then return a.ordinal < b.ordinal end
    return a.position < b.position
  end)
  return out, active and active.id, active and active.status, held
end

local busy = { pending = true, running = true, waiting = true }

-- Only what the list of them needs, since prompts and results can be long.
local function subagent(v, r)
  v.subagents[r.id] = { title = entries.clean(r.title or "Subagent"), status = r.status, thread = r.childThreadId,
    at = entries.epoch(r.completedAt or r.startedAt or r.updatedAt) }
end

-- The running ones first, then the newest. One whose thread is gone has no id.
local function subagents(v)
  local out = {}
  for key, r in pairs(v.subagents) do
    local store = v.env.store
    out[#out + 1] = { key = key, id = r.thread and store:get(r.thread) and store:public(r.thread) or nil,
      title = r.title, running = busy[r.status] or false, at = r.at }
  end
  table.sort(out, function(a, b)
    if a.running ~= b.running then return a.running end
    if a.at ~= b.at then return a.at > b.at end
    return a.key < b.key
  end)
  return out
end

-- T3's guess at the next message. Only for the latest run, once it has completed.
function M.suggestion(v)
  local s, latest = v.suggestion, nil
  if type(s) ~= "table" then return end
  for _, r in pairs(v.runs) do
    local gone = r.status == "rolled_back" or (r.status == "cancelled" and not r.startedAt)
    if not gone and (not latest or (r.ordinal or 0) > (latest.ordinal or 0)) then latest = r end
  end
  if not latest or latest.id ~= s.runId or latest.status ~= "completed" then return end
  local text = vim.trim(entries.clean(s.text))
  return text ~= "" and text or nil
end

function M.build(v, thread)
  thread.queue, thread.active_run, thread.active_status, thread.queue_held = queue(v)
  local provider = ({ codex = "Codex", claude = "Claude", cursor = "Cursor" })[thread.provider]
  thread.entries = entries.build(v.items, v.runs, v.requests, provider, v.attempts)
  thread.loaded, thread.has_earlier = true, v.cursor ~= nil
  thread.context, thread.changes, thread.subagents = v.context, v.changes, subagents(v)
  thread.suggestion = M.suggestion(v)
end

local function usage(v, record)
  local u = record.contextUsage or record.tokenUsage
  if not u or not u.maxTokens then return end
  local at = u.updatedAt or record.updatedAt
  if v.usage_at and at < v.usage_at then return end
  v.usage_at, v.context = at, { used = u.usedTokens, max = u.maxTokens }
end

-- A rollback takes a counted checkpoint back, by sending it again with another status.
local function checkpoint(v, record)
  if not record.appRunOrdinal then return end
  local count
  if record.status == "ready" then
    count = { added = 0, removed = 0 }
    for _, f in ipairs(record.filesTotal and { record.filesTotal } or record.files) do
      count.added, count.removed = count.added + f.additions, count.removed + f.deletions
    end
  end
  v.counted[record.id], v.changes = count, nil
  for _, c in pairs(v.counted) do
    v.changes = v.changes or { added = 0, removed = 0 }
    v.changes.added, v.changes.removed = v.changes.added + c.added, v.changes.removed + c.removed
  end
end

-- Forks can reuse local item and run IDs. Keep the source for detail requests
-- and scope inherited IDs so a local edit or rollback cannot replace them.
local function projected_item(row)
  local item = type(row) == "table" and row.item
  if type(item) ~= "table" or type(item.id) ~= "string" then return end
  if row.visibility ~= "inherited" or type(row.sourceThreadId) ~= "string" then return item end
  local prefix = "inherited:" .. row.sourceThreadId .. ":"
  local source = type(row.sourceItemId) == "string" and row.sourceItemId or item.id
  return vim.tbl_extend("force", item, {
    id = prefix .. source, sourceItemId = source, threadId = row.sourceThreadId,
    runId = type(item.runId) == "string" and prefix .. item.runId or nil,
  })
end

local function reindex(v)
  for i, item in ipairs(v.items) do v.index[item.id] = i end
end

function M.snapshot(v, data)
  v.sequence = nil -- until all of it is in
  local p = data.projection
  assert(type(p.visibleTurnItems) == "table")
  v.ordinal = data.latestLocalTurnOrdinal or -1
  v.items, v.runs, v.requests, v.index, v.counted = {}, {}, {}, {}, {}
  v.usage_at, v.context, v.changes = nil, nil, nil
  v.attempts, v.cards, v.messages, v.subagents = {}, {}, {}, {}
  v.cursor = data.hasMoreHistory and data.historyCursor or nil
  for _, m in ipairs(p.messages or {}) do
    if type(m) == "table" and m.role == "user" and m.id then v.messages[m.id] = m end
  end
  for _, r in ipairs(p.runs) do if type(r) == "table" and r.id then v.runs[r.id] = r end end
  for _, r in ipairs(p.attempts or {}) do if type(r) == "table" and r.rootNodeId then v.attempts[r.rootNodeId] = r end end
  for _, r in ipairs(p.runtimeRequests) do if type(r) == "table" and r.id then v.requests[r.id] = r end end
  for _, r in ipairs(p.providerThreads) do pcall(usage, v, r) end
  for _, r in ipairs(p.providerTurns) do pcall(usage, v, r) end
  for _, r in ipairs(p.subagents or {}) do pcall(subagent, v, r) end
  for _, r in ipairs(p.checkpoints or {}) do pcall(checkpoint, v, r) end
  for _, projected in ipairs(p.visibleTurnItems) do
    local item = projected_item(projected)
    if item then
      if item.threadId == v.id and type(item.ordinal) == "number" then v.ordinal = math.max(v.ordinal, item.ordinal) end
      table.insert(v.items, item)
      v.index[item.id] = #v.items
    end
  end
  -- A bounded snapshot can retain requests outside the visible window.
  -- Their live text takes precedence when an older page finally shows them.
  for _, item in ipairs(p.turnItems or {}) do
    if type(item) == "table" and item.id and not v.index[item.id]
      and (item.type == "approval_request" or item.type == "user_input_request") then
      v.cards[item.id] = item
    end
  end
  v.sequence, v.log = data.snapshotSequence, data.eventLogId or v.log
  return true
end

-- What T3 needs to go on from where a view stopped, and what build() needs to show it until then.
local VERSION = 2 -- raise it when what these fields hold changes
local fields = { "sequence", "log", "ordinal", "cursor", "items", "runs", "requests", "attempts", "cards", "messages",
  "counted", "context", "changes", "usage_at", "subagents" }

function M.save(v)
  local saved = { version = VERSION }
  for _, key in ipairs(fields) do saved[key] = v[key] end
  return saved
end

-- Copies the tables, since update() changes them in place and `saved` may be used again.
function M.restore(v, saved)
  assert(saved.version == VERSION)
  for _, key in ipairs(fields) do
    local value = saved[key]
    v[key] = type(value) == "table" and vim.tbl_extend("force", {}, value) or value
  end
  assert(type(v.sequence) == "number")
  v.index = {}
  reindex(v)
end

-- A subagent can end without an event that a replay would carry, so T3's apps don't resume over a running one.
function M.resumable(v)
  for _, item in ipairs(v.items) do
    if item.type == "subagent" and busy[item.status] then return false end
  end
  for _, r in pairs(v.subagents) do
    if busy[r.status] then return false end
  end
  return true
end

local function apply(v, msg)
  local t, r = msg.event.type, msg.event.payload
  if t == "turn-item.updated" and r.id then
    local i = v.index[r.id]
    local ordinal, known = r.ordinal, i ~= nil
    local old = i and v.items[i]
    if old and old.type == "reasoning" and r.type == "reasoning" and r.textOmitted and not old.textOmitted
      and type(old.text) == "string" and type(r.text) == "string" and #old.text > #r.text then
      local function collapse(text) return vim.trim((text:gsub("%s+", " "))) end
      if vim.startswith(collapse(old.text), collapse((r.text:gsub("…$", "")))) then
        r = vim.tbl_extend("force", r, { text = old.text })
      end
    end
    if i and type(ordinal) == "number" and ordinal ~= v.items[i].ordinal then
      table.remove(v.items, i)
      for j = i, #v.items do v.index[v.items[j].id] = j end
      i = nil
    end
    if not i then
      i = #v.items + 1
      if type(ordinal) == "number" then
        if not known and ordinal <= v.ordinal and not entries.active[(v.runs[r.runId] or {}).status] then
          local loaded = false
          for _, item in ipairs(v.items) do
            if r.runId and item.runId == r.runId and (item.ordinal or 0) <= ordinal then loaded = true; break end
          end
          if not loaded then
            if r.type == "approval_request" or r.type == "user_input_request" then v.cards[r.id] = r end
            return
          end
        end
        while i > 1 do
          local prev = v.items[i - 1]
          local n = prev.ordinal or 0
          if prev.threadId ~= v.id or n < ordinal or (n == ordinal and prev.id < r.id) then break end
          v.index[prev.id], i = i, i - 1
        end
      end
      table.insert(v.items, i, r)
    end
    v.items[i], v.index[r.id] = r, i
  elseif t == "message.updated" and r.role == "user" and r.id then v.messages[r.id] = r
  elseif t == "run.created" or t == "run.updated" then v.runs[r.id] = r
  elseif t == "run-attempt.updated" then v.attempts[r.rootNodeId] = r
  elseif t == "runtime-request.updated" then v.requests[r.id] = r
  elseif t == "provider-turn.updated" or t == "provider-thread.updated" then usage(v, r)
  elseif t == "subagent.updated" then subagent(v, r)
  elseif t == "checkpoint.captured" then checkpoint(v, r)
  else return end
  return true
end

-- `v.sequence` is the last event in the view. Without one the view has a gap and can't be resumed.
function M.update(v, msg)
  if msg.kind == "snapshot" then return M.snapshot(v, msg) end
  if msg.kind == "synchronized" then v.log = msg.eventLogId or v.log end
  if msg.kind ~= "event" then return end
  local at, last = msg.sequence, v.sequence
  if at and last and at <= last then return end
  v.sequence = nil
  local changed = apply(v, msg)
  v.sequence = last and (at or last)
  return changed
end

function M.history(v, data)
  assert(type(data.items) == "table")
  local items, seen = {}, {}
  for _, projected in ipairs(data.items) do
    local item = projected_item(projected)
    if item and not seen[item.id] then
      table.insert(items, v.items[v.index[item.id]] or v.cards[item.id] or item)
      v.cards[item.id] = nil
      seen[item.id] = true
    end
  end
  for _, item in ipairs(v.items) do if not seen[item.id] then table.insert(items, item) end end
  v.items = items
  reindex(v)
  v.cursor = data.hasMoreHistory and data.nextCursor or nil
end

return M
