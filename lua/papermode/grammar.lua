-- Checks the grammar and the style with LTeX+, a language server that runs outside Neovim, in the documents in writing
-- mode where the user asks for it. The problems it finds are Neovim's diagnostics, and its fixes are code actions. Typos
-- are left to Neovim's spell checker
-- HELP: :help vim.lsp.start(), :help vim.diagnostic, :help gra

local autocmd = require("papermode.autocmd")
local config = require("papermode.config")
local dismissed = require("papermode.dismissed")
local ignore = require("papermode.ignore")
local markdown = require("papermode.markdown")
local progress = require("papermode.progress")
local spelling = require("papermode.spelling")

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

---@param names string Separated by spaces
---@return table<string, true>
local function set(names)
  local result = {}
  for name in names:gmatch("%S+") do
    result[name] = true
  end
  return result
end

-- The languages of LTeX+. With any other one it stops checking, and only says so in its log
local languages = set("ar ast be br ca da de el en eo es fa fr ga gl it ja km nl pl pt ro ru sk sl sv ta tl uk zh")
local regions =
  set("de-AT de-CH de-DE en-AU en-CA en-GB en-NZ en-US en-ZA es-AR fr-BE fr-CA fr-CH nl-BE pt-AO pt-BR pt-MZ pt-PT")
-- Languages with rules that depend on the region, for the documents that don't say which one
local default_regions = { de = "de-DE", en = "en-US" }

-- What Java exits with when its memory is full
local out_of_memory = 3

-- The documents where the grammar check is on
---@type table<integer, true>
local attached = {}

-- The server is the same for all the documents, because each one would take around 1 GB of memory
local client_id ---@type integer?

-- The only language it checks. LTeX+ keeps in memory every language it has used, so another one needs a new server
local loaded ---@type string?

-- Whether it has already checked a document, so the next ones don't have to wait for the language
local ready = false

-- The document whose first check is being shown as progress
local waiting ---@type integer?

-- Stops LTeX+ some time after the last document
local idle_timer ---@type uv.uv_timer_t?

local warned = {} ---@type table<string, true>

--- The name that LTeX+ gives to the kind of document in a buffer, or nil if it can't check it
---@param buf integer
---@return string?
local function language_id(buf)
  return markdown.parser(buf) and "markdown" or language_ids[vim.bo[buf].filetype]
end

--- LTeX+ knows the documents by their file
---@param buf integer
---@return boolean
local function is_file(buf)
  return vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= ""
end

---@param message string
local function warn_once(message)
  if not warned[message] then
    warned[message] = true
    vim.notify("Papermode: the grammar is not checked" .. message, vim.log.levels.WARN)
  end
end

--- A language as LTeX+ writes it, or nil if it doesn't know it. LTeX+ only takes one, so it is the first of several
---@param codes string Such as "es" or "en-GB", or several separated by commas
---@return string?
local function to_ltex(codes)
  local code = vim.trim(vim.split(codes, ",", { plain = true })[1])
  local language, region = code:lower():match("^(%a+)[-_]?(%a*)")
  if not (language and languages[language]) then
    return nil
  end
  local full = language .. "-" .. region:upper()
  return regions[full] and full or default_regions[language] or language
end

--- The language of a document as LTeX+ writes it, or nil if it doesn't know it
---@param buf integer
---@return string?
function M.language(buf)
  return to_ltex(spelling.code(buf))
end

--- The same, with a warning if LTeX+ doesn't know it
---@param buf integer
---@return string?
local function language_or_warn(buf)
  local language = M.language(buf)
  if not language then
    warn_once((" in %q, LTeX+ doesn't know that language"):format(spelling.code(buf)))
  end
  return language
end

--- What :Papermode grammar can be given
---@return string[]
function M.languages()
  return vim.list_extend(vim.tbl_keys(languages), vim.tbl_keys(regions))
end

---@param buf integer
---@return boolean
local function is_connected(buf)
  return client_id ~= nil and vim.lsp.buf_is_attached(buf, client_id)
end

--- The document of this module that has an address
---@param uri string
---@return integer? buf
local function find_buffer(uri)
  for buf in pairs(attached) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.lsp.util.make_text_document_params(buf).uri == uri then
      return buf
    end
  end
end

