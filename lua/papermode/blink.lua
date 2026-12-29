-- Source for blink.cmp with the words of the spelling dictionaries. They come after the words of the document, and only in
-- prose with writing mode on. blink.cmp loads this file, through the provider in blink_opts()
-- HELP: :help blink-cmp

local completion = require("papermode.completion")
local dictionary = require("papermode.dictionary")

-- With fewer letters there are too many words to be of any use
local min_letters = 3
-- As many as blink.cmp shows by default
local max_words = 200
-- blink.cmp doesn't look for words in larger buffers
local max_buffer_size = 200000

local M = {}

---@return table
function M.new()
  return setmetatable({}, { __index = M })
end

---@return boolean
function M:enabled()
  return completion.in_prose()
end

--- The words that blink.cmp's own buffer source offers: the ones in the visible buffers
---@return table<string, true>
local function visible_words()
  local words, done = {}, {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if not done[buf] and vim.bo[buf].buftype ~= "nofile" then
      done[buf] = true
      if vim.api.nvim_buf_get_offset(buf, vim.api.nvim_buf_line_count(buf)) <= max_buffer_size then
        local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
        -- Signs such as « ¿ — “ are not part of a word, but Lua can't tell them from the accented letters
        text = text:gsub("\194[\128-\191]", " "):gsub("\226\128[\128-\191]", " ")
        for word in text:gmatch("[%w_\128-\255][%w_\128-\255-]*") do
          words[word] = true
        end
      end
    end
  end
  return words
end

---@param ctx table The context of blink.cmp: the line, the cursor and how the menu was opened
---@param callback fun(response: table)
---@return fun()? cancel
function M:get_completions(ctx, callback)
  ---@param items table[]
  local function respond(items)
    -- Incomplete, so it asks again with each letter: more of them can match words that were left out
    callback({ items = items, is_incomplete_forward = true, is_incomplete_backward = true })
  end

  local row, col = ctx.cursor[1] - 1, ctx.cursor[2]
  local start = ctx.bounds.start_col - 1
  local typed = ctx.line:sub(start + 1, col)
  if vim.fn.strchars(typed) < min_letters then
    return respond({})
  end
  -- blink.cmp also asks while its menu is kept closed. Those words would never be seen, but it is a good moment to get the
  -- dictionaries ready
  if completion.is_quiet() and ctx.trigger.initial_kind ~= "manual" then
    dictionary.prepare(ctx.bufnr)
    return respond({})
  end

  return dictionary.find(ctx.bufnr, typed, max_words, function(words)
    local in_document = vim.list_contains(ctx.providers, "buffer") and visible_words() or {}
    local lower = vim.fn.tolower(typed)
    local items = {}
    for i, word in ipairs(words) do
      local same_accents = vim.startswith(vim.fn.tolower(word), lower)
      if not (in_document[word] and same_accents) then
        table.insert(items, {
          label = word,
          kind = vim.lsp.protocol.CompletionItemKind.Text,
          -- blink.cmp filters again and does mind the accents, so it gets the start of the word as it was typed
          filterText = typed .. vim.fn.strcharpart(word, vim.fn.strchars(typed)),
          sortText = ("%04d"):format(i),
          -- The buffer source finds a word with other accents too, but among the last ones. This puts it back at the top
          score_offset = in_document[word] and 8 or 0,
          textEdit = {
            newText = word,
            range = { start = { line = row, character = start }, ["end"] = { line = row, character = col } },
          },
        })
      end
    end
    respond(items)
  end)
end

return M
