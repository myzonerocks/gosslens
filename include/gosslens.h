/*
 * Gosslens C ABI.
 *
 * This header is the one boundary between the core and every SDK. It is
 * hand-written, versioned, and frozen per minor release: within a major
 * version symbols and struct layouts are only ever appended, never changed
 * or reordered. The abi gate diffs this surface on every change.
 *
 * Conventions:
 *   - Every symbol is prefixed goss_.
 *   - Handles are opaque. Creation returns ownership; goss_*_destroy releases
 *     it. A destroy call accepts null and does nothing.
 *   - Functions that can fail return goss_status. No errno, no exceptions.
 *   - Descriptor structs are plain data with fixed layouts, documented and
 *     static-asserted byte for byte.
 *
 * Threading:
 *   - An engine and its sessions are confined to the thread that created
 *     them, called the graph thread, unless a function is marked any-thread.
 *   - goss_abi_version is any-thread and must be the first call an SDK makes;
 *     a major mismatch means the SDK must refuse to run.
 */

#ifndef GOSSLENS_H
#define GOSSLENS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define GOSS_ABI_MAJOR 0u
#define GOSS_ABI_MINOR 774u
/* Advances with every approved incompatible change, which the pre-1.0 migration
 * permits. The major alone cannot separate two incompatible surfaces in one
 * pre-1.0 line, so a caller built against another revision is refused. */
#define GOSS_ABI_COMPAT 3u
#define GOSS_ABI_VERSION ((GOSS_ABI_MAJOR << 16) | GOSS_ABI_MINOR)
/* What a caller passes to goss_abi_check. Passing anything else is refused. */
#define GOSS_ABI_CALLER ((GOSS_ABI_MAJOR << 16) | GOSS_ABI_COMPAT)
/* The same value as a constant rather than a macro. Swift's importer drops a
 * macro whose body is a shift and an or, so a Swift caller reading the macro
 * does not compile; it reads this instead, and the assert keeps them in step. */
enum { GOSS_ABI_VERSION_VALUE = (GOSS_ABI_MAJOR << 16) | GOSS_ABI_MINOR };
_Static_assert(GOSS_ABI_VERSION_VALUE == GOSS_ABI_VERSION, "the abi version constant and its macro disagree");
enum { GOSS_ABI_CALLER_VALUE = (GOSS_ABI_MAJOR << 16) | GOSS_ABI_COMPAT };
_Static_assert(GOSS_ABI_CALLER_VALUE == GOSS_ABI_CALLER, "the caller constant and its macro disagree");

/* Any-thread. Reports what this build is; goss_abi_check decides what a caller
 * may link against. */
uint32_t goss_abi_version(void);

/* Any-thread. The compatibility revision this build implements. */
uint32_t goss_abi_compat(void);

/* Which capabilities this build compiled real, as GOSS_CAP_* bits. The stub
 * and full libraries share a filename and an abi version, so this is how a
 * consumer tells them apart before feeding real bytes to an enable op. */
#define GOSS_CAP_TRACKING (1ull << 0)
#define GOSS_CAP_SEGMENTATION (1ull << 1)
#define GOSS_CAP_ML_INFER (1ull << 2)
#define GOSS_CAP_DIFFUSION (1ull << 3)
#define GOSS_CAP_BEAUTY (1ull << 4)
#define GOSS_CAP_PHYSICS (1ull << 5)
#define GOSS_CAP_VIDEO_TEXTURES (1ull << 6)
#define GOSS_CAP_PHOTO_CAPTURE (1ull << 7)
#define GOSS_CAP_RECORDING (1ull << 8)
#define GOSS_CAP_FILE_IO (1ull << 9)
/* The engine reported these and the header did not name them, so a consumer read
 * bits it could not interpret. The last four are built in every configuration: the
 * world seam is the host's to feed, stroke boards and the reconstruction store are
 * pure core, and the diagnostics exist wherever this ABI does. */
#define GOSS_CAP_SCRIPT (1ull << 10)
#define GOSS_CAP_AUDIO_PLAYBACK (1ull << 11)
#define GOSS_CAP_AUDIO_RECORDING (1ull << 12)
#define GOSS_CAP_WORLD_TRACKING (1ull << 13)
#define GOSS_CAP_STROKE_BOARDS (1ull << 14)
#define GOSS_CAP_RECONSTRUCTION (1ull << 15)
#define GOSS_CAP_DIAGNOSTICS (1ull << 16)

/* Any-thread. */
uint64_t goss_capabilities(void);

/* Any-thread. Scratch allocation inside the module for embedders that
 * cannot address its memory directly, the wasm host in particular. Free
 * with the same size. */
void *goss_alloc(size_t size);
void goss_free(void *ptr, size_t size);

typedef enum goss_status {
    GOSS_OK = 0,
    GOSS_ERROR_INVALID_ARGUMENT = 1,
    GOSS_ERROR_OUT_OF_MEMORY = 2,
    GOSS_ERROR_POOL_EXHAUSTED = 3,
    GOSS_ERROR_ABI_MISMATCH = 4,
    GOSS_ERROR_RENDERER_UNAVAILABLE = 5,
    GOSS_ERROR_UNSUPPORTED = 6,
    GOSS_AGAIN = 7,
    /* A lens is live but a node the manifest did not mark optional could not do
     * what it asked. The rest of the lens draws; the node reports say which node
     * and why, so the host decides whether that is acceptable. */
    GOSS_LENS_NODE_FAILED = 8,
    /* The session's scope does not carry the verb this op needs. Distinct from
     * GOSS_UNSUPPORTED on purpose: a host can grant this one, and no amount of
     * asking changes the other. */
    GOSS_OUT_OF_SCOPE = 9,
    /* Nothing is registered under the id the caller named. The argument was
     * well formed; the thing it names is absent. */
    GOSS_NOT_FOUND = 10,
} goss_status;

/* Any-thread. Pass GOSS_ABI_VERSION, the version you compiled against, and get
 * GOSS_STATUS_ABI_MISMATCH when this binary speaks a different major. Zero means
 * you are not saying, and is allowed. This is the check, rather than reading the
 * version and remembering to compare it. */
goss_status goss_abi_check(uint32_t caller_version);

/* Any-thread. Which capabilities a lens's manifest declares that this build does not
 * have, as GOSS_CAP_ bits; zero means every rail it asked for is here. A lens states
 * what it needs and nothing could read that back, so a catalogue had to activate one
 * to find out. Activation still runs such a lens and degrades the nodes that needed
 * the missing rail, which the node reports name. */
goss_status goss_lens_capabilities_missing(const uint8_t *manifest_json, size_t manifest_len, uint64_t *out_missing);

typedef struct goss_engine goss_engine;
typedef struct goss_session goss_session;

/* How the pipeline is currently degraded. Levels only trade effect quality;
 * capture and preview never stop. */
/* What the engine is currently doing, not a label it reports. FULL runs
 * every analysis every frame; REDUCED_ML_CADENCE every other frame, reusing
 * the last result between; SEGMENTATION_OFF stops feeding the segmenter, so
 * mask channels take their zero-mask behaviour; BEAUTY_SIMPLIFIED keeps
 * smoothing and tone; PASSTHROUGH draws the camera straight through. */
typedef enum goss_degrade_level {
    GOSS_DEGRADE_FULL = 0,
    GOSS_DEGRADE_REDUCED_ML_CADENCE = 1,
    GOSS_DEGRADE_SEGMENTATION_OFF = 2,
    GOSS_DEGRADE_BEAUTY_SIMPLIFIED = 3,
    GOSS_DEGRADE_PASSTHROUGH = 4,
} goss_degrade_level;

/* Platform thermal pressure, fed by the SDK from the OS thermal API. */
typedef enum goss_thermal {
    GOSS_THERMAL_NOMINAL = 0,
    GOSS_THERMAL_FAIR = 1,
    GOSS_THERMAL_SERIOUS = 2,
    GOSS_THERMAL_CRITICAL = 3,
} goss_thermal;

/* Pixel layout of a camera frame as delivered by the platform. */
typedef enum goss_pixel_format {
    GOSS_PIXEL_NV12 = 0,
    GOSS_PIXEL_NV21 = 1,
    GOSS_PIXEL_I420 = 2,
    GOSS_PIXEL_BGRA8 = 3,
    GOSS_PIXEL_RGBA8 = 4,
    /* Raw Bayer mosaics, one sample per pixel in the named 2x2 pattern order,
     * 8-bit or 16-bit little-endian; the engine demosaics them on the CPU
     * through its image adapter when submitted with goss_session_submit_frame_rgba_copy. */
    GOSS_PIXEL_BAYER_RGGB8 = 5,
    GOSS_PIXEL_BAYER_BGGR8 = 6,
    GOSS_PIXEL_BAYER_GRBG8 = 7,
    GOSS_PIXEL_BAYER_GBRG8 = 8,
    GOSS_PIXEL_BAYER_RGGB16 = 9,
    GOSS_PIXEL_BAYER_BGGR16 = 10,
    GOSS_PIXEL_BAYER_GRBG16 = 11,
    GOSS_PIXEL_BAYER_GBRG16 = 12,
    /* Single-channel frames: a thermal or near-infrared sensor, or one band of
     * a multispectral stack, submitted through goss_session_submit_frame_rgba_copy.
     * Sixteen bits comes in both byte orders because thermal sensors ship either. */
    GOSS_PIXEL_MONO8 = 13,
    GOSS_PIXEL_MONO16_LE = 14,
    GOSS_PIXEL_MONO16_BE = 15,
} goss_pixel_format;

/* How a single-channel frame becomes a picture. Grey is the band itself;
 * ironbow and rainbow are the thermal conventions, where a reader judges by
 * hue rather than lightness. */
typedef enum goss_mono_palette {
    GOSS_MONO_GREY = 0,
    GOSS_MONO_IRONBOW = 1,
    GOSS_MONO_RAINBOW = 2,
} goss_mono_palette;

typedef enum goss_color_standard {
    GOSS_COLOR_BT601 = 0,
    GOSS_COLOR_BT709 = 1,
    GOSS_COLOR_BT2020 = 2,
} goss_color_standard;

typedef enum goss_color_range {
    GOSS_COLOR_RANGE_VIDEO = 0,
    GOSS_COLOR_RANGE_FULL = 1,
} goss_color_range;

/* goss_frame_desc.flags bits. Rotation is the clockwise quarter-turn count
 * that makes the frame upright; mirror flips horizontally, for front cameras. */
#define GOSS_FRAME_FLAG_MIRROR 0x1u
#define GOSS_FRAME_ROTATION_SHIFT 8u
#define GOSS_FRAME_ROTATION_MASK 0x300u

/* Describes one camera frame. The pixel data itself stays in the platform
 * buffer the SDK hands over; the core never copies it on the frame path.
 * Layout: 32 bytes, static-asserted below. */
typedef struct goss_frame_desc {
    uint32_t width;
    uint32_t height;
    uint32_t pixel_format;   /* goss_pixel_format */
    uint32_t color_standard; /* goss_color_standard */
    uint32_t color_range;    /* goss_color_range */
    uint32_t flags;          /* GOSS_FRAME_* bits */
    int64_t timestamp_us;    /* capture time, monotonic microseconds */
} goss_frame_desc;

/* The render surface an SDK hands the engine: an NSWindow, CAMetalLayer,
 * ANativeWindow, or canvas handle per platform. Layout: 16 bytes on 64-bit
 * targets, 12 on wasm32. */
typedef struct goss_renderer_desc {
    void *native_window_handle;
    uint32_t width;
    uint32_t height;
} goss_renderer_desc;

/* Zero-copy plane handles for one frame: platform texture objects
 * (MTLTexture, AHardwareBuffer-backed images, WebGL textures) as opaque
 * pointer-sized values. The platform object must stay valid until the next
 * submitted frame has rendered; the SDK guarantees that by holding the
 * buffer. Layout: 32 bytes. */
typedef struct goss_frame_planes {
    uint32_t plane_count;
    uint32_t reserved; /* zero */
    uint64_t planes[3];
} goss_frame_planes;

/* A tracking result crossing the boundary. Points are x, y, z triples in
 * normalized image space; the memory belongs to the producer and stays
 * valid only for the duration of the callback or call it is passed to.
 * Layout: 24 bytes, static-asserted below. */
typedef struct goss_landmarks {
    const float *points; /* point_count * 3 floats */
    uint32_t point_count;
    float confidence;
    int64_t timestamp_us;
} goss_landmarks;

/* One face tracking result. Landmarks are x, y in frame pixels with z in
 * the same scale, three floats per point; a zero landmark_count means the
 * frame held no face. blendshapes are 52 scores in zero to one. Layout:
 * 5968 bytes, static-asserted below. */
#define GOSS_FACE_LANDMARK_COUNT 478u
#define GOSS_FACE_BLENDSHAPE_COUNT 52u
#define GOSS_FACE_MAX 4u
typedef struct goss_face_result {
    uint64_t frame_serial;
    int64_t timestamp_us;
    float presence;
    uint32_t landmark_count;
    float landmarks[GOSS_FACE_LANDMARK_COUNT * 3];
    float blendshapes[GOSS_FACE_BLENDSHAPE_COUNT];
} goss_face_result;

/* Canned gesture classes, in the classifier's own label order. Zero is
 * the no-gesture class, also reported when no gesture model is loaded. */
#define GOSS_GESTURE_NONE 0u
#define GOSS_GESTURE_CLOSED_FIST 1u
#define GOSS_GESTURE_OPEN_PALM 2u
#define GOSS_GESTURE_POINTING_UP 3u
#define GOSS_GESTURE_THUMB_DOWN 4u
#define GOSS_GESTURE_THUMB_UP 5u
#define GOSS_GESTURE_VICTORY 6u
#define GOSS_GESTURE_ILOVEYOU 7u

/* One tracked hand. handedness is the model's score that this is a right
 * hand; gesture is a GOSS_GESTURE_* class with its score; landmarks are
 * x, y in frame pixels with z in the same scale, three floats per point. */
#define GOSS_HAND_LANDMARK_COUNT 21u
#define GOSS_HAND_MAX 2u
typedef struct goss_hand {
    float presence;
    float handedness;
    uint32_t gesture;
    float gesture_score;
    float landmarks[GOSS_HAND_LANDMARK_COUNT * 3];
} goss_hand;

/* One hand tracking result. A zero hand_count means the frame held no
 * hands; hands beyond hand_count are zeroed. Layout: 560 bytes,
 * static-asserted below. */
typedef struct goss_hand_result {
    uint64_t frame_serial;
    int64_t timestamp_us;
    uint32_t hand_count;
    uint32_t reserved;
    goss_hand hands[GOSS_HAND_MAX];
} goss_hand_result;

/* One pose tracking result: a 33-point skeleton in frame pixels with z
 * in the same scale, plus zero-to-one visibility and presence scores per
 * point. A zero landmark_count means the frame held no body. Layout:
 * 688 bytes including tail padding, static-asserted below. */
#define GOSS_POSE_LANDMARK_COUNT 33u
typedef struct goss_pose_result {
    uint64_t frame_serial;
    int64_t timestamp_us;
    float presence;
    uint32_t landmark_count;
    float landmarks[GOSS_POSE_LANDMARK_COUNT * 3];
    float visibilities[GOSS_POSE_LANDMARK_COUNT];
    float presences[GOSS_POSE_LANDMARK_COUNT];
} goss_pose_result;

/* The most bodies the multi-person submit path keeps in one frame. */
#define GOSS_BODY_MAX 4u

/* The live signals goss_session_tick_lens evaluates a lens's compiled
 * triggers against (a GLF `when` expression's signal reads). blendshapes
 * mirrors goss_face_result's own inline-array convention rather than a
 * pointer, so a caller already holding a face result can pass its
 * blendshapes straight through; has_face false means every face-driven
 * signal (present, and any blendshape) reads as false regardless of
 * what blendshapes holds. Layout: 232 bytes, static-asserted below. */
typedef struct goss_lens_signals {
    bool has_face;
    bool hands_present;
    bool tap;
    uint8_t reserved;
    double world_tracking_state;
    double audio_level;
    float blendshapes[GOSS_FACE_BLENDSHAPE_COUNT];
} goss_lens_signals;

/* Bounds for the engine's frame-path pools. Zero means the built-in
 * default. Layout: 8 bytes. */
typedef struct goss_engine_config {
    uint32_t texture_pool_capacity;
    uint32_t staging_pool_capacity;
} goss_engine_config;

/* Per-session pipeline configuration. frame_budget_us is the whole-pipeline
 * frame time the degradation policy holds the session to; zero means the
 * built-in default of 33333, a 30 fps budget. Layout: 8 bytes. */
typedef struct goss_session_config {
    uint32_t frame_budget_us;
    uint32_t reserved; /* zero */
} goss_session_config;

/* Graph thread. config may be null for defaults. */
goss_status goss_engine_create(const goss_engine_config *config, goss_engine **out_engine);
void goss_engine_destroy(goss_engine *engine);

/* Graph thread. Brings up the render backend on the given surface. */
goss_status goss_engine_init_renderer(goss_engine *engine, const goss_renderer_desc *desc);

/* Graph thread. Resizes the render surface. */
void goss_engine_resize(goss_engine *engine, uint32_t width, uint32_t height);

/* Graph thread. Draws the session's most recent frame to the surface and
 * presents. A null session presents the clear color. */
goss_status goss_engine_render_frame(goss_engine *engine, goss_session *session);

/* Graph thread. Requests a screenshot of the next presented frame,
 * written as path (path_len bytes, not necessarily nul-terminated) plus
 * a ".tga" suffix the renderer's own callback appends. Debug/test
 * tooling only - conformance harnesses, never a user-facing control. */
goss_status goss_engine_request_screenshot(goss_engine *engine, const uint8_t *path, size_t path_len);

/* Graph thread. Renders and presents like goss_engine_render_frame, and
 * also reads the composited output back into out_data as RGBA8 (row 0
 * first), reporting the real image size through out_width/out_height.
 * out_data must already be at least render_surface_width *
 * render_surface_height * 4 bytes (the same dimensions passed to
 * goss_engine_init_renderer, or the most recent goss_engine_resize) - the
 * call fails with invalid_argument rather than truncating silently if
 * out_capacity is smaller. Debug/test tooling only, for render backends
 * with no synchronous pixel-readback API of their own. On the WebGPU
 * backend this issues two internal frame submits (see
 * third_party/bgfx/patches/0003-webgpu-readtexture-wait-any.patch for
 * the wait-mode fix this also depends on) since bgfx's own read-texture
 * command only runs on the frame after the one that queues it. */
goss_status goss_engine_capture_frame(goss_engine *engine, goss_session *session, uint8_t *out_data, size_t out_capacity, uint32_t *out_width, uint32_t *out_height);

/* The supported per-frame composited output for a live broadcast source (a
 * LiveKit/WebRTC custom video source), read back in a WebRTC format so the
 * caller publishes it with no swizzle. format is GOSS_PIXEL_RGBA8, BGRA8, or
 * NV12 (BT.709 video range); out_data holds width*height*4 for the packed
 * formats or width*height*3/2 for NV12. The blessed live path, not debug. */
goss_status goss_engine_capture_live_frame(goss_engine *engine, goss_session *session, uint32_t format, uint8_t *out_data, size_t out_capacity, uint32_t *out_width, uint32_t *out_height);

/* The zero-copy live output: renders the composited frame straight into a
 * caller-supplied external texture (an id<MTLTexture> over an IOSurface-backed
 * CVPixelBuffer on Apple) instead of reading it back. Returns GOSS_AGAIN while a
 * new handle or size warms up bgfx's override; re-submit next frame. Metal today. */
goss_status goss_engine_render_to_live_texture(goss_engine *engine, goss_session *session, uint64_t native_handle, uint32_t width, uint32_t height);

/* Captures the composited frame and encodes it as a PNG into out_data.
 * out_len always receives the encoded size, so a too-small buffer
 * (invalid_argument) tells the caller exactly what to retry with. The
 * encoding is deterministic: the same pixels, the same bytes. */
goss_status goss_engine_capture_photo(goss_engine *engine, goss_session *session, uint8_t *out_data, size_t out_capacity, size_t *out_len, uint32_t *out_width, uint32_t *out_height);

/* Captures the composited frame as a platform photo (1 = JPEG,
 * 2 = HEIC) at quality percent; out_len always receives the needed
 * size. Lossy and not bit-stable across runs - capture_photo stays
 * the deterministic PNG surface. UNSUPPORTED without a backend. */
goss_status goss_engine_capture_photo_as(goss_engine *engine, goss_session *session, uint32_t format, uint32_t quality, uint8_t *out_data, size_t out_capacity, size_t *out_len, uint32_t *out_width, uint32_t *out_height);

typedef struct goss_recording_config {
  uint32_t width;       /* 0 picks the renderer's output size (rounded to even) */
  uint32_t height;
  uint32_t bitrate_bps; /* 0 lets the backend pick a rate for the size */
  uint32_t codec;       /* 0 = H.264, 1 = HEVC */
} goss_recording_config;

/* Starts recording the session's rendered frames, effects baked in,
 * into the file at path. One recording per engine; every subsequent
 * goss_engine_render_frame of this session appends one video frame at
 * the frame's own timestamp until goss_engine_recording_stop. Returns
 * GOSS_ERROR_UNSUPPORTED where no recording backend exists yet. */
goss_status goss_engine_recording_start(goss_engine *engine, goss_session *session, const uint8_t *path, size_t path_len, const goss_recording_config *config);

/* Stops the engine's recording, flushing frames still in flight and
 * finalizing the container. */
goss_status goss_engine_recording_stop(goss_engine *engine);

/* What interrupted a recording, as the host saw it. A declared break is a gap the
 * output accounts for, rather than drift the engine is blamed for. */
typedef enum goss_interruption {
    GOSS_INTERRUPTION_PAUSE = 0,
    GOSS_INTERRUPTION_CAMERA_LOST = 1,
    GOSS_INTERRUPTION_AUDIO_ROUTE = 2,
    GOSS_INTERRUPTION_BACKGROUNDED = 3,
    GOSS_INTERRUPTION_THERMAL = 4,
} goss_interruption;

typedef struct goss_recording_report {
    int64_t duration_us;    /* output length, with the paused spans removed */
    uint32_t clips;         /* pause and resume pairs produce these, from one */
    uint32_t interruptions; /* declared breaks of every kind */
    int64_t drift_us;       /* largest gap that was not a declared break */
    uint64_t frames;
    uint64_t dropped;
    uint32_t paused;
} goss_recording_report;

/* Graph thread. Holds the recording clock. Frames submitted while paused are not
 * written and the output has no gap, so a pause and resume pair is a clip
 * boundary rather than a hole the rest of the file drifts behind. */
goss_status goss_engine_recording_pause(goss_engine *engine);
goss_status goss_engine_recording_resume(goss_engine *engine);

/* Graph thread. A break the host saw rather than one the engine can detect. */
goss_status goss_session_report_interruption(goss_session *session, goss_interruption kind);

/* Any thread. What the recording has done so far. */
goss_status goss_engine_recording_read_report(goss_engine *engine, goss_recording_report *out_report);

/* Any-thread. Writes one frame of an offline export from cpu pixels: a
 * rendered RGBA frame and the timestamp it belongs at, rather than a texture
 * and a clock. stride 0 means tightly packed. An export is a file a caller
 * drives, not a recording of time passing. */
goss_status goss_engine_recording_submit_rgba(goss_engine *engine, const uint8_t *rgba, uint32_t stride, int64_t timestamp_us);

/* Tells the next recording whether a viewfinder is watching it. True is the live camera and
 * the default; an offline lane rendering a clip faster than real time passes false, and the
 * composite then goes straight to the encoder rather than waiting on a display refresh.
 * Frames carry their own timestamps either way. */
goss_status goss_engine_recording_set_realtime(goss_engine *engine, bool realtime);

/* Feeds interleaved f32 PCM into the session: the engine's own level
 * and beat analysis always consumes it (driving the audio.level and
 * audio.beat trigger signals), and an active recording of this session
 * muxes it as the audio track where the backend supports audio. */
goss_status goss_session_submit_audio(goss_session *session, const float *samples, uint32_t frame_count, uint32_t sample_rate, uint32_t channels, int64_t timestamp_us);

typedef struct goss_world_state {
    uint32_t tracking_state; /* 0 unavailable, 1 initializing, 2 tracking, 3 limited */
    float world_from_camera[16]; /* column-major camera pose in world space */
    float projection[16];        /* the platform camera's real projection */
    int64_t timestamp_us;
} goss_world_state;

typedef struct goss_world_plane {
    uint64_t id;
    float pose[16];
    float extent_x;
    float extent_z;
    uint32_t classification; /* 0 other, 1 floor, 2 wall, 3 ceiling, 4 table */
} goss_world_plane;

typedef struct goss_world_anchor {
    uint64_t id;
    float pose[16];
} goss_world_anchor;

typedef struct goss_world_light {
    float ambient_intensity;
    float color_temperature_kelvin;
} goss_world_light;

/* Guided-capture progress returned by goss_session_capture_view. Layout: 24
 * bytes. */
/* What a lens node is doing, as against what its manifest asked for. */
typedef enum goss_node_state {
    GOSS_NODE_STATE_READY = 0,     /* the author got what they wrote */
    GOSS_NODE_STATE_DEGRADED = 1,  /* the node draws, without something it named */
    GOSS_NODE_STATE_FAILED = 2,    /* the node draws nothing */
} goss_node_state;

/* Why a node is not ready. A host can retry a missing asset and can only
 * apologise for an unsupported model, so the set is fixed and branchable. */
typedef enum goss_node_reason {
    GOSS_NODE_REASON_NONE = 0,
    GOSS_NODE_REASON_OUT_OF_MEMORY = 1,
    GOSS_NODE_REASON_ASSET_MISSING = 2,
    GOSS_NODE_REASON_ASSET_MALFORMED = 3,
    GOSS_NODE_REASON_ASSET_TOO_LARGE = 4,
    GOSS_NODE_REASON_SHADER_MISSING = 5,
    GOSS_NODE_REASON_SHADER_LINK_FAILED = 6,
    GOSS_NODE_REASON_MODEL_REJECTED = 7,
    GOSS_NODE_REASON_MODEL_UNSUPPORTED = 8,
    GOSS_NODE_REASON_CAPABILITY_UNAVAILABLE = 9,
    GOSS_NODE_REASON_CONSTRAINT_FAILED = 10, /* physics refused a body or joint */
} goss_node_reason;

/* What the engine is doing now, as against what it was asked for. Every field
 * is measured rather than configured, so a host metering an agent or chasing a
 * budget reads one struct instead of guessing. */
typedef struct goss_engine_report {
    uint32_t renderer_backend;         /* the backend bgfx brought up, bgfx's own numbering */
    uint32_t zero_copy_import;         /* 1 when the android ycbcr import came up */
    uint32_t texture_pool_capacity;
    uint32_t texture_pool_live;
    uint32_t texture_pool_peak;
    uint32_t texture_pool_exhausted;   /* requests that found nothing free */
    uint32_t staging_pool_capacity;
    uint32_t staging_pool_live;
    uint32_t staging_pool_peak;
    uint32_t staging_pool_exhausted;
    uint32_t texture_pool_bins;         /* distinct descriptions held; 0 means nothing pooled */
    uint32_t texture_pool_bins_refused; /* descriptions turned away at the bin cap */
    uint32_t staging_pool_bins;
    uint64_t bgfx_live_bytes;          /* held on the heap no managed allocator sees */
    uint64_t bgfx_alloc_calls_last_frame;
    uint64_t bgfx_bytes_last_frame;
} goss_engine_report;

/* Per-session counters: what this session was asked to do, and how much of it
 * it actually did. */
typedef struct goss_session_report {
    uint64_t frames_submitted;
    uint64_t frames_rendered;
    uint32_t degrade_level;       /* goss_degrade_level */
    uint32_t degrade_transitions; /* a number that keeps climbing is flapping */
    uint64_t face_analysis;
    uint64_t hand_analysis;
    uint64_t pose_analysis;
    uint64_t segmentation_analysis;
    uint64_t ml_analysis;
    uint32_t nodes_degraded;
    uint32_t node_reports_lost;
    uint32_t script_faults;       /* handlers and ticks that threw; a lens still draws */
    uint32_t ml_plan_growths;     /* model frame buffers that grew mid-run; steady is 0 */
    uint64_t ml_plan_bytes;       /* bytes those rails reuse every frame, summed */
} goss_session_report;