--- Hide the `lang:` of the YAML header from LTeX+, which would follow it even after choosing another language, and would
--- not check documents with codes such as es-ES. The text keeps its length, so the problems are found in their place
---@param text string
---@return string
local function hide_lang(text)
  if not text:find("^%-%-%-%s*\n") then
    return text
  end
  local _, dashes = text:find("\n%-%-%-", 4)
  local _, dots = text:find("\n%.%.%.", 4)
  local last = math.min(dashes or #text, dots or #text)
  local header = text:sub(1, last):gsub("\nlang(%s*:)", "\n____%1")
  return header .. text:sub(last + 1)
end

--- Start LTeX+, with the header hidden in all that it receives
---@param dispatchers vim.lsp.rpc.Dispatchers
---@param memory integer
---@return vim.lsp.rpc.Client
local function start_program(dispatchers, memory)
  -- Java takes the last limit, so the one of the option wins over the user's own variable. Without the other option, a
  -- program with its memory full keeps a processor busy and doesn't end, not even when Neovim does
  local java_options = ("%s -Xmx%dm -XX:+ExitOnOutOfMemoryError"):format(vim.env.JAVA_OPTS or "", memory)
  local rpc = vim.lsp.rpc.start({ M.program }, dispatchers, { env = { JAVA_OPTS = vim.trim(java_options) } })
  local notify = rpc.notify
  ---@diagnostic disable-next-line: duplicate-set-field
  rpc.notify = function(method, params)
    if method == "textDocument/didOpen" then
      params.textDocument.text = hide_lang(params.textDocument.text)
    elseif method == "textDocument/didChange" then
      -- LTeX+ asks for the whole text in each change
      for _, change in ipairs(params.contentChanges) do
        change.text = hide_lang(change.text)
      end
    end
    return notify(method, params)
  end
  return rpc
end

--- What LTeX+ asks for each time it checks a document
---@param uri? string
---@return table
local function settings(uri)
  local options = config.options.grammar
  local buf = uri and find_buffer(uri)
  local language = buf and language_or_warn(buf)
  if not (buf and language and language == loaded) then
    return { enabled = false }
  end
  local ignored = dismissed.get(buf, language)
  return {
    enabled = true,
    language = language,
    checkFrequency = options and options.check or "manual",
    disabledRules = { [language] = ignored.rules },
    hiddenFalsePositives = { [language] = ignored.sentences },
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
  ---@param ctx lsp.HandlerContext
  ["workspace/configuration"] = function(_, params, ctx)
    return vim.tbl_map(function(item)
      if item.section ~= "ltex" then
        return vim.NIL
      end
      -- A server that is being stopped must not load the new language
      return ctx.client_id == client_id and settings(item.scopeUri) or { enabled = false }
    end, params.items)
  end,
  ---@param params lsp.PublishDiagnosticsParams
  ---@param ctx lsp.HandlerContext
  ["textDocument/publishDiagnostics"] = function(err, params, ctx)
    local buf = find_buffer(params.uri)
    -- An answer that arrives after the mode has ended, or from the server of the previous language, is not shown
    if not buf or ctx.client_id ~= client_id then
      return
    end
    ready = true
    if waiting == buf then
      waiting = nil
      progress.finish("grammar", "success", ("Grammar ready (%s)"):format(loaded))
    end
    -- They are updated a moment after typing, and the text that was checked can be newer
    ignore.refresh(buf)
    params.diagnostics = vim.tbl_filter(function(problem)
      return is_wanted(buf, problem)
    end, params.diagnostics)
    vim.lsp.diagnostic.on_publish_diagnostics(err, params, ctx)
  end,
}

--- Take the progress away, because its document is not going to be checked
local function cancel_progress()
  waiting = nil
  -- Later, because Neovim can show the messages of a typed command in another place, and the first one would stay
  vim.schedule(function()
    -- With another document or language, the same message goes on
    if not waiting then
      progress.finish("grammar", "cancel", "Grammar check stopped")
    end
  end)
end

--- Show that a document is being checked for the first time, until its problems arrive
---@param buf integer
---@param language string
local function show_progress(buf, language)
  if waiting then
    return
  end
  waiting = buf
  local text = ready and "Checking grammar (%s)" or "Loading grammar (%s)"
  local details = not ready and { "The first check can take a while", "You can keep writing" } or nil
  -- Later, because after the message of :write it would need a second line, and Neovim would ask to press ENTER
  vim.schedule(function()
    if waiting == buf then
      progress.start("grammar", text:format(language), details)
    end
  end)
end

local function cancel_idle()
  if idle_timer then
    idle_timer:stop()
    idle_timer:close()
    idle_timer = nil
  end
end

--- Stop LTeX+, which also takes its marks away from the documents
local function stop()
  local client = client_id and vim.lsp.get_client_by_id(client_id)
  client_id, loaded, ready = nil, nil, false
  cancel_idle()
  cancel_progress()
  if not client then
    return
  end
  for _, buf in ipairs(vim.tbl_keys(client.attached_buffers)) do
    vim.lsp.buf_detach_client(buf, client.id)
  end
  -- It has nothing to save, and in the middle of a check it would take long to end
  client:stop(1000)
end

--- Stop LTeX+ if it has no documents left, at once or after the minutes of the options. Loading it again takes long, and
--- while it is loaded it remembers the sentences that it has checked
local function stop_if_idle()
  -- The ones left can all be in another language
  if not client_id or vim.iter(pairs(attached)):any(is_connected) then
    return
  end
  local options = config.options.grammar
  local keep = options and options.keep or 0
  if keep == 0 then
    stop()
    return
  end
  cancel_idle()
  local timer ---@type uv.uv_timer_t
  timer = vim.defer_fn(function()
    -- It can have been cancelled when it had already ended. Neovim closes the ones that end
    if idle_timer == timer then
      idle_timer = nil
      stop()
    end
  end, math.ceil(keep * 60000))
  idle_timer = timer
end

--- Save what the user has dismissed in the menu of code actions, and check again without it
---@param field "ruleIds"|"falsePositives" Where LTeX+ puts it, by language
---@param what string For the message
---@return fun(command: lsp.Command, ctx: { bufnr: integer })
local function dismiss(field, what)
  return function(command, ctx)
    local by_language = command.arguments[1][field] --[[@as table<string, string[]>]]
    for language, entries in pairs(by_language) do
      local path, err = dismissed.add(ctx.bufnr, language, entries)
      if path then
        vim.notify(("Papermode: %s, saved in %s"):format(what, vim.fn.fnamemodify(path, ":~:.")))
      else
        vim.notify("Papermode: " .. err, vim.log.levels.ERROR)
      end
    end
    -- The other documents can share the file
    for buf in pairs(attached) do
      if is_connected(buf) then
        M.recheck(buf)
      end
    end
  end
end

-- The entries of the menu that LTeX+ leaves to the editor
local commands = {
  ["_ltex.disableRules"] = dismiss("ruleIds", "rule turned off"),
  ["_ltex.hideFalsePositives"] = dismiss("falsePositives", "problem hidden in this sentence"),
}

--- Send a document to LTeX+, which is started if it is not running, or if it is running with another language. The
--- documents in the previous language are not checked until they are saved
---@param buf integer
local function connect(buf)
  local options = config.options.grammar
  if not (options and is_file(buf) and language_id(buf)) then
    return
  end
  if vim.fn.executable(M.program) == 0 then
    warn_once((", %s is not installed or not in the PATH"):format(M.program))
    return
  end
  local language = language_or_warn(buf)
  if not language then
    return
  end
  if language ~= loaded then
    stop()
    loaded = language
  end
  if client_id == nil then
    ready = false
  end
  local was_connected = is_connected(buf)
  local id = vim.lsp.start({
    name = "papermode-grammar",
    cmd = function(dispatchers)
      return start_program(dispatchers, options.memory)
    end,
    get_language_id = function(b, filetype)
      return language_id(b) or filetype
    end,
    handlers = handlers,
    commands = commands,
    on_exit = function(code, _, exited)
      if code == out_of_memory then
        local message =
          "Papermode: LTeX+ needs more than %d MB. Raise grammar.memory in setup(), and save to start it again"
        vim.schedule(function()
          vim.notify(message:format(options.memory), vim.log.levels.WARN)
        end)
      end
      if client_id == exited then
        client_id, waiting = nil, nil
        vim.schedule(function()
          -- Another one can have started meanwhile
          if not waiting then
            progress.finish("grammar", "failed", "LTeX+ has stopped with an error")
          end
        end)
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
  if id then
    cancel_idle()
    if not was_connected then
      show_progress(buf, language)
    end
  end
end

--- Check a document again, after its language has changed
---@param buf integer
function M.recheck(buf)
  if not attached[buf] then
    return
  end
  local client = client_id and vim.lsp.get_client_by_id(client_id)
  local language = M.language(buf)
  if not (client and is_connected(buf)) or (language and language ~= loaded) then
    connect(buf)
  elseif client.initialized then
    -- With the text, because without it LTeX+ reads the file, where the header is not hidden. Before it is initialized
    -- there is nothing to do: it asks for the language when it is ready
    local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n") .. "\n"
    client:request("workspace/executeCommand", {
      command = "_ltex.checkDocument",
      arguments = {
        {
          uri = vim.lsp.util.make_text_document_params(buf).uri,
          codeLanguageId = language_id(buf),
          text = hide_lang(text),
        },
      },
    }, function() end, buf)
  end
end

--- The language that LTeX+ has in memory, or nil if it is not running
---@return string?
function M.loaded()
  return client_id and loaded or nil
end

--- What happens with the grammar of a document in writing mode, for the health check
---@param buf integer
---@return "checked"|"off"|"other_language"|"not_running"|"unknown_language"|"no_file"|"unsupported" status
---@return string? language The one that LTeX+ is checking now
function M.status(buf)
  if not language_id(buf) then
    return "unsupported"
  elseif not is_file(buf) then
    return "no_file"
  elseif not attached[buf] then
    return "off"
  end
  local language = M.language(buf)
  if not language then
    return "unknown_language"
  elseif is_connected(buf) and language == loaded then
    return "checked", loaded
  elseif client_id then
    return "other_language", loaded
  end
  return "not_running"
end

--- Take a document back from LTeX+
---@param buf integer
local function disconnect(buf)
  if client_id and is_connected(buf) then
    vim.lsp.buf_detach_client(buf, client_id)
  end
  if waiting == buf then
    cancel_progress()
  end
  stop_if_idle()
end

---@param buf integer
---@return integer
local function create_group(buf)
  return vim.api.nvim_create_augroup("papermode.grammar." .. buf, { clear = true })
end

---@param buf integer
local function start(buf)
  attached[buf] = true
  connect(buf)

  -- Reading the file again takes the document back, and its filetype can be set later. Saving starts LTeX+ again if it has
  -- failed
  autocmd.create(
    create_group(buf),
    { "BufReadPost", "BufWritePost", "FileType" },
    buf,
    "Check the grammar if it is not being checked yet",
    function()
      connect(buf)
    end
  )
end

--- Check the grammar of a buffer from the start of the mode, if the options say so
---@param buf integer
function M.attach(buf)
  local options = config.options.grammar
  if options and options.start == "auto" and not attached[buf] then
    start(buf)
  end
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

--- Why the grammar of a buffer can't be checked, or nil if it can
---@param buf integer
---@return string?
local function find_obstacle(buf)
  if not (vim.api.nvim_buf_is_valid(buf) and vim.b[buf].papermode) then
    return "turn writing mode on before checking the grammar"
  elseif not config.options.grammar then
    return "the grammar check is turned off in setup(). Set grammar = true"
  elseif not language_id(buf) then
    return "LTeX+ doesn't know this kind of document"
  elseif not is_file(buf) then
    return "save the document to a file before checking the grammar"
  elseif vim.fn.executable(M.program) == 0 then
    return ("%s is not installed or not in the PATH"):format(M.program)
  end
end

--- Turn the grammar check on in a buffer, until the mode ends
---@param buf integer
---@param lang? string A language for the document, which its typos are checked in too. Without it, the one it has now
---@return boolean ok
---@return string? message Why it couldn't be done
function M.enable(buf, lang)
  local obstacle = find_obstacle(buf)
  if obstacle then
    return false, obstacle
  end
  local code = lang or spelling.code(buf)
  if not to_ltex(code) then
    return false, ("LTeX+ doesn't know the language %q"):format(code)
  end
  -- Choosing the language that the document already has would make it stop following its header
  if code ~= spelling.code(buf) then
    local ok, message = spelling.set_lang(buf, code)
    if not ok then
      return false, message
    end
  end
  if attached[buf] then
    -- It can have lost LTeX+ to a document in another language
    connect(buf)
  else
    start(buf)
  end
  return true
end

local origins = {
  chosen = "chosen before",
  header = "from the header of the document",
  default_lang = "from default_lang",
  spelllang = "from 'spelllang'",
}

--- Turn the grammar check on, in a language chosen in a menu. The one of the document goes first, and the others are the
--- ones that have a dictionary
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.choose(buf)
  local obstacle = find_obstacle(buf)
  if obstacle then
    return false, obstacle
  end
  local current = spelling.code(buf)
  local detected = to_ltex(current)
  local items = detected and { current } or {}
  for _, name in ipairs(spelling.installed()) do
    if to_ltex(name) and to_ltex(name) ~= detected then
      table.insert(items, name)
    end
  end
  vim.ui.select(items, {
    prompt = "Check the grammar in:",
    kind = "papermode.grammar",
    format_item = function(item)
      return detected and item == current and ("%s (%s)"):format(detected, origins[spelling.origin(buf)]) or item
    end,
  }, function(lang)
    if not lang then
      return
    end
    -- The mode can end while the menu is open
    local ok, message = M.enable(buf, lang)
    if not ok then
      vim.notify("Papermode: " .. message, vim.log.levels.ERROR)
    end
  end)
  return true
end

--- Turn the grammar check off in a buffer
---@param buf integer
---@return boolean ok
---@return string? message Why it couldn't be done
function M.disable(buf)
  if not attached[buf] then
    return false, "the grammar of this document is not being checked"
  end
  M.detach(buf)
  return true
end

--- Follow the options in an LTeX+ without documents, which another setup() can have to stop
function M.setup()
  stop_if_idle()
end

return M
