"""Drive the plugin in a real Vim, in a pseudo terminal, against a fake Basalt server."""

import fcntl
import json
import os
import pty
import shutil
import struct
import termios
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[1]
pytestmark = pytest.mark.skipif(not shutil.which("vim"), reason="needs vim")


class FakeBasalt(ThreadingHTTPServer):
    daemon_threads = True

    def __init__(self):
        self.replies, self.requests, self.delay, self.loaded = [], [], 0, True
        super().__init__(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server_port}"
        threading.Thread(target=self.serve_forever, daemon=True).start()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, data, status=200):
        self.send_response(status)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/health":
            body = {"loaded": self.server.loaded, "loading": not self.server.loaded, "model": "qwen4"}
        else:
            body = {"data": [{"id": "qwen4", "context_length": 1000}]}
        self.send(json.dumps(body).encode())

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.requests.append(body)
        time.sleep(self.server.delay)
        reply = self.server.replies.pop(0) if self.server.replies else "nothing"
        if isinstance(reply, int):
            self.send(json.dumps({"error": {"message": "no such model"}}).encode(), reply)
        elif body.get("stream"):
            message = reply if isinstance(reply, dict) else {"content": reply}
            chunks = [{"choices": [{"delta": message}]}, {"choices": [{"delta": {}, "finish_reason": "stop"}]}]
            self.send(b"".join(b"data: " + json.dumps(c).encode() + b"\n\n" for c in chunks) + b"data: [DONE]\n\n")
        else:
            self.send(json.dumps({"choices": [{"message": {"content": reply}, "finish_reason": "stop"}]}).encode())


class Vim:
    insert = False

    def __init__(self, tmp_path, url, setup="", text=""):
        self.result = tmp_path / "result.json"
        (tmp_path / "file.py").write_text(text)
        (tmp_path / "vimrc").write_text(f"""
set nocompatible noswapfile viminfo= shortmess+=I ttimeoutlen=10 packpath= encoding=utf-8
filetype on
set runtimepath={ROOT},$VIMRUNTIME
let g:basalt_host = '{url}'
let g:basalt_config_file = '{tmp_path}/none.vim'
let g:basalt_debounce_time = 50
let g:basalt_bwrap_enabled = v:false
let g:basalt_use_claude_md_file = v:false
{setup}
function! Dump(expr) abort
    call writefile([json_encode(eval(a:expr))], '{self.result}.tmp')
    call rename('{self.result}.tmp', '{self.result}')
endfunction
""")
        self.output = b""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(tmp_path)
            os.environ["TERM"] = "xterm"
            os.execvp("vim", ["vim", "-u", str(tmp_path / "vimrc"), "file.py"])
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 120, 0, 0))
        threading.Thread(target=self._drain, daemon=True).start()
        self.wait("exists('g:loaded_basalt') && v:vim_did_enter")

    def _drain(self):
        try:
            while data := os.read(self.fd, 65536):
                self.output += data
        except OSError:
            pass

    def keys(self, text):
        os.write(self.fd, text.encode())

    def eval(self, expr):
        self.result.unlink(missing_ok=True)
        # In insert mode go through the expression register, which leaves the mode alone.
        self.keys("\x12=execute(\"call Dump(" + json.dumps(expr).replace("\\", "\\\\").replace('"', '\\"') + ")\")\r"
                  if self.insert else ":call Dump(" + json.dumps(expr) + ")\r")
        deadline = time.time() + 3
        while time.time() < deadline:
            if self.result.exists():
                return json.loads(self.result.read_text())
            time.sleep(0.02)
        raise AssertionError(f"Vim did not evaluate {expr}")

    def wait(self, expr, expected=True, timeout=8):
        deadline = time.time() + timeout
        while True:
            value = self.eval(expr)
            if (bool(value) if expected is True else value == expected):
                return value
            assert time.time() < deadline, f"{expr} is {value!r}, expected {expected!r}"
            time.sleep(0.05)

    def close(self):
        os.kill(self.pid, 9)
        os.waitpid(self.pid, 0)
        os.close(self.fd)


@pytest.fixture
def server():
    fake = FakeBasalt()
    yield fake
    fake.shutdown()


@pytest.fixture
def start(tmp_path, server):
    opened = []

    def run(**kwargs):
        opened.append(Vim(tmp_path, kwargs.pop("url", server.url), **kwargs))
        return opened[-1]

    yield run
    for vim in opened:
        vim.close()


GHOST = "map(filter(prop_list(line('.')), 'has_key(v:val, \"text\")'), 'v:val.text')"


def type_text(vim, keys):
    vim.keys(keys)
    vim.insert = True


def test_ghost_text_is_shown_and_accepted_with_tab(start, server):
    server.replies = ["sum(prices)\n    x = 1"]
    vim = start(text="def total(prices):\n    pass\n")
    type_text(vim, "ggo    y = ")
    vim.wait(GHOST, ["sum(prices)", "    x = 1"])
    vim.keys("\t")
    vim.wait("getline(2, 3)", ["    y = sum(prices)", "    x = 1"])
    request = server.requests[0]
    assert request["model"] == "qwen4" and request["reasoning_effort"] == "none"
    assert request["max_tokens"] == 128
    assert "def total(prices):\n    y = <CURSOR>\n    pass" in request["messages"][-1]["content"]


