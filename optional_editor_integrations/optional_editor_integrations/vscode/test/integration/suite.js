'use strict';
// Runs inside VS Code (see run.js): the extension against real editors.

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const vscode = require('vscode');

const fixtures = process.env.DEFT_FIXTURES;
const project = vscode.workspace.workspaceFolders[0].uri.fsPath;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const config = () => vscode.workspace.getConfiguration('deft');
const set = (name, value) => config().update(name, value, vscode.ConfigurationTarget.Global);

async function open(rel) {
  const document = await vscode.workspace.openTextDocument(path.join(project, rel));
  return vscode.window.showTextDocument(document);
}

// What is drawn, as the lines of the expected *.dump files.
function dumpOf(api, editor, cursor) {
  const {fields, lenses, inline} = api.drawn(editor.document, cursor || null);
  const out = fields.map((r) => `field ${r.start.line + 1}:${r.start.character}-${r.end.character}`);
  const hints = [...lenses, ...inline].sort((a, b) => a.line - b.line);
  return out.concat(hints.map((h) => `${h.kind} ${h.line + 1} ${h.col} ${h.text}`));
}

const lensesOf = async (editor) => (await vscode.commands.executeCommand(
  'vscode.executeCodeLensProvider', editor.document.uri))
  .map((lens) => `${lens.range.start.line + 1} ${lens.command.title}`);

// Put the cursor right after the first `needle` of the document.
function cursorAfter(editor, needle) {
  const at = editor.document.getText().indexOf(needle);
  assert.ok(at >= 0, needle);
  const position = editor.document.positionAt(at + needle.length);
  editor.selection = new vscode.Selection(position, position);
  return position;
}

