-- Report for :checkhealth papermode. Found automatically: lua/<plugin>/health.lua with a check()
-- HELP: :help health-dev, :help vim.health

local completion = require("papermode.completion")
local config = require("papermode.config")
local format = require("papermode.format")
local grammar = require("papermode.grammar")
local latex = require("papermode.latex")
local mode = require("papermode.mode")
local preview = require("papermode.preview")
local progress = require("papermode.progress")
local quarto = require("papermode.quarto")
local spelling = require("papermode.spelling")
local wordlists = require("papermode.wordlists")

local M = {}

local dictionary_advice = {
  "Neovim offers to download it when a document in that language is checked for the first time",
  "See :help spell-load",
}

---@return boolean ok Whether the rest of the report makes sense
local function check_setup()
  vim.health.start("papermode: setup")
  if vim.fn.has("nvim-0.12") == 0 then
    vim.health.error("Neovim 0.12+ is required")
    return false
  end
  local v = vim.version()
  vim.health.ok(("Neovim %d.%d.%d"):format(v.major, v.minor, v.patch))

  local ok, autocmds = pcall(vim.api.nvim_get_autocmds, { group = "papermode.mode" })
  if not ok or #autocmds == 0 then
    vim.health.warn("setup() not called", { 'Call require("papermode").setup() in your config' })
    return false
  end
  vim.health.ok("setup() called")
  return true
end

local function check_markdown()
  vim.health.start("papermode: markdown")
  local ok, err = vim.treesitter.language.add("markdown")
  if ok then
    vim.health.ok("The markdown parser is installed")
  else
    vim.health.error(
      "The markdown parser can't be used: prose is not wrapped, and code is checked for typos. " .. (err or ""),
      { "Neovim includes this parser, so its installation may be incomplete. See :help treesitter-parsers" }
    )
  end
end

local function check_spelling()
  vim.health.start("papermode: spelling")
  local installed = spelling.installed()
  if #installed > 0 then
    vim.health.ok("Dictionaries installed: " .. table.concat(installed, ", "))
  else
    vim.health.warn("There are no dictionaries installed, so typos are not marked", dictionary_advice)
  end

  local lang = config.options.default_lang
  if not lang then
    vim.health.info("default_lang = false: documents that don't declare a language use 'spelllang'")
  elseif #spelling.without_dictionary(lang) > 0 then
    vim.health.warn(("default_lang is %q, and its dictionary is not installed"):format(lang), dictionary_advice)
  else
    vim.health.ok(("default_lang is %q"):format(lang))
  end
end

local function check_grammar()
  vim.health.start("papermode: grammar")
  local options = config.options.grammar
  if not options then
    vim.health.info("grammar = false: only typos are marked")
    return
  end
  local path = vim.fn.exepath(grammar.program)
  if path == "" then
    vim.health.error(
      ("%s is not installed or not in the PATH, so the grammar is not checked"):format(grammar.program),
      {
        "Install LTeX+, for example with :MasonInstall ltex-ls-plus, which includes Java",
        "Or set grammar = false in papermode's setup()",
      }
    )
    return
  end
  vim.health.ok(("%s: %s"):format(grammar.program, vim.fn.fnamemodify(path, ":~")))
  local moments = { save = "on opening and saving", edit = "on every change" }
  if progress.has_snacks() then
    vim.health.ok("snacks.nvim shows a bar while LTeX+ loads")
  else
    vim.health.info("The notifier of snacks.nvim is not on or not loaded yet: a message shows that LTeX+ is loading")
  end
  if options.start == "manual" then
    vim.health.info("Documents are checked when you ask for it, with :Papermode grammar")
  else
    vim.health.info("Documents are checked as soon as writing mode is on")
  end
  vim.health.info(("Checked %s, with up to %d MB for the documents"):format(moments[options.check], options.memory))
  local language = grammar.loaded()
  vim.health.info(
    ("LTeX+ is %s. It stops %s"):format(
      language and ("loaded now, in " .. language) or "not loaded now",
      options.keep == 0 and "with the last document" or ("%g minutes after the last document"):format(options.keep)
    )
  )
