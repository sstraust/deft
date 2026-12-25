'use strict';
// node --test test/
// Checks the analyzer against the expected files in fixtures/, which the
// Emacs and Vim tests read too.  UPDATE_EXPECTED=1 rewrites them; read
// the *.view files before committing the result.

const test = require('node:test');
const assert = require('node:assert');
const fs = require('fs');
const path = require('path');
const {Workspace} = require('../lib/analyzer');
const {dump, view, tree} = require('./helper');

const fixtures = path.join(__dirname, 'fixtures');
const project = path.join(fixtures, 'project');
const sources = ['src/shapes/core.clj', 'src/shapes/geo.clj', 'src/shapes/draw.cljc', 'src/shapes/unicode.cljc',
  'src/shapes/app.cljs', 'src/shapes/typing.clj', 'src/shapes/spec_examples.clj', 'test/shapes/core_test.clj',
  'src/shapes/edge_cases.clj', 'src/shapes/screen.cljs', 'modules/extra/src/shapes/extra.clj'];
const read = (file) => fs.readFileSync(file, 'utf8');

for (const rel of sources) {
  test(`expected output of ${rel}`, () => {
    const file = path.join(project, rel);
    const ws = new Workspace();
    const base = path.join(fixtures, 'expected', rel.replace(/\//g, '_'));
    const actual = {view: view(ws, read(file), file, null) + '\n', dump: dump(ws, read(file), file, null).join('\n') + '\n'};
    for (const kind of ['view', 'dump']) {
      if (process.env.UPDATE_EXPECTED) fs.writeFileSync(`${base}.${kind}`, actual[kind]);
      assert.strictEqual(actual[kind], read(`${base}.${kind}`));
    }
  });
}

test('constructor hints at the cursor', () => {
  const ws = new Workspace();
  for (const line of read(path.join(fixtures, 'cursors.tsv')).split('\n')) {
    if (!line || line.startsWith('#')) continue;
    const [rel, needle, expected] = line.split('\t');
    const file = path.join(project, rel);
    const text = read(file);
    const at = text.indexOf(needle);
    assert.ok(at >= 0, `${rel} has no ${needle}`);
    const cursor = Array.from(text.slice(0, at + needle.length)).length;
    const hint = dump(ws, text, file, cursor).filter((l) => l.startsWith('ctor '));
    assert.deepStrictEqual(hint, expected === 'none' ? [] : [expected], `${rel} after ${needle}`);
  }
});

const read1 = tree;

test('reader: prefixes and literals', () => {
  assert.strictEqual(read1('(a #_ ^:x b c)'), '(list a c)');
  assert.strictEqual(read1('(defnt ^:private ^{:a 1} foo [x])'), '(list defnt foo (vec x))');
  assert.strictEqual(read1("'a `b #'c ~d ~@e @f"), "'a 'b 'c d e f");
  assert.strictEqual(read1('#(% 1) #{1} #?(:clj 1) #?@(:cljs [2]) #:a{:b 1} #::c{:d 1} #js [1] #inst "x" ##Inf'),
    '(list % 1) (set 1) (list :clj 1) (list :cljs (vec 2)) (map :b 1) (map :d 1) (vec 1) "x" ##Inf');
  assert.strictEqual(read1('[\\( \\newline \\a\\b \\u03A9 \\\\ \\"]'), '(vec \\( \\newline \\a \\b \\u03A9 \\\\ \\")');
  assert.strictEqual(read1('"a\\"b(" #"re\\"x)" ; c (\n d'), '"a\\"b(" #"re\\"x)" d');
  assert.strictEqual(read1('#!/usr/bin/env bb\n(a) -1 +2 - -a 1/2 :k ::k/l'), '(list a) -1 +2 - -a 1/2 :k ::k/l');
});

test('reader: unbalanced text', () => {
  assert.strictEqual(read1('(a [b c) d'), '(list a (vec! b c)) d');
  assert.strictEqual(read1('(a b]} c)'), '(list a b c)');
  assert.strictEqual(read1('x) (y'), 'x (list! y)');
  assert.strictEqual(read1('(a (b\n(c d)'), '(list! a (list! b)) (list c d)');
  assert.strictEqual(read1('(a (b\n (c d)'), '(list! a (list! b (list c d)))');
  // a "(" in column 0 only starts a new form when the one before is unclosed
  assert.strictEqual(read1('(comment\n(a)\n)\n(b'), '(list comment (list a)) (list! b)');
  assert.strictEqual(read1('(a "unterminated\n(b)'), '(list! a "unterminated\n(b))');
  assert.strictEqual(read1("(a ' ) ^ #_"), '(list a)');
});

test('reader: what goes on after the end of a line', () => {
  assert.strictEqual(read1('(a "b\nc\\"\nd" e) "f\\\n" g'), '(list a "b\nc\\"\nd" e) "f\\\n" g');
  assert.strictEqual(read1('[\\\n a \\'), '(vec! \\\n a \\)');
  assert.strictEqual(read1('#"x\ny" z'), '#"x\ny" z');
});

test('deep nesting', () => {
  const ws = new Workspace();
  const text = '(deft A [b])\n(defnt f [x] A ' + '(do '.repeat(390) + 'b' + ')'.repeat(391);
  assert.deepStrictEqual(dump(ws, text, null, null), ['field 2:1575-1576', 'fields 2 2 [b]']);
});
