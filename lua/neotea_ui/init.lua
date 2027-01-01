-- The interface. Reads and acts only through require("neotea.api").
local api, fn = vim.api, vim.fn
local config, server = require("neotea.config"), require("neotea.api")
local draw, highlights, keys = require("neotea_ui.draw"), require("neotea_ui.highlights"), require("neotea_ui.keys")
local format, layout, drafts = require("neotea_ui.format"), require("neotea_ui.layout"), require("neotea_ui.drafts")
local requests, screen, actions = require("neotea_ui.requests"), require("neotea_ui.screen"), require("neotea_ui.actions")
local images = require("neotea_ui.images")
local M = { state = nil }
local REDRAW_MS = 50

-- Open the first thread once there is one. If the open thread goes away, stay: a message must never
-- end up in a thread the user did not pick.
local function open_first()
  local S = M.state
  if S.id then return end
  local threads = screen.threads(S)
  local first = threads[1]
  for _, t in ipairs(threads) do
    if not t.settled then first = t; break end
  end
  if first then
    M.show(first.id)
    S.auto_at = vim.uv.hrtime()
  end
end

-- Server events arrive in bursts, so they share one redraw. After a slow one the next waits longer, so that
-- drawing a long reply as it streams in leaves most of the time for typing.
local function changed(event)
  local S = M.state
  if not S then return end
  if event ~= "thread" then S.list_changed = true end
  if S.pending then return end
  S.pending = true
  vim.defer_fn(function()
    S.pending = false
    if not screen.on_screen(S) then return end
    open_first()
    local start = vim.uv.hrtime()
    screen.redraw(S, not S.list_changed)
    S.list_changed = false
    S.draw_ms = (vim.uv.hrtime() - start) / 1e6
  end, math.max(REDRAW_MS, math.floor(4 * S.draw_ms)))
end

---------------------------------------------------------------- running actions
function M.run(act)
  if not act or not M.state then return end
  if type(act) == "function" then return act() end
  return actions[act[1]](M, unpack(act, 2))
end

-- When the open thread's machine is back, it can send the images it could not before.
local function machines_changed(S)
  local thread = screen.thread(S)
  local up = thread ~= nil and not screen.down(thread)
  if up and S.up == false then images.retry() end
  S.up = up
  changed("connection")
end

-- For mappings. A buffer of ours shown in some other window does nothing.
function M.key(buf, action)
  local S = M.state
  if not screen.on_screen(S) then return end
  local name = layout.name_of(S, api.nvim_get_current_win())
  if name and (name ~= "input" or buf == S.buf.input) then return M.run({ action }) end
end

---------------------------------------------------------------- the open thread
-- Only the draft in the message box has our keys.
local function use_draft(S, id)
  if S.unmap then S.unmap() end
  layout.set_input(S, drafts.get(id))
  S.unmap = keys.map(S.buf.input, "i", S.config.keys, M)
end

function M.show(id)
  local S = M.state
  if S.id ~= id then
    if not S.id then drafts.move("", id) end
    S.id, S.hover, S.follow, S.auto_at = id, id, true, nil
    -- Whatever belongs to the entries of the thread before.
    S.cache, S.bodies, S.clocks = {}, {}, {}
    images.clear()
    use_draft(S, id)
    server.watch(not screen.new_project(id) and id or nil)
  end
  screen.redraw(S)
  layout.reveal(S, "sidebar", id)
end

---------------------------------------------------------------- opening and closing
-- Close S, and only S: another one may be open by the time a scheduled close runs.
local function close(S)
  if M.state ~= S then return end
  M.state = nil
  if S.group then pcall(api.nvim_del_augroup_by_id, S.group) end
  for _, off in ipairs(S.off) do off() end
  if S.timer then S.timer:close() end
  if S.unmap then S.unmap() end
  server.watch(nil)
  images.clear()
  layout.close_popup(S)
  local inside = S.tab and api.nvim_get_current_tabpage() == S.tab
  if inside and fn.mode() == "i" then vim.cmd("stopinsert") end
  if S.tab and api.nvim_tabpage_is_valid(S.tab) then
    if #api.nvim_list_tabpages() == 1 then vim.cmd("tabnew") end
    vim.cmd("tabclose " .. api.nvim_tabpage_get_number(S.tab))
  end
  if inside and api.nvim_tabpage_is_valid(S.from) then api.nvim_set_current_tabpage(S.from) end
  for name, buf in pairs(S.buf) do
    if name ~= "input" then
      draw.forget(buf)
      if api.nvim_buf_is_valid(buf) then api.nvim_buf_delete(buf, { force = true }) end
    end
  end
  drafts.drop_empty()
