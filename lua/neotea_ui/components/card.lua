local draw, format = require("neotea_ui.draw"), require("neotea_ui.format")
local M = { width = 38 }

function M.render(ctx)
  local t, stats, changes, w = ctx.thread or {}, ctx.stats, ctx.changes, ctx.width
  local rows = {}
  local function line(left, right, act)
    table.insert(left, 1, { "  " })
    right = right or {}
    right[#right + 1] = { "  " }
    rows[#rows + 1] = draw.spread(w, left, right)
    rows[#rows].act = act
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
    if changes then
      local base = changes.base and " vs " .. draw.line(changes.base) or ""
      line({ { "±  ", "NeoteaMuted" }, { "Changes", "NeoteaText" }, { base, "NeoteaDim" } },
        { { "+" .. changes.added, "NeoteaGreen" }, { " −" .. changes.removed, "NeoteaMuted" } },
        { changes.base and "changes" or "diff.toggle" })
    end
  end)
  group(function()
    local running, previous = {}, 0
    for _, a in ipairs(t.subagents or {}) do
      if a.running then running[#running + 1] = a else previous = previous + 1 end
    end
    if not ctx.parent and #running + previous == 0 then return end
    local title = "Lineage" .. (#running > 0 and " · " .. #running .. " running" or "")
    line({ { title, "NeoteaMuted" } }, { { ctx.key("agents"), "NeoteaDim" } })
    if ctx.parent then
      line({ { "↰  ", "NeoteaMuted" }, { draw.line(ctx.parent.title), "NeoteaText" } }, nil, { "open", ctx.parent.id })
    end
    for _, a in ipairs(running) do
      line({ { "●  ", "NeoteaBlue" }, { draw.line(a.title), "NeoteaText" } }, { { format.age(a.at), "NeoteaMuted" } },
        a.id and { "open", a.id })
    end
    if previous > 0 then
      line({ { "◌  ", "NeoteaMuted" }, { "Previous agents", "NeoteaText" } }, { { previous .. "  ›", "NeoteaMuted" } }, { "agents" })
    end
  end)
  group(function()
    for _, limit in ipairs(ctx.limits) do
      line({ { draw.line(limit.name), "NeoteaMuted" } }, { { ("%d%% left"):format(limit.left), "NeoteaText" } })
    end
  end)
  group(function()
    local c = t.context
    if c and c.max and c.max > 0 then
      bar("Context", c.used / c.max, format.tokens(c.used) .. " / " .. format.tokens(c.max))
    end
  end)
  group(function()
    if stats.cpu then bar("CPU", stats.cpu, ("%d%%"):format(stats.cpu * 100 + 0.5)) end
    amount("Memory", stats.memory)
    amount("Disk", stats.disk)
  end)
  return rows
end

return M
