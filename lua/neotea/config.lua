local M = {}

function M.setup(opts)
  opts = opts or {}
  M.url, M.token_cmd = opts.url, opts.token_cmd
  M.ui = vim.tbl_extend("force", {
    highlights = {}, keys = {}, components = {}, sidebar_width = 46, text_width = 100,
  }, opts.ui or {})
end

function M.origin()
  if M.url then return M.url:gsub("/$", "") end
  local path = vim.fn.expand("~/.t3/userdata/server-runtime.json")
  local ok, url = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(path))).origin
  end)
  if ok then return url end
end

M.setup()
return M
