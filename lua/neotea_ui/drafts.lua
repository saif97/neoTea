-- Message buffers, one per thread. They outlive the tab, so that closing neotea never loses text.
local api, fn = vim.api, vim.fn
local layout = require("neotea_ui.layout")
local M = {}
local drafts = {} -- thread id -> buffer, "" for text typed before any thread is open
local choices = {} -- id of a thread not created yet -> { model, effort, mode }: what was chosen for it, as the api gave it out
local held = {} -- thread id -> attachments: files that go with the draft, to the machine of that thread

function M.text(buf) return table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n") end

function M.get(id)
  local buf = drafts[id]
  if not buf or not api.nvim_buf_is_valid(buf) then
    buf = api.nvim_create_buf(false, true)
    drafts[id] = buf
    layout.name(buf, "message-" .. buf)
    vim.bo[buf].bufhidden = "hide"
    vim.b[buf].completion = false -- avoid a second menu from blink.cmp
    vim.bo[buf].completeopt = "menu,menuone,noselect,noinsert"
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

-- The attachments of a draft, in the order they were added. Add and remove through attached() and detached().
function M.attachments(id) return held[id] or {} end
function M.attached(id, a) held[id] = vim.list_extend(held[id] or {}, { a }) end
function M.detached(id, a)
  for i, other in ipairs(held[id] or {}) do
    if other == a then table.remove(held[id], i) end
  end
  if held[id] and #held[id] == 0 then held[id] = nil end
end
-- They were sent, and the api has deleted them.
function M.clear(id) held[id] = nil end

-- What was chosen for a thread that is not created yet.
function M.choice(id) return choices[id] or {} end

-- The ids that api.create() takes.
function M.ids(id)
  local c = choices[id] or {}
  return { model = c.model and c.model.id, effort = c.effort and c.effort.id, mode = c.mode and c.mode.id }
end

-- Keep `item` as the choice of `kind`. `model` is the model in effect, which an effort belongs to. Another model
-- drops the effort, since levels differ between models. A mode is only ever changed by choosing a mode.
function M.choose(id, kind, item, model)
  local c = choices[id] or {}
  choices[id] = c
  if kind == "model" then
    c.model, c.effort = item, nil
  elseif kind == "effort" then
    c.model, c.effort = c.model or model, item
  else
    c.mode = item
  end
end

-- Hand over text typed before its thread existed. The draft ends here, and so does what was chosen for it.
function M.move(from, to)
  choices[from] = nil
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
    if valid and layout.is_empty(buf) and not held[id] then
      api.nvim_buf_delete(buf, { force = true })
      valid = false
    end
    if not valid then drafts[id], choices[id], held[id] = nil, nil, nil end
  end
end

return M
