-- T3 items to entries and steps. No I/O.
local M = {}
local active = { preparing = true, queued = true, starting = true, running = true, waiting = true }
M.active = active

function M.clean(text)
  if type(text) ~= "string" then return "" end
  return (text:gsub("\r\n?", "\n"):gsub("\27%[[%d;:?]*[ -/]*[@-~]", "")
    :gsub("\27%][^\7\27]*\7?", ""):gsub("[%z\1-\8\11-\31\127]", ""):gsub("\194[\128-\159]", ""))
end

-- What a message carried: { id, name, size, kind }[]. The names come from the server. A file past T3's usual cap has its
-- real size in fullSizeBytes. One that does not look right is skipped.
function M.attachments(list)
  local out = {}
  for _, item in ipairs(type(list) == "table" and list or {}) do
    if type(item) == "table" and type(item.name) == "string" then
      local size = tonumber(item.fullSizeBytes) or tonumber(item.sizeBytes) or 0
      out[#out + 1] = { id = type(item.id) == "string" and item.id or nil, name = (M.clean(item.name):gsub("%s+", " ")), size = size,
        kind = item.type == "image" and "image" or "file" }
    end
  end
  return out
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

-- Requests must show what is being authorised. Never strip terminal sequences
-- here: their payload can be part of a command or the value of an answer.
local function invisible(n)
  return n <= 0xa0 or n == 0xad or n == 0x34f or n >= 0x600 and n <= 0x605
    or n == 0x61c or n == 0x6dd or n == 0x70f or n == 0x890 or n == 0x891 or n == 0x8e2
    or n == 0x115f or n == 0x1160 or n == 0x1680 or n == 0x17b4 or n == 0x17b5
    or n >= 0x180b and n <= 0x180f or n >= 0x2000 and n <= 0x200f
    or n >= 0x2028 and n <= 0x202f or n >= 0x205f and n <= 0x206f
    or n == 0x2800 or n == 0x3000 or n == 0x3164 or n >= 0xfe00 and n <= 0xfe0f
    or n == 0xfeff or n == 0xffa0 or n >= 0xfff0 and n <= 0xfffb
    or n == 0x110bd or n == 0x110cd or n >= 0x13430 and n <= 0x1343f
    or n == 0x13441 or n == 0x13442 or n == 0x16fe4 or n == 0x1d159
    or n >= 0x1bca0 and n <= 0x1bca3 or n >= 0x1d173 and n <= 0x1d17a
    or n >= 0xe0000 and n <= 0xe0fff
end

