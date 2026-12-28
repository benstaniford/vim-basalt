#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Minimal client for Basalt's OpenAI-compatible API (standard library only)."""

import http.client
import json
import logging
import os
import shutil
import subprocess
import tempfile
import urllib.parse
from logging.handlers import RotatingFileHandler

DEFAULT_HOST = "http://localhost:8080"
DEFAULT_MODEL = "qwen4"
CONNECT_TIMEOUT = 5


class BasaltError(Exception):
    """A request failed; the message is fit to show to the user."""


def api_key(credentialname=None):
    """Return the API key, or '' when the server needs none.

    $BASALT_API_KEY wins, then the named entry of the UNIX password manager.
    """
    key = os.environ.get("BASALT_API_KEY", "").strip()
    if key or not credentialname:
        return key
    if not shutil.which("pass"):
        raise BasaltError("g:basalt_credentialname is set, but 'pass' is not installed")
    result = subprocess.run(["pass", "show", credentialname], capture_output=True, text=True)
    lines = result.stdout.splitlines()
    if result.returncode != 0 or not lines or not lines[0].strip():
        raise BasaltError(f"no API key found in pass entry '{credentialname}'")
    return lines[0].strip()


def _error_text(body):
    try:
        error = json.loads(body).get("error")
        return error.get("message") if isinstance(error, dict) else str(error or body)
    except (ValueError, AttributeError):
        return body.strip()[:300]


def open_request(host, path, body=None, key="", timeout=120):
    """Send a request and return the open response; raise BasaltError on failure.

    Connecting has a short timeout of its own: a stopped server on Windows drops
    packets rather than refusing them, while a reply may wait for a model to load.
    """
    parts = urllib.parse.urlsplit(host if "://" in host else "http://" + host)
    headers = {"Accept": "*/*"}
    data = None
    if body is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(body).encode("utf-8")
    if key:
        headers["Authorization"] = "Bearer " + key
    try:
        kind = http.client.HTTPSConnection if parts.scheme == "https" else http.client.HTTPConnection
        connection = kind(parts.hostname or "localhost", parts.port, timeout=min(timeout, CONNECT_TIMEOUT))
        connection.connect()
    except (OSError, ValueError, http.client.HTTPException) as error:
        raise BasaltError(f"cannot reach Basalt at {host}: {error}") from error
    try:
        connection.sock.settimeout(timeout)
        connection.request("POST" if data is not None else "GET", parts.path.rstrip("/") + path, data, headers)
        response = connection.getresponse()
        if response.status >= 400:
            text = _error_text(response.read().decode("utf-8", "replace"))
            raise BasaltError(f"Basalt error {response.status}: {text}")
        return response
    except TimeoutError as error:
        connection.close()
        raise BasaltError(f"Basalt at {host} did not answer within {timeout:g}s") from error
    except (OSError, http.client.HTTPException) as error:
        connection.close()
        raise BasaltError(f"lost the connection to Basalt at {host}: {error}") from error


def get_json(host, path, body=None, key="", timeout=120):
    try:
        with open_request(host, path, body, key, timeout) as response:
            return json.loads(response.read())
    except (OSError, ValueError, http.client.HTTPException) as error:
        raise BasaltError(f"bad response from Basalt at {host}: {error}") from error


def chat_body(model, messages, options=None, reasoning_effort="", **extra):
    """Build a /v1/chat/completions body. Options are passed through as given."""
    body = {"model": model, "messages": messages}
    body.update(options or {})
    if reasoning_effort:
        body["reasoning_effort"] = reasoning_effort
    body.update(extra)
    return body


def stream_chat(host, body, key="", timeout=120):
    """Yield the decoded chunks of a streamed chat completion."""
    body = dict(body, stream=True, stream_options={"include_usage": True})
    try:
        with open_request(host, "/v1/chat/completions", body, key, timeout) as response:
            for raw in response:
                line = raw.decode("utf-8", "replace").strip()
                if not line.startswith("data:"):
                    continue
                data = line[5:].strip()
                if data == "[DONE]":
                    return
                chunk = json.loads(data)
                if chunk.get("error"):
                    raise BasaltError("Basalt error: " + _error_text(data))
                yield chunk
    except TimeoutError as error:
        raise BasaltError(f"Basalt at {host} sent nothing for {timeout:g}s") from error
    except (OSError, ValueError, http.client.HTTPException) as error:
        raise BasaltError(f"lost the connection to Basalt at {host}: {error}") from error


def get_logger(name, level):
    """Return a logger. Level 0 is silent, otherwise a file in the temp directory."""
    logger = logging.getLogger("basalt." + name)
    logger.propagate = False
    logger.setLevel(level or logging.CRITICAL + 1)
    if level and not logger.handlers:
        try:
            uid = os.getuid() if hasattr(os, "getuid") else "user"
            directory = os.path.join(tempfile.gettempdir(), f"vim-basalt-{uid}")
            os.makedirs(directory, mode=0o700, exist_ok=True)
            handler = RotatingFileHandler(os.path.join(directory, name + ".log"),
                                          maxBytes=5 * 1024 * 1024, backupCount=2, encoding="utf-8")
            handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s"))
            logger.addHandler(handler)
        except OSError:
            pass
    if not logger.handlers:
        logger.addHandler(logging.NullHandler())
    return logger
