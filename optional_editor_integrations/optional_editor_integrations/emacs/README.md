# deft-hints for Emacs

Field highlighting and hints for [deft](https://github.com/sstraust/deft) in Clojure and ClojureScript buffers.
What it shows, and what it cannot see, is described in [the overview](../README.md).

Needs Emacs 28.1 or later; tested with Emacs 29.3 and clojure-mode.
It does not need CIDER or a REPL.

## Setup

```elisp
(add-to-list 'load-path "/path/to/emacs")
(require 'deft-hints)
(add-hook 'clojure-mode-hook #'deft-hints-mode)
;; for the tree-sitter modes:
(add-hook 'clojure-ts-mode-hook #'deft-hints-mode)
```

`clojurescript-mode` and `clojurec-mode` derive from `clojure-mode`, so the first hook covers them.

## Settings

`M-x customize-group RET deft-hints`

| Option | Default | |
| --- | --- | --- |
| `deft-highlight-fields` | `t` | Highlight the fields where deft binds them |
| `deft-show-fields` | `t` | List the fields under a `defnt` |
| `deft-show-constructor-args` | `t` | List the arguments while point is in a `(>Type ...)` call |
| `deft-show-missing-methods` | `t` | List the protocol methods a `deft` lacks |
| `deft-hints-idle-delay` | `0.1` | Seconds of idle time before the display follows an edit or a move |

Set them with customize (or `setopt`, from Emacs 29) and the display follows at once; after a plain `setq`, run `M-x deft-hints-refresh`.

| Face | Default |
| --- | --- |
| `deft-hints-field` | dark orange (`DarkOrange3` on a light background) |
| `deft-hints-fields-hint` | the same, italic |
| `deft-hints-constructor-hint` | `shadow`, italic |
| `deft-hints-missing-method` | orchid, italic |

## Commands

- `deft-hints-mode` turns the display on or off in a buffer.
- `deft-hints-refresh` reads the other files of the project again. It runs by itself when a buffer with the mode is saved; use it after a file changed some other way, such as a `git checkout`.

## Tests

From this folder:

```sh
emacs -Q --batch -L . -l test/deft-hints-tests.el -f ert-run-tests-batch-and-exit
sh test/visual.sh     # a terminal Emacs in tmux: what is on the screen, where the cursor is
```
