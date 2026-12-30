-- <Plug> mappings for every action, and the keys that the user gives them in the options. No action has a key by default, so
-- they can't get in the way of other mappings
-- HELP: :help <Plug>, :help lua-plugin-keymaps, :help maparg(), :help mapset()

local config = require("papermode.config")

local M = {}

---@class papermode.Mapping
---@field modes string[]
---@field rhs string
---@field desc string
---@field plug_only? boolean Whether the option leaves these modes out

-- They run the subcommands of :Papermode, which also tell the user why something couldn't be done
---@type table<string, papermode.Mapping[]>
local actions = {
  toggle = { { modes = { "n" }, rhs = "<Cmd>Papermode<CR>", desc = "Toggle writing mode" } },
  format = {
    { modes = { "n" }, rhs = "<Cmd>Papermode format<CR>", desc = "Wrap the prose of the document" },
    -- With : and not <Cmd>, because it fills in the range of the selection
    { modes = { "x" }, rhs = ":Papermode format<CR>", desc = "Wrap the prose of the selection" },
  },
  lang = { { modes = { "n" }, rhs = "<Cmd>Papermode lang<CR>", desc = "Choose the document language" } },
  grammar = { { modes = { "n" }, rhs = "<Cmd>Papermode grammar<CR>", desc = "Check the grammar" } },
  fix = {
    { modes = { "n" }, rhs = "<Cmd>Papermode fix<CR>", desc = "Fix the last typo" },
    -- A key that starts with a printable leader would make Neovim wait each time it is typed
    { modes = { "i" }, rhs = "<Cmd>Papermode fix<CR>", desc = "Fix the last typo", plug_only = true },
  },
  correct = { { modes = { "n" }, rhs = "<Cmd>Papermode correct<CR>", desc = "Open the correction menu" } },
  add_personal = {
    { modes = { "n" }, rhs = "<Cmd>Papermode add personal<CR>", desc = "Add the word to the personal list" },
  },
  add_project = {
    { modes = { "n" }, rhs = "<Cmd>Papermode add project<CR>", desc = "Add the word to the project list" },
  },
  preview = { { modes = { "n" }, rhs = "<Cmd>Papermode preview<CR>", desc = "Open the live output" } },
  preview_menu = { { modes = { "n" }, rhs = "<Cmd>Papermode preview menu<CR>", desc = "Choose the output format" } },
  preview_stop = { { modes = { "n" }, rhs = "<Cmd>Papermode preview stop<CR>", desc = "Stop the live output" } },
}

---@class papermode.BufferKey
---@field mode string
---@field key string
---@field plug string
---@field original? table<string, any> The buffer's mapping that it replaced, as maparg() gives it

-- Keys set in each buffer in writing mode
---@type table<integer, papermode.BufferKey[]>
local attached = {}

-- Last key set for toggle, which works in every buffer
local toggle_key ---@type string?

---@param action string
---@return string
local function plug_name(action)
  return ("<Plug>(papermode-%s)"):format((action:gsub("_", "-")))
end

--- The mapping of a key in the current buffer
---@param mode string
---@param key string
---@param is_local boolean Whether to look for one of the buffer or a global one
---@return table<string, any>?
local function find_mapping(mode, key, is_local)
  local mapping = vim.fn.maparg(key, mode, false, true)
  return mapping.buffer == (is_local and 1 or 0) and mapping or nil
end

--- Set the user's keys in a buffer, except the one for toggle
---@param buf integer
function M.attach(buf)
  if attached[buf] then
    return
  end
  local keys = {} ---@type papermode.BufferKey[]
  attached[buf] = keys
  vim.api.nvim_buf_call(buf, function()
    for action, key in pairs(config.options.keymaps) do
      for _, mapping in ipairs(action ~= "toggle" and actions[action] or {}) do
        for _, mode in ipairs(mapping.plug_only and {} or mapping.modes) do
          local plug = plug_name(action)
          table.insert(keys, { mode = mode, key = key, plug = plug, original = find_mapping(mode, key, true) })
          vim.keymap.set(mode, key, plug, { buffer = buf, desc = mapping.desc })
        end
      end
    end
  end)
end

--- Remove the keys from a buffer and give it back the mappings that they replaced
---@param buf integer
function M.detach(buf)
  local keys = attached[buf]
  if not keys then
    return
  end
  attached[buf] = nil
  vim.api.nvim_buf_call(buf, function()
    for _, item in ipairs(keys) do
      local current = find_mapping(item.mode, item.key, true)
      -- Something else can have changed or removed the mapping meanwhile
      if current and current.rhs == item.plug then
        vim.keymap.del(item.mode, item.key, { buffer = buf })
        if item.original then
          vim.fn.mapset(item.mode, false, item.original)
        end
      end
    end
  end)
end

--- Create the <Plug> mappings, such as <Plug>(papermode-add-personal), and set the user's keys
function M.setup()
  for action, mappings in pairs(actions) do
    for _, mapping in ipairs(mappings) do
      vim.keymap.set(mapping.modes, plug_name(action), mapping.rhs, { desc = mapping.desc, silent = true })
    end
  end

  -- The keys can be different from the ones of a previous setup()
  local previous = toggle_key and find_mapping("n", toggle_key, false)
  if previous and previous.rhs == plug_name("toggle") then
    vim.keymap.del("n", toggle_key --[[@as string]])
  end
  toggle_key = config.options.keymaps.toggle
  if toggle_key then
    vim.keymap.set("n", toggle_key, plug_name("toggle"), { desc = actions.toggle[1].desc })
  end
  for _, buf in ipairs(vim.tbl_keys(attached)) do
    M.detach(buf)
    M.attach(buf)
  end
end

return M
