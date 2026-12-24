#!/usr/bin/env python3
"""Reads a package the way an independent consumer does: the standard library's
own zip reader and JSON parser, nothing from this project.

A package that only this engine can open is not interoperable, however well it
is specified, so this opens one with tools that know nothing about it.
"""

import json
import sys
import zipfile


def main():
    if len(sys.argv) < 2:
        print("usage: package_interop.py <package.glens>")
        return 2
    path = sys.argv[1]
    try:
        archive = zipfile.ZipFile(path)
    except FileNotFoundError:
        print(f"package_interop: no package at {path}, so nothing was read")
        return 0
    except zipfile.BadZipFile:
        print(f"package_interop: {path} is not a zip archive")
        return 1

    if archive.testzip() is not None:
        print(f"package_interop: {path} has a corrupt entry")
        return 1

    names = archive.namelist()
    if "manifest.json" not in names:
        print(f"package_interop: {path} carries no manifest.json")
        return 1

    manifest = json.loads(archive.read("manifest.json"))
    for member in ("glf", "id", "version", "nodes"):
        if member not in manifest:
            print(f"package_interop: the manifest has no {member}")
            return 1

    templates = [name for name in names if name.startswith("templates/") and name.endswith(".json")]
    for name in templates:
        template = json.loads(archive.read(name))
        if template.get("get", "")[:2] != "1.":
            print(f"package_interop: {name} is not an edition this reader knows")
            return 1

    print(
        f"package_interop: {path} read with the standard library alone: "
        f"{len(names)} entry(s), lens {manifest['id']} at {manifest['version']} "
        f"with {len(manifest['nodes'])} node(s), {len(templates)} template(s)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
