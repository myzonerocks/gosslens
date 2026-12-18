# Architecture

Gosslens is one Zig camera engine with five thin bindings over a single
frozen C ABI: Swift for iOS, Kotlin for Android, TypeScript for the web, a C
SDK for any host with a C FFI, and the JNI bridge the Kotlin path rides. The
core owns portable engine behavior. Platform code owns only what the platform
has to own.

It is the whole rail, not a tracker: camera manipulation, face/hand/body
understanding, segmentation, world anchoring, physics-driven and scripted
lens content, beauty and makeup, capture and recording, a deterministic audio
mixer, and multi-source compositing, all behind that one ABI. Capability
growth reuses the rails below: the tracking module's model path, the lens
format's nodes and triggers, the bgfx graph. A new capability is a new model
or node on an existing seam, not new machinery.

The checked-out repository is the structural source of truth. New work extends
an existing boundary where one already exists. It does not move working code
into a cleaner-looking tree for its own sake.

## Shape

```text
include/gosslens.h          the single C ABI

core/
  abi/                      C ABI exports
  graph/                    frame graph, scheduling, pools, degradation
  lens/                     .glens parsing, triggers, animation, runtime
  material/                 node-based material graph lowered to shaders
  math/                     vectors, matrices, poses, color math
  tracking/                 engine-owned tracking models and logic
  particles/                GPU particles and SPH fluids
  nav/                      navmesh build and pathfinding
  stroke/                   screen brush and world-anchored AR brush
  composite/                multi-source layout and screen-share geometry
  geo/                      geofence membership math
  text/                     built-in bitmap font and rasterizer
  media/                    image codecs, audio mix and analysis, media contracts

adapters/
  android/                  Android/JNI bridge
  angle/                    ANGLE integration and support
  asset/                    asset boundary
  audio/                    miniaudio playback backend
  beauty/                   GPUPixel and beauty interop
  bgfx/                     rendering backend and shader plumbing
  gltf/                     cgltf asset loading
  image/                    CPU image operations over vendored libyuv
  media/                    portable codec/container and recording backends
  physics/                  Jolt rigid bodies, cloth, and hair behind a C shim
  script/                   sandboxed QuickJS lens scripting
  tracking/                 tracking/inference vendor boundary

sdk/
  swift/                    iOS API and platform-only backends
  kotlin/                   Android API and platform-only backends
  ts/                       web API and platform-only backends
  c/                        libgosslens and the C ABI header, full parity

lenses/
  reference/                reference .glens bundles
  shaders/                  lens/effect shaders
  validator/                .glens validation
  SPEC.md                   public lens-format contract

harness/                    desktop and conformance runners
third_party/                pinned vendor sources and metadata
tools/                      toolchain bootstrap and repository gates
docs/                       public project documentation
  API.md                    canonical public SDK naming/shape contract
docs/private/               local-only engineering material; never tracked
```

The media rail landed additively. It did not rename or relocate `adapters/image`,
`adapters/tracking`, `adapters/beauty`, `adapters/bgfx`, `core/tracking`,
`lenses/shaders`, or any other established subsystem, and the physics, script,
audio, composite, geo, stroke, and text subsystems followed the same rule.

## Ownership

The Zig core owns the frame graph, lens runtime, media model, scheduling,
resource lifetime, capability selection, degradation policy, timestamps,
packet descriptions, synchronization policy, the physics, audio, and composite
math, and portable behavior.

The SDKs own capture ingress, native GPU handles, native hardware media APIs,
platform world-tracking APIs, and the idiomatic Swift, Kotlin, and TypeScript
surfaces; the C SDK adds the direct ABI binding with no wrapper of its own. A
feature that can live in Zig does not belong in an SDK.

Vendor libraries are implementation details. Their types, allocators, threads,
exceptions, frames, packets, and lifecycle do not escape their adapter. The
public ABI contains Gosslens types only.

## Media

Gosslens owns its media contract. It does not wrap a general multimedia
framework.

`core/media/` owns Gosslens video/audio codec descriptions, packets, timebases,
timestamps, mux/demux contracts, backend selection, A/V synchronization,
capture-output orchestration, the still-image codecs (PNG, JPEG, GIF), and the
deterministic audio mix and analysis math.

`adapters/media/` owns portable codec and container bindings and the platform
recording and video-decode backends. Camera capture ingress stays under the SDK
trees. Targets link only the backends they require.

The preferred path is native and zero-copy:

