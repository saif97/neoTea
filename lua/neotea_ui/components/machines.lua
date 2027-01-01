-- The popup of machines: the list on the left, grouped by whether they are online, and the selected one on the right.
local draw, format = require("neotea_ui.draw"), require("neotea_ui.format")
local M = { width = 72 }

local LEFT = 26
local marks = {
  online = { "●", "NeoteaGreen" }, connecting = { "◐", "NeoteaAmber" },
  offline = { "○", "NeoteaRed" }, unpaired = { "○", "NeoteaDim" },
}

local function list(ctx)
  local rows = {}
  for _, group in ipairs({ { "Online", true }, { "Not connected", false } }) do
    local found = vim.tbl_filter(function(m) return (m.status == "online") == group[2] end, ctx.machines)
    if #found > 0 then
      if #rows > 0 then rows[#rows + 1] = {} end
      rows[#rows + 1] = { { group[1], "NeoteaHeading" }, { " (" .. #found .. ")", "NeoteaDim" } }
      for _, m in ipairs(found) do
        local name = not ctx.visible[m.id] and "NeoteaDim" or m.id == ctx.selected.id and "NeoteaBold" or "NeoteaText"
        rows[#rows + 1] = { { "  " }, marks[m.status], { " " .. draw.line(m.name), name }, key = m.id }
      end
    end
  end
  return rows
end

local function details(ctx, width)
  local m, rows = ctx.selected, {}
  local function add(...) rows[#rows + 1] = { ... } end
  local function wrap(text, group) vim.list_extend(rows, draw.wrap({ { text, group } }, width)) end
  local function act(key, what) add({ ctx.key(key), "NeoteaBlue" }, { " " .. what, "NeoteaMuted" }) end
  local function bar(label, share, text)
    local size = 10
    local full = math.min(size, math.floor(size * share + 0.5))
    add({ label .. (" "):rep(8 - #label), "NeoteaMuted" }, { ("█"):rep(full), "NeoteaGreen" },
      { ("░"):rep(size - full), "NeoteaDim" }, { " " .. text })
  end
  local function amount(label, value)
    if value then bar(label, value.used / value.total, format.bytes(value.used, value.total)) end
  end

  add({ draw.line(m.name), "NeoteaHeading" })
  wrap(m.url and draw.line((m.url:gsub("^%a+://", ""))) or "This machine", "NeoteaMuted")
  add()
  if m.status == "online" then
    local stats = ctx.stats
    if stats.cpu then bar("CPU", stats.cpu, ("%d%%"):format(stats.cpu * 100 + 0.5)) end
    amount("Memory", stats.memory)
    amount("Disk", stats.disk)
    if stats.cpu or stats.memory or stats.disk then add() end
  else
    wrap(format.machine_states[m.status] .. (m.status == "offline" and m.message and ": " .. draw.line(m.message) or ""),
      m.status == "offline" and "NeoteaRed" or "NeoteaAmber")
    add()
  end
  if m.status == "unpaired" and m.url then
    wrap("On that machine, run", "NeoteaMuted")
    add({ " t3 pair --label neotea ", "NeoteaCode" })
    add({ "then press ", "NeoteaMuted" }, { ctx.key("pairMachine"), "NeoteaBlue" }, { " and paste the link.", "NeoteaMuted" })
    add()
  end
  local facts = {}
  if ctx.counts.working > 0 then facts[#facts + 1] = ctx.counts.working .. " working" end
  if ctx.counts.needs > 0 then facts[#facts + 1] = ctx.counts.needs .. (ctx.counts.needs == 1 and " needs you" or " need you") end
  if m.expires_at and m.status ~= "unpaired" then facts[#facts + 1] = "paired until " .. os.date("%d %b", m.expires_at) end
  if #facts > 0 then wrap(table.concat(facts, " · "), "NeoteaMuted") end
  if not ctx.visible[m.id] then add({ "Its threads are hidden", "NeoteaMuted" }) end
  if m.status == "offline" then act("reconnectMachine", "to reconnect") end
  return rows
end

-- The keys of this popup, in place of the machines, after g?.
local function help(ctx)
  local rows = { {} }
  for _, key in ipairs(ctx.keys) do
    if key.group == "Machines" then
      rows[#rows + 1] = { { "  " .. key.lhs .. (" "):rep(math.max(1, 8 - draw.width(key.lhs))), "NeoteaBright" },
        { key.desc, "NeoteaMuted" } }
    end
  end
  rows[#rows + 1] = { { "  q       ", "NeoteaBright" }, { "close", "NeoteaMuted" } }
  rows[#rows + 1] = {}
  return rows
end

function M.render(ctx)
  if ctx.show_keys then return help(ctx) end
  local left, right = list(ctx), details(ctx, ctx.width - LEFT - 5)
  local rows = { {} }
  for i = 1, math.max(#left, #right, 8) do
    local row = draw.spread(LEFT - 2, left[i] or {})
    table.insert(row, 1, { " " })
    row[#row + 1] = { " " }
    if left[i] and left[i].key == ctx.selected.id then draw.fill(row, "NeoteaSelectedBg") end
    row.key = left[i] and left[i].key
    row[#row + 1] = { "│  ", "NeoteaLine" }
    vim.list_extend(row, draw.clip_segs(right[i] or {}, ctx.width - LEFT - 5))
    rows[#rows + 1] = row
  end
  rows[#rows + 1] = {}
  return rows
end

function M.footer(ctx)
  local keys = {}
  local function add(key, what) vim.list_extend(keys, { { " " .. key, "NeoteaBlue" }, { " " .. what .. " ", "NeoteaMuted" } }) end
  if not ctx.show_keys then
    add("j/k", "move")
    add(ctx.key("toggleMachine"), "show/hide")
  end
  add(ctx.key("help"), ctx.show_keys and "back" or "help")
  return keys
end

return M
