import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parents[1] / "python"))

import complete


@pytest.mark.parametrize("reply, prefix, suffix, expected", [
    # mid-line: a bracket that already follows the cursor is dropped...
    ("IsActive)", "users.Where(u => u.", ").ToList();", "IsActive"),
    ("a, b);", "f(", ");", "a, b"),
    ("foo(x))", "print(", ")", "foo(x)"),
    ('hello"', 'x = "', '"', "hello"),
    # ...but not one the completion itself needs
    ("len(x)", "print(", ")", "len(x)"),
    ('f("a")', "print(", ")", 'f("a")'),
    ("one\ntwo", "f(", ")", "one"),
    # end of line
    ("```python\nsum(prices)\n```", "    subtotal = ", "\n    return 1", "sum(prices)"),
    ("    subtotal = sum(prices)", "    subtotal = ", "\n    return 1", "sum(prices)"),
    ("subtotal = sum(p)", "    subtotal =", "", " sum(p)"),
    ("        set nonumber", "if x\n        ", "\n    else", "set nonumber"),
    ("a = 1\n    return a", "    ", "\n    return a\n", "a = 1"),
    ("a = 1\n\n    return a", "    ", "\n\n    return a\n", "a = 1"),
    # a closing brace the new block needs is kept
    ("if (x) {\n  y();\n}", "", "\n}\n", "if (x) {\n  y();\n}"),
    ("  y();\n}", "{\n", "\n}\n", "  y();"),
])
def test_clean(reply, prefix, suffix, expected):
    assert complete.clean(reply, prefix, suffix) == expected


def test_clean_drops_the_incomplete_last_line():
    assert complete.clean("a = 1\nb = fo", "", "", truncated=True) == "a = 1"


def test_marker_in_the_file_does_not_clash():
    question = complete.build_messages("x = '<CURSOR>'\n", "")[-1]["content"]

    assert "x = '<CURSOR>'\n<<CURSOR>>" in question


def test_candidates_are_distinct(monkeypatch):
    replies = iter(["a", "a", "b"])
    sent = []

    def get_json(host, path, body, key, timeout):
        sent.append(body)
        return {"choices": [{"message": {"content": next(replies)}}]}

    monkeypatch.setattr(complete.basalt_api, "get_json", get_json)

    assert complete.complete("h", "m", {"temperature": 0}, {"prefix": "x = "}, candidates=3) == ["a", "b"]
    assert [body["temperature"] for body in sent] == [0, 0.7, 0.7]
    assert sent[0]["reasoning_effort"] == "none"
