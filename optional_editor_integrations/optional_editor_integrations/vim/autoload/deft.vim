" Display for the deft library: draws what deft#analyze works out.
"
" In Vim the field uses are text properties and the hints are virtual
" text below a line; in Neovim both are extmarks.  The buffer text is
" never changed.

let s:save_cpo = &cpo
set cpo&vim

let s:nvim = has('nvim')
" Goes up when files other than the buffer's may have changed.
let s:generation = 0
let s:timer = -1

" hint kind -> [option, highlight group], in the order hints are shown
let s:kinds = {
      \ 'fields': ['deft_show_fields', 'DeftFieldsHint'],
      \ 'missing': ['deft_show_missing_methods', 'DeftMissingMethod'],
      \ 'ctor': ['deft_show_constructor_args', 'DeftConstructorHint'],
      \ }

if s:nvim
  let s:field_ns = nvim_create_namespace('deft_fields')
  let s:hint_ns = nvim_create_namespace('deft_hints')
endif

function! s:option(name) abort
  return get(b:, a:name, get(g:, a:name, 1))
endfunction

function! deft#highlights() abort
  if &background ==# 'light'
    highlight default DeftField ctermfg=166 guifg=#cd6600
    highlight default DeftFieldsHint ctermfg=166 guifg=#cd6600 gui=italic
    highlight default DeftMissingMethod ctermfg=128 guifg=#9932cc gui=italic
  else
    highlight default DeftField ctermfg=208 guifg=#ff8c00
    highlight default DeftFieldsHint ctermfg=208 guifg=#ff8c00 gui=italic
    highlight default DeftMissingMethod ctermfg=170 guifg=#da70d6 gui=italic
  endif
  highlight default link DeftConstructorHint Comment
  if !s:nvim
    for group in ['DeftField', 'DeftFieldsHint', 'DeftMissingMethod', 'DeftConstructorHint']
      if empty(prop_type_get(group))
        call prop_type_add(group, {'highlight': group})
      endif
    endfor
  endif
endfunction

function! s:clear_fields() abort
  if s:nvim
    call nvim_buf_clear_namespace(0, s:field_ns, 0, -1)
  else
    call prop_remove({'type': 'DeftField', 'all': 1})
  endif
endfunction

function! s:clear_hints() abort
  if s:nvim
    call nvim_buf_clear_namespace(0, s:hint_ns, 0, -1)
  else
    for kind in keys(s:kinds)
      call prop_remove({'type': s:kinds[kind][1], 'all': 1})
    endfor
  endif
endfunction

" fields: [[start, end]] byte offsets into the text of info.
function! s:draw_fields(info, fields) abort
  call s:clear_fields()
  for [start, end] in a:fields
    let line = deft#analyze#line(a:info, start)
    let col = start - a:info.starts[line]
    if s:nvim
      call nvim_buf_set_extmark(0, s:field_ns, line, col, {'end_col': col + end - start, 'hl_group': 'DeftField'})
    else
      call prop_add(line + 1, col + 1, {'type': 'DeftField', 'length': end - start})
    endif
  endfor
endfunction

" hints: [[kind, line, col, text]], in the order they are shown.
function! s:draw_hints(hints) abort
  call s:clear_hints()
  if s:nvim
    " one extmark for all the lines under a line
    let lines = {}
    let order = []
    for [kind, line, col, text] in a:hints
      if !has_key(lines, line)
        let lines[line] = []
        call add(order, line)
      endif
      call add(lines[line], [[repeat(' ', col), 'Normal'], [text, s:kinds[kind][1]]])
    endfor
    for line in order
      call nvim_buf_set_extmark(0, s:hint_ns, line, 0, {'virt_lines': lines[line]})
    endfor
  else
    for [kind, line, col, text] in a:hints
      call prop_add(line + 1, 0, {'type': s:kinds[kind][1], 'text': text,
            \ 'text_align': 'below', 'text_padding_left': col})
    endfor
  endif
endfunction

" The offset the constructor hint is for.  In Insert mode the cursor is
" between two characters.  Otherwise it is on a character, which counts
" as inside the form it belongs to: its own form for a bracket.
function! s:cursor_offset(info) abort
  let offset = a:info.starts[line('.') - 1] + col('.') - 1
  if mode() =~# '^[iR]'
    return offset
  endif
  let char = getline('.')[col('.') - 1]
  return char ==# '' || char ==# ')' || char ==# ']' || char ==# '}' ? offset : offset + 1
