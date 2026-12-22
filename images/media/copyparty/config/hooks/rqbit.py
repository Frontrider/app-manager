#!/usr/bin/env python3
# coding: utf-8

import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request


# Destination aliases for the optional "magnet destination" syntax.
DESTS = {
    "videos": "/data/videos",
    "books": "/data/books",
    "copyparty": "/data/",
}

RQBIT_URL = os.environ.get("RQBIT_URL", "http://rqbit").rstrip("/")


def target_folder(inf, override):
    if not override:
        return inf["ap"]

    alias, *parts = override.replace("\\", "/").strip("/").split("/")
    if alias in DESTS:
        return os.path.normpath(os.path.join(DESTS[alias], *parts))

    if override.startswith("/"):
        return os.path.normpath(override)

    return os.path.normpath(os.path.join(inf["ap"], override))


def main():
    inf = json.loads(sys.argv[1])
    message = inf["txt"].strip()
    if not message.lower().startswith("magnet:?"):
        return

    magnet, *rest = message.split(None, 1)
    target = target_folder(inf, rest[0].strip() if rest else "")

    query = urllib.parse.urlencode({"output_folder": target})
    url = "%s/torrents?%s" % (RQBIT_URL, query)
    request = urllib.request.Request(
        url,
        data=magnet.encode("utf-8"),
        method="POST",
        headers={"Content-Type": "text/plain; charset=utf-8"},
    )

    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            body = response.read().decode("utf-8", "replace")
        print("🧲 added torrent to rqbit", target, body)
    except urllib.error.HTTPError as error:
        body = error.read().decode("utf-8", "replace")
        print("🧲 rqbit rejected magnet (%s): %s" % (error.code, body), file=sys.stderr)
        sys.exit(1)
    except Exception as error:
        print("🧲 failed to add magnet to rqbit: %s" % (error,), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
