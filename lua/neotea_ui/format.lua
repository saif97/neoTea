-- Small shared bits of text: badges, ages, times, sizes.
local draw, highlights = require("neotea_ui.draw"), require("neotea_ui.highlights")
local M = {}

function M.badge(project)
  project = draw.line(project)
  local first, second = project:match("^[^%w]*(%w)%w*[^%w]+(%w)")
  local letters = (first or project:match("%w") or "?") .. (second or "")
  local sum = 0
  for i = 1, #project do sum = (sum * 1869 + project:byte(i)) % 9973 end
  return { " " .. letters:upper() .. " ", "NeoteaBadge" .. (sum % highlights.badges + 1) }
end

function M.age(at)
  if not at or at <= 0 then return "" end
  local s = os.time() - at
  if s < 60 then return "now" end
  for _, unit in ipairs({ { 604800, "w" }, { 86400, "d" }, { 3600, "h" }, { 60, "m" } }) do
    if s >= unit[1] then return math.floor(s / unit[1]) .. unit[2] end
  end
end

function M.time(at)
  if not at or at <= 0 then return end
  local clock = os.date("%I:%M %p", at):gsub("^0", "")
  if os.date("%F", at) == os.date("%F") then return clock end
  return os.date("%b ", at) .. tonumber(os.date("%d", at)) .. ", " .. clock
end

function M.duration(s)
  s = math.floor(s)
  if s < 60 then return s .. "s" end
  if s < 3600 then return ("%dm %02ds"):format(s / 60, s % 60) end
  return ("%dh %02dm"):format(s / 3600, s % 3600 / 60)
end

function M.tokens(n)
  if n >= 1e6 then return (("%.1f"):format(n / 1e6):gsub("%.0$", "")) .. "m" end
  return n >= 1000 and ("%dk"):format(n / 1000 + 0.5) or tostring(n)
end

-- As T3's own clients show it: whole kilobytes up to 1 MB, then one decimal.
function M.size(bytes)
  if bytes <= 0 then return "0 bytes" end
  local kilobytes = math.max(1, math.ceil(bytes / 1024))
  if kilobytes < 1024 then return kilobytes .. " KB" end
  return ("%.1f MB"):format(bytes / 1048576)
end

function M.checkout(thread)
  if thread.worktree == nil then return end
  return thread.worktree and "Worktree" or "Local checkout"
end

-- Lines of a file as Markdown for a message: where they are, then a code block.
function M.selection(lines, filetype, path, first_line)
  local fence = "```"
  for _, line in ipairs(lines) do
    local run = line:match("^%s*(```+)")
    if run and #run >= #fence then fence = run .. "`" end
  end
  local last = first_line + #lines - 1
  local range = last > first_line and first_line .. "-" .. last or first_line
  local out = { path ~= "" and path .. ":" .. range or nil }
  out[#out + 1] = fence .. filetype
  vim.list_extend(out, lines)
  return table.concat(vim.list_extend(out, { fence, "" }), "\n")
end

-- The name of the only item, or how many there are.
function M.names(items, field, what)
  return #items == 1 and draw.line(items[1][field]) or #items .. " " .. what
end

-- What a machine that is not online is called, by its status.
M.machine_states = { connecting = "connecting", offline = "offline", unpaired = "not paired" }

-- The same, with why or what to do about it.
function M.machine_trouble(machine)
  local why = machine.status == "unpaired" and ":NeoteaPair " .. machine.name or machine.status == "offline" and machine.message
  return M.machine_states[machine.status] .. (why and ": " .. draw.line(why) or "")
end

-- "11.2 / 32.0 GB"
function M.bytes(used, total)
  local size, unit = 2 ^ 30, "GB"
  if total >= 1000 * size then size, unit = 2 ^ 40, "TB" end
  -- Three digits leave no room for decimals.
  local text = total >= 100 * size and "%.0f / %.0f " or "%.1f / %.1f "
  return text:format(used / size, total / size) .. unit
end

-- The mark of the provider that runs a thread.
function M.provider_mark(provider)
  if provider == "claude" then return { "✻", "NeoteaClaude" } end
  return { "◇", "NeoteaMuted" }
end

return M
