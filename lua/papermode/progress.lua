-- Shows that something is loading: with a moving bar in a notification of snacks.nvim, if the user has it, or with one of
-- Neovim's progress messages. LTeX+ doesn't say how much is left, so there is no percentage, only the seconds
-- HELP: :help progress-message, :help snacks-notifier

local M = {}

local snacks_id = "papermode.progress"
local bar_width, block_width = 28, 8

---@class papermode.Progress
---@field in_snacks boolean Where it is shown
---@field id? integer|string The one of Neovim's message

local current ---@type papermode.Progress?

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

---@param text string
---@param level "info"|"error"
---@param opts table
local function notify(text, level, opts)
  opts = vim.tbl_extend("force", { id = snacks_id, title = "Papermode", history = false }, opts)
  require("snacks").notifier.notify(text, level, opts)
end

---@param status "running"|"success"|"failed"|"cancel"
---@param text string
---@param id? integer|string
---@return integer|string
local function echo(status, text, id)
  local opts = { id = id, kind = "progress", source = "papermode", status = status, title = "Papermode" }
  return vim.api.nvim_echo({ { text } }, false, opts)
end

--- Show that something is loading, until finish() is called. If something else was, it takes its place
---@param text string
function M.start(text)
  current = current or { in_snacks = M.has_snacks() }
  if current.in_snacks then
    local started = vim.uv.hrtime()
    notify(text, "info", {
      timeout = false,
      -- snacks.nvim calls it each time it draws the notification, which is what moves the bar
      opts = function(notification)
        local elapsed = (vim.uv.hrtime() - started) / 1e9
        notification.msg = ("%s\n%s %3d s"):format(text, bar(elapsed), math.floor(elapsed))
      end,
    })
  else
    current.id = echo("running", text, current.id)
  end

  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("papermode.progress", { clear = true }),
    desc = "Take the progress bar away from the terminal",
    callback = function()
      M.finish("cancel", "Stopped")
    end,
  })
end

--- End what start() shows, if there is something
---@param status "success"|"failed"|"cancel"
---@param text string
function M.finish(status, text)
  if not current then
    return
  end
  local ended = current
  current = nil
  if not ended.in_snacks then
    echo(status, text, ended.id)
  elseif status == "cancel" then
    -- The user has just stopped it, so there is nothing to tell
    require("snacks").notifier.hide(snacks_id)
  else
    notify(text, status == "failed" and "error" or "info", { timeout = 2000 })
  end
end

return M
