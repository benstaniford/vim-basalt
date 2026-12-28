" SPDX-License-Identifier: GPL-3.0-or-later
" SPDX-CopyrightText: 2024 Gerhard Gappmeier <gappy1502@gmx.net>
let s:job = v:null
let s:buf = -1
let s:basalt_bufname = 'Basalt Chat'
let s:response_line = -1
let s:response_started = v:false

if !exists('g:basalt_review_logfile')
    let g:basalt_review_logfile = tempname() .. '-basalt-review.log'
endif

func! basalt#review#KillChatBot()
    call basalt#logger#Debug("KillChatBot")

    " Interrupt the current request but keep the chat process alive.
    if exists("s:job") && type(s:job) == v:t_job
        call job_stop(s:job, 'int')
    else
        call basalt#logger#Debug("No job to kill")
    endif
endfunc

function! s:StopChatBot() abort
    if exists("s:job") && type(s:job) == v:t_job
        call job_stop(s:job, 'term')
    endif
endfunction

func! s:BufReallyDelete(buf)
    call basalt#logger#Debug("BufReallyDelete " .. a:buf)
    execute "bwipeout! " .. a:buf
endfunc

func! basalt#review#BufDelete(buf)
    call basalt#logger#Debug("BufDelete")
    if a:buf == s:buf
        call basalt#logger#Debug("Deleting buffer " .. a:buf)
        " The buffer was closed by :quit or :q!
        call s:StopChatBot()
        " Undo 'buftype=prompt' and make buffer deletable
        if bufexists(s:buf)
            setlocal buftype=
            setlocal modifiable
        endif
        " We cannot wipe the buffer while being used in autocmd
        call timer_start(10, {-> s:BufReallyDelete(a:buf)})
    endif
endfunc

" Function to find the window containing the buffer
function! s:FindBufferWindow(bufnr)
    for i in range(1, winnr('$'))
        if bufnr(winbufnr(i)) == a:bufnr
            return i
        endif
    endfor
    return -1
endfunction

" chat.py reads one JSON string per message, so the text can hold anything.
function! s:Send(text) abort
    call ch_sendraw(s:job, json_encode(a:text) .. "\n")
endfunction

