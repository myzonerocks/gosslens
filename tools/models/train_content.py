#!/usr/bin/env python3
"""Fine-tunes the engine's own multi-label content classifier and exports it to
ONNX, so the categories no permissively licensed checkpoint covers are carried
by weights that are ours.

The backbone is Apache-2.0 and the training set comes from openimages_set.py,
whose annotations are CC BY 4.0 and images CC BY 2.0. The result is one net
reporting many categories rather than a dozen scavenged uploads, and its
licence is ours to state.

A multi-label head, not a softmax: a picture can hold a weapon and a fire at
once, and a distribution over categories would make them compete. The loss is
per-category, and so is the threshold a consumer compares against.
"""

import argparse
import csv
import os
import sys

BACKBONE = "google/vit-base-patch16-224-in21k"  # Apache-2.0


def labels_of(root):
    """The declared category list, in the one order the binding will carry."""
    names = set()
    with open(os.path.join(root, "ATTRIBUTION.tsv")) as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            for name in row["labels"].split(","):
                if name:
                    names.add(name)
    return sorted(names)


def build(root, labels, size):
    import torch
    from PIL import Image

    items = []
    with open(os.path.join(root, "ATTRIBUTION.tsv")) as handle:
        for row in csv.DictReader(handle, delimiter="\t"):
            path = os.path.join(root, row["file"])
            if os.path.exists(path):
                items.append((path, set(row["labels"].split(","))))

    index = {name: i for i, name in enumerate(labels)}

    class Set(torch.utils.data.Dataset):
        def __len__(self):
            return len(items)

        def __getitem__(self, at):
            path, names = items[at]
            with Image.open(path) as image:
                image = image.convert("RGB").resize((size, size), Image.BILINEAR)
                pixels = torch.frombuffer(image.tobytes(), dtype=torch.uint8).clone()
            pixels = pixels.view(size, size, 3).permute(2, 0, 1).float() / 255.0
            # The symmetric range the engine's own binding declares.
            pixels = (pixels - 0.5) / 0.5
            target = torch.zeros(len(labels))
            for name in names:
                if name in index:
                    target[index[name]] = 1.0
            return pixels, target

    return Set()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--data", required=True, help="a directory openimages_set.py --fetch wrote")
    parser.add_argument("--out", default=".models/content_classifier.onnx")
    parser.add_argument("--epochs", type=int, default=6)
    parser.add_argument("--batch", type=int, default=16)
    parser.add_argument("--lr", type=float, default=3e-4)
    parser.add_argument("--size", type=int, default=224)
    parser.add_argument("--labels-out", default=".models/content_classifier.labels")
    args = parser.parse_args()

    import torch
    from transformers import ViTModel

    labels = labels_of(args.data)
    if not labels:
        print("no labels in the training set; run openimages_set.py --fetch first")
        return 1
    print(f"training {len(labels)} categories: {' '.join(labels)}")

    data = build(args.data, labels, args.size)
    if len(data) < len(labels) * 20:
        print(f"only {len(data)} images for {len(labels)} categories; fetch the train split, not validation")
        return 1

    device = "mps" if torch.backends.mps.is_available() else "cpu"
    backbone = ViTModel.from_pretrained(BACKBONE, add_pooling_layer=False)
    # The backbone is frozen: a few thousand images move a head honestly and
    # move a whole transformer into overfitting.
    for parameter in backbone.parameters():
        parameter.requires_grad = False
    head = torch.nn.Linear(backbone.config.hidden_size, len(labels))

    class Net(torch.nn.Module):
        def __init__(self):
            super().__init__()
            self.backbone = backbone
            self.head = head

        def forward(self, pixels):
            hidden = self.backbone(pixel_values=pixels).last_hidden_state[:, 0]
            return self.head(hidden)

    net = Net().to(device)
    loader = torch.utils.data.DataLoader(data, batch_size=args.batch, shuffle=True)
    loss_of = torch.nn.BCEWithLogitsLoss()
    optimizer = torch.optim.AdamW(head.parameters(), lr=args.lr)

    for epoch in range(args.epochs):
        total = 0.0
        seen = 0
        for pixels, target in loader:
            pixels, target = pixels.to(device), target.to(device)
            optimizer.zero_grad()
            loss = loss_of(net(pixels), target)
            loss.backward()
            optimizer.step()
            total += float(loss) * pixels.shape[0]
            seen += pixels.shape[0]
        print(f"epoch {epoch + 1}: loss {total / max(seen, 1):.4f}", flush=True)

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    net = net.to("cpu").eval()
    example = torch.zeros(1, 3, args.size, args.size)
    # The legacy path: the dynamo one writes weights as external data with no
    # sidecar beside them, which produces a file that looks like a model and
    # holds none of it.
    torch.onnx.export(
        net,
        example,
        args.out,
        input_names=["pixels"],
        output_names=["logits"],
        opset_version=17,
        dynamo=False,
    )
    with open(args.labels_out, "w") as handle:
        for name in labels:
            handle.write(name + "\n")
    print(f"wrote {args.out} and {args.labels_out}")
    print("the outputs are logits, so the binding reads them with the logistic map,")
    print("per category rather than as one distribution, and the calibration stays")
    print("raw until a corpus measures it")
    return 0


if __name__ == "__main__":
    sys.exit(main())
