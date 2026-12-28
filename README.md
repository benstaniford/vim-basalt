# vim-basalt

Code completion, chat and AI-assisted editing for Vim, using models served by a
[Basalt](https://github.com/jesdga95/basalt) server on your own hardware.

Derived from [vim-ollama](https://github.com/gergap/vim-ollama) by Gerhard Gappmeier, and works the same way. The
Ollama, OpenAI and Mistral backends are replaced by Basalt's OpenAI-compatible API.

## Features

- Copilot-like ghost text while you type, accepted with `<Tab>`
- `:BasaltChat`, and `:BasaltReview`, `:BasaltSpellCheck` and `:BasaltTask` on a range
- `:BasaltEdit`: edits a range, or works across the project with tools, in Plan or Build mode
- `:BasaltExplain`, `:BasaltQuickFix` and `:BasaltInitAgents`

> [!WARNING]
> `:BasaltEdit` without a range lets the model change files in the current directory and, after asking, run programs.
> Keep your work in Git and review the changes.

## Install

Needs Vim 9.0.0185 or later with `+python3`, and `python3` in `$PATH`. Neovim is not supported. The `requests` package
is needed only for the web tools of `:BasaltEdit`.

```sh
git clone https://github.com/benstaniford/vim-basalt ~/.vim/pack/plugins/start/vim-basalt
```

```vim
let g:basalt_host = 'http://localhost:8080'
let g:basalt_model = 'qwen4'
```

Without `g:basalt_host`, a short setup wizard runs the first time. An API key is read from `$BASALT_API_KEY` or from
[`pass`](https://www.passwordstore.org), see `g:basalt_credentialname`.

## Keys

| Key | Action |
|---|---|
| `<Tab>` | Accept the suggestion, or do what `<Tab>` did before |
| `<M-Right>` / `<M-C-Right>` | Accept one line / one word |
| `<M-Down>` / `<M-Up>` | Next / previous alternative (`g:basalt_completion_candidates`) |
| `<C-]>` | Dismiss |
| `<leader>r` | Review the selection |
| `<leader>e` | Edit the selection or line |

Keys that are already mapped are left alone. See `:help vim-basalt` for all settings.

## How completion works

Basalt's raw completion endpoint gave no usable fill-in-the-middle output with `qwen4`, so the plugin asks through
`/v1/chat/completions` with reasoning off, and marks the cursor in the text. A few worked examples in the prompt keep
the model from answering with prose. The reply is then cleaned: code fences, a repeated start of the line, and anything
that duplicates the text after the cursor are removed.

## Tests

```sh
python3 -m pytest tests
```

`tests/test_vim.py` runs the plugin in a real Vim against a fake server.

## License

GPL-3.0-or-later, like vim-ollama. See [LICENSE](LICENSE).
