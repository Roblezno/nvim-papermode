-- The live output of LaTeX documents: latexmk makes the PDF each time one of their files is saved, and the system's PDF
-- viewer shows it. A document can have several files: its main one and its chapters
-- HELP: :help vim.system(), :help vim.ui.open()

local output = require("papermode.output")
local progress = require("papermode.progress")

local M = {}

M.program = "latexmk"

-- What latexmk calls the engines that a document can ask for, as in `% !TEX program = lualatex`
local engines = { pdflatex = "-pdf", lualatex = "-pdflua", xelatex = "-pdfxe" }

-- Lines at the start of a file where those comments are looked for
local comment_lines = 20

---@class papermode.LatexOutput
---@field main string The main file
---@field buf integer The one that it was asked from
---@field process? vim.SystemObj The compilation that is running, if there is one
---@field is_outdated? boolean A file has been saved during the compilation, so another one is needed
---@field is_open? boolean The PDF has been opened
---@field is_stopped? boolean

-- By main file
---@type table<string, papermode.LatexOutput>
local outputs = {}

-- What latexmk has printed for each document the last time, by main file
---@type table<string, string>
local logs = {}

--- The version of latexmk, or nil if it doesn't answer
---@return string?
function M.version()
  local ok, result = pcall(function()
    return vim.system({ M.program, "--version" }, { text = true }):wait(5000)
  end)
  return ok and result.code == 0 and result.stdout:match("Version (%S+)") or nil
end

--- Whether a buffer holds a LaTeX document
---@param buf integer
---@return boolean
function M.is_latex(buf)
  return vim.tbl_contains({ "tex", "plaintex", "latex" }, vim.bo[buf].filetype)
end

---@param path string
---@return string
local function resolve(path)
  return vim.fs.normalize(vim.uv.fs_realpath(path) or vim.fs.abspath(path))
end

