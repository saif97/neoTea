local config = require("neotea.config")

return { check = function()
  vim.health.start("Neotea")
  if config.token_cmd or vim.fn.executable("t3") == 1 then
    vim.health.ok(config.token_cmd and "Custom token command configured" or "t3 found")
  else
    vim.health.error("Install t3 or configure token_cmd")
  end
  local url = config.origin()
  if url and url:match("^http://") then
    vim.health.ok("T3 HTTP origin configured")
  else
    vim.health.error("Start T3 or configure an http:// URL")
  end
  local state = require("neotea.api").connection()
  vim.health.info(state.message or state.status)
end }
