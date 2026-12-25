# deft hints for VS Code

Field highlighting and hints for [deft](https://github.com/sstraust/deft) in Clojure and ClojureScript files.
What it shows, and what it cannot see, is described in [the overview](../README.md).

Needs VS Code 1.75 or later; tested with 1.151.1.
It needs no other extension and no REPL: VS Code knows the `clojure` language by itself.

## Setup

```sh
npm install
npx vsce package
code --install-extension deft-hints-0.1.0.vsix
```

## Where the hints go

VS Code cannot draw a display-only line between two lines of code.
`deft.hintPlacement` picks one of the two things it can do:

- `below` (the default): each hint is a CodeLens, which VS Code draws on a line of its own above the *next* line of code, so it sits under the line it is about. It is in the CodeLens font and colour, it starts at the indentation of that next line, and several hints for one line are joined with `|`. It needs `editor.codeLens` to be on.
- `inline`: each hint is at the end of the line it is about, in its own colour.

A hint under the last line of a file has no next line, and is always shown inline.

## Settings

| Setting | Default | |
| --- | --- | --- |
| `deft.highlightFields` | `true` | Highlight the fields where deft binds them |
| `deft.showFields` | `true` | List the fields at a `defnt` |
| `deft.showConstructorArgs` | `true` | List the arguments while the cursor is in a `(>Type ...)` call |
| `deft.showMissingMethods` | `true` | List the protocol methods a `deft` lacks |
| `deft.hintPlacement` | `below` | `below` or `inline` |

Colours, for `workbench.colorCustomizations`:

| Colour | Default |
| --- | --- |
| `deft.fieldForeground` | dark orange (`#FF8C00`; `#CD6600` in a light theme) |
| `deft.fieldsHintForeground` | the same (inline placement) |
| `deft.constructorHintForeground` | the CodeLens colour (inline placement) |
| `deft.missingMethodForeground` | orchid (inline placement) |

## Commands

- **deft: Refresh hints** reads the other files of the workspace again. It runs by itself when a Clojure file is saved or changes on disk.

## Tests

From this folder, after `npm install`:

```sh
npm test                  # the analysis, against the fixtures
npm run test:oracle       # the analysis against the deft library itself (needs the Clojure CLI)
xvfb-run -a npm run test:vscode   # in a real VS Code, which it downloads (xvfb-run: only without a display)
```
