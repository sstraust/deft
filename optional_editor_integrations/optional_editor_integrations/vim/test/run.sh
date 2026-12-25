#!/bin/sh
# Runs test/test.vim in Vim and, when it is installed, in Neovim (or in
# the editors named in $DEFT_EDITORS).
#
#   sh test/run.sh
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here" || exit 1
status=0
for editor in ${DEFT_EDITORS:-vim nvim}; do
  command -v "$editor" > /dev/null || { echo "$editor: not installed, skipped"; continue; }
  log=$(mktemp)
  case "$editor" in
    *nvim*) DEFT_OUT=$log "$editor" -u NONE -i NONE --headless -S test/test.vim > /dev/null 2>&1 ;;
    *) DEFT_OUT=$log "$editor" -u NONE -i NONE -N -es -S test/test.vim > /dev/null 2>&1 ;;
  esac
  code=$?
  cat "$log"
  [ -s "$log" ] || echo "$editor: no result (exit code $code)"
  [ "$code" = 0 ] && [ -s "$log" ] || status=1
  rm -f "$log"
done
exit $status
