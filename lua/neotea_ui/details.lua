-- What the info card shows that the server has to be asked for: the load of the thread's machine, the provider's limits
-- and the changes against the base branch.
local server = require("neotea.api")
local M = {}
-- Seconds until each is asked for again. A little under the five that the card is redrawn in.
local every = { machine = 4, changes = 29, limits = 299 }

-- What is known of the open thread. Nothing of the thread before, except the load if it is the same machine.
function M.of(S, thread)
  local d = S.details
  if not d or d.id ~= thread.id then
    local kept = d and d.machine and d.environment == thread.environment and d or { asked = {} }
    d = { id = thread.id, environment = thread.environment, machine = kept.machine, asked = { machine = kept.asked.machine }, busy = {} }
    S.details = d
  end
  return d
end

-- The load of a machine, for the popup of machines. Empty until it answers.
function M.load(S, machine, redraw)
  local d, now = S.load, vim.uv.now() / 1000
  if not d or d.id ~= machine.id then
    d = { id = machine.id, value = {} }
    S.load = d
  end
  if machine.status ~= "online" then d.value, d.asked = {}, nil
  elseif not d.busy and now - (d.asked or -math.huge) >= every.machine then
    d.busy, d.asked = true, now
    server.machine(machine.id, function(err, value)
      d.busy = nil
      value = not err and value or {}
      if S.load ~= d or vim.deep_equal(d.value, value) then return end
      d.value = value
      redraw()
    end)
  end
  return d.value
end

-- Ask for what is old, and call `redraw` if an answer differs. Called only for a card on screen.
function M.look(S, thread, redraw)
  local d, now = M.of(S, thread), vim.uv.now() / 1000
  -- A run that starts or ends has most likely changed files.
  if d.status ~= thread.status then d.status, d.asked.changes = thread.status, nil end
  for what, seconds in pairs(every) do
    if not d.busy[what] and now - (d.asked[what] or -math.huge) >= seconds then
      d.busy[what], d.asked[what] = true, now
      local function answer(err, value)
        d.busy[what] = nil
        if err then value = nil end
        if S.details ~= d or vim.deep_equal(d[what], value) then return end
        d[what] = value
        redraw()
      end
      -- A thread that is not created yet has only its project.
      server[what](thread.new and thread.project_id or thread.id, answer)
    end
  end
end

return M
