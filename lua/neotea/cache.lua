-- Threads seen before, as T3's apps keep them: in memory for a while after you leave one, and on disk. These are only
-- copies: the server has the threads, and any copy may be missing. `server` is T3's id of it, so another server under
-- the same name can't show them.
local uv = vim.uv
local M = {}
local IDLE = 5 * 60 * 1000   -- as T3's THREAD_SNAPSHOT_IDLE_TTL_MS
local MAX = 4 * 1024 * 1024  -- as T3's THREAD_CACHE_MAX_JSON_LENGTH
local DAYS = 30
local memory, pruned = {}, false

local function directory() return vim.fn.stdpath("cache") .. "/neotea/threads" end
-- A hash, because the ids are the server's text.
local function name(server, id) return vim.fn.sha256(server .. "/" .. id) end
local function file(key) return directory() .. "/" .. key .. ".json" end

local function prune(dir)
  pruned = true
  for entry, kind in vim.fs.dir(dir) do
    local path = dir .. "/" .. entry
    local stat = kind == "file" and uv.fs_stat(path)
    if stat and os.time() - stat.mtime.sec > DAYS * 86400 then uv.fs_unlink(path) end
  end
end

local function write(key, data)
  local text = vim.json.encode(data)
  -- An older copy of a thread now too large would be shown first on every open.
  if #text > MAX then return uv.fs_unlink(file(key)) end
  local dir = directory()
  vim.fn.mkdir(dir, "p", 448)
  if not pruned then prune(dir) end
  local fd, tmp = uv.fs_mkstemp(file(key) .. ".XXXXXX") -- mode 0600
  if not fd then return end
  local n = uv.fs_write(fd, text, 0)
  uv.fs_close(fd)
  if n ~= #text or not uv.fs_rename(tmp, file(key)) then uv.fs_unlink(tmp) end
end

function M.save(server, id, data)
  local key = name(server, id)
  memory[key] = { data = data, at = uv.now() }
  vim.defer_fn(function()
    if memory[key] and uv.now() - memory[key].at >= IDLE then memory[key] = nil end
  end, IDLE)
  pcall(write, key, data)
end

function M.load(server, id)
  local key = name(server, id)
  if memory[key] then return memory[key].data end
  local ok, saved = pcall(function()
    local fd = assert(io.open(file(key), "rb"))
    local text = fd:read("*a")
    fd:close()
    return vim.json.decode(text, { luanil = { object = true } })
  end)
  if ok and type(saved) == "table" then return saved end
end

function M.forget(server, id)
  local key = name(server, id)
  memory[key] = nil
  uv.fs_unlink(file(key))
end

return M
