-- Shows that something is loading: with a moving bar in a notification of snacks.nvim, if the user has it, or with one of
-- Neovim's progress messages. Several can be shown at once. LTeX+ and Quarto don't say how much is left, so there is no
-- percentage, only the seconds
-- HELP: :help progress-message, :help snacks-notifier

local M = {}

local bar_width, block_width = 28, 8

---@class papermode.Progress
---@field in_snacks boolean Where it is shown
---@field id? integer|string The one of Neovim's message

-- What is loading, by the name that its module gives it
local current = {} ---@type table<string, papermode.Progress>

--- Whether snacks.nvim shows the notifications. Not with require(), which would load a plugin that the user loads later
---@return boolean
function M.has_snacks()
  return vim.tbl_get(package.loaded, "snacks", "config", "notifier", "enabled") == true
end

--- A block that goes from one side to the other and back
---@param elapsed number In seconds
---@return string
local function bar(elapsed)
  local room = bar_width - block_width
  local step = math.floor(elapsed * 20) % (2 * room)
  local left = step <= room and step or 2 * room - step
  return ("░"):rep(left) .. ("█"):rep(block_width) .. ("░"):rep(room - left)
end

---@param name string
---@return string
local function snacks_id(name)
  return "papermode.progress." .. name
end

---@param name string
---@param text string
---@param level "info"|"error"
---@param opts table
local function notify(name, text, level, opts)
  opts = vim.tbl_extend("force", { id = snacks_id(name), title = "Papermode", history = false }, opts)
  require("snacks").notifier.notify(text, level, opts)
end

---@param status "running"|"success"|"failed"|"cancel"
---@param text string
---@param id? integer|string
---@return integer|string
local function echo(status, text, id)
  local opts = { id = id, kind = "progress", source = "papermode", status = status, title = "Papermode" }
  -- An error can be read again later, with :messages
  local is_error = status == "failed"
  return vim.api.nvim_echo({ { text, is_error and "ErrorMsg" or nil } }, is_error, opts)
end

--- The text and the details that fit in the line of messages. With more, Neovim would ask to press ENTER
---@param text string
---@param details string[]
---@return string
local function fit(text, details)
  for _, detail in ipairs(details) do
    local longer = text .. ". " .. detail
    if vim.api.nvim_strwidth("Papermode: " .. longer) > vim.v.echospace then
      break
    end
    text = longer
  end
  return text
end

--- Show that something is loading, until finish() is called
---@param name string Such as "grammar". If it was already loading, the new text takes the place of the previous one
---@param text string
---@param details? string[] Shown after the text if there is room, so the most important one goes first
function M.start(name, text, details)
  details = details or {}
  local progress = current[name] or { in_snacks = M.has_snacks() }
  current[name] = progress
  if progress.in_snacks then
    local started = vim.uv.hrtime()
    text = table.concat({ text, unpack(details) }, "\n")
    notify(name, text, "info", {
      timeout = false,
      -- snacks.nvim calls it each time it draws the notification, which is what moves the bar
      opts = function(notification)
        local elapsed = (vim.uv.hrtime() - started) / 1e9
        notification.msg = ("%s\n%s %3d s"):format(text, bar(elapsed), math.floor(elapsed))
      end,
    })
  else
    progress.id = echo("running", fit(text, details), progress.id)
  end

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("papermode.progress", { clear = true }),
    desc = "Take the progress bars away from the terminal",
    callback = function()
      for _, loading in ipairs(vim.tbl_keys(current)) do
        M.finish(loading, "cancel", "Stopped")
      end
    end,
  })
end

--- End what start() shows, if there is something
---@param name string
---@param status "success"|"failed"|"cancel"
---@param text string
function M.finish(name, status, text)
  local ended = current[name]
  if not ended then
    return
  end
  current[name] = nil
  if not ended.in_snacks then
    echo(status, text, ended.id)
  elseif status == "cancel" then
    -- The user has just stopped it, so there is nothing to tell
    require("snacks").notifier.hide(snacks_id(name))
  elseif status == "failed" then
    -- The user's own timeout, and a place in the history, because an error takes longer to read
    notify(name, text, "error", { history = true })
  else
    notify(name, text, "info", { timeout = 2000 })
  end
end

return M
