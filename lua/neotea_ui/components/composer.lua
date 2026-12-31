local draw, format = require("neotea_ui.draw"), require("neotea_ui.format")
local M = {}

-- Where the message box sits inside the frame that render() draws.
-- `strip` is how many rows of attachments sit above the message box.
function M.layout(ctx)
  local height, strip = ctx.compact and 1 or 3, ctx.strip or 0
  return {
    height = height + (ctx.compact and 2 or 4) + strip,
    input = { row = 1 + strip, col = ctx.pad, width = ctx.text_width, height = height },
  }
end

-- At most this many rows of attachments show. More are counted in the last one.
M.max_strip = 5

local states = { reading = "reading", ready = "ready", failed = "failed" }
-- One attachment as a row: name and size, then how it stands. The name is the user's own, but still clean it.
local function attachment(a, tw)
  local state, tone = states[a.state], a.state == "ready" and "NeoteaGreen" or a.state == "failed" and "NeoteaRed" or "NeoteaMuted"
  if a.state == "uploading" then state = ("uploading %d%%"):format(math.floor((a.progress or 0) * 100)) end
  if a.state == "failed" then state = "failed: " .. draw.line(a.error or "") end
  state = draw.clip(state, math.max(10, math.floor(tw / 2)))
  local size = "  " .. format.size(a.size)
  local name = draw.clip(draw.line(a.name), math.max(4, tw - draw.width(state) - #size - 5))
  return draw.spread(tw, { { "▣ ", "NeoteaDim" }, { name, "NeoteaText" }, { size, "NeoteaMuted" } }, { { state .. " ", tone } })
end

function M.placeholder(ctx)
  local t = ctx.thread
  if not t or #t.entries == 0 then return "Ask for anything" end
  if t.status == "working" and ctx.live(t) then return "Steer the agent, or " .. ctx.key("thread.stop") .. " to stop" end
  return ctx.suggestion and draw.line(ctx.suggestion) or "Ask for follow-up changes"
end

-- The images among the attachments as T3's 64 pixel squares, one line of them. `shown` holds the ids of those in it. The
-- others get a row each, and so does one that failed, for its reason.
function M.thumbnails(ctx)
  local rows, shown, used = {}, {}, 0
  for _, a in ipairs(ctx.compact and {} or ctx.attachments) do
    local tile = a.kind == "image" and a.state ~= "failed" and used + 8 <= ctx.text_width and ctx.image(a, 8, 4, nil, true)
    if tile then
      if a.state ~= "ready" then
        local text = a.state == "uploading" and ("%d%%"):format(math.floor((a.progress or 0) * 100)) or "…"
        tile[#tile] = { { text .. (" "):rep(8 - draw.width(text)), "NeoteaText", bg = "NeoteaBlockBg" } }
      end
      for y, line in ipairs(tile) do
        line[1].act, line[1].key = { "open_attachment", a.id }, a.id
        rows[y] = vim.list_extend(draw.spread(used, rows[y] or {}), line)
      end
      shown[a.id], used = true, used + 10
    end
  end
  rows.shown = shown
  return rows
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
  -- In the frame, so that it moves nothing and a draft does not hide it.
  local label, more = { "" }, { "" }
  if ctx.thread and not ctx.live(ctx.thread) then
    label = { (" %s is %s "):format(draw.line(ctx.connection.name), format.machine_trouble(ctx.connection)), "NeoteaAmber" }
  elseif t.queue and #t.queue > 0 then
    label = { (" %d queued · %s "):format(#t.queue, ctx.key("queued")), "NeoteaText", act = { "queued" } }
  end
  if ctx.below > 0 then
    more = { (" ↓ %d more line%s · G "):format(ctx.below, ctx.below == 1 and "" or "s"), "NeoteaText", act = { "latest" } }
    if draw.segs_width({ label, more }) >= tw then more[1] = (" ↓ %d "):format(ctx.below) end
  end
  local rows = { { left, { "╭" .. ("─"):rep(tw + 2) .. "╮", "NeoteaBorder" } } }
  if label[1] ~= "" or more[1] ~= "" then
    label[1] = draw.clip(label[1], tw - draw.width(more[1]))
    local line = ("─"):rep(tw - draw.segs_width({ label, more }))
    rows[1] = { left, { "╭─", "NeoteaBorder" }, label, { line, "NeoteaBorder" }, more, { "─╮", "NeoteaBorder" } }
  end
  for _, row in ipairs(ctx.thumbnails or {}) do rows[#rows + 1] = framed(draw.spread(tw, row)) end
  local files = ctx.listed
  for i = 1, math.min(#files, M.max_strip) do
    local row
    if #files > M.max_strip and i == M.max_strip then
      row = framed(draw.spread(tw, { { ("… and %d more"):format(#files - M.max_strip + 1), "NeoteaMuted" } }))
    else
      row = framed(attachment(files[i], tw))
      row.key, row.act = files[i].id, { "open_attachment", files[i].id }
    end
    rows[#rows + 1] = row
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
