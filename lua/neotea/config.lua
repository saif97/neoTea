local M = {}

-- One entry per machine. One without a url is the T3 on this machine.
local function environments(list)
  if not list or #list == 0 then list = { {} } end
  local seen = {}
  return vim.tbl_map(function(e)
    local name = e.name or not e.url and vim.uv.os_gethostname()
    if type(name) ~= "string" or name == "" or seen[name] then
      error("neotea: every environment needs a name of its own", 0)
    end
    seen[name] = true
    -- The id starts every thread and project id, so it must not contain a slash.
    local id = vim.uri_encode(name, "rfc3986"):gsub("/", "%%2f")
    return { id = id, name = name, url = e.url }
  end, list)
end

function M.setup(opts)
  opts = opts or {}
  if opts.url or opts.token_cmd then
    vim.notify("neotea: url and token_cmd are gone and do nothing. List your machines in environments, see the README",
      vim.log.levels.WARN)
  end
  M.environments = environments(opts.environments)
  M.ui = vim.tbl_extend("force", {
    highlights = {}, keys = {}, components = {}, sidebar_width = 46, text_width = 100,
  }, opts.ui or {})
end

M.setup()
return M
