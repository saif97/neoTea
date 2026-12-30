-- Pick a queued message and edit it, send it early or remove it. To edit or remove, that message must be unchanged and
-- still queued. To start or steer, the whole queue and the active run must be as they were when the picker opened.
local api = vim.api
local server, screen = require("neotea.api"), require("neotea_ui.screen")
local layout, draw = require("neotea_ui.layout"), require("neotea_ui.draw")
local M = {}

-- Edit separately so a queued message never overwrites the current draft.
local function edit(text, save)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "wipe"
  api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(text, "\n", { plain = true }))
  local width, height = math.min(90, vim.o.columns - 6), math.min(10, vim.o.lines - 6)
  local win = api.nvim_open_win(buf, true, {
    relative = "editor", width = width, height = height, style = "minimal", border = "rounded",
    row = math.floor((vim.o.lines - height) / 2) - 1, col = math.floor((vim.o.columns - width) / 2) - 1,
    title = " Edit queued message · Ctrl-S save · q cancel ",
  })
  local function close()
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then api.nvim_win_close(win, true) end
  end
  vim.keymap.set("n", "q", close, { buffer = buf })
  vim.keymap.set({ "i", "n" }, "<C-s>", function()
    local value = table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    if not value:find("%S") then return layout.hint("The message is empty") end
    local tick = api.nvim_buf_get_changedtick(buf)
    save(value, function()
      if not api.nvim_buf_is_valid(buf) then return end
      if api.nvim_buf_get_changedtick(buf) == tick then return close() end
      layout.notify("Saved the earlier edit. Copy your latest changes before reopening the queue.")
    end)
  end, { buffer = buf })
end

function M.open(ui)
  local S = ui.state
  local t = screen.thread(S)
  if not t or not t.queue or #t.queue == 0 then return layout.hint("No queued messages") end
  local function label(item) return (item.held and "Paused · " or "") .. draw.line(item.text) end
  -- The stream can replace the queue while either picker or the editor is open.
  local queue, target, held = vim.deepcopy(t.queue), t.active_run, t.queue_held
  local function current(item, early)
    local now = ui.state == S and screen.on_screen(S) and screen.thread(S)
    if now and now.id == t.id and now.environment == t.environment and not screen.down(now) then
      if early then
        if now.active_run == target and now.active_status ~= "waiting" and now.queue_held == held
          and vim.deep_equal(now.queue, queue) then return true end
      elseif vim.tbl_contains(now.queue or {}, function(q) return vim.deep_equal(q, item) end, { predicate = true }) then
        return true
      end
    end
    layout.notify("The thread or queue changed. Reopen the queue.")
  end
  vim.ui.select(queue, { prompt = "Queued messages", format_item = label }, function(item)
    if not item or not current(item) then return end
    local choices = item.editable and { "Edit" } or {}
    local early
    if not target then
      early = held and "Start now and resume queue" or "Start now"
    elseif t.active_status ~= "waiting" and not item.own_turn then
      early = "Steer now"
    end
    if early then table.insert(choices, early) end
    table.insert(choices, "Remove")
    local busy = false
    local function apply(action, value, close)
      if busy or not current(item, action == "start" or action == "steer") then return end
      busy = true
      server.queued(t.id, item.id, action, value, function(err)
        busy = false
        if err then return layout.notify(err) end
        if close then close() end
      end)
    end
    vim.ui.select(choices, { prompt = draw.clip(label(item), 60) }, function(choice)
      if not choice then return end
      if choice == "Edit" and current(item) then edit(item.text, function(value, close) apply("edit", value, close) end)
      elseif choice == "Remove" then apply("cancel")
      elseif choice == early then apply(target and "steer" or "start", target) end
    end)
  end)
end

return M
