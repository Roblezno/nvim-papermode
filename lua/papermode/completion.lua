-- Keeps completion and auto-pairs out of the way in prose, where a menu that opens by itself gets in the way of <CR>, and
-- a quote or bracket is often typed alone. In code cells and the YAML header they work as usual
-- HELP: :help blink-cmp, :help mini.pairs

local config = require("papermode.config")
local markdown = require("papermode.markdown")

local M = {}

---@class papermode.CompletionState
---@field paused boolean Whether mini.pairs is paused here
---@field original? boolean vim.b.minipairs_disable from before the pause

---@type table<integer, papermode.CompletionState>
local attached = {}

--- Whether completion should stay out of the way at the cursor of the current window
---@return boolean
function M.is_quiet()
  local buf = vim.api.nvim_get_current_buf()
  if not (config.options.completion and attached[buf]) then
    return false
  end
  -- On the command line the cursor of the window is still in the document, but what is being typed is a command
  if vim.api.nvim_get_mode().mode:find("^c") then
    return false
  end
  return markdown.is_prose(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
end

--- Whether the menu of blink.cmp can open by itself. Always the same function, so health.lua can tell if blink.cmp has it
---@return boolean
function M.auto_show()
  return not M.is_quiet()
end

--- Options for blink.cmp. A menu opened by hand doesn't use them, so it also works in prose
---@return table
function M.blink_opts()
  return {
    completion = {
      menu = {
        auto_show = M.auto_show,
      },
    },
  }
end

-- mini.pairs reads this variable each time one of its keys is pressed. Without mini.pairs it does nothing
---@param buf integer
---@param paused boolean
local function pause_pairs(buf, paused)
  local state = attached[buf]
  if state.paused == paused then
    return
  end
  if paused then
    state.original = vim.b[buf].minipairs_disable
    vim.b[buf].minipairs_disable = true
  else
    vim.b[buf].minipairs_disable = state.original
  end
  state.paused = paused
end

---@param buf integer
---@return integer
local function create_group(buf)
  return vim.api.nvim_create_augroup("papermode.completion." .. buf, { clear = true })
end

--- Start keeping completion and auto-pairs quiet in the prose of a buffer
---@param buf integer
function M.attach(buf)
  if attached[buf] then
    return
  end
  attached[buf] = { paused = false }

  local group = create_group(buf)
  vim.api.nvim_create_autocmd({ "InsertEnter", "CursorMovedI" }, {
    group = group,
    buffer = buf,
    desc = "Pause mini.pairs in prose",
    callback = function()
      pause_pairs(buf, M.is_quiet())
    end,
  })
  -- Only paused while inserting, so the user finds their own value the rest of the time. BufLeave is for the plugins that
  -- open another buffer without leaving insert mode
  vim.api.nvim_create_autocmd({ "InsertLeave", "BufLeave" }, {
    group = group,
    buffer = buf,
    desc = "Resume mini.pairs",
    callback = function()
      pause_pairs(buf, false)
    end,
  })
  -- The mode can be turned on from an insert mode mapping, after InsertEnter
  if buf == vim.api.nvim_get_current_buf() and vim.api.nvim_get_mode().mode:find("^[iR]") then
    pause_pairs(buf, M.is_quiet())
  end
end

--- Let completion and auto-pairs work as usual again in a buffer
---@param buf integer
function M.detach(buf)
  if not attached[buf] then
    return
  end
  vim.api.nvim_del_augroup_by_id(create_group(buf))
  pause_pairs(buf, false)
  attached[buf] = nil
end

return M
