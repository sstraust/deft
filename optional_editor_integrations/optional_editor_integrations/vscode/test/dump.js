'use strict';
// node dump.js view FILE
//     print FILE as the editor shows it
// node dump.js cases ROOT CASES
//     CASES has lines "PATH<TAB>LENGTH<TAB>CURSOR": analyse the first
//     LENGTH characters of ROOT/PATH ("-" for all of it) with the cursor
//     at character offset CURSOR ("-" for none), and print the dump; with
//     CURSOR "tree" print what the reader made of the text instead.
//     The Emacs and Vim tests have the same command; the outputs must
//     be equal.

const fs = require('fs');
const path = require('path');
const {Workspace} = require('../lib/analyzer');
const {dump, view, tree, chars} = require('./helper');

const [mode, ...args] = process.argv.slice(2);
const ws = new Workspace();
if (mode === 'view') {
  const file = path.resolve(args[0]);
  console.log(view(ws, fs.readFileSync(file, 'utf8'), file, null));
} else if (mode === 'cases') {
  const out = [];
  for (const line of fs.readFileSync(args[1], 'utf8').split('\n')) {
    if (!line) continue;
    const [rel, length, cursor] = line.split('\t');
    const file = path.resolve(args[0], rel);
    let text = fs.readFileSync(file, 'utf8');
    if (length !== '-') text = chars(text).slice(0, Number(length)).join('');
    out.push(`## ${rel} ${length} ${cursor}`);
    if (cursor === 'tree') out.push(tree(text));
    else out.push(...dump(ws, text, file, cursor === '-' ? null : Number(cursor)));
  }
  console.log(out.join('\n'));
} else {
  console.error('usage: dump.js view FILE | cases ROOT CASES');
  process.exit(2);
}
