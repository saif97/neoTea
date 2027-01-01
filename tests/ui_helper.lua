-- Drives a second Neovim through its RPC channel, so keys, mouse clicks and autocommands are real.
local M = {}
M.__index = M
local failed = 0

-- `first` is Lua code to run before the interface loads.
function M.start(columns, lines, first)
  local self = setmetatable({}, M)
  self.chan = vim.fn.jobstart({ vim.v.progpath, "--clean", "--headless", "--embed", "-u", "NONE" }, { rpc = true })
  self:lua([[
    local columns, lines, first = ...
    vim.o.columns, vim.o.lines, vim.o.mouse = columns, lines, "a"
    vim.opt.rtp:prepend(vim.uv.cwd())
    ERRORS = {}
    vim.notify = function(message, level) if level == vim.log.levels.ERROR then ERRORS[#ERRORS + 1] = message end end
    api = dofile("tests/mock_api.lua")
    package.loaded["neotea.api"] = api
    setup = require("neotea").setup
    if first then assert(loadstring(first))() end
    ui = require("neotea_ui")
    screen = require("neotea_ui.screen")
    function redraw() screen.redraw(ui.state) end
  ]], columns or 160, lines or 45, first)
  return self
end

function M:lua(code, ...) return vim.rpcrequest(self.chan, "nvim_exec_lua", code, { ... }) end
-- Open neotea on a thread and wait until its requests count as read.
function M:open(id)
  self:lua("ui.open() if ... then ui.show(...) end", id)
  self:settle(550)
end
-- The arguments of every call to one api function.
function M:calls(name)
  return self:lua("NAME = ... return vim.tbl_map(function(c) return c.args end, vim.tbl_filter(function(c) return c.name == NAME end, api.calls))", name)
end
function M:settle(ms)
  vim.wait(ms or 120)
  self:lua("vim.cmd.redraw()")
end
-- Wait for a redraw that is on its way. After a slow draw it can be further off than settle() waits.
function M:idle()
  self:lua("vim.wait(5000, function() return not ui.state.pending end)")
  self:settle(0)
end
function M:keys(...)
  for _, keys in ipairs({ ... }) do
    vim.rpcrequest(self.chan, "nvim_input", keys)
    self:settle(30)
  end
end
-- Click the first place `text` shows in a window. `between` runs between press and release.
function M:click(name, text, between)
  local at = self:lua([[
    local name, text = ...
    local win = ui.state.win[name]
    for i, line in ipairs(vim.api.nvim_buf_get_lines(ui.state.buf[name], 0, -1, false)) do
      local from = line:find(text, 1, true)
      local at = from and vim.fn.screenpos(win, i, from)
      if at and at.row > 0 then return { at.row - 1, at.col - 1 } end
    end
  ]], name, text)
  if type(at) ~= "table" then return M.check(false, "nothing to click: " .. text) end
  self:mouse("press", at)
  if between then self:lua(between) end
  self:mouse("release", at)
end
function M:mouse(action, at, button)
  vim.rpcrequest(self.chan, "nvim_input_mouse", button or "left", action, "", 0, at[1], at[2])
  self:settle(30)
end
function M:text(name)
  return table.concat(self:lua([[
    local buf = ... == "popup" and ui.state.popup.buf or ui.state.buf[...]
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  ]], name), "\n")
end
function M:screen()
  return self:lua([[
    vim.cmd.redraw()
    local out = {}
    for r = 1, vim.o.lines do
      local row = {}
      for c = 1, vim.o.columns do row[c] = vim.fn.screenstring(r, c) end
      out[r] = table.concat(row)
    end
    return out
  ]])
end
function M:has(name, text, what) M.check(self:text(name):find(text, 1, true) ~= nil, what or ("%s shows %q"):format(name, text)) end
function M:lacks(name, text, what) M.check(not self:text(name):find(text, 1, true), what or ("%s hides %q"):format(name, text)) end
function M:last_call() return self:lua("return api.calls[#api.calls]") end
function M:focus() return self:lua("return require('neotea_ui.layout').name_of(ui.state, vim.api.nvim_get_current_win()) or ''") end
function M:mode() return vim.rpcrequest(self.chan, "nvim_get_mode").mode end
function M:stop()
  local messages = self:lua("return vim.api.nvim_exec2('messages', { output = true }).output")
  M.check(not messages:find("E%d+:") and not messages:find("stack traceback"), "no errors in :messages " .. messages)
  vim.fn.jobstop(self.chan)
end

function M.check(ok, what)
  if ok then return end
  failed = failed + 1
  io.stderr:write("FAIL " .. what .. "\n" .. (debug.traceback("", 2):match("tests/ui_[^h][^\n]*") or "") .. "\n")
end
-- For big tables: only what differs.
function M.same(got, want, what)
  local out = {}
  for key, value in pairs(vim.tbl_extend("keep", {}, got, want)) do
    if not vim.deep_equal(got[key], want[key]) then
      out[#out + 1] = ("%s was %s, is %s"):format(key, vim.inspect(want[key]), vim.inspect(value))
    end
  end
  M.equal(out, {}, what)
end
function M.equal(got, want, what)
  M.check(vim.deep_equal(got, want), ("%s: got %s, want %s"):format(what, vim.inspect(got), vim.inspect(want)))
end
function M.finish()
  if failed > 0 then os.exit(1) end
  print("ok")
end

return M
