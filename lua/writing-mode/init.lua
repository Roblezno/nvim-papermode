-- nvim-writing-mode: makes a buffer comfortable for writing prose (papers, reports, notes) without
-- changing how code buffers behave.
-- HELP: :help lua-plugin

local M = {}

--- Configure the plugin. Safe to call more than once.
---@param opts? writing-mode.Opts
function M.setup(opts)
  require("writing-mode.config").setup(opts)
  require("writing-mode.mode").setup()
  require("writing-mode.command").setup()
  require("writing-mode.keymaps").setup()
end

--- Turn writing mode on, in every window that shows the buffer
---@param buf? integer Current buffer by default
function M.enable(buf)
  require("writing-mode.mode").enable(buf)
end

--- Turn writing mode off and give its windows their previous options back
---@param buf? integer Current buffer by default
function M.disable(buf)
  require("writing-mode.mode").disable(buf)
end

--- Turn writing mode on or off
---@param buf? integer Current buffer by default
function M.toggle(buf)
  require("writing-mode.mode").toggle(buf)
end

--- Wrap the prose of a buffer to the configured width. Works with writing mode off too
---@param opts? { buf?: integer, first?: integer, last?: integer } Current buffer and all its lines by default. With a
--- range (1-based, last line included), only the paragraphs in it
---@return boolean ok
---@return string? message Why it couldn't be done
function M.format(opts)
  vim.validate("opts", opts, "table", true)
  opts = opts or {}
  vim.validate("buf", opts.buf, "number", true)
  vim.validate("first", opts.first, "number", true)
  vim.validate("last", opts.last, "number", true)
  local buf = opts.buf
  if buf == nil or buf == 0 then
    buf = vim.api.nvim_get_current_buf()
  end
  return require("writing-mode.format").format(buf, opts.first, opts.last)
end

--- Replace the last typo before the cursor, in its paragraph, with the first suggestion. The cursor stays in place, so it
--- can be mapped in insert mode
---@return boolean ok
---@return string? message Why it couldn't be done
function M.fix_last()
  return require("writing-mode.corrections").fix_last()
end

--- Open a menu to correct the marked word under the cursor or, if there is none, the last one before it in its paragraph.
--- It has the suggestions, and the word lists where the word can be added
---@return boolean ok Whether there was something to correct
---@return string? message Why there wasn't
function M.correct()
  return require("writing-mode.corrections").correct()
end

--- Whether completion should stay out of the way now: writing mode is on and the cursor of the current window is in prose.
--- For options that blink_opts() doesn't set, and for other completion plugins
---@return boolean
function M.is_quiet()
  return require("writing-mode.completion").is_quiet()
end

--- blink.cmp options that only open its menu in prose when it is asked for, to deep-merge into
--- require("blink.cmp").setup()
---@return table
function M.blink_opts()
  return require("writing-mode.completion").blink_opts()
end

return M
