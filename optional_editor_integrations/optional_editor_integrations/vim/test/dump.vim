" Print the analysis of fixture files.
"
"   DEFT_ROOT=... DEFT_CASES=... DEFT_OUT=... vim -u NONE -i NONE -N -es -S test/dump.vim
"   (nvim: nvim -u NONE -i NONE --headless -S test/dump.vim)
"
" DEFT_CASES has lines "PATH<TAB>LENGTH<TAB>CURSOR": analyse the first
" LENGTH characters of DEFT_ROOT/PATH ("-" for all of it) with the cursor
" at character offset CURSOR ("-" for none), and write to DEFT_OUT
"
"   field LINE:COL-COL       a highlighted field (line 1-based, columns
"                            0-based, in characters)
"   fields LINE COL TEXT     a hint below LINE, indented by COL
"   missing LINE COL TEXT
"   ctor LINE COL TEXT       only with a cursor
"
" With CURSOR "tree" it writes what the reader made of the text instead.
" The Emacs and VS Code tests have the same command; the outputs must be
" equal.

set encoding=utf-8
let &runtimepath = expand('<sfile>:p:h:h') . ',' . &runtimepath

" The contents of a file, exactly.
function! DeftRead(file) abort
  return join(readfile(a:file, 'b'), "\n")
endfunction

function! DeftDump(text, file, cursor) abort
  let info = deft#analyze#file(a:text, a:file)
  let annotations = deft#analyze#annotate(info)
  let hints = copy(annotations.hints)
  if a:cursor >= 0
    let ctor = deft#analyze#ctor_hint(info, strlen(strcharpart(a:text, 0, a:cursor)))
    if !empty(ctor)
      call add(hints, ctor)
    endif
  endif
  let out = []
  for [start, end] in sort(copy(annotations.fields), {a, b -> a[0] - b[0]})
    let col = deft#analyze#col(info, start)
    call add(out, printf('field %d:%d-%d', deft#analyze#line(info, start) + 1, col,
          \ col + strchars(strpart(a:text, start, end - start))))
  endfor
  " sort() is stable
  for [kind, line, col, text] in sort(hints, {a, b -> a[1] - b[1]})
    call add(out, printf('%s %d %d %s', kind, line + 1, col, text))
  endfor
  return out
endfunction

function! s:show(node, text) abort
  if has_key(a:node, 'kids')
    return '(' . a:node.t . (a:node.closed ? '' : '!') . join(map(copy(a:node.kids), {_, kid -> ' ' . s:show(kid, a:text)}), '') . ')'
  endif
  return (get(a:node, 'q', 0) ? "'" : '') . strpart(a:text, a:node.s, a:node.e - a:node.s)
endfunction

" A compact picture of what the reader made of a text.
function! DeftTree(text) abort
  return join(map(deft#analyze#parse(a:text), {_, node -> s:show(node, a:text)}), ' ')
endfunction

function! DeftDumpCases() abort
  let out = []
  for line in readfile($DEFT_CASES)
    if line ==# ''
      continue
    endif
    let [rel, length, cursor] = split(line, "\t")
    let file = $DEFT_ROOT . '/' . rel
    let text = DeftRead(file)
    if length !=# '-'
      let text = strcharpart(text, 0, str2nr(length))
    endif
    call add(out, printf('## %s %s %s', rel, length, cursor))
    if cursor ==# 'tree'
      call extend(out, split(DeftTree(text), "\n", 1))
    else
      call extend(out, DeftDump(text, file, cursor ==# '-' ? -1 : str2nr(cursor)))
    endif
  endfor
  " a newline inside an item would be written as NUL: the items have none
  call writefile(out, $DEFT_OUT)
endfunction

if $DEFT_CASES !=# ''
  try
    call DeftDumpCases()
  catch
    call writefile([v:exception, v:throwpoint], $DEFT_OUT)
    cquit
  endtry
  qall!
endif
