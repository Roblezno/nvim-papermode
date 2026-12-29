-- The grammar problems that the user doesn't want to see again. Each language has a file in the project's folder of word
-- lists and another in Neovim's data folder, with an entry in each line: the name of a rule that is turned off, or the
-- rule and the sentence of a single problem, as LTeX+ writes them. Deleting a line brings its problems back

local wordlists = require("papermode.wordlists")

local M = {}

---@param folder string
---@param language string As LTeX+ writes it. The regions share a file, as they do in the word lists
---@return string
local function file_in(folder, language)
  return vim.fs.joinpath(folder, language:match("^%a+") .. ".grammar")
end

---@param language string
---@return string
local function personal_file(language)
  return file_in(vim.fs.joinpath(vim.fn.stdpath("data"), "papermode"), language)
end

---@param buf integer
---@param language string
---@return string?
local function project_file(buf, language)
  local folder = wordlists.project_folder(buf)
  return folder and file_in(folder, language)
end

--- The entries of a file, or none if it doesn't exist
---@param path string
---@return string[]
local function read(path)
  if not vim.uv.fs_stat(path) then
    return {}
  end
  local entries = {}
  for _, line in ipairs(vim.fn.readfile(path)) do
    line = vim.trim(line)
    if line ~= "" then
      table.insert(entries, line)
    end
  end
  return entries
end

--- What is dismissed in a document. The files are read each time, because a pull or the user can have changed them
---@param buf integer
---@param language string
---@return { rules: string[], sentences: string[] }
function M.get(buf, language)
  local result = { rules = {}, sentences = {} }
  for _, path in pairs({ personal = personal_file(language), project = project_file(buf, language) }) do
    -- pcall: a file that can't be read must not stop the check
    local ok, entries = pcall(read, path)
    for _, entry in ipairs(ok and entries or {}) do
      if not vim.startswith(entry, "{") then
        table.insert(result.rules, entry)
      elseif pcall(vim.json.decode, entry) then
        -- LTeX+ doesn't check anything with a broken one, such as those that a conflict in git can leave
        table.insert(result.sentences, entry)
      end
    end
  end
  return result
end

--- Save entries, in the project if it has a folder for them, or in the personal file
---@param buf integer
---@param language string
---@param entries string[]
---@return string? path Where they are, or nil if they couldn't be saved
---@return string? message Why they couldn't
function M.add(buf, language, entries)
  local path = project_file(buf, language) or personal_file(language)
  local ok, err = pcall(function()
    local lines = read(path)
    for _, entry in ipairs(entries) do
      if not vim.tbl_contains(lines, entry) then
        table.insert(lines, entry)
      end
    end
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    if vim.fn.writefile(lines, path) ~= 0 then
      error("it can't be written", 0)
    end
  end)
  if not ok then
    return nil, ("%s could not be changed: %s"):format(path, err)
  end
  return path
end

return M
