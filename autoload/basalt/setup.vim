" SPDX-License-Identifier: GPL-3.0-or-later
" First-run wizard and loading of the Python module.

function! basalt#setup#ConfigFile() abort
    return expand(get(g:, 'basalt_config_file', '~/.vim/config/basalt.vim'))
endfunction

" Names of the models on the server, or [] after reporting an error.
function! basalt#setup#GetModels(url) abort
    let l:command = [g:basalt_python_interpreter, g:basalt_plugin_dir .. '/python/list_models.py', '-u', a:url]
    if !empty(g:basalt_credentialname)
        let l:command += ['-k', g:basalt_credentialname]
    endif
    let l:output = systemlist(join(map(l:command, 'shellescape(v:val)')))
    if v:shell_error
        echohl ErrorMsg | echom 'vim-basalt: ' .. join(l:output, ' ') | echohl None
        return []
    endif
    return map(l:output, 'trim(v:val)')
endfunction

function! s:SelectModel(kind, models, default) abort
    let l:choices = ['Select the ' .. a:kind .. ' model (empty for ' .. a:default .. '):']
    let l:choices += map(copy(a:models), '(v:key + 1) .. ". " .. v:val')
    let l:number = inputlist(l:choices)
    echo "\n"
    return l:number >= 1 && l:number <= len(a:models) ? a:models[l:number - 1] : a:default
endfunction

function! s:Quote(text) abort
    return "'" .. substitute(a:text, "'", "''", 'g') .. "'"
endfunction

" Replace the lines setting the given variables and keep everything else.
function! s:SaveConfig(settings) abort
    let l:file = basalt#setup#ConfigFile()
    let l:lines = filereadable(l:file) ? readfile(l:file)
                \ : ['" vim-basalt configuration, see :help vim-basalt-config']
    for [l:name, l:value] in a:settings
        let l:new = 'let g:' .. l:name .. ' = ' .. s:Quote(l:value)
        let l:index = match(l:lines, '^\s*let\s\+g:' .. l:name .. '\s*=')
        if l:index >= 0
            let l:lines[l:index] = l:new
        else
            call add(l:lines, l:new)
        endif
    endfor
    if match(l:lines, 'vim: filetype=') < 0
        call add(l:lines, '" vim: filetype=vim.basalt')
    endif
    call mkdir(fnamemodify(l:file, ':h'), 'p')
    call writefile(l:lines, l:file)
    echo 'Configuration saved to ' .. l:file
endfunction

function! basalt#setup#Setup() abort
    let l:host = input('Basalt server URL: ', g:basalt_host)
    echo "\n"
    if empty(l:host)
        return
    endif
    let l:models = basalt#setup#GetModels(l:host)
    if empty(l:models)
        echo 'Setup aborted. Run :Basalt setup to try again.'
        return
    endif
    let g:basalt_host = l:host
    let g:basalt_model = s:SelectModel('completion', l:models, g:basalt_model)
    let g:basalt_chat_model = s:SelectModel('chat', l:models, g:basalt_model)
    let g:basalt_edit_model = s:SelectModel('edit', l:models, g:basalt_model)
    call s:SaveConfig([['basalt_host', g:basalt_host], ['basalt_model', g:basalt_model],
                \ ['basalt_chat_model', g:basalt_chat_model], ['basalt_edit_model', g:basalt_edit_model]])
endfunction

function! s:LoadPythonModule() abort
    python3 << EOF
import os
import sys
import vim

plugin_python_path = os.path.join(vim.eval("g:basalt_plugin_dir"), "python")
if plugin_python_path not in sys.path:
    sys.path.append(plugin_python_path)
import BasaltEditor
EOF
endfunction

function! basalt#setup#Init() abort
    if !g:basalt_configured && !get(g:, 'basalt_skip_setup', 0)
        if input('vim-basalt is not configured yet. Set it up now? (Y/n): ') !~? '^n'
            call basalt#setup#Setup()
        endif
    endif
    call s:LoadPythonModule()
endfunction
