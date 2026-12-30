local draw, format = require("neotea_ui.draw"), require("neotea_ui.format")
local M = { width = 38 }

function M.render(ctx)
  local t, stats, w = ctx.thread or {}, ctx.stats, ctx.width
  local rows = {}
  local function line(left, right)
    table.insert(left, 1, { "  " })
    right = right or {}
    right[#right + 1] = { "  " }
    rows[#rows + 1] = draw.spread(w, left, right)
  end
  local function group(fill)
    local before = #rows
    fill()
    if before > 0 and #rows > before then
      table.insert(rows, before + 1, { { ("─"):rep(w), "NeoteaLine" } })
    end
  end
  local function bar(label, share, text)
    local size = 11
    local full = share > 0 and math.min(size, math.max(1, math.floor(size * share + 0.5))) or 0
    line({ { label .. (" "):rep(9 - #label), "NeoteaMuted" }, { ("━"):rep(full), "NeoteaText" },
      { ("━"):rep(size - full), "NeoteaLine" } }, { { text, "NeoteaText" } })
  end
  local function amount(label, value)
    if not value then return end
    local size, unit = 2 ^ 30, "GB"
    if value.total >= 1000 * size then size, unit = 2 ^ 40, "TB" end
    -- Three digits leave no room for decimals.
    local text = value.total >= 100 * size and "%.0f / %.0f " or "%.1f / %.1f "
    bar(label, value.used / value.total, text:format(value.used / size, value.total / size) .. unit)
  end

  group(function()
    if t.host then
      local state
      for _, m in ipairs(ctx.several and ctx.machines or {}) do
        if m.id == t.environment and m.status ~= "online" then state = format.machine_states[m.status] end
      end
      line({ { "▤  ", "NeoteaMuted" }, { draw.line(t.host), "NeoteaText" } }, state and { { state, "NeoteaAmber" } })
    end
    local checkout = format.checkout(t)
    if checkout then line({ { "▢  ", "NeoteaMuted" }, { checkout, "NeoteaText" } }) end
  end)
  group(function()
    if t.branch then line({ { "⌥  ", "NeoteaMuted" }, { draw.line(t.branch), "NeoteaText" } }) end
    if t.changes then
      line({ { "±  ", "NeoteaMuted" }, { "Changes", "NeoteaText" } },
        { { "+" .. t.changes.added, "NeoteaGreen" }, { " −" .. t.changes.removed, "NeoteaMuted" } })
    end
  end)
  group(function()
    local c = t.context
    if c and c.max and c.max > 0 then
      bar("Context", c.used / c.max, format.tokens(c.used) .. " / " .. format.tokens(c.max))
    end
  end)
  -- These are numbers of this computer, so they say nothing about a thread on another machine.
  group(function()
    if ctx.connection and ctx.connection.url then return end
    if stats.cpu then bar("CPU", stats.cpu, ("%d%%"):format(stats.cpu * 100 + 0.5)) end
    amount("Memory", stats.memory)
    amount("Disk", stats.disk)
  end)
  return rows
end

return M