--- The value of a comment that LaTeX editors share, such as `% !TEX root = main.tex`
---@param lines string[]
---@param key string
---@return string?
local function find_comment(lines, key)
  for i = 1, math.min(#lines, comment_lines) do
    local name, value = lines[i]:match("^%s*%%+%s*![Tt][Ee][Xx]%s+([%w-]+)%s*=%s*(.-)%s*$")
    -- TeXShop's names for the same start with TS-
    if name and name:lower():gsub("^ts%-", "") == key and value ~= "" then
      return value
    end
  end
end

--- The folder for the auxiliary files of a document, which stay out of the user's one
---@param main string
---@return string
local function aux_folder(main)
  -- The hash tells apart the documents with the same name. latexmk doesn't take some characters in this path
  local name = vim.fs.basename(main):gsub("%.%w+$", ""):gsub("[^%w_-]", "_")
  local folder = ("%s-%s"):format(name, vim.fn.sha256(main):sub(1, 10))
  return vim.fs.joinpath(vim.fn.stdpath("cache"), "papermode", "latex", folder)
end

--- The name of the main file, without folder and extension, as LaTeX gives it to the files that it makes
---@param main string
---@return string
local function job_name(main)
  return (vim.fs.basename(main):gsub("%.%w+$", ""))
end

---@param path string
---@return string
local function read_file(path)
  local file = io.open(path, "rb")
  local text = file and file:read("*a") or ""
  if file then
    file:close()
  end
  return text
end

--- Whether a document used a file the last time that it was compiled: a chapter, a bibliography, a package...
---@param main string
---@param file string
---@return boolean
local function uses(main, file)
  local folder = vim.fs.dirname(main)
  -- latexmk's own list. There are paths from the folder of the main file, and complete ones
  local list = read_file(vim.fs.joinpath(aux_folder(main), job_name(main) .. ".fdb_latexmk"))
  for path in list:gmatch('\n%s+"([^"\n]+)"') do
    if vim.fs.basename(path) == vim.fs.basename(file) then
      local is_complete = path:find("^/") or path:find("^%a:[/\\]")
      if resolve(is_complete and path or vim.fs.joinpath(folder, path)) == file then
        return true
      end
    end
  end
  return false
end

--- The main file of the document that a buffer is part of
---@param buf integer
---@return string
local function find_main(buf)
  local file = resolve(vim.api.nvim_buf_get_name(buf))
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local root = find_comment(lines, "root")
  if root then
    if not vim.fs.basename(root):find("%.%w+$") then
      root = root .. ".tex"
    end
    local is_complete = root:find("^[/~]") or root:find("^%a:[/\\]")
    return resolve(is_complete and vim.fs.normalize(root) or vim.fs.joinpath(vim.fs.dirname(file), root))
  end
  for _, line in ipairs(lines) do
    if line:find("^%s*\\documentclass") then
      return file
    end
  end
  -- A chapter that doesn't say it, of a document that has been compiled here
  for main in pairs(logs) do
    if uses(main, file) then
      return main
    end
  end
  return file
end

--- Whether a buffer holds one of the files of a document
---@param buf integer
---@param main string
---@return boolean
local function is_part(buf, main)
  local name = vim.api.nvim_buf_get_name(buf)
  if not vim.api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" or name == "" then
    return false
  end
  return (M.is_latex(buf) and find_main(buf) == main) or uses(main, resolve(name))
end

---@param main string
---@return string
local function bar(main)
  return "latex." .. main
end

---@param main string
---@return string
local function pdf_of(main)
  return vim.fs.joinpath(vim.fs.dirname(main), job_name(main) .. ".pdf")
end

--- The first error in what LaTeX has printed, where all of them come after the first one
---@param lines string[]
---@return integer? index
---@return string? message
---@return string? file
---@return string? line
local function find_error_line(lines)
  for i, text in ipairs(lines) do
    local file, line, message = text:match("^(%S[^:]*%.%w+):(%d+): (.+)$")
    message = message or text:match("^! (.+)$")
    if message then
      return i, message, file, line
    end
  end
end

--- Why a compilation has failed, in one line
---@param text string
---@return string?
local function find_error(text)
  local lines = vim.split(text, "\n", { plain = true })
  local index, message, file, line = find_error_line(lines)
  if not (index and message) then
    return nil
  end
  local context = lines[index + 1] or ""
  if message:find("^Emergency stop") and context:find("^<%*>") then
    message = "the document ends without \\end{document}"
  elseif message:find("^Undefined control sequence") then
    -- The first line of the context ends where LaTeX stopped reading
    local command = context:match("(\\[%a@]+)%s*$") or context:match("(\\.)%s*$")
    message = "Undefined control sequence" .. (command and ", at " .. command or "")
  end
  -- A missing file has its position later, in the line that says that LaTeX gives up
  for i = index + 1, line and 0 or #lines do
    file, line = lines[i]:match("^(%S[^:]*%.%w+):(%d+): ")
    if file then
      break
    end
  end
  message = message:gsub("^LaTeX Error: ", ""):gsub("%.$", "")
  if message:find("Missing \\begin{document}", 1, true) then
    message = message .. ". If this is a chapter, name the main file in its first line: % !TEX root = main.tex"
  end
  if file then
    return ("%s, line %s: %s"):format(file:gsub("^%./", ""), line, message)
  end
  return message
end

---@param main string
---@return string
local function reason_of(main)
  -- When nothing has changed since an error, latexmk doesn't run LaTeX again. LaTeX's own log still has it
  local reason = find_error(logs[main])
    or find_error(read_file(vim.fs.joinpath(aux_folder(main), job_name(main) .. ".log")))
  return output.shorten(reason, vim.fs.dirname(main))
end

---@param item papermode.LatexOutput
local function open(item)
  local pdf = pdf_of(item.main)
  local _, err = vim.ui.open(pdf)
  if err then
    output.notify(("can't open the PDF viewer (%s). The PDF is %s"):format(err, pdf), vim.log.levels.ERROR)
  end
end

---@param item papermode.LatexOutput
local function stop(item)
  item.is_stopped = true
  if outputs[item.main] == item then
    outputs[item.main] = nil
  end
  if item.process then
    output.kill(item.process)
  end
  progress.finish(bar(item.main), "cancel", ("%s: stopped"):format(vim.fs.basename(item.main)))
end

local compile

---@param item papermode.LatexOutput
---@param result vim.SystemCompleted
local function on_compiled(item, result)
  item.process = nil
  if item.is_stopped then
    return
  end
  local name = vim.fs.basename(item.main)
  logs[item.main] = ((result.stdout or "") .. (result.stderr or "")):gsub("\r\n?", "\n")
  if item.is_outdated then
    compile(item)
  elseif result.code == 0 and vim.uv.fs_stat(pdf_of(item.main)) then
    if not item.is_open then
      item.is_open = true
      progress.finish(bar(item.main), "success", ("%s is ready (pdf)%s"):format(name, output.unsaved_note(item.buf)))
      open(item)
    end
  elseif item.is_open then
    local message = "can't update the live output of %s: %s"
    output.notify(message:format(name, reason_of(item.main)), vim.log.levels.ERROR)
  else
    -- As with Quarto, a first time that fails ends it
    outputs[item.main] = nil
    progress.finish(bar(item.main), "failed", ("LaTeX can't compile %s: %s"):format(name, reason_of(item.main)))
  end
end

---@param item papermode.LatexOutput
function compile(item)
  if item.process then
    item.is_outdated = true
    return
  end
  item.is_outdated = false
  local folder = aux_folder(item.main)
  vim.fn.mkdir(folder, "p")
  local command = {
    M.program,
    -- The user's .latexmkrc can ask for these two, and then it wouldn't end or would open the PDF by itself
    "-pvc-",
    "-pv-",
    "-interaction=nonstopmode",
    "-halt-on-error",
    "-file-line-error",
    "-auxdir=" .. folder,
    "-outdir=" .. vim.fs.dirname(item.main),
  }
  local lines = vim.split(read_file(item.main), "\n", { plain = true })
  local engine = engines[(find_comment(lines, "program") or ""):lower()]
  if engine then
    table.insert(command, engine)
  else
    -- The .latexmkrc has been read before this. Without any choice the result would be a DVI
    vim.list_extend(command, { "-e", "$pdf_mode = 1 if !$pdf_mode;" })
  end
  table.insert(command, vim.fs.basename(item.main))

  local process, message = output.spawn(command, {
    cwd = vim.fs.dirname(item.main),
    -- LaTeX cuts its lines at 79 characters, also the errors
    env = { max_print_line = "10000" },
  }, function(result)
    on_compiled(item, result)
  end)
  item.process = process
  if not process then
    outputs[item.main] = nil
    progress.finish(bar(item.main), "failed", ("can't start latexmk: %s"):format(message))
  end
end

--- Stop the documents without any file open
---@param closing? integer A buffer that is about to be deleted
---@return papermode.LatexOutput[] stopped
local function stop_closed(closing)
  local stopped = {}
  for main, item in pairs(outputs) do
    local is_used = false
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      is_used = is_used or (buf ~= closing and is_part(buf, main))
    end
    if not is_used then
      table.insert(stopped, item)
    end
  end
  vim.iter(stopped):each(stop)
  return stopped
end

local function create_autocommands()
  local group = vim.api.nvim_create_augroup("papermode.latex", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    desc = "Compile the LaTeX documents that use the file",
    callback = function(args)
      for main, item in pairs(outputs) do
        if is_part(args.buf, main) then
          compile(item)
        end
      end
    end,
  })
  vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
    group = group,
    desc = "Stop the live output of closed LaTeX documents",
    callback = function(args)
      stop_closed(args.buf)
    end,
  })
  vim.api.nvim_create_autocmd("BufFilePost", {
    group = group,
    desc = "Stop the live output of a LaTeX document when its buffer changes to another file",
    callback = function()
      for _, item in ipairs(stop_closed()) do
        local message = "the live output of %s has stopped, because the buffer is another file now"
        output.notify(message:format(vim.fs.basename(item.main)), vim.log.levels.WARN)
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    desc = "Stop the compilations of LaTeX",
    callback = function()
      vim.iter(vim.tbl_values(outputs)):each(stop)
    end,
  })
