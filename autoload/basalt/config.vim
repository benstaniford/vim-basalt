" SPDX-License-Identifier: GPL-3.0-or-later
" SPDX-CopyrightText: 2025 Gerhard Gappmeier <gappy1502@gmx.net>
" Set up omni-completion for Basalt config file

let s:models = []

" Help text for balloon expression
let s:help_text = {
\ 'basalt_host': 'Basalt server URL (default=http://localhost:8080).',
\ 'basalt_credentialname': 'Entry in the UNIX password manager holding the API key.',
\ 'basalt_timeout': 'Seconds to wait for a reply (default=120).',
\ 'basalt_reasoning_effort': 'Reasoning effort for completions (default=none).',
\ 'basalt_chat_reasoning_effort': 'Reasoning effort for chat; empty is the model default, none turns it off.',
\ 'basalt_edit_reasoning_effort': 'Reasoning effort for edits; empty is the model default.',
\ 'basalt_model': 'Default model for <tab> completions.',
\ 'basalt_model_options': 'Options for model customization.',
\ 'basalt_completion_candidates': 'Number of alternative completions.',
\ 'basalt_context_lines': 'Number of context lines to consider (default=60).',
\ 'basalt_debounce_time': 'Debounce time for completions in [ms] (default=300).',
\ 'basalt_completion_allowlist_filetype':
\     'Only run completion for these filetypes (default=[]).',
\ 'basalt_completion_denylist_filetype':
\     'Do not run completion for these filetypes (default=[]).',
\ 'basalt_chat_model': 'Model used for chat interactions.',
\ 'basalt_chat_systemprompt': 'System prompt for chat context.',
\ 'basalt_chat_options': 'Chat model customization options.',
\ 'basalt_edit_model': 'Model used for text editing.',
\ 'basalt_edit_options': 'Options for edit model.',
\ 'basalt_use_agents_md_file': 'Use AGENTS.md project instructions for BasaltEdit (default=v:true).',
\ 'basalt_use_claude_md_file': 'Use CLAUDE.md project instructions for BasaltEdit (default=v:true).',
\ 'basalt_quickfix_checkers': 'Checker commands by filetype for BasaltQuickFix.',
\ 'basalt_show_llm_request': 'Show complete LLM requests in folded diagnostics.',
\ 'basalt_edit_max_operations': 'Maximum tool calls allowed in one edit request.',
\ 'basalt_extract_max_size': 'Maximum uncompressed archive extraction size in bytes.',
\ 'basalt_bwrap_enabled': 'Run external tool calls inside bubblewrap.',
\ 'basalt_bwrap_command': 'Bubblewrap executable used for sandboxed tools.',
\ 'basalt_bwrap_network': 'Allow network access inside bubblewrap.',
\ 'basalt_bwrap_confirm': 'Confirm sandboxed tool launches.',
\ 'basalt_bwrap_execute_allow_project_write': 'Allow sandboxed execute to write project files.',
\ 'basalt_stop_on_error': 'Stop BasaltEdit immediately after a tool error (default=v:false).',
\ 'basalt_debug': 'Enable debug logging (0=Off, 1=Errors, 2=Warnings, 3=Info, 4=Debug, default=0).',
\ 'basalt_logfile': 'Logfile path for debugging.',
\ 'basalt_review_logfile': 'Review-specific logfile path.',
\ 'basalt_no_maps': 'Disable default mappings for Basalt plugs (default=0).',
\ 'basalt_enabled': 'Enable or disable Basalt integration.'
\ }

" Function to get variable names starting with g:basalt_
function! s:VariableNames(base) abort
    return filter(sort(keys(s:help_text)), 'stridx(v:val, a:base) == 0')
endfunction

function! basalt#config#OmniComplete(findstart, base)
    let line = getline('.')
    let col = col('.') - 1

    if a:findstart
        " Find the start position for completion
        " Case 1: Inside quotes for model name completion
        if line =~# '\v(basalt_model|basalt_chat_model|basalt_edit_model)\s*\=\s*'''
            return matchend(line, '=\s*''')

        " Case 2: Completing variable names starting with g:
        elseif line =~# '\vg:[a-zA-Z0-9_]*$'
            return match(line, '\vg:\zs[a-zA-Z0-9_]*$')

        else
            return -2  " Not supported context
        endif
    else
        " Provide completion options
        " Case 1: Completing model names
        if line =~# '\v(basalt_model|basalt_chat_model|basalt_edit_model)\s*\=\s*'''
            if empty(s:models)
                let s:models = basalt#setup#GetModels(g:basalt_host)
            endif
            return filter(copy(s:models), 'stridx(v:val, a:base) == 0')

        " Case 2: Completing variable names
        elseif line =~# '\vg:[a-zA-Z0-9_]*$'
            return s:VariableNames(a:base)

        else
            return []  " Empty completion
        endif
    endif
endfunction

function basalt#config#TriggerModelCompletion()
    let line = getline('.')
    if line =~# '\v(basalt_(model|chat_model|edit_model))\s*\=\s*$'
        return "'\<C-X>\<C-O>"
    else
        return "'"
    endif
endfunction

function! basalt#config#SetupHelp() abort
    " Check if balloon evaluation is supported
    if has('balloon_eval')
        setlocal balloonexpr=basalt#config#ShowHelp()
        setlocal ballooneval
        setlocal balloonevalterm
    endif
endfunction

function! basalt#config#ShowHelp() abort
    " Get the word under the mouse cursor if available, otherwise use the cursor position
    let l:word = (exists('v:beval_text') && !empty(v:beval_text)) ? v:beval_text : expand('<cword>')

    " Check if it's a relevant config variable
    if has_key(s:help_text, l:word)
        return s:help_text[l:word]
    else
        return ''
    endif
endfunction

" vim: filetype=vim
