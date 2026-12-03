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

## Request text for the non-commercial exceptions

We note this when a commercial deployment of the pet face models is
planned; until then the files ship under the exception above.

> We build Gosslens, an open-source real-time creative engine. We ship your
> dog and cat face landmark weights as pinned, attributed model files so the
> engine's pet tracker can read an animal's face. We would like to license
> those weights for commercial use in products built on the engine. 