end

--- Report a program that only the live output needs, so not having it is not a problem
---@param label string
---@param program string
---@param documents string What it is for
---@param version fun(): string?
---@param advice string
local function check_program(label, program, documents, version, advice)
  local path = vim.fn.exepath(program)
  if path == "" then
    vim.health.info(("%s is not installed or not in the PATH. Only %s need it"):format(label, documents))
    return
  end
  local number = version()
  if number then
    vim.health.ok(("%s %s, for %s: %s"):format(label, number, documents, vim.fn.fnamemodify(path, ":~")))
  else
    vim.health.warn(("%s doesn't work: %s"):format(label, path), { advice })
  end
end

local function check_preview()
  vim.health.start("papermode: live output")
  local quarto_advice = "Run `quarto check` in a terminal to see why"
  check_program("Quarto", quarto.program, "Quarto and Markdown documents", quarto.version, quarto_advice)
  local latex_advice = "Run `latexmk --version` in a terminal to see why"
  check_program("latexmk", latex.program, "LaTeX documents", latex.version, latex_advice)
  vim.health.info(
    ("Quarto and Markdown documents that don't declare an output format open in %s"):format(
      config.options.default_output
    )
  )

  for _, running in ipairs(preview.running()) do
    local name = vim.fn.fnamemodify(running.file, ":~:.")
    if running.address then
      vim.health.ok(("%s: open in %s, at %s"):format(name, running.to, running.address))
    else
      vim.health.info(("%s: being rendered"):format(name))
    end
  end
  for _, running in ipairs(latex.running()) do
    local name = vim.fn.fnamemodify(running.main, ":~:.")
    if running.is_open then
      vim.health.ok(("%s: open in the PDF viewer, compiled on every save"):format(name))
    else
      vim.health.info(("%s: being compiled"):format(name))
    end
  end
end

---@param buf integer
---@param name string
local function check_document_grammar(buf, name)
  local status, language = grammar.status(buf)
  if status == "checked" then
    vim.health.ok(("%s: grammar checked in %s"):format(name, language))
  elseif status == "off" then
    vim.health.info(("%s: grammar not checked. Turn it on with :Papermode grammar"):format(name))
  elseif status == "other_language" then
    vim.health.info(
      ("%s: grammar not checked now, LTeX+ is busy with %s. Save the document to check it"):format(name, language)
    )
  elseif status == "unknown_language" then
    vim.health.warn(("%s: grammar not checked, LTeX+ doesn't know its language"):format(name))
  elseif status == "no_file" then
    vim.health.info(("%s: grammar can't be checked until the document is saved to a file"):format(name))
  elseif status == "unsupported" then
    vim.health.info(("%s: grammar not checked, LTeX+ doesn't know this kind of document"):format(name))
  elseif vim.fn.executable(grammar.program) == 1 then
    vim.health.warn(("%s: grammar not checked, LTeX+ is not running"):format(name), { "Save the document to start it" })
  end
end

