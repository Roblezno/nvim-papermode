-- The accepted words of a document: a personal list, where zg adds words, and the list of its project, where 2zg does.
-- Neovim keeps each one in a text file, and reads the words from a compiled copy next to it
-- HELP: :help 'spellfile', :help zg, :help :mkspell

local config = require("papermode.config")

local M = {}

---@class papermode.WordlistsState
---@field original string 'spellfile' from before the mode
---@field own string? The user's own 'spellfile'; nil if there is none, and the default list is used
---@field applied? string Last lists set here
---@field positions { personal?: integer, project?: integer } Where each list is in 'spellfile'

---@alias papermode.ListName "personal"|"project"

---@class papermode.ListedWords
---@field accepted string[]
---@field rejected table<string, true> Marked as wrong, as zw does

---@type table<integer, papermode.WordlistsState>
local attached = {}

-- When the lists that couldn't be compiled were last changed, to try and warn again only after another change
local failed = {} ---@type table<string, string>

---@param message string
local function warn(message)
  vim.notify("Papermode: " .. message, vim.log.levels.WARN)
end

--- The list that Neovim uses by itself when 'spellfile' is empty
---@param language? string
---@return string?
local function default_list(language)
  return language and vim.fs.joinpath(vim.fn.stdpath("data"), "site/spell", language .. ".utf-8.add")
end

--- A path as 'spellfile' wants it, where commas separate files
---@param path string
---@return string
local function escape(path)
  return (path:gsub(",", "\\,"))
end

---@param spellfile string
---@return string[] paths
local function split(spellfile)
  local paths = {}
  for path in vim.gsplit(spellfile:gsub("\\,", "\0"), ",", { plain = true, trimempty = true }) do
    table.insert(paths, vim.fs.normalize((path:gsub("%z", ","))))
  end
  return paths
end

--- The folder of the project's lists: the closest one, in the folder of the document or in the ones above it
---@param buf integer
---@return string?
function M.project_folder(buf)
  local name = config.options.project_spell_dir
  if not name then
    return nil
  end
  local file = vim.api.nvim_buf_get_name(buf)
  local start = file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd()
  return vim.fs.find(name, { path = start, upward = true, type = "directory" })[1]
end

---@param path string
---@return boolean
local function is_outdated(path)
  local list, compiled = vim.uv.fs_stat(path), vim.uv.fs_stat(path .. ".spl")
  if not list then
    return false
  elseif not compiled then
    return true
  end
  local a, b = list.mtime, compiled.mtime
  return a.sec > b.sec or (a.sec == b.sec and a.nsec > b.nsec)
end

--- When a list was last changed
---@param path string
---@return string
local function modified(path)
  local stat = vim.uv.fs_stat(path)
  return stat and ("%d.%d"):format(stat.mtime.sec, stat.mtime.nsec) or ""
end

--- Compile the lists that have changed outside Neovim, such as after a pull
---@param spellfile string
---@return boolean changed
local function compile(spellfile)
  local changed = false
  for _, path in ipairs(split(spellfile)) do
    if is_outdated(path) and failed[path] ~= modified(path) then
      if pcall(vim.api.nvim_command, "silent mkspell! " .. vim.fn.fnameescape(path)) then
        changed = true
      else
        failed[path] = modified(path)
        warn(("the word list %s could not be compiled, so its words may be marked as typos"):format(path))
      end
    end
  end
  return changed
end

---@param buf integer
---@param spellfile string
---@return boolean ok
local function set_spellfile(buf, spellfile)
  -- Neovim only takes the characters of 'isfname' in these paths, which leaves out most accented letters. It checks them
  -- when the option is set and not later, so any character is allowed just for that moment
  local isfname, eventignore = vim.o.isfname, vim.o.eventignore
  vim.o.eventignore = "all"
  vim.o.isfname = "1-255"
  local ok = pcall(vim.api.nvim_set_option_value, "spellfile", spellfile, { buf = buf })
  vim.o.isfname = isfname
  vim.o.eventignore = eventignore
  return ok
end

--- Start managing the lists of a buffer
---@param buf integer
---@param languages string[] The ones it was checked in before the mode
function M.attach(buf, languages)
  if attached[buf] then
    return
  end
  -- Neovim reads this option from the current window, so vim.bo[buf] can give the value of another buffer
  local original = vim.api.nvim_buf_call(buf, function()
    return vim.bo.spellfile
  end)
  -- After a first zg Neovim fills the option with its default list. That is not a choice of the user, and it can be in
  -- another language
  local is_own = original ~= "" and original ~= default_list(languages[1])
  attached[buf] = { original = original, own = is_own and original or nil, positions = {} }
