# Gosslens - C SDK

The C ABI at [`include/gosslens.h`](../../include/gosslens.h), packaged as a
library any language with a C FFI can link. This is the direct surface: the
[Swift](../swift/README.md), [Kotlin](../kotlin/README.md), and
[TypeScript](../ts/README.md) SDKs are thin wrappers over the same `goss_*`
functions, so a Python, Rust, Go, or C++ host reaches the engine through this
header instead of a hand-written wrapper.

There is no separate C header to drift from the ABI. `zig build c` stages
the one in `include/` next to the library, and building the library is the same
check a consumer runs: if the frozen ABI ever stopped linking, this step fails
first.

## Build

```
zig build c
```

stages, under `zig-out/c/`:

```text
include/gosslens.h        the frozen C ABI, copied from include/
lib/libgosslens.dylib     the shared library (.so on Linux)
lib/libgosslens.a         the static archive, every vendored archive folded in
```

Both are self-contained. The CPU image path (libyuv), physics (Jolt),
scripting (QuickJS), audio mixing (miniaudio) and the inference runtime are
linked into the shared library and folded into the archive, so a program links
one file with nothing on the line but `-lgosslens` plus libc, libc++ and the
platform frameworks. The archive is the one to take where no loader is set up,
an Alpine image for instance, and a static link needs nothing discovered from
the build.

A release gate links a consumer against the staged archive and runs it, because
a count of members cannot say whether a linker would be satisfied. The archive
carries its objects' debug information, which is most of its size, so a release
asset is stripped of that and keeps its symbols.

## Link

```c
#include <gosslens.h>
```

```
cc app.c \
    -I zig-out/c/include \
    -L zig-out/c/lib -lgosslens \
    -Wl,-rpath,zig-out/c/lib \
    -o app
```

`goss_abi_check(GOSS_ABI_CALLER)` is the first call to make: the engine compares
the major and the compatibility revision you compiled against and answers
`GOSS_STATUS_ABI_MISMATCH` when either differs, and the program must refuse to
run. The revision advances with every approved incompatible change while the
major stays at zero, so the major alone would not tell two of them apart. An engine and its sessions stay on
the thread that created them, except for the few functions the header marks
any-thread.

## What the host library carries

The library `c` stages is the host build. It brings up no GPU renderer, and of the
inference stack it carries the pure-Zig ONNX engine and not the vendored TensorFlow
Lite runtime, which is what the landmarkers and segmenters are built against. `goss_engine_init_renderer` reports
`GOSS_ERROR_RENDERER_UNAVAILABLE`, so the calls that need a surface - frame
submission, `goss_engine_render_frame`, and the capture paths - report the same;
`goss_session_enable_face_tracking` reports `GOSS_ERROR_UNSUPPORTED`, because the
landmarkers are TensorFlow Lite bundles and this build vendors no TFLite, and beauty
reports it too. The bring-your-own model rail is a different matter: it runs here,
over the pure-Zig ONNX engine, so an `.onnx` model loads and infers and only a
`.tflite` one leaves its node inert. `goss_capabilities()`
reports which rails a given library compiled real as `GOSS_CAP_*` bits, so a
consumer can tell this host build from a full one before feeding it bytes. The render backend and the
inference runtime link in through the platform builds, `zig build ios`,
`android`, and `wasm`.

What the host library does run is everything that does not need a graphics
surface: engine and session lifecycle, the lens runtime (activation and ticking
against triggers), camera-control and recording-policy intent read back, the
app-tracked multi-face and multi-body paths, the brush, the named-geofence and
geofence signal, the model-digest allowlist, the multi-source composition state,
the degradation policy, the spatial questions over a submitted room (the floor, where
a footprint fits, a distance with its uncertainty, a route across a submitted mesh,
and the transform between two devices' origins), the scope that governs all of it, an
ONNX model through `ml.infer`, and the pure helpers including the PNG decode. That is enough to link the library and
exercise the ABI from C without a window, which is what the example does.

## The server library

A service that tracks faces off the frames its clients send it, or runs age
assurance on a server, needs the tracking tier the host library leaves out.
That is a second staging of the same ABI:

```
zig build c-tracking
```

stages, under `zig-out/c-tracking/`, the same `include/gosslens.h` and a
`libgosslens` built on the real tracking tier: the TensorFlow Lite landmarkers
and segmenters, the ONNX engine, the ml rail and the age-assurance run all
compile real, and the shared object folds the inference runtime in so the link
line is still `-lgosslens` alone. It brings up no renderer, so everything that
needs a surface reports `GOSS_ERROR_RENDERER_UNAVAILABLE` as the host library
does; frames reach the trackers through `goss_session_track_frame` and faces a
client tracked reach the engine through `goss_session_submit_faces`.

Each release attaches it built: `gosslens-c-linux-x86_64.zip` for a server,
`gosslens-c-linux-x86_64-musl.zip` stripped for an alpine image that links it
rather than running a second process, and `gosslens-c-macos-arm64.zip` for a
mac a service is developed on, each holding `include/` and `lib/`. Build any of
them locally by naming the target: `zig build c-tracking -Dtarget=x86_64-linux-musl`. A Go service binds the header with cgo and links the
shared library; the models a tracker needs are fetched by the service from the
same pinned urls `third_party/models.lock` names.

## Example

[`demo/main.c`](demo/main.c) drives that slice end to end and is
the fastest way to confirm the library links and runs:

```
sdk/c/demo/build.sh
```

builds `c`, compiles the example against the shared library, and runs it.

External projects that build with CMake can consume the staged library through
[`CMakeLists.txt`](CMakeLists.txt), which imports it rather than rebuilding the
engine.
