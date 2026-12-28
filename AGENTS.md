# Agent instructions

- Vim plugin, not Neovim. Entry point `plugin/basalt.vim`, functions in `autoload/basalt/`, helpers in `python/`.
- Derived from vim-ollama: keep the SPDX headers and copyright lines.
- `python/basalt_api.py` is the only code that talks to the server. Keep it, `complete.py` and `chat.py` free of
  dependencies: a new Python process starts for every completion.
- The worked examples in `python/complete.py` are load-bearing. Without them `qwen4` often replies with prose. Measure
  against a real server before changing the prompt.
- Vim callbacks run while the user types. Do not use `:normal` or `echo` in them: the first moves the cursor, the second
  is overwritten by `-- INSERT --`.
- Run `python3 -m pytest tests`. No server is needed.