```text
camera buffer -> graph/effects -> native/GPU consumer
```

CPU materialization is a fallback:

```text
camera/native buffer -> adapters/image -> libyuv -> CPU consumer
```

libyuv, vendored as part of the media rail, is the single CPU
image-conversion authority. CPU YUV/RGB conversion, scaling, and rotation go
through the existing `adapters/image/` boundary. Code must not grow a second
private converter in tracking, media, capture, or an SDK.
"Central" means one CPU conversion path. It does not mean every frame is copied
through libyuv.

The one deliberate exception is the tracking module's tensor sampler in
`core/tracking/sampler.zig`. It is a fused model-input sampler, not a general
pixel converter: it inverse-maps each output tensor pixel back into the source
and samples NV12 or RGBA bilinearly with rotation, letterboxing, and range
scaling in one pass that reads the frame once and allocates nothing. libyuv
cannot emit that shape, the sampler's color matrices come from
`core/math/color.zig`, and every tracking pipeline shares it. Routing it through
`adapters/image/` would force a full-frame conversion and copy onto the
per-frame path for no fidelity gain, so it stays separate by design.

## Capability rails

These capabilities ride existing seams rather than new machinery. Vendored
components ship pinned under `third_party/` with license metadata like every
other dependency and stay behind their adapters; engine-owned ones live in
`core/` behind the same lens nodes and ABI:

- Hand, body-pose, pet (a cat or dog found by an object detector, its body
  read by an animal keypoint model), segmentation, and gesture models run on
  the tracking module's inference rail, the same one the face pipeline uses. Creator
  models load through that rail's model-loading contract. The rail schedules
  its own delegate: the XNNPACK CPU delegate by default on every target, and a
  platform accelerator (CoreML on Apple, NNAPI on Android) when a host asks for
  one by name. Both accelerators are opt-in because each crashes inside its own
  vendor code on a device, which no caller can catch and fall back from.
- Every landmark stream, the face, hand and pose workers and the results a
  host submits, runs through one engine-owned temporal filter in
  `core/tracking/smoothing.zig`: a one-euro low-pass per coordinate, a
  prediction ahead of the tracked frame, and a hold that carries a lost
  subject through a dropped frame with its presence decaying. One ABI op
  tunes it; a lens reads the certainty behind each stream as a signal.
- Face-mesh effects (beauty, makeup, masks, face paint) build on the
  canonical face topology over the landmarks the engine tracks and render
  through the lens runtime's beauty and mesh nodes.
- World tracking is platform-owned: the SDKs feed ARKit, ARCore, and WebXR
  state, planes, anchors, and lighting through one engine seam, and lens
  content anchors to it. Open SLAM stacks are copyleft-licensed and do not
  enter the dependency graph.
- Physics for lens content is Jolt behind a C shim: rigid bodies stepped at
  a fixed rate for determinism, plus cloth and simulated hair that follow the
  bodies. SPH fluids, a navmesh with pathfinding, and analytic two-bone IK
  ride the same tick.
- Lens scripting is a sandboxed QuickJS engine whose API is the lens format's
  trigger and parameter surface. Each tick a script reads signals and writes
  params under a fuel limit, with no clock, RNG, or ambient I/O, so lenses
  stay deterministic untrusted content.
- Audio plays lens sound through miniaudio, mixes a lens's track into the
  caller's outgoing call or live audio deterministically, and feeds level,
  beat and an eight-band spectrum into the lens trigger system, so any
  parameter rides any part of the sound and a meter node paints it. The
  outgoing microphone is processed in the engine too: cleanup, gain control,
  voice shaping, scale-snapped pitch correction and harmonic/percussive
  separation, each deterministic and model-free.
- Particles and post effects are engine-owned bgfx passes, not a dependency;
  a lens light that casts shadows draws every lit caster into one shadow map
  before the chain, and every lit model reads it. A model mesh draws as a
  solid wherever its anchor puts it: back faces culled, depths ordered inside
  the node's view, and the lens light shading it. The tracked head and the
  tracked body's own limbs are written into that depth first, so worn geometry
  behind a head or a torso is hidden by it.
- Capture and recording produce a photo, an HD still with supersample and
  tiling, a GIF, or an H.264 or HEVC recording from the same composited frame
  the screen shows, through platform encoders behind `adapters/media/`.
- Multi-source compositing places the camera plus up to fifteen guests, a
  Duet or Stitch pairing, or a shared screen into deterministic layout
  geometry that the engine composites the handed-in frames into.
