#!/bin/sh
# What a terminal Vim really draws: runs Vim and, when it is installed,
# Neovim (or the editors named in $DEFT_EDITORS) in tmux, with the plugin
# on the runtime path as a user would have it, and looks at the screen and
# at where the cursor is.  test/test.vim cannot see either, and does not
# wait for the timer.  Needs tmux.
#
#   sh test/visual.sh
set -u
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'tmux kill-session -t deft-visual 2>/dev/null; rm -rf "$work"' EXIT
cat > "$work/vimrc" <<RC
set nocompatible encoding=utf-8 noswapfile laststatus=2 background=dark completeopt=menuone,noinsert
let &runtimepath = '$here,' . &runtimepath
filetype plugin indent on
syntax on
" a change of the text that does not move the cursor or change the mode,
" as another plugin may make
noremap <F8> <Cmd>call setline(6, '(deft MyType [first symbol2 :optional symbol3]')<CR>
inoremap <F8> <Cmd>call setline(6, '(deft MyType [second symbol2 :optional symbol3]')<CR>
RC

fails=0
check() { # check LABEL ACTUAL EXPECTED
  if [ "$2" = "$3" ]; then echo "ok - $editor: $1"; else echo "not ok - $editor: $1"; echo "    got:      $2"; echo "    expected: $3"; fails=$((fails + 1)); fi
}
screen() { tmux capture-pane -t deft-visual -p; }
row() { screen | sed -n "$(($1 + 1))p" | sed 's/ *$//'; }   # ROW is 0-based, like cursor_y
cursor() { tmux display-message -t deft-visual -p '#{cursor_x},#{cursor_y}'; }
keys() { tmux send-keys -t deft-visual "$@"; sleep 0.6; }
start() {
  tmux kill-session -t deft-visual 2>/dev/null
  rm -rf "$work/project"
  cp -r "$here/test/fixtures/project" "$work/project"
  tmux new-session -d -s deft-visual -x 100 -y 34 -c "$work/project" "TERM=xterm-256color $editor -u $work/vimrc -i NONE $1"
  sleep 2
}
hint=' :symbol1 :symbol2 :symbol3 (optional)'

