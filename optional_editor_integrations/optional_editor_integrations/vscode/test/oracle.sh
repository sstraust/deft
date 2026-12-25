#!/bin/sh
# Compare the static analysis with the real deft library on the fixtures.
# Needs the Clojure CLI and network access the first time (deft is a git
# dependency of the fixture project).
set -e
cd "$(dirname "$0")"
node facts.js > /tmp/deft-facts.$$
(cd fixtures/project && clojure -M:test ../../oracle.clj) > /tmp/deft-oracle.$$
rm -rf fixtures/project/.cpcache   # the fixtures are the same in all three editors
if diff /tmp/deft-oracle.$$ /tmp/deft-facts.$$; then
  echo "oracle: the analysis agrees with deft on $(wc -l < /tmp/deft-facts.$$) facts"
  rm -f /tmp/deft-oracle.$$ /tmp/deft-facts.$$
else
  echo "oracle: DIFFERENT (< deft, > analysis)"
  exit 1
fi
