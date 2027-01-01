-- Windows: a threads split, a conversation split, a composer split with the message box floating
-- in its frame, and an info card floating over the conversation. All in one tabpage.
local api, fn = vim.api, vim.fn
local draw, highlights = require("neotea_ui.draw"), require("neotea_ui.highlights")
local M = {}

-- Wide enough to show the thread list next to the conversation.
function M.wide() return vim.o.columns >= 110 end

function M.notify(message, level)
  vim.notify("neotea: " .. draw.clip(draw.line(message), math.max(20, vim.o.columns - 30)), level or vim.log.levels.ERROR)
end

-- Explain why a key did nothing. Echoed, not notified: a notification plugin's float could
-- cover the very request this is about. A held key shows it once.
local hinted = { text = nil, at = 0 }
function M.hint(message)
  local now = vim.uv.hrtime()
  local again = hinted.text == message and now - hinted.at < 1e9
  hinted.text, hinted.at = message, now
  if again then return end
  api.nvim_echo({ { "neotea: " .. draw.clip(draw.line(message), math.max(20, vim.o.columns - 30)) } }, false, {})
end

function M.valid(S, name) return S.win[name] ~= nil and api.nvim_win_is_valid(S.win[name]) end

function M.name_of(S, win)
  if S.popup and S.popup.win == win then return "popup" end
  for name, w in pairs(S.win) do if w == win then return name end end
end

-- Autocommands can change what a window shows. Never touch one that is not ours.
local function options(win, buf, extra)
  assert(api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf, "another plugin took over neotea's window")
  -- [0] makes these :setlocal. Plain vim.wo[win] would also change the global values.
  local wo = vim.wo[win][0]
  local set = vim.tbl_extend("force", {
    number = false, relativenumber = false, signcolumn = "no", foldcolumn = "0", foldenable = false, list = false,
    cursorline = false, cursorcolumn = false, colorcolumn = "", statuscolumn = "", spell = false, conceallevel = 0,
    wrap = false, scrolloff = 0, sidescrolloff = 0, winhighlight = highlights.winhighlight,
    -- With 'ambiwidth' set to double, Neovim refuses the line character here.
    fillchars = ("eob: ,vert:|,stl: ,stlnc: ,horiz: ,horizup: ,horizdown: ,vertleft:|,vertright:|,verthoriz:|")
      :gsub("|", api.nvim_strwidth("│") == 1 and "│" or "|"),
  }, extra or {})
  -- A float with its own statusline shows it as an extra row.
  if vim.o.laststatus ~= 3 and api.nvim_win_get_config(win).relative == "" then set.statusline = " " end
  for name, value in pairs(set) do wo[name] = value end
  -- Later, because Neovim splits a fixed window when this runs during startup (`nvim -c Neotea`).
  vim.schedule(function() if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then vim.wo[win][0].winfixbuf = true end end)
end

function M.name(buf, name)
  -- A restored session can hold buffers with our names.
  if not pcall(api.nvim_buf_set_name, buf, "neotea:" .. name) then
    api.nvim_buf_set_name(buf, ("neotea:%s-%d"):format(name, vim.uv.hrtime()))
  end
end

function M.is_empty(buf) return api.nvim_buf_line_count(buf) == 1 and fn.getbufoneline(buf, 1) == "" end

function M.buffer(name)
  local buf = api.nvim_create_buf(false, true)
  M.name(buf, name)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].undolevels = -1
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "neotea"
  return buf
end

function M.open_tab(S)
  S.tab = api.nvim_open_tabpage(S.buf.conversation, false, {})
  S.win.conversation = api.nvim_tabpage_get_win(S.tab)
  -- Fixed, or a user's 'winwidth' and 'winheight' stretch it on every focus.
  options(S.win.conversation, S.buf.conversation, { winfixwidth = true, winfixheight = true })
  api.nvim_set_current_tabpage(S.tab)
  assert(api.nvim_get_current_tabpage() == S.tab, "another plugin switched away from neotea's tab")
end

