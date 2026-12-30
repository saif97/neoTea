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
  local state, down = states[t.status], ctx.down(t)
  -- As in T3: whether work still runs on a machine that is not online is unknown. The rest shows as it last was.
  if t.status == "working" and down then state = { down.status == "connecting" and "○ Connecting" or "○ Offline", "NeoteaMuted" } end
  local bright = (ctx.thread and ctx.thread.id == t.id) or state
  local info = {}
  if t.pr then info[1] = { "⌥ " .. t.pr .. "  ", "NeoteaGreen" } end
  info[#info + 1] = format.provider_mark(t.provider)
  return {
    edge("▄"),
    line(ctx, t.id, act, { format.badge(t.project), { " " .. draw.line(t.project), "NeoteaMuted" } },
      { state or { format.age(t.activity_at), "NeoteaMuted" } }),
    line(ctx, t.id, act, { { draw.line(t.title), bright and "NeoteaBright" or "NeoteaMuted" } }),
    line(ctx, t.id, act, t.host and { { "▤ " .. draw.line(t.host), "NeoteaMuted" } } or {}, info),
    edge("▀"),
  }
end

-- The row that opens and closes a fold.
local function header(ctx, action, title, count, open)
  return line(ctx, action, { action }, { { title, "NeoteaMuted" } }, { { count .. (open and "  ⌄" or "  ›"), "NeoteaMuted" } })
end

-- The name, then the machines and projects shown, if not all. A click on the projects opens their picker. With several
-- machines, a click elsewhere opens theirs, which says how each one is.
local function title(ctx)
  local projects = #ctx.shown_projects > 0
    and { " · " .. format.names(ctx.shown_projects, "title", "projects"), "NeoteaMuted", act = { "project" } } or nil
  if not ctx.several then
    local status = ctx.connection.status
    return draw.spread(ctx.width, { { "  neo", "NeoteaBold" }, { "tea", "NeoteaMuted" }, projects }, {
      status ~= "online" and { status .. "  ", status == "connecting" and "NeoteaDim" or "NeoteaAmber" } or { "" },
    })
  end
  local name = { { "neo", "NeoteaBold" }, { "tea", "NeoteaMuted" } }
  if #ctx.shown_machines > 0 then name[3] = { " · " .. format.names(ctx.shown_machines, "name", "machines"), "NeoteaMuted" } end
  name[#name + 1] = projects
  return line(ctx, "machine", { "machine" }, name)
end

function M.render(ctx)
  local rows = { {}, title(ctx), {} }
  rows[#rows + 1] = line(ctx, "new", { "chat.new" }, { { "+  New thread", "NeoteaMuted" } }, { { ctx.key("chat.new"), "NeoteaDim" } })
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
