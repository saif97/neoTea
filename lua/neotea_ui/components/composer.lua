local draw, format = require("neotea_ui.draw"), require("neotea_ui.format")
local M = {}

-- Where the message box sits inside the frame that render() draws.
function M.layout(ctx)
  local height = ctx.compact and 1 or 3
  return {
    height = height + (ctx.compact and 2 or 4),
    input = { row = 1, col = ctx.pad, width = ctx.text_width, height = height },
  }
end

function M.placeholder(ctx)
  local t = ctx.thread
  if t and not ctx.live(t) then return draw.line(t.host) .. " is offline" end
  if not t or #t.entries == 0 then return "Ask for anything" end
  if t.status == "working" then return "Steer the agent, or " .. ctx.key("thread.stop") .. " to stop" end
  return "Ask for follow-up changes"
end

local levels = { low = 1, medium = 2, high = 3 }
local function effort(text)
  local level = levels[text:lower()]
  if not level then return { { text, "NeoteaMuted" } } end
  local bars = { "▂", "▄", "▆" }
  return { { table.concat(bars, "", 1, level), "NeoteaText" }, { table.concat(bars, "", level + 1), "NeoteaDim" } }
end

-- A click on a value opens the picker for it, like its key.
local function clickable(segments, action)
  for _, s in ipairs(segments) do s.act = { action } end
  return segments
end

function M.render(ctx)
  local t, tw = ctx.thread or {}, ctx.text_width
  local left = { (" "):rep(ctx.pad - 2) }
  local function framed(inner)
    local row = { left, { "│ ", "NeoteaBorder" } }
    vim.list_extend(row, inner)
    row[#row + 1] = { " │", "NeoteaBorder" }
    return row
  end
  local rows = { { left, { "╭" .. ("─"):rep(tw + 2) .. "╮", "NeoteaBorder" } } }
  if t.queue and #t.queue > 0 then
    local label = draw.clip((" %d queued · %s "):format(#t.queue, ctx.key("queued")), tw)
    rows[1] = { left, { "╭─", "NeoteaBorder" }, { label, "NeoteaText", act = { "queued" } },
      { ("─"):rep(tw + 1 - draw.width(label)) .. "╮", "NeoteaBorder" } }
  end
  for _ = 1, M.layout(ctx).input.height do rows[#rows + 1] = framed(draw.spread(tw, {})) end
  if not ctx.compact then
    local right = {}
    if t.model then
      vim.list_extend(right, clickable({ format.provider_mark(t.provider), { " " .. draw.line(t.model) .. " ", "NeoteaText" } },
        "modelPicker.toggle"))
    end
    if t.effort then vim.list_extend(right, clickable(effort(draw.line(t.effort)), "composer.effort")) end
    right[#right + 1] = { "   " }
    right[#right + 1] = t.status == "working" and ctx.draft_empty and ctx.live(t) and { " ■ ", "NeoteaStop", act = { "thread.stop" } }
      or { " ↑ ", "NeoteaSend", act = { "send" } }
    rows[#rows + 1] = framed(draw.spread(tw, t.mode and { { draw.line(t.mode), "NeoteaDim", act = { "composer.mode" } } } or {}, right))
  end
  rows[#rows + 1] = { left, { "╰" .. ("─"):rep(tw + 2) .. "╯", "NeoteaBorder" } }
  if not ctx.compact then
    local info, branch = {}, t.branch and "⌥ " .. draw.line(t.branch) or ""
    if t.host then info[1] = { "  ▤ " .. draw.line(t.host), "NeoteaMuted" } end
    local checkout = format.checkout(t)
    -- The checkout goes first when the line is short, then the branch is clipped.
    if checkout and draw.segs_width(info) + 5 + #checkout + 2 + draw.width(branch) <= tw + 2 then
      vim.list_extend(info, { { info[1] and "  │  " or "  ", "NeoteaLine" }, { checkout, "NeoteaMuted" } })
    end
    local room = tw + 2 - draw.segs_width(info) - 2
    rows[#rows + 1] = vim.list_extend({ left },
      draw.spread(tw + 2, info, { { draw.clip(branch, math.max(room, 12)), "NeoteaMuted" } }))
  end
  return rows
end

return M
