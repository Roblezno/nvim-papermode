-- What the live output needs to know from Quarto: the output formats that a document declares, and what its messages say.
-- The messages have no stable format, so everything that is read from them is here
-- HELP: :help vim.system(), :help vim.json.decode()

local M = {}

M.program = "quarto"

-- Kinds of file that a browser can show. It leaves out Word, for example
local browser_extensions = { html = true, pdf = true }

--- Whether the document or its project say which output format they want. When they don't, Quarto reports HTML.
--- An HTML declared only in a folder's _metadata.yml can't be told from that one
---@param report table
---@return boolean
local function declares_format(report)
  if vim.tbl_get(report, "project", "config", "format") then
    return true
  end
  for _, file in pairs(report.fileInformation or {}) do
    if vim.tbl_get(file, "metadata", "format") then
      return true
    end
  end
  return false
end

--- Quarto's version, or nil if it doesn't answer
---@return string?
function M.version()
  local ok, result = pcall(function()
    return vim.system({ M.program, "--version" }, { text = true }):wait(5000)
  end)
  return ok and result.code == 0 and vim.trim(result.stdout) or nil
end

---@param text string What `quarto inspect` prints
---@return string[]
local function read_formats(text)
  local ok, report = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if not ok or type(report) ~= "table" or type(report.formats) ~= "table" then
    return {}
  end
  if vim.deep_equal(vim.tbl_keys(report.formats), { "html" }) and not declares_format(report) then
    return {}
  end
  local names = {} ---@type string[]
  local positions = {} ---@type table<string, integer>
  for name, format in pairs(report.formats) do
    if browser_extensions[vim.tbl_get(format, "render", "output-ext")] then
      table.insert(names, name)
      -- Decoding loses their order, which is the one of the document, so it comes from the text
      positions[name] = text:find('"' .. vim.pesc(name) .. '":%s*{%s*"identifier"') or #text
    end
  end
  table.sort(names, function(a, b)
    if positions[a] ~= positions[b] then
      return positions[a] < positions[b]
    end
    return a < b
  end)
  return names
end

--- Find the output formats that a document or its project declare and a browser can show, in their order. It takes about
--- half a second, without blocking Neovim
---@param file string
---@param on_done fun(formats: string[]) They are none too when Quarto can't read the document
function M.declared_formats(file, on_done)
  local ok = pcall(vim.system, { M.program, "inspect", file }, { text = true }, function(result)
    local formats = result.code == 0 and read_formats(result.stdout) or {}
    vim.schedule(function()
      on_done(formats)
    end)
  end)
  if not ok then
    on_done({})
  end
end

--- What Quarto has printed, without colors, and with the lines that it writes over each other one after another
---@param output string
---@return string
function M.clean(output)
  return (output:gsub("\27%[[%d;]*m", ""):gsub("\r\n?", "\n"))
end

--- Where the browser finds the live output. It is printed when the first render ends
---@param text string Already clean, as in the functions below
---@return string?
function M.find_address(text)
  -- With the space after it, because it can arrive in pieces
  return text:match("Browse at%s+(https?://%S+)%s")
end

--- Whether a render has ended well, and what was printed after the last one that did
---@param text string
---@return boolean ended
---@return string rest
function M.skip_finished(text)
  local rest = text:match("^.*\nOutput created: [^\n]*\n(.*)$")
  return rest ~= nil, rest or text
end

--- Where the error of the last render starts, or nil if it ended well or has no line of its own
---@param lines string[]
---@return integer?
function M.find_error_line(lines)
  local first ---@type integer?
  for i = #lines, 1, -1 do
    if lines[i]:find("^Output created: ") then
      break
    elseif lines[i]:find("^ERROR[ :]") then
      first = i
    elseif first and lines[i]:find("^Stack trace:") then
      -- The error of a previous render
      break
    end
  end
  return first
end

---@param text string
---@return boolean
function M.has_error(text)
  return ("\n" .. text):find("\nERROR[ :]") ~= nil or text:find("WARN: Error encountered", 1, true) ~= nil
end

--- R's own error, which can be in the line of the call or in the next one, with the lines of its cell
---@param text string
---@return string?
local function find_r_error(text)
  if not text:find("\nExecution halted", 1, true) then
    return nil
  end
  local reason = text:match("Error in [^\n]- :%s+([^\n]+)")
    or text:match("Error in [^\n]*:\n! ([^\n]+)")
    or text:match("\nError:%s+!? ?([^\n]+)")
  if not reason then
    return nil
  end
  -- What can't be parsed has a position of its own, inside the cell
  reason = reason:gsub("^<text>:%d+:%d+: ", "")
  local lines = text:match("\nQuitting from [^\n]-:(%d+%-%d+)") or text:match("\nQuitting from lines (%d+%-%d+)")
  return lines and ("lines %s: %s"):format(lines, reason) or reason
end

--- LaTeX's error, with the last thing that it read
---@param text string
---@return string?
local function find_latex_error(text)
  local reason, rest = text:match("\ncompilation failed[^\n]*\n%s*([^\n]+)(.*)")
  if not reason then
    return nil
  end
  local place = rest:match("^\nl%.%d+ [^\n]-(%S+)%s*\n")
  return reason:gsub("%s*%.$", "") .. (place and (", at %s"):format(place) or "")
end

--- Why a render has failed, in one line
---@param text string
---@return string?
function M.find_error(text)
  text = "\n" .. text
  -- The ones that say more than Quarto's first line go before it
  local line, field = text:match("\n%(line (%d+)[^)\n]*%) ([^\n]+)")
  if line then
    return ("line %s: %s"):format(line, field)
  end
  local missing = text:match("could not find file ([^\n]-)%.?\n")
  if missing then
    return ("the included file %s doesn't exist"):format(missing)
  end
  local reason = find_latex_error(text)
    or find_r_error(text)
    or text:match("\nERROR: ([^\n]+)")
    or text:match("\nERROR %([^\n]-%) ([^\n]+)")
  if reason then
    -- Typst's errors come with their own label
    return (reason:gsub("^error: ", ""))
  end
  -- Python and Pandoc explain it just before Quarto's warning
  local before = text:match("^(.-)\nWARN: Error encountered")
  return before and before:match("([^\n]*%S[^\n]*)%s*$")
end

return M
