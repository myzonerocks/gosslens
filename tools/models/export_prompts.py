#!/usr/bin/env python3
"""Embeds the engine's declared prompt set and exports the image tower.

The sentences come from `zig build prompt-dump`, which prints the engine's own
declaration, so the table and the engine can never disagree about what question
was asked. Only the text side needs a tokenizer and it needs it once here, so a
device runs the image tower and a dot product and ships no tokenizer at all.

The model is CLIP ViT-B-32 trained on LAION-2B, MIT licensed.
"""

import argparse
import os
import struct
import subprocess
import sys

MODEL = "laion/CLIP-ViT-B-32-laion2B-s34B-b79K"

# Magic, then the row count, the dimension, and the rows as little-endian f32.
# A reader checks the magic and the dimension before it believes a byte.
MAGIC = b"GOSSPRMT"
VERSION = 1


def sentences(repo):
    out = subprocess.run(
        ["zig", "build", "prompt-dump"],
        cwd=repo,
        capture_output=True,
        text=True,
        check=True,
    )
    rows = []
    for line in (out.stderr + out.stdout).splitlines():
        parts = line.rstrip("\n").split("\t")
        if len(parts) != 3 or parts[1] not in ("present", "absent"):
            continue
        rows.append((parts[0], parts[1] == "present", parts[2]))
    return rows


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default=".")
    parser.add_argument("--out", default=".models/prompts.bin")
    parser.add_argument("--image-out", default=".models/clip_image.onnx")
    args = parser.parse_args()

    rows = sentences(args.repo)
    if not rows:
        print("prompt-dump printed nothing; is the step wired in build.zig?")
        return 1
    print(f"embedding {len(rows)} sentences across {len({r[0] for r in rows})} categories")

    import torch
    from transformers import CLIPModel, CLIPProcessor

    model = CLIPModel.from_pretrained(MODEL).eval()
    processor = CLIPProcessor.from_pretrained(MODEL)

    with torch.no_grad():
        tokens = processor(text=[r[2] for r in rows], return_tensors="pt", padding=True)
        # The projection written out rather than get_text_features, which
        # returns a different shape across versions: the text tower, its
        # pooled output, then the projection into the shared space.
        pooled = model.text_model(**tokens).pooler_output
        features = model.text_projection(pooled)
        # Normalised once here, so the runtime comparison is a dot product and
        # not a cosine with a division per category per frame.
        features = features / features.norm(dim=-1, keepdim=True)

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    dim = features.shape[1]
    with open(args.out, "wb") as handle:
        handle.write(MAGIC)
        handle.write(struct.pack("<III", VERSION, len(rows), dim))
        for row, (_, present, _) in zip(features, rows):
            handle.write(struct.pack("<I", 1 if present else 0))
            handle.write(struct.pack(f"<{dim}f", *row.tolist()))
    print(f"wrote {args.out}: {len(rows)} rows of {dim}")

    class ImageTower(torch.nn.Module):
        def __init__(self, clip):
            super().__init__()
            self.clip = clip

        def forward(self, pixels):
            # The projection written out rather than get_image_features, which
            # returns a different shape across versions: the vision tower, its
            # pooled output, then the projection into the shared space.
            pooled = self.clip.vision_model(pixel_values=pixels).pooler_output
            features = self.clip.visual_projection(pooled)
            return features / features.norm(dim=-1, keepdim=True)

    tower = ImageTower(model).eval()
    example = torch.zeros(1, 3, 224, 224)
    with torch.no_grad():
        # The legacy path, not the dynamo one: dynamo wrote 201 of 214 weight
        # tensors as external data with no sidecar beside them, which produced
        # a 1.4 MB file that looks like a model and holds no weights.
        torch.onnx.export(
            tower,
            example,
            args.image_out,
            input_names=["pixels"],
            output_names=["embedding"],
            opset_version=17,
            dynamo=False,
        )
    print(f"wrote {args.image_out}")
    mean = processor.image_processor.image_mean
    std = processor.image_processor.image_std
    print(f"the binding's input mean is {mean} and its deviation {std}, at 224 square")
    print("the output is one normalised embedding, so a category's score is the")
    print("best dot product among its present sentences less the best among its")
    print("absent ones, and the calibration stays raw until a corpus measures it")
    return 0


if __name__ == "__main__":
    sys.exit(main())
