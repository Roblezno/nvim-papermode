-- Keeps completion out of the way in prose, where a menu that opens by itself gets in the way of <CR>. In code cells and the
-- YAML header it works as usual
-- HELP: :help blink-cmp

local config = require("writing-mode.config")
local markdown = require("writing-mode.markdown")
local mode = require("writing-mode.mode")

local M = {}

--- Whether completion should stay out of the way at the cursor of the current window
---@return boolean
function M.is_quiet()
  local buf = vim.api.nvim_get_current_buf()
  if not (config.options.completion and mode.is_active(buf)) then
    return false
  end
  -- On the command line the cursor of the window is still in the document, but what is being typed is a command
  if vim.api.nvim_get_mode().mode:find("^c") then
    return false
  end
  return markdown.is_prose(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
end

--- Options for blink.cmp. A menu opened by hand doesn't use them, so it also works in prose
---@return table
function M.blink_opts()
  return {
    completion = {
      menu = {
        auto_show = function()
          return not M.is_quiet()
        end,
      },
    },
  }
end

return M
