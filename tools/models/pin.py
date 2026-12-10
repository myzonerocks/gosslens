#!/usr/bin/env python3
"""Pins a fetched or converted model into third_party/models.lock by url and
digest, so a build fails if the bytes at that url ever change.

A pin is the whole point: a model named by tag is a model somebody can replace
under you. This downloads once, records the digest it actually got, and refuses
to write a row whose licence is not one the repository accepts.
"""

import argparse
import hashlib
import os
import sys
import urllib.request

# Read from the LICENSE file or the model's own metadata, never from a summary.
ACCEPTED = {
    "Apache-2.0",
    "MIT",
    "BSD-3-Clause",
    "CC-BY-4.0",
    "CC-BY-SA-4.0",
    "OpenMDW-1.1",
}

LOCK = "third_party/models.lock"


def digest_of(url, out):
    sha = hashlib.sha256()
    size = 0
    with urllib.request.urlopen(url) as response, open(out, "wb") as handle:
        while True:
            chunk = response.read(1 << 20)
            if not chunk:
                break
            sha.update(chunk)
            handle.write(chunk)
            size += len(chunk)
            if size % (32 << 20) < (1 << 20):
                print(f"  {size >> 20} MiB", flush=True)
    return sha.hexdigest(), size


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--name", required=True, help="the file name the engine fetches it as")
    parser.add_argument("--url", required=True)
    parser.add_argument("--license", required=True, help="read from the LICENSE file, not a summary")
    parser.add_argument("--into", default=".models", help="where to leave the download")
    parser.add_argument("--write", action="store_true", help="append the row to the lock")
    args = parser.parse_args()

    if args.license not in ACCEPTED:
        print(f"{args.license} is not a licence this repository accepts; the task is to adapt a")
        print("permissive model, fine-tune our own, or build the layer, never to take this one")
        return 1

    os.makedirs(args.into, exist_ok=True)
    out = os.path.join(args.into, args.name)
    print(f"fetching {args.url}")
    sha, size = digest_of(args.url, out)
    print(f"{args.name}: {size} bytes, sha256 {sha}")

    row = (
        "        .{\n"
        f'            .name = "{args.name}",\n'
        f'            .url = "{args.url}",\n'
        f'            .sha256 = "{sha}",\n'
        f'            .license = "{args.license}",\n'
        "        },\n"
    )
    if not args.write:
        print("\nthe row to add, or pass --write to append it:")
        print(row, end="")
        return 0

    with open(LOCK) as handle:
        text = handle.read()
    if args.name in text:
        print(f"{args.name} is already pinned; edit the row rather than adding a second")
        return 1
    marker = "    },\n}"
    if marker not in text:
        print(f"could not find the end of the model list in {LOCK}")
        return 1
    at = text.rindex("        },\n")
    text = text[: at + len("        },\n")] + row + text[at + len("        },\n") :]
    with open(LOCK, "w") as handle:
        handle.write(text)
    print(f"appended to {LOCK}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
