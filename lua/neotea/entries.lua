local M = {}
local active = { preparing = true, queued = true, starting = true, running = true, waiting = true }
M.active = active

function M.clean(text)
  if type(text) ~= "string" then return "" end
  return (text:gsub("\r\n?", "\n"):gsub("\27%[[%d;:?]*[ -/]*[@-~]", "")
    :gsub("\27%][^\7\27]*\7?", ""):gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", ""))
end

-- T3 timestamps are UTC. os.time and strptime interpret their input in local time.
function M.epoch(stamp)
  if type(stamp) ~= "string" then return 0 end
  local year, month, day, hour, min, sec = stamp:match("^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+):(%d+)")
  if not year then return 0 end
  local local_time = os.time({ year = year, month = month, day = day, hour = hour, min = min, sec = sec })
  local utc = os.date("!*t", local_time)
  utc.isdst = os.date("*t", local_time).isdst
  return local_time + os.difftime(local_time, os.time(utc))
end

local clean = M.clean
local function count(n)
  if n < 1000 then return tostring(n) end
  return string.format(n < 10000 and "%.1fK" or "%.0fK", n / 1000)
end

local actions = {
  command = "run a command", ["file-change"] = "change files", ["file-read"] = "read files",
  ["mcp-elicitation"] = "use a tool", permission = "request permission",
}
local outcomes = { accept = "approved", acceptForSession = "approved", acceptAlways = "approved", decline = "declined" }

local function card(item, request, provider)
  local pending = request and request.status == "pending"
  if not request then pending = item.status == "pending" or item.status == "waiting" end
  local entry = { id = item.id, request_id = item.requestId, pending = pending }
  if item.type == "approval_request" then
    local title = (provider or "The agent") .. " wants to " .. (actions[item.requestKind] or "continue")
    entry.kind, entry.title = "approval", clean(item.title or title)
    entry.detail = clean(item.prompt or item.reason)
    entry.command = item.requestKind == "command"
    if not pending then entry.outcome = outcomes[request and request.decision] or "closed" end
  else
    entry.kind, entry.questions = "question", {}
    if not pending then
      entry.outcome = (request and request.status == "resolved" or item.questionAnswer) and "answered" or "closed"
    end
    for _, q in ipairs(item.questions) do
      local options = {}
      for _, o in ipairs(q.options) do
        table.insert(options, { label = clean(o.label), description = clean(o.description), value = o.value or o.label })
      end
      table.insert(entry.questions, {
        id = q.id, text = clean(q.question), header = clean(q.header), options = options,
        multiple = q.multiSelect == true,
      })
    end
  end
  return entry
end

function M.step(item)
  local t, kind, label, detail = item.type, "tool", item.title, item.message
  if t == "assistant_message" then
    kind, label, detail = "text", item.text, item.text
  elseif t == "reasoning" then
    kind, label, detail = "thinking", label or "Thinking", item.text
  elseif t == "command_execution" then
    local cmd = item.input:match("^%s*(%S+)")
    kind = ({ cat = "read", head = "read", tail = "read", rg = "search", grep = "search", find = "search" })[cmd] or "command"
    label = item.description or item.input:match("^[^\r\n]*")
    detail = item.input .. (item.output and "\n\n" .. item.output or "")
  elseif t == "file_change" then
    kind, label, detail = "edit", item.fileName, item.newStr
  elseif t == "file_search" or t == "web_search" then
    kind, label = "search", item.pattern or (item.patterns and table.concat(item.patterns, ", ")) or label
  elseif t == "dynamic_tool" then
    label, detail = item.toolName or label, item.output
    local server, tool = (label or ""):match("^mcp__(.-)__(.+)$")
    if server then label = server .. ": " .. tool:gsub("_", " ") end
    if type(detail) == "table" then detail = vim.json.encode(detail) end
    if label and label:lower() == "read" then kind = "read" end
  elseif t == "notification" then
    label, detail = item.summary or label, item.detail
  elseif t == "proposed_plan" then
    label, detail = "Plan", item.markdown
  elseif t == "subagent" then
    label, detail = label or "Subagent", item.result or item.progress or item.prompt
  end
  local deferred = item.outputOmitted == true or
    (t == "file_change" and item.status == "completed" and not item.diffStr and not item.newStr)
  return { id = item.id, deferred = deferred, kind = kind, label = clean(label or t),
    status = clean(item.status), detail = clean(detail),
    diff = item.diffStr and clean(item.diffStr) }
end

-- Events replace whole items and runs. Reuse parsed fields until those records go away.
local messages = setmetatable({}, { __mode = "k" })
local steps = setmetatable({}, { __mode = "k" })
local times = setmetatable({}, { __mode = "k" })
local missing_run = {}

local function visible(item, run, attempts, stops)
  if run.status == "rolled_back" then return false end
  if item.type == "run_interrupt_result" and attempts and not stops[item.runId] then
    local attempt = attempts[item.nodeId]
    if attempt and attempt.runId == item.runId and attempt.status == "superseded" then return false end
  end
  if item.type == "user_message" and item.inputIntent == "queued_turn" then
    return run.status ~= "queued" and not (run.status == "cancelled" and not run.startedAt)
  end
  return true
end

local function substantive(text)
  text = vim.trim(clean(text))
  local n = vim.fn.strchars(text)
  if n < 120 then return false end
  if n >= 320 or text:find("\n\n") or text:match("^#") then return true end
  local start = text:lower():gsub("^now ", ""):gsub("’", "'")
  return not (start:match("^let me check") or start:match("^i'll ") or start:match("^i will ") or
    start:match("^i'm %a+ing ") or start:match("^i am %a+ing "))
end

-- Async notifications and reasoning do not separate a steer from its answer.
local function retained_replies(items)
  local state, keep, stops = {}, {}, {}
  for _, item in ipairs(items) do
    local r = type(item) == "table" and type(item.id) == "string" and item.runId
    if type(r) == "string" and item.type ~= "reasoning" and item.delivery ~= "async" then
      local turn = state[r] or {}
      state[r] = turn
      if item.type == "run_interrupt_request" and item.status ~= "cancelled" then stops[r] = true end
      if item.type == "assistant_message" then
        if turn.candidate then keep[turn.candidate] = true end
        turn.candidate = turn.awaiting and item.id
        turn.final, turn.previous, turn.paused, turn.awaiting = item.id, item, false, false
      else
        turn.candidate = nil
        if item.type == "user_message" and item.inputIntent == "steer" then
          local reply = turn.previous
          if reply and reply.phase ~= "commentary" and (turn.paused or substantive(reply.text)) then
            keep[reply.id] = true
          end
          turn.awaiting = true
        end
        local tool = item.toolName and clean(item.toolName):lower()
        if item.type == "approval_request" or item.type == "user_input_request" or item.type == "secret_request"
          or (tool and (tool:match("askuserquestion$") or tool:match("ask_question$") or tool:match("request_secret$"))) then
          turn.paused = true
        else
          turn.previous = nil
        end
      end
    end
  end
  for _, turn in pairs(state) do if turn.final then keep[turn.final] = true end end
  return keep, stops
end

function M.build(items, runs, requests, provider, attempts)
  local entries, folds, starts = {}, {}, {}
  local now = os.time()
  local keep, stops = retained_replies(items)
  local function append(item)
    local t, id, run_id = item.type, item.id, item.runId
    local run = runs[run_id] or missing_run
    if not visible(item, run, attempts, stops) then return end
    local running = active[run.status] == true
    local entry
    if t == "user_message" or (t == "assistant_message" and (running or not run_id or keep[id] or item.delivery == "async")) then
      entry = messages[item]
      if not entry then
        entry = { kind = t == "user_message" and "user" or "assistant", id = id, text = clean(item.text),
          at = M.epoch(item.startedAt or item.updatedAt) }
        if entry.kind == "user" then entry.attachments = #(item.attachments or {})
        else entry.streaming = item.streaming == true end
        messages[item] = entry
      end
    elseif t == "approval_request" or t == "user_input_request" then
      entry = card(item, requests[item.requestId], provider)
    elseif t == "error" then
      entry = { kind = "error", id = id, title = clean(item.title or "Error"), text = clean(item.failure.message) }
    elseif t == "compaction" then
      local text = "Context compacted"
      if item.beforeTokenCount and item.afterTokenCount then
        text = text .. " (" .. count(item.beforeTokenCount) .. " → " .. count(item.afterTokenCount) .. ")"
      end
      entry = { kind = "note", id = id, text = text }
    elseif t == "run_interrupt_result" or t == "system_notice" then
      entry = { kind = "note", id = id, text = t == "run_interrupt_result" and "Stopped" or clean(item.message) }
    elseif id and t ~= "checkpoint" and t ~= "run_interrupt_request" then
      local key = run_id or id
      steps[item] = steps[item] or M.step(item)
      local work = folds[key]
      local time = times[run]
      if not time then
        time = { start = run.startedAt and M.epoch(run.startedAt), finish = run.completedAt and M.epoch(run.completedAt) }
        times[run] = time
      end
      if not work or (running and entries[#entries] ~= work) then
        starts[key] = time.start or M.epoch(item.startedAt)
        work = { kind = "work", id = "work:" .. (work and id or key), running = running, seconds = 0, steps = {} }
        folds[key], entry = work, work
      end
      local finish = running and now or time.finish or M.epoch(item.completedAt)
      if starts[key] > 0 then work.seconds = math.max(work.seconds, finish - starts[key]) end
      table.insert(work.steps, steps[item])
    end
    if entry then table.insert(entries, entry) end
  end
  for _, item in ipairs(items) do
    if type(item) == "table" and type(item.id) == "string" and type(item.type) == "string" then
      pcall(append, item)
    end
  end
  return entries
end

return M
