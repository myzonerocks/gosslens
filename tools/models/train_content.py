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


def labels_of(root, floor):
    """The categories with enough annotated positives to train on, in the one
    order the binding will carry.

    A category below the floor is not trained and not reported. The train split
    runs from thousands of positives for one category down to three for
    another, and a head fitted to three examples has learnt the three rather
    than the category, which is worse than not covering it: a consumer reads a
    covered category as one the engine can see."""
    counts = {}
    with open(os.path.join(root, "ATTRIBUTION.tsv")) as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            for name in row["labels"].split(","):
                if name:
                    counts[name] = counts.get(name, 0) + 1
    for name in sorted(counts):
        mark = "trains" if counts[name] >= floor else "below the floor, not trained"
        print(f"  {name}: {counts[name]} positives, {mark}")
    return sorted(name for name, count in counts.items() if count >= floor)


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
    parser.add_argument("--floor", type=int, default=100,
                        help="positives a category needs before it is trained at all")
    parser.add_argument("--hold-out", type=float, default=0.2,
                        help="the share kept back, because a rate measured on what was trained "
                             "on is not a rate")
    args = parser.parse_args()

    import torch
    from transformers import ViTModel

    labels = labels_of(args.data, args.floor)
    if not labels:
        print("nothing met the positives floor, so nothing is trained")
        return 1
    print(f"training: {' '.join(labels)}")

    whole = build(args.data, labels, args.size)
    if len(whole) < len(labels) * 20:
        print(f"only {len(whole)} images for the categories above; fetch the train split")
        return 1
    # A share held back and never trained on, because a rate measured on the
    # pictures a head was fitted to is not a rate.
    held = max(1, int(len(whole) * args.hold_out))
    generator = torch.Generator().manual_seed(0)
    data, holdout = torch.utils.data.random_split(whole, [len(whole) - held, held], generator=generator)
    print(f"{len(data)} images to train on, {len(holdout)} held back")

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

    # What it does on pictures it never saw, which is the only number worth
    # carrying forward, reported per category because an average over
    # categories hides the one that learnt nothing.
    net.eval()
    found = [0] * len(labels)
    total = [0] * len(labels)
    with torch.no_grad():
        for pixels, target in torch.utils.data.DataLoader(holdout, batch_size=args.batch):
            scored = torch.sigmoid(net(pixels.to(device))).cpu()
            for row, truth in zip(scored, target):
                for i in range(len(labels)):
                    if truth[i] > 0.5:
                        total[i] += 1
                        if row[i] >= 0.5:
                            found[i] += 1
    print("held back, at a threshold of a half:")
    for i, name in enumerate(labels):
        rate = found[i] / total[i] if total[i] else 0.0
        print(f"  {name}: {found[i]} of {total[i]} found, {rate:.3f}")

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
