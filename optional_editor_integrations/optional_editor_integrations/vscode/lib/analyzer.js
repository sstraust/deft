'use strict';
// Static analysis of Clojure source for the deft library
// (https://github.com/sstraust/deft).  No editor API in here: it reads
// text, and files of the same project, and returns what to draw.
//
//   analyze(text, file)        the forms of one file and what it defines
//   annotate(info, workspace)  field uses, and the hint lines below code
//   ctorHint(info, ws, offset) the arguments of the constructor call at offset
//
// The Emacs and Vim integrations implement the same rules; the fixtures
// under test/ hold all three to the same output.

const fs = require('fs');
const path = require('path');

// ---------------------------------------------------------------- reader

const WS = ' \t\n\r\f,';
// What ends a symbol, keyword or number.
const TERM = WS + '()[]{}";@^`~\\';

function isAlnum(c) {
  return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
}

// Tokens are {k, s, e}: kind, start and end offset.  Kinds:
//   open (t: node type, d: its closer)   close (d)
//   sym  kw  str  other                  atoms
//   discard  #_: the next form is not code
//   meta     ^: the next form is metadata of the one after it
//   quote    ' ` #': the next form is quoted
function tokenize(text) {
  const toks = [];
  const n = text.length;
  const symEnd = (j) => {
    while (j < n && !TERM.includes(text[j])) j++;
    return j;
  };
  const strEnd = (j) => {
    while (j < n) {
      if (text[j] === '\\') j += 2;
      else if (text[j] === '"') return j + 1;
      else j++;
    }
    return n;
  };
  const lineEnd = (j) => {
    const k = text.indexOf('\n', j);
    return k < 0 ? n : k;
  };
  const open = (s, e, t, d) =>
    toks.push({k: 'open', s, e, t, d, col0: s === 0 || text[s - 1] === '\n'});
  let i = 0;
  while (i < n) {
    const c = text[i];
    if (WS.includes(c)) i++;
    else if (c === ';') i = lineEnd(i);
    else if (c === '(') open(i, ++i, 'list', ')');
    else if (c === '[') open(i, ++i, 'vec', ']');
    else if (c === '{') open(i, ++i, 'map', '}');
    else if (c === ')' || c === ']' || c === '}') toks.push({k: 'close', s: i, e: ++i, d: c});
    else if (c === '"') { const e = strEnd(i + 1); toks.push({k: 'str', s: i, e}); i = e; }
    else if (c === '\\') {
      // \a  \newline  Ω  \(
      let j = i + 1;
      if (j < n) {
        const first = text[j];
        j += text.codePointAt(j) > 0xffff ? 2 : 1;
        if (isAlnum(first)) while (j < n && isAlnum(text[j])) j++;
      }
      toks.push({k: 'other', s: i, e: j});
      i = j;
    }
    else if (c === '^') toks.push({k: 'meta', s: i, e: ++i});
    else if (c === "'" || c === '`') toks.push({k: 'quote', s: i, e: ++i});
    else if (c === '~') i += text[i + 1] === '@' ? 2 : 1;
    else if (c === '@') i++;
    else if (c === '#') {
      const d = text[i + 1];
      if (d === '(') { open(i, i + 2, 'list', ')'); i += 2; }
      else if (d === '{') { open(i, i + 2, 'set', '}'); i += 2; }
      else if (d === '"') { const e = strEnd(i + 2); toks.push({k: 'str', s: i, e}); i = e; }
      else if (d === '_') { toks.push({k: 'discard', s: i, e: i + 2}); i += 2; }
      else if (d === '^') { toks.push({k: 'meta', s: i, e: i + 2}); i += 2; }
      else if (d === "'") { toks.push({k: 'quote', s: i, e: i + 2}); i += 2; }
      else if (d === '!') i = lineEnd(i);
      else if (d === '?') {
        // reader conditional: #?(...) and #?@(...)
        let j = i + 2;
        if (text[j] === '@') j++;
        if (text[j] === '(') { open(i, j + 1, 'list', ')'); j++; }
        i = j;
      }
      else if (d === '#') { const e = symEnd(i + 2); toks.push({k: 'other', s: i, e}); i = e; }
      // #:ns{...}, #inst "...", #js {...}: the tag is skipped, the form stays
      else i = symEnd(i + 1);
    }
    else {
      const e = symEnd(i);
      const d = text[i + 1];
      const k = c === ':' ? 'kw'
        : (c >= '0' && c <= '9') || ((c === '+' || c === '-') && d >= '0' && d <= '9') ? 'other'
        : 'sym';
      toks.push({k, s: i, e});
      i = e;
    }
  }
  return toks;
}

