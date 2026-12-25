'use strict';
// node cases.js ROOT [STEP [CURSOR_STEP]]
//     print cases for dump.js (and test/dump.el, test/dump.vim) from every
//     Clojure file under ROOT: the whole file with no cursor, as a tree,
//     and with the cursor at every CURSOR_STEP (default 3) characters;
//     then the file as it is while being typed, cut off after every STEP
//     (default 7) characters, with the cursor at the end and as a tree.
//     ../../crosscheck.sh runs them in all three editors.

const fs = require('fs');
const path = require('path');

const root = path.resolve(process.argv[2]);
const step = Number(process.argv[3] || 7);
const cursorStep = Number(process.argv[4] || 3);
const files = [];
(function walk(dir) {
  for (const name of fs.readdirSync(dir).sort()) {
    const file = path.join(dir, name);
    if (fs.statSync(file).isDirectory()) {
      if (name !== 'node_modules' && !name.startsWith('.')) walk(file);
    } else if (/\.clj[cs]?$/.test(name)) {
      files.push(path.relative(root, file));
    }
  }
})(root);

const out = [];
for (const rel of files) {
  const length = Array.from(fs.readFileSync(path.join(root, rel), 'utf8')).length;
  out.push(`${rel}\t-\t-`, `${rel}\t-\ttree`);
  for (let cursor = 0; cursor <= length; cursor += cursorStep) out.push(`${rel}\t-\t${cursor}`);
  for (let cut = 1; cut < length; cut += step) out.push(`${rel}\t${cut}\t${cut}`, `${rel}\t${cut}\ttree`);
}
console.log(out.join('\n'));
