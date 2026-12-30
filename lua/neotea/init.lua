-- Setup, and the functions a config may call. The interface loads when one is used.
return {
  setup = require("neotea.config").setup,
  -- Attach a file to the message of the open thread, for file explorers. Without a path: the current buffer's file.
  attach = function(path) require("neotea_ui").attach(path) end,
}