// Nodes are {t, s, e} with, for an atom, text and, for a collection,
// kids and closed.  t is list, vec, map, set, sym, kw, str or other.
// A collection that is not closed has e at the end of its last token
// and x where the reader gave up on it.  q marks a quoted form.
//
// The reader never fails.  A closer closes the nearest collection of its
// kind and ends the unclosed ones inside it; one that matches nothing is
// skipped.  When a top-level form is still open at the end of the text,
// it is cut at the next "(" in column 0: the text is being typed, and a
// form that starts a line there is almost certainly the next top-level
// form, not part of this one.
function parse(text) {
  const toks = tokenize(text);
  const n = toks.length;
  const expect = {')': 0, ']': 0, '}': 0};

  // Read the form at token i, not going past token limit.
  // Returns [node or null, next token, whether it ran into the limit].
  function form(i, limit) {
    if (i >= limit) return [null, i, false];
    const t = toks[i];
    if (t.k === 'close') return [null, i, false];
    if (t.k === 'discard' || t.k === 'meta' || t.k === 'quote') {
      let r = form(i + 1, limit);
      if (t.k === 'quote') { if (r[0]) r[0].q = true; }
      else if (t.k === 'meta' && !r[2]) r = form(Math.max(r[1], i + 1), limit);
      else r[0] = null;
      return [r[0], Math.max(r[1], i + 1), r[2]];
    }
    if (t.k !== 'open') {
      return [{t: t.k, s: t.s, e: t.e, text: text.slice(t.s, t.e)}, i + 1, false];
    }
    const node = {t: t.t, s: t.s, e: t.e, kids: [], closed: false};
    const stop = (j) => { node.x = j < n ? toks[j].s : text.length; };
    let j = i + 1;
    let hit = false;
    expect[t.d]++;
    for (;;) {
      if (j >= limit) { hit = true; stop(limit); break; }
      const u = toks[j];
      if (u.k === 'close') {
        if (u.d === t.d) { node.e = u.e; node.closed = true; j++; break; }
        if (expect[u.d] > 0) { stop(j); break; }
        j++;
        continue;
      }
      const r = form(j, limit);
      if (r[0]) node.kids.push(r[0]);
      j = r[1];
      node.e = toks[j - 1].e;
      if (r[2]) { hit = true; stop(limit); break; }
    }
    expect[t.d]--;
    return [node, j, hit];
  }

  const root = [];
  let i = 0;
  while (i < n) {
    if (toks[i].k === 'close') { i++; continue; }
    let r = form(i, n);
    if (r[2]) {
      let j = i + 1;
      while (j < n && !(toks[j].k === 'open' && toks[j].d === ')' && toks[j].col0)) j++;
      if (j < n) r = form(i, j);
    }
    if (r[0]) root.push(r[0]);
    i = r[1];
  }
  return root;
}

// ----------------------------------------------------------- definitions

const isSym = (node) => !!node && node.t === 'sym';
const isKw = (node, text) => !!node && node.t === 'kw' && (text === undefined || node.text === text);
const isColl = (node, t) => !!node && node.t === t;

// "a.b/c" -> ["a.b", "c"], "c" -> [null, "c"], "/" -> [null, "/"]
function splitSym(text) {
  const i = text.indexOf('/');
  return i > 0 && text.length > 1 ? [text.slice(0, i), text.slice(i + 1)] : [null, text];
}