function! s:StartChat(lines) abort
    let s:response_line = -1
    let s:response_started = v:false

    " Function handling a line of text that has been typed.
    func! s:TextEntered(text)
        call basalt#logger#Debug("TextEntered: " .. a:text)
        if a:text == ''
            " don't send empty messages
            return
        endif
        " Send the text to a shell with Enter appended.
        call s:Send(a:text)
        let s:response_line = -1
        let s:response_started = v:false
    endfunc

    " Function handling output from the shell without changing the active view.
    func! s:GotOutput(channel, msg)
        call basalt#logger#Debug("GotOutput: " .. a:msg)

        if !bufexists(s:buf) || !bufloaded(s:buf)
            return
        endif

        " Decode model line breaks; actual newlines frame channel messages.
        let l:msg = substitute(a:msg, '<BASALT_NL>', "\n", 'g')
        let l:lines = split(l:msg, "\n", 1)
        let l:normalized_lines = []
        for l:line in l:lines
            if l:line =~# '^#\(StartThinking\|EndThinking\)'
                call add(l:normalized_lines, matchstr(l:line, '^#\(StartThinking\|EndThinking\)'))
                let l:remainder = substitute(l:line, '^#\(StartThinking\|EndThinking\)', '', '')
                if !empty(l:remainder)
                    call add(l:normalized_lines, l:remainder)
                endif
            else
                call add(l:normalized_lines, l:line)
            endif
        endfor
        let l:lines = l:normalized_lines
        let l:first_line = v:true
        for l:line in l:lines
            let l:idx = stridx(l:line, "<EOT>")
            if l:idx != -1
                call basalt#logger#Debug("idx=" .. l:idx)
                let l:line = strpart(l:line, 0, l:idx)
            endif

            let l:is_thinking_marker = l:line =~# '^#\(StartThinking\|EndThinking\)$'
            if !s:response_started
                if l:line !=# ''
                    " Insert output immediately before the editable prompt line.
                    let l:line_count = getbufinfo(s:buf)[0].linecount
                    call appendbufline(s:buf, l:line_count - 1, l:line)
                    let s:response_line = l:line_count
                    let s:response_started = v:true
                endif
            elseif !l:first_line || s:response_line == -1 || l:is_thinking_marker
                " Each subsequent channel line starts a new output line.
                let l:line_count = getbufinfo(s:buf)[0].linecount
                call appendbufline(s:buf, l:line_count - 1, l:line)
                let s:response_line = l:line_count
            elseif l:line !=# ''
                let l:old_line = getbufline(s:buf, s:response_line)[0]
                call setbufline(s:buf, s:response_line, l:old_line .. l:line)
            endif
            let l:first_line = v:false

            if l:is_thinking_marker
                let s:response_line = -1
            endif

            if l:idx != -1
                let s:response_started = v:false
                let s:response_line = -1
                if bufwinid(s:buf) == win_getid()
                    startinsert
                endif
            endif
        endfor
    endfunc

    func! s:Interrupt(channel) abort
        call basalt#review#KillChatBot()
    endfunc

    " Function handling output from the shell: Add it above the prompt.
    func! s:GotErrors(channel, msg)
        call basalt#logger#Debug("GotErrors: " .. a:msg)

        let l:bufname = 'stderr'
        let l:bufnr = bufnr(l:bufname)
        if (l:bufnr != -1)
            " buffer already exists
            silent execute 'buffer' l:bufnr
        else
            " create new error buffer
            silent execute 'new' l:bufname
        endif

        setlocal buftype=nofile
        setlocal bufhidden=delete

        call append(line("$"), a:msg)
        stopinsert
    endfunc

    " Function handling the shell exits: close the window.
    func! s:JobExit(job, status)
        call basalt#logger#Debug("JobExit: " .. a:status)
        if !bufexists(s:buf)
            let s:buf = -1
            return
        endif
        " Switch to the chat buffer
        let l:chat_win = s:FindBufferWindow(s:buf)
        if l:chat_win == -1
            let s:buf = -1
            return
        endif
        execute l:chat_win .. 'wincmd w'
        " Turn off prompt functionality and make the buffer modifiable
        call prompt_setprompt(s:buf, '')
        setlocal buftype=
        setlocal modifiable
        " output info message
        call append(line("$") - 1, "Chat process terminated with exit code " .. a:status)
        call append(line("$") - 1, "Use ':q' or ':bd' to delete this buffer and run ':BasaltChat' again to create a new session.")
        stopinsert
        let s:buf = -1
        " avoid saving and make :q just work
        setlocal nomodified
    endfunc

    let l:command = basalt#Command('chat.py', g:basalt_chat_model) + [
                \ '-o', json_encode(g:basalt_chat_options),
                \ '-r', g:basalt_chat_reasoning_effort,
                \ '-t', string(g:basalt_timeout),
                \ '-s', g:basalt_chat_systemprompt ]
    call basalt#logger#Debug("command=" .. string(l:command))

    " Redirect job's IO to buffer
    let job_options = {
        \ 'out_cb': function('s:GotOutput'),
        \ 'err_cb': function('s:GotErrors'),
        \ 'exit_cb': function('s:JobExit'),
        \ }

    " Start a shell in the background.
    let s:job = job_start(l:command, l:job_options)

    " Create chat buffer
    let l:bufname = s:basalt_bufname
    if (s:buf != -1)
        " buffer already exists
        let l:chat_win = s:FindBufferWindow(s:buf)
        " switch to existing buffer
        if l:chat_win != -1
            execute l:chat_win  ..  'wincmd w'
        else
            execute 'buffer' s:buf
        endif
        call s:SetupThinkingFolding()
        " send lines
        if a:lines isnot v:null
            call append(line("$") - 1, a:lines)
            let l:prompt = join(a:lines, "\n")
            call basalt#logger#Debug("Sending prompt '" .. l:prompt .. "'...")
            call s:Send(l:prompt)
        endif
        return
    endif

    " Create new chat buffer
    if exists('g:basalt_split_vertically') && g:basalt_split_vertically == 1
        silent execute 'vnew' l:bufname
    else
        silent execute 'new' l:bufname
    endif
    " Keep Markdown syntax without loading vim-markdown's Markdown ftplugin.
    setlocal filetype=basalt-chat
    setlocal syntax=markdown
    setlocal buftype=prompt
    " enable BufDelete event when closing buffer usig :q!
    setlocal bufhidden=delete
    setlocal noswapfile
    setlocal modifiable
    setlocal wrap
    let l:buf = bufnr('')
    let s:buf = l:buf
    let b:coc_enabled = 0 " disable CoC in chat buffer
    " Create a channel log so we can see what happens.
    if g:basalt_debug >= 4
        call ch_logfile(g:basalt_review_logfile, 'w')
    endif

    " Add a title to the chat buffer
    let l:title = "Chat with '" .. g:basalt_chat_model .. "' on " .. g:basalt_host
    call append(0, l:title)
    call append(1, repeat('-', len(l:title)))
    call append(2, "(type 'quit' to exit, press CTRL-C to interrupt output)")
    if a:lines isnot v:null
        call append(3, a:lines)
        call s:Send(join(a:lines, "\n"))
    endif

    " connect buffer with job
    call prompt_setcallback(buf, function('s:TextEntered'))
    call prompt_setinterrupt(buf, function('s:Interrupt'))
    eval prompt_setprompt(buf, ">>> ")

    " add key mapping for CTRL-C to terminate the chat script
    execute 'nnoremap <buffer> <C-C> :call basalt#review#KillChatBot()<CR>'

    " buftype=prompt change modified. so reset it to easy to :q
    augroup basalt_chat_fix_modified
      au!
      autocmd! TextChanged <buffer> setlocal nomodified
      autocmd! TextChangedI <buffer> setlocal nomodified
    augroup END

    " Highlight the reasoning/thinking output (lines starting with '> ') in italics
    call matchadd('BasaltThinking', '^> .*$')
    call matchadd('BasaltThinking', '^#\(StartThinking\|EndThinking\)$')

    call s:SetupThinkingFolding()

    " start accepting shell commands
    startinsert