/* One node's diagnostic. node_index is the node's index in the session graph,
 * and the key goss_session_node_report_id resolves to a manifest id. */
typedef struct goss_node_report {
    uint32_t node_index;
    uint32_t state;  /* goss_node_state */
    uint32_t reason; /* goss_node_reason */
} goss_node_report;

typedef struct goss_capture_guidance {
    uint32_t covered;     /* target viewpoints covered so far */
    uint32_t total;       /* total target viewpoints in the scan */
    uint32_t complete;    /* 1 when every target is covered */
    uint32_t view_count;  /* views captured so far */
    uint32_t splat_count; /* gaussians reconstructed so far */
    float next_yaw;       /* yaw (radians) of the next uncovered target */
} goss_capture_guidance;

/* Feeds the platform's world understanding into the session: camera
 * pose and projection, tracked planes, anchors, and the light
 * estimate, once per platform frame. Drives the world.tracking_state
 * trigger signal and world-anchored lens content. */
goss_status goss_session_submit_world(goss_session *session, const goss_world_state *state, const goss_world_plane *planes, size_t plane_count, const goss_world_anchor *anchors, size_t anchor_count, const goss_world_light *light);

/* Submits the device's pre-scanned world mesh (ARKit/ARCore reconstruction, a
 * VPS scan) in world space: vertex_count xyz triples and index_count indices,
 * three per triangle. The engine copies it, and a ray meets it through
 * goss_session_raycast_world_mesh. An empty submission clears the stored mesh. */
goss_status goss_session_submit_world_mesh(goss_session *session, const float *vertices, size_t vertex_count, const uint32_t *indices, size_t index_count);

/* Decodes a PNG to tightly packed RGBA8. A caller holding an encoded image and no
 * decoder of its own is the ordinary case in a server or a tool, and the engine
 * already carries the decoder for its own assets. GOSS_AGAIN with the size in
 * out_len when the buffer is short, so a caller sizes once. */
goss_status goss_engine_decode_png(const uint8_t *bytes, size_t len, uint8_t *out_rgba, size_t capacity, uint32_t *out_width, uint32_t *out_height, size_t *out_len);

/* A walkable path across the submitted world mesh, from start to goal, written as
 * out_count xyz triples. GOSS_AGAIN when no mesh is submitted, when no route
 * exists, or with the count when the buffer was short: a caller can act on "not
 * here" and cannot act on an empty list it mistook for a straight line. */
goss_status goss_session_path_across_world(goss_session *session, const float *start, const float *goal, float *out_points, size_t capacity, size_t *out_count);

/* A footprint to place, in metres. Height is asked for even on a flat surface:
 * it decides whether a thing fits under a shelf. */
typedef struct goss_footprint {
    float width;
    float depth;
    float height;
} goss_footprint;

/* Where a footprint can go: which plane, where on it in world space, and how
 * much of that surface stays free afterwards, as a fraction. */
typedef struct goss_placement {
    uint64_t plane_id;
    float position[3];
    float free_fraction;
} goss_placement;

/* Something already on a plane, on that plane's own axes in metres from its
 * centre, so a placement query answers about the surface as it is now. */
typedef struct goss_occupant {
    uint64_t plane_id;
    float x;
    float z;
    float width;
    float depth;
} goss_occupant;

/* One landmark as it crosses between two devices. No pose: a pose is meaningless
 * in another origin. The position is in the sender's own frame, read only for the
 * distances between landmarks. */
typedef struct goss_shared_landmark {
    uint64_t id;
    float x;
    float y;
    float z;
    float confidence;
} goss_shared_landmark;

/* What a submitted plane is, as a named kind rather than the platform's own
 * number: 0 unknown, 1 floor, 2 wall, 3 ceiling, 4 table, 5 seat, 6 door,
 * 7 window, 8 screen. out_bearing is 1 when a thing can rest on it. */
goss_status goss_session_plane_kind(goss_session *session, uint64_t plane_id, uint32_t *out_kind, uint32_t *out_bearing);

/* The plane this session would call the floor: the lowest bearing surface it has
 * been shown. GOSS_AGAIN when it has been shown none. */
goss_status goss_session_floor_plane(goss_session *session, uint64_t *out_plane_id);

/* Where this footprint fits, best surface first: the bearing plane with the most
 * room left afterwards. out_count is the number found; GOSS_AGAIN with the count
 * when the buffer was short. Zero placements is an answer. */
goss_status goss_session_place_on(goss_session *session, const goss_footprint *item, const goss_occupant *occupants, size_t occupant_count, goss_placement *out, size_t capacity, size_t *out_count);

/* Point to point in metres, with the uncertainty that follows from the accuracy
 * each end carried. Pass a non-positive accuracy to vouch for none; out_known is
 * then 0, so a sigma of zero is never read as certainty. */
goss_status goss_session_measure_between(goss_session *session, const float *from, float from_accuracy_m, const float *to, float to_accuracy_m, float *out_metres, float *out_sigma, uint32_t *out_known);

/* What this device can offer another: one landmark per world anchor it holds, in
 * its own frame. GOSS_AGAIN with the count when the buffer was short. */
goss_status goss_session_shared_landmarks(goss_session *session, goss_shared_landmark *out, size_t capacity, size_t *out_count);

/* The transform from the sender's origin into this one, column-major, solved over
 * the landmarks both sides recognise, with the fit it achieved. GOSS_AGAIN when
 * fewer than three matched, which cannot fix a rigid transform. */
goss_status goss_session_align_shared(goss_session *session, const goss_shared_landmark *theirs, size_t count, float *out_transform, float *out_rms_error, uint32_t *out_matched);

/* Casts a world-space ray (origin and direction) against the submitted world
 * mesh and writes the nearest surface hit into out_point with its ray distance
 * into out_distance. GOSS_AGAIN when no mesh is submitted or the ray misses, so
 * a tap-to-place lens anchors content where the ray meets the scanned geometry. */
goss_status goss_session_raycast_world_mesh(goss_session *session, const float *origin, const float *direction, float *out_point, float *out_distance);

/* Raycasts a normalized screen point (0..1, origin top-left) against the
 * tracked ground plane and writes the world hit position into out_position
 * (three floats). Returns goss_again until world tracking is in its tracked
 * state and the ray meets the plane, so a tap-to-place lens polls it and
 * places an anchor at the hit. */
goss_status goss_session_hit_test(goss_session *session, float screen_x, float screen_y, float *out_position);

typedef struct goss_capture_config {
  uint32_t width;       /* 0 = the submitted frame's own resolution */
  uint32_t height;
  uint32_t supersample; /* 0 or 1 = 1:1, 2 or 4 = render larger then downsample */
  uint32_t format;      /* 0 = PNG, 1 = JPEG, 2 = HEIC */
  uint32_t quality;     /* 1..100 for lossy formats, 0 = backend default */
  uint32_t color_space; /* 0 = sRGB, 1 = Display-P3, 2 = Rec2020 */
  uint32_t bit_depth;   /* 8 or 16; 16 is the PNG high-bit-depth path */
} goss_capture_config;

/* Composites the still at the configured resolution - the submitted
 * frame's own size when width and height are zero - independent of the
 * preview swap chain, and encodes it. out_len always receives the
 * encoded size. PNG has no size ceiling and carries the color-space
 * tag; JPEG is the engine's own encoder on every target; HEIC needs the
 * platform photo backend. */
goss_status goss_engine_capture_still(goss_engine *engine, goss_session *session, const goss_capture_config *config, uint8_t *out_data, size_t out_capacity, size_t *out_len, uint32_t *out_width, uint32_t *out_height);

/* Declarative camera-hardware intent. The engine validates and normalizes
 * every field and stores it on the session; the SDK reads the normalized
 * values back and drives the platform camera. The core never touches camera
 * hardware. Layout: 56 bytes, static-asserted below. */
typedef struct goss_camera_controls {
  uint32_t flash_mode;         /* 0 off, 1 on, 2 auto (still-capture LED) */
  uint32_t torch;              /* 0 off, 1 on (continuous LED) */
  uint32_t focus_mode;         /* 0 continuous-auto, 1 locked, 2 point-single */
  uint32_t exposure_mode;      /* 0 continuous-auto, 1 locked */
  float    focus_point_x;      /* tap POI, normalized 0..1 (clamped) */
  float    focus_point_y;
  uint32_t exposure_linked;    /* 1 exposure POI follows focus POI, 0 decoupled */
  float    exposure_point_x;   /* used when decoupled, 0..1 (clamped) */
  float    exposure_point_y;
  float    exposure_bias_ev;   /* clamped to [-8, 8]; SDK re-clamps to device */
  float    zoom_factor;        /* >= 1; clamped to [1, max_zoom_factor or 128] */
  float    max_zoom_factor;    /* SDK-reported device ceiling; 0 = unknown */
  uint32_t mirror_save_policy; /* 0 uniform (front mirrors every surface) */
  uint32_t reserved;           /* zero */
} goss_camera_controls;

/* Graph thread. Validates and normalizes controls into the session; the SDK
 * reads them back with goss_session_camera_controls and applies them to the
 * platform camera. */
goss_status goss_session_set_camera_controls(goss_session *session, const goss_camera_controls *controls);
goss_status goss_session_camera_controls(goss_session *session, goss_camera_controls *out);

/* How the SDK should record. The engine only stores this intent; it never drives
 * the recorder. Layout: 40 bytes, static-asserted below. */
typedef struct goss_recording_policy {
    uint32_t max_duration_ms; /* 0 unlimited, else a hard clip cap */
    uint32_t min_clip_ms;     /* a segment shorter than this is dropped */
    uint32_t segment_mode;    /* 0 single take, 1 multi-clip pause/resume */
    uint32_t loop_playback;   /* 0 off, 1 loop the recorded clip */
    uint32_t speed_preset;    /* 0 1x, 1 0.3x, 2 0.5x, 3 2x, 4 3x */
    uint32_t mic_muted;       /* 0 record mic, 1 mute */
    uint32_t save_original;   /* 0 off, 1 keep the unprocessed take too */
    uint32_t stabilization;   /* 0 off, 1 standard, 2 cinematic */
    uint32_t reserved0;
    uint32_t reserved1;
} goss_recording_policy;

/* The capture chrome the app draws over its own surface. The engine only stores
 * the intent; the front-screen flash is a brightness/warmth fill the app draws,
 * not baked into the captured frame. Layout: 40 bytes, static-asserted below. */
typedef struct goss_capture_ui {
    uint32_t grid_mode;              /* 0 off, 1 thirds, 2 golden, 3 square */
    uint32_t level_indicator;        /* 0 off, 1 on */
    uint32_t shutter_mode;           /* 0 photo, 1 hold-video, 2 handsfree, 3 loop, 4 timer */
    uint32_t countdown_s;            /* self-timer seconds, 0 off */
    uint32_t night_mode;             /* 0 off, 1 on, 2 auto */
    uint32_t screen_flash_mode;      /* 0 off, 1 on, 2 auto (front-screen fill) */
    float screen_flash_intensity;    /* 0..1 brightness of the fill */
    float screen_flash_warmth;       /* 0 cool .. 1 warm */
    uint32_t reserved0;
    uint32_t reserved1;
} goss_capture_ui;

/* Graph thread. The engine validates and stores these; the SDK reads them back
 * and applies them to the platform recorder and the capture UI. */
goss_status goss_session_set_recording_policy(goss_session *session, const goss_recording_policy *policy);
goss_status goss_session_recording_policy(goss_session *session, goss_recording_policy *out);
goss_status goss_session_set_capture_ui(goss_session *session, const goss_capture_ui *ui);
goss_status goss_session_capture_ui(goss_session *session, goss_capture_ui *out);

/* Graph thread. config may be null for defaults. */
goss_status goss_session_create(goss_engine *engine, const goss_session_config *config, goss_session **out_session);
void goss_session_destroy(goss_session *session);

/* Graph thread. Hands over one camera frame, zero-copy. The descriptor is
 * copied; the plane handles are wrapped, not read, and their platform
 * objects must outlive the next rendered frame. */
goss_status goss_session_submit_frame(goss_session *session, const goss_frame_desc *desc, const goss_frame_planes *planes);

/* Any-thread, pure. Writes the YCbCr to RGB conversion for a standard and
 * range as one column-major homogeneous matrix: rgb = (m * vec4(yuv, 1)).
 * out_matrix holds 16 floats. */
goss_status goss_color_yuv_to_rgb(uint32_t color_standard, uint32_t color_range, float *out_matrix);

/* Any-thread, pure. Analytic two-bone inverse kinematics for a limb: root, the
 * upper and lower bone lengths, the target the end effector reaches for, and
 * the pole the joint bends toward. Writes the mid joint and end positions
 * (three floats each). An unreachable target extends the limb straight at it. */
goss_status goss_solve_two_bone_ik(const float *root, float upper_len, float lower_len, const float *target, const float *pole, float *out_mid, float *out_end);

/* Graph thread. The stated CPU path: copies NV12 planes into pooled
 * textures for SDKs whose zero-copy import is not wired yet. The copy is
 * counted; prefer goss_session_submit_frame. */
goss_status goss_session_submit_frame_copy(goss_session *session, const goss_frame_desc *desc, const uint8_t *y, uint32_t y_stride, const uint8_t *uv, uint32_t uv_stride);

/* Graph thread. Zero-copy submission of a platform hardware buffer
 * (AHardwareBuffer). Any status other than GOSS_OK means this stream falls
 * back to goss_session_submit_frame_copy. */
goss_status goss_session_submit_hardware_buffer(goss_session *session, const goss_frame_desc *desc, void *hardware_buffer);

/* Graph thread. Reports one finished frame: measured whole-pipeline time
 * plus current thermal pressure. Returns the degradation level in effect
 * for the next frame. This is the only input that walks the ladder, and the
 * level changes what the engine does rather than only what it reports: each
 * rung lengthens the analysis strides, and the bottom rung stops the lens and
 * beauty chains. Capture and recording keep full frame rate at every rung. */
goss_degrade_level goss_session_report_frame(goss_session *session, uint32_t frame_time_us, goss_thermal thermal);

/* Any-thread. What this session's frames have cost, from the times the host
 * reported: the middle one, the worst, and how many went over the budget the
 * session was made with. A look whose middle frame is over belongs offline. */
goss_status goss_session_frame_cost(goss_session *session, uint32_t *out_middle_us, uint32_t *out_worst_us, uint32_t *out_over_budget);

/* Graph thread. The level currently in effect. */
goss_degrade_level goss_session_degrade_level(const goss_session *session);

/* Graph thread. Stands the face tracking worker up from a model bundle
 * (a MediaPipe .task file). The bundle bytes are copied; the caller may
 * release them on return. Builds without the inference stack report
 * unsupported. */
goss_status goss_session_enable_face_tracking(goss_session *session, const uint8_t *task_bytes, size_t task_len, int32_t threads);
void goss_session_disable_face_tracking(goss_session *session);

/* Graph thread. Stands the hand tracking worker up from a model bundle:
 * a hand landmarker .task, or a gesture recognizer .task whose nested
 * gesture models additionally score each hand's canned gesture. The
 * bundle bytes are copied; the caller may release them on return.
 * Builds without the inference stack report unsupported. */
goss_status goss_session_enable_hand_tracking(goss_session *session, const uint8_t *task_bytes, size_t task_len, int32_t threads);
void goss_session_disable_hand_tracking(goss_session *session);

/* Graph thread. Stands the pose tracking worker up from a model bundle
 * (a MediaPipe pose landmarker .task file). The bundle bytes are copied;
 * the caller may release them on return. Builds without the inference
 * stack report unsupported. */
goss_status goss_session_enable_pose_tracking(goss_session *session, const uint8_t *task_bytes, size_t task_len, int32_t threads);
void goss_session_disable_pose_tracking(goss_session *session);

/* Graph thread. Upper-body pose mode: while enabled (non-zero), the tracked
 * pose reports only the upper body (face, torso, arms, hips); the lower-body
 * joints (knees, ankles, feet) read absent, for selfie framing with legs out. */
goss_status goss_session_set_pose_upper_body(goss_session *session, uint32_t enabled);

/* Graph thread. Stands the segmentation worker up from a raw model
 * (a selfie or hair segmenter .tflite file, not bundled the way
 * face_landmarker.task is). The model bytes are copied; the caller may
 * release them on return. Builds without the inference stack report
 * unsupported. */
goss_status goss_session_enable_segmentation(goss_session *session, const uint8_t *model_bytes, size_t model_len, int32_t threads);
/* Graph thread. Allowlists a bring-your-own model by its 32-byte SHA-256
 * digest, so a net whose digest is not listed is refused when a tracker or
 * segmenter is enabled; re-adding a digest is a no-op. clear_model_allowlist
 * empties it. With none set, any model loads (the default). Call before
 * enabling the worker. */
goss_status goss_session_allow_model_digest(goss_session *session, const uint8_t *digest);
goss_status goss_session_clear_model_allowlist(goss_session *session);

/* Graph thread. Hands the engine one bundle asset's bytes under its
 * manifest name ahead of a JSON lens activation, so a filesystem-less host
 * (the web) runs the heavy inference nodes from memory. The name must stay
 * bundle-relative; zero-length bytes remove a previously staged name. Names
 * every node type reads through, images included, so a host that fetches a
 * lens over the network runs the same lens a directory install runs. */
goss_status goss_session_provide_lens_asset(goss_session *session, const uint8_t *name, size_t name_len, const uint8_t *bytes, size_t len);

/* Graph thread. Reads one placed node's live rect (normalized, origin
 * top-left) and its turn in degrees clockwise: the authored angle, replaced
 * by any bound parameter, plus any gesture the wearer applied. For a host
 * drawing selection handles or persisting where a sticker was left. Any out
 * pointer may be NULL. */
goss_status goss_session_sprite_transform(goss_session *session, const uint8_t *node_id, size_t node_id_len, float *out_x, float *out_y, float *out_w, float *out_h, float *out_rotation);

/* Graph thread. Copies one ml.infer node's whole published output tensor
 * into caller memory, the element count written to out_len. capacity is in
 * floats; a short buffer reports the needed count and answers GOSS_AGAIN, the
 * same sizing answer every other op here gives, so a detection, embedding or
 * logits read sizes itself in two calls. GOSS_AGAIN before the first publish. */
goss_status goss_session_ml_output(goss_session *session, const uint8_t *node_id, size_t node_id_len, uint32_t tensor, float *out, size_t capacity, size_t *out_len);

/* Graph thread. Copies one ml.infer node's mask-bound output into caller
 * memory, freshly read and resampled to the fixed segmentation plane the
 * compositor samples; out_len reports that plane's float count.
 * GOSS_INVALID_ARGUMENT when the node has no mask binding. */
goss_status goss_session_ml_mask(goss_session *session, const uint8_t *node_id, size_t node_id_len, float *out, size_t capacity, size_t *out_len);
void goss_session_disable_segmentation(goss_session *session);

/* Graph thread. Feeds one NV12 frame to every enabled tracker; the planes
 * are read only inside the call. The frame is turned upright by desc->flags
 * before any model sees it, so every result sits in the picture's frame. */
goss_status goss_session_track_frame(goss_session *session, const goss_frame_desc *desc, const uint8_t *y, uint32_t y_stride, const uint8_t *uv, uint32_t uv_stride);

/* Graph thread. Runs each selfie-source splat.cloud once over a submitted
 * still (NV12, the layout track_frame takes), so a photoreal avatar is
 * generated from one photo and then held. The worker publishes off the frame
 * thread; a later render draws its points. GOSS_AGAIN with no selfie avatar. */
goss_status goss_session_submit_avatar_source(goss_session *session, const goss_frame_desc *desc, const uint8_t *y, uint32_t y_stride, const uint8_t *uv, uint32_t uv_stride);

/* Graph thread. The web selfie path: converts one host RGBA still to NV12 and
 * runs each selfie-source splat.cloud once over it, the RGBA sibling of
 * goss_session_submit_avatar_source. GOSS_AGAIN with no selfie avatar. */
goss_status goss_session_submit_avatar_source_rgba(goss_session *session, const uint8_t *rgba, uint32_t width, uint32_t height);

/* Graph thread. Reads the newest tracking result into caller memory.
 * Reports GOSS_AGAIN until the worker has published its first result. */
goss_status goss_session_face_result(goss_session *session, goss_face_result *out_result);

/* Graph thread. Submits the faces tracked this frame for the multi-face path,
 * through the tracking filter. count past GOSS_FACE_MAX is clamped; zero clears
 * the path once the filter's hold (with frames in flight) has carried the last
 * faces through its window. Faint faces and ones with no landmarks drop. */
goss_status goss_session_submit_faces(goss_session *session, const goss_face_result *faces, uint32_t count);

/* Graph thread. Writes how many faces the last goss_session_submit_faces
 * kept, zero to GOSS_FACE_MAX. Zero also means no multi-face path this
 * frame. */
goss_status goss_session_face_count(goss_session *session, uint32_t *out_count);

/* Graph thread. Reads the index-th submitted face. Returns
 * GOSS_ERROR_INVALID_ARGUMENT once index reaches the face count, so a
 * caller loops zero to the count to visit every face. */
goss_status goss_session_face_result_at(goss_session *session, uint32_t index, goss_face_result *out_result);

/* Audio thread. Turns the active lens's voice transform off or back on
 * without touching anything it draws, so a person keeps their own voice
 * while wearing a character. Nonzero bypasses. The change crossfades over
 * about ten milliseconds, so a switch mid-word does not click. */
goss_status goss_session_set_voice_bypass(goss_session *session, uint32_t bypass);

/* Audio thread. Writes 1 when the lens's voice is bypassed, else 0. */
goss_status goss_session_voice_bypassed(goss_session *session, uint32_t *out_bypass);

/* Graph thread. Reads how the submitted footage looks: sharpness 0 to 1,
 * where 1 is a crisp frame and 0 a soft one, and the grain riding on it.
 * A composited scene is drawn to these so it belongs to the same camera. */
goss_status goss_session_frame_look(goss_session *session, float *out_sharpness, float *out_grain);

/* How sure the subject matte a composite keys through is: the share of its
   cells that are plainly in or plainly out. A matte the engine learned
   reports the model's own certainty here. */
goss_status goss_session_matte_confidence(goss_session *session, float *out_confidence);

/* Graph thread. Reads the average colour the submitted footage is, three
 * floats, with how much of the frame was neither crushed nor blown out as the
 * certainty of that average. A scene is carried toward it by that much. */
goss_status goss_session_frame_tone(goss_session *session, float *out_rgb, float *out_certainty);

/* Graph thread. Reads how shallow the footage's own depth of field is: zero
 * where the whole frame carries the same detail, toward one where a sharp
 * middle sits in a soft room. A composite matching the camera softens by it. */
goss_status goss_session_frame_depth_of_field(goss_session *session, float *out_amount);

/* Audio thread. Writes how much of each mouth shape the submitted audio is
 * speaking, in the order aa, ee, oo, ss, mm, as far as capacity allows.
 * out_count is always the engine's own count, so a caller can size by it. */
goss_status goss_session_visemes(goss_session *session, float *out, size_t capacity, size_t *out_count);

/* Graph thread. Writes where the face the active lens wears came from: 0 none,
 * 1 synthetic, 2 an original creation, 3 a consented likeness, and 1 in
 * out_disclose when the lens asks for the change to be disclosed. A lens that
 * wears a face and names no source is refused rather than drawn. */
goss_status goss_session_identity_change(goss_session *session, uint32_t *out_source, uint32_t *out_disclose);

/* Graph thread. Writes how long the body part a worn piece rides actually is,
 * in metres, with the sigma of that measurement, and 1 in out_known only where
 * a submitted focal length and a depth at both ends justify it. Zero and
 * out_known 0 mean the engine will not state a size from pixels alone. */
goss_status goss_session_worn_fit(goss_session *session, uint32_t joint, float *out_metres, float *out_sigma, uint32_t *out_known);

/* Graph thread. How far across the person in frame is at the chest (0), the
 * waist (1) or the hip (2), in metres, read from their own matte at that
 * height with the submitted depth and lens. Known is zero where any of the
 * three is missing: the engine states no girth it did not measure. */
goss_status goss_session_body_girth(goss_session *session, uint32_t place, float *out_metres, float *out_sigma, uint32_t *out_known);

/* Graph thread. Writes how wide the real piece a node draws is, in
 * millimetres, as the document stated it, or zero when it states no size. A
 * host reads this against goss_session_worn_fit before saying how a thing
 * fits; the engine never infers a size the document did not give. */
goss_status goss_session_worn_size(goss_session *session, const uint8_t *node_id, size_t node_id_len, float *out_mm, uint32_t *out_measured);

/* Graph thread. Reads the stable track id of the index-th face, an integer
 * that stays with the same person across frames as the submission order
 * shuffles, refreshed each tick. GOSS_ERROR_INVALID_ARGUMENT once index
 * reaches the face count. */
goss_status goss_session_face_track_id(goss_session *session, uint32_t index, uint32_t *out_id);

/* The temporal filter every landmark stream (built-in workers and submitted
 * faces, hands and bodies alike) runs through: a one-euro low-pass per
 * coordinate whose cutoff rises with speed, a prediction ahead of the tracked
 * frame, and a hold that decays a lost subject's presence. Layout: 24 bytes. */
typedef struct goss_tracking_filter {
  float min_cutoff_hz;        /* default 1.0 */
  float beta;                 /* default 5.0 */
  float derivative_cutoff_hz; /* default 1.0 */
  float prediction_ms;        /* default 0, clamped to [0, 200] */
  float hold_ms;              /* default 150, clamped to [0, 2000] */
  uint32_t enabled;           /* default 1 */
} goss_tracking_filter;

/* Any thread. Sets the session's tracking filter; every field is clamped into
 * its envelope and a non-finite value is GOSS_ERROR_INVALID_ARGUMENT. A
 * session starts with the defaults above. */
goss_status goss_session_set_tracking_filter(goss_session *session, const goss_tracking_filter *filter);

/* One pet tracking result: a 17-point animal skeleton (eyes, nose, neck, tail
 * root, and three points per leg) in frame pixels with z zero, a zero-to-one
 * score per point, which animal was found, and the detector's box as x, y,
 * width, height in frame pixels. A zero landmark_count means the frame held
 * no pet. Layout: 320 bytes, static-asserted below. */
#define GOSS_PET_LANDMARK_COUNT 17u
#define GOSS_PET_NONE 0u
#define GOSS_PET_CAT 1u
#define GOSS_PET_DOG 2u
typedef struct goss_pet_result {
    uint64_t frame_serial;
    int64_t timestamp_us;
    float presence;
    uint32_t landmark_count;
    uint32_t kind;
    uint32_t reserved;
    float box[4];
    float landmarks[GOSS_PET_LANDMARK_COUNT * 3];
    float presences[GOSS_PET_LANDMARK_COUNT];
} goss_pet_result;

/* Named points on the tracked pet, in landmark order. */
#define GOSS_PET_JOINT_LEFT_EYE 0u
#define GOSS_PET_JOINT_RIGHT_EYE 1u
#define GOSS_PET_JOINT_NOSE 2u
#define GOSS_PET_JOINT_NECK 3u
#define GOSS_PET_JOINT_TAIL 4u
#define GOSS_PET_JOINT_LEFT_SHOULDER 5u
#define GOSS_PET_JOINT_LEFT_ELBOW 6u
#define GOSS_PET_JOINT_LEFT_FRONT_PAW 7u
#define GOSS_PET_JOINT_RIGHT_SHOULDER 8u
#define GOSS_PET_JOINT_RIGHT_ELBOW 9u
#define GOSS_PET_JOINT_RIGHT_FRONT_PAW 10u
#define GOSS_PET_JOINT_LEFT_HIP 11u
#define GOSS_PET_JOINT_LEFT_KNEE 12u
#define GOSS_PET_JOINT_LEFT_BACK_PAW 13u
#define GOSS_PET_JOINT_RIGHT_HIP 14u
#define GOSS_PET_JOINT_RIGHT_KNEE 15u
#define GOSS_PET_JOINT_RIGHT_BACK_PAW 16u