local function request_text(text, single_line)
  local out, from, marks, size, escapes, cluster = {}, 1, 0, 0, nil, ""
  local special = single_line and "[%z\1-\31\127-\255]" or "[%z\1-\9\11-\31\127-\255]"
  while true do
    local i = text:find(special, from)
    if not i then break end
    out[#out + 1] = text:sub(from, i - 1)
    size = size + i - from
    local b = text:byte(i)
    if i > from or b < 194 then
      marks, cluster = 0, i > from and b >= 194 and text:sub(i - 1, i - 1) or ""
    end
    local shown = b == 10 and "\\n" or b == 9 and "\\t" or ("\\x%02x"):format(b)
    from = i + 1
    if b >= 194 and b <= 244 then
      local char = text:sub(i, i + (b < 224 and 1 or b < 240 and 2 or 3))
      local n = vim.fn.char2nr(char)
      -- Round-trip to reject truncated, overlong and stray byte sequences.
      if n <= 0x10ffff and (n < 0xd800 or n > 0xdfff) and vim.fn.nr2char(n) == char then
        -- Neovim can store more combining marks than a screen cell can draw.
        marks = vim.api.nvim_strwidth("a" .. char) == 1 and marks + 1 or 0
        -- Letters that join into one cell are cut at its size limit, which is 31 bytes.
        local joins = cluster ~= "" and vim.fn.strcharlen(cluster .. char) == 1
        local cut = joins and #cluster + #char > 31
        shown = (marks > 2 or cut or invisible(n)) and ("\\u{%x}"):format(n) or char
        cluster = shown ~= char and shown:sub(-1) or joins and cluster .. char or char
        from = i + #char
      end
    end
    -- Only generated escapes start with a backslash in this branch.
    if shown:sub(1, 1) == "\\" then
      escapes = escapes or {}
      local last = escapes[#escapes]
      if last and last[2] == size then last[2] = size + #shown
      else escapes[#escapes + 1] = { size + 1, size + #shown } end
    end
    size = size + #shown
    out[#out + 1] = shown
  end
  out[#out + 1] = text:sub(from)
  return table.concat(out), escapes
end

-- Keep at most one rendering per field while its source item, question
-- or option is alive. Check the input too, including for derived fields.
local request_fields = setmetatable({}, { __mode = "k" })
local function field(dest, source, key, raw, single_line)
  if type(raw) ~= "string" then dest[key] = ""; return end
  local cache = request_fields[source]
  if not cache then cache = {}; request_fields[source] = cache end
  local saved = cache[key]
  if not saved or saved.raw ~= raw then
    saved = { raw = raw }
    saved.text, saved.escapes = request_text(raw, single_line)
    cache[key] = saved
  end
  dest[key] = saved.text
  if saved.escapes then
    dest.escapes = dest.escapes or {}
    dest.escapes[key] = saved.escapes
  end
end

-- One escaped row per note, so no value can start another line.
local function notes_field(dest, source, list)
  local parts = {}
  for _, s in ipairs(list) do parts[#parts + 1] = #s .. ":" .. s end
  local raw = table.concat(parts)
  local cache = request_fields[source]
  if not cache then cache = {}; request_fields[source] = cache end
  local saved = cache.notes
  if not saved or saved.raw ~= raw then
    local rows, escapes, size = {}, nil, 0
    for _, s in ipairs(list) do
      local text, found = request_text(s, true)
      for _, range in ipairs(found or {}) do
        escapes = escapes or {}
        escapes[#escapes + 1] = { range[1] + size, range[2] + size }
      end
      rows[#rows + 1] = text
      size = size + #text + 1
    end
    saved = { raw = raw, text = table.concat(rows, "\n"), escapes = escapes }
    cache.notes = saved
  end
  dest.notes = saved.text
  if saved.escapes then
    dest.escapes = dest.escapes or {}
    dest.escapes.notes = saved.escapes
  end
end

local function answer_text(q, value)
  if value == nil then return end
  local values = type(value) == "table" and value or { value }
  if #values == 0 and q.multiSelect and not q.required then return "None selected" end
  local labels = {}
  for _, v in ipairs(values) do
    local label = v
    for _, o in ipairs(q.options) do
      if o.value == v then label = o.label; break end
    end
    table.insert(labels, label)
  end
  return table.concat(labels, ", ")
end

local function card(item, request, provider)
  local pending = request and request.status == "pending"
  if request and (request.responseCapability or {}).type == "not_resumable" then pending = false end
  if not request then pending = item.status == "pending" or item.status == "waiting" end
  local entry = { id = item.id, request_id = item.requestId, pending = pending }
  if item.type == "approval_request" then
    local title = (provider or "The agent") .. " wants to " .. (actions[item.requestKind] or "continue")
    entry.kind = "approval"
    field(entry, item, "title", item.title or title)
    field(entry, item, "detail", item.prompt)
    local notes = {}
    if item.appName then table.insert(notes, "App: " .. item.appName) end
    if item.reason then table.insert(notes, "Reason: " .. item.reason) end
    if item.fullAccessOverride then
      table.insert(notes, "Full access override: " .. item.fullAccessOverride:gsub("_", " "))
    end
    for _, option in ipairs(item.options or {}) do
      if option.warning then table.insert(notes, option.label .. ": " .. option.warning) end
    end
    if #notes > 0 then notes_field(entry, item, notes) end
    entry.command = item.requestKind == "command"
    if not pending then
      entry.outcome = outcomes[request and request.decision]
        or (not request and item.status == "completed" and "approved" or "closed")
    end
  else
    entry.kind, entry.questions = "question", {}
    if not pending then
      entry.outcome = (request and request.status == "resolved" or item.questionAnswer) and "answered" or "closed"
    end
    local answers = (item.questionAnswer or {}).answers or (request or {}).answers or {}
    for _, q in ipairs(item.questions) do
      local question = {
        id = q.id, options = {}, multiple = q.multiSelect == true, required = q.required,
        custom = q.allowCustomAnswer ~= false, minimum = q.minSelections, maximum = q.maxSelections,
      }
      field(question, q, "text", q.question)
      field(question, q, "header", q.header)
      local answer = answer_text(q, answers[q.id])
      if answer then field(question, q, "answer", answer) end
      for _, o in ipairs(q.options) do
        local option = { value = o.value or o.label }
        field(option, o, "label", o.label, true)
        field(option, o, "description", o.description, true)
        if o.value and o.value ~= o.label then field(option, o, "display_value", o.value, true) end
        table.insert(question.options, option)
      end
      table.insert(entry.questions, question)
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
    if label == "" and item.status == "running" then label = "Running command" end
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
  local deferred = item.outputOmitted == true or item.textOmitted == true or
    item.promptOmitted == true or item.resultOmitted == true or
    (t == "file_change" and item.status == "completed" and not item.diffStr and not item.newStr)
  return { id = item.id, deferred = deferred, kind = kind, label = clean(label or t),
    status = clean(item.status), detail = clean(detail),
    diff = item.diffStr and clean(item.diffStr) }
end

-- Events replace whole items and runs. Reuse parsed fields until those records go away.
local messages = setmetatable({}, { __mode = "k" })
local steps = setmetatable({}, { __mode = "k" })
local times = setmetatable({}, { __mode = "k" })
local replies = setmetatable({}, { __mode = "k" })
local missing_run = {}

local function blank(item)
  return item.type == "assistant_message" and type(item.text) == "string" and not item.text:find("%S")
    and not item.streaming and not (type(item.attachments) == "table" and item.attachments[1])
end

local function visible(item, run, attempts, stops)
  if blank(item) then return false end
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

-- T3's English progress openers (orchestrationV2Timeline.ts, see tests/T3-LICENSE).
local narration = vim.regex([[\v\c^(now )?(let me|i('ll| will| am|'m) (now |going to )?(]]
  .. "check|read|look|inspect|run|search|edit|update|fix|test|verify|start|open|create|write|build|investigate|"
  .. "fetch|pull|push|commit|wait|watch|review|compare|trace|find|grep|scan|query|continue|proceed|try|clean|kill|stop"
  .. ")|i('m| am) (now |still |currently )?("
  .. "checking|reading|looking|inspecting|running|searching|editing|updating|fixing|testing|verifying|starting|"
  .. "opening|creating|writing|building|investigating|fetching|pulling|pushing|committing|waiting|watching|"
  .. "reviewing|comparing|tracing|finding|grepping|scanning|querying|continuing|proceeding|trying|cleaning|killing|stopping"
  .. "))([^a-z0-9_]|$)")
local answer_opener = vim.regex([[\v\c^(now )?let me\s+(just |briefly )?(take a (moment|second) to )?]]
  .. "(know|be (clear|honest|direct|upfront|explicit)|summari[sz]e|explain|clarify|recap|answer|restate|reiterate)([^a-z0-9_]|$)")

local function substantive(text, n, structured)
  if n < 120 then return false end
  if n >= 320 or text:find("\n\n") or structured then return true end
  text = text:gsub("’", "'")
  return not narration:match_str(text) or answer_opener:match_str(text) ~= nil
end

local housekeeping = {
  watch_pull_request = true, unwatch_pull_request = true, link_pull_request = true, link_pull_requests = true,
  link_issue = true, t3_background_wait = true, taskstop = true, manage_task = true, t3_preview_close = true,
  preview_close = true, device_close = true, t3_thread_organize = true,
}

local function steer(item)
  return item.type == "user_message" and (item.inputIntent == "steer" or item.inputIntent == "promoted_queued_to_steer")
end

local function classify(item)
  if replies[item] then return replies[item] end
  local text = vim.trim(clean(item.text))
  local n = vim.fn.strchars(text)
  local lines = "\n" .. text
  local rich = lines:find("\n#+%s") or lines:find("\n```") or lines:find("\n|[^\n]+|")
  local _, bullets = lines:gsub("\n[ \t]*[%-%*+][ \t]+%S", "")
  local _, numbered = lines:gsub("\n[ \t]*%d+%.[ \t]+%S", "")
  bullets = bullets + numbered
  local traits = { length = n, thin = n <= 260 and not rich and bullets < 2,
    substantive = substantive(text, n, rich or bullets > 0) }
  replies[item] = traits
  return traits
end

-- A short sign-off can follow a substantial answer and a few housekeeping calls.
-- Only the terminal sign-off matters, so remember just the last possible answer.
local function sign_off(turn, item)
  local reply = classify(item)
  turn.retain = reply.thin and turn.answer and turn.length >= reply.length * 1.5 and turn.answer
  if reply.length >= 180 then
    turn.answer = not item.phase and reply.substantive and item.id
    turn.length, turn.tools, turn.work = reply.length, 0, 0
  end
end

-- Async notifications and reasoning do not separate a steer from its answer.
local function retained_replies(items, requests)
  local state, keep, stops, answered = {}, {}, {}, {}
  for _, item in ipairs(items) do
    local r = type(item) == "table" and type(item.id) == "string" and item.runId
    local request = type(item) == "table" and requests[item.requestId]
    local question = type(item) == "table" and item.type == "user_input_request" and type(item.requestId) == "string"
      and (item.questionAnswer or type(request) == "table" and request.answers)
    if question then answered["async-answer:" .. item.requestId] = true end
    if type(r) == "string" and type(item.type) == "string" and item.type ~= "reasoning"
      and item.delivery ~= "async" and not blank(item) then
      local turn = state[r] or {}
      state[r] = turn
      if item.type == "run_interrupt_request" and item.status ~= "cancelled" then stops[r] = true end
      if item.type == "compaction" then turn.compacted = true end
      if item.type == "user_message" and item.text == "/compact" and not (type(item.attachments) == "table" and item.attachments[1]) then
        turn.compact = item.id
      end
      if item.type == "assistant_message" then
        sign_off(turn, item)
        if turn.candidate then keep[turn.candidate] = true end
        turn.candidate = turn.awaiting and item.id
        turn.final, turn.previous, turn.paused, turn.awaiting = item.id, item, false, false
      else
        turn.candidate, turn.awaiting = nil, false
        if question and turn.previous
          and turn.previous.phase ~= "commentary" then keep[turn.previous.id] = true end
        if steer(item) then
          local reply = turn.previous
          if reply and reply.phase ~= "commentary" and (turn.paused or classify(reply).substantive) then
            keep[reply.id] = true
          end
          turn.awaiting = true
        end
        local tool = item.toolName and clean(item.toolName):lower()
        if turn.answer then
          if steer(item) or item.type:match("_request$") then
            turn.answer = nil
          elseif housekeeping[tool and (tool:match(".*__(.+)$") or tool)] then
            turn.tools = turn.tools + 1
            if turn.tools > 4 then turn.answer = nil end
          else
            turn.work = turn.work + 1
            if turn.work > 1 or turn.length < 400 then turn.answer = nil end
          end
        end
        if item.type == "approval_request" or item.type == "user_input_request" or item.type == "secret_request"
          or (tool and (tool:match("askuserquestion$") or tool:match("ask_question$") or tool:match("request_secret$"))) then
          turn.paused = true
        else
          turn.previous = nil
        end
      end
    end
  end
  local compact = {}
  for id, turn in pairs(state) do
    if turn.compact and turn.compacted then compact[id] = turn.compact end
    if turn.final then keep[turn.final] = true end
    if turn.retain then keep[turn.retain] = true end
  end
  return keep, stops, answered, compact
end

function M.build(items, runs, requests, provider, attempts)
  local entries, folds, starts, split = {}, {}, {}, {}
  local now = os.time()
  local keep, stops, answered, compact = retained_replies(items, requests)
  local previous_compaction
  local function append(item)
    local t, id, run_id = item.type, item.id, item.runId
    if t == "user_message" and answered[item.messageId] then return end
    if compact[run_id] and (compact[run_id] == id or t == "run_interrupt_result") then return end
    local run = runs[run_id] or missing_run
    if not visible(item, run, attempts, stops) then return end
    local running = active[run.status] == true
    if run_id and steer(item) then split[run_id] = true end
    local entry
    if t ~= "compaction" then previous_compaction = nil end
    if t == "user_message" or (t == "assistant_message" and (running or not run_id or keep[id] or item.delivery == "async")) then
      entry = messages[item]
      if not entry then
        entry = { kind = t == "user_message" and "user" or "assistant", id = id, text = clean(item.text),
          at = M.epoch(item.startedAt or item.updatedAt) }
        if entry.kind == "user" then entry.attachments = M.attachments(item.attachments)
        else entry.streaming = item.streaming == true end
        messages[item] = entry
      end
      if t == "assistant_message" and folds[run_id] and not running and not run.completedAt and starts[run_id] > 0 then
        local work = folds[run_id]
        work.seconds = math.max(work.seconds, M.epoch(item.completedAt) - starts[run_id])
      end
    elseif t == "approval_request" or t == "user_input_request" then
      entry = card(item, requests[item.requestId], provider)
    elseif t == "error" then
      entry = { kind = "error", id = id, title = clean(item.title or "Error"), text = clean(item.failure.message) }
    elseif t == "compaction" then
      if run_id and previous_compaction == run_id and item.status ~= "failed" then table.remove(entries) end
      previous_compaction = item.status ~= "failed" and run_id or nil
      local text = ({ running = "Compacting context", failed = "Compaction failed",
        interrupted = "Compaction stopped", cancelled = "Compaction stopped" })[item.status] or "Context compacted"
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
      if not work or split[key] or (running and entries[#entries] ~= work) then
        split[key] = nil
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
