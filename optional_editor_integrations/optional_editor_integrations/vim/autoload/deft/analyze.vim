" Static analysis of Clojure source for the deft library
" (https://github.com/sstraust/deft).  No editor state in here: it reads
" text, and files of the same project, and returns what to draw.
"
"   deft#analyze#file(text, file)     the forms of one file and what it defines
"   deft#analyze#annotate(info)       field uses, and the hint lines below code
"   deft#analyze#ctor_hint(info, at)  the arguments of the constructor call at
"                                     an offset
"
" All positions are 0-based byte offsets into the text.  The Emacs and
" VS Code integrations implement the same rules; the fixtures under test/
" hold all three to the same output.

let s:save_cpo = &cpo
set cpo&vim

" ---------------------------------------------------------------- reader

" The rest of a symbol, keyword or number.
let s:symbol_chars = '^[^] \t\n\r\x0c,()[{}";@^`~\\]*'

" Where the string ends that is open at `from` in line, or -1 when it does
" not end in this line.
function! s:str_end(line, from) abort
  let j = a:from
  while 1
    let k = match(a:line, '["\\]', j)
    if k < 0
      return -1
    elseif a:line[k] ==# '"'
      return k + 1
    endif
    let j = k + 2
  endwhile
endfunction

" Tokens are [kind, start, end, ...].  Kinds:
"   open     followed by the node type, the closing character and whether
"            it starts a line
"   close    followed by the closing character
"   sym kw str other   atoms, followed by their text
"   discard  #_: the next form is not code
"   meta     ^: the next form is metadata of the one after it
"   quote    ' ` #': the next form is quoted
"
" Two things about Vim script shape the reader.  A string is copied each
" time a variable that holds it is used, so the text is read line by line:
" only a string, or a character literal of a newline, goes on after the
" end of a line.  And the lines of a branch that is not taken take time to
" skip, so what is common comes first and returns.
function! s:tokenize(text) abort
  let toks = []
  let lines = split(a:text, "\n", 1)
  let last = len(lines) - 1
  " offset of the line in the text
  let base = 0
  " where the string started that is still open, or -1
  let s:str = -1
  let lnum = -1
  for line in lines
    let lnum += 1
    let n = strlen(line)
    let i = 0
    if s:str >= 0
      let i = s:str_end(line, 0)
      if i >= 0
        call add(toks, ['str', s:str, base + i, strpart(a:text, s:str, base + i - s:str)])
        let s:str = -1
      endif
    endif
    while i >= 0 && i < n
      let i = s:token(toks, line, i, n, base, lnum < last)
    endwhile
    let base += n + 1
  endfor
  if s:str >= 0
    let n = strlen(a:text)
    call add(toks, ['str', s:str, n, strpart(a:text, s:str, n - s:str)])
  endif
  return toks
endfunction

let s:open = {'(': ['list', ')'], '[': ['vec', ']'], '{': ['map', '}']}

