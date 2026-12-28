#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Print the models a Basalt server is configured with, or its state."""

import argparse
import sys

import basalt_api


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("-u", "--url", default=basalt_api.DEFAULT_HOST)
    parser.add_argument("-k", "--keyname", default="", help="entry in the UNIX password manager")
    parser.add_argument("-m", "--model", default="", help="unused, accepted like in the other scripts")
    parser.add_argument("-l", "--log-level", type=int, default=0)
    parser.add_argument("--status", action="store_true", help="print the state of the server")
    args = parser.parse_args()
    try:
        key = basalt_api.api_key(args.keyname)
        if args.status:
            health = basalt_api.get_json(args.url, "/health", key=key, timeout=5)
            state = "loading" if health.get("loading") else "loaded" if health.get("loaded") else "not loaded"
            print(f"Basalt at {args.url}: {health.get('model')} {state}")
            return
        for model in basalt_api.get_json(args.url, "/v1/models", key=key, timeout=10).get("data", []):
            print(model["id"])
    except basalt_api.BasaltError as error:
        print(error, file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
