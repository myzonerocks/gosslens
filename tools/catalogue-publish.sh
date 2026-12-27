#!/bin/sh
# Zips every packaged lens of one catalogue family the way a client fetches it and writes the
# catalogue the api serves: id, name, family, url, sha256 and bytes per lens. A release holds a
# thousand assets at most, so a family past that spans parts: the first under the release url
# given, the rest under that url with -p2, -p3 appended, 999 lenses to a part. A family's
# CATALOGUE.md table sets the order a rail shows, so the pieces that read at once lead.
# usage: tools/catalogue-publish.sh <family-dir> <release-url> [out-dir]
set -eu
[ $# -ge 2 ] || { echo "usage: $0 <family-dir> <release-url> [out-dir]" >&2; exit 2; }
family=$(basename "$1")
release=$2
out=$(mkdir -p "${3:-zig-out/catalogue}/$family" && cd "${3:-zig-out/catalogue}/$family" && pwd)
: > "$out/entries.txt"
for src in "lenses/$family"/*/; do
  name=$(basename "$src")
  pkg=".lens-packages/$name"
  [ -f "$pkg/manifest.json" ] || { echo "$name is not packaged under .lens-packages" >&2; exit 1; }
  tools/lens-zip.sh "$pkg" "$out" >/dev/null
  printf '%s\n' "$name" >> "$out/entries.txt"
done
python3 - "$family" "$release" "$out" > "$out/../catalogue-$family.json" <<'PY'
import json, sys
family, release, out = sys.argv[1:4]
PART = 999
entries = []
parts = []
import re
names = open(f"{out}/entries.txt").read().split()
try:
    table = re.findall(r"^\| `([^`]+)`", open(f"lenses/{family}/CATALOGUE.md").read(), re.M)
except FileNotFoundError:
    table = []
rank = {name: at for at, name in enumerate(table)}
names.sort(key=lambda name: (rank.get(name, len(table)), name))
for index, name in enumerate(names):
    side = json.load(open(f"{out}/{name}.json"))
    manifest = json.load(open(f"lenses/{family}/{name}/manifest.json"))
    part = index // PART + 1
    where = release if part == 1 else f"{release}-p{part}"
    parts.append(f"{part} {name}.zip")
    entries.append({
        "id": name,
        "name": manifest["display_name"],
        "family": manifest["id"].split(".")[1],
        "url": f"{where}/{name}.zip",
        "sha256": side["sha256"],
        "bytes": side["bytes"],
    })
open(f"{out}/parts.txt", "w").write("\n".join(parts) + "\n")
json.dump(entries, sys.stdout, indent=1)
sys.stdout.write("\n")
PY
echo "$out/../catalogue-$family.json: $(wc -l < "$out/entries.txt" | tr -d ' ') lenses"
