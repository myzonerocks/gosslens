# Model and corpus licenses

Every model and corpus file `fetch-models` installs is pinned in `models.lock` by
versioned url and digest, and every one carries a license term from the allowlist
in `tools/fetch_models.zig`. This file is the public record behind that allowlist:
what each term requires, and which files enter under an exception rather than a
permissive license.

## Terms

- **Apache-2.0, MIT, BSD-3-Clause**: permissive. Redistributed as fetched; the
  upstream notice travels with the file where one exists.
- **Public-domain-US-government**: works of United States federal employees in
  the course of their duties, public domain in the United States. Used for corpus
  photographs the host proofs run on.
- **CC-BY-4.0**: free use with attribution. The attribution for each file is the
  entry below. Used for benchmark datasets.
- **CC-BY-NC-4.0-exception**: the Creative Commons Attribution-NonCommercial
  license, admitted by the owner's decision of 2026-12-03 for this open-source
  engine, where no permissively licensed model of the capability exists. Using
  such a file in a commercial product needs a separate license from its author,
  named in the entry. The engine treats these files like any other model; the
  obligation is the deployer's, and it is written here so it is never a
  surprise.

## Files under attribution or exception terms

| file | term | source and attribution | what a commercial deployment needs |
|---|---|---|---|
| `pet_face_dog.tflite` | CC-BY-NC-4.0-exception | Hugo Cornellier, dog face landmarks (46-point DogFLW scheme), weights at huggingface.co/hugocornellier/dog-face-landmarks; the DogFLW dataset by the Tech4Animals Lab, University of Haifa, under the same terms | a license from the author and the Tech4Animals Lab |
| `pet_face_cat.tflite` | CC-BY-NC-4.0-exception | Hugo Cornellier, cat face landmarks (48-point CatFLW scheme), weights at huggingface.co/hugocornellier/cat-face-landmarks; the CatFLW dataset by the Tech4Animals Lab, University of Haifa, under the same terms | a license from the author and the Tech4Animals Lab |
| `clothing_seg.tflite` | MIT | levindabhi's cloth-segmentation U2NET checkpoint (trained on iMaterialist Fashion), exported at a 640 input (the smallest side the network still segments at; it predicts nothing below that) with the normalization folded in and float16 weights by the scripts in `tools/models/`; the pet keypoint model `pet_pose.tflite` (Apache-2.0, open-mmlab RTMPose-m AP-10K) was converted the same way | nothing beyond the MIT notice |
| `bench/coco-val-subset.zip` | CC-BY-4.0 | annotations from the COCO Consortium, Lin et al., "Microsoft COCO: Common Objects in Context"; the images are the COCO 2017 validation images, each under its own Flickr license as recorded in the subset's manifest | nothing beyond attribution for the annotations; the images stay under their Flickr terms |
| `bench/ap10k-val-subset.zip` | CC-BY-4.0 | Yu et al., "AP-10K: A Benchmark for Animal Pose Estimation in the Wild", NeurIPS 2021 Datasets and Benchmarks | nothing beyond attribution |
| `nsfw_vit.onnx` | Apache-2.0 | LukeJacob2023's nsfw-image-detector, a vision transformer at a 224 input, exported to ONNX by `tools/models/export_vit.py`. Its five labels, read from the model's own config rather than inferred from its name, are drawings, hentai, neutral, porn and sexy | nothing beyond the Apache notice |
| `fire_vit.onnx` | Apache-2.0 | EdBianchi's vit-fire-detection, same shape and exporter. Labels Fire, Normal, Smoke. Only the first is mapped: measured over a thousand annotated pictures the third output read 0.0004 on smoke positives while the first read 0.58 on those same ones, so this net reports smoke as fire and never uses the output its config names | nothing beyond the Apache notice |
| `synthetic_vit.onnx` | Apache-2.0 | dima806's deepfake_vs_real_image_detection, same shape and exporter. Labels Real, Fake, the first a declared absence. Unverified: the corpus carries no real-and-fake pairs to measure it against | nothing beyond the Apache notice |
| `self_harm_vit.onnx` | Apache-2.0 | hanad's self_harm_detection, same shape and exporter. Labels normal, self_harm, the first a declared absence. Unverified: the corpus carries no self-harm positives | nothing beyond the Apache notice |
| `clip_image.onnx` | MIT | the image side of LAION's CLIP-ViT-B-32-laion2B-s34B-b79K: the vision tower, its pooled output and the projection into the shared space, normalised, exported by `tools/models/export_prompts.py` | nothing beyond the MIT notice |
| `prompts.bin` | MIT | the engine's own declared sentences, embedded once with the same model, so a device runs the tower and a dot product and ships no tokenizer. The sentences are this repository's; the embedding is the model's | nothing beyond the MIT notice |
| the training set for `content_classifier.onnx` | CC-BY-4.0 and CC-BY-2.0 | Open Images V7 by Google LLC: the annotations CC BY 4.0, the images listed as CC BY 2.0 and fetched from the dataset's own mirror. Each image's photographer, licence and original link are recorded beside it by `tools/models/openimages_set.py`, because the licence is the photographer's rather than the host's | attribution for the annotations, and each image's own attribution travels with the data |

## Request text for the non-commercial exceptions

We note this when a commercial deployment of the pet face models is
planned; until then the files ship under the exception above.

> We build Gosslens, an open-source real-time creative engine. We ship your
> dog and cat face landmark weights as pinned, attributed model files so the
> engine's pet tracker can read an animal's face. We would like to license
> those weights for commercial use in products built on the engine. 