// The name a list is called by, without its namespace: (d/deft ...) -> "deft".
function headName(node) {
  return isColl(node, 'list') && isSym(node.kids[0]) ? splitSym(node.kids[0].text)[1] : null;
}

// The fields of (deft Name [fields...]), as deft's compute-fields-to-types
// reads them: any number of :optional, a name, then maybe "- schema".
// A name is a symbol, or a namespaced keyword that is not destructured.
function parseFields(vec) {
  const fields = [];
  const kids = vec.kids;
  let i = 0;
  while (i < kids.length) {
    let optional = false;
    while (isKw(kids[i], ':optional')) { optional = true; i++; }
    if (i >= kids.length) break;
    const f = kids[i];
    i += isSym(kids[i + 1]) && kids[i + 1].text === '-' ? 3 : 1;
    if (f.t === 'sym' || f.t === 'kw') fields.push({name: f.text, kw: f.t === 'kw', optional});
  }
  return fields;
}

// (deft Name [fields] :record-like? opts... Protocol opts... (method [args] body)... ...)
function parseDeft(node) {
  const kids = node.kids;
  if (!isSym(kids[1]) || !isColl(kids[2], 'vec')) return null;
  let i = 3;
  while (isKw(kids[i], ':record-like')) i++;
  while (isKw(kids[i])) i += 2;
  const blocks = [];
  while (i < kids.length) {
    const block = {proto: kids[i], opts: {}, impls: [], last: kids[i]};
    i++;
    while (isKw(kids[i])) {
      block.opts[kids[i].text] = kids[i + 1];
      block.last = kids[i + 1] || kids[i];
      i += 2;
    }
    while (isColl(kids[i], 'list')) {
      block.impls.push(kids[i]);
      block.last = kids[i];
      i++;
    }
    blocks.push(block);
  }
  return {name: kids[1].text, s: node.s, fields: parseFields(kids[2]), blocks};
}

// (defp Name docstring? opts... (method [args]...)...)
function parseDefp(node, text) {
  const kids = node.kids;
  if (!isSym(kids[1])) return null;
  const opts = {};
  let i = 2;
  for (;;) {
    if (isColl(kids[i], 'str')) i++;
    else if (isKw(kids[i])) { opts[kids[i].text] = kids[i + 1]; i += 2; }
    else break;
  }
  const methods = [];
  for (; i < kids.length; i++) {
    const sig = kids[i];
    if (!isColl(sig, 'list') || !isSym(sig.kids[0])) continue;
    const args = sig.kids.find((kid) => kid.t === 'vec');
    methods.push({
      name: sig.kids[0].text,
      args: args ? text.slice(args.s, args.e).replace(/[ \t\r\n\f]+/g, ' ') : '[this]',
    });
  }
  const symbols = (vec) => (isColl(vec, 'vec') ? vec.kids : []);
  const externals = [];
  for (const m of symbols(opts[':external-methods'])) {
    if (isSym(m)) externals.push(m.text);
    else if (isColl(m, 'map')) {
      // {:method draw :key-fn f}
      const k = m.kids.findIndex((kid) => isKw(kid, ':method'));
      if (k >= 0 && isSym(m.kids[k + 1])) externals.push(m.kids[k + 1].text);
    }
  }
  const parents = symbols(opts[':extends']).filter(isSym).map((p) => p.text);
  return {name: kids[1].text, s: node.s, methods, externals, extends: parents};
}

