vim.cmd("runtime plugin/neotea.lua")
assert(not package.loaded["neotea.api"] and not package.loaded["neotea_ui"])
local opened, diffed, selection
package.loaded["neotea_ui"] = {
  open = function() opened = true end,
  diff = function() diffed = true end,
  attach_selection = function(...) selection = { ... } end,
}
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "omit", "two", "three", "omit" })
vim.bo.filetype = "lua"
vim.cmd("2,3NeoteaSend")
assert(vim.deep_equal(selection, { { "two", "three" }, "lua", "", 2 }))
vim.cmd.Neotea()
vim.cmd.NeoteaDiff()
assert(opened and diffed)
require("neotea").setup({ ui = { keys = { ["thread.stop"] = false } } })
local ui = require("neotea.config").ui
assert(ui.keys["thread.stop"] == false and ui.sidebar_width == 46 and ui.text_width == 100)