- Geofencing tests a submitted location against a lens's circle, box, or
  polygon on-device; only the boolean crosses into a trigger, so the location
  never leaves the process.
- The brush draws 2D screen strokes, world-anchored AR strokes, and a
  persistent world board through one ribbon path with pen, highlighter,
  marker, and neon modes.
- The material graph wires typed nodes into a DAG that lowers to shader
  source, glTF models render through cgltf, and a built-in bitmap font draws
  lens text with no font file. Vector shapes and any TrueType font a bundle
  ships rasterize through the engine's own scanline filler and font reader in
  `core/text/`, with no font or vector dependency.
- A lens composes other lenses: `components` in a manifest import bundle
  directories under an id prefix with their parameters mapped onto the
  parent's, and `core/lens/component.zig` splices them into one manifest
  before the parser reads it, so the runtime never learns a second shape.
- Raw sensor frames (Bayer mosaics, four patterns at 8 or 16 bits) demosaic
  in `adapters/image/`, the one CPU pixel boundary, before they enter the
  RGBA submit path. Single-channel frames from a thermal or near-infrared
  sensor, or one band of a multispectral stack, take the same boundary: the
  band is measured in its own counts and then painted through a palette, so
  what the sensor said survives the picture made of it; a lut.pass reads a `.cube` table through `core/media/`
  into the same tile-grid image the LUT shader samples.
- A watched place lives in `core/geo/site.zig`: one frame's sampled grid and
  perceptual hash, with where and when it was taken, stored as fixed-length
  bytes the host keeps so a later comparison crosses sessions and devices.
- The `gosslens` command in `tools/` is the headless authoring workflow over
  the same validator and parser: scaffold, inspect, validate, pack a
  deterministic archive, sign and verify it, and drive the conformance binary
  to preview a bundle or prove it renders byte-identically twice.

Portable codec/container libraries, when required by a target, live behind
`adapters/media/`. The intended stack includes narrowly scoped backends such as
OpenH264, libaom, dav1d, libvpx, libopus, and libwebm. Each dependency must pass
the license, provenance, build, and conformance gates before it is introduced.
Their presence never changes the Gosslens media types or public API.

FFmpeg is not a fallback. Neither are libav or GStreamer. A missing codec,
container, importer, scaler, resampler, or streaming feature is implemented
through a permissive component, a platform API, or a narrow Gosslens-owned
piece without changing this rule.

## The agent rail

What an agent needs sits on the same seams, not beside them.

- **The perception snapshot** is one versioned TLV record (`core/perception/`).
  The JSON form is projected from the binary record rather than written a second
  time, so the two cannot drift, and the layout is declared data
  (`core/perception/schema.zig`) that a baseline gate holds still. Unknown tags
  are stepped over by length, so an older consumer reads a newer record.
- **Events** ride a bounded ring that drops the oldest and reports how many, and
  a replay log names the first divergence rather than the fact of one.
- **Content analysis** (`core/safety/`) is the evidence rail: a category
  taxonomy that grows without renumbering, an observation carrying its own
  uncertainty and the digest of what produced it, and the aggregation that
  turns a run of readings into presence. No policy lives there, and no
  classifier is required to use it: a host feeding its own observations gets
  the same aggregation the engine's own will. A host may also attach a visual
  classifier to a run, declaring the input preparation and the category each
  output reports; the engine feeds the camera to it and turns its numbers into
  observations. The weights stay the host's, as does the mapping, because only
  whoever trained a net knows what its outputs say. Redaction sits beside it:
  removing a region from a picture is drawing rather than deciding, so the
  engine does it and never chooses the region.
- **Age assurance** (`core/perception/assurance.zig`) is a run over the tracked
  face: a quality gate, challenges judged from the person's own rest pose, a
  still-picture rule, and an age estimate whose model error becomes the margin
  an outcome must clear. The ABI feeds it from every tracked frame and hands
  back numbers only; ending the run zeroes everything it held.
- **Frame egress** checks the budget before any trigger fires, scores change from
  the mean plus a structural term, and redacts in normalized space.
- **Annotations** are addressed by id, so moving one every frame leaks no entry,
  and each carries a lifetime and says what happens when its track goes.
