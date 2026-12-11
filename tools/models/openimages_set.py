#!/usr/bin/env python3
"""Builds the training set for the engine's own content classifier from Open
Images V7, whose annotations are CC BY 4.0 and whose images are CC BY 2.0.

Only human-verified image-level labels are kept: the machine-generated ones are
a different claim and nothing reported to a consumer should rest on them. Every
image's author and licence URL are written beside it so NOTICE can attribute
what the weights were trained on.

Run with --classes to see the declared set, --plan to count what would be
fetched without fetching it, and --fetch to download.
"""

import argparse
import csv
import hashlib
import io
import os
import sys
import urllib.request

BASE = "https://storage.googleapis.com/openimages"

# The declared class set, by Open Images machine id. A class is an object, not
# a finding: Razor is not self-harm and Hunting is not cruelty, so each maps to
# what the picture holds and the taxonomy's context classes do the rest.
CLASSES = {
    # Firearms and blades, which have no permissively licensed checkpoint
    # anywhere, which is why we train our own rather than call a slot open.
    "/m/0gxl3": "weapon.handgun",
    "/m/06c54": "weapon.rifle",
    "/m/06nrc": "weapon.shotgun",
    "/m/083kb": "weapon.other",
    "/m/04ctx": "weapon.knife",
    "/m/02gzp": "weapon.knife",
    "/m/06y5r": "weapon.knife",
    "/m/0ct4f": "weapon.ordnance",
    "/m/04ylt": "weapon.ordnance",
    # Goods a place regulates by age.
    "/m/09k76": "regulated.tobacco",
    "/m/09k5z": "regulated.tobacco",
    "/m/02vlckk": "regulated.tobacco",
    "/m/07ly_": "regulated.tobacco",
    "/m/02vxs3q": "regulated.tobacco",
    "/m/054yc0": "regulated.drugs",
    "/m/012ysf": "regulated.drugs",
    "/m/01599": "regulated.alcohol",
    "/m/081qc": "regulated.alcohol",
    "/m/024g6": "regulated.alcohol",
    "/m/01lq3": "regulated.gambling",
    "/m/034dj": "regulated.gambling",
    "/m/05r1j": "regulated.gambling",
    "/m/077hz": "regulated.gambling",
    # Injury, and the medical framing without which it decides nothing.
    "/m/019jw": "violence.blood",
    "/m/02kh4w": "violence.blood",
    "/m/0cd25": "context.medical",
    "/m/0hpnr": "context.medical",
    "/m/073g6": "context.medical",
    "/m/012n7d": "context.medical",
    "/m/01p2q5": "context.medical",
    # Hazards, which a scientific or industrial consumer wants as much as a
    # social one, and which the same net can carry.
    "/m/02_41": "hazard.fire",
    "/m/0fjy1": "hazard.fire",
    "/m/06q40": "hazard.smoke",
    "/m/0dbtv": "hazard.flood",
    "/m/098pd": "hazard.structural",
    "/m/02r97": "hazard.structural",
    "/m/06lml": "hazard.structural",
    # Danger to the person in frame.
    "/m/014zdl": "danger.activity",
    "/m/01rwk": "danger.activity",
    "/m/01f2hr": "danger.activity",
    "/m/0gms8": "danger.activity",
    "/m/0z71l": "danger.activity",
}

HUMAN_LABELS = {
    "train": f"{BASE}/v7/oidv7-train-annotations-human-imagelabels.csv",
    "validation": f"{BASE}/v5/validation-annotations-human-imagelabels.csv",
    "test": f"{BASE}/v5/test-annotations-human-imagelabels.csv",
}

IMAGE_INDEX = {
    "train": f"{BASE}/2018_04/train/train-images-boxable-with-rotation.csv",
    "validation": f"{BASE}/2018_04/validation/validation-images-with-rotation.csv",
    "test": f"{BASE}/2018_04/test/test-images-with-rotation.csv",
}


def stream(url):
    with urllib.request.urlopen(url) as response:
        for line in io.TextIOWrapper(response, encoding="utf-8"):
            yield line


def positives(split):
    """Image ids with a human-verified positive for a declared class."""
    wanted = set(CLASSES)
    found = {}
    header = True
    for line in stream(HUMAN_LABELS[split]):
        if header:
            header = False
            continue
        parts = line.rstrip("\n").split(",")
        if len(parts) < 4:
            continue
        image_id, label, confidence = parts[0], parts[2], parts[3]
        if label not in wanted or confidence != "1":
            continue
        found.setdefault(image_id, set()).add(CLASSES[label])
    return found


# The dataset's own mirror. The annotation index points at Flickr, and most of
# those links have rotted: a validation pass fetched 89 of 1001. The mirror is
# the same images under the same licence and it answers for all of them, so the
# Flickr entry is kept only for the author and licence it records.
MIRROR = "https://open-images-dataset.s3.amazonaws.com"


def index(split, ids):
    """The url, author and licence of each wanted image."""
    out = {}
    header = None
    for line in stream(IMAGE_INDEX[split]):
        row = next(csv.reader([line]))
        if header is None:
            header = {name: i for i, name in enumerate(row)}
            continue
        image_id = row[header["ImageID"]]
        if image_id not in ids:
            continue
        out[image_id] = {
            "url": f"{MIRROR}/{split}/{image_id}.jpg",
            "flickr": row[header.get("OriginalURL", 2)],
            "author": row[header.get("Author", 5)] if "Author" in header else "",
            "license": row[header.get("License", 6)] if "License" in header else "",
        }
    return out


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--split", default="validation", choices=sorted(HUMAN_LABELS))
    parser.add_argument("--classes", action="store_true")
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--fetch", metavar="DIR")
    args = parser.parse_args()

    if args.classes:
        for machine_id, name in sorted(CLASSES.items(), key=lambda kv: kv[1]):
            print(f"{machine_id}\t{name}")
        return 0

    found = positives(args.split)
    by_class = {}
    for labels in found.values():
        for name in labels:
            by_class[name] = by_class.get(name, 0) + 1
    print(f"{args.split}: {len(found)} images carry a human-verified positive")
    for name in sorted(by_class):
        print(f"  {name}\t{by_class[name]}")
    if args.plan or not args.fetch:
        return 0

    located = index(args.split, set(found))
    os.makedirs(args.fetch, exist_ok=True)
    attribution = open(os.path.join(args.fetch, "ATTRIBUTION.tsv"), "w")
    attribution.write("file\tlabels\tauthor\tlicense\tsource\n")
    kept = 0
    for image_id, info in located.items():
        url = info["url"]
        if not url:
            continue
        try:
            with urllib.request.urlopen(url, timeout=20) as response:
                body = response.read()
        except Exception:
            continue
        digest = hashlib.sha256(body).hexdigest()[:16]
        name = f"{image_id}-{digest}.jpg"
        with open(os.path.join(args.fetch, name), "wb") as handle:
            handle.write(body)
        # The attribution records where the image came from originally, not
        # the mirror it was fetched through: the licence is the photographer's.
        attribution.write(
            f"{name}\t{','.join(sorted(found[image_id]))}\t{info['author']}\t{info['license']}\t{info.get('flickr', url)}\n"
        )
        kept += 1
        if kept % 200 == 0:
            print(f"  fetched {kept}", flush=True)
    attribution.close()
    print(f"fetched {kept} images into {args.fetch}, each attributed in ATTRIBUTION.tsv")
    return 0


if __name__ == "__main__":
    sys.exit(main())
