-- The live output of a document: Quarto makes the real HTML or PDF and serves it to the browser, and makes it again each
-- time the document is saved. It doesn't need writing mode
-- HELP: :help vim.system(), :help vim.ui.open(), :help vim.ui.select()

local config = require("papermode.config")
local markdown = require("papermode.markdown")
local progress = require("papermode.progress")
local quarto = require("papermode.quarto")

local M = {}

local is_windows = vim.fn.has("win32") == 1

---@class papermode.Preview
---@field file string
---@field to? string The output format; nil while Quarto is asked which ones the document declares
---@field process? vim.SystemObj nil until then too
---@field output string[] What Quarto has printed, in pieces
---@field recent string What it has printed since the last render that ended
---@field timer? uv.uv_timer_t Waits for the rest of an error
---@field address? string Where the browser finds it; nil until the first render ends
---@field saved_early? boolean The document has been saved during the first render
---@field stopped? boolean By this module, so its end is not an error

---@type table<integer, papermode.Preview>
local previews = {}

-- Output formats that the user has chosen, by file. They last until Neovim closes
---@type table<string, string>
local chosen = {}

-- What Quarto has printed for each document the last time, by file. It is kept after the output stops, because a failed
-- first render stops it
---@type table<string, string[]>
local logs = {}

-- Quarto doesn't say when a failed render ends: it has, when nothing more is printed in this time, in milliseconds
local error_pause = 400

-- Longest reason in a notification, in characters. The log has all of it
local max_reason = 200

-- Always in the menu, after the ones that the document declares
local common_formats = { "html", "pdf", "typst" }

-- A menu is waiting for Quarto, so asking for it again doesn't open two
local menu_pending = false

---@param message string
---@param level integer
local function notify(message, level)
  vim.notify("Papermode: " .. message, level)
end

---@param preview papermode.Preview
---@return string
local function name(preview)
  return vim.fs.basename(preview.file)
end

--- The name of its loading bar
---@param buf integer
---@return string
local function bar(buf)
  return "preview." .. buf
end

--- Goes in the messages of the bar, because another message at the same time would make Neovim ask to press ENTER
---@param buf integer
---@return string
local function unsaved_note(buf)
  return vim.bo[buf].modified and ", without the unsaved changes" or ""
end

--- Why the last render has failed, to show it to the user
---@param preview papermode.Preview
---@return string
local function reason_of(preview)
  local reason = quarto.find_error(preview.recent)
  if not reason then
    return "see :Papermode preview log"
  end
  -- Paths as they are seen from the document
  reason = reason:gsub(vim.pesc(vim.fs.dirname(preview.file) .. "/"), "")
  if vim.fn.strchars(reason) > max_reason then
    reason = vim.fn.strcharpart(reason, 0, max_reason) .. "…"
  end
  return reason
end

---@param preview papermode.Preview
local function open(preview)
  local _, err = vim.ui.open(preview.address)
  if err then
    notify(("can't open the browser (%s). The address is %s"):format(err, preview.address), vim.log.levels.ERROR)
  end
end

---@param preview papermode.Preview
local function stop(preview)
  preview.stopped = true
  if preview.timer then
    preview.timer:stop()
  end
  if not preview.process then
    return
  elseif is_windows then
    preview.process:kill("sigterm")
  else
    -- The whole group: `quarto` is a script, and the server that it starts would go on without it
    vim.uv.kill(-preview.process.pid, "sigterm")
  end
end

--- The first render has ended
---@param buf integer
---@param preview papermode.Preview
local function on_ready(buf, preview)
  if preview.stopped then
    return
  end
  progress.finish(bar(buf), "success", ("%s is ready (%s)%s"):format(name(preview), preview.to, unsaved_note(buf)))
  open(preview)
  if preview.saved_early then
    -- Quarto only starts to follow the file now
    local message = "%s was saved during its first render. Save it again to see the last changes"
    notify(message:format(name(preview)), vim.log.levels.WARN)
  end
end

--- A render after the first one has failed. Quarto goes on, and the browser keeps the last good output
---@param preview papermode.Preview
local function on_failed_update(preview)
  if preview.stopped or not quarto.has_error(preview.recent) then
    return
  end
  local message = "can't update the live output of %s: %s"
  notify(message:format(name(preview), reason_of(preview)), vim.log.levels.ERROR)
  preview.recent = ""
