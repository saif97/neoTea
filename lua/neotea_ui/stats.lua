-- CPU, memory and disk of this machine. The T3 server runs on it too.
local uv = vim.uv
local M = {}
local last

local function cpu()
  local busy, total = 0, 0
  for _, core in ipairs(uv.cpu_info() or {}) do
    for name, ms in pairs(core.times) do
      total = total + ms
      if name ~= "idle" then busy = busy + ms end
    end
  end
  local before = last
  last = { busy = busy, total = total }
  if before and total > before.total then return (busy - before.busy) / (total - before.total) end
end

function M.read(path)
  local out = { cpu = cpu() }
  local total = uv.get_total_memory()
  if total > 0 then out.memory = { used = total - uv.get_available_memory(), total = total } end
  local disk = uv.fs_statfs(path)
  if disk and disk.blocks > 0 then
    out.disk = { used = (disk.blocks - disk.bfree) * disk.bsize, total = disk.blocks * disk.bsize }
  end
  return out
end

return M
