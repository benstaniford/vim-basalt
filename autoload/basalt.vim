" autoload/basalt.vim
" SPDX-License-Identifier: GPL-3.0-or-later
" SPDX-CopyrightText: 2024 Gerhard Gappmeier <gappy1502@gmx.net>
" SPDX-CopyrightTdxt: Copyright (C) 2023 GitHub, Inc. - All Rights Reserved
" This file started as a copy of copilot.vim but was rewritten entirely,
" because of the different concept of talking with a local LLM instead of MS
" copilot. Still it can contain tiny fragments of the original code.
scriptencoding utf-8

" numeric timer Id
let s:timer_id = -1
" a running REST API job
let s:job = v:null
" current suggestions
let s:suggestion = ''
let s:suggestions = []
let s:suggestion_index = 0
let s:suggestion_bufnr = -1
let s:suggestion_lnum = 0
let s:suggestion_col = 0
let s:suggestion_changedtick = -1
" text property id for ghost text
let s:prop_id = -1
" last error shown, and the popup for errors and status messages
let s:last_error = ''
let s:popup = 0
" suppress internally trigger reschedules due to inserts
" only when the user types text we want a reschedule
let s:ignore_schedule = 0
let s:vim_minimum_version = '9.0.0185'
let s:has_vim_ghost_text = has('patch-' .. s:vim_minimum_version) && has('textprop')

let s:hlgroup = 'BasaltSuggestion'

if s:has_vim_ghost_text
    if empty(prop_type_get(s:hlgroup))
        call prop_type_add(s:hlgroup, {'highlight': s:hlgroup})
    endif
else
    echom "warning: Vim " .. s:vim_minimum_version
          \ .. " or newer is required to support ghost text (textprop)"
endif

function! basalt#TriggerCompletion()
    call basalt#logger#Debug("TriggerCompletion...")
    " get current buffer type
    if &buftype=='prompt'
        call basalt#logger#Debug("Ignoring prompt buffer")
        return
    endif
    call basalt#Clear()
    " directly call GetSuggestion without timer
    call basalt#GetSuggestion(0)
endfunction

function! basalt#Schedule()
    if !basalt#IsEnabled()
        return
    endif
    if s:ignore_schedule
        call basalt#logger#Debug("Ignore schedule")
        let s:ignore_schedule = 0
        return
    endif
    " get current buffer type
    if &buftype=='prompt'
        call basalt#logger#Debug("Ignoring prompt buffer")
        return
    endif
    call basalt#Clear()
    call basalt#logger#Debug("Scheduling debounce timer...")
    let s:timer_id = timer_start(g:basalt_debounce_time, 'basalt#GetSuggestion')
endfunction

" Text around the cursor, limited to g:basalt_context_lines on each side.
function! s:Context() abort
    let l:line = getline('.')
    let l:lnum = line('.')
    let l:before = getline(max([1, l:lnum - g:basalt_context_lines]), l:lnum - 1)
    let l:after = getline(l:lnum + 1, l:lnum + g:basalt_context_lines)
    return {
        \ 'prefix': join(l:before + [strpart(l:line, 0, col('.') - 1)], "\n"),
        \ 'suffix': join([strpart(l:line, col('.') - 1)] + l:after, "\n"),
        \ 'lang': &filetype,
        \ 'filename': expand('%:t')
        \ }
endfunction

" Whether the cursor is still where the current request was made.
function! s:IsCurrent() abort
    return bufnr('%') == s:suggestion_bufnr && line('.') == s:suggestion_lnum
        \ && col('.') == s:suggestion_col && b:changedtick == s:suggestion_changedtick
        \ && mode() =~# '^[iR]'
endfunction

" Handle one line of JSON from complete.py.
function! s:HandleCompletion(channel, line) abort
    if s:job is v:null || ch_getjob(a:channel) != s:job
        return " from a request that was replaced or dismissed
    endif
    call basalt#logger#Debug("Received: " .. a:line)
    try
        let l:reply = json_decode(a:line)
    catch
        call basalt#logger#Error("Bad output from complete.py: " .. a:line)
        return
    endtry
    if has_key(l:reply, 'status')
        call s:Notify(l:reply.status, 'MoreMsg', 0)
        return
    endif
    if has_key(l:reply, 'error')
        call s:ReportError(l:reply.error)
        return
    endif
    let s:last_error = ''
    call popup_close(s:popup)
    if empty(l:reply.candidates) || !s:IsCurrent()
        return
    endif
    let s:suggestions = l:reply.candidates
    let s:suggestion_index = 0
    call basalt#UpdatePreview(s:suggestions[0])
