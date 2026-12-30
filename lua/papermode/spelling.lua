-- Checks the spelling in the language of the document while writing mode is on. mode.lua turns 'spell' on, because it
-- belongs to the window; the language belongs to the buffer
-- HELP: :help spell, :help 'spelllang', :help vim.ui.select()

local autocmd = require("papermode.autocmd")
local config = require("papermode.config")
local wordlists = require("papermode.wordlists")

local M = {}

---@class papermode.SpellingState
---@field original string 'spelllang' from before the mode
---@field chosen? string Language set by hand, which wins over the document's until the mode ends
---@field applied? string Last 'spelllang' set here
---@field code? string The language it comes from, as the user or the document wrote it
---@field origin? "chosen"|"header"|"default_lang" Where that language was found
---@field on_change? fun(buf: integer) Called after the language changes

---@type table<integer, papermode.SpellingState>
local attached = {}

--- The 'spelllang' of a buffer
---@param buf integer
---@return string
function M.lang(buf)
  -- Neovim reads this option from the current window, so vim.bo[buf] can give the value of another buffer
  return vim.api.nvim_buf_call(buf, function()
    return vim.bo.spelllang
  end)
end

--- The language of a document as it was written, such as pt-BR, whose region 'spelllang' doesn't keep. It is 'spelllang'
--- if nobody has chosen one, or if the user has changed the option since then
---@param buf integer
---@return string
function M.code(buf)
  local state = attached[buf]
  local spelllang = M.lang(buf)
  return state and state.code and state.applied == spelllang and state.code or spelllang
end

--- Where the language of M.code() comes from, to tell the user
---@param buf integer
---@return "chosen"|"header"|"default_lang"|"spelllang"
function M.origin(buf)
  local state = attached[buf]
  return state and state.origin and state.applied == M.lang(buf) and state.origin or "spelllang"
end

--- The `lang:` of the YAML header
---@param buf integer
---@return string?
local function declared_lang(buf)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  if not (lines[1] or ""):find("^%-%-%-%s*$") then
    return nil
  end
  local lang ---@type string?
  for i = 2, #lines do
    if lines[i]:find("^%-%-%-%s*$") or lines[i]:find("^%.%.%.%s*$") then
      return lang
    end
    lang = lang or lines[i]:match("^lang:%s+[\"']?([%w_-]+)")
  end
  -- Never closed, so it is not a header
  return nil
end

--- Turn the language codes of documents into names that 'spelllang' knows: es-ES is es, and en-GB is en_gb. Names that
--- are already in Neovim's form, such as de_ch, don't change
---@param lang string One code, or several separated by commas
---@return string
local function to_spelllang(lang)
  local names = {}
  for code in vim.gsplit(lang, ",", { plain = true }) do
    local name = vim.trim(code):lower()
    local language, rest = name:match("^(%a+)%-(.+)$")
    if language then
      -- Only the regions of English: few other dictionaries have them, and Neovim complains about the missing ones
      local region = language == "en" and rest:match("^%a%a$")
      name = region and ("en_" .. region) or language
    end
    table.insert(names, name)
  end
  return table.concat(names, ",")
end

--- The languages of a 'spelllang', without their regions
---@param spelllang string
---@return string[]
local function languages_of(spelllang)
  local languages = {}
  for name in vim.gsplit(spelllang, ",", { plain = true, trimempty = true }) do
    local language = name:gsub("_%w%w$", "")
    -- cjk is not a language but a setting, and a name can also be a dictionary file
    if name ~= "cjk" and not name:find("%.spl$") and not vim.tbl_contains(languages, language) then
      table.insert(languages, language)
    end
  end
  return languages
end

--- The languages that have no dictionary installed
---@param lang string One code, or several separated by commas
---@return string[]
function M.without_dictionary(lang)
  return vim.tbl_filter(function(language)
    return #vim.api.nvim_get_runtime_file("spell/" .. language .. ".utf-8.spl", false) == 0
      and #vim.api.nvim_get_runtime_file("spell/" .. language .. ".ascii.spl", false) == 0
  end, languages_of(to_spelllang(lang)))
end

-- Without a dictionary nothing is marked, which looks the same as a document without typos
---@param buf integer
---@param spelllang string
local function warn_if_missing(buf, spelllang)
  -- Later, because Neovim 0.12 and newer offer to download the dictionary when they first need it
  vim.schedule(function()
    local state = attached[buf]
    if not (state and state.applied == spelllang) then
      return
    end
    local missing = M.without_dictionary(spelllang)
    if #missing > 0 then
      local message = "Papermode: typos are not marked in %s, its dictionary is not installed. See :help spell-load"
      vim.notify(message:format(table.concat(missing, ", ")), vim.log.levels.WARN)
    end
  end)
