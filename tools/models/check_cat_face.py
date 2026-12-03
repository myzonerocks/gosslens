"""Runs the cat face landmark model over cat photos from the pinned AP-10K
subset, cropping each face from the annotated eyes and nose, and writes a PNG
per photo with every landmark numbered, so the CatFLW index layout the engine
relies on can be read off the model's own output."""
import io
import json
import sys
import zipfile
import numpy as np
from PIL import Image, ImageDraw
from ai_edge_litert.interpreter import Interpreter

subset, model_path, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
it = Interpreter(model_path=model_path)
it.allocate_tensors()
inp = it.get_input_details()[0]
out = it.get_output_details()[0]
z = zipfile.ZipFile(subset)
manifest = json.loads(z.read("manifest.json"))
names = manifest["keypoint_names"]
done = 0
for entry in manifest["images"]:
    cats = [a for a in entry["animals"] if a["species"] == "cat"]
    if not cats or done >= 4:
        continue
    kp = cats[0]["keypoints"]
    pts = {names[i]: (kp[i * 3], kp[i * 3 + 1], kp[i * 3 + 2]) for i in range(len(names))}
    le, re, nose = pts["left_eye"], pts["right_eye"], pts["nose"]
    if min(le[2], re[2], nose[2]) <= 0:
        continue
    img = Image.open(io.BytesIO(z.read("images/" + entry["file"]))).convert("RGB")
    cx = (le[0] + re[0] + nose[0]) / 3
    cy = (le[1] + re[1] + nose[1]) / 3
    eye = ((le[0] - re[0]) ** 2 + (le[1] - re[1]) ** 2) ** 0.5
    side = max(eye * 2.6, 24) * 1.2
    box = (cx - side / 2, cy - side / 2, cx + side / 2, cy + side / 2)
    crop = img.crop(tuple(int(round(v)) for v in box)).resize((384, 384))
    x = (np.asarray(crop).astype(np.float32) / 255.0)[None]
    it.set_tensor(inp["index"], x)
    it.invoke()
    flat = it.get_tensor(out["index"])[0]
    draw = ImageDraw.Draw(crop)
    for i in range(len(flat) // 2):
        px, py = flat[i * 2] * 384, flat[i * 2 + 1] * 384
        draw.ellipse((px - 2, py - 2, px + 2, py + 2), fill=(255, 0, 0))
        draw.text((px + 3, py - 4), str(i), fill=(255, 255, 0))
    crop = crop.resize((768, 768))
    crop.save(f"{out_dir}/cat_face_{done}.png")
    print("wrote", f"{out_dir}/cat_face_{done}.png", entry["file"])
    done += 1
