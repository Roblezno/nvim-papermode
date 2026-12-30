-- The :Papermode command: toggles the mode, or runs the subcommand it is given
-- HELP: :help nvim_create_user_command(), :help command-completion-custom

local mode = require("papermode.mode")
local spelling = require("papermode.spelling")

local M = {}

---@class papermode.Subcommand
---@field run fun(args: papermode.SubcommandArgs)
---@field range? boolean Whether it can work on a range of lines
---@field value? string What is written after its name, such as "a language"
---@field optional? boolean Whether the value can be left out
---@field complete? fun(): string[] What the value can be

---@class papermode.SubcommandArgs
---@field first? integer First line of the range
---@field last? integer
---@field value? string

---@param message string?
local function report(message)
  vim.notify("Papermode: " .. message, vim.log.levels.ERROR)
end

---@type table<string, papermode.Subcommand>
local subcommands = {
  add = {
    value = "a list, personal or project",
    complete = function()
      return { "personal", "project" }
    end,
    run = function(args)
      if args.value ~= "personal" and args.value ~= "project" then
        report(("unknown list %q"):format(args.value))
        return
      end
      local ok, message = require("papermode.wordlists").add(vim.api.nvim_get_current_buf(), args.value)
      if not ok then
        report(message)
      end
    end,
  },
  on = {
    run = function()
      mode.enable()
    end,
  },
  off = {
    run = function()
      mode.disable()
    end,
  },
  format = {
    range = true,
    run = function(args)
      local buf = vim.api.nvim_get_current_buf()
      local ok, message = require("papermode.format").format(buf, args.first, args.last)
      if not ok then
        report(message)
      end
    end,
  },
  correct = {
    run = function()
      local ok, message = require("papermode.corrections").correct()
      if not ok then
        report(message)
      end
    end,
  },
  fix = {
    run = function()
      local ok, message = require("papermode.corrections").fix_last()
      if not ok then
        report(message)
      end
    end,
  },
  lang = {
    value = "a language",
    optional = true,
    complete = spelling.installed,
    run = function(args)
      local buf = vim.api.nvim_get_current_buf()
      local ok, message
      if args.value then
        ok, message = spelling.set_lang(buf, args.value)
      else
        ok, message = spelling.choose_lang(buf)
      end
      if not ok then
        report(message)
      end
    end,
  },
  grammar = {
    value = "a language, or off",
    optional = true,
    complete = function()
      return vim.list_extend({ "off" }, require("papermode.grammar").languages())
    end,
    run = function(args)
      local grammar = require("papermode.grammar")
      local buf = vim.api.nvim_get_current_buf()
      local ok, message
      if args.value == "off" then
        ok, message = grammar.disable(buf)
      elseif args.value then
        ok, message = grammar.enable(buf, args.value)
      else
        ok, message = grammar.choose(buf)
      end
      if not ok then
        report(message)
      end
    end,
  },
  preview = {
    value = "an output format, menu, log or stop",
    optional = true,
    complete = function()
      return { "html", "pdf", "typst", "menu", "log", "stop" }
    end,
    run = function(args)
      local preview = require("papermode.preview")
      local buf = vim.api.nvim_get_current_buf()
      local ok, message
      if args.value == "stop" then
        ok, message = preview.stop(buf)
      elseif args.value == "menu" then
        ok, message = preview.choose_output(buf)
      elseif args.value == "log" then
        ok, message = preview.open_log(buf)
      else
        ok, message = preview.start(buf, args.value)
      end
      if not ok then
        report(message)
      end
    end,
  },
}

---@param lead string The word typed so far
---@param line string The whole command line
---@param pos integer Bytes of it before the cursor
---@return string[]
local function complete(lead, line, pos)
  -- The word before the one being typed is the name of a subcommand, its value, or the command itself
  local words = vim.split(line:sub(1, pos - #lead), "%s+", { trimempty = true })
  local subcommand = subcommands[words[#words]]
  local has_value = subcommands[words[#words - 1]] ~= nil
  local names = {}
  if has_value then
    return names
  elseif not subcommand then
    names = vim.tbl_keys(subcommands)
  elseif subcommand.complete then
    names = subcommand.complete()
  end
  names = vim.tbl_filter(function(name)
    return vim.startswith(name, lead)
  end, names)
  table.sort(names)
  return names
end

---@param args vim.api.keyset.create_user_command.command_args
local function run(args)
  local name, value = args.fargs[1], args.fargs[2]
  local subcommand = name and subcommands[name]
  if name and not subcommand then
    report(("unknown subcommand %q"):format(name))
    return
  end
  local has_range = args.range > 0
  if has_range and not (subcommand and subcommand.range) then
    report("only format works on a range of lines")
    return
  end
  if not subcommand then
    mode.toggle()
    return
  end
  if subcommand.value and (#args.fargs > 2 or not (value or subcommand.optional)) then
    report(("%s takes %s"):format(name, subcommand.value))
    return
  elseif not subcommand.value and value then
    report(("%s doesn't take a value"):format(name))
    return
  end
  subcommand.run({
    first = has_range and args.line1 or nil,
    last = has_range and args.line2 or nil,
    value = value,
  })
end

function M.setup()
  vim.api.nvim_create_user_command("Papermode", run, {
    nargs = "*",
    range = true,
    bar = true,
    complete = complete,
    desc = "Toggle writing mode in the current buffer",
  })
end

return M