// The namespace of the file and what its ns form requires.
// aliases and refers are lists of [name, namespace]; the first match wins.
function parseNs(root) {
  const out = {ns: null, aliases: [], refers: [], referAll: []};
  const form = root.find((node) => headName(node) === 'ns' && node.kids[0].text === 'ns');
  if (!form || !isSym(form.kids[1])) return out;
  out.ns = form.kids[1].text;
  for (const clause of form.kids) {
    if (!isColl(clause, 'list') || !isKw(clause.kids[0])) continue;
    const kind = clause.kids[0].text;
    if (kind !== ':require' && kind !== ':require-macros' && kind !== ':use') continue;
    for (const spec of clause.kids.slice(1)) {
      if (isSym(spec)) {
        if (kind === ':use') out.referAll.push(spec.text);
        continue;
      }
      if (!isColl(spec, 'vec') || !isSym(spec.kids[0])) continue;
      const lib = spec.kids[0].text;
      let all = kind === ':use';
      for (let i = 1; i + 1 < spec.kids.length; i += 2) {
        const opt = spec.kids[i];
        const value = spec.kids[i + 1];
        if (!isKw(opt)) break;
        if ((opt.text === ':as' || opt.text === ':as-alias') && isSym(value)) {
          out.aliases.push([value.text, lib]);
        } else if (opt.text === ':refer' || opt.text === ':refer-macros' || opt.text === ':only') {
          all = isKw(value, ':all');
          if (isColl(value, 'vec')) {
            for (const name of value.kids) if (isSym(name)) out.refers.push([name.text, lib]);
          }
        }
      }
      if (all) out.referAll.push(lib);
    }
  }
  return out;
}

const lookup = (pairs, key) => {
  const pair = pairs.find((p) => p[0] === key);
  return pair ? pair[1] : null;
};

// Everything the other functions need to know about one file.
function analyze(text, file) {
  const root = parse(text);
  const info = {file: file || null, text, root, types: [], protos: [], ...parseNs(root)};
  const lineStarts = [0];
  for (let i = text.indexOf('\n'); i >= 0; i = text.indexOf('\n', i + 1)) lineStarts.push(i + 1);
  info.lineStarts = lineStarts;
  // deft and defp are found at any depth: tests define them inside deftest.
  const visit = (node) => {
    if (!node.kids) return;
    const head = headName(node);
    const def = head === 'deft' ? parseDeft(node) : head === 'defp' ? parseDefp(node, text) : null;
    if (def) (head === 'deft' ? info.types : info.protos).push(def);
    node.kids.forEach(visit);
  };
  root.forEach(visit);
  return info;
}

// 0-based line of an offset.
function lineOf(info, offset) {
  const starts = info.lineStarts;
  let lo = 0;
  let hi = starts.length - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (starts[mid] <= offset) lo = mid; else hi = mid - 1;
  }
  return lo;
}

// Column of an offset, counted in characters (code points).
function colOf(info, offset) {
  const start = info.lineStarts[lineOf(info, offset)];
  return Array.from(info.text.slice(start, offset)).length;
}

// ------------------------------------------------------------- workspace

const MARKERS = ['deps.edn', 'project.clj', 'shadow-cljs.edn', 'bb.edn', 'build.boot', '.git'];
const SKIP_DIRS = new Set(['node_modules', 'target', 'out']);
const SOURCE_DIR_DEPTH = 3;

const isFile = (file) => {
  try { return fs.statSync(file).isFile(); } catch (e) { return false; }
};
const isDir = (file) => {
  try { return fs.statSync(file).isDirectory(); } catch (e) { return false; }
};

// Finds and reads the other files of a project.  Files are read from
// disk and parsed again when their modification time or size changes;
// where a namespace lives is remembered until reset().
class Workspace {
  constructor() {
    this.files = new Map();
    this.reset();
  }

  reset() {
    this.nsFiles = new Map();
    this.dirs = new Map();
  }

  // The analysis of a file on disk, or null.
  load(file) {
    let stat;
    try { stat = fs.statSync(file); } catch (e) { return null; }
    if (!stat.isFile()) return null;
    const key = stat.mtimeMs + ':' + stat.size;
    const cached = this.files.get(file);
    if (cached && cached.key === key) return cached.info;
    let text;
    try { text = fs.readFileSync(file, 'utf8'); } catch (e) { return null; }
    const info = analyze(text, file);
    this.files.set(file, {key, info});
    return info;
  }

