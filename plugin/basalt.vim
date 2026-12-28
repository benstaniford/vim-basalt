" plugin/basalt.vim
" SPDX-License-Identifier: GPL-3.0-or-later
" SPDX-CopyrightText: 2024 Gerhard Gappmeier <gappy1502@gmx.net>
if exists('g:loaded_basalt')
    finish
endif
let g:loaded_basalt = 1

if v:version < 800 || !exists('##InsertLeavePre')
    let g:basalt_enabled = 0
    echom "warning: your Vim version is too old. Vim-basalt is disabled."
    finish
endif

if has('nvim')
    let g:basalt_enabled = 0
    echom "warning: This plugin does not support NeoVim. Vim-basalt is disabled."
    finish
endif

if !has('python3')
    let g:basalt_enabled = 0
    echom "warning: Vim-basalt needs a Vim with +python3 and is disabled."
    finish
endif

" Default settings
if !exists('g:basalt_enabled')
    let g:basalt_enabled = 1
endif
if !exists('g:basalt_python_interpreter')
    let g:basalt_python_interpreter = has('win32') ? 'python' : 'python3'
endif
if !exists('g:basalt_no_maps')
    let g:basalt_no_maps = 0
endif
" Load the config file before setting defaults, as some build on each other.
let g:basalt_plugin_dir = expand('<sfile>:p:h:h')
if !exists('g:basalt_credentialname')
    " Entry in the UNIX password manager holding the API key, if the server
    " wants one. $BASALT_API_KEY takes precedence.
    let g:basalt_credentialname = ''
