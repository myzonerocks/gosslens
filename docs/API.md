# API

Gosslens has one C ABI and SDKs on top of it: Swift, Kotlin, TypeScript,
C, and the Android JNI binding. The ABI is the engine contract. This file is
the public SDK naming and shape contract built on top of it.

The C SDK is the ABI packaged as a first-class SDK of its own.
[sdk/c](../sdk/c) builds [include/gosslens.h](../include/gosslens.h) into a
linkable library - a static archive and a shared object from `zig build c`,
with a README, a runnable demo, and a CMake import - so any language with a C
FFI reaches every `goss_*` operation through the header as it is spelled
here. The C surface uses those names unchanged; the naming rules below govern
the wrappers that rename them for a host language.

A developer who learns one Gosslens SDK should not have to relearn the same
operation on another platform.

## Rule

Every public `goss_*` ABI operation has one canonical SDK operation name and
one canonical parameter shape before wrappers are implemented independently.
Swift, Kotlin, and TypeScript use that operation identity rather than inventing
platform-specific names for the same engine action.

A new ABI function and its public API contract are added together. A wrapper
is not released first and reconciled later.

## Public types

Every public ABI operation belongs to one public construct.

| Construct | Spelled | Owns |
|---|---|---|
| bootstrap | `Gosslens` | ABI bootstrap and pure stateless helpers |
| engine | `GossEngine` | engine and render-surface lifecycle |
| capture output | `GossEngine` capture methods | screenshots, pixel readback, photo/video output |
| session | `GossSession` | frame submission, tracking, beauty, segmentation, runtime control |
| events | `GossSession` pull results | per-session state and pull-based results |
| lens registry | `GossSession` lens methods | lens activation, deactivation, and ticking |

Capture output, events, and lens registry flatten onto `GossEngine` and
`GossSession` where the SDK already does so; operation names and parameter
meaning do not change.

## Type spelling

Every concrete public type is spelled with a `Goss` prefix - `GossEngine`,
`GossSession`, `GossFaceResult`, `GossStatus`, and so on - so a type name never
collides with a host app's own `Session`, `Engine`, or `Frame`. The one
exception is the bootstrap namespace, which keeps the brand name `Gosslens`
because it never collides. TypeScript's top-level constants take a `GOSS_`
prefix for the same reason; Swift and Kotlin already scope theirs inside a type
or the `Gosslens` namespace. Method names, parameters, and value semantics do
not change with the spelling.

New media work does not automatically create new public types. If a new ABI
operation cannot fit this ontology cleanly, the type model is extended here
before any SDK exposes it.

## Naming

Use one verb for one class of operation.

| Form | Meaning |
|---|---|
| `create` / `destroy` | opaque-handle lifecycle |
| `init*` / `resize` | engine or surface setup |
| `render*` | render/advance a frame |
| `request*` | deferred operation whose result arrives later |
| `capture*` | capture/read data now |
| `submit*` | submit a frame to the engine pipeline |
| `track*` | submit work to tracking |
| `enable*` / `disable*` | binary capability state |
| `activate*` / `deactivate*` | swappable lens/content lifecycle |
| `set*` | synchronous state/parameter update |
| `load*` | I/O convenience that resolves into a canonical `set*` operation |
| `tick*` | advance a time-driven subsystem |
| `report*` | one-way telemetry input |
| bare noun | pure non-boolean query |
| `is*` / `has*` | pure boolean query |
| source-to-target name | pure stateless conversion, such as `yuvToRgb` |

Do not add `get*` merely because one language commonly uses it. Pure state
queries use the rules above.

A boolean returned from an action still uses the action name. For example,
`enableBeauty()` does not become `isBeautyEnabled()` merely because the ABI
returns success/failure.

## Async shape

The operation name stays the same even when platform-native async syntax
differs.

Operations with real I/O or GPU-readback latency may use:

- TypeScript: `Promise<T>`
- Swift: `async throws -> T`
- Kotlin: `suspend fun`

Pure engine operations stay synchronous unless the underlying contract itself
changes.

## Platform idioms

Two narrow exceptions are allowed.

1. Kotlin may expose `destroy()` as `close()` when the type implements
   `AutoCloseable` and participates in `use {}`. The lifecycle semantics must
   remain identical.
2. Swift may elide the first argument label when Swift API conventions require
   it. The base method name and every remaining parameter name stay canonical.

These are language-shape exceptions, not permission to rename operations.

## Future SDKs

The canonical operation identity is language-neutral even though the current
canonical spelling is camelCase.

- camelCase languages copy the name literally.
- snake_case languages mechanically convert camelCase to snake_case.
- PascalCase APIs mechanically uppercase the first character while preserving
  the remaining word boundaries.

Parameter names transform by the same mechanical rule. A new SDK does not
reopen naming decisions.

## Canonical operations

The table below is the tracked public contract. `include/gosslens.h` and this
file must move together.

### Gosslens

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_abi_version` | `Gosslens.abiVersion()` | all SDKs |
| `goss_lens_capabilities_missing` | `Gosslens.lensCapabilitiesMissing(manifestJson)`, the rails a lens declares that this build lacks, so a catalogue filters before activating rather than activating to find out | all SDKs |
| `goss_abi_check` | `Gosslens.abiCheck()`, the caller passing the major and the compatibility revision it was built against and the engine refusing another one, which every SDK asks at engine creation rather than leaving a caller to remember. Naming no revision is refused: while the major is zero that is the same value a caller saying nothing would send | all SDKs |
| `goss_abi_compat` | `Gosslens.abiCompat()`, the compatibility revision this build implements. It advances with every approved incompatible change while the major stays at zero | all SDKs |
| `goss_capabilities` | `Gosslens.capabilities()`, which rails this build compiled real as `GOSS_CAP_*` bits, so a stub library is told apart from the full one before any bytes are fed | all SDKs |
| `goss_color_yuv_to_rgb` | `Gosslens.yuvToRgb(colorStandard, colorRange)`, returning the conversion matrix | all SDKs |
| `goss_solve_two_bone_ik` | `Gosslens.solveTwoBoneIk(root, upperLen, lowerLen, target, pole)`, analytic two-bone IK returning the mid joint and end positions; an out-of-reach target extends the limb straight at it | all SDKs |
| `goss_alloc` | ABI buffer plumbing for the wasm boundary; no public SDK operation | web internal |
| `goss_free` | ABI buffer plumbing for the wasm boundary; no public SDK operation | web internal |

### GossEngine

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_engine_create` | `GossEngine.create(config)` | all SDKs |
| `goss_engine_destroy` | `destroy()`; Kotlin may use `close()` | all SDKs |
| _(SDK helper, no C entry)_ | `adoptTexture(texture)` names a page-made WebGL texture in the module's exported GL table for `submitFrameTexture`; `releaseTexture(name)` forgets it | web |
| `goss_engine_init_renderer` | `initRenderer(surface, width, height)` | all SDKs |
| `goss_engine_resize` | `resize(width, height)` | all SDKs |
| `goss_engine_render_frame` | `renderFrame(session)` | all SDKs |
| `goss_compile_prompt` | `compilePrompt(prompt)`, compiling a text prompt into a GLF lens manifest on device with a probe call for the length then a fill call; the result is inspectable GLF passed straight to `activateLens`, needing no assets | all SDKs |
| `goss_engine_generate_song` | `generateSong(prompt, sampleRate, seed, bars)`, composing an on-device generative-music track from a text prompt (a diatonic chord progression with bass, melody and drums) into a mono 16-bit WAV via a length probe then a fill; deterministic, no model and no network, and an external OSS/commercial music model feeds the same WAV path | all SDKs |
| `goss_engine_scan_barcode` | `scanBarcode(luminance, width, height) -> digits?`, scanning an 8-bit luminance frame for an EAN-13 / UPC-A barcode and returning its 13 checksum-valid digits, or none; purely algorithmic and deterministic, no model | all SDKs |
| `goss_engine_scan_qr` | `scanQR(luminance, width, height) -> payload?`, scanning an 8-bit luminance frame for a QR code (versions 1-4, level L, byte mode) and returning its decoded payload bytes, or none; Reed-Solomon error correction, algorithmic and deterministic, no model - the scan-to-unlock primitive | all SDKs |
| `goss_engine_generate_qr` | `generateQR(payload, moduleScale, quietModules) -> (image, dim)?`, generating a QR code for a payload and rendering it into a square 8-bit luminance image (module_scale pixels per module, a quiet border) for the caller to share, unlock, or join a session; algorithmic and deterministic, no model | all SDKs |
| `goss_engine_media_search` | `mediaSearch(corpus, count, dim, query, k) -> hits`, ranking a media archive by exact cosine k-nearest-neighbour over `count` embedding vectors of length `dim` a bring-your-own model produced, returning the top `k` archive indices and scores; the engine owns the search, any embedder feeds it | all SDKs |
| `goss_seal_media` | `sealMedia(key, nonce, plaintext, aad) -> sealed?`, sealing a media blob for the on-device vault with authenticated ChaCha20-Poly1305 under a 32-byte key and 12-byte nonce (ciphertext then a 16-byte tag) via a length probe then a fill; the host holds the key | all SDKs |
| `goss_open_media` | `openMedia(key, nonce, sealed, aad) -> plaintext?`, opening a sealed vault blob back to plaintext under the same key, nonce and aad, or none when authentication fails, so a tampered blob never decodes | all SDKs |
| `goss_engine_best_take` | `bestTake(frames, frameStride, count, width, height, openness, opennessWeight) -> index`, picking the best frame of a luminance burst by sharpness blended with a per-frame host openness score, for best-take fusion; algorithmic, no model | all SDKs |
| `goss_engine_music_add_reference` | `addMusicReference(trackId, samples, frameCount, sampleRate, channels)`, fingerprinting a reference recording and registering it under `trackId` in the engine's on-device music catalog; model-free, and re-adding a `trackId` layers more landmarks in | all SDKs |
| `goss_engine_music_clear_references` | `clearMusicReferences()`, emptying the music catalog | all SDKs |
| `goss_engine_music_identify` | `identifyMusic(samples, frameCount, sampleRate, channels, minVotes)`, fingerprinting a captured snippet and matching it against the catalog; returns the best track and its landmark-agreement vote count (a `MusicMatch`), or nothing below `minVotes`, so a few seconds of noisy audio still identifies | all SDKs |
| `goss_session_chain_report` | `chainReport()`, what the last drawn frame did with the active lens: the stages ready to draw, the stages it has, and whether the beauty bridge ran; zero ready over a non-zero total is a lens the engine activated and is drawing nothing of, which is what a host shows instead of an unchanged picture | all SDKs |
| `goss_session_read_reconstruction` | `readReconstruction()`, the guided scan's gaussians (fourteen floats each: xyz, scale, a rotation quaternion, opacity, rgb), which is what a client writes into a moment file | all SDKs |
| `goss_session_write_reconstruction` | `writeReconstruction(gaussians)`, putting a reconstruction back so a moment captured on one client opens on another | all SDKs |
| `goss_ml_op_support` | model bytes, out buffer | Lists the operators a model needs that this build lacks, one per line. |
| `goss_session_enable_text` | detector, recogniser, dictionary, side | Turns on the text rail. A detector alone finds where the text is; the recogniser turns it into a string. |
| `goss_session_disable_text` | session | Releases the text models and clears what was read. |
| `goss_session_text_count` | out count, out refused | How many readings the frame holds and how many the bound turned away. |
| `goss_session_text_at` | index, out entry | One reading: quad, confidence, origin, script, direction, track id, line, paragraph. |
| `goss_session_text_string` | index, out buffer | The reading itself; GOSS_AGAIN with the size when the buffer is short. |
| `goss_session_memory_open` | dim, max entries | Opens the memory plane at a fixed embedding width under a caller-set bound. |
| `goss_session_memory_close` | session | Releases the memory plane. |
| `goss_session_memory_remember` | id, embedding | Remembers one embedding; the same id replaces rather than duplicating. |
| `goss_session_memory_forget` | id | Forgets one embedding. |
| `goss_session_memory_search` | query, k | The nearest remembered embeddings, fewer than k on a smaller memory. |
| `goss_session_memory_stats` | out count, out bytes | What the memory holds and what it costs. |
| `goss_session_memory_save` | out buffer | Writes the memory so a cold start is instant; GOSS_AGAIN with the size. |
| `goss_session_memory_load` | bytes | Reads a memory back, refusing a file from another version or a truncated one. |
| `goss_session_set_scope` | sections, verbs | Narrows what the session answers and does. It only ever narrows: anything inside the session can call it, so widening means a new session. |
| `goss_session_scope` | out sections, out verbs | The scope in force. |
| `goss_scope_verb_name` | verb, out buffer | The engine's own name for a verb, so a refusal reads as a sentence and a permission prompt reads as words. |
| `goss_scope_verb_count` | none | How many verbs this build knows, for a caller walking them by index. |