/* One pet face result: the animal's face points in frame pixels (46 for a
 * dog in the DogFLW order, 48 for a cat in the CatFLW order), the crop they
 * were read from as x, y, width, height, and the mouth opening relative to
 * the eye distance as `expression` (0 closed to 1 wide). A zero point_count
 * means no face was read this frame. Layout: 432 bytes, static-asserted. */
#define GOSS_PET_FACE_MAX_POINTS 48u
typedef struct goss_pet_face_result {
    uint64_t frame_serial;
    int64_t timestamp_us;
    uint32_t kind;
    uint32_t point_count;
    float presence;
    float expression;
    float box[4];
    float points[GOSS_PET_FACE_MAX_POINTS * 2];
} goss_pet_face_result;

/* Graph thread. Attaches the pet face stage to the running pet worker from
 * the two raw face landmark models fetch-models installs (dog, then cat);
 * GOSS_ERROR_INVALID_ARGUMENT until the pet worker is enabled. The bytes are
 * copied. */
goss_status goss_session_enable_pet_face(goss_session *session, const uint8_t *dog_bytes, size_t dog_len, const uint8_t *cat_bytes, size_t cat_len, int32_t threads);
void goss_session_disable_pet_face(goss_session *session);

/* Graph thread. Reads the newest pet face result; GOSS_AGAIN until the face
 * stage has published its first result. */
goss_status goss_session_pet_face_result(goss_session *session, goss_pet_face_result *out_result);

/* Automatic edit. Media and music are measured once, a template says how a
 * cut is paced, and the planner returns an ordered cut list on the beat. The
 * same inputs and seed always plan the same edit, so a host offers a row of
 * templates and switches between them instantly. */

/* Passed as the sound index to let the engine choose the track itself. */
#define GOSS_AUTOCUT_NO_SOUND 0xFFFFFFFFu

/* What a shot is, as a frame an editor would name. An opening shot is a wide
 * one, and three closes in a row is a montage with no establishing frame. */
enum {
    GOSS_AUTOCUT_SHOT_UNKNOWN = 0,
    GOSS_AUTOCUT_SHOT_WIDE = 1,
    GOSS_AUTOCUT_SHOT_MEDIUM = 2,
    GOSS_AUTOCUT_SHOT_CLOSE = 3
};

/* How a template orders what it was given. GIVEN keeps the caller's order,
 * which is what a hand-picked set wants; BUILD opens on an establishing shot,
 * holds the strongest back for the first section change, and spreads the rest
 * by score. Either way near-identical neighbours are penalised, never barred,
 * so twenty photographs of one thing still cut. */
enum {
    GOSS_EDIT_ORDER_GIVEN = 0,
    GOSS_EDIT_ORDER_BUILD = 1
};

/* How a still moves while it is on screen. */
typedef enum goss_photo_motion {
    GOSS_PHOTO_MOTION_NONE = 0,
    GOSS_PHOTO_MOTION_AUTO = 1,
    GOSS_PHOTO_MOTION_ZOOM_IN = 2,
    GOSS_PHOTO_MOTION_ZOOM_OUT = 3,
    GOSS_PHOTO_MOTION_PAN_LEFT = 4,
    GOSS_PHOTO_MOTION_PAN_RIGHT = 5
} goss_photo_motion;

/* Where in a track the first cut lands. */
typedef enum goss_edit_start {
    GOSS_EDIT_START_DOWNBEAT = 0,
    GOSS_EDIT_START_BEAT = 1,
    GOSS_EDIT_START_SECTION = 2
} goss_edit_start;

typedef enum goss_autocut_item_kind {
    GOSS_AUTOCUT_ITEM_PHOTO = 0,
    GOSS_AUTOCUT_ITEM_CLIP = 1
} goss_autocut_item_kind;

/* A regular grid over a track. Beats are derived rather than listed: beat i
 * starts at first_beat_us + i * beat_period_us, and bars fall on
 * downbeat_index and every beats_per_bar after it. confidence runs 0 to 1;
 * speech or a field recording reads near zero and should not be cut to. */
typedef struct goss_beat_grid {
    float tempo_bpm;
    float confidence;
    int64_t first_beat_us;
    int64_t beat_period_us;
    int64_t duration_us;
    uint32_t beat_count;
    uint32_t beats_per_bar;
    uint32_t downbeat_index;
    uint32_t section_count;
} goss_beat_grid;

/* One descriptor both a picture and a track answer to, each axis 0 to 1, so a
 * song can be matched to a set of photos. energy is how much is going on,
 * pace how fast it moves, brightness mean luma against spectral centroid, and
 * warmth red against blue and low band against high. */
typedef struct goss_vibe {
    float energy;
    float pace;
    float brightness;
    float warmth;
} goss_vibe;

/* One shot of a clip and what choosing it depends on. */
typedef struct goss_shot {
    int64_t start_us;
    int64_t end_us;
    int64_t best_us;
    float score;
    float sharpness;
    float motion;
    float exposure;
    float focus_x;
    float focus_y;
} goss_shot;

/* A parsed edit template. ids and names are NUL padded. cadence holds the
 * beats each cut lasts, repeating; transitions and transition_beats pair up
 * the same way. */
typedef struct goss_edit_template {
    uint8_t id[48];
    uint8_t display_name[48];
    float cadence[16];
    uint32_t transitions[8];
    float transition_beats[8];
    uint32_t cadence_len;
    uint32_t transition_len;
    uint32_t min_clips;
    uint32_t max_clips;
    uint32_t photo_motion;
    uint32_t start;
    float motion_amount;
    float speed;
    float tempo_min;
    float tempo_max;
    float energy_min;
    float energy_max;
    /* How the chosen media is laid out along the reel: 0 keeps the caller's
     * order, 1 opens on the strongest, holds the next for the first section
     * change, and climbs into it. */
    uint32_t order;
    /* Transitions this template permits, chosen on the pair of shots and the
     * beat a cut lands on rather than walked in order. Only the first
     * palette_len are read; an empty palette falls back to the sequence. */
    uint32_t palette[8];
    uint32_t palette_len;
    /* The author's revision, as the dotted number they wrote, NUL-padded.
     * Two templates may share an id across releases; the version says which
     * one is held. */
    uint8_t version[16];
} goss_edit_template;

/* One piece of media the planner can place. A photo leaves the source range
 * empty. score, focus and look are what goss_engine_autocut_set_hint
 * overrides when a model knows better. */
/* What the reel shows at one instant: which media is live, where each is read
 * from, and how far through a join the frame is. A frame outside the reel holds
 * neither side; a frame mid-join holds both. */
typedef struct goss_autocut_frame {
    uint32_t from_valid;
    uint32_t to_valid;
    uint32_t from_item;
    uint32_t from_cut;
    uint32_t to_item;
    uint32_t to_cut;
    int64_t from_source_us;
    int64_t to_source_us;
    float from_rect[4];
    float to_rect[4];
    float from_speed;
    float to_speed;
    uint32_t transition;
    float progress;
} goss_autocut_frame;

/* What a transition draws at one point and one instant: where each frame is
 * read, how much of the incoming frame shows, and how much white is thrown
 * over the result. */
typedef struct goss_transition_sample {
    float from_uv[2];
    float to_uv[2];
    float mix;
    float flash;
} goss_transition_sample;

typedef struct goss_autocut_item {
    int64_t source_start_us;
    int64_t source_end_us;
    int64_t best_us;
    uint32_t kind;
    float score;
    float focus_x;
    float focus_y;
    goss_vibe look;
    /* Where the subject sits as x, y, width, height in 0..1. A point cannot
     * say how much of the frame a subject holds, which is what decides whether
     * a cut may push in and whether a reframe would cut a head. */
    float subject[4];
    /* GOSS_AUTOCUT_SHOT_* : unknown, wide, medium or close. */
    uint32_t shot_type;
    uint32_t face_present;
    /* What similarity between two shots is measured on, and how much of it a
     * model filled. Zero length means nothing was read and neighbours are
     * never called alike on it. */
    float embedding[64];
    uint32_t embedding_len_used;
    /* Fills the tail the alignment would otherwise leave. */
    uint32_t reserved_tail;
} goss_autocut_item;

/* A candidate track as its descriptor rather than its audio. About eighty
 * bytes, so a catalogue ships one per track and never the samples. */
typedef struct goss_autocut_sound {
    goss_beat_grid grid;
    int64_t first_section_us;
    goss_vibe look;
    uint32_t id;
    uint32_t reserved;
    /* Every section change the analysis found, not just the first, so a reel
     * longer than one section can change at each of them. */
    int64_t sections_us[32];
    uint32_t section_len;
    /* How many bars a phrase runs, or zero when none was detectable. A guess
     * here would place cuts confidently in the wrong place. */
    uint32_t phrase_bars;
    /* How hard each bar lands, 0 to 1 against the loudest. */
    float accent[128];
    uint32_t accent_len;
    /* Fills the tail the alignment would otherwise leave. */
    uint32_t reserved_tail;
} goss_autocut_sound;

/* One cut of the finished edit. from_rect and to_rect are the normalized
 * source rectangles the frame is read through at the cut's start and end,
 * each x, y, width, height, which is what moves a still. */
typedef struct goss_autocut_cut {
    int64_t source_in_us;
    int64_t source_out_us;
    int64_t start_us;
    int64_t end_us;
    int64_t transition_us;
    uint32_t item;
    uint32_t transition;
    float speed;
    uint32_t reserved;
    float from_rect[4];
    float to_rect[4];
    /* Rate at the cut's start and end, the host interpolating between them, so
     * a cut can run into a beat and snap back. Both equal speed when nothing
     * ramps. */
    float speed_in;
    float speed_out;
    /* Bounded stops on this cut's exposure and white balance that pull
     * neighbouring shots toward each other, so a reel from mixed light reads
     * as one piece. Not a look and not a grade. */
    float exposure;
    float white_balance;
    /* Gain on this cut's own sound, so speech is not lost under the track. */
    float gain;
    /* Where the frame is read between the two ends, already smoothed, so a
     * subject that moved is followed by a curve rather than a straight line.
     * Only the first via_count are set. */
    float via_rect[8][4];
    uint32_t via_count;
} goss_autocut_cut;

/* What the planner decided. sound is GOSS_AUTOCUT_NO_SOUND when no usable
 * track was offered and the plan fell back to its own cadence. */
typedef struct goss_autocut_plan {
    int64_t duration_us;
    int64_t sound_start_us;
    float tempo_bpm;
    uint32_t sound;
    uint32_t sound_id;
    uint32_t cut_count;
    float match;
    uint32_t seed;
    /* Which template cut this, an index into the row goss_engine_template_at
     * walks, so a caller that passed no template id reads back what the engine
     * chose and names it through the same op that drew the row. */
    uint32_t template_index;
    uint32_t reserved; /* zero */
} goss_autocut_plan;

/* Any thread. Measures a track once: its beat grid, where its passages change
 * and how it feels. Run this at ingest and store the descriptor beside the
 * track; choosing a song later needs no audio. Writes up to capacity section
 * times and always reports the full count. */
goss_status goss_engine_analyze_sound(goss_engine *engine, const float *samples, uint32_t frame_count, uint32_t sample_rate, uint32_t channels, uint32_t id, goss_autocut_sound *out_sound, int64_t *out_sections, uint32_t capacity, uint32_t *out_section_count);

/* Any thread. Measures one still the way an automatic edit does, so a camera
 * roll can be ranked without opening an edit. */
goss_status goss_engine_measure_photo(goss_engine *engine, const uint8_t *rgba, uint32_t width, uint32_t height, goss_autocut_item *out_item);

/* How many edit templates this engine can cut with, the built-ins plus any
 * registered. */
uint32_t goss_engine_template_count(goss_engine *engine);

/* One template by index, which is how a host draws the row a viewer picks
 * from. */
goss_status goss_engine_template_at(goss_engine *engine, uint32_t index, goss_edit_template *out_template);

/* Adds an authored template from its JSON. A malformed template is refused
 * whole and nothing is half registered. */
goss_status goss_engine_template_register(goss_engine *engine, const uint8_t *json, size_t json_len, uint32_t *out_index);

/* Any-thread. The index of the template registered under this id, or
 * GOSS_NOT_FOUND. An id is the identity a template keeps across releases; an
 * index belongs to one engine and moves. */
goss_status goss_engine_template_by_id(goss_engine *engine, const uint8_t *id, size_t id_len, uint32_t *out_index);

/* Any-thread. The digest of the template at index, taken over the template as
 * parsed, so two spellings of the same template answer alike. Tells two
 * templates apart by content rather than by the order they arrived in. */
goss_status goss_engine_template_digest(goss_engine *engine, uint32_t index, uint64_t *out_digest);

/* Opens an automatic edit. The handle is valid until it is closed or the
 * engine is destroyed. */
goss_status goss_engine_autocut_open(goss_engine *engine, uint32_t *out_autocut);

/* Closes an automatic edit and frees what it measured. Closing a handle twice
 * does nothing. */
void goss_engine_autocut_close(goss_engine *engine, uint32_t autocut);

/* Adds a still, measured as it arrives. The item index is what a cut names
 * and what a hint addresses. */
goss_status goss_engine_autocut_add_photo(goss_engine *engine, uint32_t autocut, const uint8_t *rgba, uint32_t width, uint32_t height, uint32_t *out_item);

/* Opens a clip item. Its frames go in through goss_engine_autocut_clip_frame
 * in time order. */
goss_status goss_engine_autocut_add_clip(goss_engine *engine, uint32_t autocut, uint32_t *out_item);

/* Feeds one decoded frame of a clip item. A frame that goes back in time is
 * ignored rather than corrupting the run. */
goss_status goss_engine_autocut_clip_frame(goss_engine *engine, uint32_t autocut, uint32_t item, const uint8_t *rgba, uint32_t width, uint32_t height, int64_t timestamp_us);

/* Overrides what the engine measured for one item, which is where a model's
 * answer goes: a tracked subject's centre as the focus, a learned aesthetic
 * score, a tagger's read of the feel. A negative focus or score leaves that
 * one as measured, and a null look leaves the look alone. */
goss_status goss_engine_autocut_set_hint(goss_engine *engine, uint32_t autocut, uint32_t item, float focus_x, float focus_y, float score, const goss_vibe *look);

/* Offers a track as raw samples, analysed on the spot. */
goss_status goss_engine_autocut_add_sound(goss_engine *engine, uint32_t autocut, uint32_t id, const float *samples, uint32_t frame_count, uint32_t sample_rate, uint32_t channels, uint32_t *out_index);

/* Offers a track as the descriptor goss_engine_analyze_sound produced, which
 * is how a catalogue of thousands is ranked with no audio on the device. */
goss_status goss_engine_autocut_add_sound_descriptor(goss_engine *engine, uint32_t autocut, const goss_autocut_sound *sound, uint32_t *out_index);

/* Reads back a track's descriptor, so a host that handed over audio can cache
 * what the engine worked out. */
goss_status goss_engine_autocut_sound_at(goss_engine *engine, uint32_t autocut, uint32_t index, goss_autocut_sound *out_sound);

/* Reads back what the engine measured for one item, hints included. */
goss_status goss_engine_autocut_item_at(goss_engine *engine, uint32_t autocut, uint32_t index, goss_autocut_item *out_item);

/* How many shots a clip item was found to hold. A photo item holds none. */
goss_status goss_engine_autocut_shot_count(goss_engine *engine, uint32_t autocut, uint32_t item, uint32_t *out_count);

/* One shot of a clip item, so an editor can build a shot list without
 * planning a cut. */
goss_status goss_engine_autocut_shot_at(goss_engine *engine, uint32_t autocut, uint32_t item, uint32_t index, goss_shot *out_shot);

/* Builds the edit. An empty template id lets the engine choose the template
 * that suits the media and the music, and GOSS_AUTOCUT_NO_SOUND lets it
 * choose the track. Planning again with another template costs no
 * measurement. */
goss_status goss_engine_autocut_plan(goss_engine *engine, uint32_t autocut, const uint8_t *template_id, size_t template_id_len, uint32_t sound_index, uint32_t seed, goss_autocut_plan *out_plan);

/* One cut of the plan the last call built. */
goss_status goss_engine_autocut_cut_at(goss_engine *engine, uint32_t autocut, uint32_t index, goss_autocut_cut *out_cut);

/* Which hint a model output feeds. */
typedef enum goss_autocut_hint {
    GOSS_AUTOCUT_HINT_SCORE = 0,
    GOSS_AUTOCUT_HINT_FOCUS_X = 1,
    GOSS_AUTOCUT_HINT_FOCUS_Y = 2,
    GOSS_AUTOCUT_HINT_ENERGY = 3,
    GOSS_AUTOCUT_HINT_PACE = 4,
    GOSS_AUTOCUT_HINT_BRIGHTNESS = 5,
    GOSS_AUTOCUT_HINT_WARMTH = 6,
    GOSS_AUTOCUT_HINT_COUNT = 7
} goss_autocut_hint;

/* Where an attached model's outputs go, indexed by goss_autocut_hint. Each
 * hint names an output tensor and the element of it to read; a tensor of -1
 * leaves that hint as the engine measured it. The image is sampled the way an
 * ml.infer node samples one: input_range 0 gives 0..1 and 1 gives -1..1,
 * then input_mean is subtracted and input_std divided per channel. */
typedef struct goss_autocut_model {
    int32_t tensor[7];
    int32_t index[7];
    /* How each output becomes a 0 to 1 hint: 0 clamps the value, 1 puts it
     * through a logistic curve first, which is what a model emitting logits
     * needs and what clamping them to the ends loses. */
    int32_t map[7];
    uint32_t input_range;
    int32_t threads;
    float input_mean[3];
    float input_std[3];
    /* Where the richer reads live, each -1 when the model does not emit it. */
    int32_t subject_tensor[4];
    int32_t subject_index[4];
    /* Three class scores read from this index on, taken as wide, medium and
     * close. The largest wins; unknown stays zero. */
    int32_t shot_type_tensor;
    int32_t shot_type_index;
    /* Whether a face is in the frame. Nonzero face_logit puts the value
     * through a logistic curve first, as the hint slots do. */
    int32_t face_tensor;
    int32_t face_index;
    int32_t face_logit;
    /* A small embedding, read from this index on, that similarity between two
     * shots is measured on. */
    int32_t embedding_tensor;
    int32_t embedding_index;
    uint32_t embedding_count;
    uint32_t reserved;
} goss_autocut_model;

/* Attaches a model that measures what the engine cannot: a learned score,
 * where a subject is, a tagger's read of the feel. It runs on every still
 * added after this and on a clip's sharpest frame, writing only the hints the
 * binding names. TFLite or ONNX by its own bytes, under a lens model's bounds. */
goss_status goss_engine_autocut_attach_model(goss_engine *engine, uint32_t autocut, const uint8_t *model_bytes, size_t model_len, const goss_autocut_model *binding);

/* What a host's own tagger read of one shot: the same shape a learned pass
 * fills, so a host with a tagger need not attach a model to get ordering,
 * variety and a reframe that holds a face. */
typedef struct goss_autocut_shot_hint {
    /* x, y, width, height in 0..1. Width and height must both be above zero. */
    float subject[4];
    /* GOSS_AUTOCUT_SHOT_*. */
    uint32_t shot_type;
    uint32_t face_present;
    float embedding[64];
    /* Zero leaves similarity unmeasured, and neighbours are never called
     * alike on nothing. */
    uint32_t embedding_len;
    uint32_t reserved;
} goss_autocut_shot_hint;

/* Gives one item the richer read a learned pass would otherwise fill. */
goss_status goss_engine_autocut_set_shot_hint(goss_engine *engine, uint32_t autocut, uint32_t item, const goss_autocut_shot_hint *hint);

/* Windows a clip's audio reaches an attached recogniser in. A model states its
 * own rate, window and hop; the engine guesses none of them. */
typedef struct goss_autocut_recognizer {
    /* Which output carries the class scores, -1 when nothing was named. */
    int32_t logits_tensor;
    /* How many classes that output holds, the blank included. */
    uint32_t class_count;
    /* How many steps one window decodes into. */
    uint32_t time_steps;
    /* The rate the model wants, which the engine resamples a clip to. */
    uint32_t sample_rate;
    uint32_t window_samples;
    uint32_t hop_samples;
    uint32_t reserved;
} goss_autocut_recognizer;

/* Attaches a recogniser that hears a clip's own sound, with the dictionary its
 * classes name, one token a line and the blank left out. What it says is
 * decoded with the same greedy CTC the frame reader uses and placed as caption
 * spans. A host that already has a recogniser adds captions directly instead
 * and attaches nothing. */
goss_status goss_engine_autocut_attach_recognizer(goss_engine *engine, uint32_t autocut, const uint8_t *model_bytes, size_t model_len, const uint8_t *dictionary, size_t dictionary_len, const goss_autocut_recognizer *binding);

/* What a translator a host attached claims: where the encoder's memory sits,
 * the tokens that bracket a sentence, how long one may run, the language it
 * comes out in, and how sure it is. */
typedef struct goss_autocut_translator {
    int32_t memory_tensor;
    uint32_t bos;
    uint32_t eos;
    uint32_t max_tokens;
    /* 0 to 1. It compounds with what the recogniser heard rather than
     * replacing it, so two nine-tenths steps make an eight-tenths sentence. */
    float confidence;
    uint8_t language[16];
    uint32_t language_len;
    uint32_t reserved;
} goss_autocut_translator;

/* Attaches the second graph of a recogniser that ships in two: a frontend over
 * the waveform and a head that answers the class scores. The features the
 * frontend writes go straight in, so the window and the classes the binding
 * names still describe what comes out. Refused while no recogniser is
 * attached, since there would be nothing feeding it. */
goss_status goss_engine_autocut_attach_recognizer_head(goss_engine *engine, uint32_t autocut, const uint8_t *model_bytes, size_t model_len);

/* Attaches a translator over the recogniser already attached: a decoder model
 * and the tokens it emits, one a line. Each window the recogniser hears is then
 * written in the translator's language, and the two confidences compound.
 * Refused while no recogniser is attached, since there would be nothing to
 * translate. */
goss_status goss_engine_autocut_attach_translator(goss_engine *engine, uint32_t autocut, const uint8_t *model_bytes, size_t model_len, const uint8_t *tokens, size_t tokens_len, const goss_autocut_translator *binding);

/* Feeds one item's own sound, in whatever pieces a host has it. Resampled to
 * the rate the model asked for and read a window at a time as it arrives, so a
 * long clip is never held whole. GOSS_UNSUPPORTED until a recogniser is
 * attached. */
goss_status goss_engine_autocut_clip_audio(goss_engine *engine, uint32_t autocut, uint32_t item, const float *samples, uint32_t frame_count, uint32_t sample_rate, uint32_t channels);

/* What a recogniser heard against one item's own clock. The engine does not
 * listen: a host hands over what its recogniser produced, with how sure it is,
 * and the engine decides which cut carries it and where. */
typedef struct goss_autocut_caption {
    uint32_t item;
    uint32_t reserved;
    int64_t start_us;
    int64_t end_us;
    uint8_t text[192];
    uint32_t text_len;
    /* 0 to 1. A recogniser that is unsure has given a candidate, not a
     * sentence, so a floor decides whether it is drawn at all. */
    float confidence;
    uint8_t language[16];
    uint32_t language_len;
    /* How sure a translator is, 0 when nothing was translated. It compounds
     * with the recogniser: two nine-tenths steps make an eight-tenths
     * sentence. */
    float translation;
} goss_autocut_caption;

/* Where a caption sits in the finished reel. */
typedef struct goss_autocut_caption_span {
    /* Index into the plan's cuts. */
    uint32_t cut;
    uint32_t reserved;
    /* On the reel's clock, already carrying the cut's speed. */
    int64_t start_us;
    int64_t end_us;
    uint8_t text[192];
    uint32_t text_len;
    float confidence;
    uint8_t language[16];
    uint32_t language_len;
    /* Set where the cut's end cut the span short, so a host can draw a
     * continuation rather than a sentence that stops mid-word. */
    uint32_t clipped;
} goss_autocut_caption_span;

/* Declares what a caption must clear before it is drawn: the recogniser's own
 * confidence compounded with a translator's, and the languages this deployment
 * has measured itself against, as one comma-separated list. An empty list
 * takes any tag, which is honest and is not the same as having measured one. */
goss_status goss_engine_autocut_require_caption(goss_engine *engine, uint32_t autocut, float floor, const uint8_t *languages, size_t languages_len);

/* Adds what a recogniser heard against one item. Placed against the plan that
 * stands, so a caption added after planning is drawn without replanning. */
goss_status goss_engine_autocut_add_caption(goss_engine *engine, uint32_t autocut, const goss_autocut_caption *caption);

/* Reads the caption spans the plan placed, each on the reel's clock and naming
 * the cut it belongs to. Answers how many there are even when the buffer could
 * not hold them all, so a caller sizes one and asks again. */
goss_status goss_engine_autocut_captions(goss_engine *engine, uint32_t autocut, goss_autocut_caption_span *out_spans, uint32_t capacity, uint32_t *out_count);

/* Writes the plan as an OpenTimelineIO document: a clip per cut keeping the
 * identity the planner gave it, and the parts the vocabulary cannot carry
 * written as a binding beside them. Answers how many losses it reported. */
goss_status goss_engine_autocut_to_otio(goss_engine *engine, uint32_t autocut, const uint8_t *source_prefix, size_t prefix_len, uint8_t *out, size_t capacity, size_t *out_len, uint32_t *out_losses);

/* Any-thread. Writes the reel's captions as WebVTT, which a player reads with
 * no knowledge of this engine. Always reports the full length, so a caller
 * sizes its buffer by asking first with a null out. */
goss_status goss_engine_autocut_to_vtt(goss_engine *engine, uint32_t autocut, uint8_t *out, size_t capacity, size_t *out_len);

/* How many transitions this build draws. The stable name is the contract; the
 * id is an index into this build and must not be written down. */
uint32_t goss_edit_transition_count(void);
goss_status goss_edit_transition_name(uint32_t id, uint8_t *out, size_t capacity, size_t *out_len);
goss_status goss_edit_transition_by_name(const uint8_t *name, size_t name_len, uint32_t *out_id);

/* How many transitions this build imported from upstream-contract files, and
 * the name of each. The id a session takes is one-based in this order. */
uint32_t goss_edit_imported_transition_count(void);
goss_status goss_edit_imported_transition_name(uint32_t import_id, uint8_t *out, size_t capacity, size_t *out_len);


/* Any-thread. The reel at an explicit time, given as a value over a rate so a
 * frame at 29.97 lands where it belongs. A seek answers the same whatever order
 * the times are asked in. */
goss_status goss_engine_autocut_frame_at(goss_engine *engine, uint32_t autocut, int64_t time_value, int64_t time_rate, goss_autocut_frame *out_frame);

/* Any-thread. Reads a MaterialX document and reports how much of it this
 * engine draws: the nodes it holds, how many map onto a node this engine has,
 * how many do not, and whether the mapped part builds and validates as a
 * material graph. Measuring is not importing, so both are reported. */
/* What a scene document holds, as this engine reads it. */
typedef struct goss_scene_read {
  uint32_t prims;
  uint32_t meshes;
  uint32_t points;
  uint32_t faces;
  uint32_t references;
  uint32_t payloads;
  uint32_t bound;
  uint32_t instanced;
  uint32_t variant_sets;
  uint32_t hidden;
  uint32_t unsupported;
  uint32_t up_axis;
  float metres_per_unit;
} goss_scene_read;

/* Any-thread. Reads a scene document in its text form and reports what it
 * holds: the prims carried, the geometry they state, the layers they point at,
 * and what the reader did not carry. Reading is not building. */
goss_status goss_scene_read_usd(goss_engine *engine, const uint8_t *document, size_t document_len, goss_scene_read *out_read);

/* Any-thread. One mesh out of a scene document as the points and corners a
   builder needs, with the transform the prim carries. The counts always come
   back, so a caller sizes its buffers from them and calls again. */