endif
if filereadable(basalt#setup#ConfigFile())
    execute 'source' fnameescape(basalt#setup#ConfigFile())
endif

" Whether the user configured the plugin, in which case the wizard is skipped
let g:basalt_configured = exists('g:basalt_host')
if !exists('g:basalt_host')
    let g:basalt_host = 'http://localhost:8080'
endif
if !exists('g:basalt_timeout')
    " Seconds to wait for a reply. Loading an unloaded model takes a while.
    let g:basalt_timeout = 120
endif
" Tab completion specific settings
if !exists('g:basalt_debounce_time')
    let g:basalt_debounce_time = 300
endif
if !exists('g:basalt_completion_allowlist_filetype')
  let g:basalt_completion_allowlist_filetype = []
endif
if !exists('g:basalt_completion_denylist_filetype')
  let g:basalt_completion_denylist_filetype = []
endif
if !exists('g:basalt_context_lines')
    let g:basalt_context_lines = 60
endif
if !exists('g:basalt_model')
    " default code completion model
    let g:basalt_model = 'qwen4'
endif
if !exists('g:basalt_model_options')
    " default model options for code completion
    " Predict less -> faster response time
    let g:basalt_model_options = {
                \ 'temperature': 0,
                \ 'max_tokens': 128
                \ }
endif
if !exists('g:basalt_reasoning_effort')
    let g:basalt_reasoning_effort = 'none'
endif
if !exists('g:basalt_completion_candidates')
    " Number of alternatives requested for each completion.
    let g:basalt_completion_candidates = 1
endif
" Chat specific settings
if !exists('g:basalt_chat_model')
    " The server holds one model at a time, so using the same one
    " everywhere avoids slow swaps.
    let g:basalt_chat_model = g:basalt_model
endif
if !exists('g:basalt_chat_systemprompt')
    " empty means no system prompt, we use th built-in one
    let g:basalt_chat_systemprompt = ''
endif
if !exists('g:basalt_chat_options')
    " default model options for chats
    " we need more prediction for larger tasks
    let g:basalt_chat_options = {
                \ 'temperature': 0.2,
                \ 'top_p': 0.95
                \ }
endif
if !exists('g:basalt_chat_reasoning_effort')
    " empty means the model's own default, 'none' turns thinking off
    let g:basalt_chat_reasoning_effort = ''
endif
" Code edit specific settings
if !exists('g:basalt_edit_model')
    " default edit model
    let g:basalt_edit_model = g:basalt_model
endif
if !exists('g:basalt_edit_options')
    " default model options for code editing tasks
    " we need more prediction for larger tasks
    let g:basalt_edit_options = {
                \ 'temperature': 0,
                \ 'top_p': 0.95,
                \ 'max_tokens': 16384
                \ }
endif
if !exists('g:basalt_edit_reasoning_effort')
    let g:basalt_edit_reasoning_effort = ''
endif
if !exists('g:basalt_edit_instructions')
    let g:basalt_edit_instructions = ''
endif
if !exists('g:basalt_use_agents_md_file')
    let g:basalt_use_agents_md_file = v:true
endif
if !exists('g:basalt_use_claude_md_file')
    let g:basalt_use_claude_md_file = v:true
endif
if !exists('g:basalt_show_llm_request')
    let g:basalt_show_llm_request = v:false
endif
if !exists('g:basalt_edit_max_operations')
    let g:basalt_edit_max_operations = 64
endif
if !exists('g:basalt_edit_mode')
    let g:basalt_edit_mode = 'build'
endif

if !exists('g:basalt_extract_max_size')
    let g:basalt_extract_max_size = 100 * 1024 * 1024
endif
if !exists('g:basalt_quickfix_checkers')
    let g:basalt_quickfix_checkers = {
                \ 'python': {'command': ['ruff', 'check', '{path}'], 'errorformat': '%f:%l:%c: %m'},
                \ }
endif
if !exists('g:basalt_stop_on_error')
    let g:basalt_stop_on_error = v:false
endif
if !exists('g:basalt_bwrap_enabled')
    let g:basalt_bwrap_enabled = has('unix') && executable('bwrap')
endif
if !exists('g:basalt_bwrap_command')
    let g:basalt_bwrap_command = 'bwrap'
endif
if !exists('g:basalt_bwrap_network')
    let g:basalt_bwrap_network = v:false
endif
if !exists('g:basalt_bwrap_confirm')
    let g:basalt_bwrap_confirm = v:true
endif
if !exists('g:basalt_bwrap_execute_allow_project_write')
    let g:basalt_bwrap_execute_allow_project_write = v:false
endif
if !exists('g:basalt_split_vertically')
    let g:basalt_split_vertically = 1
endif

" Defines the color scheme for basalt suggestions
function! s:ColorScheme() abort
    if &t_Co == 256
        hi def BasaltSuggestion guifg=#808080 ctermfg=244
    else
        hi def BasaltSuggestion guifg=#808080 ctermfg=12
    endif
    hi def BasaltThinking term=italic cterm=italic gui=italic ctermfg=Gray guifg=#808080
    hi def BasaltEditSpinner ctermfg=4 guifg=#5fafff
    hi def BasaltEditCheckmark ctermfg=2 guifg=#5fd787
    hi def BasaltEditCross ctermfg=1 guifg=#ff5f5f
    hi def BasaltPlanPrompt ctermfg=33 guifg=#5fafff
    hi def BasaltBuildPrompt ctermfg=166 guifg=#ff8c00

endfunction

function! s:HandleTabCompletion() abort
    if &buftype == 'prompt'
        " ignore tab in chat buffer
        return "\<Tab>"
    endif
    let suggestion = basalt#InsertSuggestion()
    if suggestion != '\t'
        " AI suggestion was inserted
        return ''
    endif

    " fallback to default tab completion if no suggestion was inserted
    if exists('g:basalt_original_tab_mapping') && !empty(g:basalt_original_tab_mapping)
        call basalt#logger#Info("Forward <tab> to original mapping: ". string(g:basalt_original_tab_mapping))
        if g:basalt_original_tab_mapping.rhs =~# '^<Plug>'
            call basalt#logger#Info("<tab> feedkeys")
            call feedkeys("\<Plug>" .. matchstr(g:basalt_original_tab_mapping.rhs, '^<Plug>\zs.*'), 'm')
            return ''
        endif
        " If no completion and there is an original <Tab> mapping, execute it
        if g:basalt_original_tab_mapping.expr
            " rhs is an expression
            call basalt#logger#Info("<tab> expression")
            return "\<C-R>=" .. g:basalt_original_tab_mapping.rhs .. "\<CR>"
        else
            " rhs is a string
            call basalt#logger#Info("<tab> string")
            let tab_fallback = substitute(json_encode(g:basalt_original_tab_mapping.rhs), '<', '\\<', 'g')
            return eval(tab_fallback)
        endif
    else
        " Default to a literal tab if there's no original mapping
        call basalt#logger#Info("<tab> literal")
        return "\<Tab>"
    endif
endfunction

" Map <Tab> to insert suggestion
function! s:MapTab() abort
    " Create plugs
    inoremap <Plug>(basalt-trigger-completion) <Cmd>call basalt#TriggerCompletion()<CR>
    inoremap <Plug>(basalt-dismiss)        <Cmd>call basalt#Dismiss()<CR>
    inoremap <Plug>(basalt-tab-completion) <C-R>=<SID>HandleTabCompletion()<CR>
    inoremap <Plug>(basalt-insert-line)    <Cmd>call basalt#InsertNextLine()<CR>
    inoremap <Plug>(basalt-insert-word)    <Cmd>call basalt#InsertNextWord()<CR>
    inoremap <Plug>(basalt-next-completion) <Cmd>call basalt#CycleCompletion(1)<CR>
    inoremap <Plug>(basalt-previous-completion) <Cmd>call basalt#CycleCompletion(-1)<CR>
    vnoremap <Plug>(basalt-review)         :call basalt#review#Review()<CR>
    nnoremap <Plug>(basalt-toggle)         <Cmd>call basalt#Toggle()<CR>
    nnoremap <Plug>(basalt-edit)           :call basalt#edit#EditPrompt()<CR>
    vnoremap <Plug>(basalt-edit)           :call basalt#edit#EditPrompt()<CR>

    if !exists('g:basalt_no_tab_map')
        " Save the existing <Tab> mapping in insert mode
        if !exists('g:basalt_original_tab_mapping') || empty(g:basalt_original_tab_mapping)
            call basalt#logger#Info("Mapping <tab> to vim-basalt")
            let g:basalt_original_tab_mapping = maparg('<Tab>', 'i', 0, 1)
            call basalt#logger#Info("Original Mapping: " .. string(g:basalt_original_tab_mapping))
        else
            call basalt#logger#Info("Not mapping <tab> to vim-basalt, because mapping already exists")
        endif

        " Always map tab key, unless the user insists on not using <tab> for AI completion.
        " The plugin has a fallback to the original <tab> mapping if no AI
        " completion is available.
        imap <silent> <Tab> <Plug>(basalt-tab-completion)
    endif
endfunction

function! s:Init() abort
    call basalt#setup#Init()
    call s:MapTab()
    if g:basalt_debounce_time > 0
        augroup basalt_schedule
            autocmd!
            autocmd CursorMovedI  * if &buftype != 'prompt' | call basalt#Schedule() | endif
            autocmd InsertLeave   * if &buftype != 'prompt' | call basalt#Dismiss() | endif
        augroup END
    endif
endfunction

" Create autocommand group
augroup basalt
    autocmd!
    autocmd BufDelete             * call basalt#review#BufDelete(expand("<abuf>"))
    autocmd ColorScheme * call s:ColorScheme()
augroup END

" Set omnifunc for the current file type
augroup BasaltCompletion
    autocmd!
    autocmd FileType vim.basalt setlocal omnifunc=basalt#config#OmniComplete
    autocmd FileType vim.basalt call basalt#config#SetupHelp()
    autocmd FileType vim.basalt let b:basalt_enabled=0
    " trigger completion when : is pressed
    autocmd FileType vim.basalt inoremap <silent> <buffer> : :<C-X><C-O>
    autocmd FileType vim.basalt inoremap <silent> <buffer> <expr> ' basalt#config#TriggerModelCompletion()
augroup END

call s:ColorScheme()

" Define a command to start the chat session
command! -range=% BasaltReview <line1>,<line2>call basalt#review#Review()
command! -range=% BasaltSpellCheck <line1>,<line2>call basalt#review#SpellCheck()
command! -nargs=1 -range=% BasaltTask <line1>,<line2>call basalt#review#Task(<f-args>)
command! -nargs=? -range BasaltEdit call basalt#edit#EditCommand(<q-args>, <line1>, <line2>, <range>)
command! -range=% BasaltExplain <line1>,<line2>call basalt#edit#ExplainCode(<line1>, <line2>)
command! BasaltQuickFix call basalt#edit#QuickFix()
command! BasaltInitAgents call basalt#edit#InitAgents()
command! BasaltChat call basalt#review#Chat()
command! BasaltTodo call basalt#todo#Show()
command! -nargs=1 -complete=customlist,basalt#CommandComplete Basalt call basalt#RunCommand(<f-args>)

function! s:PluginInit() abort
    if g:basalt_no_maps != 1
        " Setup default mappings
        if empty(mapcheck('<C-]>', 'i'))
            imap <C-]> <Plug>(basalt-dismiss)
        endif
        if empty(mapcheck('<M-Right>', 'i'))
            imap <M-Right> <Plug>(basalt-insert-line)
        endif
        if empty(mapcheck('<M-C-Right>', 'i'))
            imap <M-C-Right> <Plug>(basalt-insert-word)
        endif
        if empty(mapcheck('<M-Down>', 'i'))
            imap <M-Down> <Plug>(basalt-next-completion)
        endif
        if empty(mapcheck('<M-Up>', 'i'))
            imap <M-Up> <Plug>(basalt-previous-completion)
        endif
        if empty(mapcheck('<leader>r', 'v'))
            vmap <leader>r <Plug>(basalt-review)
        endif
        if empty(mapcheck('<leader>e', 'n'))
            nmap <leader>e <Plug>(basalt-edit)
        endif
        if empty(mapcheck('<leader>e', 'v'))
            vmap <leader>e <Plug>(basalt-edit)
        endif
    endif
endfunction

call s:PluginInit()

" With :packadd the plugin can load after VimEnter has passed.
if v:vim_did_enter
    call s:Init()
else
    autocmd basalt VimEnter * ++once call s:Init()
endif