end

---@param buf integer
---@param preview papermode.Preview
local function on_exit(buf, preview)
  if preview.timer then
    preview.timer:close()
    preview.timer = nil
  end
  if previews[buf] == preview then
    previews[buf] = nil
  end
  if preview.stopped then
    return
  elseif preview.address then
    -- Quarto does it when another document of the same website is opened
    notify(("Quarto has stopped the live output of %s"):format(name(preview)), vim.log.levels.WARN)
  else
    local reason = reason_of(preview)
    if reason:find("^Unknown format") then
      -- Probably mistyped, so the next time it isn't tried again
      chosen[preview.file] = nil
    end
    local message = ("Quarto can't render %s as %s: %s"):format(name(preview), preview.to, reason)
    -- In the place of the bar, so there is only one message
    progress.finish(bar(buf), "failed", message)
  end
end

--- Stop the outputs when their documents are gone, and note what Quarto can't see
local function create_autocommands()
  local group = vim.api.nvim_create_augroup("papermode.preview", { clear = true })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    desc = "Stop the live output of deleted buffers",
    callback = function(args)
      M.stop(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufFilePost", {
    group = group,
    desc = "Stop the live output of a buffer that changes to another file",
    callback = function(args)
      local preview = previews[args.buf]
      if preview and vim.api.nvim_buf_get_name(args.buf) ~= preview.file then
        M.stop(args.buf)
        local message = "the live output of %s has stopped, because the buffer is another file now"
        notify(message:format(name(preview)), vim.log.levels.WARN)
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    desc = "Note the changes that the first render can miss",
    callback = function(args)
      local preview = previews[args.buf]
      if preview and preview.process and not preview.address then
        preview.saved_early = true
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    desc = "Stop every live output",
    callback = function()
      for buf in pairs(previews) do
        M.stop(buf)
      end
    end,
  })
end

--- Run Quarto for a document whose output format is already known
---@param buf integer
---@param preview papermode.Preview
local function run(buf, preview)
  ---@param data? string
  local function on_output(_, data)
    if not data then
      return
    end
    table.insert(preview.output, data)
    if not preview.address then
      preview.address = quarto.find_address(quarto.clean(table.concat(preview.output)))
      if preview.address then
        vim.schedule(function()
          on_ready(buf, preview)
        end)
      end
    end
    local _, recent = quarto.skip_finished(quarto.clean(preview.recent .. data))
    preview.recent = recent
    -- When the first render fails Quarto ends, and on_exit() tells the user
    if not preview.timer or not preview.address then
      return
    elseif quarto.has_error(recent) then
      preview.timer:start(
        error_pause,
        0,
        vim.schedule_wrap(function()
          on_failed_update(preview)
        end)
      )
    else
      preview.timer:stop()
    end
  end

  local command = { quarto.program, "preview", preview.file, "--to", preview.to, "--no-browser" }
  local ok, process = pcall(vim.system, command, {
    -- In its own group of processes, to be able to stop all of them
    detach = not is_windows,
    stdout = on_output,
    stderr = on_output,
  }, function()
    vim.schedule(function()
      on_exit(buf, preview)
    end)
  end)
  if ok then
    preview.process = process
    preview.timer = vim.uv.new_timer()
  else
    previews[buf] = nil
    progress.finish(bar(buf), "failed", ("can't start Quarto: %s"):format(process))
  end
end

--- Why a buffer can't have a live output, or nil when it can
---@param buf integer
---@return string?
local function find_obstacle(buf)
  if not vim.api.nvim_buf_is_loaded(buf) then
    return "the document is not open any more"
  elseif not markdown.is_markdown(buf) then
    return "the live output is only for Quarto and Markdown documents"
  elseif vim.bo[buf].buftype ~= "" or not vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf)) then
    return "the document has no file yet, save it first"
  elseif vim.fn.executable(quarto.program) == 0 then
    return "the live output needs Quarto, which is not installed or not in the PATH"
  end
end

