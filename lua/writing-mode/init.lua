-- nvim-writing-mode: makes a buffer comfortable for writing prose (papers, reports, notes) without
-- changing how code buffers behave.
-- HELP: :help lua-plugin

local M = {}

--- Configure the plugin. Safe to call more than once.
---@param opts? writing-mode.Opts
function M.setup(opts)
  require("writing-mode.config").setup(opts)
end

return M
