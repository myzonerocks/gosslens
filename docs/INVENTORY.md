# Inventory

Every subsystem and every adapter this engine carries, what each is for,
and the standards entries that govern it. A part's status is the weakest
of its entries, because a part is only as qualified as its least
qualified claim; a part governed by no published specification says so
rather than borrowing one.

This page is written by `zig build inventory`, which walks the tree and
reads `standards-register.json`. A directory nobody has described fails
that step, so the inventory cannot quietly fall behind the engine.

## Subsystems

| Part | What it is for | Standards entries | Status |
|---|---|---|---|
| `core/abi` | The C ABI every host calls, its structs frozen and its revision checked | `abi.c99` | qualified |
| `core/composite` | Blending, layering and the join between two shots | `w3c.compositing` | partial |
| `core/diag` | How the engine reports what it could not do | none: it implements no published specification | none |
| `core/edit` | The reel: rational time, plans, projects, transitions, captions and export cadence | `format.get`, `format.transition`, `gl-transitions`, `w3c.webvtt`, `editorial.otio`, `editorial.rational-time` | partial |
| `core/fx` | The OpenFX host: a plugin's lifecycle, the suites it is answered with and the frames it renders | `openfx.host` | partial |
| `core/geo` | Places and the world mesh a session anchors to | none: it implements no published specification | none |
| `core/graph` | The node graph a lens and a material are both expressed in | `format.glf` | qualified |
| `core/input` | Gestures a lens responds to | none: it implements no published specification | none |
| `core/lens` | The lens format, its runtime, its triggers and its animation | `format.glf`, `w3c.css-easing`, `w3c.web-animations` | partial |
| `core/material` | Material graphs, validated and lowered to a shader | `materialx` | partial |
| `core/math` | The arithmetic every other subsystem shares | none: it implements no published specification | none |
| `core/media` | Pictures, sound, containers, colour and the graphics formats read at the boundary | `ebu.r128`, `w3c.svg`, `lottie.animation`, `itu.bt709`, `iso.14496-12`, `itu.bt2100`, `itu.bs1770`, `academy.aces`, `openusd.stage`, `aswf.clf` | partial |
| `core/memory` | What an agent remembers across sessions | none: it implements no published specification | none |
| `core/nav` | Routes over a scanned world | none: it implements no published specification | none |
| `core/particles` | Particle systems and their fluid solver | none: it implements no published specification | none |
| `core/perception` | The perception record, its schema and what a snapshot carries | `format.gsp`, `goss.calibration` | qualified |
| `core/safety` | Taxonomy, evidence, calibration and the decision point that abstains | `security.ed25519` | qualified |
| `core/screen` | Screen capture and what a shared surface carries | none: it implements no published specification | none |
| `core/spatial` | Spatial anchors and the world a session places things in | none: it implements no published specification | none |
| `core/stroke` | Drawing on a frame and on a shared board | none: it implements no published specification | none |
| `core/text` | Text shaping, fonts and the words a lens draws | none: it implements no published specification | none |
| `core/tracking` | Face, hand, body, pet and object tracking, and the bundles they load from | none: it implements no published specification | none |

## Adapters

| Part | What it is for | Standards entries | Status |
|---|---|---|---|
| `adapters/android` | The JNI surface the Kotlin SDK calls | `abi.c99` | qualified |
| `adapters/angle` | The GL translation layer the web and desktop paths use | none: it implements no published specification | none |
| `adapters/asset` | Assets a package carries, read into what the renderer holds | `w3c.svg`, `lottie.animation`, `openusd.stage` | partial |
| `adapters/audio` | Audio playback through the platform's own device | `ebu.r128`, `itu.bs1770` | partial |
| `adapters/beauty` | The beauty and retouch pipeline | none: it implements no published specification | none |
| `adapters/bgfx` | The renderer: passes, shaders and the composite chain | `w3c.compositing` | partial |
| `adapters/gltf` | Models read at the boundary | `w3c.svg`, `lottie.animation`, `openusd.stage` | partial |
| `adapters/image` | The one CPU conversion authority between pixel formats | `itu.bt709`, `itu.bt2100`, `academy.aces`, `aswf.clf` | partial |
| `adapters/media` | Recording, decoding and muxing through each platform's own codecs | `iso.14496-12` | partial |
| `adapters/physics` | Rigid bodies and cloth | none: it implements no published specification | none |
| `adapters/screen` | Capturing another window or display | none: it implements no published specification | none |
| `adapters/script` | The script engine a lens behaviour runs in | `format.glf` | qualified |
| `adapters/tracking` | The inference runtimes the trackers and classifiers run on | `format.gsp`, `goss.calibration` | qualified |
