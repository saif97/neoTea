-- Message buffers, one per thread. They outlive the tab, so that closing neotea never loses text.
local api, fn = vim.api, vim.fn
local layout = require("neotea_ui.layout")
local M = {}
local drafts = {} -- thread id -> buffer, "" for text typed before any thread is open

function M.text(buf) return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end

function M.get(id)
  local buf = drafts[id]
  if not buf or not api.nvim_buf_is_valid(buf) then
    buf = api.nvim_create_buf(false, true)
    drafts[id] = buf
    layout.name(buf, "message-" .. buf)
    vim.bo[buf].bufhidden = "hide"
    vim.bo[buf].filetype = "neotea-compose"
  end
  return buf
end

-- Add text to a thread's draft, on lines of its own.
function M.append(id, text, before)
  local buf, lines = M.get(id), vim.split(text, "\n", { plain = true })
  if not layout.is_empty(buf) then
    api.nvim_buf_set_lines(buf, before and 0 or -1, before and 0 or -1, false, lines)
    return
  end
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  for _, win in ipairs(fn.win_findbuf(buf)) do api.nvim_win_set_cursor(win, { #lines, #lines[#lines] }) end
end

-- Hand over text typed before its thread existed.
function M.move(from, to)
  local buf, there = drafts[from], drafts[to]
  if not buf or not api.nvim_buf_is_valid(buf) or layout.is_empty(buf) then return end
  if there and api.nvim_buf_is_valid(there) and not layout.is_empty(there) then
    M.append(to, M.text(buf))
    api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
  else
    drafts[to], drafts[from] = buf, nil
  end
end

function M.drop_empty()
  for id, buf in pairs(drafts) do
    local valid = api.nvim_buf_is_valid(buf)
    if valid and layout.is_empty(buf) then
      api.nvim_buf_delete(buf, { force = true })
      valid = false
    end
    if not valid then drafts[id] = nil end
  end
end

return M