endfunction

" Show a message in the bottom right corner. In insert mode a message on the
" command line is overwritten by "-- INSERT --" at once.
function! s:Notify(message, highlight, time) abort
    call popup_close(s:popup)
    let l:options = {'line': &lines - 1, 'col': &columns, 'pos': 'botright', 'highlight': a:highlight,
        \ 'padding': [0, 1, 0, 1], 'maxwidth': &columns - 4}
    if a:time > 0
        let l:options.time = a:time
    endif
    let s:popup = popup_create(a:message, l:options)
endfunction

" Completion runs on every pause in typing, so a server that is down would
" repeat the same error endlessly. Show each error once until it changes.
function! s:ReportError(message) abort
    call basalt#logger#Error(a:message)
    if a:message ==# s:last_error
        return
    endif
    let s:last_error = a:message
    echom 'vim-basalt: ' .. a:message
    call s:Notify(a:message, 'ErrorMsg', 5000)
endfunction

function! s:HandleStderr(channel, line) abort
    if s:job isnot v:null && ch_getjob(a:channel) == s:job
        call s:ReportError(a:line)
    endif
endfunction

function! s:HandleClose(channel) abort
    if s:job isnot v:null && ch_getjob(a:channel) == s:job
        let s:job = v:null
    endif
endfunction

function! basalt#GetSuggestion(timer) abort
    let s:timer_id = -1
    let l:context = s:Context()
    if l:context.prefix .. l:context.suffix !~# '\S'
        return
    endif

    let s:suggestion_bufnr = bufnr('%')
    let s:suggestion_lnum = line('.')
    let s:suggestion_col = col('.')
    let s:suggestion_changedtick = b:changedtick

    let l:command = basalt#Command('complete.py', g:basalt_model) + [
        \ '-o', json_encode(g:basalt_model_options),
        \ '-n', string(g:basalt_completion_candidates),
        \ '-r', g:basalt_reasoning_effort,
        \ '-t', string(g:basalt_timeout)
        \ ]
    call s:KillJob()
    call basalt#logger#Debug("command=" .. string(l:command))
    " Close rather than exit ends the request: output can follow the exit.
    let s:job = job_start(l:command, {
        \ 'out_cb': function('s:HandleCompletion'),
        \ 'err_cb': function('s:HandleStderr'),
        \ 'close_cb': function('s:HandleClose')
        \ })
    if job_status(s:job) ==# 'fail'
        let s:job = v:null
        call s:ReportError('cannot run ' .. l:command[0])
        return
    endif
    let l:channel = job_getchannel(s:job)
    call ch_sendraw(l:channel, json_encode(l:context))
    call ch_close_in(l:channel)
endfunction

