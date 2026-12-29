-- Hides from the spell checker the parts of a document that are not words: code, formulas, citations, links... Each one
-- gets an extmark with `spell = false`, which works with treesitter and with regex syntax
-- HELP: :help nvim_buf_set_extmark(), :help spell-syntax

local config = require("papermode.config")
local markdown = require("papermode.markdown")

local M = {}

local namespace = vim.api.nvim_create_namespace("papermode.ignore")

-- Milliseconds between a change and the update of the ignored spans. Changes made meanwhile share the same update
local min_delay = 100

-- In very long documents updates are slower, so they are spaced out: the delay is this many times what the last one took
local delay_factor = 10

---@class papermode.IgnoreState
---@field pending boolean Whether an update is on its way
---@field delay integer Milliseconds to wait before the next update
---@field synmaxcol? integer 'synmaxcol' from before the mode; nil if it was not changed

---@type table<integer, papermode.IgnoreState>
local attached = {}

-- Patterns of the user that raised an error. They are left out from then on
local broken = {} ---@type table<string, true>

-- Blocks without prose
local ignored_nodes = {
  fenced_code_block = true,
  indented_code_block = true,
  link_reference_definition = true,
  minus_metadata = true, -- YAML header
  plus_metadata = true, -- TOML header
}

-- Blocks with prose, which can have ignored spans
local text_nodes = { inline = true, pipe_table_cell = true, html_block = true }

-- Ignored in the prose, along with the spans of markdown.lua. Each pattern goes after a text that all its matches have:
-- looking for that first is much faster, and most paragraphs have none
local patterns = {
  { "@", "[%w._+-]+@[%w-]+%.[%w.-]+" }, -- email addresses
  { "@", "@[%w_\128-\255][%w_\128-\255:.#$%%&+?~/-]*" }, -- citations and cross-references: @key
  { "@{", "@%b{}" }, -- @{key}
  { "](", "%]%b()" }, -- where a link goes, but not its text
  { "://", "%a+://[^%s<>)]+" },
  { "www.", "www%.[^%s<>)]+" },
  { "[^", "%[%^[^%]%s]+%]" }, -- footnote marks
  { "<", "</?%a[^<>]*>" }, -- HTML tags
  { "\\begin", "\\begin%b{}" },
  { "\\end", "\\end%b{}" },
  { "\\", "\\%a+" }, -- names of LaTeX commands
}

-- The rest of the LaTeX environments, such as itemize, have prose inside
local math_environments = {
  align = true,
  alignat = true,
  array = true,
  displaymath = true,
  eqnarray = true,
  equation = true,
  flalign = true,
  gather = true,
  math = true,
  multline = true,
  tikzpicture = true,
}

---@class papermode.Range 0-based position, with the end not included
---@field row integer
---@field col integer
---@field end_row integer
---@field end_col integer

---@param text string
---@param pattern string
---@param spans papermode.Span[] Where the matches are added
local function find_pattern(text, pattern, spans)
  local pos = 1
  while pos <= #text do
    local from, to = text:find(pattern, pos)
    if not (from and to) then
      return
    end
    -- A pattern such as "a*" also matches nothing
    if to >= from then
      table.insert(spans, { from = from, to = to })
    end
    -- string.find() takes the position where it starts as the start of the text
    if pattern:sub(1, 1) == "^" then
      return
    end
    pos = math.max(to, from) + 1
  end
end

--- Ignored spans of a piece of prose
---@param source string[] Lines of the document
---@param node TSNode
---@param ranges papermode.Range[] Where they are added
local function add_text(source, node, ranges)
  local row, col, end_row, end_col = node:range()
  local lines = {}
  local starts = {} -- of each line, in the joined text
  local size = 0
  for i = row, end_row do
    local line = source[i + 1] or ""
    line = line:sub(i == row and col + 1 or 1, i == end_row and end_col or -1)
    table.insert(lines, line)
    table.insert(starts, size)
    size = size + #line + 1
  end
  local text = table.concat(lines, "\n")

  local spans = markdown.find_spans(text)
  -- Without the spans already found, so a "<" in a formula is not the start of an HTML tag
  local pieces = {}
  local pos = 1
  for _, span in ipairs(spans) do
    table.insert(pieces, text:sub(pos, span.from - 1))
    table.insert(pieces, (" "):rep(span.to - span.from + 1))
    pos = span.to + 1
  end
  table.insert(pieces, text:sub(pos))
  local rest = table.concat(pieces)
  for _, item in ipairs(patterns) do
    if rest:find(item[1], 1, true) then
      find_pattern(rest, item[2], spans)
    end
  end

  ---@param offset integer Bytes before the position
  ---@return integer row
  ---@return integer col
  local function locate(offset)
    local i = #starts
    while starts[i] > offset do
      i = i - 1
    end
    return row + i - 1, offset - starts[i] + (i == 1 and col or 0)
  end
  for _, span in ipairs(spans) do
    local from_row, from_col = locate(span.from - 1)
    local to_row, to_col = locate(span.to)
    table.insert(ranges, { row = from_row, col = from_col, end_row = to_row, end_col = to_col })
  end