end

--- Use the lists for some languages, compiled again if needed
---@param buf integer
---@param languages string[] In the order of 'spelllang'. Words are added to the lists of the first one
---@param force? boolean Set them even if they are the last ones set here
function M.update(buf, languages, force)
  local state = attached[buf]
  local lists = {}
  local personal = default_list(languages[1])
  if state.own then
    table.insert(lists, state.own)
  elseif personal then
    -- Neovim only creates the folder when it chooses the file itself. pcall: without permission to create it, only adding
    -- words fails
    pcall(vim.fn.mkdir, vim.fs.dirname(personal), "p")
    table.insert(lists, escape(personal))
  end
  -- The user's own option can have several files, and words go to the first one
  local count = #split(lists[1] or "")
  local folder = M.project_folder(buf)
  state.positions = {
    personal = count > 0 and 1 or nil,
    project = folder and languages[1] and count + 1 or nil,
  }
  for _, language in ipairs(folder and languages or {}) do
    table.insert(lists, escape(vim.fs.joinpath(folder, language .. ".utf-8.add")))
  end

  local spellfile = table.concat(lists, ",")
  -- Before setting the option, which is when Neovim reads the compiled files
  local changed = compile(spellfile)
  if spellfile == state.applied and not changed and not force then
    return
  end
  state.applied = spellfile
  if not set_spellfile(buf, spellfile) then
    warn(("Neovim doesn't accept these word lists: %s"):format(spellfile))
  end
end

--- Whether a buffer has a list where words can be added
---@param buf integer
---@param name papermode.ListName
---@return boolean
function M.has(buf, name)
  local state = attached[buf]
  return state ~= nil and state.positions[name] ~= nil
end

--- Accept a word from now on, as zg does
---@param buf integer
---@param name papermode.ListName
---@param word? string The one under the cursor by default, for which the buffer has to be the current one
---@return boolean ok
---@return string? message Why it couldn't be done
function M.add(buf, name, word)
  if not attached[buf] then
    return false, "turn writing mode on before adding words"
  elseif not M.has(buf, name) then
    local folder = name == "project" and config.options.project_spell_dir
    local hint = folder and (". Create a folder named %s in the project and save the document"):format(folder) or ""
    return false, ("there is no %s list%s"):format(name, hint)
  elseif not word and vim.fn.expand("<cword>") == "" then
    return false, "there is no word under the cursor"
  end
  local position = attached[buf].positions[name]
  local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
    -- The number before the command, as in 2zg, is the position of the list
    if word then
      vim.api.nvim_cmd({ cmd = "spellgood", range = { position }, args = { word } }, {})
    else
      vim.cmd.normal({ position .. "zg", bang = true })
    end
  end)
  if not ok then
    -- Only Neovim's message, without the trace of the Lua code
    local reason = tostring(err):match("E%d+:[^\n]*") or err
    return false, ("%q could not be added to the %s list: %s"):format(word or vim.fn.expand("<cword>"), name, reason)
  end
  return true
end

--- The words in the lists of a buffer. The text files are read, because they are small and always up to date
---@param buf integer
---@return papermode.ListedWords
function M.words(buf)
  local listed = { accepted = {}, rejected = {} }
  local spellfile = vim.api.nvim_buf_call(buf, function()
    return vim.bo.spellfile
  end)
  for _, path in ipairs(split(spellfile)) do
    local ok, lines = pcall(vim.fn.readfile, path)
    for _, line in ipairs(ok and lines or {}) do
      -- Comments and settings start with # and /. Flags go after a slash, and ! is for the wrong words
      local word, flags = line:match("^([^#/][^/]*)/?(.*)$")
      if word and flags:find("!", 1, true) then
        listed.rejected[word] = true
      elseif word then
        table.insert(listed.accepted, word)
      end
    end
  end
  return listed
end

--- Give a buffer its previous lists back
---@param buf integer
function M.detach(buf)
  local state = attached[buf]
  if not state then
    return
  end
  attached[buf] = nil
  set_spellfile(buf, state.original)
end

return M
