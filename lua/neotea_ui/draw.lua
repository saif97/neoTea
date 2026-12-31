-- The one drawing helper. Components return rows; only this file writes them to a buffer.
--
--   segment = { text, highlight?, bg = highlight?, act = action?, url = string?, over = { text, highlight }?,
--               key = string? }
--   row     = { segment..., act = action?, key = string?, parent = string? }
--   action  = { name, argument... } or a function. Enter and a click run it.
--
-- `over` is shown in place of the text and is as wide: for cells that are no text to search or yank, as in a picture.
-- A segment's `key` names what is under the cursor where a row holds several things.
-- Rows that share a `key` belong together. The cursor and scroll position stick to them, or to the first row
-- keyed `parent` once they are gone.
local api, fn = vim.api, vim.fn
local M = {}
local ns = api.nvim_create_namespace("neotea")
local painted = {}

local function valid_utf8(run)
  local out = {}
  for lead, rest in run:gmatch("([\194-\244]?)([\128-\191]*)[\192\193\245-\255]*") do
    local need = lead == "" and 9 or lead < "\224" and 1 or lead < "\240" and 2 or 3
    if #rest >= need then out[#out + 1] = lead .. rest:sub(1, need) end
  end
  return table.concat(out)
end

-- Server text is untrusted: drop invalid bytes, escape sequences, control characters and bidi overrides.
function M.clean(text)
  return (tostring(text or "")
    :gsub("[\128-\255]+", valid_utf8)
    :gsub("\r\n?", "\n")
    :gsub("\27%[[%d;:?]*[ -/]*[@-~]", "")
    :gsub("\27%][^\7\27]*\7?", "")
    :gsub("\t", "    ")
    :gsub("[%z\1-\9\11-\31\127]", "")
    :gsub("\194[\128-\159]", "")
    :gsub("\226\128[\170-\174]", "")
    :gsub("\226\129[\166-\169]", ""))
end

function M.line(text)
  return (M.clean(text):gsub("[ \n]+", function(gap) return gap:find("\n") and " " or nil end))
end

function M.width(text)
  if not text:find("[\128-\255]") then return #text end
  return api.nvim_strwidth(text)
end

-- Split `text` so the first part is at most `max` cells wide.
function M.cut(text, max)
  if not text:find("[\128-\255]") then return text:sub(1, max), text:sub(max + 1) end
  local used = 0
  for at, char in text:gmatch("()([%z\1-\127\192-\255][\128-\191]*)") do
    used = used + M.width(char)
    if used > max then return text:sub(1, at - 1), text:sub(at) end
  end
  return text, ""
end

function M.clip(text, max)
  if M.width(text) <= max then return text end
  return max > 0 and M.cut(text, max - 1) .. "…" or ""
end

local function with(seg, text)
  return { text, seg[2], bg = seg.bg, act = seg.act, url = seg.url, over = seg.over, key = seg.key }
end

function M.segs_width(segs)
  local n = 0
  for _, s in ipairs(segs) do n = n + M.width(s[1]) end
  return n
end