end

--- Formulas that take several lines, and the marks of fenced divs. They are looked for in the lines because the parser
--- doesn't know them: a formula with a line that starts with "- " is a list for it
---@param source string[]
---@param skip table<integer, true> Lines of the ignored blocks, 1-based
---@param ranges papermode.Range[] Where they are added
local function add_line_blocks(source, skip, ranges)
  --- Where the text that closes a formula ends
  ---@param first integer
  ---@param closing string
  ---@param blank_allowed boolean
  ---@return integer? line
  ---@return integer? col
  local function find_end(first, closing, blank_allowed)
    for i = first, #source do
      if skip[i] or (not blank_allowed and not source[i]:find("[^%s>]")) then
        return nil
      end
      local _, to = source[i]:find(closing, 1, true)
      if to then
        return i, to
      end
    end
  end

  local i = 1
  while i <= #source do
    local line = source[i]
    local last, col ---@type integer?, integer?
    if not skip[i] then
      local name = line:match("^[%s>]*\\begin{([^{}]+)}")
      local _, fences = line:gsub("%$%$", "")
      if line:find("^[%s>]*:::") then
        last, col = i, #line
      elseif name and math_environments[name:gsub("%*$", "")] then
        last, col = find_end(i, "\\end{" .. name .. "}", true)
      elseif fences % 2 == 1 and line:find("^[%s>]*%$%$") then
        last, col = find_end(i + 1, "$$", false)
      end
    end
    if last and col then
      table.insert(ranges, { row = i - 1, col = 0, end_row = last - 1, end_col = col })
      i = last
    end
    i = i + 1
  end
end

---@param buf integer
---@param source string[] Lines of the document
---@return papermode.Range[]
local function find_ranges(buf, source)
  local ranges = {} ---@type papermode.Range[]
  local parser = markdown.parser(buf)
  if parser then
    local skip = {} ---@type table<integer, true>
    ---@param node TSNode
    local function visit(node)
      local kind = node:type()
      if ignored_nodes[kind] then
        local row, col, end_row, end_col = node:range()
        table.insert(ranges, { row = row, col = col, end_row = end_row, end_col = end_col })
        for i = row + 1, end_col > 0 and end_row + 1 or end_row do
          skip[i] = true
        end
      elseif text_nodes[kind] then
        add_text(source, node, ranges)
      else
        for child in node:iter_children() do
          visit(child)
        end
      end
    end
    for _, tree in pairs(parser:parse() or {}) do
      visit(tree:root())
    end
    add_line_blocks(source, skip, ranges)
  end

  -- The user's patterns work line by line in any document, so ^ and $ are the start and the end of a line
  for _, pattern in ipairs(config.options.ignore) do
    for i, line in ipairs(source) do
      if broken[pattern] then
        break
      end
      local spans = {} ---@type papermode.Span[]
      local ok, err = pcall(find_pattern, line, pattern, spans)
      if not ok then
        broken[pattern] = true
        local reason = tostring(err):gsub("^.-:%d+: ", "")
        local message = "Papermode: the pattern %q of the ignore option doesn't work: %s"
        vim.notify(message:format(pattern, reason), vim.log.levels.WARN)
      end
      for _, span in ipairs(spans) do
        table.insert(ranges, { row = i - 1, col = span.from - 1, end_row = i - 1, end_col = span.to })
      end
    end
  end
  return ranges
end

---@param row integer
---@param col integer
---@param end_row integer
---@param end_col integer
---@return string
local function key(row, col, end_row, end_col)
  return ("%d:%d:%d:%d"):format(row, col, end_row, end_col)