" Add the token at or after i in line to toks.  Returns where to go on in
" the line: n or more when the line is done.  When a string does not end
" in the line, s:str is where it starts in the text.
function! s:token(toks, line, i, n, base, more) abort
  let line = a:line
  let i = matchend(line, '^[ \t\r\x0c,]*', a:i)
  if i < 0 || i >= a:n
    return a:n
  endif
  let c = line[i]
  if c =~# '\a' || c ==# ':'
    let e = matchend(line, s:symbol_chars, i)
    call add(a:toks, [c ==# ':' ? 'kw' : 'sym', a:base + i, a:base + e, strpart(line, i, e - i)])
    return e
  endif
  if has_key(s:open, c)
    call add(a:toks, ['open', a:base + i, a:base + i + 1, s:open[c][0], s:open[c][1], i == 0])
    return i + 1
  endif
  if c ==# ')' || c ==# ']' || c ==# '}'
    call add(a:toks, ['close', a:base + i, a:base + i + 1, c])
    return i + 1
  endif
  if stridx('";\^''`~@#', c) < 0
    " the other symbols, and numbers
    let e = matchend(line, s:symbol_chars, i)
    let kind = c =~# '\d' || ((c ==# '+' || c ==# '-') && line[i + 1] =~# '\d') ? 'other' : 'sym'
    call add(a:toks, [kind, a:base + i, a:base + e, strpart(line, i, e - i)])
    return e
  endif
  if c ==# ';'
    return a:n
  endif
  if c ==# '"' || (c ==# '#' && line[i + 1] ==# '"')
    let e = s:str_end(line, c ==# '"' ? i + 1 : i + 2)
    if e < 0
      let s:str = a:base + i
      return a:n
    endif
    call add(a:toks, ['str', a:base + i, a:base + e, strpart(line, i, e - i)])
    return e
  endif
  if c ==# '\'
    " \a  \newline  Ω  \(
    let j = i + 1
    if j < a:n
      let first = matchstr(line, '^.', j)
      let j += strlen(first)
      if first =~# '^[A-Za-z0-9]$'
        let j = matchend(line, '\C^[A-Za-z0-9]*', j)
      endif
    elseif a:more
      " the character is the newline
      let j += 1
    endif
    call add(a:toks, ['other', a:base + i, a:base + j, strpart(line, i, j - i)])
    return j
  endif
  if c ==# '^'
    call add(a:toks, ['meta', a:base + i, a:base + i + 1])
    return i + 1
  endif
  if c ==# "'" || c ==# '`'
    call add(a:toks, ['quote', a:base + i, a:base + i + 1])
    return i + 1
  endif
  if c ==# '~'
    return line[i + 1] ==# '@' ? i + 2 : i + 1
  endif
  if c ==# '@'
    return i + 1
  endif
  " c is #
  let d = line[i + 1]
  if d ==# '(' || d ==# '{'
    call add(a:toks, ['open', a:base + i, a:base + i + 2, d ==# '(' ? 'list' : 'set', d ==# '(' ? ')' : '}', i == 0])
    return i + 2
  endif
  if d ==# '_' || d ==# '^' || d ==# "'"
    call add(a:toks, [d ==# '_' ? 'discard' : d ==# '^' ? 'meta' : 'quote', a:base + i, a:base + i + 2])
    return i + 2
  endif
  if d ==# '!'
    return a:n
  endif
  if d ==# '?'
    " reader conditional: #?(...) and #?@(...)
    let j = i + 2
    if line[j] ==# '@'
      let j += 1
    endif
    if line[j] ==# '('
      call add(a:toks, ['open', a:base + i, a:base + j + 1, 'list', ')', i == 0])
      let j += 1
    endif
    return j
  endif
  if d ==# '#'
    let e = matchend(line, s:symbol_chars, min([i + 2, a:n]))
    call add(a:toks, ['other', a:base + i, a:base + e, strpart(line, i, e - i)])
    return e
  endif
  " #:ns{...}, #inst "...", #js {...}: the tag is skipped, the form stays
  return matchend(line, s:symbol_chars, i + 1)
endfunction

" Nodes are {t, s, e} with, for an atom, text and, for a collection, kids
" and closed.  t is list, vec, map, set, sym, kw, str or other.  A
" collection that is not closed has e at the end of its last token and x
" where the reader gave up on it.  q marks a quoted form.  "No node" is {}.
"
" The reader never fails.  A closer closes the nearest collection of its
" kind and ends the unclosed ones inside it; one that matches nothing is
" skipped.  When a top-level form is still open at the end of the text, it
" is cut at the next "(" in column 0: the text is being typed, and a form
" that starts a line there is almost certainly the next top-level form,
" not part of this one.
function! s:parse(text) abort
  let s:length = strlen(a:text)
  let s:toks = s:tokenize(a:text)
  let s:ntoks = len(s:toks)
  let s:expect = {')': 0, ']': 0, '}': 0}
  let root = []
  let i = 0
  while i < s:ntoks
    if s:toks[i][0] ==# 'close'
      let i += 1
      continue
    endif
    let r = s:form(i, s:ntoks)
    if r[2]
      let j = i + 1
      while j < s:ntoks && !(s:toks[j][0] ==# 'open' && s:toks[j][4] ==# ')' && s:toks[j][5])
        let j += 1
      endwhile
      if j < s:ntoks
        let r = s:form(i, j)
      endif
    endif
    if !empty(r[0])
      call add(root, r[0])
    endif
    let i = r[1]
  endwhile
  return root
endfunction

function! s:stop_at(j) abort
  return a:j < s:ntoks ? s:toks[a:j][1] : s:length
endfunction

let s:atoms = {'sym': 1, 'kw': 1, 'str': 1, 'other': 1}

" Read the form at token i, not going past token limit.
" Returns [node or {}, next token, whether it ran into the limit].
function! s:form(i, limit) abort
  if a:i >= a:limit
    return [{}, a:i, 0]
  endif
  let tok = s:toks[a:i]
  if tok[0] !=# 'open'
    return s:simple_form(a:i, a:limit, tok)
  endif
  let node = {'t': tok[3], 's': tok[1], 'e': tok[2], 'kids': [], 'closed': 0}
  let closer = tok[4]
  let j = a:i + 1
  let hit = 0
  let s:expect[closer] += 1
  while 1
    if j >= a:limit
      let hit = 1
      let node.x = s:stop_at(a:limit)
      break
    endif
    let u = s:toks[j]
    if has_key(s:atoms, u[0])
      " what s:form would make of it, without the call
      call add(node.kids, {'t': u[0], 's': u[1], 'e': u[2], 'text': u[3]})
      let node.e = u[2]
      let j += 1
      continue
    endif
    if u[0] !=# 'close'
      let r = s:form(j, a:limit)
      if !empty(r[0])
        call add(node.kids, r[0])
      endif
      let j = r[1]
      let node.e = s:toks[j - 1][2]
      if !r[2]
        continue
      endif
      let hit = 1
      let node.x = s:stop_at(a:limit)
      break
    endif
    if u[3] ==# closer
      let node.e = u[2]
      let node.closed = 1
      let j += 1
      break
    elseif s:expect[u[3]] > 0
      let node.x = u[1]
      break
    endif
    let j += 1
  endwhile
  let s:expect[closer] -= 1
  return [node, j, hit]
endfunction

" s:form for a token that does not open a collection.
function! s:simple_form(i, limit, tok) abort
  let kind = a:tok[0]
  if has_key(s:atoms, kind)
    return [{'t': kind, 's': a:tok[1], 'e': a:tok[2], 'text': a:tok[3]}, a:i + 1, 0]
  endif
  if kind ==# 'close'
    return [{}, a:i, 0]
  endif
  " discard, meta or quote
  let r = s:form(a:i + 1, a:limit)
  if kind ==# 'quote'
    if !empty(r[0])
      let r[0].q = 1
    endif
  elseif kind ==# 'meta' && !r[2]
    let r = s:form(max([r[1], a:i + 1]), a:limit)
  else
    let r[0] = {}
  endif
  return [r[0], max([r[1], a:i + 1]), r[2]]
endfunction

" ----------------------------------------------------------- definitions

function! s:is(node, type) abort
  return !empty(a:node) && a:node.t ==# a:type
endfunction

function! s:is_kw(node, text) abort
  return !empty(a:node) && a:node.t ==# 'kw' && a:node.text ==# a:text
endfunction

function! s:kid(node, i) abort
  return get(a:node.kids, a:i, {})
endfunction

" "a.b/c" -> ["a.b", "c"], "c" -> ["", "c"], "/" -> ["", "/"]
function! s:split(text) abort
  let i = stridx(a:text, '/')
  return i > 0 && strlen(a:text) > 1 ? [strpart(a:text, 0, i), strpart(a:text, i + 1)] : ['', a:text]
endfunction

" The name a list is called by, without its namespace: (d/deft ...) ->
" "deft".  "" for anything else.
function! s:head(node) abort
  if a:node.t !=# 'list' || empty(a:node.kids) || a:node.kids[0].t !=# 'sym'
    return ''
  endif
  return s:split(a:node.kids[0].text)[1]
endfunction

" The fields of (deft Name [fields...]), as deft's compute-fields-to-types
" reads them: any number of :optional, a name, then maybe "- schema".
" A name is a symbol, or a namespaced keyword that is not destructured.
function! s:parse_fields(vec) abort
  let fields = []
  let kids = a:vec.kids
  let n = len(kids)
  let i = 0
  while i < n
    let optional = 0
    while i < n && s:is_kw(kids[i], ':optional')
      let optional = 1
      let i += 1
    endwhile
    if i >= n
      break
    endif
    let f = kids[i]
    let next = get(kids, i + 1, {})
    let i += s:is(next, 'sym') && next.text ==# '-' ? 3 : 1
    if f.t ==# 'sym' || f.t ==# 'kw'
      call add(fields, {'name': f.text, 'kw': f.t ==# 'kw', 'optional': optional})
    endif
  endwhile
  return fields
endfunction

" (deft Name [fields] :record-like? opts... Protocol opts... (method [args] body)... ...)
" {} when the form has no name and field vector yet.
function! s:parse_deft(node) abort
  let kids = a:node.kids
  let n = len(kids)
  if !s:is(get(kids, 1, {}), 'sym') || !s:is(get(kids, 2, {}), 'vec')
    return {}
  endif
  let i = 3
  while i < n && s:is_kw(kids[i], ':record-like')
    let i += 1
  endwhile
  while i < n && kids[i].t ==# 'kw'
    let i += 2
  endwhile
  let blocks = []
  while i < n
    let block = {'proto': kids[i], 'opts': {}, 'impls': [], 'last': kids[i]}
    let i += 1
    while i < n && kids[i].t ==# 'kw'
      let block.opts[kids[i].text] = get(kids, i + 1, {})
      let block.last = get(kids, i + 1, kids[i])
      let i += 2
    endwhile
    while i < n && kids[i].t ==# 'list'
      call add(block.impls, kids[i])
      let block.last = kids[i]
      let i += 1
    endwhile
    call add(blocks, block)
  endwhile
  return {'name': kids[1].text, 's': a:node.s, 'fields': s:parse_fields(kids[2]), 'blocks': blocks}
endfunction

" (defp Name docstring? opts... (method [args]...)...)
" {} without a name.
function! s:parse_defp(node, text) abort
  let kids = a:node.kids
  let n = len(kids)
  if !s:is(get(kids, 1, {}), 'sym')
    return {}
  endif
  let opts = {}
  let i = 2
  while i < n
    if kids[i].t ==# 'str'
      let i += 1
    elseif kids[i].t ==# 'kw'
      let opts[kids[i].text] = get(kids, i + 1, {})
      let i += 2
    else
      break
    endif
  endwhile
  let methods = []
  for sig in kids[i :]
    if !s:is(sig, 'list') || !s:is(s:kid(sig, 0), 'sym')
      continue
    endif
    let args = '[this]'
    for kid in sig.kids
      if kid.t ==# 'vec'
        let args = substitute(strpart(a:text, kid.s, kid.e - kid.s), '[ \t\r\n\x0c]\+', ' ', 'g')
        break
      endif
    endfor
    call add(methods, {'name': sig.kids[0].text, 'args': args})
  endfor
  let externals = []
  let external = get(opts, ':external-methods', {})
  for m in s:is(external, 'vec') ? external.kids : []
    if m.t ==# 'sym'
      call add(externals, m.text)
    elseif m.t ==# 'map'
      " {:method draw :key-fn f}
      for k in range(len(m.kids))
        if s:is_kw(m.kids[k], ':method')
          if s:is(get(m.kids, k + 1, {}), 'sym')
            call add(externals, m.kids[k + 1].text)
          endif
          break
        endif
      endfor
    endif
  endfor
  let parents = []
  let extends = get(opts, ':extends', {})
  for p in s:is(extends, 'vec') ? extends.kids : []
    if p.t ==# 'sym'
      call add(parents, p.text)
    endif
  endfor
  return {'name': kids[1].text, 's': a:node.s, 'methods': methods, 'externals': externals, 'extends': parents}
endfunction

" Fill in the namespace of info and what its ns form requires.
" aliases and refers are lists of [name, namespace]; the first match wins.
function! s:parse_ns(info) abort
  let form = {}
  for node in a:info.root
    if s:head(node) ==# 'ns' && node.kids[0].text ==# 'ns'
      let form = node
      break
    endif
  endfor
  if empty(form) || !s:is(s:kid(form, 1), 'sym')
    return
  endif
  let a:info.ns = form.kids[1].text
  for clause in form.kids
    if !s:is(clause, 'list') || !s:is(s:kid(clause, 0), 'kw')
      continue
    endif
    let kind = clause.kids[0].text
    if kind !=# ':require' && kind !=# ':require-macros' && kind !=# ':use'
      continue
    endif
    for spec in clause.kids[1 :]
      if spec.t ==# 'sym'
        if kind ==# ':use'
          call add(a:info.referAll, spec.text)
        endif
        continue
      endif
      if !s:is(spec, 'vec') || !s:is(s:kid(spec, 0), 'sym')
        continue
      endif
      let lib = spec.kids[0].text
      let all = kind ==# ':use'
      let i = 1
      while i + 1 < len(spec.kids) && spec.kids[i].t ==# 'kw'
        let opt = spec.kids[i].text
        let value = spec.kids[i + 1]
        if (opt ==# ':as' || opt ==# ':as-alias') && value.t ==# 'sym'
          call add(a:info.aliases, [value.text, lib])
        elseif opt ==# ':refer' || opt ==# ':refer-macros' || opt ==# ':only'
          let all = s:is_kw(value, ':all')
          if value.t ==# 'vec'
            for name in value.kids
              if name.t ==# 'sym'
                call add(a:info.refers, [name.text, lib])
              endif
            endfor
          endif
        endif
        let i += 2
      endwhile
      if all
        call add(a:info.referAll, lib)
      endif
    endfor
  endfor
endfunction

function! s:lookup(pairs, key) abort
  for pair in a:pairs
    if pair[0] ==# a:key
      return pair[1]
    endif
  endfor
  return ''
endfunction

" deft and defp are found at any depth: tests define them inside deftest.
function! s:find_defs(node, info) abort
  let head = s:head(a:node)
  if head ==# 'deft' || head ==# 'defp'
    let def = head ==# 'deft' ? s:parse_deft(a:node) : s:parse_defp(a:node, a:info.text)
    if !empty(def)
      call add(a:info[head ==# 'deft' ? 'types' : 'protos'], def)
    endif
  endif
  for kid in a:node.kids
    if has_key(kid, 'kids')
      call s:find_defs(kid, a:info)
    endif
  endfor
endfunction

function! s:analyze(text, file) abort
  let info = {'file': a:file, 'text': a:text, 'root': s:parse(a:text), 'ns': '',
        \ 'aliases': [], 'refers': [], 'referAll': [], 'types': [], 'protos': [], 'starts': [0]}
  for line in split(a:text, "\n", 1)[: -2]
    call add(info.starts, info.starts[-1] + strlen(line) + 1)
  endfor
  call s:parse_ns(info)
  for node in info.root
    " a form that does not mention them defines nothing: skipped for speed
    if has_key(node, 'kids') && strpart(a:text, node.s, node.e - node.s) =~# 'deft\|defp'
      call s:find_defs(node, info)
    endif
  endfor
  return info
endfunction

" 0-based line of an offset.
function! deft#analyze#line(info, offset) abort
  let starts = a:info.starts
  let lo = 0
  let hi = len(starts) - 1
  while lo < hi
    let mid = (lo + hi + 1) / 2
    if starts[mid] <= a:offset
      let lo = mid
    else
      let hi = mid - 1
    endif
  endwhile
  return lo
endfunction

" Column of an offset, counted in characters.
function! deft#analyze#col(info, offset) abort
  let start = a:info.starts[deft#analyze#line(a:info, a:offset)]
  return strchars(strpart(a:info.text, start, a:offset - start))
endfunction

" ------------------------------------------------------------- workspace
"
" Other files of the project are read from disk and parsed again when
" their modification time or size changes; where a namespace lives is
" remembered until deft#analyze#reset().

let s:markers = ['deps.edn', 'project.clj', 'shadow-cljs.edn', 'bb.edn', 'build.boot', '.git']
let s:skip_dirs = ['node_modules', 'target', 'out']
let s:source_dir_depth = 3

let s:files = {}
let s:ns_files = {}
let s:dirs = {}

function! deft#analyze#reset() abort
  let s:ns_files = {}
  let s:dirs = {}
endfunction

" The analysis of a file on disk, or {}.
function! s:load(file) abort
  if !filereadable(a:file)
    return {}
  endif
  let key = getftime(a:file) . ':' . getfsize(a:file)
  let cached = get(s:files, a:file, [])
  if !empty(cached) && cached[0] ==# key
    return cached[1]
  endif
  try
    let text = join(readfile(a:file), "\n")
  catch
    return {}
  endtry
  let info = s:analyze(text, a:file)
  let s:files[a:file] = [key, info]
  return info
endfunction

" The directories under root, root first, at most s:source_dir_depth deep,
" nearest first: the places a source path may be.
function! s:source_dirs(root) abort
  if has_key(s:dirs, a:root)
    return s:dirs[a:root]
  endif
  let dirs = [a:root]
  let level = [a:root]
  for depth in range(s:source_dir_depth)
    let next = []
    for dir in level
      try
        let names = sort(readdir(dir))
      catch
        let names = []
      endtry
      for name in names
        if name[0] !=# '.' && index(s:skip_dirs, name) < 0 && isdirectory(dir . '/' . name)
          call add(next, dir . '/' . name)
        endif
      endfor
    endfor
    call extend(dirs, next)
    let level = next
  endfor
  let s:dirs[a:root] = dirs
  return dirs
endfunction

function! s:ns_path(ns) abort
  return tr(a:ns, '.-', '/_')
endfunction

function! s:find_in(dirs, rel, exts) abort
  for dir in a:dirs
    for ext in a:exts
      if filereadable(dir . '/' . a:rel . ext)
        return dir . '/' . a:rel . ext
      endif
    endfor
  endfor
  return ''
endfunction

" The file that defines namespace ns, looked for from the file of info:
" first under its own source path, then in the directories of each project
" it is in (a directory with one of s:markers), up to the repository root.
function! s:find_ns_file(info, ns) abort
  let file = a:info.file
  let ext = fnamemodify(file, ':e')
  let exts = ext ==# 'cljs' ? ['.cljs', '.cljc', '.clj']
        \ : ext ==# 'cljc' ? ['.cljc', '.clj', '.cljs']
        \ : ['.clj', '.cljc', '.cljs']
  let rel = s:ns_path(a:ns)
  let dir = fnamemodify(file, ':h')
  let own = fnamemodify(file, ':r')
  let tail = a:info.ns ==# '' ? '' : '/' . s:ns_path(a:info.ns)
  let has_tail = tail !=# '' && strlen(own) >= strlen(tail) && strpart(own, strlen(own) - strlen(tail)) ==# tail
  let found = s:find_in([has_tail ? strpart(own, 0, strlen(own) - strlen(tail)) : dir], rel, exts)
  while found ==# ''
    let is_root = 0
    for marker in s:markers
      if filereadable(dir . '/' . marker) || isdirectory(dir . '/' . marker)
        let is_root = 1
        break
      endif
    endfor
    if is_root
      let found = s:find_in(s:source_dirs(dir), rel, exts)
    endif
    let parent = fnamemodify(dir, ':h')
    if filereadable(dir . '/.git') || isdirectory(dir . '/.git') || parent ==# dir
      break
    endif
    let dir = parent
  endwhile
  return found
endfunction

" The analysis of the file that defines ns, or {}.
function! s:load_ns(info, ns) abort
  if a:ns ==# a:info.ns
    return a:info
  endif
  if a:info.file ==# ''
    return {}
  endif
  let key = a:info.file . "\n" . a:ns
  if !has_key(s:ns_files, key)
    let s:ns_files[key] = s:find_ns_file(a:info, a:ns)
  endif
  return s:ns_files[key] ==# '' ? {} : s:load(s:ns_files[key])
endfunction

" ------------------------------------------------------------ resolution

" The definition of name among defs (types or protos of one file).
" Names can be defined again, as in a test file: at offset pos it is the
" last definition before pos, or the first one when none comes before.
" From another file (pos -1) it is the last one.
function! s:find_def(defs, name, pos) abort
  let found = {}
  for def in a:defs
    if def.name !=# a:name
      continue
    endif
    if a:pos >= 0 && def.s > a:pos
      return empty(found) ? def : found
    endif
    let found = def
  endfor
  return found
endfunction

function! s:in_ns(info, ns, kind, name, pos) abort
  let other = s:load_ns(a:info, a:ns)
  if empty(other)
    return []
  endif
  let def = s:find_def(other[a:kind], a:name, other is a:info ? a:pos : -1)
  return empty(def) ? [] : [def, other]
endfunction

" What the symbol `text`, written in the file of info at pos, names:
" [def, info] with info the file of the definition, or [].
" kind is "types", "protos" or "ctors": a constructor >Name names the
" type Name.
function! s:resolve(info, text, kind, pos) abort
  let [qualifier, name] = s:split(a:text)
  let referred = name
  let kind = a:kind
  if kind ==# 'ctors'
    if name[0] !=# '>'
      return []
    endif
    let name = strpart(name, 1)
    let kind = 'types'
  endif
  if qualifier !=# ''
    let ns = s:lookup(a:info.aliases, qualifier)
    return s:in_ns(a:info, ns ==# '' ? qualifier : ns, kind, name, a:pos)
  endif
  let local = s:find_def(a:info[kind], name, a:pos)
  if !empty(local)
    return [local, a:info]
  endif
  let ns = s:lookup(a:info.refers, referred)
  if ns !=# ''
    return s:in_ns(a:info, ns, kind, name, -1)
  endif
  for all in a:info.referAll
    let found = s:in_ns(a:info, all, kind, name, -1)
    if !empty(found)
      return found
    endif
  endfor
  return []
endfunction

" The var a symbol names, as [namespace, name], without looking it up.
function! s:resolve_var(info, text) abort
  let [qualifier, name] = s:split(a:text)
  if qualifier !=# ''
    let ns = s:lookup(a:info.aliases, qualifier)
    return [ns ==# '' ? qualifier : ns, name]
  endif
  let ns = s:lookup(a:info.refers, name)
  return [ns ==# '' ? a:info.ns : ns, name]
endfunction

" A keyword field as it must be written in the file of `from`:
" as in the deft when that is the same file, else with ::alias/ resolved.
function! s:field_keyword(name, owner, from) abort
  if a:owner is a:from || a:name[0 : 1] !=# '::'
    return a:name
  endif
  let [qualifier, short] = s:split(strpart(a:name, 2))
  let ns = qualifier ==# '' ? a:owner.ns : s:lookup(a:owner.aliases, qualifier)
  return ns ==# '' ? a:name : ':' . ns . '/' . short
endfunction

" The multimethods a type must implement for protocol def (of file info):
" its own, its :external-methods, then those of the protocols it :extends.
function! s:required_methods(def, info, seen) abort
  let key = a:info.ns . '/' . a:def.name
  if has_key(a:seen, key)
    return []
  endif
  let a:seen[key] = 1
  let out = []
  for m in a:def.methods
    call add(out, {'ns': a:info.ns, 'name': m.name, 'args': m.args})
  endfor
  for external in a:def.externals
    let [ns, name] = s:resolve_var(a:info, external)
    call add(out, {'ns': ns, 'name': name, 'args': '[this]'})
  endfor
  for parent in a:def.extends
    let found = s:resolve(a:info, parent, 'protos', a:def.s)
    if !empty(found)
      call extend(out, s:required_methods(found[0], found[1], a:seen))
    endif
  endfor
  return out
endfunction

" The lines to show under one protocol block of a deft: one per method of
" the protocol that the block neither implements nor :allows-external.
function! s:missing_methods(info, deft_node, block) abort
  let allowed = get(a:block.opts, ':allows-external', {})
  if !s:is(a:block.proto, 'sym') || s:is_kw(allowed, ':all')
    return []
  endif
  let found = s:resolve(a:info, a:block.proto.text, 'protos', a:deft_node.s)
  if empty(found)
    return []
  endif
  let done = {}
  for impl in a:block.impls
    let head = s:kid(impl, 0)
    if !s:is(head, 'sym')
      continue
    endif
    " An unqualified method name is in the namespace of the protocol.
    let [qualifier, name] = s:split(head.text)
    let done[qualifier ==# '' ? found[1].ns . '/' . name : join(s:resolve_var(a:info, head.text), '/')] = 1
  endfor
  for m in s:is(allowed, 'vec') ? allowed.kids : []
    if m.t ==# 'sym'
      let done[join(s:resolve_var(a:info, m.text), '/')] = 1
    endif
  endfor
  let lines = []
  for m in s:required_methods(found[0], found[1], {})
    let key = m.ns . '/' . m.name
    if has_key(done, key)
      continue
    endif
    let done[key] = 1
    let name = m.name
    if m.ns !=# found[1].ns
      let alias = m.ns
      for pair in a:info.aliases
        if pair[1] ==# m.ns
          let alias = pair[0]
          break
        endif
      endfor
      let name = alias . '/' . m.name
    endif
    call add(lines, '(' . name . ' ' . m.args . ' ..)')
  endfor
  return lines
endfunction

" ------------------------------------------------------------ annotation

" The local names a binding target introduces: a symbol, or the symbols of
" a vector or map destructuring.
function! s:bound_names(target, out) abort
  if empty(a:target)
    return a:out
  endif
  if a:target.t ==# 'sym'
    if a:target.text !=# '&'
      call add(a:out, a:target.text)
    endif
  elseif a:target.t ==# 'vec'
    for kid in a:target.kids
      call s:bound_names(kid, a:out)
    endfor
  elseif a:target.t ==# 'map'
    let kids = a:target.kids
    for i in range(0, len(kids) - 1, 2)
      let key = kids[i]
      let value = get(kids, i + 1, {})
      if key.t !=# 'kw'
        call s:bound_names(key, a:out)
      elseif key.text ==# ':as'
        call s:bound_names(value, a:out)
      elseif key.text =~# '^::\?\%(.*/\)\?\%(keys\|strs\|syms\)$' && s:is(value, 'vec')
        " {:keys [a :b c/d]} binds a, b and d
        for kid in value.kids
          if kid.t ==# 'sym' || kid.t ==# 'kw'
            call add(a:out, substitute(substitute(kid.text, '^::\?', '', ''), '^.*/', '', ''))
          endif
        endfor
      endif
    endfor
  endif
  return a:out
endfunction

function! s:without(active, names) abort
  return empty(a:active) || empty(a:names) ? a:active : filter(copy(a:active), {_, name -> index(a:names, name) < 0})
endfunction

function! s:with_all(active, names) abort
  let out = copy(a:active)
  for name in a:names
    if index(out, name) < 0
      call add(out, name)
    endif
  endfor
  return out
endfunction

function! s:symbol_fields(def) abort
  return map(filter(copy(a:def.fields), {_, f -> !f.kw}), {_, f -> f.name})
endfunction

function! s:hint(kind, at, col, text) abort
  call add(s:hints, [a:kind, deft#analyze#line(s:info, a:at), a:col, a:text])
endfunction

function! s:walk_all(nodes, active) abort
  for node in a:nodes
    call s:walk(node, a:active)
  endfor
endfunction

" [target value ...] of let, for and the like; values see the targets
" before them.  Returns the active fields after the last binding.
function! s:walk_bindings(vec, active) abort
  let active = a:active
  let kids = a:vec.kids
  for i in range(0, len(kids) - 1, 2)
    let target = kids[i]
    let value = get(kids, i + 1, {})
    if target.t ==# 'kw'
      " :let, :when and :while of for and doseq
      if target.text ==# ':let' && s:is(value, 'vec')
        let active = s:walk_bindings(value, active)
      elseif !empty(value)
        call s:walk(value, active)
      endif
    else
      if !empty(value)
        call s:walk(value, active)
      endif
      let active = s:without(active, s:bound_names(target, []))
    endif
  endfor
  return active
endfunction

" Record the field uses and the hints in node.
" active: the field names bound at this point and not shadowed.
function! s:walk(node, active) abort
  let node = a:node
  if node.t ==# 'sym'
    if !get(node, 'q', 0) && index(a:active, node.text) >= 0
      call add(s:fields, [node.s, node.e])
    endif
    return
  endif
  if !has_key(node, 'kids')
    return
  endif
  let head = s:head(node)
  if has_key(s:walkers, head) && call(s:walkers[head], [node, a:active, head])
    return
  endif
  for kid in node.kids
    call s:walk(kid, a:active)
  endfor
endfunction

" The forms that s:walk does not just walk through, each in a function of
" its own (see s:tokenize for why).  A function returns 0 when the form is
" not what it is for, and nothing was done.

" (defnt name docstring? attr-map? [params] Type conds? body...)
function! s:walk_defnt(node, active, head) abort
  let kids = a:node.kids
  let i = 2
  if s:is(get(kids, i, {}), 'str')
    let i += 1
  endif
  if s:is(get(kids, i, {}), 'map')
    let i += 1
  endif
  let type = get(kids, i + 1, {})
  let found = s:is(get(kids, i, {}), 'vec') && s:is(type, 'sym') ? s:resolve(s:info, type.text, 'types', a:node.s) : []
  if empty(found)
    call s:walk_all(kids[1 :], a:active)
    return 1
  endif
  let names = map(copy(found[0].fields), {_, f -> f.kw ? s:field_keyword(f.name, found[1], s:info) : f.name})
  call s:hint('fields', type.e - 1, deft#analyze#col(s:info, a:node.s) + 2, '[' . join(names, ' ') . ']')
  " a map is pre/post conditions only when a body follows it
  let i += s:is(get(kids, i + 2, {}), 'map') && len(kids) > i + 3 ? 3 : 2
  call s:walk_all(kids[i :], s:with_all(a:active, s:symbol_fields(found[0])))
  return 1
endfunction

" (witht [Type value :skip-fields [a b]] body...)
function! s:walk_witht(node, active, head) abort
  let kids = a:node.kids
  let spec = s:is(get(kids, 1, {}), 'vec') ? kids[1].kids : []
  if len(spec) > 1
    call s:walk(spec[1], a:active)
  endif
  let found = s:is(get(spec, 0, {}), 'sym') ? s:resolve(s:info, spec[0].text, 'types', a:node.s) : []
  if empty(found)
    call s:walk_all(kids[2 :], a:active)
    return 1
  endif
  let skip = []
  let i = 2
  while i < len(spec)
    if s:is_kw(spec[i], ':skip-fields')
      let value = get(spec, i + 1, {})
      let skip = s:is(value, 'vec') ? map(copy(value.kids), {_, kid -> get(kid, 'text', '')}) : []
      break
    endif
    let i += 2
  endwhile
  call s:walk_all(kids[2 :], s:with_all(a:active, s:without(s:symbol_fields(found[0]), skip)))
  return 1
endfunction

function! s:walk_deft(node, active, head) abort
  let def = s:parse_deft(a:node)
  if empty(def)
    call s:walk_all(a:node.kids[1 :], a:active)
    return 1
  endif
  let inside = s:with_all(a:active, s:symbol_fields(def))
  for block in def.blocks
    " (method [this args] body...) binds the fields like witht
    for impl in block.impls
      call s:walk_all(impl.kids[2 :], inside)
    endfor
    let col = deft#analyze#col(s:info, block.proto.s)
    for line in s:missing_methods(s:info, a:node, block)
      call s:hint('missing', block.last.e - 1, col, line)
    endfor
  endfor
  return 1
endfunction

function! s:walk_defp(node, active, head) abort
  return 1
endfunction

" The rest are forms that bind locals, which may shadow a field.

" let and the like, and if-let, whose else branch does not see the binding
function! s:walk_let(node, active, head) abort
  let kids = a:node.kids
  if empty(a:active) || !s:is(get(kids, 1, {}), 'vec')
    return 0
  endif
  let inner = s:walk_bindings(kids[1], a:active)
  if a:head !=# 'if-let' && a:head !=# 'if-some'
    call s:walk_all(kids[2 :], inner)
    return 1
  endif
  if len(kids) > 2
    call s:walk(kids[2], inner)
  endif
  call s:walk_all(kids[3 :], a:active)
  return 1
endfunction

function! s:walk_fn(node, active, head) abort
  if empty(a:active)
    return 0
  endif
  let kids = a:node.kids
  let i = 1
  let inner = a:active
  if s:is(get(kids, i, {}), 'sym')
    let inner = s:without(inner, [kids[i].text])
    let i += 1
  endif
  while s:is(get(kids, i, {}), 'str') || s:is(get(kids, i, {}), 'map')
    let i += 1
  endwhile
  if s:is(get(kids, i, {}), 'vec')
    call s:walk_all(kids[i + 1 :], s:without(inner, s:bound_names(kids[i], [])))
    return 1
  endif
  for kid in kids[i :]
    if s:is(kid, 'list') && s:is(s:kid(kid, 0), 'vec')
      call s:walk_all(kid.kids[1 :], s:without(inner, s:bound_names(kid.kids[0], [])))
    else
      call s:walk(kid, inner)
    endif
  endfor
  return 1
endfunction

function! s:walk_letfn(node, active, head) abort
  let kids = a:node.kids
  if empty(a:active) || !s:is(get(kids, 1, {}), 'vec')
    return 0
  endif
  let fns = filter(copy(kids[1].kids), {_, f -> f.t ==# 'list'})
  let names = []
  for f in fns
    if s:is(s:kid(f, 0), 'sym')
      call add(names, f.kids[0].text)
    endif
  endfor
  let inner = s:without(a:active, names)
  for f in fns
    call s:walk_all(f.kids[2 :], s:without(inner, s:bound_names(s:kid(f, 1), [])))
  endfor
  call s:walk_all(kids[2 :], inner)
  return 1
endfunction

" (as-> value name body...) and (catch Class name body...)
function! s:walk_named(node, active, head) abort
  if empty(a:active)
    return 0
  endif
  let kids = a:node.kids
  if len(kids) > 1
    call s:walk(kids[1], a:active)
  endif
  call s:walk_all(kids[3 :], s:without(a:active, s:bound_names(get(kids, 2, {}), [])))
  return 1
endfunction

let s:walkers = {'defnt': function('s:walk_defnt'), 'witht': function('s:walk_witht'),
      \ 'deft': function('s:walk_deft'), 'defp': function('s:walk_defp'),
      \ 'letfn': function('s:walk_letfn'), 'as->': function('s:walk_named'), 'catch': function('s:walk_named')}
for s:name in ['let', 'let*', 'loop', 'loop*', 'when-let', 'when-some', 'when-first', 'with-open',
      \ 'with-local-vars', 'dotimes', 'doseq', 'for', 'go-loop', 'if-let', 'if-some']
  let s:walkers[s:name] = function('s:walk_let')
endfor
for s:name in ['fn', 'fn*', 'defn', 'defn-', 'defmacro']
  let s:walkers[s:name] = function('s:walk_fn')
endfor

" Deep nesting needs deep recursion; Vim's default limit is 100 calls.
function! s:deep(Fn) abort
  let depth = &maxfuncdepth
  let &maxfuncdepth = max([depth, 400])
  try
    return a:Fn()
  finally
    let &maxfuncdepth = depth
  endtry
endfunction

" Everything the other functions need to know about one file.
" file is its full name, or "" for text that is in no file.
function! deft#analyze#file(text, file) abort
  return s:deep({-> s:analyze(a:text, a:file)})
endfunction

" What the reader made of a text, for the tests.
function! deft#analyze#parse(text) abort
  return s:deep({-> s:parse(a:text)})
endfunction

function! s:annotate(info) abort
  let s:info = a:info
  let s:fields = []
  let s:hints = []
  for node in a:info.root
    " a form that mentions none of them has nothing to draw: skipped for
    " speed
    if has_key(node, 'kids') && strpart(a:info.text, node.s, node.e - node.s) =~# 'defnt\|witht\|deft'
      call s:walk(node, [])
    endif
  endfor
  return {'fields': s:fields, 'hints': s:hints}
endfunction

" What to draw for a file, whatever the cursor does:
"   fields  [[start, end]]  uses of a field that deft binds there
"   hints   [[kind, line, col, text]]  lines to show below line `line`
"           (0-based), indented by col; kind is "fields" or "missing"
function! deft#analyze#annotate(info) abort
  return s:deep({-> s:annotate(a:info)})
endfunction

function! s:find_ctor(node, info, offset) abort
  if !has_key(a:node, 'kids')
    return
  endif
  if a:offset <= a:node.s || a:offset > (a:node.closed ? a:node.e - 1 : a:node.x)
    return
  endif
  if a:node.t ==# 'list' && s:is(s:kid(a:node, 0), 'sym')
    let type = s:resolve(a:info, a:node.kids[0].text, 'ctors', a:node.s)
    if !empty(type)
      let s:ctor = [a:node, type]
    endif
  endif
  for kid in a:node.kids
    call s:find_ctor(kid, a:info, a:offset)
  endfor
endfunction

function! s:ctor_hint(info, offset) abort
  let s:ctor = []
  for node in a:info.root
    call s:find_ctor(node, a:info, a:offset)
  endfor
  if empty(s:ctor)
    return []
  endif
  let [node, type] = s:ctor
  let head = node.kids[0]
  let args = map(copy(type[0].fields), {_, f ->
        \ (f.kw ? s:field_keyword(f.name, type[1], a:info) : ':' . f.name) . (f.optional ? ' (optional)' : '')})
  return ['ctor', deft#analyze#line(a:info, head.s), deft#analyze#col(a:info, head.s),
        \ empty(args) ? '(no arguments)' : join(args, ' ')]
endfunction

" The hint for the constructor call around offset: the innermost
" (>Type ...) or (alias/>Type ...) that offset is inside of and whose type
" is known.  ["ctor", line, col, text] or [].
function! deft#analyze#ctor_hint(info, offset) abort
  return s:deep({-> s:ctor_hint(a:info, a:offset)})
endfunction

let &cpo = s:save_cpo
unlet s:save_cpo
