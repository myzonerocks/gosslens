#!/usr/bin/env python3
"""The people corpora the engine trains its own models on, fetched the same way
its class set is: faces for the identity model, person masks for the instance
matte. The annotations are CC BY 4.0 and each picture carries its own CC BY 2.0
licence and author, which is written beside it so the rights travel with the
corpus rather than living in a memory.

Run with --plan to count what would be fetched, --fetch DIR to fetch it, and
--kind faces|masks to pick which corpus.
"""

import argparse
import csv
import io
import json
import os
import urllib.error
import urllib.request

BASE = "https://storage.googleapis.com/openimages"
MIRROR = "https://open-images-dataset.s3.amazonaws.com"

# Human face, for the identity model, and Person, for the instance matte.
FACE = "/m/0dzct"
PERSON = "/m/01g317"

BOXES = {
    "validation": f"{BASE}/v5/validation-annotations-bbox.csv",
    "test": f"{BASE}/v5/test-annotations-bbox.csv",
}

MASKS = {
    "validation": f"{BASE}/v5/validation-annotations-object-segmentation.csv",
    "test": f"{BASE}/v5/test-annotations-object-segmentation.csv",
}

MASK_ZIPS = "https://storage.googleapis.com/openimages/v5/validation-masks/validation-masks-%s.zip"

IMAGE_INDEX = {
    "validation": f"{BASE}/2018_04/validation/validation-images-with-rotation.csv",
    "test": f"{BASE}/2018_04/test/test-images-with-rotation.csv",
}


def stream(url):
    with urllib.request.urlopen(url) as response:
        for line in io.TextIOWrapper(response, encoding="utf-8"):
            yield line


def faces(split, wanted):
    """The largest face box in each picture that holds one."""
    out = {}
    header = None
    for line in stream(BOXES[split]):
        row = next(csv.reader([line]))
        if header is None:
            header = {name: i for i, name in enumerate(row)}
            continue
        if row[header["LabelName"]] != FACE:
            continue
        image_id = row[header["ImageID"]]
        box = [float(row[header[name]]) for name in ("XMin", "XMax", "YMin", "YMax")]
        across = (box[1] - box[0]) * (box[3] - box[2])
        # A face smaller than a thumbnail carries no detail to learn from.
        if across < 0.01:
            continue
        held = out.get(image_id)
        if held is None or across > held[1]:
            out[image_id] = (box, across)
        if len(out) >= wanted * 2:
            break
    return {image_id: box for image_id, (box, _) in out.items()}


def index(split, ids):
    """The url, author and licence of each wanted picture."""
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


def fetch(into, split, wanted):
    os.makedirs(into, exist_ok=True)
    boxed = faces(split, wanted)
    listed = index(split, set(boxed))
    written = {}
    for image_id, box in boxed.items():
        if len(written) >= wanted:
            break
        held = listed.get(image_id)
        if held is None:
            continue
        path = os.path.join(into, f"{image_id}.jpg")
        if not os.path.exists(path):
            try:
                with urllib.request.urlopen(held["url"], timeout=30) as response:
                    picture = response.read()
            except (urllib.error.URLError, TimeoutError, OSError):
                continue
            if len(picture) < 2048:
                continue
            with open(path, "wb") as out:
                out.write(picture)
        written[image_id] = {
            "url": held["flickr"] or held["url"],
            "license": held["license"],
            "author": held["author"],
            "box": box,
        }
    with open(os.path.join(os.path.dirname(into.rstrip("/")), "faces.json"), "w") as out:
        json.dump(written, out)
    return len(written)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--kind", choices=("faces",), default="faces")
    parser.add_argument("--split", default="validation")
    parser.add_argument("--count", type=int, default=4000)
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--fetch", metavar="DIR")
    args = parser.parse_args()
    if args.plan:
        boxed = faces(args.split, args.count)
        print(f"openimages_people: {len(boxed)} picture(s) hold a face big enough to learn from")
        return
    if args.fetch:
        written = fetch(args.fetch, args.split, args.count)
        print(f"openimages_people: wrote {written} picture(s) under {args.fetch} with their rights beside them")
        return
    parser.print_help()


if __name__ == "__main__":
    main()