def test_accept_by_word(start, server):
    server.replies = ["one two"]
    vim = start(setup="imap <C-L> <Plug>(basalt-insert-word)")
    type_text(vim, "ix = ")
    vim.wait(GHOST, ["one two"])
    vim.keys("\x0c")
    vim.wait("getline(1)", "x = one ")


def test_tab_falls_back_to_the_previous_mapping(start, server):
    vim = start(setup="inoremap <Plug>(Mine) MINE\nimap <Tab> <Plug>(Mine)\nlet g:basalt_enabled = 0")
    type_text(vim, "ia\t")
    vim.wait("getline(1)", "aMINE")
    assert not server.requests


def test_late_reply_is_not_shown_elsewhere(start, server):
    server.replies = ["stale"]
    server.delay = 0.5
    vim = start(text="a\nb\n")
    vim.keys("Ax = ")
    deadline = time.time() + 5
    while not server.requests and time.time() < deadline:
        time.sleep(0.01)
    vim.keys("\x1bj")
    time.sleep(1)
    assert vim.eval("prop_list(1) + prop_list(2)") == []


def test_loading_is_reported(start, server):
    server.replies, server.delay, server.loaded = ["done"], 2.5, False
    vim = start()
    type_text(vim, "ix = ")
    popups = "map(popup_list(), 'getbufline(winbufnr(v:val), 1)[0]')"
    vim.wait(popups, ["Basalt is loading qwen4..."])
    vim.wait(GHOST, ["done"])
    assert vim.eval(popups) == []


def test_error_is_reported_once(start, server):
    server.replies = [404, 404, 404]
    vim = start()
    type_text(vim, "ix")
    vim.wait("len(split(execute('messages'), 'no such model', 1)) - 1", 1)
    vim.keys("y")
    time.sleep(0.6)
    assert len(server.requests) >= 2
    assert vim.eval("len(split(execute('messages'), 'no such model', 1)) - 1") == 1


def test_review_sends_code_unchanged(start, server):
    server.replies = [{"reasoning_content": "hmm"}, "unused"]
    code = 'def f():\n    """\n    Doc.\n    """\n    return 1'
    vim = start(text=code + "\n")
    vim.keys(":%BasaltReview\r")
    deadline = time.time() + 5
    while not server.requests and time.time() < deadline:
        time.sleep(0.02)
    assert server.requests[0]["messages"] == [
        {"role": "user", "content": f"Please review the following code:\n```python\n{code}\n```"}]
    vim.keys("\x1b")
    text = vim.wait("filter(getline(1, '$'), 'v:val =~# \"^#EndThinking\"')")
    assert text


def test_chat_conversation(start, server):
    server.replies = ["Hello\nthere", "Again"]
    vim = start()
    vim.keys(":BasaltChat\r")
    time.sleep(0.5)
    vim.keys("hi\r")
    time.sleep(1)
    vim.keys("more\r")
    time.sleep(1)
    vim.keys("\x1b")
    text = "\n".join(vim.eval("getline(1, '$')"))
    assert "Hello\nthere" in text and "Again" in text
    assert [m["content"] for m in server.requests[1]["messages"]] == ["hi", "Hello\nthere", "more"]


def test_range_edit(start, server):
    server.replies = [
        {"tool_calls": [{"index": 0, "id": "c1", "function": {"name": "buf_replace_lines", "arguments": json.dumps(
            {"start_line": 1, "end_line": 1, "expected": ["two"], "replacement": ["TWO", "2"]})}}]},
        "Done.",
    ]
    vim = start(text="one\ntwo\nthree\n")
    vim.keys(":2BasaltEdit shout\r")
    vim.wait("getbufline('file.py', 1, '$')", ["one", "TWO", "2", "three"])
    assert server.requests[1]["messages"][-1]["tool_call_id"] == "c1"


def test_loads_with_packadd_after_startup(tmp_path, start, server):
    server.replies = ["late"]
    pack = tmp_path / "pack/x/opt"
    pack.mkdir(parents=True)
    (pack / "vim-basalt").symlink_to(ROOT)
    vim = start(setup=f"set rtp-={ROOT} packpath={tmp_path}\nautocmd VimEnter * ++once ++nested "
                      "call timer_start(10, {-> execute('packadd vim-basalt')})")
    type_text(vim, "ix = ")
    vim.wait(GHOST, ["late"])


def test_explain_runs_once_for_a_visual_selection(start, server):
    server.replies = ["It counts."]
    vim = start(text="".join(f"line {n}\n" for n in range(1, 61)))
    # Further down than the conversation window has lines: a call per selected
    # line would then fail with "Invalid range".
    vim.keys("40GV10j:BasaltExplain\r")
    vim.wait("!g:edit_in_progress && join(getbufline(bufnr('$'), 1, '$')) =~ 'It counts'")
    assert "lines 40-50" in server.requests[0]["messages"][-1]["content"]
    assert len(server.requests) == 1
    assert "nvalid range" not in vim.eval("execute('messages')")
