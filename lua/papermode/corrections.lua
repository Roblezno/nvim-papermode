-- Corrects typos with the suggestions of Neovim's spell checker
-- HELP: :help spellbadword(), :help spellsuggest(), :help 'spellsuggest', :help undo-break, :help vim.ui.select()

local format = require("papermode.format")
local ignore = require("papermode.ignore")
local mode = require("papermode.mode")
local spelling = require("papermode.spelling")
local wordlists = require("papermode.wordlists")

local M = {}

-- Follows the word of an open menu, in case the text around it changes meanwhile
local namespace = vim.api.nvim_create_namespace("papermode.corrections")

-- Suggestions in the menu. The right one is rarely further down
local max_suggestions = 10

---@class papermode.Typo
---@field text string
---@field kind string What is wrong with it: "bad", "caps", "rare" or "local"
---@field row integer 1-based line
---@field from integer Byte where it starts, 0-based
---@field to integer Byte after its end

--- The words of a line that Neovim marks, in order. It moves the cursor of the current window
---@param row integer 1-based
---@return papermode.Typo[]
local function find_in_line(row)
  local size = #vim.fn.getline(row)
  local typos = {}
  local col = 0
  while col < size do
    vim.api.nvim_win_set_cursor(0, { row, col })
    -- Without arguments it looks from the cursor on, and skips the ignored spans. With a text it would not know them
    local text, kind = unpack(vim.fn.spellbadword())
    if text == "" then
      break
    end
    local from = vim.api.nvim_win_get_cursor(0)[2]
    col = from + #text
    table.insert(typos, { text = text, kind = kind, row = row, from = from, to = col })
  end
  return typos
end

--- The closest marked word that starts before the cursor, in its paragraph
---@param buf integer The current buffer
---@param only_bad boolean Leave out the words that are well spelled, such as the ones without their capital
---@return papermode.Typo?
local function find_last(buf, only_bad)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- In insert mode the cursor is between two characters; in normal mode it is on one, which counts too
  local limit = vim.api.nvim_get_mode().mode:find("^[iR]") and col or col + 1
  local view = vim.fn.winsaveview()
  local found ---@type papermode.Typo?
  for i = row, format.paragraph_start(buf, row), -1 do
    for _, typo in ipairs(find_in_line(i)) do
      if (typo.kind == "bad" or not only_bad) and (i < row or typo.from < limit) then
        found = typo
      end
    end
    if found then
      break
    end
  end
  vim.fn.winrestview(view)
  return found
end

--- The best replacement for a typo, when there is no menu to choose from
---@param text string
---@return string?
local function first_suggestion(text)
  -- By default Neovim also ranks by sound, which puts "freest" before "first" for "frist". "fast" only counts the changed
  -- letters, and is right more often for slips of the keyboard. Any other value is a choice of the user
  if vim.o.spellsuggest ~= vim.api.nvim_get_option_info2("spellsuggest", {}).default then
    return vim.fn.spellsuggest(text, 1)[1]
  end
  vim.cmd("noautocmd set spellsuggest=fast")
  local ok, suggestions = pcall(vim.fn.spellsuggest, text, 1)
  vim.cmd("noautocmd set spellsuggest&")
  return ok and suggestions[1] or nil
end

--- Replace a typo. The cursor stays where it was in the text
---@param buf integer
---@param typo papermode.Typo
---@param text string
local function replace(buf, typo, text)
  -- Setting the option, even to the same value, starts a new undo step. Before and after, so that undoing the correction
  -- keeps what was typed around it
  local bo = vim.bo[buf]
  bo.undolevels = bo.undolevels
  vim.api.nvim_buf_set_text(buf, typo.row - 1, typo.from, typo.row - 1, typo.to, { text })
  bo.undolevels = bo.undolevels
end

--- Whether Neovim has a dictionary to check the current buffer with
---@return boolean
local function can_check()
  local view = vim.fn.winsaveview()
  local ok = pcall(vim.fn.spellbadword)
  vim.fn.winrestview(view)
  return ok
end

--- The typo to correct in the current buffer
---@param only_bad boolean
---@return papermode.Typo?
---@return string? message Why there is none
local function target(only_bad)
  local buf = vim.api.nvim_get_current_buf()
  if not mode.is_active(buf) then
    return nil, "turn writing mode on before correcting typos"
  elseif not vim.bo[buf].modifiable then
    return nil, "the buffer is not modifiable"
  elseif not can_check() then
    return nil, ("there is no dictionary for the language %q. See :help spell-load"):format(spelling.lang(buf))
  end
  -- They are updated a moment after typing, and a citation just written would be taken for a typo
  ignore.refresh(buf)
  local typo = find_last(buf, only_bad)
  if not typo then
    return nil, "there are no typos before the cursor in this paragraph"
  end
  return typo
