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

function M.build(v, thread)
  thread.queue, thread.active_run, thread.active_status, thread.queue_held = queue(v)
  local provider = ({ codex = "Codex", claude = "Claude", cursor = "Cursor" })[thread.provider]
  thread.entries = entries.build(v.items, v.runs, v.requests, provider, v.attempts)
  thread.loaded, thread.has_earlier = true, v.cursor ~= nil
  thread.context, thread.changes = v.context, v.changes
end

local function usage(v, record)
  local u = record.contextUsage or record.tokenUsage
  if not u or not u.maxTokens then return end
  local at = u.updatedAt or record.updatedAt
  if v.usage_at and at < v.usage_at then return end
  v.usage_at, v.context = at, { used = u.usedTokens, max = u.maxTokens }
end

local function checkpoint(v, record)
  if not record.appRunOrdinal or record.status ~= "ready" or v.counted[record.id] then return end
  v.counted[record.id] = true
  v.changes = v.changes or { added = 0, removed = 0 }
  for _, f in ipairs(record.filesTotal and { record.filesTotal } or record.files) do
    v.changes.added = v.changes.added + f.additions
    v.changes.removed = v.changes.removed + f.deletions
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

function M.snapshot(v, data)
  local p = data.projection
  assert(type(p.visibleTurnItems) == "table")
  v.ordinal = data.latestLocalTurnOrdinal or -1
  v.items, v.runs, v.requests, v.index, v.counted = {}, {}, {}, {}, {}
  v.usage_at, v.context, v.changes = nil, nil, nil
  v.attempts, v.cards, v.messages = {}, {}, {}
  v.cursor = data.hasMoreHistory and data.historyCursor or nil
  for _, m in ipairs(p.messages or {}) do
    if type(m) == "table" and m.role == "user" and m.id then v.messages[m.id] = m end
  end
  for _, r in ipairs(p.runs) do if type(r) == "table" and r.id then v.runs[r.id] = r end end
  for _, r in ipairs(p.attempts or {}) do if type(r) == "table" and r.rootNodeId then v.attempts[r.rootNodeId] = r end end
  for _, r in ipairs(p.runtimeRequests) do if type(r) == "table" and r.id then v.requests[r.id] = r end end
  for _, r in ipairs(p.providerThreads) do pcall(usage, v, r) end
  for _, r in ipairs(p.providerTurns) do pcall(usage, v, r) end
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
  return true
end

function M.update(v, msg)
  if msg.kind == "snapshot" then return M.snapshot(v, msg) end
  if msg.kind ~= "event" then return end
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
  elseif t == "checkpoint.captured" then checkpoint(v, r)
  else return end
  return true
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
  for i, item in ipairs(v.items) do v.index[item.id] = i end
  v.cursor = data.hasMoreHistory and data.nextCursor or nil
end

return M
