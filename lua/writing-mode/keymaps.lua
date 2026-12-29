-- <Plug> mappings for every action, for the user to give them keys. They do nothing until then, so they can't get in the way
-- of other mappings
-- HELP: :help <Plug>, :help lua-plugin-keymaps

local M = {}

---@class writing-mode.Action
---@field modes string[]
---@field rhs string
---@field desc string

-- They run the subcommands of :WritingMode, which also tell the user why something couldn't be done
---@type table<string, writing-mode.Action[]>
local actions = {
  toggle = { { modes = { "n" }, rhs = "<Cmd>WritingMode<CR>", desc = "Toggle writing mode" } },
  format = {
    { modes = { "n" }, rhs = "<Cmd>WritingMode format<CR>", desc = "Wrap the prose of the document" },
    -- With : and not <Cmd>, because it fills in the range of the selection
    { modes = { "x" }, rhs = ":WritingMode format<CR>", desc = "Wrap the prose of the selection" },
  },
  lang = { { modes = { "n" }, rhs = "<Cmd>WritingMode lang<CR>", desc = "Choose the document language" } },
  fix = { { modes = { "n", "i" }, rhs = "<Cmd>WritingMode fix<CR>", desc = "Fix the last typo" } },
  correct = { { modes = { "n" }, rhs = "<Cmd>WritingMode correct<CR>", desc = "Open the correction menu" } },
  ["add-personal"] = {
    { modes = { "n" }, rhs = "<Cmd>WritingMode add personal<CR>", desc = "Add the word to the personal list" },
  },
  ["add-project"] = {
    { modes = { "n" }, rhs = "<Cmd>WritingMode add project<CR>", desc = "Add the word to the project list" },
  },
}

--- Create the mappings: <Plug>(writing-mode-toggle), <Plug>(writing-mode-format) and so on
function M.setup()
  for name, mappings in pairs(actions) do
    for _, mapping in ipairs(mappings) do
      vim.keymap.set(mapping.modes, ("<Plug>(writing-mode-%s)"):format(name), mapping.rhs, {
        desc = mapping.desc,
        silent = true,
      })
    end
  end
end

return M
