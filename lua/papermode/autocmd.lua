-- Autocommands for one buffer that stay when it gets its name
-- HELP: :help autocmd-buflocal

local M = {}

--- Run a function on the events of a buffer. Neovim removes the autocommands made with `buffer` in the first :write of a
--- buffer without a name, so these are for any buffer and check which one it is
---@param group integer
---@param events string|string[]
---@param buf integer
---@param desc string
---@param callback fun()
function M.create(group, events, buf, desc, callback)
  vim.api.nvim_create_autocmd(events, {
    group = group,
    desc = desc,
    callback = function(args)
      if args.buf == buf then
        callback()
      end
    end,
  })
end

return M