" Command line shared by the Python scripts.
function! basalt#Command(script, model) abort
    let l:command = [g:basalt_python_interpreter, g:basalt_plugin_dir .. '/python/' .. a:script,
        \ '-u', g:basalt_host, '-m', a:model,
        \ '-l', string(basalt#logger#PythonLogLevel(g:basalt_debug))]
    if !empty(g:basalt_credentialname)
        let l:command += ['-k', g:basalt_credentialname]
    endif
    return l:command
endfunction

function! basalt#UpdatePreview(suggestion)
    call basalt#logger#Debug("UpdatePreview: suggestion='" .. json_encode(a:suggestion) .. "'")
    if !empty(a:suggestion)
        let s:suggestion = a:suggestion
        let text = split(s:suggestion, "\r\n\\=\\|\n", 1)
        if empty(text[-1])
            call remove(text, -1)
        endif
        if empty(text) || !s:has_vim_ghost_text
            return basalt#ClearPreview()
        endif
        call basalt#ClearPreview()
        call prop_add(line('.'), col('.'), {'type': s:hlgroup, 'text': text[0]})
        for line in text[1:]
            call prop_add(line('.'), 0,
                  \ {'type': s:hlgroup, 'text_align': 'below', 'text': line})
        endfor
    else
        call basalt#ClearPreview()
    endif
endfunction

function! basalt#ClearPreview()
    call basalt#logger#Debug("ClearPreview")
    if s:has_vim_ghost_text
        call prop_remove({'type': s:hlgroup, 'all': v:true})
    endif
endfunction

function! s:KillJob() abort
    if s:job isnot v:null
        let l:job = s:job
        let s:job = v:null
        call job_stop(l:job, 'kill')
        call popup_close(s:popup)
    endif
endfunction

function! s:KillTimer()
    try
        if s:timer_id != -1
            call basalt#logger#Debug("Killing existing timer.")
            call timer_stop(s:timer_id)
            let s:timer_id = -1
        endif
    catch
        call basalt#logger#Error("KillTimer failed")
    endtry
endfunction

function! basalt#Clear() abort
    call basalt#logger#Debug("Clear")
    call s:KillTimer()
    call s:KillJob()
    call basalt#ClearPreview()
    let s:suggestion = ''
    let s:suggestions = []
endfunction

function! basalt#CycleCompletion(direction) abort
    if len(s:suggestions) < 2
        return
    endif
    if !s:IsCurrent()
        call basalt#Clear()
        return
    endif
    let s:suggestion_index = (s:suggestion_index + a:direction) % len(s:suggestions)
    if s:suggestion_index < 0
        let s:suggestion_index += len(s:suggestions)
    endif
    let s:suggestion = substitute(s:suggestions[s:suggestion_index], "\r\n", "\n", "g")
    call basalt#UpdatePreview(s:suggestion)
    echo printf('Completion %d/%d', s:suggestion_index + 1, len(s:suggestions))
endfunction

function! basalt#Dismiss() abort
    call basalt#logger#Debug("Dismiss")
    call basalt#Clear()
endfunction

function! basalt#InsertStringWithNewlines(text, morelines)
    " Split the string into lines
    let l:lines = split(a:text, "\n", 1)

    " Insert first line at cursor position
    " get current line
    let l:line = getline('.')
    " split line at current column
    let l:current_col = col('.')
    let l:before_cursor = strpart(l:line, 0, l:current_col - 1)
    let l:after_cursor = strpart(l:line, l:current_col - 1)
    " build new line
    let l:new_line = l:before_cursor .. l:lines[0]
    call setline('.', l:new_line)
    let l:new_cursor_col = strlen(l:before_cursor) + strlen(l:lines[0])

    " Get the current line number and cursor position
    let l:current_line = line('.')
    let l:start_line = line('.')

    " Get the current indentation level
    let l:indent = indent(line('.'))
    let l:indent = 0 " don't add indent, it's included in AI suggestion already
"    echom "indent=" .. indent('.')

    " Append each line of the multi-line string
    for l:line in l:lines[1:]
        let l:indented_line = repeat(' ', l:indent) . l:line
        call append(l:current_line, l:indented_line)
        let l:new_cursor_col = strlen(l:indented_line)
        let l:current_line += 1
    endfor
    " append after_cursor text at the end of last inserted line
    if (l:after_cursor != "")
        let l:line = getline(l:current_line) . l:after_cursor
        call setline(l:current_line, l:line)
    endif

    if (a:morelines == 1)
        call append(l:current_line, "")
        " set cursor to next line
        call cursor(l:current_line + 1, 0)
    else
        " set cursor to end of last inserted line
        call cursor(l:current_line, l:new_cursor_col + 1)
    endif
endfunction

function! basalt#InsertSuggestion()
    call basalt#logger#Debug("InsertSuggestion")
    if !empty(s:suggestion)
        call basalt#InsertStringWithNewlines(s:suggestion, 0)

        " all was inserted so we can clear the current suggestion
        call basalt#ClearPreview()
        let s:suggestion = ''
        let s:suggestions = []
        call basalt#logger#Debug("clear suggestion")
        " Empty string to indicate we inserted an AI suggestion
        return ''
    endif
    " Request original <tab> mapping or literal tab
    return '\t'
endfunction

function! basalt#InsertNextLine()
    call basalt#logger#Debug("> InsertNextLine")
    if empty(s:suggestion)
        call basalt#logger#Debug("< InsertNextLine: suggestion empty")
        return
    endif

    call basalt#logger#Debug("current suggestion=" .. json_encode(s:suggestion))

    " matchstr({expr}, {pat} [, {start} [, {count}]]): returns matched string
    " substitute({string}, {pat}, {sub}, {flags}): return new string or '' on error
    let l:text = matchstr(s:suggestion, "\n*\\%([^\n]\\+\\)") " get line until \n
    let l:firstline = substitute(l:text, "\n*$", '', '') " remove trailing newline
    let s:suggestion = strpart(s:suggestion, strlen(l:text) + 1) " remove line from suggestion
    call basalt#logger#Debug("firstline=" .. json_encode(l:firstline))
    call basalt#logger#Debug("new suggestion=" .. json_encode(s:suggestion))

    " check if remaining suggestion contains more non-white space characters
    if (matchstr(s:suggestion, '\S') == "")
        let s:suggestion = ''
        let morelines=0
    else
        let morelines=1
    endif

    let s:ignore_schedule = 1
    call basalt#InsertStringWithNewlines(l:firstline, morelines)

    " update preview with remain suggestion
    call basalt#UpdatePreview(s:suggestion)
    call basalt#logger#Debug("< InsertNextLine")
endfunction

function! basalt#InsertNextWord()
    call basalt#logger#Debug("> InsertNextWord")
    if empty(s:suggestion)
        call basalt#logger#Debug("< InsertNextWord: suggestion empty")
        return
    endif

    call basalt#logger#Debug("current suggestion=" .. json_encode(s:suggestion))

    " matchstr({expr}, {pat} [, {start} [, {count}]]): returns matched string
    " substitute({string}, {pat}, {sub}, {flags}): return new string or '' on error
    let l:text = matchstr(s:suggestion, '\%(\S\+\s*\)') " get first word with trailing spaces
    let l:firstword = substitute(l:text, "\n*$", '', '') " remove trailing newlines
    let s:suggestion = strpart(s:suggestion, strlen(l:text)) " remove word from suggestion
    call basalt#logger#Debug("firstword=" .. json_encode(l:firstword))
    call basalt#logger#Debug("new suggestion=" .. json_encode(s:suggestion))

    let s:ignore_schedule = 1
    call basalt#InsertStringWithNewlines(l:firstword, 0)

    " update preview with remain suggestion
    call basalt#UpdatePreview(s:suggestion)
    call basalt#logger#Debug("< InsertNextWord")
endfunction

function basalt#IsEnabled() abort
    " Check if the global setting is enabled
    if exists('g:basalt_enabled') && g:basalt_enabled == 0
        return 0
    endif

    " Check if the buffer-local variable is set and disables completion
    if exists('b:basalt_enabled') && b:basalt_enabled == 0
        return 0
    endif

    " Denylist check: disables even if allowlist allows it
    if exists('g:basalt_completion_denylist_filetype')
                \ && len(g:basalt_completion_denylist_filetype) > 0
                \ && index(g:basalt_completion_denylist_filetype, &filetype) >= 0
        " file is in deny list -> disabled
        return 0
    endif

    " Allowlist check: enable only if in allowlist
    if exists('g:basalt_completion_allowlist_filetype')
                \ && len(g:basalt_completion_allowlist_filetype) > 0
                \ && index(g:basalt_completion_allowlist_filetype, &filetype) < 0
        " allow list exists, but file is not listed -> disable
        return 0
    endif

    " Enabled by default if not disabled by any other logic
    return 1
endfunction

" Enables the plugin. If it is already enabled, does nothing.
function basalt#Enable() abort
    if !exists('g:basalt_enabled') || g:basalt_enabled != 1
        let g:basalt_enabled = 1
        echo "Vim-Basalt is enabled."
    endif
endfunction

" Disables the plugin. If it is already disabled, does nothing.
function basalt#Disable() abort
    if exists('g:basalt_enabled') && g:basalt_enabled == 1
        let g:basalt_enabled = 0
        echo "Vim-Basalt is disabled."
    endif
endfunction

" Toggle the enabled state of the plugin.
function basalt#Toggle() abort
    if basalt#IsEnabled()
        call basalt#Disable()
    else
        call basalt#Enable()
    endif
endfunction

" Show the state of the server.
function! basalt#Status() abort
    let l:command = basalt#Command('list_models.py', g:basalt_model) + ['--status']
    echo system(join(map(l:command, 'shellescape(v:val)')))
endfunction

let s:commands = {
    \ 'setup': function('basalt#setup#Setup'),
    \ 'config': {-> execute('edit ' .. fnameescape(basalt#setup#ConfigFile()), '')},
    \ 'status': function('basalt#Status'),
    \ 'enable': function('basalt#Enable'),
    \ 'disable': function('basalt#Disable'),
    \ 'toggle': function('basalt#Toggle')
    \ }

function! basalt#RunCommand(command) abort
    if has_key(s:commands, a:command)
        call s:commands[a:command]()
    else
        echo 'Usage: Basalt <' .. join(sort(keys(s:commands)), '|') .. '>'
    endif
endfunction

" Define the available commands for completion
function! basalt#CommandComplete(ArgLead, CmdLine, CursorPos)
    return filter(sort(keys(s:commands)), 'stridx(v:val, a:ArgLead) == 0')
endfunction
