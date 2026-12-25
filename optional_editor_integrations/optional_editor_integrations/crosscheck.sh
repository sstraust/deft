#!/bin/sh
# The three integrations analyse Clojure source by the same rules, each in
# its own language.  This holds them to it: every editor that is installed
# prints its analysis of the same few thousand cases (the fixture files,
# whole and cut off after every few characters as when they are being
# typed, with the cursor in many places), and the outputs must be equal
# byte for byte.
#
#   sh crosscheck.sh [ROOT [STEP [CURSOR_STEP]]]
#
# ROOT is a directory of Clojure files to use in place of the fixture
# project, such as a checkout of a project that uses deft; STEP (default
# 7) is how many characters apart the cuts are and CURSOR_STEP (default
# 3) the cursor positions: larger steps for a larger project, as Vim
# takes a few minutes for the fixtures.  Needs node; Emacs, Vim and
# Neovim take part when they are installed.
set -u
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
status=0

for editor in emacs vim; do
  if diff -r "$here/vscode/test/fixtures" "$here/$editor/test/fixtures" > /dev/null; then
    echo "ok - $editor/test/fixtures is the same as vscode/test/fixtures"
  else
    echo "not ok - $editor/test/fixtures differs from vscode/test/fixtures"; status=1
  fi
done

root=$(cd "${1:-$here/vscode/test/fixtures/project}" && pwd)
node "$here/vscode/test/cases.js" "$root" "${2:-7}" "${3:-3}" > "$work/cases"
echo "$(wc -l < "$work/cases" | tr -d ' ') cases from $root"

node "$here/vscode/test/dump.js" cases "$root" "$work/cases" > "$work/vscode"
if command -v emacs > /dev/null; then
  (cd "$here/emacs" && emacs -Q --batch -l deft-hints.el -l test/dump.el -f deft-hints-dump-cases "$root" "$work/cases") > "$work/emacs" 2> "$work/emacs.log"
fi
if command -v vim > /dev/null; then
  (cd "$here/vim" && DEFT_ROOT=$root DEFT_CASES=$work/cases DEFT_OUT=$work/vim vim -u NONE -i NONE -N -es -S test/dump.vim)
fi
if command -v nvim > /dev/null; then
  (cd "$here/vim" && DEFT_ROOT=$root DEFT_CASES=$work/cases DEFT_OUT=$work/nvim nvim -u NONE -i NONE --headless -S test/dump.vim)
fi

for editor in emacs vim nvim; do
  if [ ! -f "$work/$editor" ]; then
    echo "skipped - $editor is not installed"
  elif cmp -s "$work/vscode" "$work/$editor"; then
    echo "ok - $editor prints the same $(wc -l < "$work/vscode" | tr -d ' ') lines as vscode"
  else
    echo "not ok - $editor differs from vscode (< vscode, > $editor):"
    diff "$work/vscode" "$work/$editor" | head -20
    status=1
  fi
done
exit $status
