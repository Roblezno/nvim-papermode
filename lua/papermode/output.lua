-- What the live outputs of Quarto and LaTeX have in common: running their programs, and telling the user about them
-- HELP: :help vim.system(), :help nvim_open_win()

local M = {}

local is_windows = vim.fn.has("win32") == 1

-- Longest reason in a notification, in characters. The log has all of it
local max_reason = 200

---@param message string
---@param level integer
function M.notify(message, level)
  vim.notify("Papermode: " .. message, level)
end

--- Goes in the messages of the loading bar, because another message at the same time would make Neovim ask to press ENTER
---@param buf integer
---@return string
function M.unsaved_note(buf)
  local is_modified = vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified
  return is_modified and ", without the unsaved changes" or ""
end

function M.warn_unsaved(buf)
  if vim.bo[buf].modified then
    M.notify("the document has unsaved changes, the live output shows the last saved version", vim.log.levels.WARN)
  end
end

--- The reason of an error as it is shown to the user
---@param reason? string
---@param folder string The one of the document: paths are shown as they are seen from there
---@return string
function M.shorten(reason, folder)
  if not reason then
    return "see :Papermode preview log"
  end
  reason = reason:gsub(vim.pesc(folder .. "/"), "")
  if vim.fn.strchars(reason) > max_reason then
    reason = vim.fn.strcharpart(reason, 0, max_reason) .. "…"
  end
  return reason
end

--- Start a program in its own group of processes, to be able to stop also the ones that it starts
---@param command string[]
---@param opts vim.SystemOpts
---@param on_exit fun(result: vim.SystemCompleted)
---@return vim.SystemObj? process
---@return string? message Why it couldn't be started
function M.spawn(command, opts, on_exit)
  opts.detach = not is_windows
  local ok, process = pcall(vim.system, command, opts, vim.schedule_wrap(on_exit))
  if ok then
    return process
  end
  return nil, tostring(process)
end

---@param process vim.SystemObj
function M.kill(process)
  if is_windows then
    process:kill("sigterm")
  else
    vim.uv.kill(-process.pid, "sigterm")
  end
end

--- Open a window with a log
---@param lines string[]
---@param error_line? integer The one to start at. By default the last one, with what has just happened
function M.open_log(lines, error_line)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"
  vim.keymap.set("n", "q", "<Cmd>close<CR>", { buffer = buf, desc = "Close the log" })
  local win = vim.api.nvim_open_win(buf, true, { split = "below", win = 0 })
  vim.api.nvim_win_set_cursor(win, { error_line or #lines, 0 })
  if error_line then
    vim.cmd.normal({ "zt", bang = true })
  end
end

return M
