'use strict';
// node test/integration/run.js
// Downloads VS Code (once, into .vscode-test/) and runs suite.js inside
// it, with this extension loaded and a copy of the fixture project as
// the workspace.  On a machine without a display: xvfb-run -a node ...

const fs = require('fs');
const os = require('os');
const path = require('path');
const {runTests} = require('@vscode/test-electron');

async function main() {
  const root = path.resolve(__dirname, '../..');
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'deft-vscode-'));
  const project = path.join(scratch, 'project');
  fs.cpSync(path.join(root, 'test/fixtures/project'), project, {recursive: true});
  await runTests({
    extensionDevelopmentPath: root,
    extensionTestsPath: path.join(__dirname, process.env.DEFT_SUITE || 'suite.js'),
    extensionTestsEnv: {DEFT_FIXTURES: path.join(root, 'test/fixtures')},
    launchArgs: [project, '--disable-extensions', '--user-data-dir', path.join(scratch, 'user')],
  });
}

main().catch((error) => {
  console.error(error);
  process.exit(1);
});
