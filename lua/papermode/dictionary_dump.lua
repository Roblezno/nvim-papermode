-- Prints the words of the spelling dictionaries, sorted for the searches of dictionary.lua, which runs this in another
-- Neovim: nvim -l dictionary_dump.lua <spelllang> <folder with a spell folder>...
-- HELP: :help -l, :help :spelldump, :help spell-wordlist-format

-- Neovim offers to download a missing dictionary, and nobody would see the question here
vim.o.eventignore = "SpellFileMissing"
local plugin = vim.fs.dirname(vim.fs.dirname(vim.fs.dirname(vim.fs.abspath(arg[0]))))
local folders = vim.list_extend({ plugin }, arg, 2)
vim.o.runtimepath = table.concat(
  vim.tbl_map(function(folder)
    return (folder:gsub("[\\,]", "\\%0"))
  end, folders),
  ","
)
local fold = require("papermode.dictionary").fold

-- The language first, or Neovim would also read the English dictionary
vim.bo.spelllang = arg[1]
vim.wo.spell = true
-- It fails when no language has a dictionary, and then there are no words
if not pcall(vim.api.nvim_command, "silent spelldump") then
  return
end

-- Each word goes after its folded form, so sorting the texts sorts the words by it
local entries, seen = {}, {}
for _, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
  -- Comments and settings start with # and /. Flags go after a slash: ! is a wrong word and ? a rare one
  local word, flags = line:match("^([^#/][^/]*)/?(.*)$")
  -- The 's of English would double the list, and is quick to type
  if word and not seen[word] and not flags:find("[!?]") and not word:find("'s$") then
    seen[word] = true
    table.insert(entries, fold(word) .. "\1" .. word)
  end
end
table.sort(entries)
for i, entry in ipairs(entries) do
  entries[i] = entry:match("\1(.*)")
end
io.stdout:write(table.concat(entries, "\n"))
