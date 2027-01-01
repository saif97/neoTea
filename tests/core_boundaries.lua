local function read(path) return table.concat(vim.fn.readfile(path), "\n") end

-- Each module may require only those before it in its list. Its first comment says what it does.
local core = { "config", "ws", "http", "entries", "openssl", "dpop", "connection", "models", "threads", "view", "cache", "attachments", "api" }
local ui = { "draw", "highlights", "keys", "format", "markdown", "layout", "images", "components",
  "drafts", "requests", "details", "screen", "find", "queue", "completion", "actions", "init" }
local function rank(order, name)
  if name:match("^components%.") then name = "components" end
  for i, module in ipairs(order) do if module == name then return i end end
  error("Add this module to the order above: " .. name)
end

for _, dir in ipairs({ "neotea", "neotea_ui" }) do
  for _, path in ipairs(vim.fn.glob("lua/" .. dir .. "/**/*.lua", false, true)) do
    local name = path:match("^lua/[^/]+/(.+)%.lua$"):gsub("/", ".")
    local source = read(path)
    local entry = dir == "neotea" and (name == "init" or name == "health")
    local order = dir == "neotea" and core or ui
    local here = not entry and rank(order, name)
    if dir == "neotea" then
      for _, term in ipairs({ "neotea_ui", "nvim_open_win", "nvim_set_hl", "extmark" }) do
        -- init.lua holds the functions a config calls, which hand over to the interface.
        assert(not source:find(term, 1, true) or (name == "init" and term == "neotea_ui"), path .. " contains " .. term)
      end
      -- One place to check where a socket goes.
      assert(name == "http" or not source:find("new_tcp", 1, true), path .. " opens a socket")
    end
    -- Includes pcall(require, "...") as well as ordinary imports.
    for dep in source:gmatch([=[require%s*[(,]?%s*["']([^"']+)["']]=]) do
      local package, target = dep:match("^([%w_]+)%.(.+)$")
      local allowed
      if dep == "ffi" then
        allowed = name == "openssl"
      elseif entry then
        allowed = dep == "neotea.config" or (name == "health" and dep == "neotea.api") or (name == "init" and dep == "neotea_ui")
      elseif dir == "neotea_ui" and package == "neotea" then
        allowed = target == "config" or (target == "api" and not name:match("^components%."))
      elseif package == dir then
        allowed = rank(order, target) < here
      end
      assert(allowed, path .. " must not require " .. dep)
    end
  end
end

local mock = dofile("tests/mock_api.lua")
for name, fn in pairs(require("neotea.api")) do
  if type(fn) == "function" then
    assert(type(mock[name]) == "function", "Missing mock_api." .. name)
    local count = debug.getinfo(fn, "u").nparams
    assert(debug.getinfo(mock[name], "u").nparams == count, "mock_api." .. name .. " should take " .. count .. " arguments")
  end
end

-- T3 commands used here, from packages/contracts/src/keybindings.ts.
local commands = {
  "workspace.focusNext", "workspace.focusPrevious", "thread.stop", "thread.next", "thread.previous",
  "chat.new", "thread.settle", "diff.toggle", "sidebar.toggle", "threadPanel.toggle",
  "modelPicker.toggle", "composer.effort", "composer.mode",
}
local actions, keys = require("neotea_ui.actions"), require("neotea_ui.keys")
for name in pairs(actions) do
  if name:find(".", 1, true) then assert(vim.list_contains(commands, name), "Unknown T3 command " .. name) end
end

-- Exercise every mapping, including mouse callbacks, without running the action.
local function key(_, name) assert(type(actions[name]) == "function", "Missing action " .. name) end
local set = vim.keymap.set
vim.keymap.set = function(_, _, callback) callback() end
for _, area in ipairs({ "s", "c", "i", "p", "a" }) do keys.map(0, area, {}, { key = key }) end
vim.keymap.set = set

-- The docs list every default key, on one line with its name.
vim.g.maplocalleader = nil
for file, quote in pairs({ ["README.md"] = "`", ["doc/neotea.txt"] = "" }) do
  local lines = vim.fn.readfile(file)
  for _, k in ipairs(keys.help({})) do
    local lhs = k.lhs:gsub("^\\", "<localleader>")
    local found = vim.iter(lines):any(function(line)
      return line:find(quote .. lhs .. quote, 1, true) and line:find(quote .. k.action .. quote, 1, true)
    end)
    assert(found, file .. " does not list " .. lhs .. " for " .. k.action)
  end
end