- **What the frame says** comes from a detector and a recogniser on the engine's
  own ONNX rail (`core/text/`, `adapters/tracking/text_infer.zig`). The
  probability map becomes oriented quadrilaterals from each blob's second
  moments; a region unwarps to an upright crop; a region whose rectified pixels
  have not changed keeps its reading, so a static sign costs the detector alone.
- **The model rail** (`adapters/tracking/onnx.zig`, `onnx_plan.zig`) runs a
  published ONNX net with no vendored C++: it folds, fuses and plans at load, then
  every frame allocates out of one buffer whose every operation is constant time,
  sized from a measuring walk. A frame that outgrows it spills and sizes the plan
  for the next one rather than being thrown away, and the session report says how
  many bytes the rail reuses and how often it grew. A net's input range is part of the
  contract, not an assumption: an export wanting zero to two hundred and fifty five
  fed zero to one runs and finds nothing, which reads as working.
- **What is in frame** comes from a detector's own outputs: a `detect` block names which
  tensors hold the boxes, scores, classes and count, and the engine reads them into the
  record as labelled boxes in the normalized frame, publishing a detection arriving,
  leaving, or changing what it is.
- **The memory plane** (`core/memory/`) is a navigable graph over embeddings with
  the exact search beside it as the oracle its recall is measured against, a
  bounded event log whose every bound retires the oldest rather than refusing the
  newest, and keyframe selection that measures novelty against what is already
  remembered rather than against the previous frame.
- **The edit plane** (`core/edit/`) decides a cut rather than drawing one. A
  track's onset envelope yields a tempo by autocorrelation under a log-normal
  prior, which is what settles the octave, and a comb places the beat phase and
  the bar line; a clip's colour histogram tells where it changes shot, and each
  shot carries the sharpness, exposure and motion a choice turns on; one
  four-axis descriptor stands for both a picture and a track so a song can be
  matched to a set of photos. A template is data with its own parser, and the
  planner over the three is a pure function, so another template re-plans with
  no measurement repeated. It is model-free on purpose: the score, the focus
  point and the feel are inputs, which is where a tracker or a learned
  aesthetic goes without the planner changing.
- **Screens** (`core/screen/`) carry a scale factor and a desktop origin, so a
  normalized point an agent sends lands on a real pixel and a point off the
  surface is refused rather than answered. The capture itself is per platform
  behind one seam (`adapters/screen/`): ScreenCaptureKit on Apple, MediaProjection
  on Android whose consent dialog only an Activity can show, getDisplayMedia in the
  web SDK where the browser owns the picker, and on a desktop host Xlib or the
  Wayland portal with its PipeWire stream, chosen at run time from the session the
  process is in, or GDI on Windows. Every desktop library loads at run time, so a
  build needs none of their headers.
- **Spatial state** (`core/spatial/`) answers the questions an agent asks of a
  room it did not measure: a plane as a named kind rather than a platform number,
  where a footprint fits ordered by the room each surface keeps, a distance with
  the uncertainty its inputs carried, and the transform between two devices'
  origins solved from landmarks rather than a pose neither could read.
- **Scope** (`core/perception/scope.zig`) is two words: the sections a caller may
  read and the verbs it may act with, each verb checked at every op it
  gates. A read out of scope is dropped from the record; a verb out of scope answers
  `out_of_scope`, a permission a host can grant, never `unsupported`. It only ever
  narrows, so widening means a new session.
- **The MCP server** (`tools/mcp/`) is one static binary over the same C ABI,
  speaking JSON-RPC on stdio, so the whole rail is tools a model can call. The
  engine and its session come up on the first call that needs one, and
  `zig build mcp-proof` drives the built binary the way a client does. A model
  perceives through it and also acts: it runs a lens, writes the info a
  parameter reads, turns a tracker on, and cuts a set of pictures to a track,
  each act gated by the session's scope before the engine moves.

## Dependency licenses

Gosslens is licensed under Apache-2.0. Dependencies must use a permissive
license compatible with redistributing the surrounding Gosslens code and SDKs
under Apache-2.0. Upstream copyright, attribution, NOTICE, patent, and
redistribution obligations still apply.

Allowed without a separate policy change:

- MIT
- BSD-2-Clause
- BSD-3-Clause
- Apache-2.0
- Zlib
- an explicitly approved permissive equivalent with substantially the same
  permissive-use posture

