# Editor integrations for deft

Optional editor support for [deft](https://github.com/sstraust/deft), one folder per editor:

| Folder | Editor | Tested with |
| --- | --- | --- |
| [`emacs/`](emacs/README.md) | Emacs 28.1 or later | Emacs 29.3 |
| [`vim/`](vim/README.md) | Vim 9.1 or later, Neovim 0.10 or later | Vim 9.1, Neovim 0.10.4 and 0.13.0 |
| [`vscode/`](vscode/README.md) | VS Code 1.75 or later | VS Code 1.151.1 |

Written against deft 0.2.1 (`d29ddc9`).

## What they show

Each of the four has its own setting, on by default.

**Fields of a type, highlighted where deft binds them.**
Dark orange by default.
A use that a local shadows is left alone.

```clojure
(deft MyType [symbol1 symbol2 :optional symbol3])

(defnt foo [x y] MyType
  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))
;;   ^^^^^^^ highlighted         ^^^^^^^ not: the let shadows it
```

deft binds the fields the same way in the body of a `witht` and of a method inside a `deft`, so they are highlighted there too.

**The fields that a `defnt` can use**, on a display-only line under the line with the type:

```clojure
(defnt foo [x y] MyType
  [symbol1 symbol2 symbol3]        <- shown, not in the file
```

**The arguments of a constructor**, while the cursor is inside the call:

```clojure
(>MyType :symbol1 1
 :symbol1 :symbol2 :symbol3 (optional)        <- shown, not in the file
```

**The protocol methods a `deft` still has to implement**, under the protocol:

```clojure
(defp MyProtocol
  (required-method1 [arg1 arg2])
  (required-method2 [some-other-arg]))

(deft MyImpl [field1 field2]
  MyProtocol
  (required-method1 [arg1 arg2] ..)        <- shown, not in the file
  (required-method2 [some-other-arg] ..)
```

A method goes away when it is implemented or listed in `:allows-external`.
Methods that come from `:extends` and `:external-methods` are listed too.

Nothing is ever inserted into the file.

## Settings

| | Emacs | Vim | VS Code |
| --- | --- | --- | --- |
| Highlight fields | `deft-highlight-fields` | `g:deft_highlight_fields` | `deft.highlightFields` |
| Fields of a `defnt` | `deft-show-fields` | `g:deft_show_fields` | `deft.showFields` |
| Constructor arguments | `deft-show-constructor-args` | `g:deft_show_constructor_args` | `deft.showConstructorArgs` |
| Missing methods | `deft-show-missing-methods` | `g:deft_show_missing_methods` | `deft.showMissingMethods` |
| Field colour | face `deft-hints-field` | group `DeftField` | colour `deft.fieldForeground` |

The Emacs package, its mode and its faces are called `deft-hints` because `deft` is already the name of a well-known note-taking package; the four options above do not collide with it.

## How it works, and what it does not see

The integrations read the source; they do not need a REPL, and they work on forms that are still being typed.

- A type or protocol is found in the file itself, or in another namespace through the `ns` form: `:as`, `:as-alias`, `:refer`, `:refer :all`, `:use` and `:only`, in `:require` and `:require-macros`.
  `:rename`, prefix lists and `require` calls outside the `ns` form are not followed.
- The file of a namespace is looked for under the source directory of the current file, then in the directories up to three levels below each project root above it (a directory with `deps.edn`, `project.clj`, `shadow-cljs.edn`, `bb.edn`, `build.boot` or `.git`), up to the repository root.
  A type that exists only in a dependency's jar, or that a macro other than `deft` defines, is not found, and nothing is shown for it.
- Other files are read from disk, so a change in one shows once it is saved.
- Shadowing knows `let`, `loop`, `fn`, `letfn`, `for`, `doseq`, `if-let`, `when-let`, `as->`, `catch` and their relatives, with destructuring.
  A local bound by any other macro does not count, and the field stays highlighted under it.
- Text nested several hundred levels deep is not analysed; the file then gets no hints.

## Tests

Each folder has its own tests; its README says how to run them.
All three use the same fixture project and expected output (`test/fixtures`, a copy in each folder).

`sh crosscheck.sh` runs the analysis of every installed editor on a few thousand cases cut from the fixtures (whole files, and files cut off mid-form as when they are being typed) and requires the outputs to be identical.

`sh vscode/test/oracle.sh` compares what the analysis says about the fixtures (fields, optional fields, required methods, whether a `deft` is complete) with what the deft library itself says; it needs the Clojure CLI.
