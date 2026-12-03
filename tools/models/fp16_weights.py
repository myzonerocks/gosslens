"""Stores every large float32 weight tensor of a TFLite model as float16
behind a DEQUANTIZE op, the shape the TensorFlow converter emits for
float16 quantization, leaving inputs, outputs and activations float32."""
import sys
import numpy as np
import flatbuffers
from tensorflow.lite.python import schema_py_generated as schema

src, dst = sys.argv[1], sys.argv[2]
data = open(src, "rb").read()
model = schema.ModelT.InitFromObj(schema.Model.GetRootAsModel(data, 0))
F32, F16 = schema.TensorType.FLOAT32, schema.TensorType.FLOAT16
codes = model.operatorCodes
deq_code = None
for i, c in enumerate(codes):
    bc = c.builtinCode if c.builtinCode else c.deprecatedBuiltinCode
    if bc == schema.BuiltinOperator.DEQUANTIZE:
        deq_code = i
if deq_code is None:
    c = schema.OperatorCodeT()
    c.builtinCode = schema.BuiltinOperator.DEQUANTIZE
    c.deprecatedBuiltinCode = schema.BuiltinOperator.DEQUANTIZE
    c.version = 1
    codes.append(c)
    deq_code = len(codes) - 1
converted = 0
saved = 0
for sg in model.subgraphs:
    consumers = {}
    for oi, op in enumerate(sg.operators):
        for ti in op.inputs:
            consumers.setdefault(ti, []).append(oi)
    io = set(sg.inputs) | set(sg.outputs)
    new_ops = []
    for ti, t in enumerate(list(sg.tensors)):
        if t.type != F32 or ti in io or t.buffer == 0 or ti not in consumers:
            continue
        buf = model.buffers[t.buffer]
        if buf.data is None or len(buf.data) < 4 * 1024:
            continue
        w = np.frombuffer(bytes(buf.data), dtype=np.float32)
        h = w.astype(np.float16)
        if not np.all(np.isfinite(h)):
            continue
        f32 = schema.TensorT()
        f32.shape = t.shape
        f32.type = F32
        f32.buffer = 0
        name = t.name if isinstance(t.name, (bytes, bytearray)) else t.name.encode()
        f32.name = name + b"_dequantized"
        sg.tensors.append(f32)
        new_index = len(sg.tensors) - 1
        t.type = F16
        buf.data = np.frombuffer(h.tobytes(), dtype=np.uint8).tolist()
        for oi in consumers[ti]:
            op = sg.operators[oi]
            op.inputs = [new_index if x == ti else x for x in op.inputs]
        d = schema.OperatorT()
        d.opcodeIndex = deq_code
        d.inputs = [ti]
        d.outputs = [new_index]
        d.builtinOptionsType = schema.BuiltinOptions.DequantizeOptions
        d.builtinOptions = schema.DequantizeOptionsT()
        new_ops.append((min(consumers[ti]), d))
        converted += 1
        saved += w.nbytes - h.nbytes
    for pos, d in sorted(new_ops, key=lambda x: -x[0]):
        sg.operators.insert(pos, d)
b = flatbuffers.Builder(1 << 20)
b.Finish(model.Pack(b), b"TFL3")
open(dst, "wb").write(b.Output())
print(f"converted {converted} weight tensors, saved {saved / 1e6:.1f} MB")
