#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# SPDX-CopyrightText: 2024 Gerhard Gappmeier <gappy1502@gmx.net>
"""Interactive chat with Basalt, driven by Vim over stdin and stdout.

Each input line is a JSON string holding one complete message. Output lines are
framed by newlines; line breaks inside the reply are sent as <BASALT_NL> and a
finished reply is followed by <EOT>. SIGINT interrupts the current reply.
"""

import argparse
import datetime
import json
import sys

import basalt_api

OUTPUT_NEWLINE = "<BASALT_NL>"


def emit(text):
    print(text.replace("\n", OUTPUT_NEWLINE), flush=True)


def stream_reply(host, body, key, timeout, show_thinking=True):
    """Print a reply as it arrives and return its text."""
    answer = []
    thinking = False
    try:
        for chunk in basalt_api.stream_chat(host, body, key, timeout):
            for choice in chunk.get("choices") or []:
                delta = choice.get("delta") or {}
                reasoning = delta.get("reasoning_content")
                if reasoning and show_thinking and not answer:
                    if not thinking:
                        thinking = True
                        emit("#StartThinking")
                        emit("> ")
                    emit(reasoning.replace("\n", "\n> "))
                if delta.get("content"):
                    if thinking:
                        thinking = False
                        emit("\n#EndThinking\n\n")
                    answer.append(delta["content"])
                    emit(delta["content"])
    finally:
        if thinking:
            emit("\n#EndThinking")
    return "".join(answer)


def main():
    parser = argparse.ArgumentParser(description="Chat with Basalt.")
    parser.add_argument("-u", "--url", default=basalt_api.DEFAULT_HOST)
    parser.add_argument("-m", "--model", default=basalt_api.DEFAULT_MODEL)
    parser.add_argument("-o", "--options", default="{}", help="request options as JSON")
    parser.add_argument("-s", "--system-prompt", default="")
    parser.add_argument("-r", "--reasoning-effort", default="", help="default: the model's own")
    parser.add_argument("-t", "--timeout", type=float, default=120)
    parser.add_argument("-k", "--keyname", default="", help="entry in the UNIX password manager")
    parser.add_argument("-l", "--log-level", type=int, default=0)
    args = parser.parse_args()
    log = basalt_api.get_logger("chat", args.log_level)
    options = json.loads(args.options)

    messages = []
    if args.system_prompt:
        today = datetime.date.today().isoformat()
        messages.append({"role": "system", "content": f"Today's date is {today}\n{args.system_prompt}"})

    while True:
        try:
            line = sys.stdin.readline()
            if not line:
                return
            text = json.loads(line)
            if text.strip().lower() in ("exit", "quit", "/bye", ":q"):
                return
            messages.append({"role": "user", "content": text})
            answer = ""
            try:
                body = basalt_api.chat_body(args.model, messages, options, args.reasoning_effort)
                log.debug("request: %s", json.dumps(body))
                answer = stream_reply(args.url, body, basalt_api.api_key(args.keyname), args.timeout,
                                      args.reasoning_effort != "none")
            except basalt_api.BasaltError as error:
                log.error(str(error))
                emit(f"\nError: {error}")
            if answer:
                messages.append({"role": "assistant", "content": answer.strip()})
            else:
                messages.pop()  # unanswered; do not send two user turns in a row
            emit("\n<EOT>")
        except KeyboardInterrupt:
            if messages and messages[-1]["role"] == "user":
                messages.pop()
            emit("\n[interrupted]\n<EOT>")


if __name__ == "__main__":
    main()