  // The directories under root, root first, at most SOURCE_DIR_DEPTH deep,
  // nearest first: the places a source path may be.
  sourceDirs(root) {
    let dirs = this.dirs.get(root);
    if (dirs) return dirs;
    dirs = [root];
    let level = [root];
    for (let depth = 0; depth < SOURCE_DIR_DEPTH; depth++) {
      const next = [];
      for (const dir of level) {
        let names = [];
        try { names = fs.readdirSync(dir); } catch (e) { /* unreadable */ }
        for (const name of names.sort()) {
          if (!name.startsWith('.') && !SKIP_DIRS.has(name) && isDir(path.join(dir, name))) next.push(path.join(dir, name));
        }
      }
      dirs.push(...next);
      level = next;
    }
    this.dirs.set(root, dirs);
    return dirs;
  }

  // The file that defines namespace ns, looked for from the file of info:
  // first under its own source path, then in the directories of each
  // project it is in (a directory with one of MARKERS), up to the
  // repository root.
  nsFile(info, ns) {
    if (!info.file) return null;
    const key = info.file + '\n' + ns;
    if (this.nsFiles.has(key)) return this.nsFiles.get(key);
    const relative = (name) => name.replace(/\./g, path.sep).replace(/-/g, '_');
    const ext = path.extname(info.file);
    const exts = ext === '.cljs' ? ['.cljs', '.cljc', '.clj']
      : ext === '.cljc' ? ['.cljc', '.clj', '.cljs']
      : ['.clj', '.cljc', '.cljs'];
    const rel = relative(ns);
    const find = (dirs) => {
      for (const dir of dirs) {
        for (const e of exts) {
          const file = path.join(dir, rel + e);
          if (isFile(file)) return file;
        }
      }
      return null;
    };
    const dir = path.dirname(info.file);
    const own = info.file.slice(0, -ext.length);
    const tail = info.ns ? path.sep + relative(info.ns) : null;
    let found = find([tail && own.endsWith(tail) ? own.slice(0, -tail.length) : dir]);
    for (let d = dir; !found; d = path.dirname(d)) {
      const has = (name) => fs.existsSync(path.join(d, name));
      if (MARKERS.some(has)) found = find(this.sourceDirs(d));
      if (has('.git') || d === path.dirname(d)) break;
    }
    this.nsFiles.set(key, found);
    return found;
  }

  // The analysis of the file that defines ns, or null.
  loadNs(info, ns) {
    if (ns === info.ns) return info;
    const file = this.nsFile(info, ns);
    return file ? this.load(file) : null;
  }
}

// ------------------------------------------------------------ resolution

// The definition of name among defs (types or protos of one file).
// Names can be defined again, as in a test file: at offset pos it is the
// last definition before pos, or the first one when none comes before.
// From another file (pos null) it is the last one.
function findDef(defs, name, pos) {
  let found = null;
  for (const def of defs) {
    if (def.name !== name) continue;
    if (pos !== null && def.s > pos) return found || def;
    found = def;
  }
  return found;
}

// What the symbol `text`, written in the file of info at pos, names:
// {def, info} with info the file of the definition, or null.
// kind is "types" or "protos".  A constructor >Name names the type Name.
function resolve(ws, info, text, kind, pos) {
  let [qualifier, name] = splitSym(text);
  const referred = name;
  if (kind === 'ctors') {
    if (name[0] !== '>') return null;
    name = name.slice(1);
    kind = 'types';
  }
  const inNs = (ns, at) => {
    const other = ws.loadNs(info, ns);
    const def = other && findDef(other[kind], name, other === info ? at : null);
    return def ? {def, info: other} : null;
  };
  if (qualifier) return inNs(lookup(info.aliases, qualifier) || qualifier, pos);
  const local = findDef(info[kind], name, pos);
  if (local) return {def: local, info};
  const ns = lookup(info.refers, referred);
  if (ns) return inNs(ns, null);
  for (const all of info.referAll) {
    const found = inNs(all, null);
    if (found) return found;
  }
  return null;
}