A read out of scope is dropped from the record rather than failing the call. A verb
out of scope returns `GOSS_OUT_OF_SCOPE`, which is deliberately not
`GOSS_UNSUPPORTED`: the first a host can grant, and no amount of asking changes the
second. Every verb below is checked at every op it covers.

| verb | what it gates |
| --- | --- |
| `annotate` | drawing back into the frame, and removing what was drawn |
| `egress` | a frame leaving the engine: a still, the UI, a guided view |
| `record` | starting, pausing and resuming a recording |
| `remember` | opening the memory plane and writing or forgetting an entry |
| `search_memory` | reading the memory plane back |
| `seal_memory` | the index as sealed bytes, which outlive the process |
| `open_clip` | opening a clip, seeking it, stepping it |
| `capture_screen` | opening a display or a window as a source |
| `submit_frame` | feeding pixels in, from any source including a named one |
| `submit_world` | planes, anchors, a mesh, depth, orientation, location, intrinsics |
| `submit_audio` | feeding audio in |
| `audio_out` | mixed audio leaving, which is the ear's equivalent of egress |
| `activate_lens` | running author content |
| `load_model` | loading a caller's model, which is arbitrary compute over the frame |
| `enable_tracking` | turning the face, hand and body trackers on |
| `retouch` | changing how the person looks |

Reading a code or a fingerprint is deliberately not a verb: every scan op is a pure
function over pixels or samples the caller already holds, so a permission there
would gate nothing, and the audit that produced this table exists to remove exactly
that.
| `goss_engine_screen_count` | out count | What this process may capture; zero where permission has not been granted, and zero the same way on a host whose screen library is absent. Apple reads ScreenCaptureKit, Android MediaProjection, a desktop host Xlib or the Wayland portal chosen at run time, Windows GDI, and the web the browser's own picker. |
| `goss_engine_screen_at` | index, out surface | One surface: its logical geometry, desktop origin and scale factor. |
| `goss_engine_screen_title` | index, out buffer | The surface title; GOSS_AGAIN with the size when the buffer is short. |
| `goss_session_open_screen` | surface id, scale | Opens a surface as a source; a scale of zero takes its own. |
| `goss_session_close_screen` | screen | Releases a capture. |
| `goss_session_step_screen` | screen, source name | Submits the newest frame; GOSS_AGAIN when the screen has not changed. |
| `goss_session_screen_point` | screen, normalized x and y | Where a point lands, in logical points, backing pixels and desktop coordinates. |
| `goss_session_memory_save_sealed` | key, nonce, out buffer | Writes the memory sealed under a host key; GOSS_AGAIN with the size. |
| `goss_session_memory_load_sealed` | key, bytes | Reads a sealed memory, refusing a wrong key, a changed byte or a relabelled file. |
| `goss_perception_select_all` | none | Every snapshot section this build writes, as a select mask. |
| `goss_engine_read_report` | `engineReport()`, what the engine is doing now rather than what it was asked for: the render backend it actually brought up, whether the zero-copy image import came up, the bounded texture and staging pools with their live counts, peaks, exhaustion counts, the distinct descriptions each holds and the descriptions turned away at the bin cap, the bytes held on the heap no managed allocator sees, and the vendor-heap allocation calls and bytes of the frame just drawn | all SDKs |
| `goss_session_read_report` | `sessionReport()`, this session's counters: frames submitted and rendered, the degradation rung and how many times it moved, how much analysis each modality actually ran, how many lens nodes are not ready, how many script handlers or ticks threw, and the bytes every model rail reuses each frame beside how often one had to grow | all SDKs |
| `goss_session_node_report_count` | `nodeReportCount()`, how many nodes of the active lens are not doing what the manifest asked, beside how many diagnostics could not be recorded at all; a zero count with a non-zero lost count means the lens degraded in ways the session could not write down | all SDKs |
| `goss_session_node_report_at` | `nodeReportAt(index)`, one node's diagnostic: its graph index, whether it is ready, degraded or failed, and why (out of memory, a missing or malformed or oversized asset, a missing or unlinkable shader, a rejected or unsupported model, a capability the target does not carry) | all SDKs |
| `goss_session_node_report_id` | `nodeReportId(index)`, the manifest id of the node a report names, so a host reports which node rather than which index | all SDKs |
| `goss_engine_beat_map` | `beatMap(samples, frameCount, sampleRate, channels)`, the time of every beat in a piece of audio from the same onset detector the `audio.beat` trigger rides, in seconds from the buffer's start; deterministic, so a montage cut to a sound meets it in the same places on every client | all SDKs |

### CaptureOutput

Recording and screenshot write to a native encoder or a filesystem path, which a
browser sandbox does not have, so the web SDK serves the same capability through
browser-native methods rather than these symbols: `captureFrame()` returns a PNG
data URL (the screenshot), and `captureStream()` drives a `MediaRecorder` off the
composited canvas with the engine-normalized recording policy (the recording). So
the capability is present on all three platforms; only the mechanism differs.

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_engine_request_screenshot` | `requestScreenshot(path)` | debug/test where supported |
| `goss_engine_capture_frame` | `captureFrame()`, returning pixels plus the renderer's real width and height | supported SDKs |
| `goss_engine_capture_live_frame` | `captureLiveFrame(format)`, the supported per-frame composited output for a live broadcast source, in a WebRTC format (RGBA8, BGRA8, or NV12 for a hardware encoder) with no consumer conversion | supported SDKs |
| `goss_engine_render_to_live_texture` | `renderToLiveTexture(session, texture, width, height)`, the zero-copy live output rendering the composite straight into a caller's external texture; Swift's `GossLiveOutput` wraps it with a pixel-buffer pool | Apple (Metal) |
| `goss_engine_release_live_texture` | `releaseLiveTexture(texture)`, releasing the persistent wrap the engine keeps per live-output texture when a publish surface retires before the engine does; Swift's `GossLiveOutput` calls it for every texture it published when the broadcast ends | all SDKs |
| `goss_engine_capture_photo` | `capturePhoto()`, returning deterministic PNG bytes of the composited frame, sized by a probe call | supported SDKs |
| `goss_engine_capture_photo_as` | `capturePhoto(as:quality:)`, JPEG from the engine's own encoder on every target, HEIC from the platform | all SDKs for JPEG; HEIC where the platform backend exists |
| `goss_engine_capture_still` | `captureStill(session, config)`, the composited still at its own or a requested resolution, decoupled from the preview swap chain, optionally supersampled (rendered larger then box-downsampled) for photo-grade edges; a still past the GPU's texture-size ceiling is composited in tiles and stitched. The config also carries the color space (sRGB, Display-P3, Rec2020 - tagged as PNG cHRM/gAMA or a JPEG ICC) and the bit depth (8, or a 16-bit PNG container) | all SDKs (web reaches the wasm core; the pure WebGL path has no core encoder) |
| `goss_engine_recording_start` | `startRecording(session, path, config)`, appending one video frame per rendered frame with effects baked in | Swift and Kotlin |
| `goss_engine_recording_set_realtime` | `startRecording(..., realtime:)`, tells the next recording whether a viewfinder is watching it; an offline lane passes false and the composite goes straight to the encoder rather than waiting on a display refresh to present a frame nobody sees, with frames carrying their own timestamps either way | Swift and Kotlin |
| `goss_engine_recording_stop` | `stopRecording()`, flushing in-flight frames and finalizing the file | same |
| `goss_engine_recording_pause` | `recordingPause()`, holds the recording clock: frames submitted while paused are not written and the output has no gap, so a pause and resume pair is a clip boundary rather than a hole the rest of the file drifts behind | all SDKs |
| `goss_engine_recording_resume` | `recordingResume()`, starts the clock again from the next frame's stamp | all SDKs |
| `goss_session_report_interruption` | `reportInterruption(kind)`, a break the host saw and the engine cannot: camera lost, audio route changed, backgrounded, thermal stop. The gap it leaves is accounted for as the break rather than counted as drift | all SDKs |
| `goss_engine_recording_submit_rgba` | `recordingSubmitRgba(rgba, stride, timestampUs)`, one frame of an offline export from rendered pixels and the timestamp it belongs at, rather than a texture and a clock | all SDKs |
| `goss_engine_recording_read_report` | `recordingReport()`, the output duration with pauses removed, the clips, the declared breaks, the measured drift, and the frame and drop counts | all SDKs |
| `goss_session_submit_audio` | `submitAudio(session, samples, frameCount, sampleRate, channels, timestampUs)`, feeding level and beat triggers always and the recording's audio track where the backend muxes audio. The engine resamples to the microphone ring's own fixed rate, so an audio.infer model reads the same window whatever rate the device submits - a caller passes the hardware rate rather than converting first | Swift and Kotlin |
| _(SDK helper, no C entry)_ | `GossMicInput`: taps the platform microphone, or on web the stream the page already holds so no second microphone is asked for, and submits it, at the rate the platform granted, into one reused buffer. The web SDK had it; Swift and Kotlin now do too, under the same name, so practice, live and capture do not each write their own. Deliberately does not request permission or touch the platform audio session - the app owns that policy and a call may already hold the microphone | all SDKs |
| `goss_session_submit_world` | `submitWorld(session, state, planes, anchors, light)`, feeding the tracking-state trigger and world-anchored content | Swift GossWorldSource on ARKit, Kotlin GossARCoreWorldSource on ARCore, and the web SDK's GossWebXRWorldSource |
| `goss_session_submit_world` | `submitCameraPose(worldFromCamera, projection, timestampUs)`, the bare pose for a host driving a scan with no platform world session behind it: a selfie scan on the front camera, where the depth comes from a lens's own net rather than a sensor | all SDKs |
| `goss_session_hit_test` | `hitTest(session, screenX, screenY)` raycasts a normalized screen point onto the tracked ground plane, returning the world hit position or null until tracking is live and the ray meets the plane | Swift `Session.hitTest`, Kotlin `hitTest`, TS `hitTest` |
| `goss_session_submit_world_mesh` | `submitWorldMesh(vertices, indices)` submits the device's pre-scanned world mesh (scene reconstruction, a VPS scan) in world space as xyz triples and per-triangle indices; empty clears it | all SDKs |
| `goss_session_raycast_world_mesh` | `raycastWorldMesh(origin, direction) -> (point, distance)?` casts a world-space ray against the submitted mesh, returning the nearest surface hit or null when no mesh is submitted or the ray misses, so a tap-to-place lens anchors content on scanned geometry | all SDKs |
| `goss_engine_decode_png` | `decodePng(bytes) -> (rgba, width, height)?` decodes a PNG to packed RGBA8 through the decoder the engine already carries, for a caller holding an encoded image and no decoder of its own | all SDKs |
| `goss_session_path_across_world` | `pathAcrossWorld(start, goal) -> [point]?` a walkable route over the submitted world mesh, null when no mesh is submitted or no route exists, so an agent walks content across real scanned ground | all SDKs |
| `goss_session_plane_kind` | `planeKind(planeId) -> (kind, bearing)?` a submitted plane as a named kind rather than the platform's own number, and whether a thing can rest on it | all SDKs |
| `goss_session_floor_plane` | `floorPlaneId() -> id?` the lowest bearing surface the session has been shown, null when it has been shown none | all SDKs |
| `goss_session_place_on` | `placeOn(width, depth, height, occupants) -> [placement]` where a footprint fits, best surface first: the bearing plane with the most room left afterwards, each answer carrying the fraction of that surface still free | all SDKs |
| `goss_session_measure_between` | `measureBetween(from, to, fromAccuracy, toAccuracy) -> (metres, sigma, known)?` point to point with the uncertainty that follows from each end's accuracy; `known` is false when either end vouched for none | all SDKs |
| `goss_session_shared_landmarks` | `sharedLandmarks() -> [landmark]` what this device can offer another: one landmark per world anchor it holds, in its own frame, never a pose | all SDKs |
| `goss_session_align_shared` | `alignShared(theirs) -> (transform, rmsError, matched)?` the transform from the sender's origin into this one, solved over the landmarks both recognise, null under three matches | all SDKs |

### GossSession lifecycle

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_create` | `GossSession.create(engine, config)` | all SDKs |
| `goss_session_destroy` | `destroy()`; Kotlin may use `close()` | all SDKs |

