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
  -- A machine that is not online may have moved on. Its threads stay, dimmed and without a state.
  local live = ctx.live(t)
  local muted = live and "NeoteaMuted" or "NeoteaDim"
  local bright = live and ((ctx.thread and ctx.thread.id == t.id) or states[t.status])
  local badge, provider, info = format.badge(t.project), format.provider_mark(t.provider), {}
  if not live then badge[2], provider[2] = "NeoteaDim", "NeoteaDim" end
  if t.pr then info[1] = { "⌥ " .. t.pr .. "  ", live and "NeoteaGreen" or "NeoteaDim" } end
  info[#info + 1] = provider
  return {
    edge("▄"),
    line(ctx, t.id, act, { badge, { " " .. draw.line(t.project), muted } },
      { live and states[t.status] or { format.age(t.activity_at), muted } }),
    line(ctx, t.id, act, { { draw.line(t.title), bright and "NeoteaBright" or muted } }),
    line(ctx, t.id, act, t.host and { { "▤ " .. draw.line(t.host), muted } } or {}, info),
    edge("▀"),
  }
end

-- The row that opens and closes a fold.
local function header(ctx, action, title, count, open)
  return line(ctx, action, { action }, { { title, "NeoteaMuted" } }, { { count .. (open and "  ⌄" or "  ›"), "NeoteaMuted" } })
end

-- A machine that is not online: its name and state, and what to do about it.
local function problem(ctx, m)
  local rows = { { { " " }, unpack(draw.spread(ctx.width - 1, { { " ▤  " .. draw.line(m.name), "NeoteaMuted" } },
    { { format.machine_states[m.status] .. "  ", m.status == "connecting" and "NeoteaDim" or "NeoteaAmber" } })) } }
  local why = m.status == "unpaired" and ":NeoteaPair " .. m.name or m.status == "offline" and m.message
  if why then rows[2] = { { "     " .. draw.clip(draw.line(why), ctx.width - 6), "NeoteaDim" } } end
  return rows
end

function M.render(ctx)
  local connection = ctx.connection.status
  local rows = {
    {},
    draw.spread(ctx.width, { { "  neo", "NeoteaBold" }, { "tea", "NeoteaMuted" } }, {
      not ctx.several and connection ~= "online" and { connection .. "  ", connection == "connecting" and "NeoteaDim" or "NeoteaAmber" } or { "" },
    }),
    {},
  }
  if ctx.several then
    local shown = ctx.machine and draw.line(ctx.machine.name) or "All machines"
    rows[#rows + 1] = line(ctx, "machine", { "machine" }, { { "▤  " .. shown, "NeoteaMuted" } }, { { ctx.key("machine"), "NeoteaDim" } })
  end
  rows[#rows + 1] = line(ctx, "new", { "chat.new" }, { { "+  New thread", "NeoteaMuted" } }, { { ctx.key("chat.new"), "NeoteaDim" } })
  for _, m in ipairs(ctx.several and ctx.machines or {}) do
    if m.status ~= "online" then vim.list_extend(rows, problem(ctx, m)) end
  end
  local working, settled = ctx.sections.working, ctx.sections.settled
  for _, t in ipairs(ctx.sections.active) do vim.list_extend(rows, card(ctx, t)) end
  local folds = {}
  if #working > 0 then
    folds[1] = header(ctx, "working", "Working", #working, ctx.show_working)
    for _, t in ipairs(working) do
      -- The open thread stays in sight when the fold is closed.
      if ctx.show_working or (ctx.thread and ctx.thread.id == t.id) then vim.list_extend(folds, card(ctx, t)) end
    end
  end
  if #settled > 0 then
    folds[#folds + 1] = header(ctx, "settled", "Settled", #settled, ctx.show_settled)
    for _, t in ipairs(ctx.show_settled and settled or {}) do
      folds[#folds + 1] = line(ctx, t.id, { "open", t.id },
        { format.badge(t.project), { " " .. draw.line(t.title), "NeoteaMuted" } },
        { ctx.several and t.host and { draw.line(t.host) .. "  ", "NeoteaDim" } or { "" }, { format.age(t.activity_at), "NeoteaDim" } })
    end
  end
  -- The folds sit at the bottom of the window when there is room.
  if #folds > 0 then
    while #rows + #folds < ctx.height - 1 do rows[#rows + 1] = {} end
  end
  vim.list_extend(rows, folds)
  rows[#rows + 1] = {}
  return rows
end

return M
