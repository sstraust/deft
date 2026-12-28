# Editor Integrations for the deft Library

## Purpose

Your purpose is to create editor integrations for the deft library.

You should generate integrations for Emacs, Vim, and VSCode.

The integration for each editor should live in a subfolder for that editor. So you should have 3 folders:

- `emacs/`
- `vim/`
- `vscode/`

## Features

For each integration, you should support the following features.

### 1. Field highlighting inside of defnt bodies

Example: for types defined by

```clojure
(deft MyType [symbol1 symbol2 ...]
  ...)
```

inside of the body

```clojure
(defnt foo [x y] MyType
  ...)
```

it should highlight occurrences of `symbol1` and `symbol2` when `symbol1` is not separately shadowed by a local variable.

The default color should be a dark orange.

### 2. Show fields available in defnt methods

After typing

```clojure
(defnt foo [x y] MyType
```

you should see a display-only line below it listing all of the available fields in that type.

So for example, in the above, you should see

```clojure
[symbol1 symbol2]
```

after the line containing the args, in an appropriate color.

### 3. Show constructor arguments for a deft class

When you type the creation method for a deft class, it should show a display describing the arguments (including the optional ones, marked as optional).

So for example, if I start by typing

```clojure
(>MyType ...
```

it should show `:symbol1` and `:symbol2` as the possible arguments.

This should work as a **display only** and should not modify the contents of the editor.

### 4. Show what methods you need to implement when creating a protocol

If I define

```clojure
(defp MyProtocol
  (required-method1 [arg1 arg2])
  (required-method2 [some-other-arg]))
```

and then I start typing

```clojure
(deft MyImpl [field1 field2]
  MyProtocol
  ...
```

it should display

```clojure
(required-method1 [arg1 arg2] ..)
```

in some other color for every method of protocol `MyProtocol` that is not yet implemented.

## Requirements for all features

In addition, for all of these features you should:

- Rigorously test them on every editor and environment.
- Carefully think through potential issues and edge cases.
- Read the documentation for the deft library, as well as the relevant code, to make sure they are designed correctly.
- Add relevant toggles and settings to turn each feature on and off. Try to keep setting names reasonably consistent between runs when it is feasible to do so.
- It is OK if it takes you a long time to generate these tools. We care more about accuracy than AI token usage. WE DO CARE A LOT about performance of these tools AFTER they are generated. In particular they should be performant, and run reasonably quickly in your editor.
- In addition, these tools should be USEFUL, but not overly disruptive to the editing experience. When possible, use colors that will blend nicely with the user's existing themes, and try not to be too flashy or disrupting. It's ok to use the messages bar in emacs when appropriate, for example for the >TypeConstructor args lists.