endfunction

function! s:SetupThinkingFolding() abort
    " vim-markdown resets folding on these events; reapply our chat folds after it.
    augroup BasaltReviewThinkingFolding
        autocmd! * <buffer>
        autocmd BufWinEnter,InsertEnter,InsertLeave,CursorHold,CursorHoldI <buffer>
                    \ call basalt#review#SetupThinkingFolds()
    augroup END
    call basalt#review#SetupThinkingFolds()
endfunction

function! basalt#review#SetupThinkingFolds() abort
    " Reapply after vim-markdown's folding autocmds run.
    setlocal nospell
    silent! syntax clear markdownError
    setlocal wrap
    setlocal modifiable
    setlocal foldmethod=expr
    setlocal foldexpr=basalt#review#ThinkingFold(v:lnum)
    setlocal foldtext=basalt#review#ChatFoldText()
    setlocal foldlevel=0
    setlocal foldcolumn=1
    let b:basalt_thinking_fold_cache_tick = -1
endfunction

function! s:ThinkingFoldCache() abort
    let l:tick = b:changedtick
    if get(b:, 'basalt_thinking_fold_cache_tick', -1) == l:tick
        return b:basalt_thinking_fold_cache
    endif
    let l:cache = {}
    let l:inside = v:false
    for l:lnum in range(1, line('$'))
        let l:line = getline(l:lnum)
        if l:line ==# '#StartThinking'
            let l:cache[l:lnum] = 'a1'
            let l:inside = v:true
        elseif l:line ==# '#EndThinking'
            let l:cache[l:lnum] = 's1'
            let l:inside = v:false
        elseif l:inside
            let l:cache[l:lnum] = '='
        else
            let l:cache[l:lnum] = 0
        endif
    endfor
    let b:basalt_thinking_fold_cache = l:cache
    let b:basalt_thinking_fold_cache_tick = l:tick
    return l:cache
endfunction

function! basalt#review#ThinkingFold(lnum) abort
    return get(s:ThinkingFoldCache(), a:lnum, 0)
endfunction

" Compact fold label for the marker-folded thinking output
function! basalt#review#ChatFoldText() abort
    let l:count = 0
    let l:ln = v:foldstart + 1
    while l:ln < v:foldend
        let l:line = getline(l:ln)
        if l:line =~# '^> '
            let l:count += 1
        endif
        let l:ln = l:ln + 1
    endwhile
    if l:count == 0
        return "Thinking..."
    endif
    return "+-- Thinking (" .. l:count .. " lines): "
endfunction

" Creates a chat window with the given prompt and copies the current selection
" into a multiline prompt. The code is formatted using backticks and the
" current filetype.
function! s:StartChatWithContext(prompt, start_line, end_line) abort
    " Validate range
    if a:start_line > a:end_line || a:start_line < 1 || a:end_line > line('$')
        echoerr "Invalid range"
        return
    endif

    let num_lines = a:end_line - a:start_line + 1
    let lines = getline(a:start_line, a:end_line)
    let ft = &filetype !=# '' ? &filetype : 'plaintext'

    " Create prompt with context of code
    let prompt_lines = [a:prompt, "```"  ..  ft] + lines + ["```"]

    " Debug output for prompt
    call basalt#logger#Debug("Prompt:\n"  ..  join(prompt_lines, "\n"))

    " Start chat (ensure this function is defined elsewhere)
    call s:StartChat(prompt_lines)
endfunction

" Create chat with code review prompt
function! basalt#review#Review() range
    call s:StartChatWithContext("Please review the following code:", a:firstline, a:lastline)
endfunction

" Create chat with spell checking prompt
function! basalt#review#SpellCheck() range
    call s:StartChatWithContext("Please review the following text for spelling errors and provide accurate corrections. Ensure that all words are spelled correctly, and make necessary adjustments to enhance the overall spelling accuracy of the text:", a:firstline, a:lastline)
endfunction

" Create chat window with custom prompt
function! basalt#review#Task(prompt) range
    call s:StartChatWithContext(a:prompt, a:firstline, a:lastline)
endfunction

function basalt#review#Chat()
    call s:StartChat(v:null)
endfunction