end

--- Compile the document of a buffer and open its PDF, or open the PDF again if it is already running
---@param buf integer
---@param to? string Output format, for which there is only one choice
---@return boolean ok
---@return string? message Why it couldn't be done
function M.start(buf, to)
  if to and to ~= "pdf" then
    return false, "LaTeX documents only make a PDF"
  elseif vim.bo[buf].buftype ~= "" or not vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf)) then
    return false, "the document has no file yet, save it first"
  elseif vim.fn.executable(M.program) == 0 then
    return false, "the live output of LaTeX documents needs latexmk, which is not installed or not in the PATH"
  end
  local main = find_main(buf)
  if not vim.uv.fs_stat(main) then
    return false, ("the main file of the document doesn't exist: %s"):format(vim.fn.fnamemodify(main, ":~:."))
  end

  local running = outputs[main]
  if running and running.is_open then
    open(running)
    output.warn_unsaved(buf)
    return true
  elseif running then
    output.notify(("%s is still being compiled"):format(vim.fs.basename(main)), vim.log.levels.INFO)
    return true
  end
  local item = { main = main, buf = buf } ---@type papermode.LatexOutput
  outputs[main] = item
  progress.start(bar(main), ("Compiling %s%s"):format(vim.fs.basename(main), output.unsaved_note(buf)))
  create_autocommands()
  compile(item)
  return true
end

--- The live outputs that are open or being compiled for the first time, for the health check
---@return papermode.LatexOutput[]
function M.running()
  return vim.tbl_values(outputs)
end

--- Stop the live output of the document of a buffer
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.stop(buf)
  local item = outputs[find_main(buf)]
  if not item then
    return false, "this document has no live output"
  end
  stop(item)
  return true
end

--- Open a window with what latexmk has printed the last time for the document of a buffer
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.open_log(buf)
  local log = logs[find_main(buf)]
  if not log then
    return false, "this document has had no live output yet"
  end
  local lines = vim.split(vim.trim(log), "\n", { plain = true })
  output.open_log(lines, (find_error_line(lines)))
  return true
end

return M