end

function M.close() if M.state then close(M.state) end end

local function autocmds(S)
  S.group = api.nvim_create_augroup("neotea_ui_" .. vim.uv.hrtime(), {})
  local function on(events, callback, buf)
    api.nvim_create_autocmd(events, { group = S.group, buffer = buf, callback = callback })
  end
  local function later(callback)
    return function() vim.schedule(function() if screen.on_screen(S) then callback() end end) end
  end
  on("WinResized", function() layout.keep_width(S) end)
  on({ "VimResized", "WinResized" }, later(function() screen.relayout(S) end))
  -- Entering the tab is also how opening it again arrives. Another Neovim may have paired a machine meanwhile.
  on("TabEnter", later(function() server.refresh() open_first() screen.relayout(S) end))
  on("WinScrolled", function()
    if not screen.on_screen(S) then return end
    local moved = vim.v.event[tostring(S.win.conversation)]
    if moved then screen.scrolled(S, moved.topline) end
    if vim.v.event[tostring(S.win.sidebar)] then screen.sidebar_scrolled(S) end
    requests.look(S)
  end)
  on("ColorScheme", function() highlights.apply(S.config.highlights) images.highlight() end)
  on({ "TextChanged", "TextChangedI" }, function(e) if e.buf == S.buf.input then screen.draw(S, "composer") end end)
  on({ "CompleteDone", "InsertLeave", "BufLeave" }, function(e)
    if e.buf == S.buf.input then
      S.completion_request = nil
      vim.b[e.buf].neotea_completion_tick = api.nvim_buf_get_changedtick(e.buf)
    end
  end)
  on({ "TextChangedI", "TextChangedP" }, function(e)
    if e.buf == S.buf.input and api.nvim_buf_get_changedtick(e.buf) ~= vim.b[e.buf].neotea_completion_tick
      and fn.complete_info({ "selected" }).selected == -1 then
      require("neotea_ui.completion").request(M, false)
    end
  end)
  on("CursorMoved", function()
    if api.nvim_get_current_win() ~= S.win.sidebar then return end
    local row = (S.rows.sidebar or {})[api.nvim_win_get_cursor(0)[1]]
    if row and row.key ~= S.hover then
      S.hover = row.key
      screen.draw(S, "sidebar")
    end
  end, S.buf.sidebar)
  on("CursorMoved", function()
    if api.nvim_get_current_win() ~= S.win.conversation then return end
    if vim.deep_equal(S.placed, api.nvim_win_get_cursor(0)) then return end
    S.follow = false
    requests.moved(S)
  end, S.buf.conversation)
  on("WinEnter", function()
    if S.busy or not screen.on_screen(S) then return end
    local name = layout.name_of(S, api.nvim_get_current_win())
    if name == "composer" and S.want_strip then
      S.want_strip = nil
      return
    end
    if name == "composer" then return later(function() layout.focus(S, "input") end)() end
    if name and name ~= "input" and fn.mode() == "i" then vim.cmd("stopinsert") end
    screen.draw(S, "sidebar")
  end)
  on("WinClosed", function(e)
    if S.popup and S.popup.win == tonumber(e.match) then return layout.close_popup(S) end
    local name = not S.busy and layout.name_of(S, tonumber(e.match))
    if name == "sidebar" then
      S.want_side = false
    elseif name and name ~= "card" then
      vim.schedule(function() close(S) end)
    end
  end)
  -- Keep our windows out of a session saved on exit. Closing the tab here would cancel the exit.
  -- Closing the terminal skips ExitPre: only UILeave comes before the user's VimLeavePre.
  local saved
  local function restore()
    if saved then vim.o.sessionoptions, saved = saved, nil end
  end
  on({ "ExitPre", "UILeave" }, function(e)
    if not saved and vim.o.sessionoptions:find("blank") then
      saved = vim.o.sessionoptions
      vim.opt.sessionoptions:remove("blank")
    end
    if e.event == "ExitPre" then vim.schedule(restore) end
  end)
  on("UIEnter", function()
    restore()
    images.ask()
  end)
end

