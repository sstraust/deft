'use strict';
// Shared by the tests: the analysis of a text in the two forms the
// expected files use.
//
//   dump  one line per thing to draw, the form all three editors'
//         tests compare:
//           field LINE:COL-COL       a highlighted field (line 1-based,
//                                    columns 0-based, in characters)
//           fields LINE COL TEXT     a hint below LINE, indented by COL
//           missing LINE COL TEXT
//           ctor LINE COL TEXT       only with a cursor
//   view  the source as the editor shows it: fields in «», hint lines
//         in place, marked F, M or C in the margin.

const {parse, analyze, annotate, ctorHint, lineOf, colOf} = require('../lib/analyzer');

const chars = (text) => Array.from(text);

// cursor: offset in characters, or null.
function compute(ws, text, file, cursor) {
  const info = analyze(text, file);
  const {fields, hints} = annotate(info, ws);
  const all = hints.slice();
  if (cursor !== null) {
    const hint = ctorHint(info, ws, chars(text).slice(0, cursor).join('').length);
    if (hint) all.push(hint);
  }
  all.sort((a, b) => a.line - b.line);
  fields.sort((a, b) => a.s - b.s);
  return {info, fields, hints: all};
}

function dump(ws, text, file, cursor) {
  const {info, fields, hints} = compute(ws, text, file, cursor);
  const out = fields.map((f) => {
    const col = colOf(info, f.s);
    return `field ${lineOf(info, f.s) + 1}:${col}-${col + chars(text.slice(f.s, f.e)).length}`;
  });
  for (const h of hints) out.push(`${h.kind} ${h.line + 1} ${h.col} ${h.text}`);
  return out;
}

function view(ws, text, file, cursor) {
  const {info, fields, hints} = compute(ws, text, file, cursor);
  let marked = '';
  let at = 0;
  for (const f of fields) {
    marked += text.slice(at, f.s) + '«' + text.slice(f.s, f.e) + '»';
    at = f.e;
  }
  marked += text.slice(at);
  const out = [];
  marked.split('\n').forEach((line, i) => {
    out.push(('   ' + line).trimEnd());
    for (const h of hints) {
      if (h.line === i) out.push(` ${h.kind[0].toUpperCase()} ${' '.repeat(h.col)}${h.text}`);
    }
  });
  return out.join('\n');
}

// A compact picture of what the reader made of a text.
function tree(text) {
  const show = (node) => (node.kids
    ? `(${node.t}${node.closed ? '' : '!'}${node.kids.map((kid) => ' ' + show(kid)).join('')})`
    : (node.q ? "'" : '') + text.slice(node.s, node.e));
  return parse(text).map(show).join(' ');
}

module.exports = {dump, view, tree, chars};
