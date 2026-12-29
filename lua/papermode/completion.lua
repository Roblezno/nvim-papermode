-- Keeps completion and auto-pairs out of the way in prose, where a menu that opens by itself gets in the way of <CR>, and
-- a quote or bracket is often typed alone. In code cells and the YAML header they work as usual
-- HELP: :help blink-cmp, :help mini.pairs

local autocmd = require("papermode.autocmd")
local config = require("papermode.config")
local markdown = require("papermode.markdown")

local M = {}

---@class papermode.CompletionState
---@field paused boolean Whether mini.pairs is paused here
---@field original? boolean vim.b.minipairs_disable from before the pause

---@type table<integer, papermode.CompletionState>
local attached = {}

--- Whether the cursor of the current window is in the prose of a buffer with writing mode on
---@return boolean
function M.in_prose()
  local buf = vim.api.nvim_get_current_buf()
  if not attached[buf] then
    return false
  end
  -- On the command line the cursor of the window is still in the document, but what is being typed is a command
  if vim.api.nvim_get_mode().mode:find("^c") then
    return false
  end
  return markdown.is_prose(buf, vim.api.nvim_win_get_cursor(0)[1] - 1)
end

--- Whether completion should stay out of the way at the cursor of the current window
---@return boolean
function M.is_quiet()
  return config.options.completion and M.in_prose()
end

--- Whether the menu of blink.cmp can open by itself. Always the same function, so health.lua can tell if blink.cmp has it
---@param ctx? table The context of blink.cmp
---@return boolean
function M.auto_show(ctx)
  -- A menu opened by hand closes while it has no words, and the ones of the dictionaries can come a moment later. By then
  -- blink.cmp has forgotten who opened it, and asks again
  if vim.tbl_get(ctx or {}, "trigger", "initial_kind") == "manual" then
    return true
  end
  return not M.is_quiet()
end

--- Options for blink.cmp. In prose, its menu only opens by hand
---@return table
function M.blink_opts()
  return {
    completion = {
      menu = {
        auto_show = M.auto_show,
      },
    },
    sources = {
      providers = {
        -- Not used until the user adds "papermode" to their list of sources, which would replace one set here
        papermode = {
          name = "Dictionary",
          module = "papermode.blink",
          -- The words of the document don't wait for the dictionaries to load
          async = true,
          -- Below the buffer source, which has -3, even with the points that blink.cmp gives to the most used words
          score_offset = -10,
        },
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
  autocmd.create(group, { "InsertEnter", "CursorMovedI" }, buf, "Pause mini.pairs in prose", function()
    pause_pairs(buf, M.is_quiet())
  end)
  -- Only paused while inserting, so the user finds their own value the rest of the time. BufLeave is for the plugins that
  -- open another buffer without leaving insert mode
  autocmd.create(group, { "InsertLeave", "BufLeave" }, buf, "Resume mini.pairs", function()
    pause_pairs(buf, false)
  end)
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
