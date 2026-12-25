" deft.vim - field highlighting and hints for the deft Clojure library
" https://github.com/sstraust/deft
"
" See doc/deft.txt.  Options (1 or 0, default 1; b: overrides g:):
"   g:deft_highlight_fields       highlight the fields deft binds
"   g:deft_show_fields            list the fields under a defnt
"   g:deft_show_constructor_args  list the arguments in a (>Type ...) call
"   g:deft_show_missing_methods   list the protocol methods a deft lacks
"   g:deft_delay                  milliseconds before the display follows
"                                 an edit or a move (default 50)
"   g:deft_max_lines              longer buffers are left alone (default
"                                 5000; 0 for no limit)

if exists('g:loaded_deft') || &compatible
  finish
endif
let g:loaded_deft = 1

" The hints are lines of virtual text below a line: in an editor without
" them the plugin does nothing.
if !(has('nvim') ? has('nvim-0.10') : v:version >= 901 && has('textprop') && has('timers'))
  finish
endif

command! -bar DeftRefresh call deft#refresh()
command! -bar DeftEnable call deft#attach()
command! -bar DeftDisable call deft#detach()

augroup deft
  autocmd!
  autocmd FileType clojure call deft#attach()
  autocmd ColorScheme * call deft#highlights()
augroup END

" The buffer the plugin was loaded in, when it is loaded late.
if &filetype ==# 'clojure'
  call deft#attach()
endif
