# nvim-papermode

A writing mode for prose in Neovim: papers, reports and notes in Markdown or Quarto. You turn it on in the documents
where you want it, and code buffers stay as they are.

## Features

- Wraps prose with real line breaks while you type, and evens out the paragraphs you edited when you save. Code cells,
  tables, formulas and lists keep their shape, and the paragraphs you didn't touch stay out of the diff
- Checks the spelling in the language of the document, and skips what is not prose: code, formulas, citations, links...
- Fixes the last typo without moving the cursor, or opens a menu with suggestions
- Keeps accepted words in a personal list, and in a project list that you can share with your co-authors
- Keeps the completion menu and auto-pairs quiet in prose. In code cells and the YAML header they work as usual
- Gives your options and mappings back when you turn it off

## Requirements

- Neovim 0.12+ (developed on 0.13, not tested on 0.12 yet)
- A dictionary for each language you write in. Neovim includes the English one, and offers to download the others the
  first time they are needed (`:help spell-load`)
- Optional: [blink.cmp](https://github.com/saghen/blink.cmp) and
  [mini.pairs](https://github.com/nvim-mini/mini.pairs)

## Installation

With `vim.pack` (built into Neovim 0.12+):

```lua
vim.pack.add({ "https://github.com/Roblezno/nvim-papermode" })
require("papermode").setup()
```

With any other plugin manager, use the same repository URL and call `setup()`.

## Usage

Open a document and run `:Papermode`. The mode never turns on by itself.

| Command | Action |
|---------|--------|
| `:Papermode` | Turn the mode on or off (also `:Papermode on` and `:Papermode off`) |
| `:Papermode format` | Wrap the whole document, or the paragraphs of a selection. Works with the mode off too |
| `:Papermode fix` | Replace the last typo before the cursor, in its paragraph, with the first suggestion |
| `:Papermode correct` | Open a menu for the typo under the cursor, or the last one before it: suggestions and word lists |
| `:Papermode lang [language]` | Check the document in another language until the mode ends. Without a language, opens a menu |
| `:Papermode add personal` | Accept the word under the cursor in all your documents |
| `:Papermode add project` | Accept the word under the cursor in this project. It needs a `.spell` folder, see [Word lists](#word-lists) |

The same actions are available in Lua, from `require("papermode")`: `enable()`, `disable()`, `toggle()`, `format()`,
`fix_last()` and `correct()`. For a statusline, `vim.b.papermode` is `true` while the mode is on.

## Configuration

`setup()` accepts these options, shown with their defaults:

```lua
require("papermode").setup({
  width = 100,                  -- most columns in a line of prose
  auto_format = true,           -- wrap while typing, and the edited paragraphs on save
  default_lang = false,         -- language of documents that don't declare one, such as "es"; false uses 'spelllang'
  completion = true,            -- keep completion and auto-pairs quiet in prose
  ignore = {},                  -- extra Lua patterns for text that is not checked, such as "%u[%u%d]+" for acronyms
  project_spell_dir = ".spell", -- folder with the project's word lists; false turns them off
  keymaps = {},                 -- no keys by default, see below
})
```

### Keymaps

Give a key only to the actions you want:

```lua
require("papermode").setup({
  keymaps = {
    toggle = "<leader>ww",
    format = "<leader>wf", -- the document, or the selection in visual mode
    lang = "<leader>wl",
    fix = "<leader>wx",
    correct = "<leader>wc",
    add_personal = "<leader>wa",
    add_project = "<leader>wp",
  },
})
```

`toggle` works in every buffer. The other keys only exist while the mode is on.

Each action also has a `<Plug>` mapping: `<Plug>(papermode-toggle)`, `-format`, `-lang`, `-fix`, `-correct`,
`-add-personal` and `-add-project`. The one for `fix` works in insert mode too, to correct a typo and keep typing:

```lua
vim.keymap.set("i", "<M-x>", "<Plug>(papermode-fix)")
```

### blink.cmp

Merge the plugin's options into blink.cmp's own setup. Options you set yourself are on the right and win:

```lua
require("blink.cmp").setup(vim.tbl_deep_extend("force", require("papermode").blink_opts(), {
  -- your blink.cmp options
}))
```

The menu then only opens in prose when you ask for it. If you have your own `completion.menu.auto_show` function, or
another completion plugin, use `require("papermode").is_quiet()` in it: it returns `true` when the menu should stay
closed.

mini.pairs needs no configuration.

## Spelling

### Language

The first one of these that is set:

1. The language chosen with `:Papermode lang`
2. The `lang:` field of the document's YAML header, such as `lang: es` or `lang: en-GB`
3. The `default_lang` option
4. Neovim's `'spelllang'`

A change in the YAML header takes effect when you save.

### Word lists

- **Personal list**: your `'spellfile'` or, if it is empty, the file Neovim uses by default. It is where `zg` adds words
- **Project list**: create a folder named `.spell` in the project, and the accepted words go to a file for each
  language, such as `.spell/es.utf-8.add`. The closest folder is used, next to the document or above it

To share the project list, commit the `.add` files. Neovim compiles each one into a `.spl` file next to it, which can go
in `.gitignore`. After a pull, the lists are compiled again when you turn the mode on, save or come back to Neovim.

## What it changes

Only in buffers with the mode on, and until you turn it off:

| Target | Change |
|--------|--------|
| `'wrap'`, `'linebreak'`, `'breakindent'`, `'smoothscroll'`, `'spell'` | Turned on |
| `'breakindentopt'` | Set to `list:-1`, which lines up the wrapped rows of a list item |
| `'spelllang'`, `'spellfile'` | Set to the language of the document and its word lists |
| `'textwidth'` | Set to `width` (Markdown documents, with `auto_format`) |
| `'formatoptions'` | `t`, `c` and `a` removed, because the plugin does the wrapping (Markdown documents, with `auto_format`) |
| `'synmaxcol'` | Set to `0` (other documents, such as LaTeX) |
| `vim.b.minipairs_disable` | Set to `true` while you type prose |
| `vim.b.papermode` | Set to `true` |

## Health

```vim
:checkhealth papermode
```

It reports the dictionaries installed, the language and word lists of each document with the mode on, and whether
blink.cmp has the plugin's options.

## Known limitations

- Only Markdown documents are wrapped (`markdown`, `quarto`, `rmd` and `pandoc` filetypes). In others, such as LaTeX,
  the mode checks the spelling, and Neovim's syntax decides what is prose
- Lines only break at spaces, so languages written without them, such as Chinese or Japanese, are not wrapped
- A document is checked in one language, or in several at once (`:Papermode lang es,en`), but not in a different one for
  each paragraph
- Typing can feel slow in documents of 20,000 lines or more
