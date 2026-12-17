<div align="center">

# Gosslens

**Real-time multimodal perception: one core behind a unified C ABI that connects any model to cameras, video, audio, text, screens and sensors, enabling understanding, creation and interaction.**

[![gates](https://github.com/myzonerocks/gosslens/actions/workflows/gates.yml/badge.svg)](https://github.com/myzonerocks/gosslens/actions/workflows/gates.yml)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE.md)
[![platforms](https://img.shields.io/badge/platforms-iOS%20%7C%20Android%20%7C%20Web-informational.svg)](#sdks)
[![on device](https://img.shields.io/badge/runs-100%25%20on%20device-success.svg)](#on-device)

[Install](#install) &nbsp;&middot;&nbsp; [What you get](#what-you-get) &nbsp;&middot;&nbsp; [SDKs](#sdks) &nbsp;&middot;&nbsp; [Contributing](CONTRIBUTING.md)

</div>

Point it at a camera, a clip or a screen and it tells you what is in every frame.
Draw on what it hands back and it composites your work into the picture. One
compiled core does the tracking, the segmentation, the retouching and the
capture, on iOS, Android and the web, and nothing ever leaves the device.

## Install

iOS and Android carry the compiled engine inside the package - an XCFramework, a
`.so` - so you add a coordinate and never run a build step. On web you add the
wrapper and host the prebuilt wasm engine from the release. Either way there is
no toolchain.

**iOS - Swift**

In Xcode, File > Add Package Dependencies, and paste the repository URL:

```
https://github.com/myzonerocks/gosslens
```

Xcode fills in the newest release for you. In a `Package.swift`, ask for the
same thing by naming the oldest version you support; SwiftPM resolves forward
to the newest release on its own:

```swift
// Package.swift
.package(url: "https://github.com/myzonerocks/gosslens", from: "0.18.0")
```

**Android - Kotlin**

```kotlin
// build.gradle.kts
implementation("io.github.avosa:gosslens:0.18.0")
```

**Web - TypeScript**

```sh
bun add @myzonerocks/gosslens
```

Then wire the render loop with the guide for your platform:
[iOS](sdk/swift/README.md), [Android](sdk/kotlin/README.md), [Web](sdk/ts/README.md),
or the [C SDK](sdk/c/README.md) for any other language with a C FFI.

## What you get

- **For agents** - one versioned record of everything the engine sees, an event stream, budgeted frame egress, and annotations an agent draws back into the frame. An [MCP server](docs/MCP.md) makes all of it tools a model can call, and lets it act: run a lens, write the values a lens reads, turn a tracker on, cut an edit, run an age check.
- **What the frame says** - text detection and recognition on the engine's own ONNX rail: oriented regions, reading order, and a track id that survives a frame.
- **Screens** - a display or a window is a source like any other, with the scale factor and desktop origin that put a coordinate back on a real pixel: ScreenCaptureKit, MediaProjection, or getDisplayMedia.
- **Spatial state** - which surface is the floor, where a thing fits and how much of that surface it leaves, a distance with the uncertainty its inputs carried, and the transform between two devices' origins.
- **Memory** - an on-device index over embeddings with the keyframe selection that decides what was worth remembering, and the search that finds it again.
- **Beauty and makeup** - smooth, whiten, reshape, lipstick, and blush, each a live 0-to-1 control.
- **Tracking** - multi-face, hands with gestures, full-body pose, and cats and dogs with their own face landmarks, plus selfie segmentation for virtual backgrounds.
- **Content analysis** - what a piece of content holds, as observations with their own uncertainty aggregated over time into whether a category is present, each naming the model behind it. A host can attach its own visual classifier and declare what each output means, and the engine feeds the camera to it. The engine measures; the consumer decides what it means. See [docs/CONTENT-ANALYSIS.md](docs/CONTENT-ANALYSIS.md).
- **Validation** - nothing this engine reports is calibrated, every reading is raw, and that is enforced rather than written down. See [docs/VALIDATION.md](docs/VALIDATION.md) for what a measurement has to be before it counts as one.
- **Age assurance** - a run over the tracked face that gates on quality, asks for a blink or a turn a picture cannot give, estimates age through a pinned or attached model, and answers pass, inconclusive or fail per threshold, keeping nothing about the face. See [docs/AGE-ASSURANCE.md](docs/AGE-ASSURANCE.md).
- **Automatic editing** - a track's beat grid read off its own audio, clips split into shots and scored, stills measured for quality and focus, and a published template format that cuts a set of media to music on the beat; the plan comes back as a cut list, or as a lens the engine draws itself. See [docs/EDIT-TEMPLATE-FORMAT.md](docs/EDIT-TEMPLATE-FORMAT.md).
- **Lenses** - the `.glens` format: scripted triggers, shader passes, glTF models, physics, and sprites that draw a host's own sources through a crop, authored once and run on every platform.
- **Your own models** - a lens bundles a TFLite or ONNX net and binds its outputs to parameters, masks, depth, or a drawn image, and an edit or an age check takes a model the same way; the ONNX engine is written from scratch here, with quantization, control flow, and inference that allocates nothing after load.
- **World and AR** - anchor content in space from ARKit, ARCore, or WebXR frames, and raycast a tap onto a scanned world mesh.
- **Capture** - photos, video, and multi-source compositing through each platform's native media APIs.

Every capability targets all three platforms; [docs/PARITY.md](docs/PARITY.md)
is the honest table of what is proven where.

## SDKs

| SDK | For | Package |
|---|---|---|
| **Swift** | iOS | SwiftPM, a checksummed XCFramework |
| **Kotlin** | Android | Maven Central `io.github.avosa:gosslens` |
| **TypeScript** | Web | npm `@myzonerocks/gosslens` |
| **C** | any language with a C FFI | `libgosslens`, static and shared, plus the server library on the tracking tier that each release attaches for linux and macOS |

The platform SDKs are thin wrappers over the same C ABI and share one operation
contract, so an effect behaves identically everywhere; [sdk/README.md](sdk/README.md)
is the index of all four. Full install and
render-loop steps live in each platform's guide above. A service in Go, Python
or Rust binds the C header the same way and links the server library, which
tracks faces and runs the inference rail with no screen.

## Documents

- [API.md](docs/API.md), the operation contract every SDK wraps
- [ARCHITECTURE.md](docs/ARCHITECTURE.md), what owns what and why
- [LENS-FORMAT.md](docs/LENS-FORMAT.md) and [PERCEPTION-FORMAT.md](docs/PERCEPTION-FORMAT.md), the
  two formats published for forking
- [MCP.md](docs/MCP.md), the engine as tools a model calls
- [AGE-ASSURANCE.md](docs/AGE-ASSURANCE.md), the age and liveness run and what it keeps, which is nothing
- [EDIT-TEMPLATE-FORMAT.md](docs/EDIT-TEMPLATE-FORMAT.md), how an automatic cut is paced
- [PARITY.md](docs/PARITY.md), what is proven on which platform
- [ROADMAP.md](docs/ROADMAP.md) and [CHANGELOG.md](CHANGELOG.md)
- [CLI.md](docs/CLI.md), the `gosslens` command: the headless authoring workflow
  from scaffold to signed archive and rendered preview

## On device

> [!NOTE]
> Everything runs on device. The engine makes no network calls and carries no
> analytics. A camera frame never leaves the process.

## License

Apache 2.0. See [LICENSE.md](LICENSE.md). Third-party components retain their own
licenses, recorded per component under `third_party/` and summarized in
[NOTICE.md](NOTICE.md).

## One shell

With [Nix](https://nixos.org/download) the repository's flake gives zig 0.17.1, bun, a JDK and ffmpeg at the pinned version, the same on a developer's machine and the runner, while the Swift SDK builds with the system's Xcode: `nix/ensure.sh develop` opens it, installing Nix first when the machine has none, `nix develop -c zig build gate` runs the gate the way CI does, and [direnv](https://direnv.net) opens the shell on `cd` through the tracked `.envrc`. `flake.lock` pins nixpkgs; move it with `nix flake update`. Without Nix, `tools/toolchain-sync` still pins zig by `.zigversion`.
