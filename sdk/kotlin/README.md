# Gosslens - Kotlin SDK

Kotlin SDK for [Gosslens](../../include/gosslens.h): real-time multimodal
perception, creation and interaction, one core behind a unified C ABI that
connects any model to cameras, video, audio, text, screens and sensors. It wraps the engine as `GossEngine`, `GossSession`, and `Gosslens`, the same
names the [Swift](../swift/README.md) and [TypeScript](../ts/README.md) SDKs use.

The engine ships as one shared library, `libgosslens.so`, that links the whole
engine - the inference stack, QuickJS, Jolt, everything - into itself. You add a
Gradle coordinate and the `.so` arrives prebuilt inside the AAR; you write Kotlin
and never run Zig or the NDK. This SDK owns capture ingress, GPU surface handoff,
and platform tracking; the frame graph, lens runtime, and effect pipeline live in
the core.

The [demo](demo/) is a full working reference for the frame loop, and the full
cross-platform capability tour is in the [root README](../../README.md#what-you-get).

## Add the SDK

The Kotlin SDK is an Android library that packages the prebuilt `.so` into an
AAR, so a consuming app never runs Zig or the NDK. Pick one of three ways in.

### Maven Central (recommended)

The release pipeline builds the per-ABI `.so` on CI, bakes it into the AAR, and
publishes the signed artifact to Maven Central. Add one coordinate:

```kotlin
// build.gradle.kts
dependencies {
    implementation("io.github.avosa:gosslens:0.18.0")
}
```

No repository declaration and no toolchain. Every
published version is on the
[releases page](https://github.com/myzonerocks/gosslens/releases).

The library needs Android 10 (API 29), the floor the engine is built against, and
compiles against API 36. An app with a lower `minSdk` overrides the library's floor
in its manifest, `<uses-sdk tools:overrideLibrary="com.gosslens" />`, and keeps the
engine off below Android 10, so the plain camera stands there.

Gradle also accepts a dynamic version such as `latest.release` or `0.10.+`,
which resolves to the newest match at build time. It costs reproducibility:
two machines resolving a day apart can compile against different versions,
Gradle caches the answer for 24 hours, and Android lint flags a bare `+`.
Name the version you want and raise it deliberately.

### JitPack (alternative)

JitPack builds the same AAR from a tagged commit, compiling the native core from
source on its servers first. Add the JitPack repository and the coordinate:

```kotlin
// settings.gradle.kts
dependencyResolutionManagement {
    repositories { maven { url = uri("https://jitpack.io") } }
}

// build.gradle.kts
dependencies {
    implementation("com.github.myzonerocks:gosslens:v0.18.0")
}
```

> [!NOTE]
> JitPack compiles from source, so its first build of a tag is heavier and
> depends on the toolchain being available in JitPack's environment. Maven
> Central ships the binary our CI already built, which is why it is the
> recommended path.

### Building from source

Prefer compiling the engine yourself, from a clone or your own fork? Run
`zig build android` once, then substitute the local module for the coordinate:

```kotlin
// settings.gradle.kts
includeBuild("../gosslens/sdk/kotlin")

// build.gradle.kts
dependencies {
    implementation("io.github.avosa:gosslens")
}
```

The SDK's gradle reads `jniLibs.srcDir("../../zig-out/android")`, so the AAR it
produces carries the native library you just built.

## The render loop

Create the engine and a session once, then submit and render per frame. Submit
and render run on the same thread.

```kotlin
val engine = GossEngine.create()
engine.initRenderer(surface, width, height)
val session = GossSession.create(engine)

// per camera frame
session.submitFrameCopy(yBuffer, yStride, uvBuffer, uvStride, width, height,
                        rotationDegrees = 90, mirrored = false, timestampUs)
engine.renderFrame(session)
```

`submitHardwareBuffer` is the zero-copy path for an `AHardwareBuffer`; any
non-OK status falls back to `submitFrameCopy`.
[`MainActivity`](demo/src/main/kotlin/com/gosslens/demo/MainActivity.kt)
is the copy-pasteable version of this, including the surface and camera wiring.

## Camera controls

The engine never drives camera hardware. It holds declarative intent you set,
normalizes it, and hands it back for you to apply through CameraX:

```kotlin
session.setCameraControls(GossCameraControls(flashMode = 2, zoomFactor = 2f))

val applied = session.cameraControls() ?: return
cameraControl.setZoomRatio(applied.zoomFactor)
```

`GossCameraControls` also carries torch, focus and exposure mode and points, the
exposure bias, and the front-camera mirror-save policy. Two companions round-trip
the same way: `setRecordingPolicy`/`recordingPolicy` (clip cap, segment and loop
mode, speed preset, mic mute, save-original, stabilization) for your recorder,
and `setCaptureUi`/`captureUi` (grid, level, shutter mode, self-timer, night
mode, front-screen flash) for the capture chrome you draw. The engine validates
and clamps every field; you read it back and apply it.

## Lenses

A lens is a manifest plus its assets. Activate one on the session:

```kotlin
session.activateLens(manifestJson)
```

A lens that reads face, hand, or pose landmarks needs the matching ML model
enabled first, or it loads and renders nothing with no error:

```kotlin
session.enableFaceTracking(taskBundle, threads = 2)
```

The `.task` bundles (`face_landmarker.task`, `gesture_recognizer.task`,
`pose_landmarker_full.task`) are separate resources you ship with your app;
they are not part of the `.so`. Bundle the ones your lenses use.

A lens's triggers can also react to signals you already feed: `camera.zoom`,
`camera.focus` and `camera.exposure` follow the camera controls above,
`geo.in_region` follows the geofence below, and `gaze.*` and
`head.nod`/`head.shake`/`head.tilt` follow the face tracker. The full grammar is
in [the lens spec](../../lenses/SPEC.md).

### Bring-your-own models

A lens loads its files from the bundle directory, or from memory:
`provideLensAsset(name, bytes)` stages any bundle asset under the name the
manifest uses ahead of a JSON activation - images, LUTs, sprites, face textures,
glTF models and shader binaries (as `shaders/<stem>.<profile>.bin`) as well as
the inference nets, so a lens fetched over the network runs exactly as an
unpacked directory does. `spriteTransform(nodeId)` reads where a placed sprite,
label or video node currently draws: its rect and its turn in degrees, after the
authored angle, any bound parameter and any gesture - for drawing selection
handles or persisting where a sticker was left. `mlOutput(nodeId,
tensor)` reads a node's whole published output tensor back, and
`mlMask(nodeId)` reads a mask binding resampled to the segmentation plane.
`Gosslens.capabilities()` reports which rails this build compiled real.
`submitHands` feeds hands from your own tracker (fill a `GossHandResult` and
`pack()` it), so hand-driven lenses run with no built-in worker.

## Scripted lenses

`activateLens` splices a manifest's nodes in; the lens then runs on its own
clock. Tick it once per render frame with the live signals it evaluates its
triggers and script nodes against, and it drives whatever effect values, ramps,
and QuickJS logic the manifest declares:

```kotlin
val signals = GossLensSignals()
signals.set(hasFace, handsPresent, tap = false,
            worldTrackingState = 0.0, audioLevel = 0.0, blendshapes)
session.tickLens(dtUs, signals)
```

Tick every frame even when no new tracking result landed, so the lens's own
animation ramps advance at display rate rather than tracking cadence.
`fireEvent(name)` hands the lens an app moment its `event('name')` triggers see
for one tick; `parameterValue(name)` reads a live parameter back, including
whatever a script node last wrote. `activateLensFromDirectory(path)` activates a
packaged `.glens` bundle instead of raw JSON, compiling each shader pass for the
running backend, and `deactivateLens` unsplices whatever is active.

## Multiple faces

`enableFaceTracking` drives the single internal tracker, and a face-anchored
lens rides it. To fan that lens out across every face in frame, hand the engine
the faces you tracked this frame:

```kotlin
session.submitFaces(results)              // up to FACE_MAX; empty clears
for (i in 0 until session.faceCount()) session.faceResultAt(i, face)
```

`submitBodies` is the multi-person equivalent, reaching every tracked figure:

```kotlin
session.submitBodies(bodies)              // up to BODY_MAX; empty clears
for (i in 0 until session.bodyCount()) session.bodyResultAt(i, body)
```

To pin content to a spot on the face, `faceRegion` returns the tracked point of a
named attach point - forehead, glabella, nose tip, chin, an eye, a cheek, an ear,
or a mouth corner:

```kotlin
val p = session.faceRegion(Gosslens.FACE_REGION_FOREHEAD) ?: return
```

`bodyJoint` is the body-skeleton equivalent, pinning to a shoulder, wrist, or
knee of the tracked figure:

```kotlin
val joint = session.bodyJoint(Gosslens.BODY_JOINT_LEFT_WRIST) ?: return
```

`handJoint` is the hand equivalent, pinning to a fingertip or the wrist of the
tracked hand:

```kotlin
val tip = session.handJoint(Gosslens.HAND_JOINT_INDEX_TIP) ?: return
```

## Hands and pose

`enableFaceTracking` has hand and pose twins. Each stands its own worker up from
a `.task` bundle and publishes a reusable result you read back per frame:

```kotlin
session.enableHandTracking(handTask, threads = 2)
session.enablePoseTracking(poseTask, threads = 2)
session.enablePetTracking(petDetector, petPose, threads = 2)

val hands = GossHandResult()
if (session.handResult(hands)) { /* hands.handCount, landmarks, gestures */ }

val pose = GossPoseResult()
if (session.poseResult(pose)) { /* pose.landmarkCount, pose.landmarks */ }

val pet = GossPetResult()
if (session.petResult(pet)) { /* pet.kind (cat or dog), pet.box, pet.landmarks */ }
```

A `gesture_recognizer.task` bundle additionally scores each hand's canned gesture
into `hands.gestures` - open palm, fist, victory, and the rest; a plain hand
landmarker leaves them `GESTURE_NONE`. `setPoseUpperBody(true)` trims the pose to
the upper body when the legs sit out of frame. `disableHandTracking` and
`disablePoseTracking` tear each worker down.

## Segmentation

A pass paints only the region of a named mask channel. Sixteen are addressable:
person, background, hair, body_skin, face_skin, clothes and others come from the
segmentation model; head, hand, lips, eyes, brows, iris and teeth ride the face
and hand landmarks the trackers publish; contour and highlight cluster face
landmarks for makeup shading. The manifest names the channel each pass acts on.

To run the segmenter over a still you hold rather than the live camera frame,
hand it in as RGBA8 and its mask reaches the active lens the way a camera
frame's would:

```kotlin
session.submitSegmentationImage(rgba, width, height)
```

## Beauty and makeup

The beauty chain is a separate effect stack you stand up from a directory of its
shader and image assets, then drive one effect at a time:

```kotlin
session.enableBeauty(resourceDir)
session.setSmooth(0.6f)
session.setLipstick(0.4f)
```

`setSmooth`, `setWhiten`, `setThinFace`, `setBigEye`, `setLipstick` and
`setBlush` each clamp to zero and one and are the named face of
`setBeauty(effect, amount)`. A lens applies its own default beauty values on
activation and animates them as its triggers fire, so a manifest and hand-set
values drive the same chain.

`setMakeupReference` samples a reference photo's makeup color per face part: the
lips, eyes, brows, and a cheek-and-forehead skin patch, so a tint.pass with a
"reference" source paints the live face in that color and a foundation over
`face_skin` matches the reference's skin tone. Pass the photo as RGBA8 with its
own 478-point face landmarks; an empty array clears it:

```kotlin
session.setMakeupReference(rgba, width, height, referenceLandmarks)
```

`beautifyFrame` runs the whole chain over one RGBA frame on the calling thread,
the CPU path for a still you hold outside the render loop.

## Depth

If the device supports the ARCore Depth API, feed the depth image each frame so a
depth-aware lens can occlude content behind real geometry. The map is metres per
pixel, row major, with the near and far range it spans:

```kotlin
val image = frame.acquireDepthImage16Bits()   // millimetres; convert to metres
// copy into a FloatArray, then:
session.submitDepth(depth, w, h, 0.1f, 5.0f)
```

An empty array clears it. The engine keeps the latest map for the occlusion pass.

## Camera intrinsics

If the camera reports its calibration, feed it once so an `undistort.pass` can
straighten wide-angle lens distortion. The focal lengths and principal point are
in pixels of the submitted frame, followed by the radial coefficients (k1, k2):

```kotlin
val i = frame.camera.imageIntrinsics       // CameraIntrinsics
session.submitCameraIntrinsics(i.focalLength[0], i.focalLength[1], i.principalPoint[0], i.principalPoint[1], floatArrayOf(k1, k2))
```

An empty array clears them, leaving an `undistort.pass` inert.

## World tracking

A world-anchored lens and the AR brush ride ARCore's world pose. `GossARCoreWorldSource`
feeds each ARCore frame in, so the `worldTrackingState` a scripted lens reads and the
world-anchored content it draws follow the phone. The app owns the ARCore session and adds
the ARCore runtime itself, `com.google.ar:core`; this SDK compiles against it only.

```kotlin
val world = GossARCoreWorldSource(session)
// each ARCore update:
world.onFrame(arSession.update())
// when the world lens comes off:
world.stop()
```

## Geofilters

A lens can gate on place. Feed a location fix and describe the region the lens
belongs to; the engine decides membership on-device and the fix never leaves it:

```kotlin
session.submitLocation(latitude, longitude, accuracyM, timestampUs)
session.setGeofence(latitude, longitude, radiusM = 150.0)
```

`setGeofenceBBox` and `setGeofencePolygon` describe a box or a ring instead;
`setGeoAccuracy` sets the worst fix that still counts as inside, and
`clearGeofence` drops the gate. Membership drives the lens grammar's
`geo.in_region` trigger.

`setTrackingFilter` tunes the temporal filter every landmark stream runs
through before it is published: the one-euro cutoff and beta, a prediction
ahead of the tracked frame, and the hold that carries a lost face, hand or
body through a dropped frame with its presence decaying. It applies to the
built-in workers and to results the app submits itself, and a lens reads the
result as the `face.confidence`, `hands.confidence` and `body.confidence`
signals.

## Brush

Freehand strokes composite over the frame. Open a stroke, push normalized points,
and close it; the engine keeps the undo/redo stack and hands back the ribbon
(x, y, r, g, b, a per vertex):

```kotlin
session.setBrushStyle(1f, 0.4f, 0.6f, 1f, 0.01f)
session.setBrushMode(GossSession.BrushMode.NEON)
session.beginStroke()
session.addStrokePoint(nx, ny)
session.endStroke()
val ribbon = session.brushVertices()
```

`setARBrushStyle`/`beginARStroke`/`addARStrokePoint(x, y, z)`/`endARStroke` are the
world-anchored twin: points are pushed in the world frame world tracking reports,
so a stroke stays fixed in the scene. `undoARStroke`/`redoARStroke`/`clearARStrokes`
are its stacks - the same undo/redo pair the screen brush has, so one brush rail
drives both; a fresh stroke drops the redo future, as in any editor.

## Compositing

The camera is the base layer; register more RGBA sources and arrange them into a
split, grid, or picture-in-picture. Define a source, push frames into it, and
set the layout:

```kotlin
session.defineSource("guest")
session.submitSourceFrameRgba("guest", rgba, width, height, stride)
session.setLayout(3)   // 0 custom, 1 side-by-side, 2 top-bottom, 3 pip, 4 grid, 5 overlay
```

`setSourceComposite` gives a source its own blend: opacity, a matte from its
alpha (key mode 1), or a chroma key against a color within a similarity
threshold (key mode 2); the name "camera" addresses the base:

```kotlin
session.setSourceComposite("guest", opacity = 0.9f, keyMode = 2,
                           keyG = 1f, similarity = 0.3f)
```

`defineScreenShare` registers a source that letterboxes to fit its cell instead
of stretching. `removeSource` drops one, and `clearLayout` returns to the camera
alone.

## Capture and recording

`capturePhoto` renders the composited frame and returns it as PNG bytes,
deterministic - the same pixels give the same bytes - for a share sheet or a
saved still:

```kotlin
val png = engine.capturePhoto(session) ?: return
```

`captureStill` is the high-resolution path: the frame at its own or a requested
size, encoded PNG, JPEG or HEIC, with a color-space tag and an optional 16-bit
PNG. Full-resolution stills and platform photo formats are iOS-first for now; see
[PARITY.md](../../docs/PARITY.md). `startRecording` opens an MP4 the renderer
appends each rendered frame to, effects baked in, until `stopRecording`; feed the
mic in with `submitAudio` to bake sound into the clip:

```kotlin
engine.startRecording(session, path, hevc = true)
// render frames as usual...
engine.submitAudio(session, pcm, frameCount, sampleRate = 48000, channels = 1, timestampUs)
engine.stopRecording()
```

`GossAudioOutput` routes lens sounds to the speaker: `start()` it once after
the session exists and call `pump()` each frame beside `tickLens`, and the
mixer plays through an `AudioTrack` it owns; `stop()` releases it.

`GossMicInput` is the other direction: `start()` opens an `AudioRecord` and
submits every block, so level, beat and `audio.infer` all run without you
writing the float conversion; `stop()` releases it. It does not request
`RECORD_AUDIO` - the app owns that, and a call may already hold the microphone.
The engine resamples whatever rate the platform granted, so it submits the
granted rate rather than the requested one.

`GossRecordingPolicy` and `GossCaptureUi` from Camera controls carry the clip
cap, timer, night mode and the rest for your recorder and capture chrome; the
engine stores the intent and you read it back and apply it.

## Lives and calls

Publishing the lens-baked frames into a LiveKit or WebRTC call is a custom
video source fed one frame per tick. `captureLiveFrame` renders the composited
frame and returns it in a WebRTC format (BGRA by default), so you build a
`VideoFrame` for the source with no channel swizzle of your own:

```kotlin
val frame = engine.captureLiveFrame(session, width, height) ?: return
// wrap frame (BGRA, width x height) in a VideoFrame and hand it to the
// custom VideoSource you publish; show the same frame locally too
```

A steady broadcast loop keeps one `ByteArray` and passes it as `into`, so no
frame-sized array is allocated per published frame; the overload returns the
byte count, or -1 when the renderer is away or the array is too short:

```kotlin
val bytes = engine.captureLiveFrame(session, width, height, into = reusable)
if (bytes > 0) publish(reusable, bytes)
```

It renders once per call, so a broadcast source needs no separate preview
render. For audio, `submitAudio` feeds the mic in so audio-reactive lenses
respond. For the outgoing track, `mixOutputAudio` folds the lens's own sound
into the mic block you are about to publish and hands back the mixed interleaved
s16 - the engine resamples the lens sound to your track's rate and sums it in,
so there is nothing to hand-mix (pass a null mic buffer for lens sound over
silence). `pullAudio` still pulls the lens sound alone for local playback with
no call; in a call, `mixOutputAudio` replaces it.

When the lens carries an `audio.infer` node with a caption binding, the engine
runs on-device ASR over the mic and `captionText` reads the decoded text by the
node's id, for the app to draw as a live subtitle:

```kotlin
session.captionText("caption")?.let { subtitle.text = it }
```

## Automatic editing

The engine measures media and music once, a template says how a cut is paced,
and the planner returns an ordered cut list on the beat. The same inputs and
seed always plan the same edit. The template format is
[docs/EDIT-TEMPLATE-FORMAT.md](../../docs/EDIT-TEMPLATE-FORMAT.md).

```kotlin
val edit = engine.openAutoCut() ?: return
for (photo in photos) edit.addPhoto(photo.rgba, photo.width, photo.height)
val track = edit.addSound(1, samples, 44_100, 1)
val plan = edit.plan(templateId = "goss.alpha.beat-sync-pop", soundIndex = track)
for (cut in edit.cuts(plan)) println("${cut.item} ${cut.startUs} ${cut.endUs}")

// A model of your own sharpens what the engine measured, or the plan is
// written as a lens the engine draws itself.
edit.attachModel(modelBuffer, modelLen, tensor = intArrayOf(1), index = intArrayOf(0))
val project = engine.projectFromAutoCut(autocut)
edit.close()
```

## Age assurance

A run over the tracked face: a quality gate, challenges the person answers with
a blink or a turn, a still-picture rule, an age estimate through a model, and
pass, inconclusive or fail per age threshold with the model's error as the
margin. Nothing about the face is kept past the run; the whole capability is
described in [docs/AGE-ASSURANCE.md](../../docs/AGE-ASSURANCE.md), and what a
host does with the answer is the host's policy.

A host that will act on the answer says what it must rest on: `requirePassive`
with a minimum number of readings, a minimum number of age estimates, and a
budget for the whole run. The result carries `final`, set only once the run is
over, and a probability per threshold when the model reports age bands.

```kotlin
session.enableFaceTracking(faceBundle, threads = 2)
session.beginAssurance(
    thresholds = floatArrayOf(16f, 18f),
    challenges = intArrayOf(Gosslens.ASSURANCE_CHALLENGE_BLINK, Gosslens.ASSURANCE_CHALLENGE_TURN_LEFT),
    requirePassive = true,
    minLiveScores = 3,
    minEstimates = 2,
)
session.ageModelBinding()?.let { session.attachAssuranceModel(Gosslens.ASSURANCE_MODEL_AGE, ageModel, ageModelLen, it) }
session.livenessModelBinding()?.let { session.attachAssuranceModel(Gosslens.ASSURANCE_MODEL_LIVENESS, liveModel, liveModelLen, it) }
// Every tracked frame feeds the run; prompt from its state until it is done.
val state = session.assuranceState()
if (state?.phase == Gosslens.ASSURANCE_PHASE_CHALLENGE) prompt(state.challenge)
val result = session.assuranceResult()
if (result?.isFinal == true) println("${result.outcomes.toList()} ${result.probabilities.toList()} ${result.liveness} ${result.reason}")
session.endAssurance()
```

## Method names

The operation names match the other SDKs: `GossEngine.create(config)`,
`GossSession.create(engine)`, `submitFrameCopy`, `renderFrame`. The full table
is in [API.md](../../docs/API.md).

## Demo app

[`demo/`](demo/) is a real Android app; see [`demo/README.md`](demo/README.md).

## The agent rail

One versioned record of everything the engine sees, what the frame says, what it
remembers, and the screen it is looking at.

```kotlin
// What the engine sees, as one record and as JSON.
val record = session.perceptionSnapshot(session.selectAll(), buffer)
val json = session.perceptionJson(session.selectAll(), buffer)

// What the frame says, once the text rail is on.
session.enableText(detectorBytes, recognizerBytes, keysBytes)
session.readings().forEach { println("${it.text} ${it.trackId}") }

// What it remembers, and finding it again.
session.memoryOpen(512)
session.remember(1L, embedding)
session.memorySearch(query, 5).forEach { println("${it.id} ${it.score}") }

// And sealed under a host key. The nonce is yours: reusing one under the same key
// breaks the cipher.
val sealed = session.memorySaveSealed(key, nonce)
session.memoryLoadSealed(key, sealed)

// A screen, after MediaProjection consent the Activity collects.
GossScreenCapture.grant(widthPx, heightPx, density, "Phone display")
val screen = session.openScreen(surfaceId)
session.stepScreen(screen)

// The room it is in: the floor, where a cup goes, a distance with its doubt, and
// what another device's origin is in this one.
val floor = session.floorPlaneId()
session.placeOn(width = 0.1f, depth = 0.1f, height = 0.12f).forEach {
    println("${it.planeId} ${it.position.toList()} ${it.freeFraction}")
}
val span = session.measureBetween(a, b, fromAccuracyM = 0.01f, toAccuracyM = 0.01f)
val alignment = session.alignShared(theirLandmarks)
val route = session.pathAcrossWorld(here, there)

// And what this session will answer at all.
session.setScope(-1, GossSession.Verb.ANNOTATE.bit or GossSession.Verb.SUBMIT_FRAME.bit)
```

A read out of scope is dropped from the record rather than failing the call; a
verb out of scope is refused. Nothing here sends a frame anywhere.

## Tests

Conformance runs through the demo app's `ConformanceRunner` and
[`harness/`](../../harness/).
