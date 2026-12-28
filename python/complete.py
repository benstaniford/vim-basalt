#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""One-shot code completion with Basalt.

Reads {"prefix", "suffix", "lang", "filename"} as JSON on stdin and writes one
JSON object per line: {"status": "..."} while the server loads a model, then
{"candidates": [...]} or {"error": "..."}.
"""

import argparse
import json
import re
import sys
import threading

import basalt_api

MARKER = "<CURSOR>"
SYSTEM = "You are a code completion engine."
# Worked examples matter: with instructions alone qwen4 often answers real code
# with prose about the task, even when reasoning is off.
EXAMPLES = [
    ("python", "area.py", "def area(w, h):\n    return ", "\n\nprint(area(2, 3))", "w * h"),
    ("javascript", "users.js", "const names = users.filter(u => u.",
     ").map(u => u.name);\n// only active users", "active"),
    ("vim", "toggle.vim", "function! s:Toggle() abort\n    if &number\n        ",
     "\n    else\n        set number\n    endif\nendfunction", "set nonumber"),
]
STATUS_DELAY = 1.5
CLOSERS = {")": "(", "]": "[", "}": "{"}


def _question(lang, filename, prefix, suffix, marker):
    return (
        f"File: {filename} ({lang})\n\n```{lang}\n{prefix}{marker}{suffix}\n```\n\n"
        f"Write the code that belongs at {marker}. Reply with only that code, exactly as it "
        "should be inserted: no explanation, no reasoning, no code fences, and nothing that is "
        f"already before or after {marker}."
    )


def build_messages(prefix, suffix, lang="", filename=""):
    marker = MARKER
    while marker in prefix or marker in suffix:
        marker = "<" + marker + ">"
    messages = [{"role": "system", "content": SYSTEM}]
    for ex_lang, ex_name, before, after, answer in EXAMPLES:
        messages.append({"role": "user", "content": _question(ex_lang, ex_name, before, after, marker)})
        messages.append({"role": "assistant", "content": answer})
    question = _question(lang or "text", filename or "untitled", prefix, suffix, marker)
    messages.append({"role": "user", "content": question})
    return messages


def _open_brackets(text):
    """Return how many brackets text opens without closing them."""
    stack = []
    for char in text:
        if char in "([{":
            stack.append(char)
        elif char in CLOSERS and stack and stack[-1] == CLOSERS[char]:
            stack.pop()
    return len(stack)


def _may_drop(kept, dropped):
    """Whether dropped is a duplicate of the text after the cursor, not a part of the code.

    In "print(|)" the completion "len(x)" ends in the ")" that also follows the
    cursor, but needs it. Dropping it would leave a bracket or quote open.
    """
    if _open_brackets(kept) > _open_brackets(kept + dropped):
        return False
    return not any((kept + dropped).count(q) % 2 == 0 and kept.count(q) % 2 for q in "\"'`")


def _strip_fences(text):
    match = re.match(r"\s*```[^\n]*\n(.*?)(?:\n?```.*)?\Z", text, re.S)
    return match.group(1) if match else text


def _drop_line_tail(text, rest):
    """Drop the end of a single line that repeats the start of rest."""
    text = text.rstrip()
    for size in range(min(len(text), len(rest)), 0, -1):
        kept, dropped = text[:-size], text[-size:]
        if not rest.startswith(dropped):
            continue
        # A letter or two in common is chance, unless it is all there is.
        if re.fullmatch(r"\w{1,2}", dropped) and dropped != rest.strip():
            continue
        if _may_drop(kept, dropped):
            return kept
    return text


def _drop_line_overlap(lines, following):
    """Drop trailing lines that repeat the first lines after the cursor."""
    following = [line.rstrip() for line in following]
    while following and not following[0]:
        following.pop(0)
    for start in range(len(lines)):
        tail = [line.rstrip() for line in lines[start:]]
        if not tail[0] or tail != following[:len(tail)]:
            continue
        if _may_drop("\n".join(lines[:start]), "\n" + "\n".join(tail)):
            return lines[:start]
    return lines


def clean(text, prefix, suffix, truncated=False):
    """Turn a model reply into the text to insert at the cursor."""
    text = _strip_fences(text.replace("\r\n", "\n"))
    before = prefix.rsplit("\n", 1)[-1]
    rest, _, following = suffix.partition("\n")

    # The reply may repeat the current line up to the cursor.
    if before.strip():
        if text.lstrip().startswith(before.strip()) and len(before.strip()) > 2:
            text = text.lstrip()[len(before.strip()):]
            text = text[len(before) - len(before.rstrip()):] if text[:1].isspace() else text
    else:
        text = text.lstrip("\n")
        if before and text.startswith(before):
            text = text[len(before):]

    if rest.strip():
        # Mid-line: anything after the first line would split the current one.
        return _drop_line_tail(text.split("\n", 1)[0], rest)

    lines = text.split("\n")
    if truncated and len(lines) > 1:
        lines.pop()  # cut off at max_tokens, so probably incomplete
    return "\n".join(_drop_line_overlap(lines, following.split("\n"))).rstrip()


def _emit(**message):
    print(json.dumps(message), flush=True)


def _report_loading(host, key, model, done):
    """Say so when the reply is late because the server is loading a model."""
    if done.wait(STATUS_DELAY):
        return
    try:
        health = basalt_api.get_json(host, "/health", key=key, timeout=5)
    except basalt_api.BasaltError:
        return
    if done.is_set():
        return
    if health.get("loading") or not health.get("loaded"):
        _emit(status=f"Basalt is loading {model}...")


def complete(host, model, options, request, key="", candidates=1, reasoning_effort="none",
             timeout=120, log=None):
    prefix, suffix = request.get("prefix", ""), request.get("suffix", "")
    messages = build_messages(prefix, suffix, request.get("lang", ""), request.get("filename", ""))
    results = []
    for number in range(max(1, candidates)):
        settings = dict(options)
        if number:  # the first is the best guess, the others are samples
            settings["temperature"] = max(settings.get("temperature", 0), 0.7)
            settings["seed"] = settings.get("seed", 0) + number
        body = basalt_api.chat_body(model, messages, settings, reasoning_effort)
        reply = basalt_api.get_json(host, "/v1/chat/completions", body, key, timeout)
        try:
            choice = reply["choices"][0]
            text = choice["message"].get("content") or ""
        except (KeyError, IndexError, TypeError) as error:
            raise basalt_api.BasaltError("Basalt sent a reply without a message") from error
        cleaned = clean(text, prefix, suffix, choice.get("finish_reason") == "length")
        if log:
            log.debug("reply %r cleaned to %r", text, cleaned)
        if cleaned.strip() and cleaned not in results:
            results.append(cleaned)
    return results


def main():
    parser = argparse.ArgumentParser(description="Complete code with Basalt.")
    parser.add_argument("-u", "--url", default=basalt_api.DEFAULT_HOST)
    parser.add_argument("-m", "--model", default=basalt_api.DEFAULT_MODEL)
    parser.add_argument("-o", "--options", default="{}", help="request options as JSON")
    parser.add_argument("-r", "--reasoning-effort", default="none")
    parser.add_argument("-n", "--candidates", type=int, default=1)
    parser.add_argument("-t", "--timeout", type=float, default=120)
    parser.add_argument("-k", "--keyname", default="", help="entry in the UNIX password manager")
    parser.add_argument("-l", "--log-level", type=int, default=0)
    args = parser.parse_args()
    log = basalt_api.get_logger("complete", args.log_level)
    done = threading.Event()
    try:
        request = json.loads(sys.stdin.buffer.read().decode("utf-8", "replace"))
        key = basalt_api.api_key(args.keyname)
        threading.Thread(target=_report_loading, args=(args.url, key, args.model, done), daemon=True).start()
        results = complete(args.url, args.model, json.loads(args.options), request, key, args.candidates,
                           args.reasoning_effort, args.timeout, log)
        done.set()
        _emit(candidates=results)
    except (basalt_api.BasaltError, ValueError) as error:
        done.set()
        log.error(str(error))
        _emit(error=str(error))


if __name__ == "__main__":
    main()