// The var a symbol names, as [namespace, name], without looking it up.
function resolveVar(info, text) {
  const [qualifier, name] = splitSym(text);
  if (qualifier) return [lookup(info.aliases, qualifier) || qualifier, name];
  return [lookup(info.refers, name) || info.ns, name];
}

// A keyword field as it must be written in the file of `from`:
// as in the deft when that is the same file, else with ::alias/ resolved.
function fieldKeyword(name, owner, from) {
  if (owner === from || !name.startsWith('::')) return name;
  const [qualifier, short] = splitSym(name.slice(2));
  const ns = qualifier ? lookup(owner.aliases, qualifier) : owner.ns;
  return ns ? ':' + ns + '/' + short : name;
}

// The multimethods a type must implement for protocol def (of file info):
// its own, its :external-methods, then those of the protocols it :extends.
function requiredMethods(ws, def, info, seen) {
  const key = info.ns + '/' + def.name;
  if (seen.has(key)) return [];
  seen.add(key);
  const out = def.methods.map((m) => ({ns: info.ns, name: m.name, args: m.args}));
  for (const external of def.externals) {
    const [ns, name] = resolveVar(info, external);
    out.push({ns, name, args: '[this]'});
  }
  for (const parent of def.extends) {
    const found = resolve(ws, info, parent, 'protos', def.s);
    if (found) out.push(...requiredMethods(ws, found.def, found.info, seen));
  }
  return out;
}

// The lines to show under one protocol block of a deft: one per method
// of the protocol that the block neither implements nor :allows-external.
function missingMethods(ws, info, deftNode, block) {
  if (!isSym(block.proto) || isKw(block.opts[':allows-external'], ':all')) return [];
  const found = resolve(ws, info, block.proto.text, 'protos', deftNode.s);
  if (!found) return [];
  const done = new Set();
  for (const impl of block.impls) {
    if (!isSym(impl.kids[0])) continue;
    // An unqualified method name is in the namespace of the protocol.
    const [qualifier, name] = splitSym(impl.kids[0].text);
    done.add(qualifier ? resolveVar(info, impl.kids[0].text).join('/') : found.info.ns + '/' + name);
  }
  const allowed = block.opts[':allows-external'];
  if (isColl(allowed, 'vec')) {
    for (const m of allowed.kids) if (isSym(m)) done.add(resolveVar(info, m.text).join('/'));
  }
  const lines = [];
  for (const m of requiredMethods(ws, found.def, found.info, new Set())) {
    const key = m.ns + '/' + m.name;
    if (done.has(key)) continue;
    done.add(key);
    let name = m.name;
    if (m.ns !== found.info.ns) {
      const alias = info.aliases.find((pair) => pair[1] === m.ns);
      name = (alias ? alias[0] : m.ns) + '/' + m.name;
    }
    lines.push('(' + name + ' ' + m.args + ' ..)');
  }
  return lines;
}

// ------------------------------------------------------------ annotation

const LET_LIKE = new Set(['let', 'let*', 'loop', 'loop*', 'when-let', 'when-some', 'when-first',
  'with-open', 'with-local-vars', 'dotimes', 'doseq', 'for', 'go-loop']);
const IF_LET = new Set(['if-let', 'if-some']);
const FN_LIKE = new Set(['fn', 'fn*', 'defn', 'defn-', 'defmacro']);