end

---@param buf integer
local function update(buf)
  local started = vim.uv.hrtime()
  local source = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local wanted = {} ---@type table<string, papermode.Range>
  for _, range in ipairs(find_ranges(buf, source)) do
    -- A block that ends with the document has its end after the last line
    if range.end_row >= #source then
      range.end_row, range.end_col = #source - 1, #source[#source]
    end
    wanted[key(range.row, range.col, range.end_row, range.end_col)] = range
  end
  -- Only the differences, because Neovim draws again the lines where an extmark changes
  for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(buf, namespace, 0, -1, { details = true })) do
    local id, row, col, details = mark[1], mark[2], mark[3], mark[4] or {}
    local name = key(row, col, details.end_row or row, details.end_col or col)
    if wanted[name] then
      wanted[name] = nil
    else
      vim.api.nvim_buf_del_extmark(buf, namespace, id)
    end
  end
  for _, range in pairs(wanted) do
    vim.api.nvim_buf_set_extmark(buf, namespace, range.row, range.col, {
      end_row = range.end_row,
      end_col = range.end_col,
      spell = false,
      undo_restore = false, -- they are updated after an undo too
    })
  end
  local milliseconds = (vim.uv.hrtime() - started) / 1e6
  attached[buf].delay = math.max(min_delay, math.floor(milliseconds * delay_factor))
end

---@param buf integer
local function schedule_update(buf)
  local state = attached[buf]
  if state.pending then
    return
  end
  state.pending = true
  vim.defer_fn(function()
    state.pending = false
    -- The mode can have ended, or started again, since then
    if attached[buf] == state and vim.api.nvim_buf_is_loaded(buf) then
      update(buf)
    end
  end, state.delay)
end

-- Other documents, such as LaTeX, rely on their regex syntax to tell the commands from the prose. By default it stops at
-- a column, and the rest of a long line would be checked whole
---@param buf integer
local function set_options(buf)
  local state = attached[buf]
  if not state.synmaxcol and not markdown.parser(buf) then
    state.synmaxcol = vim.bo[buf].synmaxcol
    vim.bo[buf].synmaxcol = 0
  end
end

---@param buf integer
---@return integer
local function create_group(buf)
  return vim.api.nvim_create_augroup("papermode.ignore." .. buf, { clear = true })
end

--- Start hiding from the spell checker what is not prose
---@param buf integer
function M.attach(buf)
  if attached[buf] then
    return
  end
  attached[buf] = { pending = false, delay = min_delay }
  set_options(buf)
  update(buf)

  local group = create_group(buf)
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
    group = group,
    buffer = buf,
    desc = "Update the text that is not checked for typos",
    callback = function()
      schedule_update(buf)
    end,
  })
  -- Reading the file again removes the extmarks, and another filetype can have other rules
  vim.api.nvim_create_autocmd({ "BufReadPost", "FileChangedShellPost", "FileType" }, {
    group = group,
    buffer = buf,
    desc = "Find again the text that is not checked for typos",
    callback = function()
      set_options(buf)
      update(buf)
    end,
  })
end

--- Update the ignored spans now, for those who can't wait for the next update
---@param buf integer
function M.refresh(buf)
  if attached[buf] then
    update(buf)
  end
end

--- Whether a piece of text is inside an ignored span
---@param buf integer
---@param range papermode.Range
---@return boolean
function M.contains(buf, range)
  local position = { range.row, range.col }
  local marks = vim.api.nvim_buf_get_extmarks(buf, namespace, position, position, { details = true, overlap = true })
  for _, mark in ipairs(marks) do
    local row, col, details = mark[2], mark[3], mark[4] or {}
    local end_row, end_col = details.end_row or row, details.end_col or col
    local starts = row < range.row or (row == range.row and col <= range.col)
    local ends = end_row > range.end_row or (end_row == range.end_row and end_col >= range.end_col)
    if starts and ends then
      return true
    end
  end
  return false
end

--- Let the spell checker see the whole buffer again
---@param buf integer
function M.detach(buf)
  local state = attached[buf]
  if not state then
    return
  end
  attached[buf] = nil
  vim.api.nvim_del_augroup_by_id(create_group(buf))
  vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
  if state.synmaxcol then
    vim.bo[buf].synmaxcol = state.synmaxcol
  end
end

return M