goss_status goss_scene_usd_mesh(goss_engine *engine, const uint8_t *document, size_t document_len, uint32_t mesh_index, float *out_points, size_t points_capacity, uint32_t *out_point_count, uint32_t *out_face_counts, size_t face_capacity, uint32_t *out_face_count, uint32_t *out_indices, size_t indices_capacity, uint32_t *out_index_count, float *out_transform);

/* Any-thread. One skinned mesh's binding: the joint indices and weights, so
   many per point, the counts always answered and whatever fits written, with
   how many influences each point carries. */
goss_status goss_scene_usd_skin(goss_engine *engine, const uint8_t *document, size_t document_len, uint32_t mesh_index, uint32_t *out_indices, size_t indices_capacity, uint32_t *out_index_count, float *out_weights, size_t weights_capacity, uint32_t *out_weight_count, uint32_t *out_influences);

/* Any-thread. One skeleton: how many joints, the rest and bind transforms,
   sixteen numbers a joint as far as they fit, and the skeleton's transform. */
goss_status goss_scene_usd_skeleton(goss_engine *engine, const uint8_t *document, size_t document_len, uint32_t skeleton_index, uint32_t *out_joint_count, float *out_rest, size_t rest_capacity, float *out_bind, size_t bind_capacity, float *out_transform);

/* Any-thread. One camera out of a scene document: eight numbers in the
   schema's units, focal length, horizontal and vertical aperture, near and far
   clip, f-stop, focus distance, one for orthographic; with its transform. */
goss_status goss_scene_usd_camera(goss_engine *engine, const uint8_t *document, size_t document_len, uint32_t camera_index, float *out_values, float *out_transform);

/* Any-thread. One light out of a scene document: eight numbers, the shape by
   the schema's type (0 sphere, 1 distant, 2 rect, 3 disk, 4 dome, 5 cylinder,
   6 other), intensity, exposure, colour, radius, cone angle; with its transform. */
goss_status goss_scene_usd_light(goss_engine *engine, const uint8_t *document, size_t document_len, uint32_t light_index, float *out_values, float *out_transform);

/* Any-thread. Gives the engine a scene layer by the name other layers use for
   it, copied, so a stage read afterwards composes its sublayers, references and
   payloads from it. A name given twice keeps the later text. */
goss_status goss_scene_usd_layer(goss_engine *engine, const uint8_t *name, size_t name_len, const uint8_t *document, size_t document_len);

/* Any-thread. Lets every provided scene layer go, so the next stage read
   composes from nothing but its own text. */
goss_status goss_scene_usd_forget_layers(goss_engine *engine);

/* Any-thread. A stage, read from its text, binary crate or package with the
   layers provided, written as a binary crate layer. A first call with no
   buffer answers the size in out_len. */
goss_status goss_scene_usd_write(goss_engine *engine, const uint8_t *document, size_t document_len, uint8_t *out_bytes, size_t capacity, size_t *out_len);

/* Any-thread. Decodes an OpenEXR scanline image to interleaved R G B A reals: a
   channel the file lacks is colour zero and alpha one, and out_unsupported
   counts what the file held that the reader does not carry. GOSS_AGAIN with
   the size when the buffer is short, so a caller sizes once. */
goss_status goss_engine_decode_exr(const uint8_t *bytes, size_t len, float *out_rgba, size_t capacity, uint32_t *out_width, uint32_t *out_height, size_t *out_len, uint32_t *out_unsupported);

/* Any-thread. Encodes interleaved R G B A reals as an OpenEXR scanline image,
   half channels when half is nonzero and float otherwise, deflated a line at
   a time. GOSS_AGAIN with the size when the buffer is short. */
goss_status goss_engine_encode_exr(uint32_t width, uint32_t height, const float *rgba, uint32_t half, uint8_t *out_bytes, size_t capacity, size_t *out_len);

/* Any-thread. A colour decision list read into the slopes, offsets and powers
   it carries plus its saturation. What the document said and this engine has no
   place for is counted, so a caller knows the grade is partial. */
/* Any-thread. The garment in one picture drawn onto the person in another, by
   the model handed in. Every picture is the same size and straight RGBA: the
   wearer, the garment alone, and the garment's own mask. Whatever the optional
   occluder marks is in front of the cloth and keeps the wearer's own pixel. The
   wearer's alpha is kept: a transfer changes the cloth, not what is cut out. */
goss_status goss_wardrobe_transfer(goss_engine *engine, const uint8_t *model_bytes, size_t model_len, const uint8_t *wearer_rgba, const uint8_t *garment_rgba, const uint8_t *garment_mask_rgba, const uint8_t *occluder_rgba, uint32_t width, uint32_t height, uint8_t *out_rgba);

/* Any-thread. Which way the picture moved since the last frame and how much of
   it moved rather than changed, which is the motion a composited scene is
   already smeared along. Known is zero where nothing moved. */
goss_status goss_session_camera_motion(goss_session *session, float *out_across, float *out_down, float *out_speed, uint32_t *out_known);

/* Session thread. Forgets everyone the session is tracking and keeps every
   model: the body worker, the face identities and the held body start from
   nobody, which is what a camera switch or a new clip needs. */
goss_status goss_session_reset_tracking(goss_session *session);

/* How many amounts a body sculpt carries, which is how large a buffer
   goss_session_body_build fills. */
#define GOSS_BODY_SCULPT_COUNT 13u

/* Any-thread. The build the engine reads off the subject, in the same order a
   lens states its body sculpt, as the amounts that would take a plain body to
   this one. Known is zero until all three bands have been measured. */
goss_status goss_session_body_build(goss_session *session, float *out_amounts, size_t capacity, uint32_t *out_known);

/* Any-thread. Whether a body sculpt and the garments over it follow the
   measured build rather than the one the lens states. Off until asked. */
goss_status goss_session_fit_to_measured_body(goss_session *session, uint32_t enabled);

goss_status goss_grade_cdl_read(goss_engine *engine, const uint8_t *document, size_t document_len, float *out_slope, float *out_offset, float *out_power, float *out_saturation, uint32_t *out_unsupported);

/* Any-thread. The same grade written back out as the published document, so a
   round trip through this engine is one another tool can read. */
goss_status goss_grade_cdl_write(goss_engine *engine, const float *slope, const float *offset, const float *power, float saturation, uint8_t *out_document, size_t out_capacity, size_t *out_len);

/* Any-thread. One colour through a grade, in the published order: slope,
   offset, power, then saturation about the luminance it defines. */
goss_status goss_grade_cdl_apply(const float *slope, const float *offset, const float *power, float saturation, const float *in_rgb, float *out_rgb);

/* Any-thread. A colour through a published look-up document, read from the
   document's own table rather than resampled. */
goss_status goss_grade_clf_apply(goss_engine *engine, const uint8_t *document, size_t document_len, const float *in_rgb, float *out_rgb, uint32_t *out_unsupported);

/* Any-thread. A colour through a published look-up document whose references
   the host resolved: the paths the document names and the documents they name,
   each followed in place as the format orders. */
goss_status goss_grade_clf_apply_with(goss_engine *engine, const uint8_t *document, size_t document_len, const char *const *reference_paths, const uint8_t *const *reference_documents, const size_t *reference_lens, uint32_t reference_count, const float *in_rgb, float *out_rgb, uint32_t *out_unsupported);

/* Any-thread. A colour from one space of a published colour configuration to
   another, the source's road to the reference then the destination's road from
   it; the files the configuration names come from the documents handed in by
   name. What the roads hold that the engine does not run is counted. */
goss_status goss_grade_config_apply(goss_engine *engine, const uint8_t *config, size_t config_len, const uint8_t *src, size_t src_len, const uint8_t *dst, size_t dst_len, const char *const *reference_paths, const uint8_t *const *reference_documents, const size_t *reference_lens, uint32_t reference_count, const float *in_rgb, float *out_rgb, uint32_t *out_unsupported);

/* Any-thread. A colour through the ACES reference gamut compression, or back
   out of it when invert is set. params is seven reals, the three thresholds,
   three limits and the power, or NULL for the published defaults. */
goss_status goss_grade_gamut_compress(const float *in_rgb, float *out_rgb, const float *params, uint32_t invert);

/* Any-thread. The projection a headset's own field of view asks for. The four
   angles are the published ones, left, right, up then down, signed from the
   view axis. */
goss_status goss_xr_view_projection(const float *angles, float near, float far, float *out_matrix);

/* Any-thread. A pose as the matrix a renderer multiplies by. The orientation
   is the published quaternion order, x y z w. */
goss_status goss_xr_pose_matrix(const float *orientation, const float *position, float *out_matrix);

/* Any-thread. Which person in frame heard speech belongs to: the loudest
   mouth wins, but only where it is far enough ahead of the next to mean
   anything. A sound the engine cannot place reports no speaker. */
goss_status goss_fusion_associate_sound(float sound_level, const float *speaker_mouths, const uint32_t *speaker_ids, size_t speaker_count, uint32_t *out_speaker, float *out_confidence, uint32_t *out_ambiguous);

/* Any-thread. How strange a reading is against what the engine expects, and
   whether that is strange enough to say nothing. */
goss_status goss_fusion_reading_strangeness(const float *reading, const float *mean, const float *spread, size_t count, float past, float *out_strangeness, uint32_t *out_abstains);

/* Any-thread. How many effects a published plugin bundle carries. A target
   with no loader for somebody else's code reports unsupported, which is not a
   bundle that holds nothing. */
goss_status goss_fx_bundle_count(const uint8_t *path, size_t path_len, uint32_t *out_count);

/* Any-thread. One effect's own identifier out of a bundle, as it states it. */
goss_status goss_fx_bundle_identifier(const uint8_t *path, size_t path_len, uint32_t index, uint8_t *out_identifier, size_t out_capacity, size_t *out_len);

/* Any-thread. A frame through one effect of a published bundle, in the filter
   context: the engine owns both pictures and the plugin draws into the second. */
goss_status goss_fx_bundle_render(goss_engine *engine, const uint8_t *path, size_t path_len, uint32_t index, uint32_t width, uint32_t height, const uint8_t *in_rgba, uint8_t *out_rgba);

/* Any-thread. A frame through one effect of a published bundle over a window
   of the caller's, x1 y1 x2 y2, cut to the frame and walked in tiles of the
   side given, or whole with a side of zero. */
goss_status goss_fx_bundle_render_window(goss_engine *engine, const uint8_t *path, size_t path_len, uint32_t index, uint32_t width, uint32_t height, const uint8_t *in_rgba, uint8_t *out_rgba, const int32_t *window, uint32_t tile);

/* Any-thread. Whether one effect of a published bundle carries an overlay
   interact, which this host names rather than draws. */
goss_status goss_fx_bundle_overlay(goss_engine *engine, const uint8_t *path, size_t path_len, uint32_t index, uint32_t *out_has_overlay);

goss_status goss_material_read_materialx(goss_engine *engine, const uint8_t *document, size_t document_len, uint32_t *out_nodes, uint32_t *out_mapped, uint32_t *out_unmapped, uint32_t *out_imported);

/* Any-thread. The imported graph as the JSON a lens carries, so a document
 * becomes a material a host can package and draw through the same path an
 * authored one takes. A document this engine cannot draw writes nothing. */
goss_status goss_material_materialx_to_glf(goss_engine *engine, const uint8_t *document, size_t document_len, uint8_t *out, size_t capacity, size_t *out_len);

/* Any-thread. How many animations a dotLottie archive carries, and one of them
 * as the document it is, so the reader that reads a bare document reads this
 * one too. The archive is a zip holding its animations as documents. */
/* Any-thread. Whether a package is the one its author signed, which is what a
 * host asks before anything inside it runs. A malformed key or signature is
 * refused as an argument; bytes that simply do not verify answer zero. */
goss_status goss_lens_verify_package(const uint8_t *bytes, size_t len, const uint8_t *public_key, size_t key_len, const uint8_t *signature, size_t signature_len, uint32_t *out_verified);

/* Any-thread. Draws one frame of an animation document: every shape layer live
 * at that frame, through its own transform, filled with the colour its author
 * gave. Reading an animation is not drawing it; this is the drawing. */
/* Any-thread. Draws a drawing: every shape it carries, placed by the view box
 * into the pixels asked for, filled with its own colour or the gradient it
 * names. Reading a drawing is not drawing it; this is the drawing. */
goss_status goss_svg_render(goss_engine *engine, const uint8_t *document, size_t document_len, uint32_t width, uint32_t height, uint8_t *out_rgba);

goss_status goss_lottie_render_frame(goss_engine *engine, const uint8_t *document, size_t document_len, float frame, uint32_t width, uint32_t height, uint8_t *out_rgba);

goss_status goss_lottie_archive_count(const uint8_t *bytes, size_t len, uint32_t *out_count);
goss_status goss_lottie_archive_animation(goss_engine *engine, const uint8_t *bytes, size_t len, uint32_t index, uint8_t *out, size_t capacity, size_t *out_len);

/* GOSS_EASING_* : how a progress is eased, per CSS Easing Level 1. CUBIC reads
 * the timing's four control values; STEPS reads its count and position. */
enum {
    GOSS_EASING_LINEAR = 0,
    GOSS_EASING_EASE = 1,
    GOSS_EASING_EASE_IN = 2,
    GOSS_EASING_EASE_OUT = 3,
    GOSS_EASING_EASE_IN_OUT = 4,
    GOSS_EASING_CUBIC = 5,
    GOSS_EASING_STEPS = 6
};

/* GOSS_STEP_* : where a staircase jumps. */
enum {
    GOSS_STEP_START = 0,
    GOSS_STEP_END = 1,
    GOSS_STEP_JUMP_BOTH = 2,
    GOSS_STEP_JUMP_NONE = 3
};

/* GOSS_DIRECTION_* : which way an iteration runs. */
enum {
    GOSS_DIRECTION_NORMAL = 0,
    GOSS_DIRECTION_REVERSE = 1,
    GOSS_DIRECTION_ALTERNATE = 2,
    GOSS_DIRECTION_ALTERNATE_REVERSE = 3
};

/* GOSS_FILL_* : what shows outside the active interval. */
enum {
    GOSS_FILL_NONE = 0,
    GOSS_FILL_FORWARDS = 1,
    GOSS_FILL_BACKWARDS = 2,
    GOSS_FILL_BOTH = 3
};

/* One animation's timing. Durations are microseconds; iterations may be
 * fractional, and zero means the animation never runs. */
typedef struct goss_timing {
    int64_t delay_us;
    int64_t duration_us;
    int64_t end_delay_us;
    float iterations;
    uint32_t direction;
    uint32_t fill;
    uint32_t easing;
    float cubic[4];
    uint32_t steps;
    uint32_t step_position;
} goss_timing;

/* Any-thread. Resolves a time against a timing: whether the animation applies,
 * the eased progress to read a value at, and which iteration the time fell in.
 * Outside the active interval with no fill, out_applies is zero and a caller
 * leaves the value alone rather than writing a default over it. */
goss_status goss_timing_progress(const goss_timing *timing, int64_t local_us, float *out_progress, uint32_t *out_iteration, uint32_t *out_applies);

/* GOSS_TRANSITION_* : how a registered transition draws. A cut swaps, a mix
 * blends, a wipe sweeps a hard edge, a slide moves both frames, a zoom scales
 * both about the centre, a flash throws a colour over the swap. */
enum {
    GOSS_TRANSITION_DRAWS_CUT = 0,
    GOSS_TRANSITION_DRAWS_MIX = 1,
    GOSS_TRANSITION_DRAWS_WIPE = 2,
    GOSS_TRANSITION_DRAWS_SLIDE = 3,
    GOSS_TRANSITION_DRAWS_ZOOM = 4,
    GOSS_TRANSITION_DRAWS_FLASH = 5
};

/* Any-thread. Adds a transition by name and recipe, so a host or a package
 * brings one without this header or any SDK changing. angle is turns of a full
 * circle, reach is how far a zoom pushes, color_rgb is what a flash throws and
 * may be NULL for white. A name already registered is refused. */
goss_status goss_edit_transition_register(const uint8_t *name, size_t name_len, const uint8_t *otio_type, size_t otio_type_len, uint32_t overlaps, uint32_t behaviour, float angle, float reach, const float *color_rgb, uint32_t *out_id);

/* Any-thread. What a transition draws at one point and one instant, so a host
 * drawing its own frames joins two shots the way the engine would. */
goss_status goss_edit_transition_sample(uint32_t id, float u, float v, float progress, goss_transition_sample *out_sample);

/* GOSS_BLEND_* : the separable blend modes of W3C Compositing and Blending
 * Level 1, in the order the profile lists them. */
enum {
    GOSS_BLEND_NORMAL = 0,
    GOSS_BLEND_MULTIPLY = 1,
    GOSS_BLEND_SCREEN = 2,
    GOSS_BLEND_OVERLAY = 3,
    GOSS_BLEND_DARKEN = 4,
    GOSS_BLEND_LIGHTEN = 5,
    GOSS_BLEND_COLOR_DODGE = 6,
    GOSS_BLEND_COLOR_BURN = 7,
    GOSS_BLEND_HARD_LIGHT = 8,
    GOSS_BLEND_SOFT_LIGHT = 9,
    GOSS_BLEND_DIFFERENCE = 10,
    GOSS_BLEND_EXCLUSION = 11,
    GOSS_BLEND_HUE = 12,
    GOSS_BLEND_SATURATION = 13,
    GOSS_BLEND_COLOR = 14,
    GOSS_BLEND_LUMINOSITY = 15
};

/* One child of a project's track, as a caller reads it back. kind is 0 for a
 * clip, 1 for a gap, 2 for a transition; a transition's offsets are carried in
 * the source range fields. */
typedef struct goss_project_clip {
    uint8_t name[64];
    uint32_t name_len;
    uint32_t kind;
    int64_t source_start_value;
    int64_t source_end_value;
    int64_t source_rate;
    uint8_t media[128];
    uint32_t media_len;
    uint32_t media_present;
} goss_project_clip;

/* Any-thread. Opens an empty project: the canonical editable object, tracks of
 * clips on one clock with everything a cut carries beside them. */
goss_status goss_project_open(goss_engine *engine, uint32_t *out_project);

/* Any-thread. Closes a project and frees everything it held. */
void goss_project_close(goss_engine *engine, uint32_t project);

/* Any-thread. Opens a project from the plan an automatic edit built, so a
 * drawn reel becomes something a person can open and move. */
goss_status goss_project_from_autocut(goss_engine *engine, uint32_t autocut, const uint8_t *source_prefix, size_t prefix_len, uint32_t *out_project);

/* Any-thread. Opens a project from an interchange document. Anything the
 * subset cannot carry is counted rather than dropped in silence. */
goss_status goss_project_from_otio(goss_engine *engine, const uint8_t *json, size_t json_len, uint32_t *out_project, uint32_t *out_losses);

/* Any-thread. Writes the project as an interchange document. Always reports the
 * full length, so a caller sizes its buffer by asking with a NULL out. */
goss_status goss_project_to_otio(goss_engine *engine, uint32_t project, uint8_t *out, size_t capacity, size_t *out_len, uint32_t *out_losses);

/* Any-thread. The template a project was drawn by: the id it carries and the
 * digest of the template as it stood then. Compare that digest with
 * goss_engine_template_digest to learn whether the template has moved under a
 * project that is open. GOSS_NOT_FOUND when no template drew it. */
goss_status goss_project_template_pin(goss_engine *engine, uint32_t project, uint8_t *out_id, size_t capacity, size_t *out_len, uint64_t *out_digest);

/* One resource a project resolved: what kind, what it was called, and the
 * digest it had at the time. kind is 0 a template, 1 a package, 2 an asset. */
typedef struct goss_project_resource {
    uint32_t kind;
    uint32_t name_len;
    uint64_t digest;
    uint8_t name[128];
} goss_project_resource;

/* Any-thread. Pins a resource a project resolved, with the digest it had then.
 * Pinning the same name twice updates it rather than recording it twice. */
goss_status goss_project_pin_resource(goss_engine *engine, uint32_t project, uint32_t kind, const uint8_t *name, size_t name_len, uint64_t digest);

/* Any-thread. How many resources the project pinned. */
goss_status goss_project_resource_count(goss_engine *engine, uint32_t project, uint32_t *out_count);

/* Any-thread. One pinned resource, so a caller compares what a project was
 * built from with what a registry holds now. */
goss_status goss_project_resource_at(goss_engine *engine, uint32_t project, uint32_t index, goss_project_resource *out_resource);

/* Any-thread. Adds a track: 0 for pictures, 1 for sound. */
goss_status goss_project_add_track(goss_engine *engine, uint32_t project, uint32_t kind, const uint8_t *name, size_t name_len, uint32_t *out_track);

/* Any-thread. Adds a clip at index, or at the end when index is the child
 * count. The media name is what a host resolves to real bytes. */
goss_status goss_project_add_clip(goss_engine *engine, uint32_t project, uint32_t track, uint32_t index, const uint8_t *name, size_t name_len, const uint8_t *media, size_t media_len, int64_t source_start, int64_t source_end, int64_t source_rate);

/* Any-thread. Puts a transition before the clip at index, by registry id. An
 * index with no clip before it is refused: a transition joins two shots. */
goss_status goss_project_set_transition(goss_engine *engine, uint32_t project, uint32_t track, uint32_t index, uint32_t transition, int64_t in_value, int64_t out_value, int64_t rate);

/* Any-thread. Removes one child of a track. */
goss_status goss_project_remove_child(goss_engine *engine, uint32_t project, uint32_t track, uint32_t index);

/* Any-thread. Moves one child of a track to another position in that track. */
goss_status goss_project_move_child(goss_engine *engine, uint32_t project, uint32_t track, uint32_t from_index, uint32_t to_index);

/* Any-thread. How many tracks the project holds. */
goss_status goss_project_track_count(goss_engine *engine, uint32_t project, uint32_t *out_count);

/* Any-thread. What one track carries: 0 pictures, 1 sound, and how many
 * children it holds. */
goss_status goss_project_track_at(goss_engine *engine, uint32_t project, uint32_t track, uint32_t *out_kind, uint32_t *out_children);

/* Any-thread. What a track carries: 0 video, 1 audio, 2 text, 3 graphics, 4
 * effects. The interchange edition has kinds only for video and audio, so the
 * rest ride a video track with the role written in its metadata. */
goss_status goss_project_track_role(goss_engine *engine, uint32_t project, uint32_t track, uint32_t *out_role);

/* Any-thread. Adds a text item to a text track, carrying the words to draw,
 * and hangs an effect on the clip at an index with the time scalar a linear
 * retime reads. An effect on anything but a clip is refused. */
goss_status goss_project_add_text(goss_engine *engine, uint32_t project, uint32_t track, uint32_t index, const uint8_t *text, size_t text_len, int64_t start, int64_t end, int64_t rate);
goss_status goss_project_add_effect(goss_engine *engine, uint32_t project, uint32_t track, uint32_t index, const uint8_t *effect_name, size_t effect_len, double time_scalar);

/* What this build of the project API can do, read from its own limits. */
typedef struct goss_project_capabilities {
  uint32_t track_roles;
  uint32_t max_tracks;
  uint32_t max_children_per_track;
  uint32_t transitions;
  uint32_t imported_transitions;
  uint32_t interchange_major;
  uint32_t interchange_minor;
  uint32_t interchange_patch;
} goss_project_capabilities;

/* Any-thread. What this build can do, so a host asks rather than assumes. */
goss_status goss_project_read_capabilities(goss_engine *engine, goss_project_capabilities *out_capabilities);

/* Any-thread. One child of a track, by index. */
goss_status goss_project_clip_at(goss_engine *engine, uint32_t project, uint32_t track, uint32_t index, goss_project_clip *out_clip);

/* The item number that means the chosen music rather than a piece of media. */
#define GOSS_AUTOCUT_MUSIC_ITEM 0xFFFFFFFFu

/* GOSS_AUDIO_PART_* : which part of a sound to keep. Harmonic is what holds a
 * pitch, percussive what does not. */
enum {
    GOSS_AUDIO_PART_OFF = 0,
    GOSS_AUDIO_PART_HARMONIC = 1,
    GOSS_AUDIO_PART_PERCUSSIVE = 2
};

/* Any-thread. Keeps one part of a sound at a strength, interleaved in and out.
 * A caller filters audio with this before placing it in a bed. */
goss_status goss_audio_keep_part(uint32_t part, float strength, uint32_t channels, const float *samples, uint32_t frames, float *out_samples);

/* Any-thread. Opens an audio bed for a reel at a rate and a channel count. The
 * bed holds what is fed to it until it is mixed or closed. */
goss_status goss_engine_autocut_audio_open(goss_engine *engine, uint32_t autocut, uint32_t sample_rate, uint32_t channels, uint32_t *out_bed);

/* Any-thread. Closes an audio bed and frees what it held. */
void goss_engine_autocut_audio_close(goss_engine *engine, uint32_t bed);

/* Any-thread. Hands the bed one item's audio, interleaved at the bed's own rate
 * and channel count. GOSS_AUTOCUT_MUSIC_ITEM is the chosen track, which ducks
 * under whatever the clips are saying. */
goss_status goss_engine_autocut_audio_add(goss_engine *engine, uint32_t bed, uint32_t item, const float *samples, uint32_t frames);

/* Any-thread. Mixes the bed: every cut's audio where the plan puts it and at
 * the gain the plan gave it, the music under it, and the programme loudness of
 * the result in LUFS. Always reports the full length in frames. */
goss_status goss_engine_autocut_audio_mix(goss_engine *engine, uint32_t bed, float *out, size_t capacity_frames, size_t *out_frames, double *out_lufs);

/* Any-thread. The buses a bed mixes through and where each item's audio goes:
 * a bus has its own level and may feed another, an item feeds a bus and may
 * send to a second at a level, and the music takes a route of its own. A bus
 * of -1 is the mix itself, and a bus feeding one already carried goes to the
 * mix rather than round a circle. */
goss_status goss_engine_autocut_audio_add_bus(goss_engine *engine, uint32_t bed, const uint8_t *name, size_t name_len, float gain, int32_t output_bus, uint32_t *out_bus);
goss_status goss_engine_autocut_audio_route(goss_engine *engine, uint32_t bed, uint32_t item, int32_t output_bus, int32_t send_bus, float send_gain);
goss_status goss_engine_autocut_audio_route_music(goss_engine *engine, uint32_t bed, int32_t output_bus);

/* GOSS_MUX_TRACK_* : which kind of track a muxer is told about. */
enum {
    GOSS_MUX_TRACK_VIDEO = 0,
    GOSS_MUX_TRACK_AUDIO = 1
};

/* Any-thread. Opens a muxer, which holds the samples fed to it until the file
 * is finished or the muxer is closed. */
goss_status goss_muxer_open(goss_engine *engine, uint32_t *out_muxer);

/* Any-thread. Closes a muxer and frees what it held. Closing without finishing
 * cancels an export: no file, and no partial file. */
void goss_muxer_close(goss_engine *engine, uint32_t muxer);

/* Any-thread. Declares a track. codec and config_kind are four-character codes
 * ("avc1", "avcC", "Opus", "dOps"), and config is the decoder configuration
 * written into the sample entry verbatim. */
goss_status goss_muxer_add_track(goss_engine *engine, uint32_t muxer, uint32_t kind, uint32_t timescale, const uint8_t *codec, const uint8_t *config_kind, const uint8_t *config, size_t config_len, uint32_t width, uint32_t height, uint32_t channels, uint32_t sample_rate, uint32_t *out_track);

/* Any-thread. Adds one encoded sample. The bytes are copied, so an encoder may
 * reuse its buffer at once. duration and composition_offset are in the track's
 * own timescale; the offset is composition time minus decode time, which a
 * codec that reorders frames reports and which is zero otherwise. */
goss_status goss_muxer_add_sample(goss_engine *engine, uint32_t muxer, uint32_t track, const uint8_t *bytes, size_t len, uint32_t duration, uint32_t sync, int32_t composition_offset);

/* Any-thread. Writes the file. Always reports the full length, so a caller
 * sizes its buffer by asking with a NULL out first. */
goss_status goss_muxer_finish(goss_engine *engine, uint32_t muxer, uint8_t *out, size_t capacity, size_t *out_len);

