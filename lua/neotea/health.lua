return { check = function()
  local health, api = vim.health, require("neotea.api")
  health.start("Neotea")
  local function all(test) return vim.iter(api.environments()):all(test) end
  if not all(function(e) return e.url end) and vim.fn.executable("t3") ~= 1 then
    health.error("The t3 command is missing. neotea needs it to sign in on this machine")
  end
  -- With neotea closed nothing is connected, so connect for the check only.
  local closed = all(function(e) return e.status == "offline" and not e.message end)
  if closed then api.start() end
  vim.wait(5000, function() return all(function(e) return e.status ~= "connecting" end) end, 50)
  for _, e in ipairs(api.environments()) do
    local report = e.status == "online" and health.ok or health.error
    report(e.name .. ": " .. (e.message or e.status), e.status == "unpaired" and "Run :NeoteaPair " .. e.name or nil)
    if e.expires_at then
      local days = math.floor((e.expires_at - os.time()) / 86400)
      report = days < 7 and health.warn or health.info
      report(e.name .. ": pair again before " .. os.date("%Y-%m-%d", e.expires_at))
    end
  end
  if closed then api.shutdown() end
end }
