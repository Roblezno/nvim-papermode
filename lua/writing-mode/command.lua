-- The :WritingMode command: toggles the mode, or runs the subcommand it is given
-- HELP: :help nvim_create_user_command()

local mode = require("writing-mode.mode")

local M = {}

---@class writing-mode.Subcommand
---@field run fun(first?: integer, last?: integer)
---@field range? boolean Whether it can work on a range of lines

---@type table<string, writing-mode.Subcommand>
local subcommands = {
  on = {
    run = function()
      mode.enable()
    end,
  },
  off = {
    run = function()
      mode.disable()
    end,
  },
  format = {
    range = true,
    run = function(first, last)
      local ok, message = require("writing-mode.format").format(vim.api.nvim_get_current_buf(), first, last)
      if not ok then
        vim.notify("WritingMode: " .. message, vim.log.levels.ERROR)
      end
    end,
  },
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
  vim.api.nvim_create_user_command(
    "WritingMode",
    function(args)
      local subcommand = subcommands[args.args]
      if args.args ~= "" and not subcommand then
        vim.notify(("WritingMode: unknown subcommand %q"):format(args.args), vim.log.levels.ERROR)
        return
      end
      local has_range = args.range > 0
      if has_range and not (subcommand and subcommand.range) then
        vim.notify("WritingMode: only format works on a range of lines", vim.log.levels.ERROR)
        return
      end
      if not subcommand then
        mode.toggle()
      elseif has_range then
        subcommand.run(args.line1, args.line2)
      else
        subcommand.run()
      end
    end,
    { nargs = "?", range = true, bar = true, complete = complete, desc = "Toggle writing mode in the current buffer" }
  )
end

return M
