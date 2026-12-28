-- What the other modules need to know about markdown: its parser, and the parts of the prose that are not words
-- HELP: :help vim.treesitter.get_parser()

local M = {}

---@class writing-mode.Span
---@field from integer First byte, 1-based
---@field to integer Last byte, included

--- The parser of a buffer with a markdown document, or nil when it holds something else or there is no parser
---@param buf integer
---@return vim.treesitter.LanguageTree?
function M.parser(buf)
  local filetype = vim.bo[buf].filetype
  local is_markdown = vim.tbl_contains({ "markdown", "quarto", "rmd", "pandoc" }, filetype)
    or vim.treesitter.language.get_lang(filetype) == "markdown"
  if not is_markdown then
    return nil
  end
  -- By name, because Quarto has no parser of its own. pcall: Neovim 0.11 raises an error when there is none
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
  return ok and parser or nil
end

--- The parts of a text that are not words, in order: code spans, formulas, shortcodes and attributes
---@param text string
---@return writing-mode.Span[]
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
