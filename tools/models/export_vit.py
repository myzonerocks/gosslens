#!/usr/bin/env python3
"""Exports a vision-transformer classifier to ONNX and prints what its labels
actually are, because a label order a name implies is not a label order a
binding can rest on.

The logits come out raw. How they are read is the binding's business, declared
once by whoever knows what the net was trained to say.
"""

import argparse
import sys


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--size", type=int, default=224)
    args = parser.parse_args()

    import torch
    from transformers import AutoConfig, AutoModelForImageClassification

    config = AutoConfig.from_pretrained(args.model)
    net = AutoModelForImageClassification.from_pretrained(args.model).eval()
    print(f"{args.model}: labels {config.id2label}")
    size = getattr(config, "image_size", args.size) or args.size
    print(f"{args.model}: input {size} square, {config.num_labels} labels")

    class Logits(torch.nn.Module):
        def __init__(self, inner):
            super().__init__()
            self.inner = inner

        def forward(self, pixels):
            return self.inner(pixel_values=pixels).logits

    example = torch.zeros(1, 3, size, size)
    with torch.no_grad():
        torch.onnx.export(
            Logits(net),
            example,
            args.out,
            input_names=["pixels"],
            output_names=["logits"],
            opset_version=17,
            dynamo=False,
        )
    print(f"wrote {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
