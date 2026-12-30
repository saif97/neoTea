-- Approvals and questions act only on what the user has read. For each pending request on screen this keeps
-- the entry exactly as drawn, how many of its rows have been visible, and since when all of them were.
local api, fn = vim.api, vim.fn
local layout = require("neotea_ui.layout")
local server = require("neotea.api")
local M = {}

-- A key pressed this soon after something appeared was meant for what was there before.
local READ_MS = 400
function M.too_soon(since) return since ~= nil and vim.uv.hrtime() - since < READ_MS * 1e6 end

-- Request, entry and step ids are unique within a thread only. Anything kept for one belongs to its thread.
-- `of(S, "picks", thread)` is that thread's share of a table on S, and key() names one request in a flat table.
function M.of(S, name, thread)
  S[name][thread] = S[name][thread] or {}
  return S[name][thread]
end
function M.key(kind, thread, id) return ("%s:%d:%s:%s"):format(kind, #thread, thread, id) end

-- What is on its way to the server: "send:<thread>", a request's key(), "stop:<thread>", ... Outlives the tab.
local inflight = {}
function M.busy(what) return inflight[what] end
function M.set_busy(what, value) inflight[what] = value end

-- Before drawing: drop everything known about a request that changed.
function M.track(S, thread)
  local shown = {}
  for _, e in ipairs(thread and thread.entries or {}) do
    if e.request_id and e.pending then
      local old = S.shown[e.id]
      if old and old.thread == thread.id and vim.deep_equal(old.entry, e) then
        shown[e.id] = old
      else
        shown[e.id] = { thread = thread.id, entry = vim.deepcopy(e), seen = 0 }
        -- Choices made for an earlier version of a question don't carry over.
        local asked = M.of(S, "asked", thread.id)
        if asked[e.id] and not vim.deep_equal(asked[e.id], e) then M.of(S, "picks", thread.id)[e.id] = nil end
        asked[e.id] = shown[e.id].entry
      end
    end
  end
  S.shown = shown
end

local function owner(row)
  for _, s in ipairs(row) do
    if type(s.act) == "table" and (s.act[1] == "respond" or s.act[1] == "answer") then return s.act[2] end
  end
end

-- The text was wrapped anew, so what was visible before says nothing.
function M.forget_read(S)
  for _, rec in pairs(S.shown) do rec.seen, rec.read_at, rec.page_at, rec.obscured = 0, nil, nil, nil end
end

-- After drawing: find each request's rows. The last one holds its buttons.
function M.place(S)
  for _, rec in pairs(S.shown) do rec.first, rec.last = nil, nil end
  for i, row in ipairs(S.rows.conversation) do
    local rec = S.shown[row.key]
    if rec then rec.first = rec.first or i end
    rec = S.shown[owner(row)]
    if rec then rec.first, rec.last = rec.first or i, i end
  end
  M.look(S)
end

local function viewport(S)
  local win = S.win.conversation
  local view = api.nvim_win_call(win, fn.winsaveview)
  local info = fn.getwininfo(win)[1]
  local height = info.height
  local top = view.topline
  -- A card without its own space hides the rows behind it.
  local clear = S.card_covers and layout.valid(S, "card") and top + api.nvim_win_get_height(S.win.card) + 3 or top
  -- The minimum card width can exceed a very narrow or just-resized window.
  if S.pad + S.text_width > api.nvim_win_get_width(win) then clear = top + height end
  return clear, top + height - 1, height, view.leftcol, info
end

-- The conversation does not wrap. Convert just the visible part of this
-- request to screen coordinates, including the window's winbar offset.
local function obscured(S, info, from, to)
  local left = info.wincol - 1 + S.pad
  local top = info.winrow - 1 + info.winbar + from - info.topline
  for _, win in ipairs(api.nvim_tabpage_list_wins(S.tab or 0)) do
    if not layout.name_of(S, win) then
      local config = api.nvim_win_get_config(win)
      if config.relative ~= "" and not config.hide then
        local pos = api.nvim_win_get_position(win)
        local border = config.border and 2 or 0
        if pos[1] <= top + to - from and pos[1] + config.height + border > top
          and pos[2] < left + S.text_width and pos[2] + config.width + border > left then return true end
      end
    end
  end
  return false
end

-- Note which rows are visible now. They count from the top down, without gaps.
function M.look(S)
  if S.popup or not layout.valid(S, "conversation") then return end
  local top, bottom, _, leftcol, info = viewport(S)
  if leftcol > 0 then return end
  for _, rec in pairs(S.shown) do
    local from, to = math.max(top, rec.first or 0), math.min(bottom, rec.last or -1)
    rec.obscured = from <= to and obscured(S, info, from, to)
    if rec.obscured then
      rec.seen, rec.read_at, rec.page_at = 0, nil, nil
    elseif from <= to and from <= rec.first + rec.seen and to >= rec.first + rec.seen then
      rec.seen, rec.page_at = to - rec.first + 1, vim.uv.hrtime()
      if to == rec.last then rec.read_at = rec.page_at end
    end
  end
end

-- Scroll a request into view, or the next part of one that does not fit.
function M.reveal(S, rec)
  if not rec.last or S.shown[rec.entry.id] ~= rec then return end
  local win, count = S.win.conversation, api.nvim_buf_line_count(S.buf.conversation)
  local _, _, height = viewport(S)
  local last = rec.last + 1 >= count and count or rec.last
  local top = math.max(1, last - height + 1)
  if last - rec.first >= height then top = rec.first + (rec.read_at and 0 or math.min(rec.seen, rec.last - rec.first)) end
  local line = math.min(last, top + height - 1)
  api.nvim_win_set_cursor(win, { line, 0 })
  api.nvim_win_call(win, function() fn.winrestview({ topline = top, leftcol = 0, lnum = line, col = S.pad }) end)
  S.placed = { line, S.pad }
  M.look(S)
  if rec.read_at then rec.read_at = vim.uv.hrtime() end
end

-- The request as drawn and its record, if the live one is still the same.
function M.current(S, id)
  local rec, thread = S.shown[id], S.id and server.thread(S.id)
  for _, e in ipairs(rec and rec.thread == S.id and thread and thread.entries or {}) do
    if e.id == id and vim.deep_equal(e, rec.entry) then return rec.entry, rec end
  end
end

-- Like current(), but nil and the record if the user has not had the whole request on screen.
function M.confirm(S, id)
  M.look(S)
  local entry, rec = M.current(S, id)
  if not entry then return end
  if rec.obscured or M.too_soon(rec.page_at) then return nil, rec end
  local top, bottom, height, leftcol = viewport(S)
  local covered = top + height - 1 > bottom
  -- All of it must be visible now. One taller than the window has been read in parts, so its end will do.
  local on_screen = rec.last and rec.last >= top and rec.last <= bottom and leftcol == 0 and not S.popup
    and (rec.first >= top or (rec.last - rec.first >= height and not covered))
  if not rec.read_at or not on_screen then return nil, rec, true end
  if M.too_soon(rec.read_at) then return nil, rec end
  -- A second press must not fall through to the next request.
  for _, other in pairs(S.shown) do other.held = other ~= rec end
  return entry
end

-- The request a key press means: the one under the cursor, or the first on screen.
function M.target(S, wanted)
  local under = S.rows.conversation[api.nvim_win_get_cursor(S.win.conversation)[1]]
  local rec = under and S.shown[under.key]
  if not rec then
    local top, bottom = viewport(S)
    local first, visible
    for _, r in pairs(S.shown) do
      if r.last then
        if not first or r.first < first.first then first = r end
        if r.last >= top and r.first <= bottom then
          if M.busy(M.key("request", r.thread, r.entry.request_id)) then return end
          if not visible or r.first < visible.first then visible = r end
        end
      end
    end
    rec = visible or first
  end
  if not rec or not wanted[rec.entry.kind] or M.busy(M.key("request", rec.thread, rec.entry.request_id)) then return end
  if rec.held then return layout.notify("Move the cursor to the next request to act on it.", vim.log.levels.INFO) end
  return rec.entry
end

-- The user moved the cursor onto a request.
function M.moved(S)
  local row = S.rows.conversation and S.rows.conversation[api.nvim_win_get_cursor(0)[1]]
  local rec = row and S.shown[row.key]
  if rec then rec.held = false end
end

return M
