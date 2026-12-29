-- Default options, merged with the user's and validated
-- HELP: :help vim.tbl_deep_extend(), :help vim.validate()

local M = {}

-- Key of each action. The ones left out have none
---@class writing-mode.Keymaps
---@field toggle? string Turn the mode on or off. The only one that also works with the mode off
---@field format? string Wrap the document, or the selection
---@field lang? string Choose the document language
---@field fix? string Fix the last typo
---@field correct? string Open the correction menu
---@field add_personal? string Add the word under the cursor to the personal list
---@field add_project? string Add the word under the cursor to the project list

---@class writing-mode.Config
---@field width integer Maximum width of the lines of prose, in columns
---@field auto_format boolean Wrap prose while typing, and the edited paragraphs on save
---@field default_lang string|false Language of documents that don't declare one; false keeps 'spelllang'
---@field completion boolean Keep completion and auto-pairs quiet in prose
---@field ignore string[] Extra Lua patterns for text that is not checked for typos
---@field project_spell_dir string|false Folder with the project's word lists; false turns them off
---@field keymaps writing-mode.Keymaps Keys to set while the mode is on

-- Same fields, all optional: what the user passes to setup()
---@class writing-mode.Opts
---@field width? integer
---@field auto_format? boolean
---@field default_lang? string|false
---@field completion? boolean
---@field ignore? string[]
---@field project_spell_dir? string|false
---@field keymaps? writing-mode.Keymaps

---@type writing-mode.Config
M.defaults = {
  width = 100,
  auto_format = true,
  default_lang = false,
  completion = true,
  ignore = {},
  project_spell_dir = ".spell",
  keymaps = {},
}

local actions = { "toggle", "format", "lang", "fix", "correct", "add_personal", "add_project" }

-- Current options, read by the other modules. Defaults until setup() is called
---@type writing-mode.Config
M.options = vim.deepcopy(M.defaults)

---@param v any
---@return boolean
local function is_width(v)
  return type(v) == "number" and v >= 1 and v % 1 == 0
end

---@param v any
---@return boolean
local function is_name_or_false(v)
  return v == false or (type(v) == "string" and v ~= "")
end

---@param v any
---@return boolean
local function is_pattern_list(v)
  if not vim.islist(v) then
    return false
  end
  for _, pattern in ipairs(v) do
    -- Try each pattern now: a broken one would otherwise fail later, while writing
    if type(pattern) ~= "string" or pattern == "" or not pcall(string.find, "", pattern) then
      return false
    end
  end
  return true
end

---@param keymaps writing-mode.Keymaps
local function validate_keymaps(keymaps)
  vim.validate("keymaps", keymaps, "table")
  local used = {} ---@type table<string, string>
  for action, key in pairs(keymaps) do
    if not vim.tbl_contains(actions, action) then
      error(("keymaps: unknown action %q. They are %s"):format(action, table.concat(actions, ", ")), 0)
    end
    vim.validate("keymaps." .. action, key, function(v)
      return type(v) == "string" and v ~= ""
    end, 'a key such as "<leader>w"')
    -- The same key can be written in several ways, such as <C-a> and <c-a>
    local code = vim.keycode(key)
    if used[code] then
      error(("keymaps: %s and %s have the same key, %s"):format(used[code], action, key), 0)
    end
    used[code] = action
  end
end

---@param cfg writing-mode.Config
local function validate(cfg)
  vim.validate("width", cfg.width, is_width, "a positive whole number")
  vim.validate("auto_format", cfg.auto_format, "boolean")
  vim.validate("default_lang", cfg.default_lang, is_name_or_false, 'a language code such as "es", or false')
  vim.validate("completion", cfg.completion, "boolean")
  vim.validate("ignore", cfg.ignore, is_pattern_list, "a list of valid Lua patterns")
  vim.validate("project_spell_dir", cfg.project_spell_dir, is_name_or_false, "a folder name or false")
  validate_keymaps(cfg.keymaps)
end

--- Merge user options over the defaults, validate them and store them in M.options
---@param opts? writing-mode.Opts
---@return writing-mode.Config
function M.setup(opts)
  vim.validate("opts", opts, "table", true)
  -- deepcopy so the merge never shares (and later mutates) the defaults' nested tables
  local cfg = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  validate(cfg)
  M.options = cfg
  return cfg
end

return M
