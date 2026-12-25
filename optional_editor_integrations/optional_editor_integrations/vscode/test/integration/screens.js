'use strict';
// Not a test: holds a few scenes on screen so that they can be looked
// at (see screens.sh).  After each scene it writes a file and waits.

const fs = require('fs');
const path = require('path');
const vscode = require('vscode');

const out = process.env.DEFT_SCREENS;
const project = vscode.workspace.workspaceFolders[0].uri.fsPath;
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function scene(name, rel, needle, settings) {
  const config = vscode.workspace.getConfiguration('deft');
  for (const [key, value] of Object.entries(settings)) {
    await config.update(key, value, vscode.ConfigurationTarget.Global);
  }
  const document = await vscode.workspace.openTextDocument(path.join(project, rel));
  const editor = await vscode.window.showTextDocument(document);
  const at = document.positionAt(document.getText().indexOf(needle) + needle.length);
  editor.selection = new vscode.Selection(at, at);
  editor.revealRange(new vscode.Range(at, at), vscode.TextEditorRevealType.InCenter);
  await sleep(4000);
  fs.writeFileSync(path.join(out, name + '.ready'), '');
  await sleep(2500);
}

exports.run = async function run() {
  await vscode.extensions.getExtension('sstraust.deft-hints').activate();
  await vscode.commands.executeCommand('workbench.action.closeSidebar');
  await vscode.commands.executeCommand('workbench.action.closeAuxiliaryBar');
  await vscode.commands.executeCommand('workbench.action.closePanel');
  for (const placement of ['below', 'inline']) {
    await scene(placement + '-defnt', 'src/shapes/core.clj', '(defnt shadows [c radius] Circle', {hintPlacement: placement});
    await scene(placement + '-deft', 'src/shapes/core.clj', '(def unit (>Circle :radius 1.0 ', {hintPlacement: placement});
    await scene(placement + '-typing', 'src/shapes/spec_examples.clj', '(>MyType ', {hintPlacement: placement});
  }
};
