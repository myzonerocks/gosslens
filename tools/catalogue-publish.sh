#!/bin/sh
# Zips every packaged lens of one catalogue family the way a client fetches it and writes the
# catalogue the api serves: id, name, family, url, sha256 and bytes per lens, each url under
# the release given. usage: tools/catalogue-publish.sh <family-dir> <release-url> [out-dir]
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
entries = []
for name in open(f"{out}/entries.txt").read().split():
    side = json.load(open(f"{out}/{name}.json"))
    manifest = json.load(open(f"lenses/{family}/{name}/manifest.json"))
    entries.append({
        "id": name,
        "name": manifest["display_name"],
        "family": manifest["id"].split(".")[1],
        "url": f"{release}/{name}.zip",
        "sha256": side["sha256"],
        "bytes": side["bytes"],
    })
json.dump(entries, sys.stdout, indent=1)
sys.stdout.write("\n")
PY
echo "$out/../catalogue-$family.json: $(wc -l < "$out/entries.txt" | tr -d ' ') lenses"
