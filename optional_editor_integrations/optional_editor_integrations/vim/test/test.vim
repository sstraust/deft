" Tests of the deft plugin.  Run them from the vim/ directory with
"
"   sh test/run.sh
"
" which runs this file in Vim and, when it is installed, in Neovim:
"
"   vim -u NONE -i NONE -N -es -S test/test.vim
"   nvim -u NONE -i NONE --headless -S test/test.vim
"
" The result goes to $DEFT_OUT (default test/test.log); the exit code is
" the number of failed tests.
"
" test/fixtures is the same in the Emacs and VS Code integrations:
"   project/       a small project that uses deft
"   expected/      NAME.dump is what must be drawn for a file (see
"                  test/dump.vim); NAME.view is the same in a readable form
"   cursors.tsv    the constructor hint for a cursor position

set encoding=utf-8 nomore noswapfile noautoindent
let s:dir = expand('<sfile>:p:h')
let s:cases = $DEFT_CASES
let $DEFT_CASES = ''
execute 'source' fnameescape(s:dir . '/dump.vim')
let $DEFT_CASES = s:cases
filetype plugin on
runtime plugin/deft.vim

let s:fixtures = s:dir . '/fixtures'
let s:sources = ['src/shapes/core.clj', 'src/shapes/geo.clj', 'src/shapes/draw.cljc', 'src/shapes/unicode.cljc',
      \ 'src/shapes/app.cljs', 'src/shapes/typing.clj', 'src/shapes/spec_examples.clj', 'test/shapes/core_test.clj',
      \ 'src/shapes/edge_cases.clj', 'src/shapes/screen.cljs', 'modules/extra/src/shapes/extra.clj']

