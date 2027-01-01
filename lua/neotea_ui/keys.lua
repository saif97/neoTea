-- Every action, its default keys and where they apply.
local M = {}

-- The rules for a default key are in CODING_STANDARDS.md, under Keys.
-- A name with a dot is T3's own, from its keybindings.ts. The others are ours.
-- action, default keys, description, areas (s = threads, c = conversation, i = message box, a = attachments,
-- m = the machines popup), modes
local list = {
  { "workspace.focusNext", "<Tab>", "next area: threads, conversation, message box", "sci" },
  { "workspace.focusPrevious", "<S-Tab>", "previous area", "sci" },
  { "write", "i", "write a message", "sca" },
  { "send", "<CR>", "send the message", "i", { "n", "i" } },
  { "complete", "<C-Space>", "complete @files, /commands or $skills", "i", "i" },
  { "suggestion", "<Tab>", "use the suggested message", "i", "i" },
  { "queue", "<C-s>", "queue for the next turn", "i", { "n", "i" } },
  { "queued", "<localleader>q", "edit, send or remove a queued message", "sci" },
  { "pasteImage", "<localleader>y", "attach the image on the clipboard", "scia" },
  { "attachments", "<localleader>l", "go to the attachments above the message box", "sci" },
  { "detach", { "x", "dd" }, "remove the attachment under the cursor", "a" },
  { "newline", { "<C-j>", "<S-CR>" }, "new line in the message", "i", "i" },
  { "leave", "<Esc>", "back to the conversation", "i" },
  { "activate", "<CR>", "open, unfold or pick what is under the cursor", "scpa" },
  { "enter", "l", "open what is under the cursor", "s" },
  { "thread.stop", "<C-c>", "stop the agent", "sci", { "n", "i" } },
  { "accept", "a", "approve a request, or send your answers", "c" },
  { "decline", "d", "decline a request", "c" },
  { "thread.next", "]t", "next thread", "sci" },
  { "thread.previous", "[t", "previous thread", "sci" },
  { "down", { "j", "<Down>" }, "down the thread list", "s" },
  { "up", { "k", "<Up>" }, "up the thread list", "s" },
  { "chat.new", "<localleader>n", "new thread", "sci" },
  { "find", "<localleader>/", "find a thread in all machines, or in the projects shown", "sci" },
  { "machine", "<localleader>M", "show the machines", "sci" },
  { "project", "<localleader>P", "show the threads of some projects, or of all", "sci" },
  { "modelPicker.toggle", "<localleader>m", "choose the model", "sci" },
  { "composer.effort", "<localleader>e", "choose the effort", "sci" },
  { "composer.mode", "<localleader>p", "choose the permission mode", "sci" },
  { "thread.settle", "<localleader>s", "settle the thread, or bring it back", "sc" },
  { "working", "<localleader>w", "show or hide working threads", "sci" },
  { "settled", "<localleader>h", "show or hide settled threads", "sci" },
  { "earlier", "<localleader>o", "load earlier messages", "sc" },
  { "diff.toggle", "<localleader>d", "open the thread's changes in a diff buffer", "sci" },
  { "changes", "<localleader>D", "open all changes against the base branch", "sci" },
  { "agents", "<localleader>r", "pick a subagent of this thread, or its parent", "sci" },
  { "sidebar.toggle", "<localleader>t", "show or hide threads", "sci" },
  { "threadPanel.toggle", "<localleader>i", "show or hide the info card", "sci" },
  { "toggleMachine", "<Space>", "show or hide the machine's threads", "m" },
  { "pairMachine", "p", "pair with the machine", "m" },
  { "reconnectMachine", "r", "connect to the machine again", "m" },
  { "forgetMachine", "x", "forget the pairing with the machine", "m" },
  { "help", "g?", "show these keys", "sciam" },
  { "close", "q", "close neotea", "sca" },
}

local function lhs_of(item, user)
  local lhs = user[item[1]]
  if lhs == nil then lhs = item[2] end
  if not lhs then return {} end
  return type(lhs) == "table" and lhs or { lhs }
