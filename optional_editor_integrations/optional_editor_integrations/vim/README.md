# deft for Vim and Neovim

Field highlighting and hints for [deft](https://github.com/sstraust/deft) in Clojure and ClojureScript buffers.
What it shows, and what it cannot see, is described in [the overview](../README.md).

Needs Vim 9.1 or later with `+textprop` and `+timers`, or Neovim 0.10 or later.
Tested with Vim 9.1, Neovim 0.10.4 and Neovim 0.13.0.
It is one plugin in plain Vim script for both, and needs no REPL plugin.

## Setup

Put this folder on the runtime path, in your vimrc or init.vim:

```vim
set runtimepath+=/path/to/vim
```

or link it as a package: `~/.vim/pack/deft/start/deft` for Vim, `~/.local/share/nvim/site/pack/deft/start/deft` for Neovim.
`:helptags /path/to/vim/doc` makes `:help deft` work.

It turns itself on for buffers of filetype `clojure`.

## Settings

Each is `1` or `0`, and `1` by default. A `b:` variable of the same name overrides the `g:` one for a buffer.

| Variable | |
| --- | --- |
| `g:deft_highlight_fields` | Highlight the fields where deft binds them |
| `g:deft_show_fields` | List the fields under a `defnt` |
| `g:deft_show_constructor_args` | List the arguments while the cursor is in a `(>Type ...)` call |
| `g:deft_show_missing_methods` | List the protocol methods a `deft` lacks |

A change shows at the next cursor move, or at once with `:DeftRefresh`.

| Variable | Default | |
| --- | --- | --- |
| `g:deft_delay` | `50` | Milliseconds before the display follows an edit or a move |
| `g:deft_max_lines` | `5000` | Longer buffers are left alone; `0` for no limit |

After an edit the plugin waits for at least twice as long as its last analysis of the buffer took, so a long file is not read again between two keys.
Vim script is slow: about 0.2 seconds for a file of 800 lines.

| Highlight group | Default |
| --- | --- |
| `DeftField` | dark orange (`ctermfg=208`, `#ff8c00`; darker on a light background) |
| `DeftFieldsHint` | the same, italic |
| `DeftConstructorHint` | linked to `Comment` |
| `DeftMissingMethod` | orchid, italic |

Define a group yourself (`highlight DeftField ...`) and the plugin keeps your colours.

## Commands

- `:DeftRefresh` reads the options and the other files of the project again. It runs by itself when a buffer is written.
- `:DeftDisable` and `:DeftEnable` turn the display off and on for the current buffer.

## In Normal mode

The constructor hint is for the form the cursor is in.
In Insert mode the cursor is between two characters.
In Normal mode it is on a character, which counts as inside the form it belongs to: on either parenthesis of `(>MyType ...)` the hint shows.
There is no hint while text is selected.

## Tests

From this folder:

```sh
sh test/run.sh        # test/test.vim in Vim and, if installed, Neovim
sh test/visual.sh     # both in tmux: what is on the screen, where the cursor is
```

`DEFT_EDITORS="vim /path/to/nvim"` picks the editors.
