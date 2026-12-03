"""Exports the MIT clothing segmentation network (levindabhi's U2NET
checkpoint) at a live-sized input with its normalization folded in, so the
engine feeds 0..1 pixels and reads four class logits per pixel."""
import sys
import torch

sys.path.insert(0, sys.argv[1])
from networks import U2NET  # noqa: E402

side = int(sys.argv[4]) if len(sys.argv) > 4 else 640
net = U2NET(in_ch=3, out_ch=4)
state = torch.load(sys.argv[2], map_location="cpu")
net.load_state_dict({(k[7:] if k.startswith("module.") else k): v for k, v in state.items()})
net.eval()


class Wrapped(torch.nn.Module):
    def __init__(self, inner):
        super().__init__()
        self.inner = inner

    def forward(self, x):
        out = self.inner((x - 0.5) / 0.5)
        return out[0] if isinstance(out, (tuple, list)) else out


torch.onnx.export(Wrapped(net), torch.zeros(1, 3, side, side), sys.argv[3], input_names=["input"], output_names=["logits"], opset_version=13, dynamo=False)
print("exported", sys.argv[3])
