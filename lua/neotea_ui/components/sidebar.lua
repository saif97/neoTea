local draw, format = require("neotea_ui.draw"), require("neotea_ui.format")
local M = {}

local states = {
  working = { "● Working", "NeoteaBlue" }, done = { "✓ Done", "NeoteaGreen" },
  needs = { "! Needs you", "NeoteaAmber" }, failed = { "✗ Failed", "NeoteaRed" },
}

local function tone(ctx, key)
  if ctx.thread and ctx.thread.id == key then return "Selected" end
  if ctx.focused and ctx.hover == key then return "Hover" end
end

-- One highlighted line, from column 1 to the last but one.
local function line(ctx, key, act, left, right)
  local bg = tone(ctx, key)
  right = vim.list_extend(right or {}, { { "  " } })
  local row = draw.fill(draw.spread(ctx.width - 2, vim.list_extend({ { " " } }, left), right), bg and "Neotea" .. bg .. "Bg")
  table.insert(row, 1, { " " })
  row.key, row.act = key, act
  return row
end

local function card(ctx, t)
  local bg, act = tone(ctx, t.id), { "open", t.id }
  local function edge(char)
    return { { " " }, { (bg and char or " "):rep(ctx.width - 2), bg and "Neotea" .. bg .. "Edge" }, key = t.id, act = act }
  end
  local bright = (ctx.thread and ctx.thread.id == t.id) or states[t.status]
  local info = {}
  if t.pr then info[1] = { "⌥ " .. t.pr .. "  ", "NeoteaGreen" } end
  info[#info + 1] = format.provider_mark(t.provider)
  return {
    edge("▄"),
    line(ctx, t.id, act, { format.badge(t.project), { " " .. draw.line(t.project), "NeoteaMuted" } },
      { states[t.status] or { format.age(t.activity_at), "NeoteaMuted" } }),
    line(ctx, t.id, act, { { draw.line(t.title), bright and "NeoteaBright" or "NeoteaMuted" } }),
    line(ctx, t.id, act, t.host and { { "▤ " .. draw.line(t.host), "NeoteaMuted" } } or {}, info),
    edge("▀"),
  }
end

function M.render(ctx)
  local connection = ctx.connection.status
  local rows = {
    {},
    draw.spread(ctx.width, { { "  neo", "NeoteaBold" }, { "tea", "NeoteaMuted" } }, {
      connection ~= "online" and { connection .. "  ", connection == "offline" and "NeoteaAmber" or "NeoteaDim" } or { "" },
    }),
    {},
    line(ctx, "new", { "chat.new" }, { { "+  New thread", "NeoteaMuted" } }, { { ctx.key("chat.new"), "NeoteaDim" } }),
  }
  local settled = {}
  for _, t in ipairs(ctx.threads) do
    if t.settled then settled[#settled + 1] = t else vim.list_extend(rows, card(ctx, t)) end
  end
  if #settled > 0 then
    if not ctx.show_settled then
      while #rows < ctx.height - 2 do rows[#rows + 1] = {} end
    end
    rows[#rows + 1] = line(ctx, "settled", { "settled" }, { { "Settled", "NeoteaMuted" } },
      { { #settled .. (ctx.show_settled and "  ⌄" or "  ›"), "NeoteaMuted" } })
    for _, t in ipairs(ctx.show_settled and settled or {}) do
      rows[#rows + 1] = line(ctx, t.id, { "open", t.id },
        { format.badge(t.project), { " " .. draw.line(t.title), "NeoteaMuted" } }, { { format.age(t.activity_at), "NeoteaDim" } })
    end
  end
  rows[#rows + 1] = {}
  return rows
end

return M