for editor in ${DEFT_EDITORS:-vim nvim}; do
  command -v "$editor" > /dev/null || { echo "$editor: not installed, skipped"; continue; }

  # Line N of the buffer starts on row N - 1.
  start "$work/project/src/shapes/spec_examples.clj"
  check "fields line under the defnt"     "$(row 8)|$(row 9)" "(defnt foo [x y] MyType|  [symbol1 symbol2 symbol3]"
  check "the body follows it"             "$(row 10)" "  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))"
  check "missing methods under protocol, in the order of the protocol" \
    "$(row 17)|$(row 18)|$(row 19)" "  MyProtocol|  (required-method1 [arg1 arg2] ..)|  (required-method2 [some-other-arg] ..)"
  check "the deft closes after them"      "$(row 20)" "  )"
  check "one missing method"              "$(row 25)" "  (required-method1 [arg1 arg2] ..)"
  colours=$(tmux capture-pane -t deft-visual -p -e | sed -n '10,11p')
  case "$colours" in *'38;5;208m[symbol1'*'38;5;208msymbol1'*'38;5;208msymbol2'*) c=yes ;; *) c=no ;; esac
  check "the fields and their hint are dark orange (colour 208)" "$c" "yes"
  check "a local of the same name is not: two of the four symbols in the body" \
    "$(tmux capture-pane -t deft-visual -p -e | sed -n '11p' | grep -o '38;5;208m' | wc -l | tr -d ' ')" "2"
  keys ':set modified?' Enter
  check "the buffer is not modified"      "$(row 33)" "nomodified"

  keys 9G '$'
  check "cursor at the end of the defnt line, above the hint" "$(cursor)" "22,8"
  keys j
  check "j goes to the next line of the buffer"               "$(cursor)" "49,10"
  keys k A X
  check "typing at the end of the line goes into the line"    "$(row 8)" "(defnt foo [x y] MyTypeX"
  check "the type is unknown now: no hint"                    "$(row 9)" "  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))"
  keys BSpace
  check "the hint is back"                                    "$(row 9)" "  [symbol1 symbol2 symbol3]"
  keys Enter
  check "a new line opens under the hint"                     "$(row 8)|$(row 9)|$(row 10)" "(defnt foo [x y] MyType|  [symbol1 symbol2 symbol3]|"
  check "and the cursor is on it, indented"                   "$(cursor)" "2,10"
  keys Escape u
  check "undo takes the typing away, the hint stays"          "$(row 8)|$(row 9)|$(row 10)" "(defnt foo [x y] MyType|  [symbol1 symbol2 symbol3]|  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))"

  body='  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))'
  # (each on its own: the display has caught up with the move before the change)
  keys 9G 0 fM
  keys x
  check "a change that does not move the cursor: the type is unknown" "$(row 8)|$(row 9)" "(defnt foo [x y] yType|$body"
  keys u
  check "undo: the hint is back"                              "$(row 9)" "  [symbol1 symbol2 symbol3]"
  keys i
  keys DC
  check "Delete in Insert mode"                               "$(row 8)|$(row 9)" "(defnt foo [x y] yType|$body"
  keys Escape u
  check "undo: the hint is back again"                        "$(row 9)" "  [symbol1 symbol2 symbol3]"

  keys F8
  check "a change away from the cursor, in Normal mode"       "$(row 9)" "  [first symbol2 symbol3]"
  keys i
  keys F8
  check "and in Insert mode"                                  "$(row 9)" "  [second symbol2 symbol3]"
  keys Escape u u
  check "undo: the fields are as they were"                   "$(row 9)" "  [symbol1 symbol2 symbol3]"
  # CursorMovedI is not triggered while the completion menu is open
  keys G o '(defnt g [x] MyT' C-n
  keys y p e
  # (the menu covers the rest of the new line; the other two are the deft
  # and the hint of the defnt above)
  check "typing with the completion menu open"                "$(screen | grep -c -F '[symbol1 s')" "3"
  keys C-e Escape u

  keys G A
  check "constructor hint under the call being typed"         "$(row 27)|$(row 28)" "(>MyType| :symbol1 :symbol2 :symbol3 (optional)"
  check "the cursor stays in the call"                        "$(cursor)" "9,27"
  keys : s
  check "it stays while the arguments are typed"              "$(row 27)|$(row 28)" "(>MyType :s| :symbol1 :symbol2 :symbol3 (optional)"
  keys Escape
  check "and in Normal mode on the call"                      "$(screen | grep -c -e "$hint")" "1"
  keys v
  check "not while text is selected"                          "$(screen | grep -c -e "$hint")" "0"
  keys Escape
  keys gg
  check "not after the cursor left"                           "$(screen | grep -c -e "$hint")" "0"
  keys u

  keys ':set number' Enter
  check "with line numbers the hint is under the code"        "$(row 8)|$(row 9)" "  9 (defnt foo [x y] MyType|      [symbol1 symbol2 symbol3]"
  keys ':set nonumber' Enter

  # an option is looked at when the display is next brought up to date
  keys ':let g:deft_show_fields = 0' Enter gg
  check "g:deft_show_fields = 0 hides the fields line"        "$(row 9)" "  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))"
  check "and nothing else"                                    "$(row 17)" "  (required-method1 [arg1 arg2] ..)"
  keys ':let g:deft_show_fields = 1' Enter ':let g:deft_show_missing_methods = 0' Enter j
  check "g:deft_show_missing_methods = 0 hides the methods"   "$(row 9)|$(row 17)|$(row 18)" "  [symbol1 symbol2 symbol3]|  MyProtocol|  )"
  keys ':let g:deft_show_missing_methods = 1' Enter ':let g:deft_highlight_fields = 0' Enter ':DeftRefresh' Enter
  case "$(tmux capture-pane -t deft-visual -p -e | sed -n '11p')" in *'38;5;208msymbol1'*) c=yes ;; *) c=no ;; esac
  check "g:deft_highlight_fields = 0 takes the colour away"   "$c" "no"
  keys ':let g:deft_highlight_fields = 1' Enter ':let g:deft_show_constructor_args = 0' Enter G
  check "g:deft_show_constructor_args = 0 hides the arguments" "$(screen | grep -c -e "$hint")" "0"
  keys ':let g:deft_show_constructor_args = 1' Enter k j
  check "and 1 shows them again"                              "$(screen | grep -c -e "$hint")" "1"

  # Another file of the project: found through the ns form, read again
  # when this buffer is saved.
  start "$work/project/src/shapes/app.cljs"
  check "fields of a type of another namespace"   "$(row 13)|$(row 14)" "(defnt ring [c] Circle|  [radius :shapes.geo/pos colour border]"
  sed -i 's/(deft Circle \[radius/(deft Circle [diameter radius/' "$work/project/src/shapes/core.clj"
  keys ':write' Enter
  check "the other file changed: seen after :write" "$(row 14)" "  [diameter radius :shapes.geo/pos colour border]"
  keys ':edit src/shapes/geo.clj' Enter
  check "another buffer is drawn when it is entered" "$(row 16)|$(row 17)" "(defnt norm [p] Point|  [x y]"
  keys ':buffer #' Enter
  check "and the first one again when it is back"   "$(row 14)" "  [diameter radius :shapes.geo/pos colour border]"
done

[ "$fails" = 0 ] && echo "visual: all passed" || { echo "visual: $fails failed"; exit 1; }