local function start(S)
  S.redraw = function() changed("thread") end
  S.parts = screen.parts(S.config.components)
  local foreign = highlights.apply(S.config.highlights)
  if #foreign > 0 then layout.notify("ignored highlights that don't start with Neotea: " .. table.concat(foreign, ", "), vim.log.levels.WARN) end
  for name, area in pairs({ sidebar = "s", conversation = "c", composer = "a", card = "-" }) do
    S.buf[name] = layout.buffer(name)
    keys.map(S.buf[name], area, S.config.keys, M)
  end
  S.buf.input = drafts.get("")
  layout.open_tab(S)
  layout.close_leftover(S)
  autocmds(S)
  images.detect(S.group, function()
    S.cache = {}
    S.redraw()
  end)
  screen.relayout(S)
  use_draft(S, "")
  S.off = {
    server.on("environments", function() machines_changed(S) end),
    server.on("threads", function() changed("threads") end),
    server.on("thread", function(id) if id == S.id then changed("thread") end end),
    server.on("attachment", function() changed("thread") end),
  }
  server.start()
  open_first()
  S.timer = vim.uv.new_timer()
  local ticks = 0
  S.timer:start(1000, 1000, vim.schedule_wrap(function()
    if not screen.on_screen(S) then return end
    ticks = ticks + 1
    -- A float can come and go without a redraw, scroll or key press.
    requests.look(S)
    if ticks % 5 == 1 then
      screen.draw(S, "card")
      screen.draw(S, "sidebar")
      if S.popup and S.popup.name == "machines" then S.popup.draw() end
    end
    local thread, running = screen.thread(S), false
    for _, e in ipairs(thread and thread.entries or {}) do
      if e.kind == "work" and e.running and screen.live(thread) then S.cache[e.id], running = nil, true end
    end
    if running then screen.draw(S, "conversation") end
  end))
end

function M.open()
  local S = M.state
  if S and S.tab and api.nvim_tabpage_is_valid(S.tab) then return api.nvim_set_current_tabpage(S.tab) end
  M.close()
  S = { config = config.ui, win = {}, buf = {}, rows = {}, folds = {}, picks = {}, cache = {}, shown = {}, asked = {},
    bodies = {}, clocks = {}, off = {}, machines = {}, projects = {}, draw_ms = 0, follow = true, from = api.nvim_get_current_tabpage() }
  M.state = S
  local ok, err = xpcall(start, function(e) return tostring(e) end, S)
  if ok then return end
  close(S)
  layout.notify("could not open: " .. err)
end

---------------------------------------------------------------- called by the commands
function M.attach_selection(lines, filetype, path, first_line)
  M.open()
  local S = M.state
  if not S then return end
  local open, where = screen.thread(S), draw.line(path)
  for _, p in ipairs(server.projects()) do
    if open and p.id == open.project_id and p.root and vim.startswith(where, p.root .. "/") then
      where = where:sub(#p.root + 2)
    end
  end
  drafts.append(S.id or "", format.selection(lines, filetype, where, first_line))
  api.nvim_win_set_cursor(S.win.input, { api.nvim_buf_line_count(S.buf.input), 0 })
  layout.focus(S, "input")
  screen.redraw(M.state)
end

-- Attach a file to the draft of the open thread. Without a path, the file of the buffer this is called from.
function M.attach(path)
  if not path or path == "" then
    local buf = api.nvim_get_current_buf()
    path = vim.bo[buf].buftype == "" and api.nvim_buf_get_name(buf) or ""
    if path == "" then return layout.notify("this buffer has no file to attach", vim.log.levels.WARN) end
  end
  M.open()
  local S = M.state
  if not S then return end
  actions.attach(M, path)
  layout.focus(S, "input")
end

-- Pair with another machine. The link is a secret: inputsecret() hides it and keeps it out of the history.
function M.pair(name)
  local machines = vim.tbl_filter(function(e) return e.url and (name == "" or e.name == name) end, server.environments())
  local function ask(machine)
    if not machine then return end
    local link = vim.fn.inputsecret("Link from t3 pair on " .. draw.line(machine.name) .. ": ")
    if link == "" then return end
    server.pair(machine.id, link, function(err)
      if err then return layout.notify("could not pair with " .. machine.name .. ": " .. err, vim.log.levels.ERROR) end
      layout.notify("paired with " .. machine.name, vim.log.levels.INFO)
    end)
  end
  if #machines == 0 then return layout.notify("no such machine with a url in setup()", vim.log.levels.WARN) end
  if #machines == 1 then return ask(machines[1]) end
  vim.ui.select(machines, { prompt = "Pair with", format_item = function(e) return draw.line(e.name) end }, ask)
end

function M.find()
  M.open()
  M.run({ "find" })
end

function M.diff()
  M.open()
  M.run({ "diff.toggle" })
end

return M
