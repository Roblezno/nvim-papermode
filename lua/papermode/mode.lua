-- The writing mode of a buffer: turns it on and off, and sets the window options that mark its typos and keep its lines
-- readable in windows narrower than the text
-- HELP: :help local-options, :help vim.wo

local autoformat = require("papermode.autoformat")
local completion = require("papermode.completion")
local grammar = require("papermode.grammar")
local ignore = require("papermode.ignore")
local keymaps = require("papermode.keymaps")
local spelling = require("papermode.spelling")

local M = {}

-- Set in every window that shows the buffer
local window_options = {
  wrap = true,
  linebreak = true, -- wrap between words, not in the middle of one
  breakindent = true, -- keep the paragraph's indent in the rows of a wrapped line
  breakindentopt = "list:-1", -- in lists, line the wrapped rows up with the item's text ('formatlistpat')
  smoothscroll = true, -- scroll by row: a document that is not formatted can have very long lines
  spell = true, -- in the language that spelling.lua sets
}

---@class papermode.State
---@field active boolean
---@field original? table<string, any> Window options from before the mode; nil until a window shows the buffer
---@field windows table<integer, table<string, any>> The same, of each window that showed the buffer when the mode started
---@field restored table<integer, true> Windows that already have the original options back
---@field unloaded? boolean Its text has been unloaded, by :edit or because the buffer is being deleted

---@type table<integer, papermode.State>
local states = {}

---@param buf? integer
---@return integer
local function resolve(buf)
  vim.validate("buf", buf, "number", true)
  if buf == nil or buf == 0 then
    return vim.api.nvim_get_current_buf()
  end
  return buf
end

---@param win integer
---@return table<string, any>
local function read_options(win)
  local values = {}
  for name in pairs(window_options) do
    values[name] = vim.wo[win][0][name]
  end
  return values
end

-- [0] sets the value for this buffer only: the next buffer opened in the window doesn't get it
---@param win integer
---@param values table<string, any>
local function write_options(win, values)
  for name, value in pairs(values) do
    vim.wo[win][0][name] = value
  end
end

---@param state papermode.State
---@param win integer
local function apply(state, win)
  -- Saved only once: a split copies the mode's options, so they are not the original ones there
  state.original = state.original or read_options(win)
  write_options(win, window_options)
end

---@param state papermode.State
---@param win integer
local function restore(state, win)
  local original = state.windows[win] or state.original
  if original then
    write_options(win, original)
  end
  state.restored[win] = true
end

--- Whether writing mode is on in a buffer
---@param buf? integer Current buffer by default
---@return boolean
function M.is_active(buf)
  local state = states[resolve(buf)]
  return state ~= nil and state.active
end

---@param buf integer
---@param state papermode.State
local function start(buf, state)
  -- Before the windows turn 'spell' on, so Neovim doesn't load the dictionary of the previous language
  spelling.attach(buf, grammar.recheck)
  ignore.attach(buf)

  -- The current window goes first, so its options are the ones saved
  local current = vim.api.nvim_get_current_win()
  if vim.api.nvim_win_get_buf(current) == buf then
    apply(state, current)
  end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if win ~= current then
      state.windows[win] = read_options(win)
      apply(state, win)
    end
  end
  autoformat.attach(buf)
  completion.attach(buf)
  keymaps.attach(buf)
  grammar.attach(buf)
end

---@param buf? integer Current buffer by default
function M.enable(buf)
  buf = resolve(buf)
  if M.is_active(buf) then
    return
  end
  local state = { active = true, restored = {}, windows = {} }
  -- First, because it fails on an invalid buffer. For statuslines
  vim.b[buf].papermode = true
  states[buf] = state
  local ok, err = pcall(start, buf, state)
  if not ok then
    -- All or nothing: undo what was done before the error
    M.disable(buf)
    error(err, 0)
  end
end

---@param buf? integer Current buffer by default
function M.disable(buf)
  buf = resolve(buf)
  local state = states[buf]
  if not (state and state.active) then
    return
  end
  state.active = false
  vim.b[buf].papermode = nil
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    restore(state, win)
  end
  grammar.detach(buf)
  ignore.detach(buf)
  spelling.detach(buf)
  autoformat.detach(buf)
  completion.detach(buf)
  keymaps.detach(buf)
end

---@param buf? integer Current buffer by default
function M.toggle(buf)
  if M.is_active(buf) then
    M.disable(buf)
  else
    M.enable(buf)
  end
end

-- The buffer has just been shown in the current window
---@param buf integer
local function on_shown(buf)
  local state = states[buf]
  if not state then
    return
  end
  state.unloaded = nil
  local win = vim.api.nvim_get_current_win()
  if state.active then
    apply(state, win)
  elseif not state.restored[win] then
    -- Neovim remembers a buffer's window options. A window that was showing another buffer when the mode ended
    -- brings the mode's options back here
    if vim.deep_equal(read_options(win), window_options) then
      restore(state, win)
    end
    state.restored[win] = true
  end
end

-- The first :write of a buffer without a name also triggers BufDelete and BufWipeout, but the buffer goes on with its new
-- name. Only a real delete unloads it first
---@param buf integer
---@return boolean
local function is_deleted(buf)
  local state = states[buf]
  return state ~= nil and (state.unloaded or not vim.api.nvim_buf_is_loaded(buf))
end

--- Follow the buffers in writing mode as they are shown in windows and deleted
function M.setup()
  for buf in pairs(states) do
    if M.is_active(buf) then
      autoformat.update(buf)
      grammar.update(buf)
    end
  end
  grammar.setup()
  local group = vim.api.nvim_create_augroup("papermode.mode", { clear = true })
  vim.api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    desc = "Apply writing mode to new windows",
    callback = function(args)
      on_shown(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufUnload", {
    group = group,
    desc = "Note which buffers are unloaded, to recognize the deleted ones",
    callback = function(args)
      if states[args.buf] then
        states[args.buf].unloaded = true
      end
    end,
  })
  -- :bdelete keeps the buffer number, so without this the mode would still be on after reopening the file
  vim.api.nvim_create_autocmd("BufDelete", {
    group = group,
    desc = "End writing mode in deleted buffers",
    callback = function(args)
      if is_deleted(args.buf) then
        M.disable(args.buf)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    desc = "Forget wiped out buffers",
    callback = function(args)
      if is_deleted(args.buf) then
        -- An unlisted buffer gets here without BufDelete
        M.disable(args.buf)
        states[args.buf] = nil
      end
    end,
  })
end

return M