// The local names a binding target introduces: a symbol, or the symbols
// of a vector or map destructuring.
function boundNames(target, out) {
  if (!target) return out;
  if (target.t === 'sym') {
    if (target.text !== '&') out.push(target.text);
  } else if (target.t === 'vec') {
    for (const kid of target.kids) boundNames(kid, out);
  } else if (target.t === 'map') {
    for (let i = 0; i < target.kids.length; i += 2) {
      const key = target.kids[i];
      const value = target.kids[i + 1];
      if (key.t !== 'kw') boundNames(key, out);
      else if (key.text === ':as') boundNames(value, out);
      else if (/^::?(.*\/)?(keys|strs|syms)$/.test(key.text) && isColl(value, 'vec')) {
        // {:keys [a :b c/d]} binds a, b and d
        for (const kid of value.kids) {
          if (kid.t === 'sym' || kid.t === 'kw') out.push(kid.text.replace(/^::?/, '').replace(/^.*\//, ''));
        }
      }
    }
  }
  return out;
}

const without = (active, names) => {
  if (!active.size || !names.some((name) => active.has(name))) return active;
  const out = new Set(active);
  for (const name of names) out.delete(name);
  return out;
};

const withAll = (active, names) => {
  if (names.every((name) => active.has(name))) return active;
  return new Set([...active, ...names]);
};

// What to draw for a file, whatever the cursor does:
//   fields  [{s, e}]  uses of a field that deft binds there
//   hints   [{kind, line, col, text}]  lines to show below line `line`
//           (0-based), indented by col; kind is "fields" or "missing"
function annotate(info, ws) {
  const fields = [];
  const hints = [];
  const hint = (kind, at, col, text) => hints.push({kind, line: lineOf(info, at), col, text});
  const symbolFields = (def) => def.fields.filter((f) => !f.kw).map((f) => f.name);

  // active: the field names bound at this point and not shadowed.
  function walk(node, active) {
    if (node.t === 'sym') {
      if (!node.q && active.has(node.text)) fields.push({s: node.s, e: node.e});
      return;
    }
    if (!node.kids) return;
    const kids = node.kids;
    const each = (from, act) => { for (let i = from; i < kids.length; i++) walk(kids[i], act); };
    const head = headName(node);

    if (head === 'defnt') {
      // (defnt name docstring? attr-map? [params] Type conds? body...)
      let i = 2;
      if (isColl(kids[i], 'str')) i++;
      if (isColl(kids[i], 'map')) i++;
      const type = kids[i + 1];
      const found = isColl(kids[i], 'vec') && isSym(type) && resolve(ws, info, type.text, 'types', node.s);
      if (!found) return each(1, active);
      const names = found.def.fields.map((f) => (f.kw ? fieldKeyword(f.name, found.info, info) : f.name));
      hint('fields', type.e - 1, colOf(info, node.s) + 2, '[' + names.join(' ') + ']');
      // a map is pre/post conditions only when a body follows it
      i += isColl(kids[i + 2], 'map') && kids.length > i + 3 ? 3 : 2;
      return each(i, withAll(active, symbolFields(found.def)));
    }

    if (head === 'witht') {
      // (witht [Type value :skip-fields [a b]] body...)
      const spec = isColl(kids[1], 'vec') ? kids[1].kids : [];
      if (spec[1]) walk(spec[1], active);
      const found = isSym(spec[0]) && resolve(ws, info, spec[0].text, 'types', node.s);
      if (!found) return each(2, active);
      const skipAt = spec.findIndex((kid, i) => i >= 2 && i % 2 === 0 && isKw(kid, ':skip-fields'));
      const skip = skipAt > 0 && isColl(spec[skipAt + 1], 'vec') ? spec[skipAt + 1].kids.map((kid) => kid.text) : [];
      return each(2, withAll(active, symbolFields(found.def).filter((name) => !skip.includes(name))));
    }

    if (head === 'deft') {
      const def = parseDeft(node);
      if (!def) return each(1, active);
      const inside = withAll(active, symbolFields(def));
      for (const block of def.blocks) {
        // (method [this args] body...) binds the fields like witht
        for (const impl of block.impls) {
          for (let i = 2; i < impl.kids.length; i++) walk(impl.kids[i], inside);
        }
        const col = colOf(info, block.proto.s);
        for (const line of missingMethods(ws, info, node, block)) hint('missing', block.last.e - 1, col, line);
      }
      return;
    }

    if (head === 'defp') return;

    if (active.size && head !== null) {
      // Forms that bind locals, which may shadow a field.
      if ((LET_LIKE.has(head) || IF_LET.has(head)) && isColl(kids[1], 'vec')) {
        const inner = walkBindings(kids[1], active);
        if (LET_LIKE.has(head)) return each(2, inner);
        if (kids[2]) walk(kids[2], inner);
        return each(3, active);
      }
      if (FN_LIKE.has(head)) {
        let i = 1;
        let inner = active;
        if (isSym(kids[i])) inner = without(inner, [kids[i++].text]);
        while (isColl(kids[i], 'str') || isColl(kids[i], 'map')) i++;
        const arity = (params, body, from) => {
          const act = without(inner, boundNames(params, []));
          for (let k = from; k < body.length; k++) walk(body[k], act);
        };
        if (isColl(kids[i], 'vec')) return arity(kids[i], kids, i + 1);
        for (; i < kids.length; i++) {
          if (isColl(kids[i], 'list') && isColl(kids[i].kids[0], 'vec')) arity(kids[i].kids[0], kids[i].kids, 1);
          else walk(kids[i], inner);
        }
        return;
      }
      if (head === 'letfn' && isColl(kids[1], 'vec')) {
        const fns = kids[1].kids.filter((f) => isColl(f, 'list'));
        const inner = without(active, fns.filter((f) => isSym(f.kids[0])).map((f) => f.kids[0].text));
        for (const f of fns) {
          const act = without(inner, boundNames(f.kids[1], []));
          for (let k = 2; k < f.kids.length; k++) walk(f.kids[k], act);
        }
        return each(2, inner);
      }
      if (head === 'as->') {
        if (kids[1]) walk(kids[1], active);
        return each(3, without(active, boundNames(kids[2], [])));
      }
      if (head === 'catch') {
        if (kids[1]) walk(kids[1], active);
        return each(3, without(active, boundNames(kids[2], [])));
      }
    }
    each(0, active);
  }

  // [target value ...] of let, for and the like; values see the targets
  // before them.  Returns the active fields after the last binding.
  function walkBindings(vec, active) {
    for (let i = 0; i < vec.kids.length; i += 2) {
      const target = vec.kids[i];
      const value = vec.kids[i + 1];
      if (isKw(target)) {
        // :let, :when and :while of for and doseq
        if (target.text === ':let' && isColl(value, 'vec')) active = walkBindings(value, active);
        else if (value) walk(value, active);
      } else {
        if (value) walk(value, active);
        active = without(active, boundNames(target, []));
      }
    }
    return active;
  }

  const none = new Set();
  for (const node of info.root) walk(node, none);
  return {fields, hints};
}

// The hint for the constructor call around offset: the innermost
// (>Type ...) or (alias/>Type ...) that offset is inside of and whose
// type is known.  {kind: "ctor", line, col, text} or null.
function ctorHint(info, ws, offset) {
  let found = null;
  const visit = (node) => {
    if (!node.kids) return;
    const end = node.closed ? node.e - 1 : node.x;
    if (offset <= node.s || offset > end) return;
    if (node.t === 'list' && isSym(node.kids[0])) {
      const type = resolve(ws, info, node.kids[0].text, 'ctors', node.s);
      if (type) found = {node, type};
    }
    node.kids.forEach(visit);
  };
  info.root.forEach(visit);
  if (!found) return null;
  const head = found.node.kids[0];
  const args = found.type.def.fields.map((f) =>
    (f.kw ? fieldKeyword(f.name, found.type.info, info) : ':' + f.name) + (f.optional ? ' (optional)' : ''));
  return {
    kind: 'ctor',
    line: lineOf(info, head.s),
    col: colOf(info, head.s),
    text: args.length ? args.join(' ') : '(no arguments)',
  };
}

module.exports = {
  parse, analyze, annotate, ctorHint, Workspace, lineOf, colOf,
  // for the tests
  headName, parseDeft, fieldKeyword, requiredMethods, missingMethods,
};