const tests = {
  async 'fixtures are drawn as expected'(api) {
    // the columns of the dump are in characters; these files are ASCII
    for (const rel of ['src/shapes/core.clj', 'src/shapes/geo.clj', 'src/shapes/app.cljs',
      'src/shapes/typing.clj', 'src/shapes/spec_examples.clj', 'test/shapes/core_test.clj',
      'src/shapes/edge_cases.clj', 'src/shapes/screen.cljs', 'modules/extra/src/shapes/extra.clj']) {
      const editor = await open(rel);
      const expected = fs.readFileSync(path.join(fixtures, 'expected', rel.replace(/\//g, '_') + '.dump'), 'utf8');
      assert.strictEqual(dumpOf(api, editor).join('\n') + '\n', expected, rel);
      assert.strictEqual(editor.document.isDirty, false);
    }
  },

  async 'hints are CodeLenses on the next line'(api) {
    const editor = await open('src/shapes/core.clj');
    cursorAfter(editor, '(ns shapes.core');
    const lenses = await lensesOf(editor);
    assert.ok(lenses.includes('77 [radius ::geo/pos colour border]'), lenses.join('\n'));
    assert.ok(lenses.includes('44 (perimeter [this] ..)'), lenses.join('\n'));
    assert.ok(lenses.includes('44 (scale [this factor] ..)'), lenses.join('\n'));
    assert.ok(!lenses.some((lens) => lens.includes(':radius')), 'no constructor hint outside a call');
    assert.strictEqual(lenses.length, 13);
  },

  async 'the constructor hint follows the cursor'(api) {
    const editor = await open('src/shapes/core.clj');
    cursorAfter(editor, '(def unit (>Circle :radius 1.0 ');
    await sleep(300);
    const args = ':radius ::geo/pos :colour (optional) :border (optional)';
    assert.ok((await lensesOf(editor)).includes('123 ' + args));
    cursorAfter(editor, '(>Point :x');
    await sleep(300);
    assert.ok((await lensesOf(editor)).includes('123 :x :y'));
    cursorAfter(editor, '(def unit ');
    await sleep(300);
    assert.ok(!(await lensesOf(editor)).some((lens) => lens.startsWith('123 ')));
    // VS Code is told to ask for the lenses again when the hint changes,
    // and only then
    let changes = 0;
    const subscription = api.onDidChangeCodeLenses(() => changes++);
    cursorAfter(editor, '(def unit (>Circle :radius 1.0 ');
    await sleep(300);
    assert.strictEqual(changes, 1);
    cursorAfter(editor, '(def unit (>Circle :radius');
    await sleep(300);
    assert.strictEqual(changes, 1);
    cursorAfter(editor, '(def unit ');
    await sleep(300);
    assert.strictEqual(changes, 2);
    subscription.dispose();
    // with a selection there is no hint
    const at = editor.document.positionAt(editor.document.getText().indexOf('(def unit (>Circle') + 14);
    editor.selection = new vscode.Selection(at, at.translate(0, 3));
    await sleep(300);
    assert.ok(!(await lensesOf(editor)).some((lens) => lens.startsWith('123 ')));
  },

  async 'every feature has a setting'(api) {
    const editor = await open('src/shapes/core.clj');
    const cursor = cursorAfter(editor, '(def unit (>Circle :radius 1.0 ');
    const kinds = () => {
      const {fields, lenses, inline} = api.drawn(editor.document, cursor);
      const hints = [...lenses, ...inline];
      return {
        fields: fields.length,
        shown: ['fields', 'ctor', 'missing'].filter((kind) => hints.some((h) => h.kind === kind)).join(' '),
      };
    };
    assert.deepStrictEqual(kinds(), {fields: 31, shown: 'fields ctor missing'});
    const cases = [
      ['highlightFields', {fields: 0, shown: 'fields ctor missing'}],
      ['showFields', {fields: 31, shown: 'ctor missing'}],
      ['showConstructorArgs', {fields: 31, shown: 'fields missing'}],
      ['showMissingMethods', {fields: 31, shown: 'fields ctor'}],
    ];
    for (const [name, expected] of cases) {
      await set(name, false);
      assert.deepStrictEqual(kinds(), expected, name);
      await set(name, undefined);
    }
    assert.deepStrictEqual(kinds(), {fields: 31, shown: 'fields ctor missing'});
  },

  async 'inline placement uses no lenses'(api) {
    const editor = await open('src/shapes/core.clj');
    cursorAfter(editor, '(def unit (>Circle :radius 1.0 ');
    const before = api.drawn(editor.document, editor.selection.active);
    assert.strictEqual(before.inline.length, 0);
    assert.strictEqual(before.lenses.length, 14);
    await set('hintPlacement', 'inline');
    await sleep(300);
    const after = api.drawn(editor.document, editor.selection.active);
    assert.strictEqual(after.lenses.length, 0);
    assert.strictEqual(after.inline.length, 14);
    assert.deepStrictEqual(await lensesOf(editor), []);
    await set('hintPlacement', undefined);
  },

  async 'hints appear while typing, and typing is all that edits'(api) {
    const file = path.join(project, 'src/shapes/scratch.clj');
    fs.writeFileSync(file, '(ns shapes.scratch\n  (:require [deft.core :refer [defnt]]\n            [shapes.core :as core]))\n\n');
    const editor = await open('src/shapes/scratch.clj');
    const type = async (text) => {
      const end = editor.document.lineAt(editor.document.lineCount - 1).range.end;
      await editor.edit((edit) => edit.insert(end, text));
      const now = editor.document.lineAt(editor.document.lineCount - 1).range.end;
      editor.selection = new vscode.Selection(now, now);
      await sleep(100);
      return dumpOf(api, editor, now);
    };
    assert.deepStrictEqual(await type('(defnt area [c] core/Circ'), []);
    assert.deepStrictEqual(await type('le'), ['fields 5 2 [radius :shapes.geo/pos colour border]']);
    // on the last line there is no next line for a lens: shown inline
    assert.strictEqual(api.drawn(editor.document, null).inline.length, 1);
    assert.deepStrictEqual(await type('\n  (* radius 2'),
      ['field 6:5-11', 'fields 5 2 [radius :shapes.geo/pos colour border]']);
    assert.strictEqual(api.drawn(editor.document, null).lenses.length, 1);
    assert.deepStrictEqual((await type(')\n\n(core/>Circle ')).slice(-1),
      ['ctor 8 1 :radius :shapes.geo/pos :colour (optional) :border (optional)']);
    assert.strictEqual(editor.document.getText().split('\n').slice(4).join('\n'),
      '(defnt area [c] core/Circle\n  (* radius 2)\n\n(core/>Circle ');
    await vscode.commands.executeCommand('workbench.action.files.revert');
  },

  async 'a change in another file shows after it is saved'(api) {
    const editor = await open('src/shapes/app.cljs');
    const hint = () => dumpOf(api, editor).find((line) => line.startsWith('fields 12 '));
    assert.strictEqual(hint(), 'fields 12 2 [radius :shapes.geo/pos colour border]');
    const core = path.join(project, 'src/shapes/core.clj');
    fs.writeFileSync(core, fs.readFileSync(core, 'utf8').replace(':optional border]', ':optional border\n              weight]'));
    for (let i = 0; i < 50 && !hint().includes('weight'); i++) await sleep(100);
    assert.strictEqual(hint(), 'fields 12 2 [radius :shapes.geo/pos colour border weight]');
    // a namespace whose file did not exist when it was first looked for
    const end = editor.document.positionAt(editor.document.getText().length);
    await editor.edit((edit) => edit.insert(end, '(defnt f [x] shapes.added/Thing\n  size)\n'));
    const added = () => dumpOf(api, editor).find((line) => line.includes('[size]'));
    assert.strictEqual(added(), undefined);
    fs.writeFileSync(path.join(project, 'src/shapes/added.cljc'), '(ns shapes.added)\n(deft Thing [size])\n');
    for (let i = 0; i < 50 && !added(); i++) await sleep(100);
    assert.strictEqual(added(), 'fields 16 2 [size]');
    await vscode.commands.executeCommand('workbench.action.files.revert');
  },

  async 'text that is nested too deep gets no hints, and no error'(api) {
    const editor = await open('src/shapes/typing.clj');
    const end = () => editor.document.positionAt(editor.document.getText().length);
    assert.notDeepStrictEqual(dumpOf(api, editor), []);
    await editor.edit((edit) => edit.insert(end(), '\n' + '('.repeat(200000)));
    assert.deepStrictEqual(dumpOf(api, editor), []);
    assert.deepStrictEqual(await lensesOf(editor), []);
    await vscode.commands.executeCommand('workbench.action.files.revert');
    assert.notDeepStrictEqual(dumpOf(api, editor), []);
  },
};

exports.run = async function run() {
  const extension = vscode.extensions.getExtension('sstraust.deft-hints');
  const api = await extension.activate();
  let failed = 0;
  for (const [name, test] of Object.entries(tests)) {
    try {
      await test(api);
      console.log(`ok - ${name}`);
    } catch (error) {
      failed++;
      console.log(`not ok - ${name}\n${error.stack}`);
    }
  }
  if (failed) throw new Error(`${failed} of ${Object.keys(tests).length} tests failed`);
};