/* What an export covers: how many frames at the asked cadence, how many audio
 * samples beside them, and the reel's own length as a value over a rate. */
typedef struct goss_export_walk {
    int64_t frames;
    int64_t samples;
    int64_t duration_value;
    int64_t duration_rate;
    int64_t rate_numerator;
    int64_t rate_denominator;
} goss_export_walk;

/* Any-thread. Plans an export at an exact cadence: a rate is a numerator over
 * a denominator, so 30000/1001 is itself rather than 29.97 and a frame index
 * maps to an instant with no drift however long the reel runs. */
goss_status goss_engine_autocut_export_walk(goss_engine *engine, uint32_t autocut, int64_t rate_numerator, int64_t rate_denominator, int64_t sample_rate, goss_export_walk *out_walk);

/* What one step of the scheduler did: how many media it opened and closed, how
 * many the budget could not hold, and how many it holds now. */
typedef struct goss_reel_step {
  uint32_t opened;
  uint32_t closed;
  uint32_t starved;
  uint32_t resident;
} goss_reel_step;

/* Any-thread. Binds one item of a reel to the media it decodes from, says how
 * many media may stay open and how far ahead to read, runs the scheduler at an
 * instant, and decodes one frame from what the scheduler holds open. An item
 * nothing holds open is refused rather than opened behind the budget's back. */
goss_status goss_engine_autocut_bind_media(goss_engine *engine, uint32_t autocut, uint32_t item, const uint8_t *path, size_t path_len);
goss_status goss_engine_autocut_set_decoder_budget(goss_engine *engine, uint32_t autocut, uint32_t capacity, int64_t prefetch_us);
goss_status goss_engine_autocut_advance(goss_engine *engine, uint32_t autocut, int64_t when_us, goss_reel_step *out_step);
goss_status goss_engine_autocut_frame_bgra(goss_engine *engine, uint32_t autocut, uint32_t item, int64_t when_us, uint8_t *out_bgra, size_t capacity, uint32_t *out_width, uint32_t *out_height);

/* Any-thread. One side of the reel at an instant (0 outgoing, 1 incoming),
 * decoded from media the scheduler holds open and read where the cut's own
 * speed ramp puts it. The reel's frame, not a time a host worked out. */
goss_status goss_engine_autocut_reel_frame_bgra(goss_engine *engine, uint32_t autocut, int64_t when_us, uint32_t side, uint8_t *out_bgra, size_t capacity, uint32_t *out_width, uint32_t *out_height);

/* Any-thread. The reel the project describes: one frame at an instant, the
 * cadence walk of an export, and the media one item reads. These answer from
 * the project's own tracks rather than from a plan kept beside it. */
goss_status goss_project_frame_at(goss_engine *engine, uint32_t project, int64_t time_value, int64_t time_rate, goss_autocut_frame *out_frame);
goss_status goss_project_export_walk(goss_engine *engine, uint32_t project, int64_t rate_numerator, int64_t rate_denominator, int64_t sample_rate, goss_export_walk *out_walk);
goss_status goss_project_media_at(goss_engine *engine, uint32_t project, uint32_t item, uint8_t *out, size_t capacity, size_t *out_len);

/* Any-thread. The media a reel needs resident over a half-open time range,
 * which is what a host binds textures for. A long reel needs no more at once
 * than its overlapping cuts. Reports the count written; a range needing more
 * than capacity fills it and reports capacity. */
goss_status goss_engine_autocut_live_sources(goss_engine *engine, uint32_t autocut, int64_t from_value, int64_t to_value, int64_t time_rate, uint32_t *out_items, uint32_t capacity, uint32_t *out_count);

/* What a threshold comparison answers. A reading nothing measured abstains:
 * a raw score orders observations and says nothing about probability. */
enum {
    GOSS_DECISION_BELOW = 0,
    GOSS_DECISION_ABOVE = 1,
    GOSS_DECISION_ABSTAIN = 2
};

/* Any-thread. Compares one reading to a threshold, or abstains. calibration is
 * 1 where a measurement backs the number and 0 where it does not. The only
 * place in the engine where a score becomes a verdict. */
uint32_t goss_reading_decide(float score, uint32_t calibration, float threshold);

/* GOSS_TRANSFER_* : how a signal encodes light. Linear, the sRGB curve, the
 * BT.709 camera curve, BT.2100's perceptual quantiser, BT.2100's hybrid log
 * gamma. */
enum {
    GOSS_TRANSFER_LINEAR = 0,
    GOSS_TRANSFER_SRGB = 1,
    GOSS_TRANSFER_BT709 = 2,
    GOSS_TRANSFER_PQ = 3,
    GOSS_TRANSFER_HLG = 4
};

/* Any-thread. Converts a whole RGBA8 frame between colour spaces and transfer
 * functions. Alpha is carried untouched because alpha is coverage, not light.
 * A tone_map_peak above zero brings the highlights down on the way. */
goss_status goss_color_convert_frame(uint32_t from_space, uint32_t from_transfer, uint32_t to_space, uint32_t to_transfer, double tone_map_peak, uint32_t width, uint32_t height, const uint8_t *in_rgba, uint8_t *out_rgba);

/* Any-thread. Reads a subsampled chroma plane back at full resolution and
 * writes one at its subsampled size. Sampling is 0 full, 1 half the columns,
 * 2 half the columns and rows; siting is 0 on the first luma sample of a pair
 * and 1 between the two, which is where the standards disagree. */
goss_status goss_color_upsample_chroma(uint32_t width, uint32_t height, uint32_t sampling, uint32_t siting, const uint8_t *plane, uint8_t *out_plane);
goss_status goss_color_downsample_chroma(uint32_t width, uint32_t height, uint32_t sampling, const uint8_t *plane, uint8_t *out_plane);

/* Any-thread. Draws a frame the way it is meant to be seen, by the EXIF
 * arrangement a file carries (1 to 8). A quarter turn swaps the axes, and the
 * size it lands at is reported so a caller allocates for it. */
goss_status goss_color_orient_frame(uint32_t width, uint32_t height, uint32_t orientation, const uint8_t *in_rgba, uint8_t *out_rgba, uint32_t *out_width, uint32_t *out_height);

/* Any-thread. Converts one encoded RGB triple (three floats) between colour
 * spaces and transfer functions, through linear light and the primaries each
 * standard fixes. Spaces are 0 sRGB, 1 Display-P3, 2 Rec.2020, 3 ACES2065-1
 * and 4 ACEScg; a conversion between whites adapts rather than pretending the
 * two are the same. Transfers add 5 for the Academy's own ACEScct. */
goss_status goss_color_convert(uint32_t from_space, uint32_t from_transfer, uint32_t to_space, uint32_t to_transfer, const float *rgb, float *out_rgb);

/* Any-thread. Where a renderer must start to draw a frame correctly when the
 * effects in play depend on what came before: a time to start at and how many
 * frames to run before the one asked for. warmup_us is how far back the
 * longest temporal effect reaches; the window never crosses a cut. */
goss_status goss_engine_autocut_checkpoint(goss_engine *engine, uint32_t autocut, int64_t time_value, int64_t time_rate, int64_t warmup_us, int64_t frame_us, int64_t *out_start_us, uint32_t *out_warmup_frames);

/* Any-thread. Renders the reel's own frame at a time: each side read through
 * its cut's rectangle, wearing its cut's exposure and white balance, joined by
 * its transition. The caller passes the decoded media for the items
 * goss_engine_autocut_frame_at named, at the same frame size, as RGBA8. */
goss_status goss_engine_autocut_render_frame(goss_engine *engine, uint32_t autocut, int64_t time_value, int64_t time_rate, uint32_t width, uint32_t height, const uint8_t *from_rgba, const uint8_t *to_rgba, uint8_t *out_rgba);

/* Render-thread. Joins two defined sources at the head of the composite: the
 * frame draws as the transition says instead of as a layout, from the same
 * recipe goss_composite_join uses. The camera is not a side of a join. */
goss_status goss_session_set_join(goss_session *session, const uint8_t *from_source, size_t from_len, const uint8_t *to_source, size_t to_len, uint32_t transition, float progress);

/* Render-thread. Sets what each side of a join reads and wears: the rectangle
 * of its own source as x, y, w, h, its exposure in stops and its white
 * balance. These are a cut's own fields. Either rect may be NULL to leave it. */
goss_status goss_session_set_join_layers(goss_session *session, const float *from_rect, const float *to_rect, float from_exposure, float from_white_balance, float to_exposure, float to_white_balance);

/* Render-thread. Draws the join through one of the imported transitions, with
 * the knob its author declared. The id is one-based in import order; zero goes
 * back to the registry's own drawing, and knob may be NULL to leave it. */
goss_status goss_session_set_join_import(goss_session *session, uint32_t import_id, const float *knob);

/* Render-thread. Binds a defined source as the texture an imported transition
 * named for itself, the one texture beyond the two frames such a shader may
 * read. A zero length name unbinds it. */
goss_status goss_session_set_join_texture(goss_session *session, const uint8_t *name, size_t name_len);

/* Render-thread. Ends the join, so the composite goes back to its layout. */
void goss_session_clear_join(goss_session *session);

/* Any-thread. Composes one frame of a join on the CPU: the outgoing frame, the
 * incoming frame and the transition's own sampling, written as RGBA8 of
 * width * height * 4 bytes. Either source may be NULL, which is what the ends
 * of a join look like. This is the reference a GPU path is compared against. */
goss_status goss_composite_join(uint32_t transition, float progress, uint32_t width, uint32_t height, const uint8_t *from_rgba, const uint8_t *to_rgba, uint8_t *out_rgba);


/* Any-thread. Composites one source colour over one backdrop colour with a
 * blend mode. Colours are non-premultiplied RGBA in 0..1, four floats each. */
goss_status goss_composite_blend(uint32_t mode, const float *backdrop_rgba, const float *source_rgba, float *out_rgba);



/* Content analysis: what the engine can say a piece of content holds, as
 * observations with their own uncertainty, aggregated over time into whether
 * a category is present. The engine measures and names what measured it; what
 * any of it means, and what to do about it, is the consumer's. */
typedef enum goss_safety_modality {
    GOSS_SAFETY_VISUAL = 0,
    GOSS_SAFETY_AUDIO = 1,
    GOSS_SAFETY_TEXT = 2,
    GOSS_SAFETY_TEMPORAL = 3
} goss_safety_modality;

/* Whether a category says what the content holds, how it is framed, or
 * something about the recording itself. A consumer that ignores the
 * difference will treat a lecture about a thing as the thing. */
typedef enum goss_safety_sense {
    GOSS_SAFETY_FINDING = 0,
    GOSS_SAFETY_CONTEXT = 1,
    GOSS_SAFETY_QUALITY = 2
} goss_safety_sense;

/* How much a score means: raw orders observations and nothing more,
 * calibrated says the number is a probability a threshold may be compared
 * against. Claiming the second without the measurement is a lie. */
#define GOSS_SAFETY_RAW 0u
#define GOSS_SAFETY_CALIBRATED 1u

/* Whether a category is present now. */
#define GOSS_SAFETY_ABSENT 0u
#define GOSS_SAFETY_RISING 1u
#define GOSS_SAFETY_PRESENT 2u
#define GOSS_SAFETY_FALLING 3u

/* How a run settles. A reading at or above threshold counts toward a
 * category; enter readings hold it present and leave readings let it go,
 * higher on purpose. decay_over is how many readings an old one's weight
 * decays over in the mean a verdict reports. */
typedef struct goss_safety_config {
    float threshold;
    uint32_t enter;
    uint32_t leave;
    uint32_t decay_over;
} goss_safety_config;

/* One thing an analysis saw. The region is normalized and may be the whole
 * frame; the span is equal at both ends when it is one instant; model_digest
 * is the first eight bytes of the SHA-256 of whatever produced it. */
typedef struct goss_safety_observation {
    uint32_t category;
    float score;
    uint32_t calibration;
    float x;
    float y;
    float w;
    float h;
    int64_t start_us;
    int64_t end_us;
    uint64_t model_digest;
} goss_safety_observation;

/* What a run holds for one category. mixed_models is nonzero when two models
 * fed it, in which case model_digest is zero rather than naming one of them. */
typedef struct goss_safety_verdict {
    uint32_t category;
    uint32_t presence;
    uint32_t readings;
    uint32_t calibration;
    float mean;
    float peak;
    int64_t began_us;
    int64_t last_us;
    uint64_t model_digest;
    uint32_t mixed_models;
    uint32_t reserved;
} goss_safety_verdict;

/* How a classifier's outputs are read: direct when the net already emits
 * probabilities, logistic for independent logits, softmax for one
 * distribution. Reading a net the wrong way reports a number as a
 * measurement when it is not one. */
#define GOSS_SAFETY_MAP_DIRECT 0u
#define GOSS_SAFETY_MAP_LOGISTIC 1u
#define GOSS_SAFETY_MAP_SOFTMAX 2u

/* How many outputs of one classifier may be mapped to categories. */
#define GOSS_SAFETY_MAX_OUTPUTS 32u

/* What a host declares when it attaches a visual classifier. The weights are
 * the host's and so is the mapping: only whoever trained a net knows what its
 * outputs mean. category[i] is the taxonomy number output i reports, and zero
 * marks an output saying the content holds nothing, which is reported as no
 * observation rather than as a finding about an absence. */
typedef struct goss_safety_model {
    uint32_t input_size;
    uint32_t input_range;
    float input_mean[3];
    float input_std[3];
    uint32_t bgr;
    uint32_t threads;
    uint32_t tensor;
    uint32_t index;
    uint32_t outputs;
    uint32_t map;
    uint32_t calibration;
    uint32_t infer_every;
    float crop;
    uint32_t category[GOSS_SAFETY_MAX_OUTPUTS];
} goss_safety_model;

/* Which recommended classifier a binding is for. The weights stay the host's
 * to fetch and licence, which is what makes a recommendation not a dependency. */
#define GOSS_SAFETY_NET_EXPLICIT 0u
#define GOSS_SAFETY_NET_FIRE 1u
#define GOSS_SAFETY_NET_SYNTHETIC 2u
#define GOSS_SAFETY_NET_SELF_HARM 3u
/* The engine's own multi-label head, whose binding maps the eight categories
 * that found anything on pictures held back from its training and leaves the
 * four that found nothing unmapped. */
#define GOSS_SAFETY_NET_OWN 4u

/* The binding for one of the classifiers this engine recommends, each being
 * the preparation and the label mapping that model's own config declares, so a
 * host wires a net by asking rather than copying numbers from a document that
 * goes stale. goss_safety_recommended_count bounds the kind. */
goss_status goss_safety_recommended_binding(uint32_t kind, goss_safety_model *out_binding);
uint32_t goss_safety_recommended_count(void);

/* The binding for the explicit-imagery classifier this engine recommends: a
 * vision transformer over a square crop under a symmetric range, whose five
 * labels map to the drawn, explicit and suggestive categories with the two
 * non-sexual ones declared absences. The weights are the host's to fetch and
 * licence; this is the preparation and the mapping they need. */
goss_status goss_safety_explicit_binding(goss_safety_model *out_binding);

/* One mapped output of a sound-event net: which index of its output vector
 * carries the class, and which category that class means. A zero category
 * marks an index a host wants ignored. */
typedef struct goss_safety_audio_mapping {
    uint32_t index;
    uint32_t category;
} goss_safety_audio_mapping;

/* What a host declares when it attaches a sound-event net. The shape differs
 * from the visual binding on purpose: such a net publishes hundreds of classes
 * and a host wants a handful scattered across them, so a mapping names an
 * output index per category rather than a contiguous run. */
typedef struct goss_safety_audio_model {
    uint32_t threads;
    uint32_t tensor;
    uint32_t mapped;
    uint32_t map;
    uint32_t calibration;
    uint32_t reserved;
    goss_safety_audio_mapping entries[32];
} goss_safety_audio_model;

/* What a host declares when it attaches a clip classifier. The mapping is the
 * sound-event one, because a video net publishes classes the same scattered
 * way; frames is the clip it reads at once and crop the share of the frame it
 * sees. */
typedef struct goss_safety_activity_model {
    uint32_t threads;
    uint32_t frames;
    uint32_t mapped;
    uint32_t map;
    uint32_t calibration;
    uint32_t infer_every;
    uint32_t input_range;
    uint32_t bgr;
    float crop;
    float input_mean[3];
    float input_std[3];
    goss_safety_audio_mapping entries[32];
} goss_safety_activity_model;

/* Attaches a clip classifier: a net that reads a run of frames rather than
 * one, so an activity that only exists over time has something to be read
 * from. Needs the classify and load_model verbs. */
goss_status goss_session_safety_attach_activity(goss_session *session, const uint8_t *model_bytes, size_t model_len, const goss_safety_activity_model *binding);

/* How much of the clip the net has seen, so a host knows whether a reading is
 * yet possible: a clip classifier says nothing until its window fills. */
goss_status goss_session_safety_clip_filled(goss_session *session, uint32_t *out_frames, uint32_t *out_wanted);

/* Attaches a sound-event net to the open run and declares which of its outputs
 * mean which categories. Needs the classify and load_model verbs. */
goss_status goss_session_safety_attach_audio(goss_session *session, const uint8_t *model_bytes, size_t model_len, const goss_safety_audio_model *binding);

/* Feeds one window of mono audio to that net and steps the run with what it
 * answered. Sound arrives on its own clock, so a window is submitted rather
 * than taken from the camera path. */
goss_status goss_session_safety_submit_audio(goss_session *session, const float *samples, size_t frame_count, int64_t timestamp_us);

/* Attaches the prompted rail: an image tower and the embedded sentence table
 * its answers are compared against. A table for a different prompt set is
 * refused rather than scored against the wrong sentences, because a category
 * answered by a question nobody asked is not a reading. Every prompted score
 * is raw: what the answer means is what validation measures. */
goss_status goss_session_safety_attach_prompts(goss_session *session, const uint8_t *model_bytes, size_t model_len, const uint8_t *table_bytes, size_t table_len, const goss_safety_model *binding);

/* Which categories this build answers by prompt rather than by a trained net,
 * so a host can treat those readings accordingly. */
uint32_t goss_safety_prompted_count(void);
goss_status goss_safety_prompted_at(uint32_t index, uint8_t *out_name, size_t capacity, size_t *out_len);

/* The engine copies the model bytes every attach below takes, so a caller may
 * free its own copy as soon as the call returns. Worth knowing on a device:
 * during the call both copies exist, so the peak is twice the model. */

/* Attaches a visual classifier to the open run, replacing one already there
 * and starting the evidence again, because what an old net read says nothing
 * about what a new one would. Needs the classify and load_model verbs. A
 * binding naming an input nobody can prepare, an output nobody can read, or a
 * category this build does not know is refused whole. */
goss_status goss_session_safety_attach_model(goss_session *session, const uint8_t *model_bytes, size_t model_len, const goss_safety_model *binding);

/* The whole SHA-256 of the classifier the run is using, into 32 bytes, so a
 * record of what was reported names what produced it. */
goss_status goss_session_safety_model_digest(goss_session *session, uint8_t *out_digest);

/* What the attached classifier publishes: how many output tensors it has, and
 * how many values the one the binding names holds. A host wiring a binding
 * reads this rather than guessing which tensor and index its scores are at.
 * Either pointer may be null. */
goss_status goss_session_safety_outputs(goss_session *session, uint32_t *out_tensors, size_t *out_len);

/* How much of the frame moved last time it was read, as a count of tiles out
 * of the total, so a host can tell something moving in front of the camera
 * from the camera moving. Either pointer may be null. */
goss_status goss_session_safety_motion(goss_session *session, uint32_t *out_tiles, uint32_t *out_total);

/* What the cascade did not pay for: inferences skipped because the picture was
 * not worth reading, and because the scene had not changed since the answer
 * the run is still holding. A host reads the saving rather than trusting it.
 * Either pointer may be null. */
goss_status goss_session_safety_skipped(goss_session *session, uint32_t *out_unusable, uint32_t *out_unchanged);

/* How far the run has got: frames read, and times the attached classifier
 * answered. An empty verdict list means one of two different things, a net
 * that never ran or a net that ran and found nothing, and without this a host
 * cannot tell them apart. Either pointer may be null. */
goss_status goss_session_safety_progress(goss_session *session, uint32_t *out_frames, uint32_t *out_answers);

/* How a region is removed from a picture. A fill destroys the content, a
 * pixelate keeps the shape of what was there, and a blur keeps its colour and
 * motion. None of the three can be undone from the result. */
#define GOSS_REDACT_FILL 0u
#define GOSS_REDACT_PIXELATE 1u
#define GOSS_REDACT_BLUR 2u

/* One region to remove, normalized to the picture, with the treatment and how
 * much of it: the block side for a pixelate and the window for a blur, one to
 * a hundred, scaled to the region so the same number reads the same on a
 * thumbnail and on a frame. rgba is used by a fill. */
typedef struct goss_safety_redaction {
    float x;
    float y;
    float w;
    float h;
    uint32_t style;
    uint32_t strength;
    uint8_t rgba[4];
} goss_safety_redaction;

/* Removes regions from an RGBA picture in place and answers how many it
 * removed. What should be hidden is never decided here: a caller names the
 * regions and the treatment. A region nobody can read is skipped rather than
 * widened, because an unreadable number must hide nothing, never everything. */
uint32_t goss_safety_redact(goss_engine *engine, uint8_t *pixels, uint32_t width, uint32_t height, uint32_t stride, const goss_safety_redaction *regions, uint32_t count);

/* One reference a host registered: a number that means something to the host
 * and nothing to the engine, and the picture's hash from
 * goss_safety_hash_picture. */
typedef struct goss_safety_reference {
    uint64_t hash;
    uint32_t id;
    uint32_t reserved;
} goss_safety_reference;

/* Whether a reading of this category may call itself calibrated, and the
 * measurement behind the answer: the share of annotated positives found at the
 * measured threshold, and the share of negatives called positive. Answers
 * again where nothing has been measured, which is every category today. A
 * binding claiming calibrated without a row is refused at attach. */
goss_status goss_safety_calibrated(uint32_t category, const uint8_t *language, size_t language_len, float *out_recall, float *out_false_positive);

/* Declares what a transcript must clear before the engine reads anything from
 * it: the recogniser's own confidence, and a comma-separated list of the
 * languages this deployment has measured itself against. A null or empty list
 * takes any tag, which is honest and is not the same as having measured one.
 * A floor of exactly one admits only a recogniser claiming certainty. */
goss_status goss_session_safety_require_transcript(goss_session *session, float floor, const uint8_t *languages, size_t languages_len);

/* Feeds what a recogniser heard, how sure it was and which language it was.
 * Below the floor nothing is read, because acting on a misheard sentence is
 * worse than not hearing it, and what is read carries the confidence in its
 * score. Answers again for a refusal, so it is not read as silence. */
goss_status goss_session_safety_submit_transcript(goss_session *session, const uint8_t *said, size_t len, float confidence, const uint8_t *language, size_t language_len, int64_t timestamp_us);

/* Feeds a translated transcript: the translation, how sure the recogniser was,
 * how sure the translator was, and the language it was translated into. The
 * two guesses compound, so the confidence acted on is their product: two
 * nine-tenths steps make an eight-tenths sentence, and a floor of nine tenths
 * turns that away, which is the point. */
goss_status goss_session_safety_submit_translation(goss_session *session, const uint8_t *translated, size_t translated_len, float heard_confidence, float translation_confidence, const uint8_t *into_language, size_t into_language_len, int64_t timestamp_us);

/* The confidence to act on for a chain of two guesses, so a host reads the
 * product rather than multiplying it itself and perhaps not. */
goss_status goss_safety_compound_confidence(float heard, float translation, float *out_confidence);

/* Reads text with no camera and feeds the run what a pattern can honestly say
 * about it: the shape of a scam, a way to reach a person, something that looks
 * like a secret. The text is normalised first, because obfuscated text is how
 * a filter is walked past, and every reading is raw. Needs the classify verb. */
goss_status goss_session_safety_submit_text(goss_session *session, const uint8_t *text, size_t len, int64_t timestamp_us);

/* The normalised form of a text, for a host feeding its own classifier the
 * same sentence the engine would read. Writes up to capacity. */
goss_status goss_safety_normalise_text(const uint8_t *text, size_t len, uint8_t *out, size_t capacity, size_t *out_len);

/* A similarity hash of a text, for matching a copy against references a host
 * holds. Answers again for a text with almost no words in it, which would hash
 * like every other. It finds a copy and a lightly edited copy, never a
 * paraphrase, and nothing here claims otherwise. */
goss_status goss_safety_hash_text(const uint8_t *text, size_t len, uint64_t *out_hash);

/* A hash of one window of mono audio, by the shape of its spectrum rather than
 * its volume, so a re-encode still matches. One window is not a match: a host
 * enrols a track as a run of these and matches the run. Answers again for
 * silence. goss_safety_audio_window is how many samples one window needs. */
goss_status goss_safety_hash_audio(const float *samples, size_t frame_count, uint64_t *out_hash);
uint32_t goss_safety_audio_window(void);

/* The perceptual hash of one picture's luma plane, for a host enrolling its own
 * references with the same function the engine matches with. Any thread, no
 * session. Answers again when the picture carries too little structure to tell
 * from any other blank one, because a hash nobody should compare is worse than
 * none. */
goss_status goss_safety_hash_picture(const uint8_t *luma, uint32_t width, uint32_t height, uint32_t stride, uint64_t *out_hash);

/* Where a site reference was taken and how far a later frame may stray and
 * still be read against it. A radius or tolerance of zero declares no limit on
 * that axis. Layout: 32 bytes, static-asserted below. */
typedef struct goss_site_place {
    double lat;
    double lon;
    float radius_m;
    float bearing_deg;
    float bearing_tolerance_deg;
    uint32_t reserved; /* zero */
} goss_site_place;

/* Why a site comparison was refused. Two pictures of the same coordinates
 * facing different ways are a different view, not a change. */
typedef enum goss_site_refusal {
    GOSS_SITE_ACCEPTED = 0,
    GOSS_SITE_NOT_THIS_PLACE = 1,
    GOSS_SITE_NOT_THIS_BEARING = 2,
    GOSS_SITE_DIFFERENT_VIEW = 3,
    GOSS_SITE_UNREADABLE = 4,
} goss_site_refusal;

/* What changed at a site since its reference was taken. `comparable` is zero
 * when the frame was refused and the readings are then unset, because a zero
 * difference and a refused comparison are not the same answer; `refusal` says
 * which. The worst rectangle is normalised. Layout: 48 bytes. */
typedef struct goss_site_change {
    int64_t elapsed_us;
    float amount;
    float worst_amount;
    float resemblance;
    uint32_t changed_tiles;
    uint32_t comparable;
    uint32_t refusal; /* goss_site_refusal */
    float worst_x;
    float worst_y;
    float worst_w;
    float worst_h;
} goss_site_change;

/* How many bytes a stored site reference takes, so a caller sizes its buffer
 * from the engine rather than from a number typed into its own source. */
uint32_t goss_site_reference_bytes(void);

/* Any-thread. Stores this frame as the reference for a place: the sampled grid,
 * the perceptual hash, and where and when it was taken, as bytes the host keeps
 * so a comparison spans sessions and devices. GOSS_AGAIN with the size when the
 * buffer is short; GOSS_UNSUPPORTED for a frame with too little structure to
 * hash, since a blank reference would later read as matching anything. */
goss_status goss_site_capture(const goss_site_place *place, const uint8_t *luma, uint32_t width, uint32_t height, uint32_t stride, int64_t captured_us, uint8_t *out, size_t capacity, size_t *out_len);

/* Any-thread. Reads this frame against a stored reference of the same site. A
 * reference this engine did not write is refused rather than read as a picture. */
goss_status goss_site_compare(const uint8_t *reference, size_t reference_len, const goss_site_place *place, const uint8_t *luma, uint32_t width, uint32_t height, uint32_t stride, int64_t now_us, goss_site_change *out_change);

/* How many references one run may hold, read rather than assumed. */
uint32_t goss_safety_max_references(void);

