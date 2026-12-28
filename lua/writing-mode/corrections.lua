-- Corrects typos with the suggestions of Neovim's spell checker
-- HELP: :help spellbadword(), :help spellsuggest(), :help 'spellsuggest', :help undo-break

local format = require("writing-mode.format")
local ignore = require("writing-mode.ignore")
local mode = require("writing-mode.mode")

local M = {}

---@class writing-mode.Typo
---@field text string
---@field kind string What is wrong with it: "bad", "caps", "rare" or "local"
---@field row integer 1-based line
---@field from integer Byte where it starts, 0-based
---@field to integer Byte after its end

--- The words of a line that Neovim marks, in order. It moves the cursor of the current window
---@param row integer 1-based
---@return writing-mode.Typo[]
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

--- The closest misspelled word that starts before the cursor, in its paragraph
---@param buf integer The current buffer
---@return writing-mode.Typo?
local function find_last(buf)
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- In insert mode the cursor is between two characters; in normal mode it is on one, which counts too
  local limit = vim.api.nvim_get_mode().mode:find("^[iR]") and col or col + 1
  local view = vim.fn.winsaveview()
  local found ---@type writing-mode.Typo?
  for i = row, format.paragraph_start(buf, row), -1 do
    for _, typo in ipairs(find_in_line(i)) do
      -- Missing capitals are left out: after an abbreviation such as "et al." they are often right
      if typo.kind == "bad" and (i < row or typo.from < limit) then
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
---@param typo writing-mode.Typo
---@param text string
local function replace(buf, typo, text)
  -- Setting the option, even to the same value, starts a new undo step. Before and after, so that undoing the correction
  -- keeps what was typed around it
  local bo = vim.bo[buf]
  bo.undolevels = bo.undolevels
  vim.api.nvim_buf_set_text(buf, typo.row - 1, typo.from, typo.row - 1, typo.to, { text })
  bo.undolevels = bo.undolevels
end

--- Replace the last typo before the cursor, in its paragraph, with the first suggestion
---@return boolean ok
---@return string? message Why it couldn't be done
function M.fix_last()
  local buf = vim.api.nvim_get_current_buf()
  if not mode.is_active(buf) then
    return false, "turn writing mode on before correcting typos"
  elseif not vim.bo[buf].modifiable then
    return false, "the buffer is not modifiable"
  end
  -- They are updated a moment after typing, and a citation just written would be taken for a typo
  ignore.refresh(buf)
  local typo = find_last(buf)
  if not typo then
    return false, "there are no typos before the cursor in this paragraph"
  end
  local suggestion = first_suggestion(typo.text)
  if not suggestion then
    return false, ("there are no suggestions for %q"):format(typo.text)
  end
  replace(buf, typo, suggestion)
  return true
end

return M
