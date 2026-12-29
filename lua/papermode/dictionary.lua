-- The words of the spelling dictionaries, to complete the one being typed. Neovim can only list them in a window, which
-- takes a moment with the largest ones, so another Neovim does it in the background (dictionary_dump.lua)
-- HELP: :help :spelldump, :help vim.system()

local spelling = require("papermode.spelling")
local wordlists = require("papermode.wordlists")

local M = {}

---@class papermode.Dictionary
---@field words? string One word per line, in the order of M.fold(); nil while it loads
---@field waiting fun()[] What to do when it has loaded

---@type table<string, papermode.Dictionary>
local dictionaries = {}

-- Letters of the languages written in the Latin alphabet, without their accents
local plain_letters = {} ---@type table<string, string>
for plain, accented in pairs({
  a = "áàâäãåāăąÁÀÂÄÃÅĀĂĄ",
  c = "çćčĉċÇĆČĈĊ",
  d = "ďđĎĐ",
  e = "éèêëēĕėęěÉÈÊËĒĔĖĘĚ",
  g = "ğĝġģĞĜĠĢ",
  h = "ĥħĤĦ",
  i = "íìîïĩīĭįıÍÌÎÏĨĪĬĮİ",
  j = "ĵĴ",
  k = "ķĶ",
  l = "ĺľļłĹĽĻŁ",
  n = "ñńňņÑŃŇŅ",
  o = "óòôöõøōŏőÓÒÔÖÕØŌŎŐ",
  r = "ŕřŗŔŘŖ",
  s = "śšşŝșŚŠŞŜȘ",
  t = "ťţțŧŤŢȚŦ",
  u = "úùûüũūŭůűųÚÙÛÜŨŪŬŮŰŲ",
  w = "ŵŴ",
  y = "ýÿŷÝŸŶ",
  z = "źžżŹŽŻ",
}) do
  for letter in accented:gmatch("[\192-\255][\128-\191]*") do
    plain_letters[letter] = plain
  end
end

--- A word in lower case and without accents, which is how words are compared and sorted
---@param word string
---@return string
function M.fold(word)
  if word:find("[\128-\255]") then
    word = word:gsub("[\192-\255][\128-\191]*", plain_letters)
    -- tolower() is slower, and only needed for the other alphabets
    if word:find("[\128-\255]") then
      return vim.fn.tolower(word)
    end
  end
  return word:lower()
end

--- The dictionaries to read, as a name for their set. It changes when one is installed
---@param spelllang string
---@return string
local function key_of(spelllang)
  return spelllang .. "\n" .. table.concat(vim.api.nvim_get_runtime_file("spell/*.spl", true), "\n")
end

---@param spelllang string
---@param dictionary papermode.Dictionary
local function load(spelllang, dictionary)
  ---@param words string
  ---@param problem? string
  local function finish(words, problem)
    -- Also after a problem, so it is not tried again with each letter
    dictionary.words = words
    if problem then
      vim.notify("Papermode: the dictionary words could not be read: " .. problem, vim.log.levels.WARN)
    end
    local waiting = dictionary.waiting
    dictionary.waiting = {}
    for _, callback in ipairs(waiting) do
      callback()
    end
  end

  local script = vim.api.nvim_get_runtime_file("lua/papermode/dictionary_dump.lua", false)[1]
  local command = { vim.v.progpath, "--clean", "--headless", "-n", "-l", script, spelllang }
  for _, folder in ipairs(vim.api.nvim_get_runtime_file("spell", true)) do
    table.insert(command, vim.fs.dirname(folder))
  end
  local ok, err = pcall(
    vim.system,
    command,
    { text = true, timeout = 60000 },
    vim.schedule_wrap(function(result)
      if result.code == 0 then
        finish(result.stdout)
      else
        finish("", vim.trim(result.stderr) ~= "" and vim.trim(result.stderr) or ("exit code " .. result.code))
      end
    end)
  )
  if not ok then
    finish("", tostring(err))
  end
end

