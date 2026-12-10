#!/usr/bin/env python3
"""Runs an exported classifier over a labelled corpus and writes the scores,
which is what turns a label order nobody documented into something measured.

The question this answers first is not accuracy. It is which output index means
what, for a net whose own metadata says LABEL_0 and LABEL_1. A binding resting
on a guess about that is a binding that reports the opposite of the truth and
never says so.
"""

import argparse
import csv
import json
import os
import sys


def labels_of(root):
    truth = {}
    with open(os.path.join(root, "ATTRIBUTION.tsv")) as handle:
        for row in csv.DictReader(handle, delimiter="\t"):
            truth[row["file"]] = {n for n in row["labels"].split(",") if n}
    return truth


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True, help="the model id to run")
    parser.add_argument("--data", required=True)
    parser.add_argument("--out", required=True, help="JSON of {file: [score per output]}")
    parser.add_argument("--size", type=int, default=224)
    parser.add_argument("--range", choices=["unit", "symmetric"], default="symmetric")
    parser.add_argument("--against", action="append", default=[],
                        help="a category to compare: prints the mean of each output over its "
                             "positives against its negatives, which is what names an index")
    args = parser.parse_args()

    import numpy as np
    import torch
    from PIL import Image
    from transformers import AutoModelForImageClassification

    # Torch rather than an ONNX runtime: this host's Python has no wheel for
    # one, and the question being answered is which output index means what,
    # which is a property of the model that its export carries unchanged.
    net = AutoModelForImageClassification.from_pretrained(args.model).eval()
    truth = labels_of(args.data)
    scores = {}
    for i, file in enumerate(sorted(truth)):
        path = os.path.join(args.data, file)
        if not os.path.exists(path):
            continue
        with Image.open(path) as image:
            image = image.convert("RGB").resize((args.size, args.size), Image.BILINEAR)
            pixels = np.asarray(image, dtype=np.float32) / 255.0
        if args.range == "symmetric":
            pixels = (pixels - 0.5) / 0.5
        pixels = np.transpose(pixels, (2, 0, 1))[None, ...]
        with torch.no_grad():
            logits = net(pixel_values=torch.from_numpy(pixels)).logits[0].numpy()
        # Softmax, so the numbers compare across images rather than drifting
        # with whatever scale the net happens to emit.
        shifted = logits - logits.max()
        exp = np.exp(shifted)
        scores[file] = (exp / exp.sum()).tolist()
        if (i + 1) % 100 == 0:
            print(f"  scored {i + 1}", flush=True)

    with open(args.out, "w") as handle:
        json.dump(scores, handle)
    print(f"wrote {args.out} over {len(scores)} images")

    for category in args.against:
        positives = [f for f in scores if category in truth[f]]
        negatives = [f for f in scores if category not in truth[f]]
        if not positives or not negatives:
            print(f"{category}: {len(positives)} positives, nothing to compare")
            continue
        width = len(next(iter(scores.values())))
        print(f"{category}: {len(positives)} positives against {len(negatives)} negatives")
        for index in range(width):
            on = sum(scores[f][index] for f in positives) / len(positives)
            off = sum(scores[f][index] for f in negatives) / len(negatives)
            print(f"  output {index}: {on:.4f} on positives, {off:.4f} on negatives, "
                  f"difference {on - off:+.4f}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
