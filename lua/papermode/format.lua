-- Wraps the prose of a markdown document to the configured width. Only the space between words is replaced, so the text
-- can't change, and the cursor and the marks stay where they were
-- HELP: :help nvim_buf_set_text()

local config = require("papermode.config")
local markdown = require("papermode.markdown")

local M = {}

---@class papermode.Block
---@field first integer 1-based line
---@field last integer 1-based line, included
---@field col integer Byte where the text starts in the first line, after the indent and the list or quote markers
---@field in_list boolean Whether it is inside a list item

---@class papermode.Word
---@field text string
---@field row integer 0-based line
---@field from integer Byte where it starts
---@field to integer Byte after its end
---@field glued boolean Never the first word of a line
---@field verbatim boolean The space before it is part of a code span, a formula or similar

-- LaTeX commands and shortcodes that are a block of their own when alone in a line
local block_commands = { newpage = true, pagebreak = true, clearpage = true, cleardoublepage = true }

-- Words that markdown or Pandoc would read as something else at the start of a line: a list, a heading, a quote...
local line_start_patterns = {
  "^[-+*]$",
  "^#+$",
  "^>",
  "^|",
  "^:+$",
  "^:::",
  "^[-=]+$",
  "^```",
  "^~~~",
  "^~$", -- definitions
  "^%*%*%*+$", -- horizontal rules
  "^___+$",
  "^%(?#?%d*[.)]$", -- 1. 1) (1) #.
  "^%(?%a[.)]$", -- a. a) (a)
  "^%(?[ivxlcdm]+[.)]$", -- roman numerals
  "^%(?[IVXLCDM]+[.)]$",
  "^%(@[%w_-]*%)$", -- numbered examples: (@) (@name)
  "^</?%a[%w-]*/?>?$", -- HTML tags
  "^<[!?]", -- HTML comments and declarations
  "^%[%^[^%]]+%]", -- footnotes: inside the text of another one, it would end it
}

-- Pandoc's lists that the markdown parser takes for prose, with the space after the marker
local list_patterns = {
  "^%(?%d+[.)][ \t]+", -- 2. 2) (2)
  "^#%.[ \t]+",
  "^%(?%l[.)][ \t]+", -- a. a) (a)
  "^%(?[ivxlcdm]+[.)][ \t]+", -- roman numerals
  "^%(?[IVXLCDM][IVXLCDM]+[.)][ \t]+",
  "^%(?%u%)[ \t]+", -- A) (A)
  "^%u%.[ \t][ \t]+", -- A. needs two spaces, which tells it from the initial of a name
  "^%(@[%w_-]*%)[ \t]+", -- numbered examples: (@) (@name)
}

