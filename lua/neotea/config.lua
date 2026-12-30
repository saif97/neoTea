-- Options and their defaults, the only copy. All are optional. setup() may run again with other machines while neotea is
-- open: the api then connects to the new list and keeps the open thread if its machine is still there.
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
    -- The id starts every thread and project id, so it must not contain a slash. A machine with an address gets part
    -- of it too: another address under the same name is another machine, and its threads must not take their place.
    -- Tokens are named by `file`, the name alone, so a changed address needs no new pairing.
    local file = vim.uri_encode(name, "rfc3986"):gsub("/", "%%2f")
    local id = e.url and file .. "@" .. vim.fn.sha256(e.url):sub(1, 8) or file
    return { id = id, file = file, name = name, url = e.url }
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