--- Open the live output of a document in the browser, or its address again if it is already running
---@param buf integer
---@param to? string Output format, remembered for this document. By default, the one that is running, the one chosen
--- before, the first one that the document declares, or the one in the options
---@return boolean ok
---@return string? message Why it couldn't be done
function M.start(buf, to)
  local obstacle = find_obstacle(buf)
  if obstacle then
    return false, obstacle
  elseif to and not to:find("^%w[%w_+-]*$") then
    return false, ("%q is not an output format"):format(to)
  end

  local file = vim.api.nvim_buf_get_name(buf)
  local running = previews[buf]
  if to then
    chosen[file] = to
  end
  if running and (not to or to == running.to) then
    if running.address then
      open(running)
      if vim.bo[buf].modified then
        notify("the document has unsaved changes, the live output shows the last saved version", vim.log.levels.WARN)
      end
    else
      notify(("%s is still being rendered"):format(name(running)), vim.log.levels.INFO)
    end
    return true
  end

  M.stop(buf)
  local preview = { file = file, to = chosen[file], output = {}, recent = "" } ---@type papermode.Preview
  previews[buf] = preview
  logs[file] = preview.output
  progress.start(bar(buf), ("Rendering %s%s"):format(name(preview), unsaved_note(buf)))
  create_autocommands()
  if preview.to then
    run(buf, preview)
    return true
  end
  quarto.declared_formats(file, function(declared)
    -- It can be stopped while Quarto answers
    if not preview.stopped then
      preview.to = declared[1] or config.options.default_output
      run(buf, preview)
    end
  end)
  return true
end

--- Choose the output format in a menu, and open the live output in it
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.choose_output(buf)
  local obstacle = find_obstacle(buf)
  if obstacle then
    return false, obstacle
  elseif menu_pending then
    return true
  end
  menu_pending = true
  local file = vim.api.nvim_buf_get_name(buf)
  quarto.declared_formats(file, function(declared)
    menu_pending = false
    if not vim.api.nvim_buf_is_loaded(buf) or vim.api.nvim_buf_get_name(buf) ~= file then
      return
    end
    local formats = vim.list_slice(declared)
    for _, format in ipairs(common_formats) do
      if not vim.list_contains(formats, format) then
        table.insert(formats, format)
      end
    end
    local running = previews[buf]
    local current = running and running.to or chosen[file] or declared[1] or config.options.default_output
    vim.ui.select(formats, {
      prompt = ("Output format (now %s):"):format(current),
      kind = "papermode.output",
    }, function(to)
      if not to then
        return
      end
      -- The document can be closed while the menu is open
      local ok, message = M.start(buf, to)
      if not ok then
        notify(message or "", vim.log.levels.ERROR)
      end
    end)
  end)
  return true
end

--- The live outputs that are open or being rendered, for the health check
---@return papermode.Preview[]
function M.running()
  return vim.tbl_values(previews)
end

--- Stop the live output of a document
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.stop(buf)
  local preview = previews[buf]
  if not preview then
    return false, "this document has no live output"
  end
  previews[buf] = nil
  stop(preview)
  progress.finish(bar(buf), "cancel", ("%s: stopped"):format(name(preview)))
  return true
end

--- Open a window with everything that Quarto has printed for a document the last time
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.open_log(buf)
  local file = vim.api.nvim_buf_get_name(buf)
  local log = logs[file]
  if not log or #log == 0 then
    return false, "this document has had no live output yet"
  end
  local lines = vim.split(vim.trim(quarto.clean(table.concat(log))), "\n", { plain = true })
  local scratch = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, lines)
  vim.bo[scratch].modifiable = false
  vim.bo[scratch].bufhidden = "wipe"
  vim.keymap.set("n", "q", "<Cmd>close<CR>", { buffer = scratch, desc = "Close the log" })
  local win = vim.api.nvim_open_win(scratch, true, { split = "below", win = 0 })
  -- What has just happened is at the end. After an error, Quarto adds a trace of its own code that says nothing about the
  -- document, so the error goes to the top of the window
  local error_line = quarto.find_error_line(lines)
  vim.api.nvim_win_set_cursor(win, { error_line or #lines, 0 })
  if error_line then
    vim.cmd.normal({ "zt", bang = true })
  end
  return true
end

return M