--- The marker of a list item at the start of a text, and the space after it
---@param text string
---@return string?
local function find_list_marker(text)
  for _, pattern in ipairs(list_patterns) do
    -- An item can be empty, without a space after the marker
    local marker = (text .. " "):match(pattern)
    if marker then
      return marker:sub(1, #text)
    end
  end
end

---@param text string
---@return boolean
local function breaks_line_start(text)
  for _, pattern in ipairs(line_start_patterns) do
    if text:find(pattern) then
      return true
    end
  end
  return false
end

--- The paragraphs of a document, in order. Headings, tables, code cells and the YAML header are not paragraphs
---@param parser vim.treesitter.LanguageTree
---@param source string[] Lines of the document
---@return papermode.Block[]
local function find_blocks(parser, source)
  local blocks = {}
  ---@param node TSNode
  ---@param in_list boolean
  local function visit(node, in_list)
    local kind = node:type()
    if kind == "paragraph" then
      local row, col, end_row, end_col = node:range()
      -- It ends at the start of the next line, or after that line's indent and quote markers
      local ends_before = (source[end_row + 1] or ""):sub(1, end_col):find("^[%s>]*$") ~= nil
      local last = ends_before and end_row or end_row + 1
      table.insert(blocks, { first = row + 1, last = last, col = col, in_list = in_list })
    elseif kind ~= "setext_heading" then
      for child in node:iter_children() do
        visit(child, in_list or kind == "list_item")
      end
    end
  end
  -- Without arguments it doesn't parse the languages inside the document, which are not needed
  for _, tree in pairs(parser:parse() or {}) do
    visit(tree:root(), false)
  end
  return blocks
end

--- Whether a paragraph is one of the Pandoc tables that the markdown parser doesn't know
---@param lines string[] Lines of the document
---@param block papermode.Block
---@return boolean
local function is_table(lines, block)
  for i = block.first, block.last do
    if lines[i]:find("^%s*[-+=|:%s]+$") and lines[i]:find("[-=][-=]") then
      return true
    end
  end
  -- Simple tables have a ruler above or below the rows, with a gap between columns: "-----  -----"
  for _, i in ipairs({ block.first - 1, block.last + 1 }) do
    if lines[i] and lines[i]:find("^[-%s]+$") and lines[i]:find("%-%-%s+%-%-") then
      return true
    end
  end
  return false
end

--- Lines that have to stay as they are, even in the middle of a paragraph
---@param text string Line without its indent and quote markers
---@return boolean
local function is_fixed(text)
  local command = text:match("^\\(%a+)%s*$")
  return text:find("^:::") ~= nil -- fenced divs
    or text:find("^|") ~= nil -- line blocks
    or text:find("^%%%s") ~= nil -- Pandoc's title block
    or text:find("^{{[<%%].*[>%%]}}%s*$") ~= nil -- shortcodes
    or text:find("^%$%$.*%$%$%s*{?[^{}]*}?%s*$") ~= nil -- formulas in one line
    or (command ~= nil and block_commands[command] == true)
end

---@class papermode.Line
---@field row integer 0-based line
---@field col integer Byte where its text starts
---@field text string

--- Split consecutive lines into words
---@param lines papermode.Line[]
---@return papermode.Word[]
local function split_words(lines)
  local texts = {}
  for i, line in ipairs(lines) do
    texts[i] = line.text
  end
  local spans = markdown.find_spans(table.concat(texts, "\n"))

  local words = {} ---@type papermode.Word[]
  local offset = 0 -- of the line, in the joined text
  local span = 1
  for _, line in ipairs(lines) do
    for from, text in line.text:gmatch("()([^ \t]+)") do
      local start = offset + from
      while spans[span] and spans[span].to < start do
        span = span + 1
      end
      local verbatim = spans[span] ~= nil and spans[span].from < start
      local previous = words[#words]
      -- A backslash at the end of a line is a line break in the document
      local after_backslash = previous ~= nil and #previous.text:match("\\*$") % 2 == 1
      table.insert(words, {
        text = text,
        row = line.row,
        from = line.col + from - 1,
        to = line.col + from - 1 + #text,
        glued = verbatim or after_backslash or breaks_line_start(text),
        verbatim = verbatim,
      })
    end
    offset = offset + #line.text + 1
  end
  return words
end

---@class papermode.Edit
---@field row integer
---@field col integer
---@field end_row integer
---@field end_col integer
---@field text string[]

--- Work out the space between the words of some consecutive lines
---@param lines papermode.Line[]
---@param source string[] Lines of the document
---@param prefix string Indent and quote markers of the lines after the first one
---@param edits papermode.Edit[] Where the changes are added
local function wrap(lines, source, prefix, edits)
  local words = split_words(lines)
  local width = config.options.width
  local display = vim.fn.strdisplaywidth
  local column = lines[1] and display(source[lines[1].row + 1]:sub(1, lines[1].col)) or 0

  local i = 1
  while i <= #words do
    -- A word and the ones glued to it move together
    local last = i
    local gaps = {} ---@type table<integer, string>
    local size = display(words[i].text)
    while words[last + 1] and words[last + 1].glued do
      local previous, word = words[last], words[last + 1]
      last = last + 1
      local keep = word.verbatim and previous.row == word.row
      gaps[last] = keep and source[word.row + 1]:sub(previous.to + 1, word.from) or " "
      size = size + display(gaps[last]) + display(word.text)
    end

    if i > 1 then
      if column + 1 + size > width then
        gaps[i] = "\n" .. prefix
        column = display(prefix) + size
      else
        gaps[i] = " "
        column = column + 1 + size
      end
    else
      column = column + size
    end

    for n = i, last do
      local gap, previous, word = gaps[n], words[n - 1], words[n]
      if gap then
        local current = previous.row == word.row and source[word.row + 1]:sub(previous.to + 1, word.from)
          or source[previous.row + 1]:sub(previous.to + 1) .. "\n" .. source[word.row + 1]:sub(1, word.from)
        if current ~= gap then
          table.insert(edits, {
            row = previous.row,
            col = previous.to,
            end_row = word.row,
            end_col = word.from,
            text = vim.split(gap, "\n", { plain = true }),
          })
        end
      end
    end
    i = last + 1
  end
end

---@param text string
---@return integer
local function count_math_fences(text)
  local _, count = text:gsub("%$%$", "")
  return count
end

--- Lines between \begin{...} and \end{...}. Blank lines split them into several paragraphs, so they are looked for in
--- all of them, in order
---@param blocks papermode.Block[]
---@param source string[]
---@return table<integer, true>
local function find_environments(blocks, source)
  local inside = {}
  local name ---@type string?
  for _, block in ipairs(blocks) do
    for i = block.first, block.last do
      name = name or source[i]:match("^[%s>]*\\begin{([^{}]+)}")
      if name then
        inside[i] = true
        if source[i]:find("\\end{" .. name .. "}", 1, true) then
          name = nil
        end
      end
    end
  end
  return inside
end

---@param block papermode.Block
---@param source string[]
---@param environments table<integer, true>
---@param edits papermode.Edit[]
---@param from integer 1-based line of the paragraph where the changes can start
local function wrap_block(block, source, environments, edits, from)
  if is_table(source, block) then
    return
  end
  -- The next lines keep the quote markers, and line up with the text of a list item
  local first_prefix = source[block.first]:sub(1, block.col)
  local block_prefix = first_prefix:gsub("[^>%s]", " ")
  local _, quotes = block_prefix:gsub(">", "")
  local prefix = block_prefix
  -- As in Pandoc: a paragraph is a list from its first line or not at all, except inside another list
  local can_be_list = block.in_list or find_list_marker(source[block.first]:sub(block.col + 1)) ~= nil

  local pending = {} ---@type papermode.Line[]
  local function flush()
    wrap(pending, source, prefix, edits)
    pending = {}
  end

  local in_math = false
  for i = block.first, block.last do
    local line = source[i]
    local col = block.col
    if i > block.first then
      col = #line:match("^[ \t]*")
      for _ = 1, quotes do
        local marker = line:match("^>[ \t]*", col + 1)
        col = col + (marker and #marker or 0)
      end
    end
    local text = line:sub(col + 1)

    -- Also above the line where the changes start: the lines below belong to the last item
    local list_marker = can_be_list and not in_math and not environments[i] and find_list_marker(text) or nil
    if list_marker then
      flush()
      local own = line:sub(1, col):gsub("[^>%s]", " ")
      local _, own_quotes = own:gsub(">", "")
      -- The next lines of the item line up with its text
      prefix = (own_quotes == quotes and own or block_prefix) .. list_marker:gsub("%S", " ")
    end

    local fence = count_math_fences(text) % 2 == 1
    if in_math or fence or environments[i] or is_fixed(text) then
      flush()
      in_math = in_math ~= fence
    elseif i >= from then
      -- Definitions and footnotes can follow a line of text
      local marker = list_marker or text:match("^[:~][ \t]+") or text:match("^%[%^[^%]]+%]:[ \t]*")
      if marker then
        flush()
        prefix = list_marker and prefix or block_prefix
        -- Out of the text, to keep the space after it
        col = col + #marker
        text = text:sub(#marker + 1)
      end
      table.insert(pending, { row = i - 1, col = col, text = text })
      -- Two spaces or a backslash at the end of a line are a line break in the document
      if text:find("  $") or #text:match("\\*$") % 2 == 1 then
        flush()
      end
    end
  end
  flush()
end

--- Drop the change that would remove the space just typed before the cursor
---@param edits papermode.Edit[]
---@param buf integer
---@return papermode.Edit[]
local function keep_typed_space(edits, buf)
  if buf ~= vim.api.nvim_get_current_buf() or vim.api.nvim_get_mode().mode:sub(1, 1) ~= "i" then
    return edits
  end
  local row, col = unpack(vim.api.nvim_win_get_cursor(0))
  row = row - 1
  return vim.tbl_filter(function(edit)
    local after_start = row > edit.row or (row == edit.row and col > edit.col)
    local before_end = row < edit.end_row or (row == edit.end_row and col <= edit.end_col)
    return not (after_start and before_end)
  end, edits)
end

---@param buf integer
---@param select fun(block: papermode.Block): integer? Line where the changes to a paragraph can start; nil skips it
---@return boolean ok
---@return string? message Why it couldn't be done
local function format_blocks(buf, select)
  if not vim.bo[buf].modifiable then
    return false, "the buffer is not modifiable"
  end
  local parser = markdown.parser(buf)
  if not parser then
    return false, "only markdown documents can be formatted"
  end

  local source = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local blocks = find_blocks(parser, source)
  local environments = find_environments(blocks, source)

  local edits = {} ---@type papermode.Edit[]
  -- strdisplaywidth() measures tabs with the options of the current window
  vim.api.nvim_buf_call(buf, function()
    for _, block in ipairs(blocks) do
      local from = select(block)
      if from then
        wrap_block(block, source, environments, edits, from)
      end
    end
  end)
  edits = keep_typed_space(edits, buf)
  -- From the end, so the positions of the remaining ones stay valid
  for i = #edits, 1, -1 do
    local edit = edits[i]
    vim.api.nvim_buf_set_text(buf, edit.row, edit.col, edit.end_row, edit.end_col, edit.text)
  end
  return true
end

--- Whether the buffer holds a document that can be formatted
---@param buf integer
---@return boolean
function M.is_supported(buf)
  return markdown.parser(buf) ~= nil
end

--- The first line of the paragraph that a line belongs to. A line of anything else, such as a heading, is on its own
---@param buf integer
---@param line integer 1-based
---@return integer
function M.paragraph_start(buf, line)
  local source = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local parser = markdown.parser(buf)
  if parser then
    for _, block in ipairs(find_blocks(parser, source)) do
      if block.first <= line and line <= block.last then
        return block.first
      end
    end
    return line
  end
  -- In other documents, such as LaTeX, only blank lines separate paragraphs
  while line > 1 and source[line]:find("%S") and source[line - 1]:find("%S") do
    line = line - 1
  end
  return line
end

--- Wrap the paragraphs that have some line in any of the ranges
---@param buf integer
---@param ranges { [1]: integer, [2]: integer }[] First and last line of each one, 1-based and included
---@return boolean ok
---@return string? message Why it couldn't be done
function M.format_ranges(buf, ranges)
  return format_blocks(buf, function(block)
    for _, range in ipairs(ranges) do
      if block.last >= range[1] and block.first <= range[2] then
        return block.first
      end
    end
  end)
end

--- Wrap a line and what follows it in its paragraph. The lines above don't move
---@param buf integer
---@param line integer 1-based
function M.format_from(buf, line)
  format_blocks(buf, function(block)
    return block.first <= line and line <= block.last and line or nil
  end)
end

--- Wrap the paragraphs of a buffer, or only the ones that have some line in a range
---@param buf integer
---@param first? integer 1-based line, the first one by default
---@param last? integer 1-based line, included, the last one by default
---@return boolean ok
---@return string? message Why it couldn't be done
function M.format(buf, first, last)
  return M.format_ranges(buf, { { first or 1, last or vim.api.nvim_buf_line_count(buf) } })
end

return M
