-- Keeps prose within the width while writing mode is on: starts a new line when the text passes it, and on save evens out
-- the paragraphs that were edited
-- HELP: :help TextChangedI, :help BufWritePre, :help fo-table

local config = require("papermode.config")
local format = require("papermode.format")

local M = {}

---@class papermode.AutoformatState
---@field baseline string The document when it was last saved or read, or when the mode started
---@field original? { textwidth: integer, formatoptions: string } Options from before the mode

---@type table<integer, papermode.AutoformatState>
local attached = {}

---@param buf integer
---@return string
local function read_text(buf)
  return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n"
end

--- Lines that are different from the baseline. Comparing the text, instead of following each change, leaves out what was
--- undone
---@param buf integer
---@return { [1]: integer, [2]: integer }[]
local function edited_ranges(buf)
  local hunks = vim.text.diff(attached[buf].baseline, read_text(buf), { result_type = "indices" }) --[[@as integer[][] ]]
  local ranges = {}
  for _, hunk in ipairs(hunks) do
    local start, count = hunk[3], hunk[4]
    if count > 0 then
      table.insert(ranges, { start, start + count - 1 })
    elseif start > 0 then
      -- Lines were only deleted, after this one. Its paragraph is uneven when it goes on below
      local around = vim.api.nvim_buf_get_lines(buf, start - 1, start + 1, false)
      if #around == 2 and around[1]:find("%S") and around[2]:find("%S") then
        table.insert(ranges, { start, start + 1 })
      end
    end
  end
  return ranges
end

-- Neovim's own wrapping doesn't know about code cells or formulas, so it is turned off. 'textwidth' stays useful for
-- 'colorcolumn' and gq
---@param buf integer
local function set_options(buf)
  local state = attached[buf]
  if not format.is_supported(buf) then
    return
  end
  local bo = vim.bo[buf]
  state.original = state.original or { textwidth = bo.textwidth, formatoptions = bo.formatoptions }
  bo.textwidth = config.options.width
  bo.formatoptions = bo.formatoptions:gsub("[tca]", "")
end

---@param buf integer
local function on_typed(buf)
  local line = vim.api.nvim_get_current_line()
  -- Bytes first: it is the cheap check, and a line never has more columns than bytes unless it has tabs
  if #line <= config.options.width and not line:find("\t", 1, true) then
    return
  end
  if vim.fn.strdisplaywidth(line) <= config.options.width then
    return
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  -- After a space, wait for the word that comes next
  if not line:sub(col, col):find("%s") then
    format.format_from(buf, row)
  end
end

---@param buf integer
---@return integer
local function create_group(buf)
  return vim.api.nvim_create_augroup("papermode.autoformat." .. buf, { clear = true })
end

--- Start wrapping the prose of a buffer
---@param buf integer
function M.attach(buf)
  if attached[buf] or not config.options.auto_format then
    return
  end
  attached[buf] = { baseline = read_text(buf) }
  set_options(buf)

  local group = create_group(buf)
  vim.api.nvim_create_autocmd("TextChangedI", {
    group = group,
    buffer = buf,
    desc = "Start a new line when the prose passes the width",
    callback = function()
      on_typed(buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePre", {
    group = group,
    buffer = buf,
    desc = "Wrap the edited paragraphs",
    callback = function()
      local ranges = edited_ranges(buf)
      if #ranges > 0 then
        format.format_ranges(buf, ranges)
      end
    end,
  })
  -- What comes from the file was not edited here, such as a co-author's changes after a pull
  vim.api.nvim_create_autocmd({ "BufWritePost", "BufReadPost", "FileChangedShellPost" }, {
    group = group,
    buffer = buf,
    desc = "Remember the text of the file",
    callback = function()
      attached[buf].baseline = read_text(buf)
    end,
  })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    buffer = buf,
    desc = "Set again the options that the filetype plugin changed",
    callback = function()
      set_options(buf)
    end,
  })
end

--- Follow the options, which another setup() can have changed, in a buffer in writing mode
---@param buf integer
function M.update(buf)
  if not config.options.auto_format then
    M.detach(buf)
  elseif attached[buf] then
    set_options(buf)
  else
    M.attach(buf)
  end
end

--- Stop wrapping the prose of a buffer and give it its previous options back
---@param buf integer
function M.detach(buf)
  local state = attached[buf]
  if not state then
    return
  end
  attached[buf] = nil
  vim.api.nvim_del_augroup_by_id(create_group(buf))
  if state.original then
    for name, value in pairs(state.original) do
      vim.bo[buf][name] = value
    end
  end
end

return M
