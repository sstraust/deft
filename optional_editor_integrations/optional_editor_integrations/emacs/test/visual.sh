#!/bin/sh
# What a terminal Emacs really draws: runs `emacs -nw` in tmux, looks at
# the screen and at where the cursor is.  The batch tests cannot see
# either.  Needs tmux.
#
#   sh test/visual.sh
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'tmux kill-session -t deft-visual 2>/dev/null; rm -rf "$work"' EXIT
cp -r "$here/test/fixtures/project" "$work/project"
printf '(deft A [b])\n(defnt f [x] A' > "$work/project/src/shapes/last.clj"
cat > "$work/init.el" <<INIT
(setq inhibit-startup-screen t make-backup-files nil create-lockfiles nil auto-save-default nil)
(require 'package)
(package-initialize)
(add-to-list 'load-path "$here")
(require 'deft-hints)
(add-hook 'find-file-hook #'deft-hints-mode)
INIT

fails=0
check() { # check LABEL ACTUAL EXPECTED
  if [ "$2" = "$3" ]; then echo "ok - $1"; else echo "not ok - $1"; echo "    got:      $2"; echo "    expected: $3"; fails=$((fails + 1)); fi
}
screen() { tmux capture-pane -t deft-visual -p; }
row() { screen | sed -n "$(($1 + 1))p" | sed 's/ *$//'; }   # ROW is 0-based, like cursor_y
cursor() { tmux display-message -t deft-visual -p '#{cursor_x},#{cursor_y}'; }
keys() { tmux send-keys -t deft-visual "$@"; sleep 0.6; }
start() {
  tmux kill-session -t deft-visual 2>/dev/null
  tmux new-session -d -s deft-visual -x 100 -y 30 "TERM=xterm-256color emacs -nw -Q -l $work/init.el $1"
  sleep 2.5
}

# The menu bar is row 0, so line N of the buffer starts on row N.
start "$work/project/src/shapes/spec_examples.clj"
check "fields line under the defnt"     "$(row 10)" "  [symbol1 symbol2 symbol3]"
check "the body follows it"             "$(row 11)" "  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))"
check "missing methods under protocol"  "$(row 19)$(row 20)" "  (required-method1 [arg1 arg2] ..)  (required-method2 [some-other-arg] ..)"
check "the deft closes after them"      "$(row 21)" "  )"
check "one missing method"              "$(row 26)" "  (required-method1 [arg1 arg2] ..)"
check "the buffer is not modified"      "$(screen | grep -c -e ':---  F1  spec_examples.clj')" "1"

keys M-g g 9 Enter C-e
check "cursor at the end of the defnt line, above the hint" "$(cursor)" "23,9"
keys C-n
check "next-line goes to the next line of the buffer"       "$(cursor)" "23,11"
keys C-p X
check "typing at the end of the line goes into the line"    "$(row 9)" "(defnt foo [x y] MyTypeX"
check "the type is unknown now: no hint"                    "$(row 10)" "  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))"
keys BSpace
check "the hint is back"                                    "$(row 10)" "  [symbol1 symbol2 symbol3]"
keys Enter
check "a new line opens above the hint's old place"         "$(row 9)|$(row 10)|$(row 11)" "(defnt foo [x y] MyType|  [symbol1 symbol2 symbol3]|"
check "and the cursor is on it"                             "$(cursor)" "2,11"
keys C-/ C-/ C-/

keys M-g g 9 Enter C-e
colours=$(tmux capture-pane -t deft-visual -p -e | sed -n '11,12p')
# 208 is "dark orange"; 166 is DarkOrange3, which the face uses when Emacs
# takes the background of the terminal to be light
case "$colours" in *'[3m'*'38;5;208m['*'38;5;208msymbol1'*|*'[3m'*'38;5;166m['*'38;5;166msymbol1'*) c=yes ;; *) c=no ;; esac
check "the fields are dark orange, their hint too and italic" "$c" "yes"

keys M-g g 27 Enter C-e
check "constructor hint while the cursor is in the call"   "$(screen | grep -c ' :symbol1 :symbol2 :symbol3 (optional)')" "1"
keys M-g g 22 Enter
check "and not after it left"                              "$(screen | grep -c ' :symbol1 :symbol2 :symbol3 (optional)')" "0"

# A last line without a newline.
start "$work/project/src/shapes/last.clj"
keys M-\>
check "hint under a last line without newline"  "$(row 2)|$(row 3)" "(defnt f [x] A|  [b]"
check "cursor stays at the end of the text"     "$(cursor)" "14,2"
keys ' ' '(' '>' A ' '
check "typing continues the line"               "$(row 2)" "(defnt f [x] A (>A"
check "both hints under it, constructor last"   "$(row 3)|$(row 4)" "  [b]|                :b"
check "cursor after the typed text"             "$(cursor)" "19,2"

[ "$fails" = 0 ] && echo "visual: all passed" || { echo "visual: $fails failed"; exit 1; }
