-- The live output of a document: Quarto makes the real HTML or PDF and serves it to the browser, and makes it again each
-- time the document is saved. It doesn't need writing mode
-- HELP: :help vim.system(), :help vim.ui.open(), :help vim.ui.select()

local config = require("papermode.config")
local markdown = require("papermode.markdown")
local quarto = require("papermode.quarto")

local M = {}

local is_windows = vim.fn.has("win32") == 1

---@class papermode.Preview
---@field file string
---@field to? string The output format; nil while Quarto is asked which ones the document declares
---@field process? vim.SystemObj nil until then too
---@field output string[] What Quarto has printed, in pieces
---@field address? string Where the browser finds it; nil until the first render ends
---@field saved_early? boolean The document has been saved during the first render
---@field stopped? boolean By this module, so its end is not an error

---@type table<integer, papermode.Preview>
local previews = {}

-- Output formats that the user has chosen, by file. They last until Neovim closes
---@type table<string, string>
local chosen = {}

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

--- What Quarto has printed, without the colors
---@param preview papermode.Preview
---@return string
local function read_output(preview)
  return (table.concat(preview.output):gsub("\27%[[%d;]*m", ""))
end

-- Quarto has no stable format for its messages, so everything that is read from them is in these two functions

---@param output string
---@return string?
local function find_address(output)
  -- With the space after it, because it can arrive in pieces
  return output:match("Browse at%s+(https?://%S+)%s")
end

---@param output string
---@return string?
local function find_error(output)
  return output:match("ERROR: ([^\r\n]+)")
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
---@param preview papermode.Preview
local function on_ready(preview)
  if preview.stopped then
    return
  end
  open(preview)
  if preview.saved_early then
    -- Quarto only starts to follow the file now
    local message = "%s was saved during its first render. Save it again to see the last changes"
    notify(message:format(name(preview)), vim.log.levels.WARN)
  end
end

---@param buf integer
---@param preview papermode.Preview
local function on_exit(buf, preview)
  if previews[buf] == preview then
    previews[buf] = nil
  end
  if preview.stopped then
    return
  elseif preview.address then
    -- Quarto does it when another document of the same website is opened
    notify(("Quarto has stopped the live output of %s"):format(name(preview)), vim.log.levels.WARN)
  else
    local reason = find_error(read_output(preview)) or "it doesn't say why"
    if reason:find("^Unknown format") then
      -- Probably mistyped, so the next time it isn't tried again
      chosen[preview.file] = nil
    end
    notify(("Quarto can't render %s as %s: %s"):format(name(preview), preview.to, reason), vim.log.levels.ERROR)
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
      preview.address = find_address(read_output(preview))
      if preview.address then
        vim.schedule(function()
          on_ready(preview)
        end)
      end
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
  else
    previews[buf] = nil
    notify(("can't start Quarto: %s"):format(process), vim.log.levels.ERROR)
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
  if vim.bo[buf].modified then
    notify("the document has unsaved changes, the live output shows the last saved version", vim.log.levels.WARN)
  end
  if to then
    chosen[file] = to
  end
  if running and (not to or to == running.to) then
    if running.address then
      open(running)
    else
      notify(("%s is still being rendered"):format(name(running)), vim.log.levels.INFO)
    end
    return true
  end

  M.stop(buf)
  local preview = { file = file, to = chosen[file], output = {} } ---@type papermode.Preview
  previews[buf] = preview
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
  return true
end

return M