end

local names = { cr = "Enter", ["s-cr"] = "Shift-Enter", esc = "Esc", tab = "Tab", ["s-tab"] = "Shift-Tab" }
-- A leader is shown as the key it is, since that is what the user has to press.
local function pretty(lhs)
  return (lhs:gsub("<(.-)>", function(key)
    if key:lower() == "localleader" or key:lower() == "leader" then
      local leader = vim.fn.keytrans(vim.api.nvim_replace_termcodes("<" .. key .. ">", true, true, true))
      -- Neovim 0.13 names the backslash <Bslash>.
      if leader == "<Bslash>" then return "\\" end
      return leader == "<Space>" and "Space " or leader
    end
    return names[key:lower()] or key:gsub("^[cC]%-", "Ctrl-")
  end))
end

-- The first key of an action as shown on screen, or "" when it has none.
function M.label(action, user)
  for _, item in ipairs(list) do
    if item[1] == action then return pretty(lhs_of(item, user)[1] or "") end
  end
end

-- The first key of an action, as it is mapped.
function M.lhs(action, user)
  for _, item in ipairs(list) do
    if item[1] == action then return lhs_of(item, user)[1] end
  end
end

-- Where a key works, in the order the help shows it.
local groups = { "Everywhere", "Outside the message box", "Thread list", "Conversation", "Message box", "Attachments", "Machines" }
local function group_of(areas)
  if areas == "m" then return 7 end
  local s, c, i = areas:find("s"), areas:find("c"), areas:find("i")
  if s and c then return i and 1 or 2 end
  return s and 3 or c and 4 or i and 5 or 6
end

function M.help(user)
  local out = {}
  for at, group in ipairs(groups) do
    for _, item in ipairs(list) do
      local label = group_of(item[4]) == at and pretty(lhs_of(item, user)[1] or "") or ""
      if label ~= "" then out[#out + 1] = { lhs = label, desc = item[3], action = item[1], group = group } end
    end
  end
  return out
end

-- Returns a function that removes the mappings again.
function M.map(buf, area, user, ui)
  local undo = {}
  local function map(modes, lhs, rhs, opts)
    vim.keymap.set(modes, lhs, rhs, vim.tbl_extend("force", { buffer = buf, nowait = true, silent = true }, opts or {}))
    undo[#undo + 1] = function() pcall(vim.keymap.del, modes, lhs, { buffer = buf }) end
  end
  for _, item in ipairs(list) do
    -- The popup of machines maps its own g?.
    if item[4]:find(area) and not (area == "m" and item[1] == "help") then
      for _, lhs in ipairs(lhs_of(item, user)) do
        map(item[5] or "n", lhs, function()
          -- An action that returns false had no use for the key, so it does what it does in Neovim.
          if ui.key(buf, item[1]) == false then vim.api.nvim_feedkeys(vim.keycode(lhs), "n", false) end
        end, { desc = "neotea: " .. item[3] })
      end
    end
  end
  -- A click counts only if what is under the mouse stays the same from press to release.
  for _, count in ipairs({ "", "2-", "3-", "4-" }) do
    local press = "<" .. count .. "LeftMouse>"
    map({ "n", "i", "x" }, press, function()
      return ui.key(buf, "press") or press
    end, { expr = true })
    map({ "n", "i", "x" }, "<" .. count .. "LeftRelease>", function() ui.key(buf, "click") end)
  end
  local wheel = "<ScrollWheelDown>"
  map({ "n", "i", "x" }, wheel, function()
    if ui.key(buf, "wheel_down") == false then vim.api.nvim_feedkeys(vim.keycode(wheel), "n", false) end
  end)
  if area ~= "i" then
    -- Neovim's own gx would open any path or URI in the text.
    map({ "n", "x" }, "gx", function() ui.key(buf, "link") end, { desc = "neotea: open the web link under the cursor" })
  end
  return function() for _, f in ipairs(undo) do f() end end
end

return M
