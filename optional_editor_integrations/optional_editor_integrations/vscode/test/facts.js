'use strict';
// node facts.js: what the static analysis says about the fixtures, in
// the format of oracle.clj, to compare with the real library.

const path = require('path');
const {Workspace, headName, parseDeft, fieldKeyword, requiredMethods, missingMethods} = require('../lib/analyzer');

const project = path.join(__dirname, 'fixtures', 'project');
const ws = new Workspace();

function facts(info) {
  const visit = (node) => {
    if (!node.kids) return;
    const head = headName(node);
    const def = head === 'deft' && parseDeft(node);
    if (def) {
      const name = info.ns + '/' + def.name;
      const fields = def.fields.map((f) => (f.kw ? fieldKeyword(f.name, info, null) : f.name) + (f.optional ? '?' : ''));
      const missing = def.blocks.some((block) => missingMethods(ws, info, node, block).length > 0);
      console.log(['type', name, fields.join(' ')].join(' '));
      console.log(['bound', name, def.fields.filter((f) => !f.kw).map((f) => f.name).join(' ')].join(' '));
      console.log(['deft', name, missing ? 'throws' : 'ok'].join(' '));
    } else if (head === 'defp') {
      const proto = info.protos.find((p) => p.s === node.s);
      const methods = requiredMethods(ws, proto, info, new Set()).map((m) => m.ns + '/' + m.name);
      console.log(['proto', info.ns + '/' + proto.name, methods.join(' ')].join(' '));
    } else {
      node.kids.forEach(visit);
    }
  };
  info.root.forEach(visit);
}

for (const rel of ['src/shapes/draw.cljc', 'src/shapes/geo.clj', 'src/shapes/core.clj', 'test/shapes/core_test.clj',
  'src/shapes/edge_cases.clj']) {
  facts(ws.load(path.join(project, rel)));
}
