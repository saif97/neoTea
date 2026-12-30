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
    save(value, close)
  end, { buffer = buf })
end

function M.open(ui)
  local S = ui.state
  local t = screen.thread(S)
  if not t or not t.queue or #t.queue == 0 then return layout.hint("No queued messages") end
  local function label(item) return (item.held and "Paused · " or "") .. draw.line(item.text) end
  vim.ui.select(t.queue, { prompt = "Queued messages", format_item = label }, function(item)
    if not item then return end
    local early = t.active_run and "Steer now" or "Start now"
    local choices = item.editable and { "Edit", early, "Remove" } or { early, "Remove" }
    local busy = false
    local function apply(action, value, close)
      if busy then return end
      local now = ui.state == S and screen.on_screen(S) and screen.thread(S)
      if not now or now.id ~= t.id or now.environment ~= t.environment or screen.down(now)
        or now.active_run ~= t.active_run or not vim.tbl_contains(now.queue or {}, function(q) return vim.deep_equal(q, item) end, { predicate = true }) then
        return layout.notify("The thread or queue changed. Reopen the queue.")
      end
      busy = true
      server.queued(t.id, item.id, action, value, function(err)
        busy = false
        if err then return layout.notify(err) end
        if close then close() end
      end)
    end
    vim.ui.select(choices, { prompt = draw.clip(label(item), 60) }, function(choice)
      if choice == "Edit" then edit(item.text, function(value, close) apply("edit", value, close) end)
      elseif choice == "Remove" then apply("cancel")
      elseif choice == early then apply(t.active_run and "steer" or "start", t.active_run) end
    end)
  end)
end

return M
