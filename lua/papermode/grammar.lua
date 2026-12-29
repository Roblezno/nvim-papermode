-- Checks the grammar and the style with LTeX+, a language server that runs outside Neovim, while writing mode is on. The
-- problems it finds are Neovim's diagnostics, and its fixes are code actions. Typos are left to Neovim's spell checker
-- HELP: :help vim.lsp.start(), :help vim.diagnostic, :help gra

local config = require("papermode.config")
local ignore = require("papermode.ignore")
local markdown = require("papermode.markdown")

local M = {}

M.program = "ltex-ls-plus"

-- Names that LTeX+ gives to the filetypes it knows. The markdown ones are not here, because markdown.lua finds them
local language_ids = {
  asciidoc = "asciidoc",
  context = "context",
  org = "org",
  plaintex = "latex",
  rst = "restructuredtext",
  tex = "latex",
  typst = "typst",
}

-- Rules that look words up in a dictionary, as Neovim already does. Others with "SPELLING" in their name are about words
-- that exist but are confused with another one, which Neovim can't find
local dictionary_rules = { "^MORFOLOGIK_", "^HUNSPELL_", "SPELLER_RULE$", "_MULTITOKEN_SPELLING" }

---@type table<integer, true>
local attached = {}

-- The server is the same for all the documents, because each one would take around 1 GB of memory
local client_id ---@type integer?

local warned = false

--- The name that LTeX+ gives to the kind of document in a buffer, or nil if it can't check it
---@param buf integer
---@return string?
local function language_id(buf)
  return markdown.parser(buf) and "markdown" or language_ids[vim.bo[buf].filetype]
end

--- What LTeX+ asks for each time it checks a document
---@return table
local function settings()
  local options = config.options.grammar
  return {
    enabled = true,
    checkFrequency = options and options.check or "manual",
    -- By default it writes the text of the document in Neovim's LSP log
    ["ltex-ls"] = { logLevel = "severe" },
  }
end

---@param buf integer
---@param problem lsp.Diagnostic
---@return boolean
local function is_wanted(buf, problem)
  local rule = tostring(problem.code)
  for _, pattern in ipairs(dictionary_rules) do
    if rule:find(pattern) then
      return false
    end
  end
  local first, last = problem.range.start, problem.range["end"]
  ---@param position lsp.Position
  ---@return integer
  local function to_byte(position)
    local line = vim.api.nvim_buf_get_lines(buf, position.line, position.line + 1, false)[1] or ""
    return vim.str_byteindex(line, "utf-16", position.character, false)
  end
  local row, col, end_row, end_col = first.line, to_byte(first), last.line, to_byte(last)
  -- A problem can start in the blanks before an ignored span: for LTeX+, the ":::" of a div is a colon after a space
  local ok, lines = pcall(vim.api.nvim_buf_get_text, buf, row, col, end_row, end_col, {})
  for i, line in ipairs(ok and lines or {}) do
    local blanks = line:match("^%s*()%S")
    if blanks then
      row, col = row + i - 1, (i == 1 and col or 0) + blanks - 1
      break
    end
  end
  return not ignore.contains(buf, { row = row, col = col, end_row = end_row, end_col = end_col })
end

local handlers = {
  ---@param params lsp.ConfigurationParams
  ["workspace/configuration"] = function(_, params)
    return vim.tbl_map(function(item)
      return item.section == "ltex" and settings() or vim.NIL
    end, params.items)
  end,
  ---@param params lsp.PublishDiagnosticsParams
  ---@param ctx lsp.HandlerContext
  ["textDocument/publishDiagnostics"] = function(err, params, ctx)
    for buf in pairs(attached) do
      if vim.api.nvim_buf_is_loaded(buf) and vim.lsp.util.make_text_document_params(buf).uri == params.uri then
        -- They are updated a moment after typing, and the text that was checked can be newer
        ignore.refresh(buf)
        params.diagnostics = vim.tbl_filter(function(problem)
          return is_wanted(buf, problem)
        end, params.diagnostics)
        vim.lsp.diagnostic.on_publish_diagnostics(err, params, ctx)
        return
      end
    end
    -- An answer that arrives after the mode has ended is not shown
  end,
}

--- Send a document to LTeX+, which is started if it is not running
---@param buf integer
local function connect(buf)
  local options = config.options.grammar
  -- LTeX+ knows the documents by their file
  local is_file = vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= ""
  if not (options and is_file and language_id(buf)) then
    return
  end
  if vim.fn.executable(M.program) == 0 then
    if not warned then
      warned = true
      local message = "Papermode: the grammar is not checked, %s is not installed or not in the PATH"
      vim.notify(message:format(M.program), vim.log.levels.WARN)
    end
    return
  end
  local id = vim.lsp.start({
    name = "papermode-grammar",
    cmd = { M.program },
    -- Java takes the last limit, so the one of the option wins over the user's own variable
    cmd_env = { JAVA_OPTS = vim.trim(("%s -Xmx%dm"):format(vim.env.JAVA_OPTS or "", options.memory)) },
    get_language_id = function(b, filetype)
      return language_id(b) or filetype
    end,
    handlers = handlers,
    on_exit = function(_, _, exited)
      if client_id == exited then
        client_id = nil
      end
    end,
  }, {
    bufnr = buf,
    reuse_client = function(client)
      return client.id == client_id
    end,
  })
  -- If this document fails, the server can still be running for the others
  client_id = id or client_id
end

--- Take a document back from LTeX+, which is stopped after the last one
---@param buf integer
local function disconnect(buf)
  local client = client_id and vim.lsp.get_client_by_id(client_id)
  if not client then
    return
  end
  if vim.lsp.buf_is_attached(buf, client.id) then
    vim.lsp.buf_detach_client(buf, client.id)
  end
  if next(attached) == nil then
    client_id = nil
    client:stop()
  end
end

---@param buf integer
---@return integer
local function create_group(buf)
  return vim.api.nvim_create_augroup("papermode.grammar." .. buf, { clear = true })
end

--- Start checking the grammar of a buffer
---@param buf integer
function M.attach(buf)
  if attached[buf] or not config.options.grammar then
    return
  end
  attached[buf] = true
  connect(buf)

  -- Reading the file again takes the document back, and its filetype can be set later. Saving starts LTeX+ again if it has
  -- failed
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost", "FileType" }, {
    group = create_group(buf),
    buffer = buf,
    desc = "Check the grammar if it is not being checked yet",
    callback = function()
      connect(buf)
    end,
  })
end

--- Follow the options, which another setup() can have changed, in a buffer in writing mode
---@param buf integer
function M.update(buf)
  if config.options.grammar then
    M.attach(buf)
  else
    M.detach(buf)
  end
end

--- Stop checking the grammar of a buffer
---@param buf integer
function M.detach(buf)
  if not attached[buf] then
    return
  end
  attached[buf] = nil
  vim.api.nvim_del_augroup_by_id(create_group(buf))
  disconnect(buf)
end

return M
