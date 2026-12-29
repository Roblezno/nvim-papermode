-- What the other modules need to know about markdown: its parser, which lines are prose, and the parts of
-- the prose that are not words
-- HELP: :help vim.treesitter.get_parser()

local M = {}

---@class papermode.Span
---@field from integer First byte, 1-based
---@field to integer Last byte, included

--- Whether a buffer holds a markdown document, Quarto's included
---@param buf integer
---@return boolean
function M.is_markdown(buf)
  local filetype = vim.bo[buf].filetype
  return vim.tbl_contains({ "markdown", "quarto", "rmd", "pandoc" }, filetype)
    or vim.treesitter.language.get_lang(filetype) == "markdown"
end

--- The parser of a buffer with a markdown document, or nil when it holds something else or there is no parser
---@param buf integer
---@return vim.treesitter.LanguageTree?
function M.parser(buf)
  if not M.is_markdown(buf) then
    return nil
  end
  -- By name, because Quarto has no parser of its own
  local parser = vim.treesitter.get_parser(buf, "markdown")
  return parser
end

--- Whether a line is inside a code cell or the YAML header. The lines that open and close them are not
---@param buf integer
---@param row integer 0-based
---@return boolean
local function is_code(buf, row)
  local parser = M.parser(buf)
  -- Without arguments it doesn't parse the languages inside the document, which are not needed
  local tree = parser and (parser:parse() or {})[1]
  local node = tree and tree:root():descendant_for_range(row, 0, row, 0)
  while node do
    local kind = node:type()
    local first, _, last, last_col = node:range()
    if kind == "minus_metadata" or kind == "plus_metadata" then
      -- It ends at the start of the line after the one that closes it
      return first < row and row < (last_col > 0 and last or last - 1)
    elseif kind == "fenced_code_block" then
      for child in node:iter_children() do
        local child_row = child:range()
        if child:type() == "fenced_code_block_delimiter" and child_row > first then
          return first < row and row < child_row
        end
      end
      -- Not closed yet: everything after the first line is code
      return first < row
    end
    node = node:parent()
  end
  return false
end

--- Whether a line is prose. In documents that are not markdown, or without its parser, every line is
---@param buf integer
---@param row integer 0-based
---@return boolean
function M.is_prose(buf, row)
  return not is_code(buf, row)
end

--- The parts of a text that are not words, in order: code spans, formulas, shortcodes and attributes
---@param text string
---@return papermode.Span[]
function M.find_spans(text)
  local spans = {}
  local pos = 1
  while true do
    local start = text:find("[\\`$({%[%])]", pos)
    if not start then
      return spans
    end
    local char = text:sub(start, start)
    local stop ---@type integer?
    if char == "\\" then
      -- Skip the escaped character
      pos = start + 2
    elseif char == "`" then
      local ticks = text:match("^`+", start)
      pos = start + #ticks
      -- Closed by the same number of backticks
      local from = pos
      while not stop do
        local s, e = text:find("`+", from)
        if not s then
          break
        end
        if e - s + 1 == #ticks then
          stop = e
        end
        from = e + 1
      end
    elseif char == "$" then
      if text:sub(start, start + 1) == "$$" then
        _, stop = text:find("$$", start + 2, true)
        pos = start + 2
      else
        pos = start + 1
        -- Pandoc's rule, which tells a formula from a price: no space inside the dollars, no digit after them
        if text:find("^%S", pos) then
          local from = pos
          while not stop do
            local s = text:find("$", from, true)
            if not s then
              break
            end
            if text:find("^[^%s\\]", s - 1) and not text:find("^%d", s + 1) then
              stop = s
            end
            from = s + 1
          end
        end
      end
    elseif char == "{" then
      pos = start + 1
      local before = start > 1 and text:sub(start - 1, start - 1) or ""
      if text:find("^{{[<%%]", start) then
        _, stop = text:find("[>%%]}}", start)
      elseif text:find("^{[#.]", start) or before == "]" or before == ")" or before == "`" then
        _, stop = text:find("^{[^{}]*}", start)
      end
    else
      pos = start + 1
    end
    if stop then
      table.insert(spans, { from = start, to = stop })
      pos = stop + 1
    end
  end
end

return M