---@param buf integer
local function check_document(buf)
  local path = vim.api.nvim_buf_get_name(buf)
  local name = path ~= "" and vim.fn.fnamemodify(path, ":~:.") or "[No Name]"

  local lang = spelling.lang(buf)
  local missing = spelling.without_dictionary(lang)
  if #missing > 0 then
    local message = "%s: typos are not marked in %s, its dictionary is not installed"
    vim.health.warn(message:format(name, table.concat(missing, ", ")), dictionary_advice)
  else
    vim.health.ok(("%s: checked in %s"):format(name, lang))
  end

  local lists = vim.tbl_filter(function(list)
    return wordlists.has(buf, list)
  end, { "personal", "project" })
  vim.health.info(("%s: word lists: %s"):format(name, #lists > 0 and table.concat(lists, ", ") or "none"))
  if not format.is_supported(buf) then
    vim.health.info(("%s: not wrapped, only markdown documents are"):format(name))
  end
  if config.options.grammar then
    check_document_grammar(buf, name)
  end
end

local function check_documents()
  vim.health.start("papermode: documents in writing mode")
  local buffers = vim.tbl_filter(function(buf)
    return vim.api.nvim_buf_is_loaded(buf) and mode.is_active(buf)
  end, vim.api.nvim_list_bufs())
  if #buffers == 0 then
    vim.health.info("None. Turn it on with :Papermode")
  end
  for _, buf in ipairs(buffers) do
    check_document(buf)
  end
end

local function check_blink()
  -- Not with require(), which would load a plugin that the user loads later. It holds the options merged by its setup();
  -- read here only, never changed
  local blink_config = package.loaded["blink.cmp.config"]
  if not blink_config then
    vim.health.info("blink.cmp is not installed or not loaded yet, blink_opts() unused")
    return
  end
  -- tbl_get: nil instead of an error if a blink.cmp release moves this option
  local auto_show = vim.tbl_get(blink_config, "completion", "menu", "auto_show")
  if auto_show == completion.auto_show then
    vim.health.ok("blink_opts() merged into blink.cmp: its menu doesn't open by itself in prose")
  elseif auto_show == false then
    vim.health.ok("The menu of blink.cmp never opens by itself")
  elseif type(auto_show) == "function" then
    vim.health.info(
      "blink.cmp has another auto_show function. For a quiet menu in prose, it has to use "
        .. 'require("papermode").is_quiet(), as the README shows'
    )
  else
    vim.health.warn("The menu of blink.cmp opens by itself in prose", {
      'Merge require("papermode").blink_opts() into require("blink.cmp").setup()',
      "Or set completion = false in papermode's setup() if you want it that way",
    })
  end
end

--- Whether a list of sources of blink.cmp has the dictionary words. The user can also give a function, which may depend on
--- the buffer, so it is not called
---@param sources any
---@return boolean
local function has_source(sources)
  return type(sources) == "table" and vim.list_contains(sources, "papermode")
end

local function check_dictionary_words()
  local sources = vim.tbl_get(package.loaded["blink.cmp.config"] or {}, "sources")
  if not sources then
    return
  end
  local lists = vim.tbl_values(sources.per_filetype or {})
  table.insert(lists, sources.default)
  local listed = vim.iter(lists):any(has_source)
  local defined = vim.tbl_get(sources, "providers", "papermode") ~= nil
  if listed and defined then
    vim.health.ok("The menu of blink.cmp has the dictionary words in prose")
  elseif listed then
    vim.health.error('"papermode" is in the sources of blink.cmp, which doesn\'t know it', {
      'Merge require("papermode").blink_opts() into require("blink.cmp").setup()',
    })
  elseif vim.iter(lists):any(vim.is_callable) then
    vim.health.info(
      'A function chooses the sources of blink.cmp. For the dictionary words, it has to include "papermode"'
    )
  else
    vim.health.info('For the dictionary words in the menu of blink.cmp, add "papermode" to its sources.default')
  end
end

local function check_completion()
  vim.health.start("papermode: completion")
  check_dictionary_words()
  if not config.options.completion then
    vim.health.info("completion = false: completion and auto-pairs work in prose as anywhere else")
    return
  end
  check_blink()
  -- Its setup() creates this global
  if rawget(_G, "MiniPairs") then
    vim.health.ok("mini.pairs is paused while writing prose")
  else
    vim.health.info("mini.pairs is not installed or not loaded yet, there is nothing to pause")
  end
end

function M.check()
  if not check_setup() then
    return
  end
  check_markdown()
  check_spelling()
  check_grammar()
  check_preview()
  check_documents()
  check_completion()
end

return M