--- Where the first line that is not before a folded text starts
---@param words string
---@param folded string
---@return integer
local function lower_bound(words, folded)
  -- Both are always starts of lines, or the end of the text
  local low, high = 1, #words + 1
  while low < high do
    local start = math.floor((low + high) / 2)
    while start > low and words:byte(start - 1) ~= 10 do
      start = start - 1
    end
    local stop = words:find("\n", start, true) or #words + 1
    if M.fold(words:sub(start, stop - 1)) < folded then
      low = stop + 1
    else
      high = start
    end
  end
  return low
end

--- A word with the capitals of what has been typed: Inves gives Investigar, and INVES gives INVESTIGAR
---@param word string
---@param prefix string
---@return string
local function match_case(word, prefix)
  local first = vim.fn.strcharpart(prefix, 0, 1)
  if first == vim.fn.tolower(first) then
    return word
  elseif vim.fn.strchars(prefix) > 1 and prefix == vim.fn.toupper(prefix) then
    return vim.fn.toupper(word)
  end
  return vim.fn.toupper(vim.fn.strcharpart(word, 0, 1)) .. vim.fn.strcharpart(word, 1)
end

---@param words string
---@param prefix string
---@param limit integer
---@param listed papermode.ListedWords
---@return string[]
local function search(words, prefix, limit, listed)
  local folded = M.fold(prefix)
  -- Accents that have been typed do count: "análi" is not "anali"
  local exact = prefix:find("[\128-\255]") and vim.fn.tolower(prefix) or nil
  local by_length = {} ---@type table<integer, string[]>
  local count, longest = 0, math.huge
  local seen = { [prefix] = true }

  ---@param word string
  local function add(word)
    if seen[word] or listed.rejected[word] or (exact and not vim.startswith(vim.fn.tolower(word), exact)) then
      return
    end
    seen[word] = true
    by_length[#word] = by_length[#word] or {}
    table.insert(by_length[#word], word)
    count = count + 1
    -- A few letters can start thousands of words. Once there are enough short ones, the longer ones are left out
    if count > limit then
      longest = 0
      for length in pairs(by_length) do
        longest = math.max(longest, length)
      end
      if count - #by_length[longest] >= limit then
        count = count - #by_length[longest]
        by_length[longest] = nil
        longest = longest - 1
      end
    end
  end

  for _, word in ipairs(listed.accepted) do
    if vim.startswith(M.fold(word), folded) then
      add(word)
    end
  end
  -- No letter has the byte 255, so that is the end of the words with the prefix
  local position, after = lower_bound(words, folded), lower_bound(words, folded .. "\255")
  while position < after do
    local stop = words:find("\n", position, true) or #words + 1
    if stop - position <= longest then
      add(words:sub(position, stop - 1))
    end
    position = stop + 1
  end

  local lengths = vim.tbl_keys(by_length)
  table.sort(lengths)
  local found = {}
  for _, length in ipairs(lengths) do
    for _, word in ipairs(by_length[length]) do
      if #found == limit then
        return found
      end
      table.insert(found, match_case(word, prefix))
    end
  end
  return found
end

--- The dictionaries of a language, which start loading the first time
---@param spelllang string
---@return papermode.Dictionary
local function get(spelllang)
  local key = key_of(spelllang)
  local dictionary = dictionaries[key]
  if not dictionary then
    dictionary = { waiting = {} }
    dictionaries[key] = dictionary
    load(spelllang, dictionary)
  end
  return dictionary
end

--- Start loading the dictionaries of a buffer, so they are ready when their words are needed
---@param buf integer
function M.prepare(buf)
  get(spelling.lang(buf))
end

--- Find the words that start like a text, in the languages of a buffer and in its word lists. Accents and capitals that
--- are missing in the text don't matter. The first time, the dictionaries are read in the background
---@param buf integer
---@param prefix string
---@param limit integer Most words to find. The shortest ones are kept
---@param on_found fun(words: string[]) Called at once if the dictionaries are ready
---@return fun() cancel For a search that is still waiting for the dictionaries
function M.find(buf, prefix, limit, on_found)
  local dictionary = get(spelling.lang(buf))
  local listed = wordlists.words(buf)
  local cancelled = false
  local function answer()
    if not cancelled then
      on_found(search(dictionary.words, prefix, limit, listed))
    end
  end
  if dictionary.words then
    answer()
  else
    table.insert(dictionary.waiting, answer)
  end
  return function()
    cancelled = true
  end
end

return M
