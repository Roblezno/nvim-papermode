-- Alt with the usual keys works on visible rows while writing mode is on: to move around inside a long paragraph, and to
-- delete a row of it. The plain keys don't change
-- HELP: :help gj, :help :map-local, :help :map-operator

local config = require("writing-mode.config")

local M = {}

-- What the last delete_rows() mapping was given, kept so that "." repeats it
local pending = { count = 1, register = '"' }

--- 'operatorfunc' of the mapping that deletes visible rows
function M.delete_rows()
  local start = vim.fn.getcurpos()
  local line = start[2]

  -- Stop at the end of the paragraph: going on would join it with the next one
  local count = 1
  while count < pending.count do
    vim.cmd("normal! gj")
    if vim.fn.line(".") ~= line then
      break
    end
    count = count + 1
  end

  vim.fn.setpos(".", start)
  vim.cmd("normal! g0")
  local first = vim.fn.col(".")
  vim.cmd("normal! " .. count .. "g$")
  local last = vim.fn.col(".")
  vim.cmd("normal! $")
  local whole = first == 1 and last == vim.fn.col(".")

  vim.fn.cursor(line, first)
  -- When no other row is left, delete the line too, as dd does
  local delete = whole and "dd" or ("d" .. count .. "g$")
  vim.cmd('normal! "' .. pending.register .. delete)
end

---@return string
local function delete_rows_keys()
  pending = { count = vim.v.count1, register = vim.v.register }
  -- The lambda is needed on Neovim 0.11: the commands of a Lua operator replace what "." repeats, but not in a
  -- Vimscript function
  vim.o.operatorfunc = "{_ -> v:lua.require'writing-mode.movement'.delete_rows()}"
  -- <Esc> drops the count, already saved. The motion only starts the operator, and <Space> works on empty lines too
  return "<Esc>g@<Space>"
end

-- Not insert mode: terminals send the same bytes for Alt+j as for a quick <Esc>j
local motion_modes = { "n", "x", "o" }

---@class writing-mode.Key
---@field modes string[]
---@field rhs string|fun(): string
---@field desc string

---@type table<string, writing-mode.Key>
local keys = {}

for lhs, motion in pairs({
  ["<M-j>"] = "gj",
  ["<M-k>"] = "gk",
  -- Same as without Alt, so it can stay held while moving in any direction
  ["<M-h>"] = "h",
  ["<M-l>"] = "l",
  ["<M-0>"] = "g0",
  ["<M-^>"] = "g^",
  ["<M-$>"] = "g$",
  -- Terminals with extended keys report the Shift that types ^ and $, some of them with the digit of a US keyboard
  ["<M-S-^>"] = "g^",
  ["<M-S-6>"] = "g^",
  ["<M-S-$>"] = "g$",
  ["<M-S-4>"] = "g$",
}) do
  keys[lhs] = { modes = motion_modes, rhs = motion, desc = "Writing mode: " .. motion }
end

-- With Alt held for both presses, or only for the first one
for _, lhs in ipairs({ "<M-d><M-d>", "<M-d>d" }) do
  keys[lhs] = { modes = { "n" }, rhs = delete_rows_keys, desc = "Writing mode: delete visible row" }
end

---@class writing-mode.SavedMap
---@field mode string
---@field lhs string
---@field map? table<string, any> The buffer's own mapping from before the mode, as given by maparg()

-- Buffers with these mappings, and the ones to put back when the mode ends
---@type table<integer, writing-mode.SavedMap[]>
local attached = {}

---@param mode string
---@param lhs string
---@return table<string, any>?
local function buffer_map(mode, lhs)
  local map = vim.fn.maparg(lhs, mode, false, true)
  -- maparg() falls back to the global mapping, which doesn't need saving
  return map.buffer == 1 and map or nil
end

--- Map the Alt keys in a buffer
---@param buf integer
function M.attach(buf)
  if attached[buf] or not config.options.movement then
    return
  end
  local saved = {}
  vim.api.nvim_buf_call(buf, function()
    for lhs, key in pairs(keys) do
      for _, mode in ipairs(key.modes) do
        table.insert(saved, { mode = mode, lhs = lhs, map = buffer_map(mode, lhs) })
      end
    end
  end)
  for lhs, key in pairs(keys) do
    vim.keymap.set(key.modes, lhs, key.rhs, { buffer = buf, expr = type(key.rhs) == "function", desc = key.desc })
  end
  attached[buf] = saved
end

--- Remove the mappings from a buffer and put its previous ones back
---@param buf integer
function M.detach(buf)
  local saved = attached[buf]
  if not saved then
    return
  end
  attached[buf] = nil
  for _, item in ipairs(saved) do
    -- pcall: the mapping may be gone already
    pcall(vim.api.nvim_buf_del_keymap, buf, item.mode, item.lhs)
    if item.map then
      vim.api.nvim_buf_call(buf, function()
        vim.fn.mapset(item.mode, false, item.map)
      end)
    end
  end
end

return M
