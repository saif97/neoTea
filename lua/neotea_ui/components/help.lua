local draw = require("neotea_ui.draw")
local M = { width = 64 }

function M.render(ctx)
  local rows, size, group = {}, 0, nil
  for _, key in ipairs(ctx.keys) do size = math.max(size, draw.width(key.lhs)) end
  for _, key in ipairs(ctx.keys) do
    if key.group ~= group then
      group = key.group
      rows[#rows + 1] = {}
      rows[#rows + 1] = { { "  " .. group, "NeoteaDim" } }
    end
    rows[#rows + 1] = { { "  " .. key.lhs .. (" "):rep(size + 3 - draw.width(key.lhs)), "NeoteaBright" },
      { draw.clip(key.desc, ctx.width - size - 6), "NeoteaMuted" } }
  end
  rows[#rows + 1] = {}
  return rows
end

return M
