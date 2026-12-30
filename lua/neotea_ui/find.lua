-- Find a thread: every thread of every machine in the user's own vim.ui.select, open ones first, settled ones after.
local draw, layout, screen, server = require("neotea_ui.draw"), require("neotea_ui.layout"), require("neotea_ui.screen"),
  require("neotea.api")

local function label(t, several)
  local parts = { draw.line(t.title), draw.line(t.project) }
  if several and t.host then parts[#parts + 1] = draw.line(t.host) end
  parts[#parts + 1] = t.status
  if t.settled then parts[#parts + 1] = "settled" end
  return table.concat(parts, "  ·  ")
end

-- The threads as the list orders them: the others, then the settled.
local function ordered()
  local first, last = {}, {}
  for _, t in ipairs(server.threads()) do table.insert(t.settled and last or first, t) end
  return vim.list_extend(first, last)
end

return function(ui)
  local S, several = ui.state, screen.several()
  local threads = ordered()
  if #threads == 0 then return layout.notify("There are no threads yet.", vim.log.levels.INFO) end
  vim.ui.select(threads, {
    prompt = "Find a thread", kind = "neotea_thread", format_item = function(t) return label(t, several) end,
  }, function(choice)
    if not choice or ui.state ~= S or not screen.on_screen(S) then return end
    local t
    for _, now in ipairs(server.threads()) do if now.id == choice.id then t = now end end
    if not t then return layout.notify("That thread is gone.") end
    local only = screen.only(S)
    if only and only.id ~= t.environment then S.machine = nil end
    if t.settled then S.show_settled = true end
    ui.run({ "open", t.id })
  end)
end