function M.clip_segs(segs, max)
  if M.segs_width(segs) <= max then return segs end
  local out, left = {}, max
  for _, s in ipairs(segs) do
    local w = M.width(s[1])
    if w >= left then
      out[#out + 1] = with(s, M.clip(s[1] .. " ", left))
      break
    end
    out[#out + 1], left = s, left - w
  end
  return out
end

-- Left segments, a gap, right segments: exactly `width` wide. The left side gives way first.
function M.spread(width, left, right)
  right = M.clip_segs(right or {}, width)
  local room = width - M.segs_width(right)
  left = M.clip_segs(left, #right > 0 and math.max(0, room - 1) or room)
  local out = vim.list_extend({}, left)
  out[#out + 1] = { (" "):rep(room - M.segs_width(left)) }
  return vim.list_extend(out, right)
end

-- Appends segments to lines, breaking anywhere once a line is full.
local function writer(width)
  local self = { lines = { {} }, used = 0 }
  function self.newline() self.lines[#self.lines + 1], self.used = {}, 0 end
  local function put(seg, text, size)
    if text == "" then return end
    local line = self.lines[#self.lines]
    local last = line[#line]
    if last and last[2] == seg[2] and last.bg == seg.bg and last.act == seg.act and last.url == seg.url then
      last[1] = last[1] .. text
    else
      line[#line + 1] = with(seg, text)
    end
    self.used = self.used + size
  end
  -- Walks the text once by offset, so one huge line stays linear.
  function self.write(seg)
    local text, from = seg[1], 1
    if not text:find("[\128-\255]") then
      while from <= #text do
        if self.used >= width then self.newline() end
        local to = math.min(#text, from + width - self.used - 1)
        put(seg, text:sub(from, to), to - from + 1)
        from = to + 1
      end
      return
    end
    local size, sizes = 0, {}
    for at, char in text:gmatch("()([%z\1-\127\192-\255][\128-\191]*)") do
      sizes[char] = sizes[char] or M.width(char)
      if self.used + size + sizes[char] > width and self.used + size > 0 then
        put(seg, text:sub(from, at - 1), size)
        self.newline()
        from, size = at, 0
      end
      size = size + sizes[char]
    end
    put(seg, text:sub(from), size)
  end
  return self
end

-- Break at exactly `width` cells. For code.
function M.fold(segs, width)
  local out = writer(math.max(1, width))
  for _, s in ipairs(segs) do out.write(s) end
  return out.lines
end

-- Wrap at spaces. Words longer than a line are broken. For prose.
function M.wrap(segs, width)
  width = math.max(1, width)
  local out = writer(width)
  local word, size, space = {}, 0, nil
  local function flush()
    if size == 0 then return end
    local gap = space and out.used > 0 and 1 or 0
    if out.used + gap + size > width and size <= width and out.used > 0 then
      out.newline()
    elseif gap == 1 then
      out.write(space)
    end
    for _, s in ipairs(word) do out.write(s) end
    word, size, space = {}, 0, nil
  end
  local function push(seg)
    word[#word + 1], size = seg, size + M.width(seg[1])
  end
  for _, s in ipairs(segs) do
    if s.whole then
      push(s)
    else
      for gap, text in s[1]:gmatch("(%s*)(%S*)") do
        if gap ~= "" then
          flush()
          space = with(s, " ")
        end
        if text ~= "" then push(with(s, text)) end
      end
    end
  end
  flush()
  return out.lines
end

-- Put `first` before the first row and `rest` before the others.
function M.inset(rows, first, rest)
  for i, row in ipairs(rows) do table.insert(row, 1, i == 1 and first or rest or first) end
  return rows
end

-- Give a background to every segment that has none.
function M.fill(row, bg)
  for i, s in ipairs(row) do
    row[i] = with(s, s[1])
    row[i].bg = s.bg or bg
  end
  return row
end

-- A filled block with soft top and bottom edges. `tone` names a Neotea<tone>Bg and Edge pair.
function M.box(rows, width, tone)
  local bg, edge = "Neotea" .. tone .. "Bg", "Neotea" .. tone .. "Edge"
  local out = { { { ("▄"):rep(width), edge } } }
  for _, row in ipairs(rows) do
    local line = M.spread(width - 4, row)
    table.insert(line, 1, { "  " })
    line[#line + 1] = { "  " }
    M.fill(line, row.bg or bg)
    line.act = row.act
    out[#out + 1] = line
  end
  out[#out + 1] = { { ("▀"):rep(width), edge } }
  return out
end

function M.at(rows, line, col)
  local row, at = rows and rows[line], 0
  for _, s in ipairs(row or {}) do
    at = at + #s[1]
    if col < at then return s, row end
  end
  return nil, row
end

function M.act_at(rows, line, col)
  local seg, row = M.at(rows, line, col)
  return seg and seg.act or row and row.act
end

-- For 'winbar': every % is escaped, so the text is never evaluated.
function M.statusline(segs)
  local out = {}
  for _, s in ipairs(segs) do
    out[#out + 1] = ("%%#%s#%s"):format(s[2] or "NeoteaText", (s[1]:gsub("%%", "%%%%")))
  end
  return table.concat(out)
end

local function mark(buf, line, from, to, opts)
  opts.end_col = to
  api.nvim_buf_set_extmark(buf, ns, line, from, opts)
end

local function write_marks(buf, line, row)
  local at, bg, bg_from = 0, nil, 0
  for _, s in ipairs(row) do
    if s.bg ~= bg then
      if bg and at > bg_from then mark(buf, line, bg_from, at, { hl_group = bg, priority = 100 }) end
      bg, bg_from = s.bg, at
    end
    local to = at + #s[1]
    if to > at and (s[2] or s.url) then
      mark(buf, line, at, to, { hl_group = s[2], url = s.url, priority = 200 })
    end
    if s.over then
      mark(buf, line, at, to, { virt_text = { s.over }, virt_text_pos = "overlay", hl_mode = "combine" })
    end
    at = to
  end
  if bg and at > bg_from then mark(buf, line, bg_from, at, { hl_group = bg, priority = 100 }) end
end

-- Write only the rows that changed, so the rest of the buffer is never touched.
function M.paint(buf, rows)
  if #rows == 0 then rows = { {} } end
  local old = painted[buf]
  local first, a, b = 1, old and #old or 0, #rows
  if old then
    local function same(x, y) return x == y or vim.deep_equal(x, y) end
    while first <= a and first <= b and same(old[first], rows[first]) do first = first + 1 end
    while a >= first and b >= first and same(old[a], rows[b]) do a, b = a - 1, b - 1 end
  end
  painted[buf] = rows
  if a < first and b < first then return end
  local lines = {}
  for i = first, b do
    local text = {}
    for j, s in ipairs(rows[i]) do text[j] = s[1] end
    lines[#lines + 1] = table.concat(text)
  end
  vim.bo[buf].modifiable = true
  api.nvim_buf_clear_namespace(buf, ns, first - 1, old and a or -1)
  api.nvim_buf_set_lines(buf, first - 1, old and a or -1, false, lines)
  for i = first, b do write_marks(buf, i - 1, rows[i]) end
  vim.bo[buf].modifiable = false
end

function M.forget(buf) painted[buf] = nil end

-- Where the row at `line` of `old` is in `new`.
local function moved(old, new, line)
  local row = old[line]
  if not row or row == new[line] or not row.key then return math.min(line, #new) end
  local start = line
  while start > 1 and old[start - 1].key == row.key do start = start - 1 end
  for i, r in ipairs(new) do
    if r.key == row.key then
      local to = i
      while to < i + line - start and new[to + 1] and new[to + 1].key == row.key do to = to + 1 end
      return to
    end
  end
  for i, r in ipairs(row.parent and new or {}) do if r.key == row.parent then return i end end
  return math.min(line, #new)
end

-- Paint a window's buffer and keep the cursor, scroll position and selection on the same rows.
-- Goes to the end instead when `follow` is set and nothing is selected.
function M.refresh(win, buf, rows, follow)
  local old = painted[buf]
  if #rows == 0 then rows = { {} } end
  local here = api.nvim_get_current_win() == win
  local anchor = here and fn.mode():match("^[vV\22]") and fn.getpos("v")
  local view = api.nvim_win_call(win, fn.winsaveview)
  M.paint(buf, rows)
  if follow and not anchor then
    api.nvim_win_set_cursor(win, { #rows, #api.nvim_buf_get_lines(buf, -2, -1, false)[1] })
    api.nvim_win_call(win, function() vim.cmd("keepjumps normal! zb") end)
    return
  end
  if not old then return end
  local want = vim.tbl_extend("force", view, {
    lnum = moved(old, rows, view.lnum), topline = moved(old, rows, view.topline),
  })
  if anchor then
    local line = moved(old, rows, anchor[2])
    if fn.getpos("v")[2] ~= line then
      vim.cmd("normal! o")
      pcall(api.nvim_win_set_cursor, win, { line, anchor[3] - 1 })
      vim.cmd("normal! o")
    end
  end
  api.nvim_win_call(win, function()
    if not vim.deep_equal(fn.winsaveview(), want) then fn.winrestview(want) end
  end)
end

return M
