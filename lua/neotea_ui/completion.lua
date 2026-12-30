local api, fn = vim.api, vim.fn
local server = require("neotea.api")
local screen, drafts = require("neotea_ui.screen"), require("neotea_ui.drafts")
local layout = require("neotea_ui.layout")
local M = {}

function M.request(ui, manual)
  local S = ui.state
  if not S or api.nvim_get_current_win() ~= S.win.input or fn.mode() ~= "i" then return end
  local buf, pos = S.buf.input, api.nvim_win_get_cursor(0)
  local before = api.nvim_get_current_line():sub(1, pos[2])
  local start, _, prefix, query = before:find("([@/$])(%S*)$")
  if not start or (start > 1 and not before:sub(start - 1, start - 1):match("%s")) or #query > 256 then return end
  local t = screen.thread(S)
  if not t or screen.down(t) then return end
  local tick = api.nvim_buf_get_changedtick(buf)
  S.completion_request = (S.completion_request or 0) + 1
  local request = S.completion_request
  local function current()
    return ui.state == S and S.completion_request == request and S.id == t.id and S.buf.input == buf and api.nvim_get_current_win() == S.win.input
      and api.nvim_get_current_buf() == buf and fn.mode() == "i" and api.nvim_buf_get_changedtick(buf) == tick
      and vim.deep_equal(api.nvim_win_get_cursor(0), pos)
  end
  vim.defer_fn(function()
    if not current() then return end
    server.complete(t.new and t.project_id or t.id, drafts.ids(t.id), prefix, query, function(err, items)
      if not current() then return end
      if err or #items == 0 then
        if manual then layout.hint(err or "No matches") end
        return
      end
      fn.complete(start, items)
    end)
  end, manual and 0 or 150)
end

return M
