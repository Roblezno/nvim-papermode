-- Default options, merged with the user's and validated
-- HELP: :help vim.tbl_deep_extend(), :help vim.validate()

local M = {}

-- Key of each action. The ones left out have none
---@class papermode.Keymaps
---@field toggle? string Turn the mode on or off. The only one that also works with the mode off
---@field format? string Wrap the document, or the selection
---@field lang? string Choose the document language
---@field grammar? string Check the grammar, in a language chosen in a menu
---@field fix? string Fix the last typo
---@field correct? string Open the correction menu
---@field add_personal? string Add the word under the cursor to the personal list
---@field add_project? string Add the word under the cursor to the project list
---@field preview? string Open the live output
---@field preview_menu? string Choose the output format of the live output
---@field preview_stop? string Stop the live output

-- How the grammar is checked
---@class papermode.Grammar
---@field start "manual"|"auto" Check a document when the user asks for it, or as soon as the mode is on
---@field keep number Minutes that LTeX+ stays loaded after the last document; 0 stops it at once
---@field check "save"|"edit" When: on opening and saving, or also on every change
---@field memory integer Most memory for the documents in LTeX+, in MB. The whole program takes some 400 MB more

---@class papermode.GrammarOpts
---@field start? "manual"|"auto"
---@field keep? number
---@field check? "save"|"edit"
---@field memory? integer

---@class papermode.Config
---@field width integer Maximum width of the lines of prose, in columns
---@field auto_format boolean Wrap prose while typing, and the edited paragraphs on save
---@field default_lang string|false Language of documents that don't declare one; false keeps 'spelllang'
---@field completion boolean Keep completion and auto-pairs quiet in prose
---@field grammar papermode.Grammar|false Let LTeX+ check the grammar; false turns it off
---@field ignore string[] Extra Lua patterns for text that is not checked
---@field project_spell_dir string|false Folder with the project's word lists and dismissed problems; false turns it off
---@field default_output string Output format of documents that don't declare one, such as "html", "pdf" or "typst"
---@field keymaps papermode.Keymaps Keys to set while the mode is on

-- Same fields, all optional: what the user passes to setup()
---@class papermode.Opts
---@field width? integer
---@field auto_format? boolean
---@field default_lang? string|false
---@field completion? boolean
---@field grammar? papermode.GrammarOpts|boolean
---@field ignore? string[]
---@field project_spell_dir? string|false
---@field default_output? string
---@field keymaps? papermode.Keymaps

---@type papermode.Config
M.defaults = {
  width = 100,
  auto_format = true,
  default_lang = false,
  completion = true,
  grammar = false,
  ignore = {},
  project_spell_dir = ".spell",
  default_output = "html",
  keymaps = {},
}

-- What grammar = true means, and the values that a table leaves out
---@type papermode.Grammar
local grammar_defaults = {
  start = "manual", -- the wrong language takes long to load, so the user confirms it first
  keep = 10,
  check = "save",
  memory = 1024, -- 512 is enough for most languages, but German doesn't fit, and LTeX+ stops answering
}

local actions = {
  "toggle",
  "format",
  "lang",
  "grammar",
  "fix",
  "correct",
  "add_personal",
  "add_project",
  "preview",
  "preview_menu",
  "preview_stop",
}

-- Current options, read by the other modules. Defaults until setup() is called
---@type papermode.Config
M.options = vim.deepcopy(M.defaults)

---@param v any
---@return boolean
local function is_positive_integer(v)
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
    -- This finds some of the broken patterns. The rest only fail with certain texts, and ignore.lua leaves them out then
    if type(pattern) ~= "string" or pattern == "" or not pcall(string.find, "", pattern) then
      return false
    end
  end
  return true
end

---@param keymaps papermode.Keymaps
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

---@param grammar papermode.Grammar|false
local function validate_grammar(grammar)
  if not grammar then
    return
  end
  for name in pairs(grammar) do
    if grammar_defaults[name] == nil then
      error(("grammar: unknown option %q. They are check, keep, memory, start"):format(name), 0)
    end
  end
  vim.validate("grammar.start", grammar.start, function(v)
    return v == "manual" or v == "auto"
  end, '"manual" or "auto"')
  vim.validate("grammar.keep", grammar.keep, function(v)
    return type(v) == "number" and v >= 0 and v < math.huge
  end, "a number of minutes, or 0")
  vim.validate("grammar.check", grammar.check, function(v)
    return v == "save" or v == "edit"
  end, '"save" or "edit"')
  vim.validate("grammar.memory", grammar.memory, is_positive_integer, "a positive whole number of MB")
end

---@param cfg papermode.Config
local function validate(cfg)
  vim.validate("width", cfg.width, is_positive_integer, "a positive whole number")
  vim.validate("auto_format", cfg.auto_format, "boolean")
  vim.validate("default_lang", cfg.default_lang, is_name_or_false, 'a language code such as "es", or false')
  vim.validate("completion", cfg.completion, "boolean")
  vim.validate("ignore", cfg.ignore, is_pattern_list, "a list of valid Lua patterns")
  vim.validate("project_spell_dir", cfg.project_spell_dir, is_name_or_false, "a folder name or false")
  vim.validate("default_output", cfg.default_output, function(v)
    return type(v) == "string" and v:find("^%w[%w_+-]*$") ~= nil
  end, 'an output format such as "html"')
  validate_grammar(cfg.grammar)
  validate_keymaps(cfg.keymaps)
end

--- Merge user options over the defaults, validate them and store them in M.options
---@param opts? papermode.Opts
---@return papermode.Config
function M.setup(opts)
  vim.validate("opts", opts, "table", true)
  for name in pairs(opts or {}) do
    if M.defaults[name] == nil then
      local names = vim.tbl_keys(M.defaults)
      table.sort(names)
      error(("papermode: unknown option %q. They are %s"):format(name, table.concat(names, ", ")), 0)
    end
  end
  -- deepcopy so the merge never shares (and later mutates) the defaults' nested tables
  local cfg = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  vim.validate("grammar", cfg.grammar, { "boolean", "table" })
  if cfg.grammar then
    cfg.grammar = vim.tbl_extend("force", grammar_defaults, cfg.grammar == true and {} or cfg.grammar)
  end
  validate(cfg)
  M.options = cfg
  return cfg
end

return M