endfunction

" The analysis of the current buffer: {tick, generation, info, fields,
" hints}, with info {} when the buffer is too long to look at.
function! s:analyse() abort
  let state = {'tick': b:changedtick, 'generation': s:generation, 'info': {}, 'fields': [], 'hints': []}
  let max = get(g:, 'deft_max_lines', 5000)
  if max > 0 && line('$') > max
    return state
  endif
  let start = reltime()
  let state.info = deft#analyze#file(join(getline(1, '$'), "\n"), expand('%:p'))
  call extend(state, deft#analyze#annotate(state.info))
  let b:deft_cost = float2nr(reltimefloat(reltime(start)) * 1000)
  return state
endfunction

" Bring the display of the current buffer up to date.
function! deft#update() abort
  if !get(b:, 'deft_attached', 0)
    return
  endif
  try
    let state = get(b:, 'deft_state', {})
    if empty(state) || state.tick != b:changedtick || state.generation != s:generation
      let state = s:analyse()
      let b:deft_state = state
      unlet! b:deft_fields_drawn b:deft_hints_drawn
    endif
    let highlight = s:option('deft_highlight_fields') ? 1 : 0
    if get(b:, 'deft_fields_drawn', -1) != highlight
      call s:draw_fields(state.info, highlight ? state.fields : [])
      let b:deft_fields_drawn = highlight
    endif
    let hints = copy(state.hints)
    if !empty(state.info) && mode() !~# "^[vV\<C-v>sS\<C-s>]"
      let ctor = deft#analyze#ctor_hint(state.info, s:cursor_offset(state.info))
      if !empty(ctor)
        call add(hints, ctor)
      endif
    endif
    call filter(hints, {_, hint -> s:option(s:kinds[hint[0]][0])})
    if !exists('b:deft_hints_drawn') || b:deft_hints_drawn != hints
      call s:draw_hints(hints)
      let b:deft_hints_drawn = hints
    endif
  catch
    " Such as a form that is nested too deep.  Nothing is drawn until the
    " text changes; it is said once, not at every change.
    let failed = get(get(b:, 'deft_state', {}), 'failed', 0)
    call s:clear_fields()
    call s:clear_hints()
    unlet! b:deft_fields_drawn b:deft_hints_drawn
    let b:deft_state = {'tick': b:changedtick, 'generation': s:generation, 'info': {}, 'fields': [], 'hints': [],
          \ 'failed': 1}
    if !failed
      echohl WarningMsg | echomsg 'deft: ' . v:exception | echohl None
    endif
  endtry
endfunction

function! s:on_timer(timer) abort
  let s:timer = -1
  call deft#update()
endfunction

" Update once nothing has happened for g:deft_delay milliseconds; after a
" change of the text, for twice as long as the last analysis took, when
" that is longer: a long file is not read again between two keys.
function! deft#schedule() abort
  if s:timer != -1
    call timer_stop(s:timer)
  endif
  let delay = get(g:, 'deft_delay', 50)
  if get(get(b:, 'deft_state', {}), 'tick', -1) != b:changedtick
    let delay = max([delay, 2 * get(b:, 'deft_cost', 0)])
  endif
  let s:timer = timer_start(delay, function('s:on_timer'))
endfunction

" Look at the options and at the other files of the project again, and
" redraw.
function! deft#refresh() abort
  call deft#analyze#reset()
  let s:generation += 1
  unlet! b:deft_state
  call deft#update()
endfunction

" Turn the display on for the current buffer.
function! deft#attach() abort
  if get(b:, 'deft_attached', 0)
    return
  endif
  call deft#highlights()
  let b:deft_attached = 1
  augroup deft_buffer
    autocmd! * <buffer>
    " ModeChanged: there is no constructor hint while text is selected
    autocmd TextChanged,TextChangedI,TextChangedP,CursorMoved,CursorMovedI,ModeChanged,BufEnter <buffer>
          \ call deft#schedule()
    autocmd BufWritePost <buffer> call deft#refresh()
  augroup END
  call deft#update()
endfunction

" Turn the display off for the current buffer.
function! deft#detach() abort
  if !get(b:, 'deft_attached', 0)
    return
  endif
  autocmd! deft_buffer * <buffer>
  call s:clear_fields()
  call s:clear_hints()
  unlet! b:deft_attached b:deft_state b:deft_fields_drawn b:deft_hints_drawn b:deft_cost
endfunction

let &cpo = s:save_cpo
unlet s:save_cpo