end

--- Set the language that the document should be checked in now, and its word lists
---@param buf integer
---@param force? boolean Set them even if they are the last ones set here
---@return boolean ok
local function refresh(buf, force)
  local state = attached[buf]
  local declared = not state.chosen and declared_lang(buf) or nil
  local lang = state.chosen or declared or config.options.default_lang
  local spelllang = lang and to_spelllang(lang) or state.original
  -- When the document's language is the same, a 'spelllang' that the user has changed meanwhile is kept
  if spelllang ~= state.applied or force then
    -- pcall: Neovim raises an error when the name has characters that are not allowed
    if not pcall(vim.api.nvim_set_option_value, "spelllang", spelllang, { buf = buf }) then
      return false
    end
    state.applied = spelllang
    warn_if_missing(buf, spelllang)
  end
  wordlists.update(buf, languages_of(spelllang), force)
  state.origin = state.chosen and "chosen" or declared and "header" or lang and "default_lang" or nil
  local code = lang or nil -- default_lang can be false
  if code ~= state.code then
    state.code = code
    if state.on_change then
      state.on_change(buf)
    end
  end
  return true
end

---@param buf integer
---@return integer
local function create_group(buf)
  return vim.api.nvim_create_augroup("papermode.spelling." .. buf, { clear = true })
end

--- Start checking a buffer in the language of its document
---@param buf integer
---@param on_change? fun(buf: integer) Called when the language changes later
function M.attach(buf, on_change)
  if attached[buf] then
    return
  end
  local original = M.lang(buf)
  attached[buf] = { original = original }
  wordlists.attach(buf, languages_of(original))
  if not refresh(buf) then
    vim.notify(
      ("Papermode: default_lang is not a valid language: %q"):format(config.options.default_lang),
      vim.log.levels.ERROR
    )
  end
  attached[buf].on_change = on_change

  local group = create_group(buf)
  -- Coming back to Neovim is when a pull can have changed the word lists
  autocmd.create(
    group,
    { "BufWritePost", "FocusGained" },
    buf,
    "Follow the language of the document and the changes in its word lists",
    function()
      refresh(buf)
    end
  )
  autocmd.create(group, "BufReadPost", buf, "Set again the language, which filetype plugins can change", function()
    refresh(buf, true)
  end)
end

--- Check a buffer in another language, until the mode ends
---@param buf integer
---@param lang string Such as "es" or "en-GB", or several separated by commas
---@return boolean ok
---@return string? message Why it couldn't be done
function M.set_lang(buf, lang)
  local state = attached[buf]
  if not state then
    return false, "turn writing mode on before choosing a language"
  end
  local previous = state.chosen
  state.chosen = lang
  if not refresh(buf, true) then
    state.chosen = previous
    return false, ("%q is not a valid language"):format(lang)
  end
  return true
end

--- Languages with a dictionary, in order
---@return string[]
function M.installed()
  local names = {}
  for _, path in ipairs(vim.api.nvim_get_runtime_file("spell/*.spl", true)) do
    -- Word lists compiled by Neovim end in .add.spl
    local name = vim.fs.basename(path):match("^([^.]+)%.[^.]+%.spl$")
    if name then
      names[name] = true
    end
  end
  names = vim.tbl_keys(names)
  table.sort(names)
  return names
end

--- Choose the language in a menu of the installed ones
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.choose_lang(buf)
  if not attached[buf] then
    return false, "turn writing mode on before choosing a language"
  end
  vim.ui.select(M.installed(), {
    prompt = ("Document language (now %s):"):format(M.lang(buf)),
    kind = "papermode.language",
  }, function(lang)
    if not lang then
      return
    end
    -- The mode can end while the menu is open
    local ok, message = M.set_lang(buf, lang)
    if not ok then
      vim.notify("Papermode: " .. message, vim.log.levels.ERROR)
    end
  end)
  return true
end

--- Give a buffer its previous language and word lists back
---@param buf integer
function M.detach(buf)
  local state = attached[buf]
  if not state then
    return
  end
  attached[buf] = nil
  vim.api.nvim_del_augroup_by_id(create_group(buf))
  vim.bo[buf].spelllang = state.original
  wordlists.detach(buf)
end

return M
