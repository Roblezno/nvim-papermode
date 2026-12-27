-- nvim-writing-mode: makes a buffer comfortable for writing prose (papers, reports, notes) without
-- changing how code buffers behave.
-- HELP: :help lua-plugin

local M = {}

--- Configure the plugin. Safe to call more than once.
---@param opts? writing-mode.Opts
function M.setup(opts)
  require("writing-mode.config").setup(opts)
  require("writing-mode.mode").setup()
  require("writing-mode.command").setup()
end

--- Turn writing mode on, in every window that shows the buffer
---@param buf? integer Current buffer by default
function M.enable(buf)
  require("writing-mode.mode").enable(buf)
end

--- Turn writing mode off and give its windows their previous options back
---@param buf? integer Current buffer by default
function M.disable(buf)
  require("writing-mode.mode").disable(buf)
end

--- Turn writing mode on or off
---@param buf? integer Current buffer by default
function M.toggle(buf)
  require("writing-mode.mode").toggle(buf)
end

return M
