-- What the live output needs to ask Quarto about a document: the output formats that it declares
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

return M
