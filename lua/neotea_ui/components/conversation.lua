local draw, format, markdown = require("neotea_ui.draw"), require("neotea_ui.format"), require("neotea_ui.markdown")
local M = {}
local DETAIL_LINES, DETAIL_BYTES = 200, 100 * 1024
local MAX_FILES = 10 -- pictures of a message, and names of the files that are not one

-- Enough of a step's body to fill DETAIL_LINES rows. Bodies can be megabytes, so this comes before cleaning.
local function head(text)
  local at = 0
  for _ = 1, 2 * DETAIL_LINES do -- twice, because the headers of a patch are not shown
    at = text:find("\n", at + 1, true)
    if not at or at > DETAIL_BYTES then break end
  end
  return text:sub(1, math.min(at or #text, DETAIL_BYTES))
end

-- The images of a message, laid out as in T3: one keeps its proportions, up to 192 pixels high. Several share a block of
-- 320 by 192 or more, each cut to fill its part. Nil and maybe a reason if there is nothing to show but names.
local function pictures(images, width, ctx, id)
  local function picture(a, columns, lines, cover)
    local rows, problem = ctx.image(a, columns, lines, id, cover)
    for _, row in ipairs(rows or {}) do row[1].act = { "open_image", a } end
    return rows, problem
  end
  if #images == 0 then return end
  if #images == 1 then return picture(images[1], math.floor(width * 0.8), 12) end
  local whole = math.min(40, width)
  local half = math.floor((whole - 1) / 2)
  local function beside(left, right)
    for y, row in ipairs(left) do vim.list_extend(row, { { " " }, right[y][1] }) end
    return left
  end
  -- A picture with `cover` is nil only where there are none at all, so the first one tells.
  if #images == 3 then
    local wide = math.floor(whole * 0.6)
    local left = picture(images[1], wide, 12, true)
    if not left then return end
    local right = picture(images[2], whole - wide - 1, 6, true)
    return beside(left, vim.list_extend(right, picture(images[3], whole - wide - 1, 6, true)))
  end
  local rows, lines = {}, #images == 2 and 12 or 6
  for i = 1, #images, 2 do
    local left = picture(images[i], images[i + 1] and half or whole, lines, true)
    if not left then return end
    vim.list_extend(rows, images[i + 1] and beside(left, picture(images[i + 1], whole - half - 1, lines, true)) or left)
  end
  return rows
end

local function user(e, width, ctx)
  local rows = e.text:find("%S") and markdown.render(e.text, math.min(width - 4, 72), { hl = "NeoteaBright", keep_breaks = true }) or {}
  local images = vim.tbl_filter(function(a) return a.kind == "image" and a.id ~= nil end, e.attachments or {})
  images = vim.list_slice(images, 1, MAX_FILES)
  local above, problem = pictures(images, width, ctx, e.id)
  above = above or {}
  if above[1] then draw.inset(above, { (" "):rep(width - draw.segs_width(above[1])) }) end
  -- The others by name. The names are the server's text.
  local files = vim.tbl_filter(function(a) return #above == 0 or not vim.list_contains(images, a) end, e.attachments or {})
  local room = math.min(width - 4, 60)
  for i, file in ipairs(files) do
    if i > MAX_FILES then
      rows[#rows + 1] = { { ("+ %d more"):format(#files - MAX_FILES), "NeoteaMuted" } }
      break
    end
    rows[#rows + 1] = { { draw.clip("▣ " .. draw.line(file.name) .. "  " .. format.size(file.size), room), "NeoteaMuted" } }
  end
  if problem then rows[#rows + 1] = { { draw.clip("  Not shown: " .. draw.line(problem), room), "NeoteaDim" } } end
  if #rows == 0 then return above end
  local widest = 1
  for _, row in ipairs(rows) do widest = math.max(widest, draw.segs_width(row)) end
  return vim.list_extend(above, draw.inset(draw.box(rows, widest + 4, "User"), { (" "):rep(width - widest - 4) }))
end

local function assistant(e, width, ctx)
  local rows = markdown.render(e.text, width)
  if e.streaming and ctx.live(ctx.thread) then
    rows[#rows + 1] = { { "▍", "NeoteaBlue" } }
  elseif format.time(e.at) then
    vim.list_extend(rows, { {}, { { format.time(e.at), "NeoteaDim" } } })
  end
  return rows
end

local verbs = {
  { "edit", "changed %d file%s" }, { "read", "read %d file%s" }, { "command", "ran %d command%s" },
  { "search", "searched %d time%s" }, { "tool", "used %d tool%s" },
}
local function summary(e, ctx, running)
  local counts, parts = {}, {}
  for _, s in ipairs(e.steps) do counts[s.kind] = (counts[s.kind] or 0) + 1 end
  for _, verb in ipairs(verbs) do
    local n = counts[verb[1]]
    if n then parts[#parts + 1] = verb[2]:format(n, n == 1 and "" or "s") end
  end
  local text = running and "Working" or "Worked"
  local seconds = ctx.elapsed(e)
  if seconds > 0 then text = text .. " for " .. format.duration(seconds) end
  local did = table.concat(parts, ", ")
  return did == "" and text or text .. " · " .. did:sub(1, 1):upper() .. did:sub(2)
end

local function step_mark(s, live)
  if s.status == "failed" then return "✗", "NeoteaRed" end
  if s.status == "cancelled" or s.status == "interrupted" then return "–", "NeoteaDim" end
  if s.status == "running" or s.status == "pending" or s.status == "waiting" then
    if not live then return "–", "NeoteaDim" end
    return "●", "NeoteaBlue"
  end
  if s.kind == "command" then return "$", "NeoteaDim" end
  if s.kind == "thinking" then return "✻", "NeoteaDim" end
  return "✓", "NeoteaGreen"
end

local function detail(s, label, width, body)
  local rows = {}
  if body.loading then
    return draw.box({ { { "Loading…", "NeoteaDim" } } }, width, "Block")
  elseif body.error then
    rows = draw.wrap({ { draw.line(body.error) .. " Fold and unfold this step to try again.", "NeoteaRed" } }, width - 4)
    return draw.box(rows, width, "Block")
  end
  local function add(line, hl) vim.list_extend(rows, draw.fold({ { line, hl } }, width - 4)) end
  if draw.width(label) > width - 4 or s.label:find("\n") then
    for _, l in ipairs(vim.split(draw.clean(head(s.label)), "\n")) do add(l, "NeoteaText") end
  end
  local text = vim.trim(body.detail or "")
  if (body.diff or "") ~= "" then
    text = body.diff
    for _, l in ipairs(markdown.patch_lines(head(text))) do vim.list_extend(rows, markdown.diff_line(l, width - 4)) end
  elseif text ~= "" then
    for _, l in ipairs(vim.split(vim.trim(draw.clean(head(text))), "\n")) do add(l, "NeoteaMuted") end
  end
  if #rows == 0 then rows[1] = { { "No output", "NeoteaDim" } } end
  if #rows > DETAIL_LINES or #head(text) < #text then
    rows = vim.list_slice(rows, 1, DETAIL_LINES)
    rows[#rows + 1] = { { "… cut after " .. #rows .. " lines", "NeoteaDim" } }
  end
  return draw.box(rows, width, "Block")
end

local function work(e, width, ctx)
  -- Nothing runs on a machine that is not online.
  local live = ctx.live(ctx.thread)
  local running = e.running and live
  local open = ctx.is_open(e.id, running)
  local rows = { { { open and "▾ " or "▸ ", "NeoteaDim" }, { draw.clip(summary(e, ctx, running), width - 2), "NeoteaMuted" },
    act = { "fold", e.id, not open } } }
  local bar = { "│ ", "NeoteaLine" }
  for i, s in ipairs(open and e.steps or {}) do
    local id, before = e.id .. ":" .. (s.id or i), #rows
    if s.kind == "text" then
      local text = s.detail ~= "" and s.detail or s.label
      rows[#rows + 1] = { bar }
      vim.list_extend(rows, draw.inset(markdown.render(text, width - 2), bar))
      rows[#rows + 1] = { bar }
    else
      local more, label = ctx.is_open(id, false), draw.line(s.label)
      local mark, hl = step_mark(s, live)
      local foldable = s.deferred or (s.detail or "") ~= "" or (s.diff or "") ~= "" or draw.width(label) > width - 6
      rows[#rows + 1] = { bar, { mark .. " ", hl }, { draw.clip(label, width - 6), s.status == "failed" and "NeoteaRed" or "NeoteaMuted" },
        foldable and { more and " ▾" or " ▸", "NeoteaDim" } or nil, act = foldable and { "fold", id, not more, e.id, s.id } or nil }
      if more and foldable then vim.list_extend(rows, draw.inset(detail(s, label, width - 2, ctx.body(e, s)), bar)) end
    end
    for r = before + 1, #rows do rows[r].key, rows[r].parent = id, e.id end
  end
  return rows
end

local outcomes = { approved = "✓ Approved", declined = "Declined", answered = "✓ Answered", closed = "Closed" }

-- Preserve line breaks, spaces and literal markup in text the user acts on.
local function literal(record, key, hl, width, prefix)
  local text = draw.clean(record[key])
  local ranges = record.escapes and record.escapes[key] or {}
  local rows, index = {}, 1
  for from, stop in (text .. "\n"):gmatch("()[^\n]*()\n") do
    local segments = {}
    if prefix and from == 1 then segments[1] = { prefix, hl } end
    while ranges[index] and ranges[index][1] < stop do
      local first, last = unpack(ranges[index])
      segments[#segments + 1] = { text:sub(from, first - 1), hl }
      segments[#segments + 1] = { text:sub(first, last), "NeoteaEscape" }
      from, index = last + 1, index + 1
    end
    segments[#segments + 1] = { text:sub(from, stop - 1), hl }
    vim.list_extend(rows, draw.fold(segments, width))
  end
  return rows
end

local function approval(e, width, ctx)
  local rows = literal(e, "title", "NeoteaBold", width - 4)
  if e.notes then vim.list_extend(rows, literal(e, "notes", "NeoteaText", width - 4)) end
  rows[#rows + 1] = {}
  if (e.detail or "") ~= "" then
    -- Shown whole and exactly as sent: this is what gets approved.
    local lines = literal(e, "detail", "NeoteaBright", width - (e.command and 6 or 4))
    vim.list_extend(rows, e.command and draw.inset(lines, { "$ ", "NeoteaDim" }, { "  " }) or lines)
    rows[#rows + 1] = {}
  end
  if not e.pending then
    rows[#rows + 1] = { { outcomes[e.outcome], "NeoteaMuted" } }
  elseif ctx.answering(e.request_id) then
    rows[#rows + 1] = { { "Sending…", "NeoteaMuted" } }
  else
    rows[#rows + 1] = { { " " .. ctx.key("accept") .. "  Approve ", "NeoteaYes", act = { "respond", e.id, "accept" } }, { "  " },
      { " " .. ctx.key("decline") .. "  Decline ", "NeoteaNo", act = { "respond", e.id, "decline" } } }
  end
  return draw.box(rows, width, "User")
end

local function question(e, width, ctx)
  local rows = {}
  local inner = width - 4
  for n, q in ipairs(e.questions) do
    if n > 1 then rows[#rows + 1] = {} end
    if (q.header or "") ~= "" then vim.list_extend(rows, literal(q, "header", "NeoteaMuted", inner)) end
    vim.list_extend(rows, literal(q, "text", "NeoteaBold", inner))
    if e.pending then
      local pick = ctx.picks(e.id, q.id)
      local function option(o, chosen, act)
        local mark = q.multiple and (chosen and "☑ " or "☐ ") or chosen and "◉ " or "○ "
        local lines = literal(o, "label", chosen and "NeoteaBright" or "NeoteaText", inner - 2)
        if (o.description or "") ~= "" then vim.list_extend(lines, literal(o, "description", "NeoteaMuted", inner - 2)) end
        if o.display_value then vim.list_extend(lines, literal(o, "display_value", "NeoteaBright", inner - 2, "Value: ")) end
        draw.inset(lines, { mark, chosen and "NeoteaGreen" or "NeoteaDim" }, { "  " })
        for _, row in ipairs(lines) do row.act = act end
        vim.list_extend(rows, lines)
      end
      for i, o in ipairs(q.options) do
        option(o, pick.chosen[i], { "pick", e.id, q.id, i })
      end
      if q.custom ~= false then
        option({ label = pick.other or "Something else…" }, pick.other ~= nil, { "pick_other", e.id, q.id })
      end
    elseif q.answer then
      vim.list_extend(rows, literal(q, "answer", "NeoteaBright", inner))
    end
  end
  rows[#rows + 1] = {}
  if not e.pending then
    rows[#rows + 1] = { { outcomes[e.outcome], "NeoteaMuted" } }
  elseif ctx.answering(e.request_id) then
    rows[#rows + 1] = { { "Sending…", "NeoteaMuted" } }
  else
    rows[#rows + 1] = { { " " .. ctx.key("accept") .. "  Answer ", "NeoteaYes", act = { "answer", e.id } } }
  end
  return draw.box(rows, width, "User")
end

local function error_block(e, width)
  local rows = { { { "✗ " .. draw.line(e.title), "NeoteaRed" } } }
  if (e.text or "") ~= "" then vim.list_extend(rows, markdown.render(e.text, width - 4, { keep_breaks = true })) end
  return draw.box(rows, width, "Error")
end

local function note(e, width)
  local text = draw.clip(draw.line(e.text), width - 8)
  local side = math.floor((width - draw.width(text) - 2) / 2)
  local rule = { ("─"):rep(side), "NeoteaLine" }
  return { { rule, { " " .. text .. " ", "NeoteaDim" }, rule } }
end

local kinds = {
  user = user, assistant = assistant, work = work, approval = approval, question = question, error = error_block, note = note,
}

local function hint(ctx)
  local t, connection = ctx.thread, ctx.connection
  if t and t.starting or ctx.creating then return "Starting…" end
  if ctx.missing then return "This thread is gone. Pick another one, but copy your draft first if you need it." end
  if t and t.new then return "New thread in " .. draw.line(t.project) end
  if connection.status == "offline" or connection.status == "unpaired" then return "Offline. " .. draw.line(connection.message) end
  if t then return t.loaded and "No messages yet." or "Loading…" end
  if connection.status == "connecting" then return "Connecting…" end
  return "No threads yet. Press " .. ctx.key("chat.new") .. " to start one."
end

-- Entries that did not change keep their rows: ctx.cache maps an entry id to { entry, rows }.
function M.render(ctx)
  local left, t = { (" "):rep(ctx.pad) }, ctx.thread
  local rows = { { left } }
  if not t or #t.entries == 0 then
    vim.list_extend(rows, draw.inset(draw.wrap({ { hint(ctx), "NeoteaMuted" } }, ctx.text_width), left))
    rows[#rows + 1] = { left }
    return rows
  end
  if t.has_earlier then
    rows[#rows + 1] = { left, { "↑ Load earlier messages", "NeoteaMuted" }, { "  " .. ctx.key("earlier"), "NeoteaDim" }, act = { "earlier" } }
    rows[#rows + 1] = { left }
  end
  for _, e in ipairs(t.entries) do
    local hit = ctx.cache[e.id]
    if not hit or not vim.deep_equal(hit.entry, e) then
      local drawn = kinds[e.kind] and kinds[e.kind](e, ctx.text_width, ctx) or {}
      drawn[#drawn + 1] = {}
      draw.inset(drawn, left)
      for _, row in ipairs(drawn) do row.key = row.key or e.id end
      hit = { entry = vim.deepcopy(e), rows = drawn }
      ctx.cache[e.id] = hit
    end
    for _, row in ipairs(hit.rows) do rows[#rows + 1] = row end
  end
  return rows
end

-- The bar above the conversation. With several machines, the message box says when the thread's one is not online.
function M.title(ctx)
  local t = ctx.thread
  local right = { { ctx.key("help") .. "  keys  ", "NeoteaDim" } }
  local connection = ctx.connection
  if not ctx.several and connection.status ~= "online" then
    right = { { draw.clip(draw.line(connection.message or connection.status), math.floor(ctx.width / 2)) .. "  ", "NeoteaAmber" } }
  end
  if not t then return draw.spread(ctx.width, {}, right) end
  return draw.spread(ctx.width, { { "  " }, format.badge(t.project), { " " .. draw.line(t.project) .. "  ", "NeoteaMuted" },
    { "/  ", "NeoteaDim" }, { draw.line(t.title), "NeoteaBright" } }, right)
end

return M
