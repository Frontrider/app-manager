#!/usr/bin/env python3
"""Select catalog images whose build inputs changed.

The image inventory lives in .github/images.json. Each image lists the paths
that are part of its build context; a path may end in /** to match a subtree.
The GitHub Actions workflow consumes the single-line `images=` output.
"""

import argparse
import fnmatch
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
INVENTORY = ROOT / ".github" / "images.json"


def changed_files(base, head):
    result = subprocess.run(
        ["git", "-C", str(ROOT), "diff", "--name-only", "--no-renames", base, head],
        check=True,
        capture_output=True,
        text=True,
    )

    return [line for line in result.stdout.splitlines() if line]


def matches(path, pattern):
    if pattern.endswith("/**"):
        return path.startswith(pattern[:-2])

    return fnmatch.fnmatchcase(path, pattern)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--all", action="store_true", help="select every image")
    parser.add_argument("--base", help="first commit in the comparison")
    parser.add_argument("--head", help="last commit in the comparison")
    parser.add_argument("--platform", help="restrict the build to one platform")
    args = parser.parse_args()

    if not args.all and (not args.base or not args.head):
        parser.error("--base and --head are required unless --all is used")

    images = json.loads(INVENTORY.read_text())["images"]

    if args.all:
        selected = images
    else:
        files = changed_files(args.base, args.head)
        selected = [
            image
            for image in images
            if any(
                matches(path, pattern)
                for path in files
                for pattern in image["paths"]
            )
        ]

    if args.platform:
        selected = [
            image
            for image in selected
            if args.platform
            in [platform.strip() for platform in image["platforms"].split(",")]
        ]

    for image in selected:
        print(image["name"], file=sys.stderr)

    fields = ("name", "repository", "context", "dockerfile", "target", "platforms")
    matrix = []
    for image in selected:
        entry = {key: image[key] for key in fields}
        if args.platform:
            entry["platforms"] = args.platform
        matrix.append(entry)
    print("images=" + json.dumps(matrix, separators=(",", ":")))


if __name__ == "__main__":
    main()