### Frame submission

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_submit_frame` | `submitFrame(desc, planes)`; on web `submitFrameTexture(name, width, height, rotationDegrees, mirrored, timestampUs)`, the one plane a texture the page uploaded the video into and named through `adoptTexture` | zero-copy-capable SDKs, web included |
| `goss_session_submit_frame_copy` | `submitFrameCopy(y, yStride, uv, uvStride, width, height, rotationDegrees, mirrored, colorStandard, colorRange, timestampUs)` | platforms that expose this copy path |
| `goss_session_submit_hardware_buffer` | `submitHardwareBuffer(buffer, width, height, rotationDegrees, mirrored, timestampUs)` | Android |
| `goss_session_submit_frame_rgba_copy` | `submitFrameRgbaCopy(rgba, stride, width, height, pixelFormat, rotationDegrees, mirrored, timestampUs)` | copy-path SDKs |
| `goss_session_set_mono_mapping` | `setMonoMapping(palette, spanLow, spanHigh, kelvinPerCount, kelvinAtZero)`, how a single-channel frame is painted and what its counts mean. A span of zero reads the span from each frame; a declared span holds one scale so two frames are comparable | all SDKs |
| `goss_session_mono_reading` | `monoReading()`, what the last single-channel frame held: the extremes and mean in raw counts, where the extremes are, and the same in kelvin where a scale was declared. `GOSS_AGAIN` before a frame has been submitted | all SDKs |
| `goss_session_open_clip` | `openClip(path)`, opens a clip as a source of frames for the session. The engine decodes; the host decides when each frame lands | native SDKs |
| `goss_session_clip_submit_frame` | `clipSubmitFrame(clip, timestampUs)`, decodes the next frame and submits it as the session's frame through the same path a camera's bytes take, so the graph cannot tell them apart and a session needs no camera. `GOSS_AGAIN` at the end of the stream | native SDKs |
| `goss_session_clip_seek` | `clipSeek(clip, targetUs)`, the keyframe at or before a time, refused past the end rather than clamped | native SDKs |
| `goss_session_clip_info` | `clipInfo(clip)`, the clip's size, duration, the position last submitted, and whether it ended | native SDKs |
| `goss_session_close_clip` | `closeClip(clip)` | native SDKs |
| `goss_session_clip_step` | `clipStep(clip, frames)`, moves by whole frames and leaves the clip on the one it lands on. Forward decodes; backward seeks and decodes, because a forward-only decoder cannot step back any other way | native SDKs |
| `goss_engine_media_capabilities` | `mediaCapabilities()`, what this build's media backend declares it encodes as bit sets over the codec and container enums, so a host asks rather than assuming from the platform | all SDKs |
| `goss_session_perception_snapshot` | `perceptionSnapshot(select)`, one versioned record of what the engine currently sees: the frame, faces, hands, bodies, audio, the active lens with its node states, and the engine's own counters, each section tagged with its own version and byte length so a consumer built against an older schema steps over what it does not know. `GOSS_AGAIN` with the needed size when the buffer is short | all SDKs |
| `goss_session_perception_json` | `perceptionJson(select)`, the same record as compact JSON, projected from the binary form rather than written a second time from the session, so the two cannot drift. A section this build cannot name is reported with its tag and byte length rather than dropped | all SDKs |
| `goss_session_poll_events` | `pollEvents(capacity)`, drains the session's bounded event ring in order: faces appearing and leaving, gestures, the ladder moving, a pool turning a request away, lens nodes degrading or failing, the recording lifecycle, declared interruptions, the audio beat. The drop count says whether anything was missed and is cleared by the read | all SDKs |
| `goss_session_egress_configure` | `egressConfigure(config)`, what the brain sees and what it costs: the target edge, format, quality, the rate and byte ceilings, the source, and when a frame is worth sending | all SDKs |
| `goss_session_egress_request` | `egressRequest()`, the host asking for one frame whatever the change score says | all SDKs |
| `goss_session_egress_decide` | `egressDecide()`, whether this frame is worth sending and why, with the change score and the running sent and held counts, so a gateway can explain itself rather than guess. The budget is checked before any trigger, because a budget a trigger can talk past is not a budget | all SDKs |
| `goss_session_annotate` | `annotate(annotation, text)`, one thing an agent draws back into the frame: a box, label, point, arrow, path, highlight, mask overlay, image or meter, anchored in screen or pixel space, in the world, to a track, or to a named face region. The same id replaces rather than duplicating, and every annotation carries its own lifetime | all SDKs |
| `goss_session_annotation_remove` | `annotationRemove(id)` | all SDKs |
| `goss_session_annotation_clear` | `annotationClear()` | all SDKs |
| `goss_session_annotation_count` | `annotationCount()`, how many are live and how many adds the bound turned away, which is what tells an agent its overlay is losing annotations rather than drawing them somewhere it cannot see | all SDKs |

### Events and degradation

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_report_frame` | `reportFrame(frameTimeUs, thermal)`, hands the engine one finished frame's whole-pipeline time and the platform's thermal pressure and returns the rung now in effect. This is the ladder's only clock: deriving the period from camera timestamps was tried and removed, because a 30fps camera sits exactly on a 33.3ms budget and walked every session to passthrough. A pool that turned a frame-path request away counts as pressure here too, whatever the clock said | all SDKs |
| `goss_session_frame_cost` | `frameCost()`, what this session's frames have cost and how many went over its budget | any |
| `goss_session_degrade_level` | `degradeLevel()`, the rung in effect. A rung is what the engine is doing, not a label: strides lengthen on face, hand, pose, segmentation and ml.infer, then the segmenter stops, then the beauty chain drops to smoothing and tone, then the lens chain stops and the camera draws straight through. Capture and recording keep their full frame rate on every rung | all SDKs |

### Face tracking

Every SDK exposes the in-engine tracking, beauty, and result-readback ops
below (the "native tracking path" rows). On web they call the same symbols and
return `unsupported` unless the wasm build carries the inference stack; a web app
without it feeds tracking through the producer path (`submitFaces`,
`setSegmentationMask`) instead. So the surface is 1:1 across Swift, Kotlin, and
TS; only the underlying worker differs by build.

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_enable_face_tracking` | `enableFaceTracking(taskBundle, threads)` | native tracking path |
| `goss_session_disable_face_tracking` | `disableFaceTracking()` | native tracking path |
| `goss_session_set_tracking_filter` | `setTrackingFilter(filter)`, tunes the temporal filter every landmark stream runs through (one-euro cutoff and beta, prediction, hold window, on/off); applies to the built-in workers and to host-submitted faces, hands and bodies | all SDKs |
| `goss_session_enable_hand_tracking` | `enableHandTracking(taskBundle, threads)` | native tracking path |
| `goss_session_disable_hand_tracking` | `disableHandTracking()` | native tracking path |
| `goss_session_enable_pose_tracking` | `enablePoseTracking(taskBundle, threads)` | native tracking path |
| `goss_session_disable_pose_tracking` | `disablePoseTracking()` | native tracking path |
| `goss_session_set_pose_upper_body` | `setPoseUpperBody(enabled)`, upper-body mode; the tracked pose reports only the upper body, the lower-body joints (knees down) read absent | native tracking path |
| `goss_session_track_frame` | `trackFrame(y, yStride, uv, uvStride, width, height, colorStandard, colorRange, rotationDegrees, mirrored, timestampUs)`; feeds every enabled tracking worker, turned upright by its rotation first | native tracking path |
| `goss_session_submit_avatar_source` | `submitAvatarSource(y, yStride, uv, uvStride, width, height, colorStandard, colorRange, timestampUs)`, the NV12 still each selfie-source splat.cloud runs once to generate a held avatar | native path (NV12, like trackFrame; web feeds the still through its RGBA source path) |
| `goss_session_submit_avatar_source_rgba` | `submitAvatarSourceRgba(rgba, width, height)`, the RGBA sibling: one single-plane RGBA8 still (row major) each selfie-source splat.cloud runs once; again with no selfie avatar | native + web (the web selfie path) |
| `goss_session_face_result` | `faceResult(result)` | native tracking path |
| `goss_session_hand_result` | `handResult(result)` | native tracking path |
| `goss_session_hand_joint` | `handJoint(joint, handIndex)`, the handIndex-th tracked hand's named joint point (x, y in frame pixels, z in the same scale) so a lens pins content to a fingertip or the wrist; see the `GOSS_HAND_JOINT_*` points (palm is the middle knuckle) | native tracking path |
| `goss_session_pose_result` | `poseResult(result)` | native tracking path |
| `goss_session_enable_pet_tracking` | `enablePetTracking(detector, landmarks, threads)`, stands the pet worker up from the raw models fetch-models installs: the object detector that finds a cat or dog and the animal keypoint model that reads its crop | native tracking path |
| `goss_session_disable_pet_tracking` | `disablePetTracking()` | native tracking path |
| `goss_session_pet_result` | `petResult(result)`, the tracked pet: its kind (cat or dog), the detector box, and the 17-point animal skeleton with a score per point | native tracking path |
| `goss_session_enable_object_tracking` | `enableObjectTracking(detector, threads)`, stands the object worker up from the raw object detector fetch-models installs | native tracking path |
| `goss_session_disable_object_tracking` | `disableObjectTracking()` | native tracking path |
| `goss_session_object_result` | `objectResult(result)`, the objects in frame this tick, each with a persistent id, its class, score and box | native tracking path |
| `goss_object_class_name` | `objectClassName(classIndex)`, the detector's label for a class | all SDKs |
| `goss_session_enable_clothing_segmentation` | `enableClothingSegmentation(model, threads)`, stands the clothing segmenter up so the upper_body, lower_body and dress mask channels fill for any lens that keys them | native tracking path |
| `goss_session_disable_clothing_segmentation` | `disableClothingSegmentation()` | native tracking path |
| `goss_session_set_upscaler` | `setUpscaler(mode, sharpness)`, the upscaler for frames smaller than the output surface: bilinear (the default) or the sharp mode, a Catmull-Rom resample with a contrast-adaptive sharpen as the chain's last stage | all SDKs |
| `goss_session_enable_pet_face` | `enablePetFace(dog, cat, threads)`, attaches the face stage to the running pet worker from the two raw face landmark models | native tracking path |
| `goss_session_disable_pet_face` | `disablePetFace()` | native tracking path |
| `goss_session_pet_face_result` | `petFaceResult(result)`, the pet's face points, the crop they came from and its mouth opening as `expression` | native tracking path |
| `goss_session_pet_joint` | `petJoint(joint)`, the tracked pet's named point (an eye, the nose, the neck, the tail root, a shoulder, elbow or paw) in frame pixels | native tracking path |
| `goss_session_body_joint` | `bodyJoint(joint)`, the tracked body's named skeleton joint point (x, y in frame pixels, z in the same scale) so a lens pins content to a shoulder, a wrist, or a knee; see the `GOSS_BODY_JOINT_*` points (head, left/right shoulder, elbow, wrist, hip, knee, ankle) | native tracking path |
| `goss_session_face_pose` | `facePose(matrix)`, filling a caller-owned 16-float column-major array | native tracking path |
| `goss_session_submit_faces` | `submitFaces(faces, count)`, submits the faces tracked this frame for the multi-face path; count past `GOSS_FACE_MAX` clamps, zero clears back to the single tracker, and a face-anchored model fans out to every submitted face | native tracking path |
| `goss_session_face_count` | `faceCount()`, how many faces the last `submitFaces` kept, zero to `GOSS_FACE_MAX`; zero also means no multi-face path this frame | native tracking path |
| `goss_session_face_result_at` | `faceResultAt(index, result)`, reads the index-th submitted face; a caller loops zero to the count to visit every face | native tracking path |
| `goss_session_set_voice_bypass` | `setVoiceBypass(on)`, turns the lens's voice transform off or back on without touching what it draws, crossfaded so a switch mid-word does not click | audio path |
| `goss_session_voice_bypassed` | `voiceBypassed()`, whether the lens's voice is bypassed right now | audio path |
| `goss_session_frame_look` | `frameLook()`, how sharp and grainy the submitted footage reads | graph |
| `goss_session_matte_confidence` | `matteConfidence()`, how sure the subject matte a composite keys through is, the model's own certainty when the matte is one the engine learned | graph |
| `goss_session_frame_tone` | `frameTone()`, the average colour the footage is and how far that average can be trusted | graph |
| `goss_session_frame_depth_of_field` | `frameDepthOfField()`, how shallow the footage's own depth of field reads | graph |
| `goss_session_visemes` | `visemes()`, how much of each mouth shape the audio is speaking | audio path |
| `goss_session_identity_change` | `identityChange()`, where the face the lens wears came from and whether to disclose it | graph |
| `goss_session_worn_fit` | `wornFit(joint)`, the measured size of the part a piece rides, with its sigma, or unknown | graph |
| `goss_session_body_girth` | `bodyGirth(place)`, how far across the person is at the chest, waist or hip, with its sigma | graph |
| `goss_session_worn_size` | `wornSize(node)`, how wide the real piece a node draws is in millimetres as the document stated it, and whether that was taken off the product or is the nominal figure for its kind | graph |
| `goss_session_face_track_id` | `faceTrackId(index)`, the stable id of the index-th face, kept with the same person across frames as the submission order shuffles | native tracking path |
| `goss_session_submit_bodies` | `submitBodies(bodies, count)`, submits the bodies tracked this frame for the multi-person path; count past `GOSS_BODY_MAX` clamps, zero clears the path, and a body below the tracked presence or with no landmarks drops | native tracking path |
| `goss_session_submit_hands` | `submitHands(hands)`, submits the hands the host's own tracker found so hand signals, gestures, and joints work with no built-in worker; submitted hands win over the worker while set, and null clears the path | all SDKs |
| `goss_session_body_count` | `bodyCount()`, how many bodies the last `submitBodies` kept, zero to `GOSS_BODY_MAX` | native tracking path |
| `goss_session_body_result_at` | `bodyResultAt(index, result)`, reads the index-th submitted body; a caller loops zero to the count to visit every body | native tracking path |
| `goss_session_submit_depth` | `submitDepth(depth, width, height, near, far)`, submits one frame's depth map (metres per pixel, row major) from the host AR backend (ARKit scene depth, ARCore Depth API, WebXR depth-sensing); an empty map clears it, kept for depth occlusion | native + web depth path |
| `goss_session_submit_camera_intrinsics` | `submitCameraIntrinsics(fx, fy, cx, cy, distortion)`, submits the focal lengths and principal point in pixels of the submitted frame plus the radial distortion coefficients (k1, k2 read) an undistort.pass corrects for; an empty array or zero focal length clears them | native + web undistort |
| `goss_session_submit_orientation` | `submitOrientation(gravityX, gravityY, gravityZ, timestampUs)`, submits one device gravity sample with its timestamp; a rolling.pass reads the image-plane motion derived from consecutive samples to correct rolling-shutter skew; a near-zero vector clears the stream | native + web rolling-shutter |
| `goss_session_set_info` | `setInfo(key, value)`, feeds a host info value keyed by name, the rail an info sticker reads; a text.2d node with a matching `content_source` shows the latest value each frame (a time, a place, a sensor reading); a null or empty value clears the key | native + web info stickers |
| `goss_session_snapshot_lens_state` | `snapshotLensState() -> blob?`, serializes the active lens's parameter state to a blob a connected lens publishes for the cloud to sync to peers | native + web connected lenses |
| `goss_session_apply_lens_state` | `applyLensState(blob)`, applies a peer's lens-state blob, clamping each value into its parameter so two runtimes on the same lens converge; the deterministic tick plus the applied state is the shared state | native + web connected lenses |
| `goss_session_capture_provenance` | `captureProvenance() -> json?`, the active lens's content-provenance manifest as JSON (producer, lens id, whether the frame is model-generated or edited, and the operations that touched it) for the host to bind to a capture per C2PA | native + web provenance |
| `goss_session_capture_view` | `captureView() -> CaptureGuidance`, captures the current viewpoint (the last submitted world pose and depth) into a guided scan, marks the yaw target it covers, back-projects the depth into a deterministic gaussian reconstruction, and returns the scan's coverage | native + web guided capture |
| `goss_session_reset_capture` | `resetCapture()`, clears a guided-capture scan: its covered targets, captured poses, and reconstructed gaussians | native + web guided capture |
| `goss_session_submit_frame_bracket` | `submitFrameBracket(y, yStride, uv, uvStride, width, height, colorStandard, colorRange)`, submits one NV12 exposure of an HDR bracket, fed only to bracket-source temporal.fuse nodes; the fusion publishes once the ring holds a full bracket; again with no bracket node active | native + web HDR fusion |
| `goss_session_submit_frame_bracket_rgba` | `submitFrameBracketRgba(rgba, width, height)`, submits one RGBA exposure of an HDR bracket, converted to NV12 and fed to bracket-source temporal.fuse nodes | native + web HDR fusion |
| `goss_session_caption_segment` | `captionSegment(index)`, reads a recent diarized caption segment (0 the newest): the times it spanned, the speaker who spoke it, and its text; again when the index is past the segments held | native + web diarized captions |
| `goss_session_caption_segment_text` | folded into `captionSegment(index)` on the SDKs, reads the segment's UTF-8 text by index | native + web diarized captions |
| `goss_session_submit_segmentation_image` | `submitSegmentationImage(rgba, width, height)`, segments a host-provided still RGBA image (row major) through the running segmenter, so a gallery photo gets a mask without a camera frame; again with no segmenter enabled | native + web segmentation |
| `goss_session_set_makeup_reference` | `setMakeupReference(rgba, width, height, landmarks)`, samples a reference photo's makeup color per face part: lips, eyes, brows, and a cheek-and-forehead skin patch (the caller passes the reference face's 478 landmarks), so a `tint.pass` with `"source": "reference"` paints the live face in that color and a foundation over `face_skin` matches the reference's skin tone; empty landmarks clears it | native + web makeup |
| `goss_session_face_region` | `faceRegion(region, outXyz)`, the newest tracked face's named attach point (x, y in frame pixels, z in the same scale) so a lens pins content to the forehead, glabella, nose tip, chin, an eye, a cheek, an ear, or the mouth centre/corner; see the `GOSS_FACE_REGION_*` points | native tracking path |
| `goss_session_set_face_landmarks` | `setFaceLandmarks(points)`; web adds `sourceWidth, sourceHeight` since its analysis resolution is decoupled from the rendered frame's | Web analysis-producer path |
| `goss_session_set_segmentation_mask` | `setSegmentationMask(mask)`, a mask_side x mask_side float mask a host tracking module produced, uploaded as the subject texture | all SDKs (host-produced masks) |
| `goss_session_segmentation_channels` | `segmentationChannels()`, a bitmask over the mask channels the active lens samples | all SDKs |
| `goss_session_set_segmentation_class_mask` | `setSegmentationClassMask(channel, mask)`, one class channel's mask uploaded as the texture that channel's passes sample | all SDKs |

### Segmentation

The in-engine segmenter runs a model on the camera frames. The contract is
`enableSegmentation(model, threads)`: the model bytes are any square RGB
segmenter, the thread count is the worker parallelism. The core reads each
model's own tensor dimensions, so the bytes can carry any output resolution and
up to 32 classes; it resamples the model's native mask onto the canonical
`mask_side x mask_side` grid, covering the portrait segmenters and scene
segmenters like the 21-class deeplab model alike. `segmentationChannels()` then
reports the loaded model's class count. A build with no inference stack (the web
wasm engine by default) returns `unsupported`, and the web producer path
(`setSegmentationMask`) supplies masks from its own tracking module instead.

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_enable_segmentation` | `enableSegmentation(model, threads)`, runs the in-engine segmenter on the camera frames | all SDKs (web returns `unsupported` without an inference stack) |
| `goss_session_disable_segmentation` | `disableSegmentation()`, tears the segmenter down | all SDKs |
| `goss_session_allow_model_digest` / `goss_session_clear_model_allowlist` | `allowModelDigest(digest)` / `clearModelAllowlist()`, allowlist a bring-your-own model by its 32-byte SHA-256 so an unlisted net is refused at enable time and at every lens model loader; none set admits any model | all SDKs |
| `goss_session_provide_lens_asset` | `provideLensAsset(name, bytes)`, stages one bundle asset's bytes in memory under its manifest name ahead of a JSON activation, so a filesystem-less host runs the whole lens from memory - images, LUTs, sprites, face textures, glTF models and shader binaries (as `shaders/<stem>.<profile>.bin`) as well as the inference nets; empty bytes remove the name | all SDKs |
| `goss_session_sprite_transform` | `spriteTransform(nodeId)`, reads a placed sprite.2d, text.2d or video.texture node's live rect and its turn in degrees - the authored angle, plus any bound parameter, plus any gesture - so a host can draw selection handles or persist where a sticker was left | all SDKs |
| `goss_session_ml_output` | `mlOutput(nodeId, tensor)`, one ml.infer node's whole published output tensor into caller memory, GOSS_AGAIN with the size when the buffer is short, so a detection, embedding, or logits vector leaves the engine | all SDKs |
| `goss_session_ml_mask` | `mlMask(nodeId)`, one ml.infer node's mask-bound output resampled to the fixed segmentation plane; refused when the node binds no mask | all SDKs |

