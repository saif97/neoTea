-- Adapted from T3 Code 0.1.18. Copyright (c) 2026 T3 Tools Inc. See T3-LICENSE.
-- apps/web/src/components/Sidebar.logic.test.ts / shouldCreateNewThreadInCurrentProject
-- opens the picker when several projects are open, or only archived ones exist
-- The Lua API has no archive picker or project creation. Only open projects apply.
local check, finish = dofile("tests/t3.lua")
local projects, result
package.loaded["neotea.api"] = { projects = function() return projects end, threads = function() return {} end,
  environments = function() return { { id = "e", name = "e", status = "online" } } end }
require("neotea_ui.layout").focus = function() end
local actions = require("neotea_ui.actions")
vim.ui.select = function() result = "picker" end
actions.open = function(_, id) result = id end
for _, case in ipairs({ { 2, "picker" }, { 1, "new:1" } }) do
  projects, result = {}, nil
  for i = 1, case[1] do table.insert(projects, { id = tostring(i), title = "Project " .. i }) end
  actions["chat.new"]({ state = { tab = vim.api.nvim_get_current_tabpage(), machines = {}, projects = {} } })
  check("open projects / " .. case[1], result, case[2])
end
finish()