-- A session saved with neotea open restores an empty tab in its place. Close it, or they add up.
function M.close_leftover(S)
  for _, tab in ipairs(api.nvim_list_tabpages()) do
    local wins = api.nvim_tabpage_list_wins(tab)
    local buf = api.nvim_win_get_buf(wins[1])
    if tab ~= S.tab and tab ~= S.from and #wins == 1 and api.nvim_buf_get_name(buf) == "" and vim.bo[buf].buftype == ""
      and not vim.bo[buf].modified and M.is_empty(buf) then
      return vim.cmd("tabclose " .. api.nvim_tabpage_get_number(tab))
    end
  end
end

local function ensure(S, name, want, config, extra)
  if want and M.valid(S, name) then
    if config.relative then api.nvim_win_set_config(S.win[name], config) end
    return
  end
  local old = M.valid(S, name) and S.win[name]
  S.win[name] = nil
  if want then
    S.win[name] = api.nvim_open_win(S.buf[name], false, config)
    options(S.win[name], S.buf[name], extra)
  elseif old then
    if old == api.nvim_get_current_win() then api.nvim_set_current_win(S.win.conversation) end
    api.nvim_win_close(old, true)
  end
end

-- Space for text in the conversation. The composer lines up with it.
local function measure(S)
  local width = api.nvim_win_get_width(S.win.conversation)
  local beside = M.valid(S, "card") and width >= S.parts.card.width + 62
  local room = beside and width - S.parts.card.width - 5 or width
  S.card_covers = M.valid(S, "card") and not beside
  local text = math.max(10, math.min(S.config.text_width, room - 6))
  local pad = math.max(2, math.floor((room - text) / 2))
  S.pad, S.text_width = pad, text
end

local MIN_SIDE = 10
local function side_width(S) return math.min(S.want_width or S.config.sidebar_width, vim.o.columns - 30) end

-- A sidebar width we did not set is the user's, unless the terminal or 'winwidth' just changed.
function M.keep_width(S)
  if not M.valid(S, "sidebar") or S.columns ~= vim.o.columns or S.winwidth ~= vim.o.winwidth then return end
  local width = api.nvim_win_get_width(S.win.sidebar)
  if width ~= side_width(S) then S.want_width = math.max(MIN_SIDE, width) end
end

local function apply(S, composer)
  S.compact = vim.o.lines < 26
  local side = S.want_side
  if side == nil then side = M.wide() end
  local columns = side_width(S)
  -- A narrow terminal has no room for it.
  if columns < MIN_SIDE then side = false end
  ensure(S, "sidebar", side, { split = "left", win = -1, width = columns }, { winfixwidth = true })
  if side then api.nvim_win_set_width(S.win.sidebar, columns) end
  S.columns, S.winwidth = vim.o.columns, vim.o.winwidth

  local conv = S.win.conversation
  local height = composer({ compact = S.compact, pad = 2, text_width = 10, strip = S.strip }).height
  ensure(S, "composer", true, { split = "below", win = conv, height = height }, { winfixwidth = true, winfixheight = true })
  api.nvim_win_set_height(S.win.composer, height)

  local width = api.nvim_win_get_width(conv)
  local card = S.want_card
  if card == nil then card = width >= 125 and api.nvim_win_get_height(conv) > 14 end
  local card_width = math.min(S.parts.card.width, width - 4)
  ensure(S, "card", card, {
    relative = "win", win = conv, row = 1, col = width - card_width - 4, width = math.max(1, card_width),
    height = M.valid(S, "card") and api.nvim_win_get_height(S.win.card) or 1,
    border = "rounded", style = "minimal", focusable = false, mouse = true, zindex = 20,
  })

  measure(S)
  local box = composer({ compact = S.compact, pad = S.pad, text_width = S.text_width, strip = S.strip }).input
  ensure(S, "input", true, vim.tbl_extend("error", box, {
    relative = "win", win = S.win.composer, style = "minimal", border = "none", zindex = 30,
  }), { wrap = true, linebreak = true })
end