Explicitly approved exceptions, recorded per component under `third_party/`
and enforced by the vendor sync's license check: Eigen under MPL-2.0
(file-level copyleft on Eigen's own files only, consumed unmodified),
fft2d under the Ooura permission notice, the Emscripten Python
runtime under PSF-2.0, and miniaudio under MIT-0 (public-domain-style
permissive, no attribution required). Each was reviewed against the
permissive-use posture above; an exception here never widens the
general allowlist.

Blocked:

- GPL, any version
- AGPL, any version
- LGPL, any version and any linkage form
- SSPL and other source-available/copyleft-style licenses outside the allowlist
- non-commercial, research-only, or field-of-use restrictions
- binary-only dependencies
- unknown or custom licenses without explicit project approval

Static linking, dynamic linking, runtime loading, subprocess use, vendoring, or
transitive inclusion does not create a license exception.

FFmpeg, `libavcodec`, `libavformat`, `libavutil`, `libswscale`,
`libswresample`, `libavfilter`, and GStreamer are explicitly forbidden in the
shipping dependency graph. They must not appear as source dependencies, linked
libraries, runtime-loaded libraries, bundled tools, or transitive native
dependencies.

Every third-party addition must carry an exact upstream revision, digest,
license material, required NOTICE/patent material, and the smallest build we
actually ship. The license gate checks direct and transitive dependencies. A
red license gate is a failed change, not an exception request hidden in a PR.

## ABI

`include/gosslens.h` is the one C ABI. It uses opaque handles and plain data
descriptors. Swift imports it, Kotlin reaches it through JNI, and the web uses
the same core compiled to wasm. `sdk/c` packages the same header and a linkable
`libgosslens` for any other language with a C FFI, in two stagings: the host
library, and the server library on the real tracking tier with the inference
runtime folded in, which each release attaches for linux and macOS.

No C++ type crosses it. No vendor type crosses it. No platform object crosses
it except as an opaque platform handle described by the ABI contract.

Two wasm builds exist and they are not interchangeable. The web SDK loads
`gosslens_web`, an emscripten build carrying the real physics, script and audio
adapters. The `wasm` step's `gosslens.wasm` is a `wasm32-freestanding` build
that ships to nobody: it is a compile gate on `zig build ci`, proving the core
links with no libc and no threads, which is what keeps an accidental dependence
on either out of `core/`. Its physics, script and audio adapters are stubs
because that target cannot carry them, and reading it as the web's capability
set is a mistake.

ABI changes are additive within a major version and are checked against every
binding.

## Public API contract

`include/gosslens.h` is the engine ABI. [API.md](API.md) is the tracked public
contract that maps ABI operations to SDK operation names, parameter shapes,
ownership, and platform scope.

Swift, Kotlin, TypeScript, and the C SDK do not independently invent names for
the same engine operation; the C SDK is the ABI names themselves, and the
wrappers map onto them. The canonical operation identity is decided once in
`docs/API.md`; wrappers implement that decision. A new public `goss_*` ABI
operation and its API entry land together. A wrapper with an unresolved or
different parameter shape does not ship.

A further binding derives names mechanically from the same canonical operation
rather than reopening the naming decision. Platform idiom may change async
syntax or a narrow lifecycle spelling where `docs/API.md` explicitly permits it;
operation meaning and parameter semantics do not drift.

Public code and CI never depend on `docs/private/`. Private conformance material
may audit implementation status in more detail, but the tracked public contract
is the source available to contributors and gates.

## Performance

The hot path is allocation-free after warmup. Frames stay zero-copy wherever
the platform allows it. Pools are bounded. Analysis does not stall rendering.
CPU conversion is counted and visible. A zero-copy path that unexpectedly calls
libyuv is a regression.

Correctness includes color. Pixel format, range, matrix, transfer, primaries,
and orientation are data, not guesses. `core/math/color.zig` remains the color
math home; CPU and GPU paths must agree within conformance tolerance.

## Structure changes

Structure follows the repository, not a diagram. A new capability extends the
nearest correct existing boundary. A new top-level or domain directory needs a
real architectural reason.

Do not rename or relocate working subsystems as part of unrelated work. A
structural migration is its own change, preserves behavior through the move,
and passes every affected gate.

The media rail landed as additions the earlier tree did not have:

```text
core/media/               image codecs, audio mix and analysis
adapters/media/           portable codec/container and recording backends
adapters/image/           CPU image conversion over vendored libyuv
media vendor entries under third_party/
platform-media implementation files under sdk/swift, sdk/kotlin, sdk/ts
```

Everything else stays where it is unless the change fixes a concrete structural
defect.