/* Replaces the run's whole reference set and the similarity a resemblance must
 * reach. An empty set turns matching off. The engine reports that a picture
 * resembles a reference and how closely; what that means for a right to
 * publish is the host's, and the engine never says. Needs the classify verb. */
goss_status goss_session_safety_references(goss_session *session, const goss_safety_reference *references, uint32_t count, float threshold);

/* Starts a run, replacing one in progress. Needs the classify verb. */
goss_status goss_session_safety_begin(goss_session *session, const goss_safety_config *config);

/* Feeds one analysis in. An observation naming a category this build does not
 * know, or scoring outside zero to one, is dropped rather than guessed at.
 * Every category already followed and not named here is advanced as a reading
 * below the threshold, because an absence is evidence too. */
goss_status goss_session_safety_submit(goss_session *session, const goss_safety_observation *observations, uint32_t count);

/* What the run holds now, one entry per category it has seen. Writes up to
 * capacity and reports how many there are, so size a buffer and ask again. */
goss_status goss_session_safety_verdicts(goss_session *session, goss_safety_verdict *out, uint32_t capacity, uint32_t *out_count);

/* Ends the run and frees what it held. */
goss_status goss_session_safety_end(goss_session *session);

/* The categories this build can report, walked by index rather than pinned to
 * a list that goes stale. The name is the dotted one a host configures by. */
uint32_t goss_safety_category_count(void);
goss_status goss_safety_category_at(uint32_t index, uint32_t *out_id, uint32_t *out_modality, uint32_t *out_sense, uint8_t *out_name, size_t capacity, size_t *out_len);

/* The taxonomy version a record declares, so a consumer reading an older one
 * knows which numbers it may trust. */
uint32_t goss_safety_taxonomy_version(void);

/* Age assurance: a run over the session's tracked face that gates on picture
 * quality, asks the person for movements a replayed picture cannot make,
 * estimates age through a model, and answers pass, inconclusive or fail per
 * age threshold with the model's error honoured. Nothing about the face is
 * kept past the run; a host reads numbers out and ends it. */
typedef enum goss_assurance_outcome {
    GOSS_ASSURANCE_INCONCLUSIVE = 0,
    GOSS_ASSURANCE_PASS = 1,
    GOSS_ASSURANCE_FAIL = 2
} goss_assurance_outcome;

typedef enum goss_assurance_challenge {
    GOSS_ASSURANCE_CHALLENGE_NONE = 0,
    GOSS_ASSURANCE_CHALLENGE_BLINK = 1,
    GOSS_ASSURANCE_CHALLENGE_TURN_LEFT = 2,
    GOSS_ASSURANCE_CHALLENGE_TURN_RIGHT = 3,
    GOSS_ASSURANCE_CHALLENGE_SMILE = 4,
    GOSS_ASSURANCE_CHALLENGE_NOD = 5
} goss_assurance_challenge;

typedef enum goss_assurance_phase {
    GOSS_ASSURANCE_PHASE_IDLE = 0,
    GOSS_ASSURANCE_PHASE_QUALITY = 1,
    GOSS_ASSURANCE_PHASE_CHALLENGE = 2,
    GOSS_ASSURANCE_PHASE_ESTIMATING = 3,
    GOSS_ASSURANCE_PHASE_DONE = 4
} goss_assurance_phase;

/* Why liveness settled the way it did. */
typedef enum goss_assurance_reason {
    GOSS_ASSURANCE_REASON_NONE = 0,
    GOSS_ASSURANCE_REASON_CHALLENGES_MET = 1,
    GOSS_ASSURANCE_REASON_STILL_PICTURE = 2,
    GOSS_ASSURANCE_REASON_TIMED_OUT = 3,
    GOSS_ASSURANCE_REASON_SPOOF_SCORE = 4,
    GOSS_ASSURANCE_REASON_FACE_LOST = 5,
    GOSS_ASSURANCE_REASON_NOT_ASKED = 6
} goss_assurance_reason;

/* Quality flags of the last frame, OR-ed into goss_assurance_state.quality. */
#define GOSS_ASSURANCE_QUALITY_NO_FACE 1u
#define GOSS_ASSURANCE_QUALITY_MANY_FACES 2u
#define GOSS_ASSURANCE_QUALITY_TOO_SMALL 4u
#define GOSS_ASSURANCE_QUALITY_TOO_BLURRY 8u
#define GOSS_ASSURANCE_QUALITY_TOO_DARK 16u
#define GOSS_ASSURANCE_QUALITY_TOO_BRIGHT 32u
#define GOSS_ASSURANCE_QUALITY_TURNED_AWAY 64u

/* Which model goss_session_assurance_attach_model attaches. */
#define GOSS_ASSURANCE_MODEL_AGE 0u
#define GOSS_ASSURANCE_MODEL_LIVENESS 1u

/* How a run is configured: thresholds in years, challenges asked for in order,
 * margin_years either side of the estimate an outcome must clear (zero takes
 * the model's own error), window estimates for the median, a frame budget per
 * challenge, how long a motionless face is tolerated, and the spoof floor. */
typedef struct goss_assurance_config {
    float thresholds[4];
    uint32_t threshold_count;
    uint32_t challenges[4];
    uint32_t challenge_count;
    float margin_years;
    uint32_t window;
    float min_face_fraction;
    float min_sharpness;
    uint32_t challenge_frames;
    uint32_t still_frames;
    float spoof_floor;
    /* Tracked frames between the ones the models read; zero takes four. */
    uint32_t infer_every;
    /* Nonzero requires a passive model's readings: liveness cannot pass on
     * challenges alone, and too few readings leave the run inconclusive. */
    uint32_t require_passive;
    /* The fewest passive readings and age estimates a decision may rest on. */
    uint32_t min_live_scores;
    uint32_t min_estimates;
    /* The whole run's frame budget, zero for none. */
    uint32_t max_frames;
    /* How sure a banded estimate must be before it decides a threshold. */
    float confidence;
    /* How far the face may move between frames, as a fraction of its own side. */
    float subject_jump;
} goss_assurance_config;

/* How an attached model's output is read: count entries from index of tensor,
 * map 0 as they are, 1 through a logistic, 2 as a softmax; an age model with
 * mode 1 is the expectation over bin_centre, else entry pick times scale plus
 * offset. The face region is sampled like an ml.infer input (range, bgr, mean, std). */
typedef struct goss_assurance_model {
    int32_t tensor;
    int32_t index;
    int32_t count;
    int32_t pick;
    int32_t map;
    int32_t mode;
    float scale;
    float offset;
    float error_years;
    float bin_centre[16];
    uint32_t input_range;
    uint32_t bgr;
    int32_t threads;
    float input_mean[3];
    float input_std[3];
    /* The face box is grown by this before sampling; zero takes the run's own crop. */
    float crop_scale;
} goss_assurance_model;

/* Where a run stands: its phase, the challenge to prompt for now, the quality
 * flags of the last frame and how far the estimate has come. */
typedef struct goss_assurance_state {
    uint32_t phase;
    uint32_t challenge;
    uint32_t challenge_index;
    uint32_t quality;
    uint32_t frames;
    uint32_t face_frames;
    uint32_t estimate_count;
    uint32_t liveness;
    uint32_t reason;
} goss_assurance_state;

/* What a run concluded: an outcome per threshold, the estimate and the margin
 * it was judged under, liveness with its reason, and digests of the models
 * that produced it. No picture, no landmark, no embedding. */
typedef struct goss_assurance_result {
    uint32_t outcomes[4];
    float thresholds[4];
    uint32_t threshold_count;
    uint32_t has_estimate;
    float estimate_years;
    float margin_years;
    uint32_t liveness;
    uint32_t reason;
    uint32_t quality;
    uint32_t frames;
    uint32_t face_frames;
    uint32_t estimate_count;
    /* The first eight bytes of each model's SHA-256; the whole of it comes
     * from goss_session_assurance_model_digest. */
    uint64_t age_model_digest;
    uint64_t live_model_digest;
    /* How many passive scores landed, and how many read as a spoof. */
    uint32_t live_scores;
    uint32_t live_low;
    /* Nonzero once the run is over: a decision rests on a final result, never
     * on one read while the run was still gathering. */
    uint32_t final;
    /* How likely the person is at least each threshold's age, from a banded
     * model's own distribution; zero where the model reports no bands. */
    float probabilities[4];
} goss_assurance_result;

/* Starts a run on the session's tracked face, replacing one in progress. The
 * run is fed from every frame the session tracks (goss_session_track_frame)
 * or every face the host submits (goss_session_submit_faces). */
goss_status goss_session_assurance_begin(goss_session *session, const goss_assurance_config *config);

/* Attaches a model to the run: GOSS_ASSURANCE_MODEL_AGE estimates age from the
 * face region, GOSS_ASSURANCE_MODEL_LIVENESS scores it live or not. TFLite or
 * ONNX by its own bytes, loaded under a lens model's bounds. Needs load_model
 * in scope. */
goss_status goss_session_assurance_attach_model(goss_session *session, uint32_t kind, const uint8_t *model_bytes, size_t model_len, const goss_assurance_model *binding);

/* Where the run stands now, for the host to prompt the person from. */
goss_status goss_session_assurance_state(goss_session *session, goss_assurance_state *out_state);

/* What the run has concluded so far; final once the phase is done. */
goss_status goss_session_assurance_result(goss_session *session, goss_assurance_result *out_result);

/* Ends the run and frees everything it held, the models included. */
goss_status goss_session_assurance_end(goss_session *session);

/* The binding for the age model this engine pins, age_googlenet.onnx, so a
 * host attaches the shipped model without retyping how it is read. */
goss_status goss_assurance_age_binding(goss_assurance_model *out_binding);

/* The binding for the passive liveness model this engine pins, a MiniFASNet
 * anti-spoof net (minifasnet_v2.onnx): the live class of its softmax. */
goss_status goss_assurance_liveness_binding(goss_assurance_model *out_binding);

/* The whole SHA-256 of the model a run is using, kind GOSS_ASSURANCE_MODEL_AGE
 * or GOSS_ASSURANCE_MODEL_LIVENESS, so a record of a decision names what
 * produced it. out_digest takes 32 bytes. */
goss_status goss_session_assurance_model_digest(goss_session *session, uint32_t kind, uint8_t *out_digest);

/* The structs that cross this ABI and the size this build gives each, so a
 * caller built against an older header asks the library it loaded what it
 * expects rather than handing it a buffer the engine writes past. The index
 * runs below goss_abi_struct_count(); the name is the header's own spelling. */
uint32_t goss_abi_struct_count(void);
uint32_t goss_abi_struct_bytes(uint32_t index);
goss_status goss_abi_struct_name(uint32_t index, uint8_t *out, size_t capacity, size_t *out_len);

/* Graph thread. Stands the pet tracking worker up from two raw models: the
 * object detector that finds a cat or dog and the animal keypoint model that
 * reads its crop (the pinned pair fetch-models installs). Both byte ranges
 * are copied; the caller may release them on return. Builds without the
 * inference stack report GOSS_UNSUPPORTED. */
goss_status goss_session_enable_pet_tracking(goss_session *session, const uint8_t *detector_bytes, size_t detector_len, const uint8_t *landmarks_bytes, size_t landmarks_len, int32_t threads);
void goss_session_disable_pet_tracking(goss_session *session);

/* Graph thread. Reads the newest pet tracking result into caller memory;
 * GOSS_AGAIN until the worker has published its first result. */
goss_status goss_session_pet_result(goss_session *session, goss_pet_result *out_result);

/* Graph thread. Writes the tracked pet's named point (x, y in frame pixels,
 * z zero) into out_xyz. GOSS_ERROR_INVALID_ARGUMENT on an unknown joint;
 * GOSS_AGAIN with no tracked pet. */
goss_status goss_session_pet_joint(goss_session *session, uint32_t joint, float *out_xyz);

/* Any thread. The session's upscaler for frames smaller than the output
 * surface: GOSS_UPSCALE_BILINEAR (the default, the plain stretch every pass
 * already does) or GOSS_UPSCALE_SHARP, a 16-tap Catmull-Rom resample with a
 * contrast-adaptive sharpen of `sharpness` (0..1) as the chain's last stage.
 * A frame already at or above the output size is unaffected. */
#define GOSS_UPSCALE_BILINEAR 0u
#define GOSS_UPSCALE_SHARP 1u
goss_status goss_session_set_upscaler(goss_session *session, uint32_t mode, float sharpness);

/* One tracked object: a persistent id that holds while the object stays in
 * frame, its class in the detector's label list (person 0, cat 16, dog 17,
 * and the rest of the common-object set), its score, and its box as x, y,
 * width, height in frame pixels. Layout: 32 bytes. */
typedef struct goss_object {
    uint32_t id;
    uint32_t class_index;
    float score;
    float reserved;
    float box[4];
} goss_object;

/* One object tracking result: up to GOSS_OBJECT_MAX objects this frame, the
 * most confident first. A zero count means nothing in frame scored above the
 * threshold. Layout: 280 bytes, static-asserted below. */
#define GOSS_OBJECT_MAX 8u
typedef struct goss_object_result {
    uint64_t frame_serial;
    int64_t timestamp_us;
    uint32_t count;
    uint32_t reserved;
    goss_object objects[GOSS_OBJECT_MAX];
} goss_object_result;

/* Graph thread. Stands the object tracking worker up from the raw object
 * detector fetch-models installs (the same detector the pet tracker uses). The
 * bytes are copied; the caller may release them on return. Builds without the
 * inference stack report GOSS_UNSUPPORTED. */
goss_status goss_session_enable_object_tracking(goss_session *session, const uint8_t *model_bytes, size_t model_len, int32_t threads);
void goss_session_disable_object_tracking(goss_session *session);

/* Graph thread. Reads the newest object tracking result into caller memory;
 * GOSS_AGAIN until the worker has published its first result. */
goss_status goss_session_object_result(goss_session *session, goss_object_result *out_result);

/* The detector's label for a class index, as a NUL-terminated string in
 * engine memory that lives for the process; an empty string for an unused
 * index. */
const char *goss_object_class_name(uint32_t class_index);

/* Graph thread. Stands the clothing segmenter up from the raw model
 * fetch-models installs; while it runs the upper_body, lower_body and dress
 * mask channels fill for any lens that keys them. The bytes are copied; the
 * caller may release them on return. Builds without the inference stack
 * report GOSS_UNSUPPORTED. */
goss_status goss_session_enable_clothing_segmentation(goss_session *session, const uint8_t *model_bytes, size_t model_len, int32_t threads);
void goss_session_disable_clothing_segmentation(goss_session *session);

/* Graph thread. Submits the bodies tracked this frame for the multi-person
 * path, through the tracking filter. count past GOSS_BODY_MAX is clamped; zero
 * clears the path once the filter's hold has carried the last bodies through.
 * Bodies below the tracked presence or with no landmarks drop. */
goss_status goss_session_submit_bodies(goss_session *session, const goss_pose_result *bodies, uint32_t count);

/* Graph thread. Submits the hands tracked this frame from the host's own
 * tracker, through the tracking filter; they win over the worker while set.
 * Hands past GOSS_HAND_MAX or below the presence threshold drop; NULL clears
 * the path once the filter's hold has carried the last hands through. */
goss_status goss_session_submit_hands(goss_session *session, const goss_hand_result *hands);

/* Graph thread. Writes how many bodies the last goss_session_submit_bodies
 * kept, zero to GOSS_BODY_MAX. */
goss_status goss_session_body_count(goss_session *session, uint32_t *out_count);

/* Graph thread. Reads the index-th submitted body. Returns
 * GOSS_ERROR_INVALID_ARGUMENT once index reaches the body count, so a caller
 * loops zero to the count to visit every body. */
goss_status goss_session_body_result_at(goss_session *session, uint32_t index, goss_pose_result *out_result);

/* Graph thread. Submits one frame's depth map from the host AR backend
 * (ARKit scene depth, ARCore Depth API, WebXR depth-sensing): width*height
 * metres per pixel, row major, with the near and far metres that bound it.
 * A zero size clears it. Kept for depth occlusion against the content. */
goss_status goss_session_submit_depth(goss_session *session, const float *depth, uint32_t width, uint32_t height, float near, float far);

/* Graph thread. Submits the camera intrinsics an undistort.pass corrects for:
 * the focal lengths and principal point in pixels of the submitted frame, and
 * the radial distortion coefficients (k1, k2 read; further terms ignored). A
 * zero focal length or zero coefficient count clears them. */
goss_status goss_session_submit_camera_intrinsics(goss_session *session, float fx, float fy, float cx, float cy, const float *distortion, uint32_t distortion_len);

/* Feeds one device gravity sample (an orientation vector, any scale) with its
 * timestamp in microseconds. A rolling.pass reads the image-plane angular
 * velocity derived from consecutive samples to correct rolling-shutter skew; the
 * host submits one per frame from the IMU. A near-zero vector clears the stream. */
goss_status goss_session_submit_orientation(goss_session *session, float gravity_x, float gravity_y, float gravity_z, int64_t timestamp_us);

/* Feeds a host info value keyed by name, the rail an info sticker reads: a
 * text.2d node with a matching content_source shows the latest value each frame
 * (a time, a place, a sensor reading). A null or empty value clears the key.
 * Keys and values are copied, so the caller keeps ownership of its buffers. */
goss_status goss_session_set_info(goss_session *session, const uint8_t *key, size_t key_len, const uint8_t *value, size_t value_len);

/* Serializes the active lens's parameter state into out_buf (a count then the
 * values) with the byte length in out_len; GOSS_AGAIN with no lens. A connected
 * lens publishes this blob for the cloud to sync to peers; the deterministic tick
 * plus the applied state is the shared state. A NULL out_buf reports the size. */
goss_status goss_session_snapshot_lens_state(goss_session *session, uint8_t *out_buf, size_t out_cap, size_t *out_len);

/* Applies a peer's lens-state blob to the active lens: each value is clamped into
 * its parameter so two runtimes on the same lens converge. GOSS_AGAIN with no
 * lens. A short or over-long blob applies only the parameters it covers. */
goss_status goss_session_apply_lens_state(goss_session *session, const uint8_t *blob, size_t blob_len);

/* Writes a content-provenance manifest for the active lens into out_buf as JSON:
 * the producer, the lens id, whether the frame is model-generated (a diffusion node)
 * or edited (any lens node), and the operations that touched it. The host binds
 * this to a capture per C2PA. GOSS_AGAIN with no lens; a NULL out_buf sizes it. */
goss_status goss_session_capture_provenance(goss_session *session, uint8_t *out_buf, size_t out_cap, size_t *out_len);

/* Captures the current viewpoint (the last submitted world pose and depth) into a
 * guided scan: marks the yaw target it covers, back-projects the depth into
 * world-space gaussians, and fills out_guidance with the scan's coverage. The
 * reconstruction is deterministic. goss_session_reset_capture clears the scan. */
goss_status goss_session_capture_view(goss_session *session, goss_capture_guidance *out_guidance);
goss_status goss_session_reset_capture(goss_session *session);

/* Any thread. What the last drawn frame did with the active lens: the stages
 * ready to draw, the stages it has, and whether the beauty bridge ran. Zero
 * ready over a non-zero total is a lens the engine activated and is drawing
 * nothing of, which is what a host shows instead of an unchanged picture. */
goss_status goss_session_chain_report(goss_session *session, uint32_t *out_ready, uint32_t *out_total, uint32_t *out_beauty);

/* Graph thread. Copies the scan's reconstruction out as gaussians, fourteen
 * floats each: xyz, scale, a rotation quaternion, opacity and rgb. A NULL out
 * sizes it, so a caller asks for the count and then for the floats. This is what
 * a client writes into a moment file. */
goss_status goss_session_read_reconstruction(goss_session *session, float *out, uint32_t capacity, uint32_t *out_count);

/* Graph thread. Puts a reconstruction back, replacing whatever the scan held, so
 * a moment captured on one client opens on another. count is gaussians, not
 * floats. */
goss_status goss_session_write_reconstruction(goss_session *session, const float *gaussians, uint32_t count);

/* Graph thread. A named source's frame as a platform hardware buffer, the
 * zero-copy ingress the camera already had: without it a second camera or a
 * screen reaches the compositor only through a full RGBA copy. NV12 only; any
 * status but GOSS_OK means fall back to submit_source_frame_rgba_copy. */
goss_status goss_session_submit_source_hardware_buffer(goss_session *session, const uint8_t *name, size_t name_len, const goss_frame_desc *desc, void *hardware_buffer);

/* Graph thread. What the engine is doing now: the backend it actually brought
 * up, the bounded pools with their peaks and exhaustion counts, and the heap
 * traffic of the frame just drawn. */
/* Names the operators a model needs and this build does not implement, one per
   line. GOSS_AGAIN with out_len set means the buffer was too short. */
goss_status goss_ml_op_support(const uint8_t *model, size_t model_len, uint8_t *out, size_t capacity, size_t *out_len);

/* One thing the frame says: where it is, how sure the engine is, what found it,
   and which line and paragraph it belongs to. The string comes through
   goss_session_text_string, so a caller sizes once. */
typedef struct goss_text_entry {
    float quad[8];
    float confidence;
    uint32_t origin;
    uint32_t script;
    uint32_t direction;
    uint32_t track_id;
    uint32_t line;
    uint32_t paragraph;
    uint32_t text_len;
    int64_t first_seen_us;
    int64_t last_seen_us;
} goss_text_entry;

/* Turns on the text rail with a caller-supplied detector, and a recogniser and
   dictionary where the caller has them. A detector alone finds where the text
   is; the recogniser is what turns it into a string. */
goss_status goss_session_enable_text(goss_session *session, const uint8_t *detector, size_t detector_len, const uint8_t *recognizer, size_t recognizer_len, const uint8_t *dictionary, size_t dictionary_len, uint32_t detect_side);
goss_status goss_session_disable_text(goss_session *session);
goss_status goss_session_text_count(goss_session *session, uint32_t *out_count, uint64_t *out_refused);
goss_status goss_session_text_at(goss_session *session, uint32_t index, goss_text_entry *out_entry);
/* GOSS_AGAIN with out_len set means the buffer was too short. */
goss_status goss_session_text_string(goss_session *session, uint32_t index, uint8_t *out, size_t capacity, size_t *out_len);

/* The memory plane. Nothing is remembered until a host opens it, and the bound
   is the host's, so the memory it was promised is the memory it gets. */
goss_status goss_session_memory_open(goss_session *session, uint32_t dim, uint32_t max_entries);
goss_status goss_session_memory_close(goss_session *session);
/* The same id replaces rather than duplicating. */
goss_status goss_session_memory_remember(goss_session *session, uint64_t id, const float *embedding, uint32_t dim);
goss_status goss_session_memory_forget(goss_session *session, uint64_t id);
goss_status goss_session_memory_search(goss_session *session, const float *query, uint32_t dim, uint32_t k, uint64_t *out_ids, float *out_scores, uint32_t *out_count);
goss_status goss_session_memory_stats(goss_session *session, uint32_t *out_count, uint64_t *out_bytes);
/* GOSS_AGAIN with out_len set means the buffer was too short. */
goss_status goss_session_memory_save(goss_session *session, uint8_t *out, size_t capacity, size_t *out_len);
goss_status goss_session_memory_load(goss_session *session, const uint8_t *bytes, size_t len);

/* The verbs a scope carries, one bit each. Reading is covered by the snapshot
 * sections; these are the things that change something or reach a resource.
 * Appended to, never reordered, so a stored mask keeps its meaning. */
typedef enum goss_verb {
    GOSS_VERB_ANNOTATE = 0,         /* draw back into the frame */
    GOSS_VERB_EGRESS = 1,           /* a frame out of the engine */
    GOSS_VERB_RECORD = 2,
    GOSS_VERB_REMEMBER = 3,         /* write the memory plane */
    GOSS_VERB_SEARCH_MEMORY = 4,
    GOSS_VERB_OPEN_CLIP = 5,
    GOSS_VERB_CAPTURE_SCREEN = 6,
    GOSS_VERB_SUBMIT_FRAME = 7,     /* feed pixels in */
    GOSS_VERB_SUBMIT_WORLD = 8,     /* planes, anchors, mesh, depth, pose, location */
    GOSS_VERB_SUBMIT_AUDIO = 9,
    GOSS_VERB_AUDIO_OUT = 10,       /* mixed audio out, the ear's egress */
    GOSS_VERB_SEAL_MEMORY = 11,     /* the index as bytes that outlive the process */
    GOSS_VERB_ACTIVATE_LENS = 12,   /* run author content */
    GOSS_VERB_LOAD_MODEL = 13,      /* arbitrary compute over the frame */
    GOSS_VERB_ENABLE_TRACKING = 14,
    GOSS_VERB_RETOUCH = 15          /* change how the person looks */
} goss_verb;

/* Reading a code or a fingerprint is deliberately not a verb: every scan op is a
 * pure function over pixels or samples the caller already holds, so a permission
 * there would gate nothing. */

/* Narrows what this session will answer. Sections are the snapshot bits, verbs
   the goss_verb bits. A session opens fully permissive and this only ever
   narrows: anything running inside the session can call it, so a scope that
   could widen itself would be advisory. Widening means a new session. A read out
   of scope is dropped from the record rather than failing the call; a verb out of
   scope returns GOSS_OUT_OF_SCOPE, which a host can grant, as against
   GOSS_UNSUPPORTED, which it cannot. */
goss_status goss_session_set_scope(goss_session *session, uint32_t sections, uint32_t verbs);
goss_status goss_session_scope(goss_session *session, uint32_t *out_sections, uint32_t *out_verbs);

/* The name of one verb, for a refusal an agent can act on and a permission prompt
 * a person can read. GOSS_AGAIN with the size when the buffer is short. */
goss_status goss_scope_verb_name(uint32_t verb, uint8_t *out, size_t capacity, size_t *out_len);
uint32_t goss_scope_verb_count(void);

/* One thing that can be captured. The scale factor is the field a caller must not
   ignore: a point sent back without it lands at half its intended place on a
   retina display. */
typedef struct goss_screen_surface {
    uint64_t id;
    uint32_t kind;
    float logical_width;
    float logical_height;
    float origin_x;
    float origin_y;
    float scale;
    uint32_t title_len;
} goss_screen_surface;

/* Zero surfaces is the honest answer for a host that has not been granted
   permission, so a caller prompts rather than reading an error. */
goss_status goss_engine_screen_count(goss_engine *engine, uint32_t *out_count);
goss_status goss_engine_screen_at(goss_engine *engine, uint32_t index, goss_screen_surface *out_surface);
goss_status goss_engine_screen_title(goss_engine *engine, uint32_t index, uint8_t *out, size_t capacity, size_t *out_len);
/* A scale of zero takes the surface's own. */
goss_status goss_session_open_screen(goss_session *session, uint64_t surface_id, float scale, uint32_t *out_screen);
goss_status goss_session_close_screen(goss_session *session, uint32_t screen);
/* GOSS_AGAIN means the screen has not changed since the last step. */
goss_status goss_session_step_screen(goss_session *session, uint32_t screen, const uint8_t *name, size_t name_len);
goss_status goss_session_screen_point(goss_session *session, uint32_t screen, float x, float y, float *out_logical, float *out_pixel, float *out_desktop);

/* The memory sealed under a host key: an index of embeddings is a record of what a
   camera saw, so a file lifted off the device should be bytes rather than a diary.
   The nonce is the caller's, because a nonce reused under one key breaks the
   cipher. GOSS_AGAIN with out_len set means the buffer was too short. */
goss_status goss_session_memory_save_sealed(goss_session *session, const uint8_t *key, const uint8_t *nonce, uint8_t *out, size_t capacity, size_t *out_len);
goss_status goss_session_memory_load_sealed(goss_session *session, const uint8_t *key, const uint8_t *bytes, size_t len);

/* Every snapshot section this build writes. A hand-written mask goes stale the
   moment a section is added, so ask rather than assume. */
uint32_t goss_perception_select_all(void);

goss_status goss_engine_read_report(goss_engine *engine, goss_engine_report *out_report);

/* Graph thread. This session's counters: frames in and out, the rung and how
 * often it moved, the analysis each modality actually ran, and the lens nodes
 * that are not ready. */
goss_status goss_session_read_report(goss_session *session, goss_session_report *out_report);

