# nvim-papermode

A writing mode for Neovim, made for papers, reports and notes in Markdown or Quarto. You turn it on in the documents
where you want it, and your code buffers stay as they are.

## Features

- Wraps your prose with real line breaks as you type, and tidies the paragraphs you edited when you save. Code cells,
  tables, formulas and lists keep their shape, and paragraphs you didn't touch won't show up in the diff
- Spell checks in the language of the document, skipping code, formulas, citations, links and anything else that isn't
  prose
- Fixes the last typo without moving your cursor, or shows you a menu of suggestions
- Completes words from your dictionaries and word lists when you ask for it, with
  [blink.cmp](https://github.com/saghen/blink.cmp)
- Checks grammar and style when you ask for it, with [LTeX+](https://github.com/ltex-plus/ltex-ls-plus), which runs on
  your computer
- Shows the real HTML or PDF of your document next to Neovim, and updates it every time you save, with
  [Quarto](https://quarto.org) or LaTeX
- Remembers the words you accept, in a personal list or in a project list you can share with your co-authors
- Stops the completion menu and auto-pairs from getting in the way while you write prose. They still work as usual in
  code cells and the YAML header
- Puts your options and mappings back when you turn it off

## Requirements

- Neovim 0.12 or newer. I develop it on 0.13 and haven't tested it on 0.12 yet
- A dictionary for each language you write in. English comes with Neovim, which offers to download the others the first
  time you need them (`:help spell-load`)
- Optional: `ltex-ls-plus` in your `PATH`, if you want [grammar checking](#grammar)
- Optional: `quarto` in your `PATH`, if you want the [live output](#live-output) of Quarto and Markdown documents. I use
  it with Quarto 1.10
- Optional: `latexmk` in your `PATH`, if you want the live output of LaTeX documents. It comes with TeX Live and
  TinyTeX, and I use it with latexmk 4.90

### Plugins

There are no required plugins. These are optional, and papermode uses them if you have them:

| Plugin | What it's for |
|--------|---------------|
| [snacks.nvim](https://github.com/folke/snacks.nvim) | Shows a progress bar while the grammar check loads and during the first render of the live output. See [snacks.nvim](#snacksnvim) |
| [blink.cmp](https://github.com/saghen/blink.cmp) | Its completion menu stays closed while you write prose, and has the words of your dictionaries when you open it. See [blink.cmp](#blinkcmp) |
| [mini.pairs](https://github.com/nvim-mini/mini.pairs) | It's paused while you write prose. You don't need to configure anything |

## Installation

With `vim.pack`, which is built into Neovim 0.12 and newer:

```lua
vim.pack.add({ "https://github.com/Roblezno/nvim-papermode" })
require("papermode").setup()
```

If you use another plugin manager, give it the same URL and call `setup()`.

## Usage

Open a document and run `:Papermode`. It never turns on by itself.

| Command | Action |
|---------|--------|
| `:Papermode` | Turn the mode on or off. There are also `:Papermode on` and `:Papermode off` |
| `:Papermode format` | Wrap the whole document, or the paragraphs you selected. This one works with the mode off too |
| `:Papermode fix` | Replace the last typo before the cursor, in the same paragraph, with the first suggestion |
| `:Papermode correct` | Open a menu for the typo under the cursor, or the last one before it, to correct it or add it to a word list |
| `:Papermode lang [language]` | Check the document in another language until you turn the mode off. Leave the language out to pick it from a menu |
| `:Papermode grammar [language]` | [Check the grammar](#grammar) of the document. Leave the language out to pick it from a menu |
| `:Papermode grammar off` | Stop checking the grammar of the document |
| `:Papermode add personal` | Accept the word under the cursor in all your documents |
| `:Papermode add project` | Accept the word under the cursor in this project, which needs a `.spell` folder (see [Word lists](#word-lists)) |
| `:Papermode preview [output format]` | Open the [live output](#live-output), or open it again if you closed it |
| `:Papermode preview menu` | Pick the output format from a menu (Quarto and Markdown documents) |
| `:Papermode preview log` | Read everything Quarto or LaTeX has printed, starting at the error if there is one |
| `:Papermode preview stop` | Stop the live output |

Most of these are also Lua functions in `require("papermode")`: `enable()`, `disable()`, `toggle()`, `format()`,
`fix_last()`, `correct()`, `preview()` and `stop_preview()`. If you want to show the mode in your statusline,
`vim.b.papermode` is `true` while it's on.

## Configuration

These are all the options, with their defaults:

```lua
require("papermode").setup({
  width = 100,                  -- most columns in a line of prose
  auto_format = true,           -- wrap while typing, and the edited paragraphs on save
  default_lang = false,         -- language of documents that don't declare one, such as "es"; false uses 'spelllang'
  completion = true,            -- keep completion and auto-pairs quiet in prose
  grammar = false,              -- true lets you check the grammar with LTeX+, or pass a table, see Grammar below
  ignore = {},                  -- extra Lua patterns for text that is not checked, such as "%u[%u%d]+" for acronyms
  project_spell_dir = ".spell", -- folder with the project's word lists and dismissed problems; false turns it off
  default_output = "html",      -- output format of documents that don't declare one, such as "pdf" or "typst"
  keymaps = {},                 -- no keys by default, see below
})
```

### Keymaps

The plugin doesn't set any keys until you ask for them. Here is a full set, and you can leave out the ones you don't
want:

```lua
require("papermode").setup({
  keymaps = {
    toggle = "<leader>ww",
    format = "<leader>wf", -- the document, or the selection in visual mode
    lang = "<leader>wl",
    grammar = "<leader>wg",
    fix = "<leader>wx",
    correct = "<leader>wc",
    add_personal = "<leader>wa",
    add_project = "<leader>wp",
    preview = "<leader>wv",
    preview_menu = "<leader>wo",
    preview_stop = "<leader>ws",
  },
})
```

`toggle` works in every buffer, and the other keys only exist while the mode is on.

If you'd rather map them yourself, there are `<Plug>` mappings: `<Plug>(papermode-toggle)`, `-format`, `-lang`,
`-grammar`, `-fix`, `-correct`, `-add-personal`, `-add-project`, `-preview`, `-preview-menu` and `-preview-stop`. The `fix`
one also works in insert mode, so you can correct a typo and keep typing:

```lua
vim.keymap.set("i", "<M-x>", "<Plug>(papermode-fix)")
```

### blink.cmp

Merge the plugin's options into your blink.cmp setup. If both set the same option, yours wins:

```lua
require("blink.cmp").setup(vim.tbl_deep_extend("force", require("papermode").blink_opts(), {
  -- your blink.cmp options
  sources = { default = { "lsp", "path", "snippets", "buffer", "papermode" } },
}))
```

With this, the menu only opens in prose when you ask for it, with `<C-space>` in blink.cmp's own keymaps.

`"papermode"` is the source with the [dictionary words](#dictionary-words). Your list of sources replaces the default
one, so write the others you use too, or leave `"papermode"` out if you don't want those words.

If you already have your own `completion.menu.auto_show` function, call `require("papermode").is_quiet()` from it. It
returns `true` when the menu should stay closed. Let the menus you open by hand through, or they can close before the
dictionary words arrive:

```lua
auto_show = function(ctx)
  return ctx.trigger.initial_kind == "manual" or not require("papermode").is_quiet()
end
```

You can use `is_quiet()` with other completion plugins too, but the dictionary words need blink.cmp.

### snacks.nvim

Turn on its notifier to get the progress bar. Notifications go in the top right corner by default, and `top_down = false`
moves all of them to the bottom right:

```lua
require("snacks").setup({
  notifier = { enabled = true, top_down = false },
})
```

## Spelling

### Language

The plugin uses the first of these that is set:

1. The language you chose with `:Papermode lang` or `:Papermode grammar`
2. The `lang:` field of the document's YAML header, such as `lang: es` or `lang: en-GB`
3. The `default_lang` option
4. Neovim's `'spelllang'`

If you change the YAML header, save the document to apply it.

### Word lists

Your personal list is your `'spellfile'`, the same place where `zg` adds words. If you haven't set one, it's the file
Neovim uses by default.

For a project list, create a folder named `.spell` in the project. Accepted words go to one file per language, such as
`.spell/es.utf-8.add`. The plugin looks for the folder next to the document and then in the folders above it, and uses
the closest one.

To share the project list, commit the `.add` files. Neovim compiles each one into a `.spl` file next to it, which you
can add to `.gitignore`. After a pull, the lists are compiled again when you turn the mode on, save, or come back to
Neovim.

### Dictionary words

If you use [blink.cmp](#blinkcmp), its menu can complete the word you're typing from the dictionaries of the document's
language and your word lists. Type at least three letters of a word in your prose, with the mode on, and open the menu.
Words that are already in the document come first.

You can skip the accents and capitals: `anali` finds "análisis", and `Investigac` gives "Investigación". If you do type
an accent, it counts.

Many words can start with the same letters, so the menu gets the 200 shortest. Keep typing to reach the longer ones.

Each dictionary is read once, in the background, when you start writing. A large one, such as the Spanish one, takes a
couple of seconds and about 10 MB of memory.

## Grammar

Grammar checking is off by default because it needs an external program and around 1 GB of memory. To set it up:

1. Install `ltex-ls-plus`. The easy way is `:MasonInstall ltex-ls-plus`, if you use
   [Mason](https://github.com/mason-org/mason.nvim), because it includes Java
2. Set `grammar = true`, or pass a table with the values you want to change:

```lua
require("papermode").setup({
  grammar = {
    start = "manual", -- when you ask for it; "auto" starts with the mode
    keep = 10,        -- minutes that LTeX+ stays loaded after the last document; 0 stops it at once
    check = "save",   -- on opening and saving; "edit" checks on every change too
    memory = 1024,    -- most memory for the documents, in MB. The whole program takes some 400 MB more
  },
})
```

Then turn the mode on in a document and run `:Papermode grammar`. A menu asks for the language, with the one of the
document first, and tells you where it comes from. `:Papermode grammar es` skips the menu. The language you pick is used
for the typos too, until you turn the mode off.

The first check is slow, because LTeX+ has to load the language and read the whole document. The longer the document,
the longer it takes: about 14 seconds in a Spanish one of 22,000 words. You can keep writing meanwhile. You'll see a
progress bar if you have [snacks.nvim](#snacksnvim), or a message if you don't. After that, each save only takes a
moment.

`:Papermode grammar off` or turning the mode off takes the marks away, but LTeX+ stays loaded for 10 minutes. If you
come back to the document in that time, it only takes a few seconds. Closing Neovim stops LTeX+ too.

If you also enable LTeX+ in your LSP configuration, you'll see every problem twice.

Problems show up as normal Neovim diagnostics, and you fix them with code actions (`gra` by default). LTeX+ doesn't mark
typos here, since the spell checker already does.

### One language at a time

Grammar is checked in the [language of the document](#language), or in the first one if you set several. LTeX+ never
frees the memory of a language it has used, so the plugin restarts it when the language changes. If you have documents
open in different languages, the last one you opened or saved gets checked. The others lose their marks until you save
them.

You can lower `memory` to 512 if you write in Spanish, English, French or Portuguese. German doesn't fit in that.

### Dismissed problems

If you don't agree with a problem, there are two code actions to get rid of it. "Disable rule" turns that rule off for
the language, and "Hide false positive" hides the problem in that sentence until you rewrite it.

The plugin remembers both. It saves them in the project's `.spell` folder if there is one (`.spell/es.grammar`, for
example), or in `stdpath("data")/papermode/` if not. Each line in the file is a dismissed problem. To see one again,
delete its line and save the document.

Hiding a false positive saves the text of the sentence too, so check your `.grammar` files before you commit them to a
public repository.

## Live output

`:Papermode preview` makes the real document and opens it. From then on, it updates every time you save. It works with
the mode on or off, and what you get depends on the document:

| Document | Made with | Opens in |
|----------|-----------|----------|
| Quarto and Markdown | Quarto | Your default browser, as HTML or PDF |
| [LaTeX](#latex-documents) | latexmk | Your default PDF viewer |

If something is wrong, you get a short message with the reason, and you keep seeing the last good version.
`:Papermode preview log` has the whole story.

### Output format

In Quarto and Markdown documents, the plugin uses the first of these that is set:

1. The one you chose for the document, from the menu or with a command such as `:Papermode preview typst`. It's
   remembered until you close Neovim
2. The first one in the `format:` field of the document, or of its project, that a browser can show
3. The `default_output` option

`pdf` uses LaTeX, and `typst` makes a PDF too, much faster. When you change the format, Quarto starts again and opens a
new tab. The old tab stops working, so you can close it.

### LaTeX documents

If your document has several files, name the main one at the start of each chapter, with the path from the chapter:

```tex
% !TEX root = ../main.tex
```

Then you can run `:Papermode preview` from any of them. Saving a chapter, the bibliography or any other file that the
document uses compiles it again.

The engine is pdfLaTeX, unless your `.latexmkrc` has another one or the main file asks for it:

```tex
% !TEX program = lualatex
```

The PDF goes next to the main file. The auxiliary files (`.aux`, `.log`, `.toc` and so on) go to
`stdpath("cache")/papermode/latex/`, and you can delete that folder whenever you want.

The page only updates if your PDF viewer reloads files that change. Okular does.

### When it stops

The live output stops when you run `:Papermode preview stop`, delete the buffer or leave Neovim. A LaTeX document with
several files stops when you delete the last one. In a website or a book, Quarto only keeps one open at a time, so
opening another document of the same project stops the first one.

## What it changes

The plugin only touches buffers with the mode on, and undoes these changes when you turn it off:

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

The live output is separate from the mode, and doesn't change your buffers. Quarto writes the HTML or PDF, and sometimes
a folder with its resources, next to your document or in the output folder of the project. LaTeX only leaves the PDF.
They stay there when it stops.

## Health

```vim
:checkhealth papermode
```

This tells you which dictionaries you have, whether LTeX+, Quarto and latexmk can be used, which live outputs are open
and whether blink.cmp has the plugin's options and the dictionary words.
For each document with the mode on, it also shows the language, the word lists and what is happening with the grammar.

## Known limitations

- Only Markdown documents are wrapped (`markdown`, `quarto`, `rmd` and `pandoc` filetypes). In other documents, such as
  LaTeX, you still get spell checking, and Neovim's syntax decides what counts as prose
- Lines only break at spaces, so languages written without them, such as Chinese or Japanese, aren't wrapped
- You can check a document in several languages at once (`:Papermode lang es,en`), but you can't set a different one for
  each paragraph. Grammar is only checked in the first one
- Dictionary words are only offered from the third letter. Rare words are left out, and so are English forms that end in
  `'s`
- Grammar is only checked in documents saved to a file, in Markdown, LaTeX, Typst, reStructuredText, Org or AsciiDoc
- The live output shows the last saved version of the document, never the unsaved changes
- If you save while the first render is still running, Quarto can miss it. The plugin tells you to save again
- Documents with Python cells need Jupyter, and the ones with R cells need knitr and rmarkdown, in the Python and the R
  that Quarto finds. `quarto check` tells you which ones it uses
- LaTeX stops at the first error, even at the ones that it could skip and still make a PDF
- You can't jump between the text and the PDF of a LaTeX document (SyncTeX)
- Word and ePub have no live output, because a browser can't show them
- Typing can feel slow in documents of 20,000 lines or more

## License

[MIT](LICENSE)
