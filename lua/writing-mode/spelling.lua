-- Checks the spelling in the language of the document while writing mode is on. mode.lua turns 'spell' on, because it
-- belongs to the window; the language belongs to the buffer
-- HELP: :help spell, :help 'spelllang'

local config = require("writing-mode.config")

local M = {}

---@class writing-mode.SpellingState
---@field original string 'spelllang' from before the mode
---@field chosen? string Language set by hand, which wins over the document's until the mode ends
---@field applied? string Last language set here

---@type table<integer, writing-mode.SpellingState>
local attached = {}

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

---@param spelllang string
---@return string[] missing Languages without a dictionary
local function without_dictionary(spelllang)
  return vim.tbl_filter(function(name)
    -- cjk is not a language but a setting, and a name can also be a dictionary file
    if name == "cjk" or name:find("%.spl$") then
      return false
    end
    local file = "spell/" .. name:gsub("_%w%w$", "")
    return #vim.api.nvim_get_runtime_file(file .. ".utf-8.spl", false) == 0
      and #vim.api.nvim_get_runtime_file(file .. ".ascii.spl", false) == 0
  end, vim.split(spelllang, ",", { plain = true, trimempty = true }))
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
    local missing = without_dictionary(spelllang)
    if #missing > 0 then
      local message = "WritingMode: typos are not marked in %s, its dictionary is not installed. See :help spell-load"
      vim.notify(message:format(table.concat(missing, ", ")), vim.log.levels.WARN)
    end
  end)
end

--- Set the language that the document should be checked in now
---@param buf integer
---@param force? boolean Set it even if it is the last one set here
---@return boolean ok
local function refresh(buf, force)
  local state = attached[buf]
  local lang = state.chosen or declared_lang(buf) or config.options.default_lang
  local spelllang = lang and to_spelllang(lang) or state.original
  -- When the document's language is the same, a 'spelllang' that the user has changed meanwhile is kept
  if spelllang == state.applied and not force then
    return true
  end
  -- pcall: Neovim raises an error when the name has characters that are not allowed
  if not pcall(vim.api.nvim_set_option_value, "spelllang", spelllang, { buf = buf }) then
    return false
  end
  state.applied = spelllang
  warn_if_missing(buf, spelllang)
  return true
end

---@param buf integer
---@return integer
local function create_group(buf)
  return vim.api.nvim_create_augroup("writing-mode.spelling." .. buf, { clear = true })
end

--- Start checking a buffer in the language of its document
---@param buf integer
function M.attach(buf)
  if attached[buf] then
    return
  end
  attached[buf] = { original = vim.bo[buf].spelllang }
  if not refresh(buf) then
    vim.notify(
      ("WritingMode: default_lang is not a valid language: %q"):format(config.options.default_lang),
      vim.log.levels.ERROR
    )
  end

  local group = create_group(buf)
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    buffer = buf,
    desc = "Follow the language of the document",
    callback = function()
      refresh(buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufReadPost", {
    group = group,
    buffer = buf,
    desc = "Set again the language, which filetype plugins can change",
    callback = function()
      refresh(buf, true)
    end,
  })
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

--- Give a buffer its previous language back
---@param buf integer
function M.detach(buf)
  local state = attached[buf]
  if not state then
    return
  end
  attached[buf] = nil
  vim.api.nvim_del_augroup_by_id(create_group(buf))
  vim.bo[buf].spelllang = state.original
end

return M