/* Graph thread. How many nodes of the active lens are not doing what the
 * manifest asked, and how many diagnostics could not be recorded at all. A zero
 * count beside a non-zero lost count means the lens degraded in ways the session
 * could not write down, which is not the same as a lens that is fine. Either out
 * pointer may be null. */
goss_status goss_session_node_report_count(goss_session *session, uint32_t *out_count, uint32_t *out_lost);

/* Graph thread. One node's diagnostic by position in the report list (not by
 * node index). GOSS_INVALID_ARGUMENT past the end. */
goss_status goss_session_node_report_at(goss_session *session, uint32_t index, goss_node_report *out_report);

/* Graph thread. The manifest id of the node a report names, so a host can say
 * which node rather than which index. A null out reports the length to size for;
 * GOSS_AGAIN when the active lens no longer carries that node. */
goss_status goss_session_node_report_id(goss_session *session, uint32_t index, uint8_t *out, size_t capacity, size_t *out_len);

/* Submits one exposure of an HDR bracket, fed only to bracket-source
 * temporal.fuse nodes (the live camera feeds the rest); the fusion publishes
 * once the ring holds a full bracket. The NV12 form takes the same planes as
 * submit_frame_copy, the RGBA form width*height*4 bytes row-major. Returns
 * goss_status_again when no bracket-source temporal.fuse node is active. */
goss_status goss_session_submit_frame_bracket(goss_session *session, const goss_frame_desc *desc, const uint8_t *y, uint32_t y_stride, const uint8_t *uv, uint32_t uv_stride);
goss_status goss_session_submit_frame_bracket_rgba(goss_session *session, const uint8_t *rgba, uint32_t width, uint32_t height);

/* Segments a host-provided still RGBA image (width*height*4 bytes, row-major):
 * converts it to NV12 and feeds the running segmenter, so the next render
 * picks up the mask the way a camera frame would. Returns goss_status_again
 * when no segmenter is enabled on the session. */
goss_status goss_session_submit_segmentation_image(goss_session *session, const uint8_t *rgba, uint32_t width, uint32_t height);

/* Samples a reference photo's makeup color per face part and stores it, so a
 * tint.pass with "source": "reference" paints the live face in that photo's
 * color. rgba is width*height*4 row-major; landmarks is the reference face's
 * 478 x,y,z points in reference-pixel space. A zero landmark_count clears it. */
goss_status goss_session_set_makeup_reference(goss_session *session, const uint8_t *rgba, uint32_t width, uint32_t height, const float *landmarks, uint32_t landmark_count);

/* Graph thread. Reads the newest hand tracking result into caller
 * memory. Reports GOSS_AGAIN until the worker has published its first
 * result. */
goss_status goss_session_hand_result(goss_session *session, goss_hand_result *out_result);

/* Named attach points on a tracked hand for goss_session_hand_joint. */
#define GOSS_HAND_JOINT_WRIST 0u
#define GOSS_HAND_JOINT_THUMB_TIP 1u
#define GOSS_HAND_JOINT_INDEX_TIP 2u
#define GOSS_HAND_JOINT_MIDDLE_TIP 3u
#define GOSS_HAND_JOINT_RING_TIP 4u
#define GOSS_HAND_JOINT_PINKY_TIP 5u
#define GOSS_HAND_JOINT_PALM 6u

/* Graph thread. Writes the hand_index-th tracked hand's named joint point
 * (x, y in frame pixels, z in the same scale) into out_xyz, so a lens pins
 * content to a fingertip or the wrist. GOSS_ERROR_INVALID_ARGUMENT on an
 * unknown joint or a hand index past the tracked count; GOSS_AGAIN with no
 * hand or a faint one. */
goss_status goss_session_hand_joint(goss_session *session, uint32_t hand_index, uint32_t joint, float *out_xyz);

/* Graph thread. Reads the newest pose tracking result into caller
 * memory. Reports GOSS_AGAIN until the worker has published its first
 * result. */
goss_status goss_session_pose_result(goss_session *session, goss_pose_result *out_result);

/* Named attach points on the tracked body skeleton for
 * goss_session_body_joint; left/right are the subject's own. */
#define GOSS_BODY_JOINT_HEAD 0u
#define GOSS_BODY_JOINT_LEFT_SHOULDER 1u
#define GOSS_BODY_JOINT_RIGHT_SHOULDER 2u
#define GOSS_BODY_JOINT_LEFT_ELBOW 3u
#define GOSS_BODY_JOINT_RIGHT_ELBOW 4u
#define GOSS_BODY_JOINT_LEFT_WRIST 5u
#define GOSS_BODY_JOINT_RIGHT_WRIST 6u
#define GOSS_BODY_JOINT_LEFT_HIP 7u
#define GOSS_BODY_JOINT_RIGHT_HIP 8u
#define GOSS_BODY_JOINT_LEFT_KNEE 9u
#define GOSS_BODY_JOINT_RIGHT_KNEE 10u
#define GOSS_BODY_JOINT_LEFT_ANKLE 11u
#define GOSS_BODY_JOINT_RIGHT_ANKLE 12u

/* Graph thread. Writes the tracked body's named skeleton joint point (x, y in
 * frame pixels, z in the same scale) into out_xyz, so a lens pins content to a
 * shoulder, a wrist, or a knee. GOSS_ERROR_INVALID_ARGUMENT on an unknown
 * joint; GOSS_AGAIN with no body or presence below threshold. */
goss_status goss_session_body_joint(goss_session *session, uint32_t joint, float *out_xyz);

/* Graph thread. Fits the canonical face onto the newest tracked
 * landmarks and writes the head transform - canonical metric space
 * (centimeters) into frame pixels - as a column-major 4x4. Reports
 * GOSS_AGAIN until a face is tracked or while the fit is degenerate. */
goss_status goss_session_face_pose(goss_session *session, float *out_matrix);

/* Named attach points on the tracked face mesh for goss_session_face_region.
 * The left/right labels are the subject's own. */
#define GOSS_FACE_REGION_FOREHEAD 0u
#define GOSS_FACE_REGION_GLABELLA 1u
#define GOSS_FACE_REGION_NOSE_TIP 2u
#define GOSS_FACE_REGION_CHIN 3u
#define GOSS_FACE_REGION_LEFT_EYE 4u
#define GOSS_FACE_REGION_RIGHT_EYE 5u
#define GOSS_FACE_REGION_LEFT_CHEEK 6u
#define GOSS_FACE_REGION_RIGHT_CHEEK 7u
#define GOSS_FACE_REGION_LEFT_EAR 8u
#define GOSS_FACE_REGION_RIGHT_EAR 9u
#define GOSS_FACE_REGION_MOUTH_CENTER 10u
#define GOSS_FACE_REGION_LEFT_MOUTH_CORNER 11u
#define GOSS_FACE_REGION_RIGHT_MOUTH_CORNER 12u

/* Graph thread. Writes the newest tracked face's named region point (x, y in
 * frame pixels, z in the same scale) into out_xyz, so a lens pins content to
 * the forehead, a cheek, or the chin. GOSS_ERROR_INVALID_ARGUMENT on an
 * unknown region; GOSS_AGAIN with no face or presence below threshold. */
goss_status goss_session_face_region(goss_session *session, uint32_t region, float *out_xyz);

/* Effect identifiers for goss_session_set_beauty. Values clamp to zero and
 * one; zero disables the effect. */
#define GOSS_BEAUTY_SMOOTH 0
#define GOSS_BEAUTY_WHITEN 1
#define GOSS_BEAUTY_THIN_FACE 2
#define GOSS_BEAUTY_BIG_EYE 3
#define GOSS_BEAUTY_LIPSTICK 4
#define GOSS_BEAUTY_BLUSH 5

/* Graph thread. Stands the beauty chain up for a session. resource_path
 * names the directory holding the effect engine's shader and image
 * assets. Builds without the effects engine report unsupported. */
goss_status goss_session_enable_beauty(goss_session *session, const char *resource_path);
void goss_session_disable_beauty(goss_session *session);

/* Graph thread. Sets one beauty effect's strength; see the GOSS_BEAUTY_*
 * identifiers above. Reports GOSS_AGAIN until beauty is enabled. */
goss_status goss_session_set_beauty(goss_session *session, int32_t effect, float value);

/* Graph thread, web only. Uploads one of whiten's four lookup textures -
 * slot 0 gray, 1 origin, 2 skin, 3 custom. rgba is a caller-decoded
 * image; whiten stays inert until all four slots are loaded. Reports
 * GOSS_UNSUPPORTED on every other target, where whiten runs through the
 * native beauty engine instead. */
goss_status goss_session_set_beauty_lut(goss_session *session, int32_t slot, const uint8_t *rgba, uint32_t width, uint32_t height);

/* Graph thread, web only. Uploads lipstick's (GOSS_BEAUTY_LIPSTICK) or
 * blush's (GOSS_BEAUTY_BLUSH) own source image - caller-decoded the same
 * way goss_session_set_beauty_lut's rgba is. Reports GOSS_UNSUPPORTED on
 * every other target. */
goss_status goss_session_set_beauty_makeup_texture(goss_session *session, int32_t effect, const uint8_t *rgba, uint32_t width, uint32_t height);

/* Graph thread, web only. Feeds one frame's tracked face landmarks into
 * a session directly - there is no internal tracking worker to drive
 * GOSS_BEAUTY_THIN_FACE/GOSS_BEAUTY_BIG_EYE/GOSS_BEAUTY_LIPSTICK/GOSS_BEAUTY_BLUSH
 * on web (goss_session_enable_face_tracking reports GOSS_ERROR_UNSUPPORTED
 * there); the caller runs its own tracker and hands the result straight
 * in. points holds point_count * 3 floats (x, y in frame pixels, z in
 * the same scale, matching goss_face_result's own landmarks convention);
 * point_count must be GOSS_FACE_LANDMARK_COUNT, or zero to clear any
 * previously set landmarks (no face this frame). Reports GOSS_UNSUPPORTED
 * on every other target, where goss_session_track_frame feeds the same
 * effects instead. */
goss_status goss_session_set_face_landmarks(goss_session *session, const float *points, uint32_t point_count);

/* Web analysis-producer path: feeds a segmentation mask the web tracking
 * module computed into the session as the subject texture the blend and
 * mask channels sample. mask_len is mask_side * mask_side floats; zero
 * clears it. Unsupported off the web, where the in-engine worker runs. */
goss_status goss_session_set_segmentation_mask(goss_session *session, const float *mask, uint32_t mask_len);

/* The class channels the active lens samples, as a bitmask over the mask
 * channels (bit 0 person, bit 1 background, and so on). The web app uploads
 * exactly these class masks each frame; zero means only the subject mask. */
uint32_t goss_session_segmentation_channels(goss_session *session);

/* Web analysis-producer path: uploads one class channel's mask (mask_side *
 * mask_side floats) as the texture that channel's passes sample. channel
 * indexes the mask channels; channel 0 (person) rides the subject mask,
 * which clears the class channels, so upload the classes after it. */
goss_status goss_session_set_segmentation_class_mask(goss_session *session, uint32_t channel, const float *mask, uint32_t mask_len);

/* Graph thread. The CPU-copy path for a single-plane BGRA8/RGBA8 frame -
 * a canvas or video element's own byte buffer, with no native GPU handle
 * behind it the way goss_session_submit_frame's zero-copy path needs. Same
 * shape as goss_session_submit_frame_copy, one interleaved plane instead
 * of NV12's two.
 * A raw Bayer frame (GOSS_PIXEL_BAYER_*) goes through the same call with
 * stride in bytes per mosaic row; the engine demosaics it into RGBA on the CPU.
 * A single-channel frame (GOSS_PIXEL_MONO*) goes through it the same way and is
 * painted through the palette goss_session_set_mono_mapping named. */
goss_status goss_session_submit_frame_rgba_copy(goss_session *session, const goss_frame_desc *desc, const uint8_t *rgba, uint32_t stride);

/* How a single-channel frame is painted, and what its counts mean. A span of
 * zero reads the span from each frame, which is what makes a 40-count thermal
 * scene visible at all; a declared span holds one scale across frames so two
 * of them are comparable. Layout: 20 bytes, static-asserted below. */
typedef struct goss_mono_mapping {
    uint32_t palette;   /* goss_mono_palette */
    uint32_t span_low;  /* raw counts */
    uint32_t span_high; /* raw counts; 0 to read the span per frame */
    /* Kelvin per count and kelvin at zero count, from the sensor's own
     * datasheet. Zero scale means the sensor is not radiometric, and the
     * reading then carries counts and no temperature. */
    float kelvin_per_count;
    float kelvin_at_zero;
} goss_mono_mapping;

/* What the last single-channel frame held. Counts are always there; the kelvin
 * fields are set only when a scale was declared, which `calibrated` says, so a
 * reader never mistakes a number derived from counts for a measured one.
 * Positions are normalised across the frame. Layout: 48 bytes. */
typedef struct goss_mono_reading {
    uint32_t low_counts;
    uint32_t high_counts;
    float mean_counts;
    float low_kelvin;
    float high_kelvin;
    float mean_kelvin;
    float hot_x;
    float hot_y;
    float cold_x;
    float cold_y;
    uint32_t calibrated; /* 1 when the kelvin fields are measured */
    uint32_t frames;
} goss_mono_reading;

/* Graph thread. Says how a single-channel frame is painted and what its counts
 * mean. Nothing here changes which frames are admitted, so a caller may set it
 * between frames. */
goss_status goss_session_set_mono_mapping(goss_session *session, const goss_mono_mapping *mapping);

/* Graph thread. What the last single-channel frame held. GOSS_AGAIN before one
 * has been submitted, so a caller can tell an unfed session from a cold scene. */
goss_status goss_session_mono_reading(goss_session *session, goss_mono_reading *out_reading);

/* What an opened clip is and where it is, so a host scrubbing a timeline reads it
 * rather than guessing from a frame count and an authored frame rate. */
typedef struct goss_clip_info {
    uint32_t width;
    uint32_t height;
    int64_t duration_us;
    int64_t position_us;  /* presentation time of the frame last submitted */
    uint32_t ended;       /* 1 once the stream ended and no seek reopened it */
} goss_clip_info;

/* Graph thread. Opens a clip as a source of frames for this session. The engine
 * decodes it and the host decides when each frame lands, so the graph is driven by
 * the clip rather than the clip being decorated onto a camera feed. */
goss_status goss_session_open_clip(goss_session *session, const uint8_t *path, size_t path_len, uint32_t *out_clip);

/* Graph thread. Decodes the clip's next frame and submits it as this session's
 * frame, through the same path a camera's bytes take, so the graph cannot tell
 * where it came from and a session needs no camera at all. Pass 0 for
 * timestamp_us to carry the clip's own presentation time. GOSS_AGAIN at the end of
 * the stream, so a host loops by seeking rather than reopening. */
goss_status goss_session_clip_submit_frame(goss_session *session, uint32_t clip, int64_t timestamp_us);

/* Graph thread. Moves to the keyframe at or before a time. Refused past the end
 * rather than clamped: a clamped seek returns the wrong frame silently. */
goss_status goss_session_clip_seek(goss_session *session, uint32_t clip, int64_t target_us);

goss_status goss_session_clip_info(goss_session *session, uint32_t clip, goss_clip_info *out_info);
goss_status goss_session_close_clip(goss_session *session, uint32_t clip);

/* Graph thread. Moves the clip by whole frames and leaves it on the one it lands
 * on. Forward is a decode; backward is a seek and a decode, because a
 * forward-only decoder cannot step back any other way. */
goss_status goss_session_clip_step(goss_session *session, uint32_t clip, int32_t frames);

/* What this build's media backend declares it encodes, as bit sets over the codec
 * and container enums, so a host asks rather than assuming from the platform. */
typedef struct goss_media_capabilities {
    uint32_t video_codecs;   /* bit per goss_video_codec */
    uint32_t audio_codecs;   /* bit per goss_audio_codec */
    uint32_t containers;     /* bit per goss_container */
    uint32_t max_width;
    uint32_t max_height;
    uint32_t max_bit_depth;
    uint32_t hdr;            /* 1 when a declared profile writes an hdr transfer */
    uint32_t zero_copy;      /* 1 when the backend takes a platform buffer */
} goss_media_capabilities;

/* Any thread. */
goss_status goss_engine_media_capabilities(goss_engine *engine, goss_media_capabilities *out_caps);

/* Which sections a perception snapshot should carry, as bits. An agent polling
 * every frame usually wants two of the twelve, and writing all of them to be
 * ignored is the cost this avoids. */
#define GOSS_PERCEPTION_FRAME (1u << 0)
#define GOSS_PERCEPTION_FACES (1u << 1)
#define GOSS_PERCEPTION_HANDS (1u << 2)
#define GOSS_PERCEPTION_BODIES (1u << 3)
#define GOSS_PERCEPTION_SEGMENTATION (1u << 4)
#define GOSS_PERCEPTION_WORLD (1u << 5)
#define GOSS_PERCEPTION_DEPTH (1u << 6)
#define GOSS_PERCEPTION_SCENE (1u << 7)
#define GOSS_PERCEPTION_TEXT (1u << 8)
#define GOSS_PERCEPTION_AUDIO (1u << 9)
#define GOSS_PERCEPTION_LENS (1u << 10)
#define GOSS_PERCEPTION_ENGINE (1u << 11)
#define GOSS_PERCEPTION_ALL 0xFFFu

/* Any thread. One versioned record of what the engine currently sees, written
 * into the caller's buffer. Every section carries its own tag, version and byte
 * length, so a consumer built against an older schema steps over a section it does
 * not know rather than failing. GOSS_AGAIN with out_len set to the size needed
 * when the buffer is short, so a caller sizes once rather than guessing. */
goss_status goss_session_perception_snapshot(goss_session *session, uint32_t select, uint8_t *out, size_t capacity, size_t *out_len);

/* Any thread. The same record as compact JSON, for the agent gateways that speak
 * it. Projected from the binary form rather than written a second time from the
 * session, so the two cannot drift. A section this build cannot name is reported
 * with its tag and byte length rather than dropped. */
goss_status goss_session_perception_json(goss_session *session, uint32_t select, uint8_t *out, size_t capacity, size_t *out_len);

/* What happened. Numbers are frozen once shipped: a consumer switches on these. */
typedef enum goss_event_kind {
    GOSS_EVENT_FACE_APPEARED = 1,
    GOSS_EVENT_FACE_LOST = 2,
    GOSS_EVENT_FACE_COUNT_CHANGED = 3,
    GOSS_EVENT_HAND_APPEARED = 4,
    GOSS_EVENT_HAND_LOST = 5,
    GOSS_EVENT_GESTURE_RECOGNISED = 6,
    GOSS_EVENT_BODY_APPEARED = 7,
    GOSS_EVENT_BODY_LOST = 8,
    GOSS_EVENT_ACTION_RECOGNISED = 9,
    GOSS_EVENT_TRACKING_STATE_CHANGED = 10,
    GOSS_EVENT_PLANE_ADDED = 11,
    GOSS_EVENT_PLANE_UPDATED = 12,
    GOSS_EVENT_ANCHOR_ADDED = 13,
    GOSS_EVENT_ANCHOR_LOST = 14,
    GOSS_EVENT_WORLD_MESH_UPDATED = 15,
    GOSS_EVENT_DETECTION_APPEARED = 16,
    GOSS_EVENT_DETECTION_LOST = 17,
    GOSS_EVENT_LABEL_CHANGED = 18,
    GOSS_EVENT_TEXT_APPEARED = 19,
    GOSS_EVENT_TEXT_CHANGED = 20,
    GOSS_EVENT_SEGMENTATION_CLASS_APPEARED = 21,
    GOSS_EVENT_AUDIO_BEAT = 22,
    GOSS_EVENT_VOICE_ACTIVITY_STARTED = 23,
    GOSS_EVENT_VOICE_ACTIVITY_ENDED = 24,
    GOSS_EVENT_LENS_ACTIVATED = 25,
    GOSS_EVENT_LENS_NODE_DEGRADED = 26,
    GOSS_EVENT_LENS_NODE_FAILED = 27,
    GOSS_EVENT_PARAMETER_CHANGED = 28,
    GOSS_EVENT_TRIGGER_FIRED = 29,
    GOSS_EVENT_DEGRADE_LEVEL_CHANGED = 30,
    GOSS_EVENT_POOL_EXHAUSTED = 31,
    GOSS_EVENT_RECORDING_STARTED = 32,
    GOSS_EVENT_RECORDING_PAUSED = 33,
    GOSS_EVENT_RECORDING_RESUMED = 34,
    GOSS_EVENT_RECORDING_STOPPED = 35,
    GOSS_EVENT_INTERRUPTION = 36,
    GOSS_EVENT_FRAME_DROPPED = 37,
    GOSS_EVENT_BUDGET_EXCEEDED = 38,
    GOSS_EVENT_THERMAL_CHANGED = 39,
} goss_event_kind;

/* One thing that happened. Plain data and fixed size: an event carrying a pointer
 * would outlive what it points at. What a and b mean is per kind. */
typedef struct goss_event {
    uint32_t kind;
    uint64_t sequence;   /* monotonic per session, so a gap is visible */
    int64_t timestamp_us;
    uint32_t a;
    uint32_t b;
    float value;
} goss_event;

/* Any thread. Drains the session's bounded event ring in order. out_dropped says
 * whether anything was missed since the last drain and is cleared by the read, so
 * a consumer sees each drop once rather than the same number for ever. */
goss_status goss_session_poll_events(goss_session *session, goss_event *out, uint32_t capacity, uint32_t *out_count, uint64_t *out_dropped);

/* When an egress frame is worth sending. Combinable: "every keyframe, plus
 * anything that changed, plus anything an event touched" is one policy. */
#define GOSS_EGRESS_ALWAYS (1u << 0)
#define GOSS_EGRESS_ON_CHANGE (1u << 1)
#define GOSS_EGRESS_ON_EVENT (1u << 2)
#define GOSS_EGRESS_ON_INTERVAL (1u << 3)
#define GOSS_EGRESS_ON_REQUEST (1u << 4)

typedef enum goss_egress_format {
    GOSS_EGRESS_JPEG = 0, GOSS_EGRESS_PNG = 1, GOSS_EGRESS_WEBP = 2,
    GOSS_EGRESS_RGBA = 3, GOSS_EGRESS_NV12 = 4,
} goss_egress_format;

typedef enum goss_egress_source {
    GOSS_EGRESS_COMPOSITED = 0, GOSS_EGRESS_CAMERA = 1, GOSS_EGRESS_NAMED_SOURCE = 2,
    GOSS_EGRESS_NAMED_SCREEN = 3, GOSS_EGRESS_SEGMENTATION_MASK = 4, GOSS_EGRESS_DEPTH = 5,
} goss_egress_source;

/* Why a frame was or was not sent, so a gateway can explain itself. */
typedef enum goss_egress_reason {
    GOSS_EGRESS_SENT_ALWAYS = 0, GOSS_EGRESS_SENT_CHANGED = 1, GOSS_EGRESS_SENT_EVENT = 2,
    GOSS_EGRESS_SENT_INTERVAL = 3, GOSS_EGRESS_SENT_REQUESTED = 4,
    GOSS_EGRESS_HELD_RATE = 5, GOSS_EGRESS_HELD_BYTES = 6,
    GOSS_EGRESS_HELD_UNCHANGED = 7, GOSS_EGRESS_HELD_NO_TRIGGER = 8,
} goss_egress_reason;

typedef struct goss_egress_config {
    uint32_t target_long_edge;   /* 0 means no scaling */
    uint32_t format;
    uint32_t quality;            /* 1..100 for the lossy formats */
    uint32_t max_fps;            /* 0 means no ceiling */
    uint64_t max_bytes_per_second;
    uint32_t source;
    uint32_t trigger;            /* GOSS_EGRESS_* bits */
    float change_threshold;      /* 0..1 */
    int64_t keyframe_interval_us;
} goss_egress_config;

typedef struct goss_egress_decision {
    uint32_t send;
    uint32_t reason;
    float change_score;
    int64_t since_last_us;
    uint64_t sent_total;
    uint64_t held_total;
} goss_egress_decision;

/* Graph thread. Installs the policy; a configuration outside its own ranges is
 * refused rather than producing a stream nobody can explain. */
goss_status goss_session_egress_configure(goss_session *session, const goss_egress_config *config);

/* Graph thread. The host asking for one frame whatever the change score says. */
goss_status goss_session_egress_request(goss_session *session);

/* Graph thread. Whether this frame is worth sending, and why. The score is
 * measured on a luma grid, so a still room costs a grid comparison rather than an
 * encode. GOSS_AGAIN when there are no pixels to score. */
goss_status goss_session_egress_decide(goss_session *session, goss_egress_decision *out_decision);

/* What an agent draws back into the frame. */
typedef enum goss_annotation_kind {
    GOSS_ANNOTATION_BOX = 1, GOSS_ANNOTATION_LABEL = 2, GOSS_ANNOTATION_POINT = 3,
    GOSS_ANNOTATION_ARROW = 4, GOSS_ANNOTATION_PATH = 5, GOSS_ANNOTATION_HIGHLIGHT = 6,
    GOSS_ANNOTATION_MASK_OVERLAY = 7, GOSS_ANNOTATION_IMAGE = 8, GOSS_ANNOTATION_METER = 9,
} goss_annotation_kind;

/* What an annotation is positioned against. A box in screen space and a box bound
 * to a face are one annotation with different anchors. */
typedef enum goss_anchor_space {
    GOSS_ANCHOR_SCREEN = 0, GOSS_ANCHOR_PIXELS = 1, GOSS_ANCHOR_WORLD = 2,
    GOSS_ANCHOR_TRACK = 3, GOSS_ANCHOR_FACE_REGION = 4,
} goss_anchor_space;

/* What happens when the thing an annotation follows goes away. Stated rather than
 * assumed: a label that outlives its face is the commonest overlay bug. */
typedef enum goss_on_lost { GOSS_ON_LOST_REMOVE = 0, GOSS_ON_LOST_HOLD = 1, GOSS_ON_LOST_FADE = 2 } goss_on_lost;

typedef enum goss_lifetime_kind {
    GOSS_LIFETIME_EXPLICIT = 0, GOSS_LIFETIME_FRAMES = 1,
    GOSS_LIFETIME_DURATION = 2, GOSS_LIFETIME_TRACK = 3,
} goss_lifetime_kind;

typedef struct goss_annotation {
    uint32_t id;
    uint32_t kind;
    uint32_t space;
    float rect[4];
    uint32_t track_id;
    uint8_t colour[4];
    int32_t z;
    float opacity;
    uint32_t lifetime_kind;
    int64_t lifetime_value;  /* frame count or microseconds */
    uint32_t on_lost;
    float value;
} goss_annotation;

/* Graph thread. Adds or updates one annotation; the same id replaces rather than
 * duplicating, so an agent moves one box every frame without leaking an entry per
 * frame. GOSS_ERROR_POOL_EXHAUSTED when the bounded set is full. */
goss_status goss_session_annotate(goss_session *session, const goss_annotation *annotation, const uint8_t *text, size_t text_len);
goss_status goss_session_annotation_remove(goss_session *session, uint32_t id);
goss_status goss_session_annotation_clear(goss_session *session);

/* Any thread. How many are live, and how many adds the bound turned away, which is
 * what tells an agent its overlay is losing annotations. */
goss_status goss_session_annotation_count(goss_session *session, uint32_t *out_count, uint64_t *out_refused);

/* Graph thread. Multi-source composition (Duet, Stitch, live grids). Register a
 * named RGBA source with define_source, feed it with submit_source_frame_rgba_copy,
 * then set_layout to composite the camera (source 0) and the named sources
 * (arrangement: 0 custom, 1 side-by-side, 2 top-bottom, 3 pip, 4 grid, 5 overlay,
 * where every source covers the whole frame and stacks by opacity). */
goss_status goss_session_define_source(goss_session *session, const uint8_t *name, size_t name_len);
goss_status goss_session_remove_source(goss_session *session, const uint8_t *name, size_t name_len);
goss_status goss_session_submit_source_frame_rgba_copy(goss_session *session, const uint8_t *name, size_t name_len, const goss_frame_desc *desc, const uint8_t *rgba, uint32_t stride);

