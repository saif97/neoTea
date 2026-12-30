-- Neovim quits with neotea open while the user's config saves a session.
local t = dofile("tests/ui_helper.lua")
local file = vim.fn.tempname()
for _, only_tab in ipairs({ false, true }) do
  local n = t.start(160, 45, ("SESSION = %q"):format(file))
  n:lua([[
    vim.cmd("edit README.md")
    vim.api.nvim_create_autocmd("VimLeavePre", { callback = function() vim.cmd("mksession! " .. SESSION) end })
  ]])
  n:open("t1")
  n:keys("g?")
  if only_tab then n:lua("vim.cmd('tabonly')") end
  local options = n:lua("return vim.o.sessionoptions")

  -- A cancelled exit puts the option back
  n:lua("vim.cmd('new') vim.api.nvim_buf_set_lines(0, 0, -1, false, { 'unsaved' }) pcall(vim.cmd, 'qall')")
  n:settle()
  t.equal(n:lua("return vim.o.sessionoptions"), options, "sessionoptions after a cancelled exit")
  t.check(options:find("blank"), "the default has blank")
  n:lua("vim.cmd('bwipeout!')")

  pcall(n.lua, n, "vim.cmd('qall')")
  vim.fn.jobwait({ n.chan }, 2000)
  local saved = table.concat(vim.fn.readfile(file), "\n")
  t.check(not saved:find("neotea:"), "neotea's windows are not saved, only_tab=" .. tostring(only_tab))
  t.check(saved:find("README.md"), "the user's file is")

  local again = t.start()
  again:lua("vim.cmd('silent source ' .. ...)", file)
  again:open("t1")
  again:has("conversation", "Recipes now open", "opens after restoring the session")
  again:stop()
end

-- A session saved by hand while neotea is open holds buffers with our names
local n = t.start()
n:open("t1")
n:lua("vim.cmd('mksession! ' .. ...)", file)
n:stop()
n = t.start()
n:lua("vim.cmd('silent source ' .. ...)", file)
n:open("t1")
n:has("conversation", "Recipes now open", "opens next to restored neotea buffers")
n:stop()

-- Closing the terminal skips ExitPre. Then `nvim +Neotea` with a config that restores the session.
local script = vim.fn.tempname() .. ".lua"
vim.fn.writefile(vim.split(([[
  package.path = "tests/?.lua;" .. package.path
  package.loaded["neotea.api"] = require("mock_api")
  vim.api.nvim_create_autocmd("VimLeavePre", { callback = function() vim.cmd("mksession! " .. %q) end })
  vim.api.nvim_create_autocmd("VimEnter", { nested = true, callback = function()
    if vim.uv.fs_stat(%q) then vim.cmd("silent! source " .. %q) end
    vim.defer_fn(function()
      local tabs = {}
      for _, tab in ipairs(vim.api.nvim_list_tabpages()) do tabs[#tabs + 1] = #vim.api.nvim_tabpage_list_wins(tab) end
      local name = vim.api.nvim_buf_get_name(0)
      vim.fn.writefile({ table.concat(tabs, ","), name }, %q)
    end, 700)
  end })
]]):format(file, file, file, script .. ".out"), "\n"), script)
os.remove(file)
for run = 1, 3 do
  os.remove(script .. ".out")
  local job = vim.fn.jobstart({ "nvim", "--clean", "--cmd", "set rtp^=.", "-u", script, "-c", "Neotea" },
    { pty = true, width = 160, height = 45, env = { TERM = "xterm-256color" } })
  t.check(vim.wait(8000, function() return vim.uv.fs_stat(script .. ".out") ~= nil end), "started, run " .. run)
  local out = vim.fn.readfile(script .. ".out")
  t.check(out[2]:find("neotea:conversation"), "nvim +Neotea shows neotea, run " .. run)
  t.check(out[1]:find("^1,%d+$") or out[1]:find("^1,1,%d+$"), "restored tabs don't add up or hold empty windows, run " .. run .. ": " .. out[1])
  vim.fn.jobstop(job)
  t.check(vim.wait(5000, function() return vim.uv.fs_stat(file) ~= nil end), "session saved, run " .. run)
end
os.remove(script)
os.remove(script .. ".out")
os.remove(file)
t.finish()
