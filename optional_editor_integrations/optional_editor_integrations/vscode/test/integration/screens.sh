#!/bin/sh
# Take pictures of the extension in a real VS Code, for a look at what
# cannot be asserted (colours, where a hint sits).  Needs Xvfb.
#   sh test/integration/screens.sh OUTDIR
# leaves OUTDIR/<scene>.xwd, the raw screen (convert with any xwd reader).
set -e
out=$(mkdir -p "$1" && cd "$1" && pwd)
cd "$(dirname "$0")/../.."
rm -f "$out"/*.ready
Xvfb :87 -screen 0 1500x1000x24 -fbdir "$out" >/dev/null 2>&1 &
xvfb=$!
trap 'kill $xvfb 2>/dev/null' EXIT
sleep 1
DISPLAY=:87 DEFT_SCREENS="$out" DEFT_SUITE=screens.js node test/integration/run.js >"$out/log" 2>&1 &
node=$!
while kill -0 $node 2>/dev/null; do
  for ready in "$out"/*.ready; do
    [ -e "$ready" ] || continue
    cp "$out/Xvfb_screen0" "${ready%.ready}.xwd"
    rm "$ready"
  done
  sleep 0.3
done
ls "$out"/*.xwd