/* Graph thread. Hands a named source one BGRA or RGBA frame zero-copy: the one
 * plane is a platform texture wrapped, not read, the way the camera's own frame
 * is, so a second lens composites at no per-frame copy. The platform object must
 * outlive the next rendered frame. */
goss_status goss_session_submit_source_frame(goss_session *session, const uint8_t *name, size_t name_len, const goss_frame_desc *desc, const goss_frame_planes *planes);
goss_status goss_session_set_layout(goss_session *session, uint32_t arrangement);
goss_status goss_session_clear_layout(goss_session *session);
/* arrangement 5 overlay stacks the sources full-frame over each other. A source
 * composites with a per-source blend: opacity, key_mode 1 mattes from the
 * source alpha, key_mode 2 chroma-keys against (key_r,key_g,key_b) by color
 * distance with a similarity threshold, key_mode 3 keys by a supplied per-source
 * mask (submit_source_mask); the name "camera" addresses the base (no mode 3).
 * A screen-share source letterboxes to fit its cell instead of stretching. */
goss_status goss_session_set_source_composite(goss_session *session, const uint8_t *name, size_t name_len, float opacity, uint32_t key_mode, float key_r, float key_g, float key_b, float similarity);
/* Uploads a per-source matte for key_mode 3: an RGBA image whose red channel is
 * the mask (1 keeps the source, 0 cuts it), resampled to the source's cell, so
 * an opaque guest is keyed to a subject without a baked alpha. The bytes are
 * copied; the camera and an unknown source are rejected. */
goss_status goss_session_submit_source_mask(goss_session *session, const uint8_t *name, size_t name_len, const uint8_t *rgba, uint32_t width, uint32_t height);
/* Runs the engine's own segmenter on a named source's frames, so the subject
 * mask that feeds its key_mode 3 matte is computed on-device with no host
 * segmenter (a virtual background for a remote guest). model_bytes is the same
 * selfie/hair model enable_segmentation takes and must pass the digest allow
 * list when one is set; model_len 0 tears the source segmenter down. */
goss_status goss_session_enable_source_segmentation(goss_session *session, const uint8_t *name, size_t name_len, const uint8_t *model_bytes, size_t model_len, int32_t threads);
goss_status goss_session_define_screen_share(goss_session *session, const uint8_t *name, size_t name_len);

/* Graph thread. Geofilters: location-gated overlay lenses. set_geofence sets a
 * circle the app derives from a lens's intended place; submit_location feeds a
 * fix. The engine computes geo.in_region on-device and only that boolean
 * crosses the trigger rail, so the location never leaves the process. */
goss_status goss_session_submit_location(goss_session *session, double latitude, double longitude, float horizontal_accuracy_m, int64_t timestamp_us);
goss_status goss_session_set_geofence(goss_session *session, double latitude, double longitude, double radius_m);
goss_status goss_session_clear_geofence(goss_session *session);
/* A geofence may instead be an axis-aligned box or a polygon ring (vertex_count
 * lat, lon pairs, three to 64 vertices). An accuracy gate refuses a fix vaguer
 * than max_accuracy_m so a lens does not fire on an uncertain location; zero
 * clears the gate. */
goss_status goss_session_set_geofence_bbox(goss_session *session, double min_lat, double min_lon, double max_lat, double max_lon);
goss_status goss_session_set_geofence_polygon(goss_session *session, const double *coords, size_t vertex_count);
goss_status goss_session_set_geo_accuracy(goss_session *session, float max_accuracy_m);
/* Named circular geofences alongside the single default one, so a lens fires
 * geo.in_region('name') for its own place among several. Re-adding a name
 * replaces its region; the name is copied. clear_named_geofences empties the
 * set and leaves the default geofence untouched. */
goss_status goss_session_set_named_geofence(goss_session *session, const uint8_t *name, size_t name_len, double latitude, double longitude, double radius_m);
/* A named polygon geofence: the region is a ring of three or more (lat, lon)
 * pairs, the non-circular counterpart of set_geofence_polygon for named
 * regions. Re-adding a name replaces its region; the name is copied. */
goss_status goss_session_set_named_geofence_polygon(goss_session *session, const uint8_t *name, size_t name_len, const double *coords, size_t vertex_count);
goss_status goss_session_clear_named_geofences(goss_session *session);

/* Brush board. The engine owns stroke state and the undo/redo stacks; the app
 * feeds points in normalized screen space and pulls the finished triangle
 * ribbon (x, y, r, g, b, a per vertex) for the renderer to draw. brush_vertices
 * with a null out reports the float count the caller must size for. */
goss_status goss_session_brush_set_style(goss_session *session, float r, float g, float b, float a, float width);
/* Uploads the RGBA sprite a stamp-mode stroke (brush mode 4) lays along its
 * length, an emoji or icon the host rasterizes; the bytes are copied. A stamp
 * stroke draws nothing until one is set. */
goss_status goss_session_brush_set_stamp(goss_session *session, const uint8_t *rgba, uint32_t width, uint32_t height);
goss_status goss_session_brush_begin(goss_session *session);
goss_status goss_session_brush_point(goss_session *session, float x, float y);
goss_status goss_session_brush_end(goss_session *session);
goss_status goss_session_brush_undo(goss_session *session);
goss_status goss_session_brush_redo(goss_session *session);
goss_status goss_session_brush_clear(goss_session *session);
goss_status goss_session_brush_vertices(goss_session *session, float *out, size_t capacity_floats, size_t *out_count);
/* Brush preset for the next stroke: 0 pen, 1 highlighter, 2 marker, 3 neon
 * (drawn additively), 4 stamp (lays the brush_set_stamp sprite along the
 * stroke). Erase removes committed strokes within radius of a point, refusing
 * mid-stroke, and reports the count. */
goss_status goss_session_brush_set_mode(goss_session *session, uint32_t mode);
goss_status goss_session_brush_erase_at(goss_session *session, float x, float y, float radius, size_t *out_removed);

/* World-anchored brush. Points are pushed in the world frame the platform world
 * tracking reports poses in; the engine projects them through the camera pose
 * each frame and draws them like the screen brush, so a stroke stays fixed in
 * the scene. Nothing draws without live world tracking. */
goss_status goss_session_ar_brush_set_style(goss_session *session, float r, float g, float b, float a, float width);
goss_status goss_session_ar_brush_set_mode(goss_session *session, uint32_t mode);
goss_status goss_session_ar_brush_begin(goss_session *session);
goss_status goss_session_ar_brush_point(goss_session *session, float x, float y, float z);
goss_status goss_session_ar_brush_end(goss_session *session);
goss_status goss_session_ar_brush_undo(goss_session *session);
goss_status goss_session_ar_brush_redo(goss_session *session);
goss_status goss_session_ar_brush_clear(goss_session *session);

/* Screen touch. Feed one event per finger so the engine recognizes the screen
 * gestures a lens reacts to and the pointer position. phase is 0 began, 1
 * moved, 2 ended, 3 cancelled; pointer_id names the finger; x and y are
 * normalized 0..1. Recognized gestures reach the lens at the next tick. */
goss_status goss_session_touch(goss_session *session, uint32_t phase, uint32_t pointer_id, float x, float y);

/* Haptics. A haptic trigger queues a device buzz each tick; drain them in a
 * loop after goss_session_tick_lens until GOSS_AGAIN and play each on the
 * platform. out_style is the style (0 light, 1 medium, 2 heavy, 3 soft, 4
 * rigid, 5 success, 6 warning, 7 failure); out_intensity is a 0..1 hint. */
goss_status goss_session_pull_haptic(goss_session *session, uint32_t *out_style, float *out_intensity);

/* The photosensitivity risk (0..1) the flash detector last reported for the
 * frames this session was fed, the same value a lens reads as safety.flash_risk.
 * The host shows its warning from it; the engine only measures. */
goss_status goss_session_flash_risk(goss_session *session, float *out_risk);

/* Grab and throw. goss_session_grab moves the nearest dynamic physics body to a
 * world point and, while it holds one, drags it there; the body is driven
 * kinematically each tick so it follows the pointer and gathers the velocity it
 * throws with. goss_session_release lets it go back to dynamic, flinging it. */
goss_status goss_session_grab(goss_session *session, float x, float y, float z);
goss_status goss_session_release(goss_session *session);

/* Live 2D colliders. goss_session_add_collider drops a static sphere collider
 * at a world point that dynamic content lands on at once; drawing them in as a
 * pointer moves builds a live 2D world. goss_session_erase_collider removes
 * every collider within radius of a point - the eraser. */
goss_status goss_session_add_collider(goss_session *session, float x, float y, float z);
goss_status goss_session_erase_collider(goss_session *session, float x, float y, float z, float radius);

/* Graph thread. Runs the beauty chain over one RGBA frame on the calling
 * thread, reading the newest tracking result for the landmark driven
 * effects when face tracking is enabled. The stated CPU path; live
 * preview integration on the render thread is the device side of this
 * row. */
goss_status goss_session_beautify_frame(goss_session *session, const uint8_t *rgba_in, uint32_t width, uint32_t height, uint8_t *rgba_out);

/* Graph thread. Replaces the active lens with the one manifest_json describes, splicing
 * its nodes into the frame graph and applying its defaults to the beauty chain. The bytes
 * are copied. Components compose from manifests staged as components/<bundle>/manifest.json
 * with assets as <id>.<file>; a manifest that fails to parse reports GOSS_INVALID_ARGUMENT. */
goss_status goss_session_activate_lens(goss_session *session, const uint8_t *manifest_json, size_t manifest_len);

/* Graph thread. Same activation goss_session_activate_lens performs, from
 * bundle_path/manifest.json, plus one further step that function cannot
 * do without a bundle path to read from: a bgfx program is created for
 * every shader.pass node the lens splices, loading whichever compiled
 * variant under bundle_path/shaders/ matches the running platform's
 * active graphics backend. A shader failing to load leaves that one
 * pass without a program rather than failing the whole activation - a
 * packaged bundle was already proven to compile by the validator, so a
 * load failure here is a runtime anomaly, not an authoring error. */
goss_status goss_session_activate_lens_from_directory(goss_session *session, const uint8_t *bundle_path, size_t bundle_path_len);

/* Compiles a text prompt into a GLF lens manifest on device, writing it into
 * out_buf and its byte length into out_len. A NULL out_buf (or too small an
 * out_cap) reports the length only, so the caller sizes a buffer and calls
 * again, then inspects, saves, or activates the result with no assets needed. */
goss_status goss_compile_prompt(goss_engine *engine, const uint8_t *prompt, size_t prompt_len, uint8_t *out_buf, size_t out_cap, size_t *out_len);

/* Composes an on-device generative-music track from a text prompt into a mono
 * 16-bit WAV in out_buf, its length in out_len; a NULL out_buf reports the
 * length only. A non-zero seed varies the take, bars 0 the default length.
 * Deterministic, no model; an external model feeds the same WAV path. */
goss_status goss_engine_generate_song(goss_engine *engine, const uint8_t *prompt, size_t prompt_len, uint32_t sample_rate, uint32_t seed, uint32_t bars, uint8_t *out_buf, size_t out_cap, size_t *out_len);

/* Scans a width*height 8-bit luminance frame for an EAN-13 / UPC-A barcode and,
 * on the first row that decodes, writes its 13 digits (0..9) into out_digits and
 * returns GOSS_OK; GOSS_AGAIN when no row carries a checksum-valid symbol. Purely
 * algorithmic and deterministic, no model. */
goss_status goss_engine_scan_barcode(goss_engine *engine, const uint8_t *luminance, uint32_t width, uint32_t height, uint8_t *out_digits);

/* Scans a width*height 8-bit luminance frame for a QR code (versions 1-4, level
 * L, byte mode) and writes its decoded payload into out_buf with the length in
 * out_len, returning GOSS_OK; GOSS_AGAIN when no QR decodes. Reed-Solomon error
 * correction, algorithmic and deterministic, no model. A NULL out_buf reports
 * the length only. */
goss_status goss_engine_scan_qr(goss_engine *engine, const uint8_t *luminance, uint32_t width, uint32_t height, uint8_t *out_buf, size_t out_cap, size_t *out_len);

/* Generates a QR code for a payload and renders it into an 8-bit luminance image
 * (0 dark, 255 light) of side out_dim, at module_scale pixels per module with a
 * quiet_modules-wide light border. A NULL out_buf reports the side only, so the
 * caller sizes a buffer and calls again. Algorithmic, deterministic, no model. */
goss_status goss_engine_generate_qr(goss_engine *engine, const uint8_t *payload, size_t payload_len, uint32_t module_scale, uint32_t quiet_modules, uint8_t *out_buf, size_t out_cap, uint32_t *out_dim);

/* Ranks a media archive by semantic similarity. corpus holds count embedding
 * vectors of length dim contiguously and query is one dim-vector, all from the
 * host's bring-your-own embedding model. Writes up to k winners into
 * out_indices with their cosine scores into out_scores and the count into
 * out_count. The engine owns the exact k-nearest search; any embedder feeds it. */
goss_status goss_engine_media_search(goss_engine *engine, const float *corpus, uint32_t count, uint32_t dim, const float *query, uint32_t k, uint32_t *out_indices, float *out_scores, uint32_t *out_count);

/* Seals a media blob for the on-device vault: encrypts plaintext under the
 * 32-byte key and 12-byte nonce with ChaCha20-Poly1305, binding aad, writing
 * ciphertext-then-tag into out_buf. A NULL out_buf reports the sealed length
 * (plaintext_len + 16) only. The host holds the key in the platform keystore. */
goss_status goss_seal_media(const uint8_t *key, const uint8_t *nonce, const uint8_t *plaintext, size_t plaintext_len, const uint8_t *aad, size_t aad_len, uint8_t *out_buf, size_t out_cap, size_t *out_len);

/* Opens a sealed vault blob back to plaintext under the same key, nonce, and
 * aad. A NULL out_buf reports the plaintext length (sealed_len - 16) only.
 * Returns GOSS_INVALID_ARGUMENT if authentication fails, so a tampered or
 * forged blob never decodes. */
goss_status goss_open_media(const uint8_t *key, const uint8_t *nonce, const uint8_t *sealed, size_t sealed_len, const uint8_t *aad, size_t aad_len, uint8_t *out_buf, size_t out_cap, size_t *out_len);

/* Picks the best frame of a burst for computational capture: count luminance
 * frames of width*height, frame_stride bytes apart, scored by normalized
 * sharpness blended with a host openness score per frame (eyes-open, smile)
 * weighted by openness_weight in 0..1. Writes the winning frame index into
 * out_index, so best-take fusion keeps the crisp, eyes-open shot on device. */
goss_status goss_engine_best_take(goss_engine *engine, const uint8_t *frames, size_t frame_stride, uint32_t count, uint32_t width, uint32_t height, const float *openness, float openness_weight, uint32_t *out_index);

/* Graph thread. Unsplices the active lens and frees everything its
 * activation allocated. Accepts no active lens and does nothing. */
void goss_session_deactivate_lens(goss_session *session);

/* Graph thread. Advances the active lens by dt_us of real time,
 * evaluating its compiled triggers against signals and applying every
 * effect value that changed as a result to the beauty chain, if one is
 * enabled. Reports GOSS_AGAIN with no active lens. */
goss_status goss_session_tick_lens(goss_session *session, uint32_t dt_us, const goss_lens_signals *signals);

/* Graph thread. Fires a named event the next goss_session_tick_lens delivers
 * to the lens's event('name') triggers for exactly one tick, then clears -
 * drives an on-screen effect from an app moment; the engine knows the name,
 * never its meaning. Buffered without allocation; over-long names truncate. */
goss_status goss_session_fire_event(goss_session *session, const uint8_t *name, size_t name_len);

/* Graph thread. Reads a live parameter of the active lens by name,
 * including whatever a script node last wrote, into out_value. Reports
 * GOSS_AGAIN with no active lens and GOSS_INVALID_ARGUMENT for an unknown
 * name. */
goss_status goss_session_parameter_value(goss_session *session, const uint8_t *name, size_t name_len, float *out_value);

/* Graph thread. Writes a live parameter of the active lens by name, clamped
 * into the range the manifest declares: the call a strength or amount dial
 * makes as a finger moves. GOSS_AGAIN with no active lens and
 * GOSS_INVALID_ARGUMENT for an unknown name. */
goss_status goss_session_set_parameter(goss_session *session, const uint8_t *name, size_t name_len, float value);

/* What the active lens needs of its host before it can draw. A host that works
 * this out from the manifest works it out differently on every client, and a
 * piece whose tracker nobody turned on is an option that silently does nothing. */
#define GOSS_LENS_WANTS_FACE 0x1u
#define GOSS_LENS_WANTS_BODY 0x2u
#define GOSS_LENS_WANTS_HANDS 0x4u
#define GOSS_LENS_WANTS_SEGMENTATION 0x8u
#define GOSS_LENS_WANTS_CLOTHING 0x10u
#define GOSS_LENS_WANTS_SCENE 0x20u
#define GOSS_LENS_WANTS_WORLD 0x40u
#define GOSS_LENS_WANTS_PHYSICS 0x80u
#define GOSS_LENS_WANTS_AUDIO 0x100u

/* Graph thread. The GOSS_LENS_WANTS_* bits for the lens worn now, into
 * out_wants. GOSS_AGAIN with no active lens, so a host tells "needs nothing"
 * from "nothing is on". */
goss_status goss_session_lens_requirements(goss_session *session, uint32_t *out_wants);

/* Graph thread. Pulls the next block of mixed lens audio (frames * channels
 * interleaved s16) that play_sound triggers produced, for the SDK to hand to
 * the platform audio output. Writes silence when no lens sound is active. */
goss_status goss_session_pull_audio(goss_session *session, int16_t *out, uint32_t frames);

/* Graph thread. Reads the latest caption an audio.infer node CTC-decoded, by the
 * node's id. Writes up to capacity bytes of UTF-8 into out and the full length
 * into out_len (so a caller can size a buffer). Returns goss_status_again when
 * the named node has no caption binding or has decoded nothing yet. */
goss_status goss_session_caption_text(goss_session *session, const uint8_t *node_id, size_t node_id_len, uint8_t *out, size_t capacity, size_t *out_len);

/* One diarized caption segment: the times it spanned, the speaker who spoke it
 * (a diarize binding's clustered id), and the byte length of its text (read
 * through goss_session_caption_segment_text). Layout: 24 bytes. */
typedef struct goss_caption_segment {
    int64_t start_us;
    int64_t end_us;
    uint32_t speaker;
    uint32_t text_len;
} goss_caption_segment;

/* Graph thread. Reads one recent diarized caption segment by index (0 the
 * newest) into out; the text comes through goss_session_caption_segment_text.
 * Returns goss_status_again when the index is past the segments held. */
goss_status goss_session_caption_segment(goss_session *session, uint32_t index, goss_caption_segment *out);

/* Graph thread. Reads one recent diarized caption segment's UTF-8 text by index
 * (0 the newest), up to capacity bytes into out with the full length in out_len.
 * Returns goss_status_again when the index is past the segments held. */
goss_status goss_session_caption_segment_text(goss_session *session, uint32_t index, uint8_t *out, size_t capacity, size_t *out_len);

/* Graph thread. Enables (non-zero) or disables on-device dubbing: when on, a
 * dub-bound audio.infer node synthesizes its decoded caption or translation to
 * speech and plays it into the lens mixer. Off by default. */
goss_status goss_session_set_dubbing(goss_session *session, uint32_t enabled);

/* Graph thread. Folds the active lens sound into the caller's outgoing
 * call/live track: mic (interleaved f32 at sample_rate/channels, or NULL for
 * silence) summed with the 48 kHz mono lens mixer resampled to that rate, into
 * out (frame_count*channels s16). Advances the mixer once, replacing pull_audio. */
goss_status goss_session_mix_output_audio(goss_session *session, const float *mic, int16_t *out, uint32_t frame_count, uint32_t sample_rate, uint32_t channels);

/* Graph thread. Releases one solver hair by the id the session's physics
 * world assigned it, pairing the acquire a hair lens performs at activation,
 * so a hair can retire mid-session without tearing the world down. Reports
 * GOSS_AGAIN with no physics world and GOSS_INVALID_ARGUMENT for an id that
 * is unknown or already removed. */
goss_status goss_physics_hair_remove(goss_session *session, uint32_t hair_id);

/* Render thread. Releases the persistent external-texture wrap
 * goss_engine_render_to_live_texture keeps per native handle, for a host
 * retiring a publish surface before the engine goes away. Reports
 * GOSS_INVALID_ARGUMENT for a handle with no live wrap. */
goss_status goss_engine_release_live_texture(goss_engine *engine, uint64_t native_handle);

/* Any thread. Fingerprints a reference recording (interleaved f32 at
 * sample_rate/channels) and registers it under track_id in the engine's
 * on-device music catalog. Model-free; re-adding a track_id layers more
 * landmarks in, so a longer reference can be built from several passes. */
goss_status goss_engine_music_add_reference(goss_engine *engine, uint32_t track_id, const float *samples, uint32_t frame_count, uint32_t sample_rate, uint32_t channels);

/* Any thread. Empties the engine's music catalog. */
void goss_engine_music_clear_references(goss_engine *engine);

/* Any thread. Fingerprints a captured snippet and matches it against the
 * catalog, writing the best track id to out_track_id and its landmark-agreement
 * vote count to out_votes. A vote count of zero means no track met min_votes.
 * The match is the track and time offset the snippet most agrees on, so a few
 * seconds of noisy audio still identifies. */
goss_status goss_engine_music_identify(goss_engine *engine, const float *samples, uint32_t frame_count, uint32_t sample_rate, uint32_t channels, uint32_t min_votes, uint32_t *out_track_id, uint32_t *out_votes);

/* Any thread. Walks a whole buffer through the same energy-flux onset detector
 * the audio.beat trigger rides and writes the time of every beat, in
 * microseconds from the buffer's start, into out_times_us (up to capacity).
 * out_count always receives the full number found, so a caller can size a
 * buffer and ask again. Deterministic for the same samples. */
goss_status goss_engine_beat_map(goss_engine *engine, const float *samples, uint32_t frame_count, uint32_t sample_rate, uint32_t channels, int64_t *out_times_us, uint32_t capacity, uint32_t *out_count);

#if !defined(__cplusplus) && (__STDC_VERSION__ >= 201112L)
_Static_assert(sizeof(goss_frame_desc) == 32, "goss_frame_desc layout is frozen");
_Static_assert(sizeof(goss_landmarks) == 24, "goss_landmarks layout is frozen");
_Static_assert(sizeof(goss_engine_config) == 8, "goss_engine_config layout is frozen");
_Static_assert(sizeof(goss_session_config) == 8, "goss_session_config layout is frozen");
_Static_assert(sizeof(goss_face_result) == 5968, "goss_face_result layout is frozen");
_Static_assert(offsetof(goss_face_result, landmarks) == 24, "goss_face_result layout is frozen");
_Static_assert(sizeof(goss_hand) == 268, "goss_hand layout is frozen");
_Static_assert(sizeof(goss_hand_result) == 560, "goss_hand_result layout is frozen");
_Static_assert(offsetof(goss_hand_result, hands) == 24, "goss_hand_result layout is frozen");
_Static_assert(sizeof(goss_pose_result) == 688, "goss_pose_result layout is frozen");
_Static_assert(offsetof(goss_pose_result, landmarks) == 24, "goss_pose_result layout is frozen");
_Static_assert(sizeof(goss_renderer_desc) == (sizeof(void *) == 8 ? 16 : 12), "goss_renderer_desc layout is frozen");
_Static_assert(sizeof(goss_frame_planes) == 32, "goss_frame_planes layout is frozen");
_Static_assert(sizeof(goss_lens_signals) == 232, "goss_lens_signals layout is frozen");
_Static_assert(sizeof(goss_camera_controls) == 56, "goss_camera_controls layout is frozen");
_Static_assert(sizeof(goss_tracking_filter) == 24, "goss_tracking_filter layout is frozen");
_Static_assert(sizeof(goss_pet_result) == 320, "goss_pet_result layout is frozen");
_Static_assert(sizeof(goss_pet_face_result) == 432, "goss_pet_face_result layout is frozen");
_Static_assert(offsetof(goss_pet_face_result, points) == 48, "goss_pet_face_result layout is frozen");
_Static_assert(sizeof(goss_object) == 32, "goss_object layout is frozen");
_Static_assert(sizeof(goss_object_result) == 280, "goss_object_result layout is frozen");
_Static_assert(offsetof(goss_object_result, objects) == 24, "goss_object_result layout is frozen");
_Static_assert(offsetof(goss_pet_result, landmarks) == 48, "goss_pet_result layout is frozen");
_Static_assert(sizeof(goss_recording_policy) == 40, "goss_recording_policy layout is frozen");
_Static_assert(sizeof(goss_capture_ui) == 40, "goss_capture_ui layout is frozen");
_Static_assert(offsetof(goss_lens_signals, world_tracking_state) == 8, "goss_lens_signals layout is frozen");
_Static_assert(sizeof(goss_beat_grid) == 48, "goss_beat_grid layout is frozen");
_Static_assert(sizeof(goss_vibe) == 16, "goss_vibe layout is frozen");
_Static_assert(sizeof(goss_shot) == 48, "goss_shot layout is frozen");
_Static_assert(sizeof(goss_edit_template) == 328, "goss_edit_template layout is pinned to ABI compat 2");
_Static_assert(sizeof(goss_autocut_item) == 344, "goss_autocut_item layout is frozen");
_Static_assert(sizeof(goss_autocut_frame) == 88, "goss_autocut_frame layout is pinned to ABI compat 2");
_Static_assert(sizeof(goss_transition_sample) == 24, "goss_transition_sample layout is pinned to ABI compat 2");
_Static_assert(sizeof(goss_export_walk) == 48, "goss_export_walk layout is pinned to ABI compat 2");
_Static_assert(sizeof(goss_project_clip) == 232, "goss_project_clip layout is pinned to ABI compat 2");
_Static_assert(sizeof(goss_timing) == 64, "goss_timing layout is pinned to ABI compat 3");
_Static_assert(sizeof(goss_autocut_sound) == 864, "goss_autocut_sound layout is frozen");
_Static_assert(sizeof(goss_autocut_cut) == 240, "goss_autocut_cut layout is frozen");
_Static_assert(sizeof(goss_autocut_plan) == 48, "goss_autocut_plan layout is frozen");
_Static_assert(sizeof(goss_autocut_model) == 184, "goss_autocut_model layout is frozen");
_Static_assert(sizeof(goss_autocut_translator) == 44, "goss_autocut_translator layout is frozen");
_Static_assert(sizeof(goss_autocut_recognizer) == 28, "goss_autocut_recognizer layout is frozen");
_Static_assert(sizeof(goss_autocut_shot_hint) == 288, "goss_autocut_shot_hint layout is frozen");
_Static_assert(sizeof(goss_autocut_caption) == 248, "goss_autocut_caption layout is frozen");
_Static_assert(sizeof(goss_autocut_caption_span) == 248, "goss_autocut_caption_span layout is frozen");
_Static_assert(offsetof(goss_autocut_model, input_mean) == 92, "goss_autocut_model layout is frozen");
_Static_assert(offsetof(goss_autocut_cut, from_rect) == 56, "goss_autocut_cut layout is frozen");
_Static_assert(offsetof(goss_edit_template, cadence) == 96, "goss_edit_template layout is frozen");
_Static_assert(offsetof(goss_beat_grid, beat_count) == 32, "goss_beat_grid layout is frozen");
_Static_assert(offsetof(goss_lens_signals, blendshapes) == 24, "goss_lens_signals layout is frozen");
_Static_assert(sizeof(goss_mono_mapping) == 20, "goss_mono_mapping layout is frozen");
_Static_assert(sizeof(goss_mono_reading) == 48, "goss_mono_reading layout is frozen");
_Static_assert(sizeof(goss_site_place) == 32, "goss_site_place layout is frozen");
_Static_assert(sizeof(goss_site_change) == 48, "goss_site_change layout is frozen");
#endif

#ifdef __cplusplus
}
#endif

#endif /* GOSSLENS_H */