function! s:expected(rel) abort
  return filter(readfile(s:fixtures . '/expected/' . tr(a:rel, '/', '_') . '.dump'), {_, line -> line !=# ''})
endfunction

" A copy of the fixture project that a test may change.
function! s:project() abort
  let dir = tempname()
  for file in glob(s:fixtures . '/project/**', 0, 1)
    let copy = dir . strpart(file, strlen(s:fixtures . '/project'))
    if isdirectory(file)
      call mkdir(copy, 'p')
    else
      call mkdir(fnamemodify(copy, ':h'), 'p')
      call writefile(readfile(file, 'b'), copy, 'b')
    endif
  endfor
  return dir
endfunction

" Edit a new file with these lines in a new project.
function! s:scratch(lines) abort
  let dir = tempname()
  call mkdir(dir . '/src', 'p')
  call writefile([], dir . '/deps.edn')
  call writefile(a:lines, dir . '/src/scratch.clj')
  execute 'edit!' fnameescape(dir . '/src/scratch.clj')
  call deft#update()
  return dir
endfunction

function! s:char_col(lnum, byte_col) abort
  return strchars(strpart(getline(a:lnum), 0, a:byte_col))
endfunction

let s:hint_kinds = {'DeftFieldsHint': 'fields', 'DeftMissingMethod': 'missing', 'DeftConstructorHint': 'ctor'}

" What is drawn in the current buffer, read back from the editor, as the
" lines of test/dump.vim.
function! s:drawn() abort
  let fields = []
  let hints = []
  if has('nvim')
    let ns = nvim_get_namespaces()
    for [id, row, col, d] in nvim_buf_get_extmarks(0, ns.deft_fields, 0, -1, {'details': 1})
      call add(fields, printf('field %d:%d-%d', row + 1, s:char_col(row + 1, col), s:char_col(row + 1, d.end_col)))
    endfor
    for [id, row, col, d] in nvim_buf_get_extmarks(0, ns.deft_hints, 0, -1, {'details': 1})
      for chunks in d.virt_lines
        call add(hints, printf('%s %d %d %s', s:hint_kinds[chunks[1][1]], row + 1, strlen(chunks[0][0]), chunks[1][0]))
      endfor
    endfor
  else
    for lnum in range(1, line('$'))
      let below = []
      for p in prop_list(lnum)
        if p.type ==# 'DeftField'
          call add(fields, printf('field %d:%d-%d', lnum, s:char_col(lnum, p.col - 1), s:char_col(lnum, p.col - 1 + p.length)))
        else
          call assert_equal('below', p.text_align)
          call add(below, printf('%s %d %d %s', s:hint_kinds[p.type], lnum, p.text_padding_left, p.text))
        endif
      endfor
      " prop_list() gives virtual text last one first; test/visual.sh
      " checks the order on the screen
      call extend(hints, reverse(below))
    endfor
  endif
  return fields + hints
endfunction

function! s:hints(kind) abort
  return filter(s:drawn(), {_, line -> line =~# '^' . a:kind . ' '})
endfunction

" Put the cursor after the first `needle`, as in Insert mode, and update.
" <F9> is typed in Insert mode, where a timer would update.
function! s:insert_after(needle) abort
  call cursor(1, 1)
  call assert_true(search('\V' . escape(a:needle, '\'), 'cWe') > 0, a:needle)
  execute "normal a\<F9>"
endfunction
inoremap <F9> <Cmd>call deft#update()<CR>

" ------------------------------------------------------------ analysis

function! Test_expected_output() abort
  for rel in s:sources
    let file = s:fixtures . '/project/' . rel
    call assert_equal(s:expected(rel), DeftDump(DeftRead(file), file, -1), rel)
  endfor
endfunction

function! Test_constructor_hints() abort
  for line in readfile(s:fixtures . '/cursors.tsv')
    if line ==# '' || line[0] ==# '#'
      continue
    endif
    let [rel, needle, expected] = split(line, "\t")
    let file = s:fixtures . '/project/' . rel
    let text = DeftRead(file)
    let at = stridx(text, needle)
    call assert_true(at >= 0, rel . ' has no ' . needle)
    let cursor = strchars(strpart(text, 0, at + strlen(needle)))
    call assert_equal(expected ==# 'none' ? [] : [expected],
          \ filter(DeftDump(text, file, cursor), {_, l -> l =~# '^ctor '}), rel . ' after ' . needle)
  endfor
endfunction

function! Test_reader() abort
  " prefixes and literals
  call assert_equal('(list a c)', DeftTree('(a #_ ^:x b c)'))
  call assert_equal('(list defnt foo (vec x))', DeftTree('(defnt ^:private ^{:a 1} foo [x])'))
  call assert_equal("'a 'b 'c d e f", DeftTree("'a `b #'c ~d ~@e @f"))
  call assert_equal('(list % 1) (set 1) (list :clj 1) (list :cljs (vec 2)) (map :b 1) (map :d 1) (vec 1) "x" ##Inf',
        \ DeftTree('#(% 1) #{1} #?(:clj 1) #?@(:cljs [2]) #:a{:b 1} #::c{:d 1} #js [1] #inst "x" ##Inf'))
  call assert_equal('(vec \( \newline \a \b Ω \\ \")', DeftTree('[\( \newline \a\b Ω \\ \"]'))
  call assert_equal('"a\"b(" #"re\"x)" d', DeftTree("\"a\\\"b(\" #\"re\\\"x)\" ; c (\n d"))
  call assert_equal('(list a) -1 +2 - -a 1/2 :k ::k/l', DeftTree("#!/usr/bin/env bb\n(a) -1 +2 - -a 1/2 :k ::k/l"))
  " unbalanced text
  call assert_equal('(list a (vec! b c)) d', DeftTree('(a [b c) d'))
  call assert_equal('(list a b c)', DeftTree('(a b]} c)'))
  call assert_equal('x (list! y)', DeftTree('x) (y'))
  call assert_equal('(list! a (list! b)) (list c d)', DeftTree("(a (b\n(c d)"))
  call assert_equal('(list! a (list! b (list c d)))', DeftTree("(a (b\n (c d)"))
  " a "(" in column 0 only starts a new form when the one before is unclosed
  call assert_equal('(list comment (list a)) (list! b)', DeftTree("(comment\n(a)\n)\n(b"))
  call assert_equal("(list! a \"unterminated\n(b))", DeftTree("(a \"unterminated\n(b)"))
  call assert_equal('(list a)', DeftTree("(a ' ) ^ #_"))
  " what goes on after the end of a line
  call assert_equal("(list a \"b\nc\\\"\nd\" e) \"f\\\n\" g", DeftTree("(a \"b\nc\\\"\nd\" e) \"f\\\n\" g"))
  call assert_equal("(vec! \\\n a \\)", DeftTree("[\\\n a \\"))
  call assert_equal("#\"x\ny\" z", DeftTree("#\"x\ny\" z"))
endfunction

function! Test_deep_nesting() abort
  let depth = &maxfuncdepth
  let text = "(deft A [b])\n(defnt f [x] A " . repeat('(do ', 150) . 'b' . repeat(')', 150) . ')'
  call assert_equal(['field 2:615-616', 'fields 2 2 [b]'], DeftDump(text, '', -1))
  call assert_equal(depth, &maxfuncdepth)
endfunction

" ------------------------------------------------------------- display

function! Test_too_deep() abort
  call s:scratch(['(deft A [b])', '(defnt f [x] A ' . repeat('(do ', 300) . 'b' . repeat(')', 301)])
  call assert_equal(['field 2:1215-1216', 'fields 2 2 [b]'], s:drawn())
  " too deep for the reader: nothing is drawn, it is said once, and the
  " text is not read again until it changes
  call append('$', repeat('(', 20000))
  messages clear
  call deft#update()
  call assert_equal([], s:drawn())
  call assert_equal(1, b:deft_state.failed)
  let state = b:deft_state
  call deft#update()
  call assert_true(state is b:deft_state)
  call setline(3, repeat('(', 20001))
  call deft#update()
  call assert_false(state is b:deft_state)
  call assert_equal(1, len(filter(split(execute('messages'), "\n"), {_, m -> m =~# '^deft: '})))
  " and when it is fixed
  3delete
  call deft#update()
  call assert_equal(['field 2:1215-1216', 'fields 2 2 [b]'], s:drawn())
  call assert_false(has_key(b:deft_state, 'failed'))
endfunction

function! Test_buffers_are_drawn() abort
  for rel in s:sources
    execute 'edit!' fnameescape(s:fixtures . '/project/' . rel)
    call assert_equal('clojure', &filetype, rel)
    call assert_equal(1, get(b:, 'deft_attached', 0), rel)
    let lines = getline(1, '$')
    let undo = undotree().seq_last
    " (Ex mode, which the tests run in for Vim, starts on the last line)
    call cursor(1, 1)
    call deft#update()
    call assert_equal(s:expected(rel), s:drawn(), rel)
    " display only
    call assert_equal(lines, getline(1, '$'), rel)
    call assert_equal(0, &modified, rel)
    call assert_equal(undo, undotree().seq_last, rel)
  endfor
endfunction

function! Test_constructor_hint_follows_the_cursor() abort
  execute 'edit!' fnameescape(s:fixtures . '/project/src/shapes/core.clj')
  let outer = ['ctor 122 11 :radius ::geo/pos :colour (optional) :border (optional)']
  let inner = ['ctor 122 42 :x :y']
  " in Insert mode the cursor is between two characters
  call s:insert_after('(def unit (>Circle')
  call assert_equal(outer, s:hints('ctor'))
  call s:insert_after('(def unit (>Circle :radius 1.0 ::geo/pos (>Point :x')
  call assert_equal(inner, s:hints('ctor'))
  call s:insert_after('(def unit (>Circle :radius 1.0 ::geo/pos (>Point :x 0.0 :y 0.0)')
  call assert_equal(outer, s:hints('ctor'))
  call s:insert_after('(def unit (>Circle :radius 1.0 ::geo/pos (>Point :x 0.0 :y 0.0))')
  call assert_equal([], s:hints('ctor'))
  call s:insert_after('(def unit ')
  call assert_equal([], s:hints('ctor'))
  " in Normal mode it is on a character, and in the form of that character
  call cursor(122, 1)
  for [col, expected] in [[10, []], [11, outer], [12, outer], [41, outer], [42, inner], [43, inner], [62, inner],
        \ [63, inner], [64, outer], [65, []]]
    call cursor(122, col)
    call deft#update()
    call assert_equal(expected, s:hints('ctor'), 'column ' . col . ' ' . getline(122)[col - 1])
  endfor
  " the other hints stay as they are
  call cursor(122, 12)
  call deft#update()
  call assert_equal(s:expected('src/shapes/core.clj') + outer, s:drawn())
  call assert_equal(0, &modified)
endfunction

function! Test_options() abort
  execute 'edit!' fnameescape(s:fixtures . '/project/src/shapes/core.clj')
  call cursor(122, 12)
  let kinds = {'deft_highlight_fields': 'field', 'deft_show_fields': 'fields',
        \ 'deft_show_constructor_args': 'ctor', 'deft_show_missing_methods': 'missing'}
  call deft#update()
  for kind in values(kinds)
    call assert_notequal([], s:hints(kind), kind)
  endfor
  for [option, kind] in items(kinds)
    " off for all buffers
    let g:[option] = 0
    call deft#update()
    for other in values(kinds)
      call assert_equal(other ==# kind, empty(s:hints(other)), option . ' ' . other)
    endfor
    " on for this buffer
    let b:[option] = 1
    call deft#update()
    call assert_notequal([], s:hints(kind), option)
    " on for all buffers, off for this one
    let g:[option] = 1
    let b:[option] = 0
    call deft#update()
    call assert_equal([], s:hints(kind), option)
    unlet b:[option]
    call deft#update()
    call assert_notequal([], s:hints(kind), option)
  endfor
  call assert_equal(0, &modified)
endfunction

function! Test_typing() abort
  call s:scratch(['(ns scratch (:require [deft.core :refer [deft defnt defp]]))', ''])
  call assert_equal([], s:drawn())
  " the spec, as it is typed
  execute "normal Go(deft MyType [symbol1 symbol2 :optional symbol3])\<Esc>"
  execute "normal o(defnt foo [x y] MyTyp\<F9>"
  call assert_equal([], s:drawn())
  execute "normal ae\<F9>"
  call assert_equal(['fields 4 2 [symbol1 symbol2 symbol3]'], s:drawn())
  execute "normal o  (+ symbol1 x (let [symbol1 y] symbol1) symbol2\<F9>"
  call assert_equal(['field 5:5-12', 'field 5:41-48', 'fields 4 2 [symbol1 symbol2 symbol3]'], s:drawn())
  execute "normal a))\<CR>(>MyType \<F9>"
  call assert_equal(['field 5:5-12', 'field 5:41-48', 'fields 4 2 [symbol1 symbol2 symbol3]',
        \ 'ctor 6 1 :symbol1 :symbol2 :symbol3 (optional)'], s:drawn())
  execute "normal a:symbol1 1)\<F9>"
  call assert_equal([], s:hints('ctor'))
  execute "normal o(defp MyProtocol\<CR>  (required-method1 [arg1 arg2])\<CR>  (required-method2 [some-other-arg]))\<Esc>"
  execute "normal o(deft MyImpl [field1 field2]\<CR>  MyProtoco\<F9>"
  call assert_equal([], s:hints('missing'))
  execute "normal al\<F9>"
  call assert_equal(['missing 11 2 (required-method1 [arg1 arg2] ..)', 'missing 11 2 (required-method2 [some-other-arg] ..)'],
        \ s:hints('missing'))
  execute "normal o  (required-method2 [this] field2\<F9>"
  call assert_equal(['missing 12 2 (required-method1 [arg1 arg2] ..)'], s:hints('missing'))
  call assert_equal(['field 5:5-12', 'field 5:41-48', 'field 12:27-33'], s:hints('field'))
  " (a new undo block: one script is one block otherwise)
  let &undolevels = &undolevels
  execute "normal a)\<CR>  (required-method1 [this a b] a))\<F9>"
  call assert_equal([], s:hints('missing'))
  " only what was typed is in the buffer
  call assert_equal(['(defnt foo [x y] MyType', '  (+ symbol1 x (let [symbol1 y] symbol1) symbol2))', '(>MyType :symbol1 1)'],
        \ getline(4, 6))
  call assert_equal(13, line('$'))
  " undo takes away the last typing, not something of the display
  normal! u
  call deft#update()
  call assert_equal(['missing 12 2 (required-method1 [arg1 arg2] ..)'], s:hints('missing'))
endfunction

function! Test_lines_come_and_go() abort
  call s:scratch(['(deft A [b c])', '(defnt f [x] A', '  (+ b c))'])
  call assert_equal(['field 3:5-6', 'field 3:7-8', 'fields 2 2 [b c]'], s:drawn())
  1delete
  call deft#update()
  call assert_equal([], s:drawn())
  normal! u
  call deft#update()
  call assert_equal(['field 3:5-6', 'field 3:7-8', 'fields 2 2 [b c]'], s:drawn())
  call append(0, ['', ''])
  call deft#update()
  call assert_equal(['field 5:5-6', 'field 5:7-8', 'fields 4 2 [b c]'], s:drawn())
  %delete _
  call deft#update()
  call assert_equal([], s:drawn())
endfunction

function! Test_other_files() abort
  let dir = s:project()
  execute 'edit!' fnameescape(dir . '/src/shapes/app.cljs')
  call deft#update()
  call assert_equal(s:expected('src/shapes/app.cljs'), s:drawn())
  call assert_equal(['fields 12 2 [radius :shapes.geo/pos colour border]'], filter(s:drawn(), {_, l -> l =~# '^fields 12 '}))
  " another file changes on disk: seen after a save or :DeftRefresh
  let core = dir . '/src/shapes/core.clj'
  call writefile(map(readfile(core), {_, l -> substitute(l, '(deft Circle \[radius', '(deft Circle [diameter radius', '')}), core)
  DeftRefresh
  call assert_equal(['fields 12 2 [diameter radius :shapes.geo/pos colour border]'], filter(s:drawn(), {_, l -> l =~# '^fields 12 '}))
  " a file that was not there before
  call setline(2, substitute(getline(2), 'shapes.geo :as geo', 'shapes.added :as added', ''))
  call append('$', ['(defnt f [x] added/Thing', '  added)'])
  call deft#update()
  call assert_equal([], filter(s:drawn(), {_, l -> l =~# 'added'}))
  call writefile(['(ns shapes.added)', '(deft Thing [added])'], dir . '/src/shapes/added.cljc')
  silent write
  call assert_equal(['fields 16 2 [added]'], filter(s:drawn(), {_, l -> l =~# 'added'}))
  call assert_equal(['field 17:2-7'], filter(s:drawn(), {_, l -> l =~# '^field 17:'}))
  " the other file is changed and saved in this Vim: seen when this buffer
  " is next brought up to date ('hidden': without it the buffer is read
  " again when it is entered, and analysed for that reason)
  set hidden
  let app = bufnr('%')
  execute 'edit' fnameescape(core)
  call setline(1, map(getline(1, '$'), {_, l -> substitute(l, '(deft Circle \[diameter radius', '(deft Circle [radius', '')}))
  silent write
  execute 'buffer' app
  call assert_equal(['fields 12 2 [diameter radius :shapes.geo/pos colour border]'], filter(s:drawn(), {_, l -> l =~# '^fields 12 '}))
  call deft#update()
  call assert_equal(['fields 12 2 [radius :shapes.geo/pos colour border]'], filter(s:drawn(), {_, l -> l =~# '^fields 12 '}))
  set nohidden
endfunction

function! Test_buffer_without_a_file() abort
  enew!
  setfiletype clojure
  call assert_equal(1, get(b:, 'deft_attached', 0))
  call setline(1, ['(deft A [b])', '(defnt f [x] A b)', '(defnt g [x] other/B b)'])
  call deft#update()
  call assert_equal(['field 2:15-16', 'fields 2 2 [b]'], s:drawn())
  bwipeout!
endfunction

function! Test_disable_and_enable() abort
  call s:scratch(['(deft A [b])', '(defnt f [x] A b)'])
  call assert_notequal([], s:drawn())
  DeftDisable
  call assert_equal([], s:drawn())
  call assert_false(exists('b:deft_attached'))
  call deft#update()
  call assert_equal([], s:drawn())
  DeftEnable
  call assert_equal(['field 2:15-16', 'fields 2 2 [b]'], s:drawn())
endfunction

function! Test_long_buffers_are_left_alone() abort
  call s:scratch(['(deft A [b])', '(defnt f [x] A b)', '', ''])
  let g:deft_max_lines = 3
  DeftRefresh
  call assert_equal([], s:drawn())
  let g:deft_max_lines = 4
  DeftRefresh
  call assert_notequal([], s:drawn())
  let g:deft_max_lines = 0
  DeftRefresh
  call assert_notequal([], s:drawn())
  unlet g:deft_max_lines
endfunction

" The time of the timer that deft#schedule() starts.
function! s:delay() abort
  call deft#schedule()
  let timers = filter(timer_info(), {_, timer -> string(timer.callback) =~# 'on_timer'})
  call assert_equal(1, len(timers))
  return timers[0].time
endfunction

function! Test_delay() abort
  call s:scratch(['(deft A [b])'])
  call assert_equal(50, s:delay())
  let g:deft_delay = 120
  call assert_equal(120, s:delay())
  " after a change of the text, twice what the last analysis took when that
  " is longer; after a move, the analysis is not done again
  let b:deft_cost = 400
  call assert_equal(120, s:delay())
  call setline(1, '(deft A [c])')
  call assert_equal(800, s:delay())
  let b:deft_cost = 10
  call assert_equal(120, s:delay())
  unlet g:deft_delay
endfunction

function! Test_colours() abort
  for [background, colour] in [['dark', '208'], ['light', '166']]
    let &background = background
    highlight clear
    doautocmd ColorScheme
    call assert_match('ctermfg=' . colour, execute('highlight DeftField'), background)
    call assert_match('ctermfg=' . colour, execute('highlight DeftFieldsHint'), background)
    " a colour of the user's is kept
    highlight DeftField ctermfg=9
    doautocmd ColorScheme
    call assert_match('ctermfg=9', execute('highlight DeftField'), background)
  endfor
  highlight clear DeftField
  call deft#highlights()
endfunction

" ---------------------------------------------------------------- run

function! s:run() abort
  let log = []
  let failed = 0
  let tests = split(execute('function /^Test_'), "\n")
  for name in sort(map(tests, {_, line -> matchstr(line, 'Test_\w\+')}))
    if $DEFT_TEST !=# '' && name !~# $DEFT_TEST
      continue
    endif
    let v:errors = []
    try
      call call(name, [])
    catch
      call add(v:errors, v:exception . ' at ' . v:throwpoint)
    endtry
    silent! %bwipeout!
    call add(log, (empty(v:errors) ? 'ok' : 'not ok') . ' - ' . name)
    call extend(log, map(copy(v:errors), {_, e -> '    ' . e}))
    let failed += !empty(v:errors)
  endfor
  call add(log, printf('%s: %d tests, %d failed', has('nvim') ? 'nvim' : 'vim', len(tests), failed))
  call writefile(log, $DEFT_OUT ==# '' ? s:dir . '/test.log' : $DEFT_OUT)
  return failed
endfunction

let s:failed = s:run()
execute s:failed . 'cquit!'
