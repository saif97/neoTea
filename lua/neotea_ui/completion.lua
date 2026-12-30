-- Ask for matches at the cursor and open Neovim's own completion menu. Late replies are dropped.
local api, fn = vim.api, vim.fn
local server = require("neotea.api")
local screen, drafts = require("neotea_ui.screen"), require("neotea_ui.drafts")
local layout = require("neotea_ui.layout")
local M = {}

local ROWS = 10
local saved -- the user's menu options while our menu is open

-- Neovim sizes the menu to its longest row and to the whole screen. Keep it short and inside the message box.
-- These options are global and read again on every selection, so they stay changed until the menu closes.
local function show(win, start, items)
  saved = saved or { pumheight = vim.o.pumheight, pummaxwidth = vim.o.pummaxwidth }
  local width = api.nvim_win_get_width(win)
  local column = fn.screenpos(win, fn.line("."), start).col - api.nvim_win_get_position(win)[2]
  for name, limit in pairs({ pumheight = ROWS, pummaxwidth = math.max(width - column, math.floor(width / 2)) }) do
    vim.o[name] = saved[name] > 0 and math.min(saved[name], limit) or limit
  end
  fn.complete(start, items)
end

api.nvim_create_autocmd("CompleteDone", { group = api.nvim_create_augroup("neotea_completion", {}), callback = function()
  -- A new list replaces the old one with the same event, and is open again by then.
  vim.schedule(function()
    if not saved or fn.pumvisible() == 1 then return end
    for name, value in pairs(saved) do vim.o[name] = value end
    saved = nil
  end)
end })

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
  -- Opening the menu fires TextChangedP again for the same edit.
  vim.b[buf].neotea_completion_tick = tick
  local request, choice = {}, drafts.ids(t.id)
  S.completion_request = request
  local function current()
    return ui.state == S and S.completion_request == request and S.id == t.id and S.buf.input == buf and api.nvim_get_current_win() == S.win.input
      and api.nvim_get_current_buf() == buf and fn.mode() == "i" and api.nvim_buf_get_changedtick(buf) == tick
      and vim.deep_equal(api.nvim_win_get_cursor(0), pos) and drafts.ids(t.id).model == choice.model
  end
  vim.defer_fn(function()
    if not current() then return end
    server.complete(t.new and t.project_id or t.id, choice, prefix, query, function(err, items, pair)
      if not current() then return end
      if err or #items == 0 then
        if fn.pumvisible() == 1 then fn.complete(start, {}) end
        if manual or pair then layout.hint(err or "No matches") end
        return
      end
      show(S.win.input, start, items)
    end)
  end, manual and 0 or 150)
end

return M