end

--- Replace the last typo before the cursor, in its paragraph, with the first suggestion
---@return boolean ok
---@return string? message Why it couldn't be done
function M.fix_last()
  -- Missing capitals are left out: after an abbreviation such as "et al." a small letter is often right
  local typo, message = target(true)
  if not typo then
    return false, message
  end
  local suggestion = first_suggestion(typo.text)
  if not suggestion then
    return false, ("there are no suggestions for %q"):format(typo.text)
  end
  replace(vim.api.nvim_get_current_buf(), typo, suggestion)
  return true
end

---@class papermode.MenuItem
---@field label string
---@field replacement? string Text to put in place of the typo
---@field list? papermode.ListName List where the typo is added

---@param buf integer
---@param typo papermode.Typo
---@return papermode.MenuItem[]
local function menu_items(buf, typo)
  if typo.kind == "caps" then
    -- The word itself is right, so there is nothing else to suggest or to add to a list
    local capital = vim.fn.toupper(vim.fn.strcharpart(typo.text, 0, 1)) .. vim.fn.strcharpart(typo.text, 1)
    return { { label = capital, replacement = capital } }
  end
  local items = {} ---@type papermode.MenuItem[]
  for _, suggestion in ipairs(vim.fn.spellsuggest(typo.text, max_suggestions)) do
    table.insert(items, { label = suggestion, replacement = suggestion })
  end
  for _, name in ipairs({ "personal", "project" }) do
    if wordlists.has(buf, name) then
      table.insert(items, { label = ("Add %q to the %s list"):format(typo.text, name), list = name })
    end
  end
  return items
end

--- Do what was chosen in the menu
---@param buf integer
---@param typo papermode.Typo As it was when the menu opened
---@param mark integer Extmark that follows it
---@param item? papermode.MenuItem nil if the menu was closed without choosing
---@return boolean ok
---@return string? message Why it couldn't be done
local function choose(buf, typo, mark, item)
  -- A menu can stay open while other things happen
  if not vim.api.nvim_buf_is_loaded(buf) then
    return true
  end
  local position = vim.api.nvim_buf_get_extmark_by_id(buf, namespace, mark, { details = true })
  vim.api.nvim_buf_del_extmark(buf, namespace, mark)
  if not item then
    return true
  elseif not mode.is_active(buf) then
    return false, "writing mode was turned off before choosing"
  elseif item.list then
    return wordlists.add(buf, item.list, typo.text)
  end

  local row, from, details = position[1], position[2], position[3] or {}
  local to = details.end_col
  local is_same_line = details.end_row == row
  if not to or not is_same_line or vim.api.nvim_buf_get_text(buf, row, from, row, to, {})[1] ~= typo.text then
    return false, ("%q changed before choosing"):format(typo.text)
  elseif not vim.bo[buf].modifiable then
    return false, "the buffer is not modifiable"
  end
  replace(buf, { text = typo.text, kind = typo.kind, row = row + 1, from = from, to = to }, item.replacement)
  return true
end

--- Choose how to correct the marked word under the cursor or, if there is none, the last one before it in its paragraph
---@return boolean ok Whether there was something to correct
---@return string? message Why there wasn't
function M.correct()
  local typo, message = target(false)
  if not typo then
    return false, message
  end
  local buf = vim.api.nvim_get_current_buf()
  local items = menu_items(buf, typo)
  if #items == 0 then
    return false, ("there are no suggestions for %q"):format(typo.text)
  end
  local mark = vim.api.nvim_buf_set_extmark(buf, namespace, typo.row - 1, typo.from, {
    end_row = typo.row - 1,
    end_col = typo.to,
  })
  vim.ui.select(items, {
    prompt = ("Correct %q:"):format(typo.text),
    kind = "papermode.correction",
    format_item = function(item)
      return item.label
    end,
  }, function(item)
    local ok, reason = choose(buf, typo, mark, item)
    if not ok then
      vim.notify("Papermode: " .. reason, vim.log.levels.ERROR)
    end
  end)
  return true
end

return M
