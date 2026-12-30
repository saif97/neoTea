if vim.g.loaded_neotea then return end
vim.g.loaded_neotea = true

local command = vim.api.nvim_create_user_command
-- `nvim +Neotea` runs before VimEnter, where a config may restore a session over our tab.
local function ready(fn)
  if vim.v.vim_did_enter == 1 then return fn() end
  vim.api.nvim_create_autocmd("VimEnter", { once = true, callback = vim.schedule_wrap(fn) })
end
command("Neotea", function() ready(function() require("neotea_ui").open() end) end, {})
command("NeoteaDiff", function() ready(function() require("neotea_ui").diff() end) end, {})
command("NeoteaFind", function() ready(function() require("neotea_ui").find() end) end, {})
command("NeoteaPair", function(o)
  if o.args:find("token", 1, true) and o.args:find("[=%%]") then
    -- The link is a secret, so take it out of the command history.
    vim.fn.histdel("cmd", "\\V" .. vim.fn.escape(o.args, "\\"))
    return vim.notify("neotea: run :NeoteaPair without the link, it will ask for it", vim.log.levels.WARN)
  end
  require("neotea_ui").pair(o.args)
end, {
  nargs = "?",
  complete = function(typed)
    local names = {}
    for _, e in ipairs(require("neotea.config").environments) do
      if e.url and vim.startswith(e.name, typed) then names[#names + 1] = e.name end
    end
    return names
  end,
})
command("NeoteaSend", function(range)
  local lines = vim.api.nvim_buf_get_lines(0, range.line1 - 1, range.line2, false)
  require("neotea_ui").attach_selection(lines, vim.bo.filetype, vim.api.nvim_buf_get_name(0), range.line1)
end, { range = true })
-- A path with spaces needs a backslash before each, which completion adds.
command("NeoteaAttach", function(o) ready(function() require("neotea_ui").attach(o.fargs[1]) end) end, { nargs = "?", complete = "file" })
