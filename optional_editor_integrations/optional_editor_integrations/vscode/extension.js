'use strict';
// VS Code integration for the deft Clojure library.  lib/analyzer.js
// works out what to show; this file shows it:
//
//   - uses of a type's fields get a text decoration;
//   - the hints (fields of a defnt, arguments of a constructor call,
//     missing protocol methods) are CodeLenses on the next line, or,
//     with deft.hintPlacement "inline", text after the end of the line.
//
// Nothing here edits a document.

const vscode = require('vscode');
const {analyze, annotate, ctorHint, Workspace} = require('./lib/analyzer');

const LANGUAGE = 'clojure';
// hint kind -> the setting that turns it on, in the order hints are shown
const SETTINGS = {fields: 'showFields', missing: 'showMissingMethods', ctor: 'showConstructorArgs'};
const KINDS = Object.keys(SETTINGS);

function activate(context) {
  const workspace = new Workspace();
  const analyses = new Map();
  // Goes up when files other than the document may have changed.
  let generation = 0;

  const fieldType = vscode.window.createTextEditorDecorationType({
    color: new vscode.ThemeColor('deft.fieldForeground'),
  });
  const hintType = (color) => vscode.window.createTextEditorDecorationType({
    after: {color: new vscode.ThemeColor(color), fontStyle: 'italic', margin: '0 0 0 3ch'},
  });
  const hintTypes = {
    fields: hintType('deft.fieldsHintForeground'),
    missing: hintType('deft.missingMethodForeground'),
    ctor: hintType('deft.constructorHintForeground'),
  };
  const lensesChanged = new vscode.EventEmitter();

  function analysis(document) {
    const key = document.uri.toString();
    let entry = analyses.get(key);
    if (!entry || entry.version !== document.version || entry.generation !== generation) {
      const failed = entry && !entry.info;
      entry = {version: document.version, generation, info: null, fields: [], hints: []};
      try {
        const info = analyze(document.getText(), document.uri.scheme === 'file' ? document.uri.fsPath : null);
        Object.assign(entry, {info}, annotate(info, workspace));
      } catch (error) {
        // Such as a form that is nested too deep.  Nothing is drawn until
        // the text changes; it is said once, not at every change.
        if (!failed) vscode.window.setStatusBarMessage(`deft: ${error.message}`, 10000);
      }
      analyses.set(key, entry);
    }
    return entry;
  }

  // What is shown for a document; cursor is the position the constructor
  // hint is for, if any.  Hints that go on a line of their own are
  // `lenses`, those at the end of a line `inline`: with "below" that is
  // only a hint under the last line, which has no next line to sit on.
  function drawn(document, cursor) {
    const config = vscode.workspace.getConfiguration('deft', document);
    const {info, fields, hints} = analysis(document);
    const all = hints.slice();
    const ctor = cursor && info && ctorHint(info, workspace, document.offsetAt(cursor));
    if (ctor) all.push(ctor);
    const shown = all.filter((hint) => config.get(SETTINGS[hint.kind]));
    shown.sort((a, b) => a.line - b.line || KINDS.indexOf(a.kind) - KINDS.indexOf(b.kind));
    const below = config.get('hintPlacement') !== 'inline';
    const isLens = (hint) => below && hint.line < document.lineCount - 1;
    return {
      fields: config.get('highlightFields')
        ? fields.map((f) => new vscode.Range(document.positionAt(f.s), document.positionAt(f.e)))
        : [],
      lenses: shown.filter(isLens),
      inline: shown.filter((hint) => !isLens(hint)),
    };
  }

  const cursorOf = (editor) => (editor.selection.isEmpty ? editor.selection.active : null);

  // The constructor hint moves with the cursor; the lenses are only
  // asked for again when it changed.
  const lastCtor = new WeakMap();

  function render(editor) {
    const document = editor.document;
    if (document.languageId !== LANGUAGE) return;
    const {fields, lenses, inline} = drawn(document, cursorOf(editor));
    editor.setDecorations(fieldType, fields);
    for (const kind of KINDS) {
      const texts = new Map();
      for (const hint of inline) {
        if (hint.kind === kind) texts.set(hint.line, [...(texts.get(hint.line) || []), hint.text]);
      }
      editor.setDecorations(hintTypes[kind], Array.from(texts, ([line, lines]) => ({
        range: new vscode.Range(document.lineAt(line).range.end, document.lineAt(line).range.end),
        renderOptions: {after: {contentText: lines.join('   ')}},
      })));
    }
    const ctor = JSON.stringify(lenses.filter((hint) => hint.kind === 'ctor'));
    if (lastCtor.get(editor) !== ctor) {
      lastCtor.set(editor, ctor);
      lensesChanged.fire();
    }
  }

  const renderAll = () => vscode.window.visibleTextEditors.forEach(render);

  function refresh() {
    workspace.reset();
    generation++;
    renderAll();
    lensesChanged.fire();
  }

  const lensProvider = {
    onDidChangeCodeLenses: lensesChanged.event,
    provideCodeLenses(document) {
      const editor = vscode.window.activeTextEditor;
      const cursor = editor && editor.document === document ? cursorOf(editor) : null;
      // A lens is drawn above its line: the line after the one it is about.
      return drawn(document, cursor).lenses.map((hint) => new vscode.CodeLens(
        new vscode.Range(hint.line + 1, 0, hint.line + 1, 0),
        {title: hint.text, command: ''}));
    },
  };

  const watcher = vscode.workspace.createFileSystemWatcher('**/*.{clj,cljs,cljc}');
  context.subscriptions.push(
    fieldType, ...Object.values(hintTypes), lensesChanged, watcher,
    vscode.languages.registerCodeLensProvider({language: LANGUAGE}, lensProvider),
    vscode.commands.registerCommand('deft.refresh', refresh),
    vscode.window.onDidChangeVisibleTextEditors(renderAll),
    vscode.window.onDidChangeTextEditorSelection((event) => render(event.textEditor)),
    vscode.workspace.onDidChangeTextDocument((event) => {
      for (const editor of vscode.window.visibleTextEditors) {
        if (editor.document === event.document) render(editor);
      }
    }),
    vscode.workspace.onDidOpenTextDocument(renderAll),
    vscode.workspace.onDidCloseTextDocument((document) => analyses.delete(document.uri.toString())),
    vscode.workspace.onDidSaveTextDocument(refresh),
    watcher.onDidCreate(refresh), watcher.onDidChange(refresh), watcher.onDidDelete(refresh),
    vscode.workspace.onDidChangeConfiguration((event) => {
      if (event.affectsConfiguration('deft')) {
        renderAll();
        lensesChanged.fire();
      }
    }));
  renderAll();

  // For the tests.
  return {drawn, onDidChangeCodeLenses: lensesChanged.event};
}

function deactivate() {}

module.exports = {activate, deactivate};
