-- The :WritingMode command: toggles the mode, or runs the subcommand it is given
-- HELP: :help nvim_create_user_command()

local mode = require("writing-mode.mode")

local M = {}

---@type table<string, fun()>
local subcommands = {
  on = function()
    mode.enable()
  end,
  off = function()
    mode.disable()
  end,
}

---@param lead string What is typed so far
---@return string[]
local function complete(lead)
  local names = vim.tbl_filter(function(name)
    return vim.startswith(name, lead)
  end, vim.tbl_keys(subcommands))
  table.sort(names)
  return names
end

function M.setup()
  vim.api.nvim_create_user_command("WritingMode", function(args)
    if args.args == "" then
      mode.toggle()
      return
    end
    local run = subcommands[args.args]
    if not run then
      vim.notify(("WritingMode: unknown subcommand %q"):format(args.args), vim.log.levels.ERROR)
      return
    end
    run()
  end, { nargs = "?", bar = true, complete = complete, desc = "Toggle writing mode in the current buffer" })
end

return M