### Beauty

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_enable_beauty` | `enableBeauty(resourceDir)` | supported SDKs (returns `unsupported` on a host whose GL context cannot be created, and on builds without the effects engine) |
| `goss_session_disable_beauty` | `disableBeauty()` | supported SDKs |
| `goss_session_set_beauty` | `setBeauty(effect, amount)` | supported SDKs |
| convenience | `setWhiten(amount)` | supported SDKs |
| convenience | `setSmooth(amount)` | supported SDKs |
| convenience | `setThinFace(amount)` | supported SDKs |
| convenience | `setBigEye(amount)` | supported SDKs |
| convenience | `setLipstick(amount)` | supported SDKs |
| convenience | `setBlush(amount)` | supported SDKs |
| `goss_session_set_beauty_lut` | `setBeautyLut(slot, rgba, width, height)` | Web ABI path; `loadWhitenLuts(url)` may exist as I/O sugar |
| `goss_session_set_beauty_makeup_texture` | `setBeautyMakeupTexture(effect, rgba, width, height)` | Web ABI path; `loadMakeupTextures(url)` may exist as I/O sugar |
| `goss_session_beautify_frame` | `beautifyFrame(rgbaIn, rgbaOut, width, height)` | supported SDKs |

### LensRegistry

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_activate_lens` | `activateLens(manifestJson)`, composing any components from the staged `components/<bundle>/manifest.json` first, answering whether every node reached ready. `GOSS_LENS_NODE_FAILED` means the lens is live and a node the manifest did not mark `"optional": true` could not do what it asked, which the node reports name; the SDKs return that as false rather than an error, since the lens is drawing | all SDKs |
| `goss_session_activate_lens_from_directory` | `activateLensFromDirectory(bundlePath)`, the same answer from a bundle directory | native SDKs |
| `goss_session_deactivate_lens` | `deactivateLens()` | all SDKs |
| `goss_session_tick_lens` | `tickLens(dtUs, signals)` | all SDKs |
| `goss_session_fire_event` | `fireEvent(name)`, fires a named event the next `tickLens` delivers to the lens's `event('name')` triggers for exactly one tick, then clears - drives an on-screen effect from an app-level moment (a reaction, an arriving gift); the engine knows the name, never its meaning. Buffered without allocation | all SDKs |
| `goss_session_define_source` / `goss_session_remove_source` | `defineSource(name)` / `removeSource(name)`, register or drop a named RGBA source for multi-source composition; the camera is the implicit source 0 | all SDKs |
| `goss_session_submit_source_frame_rgba_copy` | `submitSourceFrame(name, rgba, ...)`, uploads one RGBA/BGRA frame into a named source's own texture, from an array or from the buffer a decoder already holds | all SDKs |
| `goss_session_submit_source_frame` | `submitSourceFrame(name, desc, planes)` hands a named source one BGRA or RGBA frame zero-copy, the one plane a platform texture wrapped the way the camera's own frame is, so a second lens composites at no per-frame copy | Swift, Kotlin (native handles); the web SDK copies; on web `submitSourceFrameTexture(name, textureName, width, height)`, the plane a texture the page uploaded and named through `adoptTexture` |
| `goss_session_submit_source_hardware_buffer` | `submitSourceHardwareBuffer(name, desc, buffer)`, a named source's NV12 frame as a platform hardware buffer, the zero-copy ingress the camera already had; without it a second camera or a screen reaches the compositor only through a full RGBA copy, on the target whose buffers are the reason zero-copy exists | Android, where the platform has the buffer |
| `goss_session_set_layout` / `goss_session_clear_layout` | `setLayout(arrangement)` / `clearLayout()`, composites the camera and named sources side-by-side, top-bottom, picture-in-picture, in a grid, or overlaid full-frame and stacked by opacity (Duet, Stitch, live grids, a timeline's transition seam); clear returns to a single camera | all SDKs |
| `goss_session_set_source_composite` | `setSourceComposite(name, opacity, keyMode, keyR, keyG, keyB, similarity)`, a per-source blend: opacity, `keyMode` 1 mattes from source alpha, 2 chroma-keys against (keyR,keyG,keyB) within a similarity threshold, 3 keys by a supplied per-source mask; the name "camera" addresses the base | all SDKs |
| `goss_session_submit_source_mask` | `submitSourceMask(name, rgba, width, height)`, uploads a per-source matte for `keyMode` 3 (the red channel is the mask), so an opaque guest is keyed to a subject without a baked alpha | all SDKs |
| `goss_session_enable_source_segmentation` | `enableSourceSegmentation(name, model, threads)`, runs the engine's own segmenter on a source's frames so its `keyMode` 3 matte is computed on-device (a virtual background for a remote guest); the model is the selfie/hair net `enableSegmentation` takes and an empty model tears it down | all SDKs |
| `goss_session_define_screen_share` | `defineScreenShare(name)`, a source that letterboxes to fit its cell instead of stretching | all SDKs |
| `goss_session_submit_location` | `submitLocation(lat, lon, accuracy, ts)`, feeds a location fix; the engine computes `geo.in_region` on-device and the location never crosses back over the ABI | all SDKs |
| `goss_session_set_geofence` / `goss_session_clear_geofence` | `setGeofence(lat, lon, radius)` / `clearGeofence()`, sets the circle a geofilter lens is active within, derived by the app from the lens's intended place | all SDKs |
| `goss_session_set_geofence_bbox` / `goss_session_set_geofence_polygon` | `setGeofenceBbox(minLat, minLon, maxLat, maxLon)` / `setGeofencePolygon(coords, vertexCount)`, an axis-aligned box or a polygon ring (three to 64 lat/lon vertices) the geofilter lens is active within | all SDKs |
| `goss_session_set_named_geofence` / `goss_session_clear_named_geofences` | `setNamedGeofence(name, lat, lon, radius)` / `clearNamedGeofences()`, named circular regions alongside the default one, so a lens fires `geo.in_region('name')` for its own place among several | all SDKs |
| `goss_session_set_named_geofence_polygon` | `setNamedGeofencePolygon(name, vertices)`, a named region that is a ring of `(lat, lon)` pairs (three or more), the non-circular counterpart for named regions | all SDKs |
| `goss_session_set_geo_accuracy` | `setGeoAccuracy(maxAccuracyM)`, refuses a fix vaguer than this so a lens does not fire on an uncertain location; zero clears the gate | all SDKs |
| `goss_session_parameter_value` | `parameterValue(name)`, reads a live lens parameter by name, including whatever a script node last wrote | all SDKs |
| `goss_session_set_parameter` | `setParameter(name, value)`, writes a live lens parameter by name, clamped into the range the manifest declares: the call a strength or amount dial makes | all SDKs |
| `goss_session_lens_requirements` | `lensRequirements()`, the `GOSS_LENS_WANTS_*` bits the worn lens needs of its host: face, body, hands, segmentation, clothing, scene, world, physics, audio | all SDKs |
| `goss_session_pull_audio` | `pullAudio(out, frames)`, the next block of mixed lens audio (interleaved s16) a play_sound trigger produced, for the SDK to route to platform audio out; silence when no lens sound is active | all SDKs |
| `goss_session_caption_text` | `captionText(nodeId)`, the latest caption an audio.infer node CTC-decoded, by the node's id, as UTF-8 (a length probe sizes the buffer); again when that node has no caption yet | native + web captions |
| `goss_session_set_dubbing` | `setDubbing(enabled)`, enables or disables on-device dubbing: when on, a dub-bound audio.infer node synthesizes its decoded caption or translation to speech and plays it into the lens mixer; off by default | native + web dubbing |
| `goss_session_mix_output_audio` | `mixOutputAudio(mic, frameCount, sampleRate, channels)`, folds the lens sound into the caller's outgoing call/live audio track and returns the mixed interleaved s16 - the lens mixer's 48 kHz mono resampled to the track's rate and summed with saturation into every channel; a null mic mixes the lens sound over silence. Advances the lens mixer once, so it replaces `pullAudio` on the call path | all SDKs |

### Capture controls

Declarative hardware and chrome intent the engine validates, normalizes, and
stores; the SDK reads it back and drives the platform camera, recorder, and
capture UI. The engine never touches camera hardware.

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_set_camera_controls` | `setCameraControls(controls)`, stores camera-hardware intent (flash/torch, focus mode + point, exposure mode + bias, zoom, mirror-save policy) after the engine validates and normalizes every field | all SDKs |
| `goss_session_camera_controls` | `cameraControls()`, reads the normalized controls back for the SDK to apply to AVFoundation / CameraX / getUserMedia | all SDKs |
| `goss_session_set_recording_policy` | `setRecordingPolicy(policy)`, stores how the SDK should record (clip cap, min clip, single/multi-clip segments, loop, speed preset, mic mute, save-original, stabilization); the engine never drives the recorder | all SDKs |
| `goss_session_recording_policy` | `recordingPolicy()`, reads the normalized policy back for the SDK to apply to the platform recorder | all SDKs |
| `goss_session_set_capture_ui` | `setCaptureUi(ui)`, stores the capture chrome the app draws (grid, level, shutter mode, self-timer, night mode, front-screen flash); the front-screen flash is a fill the app draws, never baked into the captured frame | all SDKs |
| `goss_session_capture_ui` | `captureUi()`, reads the normalized capture-UI intent back | all SDKs |

### Brush

Screen and world-anchored freehand drawing. The engine owns stroke state and
the undo/redo stacks; the app feeds points and pulls the finished triangle
ribbon for the renderer to draw.

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_brush_set_style` | `setBrushStyle(r, g, b, a, width)`, colour and width for the next stroke | all SDKs |
| `goss_session_brush_set_mode` | `setBrushMode(mode)`, preset for the next stroke: 0 pen, 1 highlighter, 2 marker, 3 neon (additive), 4 stamp | all SDKs |
| `goss_session_brush_set_stamp` | `setBrushStamp(rgba, width, height)`, the RGBA sprite a stamp-mode stroke lays along its length (an emoji or icon the host rasterizes) | all SDKs |
| `goss_session_brush_begin` / `goss_session_brush_point` / `goss_session_brush_end` | `beginStroke()` / `addStrokePoint(x, y)` / `endStroke()`, a stroke in normalized screen space | all SDKs |
| `goss_session_brush_undo` / `goss_session_brush_redo` / `goss_session_brush_clear` | `undoStroke()` / `redoStroke()` / `clearStrokes()`, the stroke stacks | all SDKs |
| `goss_session_brush_erase_at` | `eraseStrokes(x, y, radius)`, removes committed strokes within radius of a point (refused mid-stroke), returning the count | all SDKs |
| `goss_session_brush_vertices` | `brushVertices(out, capacityFloats)`, pulls the triangle ribbon (x, y, r, g, b, a per vertex); a null out reports the float count to size for | all SDKs |
| `goss_session_ar_brush_set_style` / `goss_session_ar_brush_set_mode` | `setARBrushStyle(r, g, b, a, width)` / `setARBrushMode(mode)`, the world-anchored brush's style and preset | world-tracking SDKs |
| `goss_session_ar_brush_begin` / `goss_session_ar_brush_point` / `goss_session_ar_brush_end` | `beginARStroke()` / `addARStrokePoint(x, y, z)` / `endARStroke()`, a stroke in the world frame the platform reports poses in; nothing draws without live world tracking | world-tracking SDKs |
| `goss_session_ar_brush_undo` / `goss_session_ar_brush_redo` / `goss_session_ar_brush_clear` | `undoARStroke()` / `redoARStroke()` / `clearARStrokes()`, the world-brush stacks - the same undo/redo pair the screen brush has, so one rail drives both; a fresh stroke drops the redo future | world-tracking SDKs |
| `goss_session_touch` | `touch(phase, pointerId, x, y)` feeds one screen touch event per finger (phase 0 began, 1 moved, 2 ended, 3 cancelled; x and y normalized 0..1) so the engine recognizes the gestures a lens reacts to (tap, double tap, long press, swipe, pinch, rotate, drag) and the pointer position, delivered to the lens at the next `tickLens` | all SDKs |
| `goss_session_pull_haptic` | `pullHaptic()` drains one haptic a `haptic` trigger queued this tick (a style index 0 light..7 failure and a 0..1 intensity), reporting none-left so the host loops it after `tickLens` and buzzes the device; the engine names the buzz, the platform makes it | all SDKs |
| `goss_session_flash_risk` | `flashRisk()` reads the photosensitivity risk (0..1) the flash detector last reported for the frames the session was fed, the same value a lens reads as `safety.flash_risk`; the host shows the warning, the engine only measures | all SDKs |
| `goss_session_grab` / `goss_session_release` | `grab(x, y, z)` grabs the nearest dynamic physics body to a world point and drags it there, driving it kinematically so it gathers throw velocity; `release()` lets it fly off dynamic again | all SDKs |
| `goss_session_add_collider` / `goss_session_erase_collider` | `addCollider(x, y, z)` drops a static sphere collider at a world point that content lands on live; `eraseCollider(x, y, z, radius)` removes every live collider within radius - drawing and erasing a 2D collider world | all SDKs |
| `goss_physics_hair_remove` | `physicsHairRemove(hairId)`, releasing one solver hair by the id the physics world assigned it - the pair of the acquire a hair lens performs at activation, so a hair retires mid-session without tearing the physics world down | all SDKs |

## Lens graph vocabulary

`activateLens` takes a manifest whose render graph is built from a fixed set of
node and pass types, and whose segmentation-driven passes name a fixed set of
mask channels. These names are the manifest contract, not `goss_*` operations,
so they live in the engine rather than the table above; they are listed here so
an SDK author knows what a lens can ask for.

The node and pass types (`NodeType` in
[core/lens/runtime.zig](../core/lens/runtime.zig)) are `beauty.face`,
`beauty.reshape`, `beauty.lipstick`, `beauty.blusher`, `shader.pass`,
`lut.pass`, `blend.pass`, `blur.pass`, `grade.pass`, `bloom.pass`, `dof.pass`,
`fog.pass`, `outline.pass`, `tint.pass`, `smooth.pass`, `retouch.pass`,
`matte.refine`, `stylize.pass`, `edge.pass`, `warp.pass`, `reshape.bank`,
`trail.pass`, `ssr.pass`, `env.pass`,
`model.gltf`, `mesh.face`, `draw.board`, `layout.composite`, `sprite.2d`,
`text.2d`, and `video.texture`. A `tint.pass` carries a `normal`, `multiply`,
or `screen` blend mode.

A `shader.pass` node's fragment shader can itself be a material graph whose ops
(`NodeKind` in [core/material/graph.zig](../core/material/graph.zig)) are the
sources `uv`, `time`, `constant`, `uniform`, `texture`; `sample`; the maths
`add`, `subtract`, `multiply`, `divide`, `power`, `min`, `max`, `atan2`, `dot`,
`distance`, `normalize`, `length`, `saturate`, `abs`, `floor`, `fract`, `sin`,
`cos`, `sqrt`, `clamp`, `refract`, `step`, `smoothstep`, `mod`, `mix`; the
vector ops `split`, `combine3`, `combine4`, `colormatrix`; the shading
`lambert`, `fresnel`; and the graph root `output`.

The mask channels a pass can name, which `segmentationChannels()` reports a
bitmask over (`mask_channels` in
[core/lens/manifest.zig](../core/lens/manifest.zig)), are `person`,
`background`, `hair`, `body_skin`, `face_skin`, `clothes`, `others`, `head`,
`hand`, `lips`, `eyes`, `brows`, `iris`, `teeth`, `contour`, `highlight`,
`lash_line`, `under_eye`, `nasolabial`, `sclera`, `t_zone`, and `neck`. The
person and multiclass channels ride the segmenter; the rest ride the face and
hand landmarks instead, from the worker or from the host's own submissions.

## Web tracking module

The web SDK's face, hand, pose, and segmentation tracking run in a separate
wasm module (`gosslens_tracking.wasm`, built by `zig build tracking-wasm`),
not through the frozen C ABI - wasm has no threads here, so the main engine
module can't host the tracking worker the native targets run in-process. The
face exports below are their own small contract, wrapped by the web SDK's
`GossFaceTracker`; the same module adds `goss_pose_*`, `goss_pet_*`, `goss_hand_*`, and
`goss_segmentation_*` exports wrapped by `GossPoseTracker`, `GossHandTracker`,
and `GossSegmenter`:

| Export | Contract |
|---|---|
| `goss_tracking_alloc(size)` / `goss_tracking_free(ptr, size)` | module-heap staging for the buffers below |
| `goss_tracking_result_size()` | byte size of the result struct, `goss_face_result`'s frozen layout |
| `goss_tracking_create(taskPtr, taskLen)` | instance from task-bundle bytes; zero on rejection |
| `goss_tracking_destroy(instance)` | releases the instance |
| `goss_tracking_process(instance, rgba, width, height, timestampUs)` | synchronous inference over one RGBA frame; nonzero refuses the frame |
| `goss_tracking_result(instance, out)` | copies the newest published result; nonzero until one exists |

These names stay `goss_tracking_*`, never gain platform variants, and a
change here is an ABI change with the same review bar as
`include/gosslens.h`.

### Automatic edit

The engine measures media and music once, a template says how a cut is paced,
and the planner returns an ordered cut list on the beat. The same inputs and
seed always plan the same edit, so a host offers a row of templates and
switches between them with no further measurement. The template format is
[EDIT-TEMPLATE-FORMAT.md](EDIT-TEMPLATE-FORMAT.md).

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_engine_analyze_sound` | `analyzeSound(samples, sampleRate, channels, id)`, measures a track once into a descriptor: its beat grid, where its passages change and how it feels. Run at ingest and stored beside the track, so choosing a song later needs no audio | all SDKs |
| `goss_engine_measure_photo` | `measurePhoto(rgba, width, height)`, the quality, focus point and feel of one still, so a camera roll is ranked without opening an edit | all SDKs |
| `goss_engine_template_count` / `goss_engine_template_at` | `templateCount()` / `templateAt(index)`, the templates this engine can cut with, which is how a host draws the row a viewer picks from | all SDKs |
| `goss_engine_template_register` | `registerTemplate(json)`, adds an authored template and returns its index; a malformed template is refused whole, and an id already held is replaced only by a later version | all SDKs |
| `goss_engine_autocut_frame_at` | `autoCutFrameAt(handle, timeValue, timeRate)`, the reel at an explicit time as a value over a rate, holding the outgoing source, the incoming source and how far through the join the frame is; a seek answers the same whatever order the times are asked in | all SDKs |
| `goss_engine_autocut_to_vtt` | `autoCutToVtt(handle)`, the reel's captions as WebVTT, a timed-text format any player reads; captions are a track of the project rather than a reported loss | all SDKs |
| `goss_project_open` / `goss_project_close` | `openProject()` / `closeProject(project)`, the canonical editable object | all SDKs |
| `goss_project_from_autocut` | `projectFromAutoCut(handle, prefix)`, the plan an automatic edit built, as a project a person can open and move | all SDKs |
| `goss_project_from_otio` | `projectFromOtio(json)`, a project read from an interchange document, with what the subset could not carry counted | all SDKs |
| `goss_project_to_otio` | `projectToOtio(project)`, the project as an interchange document | all SDKs |
| `goss_project_template_pin` | `projectTemplatePin(project)`, the template a project was drawn by and the digest it had then, so a template replaced afterwards does not silently change an open project | all SDKs |
| `goss_project_pin_resource` | `projectPinResource(project, kind, name, digest)`, a package or an asset a project resolved, with the digest it had then | all SDKs |
| `goss_project_resource_count` / `goss_project_resource_at` | `projectResourceCount(project)` / `projectResourceAt(project, index)`, what a project was built from, so drift in a registry is visible rather than silent | all SDKs |
| `goss_project_add_track` | `projectAddTrack(project, kind, name)`, a track of pictures or sound | all SDKs |
| `goss_project_add_clip` | `projectAddClip(project, track, index, name, media, start, end, rate)`, a clip at a position, or at the end | all SDKs |
| `goss_project_add_text` / `goss_project_add_effect` / `goss_project_track_role` | `projectAddText(track, index, text, start, end, rate)`, `projectAddEffect(track, index, effect, timeScalar)`, `projectTrackRole(track)`: a text item carries the words to draw on a text track, an effect hangs on the clip at an index with the scalar a linear retime reads, and a role says what a track carries. The interchange edition has kinds only for video and audio, so text, graphics and effect tracks ride a video track with the role written in its metadata | all SDKs |
| `goss_project_frame_at` / `goss_project_export_walk` / `goss_project_media_at` | `projectFrameAt(timeValue, timeRate)`, `projectExportWalk(...)`, `projectMediaAt(item)`: the reel the project describes, answered from the project's own tracks rather than from a plan kept beside it, so an edited project renders and exports as itself. The item index a frame reports resolves to the media name the document carries | all SDKs |
| `goss_project_read_capabilities` | `projectCapabilities()`, what this build of the project API can do, read from its own limits: the track roles it edits, how many tracks and children it holds, the transitions it draws and imports, and the interchange edition it reads and writes | all SDKs |
| `goss_project_set_transition` | `projectSetTransition(project, track, index, transition, inValue, outValue, rate)`, a join before a clip, by the name the registry carries | all SDKs |
| `goss_project_remove_child` / `goss_project_move_child` | `projectRemoveChild(...)` / `projectMoveChild(...)`, the two edits a timeline drag is made of | all SDKs |
| `goss_project_track_count` / `goss_project_track_at` | `projectTrackCount(project)` / `projectTrackAt(project, track)`, the tracks and what each carries | all SDKs |
| `goss_project_clip_at` | `projectClipAt(project, track, index)`, one clip, gap or transition of a track | all SDKs |
| `goss_engine_autocut_audio_open` / `goss_engine_autocut_audio_close` | `openAudioBed(handle, sampleRate, channels)` / `closeAudioBed(bed)`, a reel's audio being assembled | all SDKs |
| `goss_engine_autocut_audio_add` | `audioBedAdd(bed, item, samples, frames)`, one item's audio, or the chosen track with `GOSS_AUTOCUT_MUSIC_ITEM` | all SDKs |
| `goss_audio_keep_part` | `audioKeepPart(part, strength, channels, samples, frames)`, one part of a sound kept: harmonic holds a pitch, percussive does not | all SDKs |
| `goss_engine_autocut_audio_add_bus` / `goss_engine_autocut_audio_route` / `goss_engine_autocut_audio_route_music` | `audioBedAddBus(...)`, `audioBedRoute(...)`, `audioBedRouteMusic(...)`: a reel's audio mixes through buses rather than one bus. A bus carries its own level and may feed another, an item feeds a bus and may send to a second at a level, and the music takes a route of its own. A bus of -1 is the mix itself, and a bus feeding one already carried goes to the mix rather than round a circle | all SDKs |
| `goss_engine_autocut_audio_mix` | `audioBedMix(bed)`, every cut's audio placed where the plan puts it and at the gain it gave, the music ducked under it, with the programme loudness of the result | all SDKs |
| `goss_muxer_open` / `goss_muxer_close` | `openMuxer()` / `closeMuxer(handle)`, a file being written; closing without finishing cancels an export and leaves no partial file | all SDKs |
| `goss_muxer_add_track` | `muxerAddTrack(handle, kind, timescale, codec, configKind, config, width, height, channels, sampleRate)`, declares a track and the decoder configuration its samples need | all SDKs |
| `goss_muxer_add_sample` | `muxerAddSample(handle, track, bytes, duration, sync, compositionOffset)`, one encoded sample with the composition offset a reordering codec reports, copied so an encoder may reuse its buffer at once | all SDKs |
| `goss_muxer_finish` | `muxerFinish(handle)`, the finished container bytes, written from the samples fed so far | all SDKs |
| `goss_engine_autocut_bind_media` / `goss_engine_autocut_set_decoder_budget` / `goss_engine_autocut_advance` / `goss_engine_autocut_frame_bgra` | `autoCutBindMedia(item, path)`, `autoCutSetDecoderBudget(capacity, prefetchUs)`, `autoCutAdvance(whenUs)`, `autoCutFrame(item, whenUs)`: a reel names more media than a machine holds decoders for, so the scheduler decides what is open at an instant, reading ahead by the prefetch the host set. A step reports what opened, what closed, what the budget could not hold and what it holds now; a frame is decoded by seeking inside media the scheduler already holds, and an item nothing holds open is refused rather than opened behind the budget's back | all SDKs |
| `goss_engine_autocut_reel_frame_bgra` | `autoCutReelFrame(whenUs, side)`, one side of the reel at an instant (0 outgoing, 1 incoming) decoded from media the scheduler holds open, read where the cut's own speed ramp puts it rather than at a time the host worked out | all SDKs |
| `goss_engine_autocut_export_walk` | `autoCutExportWalk(handle, rateNumerator, rateDenominator, sampleRate)`, how many frames and samples an export covers at an exact cadence, so 30000/1001 is itself and a frame index never drifts | all SDKs |
| `goss_engine_autocut_live_sources` | `autoCutLiveSources(handle, fromValue, toValue, timeRate, capacity)`, the media a reel needs resident over a time range, so a host binds textures for the overlapping cuts rather than for the whole project | all SDKs |
| `goss_reading_decide` | `readingDecide(score, calibration, threshold)`, a threshold comparison that abstains on a reading nothing measured, so reliability is never inferred from a model's own number | all SDKs |
| `goss_color_upsample_chroma` / `goss_color_downsample_chroma` | `colorUpsampleChroma(...)` / `colorDownsampleChroma(...)`, a subsampled chroma plane read back at full resolution and written back at its own size. The siting is part of the question: BT.601 puts chroma on the first luma sample of a pair and BT.709 and BT.2020 put it between the two, and reading one as the other shifts colour at every edge | all SDKs |
| `goss_color_orient_frame` | `colorOrientFrame(width, height, orientation, rgba)`, a frame drawn the way it is meant to be seen, by the EXIF arrangement a file carries. A quarter turn swaps the frame's axes, and the size it lands at is reported so a caller allocates for it | all SDKs |
| `goss_color_convert_frame` | `colorConvertFrame(fromSpace, fromTransfer, toSpace, toTransfer, toneMapPeak, width, height, rgba)`, a whole frame moved between spaces and transfer functions, alpha untouched | all SDKs |
| `goss_color_convert` | `colorConvert(fromSpace, fromTransfer, toSpace, toTransfer, rgb)`, one RGB triple moved between spaces and transfer functions through linear light, which is converting rather than tagging. The spaces are sRGB, Display-P3, Rec.2020, ACES2065-1 and ACEScg, and a move between two different whites adapts rather than pretending they are the same | all SDKs |
| `goss_engine_autocut_checkpoint` | `autoCutCheckpoint(handle, timeValue, timeRate, warmupUs, frameUs)`, where a renderer must start and how many frames to run first when an effect depends on what came before; the window never crosses a cut | all SDKs |
| `goss_engine_autocut_render_frame` | `autoCutRenderFrame(handle, timeValue, timeRate, width, height, from, to)`, the reel's own frame at a time, each side read through its cut's rectangle and wearing its cut's exposure and white balance | all SDKs |
| `goss_session_set_join_texture` | `setJoinTexture(name)`, binds a defined source as the texture an imported transition named for itself, the one texture beyond the two frames such a shader may read. An empty name unbinds it, and a source nobody defined is refused | all SDKs |
| `goss_session_set_join_import` | `setJoinImport(importId, knob)`, draws the join through one of the imported transitions with the knob its author declared, rather than a registry recipe. The id is one-based in import order and zero goes back to the registry | all SDKs |
| `goss_session_set_join_layers` | `setJoinLayers(fromRect, toRect, fromExposure, fromWhiteBalance, toExposure, toWhiteBalance)`, what each side of a join reads and wears, which are a cut's own fields | all SDKs |
| `goss_session_set_join` / `goss_session_clear_join` | `setJoin(from, to, transition, progress)` / `clearJoin()`, two defined sources joined at the head of the composite by the transition's own recipe, which is the same arithmetic the reference uses. A join mixes in the encoding the frames carry, with each side's alpha carried straight rather than multiplied into its colour; moving between encodings is what the colour ops are for | all SDKs |
| `goss_composite_join` | `compositeJoin(transition, progress, width, height, from, to)`, one frame of a join composed on the CPU from the transition's own sampling, which is the reference a GPU path is held to | all SDKs |
| `goss_composite_blend` | `compositeBlend(mode, backdrop, source)`, one source colour over one backdrop colour by the W3C compositing and blending formulas, so a host drawing its own overlay uses the engine's arithmetic | all SDKs |
| `goss_lens_verify_package` | `verifyPackage(bytes, publicKey, signature)`, whether a package is the one its author signed, which is what a host asks before anything inside it runs. A malformed key or signature is refused as an argument; bytes that simply do not verify answer no | all SDKs |
| `goss_svg_render` | `renderDrawing(document, width, height)`, a drawing drawn rather than described: every shape it carries, placed by the view box into the pixels asked for, filled with its own colour or the gradient it names. Patterns, text and images stay named rather than drawn | all SDKs |
| `goss_lottie_render_frame` | `renderAnimationFrame(document, frame, width, height)`, one frame of an animation document drawn rather than described: every shape layer live at that frame, through its own transform, filled with the colour its author gave. Strokes, text, masks and mattes are not drawn and the reader names them | all SDKs |
| `goss_lottie_archive_count` / `goss_lottie_archive_animation` | `lottieArchiveCount(bytes)` / `lottieArchiveAnimation(bytes, index)`, the animations a dotLottie archive carries and one of them as the document it is, so the reader that reads a bare document reads an archived one too | all SDKs |
| `goss_material_materialx_to_glf` | `materialXToGlf(document)`, the imported material as the JSON a lens carries, so a document becomes a material packaged and drawn through the same path an authored one takes. A document naming anything this engine does not draw writes nothing rather than a graph with a hole in it | all SDKs |
| `goss_scene_read_usd` | `readScene(document)`, what a scene document holds in its text form: the prims this engine carries, the geometry they state, the layers and assets they point at, the stage's own units, and how much of it the reader did not carry. Reading is not building: a host resolves the references and builds what it wants | all SDKs |
| `goss_scene_usd_layer` | `provideSceneLayer(name, document)`, gives the engine a scene layer by the name other layers use for it, so a stage read afterwards composes its sublayers, references and payloads from it in the published strength order (local, inherits, variants, references, payloads, specializes) | all SDKs |
| `goss_engine_decode_exr` | `decodeExr(bytes) -> (rgba, width, height)?`, an OpenEXR scanline image as interleaved reals through the reader the engine carries: half and float channels, plain or deflated a line or sixteen lines at a time, a channel the file lacks filled the format's own way | all SDKs |
| `goss_engine_encode_exr` | `encodeExr(width, height, rgba, half) -> bytes?`, interleaved reals written as an OpenEXR scanline image, half or float channels deflated a line at a time, so a picture leaves this engine in the interchange form a compositor reads | all SDKs |
| `goss_scene_usd_forget_layers` | `forgetSceneLayers()`, lets every provided scene layer go, so the next stage read composes from nothing but its own text | all SDKs |
| `goss_scene_usd_write` | `writeSceneCrate(document)`, a stage read from its text, binary crate or package with the layers provided and written as a binary crate layer, the adopted subset in the tables the rest of the pipeline reads | all SDKs |
| `goss_scene_usd_mesh` | `sceneMesh(document, index)`, one mesh out of a scene document as the points, face corners and indices a builder needs, with the transform the prim carries | graph |
| `goss_scene_usd_skin` | `sceneSkin(document, index)`, one skinned mesh's binding, the joint indices and weights so many per point with how many influences each point carries | all SDKs |
| `goss_scene_usd_skeleton` | `sceneSkeleton(document, index)`, one skeleton's joint count with the rest and bind transforms of every joint and the skeleton's transform | all SDKs |
| `goss_scene_usd_camera` | `sceneCamera(document, index)`, one camera out of a scene document in the schema's own units, focal length, apertures, clipping range, f-stop, focus distance and projection, with its transform | all SDKs |
| `goss_scene_usd_light` | `sceneLight(document, index)`, one light out of a scene document, its shape by the schema's type, intensity, exposure, colour, radius and cone angle, with its transform | all SDKs |
| `goss_wardrobe_transfer` | `wardrobeTransfer(model, wearer, garment, garmentMask, width, height, occluder)`, the garment in one picture drawn onto the person in another through the learned transfer, keeping the wearer's own alpha and whatever the occluder marks in front of the cloth | all SDKs |
| `goss_session_camera_motion` | `cameraMotion()`, which way the picture moved since the last frame and how much of it moved rather than changed, so a host matches its own drawing to the motion the engine already smears a scene along | all SDKs |
| `goss_session_reset_tracking` | `resetTracking()`, forgets everyone the session is tracking and keeps every model, so a camera switch or a new clip starts from nobody rather than from the last person seen | all SDKs |
| `goss_session_body_build` | `bodyBuild()`, the build the engine reads off the subject in the order a lens states its body sculpt, so a garment follows this wearer rather than a generic body. Nothing is stated until all three bands are measured | all SDKs |
| `goss_session_fit_to_measured_body` | `fitToMeasuredBody(on)`, whether the body sculpt and the garments over it follow the measured build instead of the one the lens states | all SDKs |
| `goss_grade_cdl_read` / `goss_grade_cdl_write` | `readGrade(document)` / `writeGrade(grade)`, a colour decision list read into the slopes, offsets, powers and saturation it carries, and written back as the document another tool reads | all SDKs |
| `goss_grade_cdl_apply` | `applyGrade(grade, rgb)`, one colour through a grade in the published order: slope, offset, power, then saturation about the luminance it defines | all SDKs |
| `goss_grade_clf_apply` | `applyLookDocument(document, rgb)`, a colour through a published look document: every process node in the order the file lists them, each read down to the unit range from the depth it states, the matrix, range, log, exponent, decision list and tables included; what the file holds that is not run is counted | all SDKs |
| `goss_grade_clf_apply_with` | `applyLookDocument(document, references, rgb)`, a colour through a published look document whose references the host resolved, the paths the document names and the documents they name followed in place; half-domain and raw-half tables read by the half's bits | all SDKs |
| `goss_grade_config_apply` | `applyColorConfig(config, src, dst, references, rgb)`, a colour from one space of a published colour configuration to another, the source's road to the reference then the destination's road from it, the files the configuration names read from the documents handed in by name; a matrix, exponent, decision list, range, log, file, group or space transform runs and anything else is counted | all SDKs |
| `goss_grade_gamut_compress` | `compressGamut(rgb, params, invert)`, a colour through the ACES reference gamut compression, each channel's distance from the achromatic axis bent toward the limit above its threshold, or back out of it; the published thresholds, limits and power unless seven are given | all SDKs |
| `goss_xr_view_projection` | `viewProjection(fov, near, far)`, the projection a headset's own field of view asks for, from the four published angles signed from the view axis | all SDKs |
| `goss_xr_pose_matrix` | `poseMatrix(orientation, position)`, a pose as the matrix a renderer multiplies by, the orientation in the published quaternion order | all SDKs |
| `goss_fusion_associate_sound` | `associateSound(level, mouths, ids)`, which person in frame heard speech belongs to, and how far ahead of the next that answer is | all SDKs |
| `goss_fusion_reading_strangeness` | `readingStrangeness(reading, mean, spread, past)`, how strange a reading is against what the engine expects, and whether that is strange enough to say nothing | all SDKs |
| `goss_fx_bundle_count` / `goss_fx_bundle_identifier` | `effectBundleCount(path)` / `effectBundleIdentifier(path, index)`, the effects a published plugin bundle carries and what each calls itself. A target with no loader for somebody else's code reports unsupported | all SDKs |
| `goss_fx_bundle_render` | `effectBundleRender(path, index, width, height, rgba)`, a frame through one effect of a published bundle in the filter context, the engine owning both pictures | all SDKs |
| `goss_fx_bundle_render_window` | `effectBundleRenderWindow(path, index, width, height, rgba, window, tile)`, a frame through one effect of a published bundle over a window of the caller's, cut to the frame and walked in tiles of the side given, or whole with a side of zero | all SDKs |
| `goss_fx_bundle_overlay` | `effectBundleOverlay(path, index)`, whether one effect of a published bundle carries an overlay interact, which this host names rather than draws | all SDKs |
| `goss_material_read_materialx` | `readMaterialX(document)`, how much of a material document this engine draws: nodes held, nodes mapped, nodes not, and whether the mapped part builds and validates as a graph | all SDKs |
| `goss_timing_progress` | `timingProgress(timing, localUs)`, a time resolved against a delay, a duration, iterations, a direction, a fill and an easing, by the W3C profile | all SDKs |
| `goss_edit_transition_register` | `registerTransition(name, otioType, overlaps, behaviour, angle, reach, color)`, a transition added by name and recipe, so the registry grows without this table, the header or any SDK changing | all SDKs |
| `goss_edit_transition_sample` | `transitionSample(id, u, v, progress)`, what a transition draws at one point and one instant, so a host drawing its own frames joins two shots the way the engine would | all SDKs |
| `goss_engine_template_by_id` | `templateById(id)`, the index of the template registered under an id, which is the identity a template keeps while an index moves | all SDKs |
| `goss_engine_template_digest` | `templateDigest(index)`, the digest of a template as parsed, so two spellings of one template answer alike and two templates are told apart by content | all SDKs |
| `goss_engine_autocut_open` / `goss_engine_autocut_close` | `openAutoCut()` / `closeAutoCut(handle)`, an edit that holds what it measured until it is closed | all SDKs |
| `goss_engine_autocut_add_photo` | `autoCutAddPhoto(handle, rgba, width, height)`, adds a still, measured as it arrives, and returns the item index | all SDKs |
| `goss_engine_autocut_add_clip` / `goss_engine_autocut_clip_frame` | `autoCutAddClip(handle)` then `autoCutClipFrame(handle, item, rgba, width, height, timestampUs)`, a clip and its frames in time order. Each shot the clip holds stands as a candidate in its own right, so one clip may be cut to at several moments and a host need not split it by hand; a cut still names the item the host added | all SDKs |
| `goss_engine_autocut_set_hint` | `autoCutSetHint(handle, item, focusX, focusY, score, look)`, overrides what the engine measured, which is where a model's answer goes: a tracked subject's centre, a learned aesthetic score, a tagger's read of the feel. A negative focus or score leaves that one as measured | all SDKs |
| `goss_engine_autocut_add_sound` | `autoCutAddSound(handle, id, samples, sampleRate, channels)`, offers a track as raw samples, analysed on the spot | all SDKs |
| `goss_engine_autocut_add_sound_descriptor` | `autoCutAddSoundDescriptor(handle, sound)`, offers a track as the descriptor `analyzeSound` produced, which is how a catalogue of thousands is ranked with no audio on the device | all SDKs |
| `goss_engine_autocut_sound_at` / `goss_engine_autocut_item_at` | `autoCutSoundAt(handle, index)` / `autoCutItemAt(handle, index)`, read back what the engine worked out, so a host caches it. A track carries every section change it found, a phrase length in bars where one was detectable, and how hard each bar is struck; an item carries its subject box, shot type, whether a face is in frame, and its embedding | all SDKs |
| `goss_engine_autocut_shot_count` / `goss_engine_autocut_shot_at` | `autoCutShotCount(handle, item)` / `autoCutShotAt(handle, item, index)`, the shots a clip was found to hold, so an editor builds a shot list without planning a cut | all SDKs |
| `goss_engine_autocut_plan` | `autoCutPlan(handle, templateId, soundIndex, seed)`, builds the edit. An empty template id lets the engine choose the template that suits the media and the music, and no sound index lets it choose the track. The plan names the template it was cut with as an index into the row `templateAt` walks, so a caller that let the engine choose reads back what it chose | all SDKs |
| `goss_engine_autocut_attach_model` | `attachModel(handle, modelBytes, binding)`, attaches a model that measures what the engine cannot: a learned aesthetic score, where a subject actually is, a tagger's read of the feel. It runs on every still added after it and on each shot of a clip rather than once per clip, writing only the hints the binding names. Beyond the hint slots the binding may name a subject box, a shot type read from three class scores, whether a face is in frame, and a small embedding that similarity between shots is measured on. A TFLite or ONNX net chosen by its own bytes, loaded under the same bounds an authored lens model gets. Each hint names an output tensor and element, and whether to clamp that output or put it through a logistic curve, which is what a model emitting logits needs | all SDKs |
| `goss_engine_autocut_to_otio` | `timeline(sourcePrefix)`, the plan as an OpenTimelineIO document: a clip per cut keeping the identity the planner gave it, the transitions between them, the chosen track, and the speed ramp, colour stops, gain and reframe path written as a binding beside them. Answers how many losses it reported, so a caller never assumes fidelity it was not given | all SDKs |
| `goss_edit_imported_transition_count` / `goss_edit_imported_transition_name` | `importedTransitionNames()`, the transitions this build imported from upstream-contract files, in the order their ids follow. The id a session's join import takes is one-based in this order | all SDKs |
| `goss_edit_transition_count` / `goss_edit_transition_name` / `goss_edit_transition_by_name` | `transitionNames()` / `transitionId(name)`, the transitions this build draws, by the stable name a template and a document carry. The id is an index into this build and must not be written down: resolve a name at run time instead | all SDKs |
| `goss_engine_autocut_cut_at` | `autoCutCutAt(handle, index)`, one cut of the plan: which item, the source range, where it sits on the timeline, the transition in, the rate at each end, the bounded exposure and white-balance stops that hold a reel together across mixed light, the gain on the clip's own sound, and the smoothed path of source rectangles the move runs through | all SDKs |
| `goss_engine_autocut_set_shot_hint` | `autoCutSetShotHint(handle, item, subject, shotType, facePresent, embedding)`, gives one item the richer read a learned pass would otherwise fill, so a host with its own tagger gets ordering, variety and a reframe that holds a face without attaching a model. An empty embedding leaves similarity unmeasured, and neighbours are never called alike on nothing | all SDKs |
| `goss_engine_autocut_attach_recognizer` | `attachRecognizer(handle, modelBytes, dictionary, binding)`, attaches a recogniser that hears a clip's own sound, with the dictionary its classes name, one token a line and the blank left out. A line left empty is a class that says nothing, which a recogniser's own start, end and unknown markers are, and it must keep its place or every class after it shifts. Each word comes back as its own span at the moment the decode says its characters sat. What it says is decoded with the same greedy CTC the frame reader uses and placed as caption spans, so the engine captions an edit rather than each host captioning it differently. A host that already has a recogniser adds captions directly and attaches nothing | all SDKs |
| `goss_engine_autocut_attach_recognizer_head` | `attachRecognizerHead(handle, modelBytes)`, attaches the second graph of a recogniser that ships in two: a frontend over the waveform and a head that answers the class scores. The frontend's features go straight in, so the binding still describes what comes out. Refused while nothing is attached to feed it | all SDKs |
| `goss_engine_autocut_attach_translator` | `attachTranslator(handle, modelBytes, tokens, binding)`, attaches a translator over the recogniser already attached: a decoder model and the tokens it emits, one a line. Each window the recogniser hears is then written in the translator's language, and the two confidences compound, because a translated sentence rests on both guesses. Refused while no recogniser is attached, since there would be nothing to translate | all SDKs |
| `goss_engine_autocut_clip_audio` | `clipAudio(handle, item, samples, sampleRate, channels)`, feeds one item's own sound in whatever pieces a host has it, resampled to the rate the model asked for and read a window at a time as it arrives, so a long clip is never held whole | all SDKs |
| `goss_engine_autocut_require_caption` | `requireCaption(handle, floor, languages)`, declares what a caption must clear before it is drawn: the recogniser's own confidence compounded with a translator's, and the languages this deployment has measured itself against. An empty list takes any tag, which is honest and is not the same as having measured one | all SDKs |
| `goss_engine_autocut_add_caption` | `addCaption(handle, item, startUs, endUs, text, confidence, language, translation)`, adds what a recogniser heard against one item, on that item's own clock. The engine does not listen: a host hands over what its recogniser produced and the engine decides which cut carries it. A translation confidence above zero says the text is a translator's, and the two compound | all SDKs |
| `goss_engine_autocut_captions` | `captions(handle)`, the caption spans the plan placed, each on the reel's own clock, naming the cut it belongs to and marked where a cut's end cut it short, so a host draws rather than decides | all SDKs |

#### Drawing a plan

The plan is an edit decision list, not a render. A host draws it with the
primitives the engine already has, and the plan says exactly what each one
needs:

1. Ask `autoCutExportWalk` for the cadence: how many frames the export covers
   and how many samples sit beside them, at an exact rate.
2. For each frame, ask `autoCutFrameAt` what is live at that instant and
   `autoCutLiveSources` what to keep decoded; the scheduler's answer is the
   same however the time was reached.
3. Hand the decoded media to `autoCutRenderFrame`, which reads each side
   through its cut's rectangle, applies its exposure and white balance, and
   joins the two by the cut's own transition.
4. Build the sound with `openAudioBed`, `audioBedAdd` and `audioBedMix`, which
   places each cut's audio at its own sample and at the gain the plan gave it.
5. Feed the encoded frames and samples to a muxer and finish the file, or
   close the muxer to cancel without leaving a partial one.

A host that only wants the decision, such as a video editor putting the cut
list on its own timeline, stops after reading the cuts.

#### Bringing your own model

Three of an item's measurements are inputs rather than fixed answers: how good
it is, where the eye goes, and how it feels. There are two ways to supply them.

Attach a model to the edit and the engine runs it for you, on every still and
on each clip's sharpest frame, writing only the hints the binding names. The
net is TFLite or ONNX, chosen by its own bytes, and it loads under the same
bounds an authored lens model gets.

Or run your own inference, in any runtime at all, and call
`autoCutSetHint`. The planner cannot tell the difference and stays
deterministic either way, because a hint is data going in.

### Content analysis

What a piece of content holds, as observations with their own uncertainty,
aggregated over time into whether a category is present. The engine measures
and names what measured it; what any of it means is the consumer's. The whole
capability is described in [CONTENT-ANALYSIS.md](CONTENT-ANALYSIS.md).

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_safety_begin` | `beginSafety(config)`, starts a run, replacing one in progress; needs the `classify` verb | all SDKs |
| `goss_session_safety_submit` | `submitSafety(observations)`, feeds one analysis in; a category this build does not know is dropped rather than guessed at, and every category not named is advanced as an absence | all SDKs |
| `goss_session_safety_verdicts` | `safetyVerdicts()`, what the run holds now: presence, the mean and peak of the readings, when it began and was last seen, and the model behind it | all SDKs |
| `goss_safety_redact` | `redact(pixels, width, height, stride, regions)`, removes regions from an RGBA picture in place and answers how many it removed, by fill, pixelate or blur; a region nobody can read hides nothing rather than everything | all SDKs |
| `goss_safety_recommended_binding` / `goss_safety_recommended_count` | `safetyRecommendedBinding(kind)`, the preparation and label mapping for each classifier the engine recommends: explicit imagery, fire and smoke, synthetic and manipulated, self-harm imagery. Graphic violence is not among them because the candidate net could not have its label order determined, and the weights stay the host's to fetch and licence | all SDKs |
| `goss_safety_explicit_binding` | `safetyExplicitBinding()`, the binding for the explicit-imagery classifier the engine recommends, so a host wires it by asking rather than copying numbers out of a document | all SDKs |
| `goss_session_safety_attach_activity` | `attachSafetyActivity(bytes, binding)`, attaches a clip classifier reading a run of frames rather than one, so an activity that only exists over time can be read at all | all SDKs |
| `goss_session_safety_clip_filled` | `safetyClipFilled()`, how much of the clip the net has seen, since a clip classifier says nothing until its window fills | all SDKs |
| `goss_session_safety_attach_audio` | `attachSafetyAudio(bytes, binding)`, attaches a sound-event net and declares which of its outputs mean which categories, naming an output index per category rather than a contiguous run | all SDKs |
| `goss_session_safety_submit_audio` | `submitSafetyAudio(samples)`, one window of mono audio; sound arrives on its own clock, so a window is submitted rather than taken from the camera path | all SDKs |
| `goss_session_safety_attach_prompts` | `attachSafetyPrompts(model, table, binding)`, attaches the image tower and the embedded sentence table its answers are compared against; a table for a different prompt set is refused rather than scored against the wrong sentences | all SDKs |
| `goss_safety_prompted_count` / `goss_safety_prompted_at` | `safetyPromptedCategories()`, which categories this build answers by prompt rather than by a trained net, every one of them raw | all SDKs |
| `goss_session_safety_attach_model` | `attachSafetyModel(bytes, binding)`, attaches a visual classifier to the open run and declares what its outputs mean; needs the `classify` and `load_model` verbs, and a binding naming an input nobody can prepare or a category this build does not know is refused whole | all SDKs |
| `goss_session_safety_model_digest` | `safetyModelDigest()`, the whole SHA-256 of the classifier the run is using | all SDKs |
| `goss_safety_hash_picture` | `hashPicture(luma, width, height, stride)`, the perceptual hash of one picture, for enrolling references with the function the engine matches with; refuses a picture with too little structure to tell from a blank one | all SDKs |
| `goss_site_reference_bytes` | `siteReferenceBytes()`, how many bytes a stored site reference takes, so a caller sizes its buffer from the engine rather than from a number in its own source | all SDKs |
| `goss_site_capture` | `captureSite(place, luma, width, height, stride, capturedUs)`, stores one frame as the reference for a place as bytes the host keeps, so a comparison spans sessions and devices; refuses a frame with too little structure to hash | all SDKs |
| `goss_site_compare` | `compareSite(reference, place, luma, width, height, stride, nowUs)`, reads this frame against a stored reference of the same site: how much changed, where it changed most, and how long since the reference. A frame from outside the declared radius or bearing, or of plainly another view, answers with `comparable` zero and the reason rather than a difference | all SDKs |
| `goss_session_safety_require_transcript` | `requireTranscript(floor, languages)`, what a transcript must clear before anything is read from it; a floor of exactly one admits only a recogniser claiming certainty, and an empty language list takes any tag, which is honest and is not the same as having measured one | all SDKs |
| `goss_session_safety_submit_translation` | `submitTranslation(text, heard, translation, into)`, a translated transcript whose two guesses compound: the confidence acted on is their product, so two nine-tenths steps make an eight-tenths sentence and a floor of nine tenths turns it away | all SDKs |
| `goss_safety_compound_confidence` | `compoundConfidence(heard, translation)`, that product, so a host reads it rather than multiplying it itself and perhaps not | all SDKs |
| `goss_session_safety_submit_transcript` | `submitTranscript(said, confidence, language)`, what a recogniser heard; below the floor nothing is read at all, and what is read carries the recogniser's confidence folded into its score | all SDKs |
| `goss_session_safety_submit_text` | `submitText(text)`, reads text with no camera and feeds the run what a pattern can honestly say about it: the shape of a scam, a way to reach a person, something that looks like a secret, every reading raw | all SDKs |
| `goss_safety_normalise_text` | `normaliseText(text)`, the normalised form, so a host feeding its own classifier reads the same sentence the engine would; obfuscated text is how a filter is walked past | all SDKs |
| `goss_safety_hash_text` | `hashText(text)`, a similarity hash over a text's words; finds a copy and a lightly edited copy, never a paraphrase, and refuses a text with almost no words in it | all SDKs |
| `goss_safety_hash_audio` / `goss_safety_audio_window` | `hashAudio(samples)`, one window of mono audio hashed by the shape of its spectrum rather than its volume; silence is refused | all SDKs |
| `goss_safety_max_references` / `goss_session_safety_references` | `safetyReferences(references, threshold)`, replaces the run's whole reference set and the similarity a resemblance must reach; an empty set turns matching off | all SDKs |
| `goss_session_safety_motion` | `safetyMotion()`, how much of the frame moved last time it was read, as tiles out of the total, so a host tells something moving in front of the camera from the camera moving | all SDKs |
| `goss_session_safety_skipped` | `safetySkipped()`, inferences the cascade did not pay for, because the picture was not worth reading or because the scene had not changed since the answer the run is holding | all SDKs |
| `goss_session_safety_progress` | `safetyProgress()`, frames the run has read and times the attached classifier answered, which is what separates a net that never ran from one that ran and found nothing | all SDKs |
| `goss_session_safety_outputs` | `safetyOutputs()`, the tensors the attached classifier publishes and the length of the one the binding names, so a host wires a binding by reading the model rather than guessing | all SDKs |
| `goss_session_safety_end` | `endSafety()`, ends the run and frees what it held | all SDKs |
| `goss_safety_category_count` / `goss_safety_category_at` | `safetyCategories()`, the categories this build can report, walked rather than hard-coded | all SDKs |
| `goss_safety_calibrated` | `safetyCalibrated(category, language)`, the measurement behind a calibrated claim, or nothing where none exists, which is every category today; a binding claiming calibrated without a row is refused at attach | all SDKs |
| `goss_safety_taxonomy_version` | `safetyTaxonomyVersion()`, the version a record declares, so a consumer knows which numbers it may trust | all SDKs |

### Age assurance

A run over the session's tracked face: a quality gate, a liveness challenge
the person answers with their own face, an age estimate read from a model,
and pass, inconclusive or fail per age threshold with the model's error
honoured. Nothing about the face outlives the run. The whole capability is
described in [AGE-ASSURANCE.md](AGE-ASSURANCE.md).

| ABI function | Public operation | Scope |
|---|---|---|
| `goss_session_assurance_begin` | `beginAssurance(config)`, starts a run over the tracked face, replacing one in progress; thresholds are ages in years and challenges are asked for in order | all SDKs |
| `goss_session_assurance_attach_model` | `attachAssuranceModel(kind, model, binding)`, an age model or a passive liveness model, TFLite or ONNX by its own bytes, read through the binding; needs `load_model` in scope | all SDKs |
| `goss_session_assurance_state` | `assuranceState()`, where the run stands: the phase, the challenge to prompt for, the quality flags of the last frame | all SDKs |
| `goss_session_assurance_result` | `assuranceResult()`, an outcome per threshold, the estimate and margin, liveness with its reason, and the digests of the models that produced it | all SDKs |
| `goss_session_assurance_end` | `endAssurance()`, frees everything the run held, models included | all SDKs |
| `goss_assurance_age_binding` | `ageModelBinding()` (`GossAssuranceModel.ageBinding()` in Swift), the binding for the age model the engine pins | all SDKs |
| `goss_assurance_liveness_binding` | `livenessModelBinding()` (`GossAssuranceModel.livenessBinding()` in Swift), the binding for the passive liveness model the engine pins | all SDKs |
| `goss_session_assurance_model_digest` | `assuranceModelDigest(kind)`, the whole SHA-256 of the model a run is using, so a record of a decision names what produced it | all SDKs |
| `goss_abi_struct_count` / `goss_abi_struct_bytes` / `goss_abi_struct_name` | `abiStructBytes(name)` and `abiLayoutMismatches()`, what this build expects a caller to allocate for each struct that crosses the ABI, so a wrapper and a native library from different versions disagree here rather than past the end of a buffer | all SDKs |

## Media additions

GossMedia follows the same rule. A new encoder, decoder, muxer, demuxer,
recording, import, metadata, audio, or capture-output ABI function is not
special because it is new infrastructure.

Before an SDK wrapper is written:

1. the `goss_*` ABI operation exists in `include/gosslens.h`;
2. its owning public type is settled;
3. its canonical operation name and full parameter shape are added here;
4. platform scope and capability/degradation behavior are stated;
5. Swift, Kotlin, and TypeScript implementations use that contract.

Do not expose vendor vocabulary such as FFmpeg/libav contexts, codec-library
handles, VideoToolbox objects, `MediaCodec` objects, WebCodecs objects, or
vendor packet/frame types in this contract.

## Gate

CI should mechanically compare the public ABI function list against this
contract and reject a new public `goss_*` operation with no API entry.
SDK wrapper lint should compare each wrapper's operation name and parameter
shape against this file.

An API mismatch is a failed change, not an SDK-specific style preference.