-- `composer(ctx)` returns the composer frame's height and where the message box sits in it.
function M.apply(S, composer)
  if S.busy or not M.valid(S, "conversation") or api.nvim_get_current_tabpage() ~= S.tab then return end
  S.busy = true
  local ok, err = pcall(apply, S, composer)
  S.busy = false
  if not ok then error(err, 0) end
end

-- Put a draft buffer in the message box.
function M.set_input(S, buf)
  S.buf.input = buf
  if not M.valid(S, "input") or api.nvim_win_get_buf(S.win.input) == buf then return end
  vim.wo[S.win.input][0].winfixbuf = false
  api.nvim_win_set_buf(S.win.input, buf)
  options(S.win.input, buf, { wrap = true, linebreak = true })
end

function M.focus(S, name)
  if fn.mode() == "i" and name ~= "input" then vim.cmd("stopinsert") end
  if M.valid(S, name) then api.nvim_set_current_win(S.win[name]) end
  if name == "input" then vim.cmd("startinsert!") end
end

-- Put a list's cursor on the rows with this key and scroll them into view, or to the top.
function M.reveal(S, name, key, to_top)
  if not M.valid(S, name) then return end
  local first, last
  for i, row in ipairs(S.rows[name] or {}) do
    if row.key == key then first, last = first or i, i end
  end
  if not first then return end
  local win = S.win[name]
  local height = api.nvim_win_get_height(win)
  local top = api.nvim_win_call(win, function() return fn.line("w0") end)
  if to_top then
    top = first
  else
    top = math.max(1, math.min(first <= 9 and 1 or first, math.max(top, last - height + 1)))
  end
  api.nvim_win_set_cursor(win, { first + math.floor((last - first) / 2), 0 })
  api.nvim_win_call(win, function() fn.winrestview({ topline = top }) end)
end

---------------------------------------------------------------- popups
function M.close_popup(S)
  local popup = S.popup
  S.popup = nil
  if not popup then return end
  if api.nvim_win_is_valid(popup.win) then api.nvim_win_close(popup.win, true) end
  if api.nvim_buf_is_valid(popup.buf) then api.nvim_buf_delete(popup.buf, { force = true }) end
  draw.forget(popup.buf)
end

-- `render(width, height)` returns rows, and may return `{ title, footer }` for the border. Called again when the editor is
-- resized.
function M.popup(S, name, width, render, map)
  M.close_popup(S)
  local buf = M.buffer(name)
  S.popup = { name = name, buf = buf, draw = function()
    local w = math.min(width or vim.o.columns, vim.o.columns - 4)
    local rows, frame = render(w, vim.o.lines - 5)
    S.rows.popup = rows
    local h = math.max(1, math.min(#rows, vim.o.lines - 5))
    local config = {
      relative = "editor", row = math.floor((vim.o.lines - h) / 2) - 1, col = math.floor((vim.o.columns - w) / 2) - 1,
      width = w, height = h, border = "rounded", style = "minimal", zindex = 60,
    }
    if frame then
      -- Text in a border takes what its group lacks from the user's Normal, not the window's, so ours goes underneath.
      local function ours(chunks)
        return vim.tbl_map(function(c) return { c[1], { "NeoteaNormal", c[2] } } end, chunks)
      end
      config.title, config.title_pos = ours({ { " " .. frame.title .. " ", "NeoteaHeading" } }), "center"
      config.footer, config.footer_pos = ours(frame.footer), "center"
    end
    if S.popup.win then
      api.nvim_win_set_config(S.popup.win, config)
    else
      S.popup.win = api.nvim_open_win(buf, true, config)
      options(S.popup.win, buf)
    end
    -- The cursor stays on its row's key, if it has one.
    draw.refresh(S.popup.win, buf, rows)
  end }
  map(buf)
  S.popup.draw()
  for _, lhs in ipairs({ "q", "<Esc>", "g?" }) do
    vim.keymap.set("n", lhs, function() M.close_popup(S) end, { buffer = buf, nowait = true })
  end
end

return M
