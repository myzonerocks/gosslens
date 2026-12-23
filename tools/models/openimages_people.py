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
    "train": f"{BASE}/v5/train-annotations-object-segmentation.csv",
}

MASK_ZIPS = {
    "validation": "https://storage.googleapis.com/openimages/v5/validation-masks/validation-masks-%s.zip",
    "test": "https://storage.googleapis.com/openimages/v5/test-masks/test-masks-%s.zip",
    "train": "https://storage.googleapis.com/openimages/v5/train-masks/train-masks-%s.zip",
}

IMAGE_INDEX = {
    "validation": f"{BASE}/2018_04/validation/validation-images-with-rotation.csv",
    "test": f"{BASE}/2018_04/test/test-images-with-rotation.csv",
    "train": f"{BASE}/2018_04/train/train-images-boxable-with-rotation.csv",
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


def masks(split, wanted, skip=0, prefixes=None):
    """Which person masks to take, and the picture each belongs to. A set that
    is measured on must not be trained on, so a caller can step past the
    pictures an earlier run already took."""
    out = {}
    stepped_past = set()
    header = None
    for line in stream(MASKS[split]):
        row = next(csv.reader([line]))
        if header is None:
            header = {name: i for i, name in enumerate(row)}
            continue
        if row[header["LabelName"]] != PERSON:
            continue
        mask_path = row[header["MaskPath"]]
        # The masks are published in archives named by a mask's first
        # character, so a caller takes the archives it has room for.
        if prefixes and mask_path[0] not in prefixes:
            continue
        image_id = row[header["ImageID"]]
        if image_id in stepped_past:
            continue
        if image_id not in out:
            if len(stepped_past) < skip:
                stepped_past.add(image_id)
                continue
            if len(out) >= wanted:
                break
        out.setdefault(image_id, []).append(mask_path)
    return out


def fetch_masks(into, pictures, split, wanted, catalogue, skip=0, prefixes=None):
    """The person masks and the pictures they belong to, from the archives the
    dataset publishes them in."""
    import zipfile

    os.makedirs(into, exist_ok=True)
    os.makedirs(pictures, exist_ok=True)
    # A train archive is hundreds of megabytes, so it goes once it is read.
    keep_archive = split != "train"
    held = masks(split, wanted, skip, prefixes)
    listed = index(split, set(held))
    # The masks come in sixteen archives named by the first character of the
    # mask file, so only the archives the wanted masks live in are fetched.
    by_archive = {}
    for image_id, paths in held.items():
        for path in paths:
            by_archive.setdefault(path[0], set()).add((image_id, path))
    written = {}
    for first, members in sorted(by_archive.items()):
        # Kept rather than deleted, so a run that is interrupted resumes
        # where it stopped instead of fetching the same archive again.
        archive = os.path.join(into, f"masks-{first}.zip")
        if not os.path.exists(archive):
            url = MASK_ZIPS[split] % first
            try:
                urllib.request.urlretrieve(url, archive)
            except (urllib.error.URLError, TimeoutError, OSError):
                continue
        try:
            with zipfile.ZipFile(archive) as held_zip:
                names = set(held_zip.namelist())
                for image_id, path in members:
                    if path not in names:
                        continue
                    out_path = os.path.join(into, path)
                    if not os.path.exists(out_path):
                        with open(out_path, "wb") as out:
                            out.write(held_zip.read(path))
                    written.setdefault(image_id, []).append(path)
        except zipfile.BadZipFile:
            os.remove(archive)
            continue
        if keep_archive is False:
            os.remove(archive)
    kept = {}
    for image_id, paths in written.items():
        entry = listed.get(image_id)
        if entry is None:
            continue
        picture = os.path.join(pictures, f"{image_id}.jpg")
        if not os.path.exists(picture):
            try:
                with urllib.request.urlopen(entry["url"], timeout=30) as response:
                    held_picture = response.read()
            except (urllib.error.URLError, TimeoutError, OSError):
                continue
            if len(held_picture) < 2048:
                continue
            with open(picture, "wb") as out:
                out.write(held_picture)
        kept[image_id] = {
            "url": entry["flickr"] or entry["url"],
            "license": entry["license"],
            "author": entry["author"],
            "masks": paths,
        }
    with open(catalogue, "w") as out:
        json.dump(kept, out)
    return len(kept)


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


def fetch(into, split, wanted, catalogue):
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
    with open(catalogue, "w") as out:
        json.dump(written, out)
    return len(written)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--kind", choices=("faces", "masks"), default="faces")
    parser.add_argument("--pictures", metavar="DIR", help="where the pictures the masks belong to are written")
    parser.add_argument("--split", default="validation")
    parser.add_argument("--count", type=int, default=4000)
    parser.add_argument("--prefixes", default="", help="which published mask archives to take, by their first character")
    parser.add_argument("--skip", type=int, default=0, help="pictures to step past, so a measured set is not trained on")
    parser.add_argument("--plan", action="store_true")
    parser.add_argument("--fetch", metavar="DIR")
    parser.add_argument("--catalogue", metavar="FILE", help="where each picture's box, licence and author is written")
    args = parser.parse_args()
    if args.plan:
        boxed = faces(args.split, args.count)
        print(f"openimages_people: {len(boxed)} picture(s) hold a face big enough to learn from")
        return
    if args.fetch:
        catalogue = args.catalogue or os.path.join(os.path.dirname(args.fetch.rstrip("/")), f"{args.kind}.json")
        if args.kind == "masks":
            pictures = args.pictures or os.path.join(os.path.dirname(args.fetch.rstrip("/")), "matte-images")
            written = fetch_masks(args.fetch, pictures, args.split, args.count, catalogue, args.skip, set(args.prefixes) or None)
        else:
            written = fetch(args.fetch, args.split, args.count, catalogue)
        print(f"openimages_people: wrote {written} picture(s) under {args.fetch}, their rights in {catalogue}")
        return
    parser.print_help()


if __name__ == "__main__":
    main()
