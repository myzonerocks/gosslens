//! The Android binding: JNI exports over the goss_ ABI, written in Zig and
//! compiled into the same shared library as the core, so one build system
//! produces the whole .so. The layer holds no logic beyond marshalling;
//! JNIEnv is touched only for the two capabilities Java cannot hand over as
//! plain values: resolving a Surface to its native window and reading a
//! direct buffer address.

const std = @import("std");

/// The widest embedding and the most results one crossing carries. Both match
/// the engine's own bounds, so a caller that fits there fits here.
const max_jni_embedding: usize = 4096;
const max_jni_results: usize = 64;
const abi = @import("abi");
const screen_capture = @import("screen_capture");

const JniEnv = opaque {};
const jobject = ?*anyopaque;

extern fn ANativeWindow_fromSurface(env: *JniEnv, surface: jobject) ?*anyopaque;
extern fn AHardwareBuffer_fromHardwareBuffer(env: *JniEnv, hardware_buffer: jobject) ?*anyopaque;
extern fn ANativeWindow_release(window: ?*anyopaque) void;

// JNIEnv points at a pointer to the JNI function table. Only one entry is
// used: GetDirectBufferAddress, index 230 in the JNI specification.
fn getDirectBufferAddress(env: *JniEnv, buffer: jobject) ?[*]u8 {
    const table: *align(1) const [*]const ?*const anyopaque = @ptrCast(env);
    const entry = table.*[230] orelse return null;
    const call: *const fn (*JniEnv, jobject) callconv(.c) ?[*]u8 = @ptrCast(@alignCast(entry));
    return call(env, buffer);
}

export fn Java_com_gosslens_Gosslens_nativeAbiVersion(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @bitCast(abi.goss_abi_version());
}

export fn Java_com_gosslens_Gosslens_nativeAbiCompat(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_abi_compat());
}

export fn Java_com_gosslens_Gosslens_nativeAbiCheck(env: *JniEnv, cls: jobject, caller_version: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_abi_check(@bitCast(caller_version)));
}

/// The manifest arrives in a direct buffer, the way every other byte payload does
/// here, so nothing is copied to ask the question.
export fn Java_com_gosslens_Gosslens_nativeLensCapabilitiesMissing(env: *JniEnv, cls: jobject, manifest_buffer: jobject, manifest_len: i32) i64 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, manifest_buffer) orelse return -1;
    var missing: u64 = 0;
    if (abi.goss_lens_capabilities_missing(bytes, @intCast(@max(manifest_len, 0)), &missing) != .ok) return -1;
    return @bitCast(missing);
}

export fn Java_com_gosslens_Gosslens_nativeCapabilities(env: *JniEnv, cls: jobject) i64 {
    _ = env;
    _ = cls;
    return @bitCast(abi.goss_capabilities());
}

export fn Java_com_gosslens_Gosslens_nativeEngineCreate(env: *JniEnv, cls: jobject, texture_pool_capacity: i32, staging_pool_capacity: i32) i64 {
    _ = env;
    _ = cls;
    // Negative capacities mean no config was given; the core's own
    // defaults apply, the same as passing null from C.
    var config: abi.EngineConfig = undefined;
    var config_ptr: ?*const abi.EngineConfig = null;
    if (texture_pool_capacity >= 0 and staging_pool_capacity >= 0) {
        config = .{ .texture_pool_capacity = @intCast(texture_pool_capacity), .staging_pool_capacity = @intCast(staging_pool_capacity) };
        config_ptr = &config;
    }
    var engine: ?*abi.Engine = null;
    if (abi.goss_engine_create(config_ptr, @ptrCast(&engine)) != .ok) return 0;
    return @bitCast(@as(u64, @intFromPtr(engine.?)));
}

export fn Java_com_gosslens_Gosslens_nativeEngineDestroy(env: *JniEnv, cls: jobject, engine: i64) void {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return;
    // The window reference outlives the renderer teardown inside destroy,
    // then this engine's own reference is dropped - never another's.
    const window = e.attached_window;
    e.attached_window = null;
    abi.goss_engine_destroy(e);
    if (window) |w| ANativeWindow_release(w);
}

fn engineFromHandle(handle: i64) ?*abi.Engine {
    if (handle == 0) return null;
    return @ptrFromInt(@as(usize, @intCast(handle)));
}

fn sessionFromHandle(handle: i64) ?*abi.Session {
    if (handle == 0) return null;
    return @ptrFromInt(@as(usize, @intCast(handle)));
}

export fn Java_com_gosslens_Gosslens_nativeInitRenderer(env: *JniEnv, cls: jobject, engine: i64, surface: jobject, width: i32, height: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    // Mirror the core's re-init refusal before touching window references:
    // a live renderer keeps using the window already attached, so that
    // reference must not be released or replaced on a refused call.
    if (e.renderer != null) return @backingInt(abi.Status.invalid_argument);
    const window = ANativeWindow_fromSurface(env, surface) orelse return @backingInt(abi.Status.invalid_argument);
    // fromSurface takes a reference each call; the one held for a prior
    // surface goes back before the new one lands in its slot.
    if (e.attached_window) |previous| ANativeWindow_release(previous);
    e.attached_window = window;
    var desc: abi.RendererDesc = .{
        .native_window_handle = window,
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
    };
    const status = abi.goss_engine_init_renderer(e, &desc);
    if (status != .ok) {
        // A failed init leaves no renderer holding the window; the
        // reference goes back rather than waiting for engine destroy.
        e.attached_window = null;
        ANativeWindow_release(window);
    }
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeResize(env: *JniEnv, cls: jobject, engine: i64, width: i32, height: i32) void {
    _ = env;
    _ = cls;
    abi.goss_engine_resize(engineFromHandle(engine), @intCast(@max(width, 0)), @intCast(@max(height, 0)));
}

export fn Java_com_gosslens_Gosslens_nativeRequestScreenshot(env: *JniEnv, cls: jobject, engine: i64, path_buffer: jobject, path_len: i32) i32 {
    _ = cls;
    const path = getDirectBufferAddress(env, path_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_request_screenshot(engineFromHandle(engine), path, @intCast(@max(path_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeRenderFrame(env: *JniEnv, cls: jobject, engine: i64, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_engine_render_frame(engineFromHandle(engine), sessionFromHandle(session)));
}

/// Compiles a prompt into a GLF manifest: pass a null out buffer (or zero
/// capacity) to write the length into len_buffer and probe, then again with a
/// buffer that fits. len_buffer is eight bytes holding the size_t out length.
export fn Java_com_gosslens_Gosslens_nativeCompilePrompt(env: *JniEnv, cls: jobject, engine: i64, prompt_buffer: jobject, prompt_len: i32, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const prompt = getDirectBufferAddress(env, prompt_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_compile_prompt(engineFromHandle(engine), @ptrCast(prompt), @intCast(@max(prompt_len, 0)), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeGenerateSong(env: *JniEnv, cls: jobject, engine: i64, prompt_buffer: jobject, prompt_len: i32, sample_rate: i32, seed: i32, bars: i32, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const prompt = getDirectBufferAddress(env, prompt_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_engine_generate_song(engineFromHandle(engine), @ptrCast(prompt), @intCast(@max(prompt_len, 0)), @intCast(@max(sample_rate, 0)), @bitCast(seed), @intCast(@max(bars, 0)), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeScanBarcode(env: *JniEnv, cls: jobject, engine: i64, lum_buffer: jobject, width: i32, height: i32, out_buffer: jobject) i32 {
    _ = cls;
    const lum = getDirectBufferAddress(env, lum_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_scan_barcode(engineFromHandle(engine), @ptrCast(lum), @intCast(@max(width, 0)), @intCast(@max(height, 0)), @ptrCast(out)));
}

export fn Java_com_gosslens_Gosslens_nativeScanQr(env: *JniEnv, cls: jobject, engine: i64, lum_buffer: jobject, width: i32, height: i32, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const lum = getDirectBufferAddress(env, lum_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_engine_scan_qr(engineFromHandle(engine), @ptrCast(lum), @intCast(@max(width, 0)), @intCast(@max(height, 0)), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeGenerateQr(env: *JniEnv, cls: jobject, engine: i64, payload_buffer: jobject, payload_len: i32, module_scale: i32, quiet_modules: i32, out_buffer: jobject, out_capacity: i64, dim_buffer: jobject) i32 {
    _ = cls;
    const payload = getDirectBufferAddress(env, payload_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const dim_bytes = getDirectBufferAddress(env, dim_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_dim: *align(1) u32 = @ptrCast(dim_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var dim: u32 = 0;
    const status = abi.goss_engine_generate_qr(engineFromHandle(engine), @ptrCast(payload), @intCast(@max(payload_len, 0)), @intCast(@max(module_scale, 0)), @intCast(@max(quiet_modules, 0)), out, @intCast(@max(out_capacity, 0)), &dim);
    out_dim.* = dim;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeMediaSearch(env: *JniEnv, cls: jobject, engine: i64, corpus_buffer: jobject, count: i32, dim: i32, query_buffer: jobject, k: i32, indices_buffer: jobject, scores_buffer: jobject, count_buffer: jobject) i32 {
    _ = cls;
    const corpus = getDirectBufferAddress(env, corpus_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const query = getDirectBufferAddress(env, query_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const indices = getDirectBufferAddress(env, indices_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const scores = getDirectBufferAddress(env, scores_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const count_bytes = getDirectBufferAddress(env, count_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_count: *align(1) u32 = @ptrCast(count_bytes);
    var written: u32 = 0;
    const status = abi.goss_engine_media_search(engineFromHandle(engine), @ptrCast(@alignCast(corpus)), @intCast(@max(count, 0)), @intCast(@max(dim, 0)), @ptrCast(@alignCast(query)), @intCast(@max(k, 0)), @ptrCast(@alignCast(indices)), @ptrCast(@alignCast(scores)), &written);
    out_count.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeSealMedia(env: *JniEnv, cls: jobject, key_buffer: jobject, nonce_buffer: jobject, plaintext_buffer: jobject, plaintext_len: i32, aad_buffer: jobject, aad_len: i32, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const key = getDirectBufferAddress(env, key_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const nonce = getDirectBufferAddress(env, nonce_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_seal_media(@ptrCast(key), @ptrCast(nonce), getDirectBufferAddress(env, plaintext_buffer), @intCast(@max(plaintext_len, 0)), getDirectBufferAddress(env, aad_buffer), @intCast(@max(aad_len, 0)), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeOpenMedia(env: *JniEnv, cls: jobject, key_buffer: jobject, nonce_buffer: jobject, sealed_buffer: jobject, sealed_len: i32, aad_buffer: jobject, aad_len: i32, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const key = getDirectBufferAddress(env, key_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const nonce = getDirectBufferAddress(env, nonce_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const sealed = getDirectBufferAddress(env, sealed_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_open_media(@ptrCast(key), @ptrCast(nonce), @ptrCast(sealed), @intCast(@max(sealed_len, 0)), getDirectBufferAddress(env, aad_buffer), @intCast(@max(aad_len, 0)), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeBestTake(env: *JniEnv, cls: jobject, engine: i64, frames_buffer: jobject, frame_stride: i64, count: i32, width: i32, height: i32, openness_buffer: jobject, openness_weight: f32, index_buffer: jobject) i32 {
    _ = cls;
    const frames = getDirectBufferAddress(env, frames_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const index_bytes = getDirectBufferAddress(env, index_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_index: *align(1) u32 = @ptrCast(index_bytes);
    const openness: ?[*]const f32 = if (getDirectBufferAddress(env, openness_buffer)) |o| @ptrCast(@alignCast(o)) else null;
    var index: u32 = 0;
    const status = abi.goss_engine_best_take(engineFromHandle(engine), frames, @intCast(@max(frame_stride, 0)), @intCast(@max(count, 0)), @intCast(@max(width, 0)), @intCast(@max(height, 0)), openness, openness_weight, &index);
    out_index.* = index;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeMusicAddReference(env: *JniEnv, cls: jobject, engine: i64, track_id: i32, samples_buffer: jobject, frame_count: i32, sample_rate: i32, channels: i32) i32 {
    _ = cls;
    const samples = getDirectBufferAddress(env, samples_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_music_add_reference(engineFromHandle(engine), @bitCast(track_id), @ptrCast(@alignCast(samples)), @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeMusicClearReferences(env: *JniEnv, cls: jobject, engine: i64) void {
    _ = env;
    _ = cls;
    abi.goss_engine_music_clear_references(engineFromHandle(engine));
}

export fn Java_com_gosslens_Gosslens_nativeMusicIdentify(env: *JniEnv, cls: jobject, engine: i64, samples_buffer: jobject, frame_count: i32, sample_rate: i32, channels: i32, min_votes: i32, out_buffer: jobject) i32 {
    _ = cls;
    const samples = getDirectBufferAddress(env, samples_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[2]u32 = @ptrCast(@alignCast(out_bytes));
    var track_id: u32 = 0;
    var votes: u32 = 0;
    const rc = abi.goss_engine_music_identify(engineFromHandle(engine), @ptrCast(@alignCast(samples)), @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0)), @intCast(@max(min_votes, 0)), &track_id, &votes);
    if (rc == .ok) {
        out[0] = track_id;
        out[1] = votes;
    }
    return @backingInt(rc);
}

export fn Java_com_gosslens_Gosslens_nativeChainReport(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    // A direct buffer carries no alignment promise, so the ABI writes aligned locals that are
    // copied out afterwards.
    var ready: u32 = 0;
    var total: u32 = 0;
    var beauty: u32 = 0;
    const status = abi.goss_session_chain_report(sessionFromHandle(session), &ready, &total, &beauty);
    const out: *align(1) [3]u32 = @ptrCast(out_bytes);
    out.* = .{ ready, total, beauty };
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeReadReconstruction(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity: i32, count_buffer: jobject) i32 {
    _ = cls;
    const count_bytes = getDirectBufferAddress(env, count_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: ?[*]f32 = if (capacity > 0) @ptrCast(@alignCast(getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument))) else null;
    var count: u32 = 0;
    const status = abi.goss_session_read_reconstruction(sessionFromHandle(session), out, @intCast(@max(capacity, 0)), &count);
    const out_count: *align(1) u32 = @ptrCast(count_bytes);
    out_count.* = count;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeWriteReconstruction(env: *JniEnv, cls: jobject, session: i64, buffer: jobject, count: i32) i32 {
    _ = cls;
    if (count <= 0) return @backingInt(abi.goss_session_write_reconstruction(sessionFromHandle(session), null, 0));
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_write_reconstruction(sessionFromHandle(session), @ptrCast(@alignCast(bytes)), @intCast(count)));
}

/// The engine and session reports as raw structs in a direct buffer, so Kotlin
/// reads one crossing and decodes the fields it wants.
export fn Java_com_gosslens_Gosslens_nativeEngineReport(env: *JniEnv, cls: jobject, engine: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    // Filled on the stack at the struct's own alignment, then copied out as bytes.
    // A direct ByteBuffer's address carries no alignment the type system can see,
    // and casting to an aligned pointer is a claim rather than a fact.
    var report: abi.EngineReport = undefined;
    const status = abi.goss_engine_read_report(engineFromHandle(engine), &report);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.EngineReport)], std.mem.asBytes(&report));
    return @backingInt(status);
}

/// The operators a model needs and this build lacks, written into a direct
/// buffer as newline-separated names. The return is the full byte count, so a
/// short buffer is a known truncation.
export fn Java_com_gosslens_Gosslens_nativeMlOpSupport(env: *JniEnv, cls: jobject, model: jobject, model_len: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    if (model_len <= 0 or capacity < 0) return -1;
    const model_bytes = getDirectBufferAddress(env, model) orelse return -1;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var written: usize = 0;
    const status = abi.goss_ml_op_support(model_bytes, @intCast(model_len), out_bytes, @intCast(capacity), &written);
    if (status != .ok and status != .again) return -1;
    return @intCast(written);
}

/// MediaProjection's consent dialog is the app's to show: only an Activity can
/// receive the answer, so the SDK drives the grant and tells the engine here what
/// it was given. Nothing is capturable before this, which is the flow rather than
/// a limitation.
export fn Java_com_gosslens_Gosslens_nativeScreenGrant(env: *JniEnv, cls: jobject, width: f32, height: f32, density: f32, label: jobject, label_len: i32) i32 {
    _ = cls;
    var name: []const u8 = &.{};
    if (label_len > 0) {
        if (getDirectBufferAddress(env, label)) |bytes| name = bytes[0..@intCast(label_len)];
    }
    screen_capture.setGranted(width, height, density, name);
    return @backingInt(abi.Status.ok);
}

export fn Java_com_gosslens_Gosslens_nativeScreenRevoke(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    screen_capture.clearGranted();
    return @backingInt(abi.Status.ok);
}

/// One frame off the ImageReader the SDK's virtual display writes into. The bytes
/// stay the caller's until the next offer, which is the same latest-wins
/// discipline every other source uses.
export fn Java_com_gosslens_Gosslens_nativeScreenFrame(env: *JniEnv, cls: jobject, pixels: jobject, width: i32, height: i32, stride: i32, timestamp_us: i64) i32 {
    _ = cls;
    if (width <= 0 or height <= 0 or stride <= 0) return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, pixels) orelse return @backingInt(abi.Status.invalid_argument);
    const total: usize = @as(usize, @intCast(stride)) * @as(usize, @intCast(height));
    screen_capture.offerFrame(bytes[0..total], @intCast(width), @intCast(height), @intCast(stride), timestamp_us);
    return @backingInt(abi.Status.ok);
}

/// Screen capture through the same ABI every other client uses.
export fn Java_com_gosslens_Gosslens_nativeScreenCount(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    var count: u32 = 0;
    if (abi.goss_engine_screen_count(engineFromHandle(engine), &count) != .ok) return 0;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeScreenAt(env: *JniEnv, cls: jobject, engine: i64, index: i32, out_buffer: jobject) i32 {
    _ = cls;
    if (index < 0) return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var surface: abi.ScreenSurface = undefined;
    const status = abi.goss_engine_screen_at(engineFromHandle(engine), @intCast(index), &surface);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.ScreenSurface)], std.mem.asBytes(&surface));
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeScreenTitle(env: *JniEnv, cls: jobject, engine: i64, index: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    if (index < 0 or capacity < 0) return -1;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var written: usize = 0;
    const status = abi.goss_engine_screen_title(engineFromHandle(engine), @intCast(index), out_bytes, @intCast(capacity), &written);
    if (status != .ok and status != .again) return -1;
    return @intCast(written);
}

export fn Java_com_gosslens_Gosslens_nativeOpenScreen(env: *JniEnv, cls: jobject, session: i64, surface_id: i64, scale: f32) i32 {
    _ = env;
    _ = cls;
    var screen: u32 = 0;
    if (abi.goss_session_open_screen(sessionFromHandle(session), @bitCast(surface_id), scale, &screen) != .ok) return -1;
    return @intCast(screen);
}

export fn Java_com_gosslens_Gosslens_nativeCloseScreen(env: *JniEnv, cls: jobject, session: i64, screen: i32) i32 {
    _ = env;
    _ = cls;
    if (screen < 0) return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_close_screen(sessionFromHandle(session), @intCast(screen)));
}

export fn Java_com_gosslens_Gosslens_nativeStepScreen(env: *JniEnv, cls: jobject, session: i64, screen: i32, name: jobject, name_len: i32) i32 {
    _ = cls;
    if (screen < 0) return @backingInt(abi.Status.invalid_argument);
    const source = if (name_len > 0) getDirectBufferAddress(env, name) else null;
    return @backingInt(abi.goss_session_step_screen(
        sessionFromHandle(session),
        @intCast(screen),
        source,
        if (name_len > 0) @intCast(name_len) else 0,
    ));
}

/// Six floats out: logical, pixel and desktop, in that order.
export fn Java_com_gosslens_Gosslens_nativeScreenPoint(env: *JniEnv, cls: jobject, session: i64, screen: i32, x: f32, y: f32, out_buffer: jobject) i32 {
    _ = cls;
    if (screen < 0) return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var logical: [2]f32 = undefined;
    var pixel: [2]f32 = undefined;
    var desktop: [2]f32 = undefined;
    const status = abi.goss_session_screen_point(sessionFromHandle(session), @intCast(screen), x, y, &logical, &pixel, &desktop);
    if (status == .ok) {
        @memcpy(out_bytes[0..8], std.mem.asBytes(&logical));
        @memcpy(out_bytes[8..16], std.mem.asBytes(&pixel));
        @memcpy(out_bytes[16..24], std.mem.asBytes(&desktop));
    }
    return @backingInt(status);
}

/// The scope in force. Sections in the low word and verbs in the high, so one
/// crossing reads both.
export fn Java_com_gosslens_Gosslens_nativeSetScope(env: *JniEnv, cls: jobject, session: i64, sections: i32, verbs: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_scope(sessionFromHandle(session), @bitCast(sections), @bitCast(verbs)));
}

export fn Java_com_gosslens_Gosslens_nativeScope(env: *JniEnv, cls: jobject, session: i64) i64 {
    _ = env;
    _ = cls;
    var sections: u32 = 0;
    var verbs: u32 = 0;
    if (abi.goss_session_scope(sessionFromHandle(session), &sections, &verbs) != .ok) return 0;
    return @bitCast((@as(u64, verbs) << 32) | sections);
}

/// The memory plane. Embeddings and results cross in direct buffers, so a query
/// is one crossing rather than one per result.
export fn Java_com_gosslens_Gosslens_nativeMemoryOpen(env: *JniEnv, cls: jobject, session: i64, dim: i32, max_entries: i32) i32 {
    _ = env;
    _ = cls;
    if (dim <= 0 or max_entries < 0) return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_memory_open(sessionFromHandle(session), @intCast(dim), @intCast(max_entries)));
}

export fn Java_com_gosslens_Gosslens_nativeMemoryClose(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_memory_close(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeMemoryRemember(env: *JniEnv, cls: jobject, session: i64, id: i64, embedding: jobject, dim: i32) i32 {
    _ = cls;
    if (dim <= 0) return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, embedding) orelse return @backingInt(abi.Status.invalid_argument);
    // A direct buffer's address carries no alignment the type system can see, so
    // the floats are copied to the stack rather than cast in place.
    var values: [max_jni_embedding]f32 = undefined;
    const n: usize = @intCast(@min(dim, @as(i32, @intCast(values.len))));
    @memcpy(std.mem.sliceAsBytes(values[0..n]), bytes[0 .. n * @sizeOf(f32)]);
    return @backingInt(abi.goss_session_memory_remember(sessionFromHandle(session), @bitCast(id), &values, @intCast(n)));
}

export fn Java_com_gosslens_Gosslens_nativeMemoryForget(env: *JniEnv, cls: jobject, session: i64, id: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_memory_forget(sessionFromHandle(session), @bitCast(id)));
}

/// Ids and scores land in one buffer, eight bytes then four per result, so the
/// whole answer is one crossing. Returns the count, or -1 on a refusal.
export fn Java_com_gosslens_Gosslens_nativeMemorySearch(env: *JniEnv, cls: jobject, session: i64, query: jobject, dim: i32, k: i32, out_buffer: jobject) i32 {
    _ = cls;
    if (dim <= 0 or k <= 0) return -1;
    const query_bytes = getDirectBufferAddress(env, query) orelse return -1;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var values: [max_jni_embedding]f32 = undefined;
    const n: usize = @intCast(@min(dim, @as(i32, @intCast(values.len))));
    @memcpy(std.mem.sliceAsBytes(values[0..n]), query_bytes[0 .. n * @sizeOf(f32)]);

    var ids: [max_jni_results]u64 = undefined;
    var scores: [max_jni_results]f32 = undefined;
    const want: u32 = @intCast(@min(k, @as(i32, @intCast(ids.len))));
    var count: u32 = 0;
    if (abi.goss_session_memory_search(sessionFromHandle(session), &values, @intCast(n), want, &ids, &scores, &count) != .ok) return -1;
    for (0..count) |i| {
        @memcpy(out_bytes[i * 12 ..][0..8], std.mem.asBytes(&ids[i]));
        @memcpy(out_bytes[i * 12 + 8 ..][0..4], std.mem.asBytes(&scores[i]));
    }
    return @intCast(count);
}

/// Count in the low word and bytes in the high, so one crossing answers both.
export fn Java_com_gosslens_Gosslens_nativeMemoryStats(env: *JniEnv, cls: jobject, session: i64) i64 {
    _ = env;
    _ = cls;
    var count: u32 = 0;
    var bytes: u64 = 0;
    if (abi.goss_session_memory_stats(sessionFromHandle(session), &count, &bytes) != .ok) return 0;
    return @bitCast((@as(u64, @intCast(@min(bytes, std.math.maxInt(u32)))) << 32) | count);
}

export fn Java_com_gosslens_Gosslens_nativeMemorySave(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    if (capacity < 0) return -1;
    const out_bytes = if (capacity == 0) null else getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_memory_save(sessionFromHandle(session), out_bytes, @intCast(capacity), &written);
    if (status != .ok and status != .again) return -1;
    return @intCast(written);
}

/// Every snapshot section this build writes, so a caller passes the engine's own
/// answer rather than a mask it wrote by hand.
export fn Java_com_gosslens_Gosslens_nativePerceptionSelectAll(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @bitCast(abi.goss_perception_select_all());
}

/// The memory sealed under a host key. The key and the nonce arrive in direct
/// buffers so neither is copied into a Java array on the way.
export fn Java_com_gosslens_Gosslens_nativeMemorySaveSealed(env: *JniEnv, cls: jobject, session: i64, key: jobject, nonce: jobject, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    if (capacity < 0) return -1;
    const key_bytes = getDirectBufferAddress(env, key) orelse return -1;
    const nonce_bytes = getDirectBufferAddress(env, nonce) orelse return -1;
    const out_bytes = if (capacity == 0) null else getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_memory_save_sealed(
        sessionFromHandle(session),
        @ptrCast(key_bytes),
        @ptrCast(nonce_bytes),
        out_bytes,
        @intCast(capacity),
        &written,
    );
    if (status != .ok and status != .again) return -1;
    return @intCast(written);
}

export fn Java_com_gosslens_Gosslens_nativeMemoryLoadSealed(env: *JniEnv, cls: jobject, session: i64, key: jobject, bytes: jobject, len: i32) i32 {
    _ = cls;
    if (len <= 0) return @backingInt(abi.Status.invalid_argument);
    const key_bytes = getDirectBufferAddress(env, key) orelse return @backingInt(abi.Status.invalid_argument);
    const data = getDirectBufferAddress(env, bytes) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_memory_load_sealed(sessionFromHandle(session), @ptrCast(key_bytes), data, @intCast(len)));
}

export fn Java_com_gosslens_Gosslens_nativeMemoryLoad(env: *JniEnv, cls: jobject, session: i64, bytes: jobject, len: i32) i32 {
    _ = cls;
    if (len <= 0) return @backingInt(abi.Status.invalid_argument);
    const data = getDirectBufferAddress(env, bytes) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_memory_load(sessionFromHandle(session), data, @intCast(len)));
}

/// The text rail: the models arrive as direct buffers so nothing large is
/// copied across the crossing, and the readings come back the same way.
export fn Java_com_gosslens_Gosslens_nativeEnableText(env: *JniEnv, cls: jobject, session: i64, detector: jobject, detector_len: i32, recognizer: jobject, recognizer_len: i32, dictionary: jobject, dictionary_len: i32, detect_side: i32) i32 {
    _ = cls;
    if (detector_len <= 0) return @backingInt(abi.Status.invalid_argument);
    const det = getDirectBufferAddress(env, detector) orelse return @backingInt(abi.Status.invalid_argument);
    const rec = if (recognizer_len > 0) getDirectBufferAddress(env, recognizer) else null;
    const dict = if (dictionary_len > 0) getDirectBufferAddress(env, dictionary) else null;
    return @backingInt(abi.goss_session_enable_text(
        sessionFromHandle(session),
        det,
        @intCast(detector_len),
        rec,
        if (recognizer_len > 0) @intCast(recognizer_len) else 0,
        dict,
        if (dictionary_len > 0) @intCast(dictionary_len) else 0,
        @intCast(@max(detect_side, 0)),
    ));
}

export fn Java_com_gosslens_Gosslens_nativeDisableText(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_disable_text(sessionFromHandle(session)));
}

/// Live count in the low word and refused in the high, so one crossing answers
/// both without a second buffer.
export fn Java_com_gosslens_Gosslens_nativeTextCount(env: *JniEnv, cls: jobject, session: i64) i64 {
    _ = env;
    _ = cls;
    var live: u32 = 0;
    var refused: u64 = 0;
    if (abi.goss_session_text_count(sessionFromHandle(session), &live, &refused) != .ok) return 0;
    return @bitCast((@as(u64, @intCast(@min(refused, std.math.maxInt(u32)))) << 32) | live);
}

export fn Java_com_gosslens_Gosslens_nativeTextAt(env: *JniEnv, cls: jobject, session: i64, index: i32, out_buffer: jobject) i32 {
    _ = cls;
    if (index < 0) return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var entry: abi.TextEntry = undefined;
    const status = abi.goss_session_text_at(sessionFromHandle(session), @intCast(index), &entry);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.TextEntry)], std.mem.asBytes(&entry));
    return @backingInt(status);
}

/// The reading itself. Returns the byte count, so a short buffer is a known
/// truncation the caller retries at the reported size.
export fn Java_com_gosslens_Gosslens_nativeTextString(env: *JniEnv, cls: jobject, session: i64, index: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    if (index < 0 or capacity < 0) return -1;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var written: usize = 0;
    const status = abi.goss_session_text_string(sessionFromHandle(session), @intCast(index), out_bytes, @intCast(capacity), &written);
    if (status != .ok and status != .again) return -1;
    return @intCast(written);
}

export fn Java_com_gosslens_Gosslens_nativeSessionReport(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var report: abi.SessionReport = undefined;
    const status = abi.goss_session_read_report(sessionFromHandle(session), &report);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.SessionReport)], std.mem.asBytes(&report));
    return @backingInt(status);
}

/// The node diagnostics, flattened into one direct buffer so Kotlin reads the
/// whole report in one crossing rather than three per node: count and lost
/// first, then three u32 per node (graph index, state, reason).
export fn Java_com_gosslens_Gosslens_nativeNodeReports(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity_u32: i32) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    if (capacity_u32 < 2) return @backingInt(abi.Status.invalid_argument);
    const out: [*]align(1) u32 = @ptrCast(out_bytes);
    var count: u32 = 0;
    var lost: u32 = 0;
    const status = abi.goss_session_node_report_count(sessionFromHandle(session), &count, &lost);
    if (status != .ok) return @backingInt(status);
    out[0] = count;
    out[1] = lost;
    const room = (@as(u32, @intCast(capacity_u32)) - 2) / 3;
    const writing = @min(count, room);
    var at: u32 = 0;
    while (at < writing) : (at += 1) {
        var report: abi.NodeReport = undefined;
        if (abi.goss_session_node_report_at(sessionFromHandle(session), at, &report) != .ok) break;
        out[2 + at * 3] = report.node_index;
        out[3 + at * 3] = report.state;
        out[4 + at * 3] = report.reason;
    }
    return @backingInt(abi.Status.ok);
}

/// One node's manifest id as bytes, so Kotlin can name the node a report means.
export fn Java_com_gosslens_Gosslens_nativeNodeReportId(env: *JniEnv, cls: jobject, session: i64, index: i32, out_buffer: jobject, capacity: i32, len_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    if (index < 0 or capacity < 0) return @backingInt(abi.Status.invalid_argument);
    var written: usize = 0;
    const status = abi.goss_session_node_report_id(sessionFromHandle(session), @intCast(index), @ptrCast(out_bytes), @intCast(capacity), &written);
    const out_len: *align(1) u32 = @ptrCast(len_bytes);
    out_len.* = @intCast(written);
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeBeatMap(env: *JniEnv, cls: jobject, engine: i64, samples_buffer: jobject, frame_count: i32, sample_rate: i32, channels: i32, out_buffer: jobject, capacity: i32, count_buffer: jobject) i32 {
    _ = cls;
    const samples = getDirectBufferAddress(env, samples_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const count_bytes = getDirectBufferAddress(env, count_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var count: u32 = 0;
    const times: ?[*]i64 = if (capacity > 0) @ptrCast(@alignCast(getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument))) else null;
    const status = abi.goss_engine_beat_map(engineFromHandle(engine), @ptrCast(@alignCast(samples)), @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0)), times, @intCast(@max(capacity, 0)), &count);
    const out_count: *align(1) u32 = @ptrCast(count_bytes);
    out_count.* = count;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeSetDubbing(env: *JniEnv, cls: jobject, session: i64, enabled: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_dubbing(sessionFromHandle(session), @intCast(@max(enabled, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeCaptionText(env: *JniEnv, cls: jobject, session: i64, node_id_buffer: jobject, node_id_len: i32, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const node_id = getDirectBufferAddress(env, node_id_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_caption_text(sessionFromHandle(session), @ptrCast(node_id), @intCast(@max(node_id_len, 0)), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeCaptionSegment(env: *JniEnv, cls: jobject, session: i64, index: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var seg: abi.CaptionSegment = undefined;
    const status = abi.goss_session_caption_segment(sessionFromHandle(session), @intCast(@max(index, 0)), &seg);
    if (status == .ok) @memcpy(bytes[0..@sizeOf(abi.CaptionSegment)], std.mem.asBytes(&seg));
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeCaptionSegmentText(env: *JniEnv, cls: jobject, session: i64, index: i32, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_caption_segment_text(sessionFromHandle(session), @intCast(@max(index, 0)), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeSessionCreate(env: *JniEnv, cls: jobject, engine: i64, frame_budget_us: i32) i64 {
    _ = env;
    _ = cls;
    // Negative means no config was given; the core's default budget
    // applies, the same as passing null from C.
    var config: abi.SessionConfig = undefined;
    var config_ptr: ?*const abi.SessionConfig = null;
    if (frame_budget_us >= 0) {
        config = .{ .frame_budget_us = @intCast(frame_budget_us), .reserved = 0 };
        config_ptr = &config;
    }
    var session: ?*abi.Session = null;
    if (abi.goss_session_create(engineFromHandle(engine), config_ptr, @ptrCast(&session)) != .ok) return 0;
    return @bitCast(@as(u64, @intFromPtr(session.?)));
}

export fn Java_com_gosslens_Gosslens_nativeDegradeLevel(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return abi.goss_session_degrade_level(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeYuvToRgb(env: *JniEnv, cls: jobject, standard: i32, range: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const matrix: *[16]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_color_yuv_to_rgb(@intCast(@max(standard, 0)), @intCast(@max(range, 0)), matrix));
}

export fn Java_com_gosslens_Gosslens_nativeSolveTwoBoneIk(env: *JniEnv, cls: jobject, in_buffer: jobject, upper_len: f32, lower_len: f32, out_buffer: jobject) i32 {
    _ = cls;
    const in_bytes = getDirectBufferAddress(env, in_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const in_f: *[9]f32 = @ptrCast(@alignCast(in_bytes));
    const out_f: *[6]f32 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_solve_two_bone_ik(in_f[0..3], upper_len, lower_len, in_f[3..6], in_f[6..9], out_f[0..3], out_f[3..6]));
}

export fn Java_com_gosslens_Gosslens_nativeActivateLensFromDirectory(env: *JniEnv, cls: jobject, session: i64, path_buffer: jobject, path_len: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, path_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_activate_lens_from_directory(sessionFromHandle(session), bytes, @intCast(@max(path_len, 0))));
}

/// Zero-copy submission: up to three platform texture handles arrive as plain
/// i64 values, packed into goss_frame_planes; the platform objects behind them
/// must outlive the next rendered frame.
export fn Java_com_gosslens_Gosslens_nativeSubmitFrame(
    env: *JniEnv,
    cls: jobject,
    session: i64,
    plane0: i64,
    plane1: i64,
    plane2: i64,
    plane_count: i32,
    width: i32,
    height: i32,
    pixel_format: i32,
    flags: i32,
    color_standard: i32,
    color_range: i32,
    timestamp_us: i64,
) i32 {
    _ = env;
    _ = cls;
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = @intCast(@max(pixel_format, 0)),
        .color_standard = @intCast(@max(color_standard, 0)),
        .color_range = @intCast(@max(color_range, 0)),
        .flags = @bitCast(flags),
        .timestamp_us = timestamp_us,
    };
    var planes: abi.FramePlanes = .{
        .plane_count = @intCast(@max(plane_count, 0)),
        .reserved = 0,
        .planes = .{ @bitCast(plane0), @bitCast(plane1), @bitCast(plane2) },
    };
    return @backingInt(abi.goss_session_submit_frame(sessionFromHandle(session), &desc, &planes));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitFrameRgbaCopy(env: *JniEnv, cls: jobject, session: i64, rgba_buffer: jobject, stride: i32, width: i32, height: i32, pixel_format: i32, flags: i32, timestamp_us: i64) i32 {
    _ = cls;
    const rgba = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = @intCast(@max(pixel_format, 0)),
        .color_standard = 0,
        .color_range = 1,
        .flags = @bitCast(flags),
        .timestamp_us = timestamp_us,
    };
    return @backingInt(abi.goss_session_submit_frame_rgba_copy(sessionFromHandle(session), &desc, rgba, @intCast(@max(stride, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetMonoMapping(env: *JniEnv, cls: jobject, session: i64, palette: i32, span_low: i32, span_high: i32, kelvin_per_count: f32, kelvin_at_zero: f32) i32 {
    _ = env;
    _ = cls;
    const mapping: abi.MonoMapping = .{
        .palette = @intCast(@max(palette, 0)),
        .span_low = @intCast(@max(span_low, 0)),
        .span_high = @intCast(@max(span_high, 0)),
        .kelvin_per_count = kelvin_per_count,
        .kelvin_at_zero = kelvin_at_zero,
    };
    return @backingInt(abi.goss_session_set_mono_mapping(sessionFromHandle(session), &mapping));
}

/// out_buffer is a direct byte buffer holding one goss_mono_reading.
export fn Java_com_gosslens_Gosslens_nativeMonoReading(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const dst: *abi.MonoReading = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_mono_reading(sessionFromHandle(session), dst));
}

export fn Java_com_gosslens_Gosslens_nativeEnableSegmentation(env: *JniEnv, cls: jobject, session: i64, model_buffer: jobject, model_len: i32, threads: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, model_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_segmentation(sessionFromHandle(session), bytes, @intCast(@max(model_len, 0)), threads));
}

/// digest_buffer is a direct byte buffer of the 32-byte SHA-256 digest.
export fn Java_com_gosslens_Gosslens_nativeAllowModelDigest(env: *JniEnv, cls: jobject, session: i64, digest_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, digest_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const digest: *const [32]u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_allow_model_digest(sessionFromHandle(session), digest));
}

export fn Java_com_gosslens_Gosslens_nativeClearModelAllowlist(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_clear_model_allowlist(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeDisableSegmentation(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_segmentation(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeSetSegmentationMask(env: *JniEnv, cls: jobject, session: i64, mask_buffer: jobject, mask_len: i32) i32 {
    _ = cls;
    // mask_len 0 clears the mask; its buffer may be empty or null.
    const mask: ?[*]const f32 = if (mask_len > 0) @ptrCast(@alignCast(getDirectBufferAddress(env, mask_buffer) orelse return @backingInt(abi.Status.invalid_argument))) else null;
    return @backingInt(abi.goss_session_set_segmentation_mask(sessionFromHandle(session), mask, @intCast(@max(mask_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetSegmentationClassMask(env: *JniEnv, cls: jobject, session: i64, channel: i32, mask_buffer: jobject, mask_len: i32) i32 {
    _ = cls;
    const mask: ?[*]const f32 = if (mask_len > 0) @ptrCast(@alignCast(getDirectBufferAddress(env, mask_buffer) orelse return @backingInt(abi.Status.invalid_argument))) else null;
    return @backingInt(abi.goss_session_set_segmentation_class_mask(sessionFromHandle(session), @intCast(@max(channel, 0)), mask, @intCast(@max(mask_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSegmentationChannels(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @bitCast(abi.goss_session_segmentation_channels(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeSetFaceLandmarks(env: *JniEnv, cls: jobject, session: i64, points_buffer: jobject, point_count: i32) i32 {
    _ = cls;
    if (point_count == 0) return @backingInt(abi.goss_session_set_face_landmarks(sessionFromHandle(session), null, 0));
    const bytes = getDirectBufferAddress(env, points_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const points: [*]const f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_set_face_landmarks(sessionFromHandle(session), points, @intCast(@max(point_count, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetBeautyLut(env: *JniEnv, cls: jobject, session: i64, slot: i32, rgba_buffer: jobject, width: i32, height: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba: [*]const u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_set_beauty_lut(sessionFromHandle(session), slot, rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetBeautyMakeupTexture(env: *JniEnv, cls: jobject, session: i64, effect: i32, rgba_buffer: jobject, width: i32, height: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba: [*]const u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_set_beauty_makeup_texture(sessionFromHandle(session), effect, rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

/// data_buffer receives width*height*4 RGBA8 (row 0 first); info_buffer
/// receives {width: u32, height: u32}, the renderer's real size. Debug/test.
export fn Java_com_gosslens_Gosslens_nativeCaptureFrame(env: *JniEnv, cls: jobject, engine: i64, session: i64, data_buffer: jobject, data_capacity: i64, info_buffer: jobject) i32 {
    _ = cls;
    const info_bytes = getDirectBufferAddress(env, info_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const info: *extern struct { width: u32, height: u32 } = @ptrCast(@alignCast(info_bytes));
    const data = getDirectBufferAddress(env, data_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var width: u32 = 0;
    var height: u32 = 0;
    const status = abi.goss_engine_capture_frame(engineFromHandle(engine), sessionFromHandle(session), @ptrCast(data), @intCast(@max(data_capacity, 0)), &width, &height);
    info.width = width;
    info.height = height;
    return @backingInt(status);
}

/// info_buffer receives {encoded_len: u64, width: u32, height: u32}; a
/// too-small data buffer still fills it for the caller to retry with the
/// exact size, the same probe contract nativeCapturePhoto follows.
export fn Java_com_gosslens_Gosslens_nativeCapturePhotoAs(env: *JniEnv, cls: jobject, engine: i64, session: i64, format: i32, quality: i32, data_buffer: jobject, data_capacity: i64, info_buffer: jobject) i32 {
    _ = cls;
    const info_bytes = getDirectBufferAddress(env, info_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const info: *extern struct { encoded_len: u64, width: u32, height: u32 } = @ptrCast(@alignCast(info_bytes));
    const data = getDirectBufferAddress(env, data_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var encoded_len: usize = 0;
    var width: u32 = 0;
    var height: u32 = 0;
    const status = abi.goss_engine_capture_photo_as(engineFromHandle(engine), sessionFromHandle(session), @intCast(@max(format, 0)), @intCast(@max(quality, 0)), @ptrCast(data), @intCast(@max(data_capacity, 0)), &encoded_len, &width, &height);
    info.encoded_len = encoded_len;
    info.width = width;
    info.height = height;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeRenderToLiveTexture(env: *JniEnv, cls: jobject, engine: i64, session: i64, native_handle: i64, width: i32, height: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_engine_render_to_live_texture(engineFromHandle(engine), sessionFromHandle(session), @bitCast(native_handle), @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeReleaseLiveTexture(env: *JniEnv, cls: jobject, engine: i64, native_handle: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_engine_release_live_texture(engineFromHandle(engine), @bitCast(native_handle)));
}

export fn Java_com_gosslens_Gosslens_nativePhysicsHairRemove(env: *JniEnv, cls: jobject, session: i64, hair_id: i32) i32 {
    _ = env;
    _ = cls;
    if (hair_id < 0) return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_physics_hair_remove(sessionFromHandle(session), @intCast(hair_id)));
}

export fn Java_com_gosslens_Gosslens_nativeSessionDestroy(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_destroy(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitFrameCopy(
    env: *JniEnv,
    cls: jobject,
    session: i64,
    y_buffer: jobject,
    y_stride: i32,
    uv_buffer: jobject,
    uv_stride: i32,
    width: i32,
    height: i32,
    flags: i32,
    color_standard: i32,
    color_range: i32,
    timestamp_us: i64,
) i32 {
    _ = cls;
    const y = getDirectBufferAddress(env, y_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const uv = getDirectBufferAddress(env, uv_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = 0,
        .color_standard = @intCast(@max(color_standard, 0)),
        .color_range = @intCast(@max(color_range, 0)),
        .flags = @bitCast(flags),
        .timestamp_us = timestamp_us,
    };
    return @backingInt(abi.goss_session_submit_frame_copy(sessionFromHandle(session), &desc, y, @intCast(@max(y_stride, 0)), uv, @intCast(@max(uv_stride, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitFrameBracket(env: *JniEnv, cls: jobject, session: i64, y_buffer: jobject, y_stride: i32, uv_buffer: jobject, uv_stride: i32, width: i32, height: i32, color_standard: i32, color_range: i32, timestamp_us: i64) i32 {
    _ = cls;
    const y = getDirectBufferAddress(env, y_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const uv = getDirectBufferAddress(env, uv_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = 0,
        .color_standard = @intCast(@max(color_standard, 0)),
        .color_range = @intCast(@max(color_range, 0)),
        .flags = 0,
        .timestamp_us = timestamp_us,
    };
    return @backingInt(abi.goss_session_submit_frame_bracket(sessionFromHandle(session), &desc, y, @intCast(@max(y_stride, 0)), uv, @intCast(@max(uv_stride, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitFrameBracketRgba(env: *JniEnv, cls: jobject, session: i64, rgba_buffer: jobject, width: i32, height: i32) i32 {
    _ = cls;
    const rgba = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_submit_frame_bracket_rgba(sessionFromHandle(session), rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitHardwareBuffer(
    env: *JniEnv,
    cls: jobject,
    session: i64,
    hardware_buffer: jobject,
    width: i32,
    height: i32,
    flags: i32,
    color_standard: i32,
    color_range: i32,
    timestamp_us: i64,
) i32 {
    _ = cls;
    const buffer = AHardwareBuffer_fromHardwareBuffer(env, hardware_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = 0,
        .color_standard = @intCast(@max(color_standard, 0)),
        .color_range = @intCast(@max(color_range, 0)),
        .flags = @bitCast(flags),
        .timestamp_us = timestamp_us,
    };
    return @backingInt(abi.goss_session_submit_hardware_buffer(sessionFromHandle(session), &desc, buffer));
}

/// The same import for a named composite source, so a second camera or a screen
/// reaches the compositor without a full RGBA copy.
export fn Java_com_gosslens_Gosslens_nativeSubmitSourceHardwareBuffer(
    env: *JniEnv,
    cls: jobject,
    session: i64,
    name_buffer: jobject,
    name_len: i32,
    hardware_buffer: jobject,
    width: i32,
    height: i32,
    flags: i32,
    color_standard: i32,
    color_range: i32,
    timestamp_us: i64,
) i32 {
    _ = cls;
    const name_bytes = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    if (name_len <= 0) return @backingInt(abi.Status.invalid_argument);
    const buffer = AHardwareBuffer_fromHardwareBuffer(env, hardware_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = 0,
        .color_standard = @intCast(@max(color_standard, 0)),
        .color_range = @intCast(@max(color_range, 0)),
        .flags = @bitCast(flags),
        .timestamp_us = timestamp_us,
    };
    return @backingInt(abi.goss_session_submit_source_hardware_buffer(
        sessionFromHandle(session),
        @ptrCast(name_bytes),
        @intCast(name_len),
        &desc,
        buffer,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeEnableFaceTracking(env: *JniEnv, cls: jobject, session: i64, task_buffer: jobject, task_len: i32, threads: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, task_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_face_tracking(sessionFromHandle(session), bytes, @intCast(@max(task_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDisableFaceTracking(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_face_tracking(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeTrackFrame(
    env: *JniEnv,
    cls: jobject,
    session: i64,
    y_buffer: jobject,
    y_stride: i32,
    uv_buffer: jobject,
    uv_stride: i32,
    width: i32,
    height: i32,
    color_standard: i32,
    color_range: i32,
    flags: i32,
    timestamp_us: i64,
) i32 {
    _ = cls;
    const y = getDirectBufferAddress(env, y_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const uv = getDirectBufferAddress(env, uv_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = 0,
        .color_standard = @intCast(@max(color_standard, 0)),
        .color_range = @intCast(@max(color_range, 0)),
        .flags = @bitCast(flags),
        .timestamp_us = timestamp_us,
    };
    return @backingInt(abi.goss_session_track_frame(sessionFromHandle(session), &desc, y, @intCast(@max(y_stride, 0)), uv, @intCast(@max(uv_stride, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitAvatarSource(
    env: *JniEnv,
    cls: jobject,
    session: i64,
    y_buffer: jobject,
    y_stride: i32,
    uv_buffer: jobject,
    uv_stride: i32,
    width: i32,
    height: i32,
    color_standard: i32,
    color_range: i32,
    timestamp_us: i64,
) i32 {
    _ = cls;
    const y = getDirectBufferAddress(env, y_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const uv = getDirectBufferAddress(env, uv_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .pixel_format = 0,
        .color_standard = @intCast(@max(color_standard, 0)),
        .color_range = @intCast(@max(color_range, 0)),
        .flags = 0,
        .timestamp_us = timestamp_us,
    };
    return @backingInt(abi.goss_session_submit_avatar_source(sessionFromHandle(session), &desc, y, @intCast(@max(y_stride, 0)), uv, @intCast(@max(uv_stride, 0))));
}

/// The result buffer is a direct buffer of at least the frozen result
/// size; the SDK reads the fields straight out of it.
export fn Java_com_gosslens_Gosslens_nativeFaceResult(env: *JniEnv, cls: jobject, session: i64, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.FaceResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_face_result(sessionFromHandle(session), result));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitFaces(env: *JniEnv, cls: jobject, session: i64, faces_buffer: jobject, count: i32) i32 {
    _ = cls;
    if (count == 0) return @backingInt(abi.goss_session_submit_faces(sessionFromHandle(session), null, 0));
    const bytes = getDirectBufferAddress(env, faces_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const faces: [*]const abi.FaceResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_submit_faces(sessionFromHandle(session), faces, @intCast(@max(count, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeFaceCount(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    var count: u32 = 0;
    if (abi.goss_session_face_count(sessionFromHandle(session), &count) != .ok) return -1;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeFaceResultAt(env: *JniEnv, cls: jobject, session: i64, index: i32, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.FaceResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_face_result_at(sessionFromHandle(session), @intCast(@max(index, 0)), result));
}

export fn Java_com_gosslens_Gosslens_nativeFaceTrackId(env: *JniEnv, cls: jobject, session: i64, index: i32) i32 {
    _ = env;
    _ = cls;
    var id: u32 = 0;
    if (abi.goss_session_face_track_id(sessionFromHandle(session), @intCast(@max(index, 0)), &id) != .ok) return -1;
    return @intCast(id);
}

export fn Java_com_gosslens_Gosslens_nativeSetVoiceBypass(env: *JniEnv, cls: jobject, session: i64, bypass: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_voice_bypass(sessionFromHandle(session), @intCast(@max(bypass, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeVoiceBypassed(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    var on: u32 = 0;
    if (abi.goss_session_voice_bypassed(sessionFromHandle(session), &on) != .ok) return -1;
    return @intCast(on);
}

export fn Java_com_gosslens_Gosslens_nativeWornSize(env: *JniEnv, cls: jobject, session: i64, node_id_buffer: jobject, node_id_len: i32, out_buffer: jobject) i32 {
    _ = cls;
    const node_id = getDirectBufferAddress(env, node_id_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: [*]f32 = @ptrCast(@alignCast(bytes));
    var measured: u32 = 0;
    const status = abi.goss_session_worn_size(sessionFromHandle(session), @ptrCast(node_id), @intCast(@max(node_id_len, 0)), &out[0], &measured);
    out[1] = @floatFromInt(measured);
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeWornFit(env: *JniEnv, cls: jobject, session: i64, joint: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const out: [*]f32 = @ptrCast(@alignCast(bytes));
    var known: u32 = 0;
    if (abi.goss_session_worn_fit(sessionFromHandle(session), @intCast(@max(joint, 0)), &out[0], &out[1], &known) != .ok) return -1;
    return @intCast(known);
}

export fn Java_com_gosslens_Gosslens_nativeBodyGirth(env: *JniEnv, cls: jobject, session: i64, place: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const out: [*]f32 = @ptrCast(@alignCast(bytes));
    var known: u32 = 0;
    if (abi.goss_session_body_girth(sessionFromHandle(session), @intCast(@max(place, 0)), &out[0], &out[1], &known) != .ok) return -1;
    return @intCast(known);
}

export fn Java_com_gosslens_Gosslens_nativeWardrobeTransfer(env: *JniEnv, cls: jobject, engine: i64, model: jobject, model_len: i32, wearer: jobject, garment: jobject, garment_mask: jobject, occluder: jobject, width: i32, height: i32, out: jobject) i32 {
    _ = cls;
    const raw = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const worn = getDirectBufferAddress(env, wearer) orelse return @backingInt(abi.Status.invalid_argument);
    const piece = getDirectBufferAddress(env, garment) orelse return @backingInt(abi.Status.invalid_argument);
    const shape = getDirectBufferAddress(env, garment_mask) orelse return @backingInt(abi.Status.invalid_argument);
    const into = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_wardrobe_transfer(
        engineFromHandle(engine),
        raw,
        @intCast(@max(model_len, 0)),
        worn,
        piece,
        shape,
        getDirectBufferAddress(env, occluder),
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        into,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeCameraMotion(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const out: [*]f32 = @ptrCast(@alignCast(bytes));
    var known: u32 = 0;
    if (abi.goss_session_camera_motion(sessionFromHandle(session), &out[0], &out[1], &out[2], &known) != .ok) return -1;
    return @intCast(known);
}

export fn Java_com_gosslens_Gosslens_nativeResetTracking(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return if (abi.goss_session_reset_tracking(sessionFromHandle(session)) == .ok) 0 else -1;
}

export fn Java_com_gosslens_Gosslens_nativeBodyBuild(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const out: [*]f32 = @ptrCast(@alignCast(bytes));
    var known: u32 = 0;
    if (abi.goss_session_body_build(sessionFromHandle(session), out, 16, &known) != .ok) return -1;
    return @intCast(known);
}

export fn Java_com_gosslens_Gosslens_nativeFitToMeasuredBody(env: *JniEnv, cls: jobject, session: i64, enabled: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_fit_to_measured_body(sessionFromHandle(session), @intCast(@max(enabled, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeIdentityChange(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const out: *[2]u32 = @ptrCast(@alignCast(bytes));
    if (abi.goss_session_identity_change(sessionFromHandle(session), &out[0], &out[1]) != .ok) return -1;
    return 0;
}

export fn Java_com_gosslens_Gosslens_nativeVisemes(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const out: [*]f32 = @ptrCast(@alignCast(bytes));
    var count: usize = 0;
    if (abi.goss_session_visemes(sessionFromHandle(session), out, @intCast(@max(capacity, 0)), &count) != .ok) return -1;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeFrameLook(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const look: *[2]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_frame_look(sessionFromHandle(session), &look[0], &look[1]));
}

export fn Java_com_gosslens_Gosslens_nativeSceneMesh(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, index: i32, points: jobject, face_counts: jobject, indices: jobject, counts: jobject, transform: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const counted: [*]u32 = @ptrCast(@alignCast(getDirectBufferAddress(env, counts) orelse return @backingInt(abi.Status.invalid_argument)));
    const moved: *[16]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, transform) orelse return @backingInt(abi.Status.invalid_argument)));
    const point_values: ?[*]f32 = if (getDirectBufferAddress(env, points)) |at| @ptrCast(@alignCast(at)) else null;
    const face_values: ?[*]u32 = if (getDirectBufferAddress(env, face_counts)) |at| @ptrCast(@alignCast(at)) else null;
    const index_values: ?[*]u32 = if (getDirectBufferAddress(env, indices)) |at| @ptrCast(@alignCast(at)) else null;
    return @backingInt(abi.goss_scene_usd_mesh(
        engineFromHandle(engine),
        src,
        @intCast(@max(document_len, 0)),
        @intCast(index),
        point_values,
        if (point_values != null) counted[0] else 0,
        &counted[0],
        face_values,
        if (face_values != null) counted[1] else 0,
        &counted[1],
        index_values,
        if (index_values != null) counted[2] else 0,
        &counted[2],
        moved,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeMatteConfidence(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_matte_confidence(sessionFromHandle(session), out));
}

export fn Java_com_gosslens_Gosslens_nativeFrameCost(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[3]u32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_frame_cost(sessionFromHandle(session), &out[0], &out[1], &out[2]));
}

export fn Java_com_gosslens_Gosslens_nativeFrameTone(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const tone: *[4]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_frame_tone(sessionFromHandle(session), tone, &tone[3]));
}

export fn Java_com_gosslens_Gosslens_nativeFrameDepthOfField(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_frame_depth_of_field(sessionFromHandle(session), out));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitBodies(env: *JniEnv, cls: jobject, session: i64, bodies_buffer: jobject, count: i32) i32 {
    _ = cls;
    if (count == 0) return @backingInt(abi.goss_session_submit_bodies(sessionFromHandle(session), null, 0));
    const bytes = getDirectBufferAddress(env, bodies_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const bodies: [*]const abi.PoseResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_submit_bodies(sessionFromHandle(session), bodies, @intCast(@max(count, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitHands(env: *JniEnv, cls: jobject, session: i64, hands_buffer: jobject) i32 {
    _ = cls;
    if (hands_buffer == null) return @backingInt(abi.goss_session_submit_hands(sessionFromHandle(session), null));
    const bytes = getDirectBufferAddress(env, hands_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const hands: *const abi.HandResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_submit_hands(sessionFromHandle(session), hands));
}

export fn Java_com_gosslens_Gosslens_nativeProvideLensAsset(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, bytes_buffer: jobject, len: i64) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    if (len == 0) return @backingInt(abi.goss_session_provide_lens_asset(sessionFromHandle(session), @ptrCast(name), @intCast(@max(name_len, 0)), null, 0));
    const bytes = getDirectBufferAddress(env, bytes_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_provide_lens_asset(sessionFromHandle(session), @ptrCast(name), @intCast(@max(name_len, 0)), @ptrCast(bytes), @intCast(@max(len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeMlOutput(env: *JniEnv, cls: jobject, session: i64, node_id_buffer: jobject, node_id_len: i32, tensor: i32, out_buffer: jobject, capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const node_id = getDirectBufferAddress(env, node_id_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_ml_output(sessionFromHandle(session), @ptrCast(node_id), @intCast(@max(node_id_len, 0)), @intCast(@max(tensor, 0)), @ptrCast(@alignCast(out)), @intCast(@max(capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeMlMask(env: *JniEnv, cls: jobject, session: i64, node_id_buffer: jobject, node_id_len: i32, out_buffer: jobject, capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const node_id = getDirectBufferAddress(env, node_id_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_ml_mask(sessionFromHandle(session), @ptrCast(node_id), @intCast(@max(node_id_len, 0)), @ptrCast(@alignCast(out)), @intCast(@max(capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeSubmitDepth(env: *JniEnv, cls: jobject, session: i64, depth_buffer: jobject, width: i32, height: i32, near: f32, far: f32) i32 {
    _ = cls;
    if (width == 0 or height == 0) return @backingInt(abi.goss_session_submit_depth(sessionFromHandle(session), null, 0, 0, 0, 0));
    const bytes = getDirectBufferAddress(env, depth_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const depth: [*]const f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_submit_depth(sessionFromHandle(session), depth, @intCast(@max(width, 0)), @intCast(@max(height, 0)), near, far));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitCameraIntrinsics(env: *JniEnv, cls: jobject, session: i64, fx: f32, fy: f32, cx: f32, cy: f32, distortion_buffer: jobject, distortion_len: i32) i32 {
    _ = cls;
    if (distortion_len == 0) return @backingInt(abi.goss_session_submit_camera_intrinsics(sessionFromHandle(session), 0, 0, 0, 0, null, 0));
    const bytes = getDirectBufferAddress(env, distortion_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const distortion: [*]const f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_submit_camera_intrinsics(sessionFromHandle(session), fx, fy, cx, cy, distortion, @intCast(@max(distortion_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitOrientation(env: *JniEnv, cls: jobject, session: i64, gravity_x: f32, gravity_y: f32, gravity_z: f32, timestamp_us: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_submit_orientation(sessionFromHandle(session), gravity_x, gravity_y, gravity_z, timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeSetInfo(env: *JniEnv, cls: jobject, session: i64, key_buffer: jobject, key_len: i32, value_buffer: jobject, value_len: i32) i32 {
    _ = cls;
    const key = getDirectBufferAddress(env, key_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    // A null value buffer clears the key; only a set value dereferences one.
    const value = if (value_len > 0) getDirectBufferAddress(env, value_buffer) else null;
    return @backingInt(abi.goss_session_set_info(sessionFromHandle(session), key, @intCast(@max(key_len, 0)), value, @intCast(@max(value_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSnapshotLensState(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_snapshot_lens_state(sessionFromHandle(session), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeApplyLensState(env: *JniEnv, cls: jobject, session: i64, blob_buffer: jobject, blob_len: i32) i32 {
    _ = cls;
    const blob = getDirectBufferAddress(env, blob_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_apply_lens_state(sessionFromHandle(session), blob, @intCast(@max(blob_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeCaptureProvenance(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, out_capacity: i64, len_buffer: jobject) i32 {
    _ = cls;
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_len: *align(1) u64 = @ptrCast(len_bytes);
    const out: ?[*]u8 = getDirectBufferAddress(env, out_buffer);
    var written: usize = 0;
    const status = abi.goss_session_capture_provenance(sessionFromHandle(session), out, @intCast(@max(out_capacity, 0)), &written);
    out_len.* = written;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeCaptureView(env: *JniEnv, cls: jobject, session: i64, guidance_buffer: jobject) i32 {
    _ = cls;
    const guidance = getDirectBufferAddress(env, guidance_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_capture_view(sessionFromHandle(session), @ptrCast(@alignCast(guidance))));
}

export fn Java_com_gosslens_Gosslens_nativeResetCapture(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_reset_capture(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitSegmentationImage(env: *JniEnv, cls: jobject, session: i64, rgba_buffer: jobject, width: i32, height: i32) i32 {
    _ = cls;
    if (width == 0 or height == 0) return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba: [*]const u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_submit_segmentation_image(sessionFromHandle(session), rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitAvatarSourceRgba(env: *JniEnv, cls: jobject, session: i64, rgba_buffer: jobject, width: i32, height: i32) i32 {
    _ = cls;
    if (width == 0 or height == 0) return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba: [*]const u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_submit_avatar_source_rgba(sessionFromHandle(session), rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetMakeupReference(env: *JniEnv, cls: jobject, session: i64, rgba_buffer: jobject, width: i32, height: i32, landmarks_buffer: jobject, count: i32) i32 {
    _ = cls;
    if (count == 0) return @backingInt(abi.goss_session_set_makeup_reference(sessionFromHandle(session), null, 0, 0, null, 0));
    const rbytes = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const lbytes = getDirectBufferAddress(env, landmarks_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba: [*]const u8 = @ptrCast(rbytes);
    const landmarks: [*]const f32 = @ptrCast(@alignCast(lbytes));
    return @backingInt(abi.goss_session_set_makeup_reference(sessionFromHandle(session), rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0)), landmarks, @intCast(@max(count, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeBodyCount(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    var count: u32 = 0;
    if (abi.goss_session_body_count(sessionFromHandle(session), &count) != .ok) return -1;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeBodyResultAt(env: *JniEnv, cls: jobject, session: i64, index: i32, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.PoseResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_body_result_at(sessionFromHandle(session), @intCast(@max(index, 0)), result));
}

export fn Java_com_gosslens_Gosslens_nativeEnableHandTracking(env: *JniEnv, cls: jobject, session: i64, task_buffer: jobject, task_len: i32, threads: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, task_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_hand_tracking(sessionFromHandle(session), bytes, @intCast(@max(task_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDisableHandTracking(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_hand_tracking(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeHandResult(env: *JniEnv, cls: jobject, session: i64, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.HandResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_hand_result(sessionFromHandle(session), result));
}

export fn Java_com_gosslens_Gosslens_nativeEnablePoseTracking(env: *JniEnv, cls: jobject, session: i64, task_buffer: jobject, task_len: i32, threads: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, task_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_pose_tracking(sessionFromHandle(session), bytes, @intCast(@max(task_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDisablePoseTracking(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_pose_tracking(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativePoseResult(env: *JniEnv, cls: jobject, session: i64, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.PoseResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_pose_result(sessionFromHandle(session), result));
}

export fn Java_com_gosslens_Gosslens_nativeEnablePetTracking(env: *JniEnv, cls: jobject, session: i64, detector_buffer: jobject, detector_len: i32, landmarks_buffer: jobject, landmarks_len: i32, threads: i32) i32 {
    _ = cls;
    const detector = getDirectBufferAddress(env, detector_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const landmarks = getDirectBufferAddress(env, landmarks_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_pet_tracking(sessionFromHandle(session), detector, @intCast(@max(detector_len, 0)), landmarks, @intCast(@max(landmarks_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDisablePetTracking(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_pet_tracking(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativePetResult(env: *JniEnv, cls: jobject, session: i64, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.PetResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_pet_result(sessionFromHandle(session), result));
}

export fn Java_com_gosslens_Gosslens_nativeEnableObjectTracking(env: *JniEnv, cls: jobject, session: i64, model_buffer: jobject, model_len: i32, threads: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, model_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_object_tracking(sessionFromHandle(session), bytes, @intCast(@max(model_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDisableObjectTracking(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_object_tracking(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeObjectResult(env: *JniEnv, cls: jobject, session: i64, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.ObjectResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_object_result(sessionFromHandle(session), result));
}

/// The automatic edit. Every structure crosses as a direct ByteBuffer the
/// Kotlin side allocated at the frozen size, so nothing is copied twice.
export fn Java_com_gosslens_Gosslens_nativeAnalyzeSound(env: *JniEnv, cls: jobject, engine: i64, samples: jobject, frame_count: i32, sample_rate: i32, channels: i32, id: i32, sound_buffer: jobject, sections_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const src = getDirectBufferAddress(env, samples) orelse return -1;
    const sound_bytes = getDirectBufferAddress(env, sound_buffer) orelse return -1;
    const sections_bytes = getDirectBufferAddress(env, sections_buffer) orelse return -1;
    const sound: *abi.AutoCutSound = @ptrCast(@alignCast(sound_bytes));
    const sections: [*]i64 = @ptrCast(@alignCast(sections_bytes));
    var count: u32 = 0;
    const status = abi.goss_engine_analyze_sound(e, @ptrCast(@alignCast(src)), @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0)), @bitCast(id), sound, sections, @intCast(@max(capacity, 0)), &count);
    // A negative answer is the failure; the count is what a caller reads.
    return if (status == .ok) @intCast(count) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeMeasurePhoto(env: *JniEnv, cls: jobject, engine: i64, rgba: jobject, width: i32, height: i32, item_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const src = getDirectBufferAddress(env, rgba) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, item_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const item: *abi.AutoCutItem = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_measure_photo(e, src, @intCast(@max(width, 0)), @intCast(@max(height, 0)), item));
}

export fn Java_com_gosslens_Gosslens_nativeTemplateCount(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return 0;
    return @intCast(abi.goss_engine_template_count(e));
}

export fn Java_com_gosslens_Gosslens_nativeTemplateAt(env: *JniEnv, cls: jobject, engine: i64, index: i32, template_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, template_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const tpl: *abi.EditTemplate = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_template_at(e, @intCast(@max(index, 0)), tpl));
}

export fn Java_com_gosslens_Gosslens_nativeTemplateRegister(env: *JniEnv, cls: jobject, engine: i64, json: jobject, json_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, json) orelse return -1;
    var index: u32 = 0;
    const status = abi.goss_engine_template_register(e, bytes, @intCast(@max(json_len, 0)), &index);
    return if (status == .ok) @intCast(index) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutFrameAt(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, time_value: i64, time_rate: i64, frame_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, frame_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const frame: *abi.AutoCutFrame = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_frame_at(e, @intCast(@max(autocut, 0)), time_value, time_rate, frame));
}

export fn Java_com_gosslens_Gosslens_nativeProjectOpen(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var project: u32 = 0;
    if (abi.goss_project_open(e, &project) != .ok) return -1;
    return @intCast(project);
}

export fn Java_com_gosslens_Gosslens_nativeProjectClose(env: *JniEnv, cls: jobject, engine: i64, project: i32) void {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return;
    abi.goss_project_close(e, @intCast(@max(project, 0)));
}

export fn Java_com_gosslens_Gosslens_nativeProjectFromAutoCut(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, prefix: jobject, prefix_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, prefix) orelse return -1;
    var project: u32 = 0;
    const status = abi.goss_project_from_autocut(e, @intCast(@max(autocut, 0)), bytes, @intCast(@max(prefix_len, 0)), &project);
    return if (status == .ok) @intCast(project) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeProjectFromOtio(env: *JniEnv, cls: jobject, engine: i64, json: jobject, json_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, json) orelse return -1;
    var project: u32 = 0;
    var losses: u32 = 0;
    const status = abi.goss_project_from_otio(e, bytes, @intCast(@max(json_len, 0)), &project, &losses);
    return if (status == .ok) @intCast(project) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeProjectToOtio(env: *JniEnv, cls: jobject, engine: i64, project: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var needed: usize = 0;
    var losses: u32 = 0;
    const held: usize = @intCast(@max(capacity, 0));
    const status = abi.goss_project_to_otio(
        e,
        @intCast(@max(project, 0)),
        if (held == 0) null else getDirectBufferAddress(env, out),
        held,
        &needed,
        &losses,
    );
    return if (status == .ok) @intCast(needed) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeProjectTemplatePin(env: *JniEnv, cls: jobject, engine: i64, project: i32, out: jobject, capacity: i32, digest: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const digest_bytes = getDirectBufferAddress(env, digest) orelse return -1;
    var needed: usize = 0;
    const held: usize = @intCast(@max(capacity, 0));
    const status = abi.goss_project_template_pin(
        e,
        @intCast(@max(project, 0)),
        if (held == 0) null else getDirectBufferAddress(env, out),
        held,
        &needed,
        @ptrCast(@alignCast(digest_bytes)),
    );
    return if (status == .ok) @intCast(needed) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeProjectPinResource(env: *JniEnv, cls: jobject, engine: i64, project: i32, kind: i32, name: jobject, name_len: i32, digest: i64) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, name) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_project_pin_resource(
        e,
        @intCast(@max(project, 0)),
        @intCast(@max(kind, 0)),
        bytes,
        @intCast(@max(name_len, 0)),
        @bitCast(digest),
    ));
}

export fn Java_com_gosslens_Gosslens_nativeProjectResourceCount(env: *JniEnv, cls: jobject, engine: i64, project: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var count: u32 = 0;
    if (abi.goss_project_resource_count(e, @intCast(@max(project, 0)), &count) != .ok) return -1;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeProjectResourceAt(env: *JniEnv, cls: jobject, engine: i64, project: i32, index: i32, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const resource: *abi.ProjectResource = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_project_resource_at(e, @intCast(@max(project, 0)), @intCast(@max(index, 0)), resource));
}

export fn Java_com_gosslens_Gosslens_nativeProjectAddTrack(env: *JniEnv, cls: jobject, engine: i64, project: i32, kind: i32, name: jobject, name_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, name) orelse return -1;
    var track: u32 = 0;
    const status = abi.goss_project_add_track(e, @intCast(@max(project, 0)), @intCast(@max(kind, 0)), bytes, @intCast(@max(name_len, 0)), &track);
    return if (status == .ok) @intCast(track) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeProjectAddText(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, index: i32, text: jobject, text_len: i32, start: i64, end: i64, rate: i64) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, text) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_project_add_text(
        e,
        @intCast(@max(project, 0)),
        @intCast(@max(track, 0)),
        @intCast(@max(index, 0)),
        bytes,
        @intCast(@max(text_len, 0)),
        start,
        end,
        rate,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeProjectAddEffect(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, index: i32, effect: jobject, effect_len: i32, time_scalar: f64) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, effect) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_project_add_effect(
        e,
        @intCast(@max(project, 0)),
        @intCast(@max(track, 0)),
        @intCast(@max(index, 0)),
        bytes,
        @intCast(@max(effect_len, 0)),
        time_scalar,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeProjectFrameAt(env: *JniEnv, cls: jobject, engine: i64, project: i32, time_value: i64, time_rate: i64, frame: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, frame) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.AutoCutFrame = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_project_frame_at(e, @intCast(@max(project, 0)), time_value, time_rate, out));
}

export fn Java_com_gosslens_Gosslens_nativeProjectExportWalk(env: *JniEnv, cls: jobject, engine: i64, project: i32, rate_numerator: i64, rate_denominator: i64, sample_rate: i64, walk: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, walk) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.ExportWalk = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_project_export_walk(e, @intCast(@max(project, 0)), rate_numerator, rate_denominator, sample_rate, out));
}

export fn Java_com_gosslens_Gosslens_nativeProjectMediaAt(env: *JniEnv, cls: jobject, engine: i64, project: i32, item: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, out) orelse return -1;
    var needed: usize = 0;
    if (abi.goss_project_media_at(e, @intCast(@max(project, 0)), @intCast(@max(item, 0)), bytes, @intCast(@max(capacity, 0)), &needed) != .ok) return -1;
    return @intCast(@min(needed, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeProjectTrackRole(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const role: *u32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_project_track_role(e, @intCast(@max(project, 0)), @intCast(@max(track, 0)), role));
}

export fn Java_com_gosslens_Gosslens_nativeProjectCapabilities(env: *JniEnv, cls: jobject, engine: i64, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const capabilities: *abi.ProjectCapabilities = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_project_read_capabilities(e, capabilities));
}

export fn Java_com_gosslens_Gosslens_nativeProjectAddClip(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, index: i32, name: jobject, name_len: i32, media: jobject, media_len: i32, source_start: i64, source_end: i64, source_rate: i64) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const name_bytes = getDirectBufferAddress(env, name) orelse return @backingInt(abi.Status.invalid_argument);
    const media_bytes = getDirectBufferAddress(env, media) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_project_add_clip(
        e,
        @intCast(@max(project, 0)),
        @intCast(@max(track, 0)),
        @intCast(@max(index, 0)),
        name_bytes,
        @intCast(@max(name_len, 0)),
        media_bytes,
        @intCast(@max(media_len, 0)),
        source_start,
        source_end,
        source_rate,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeProjectSetTransition(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, index: i32, transition: i32, in_value: i64, out_value: i64, rate: i64) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_project_set_transition(
        e,
        @intCast(@max(project, 0)),
        @intCast(@max(track, 0)),
        @intCast(@max(index, 0)),
        @intCast(@max(transition, 0)),
        in_value,
        out_value,
        rate,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeProjectRemoveChild(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, index: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_project_remove_child(e, @intCast(@max(project, 0)), @intCast(@max(track, 0)), @intCast(@max(index, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeProjectMoveChild(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, from_index: i32, to_index: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_project_move_child(e, @intCast(@max(project, 0)), @intCast(@max(track, 0)), @intCast(@max(from_index, 0)), @intCast(@max(to_index, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeProjectTrackCount(env: *JniEnv, cls: jobject, engine: i64, project: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var count: u32 = 0;
    if (abi.goss_project_track_count(e, @intCast(@max(project, 0)), &count) != .ok) return -1;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeProjectTrackAt(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const fields: [*]u32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_project_track_at(e, @intCast(@max(project, 0)), @intCast(@max(track, 0)), &fields[0], &fields[1]));
}

export fn Java_com_gosslens_Gosslens_nativeProjectClipAt(env: *JniEnv, cls: jobject, engine: i64, project: i32, track: i32, index: i32, clip: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, clip) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.ProjectClip = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_project_clip_at(e, @intCast(@max(project, 0)), @intCast(@max(track, 0)), @intCast(@max(index, 0)), out));
}

export fn Java_com_gosslens_Gosslens_nativeAudioKeepPart(env: *JniEnv, cls: jobject, part: i32, strength: f32, channels: i32, samples: jobject, frames: i32, out: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, samples) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_audio_keep_part(
        @intCast(@max(part, 0)),
        strength,
        @intCast(@max(channels, 0)),
        @ptrCast(@alignCast(src)),
        @intCast(@max(frames, 0)),
        @ptrCast(@alignCast(dst)),
    ));
}

export fn Java_com_gosslens_Gosslens_nativeAudioBedOpen(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, sample_rate: i32, channels: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var bed: u32 = 0;
    const status = abi.goss_engine_autocut_audio_open(
        e,
        @intCast(@max(autocut, 0)),
        @intCast(@max(sample_rate, 0)),
        @intCast(@max(channels, 0)),
        &bed,
    );
    return if (status == .ok) @intCast(bed) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAudioBedClose(env: *JniEnv, cls: jobject, engine: i64, bed: i32) void {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return;
    abi.goss_engine_autocut_audio_close(e, @intCast(@max(bed, 0)));
}

export fn Java_com_gosslens_Gosslens_nativeAudioBedAdd(env: *JniEnv, cls: jobject, engine: i64, bed: i32, item: i32, samples: jobject, frames: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, samples) orelse return @backingInt(abi.Status.invalid_argument);
    // Minus one is how Kotlin writes the music item, which is the unsigned
    // sentinel the engine carries.
    const held: u32 = if (item < 0) abi.autocut_music_item else @intCast(item);
    return @backingInt(abi.goss_engine_autocut_audio_add(
        e,
        @intCast(@max(bed, 0)),
        held,
        @ptrCast(@alignCast(bytes)),
        @intCast(@max(frames, 0)),
    ));
}

export fn Java_com_gosslens_Gosslens_nativeAudioBedAddBus(env: *JniEnv, cls: jobject, engine: i64, bed: i32, name: jobject, name_len: i32, gain: f32, output_bus: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, name) orelse return -1;
    var bus: u32 = 0;
    if (abi.goss_engine_autocut_audio_add_bus(e, @intCast(@max(bed, 0)), bytes, @intCast(@max(name_len, 0)), gain, output_bus, &bus) != .ok) return -1;
    return @intCast(@min(bus, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeAudioBedRoute(env: *JniEnv, cls: jobject, engine: i64, bed: i32, item: i32, output_bus: i32, send_bus: i32, send_gain: f32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_autocut_audio_route(e, @intCast(@max(bed, 0)), @intCast(@max(item, 0)), output_bus, send_bus, send_gain));
}

export fn Java_com_gosslens_Gosslens_nativeAudioBedRouteMusic(env: *JniEnv, cls: jobject, engine: i64, bed: i32, output_bus: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_autocut_audio_route_music(e, @intCast(@max(bed, 0)), output_bus));
}

export fn Java_com_gosslens_Gosslens_nativeAudioBedMix(env: *JniEnv, cls: jobject, engine: i64, bed: i32, out: jobject, capacity_frames: i32, lufs: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const lufs_bytes = getDirectBufferAddress(env, lufs) orelse return -1;
    var frames: usize = 0;
    const held: usize = @intCast(@max(capacity_frames, 0));
    const status = abi.goss_engine_autocut_audio_mix(
        e,
        @intCast(@max(bed, 0)),
        if (held == 0) null else @ptrCast(@alignCast(getDirectBufferAddress(env, out))),
        held,
        &frames,
        @ptrCast(@alignCast(lufs_bytes)),
    );
    if (held == 0) return if (status == .ok) @intCast(frames) else -1;
    return if (status == .ok) @intCast(frames) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutCheckpoint(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, time_value: i64, time_rate: i64, warmup_us: i64, frame_us: i64, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const start: *i64 = @ptrCast(@alignCast(bytes));
    const frames: *u32 = @ptrCast(@alignCast(bytes + 8));
    return @backingInt(abi.goss_engine_autocut_checkpoint(
        e,
        @intCast(@max(autocut, 0)),
        time_value,
        time_rate,
        warmup_us,
        frame_us,
        start,
        frames,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutRenderFrame(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, time_value: i64, time_rate: i64, width: i32, height: i32, from: jobject, to: jobject, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_autocut_render_frame(
        e,
        @intCast(@max(autocut, 0)),
        time_value,
        time_rate,
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        getDirectBufferAddress(env, from),
        getDirectBufferAddress(env, to),
        dst,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeMuxerOpen(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var muxer: u32 = 0;
    if (abi.goss_muxer_open(e, &muxer) != .ok) return -1;
    return @intCast(muxer);
}

export fn Java_com_gosslens_Gosslens_nativeMuxerClose(env: *JniEnv, cls: jobject, engine: i64, muxer: i32) void {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return;
    abi.goss_muxer_close(e, @intCast(@max(muxer, 0)));
}

export fn Java_com_gosslens_Gosslens_nativeMuxerAddTrack(env: *JniEnv, cls: jobject, engine: i64, muxer: i32, kind: i32, timescale: i32, codec: jobject, config_kind: jobject, config: jobject, config_len: i32, width: i32, height: i32, channels: i32, sample_rate: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const codec_bytes = getDirectBufferAddress(env, codec) orelse return -1;
    const kind_bytes = getDirectBufferAddress(env, config_kind) orelse return -1;
    var track: u32 = 0;
    const status = abi.goss_muxer_add_track(
        e,
        @intCast(@max(muxer, 0)),
        @intCast(@max(kind, 0)),
        @intCast(@max(timescale, 0)),
        codec_bytes,
        kind_bytes,
        getDirectBufferAddress(env, config),
        @intCast(@max(config_len, 0)),
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        @intCast(@max(channels, 0)),
        @intCast(@max(sample_rate, 0)),
        &track,
    );
    return if (status == .ok) @intCast(track) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeMuxerAddSample(env: *JniEnv, cls: jobject, engine: i64, muxer: i32, track: i32, bytes: jobject, len: i32, duration: i32, sync: i32, composition_offset: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const src = getDirectBufferAddress(env, bytes) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_muxer_add_sample(
        e,
        @intCast(@max(muxer, 0)),
        @intCast(@max(track, 0)),
        src,
        @intCast(@max(len, 0)),
        @intCast(@max(duration, 0)),
        @intCast(@max(sync, 0)),
        composition_offset,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeMuxerFinish(env: *JniEnv, cls: jobject, engine: i64, muxer: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var needed: usize = 0;
    const held: usize = @intCast(@max(capacity, 0));
    const status = abi.goss_muxer_finish(
        e,
        @intCast(@max(muxer, 0)),
        if (held == 0) null else getDirectBufferAddress(env, out),
        held,
        &needed,
    );
    if (held == 0) return if (status == .ok) @intCast(needed) else -1;
    return if (status == .ok) @intCast(needed) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutBindMedia(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32, path: jobject, path_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, path) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_autocut_bind_media(e, @intCast(@max(autocut, 0)), @intCast(@max(item, 0)), bytes, @intCast(@max(path_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutSetDecoderBudget(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, capacity: i32, prefetch_us: i64) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_autocut_set_decoder_budget(e, @intCast(@max(autocut, 0)), @intCast(@max(capacity, 0)), prefetch_us));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAdvance(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, when_us: i64, step: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, step) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.ReelStep = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_advance(e, @intCast(@max(autocut, 0)), when_us, out));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutFrameBgra(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32, when_us: i64, out: jobject, capacity: i32, sizes: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const size_bytes = getDirectBufferAddress(env, sizes) orelse return @backingInt(abi.Status.invalid_argument);
    const width: *u32 = @ptrCast(@alignCast(size_bytes));
    const height: *u32 = @ptrCast(@alignCast(size_bytes + 4));
    return @backingInt(abi.goss_engine_autocut_frame_bgra(
        e,
        @intCast(@max(autocut, 0)),
        @intCast(@max(item, 0)),
        when_us,
        getDirectBufferAddress(env, out),
        @intCast(@max(capacity, 0)),
        width,
        height,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutReelFrameBgra(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, when_us: i64, side: i32, out: jobject, capacity: i32, sizes: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const size_bytes = getDirectBufferAddress(env, sizes) orelse return @backingInt(abi.Status.invalid_argument);
    const width: *u32 = @ptrCast(@alignCast(size_bytes));
    const height: *u32 = @ptrCast(@alignCast(size_bytes + 4));
    return @backingInt(abi.goss_engine_autocut_reel_frame_bgra(
        e,
        @intCast(@max(autocut, 0)),
        when_us,
        @intCast(@max(side, 0)),
        getDirectBufferAddress(env, out),
        @intCast(@max(capacity, 0)),
        width,
        height,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutExportWalk(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, rate_numerator: i64, rate_denominator: i64, sample_rate: i64, walk: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, walk) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.ExportWalk = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_export_walk(e, @intCast(@max(autocut, 0)), rate_numerator, rate_denominator, sample_rate, out));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutToVtt(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, out) orelse return -1;
    var needed: usize = 0;
    const held: usize = @intCast(@max(capacity, 0));
    const status = abi.goss_engine_autocut_to_vtt(
        e,
        @intCast(@max(autocut, 0)),
        if (held == 0) null else bytes,
        held,
        &needed,
    );
    if (held == 0) return @intCast(needed);
    return if (status == .ok) @intCast(needed) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutLiveSources(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, from_value: i64, to_value: i64, time_rate: i64, items: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, items) orelse return -1;
    var count: u32 = 0;
    const status = abi.goss_engine_autocut_live_sources(
        e,
        @intCast(@max(autocut, 0)),
        from_value,
        to_value,
        time_rate,
        @ptrCast(@alignCast(bytes)),
        @intCast(@max(capacity, 0)),
        &count,
    );
    return if (status == .ok) @intCast(count) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeReadingDecide(env: *JniEnv, cls: jobject, score: f32, calibration: i32, threshold: f32) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_reading_decide(score, @intCast(@max(calibration, 0)), threshold));
}

export fn Java_com_gosslens_Gosslens_nativeColorUpsampleChroma(env: *JniEnv, cls: jobject, width: i32, height: i32, sampling: i32, siting: i32, input: jobject, out: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, input) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_color_upsample_chroma(
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        @intCast(@max(sampling, 0)),
        @intCast(@max(siting, 0)),
        src,
        dst,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeColorDownsampleChroma(env: *JniEnv, cls: jobject, width: i32, height: i32, sampling: i32, input: jobject, out: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, input) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_color_downsample_chroma(
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        @intCast(@max(sampling, 0)),
        src,
        dst,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeColorOrientFrame(env: *JniEnv, cls: jobject, width: i32, height: i32, orientation: i32, input: jobject, out: jobject, sizes: jobject) i32 {
    _ = cls;
    const size_bytes = getDirectBufferAddress(env, sizes) orelse return @backingInt(abi.Status.invalid_argument);
    const out_width: *u32 = @ptrCast(@alignCast(size_bytes));
    const out_height: *u32 = @ptrCast(@alignCast(size_bytes + 4));
    return @backingInt(abi.goss_color_orient_frame(
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        @intCast(@max(orientation, 0)),
        getDirectBufferAddress(env, input),
        getDirectBufferAddress(env, out),
        out_width,
        out_height,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeColorConvertFrame(env: *JniEnv, cls: jobject, from_space: i32, from_transfer: i32, to_space: i32, to_transfer: i32, tone_map_peak: f64, width: i32, height: i32, input: jobject, out: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, input) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_color_convert_frame(
        @intCast(@max(from_space, 0)),
        @intCast(@max(from_transfer, 0)),
        @intCast(@max(to_space, 0)),
        @intCast(@max(to_transfer, 0)),
        tone_map_peak,
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        src,
        dst,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeColorConvert(env: *JniEnv, cls: jobject, from_space: i32, from_transfer: i32, to_space: i32, to_transfer: i32, rgb: jobject, out: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, rgb) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_color_convert(
        @intCast(@max(from_space, 0)),
        @intCast(@max(from_transfer, 0)),
        @intCast(@max(to_space, 0)),
        @intCast(@max(to_transfer, 0)),
        @ptrCast(@alignCast(src)),
        @ptrCast(@alignCast(dst)),
    ));
}

export fn Java_com_gosslens_Gosslens_nativeSessionSetJoin(env: *JniEnv, cls: jobject, session: i64, from: jobject, from_len: i32, to: jobject, to_len: i32, transition: i32, progress: f32) i32 {
    _ = cls;
    const s = sessionFromHandle(session) orelse return @backingInt(abi.Status.invalid_argument);
    const from_bytes = getDirectBufferAddress(env, from) orelse return @backingInt(abi.Status.invalid_argument);
    const to_bytes = getDirectBufferAddress(env, to) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_join(
        s,
        from_bytes,
        @intCast(@max(from_len, 0)),
        to_bytes,
        @intCast(@max(to_len, 0)),
        @intCast(@max(transition, 0)),
        progress,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeSessionSetJoinTexture(env: *JniEnv, cls: jobject, session: i64, name: jobject, name_len: i32) i32 {
    _ = cls;
    const s = sessionFromHandle(session) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_join_texture(s, getDirectBufferAddress(env, name), @intCast(@max(name_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSessionSetJoinImport(env: *JniEnv, cls: jobject, session: i64, imported: i32, knob: jobject) i32 {
    _ = cls;
    const s = sessionFromHandle(session) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, knob);
    return @backingInt(abi.goss_session_set_join_import(
        s,
        @intCast(@max(imported, 0)),
        if (bytes) |p| @ptrCast(@alignCast(p)) else null,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeSessionSetJoinLayers(env: *JniEnv, cls: jobject, session: i64, from_rect: jobject, to_rect: jobject, from_exposure: f32, from_white_balance: f32, to_exposure: f32, to_white_balance: f32) i32 {
    _ = cls;
    const s = sessionFromHandle(session) orelse return @backingInt(abi.Status.invalid_argument);
    const from_bytes = getDirectBufferAddress(env, from_rect);
    const to_bytes = getDirectBufferAddress(env, to_rect);
    return @backingInt(abi.goss_session_set_join_layers(
        s,
        if (from_bytes) |p| @ptrCast(@alignCast(p)) else null,
        if (to_bytes) |p| @ptrCast(@alignCast(p)) else null,
        from_exposure,
        from_white_balance,
        to_exposure,
        to_white_balance,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeSessionClearJoin(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    const s = sessionFromHandle(session) orelse return;
    abi.goss_session_clear_join(s);
}

export fn Java_com_gosslens_Gosslens_nativeCompositeJoin(env: *JniEnv, cls: jobject, transition: i32, progress: f32, width: i32, height: i32, from: jobject, to: jobject, out: jobject) i32 {
    _ = cls;
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_composite_join(
        @intCast(@max(transition, 0)),
        progress,
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        getDirectBufferAddress(env, from),
        getDirectBufferAddress(env, to),
        dst,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeCompositeBlend(env: *JniEnv, cls: jobject, mode: i32, backdrop: jobject, source: jobject, out: jobject) i32 {
    _ = cls;
    const b = getDirectBufferAddress(env, backdrop) orelse return @backingInt(abi.Status.invalid_argument);
    const s = getDirectBufferAddress(env, source) orelse return @backingInt(abi.Status.invalid_argument);
    const o = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_composite_blend(
        @intCast(@max(mode, 0)),
        @ptrCast(@alignCast(b)),
        @ptrCast(@alignCast(s)),
        @ptrCast(@alignCast(o)),
    ));
}

export fn Java_com_gosslens_Gosslens_nativeRecordingSubmitRgba(env: *JniEnv, cls: jobject, engine: i64, rgba: jobject, stride: i32, timestamp_us: i64) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, rgba) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_recording_submit_rgba(e, bytes, @intCast(@max(stride, 0)), timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeLensVerifyPackage(env: *JniEnv, cls: jobject, bytes: jobject, len: i32, public_key: jobject, key_len: i32, signature: jobject, signature_len: i32) i32 {
    _ = cls;
    const data = getDirectBufferAddress(env, bytes) orelse return -1;
    const key = getDirectBufferAddress(env, public_key) orelse return -1;
    const sig = getDirectBufferAddress(env, signature) orelse return -1;
    var verified: u32 = 0;
    if (abi.goss_lens_verify_package(
        data,
        @intCast(@max(len, 0)),
        key,
        @intCast(@max(key_len, 0)),
        sig,
        @intCast(@max(signature_len, 0)),
        &verified,
    ) != .ok) return -1;
    return @intCast(verified);
}

export fn Java_com_gosslens_Gosslens_nativeSvgRender(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, width: i32, height: i32, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_svg_render(e, src, @intCast(@max(document_len, 0)), @intCast(@max(width, 0)), @intCast(@max(height, 0)), dst));
}

export fn Java_com_gosslens_Gosslens_nativeLottieRenderFrame(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, frame: f32, width: i32, height: i32, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const dst = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_lottie_render_frame(
        e,
        src,
        @intCast(@max(document_len, 0)),
        frame,
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        dst,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeLottieArchiveCount(env: *JniEnv, cls: jobject, bytes: jobject, len: i32) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, bytes) orelse return -1;
    var count: u32 = 0;
    if (abi.goss_lottie_archive_count(src, @intCast(@max(len, 0)), &count) != .ok) return -1;
    return @intCast(@min(count, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeLottieArchiveAnimation(env: *JniEnv, cls: jobject, engine: i64, bytes: jobject, len: i32, index: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const src = getDirectBufferAddress(env, bytes) orelse return -1;
    const dst = getDirectBufferAddress(env, out) orelse return -1;
    var needed: usize = 0;
    if (abi.goss_lottie_archive_animation(e, src, @intCast(@max(len, 0)), @intCast(@max(index, 0)), dst, @intCast(@max(capacity, 0)), &needed) != .ok) return -1;
    return @intCast(@min(needed, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeSceneReadUsd(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const held: *abi.SceneRead = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_scene_read_usd(e, src, @intCast(@max(document_len, 0)), held));
}

export fn Java_com_gosslens_Gosslens_nativeSceneUsdLayer(env: *JniEnv, cls: jobject, engine: i64, name: jobject, name_len: i32, document: jobject, document_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const name_src = getDirectBufferAddress(env, name) orelse return @backingInt(abi.Status.invalid_argument);
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_scene_usd_layer(e, name_src, @intCast(@max(name_len, 0)), src, @intCast(@max(document_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSceneUsdWrite(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, out_buffer: jobject, capacity: i32, meta_buffer: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const meta: [*]u32 = @ptrCast(@alignCast(getDirectBufferAddress(env, meta_buffer) orelse return @backingInt(abi.Status.invalid_argument)));
    const out: ?[*]u8 = if (getDirectBufferAddress(env, out_buffer)) |o| @ptrCast(o) else null;
    var needed: usize = 0;
    const status = abi.goss_scene_usd_write(engineFromHandle(engine), src, @intCast(@max(document_len, 0)), out, @intCast(@max(capacity, 0)), &needed);
    meta[0] = @intCast(@min(needed, std.math.maxInt(u32)));
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeScenePrim(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, index: i32, light: i32, values: jobject, transform: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const held: *[8]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, values) orelse return @backingInt(abi.Status.invalid_argument)));
    const moved: *[16]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, transform) orelse return @backingInt(abi.Status.invalid_argument)));
    const e = engineFromHandle(engine);
    const len: usize = @intCast(@max(document_len, 0));
    const at: u32 = @intCast(@max(index, 0));
    return @backingInt(if (light != 0) abi.goss_scene_usd_light(e, src, len, at, held, moved) else abi.goss_scene_usd_camera(e, src, len, at, held, moved));
}

export fn Java_com_gosslens_Gosslens_nativeSceneSkin(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, index: i32, indices: jobject, weights: jobject, counts: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const counted: [*]u32 = @ptrCast(@alignCast(getDirectBufferAddress(env, counts) orelse return @backingInt(abi.Status.invalid_argument)));
    const index_values: ?[*]u32 = if (getDirectBufferAddress(env, indices)) |at| @ptrCast(@alignCast(at)) else null;
    const weight_values: ?[*]f32 = if (getDirectBufferAddress(env, weights)) |at| @ptrCast(@alignCast(at)) else null;
    const index_capacity: usize = if (index_values != null) counted[0] else 0;
    const weight_capacity: usize = if (weight_values != null) counted[1] else 0;
    return @backingInt(abi.goss_scene_usd_skin(engineFromHandle(engine), src, @intCast(@max(document_len, 0)), @intCast(@max(index, 0)), index_values, index_capacity, &counted[0], weight_values, weight_capacity, &counted[1], &counted[2]));
}

export fn Java_com_gosslens_Gosslens_nativeSceneSkeleton(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, index: i32, rest: jobject, bind: jobject, counts: jobject, transform: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const counted: [*]u32 = @ptrCast(@alignCast(getDirectBufferAddress(env, counts) orelse return @backingInt(abi.Status.invalid_argument)));
    const moved: *[16]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, transform) orelse return @backingInt(abi.Status.invalid_argument)));
    const rest_values: ?[*]f32 = if (getDirectBufferAddress(env, rest)) |at| @ptrCast(@alignCast(at)) else null;
    const bind_values: ?[*]f32 = if (getDirectBufferAddress(env, bind)) |at| @ptrCast(@alignCast(at)) else null;
    const capacity: usize = if (rest_values != null) @as(usize, counted[0]) * 16 else 0;
    return @backingInt(abi.goss_scene_usd_skeleton(engineFromHandle(engine), src, @intCast(@max(document_len, 0)), @intCast(@max(index, 0)), &counted[0], rest_values, capacity, bind_values, capacity, moved));
}

export fn Java_com_gosslens_Gosslens_nativeSceneUsdForgetLayers(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_scene_usd_forget_layers(e));
}

export fn Java_com_gosslens_Gosslens_nativeMaterialXToGlf(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const src = getDirectBufferAddress(env, document) orelse return -1;
    const dst = getDirectBufferAddress(env, out) orelse return -1;
    var needed: usize = 0;
    if (abi.goss_material_materialx_to_glf(e, src, @intCast(@max(document_len, 0)), dst, @intCast(@max(capacity, 0)), &needed) != .ok) return -1;
    return @intCast(@min(needed, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeMaterialReadMaterialX(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, out: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const fields: [*]u32 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_material_read_materialx(
        e,
        bytes,
        @intCast(@max(document_len, 0)),
        &fields[0],
        &fields[1],
        &fields[2],
        &fields[3],
    ));
}

export fn Java_com_gosslens_Gosslens_nativeTimingProgress(env: *JniEnv, cls: jobject, timing: jobject, local_us: i64, out: jobject) i32 {
    _ = cls;
    const timing_bytes = getDirectBufferAddress(env, timing) orelse return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument);
    const held: *const abi.Timing = @ptrCast(@alignCast(timing_bytes));
    const progress: *f32 = @ptrCast(@alignCast(out_bytes));
    const fields: [*]u32 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_timing_progress(held, local_us, progress, &fields[1], &fields[2]));
}

export fn Java_com_gosslens_Gosslens_nativeEditTransitionRegister(env: *JniEnv, cls: jobject, name: jobject, name_len: i32, otio_type: jobject, otio_type_len: i32, overlaps: i32, behaviour: i32, angle: f32, reach: f32, color: jobject) i32 {
    _ = cls;
    const name_bytes = getDirectBufferAddress(env, name) orelse return -1;
    const type_bytes = getDirectBufferAddress(env, otio_type) orelse return -1;
    const color_bytes = getDirectBufferAddress(env, color) orelse return -1;
    var id: u32 = 0;
    const status = abi.goss_edit_transition_register(
        name_bytes,
        @intCast(@max(name_len, 0)),
        type_bytes,
        @intCast(@max(otio_type_len, 0)),
        @intCast(@max(overlaps, 0)),
        @intCast(@max(behaviour, 0)),
        angle,
        reach,
        @ptrCast(@alignCast(color_bytes)),
        &id,
    );
    return if (status == .ok) @intCast(id) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeEditTransitionSample(env: *JniEnv, cls: jobject, id: i32, u: f32, v: f32, progress: f32, sample_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, sample_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const sample: *abi.TransitionSample = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_edit_transition_sample(@intCast(@max(id, 0)), u, v, progress, sample));
}

export fn Java_com_gosslens_Gosslens_nativeTemplateById(env: *JniEnv, cls: jobject, engine: i64, id: jobject, id_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, id) orelse return -1;
    var index: u32 = 0;
    const status = abi.goss_engine_template_by_id(e, bytes, @intCast(@max(id_len, 0)), &index);
    return if (status == .ok) @intCast(index) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeTemplateDigest(env: *JniEnv, cls: jobject, engine: i64, index: i32) i64 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return 0;
    var digest: u64 = 0;
    if (abi.goss_engine_template_digest(e, @intCast(@max(index, 0)), &digest) != .ok) return 0;
    return @bitCast(digest);
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutOpen(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return 0;
    var handle: u32 = 0;
    if (abi.goss_engine_autocut_open(e, &handle) != .ok) return 0;
    return @intCast(handle);
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutClose(env: *JniEnv, cls: jobject, engine: i64, autocut: i32) void {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return;
    abi.goss_engine_autocut_close(e, @intCast(@max(autocut, 0)));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAddPhoto(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, rgba: jobject, width: i32, height: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const src = getDirectBufferAddress(env, rgba) orelse return -1;
    var item: u32 = 0;
    const status = abi.goss_engine_autocut_add_photo(e, @intCast(@max(autocut, 0)), src, @intCast(@max(width, 0)), @intCast(@max(height, 0)), &item);
    return if (status == .ok) @intCast(item) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAddClip(env: *JniEnv, cls: jobject, engine: i64, autocut: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    var item: u32 = 0;
    const status = abi.goss_engine_autocut_add_clip(e, @intCast(@max(autocut, 0)), &item);
    return if (status == .ok) @intCast(item) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutClipFrame(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32, rgba: jobject, width: i32, height: i32, timestamp_us: i64) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const src = getDirectBufferAddress(env, rgba) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_autocut_clip_frame(e, @intCast(@max(autocut, 0)), @intCast(@max(item, 0)), src, @intCast(@max(width, 0)), @intCast(@max(height, 0)), timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutSetHint(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32, focus_x: f32, focus_y: f32, score: f32, look: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const look_ptr: ?*const abi.Vibe = if (getDirectBufferAddress(env, look)) |bytes| @ptrCast(@alignCast(bytes)) else null;
    return @backingInt(abi.goss_engine_autocut_set_hint(e, @intCast(@max(autocut, 0)), @intCast(@max(item, 0)), focus_x, focus_y, score, look_ptr));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAddSound(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, id: i32, samples: jobject, frame_count: i32, sample_rate: i32, channels: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const src = getDirectBufferAddress(env, samples) orelse return -1;
    var index: u32 = 0;
    const status = abi.goss_engine_autocut_add_sound(e, @intCast(@max(autocut, 0)), @bitCast(id), @ptrCast(@alignCast(src)), @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0)), &index);
    return if (status == .ok) @intCast(index) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAddSoundDescriptor(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, sound: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const bytes = getDirectBufferAddress(env, sound) orelse return -1;
    const descriptor: *const abi.AutoCutSound = @ptrCast(@alignCast(bytes));
    var index: u32 = 0;
    const status = abi.goss_engine_autocut_add_sound_descriptor(e, @intCast(@max(autocut, 0)), descriptor, &index);
    return if (status == .ok) @intCast(index) else -1;
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutSoundAt(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, index: i32, sound_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, sound_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const sound: *abi.AutoCutSound = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_sound_at(e, @intCast(@max(autocut, 0)), @intCast(@max(index, 0)), sound));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutItemAt(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, index: i32, item_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, item_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const item: *abi.AutoCutItem = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_item_at(e, @intCast(@max(autocut, 0)), @intCast(@max(index, 0)), item));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutShotCount(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32) i32 {
    _ = env;
    _ = cls;
    const e = engineFromHandle(engine) orelse return 0;
    var count: u32 = 0;
    if (abi.goss_engine_autocut_shot_count(e, @intCast(@max(autocut, 0)), @intCast(@max(item, 0)), &count) != .ok) return 0;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutShotAt(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32, index: i32, shot_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, shot_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const shot: *abi.EditShot = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_shot_at(e, @intCast(@max(autocut, 0)), @intCast(@max(item, 0)), @intCast(@max(index, 0)), shot));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutPlan(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, template_id: jobject, template_id_len: i32, sound_index: i32, seed: i32, plan_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, plan_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const plan: *abi.AutoCutPlan = @ptrCast(@alignCast(bytes));
    const id = getDirectBufferAddress(env, template_id);
    return @backingInt(abi.goss_engine_autocut_plan(e, @intCast(@max(autocut, 0)), id, @intCast(@max(template_id_len, 0)), @bitCast(sound_index), @bitCast(seed), plan));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAttachModel(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, model: jobject, model_len: i32, binding: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.AutoCutModel = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_engine_autocut_attach_model(e, @intCast(@max(autocut, 0)), bytes, @intCast(@max(model_len, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAttachRecognizer(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, model: jobject, model_len: i32, dictionary: jobject, dictionary_len: i32, binding: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const dict = getDirectBufferAddress(env, dictionary) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.AutoCutRecognizer = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_engine_autocut_attach_recognizer(e, @intCast(@max(autocut, 0)), bytes, @intCast(@max(model_len, 0)), dict, @intCast(@max(dictionary_len, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAttachRecognizerHead(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, model: jobject, model_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_engine_autocut_attach_recognizer_head(e, @intCast(@max(autocut, 0)), bytes, @intCast(@max(model_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAttachTranslator(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, model: jobject, model_len: i32, tokens: jobject, tokens_len: i32, binding: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const toks = getDirectBufferAddress(env, tokens) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.AutoCutTranslator = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_engine_autocut_attach_translator(e, @intCast(@max(autocut, 0)), bytes, @intCast(@max(model_len, 0)), toks, @intCast(@max(tokens_len, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutClipAudio(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32, samples: jobject, frame_count: i32, sample_rate: i32, channels: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, samples) orelse return @backingInt(abi.Status.invalid_argument);
    const pcm: [*]const f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_clip_audio(e, @intCast(@max(autocut, 0)), @intCast(@max(item, 0)), pcm, @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutSetShotHint(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, item: i32, hint: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, hint) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.AutoCutShotHint = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_set_shot_hint(e, @intCast(@max(autocut, 0)), @intCast(@max(item, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutRequireCaption(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, floor: f32, languages: jobject, languages_len: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes: ?[*]const u8 = if (getDirectBufferAddress(env, languages)) |b| b else null;
    return @backingInt(abi.goss_engine_autocut_require_caption(e, @intCast(@max(autocut, 0)), floor, bytes, @intCast(@max(languages_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutAddCaption(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, caption: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, caption) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.AutoCutCaption = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_add_caption(e, @intCast(@max(autocut, 0)), want));
}

/// Answers how many spans the plan placed; a null buffer asks for the count,
/// and a negative answer is the failure.
export fn Java_com_gosslens_Gosslens_nativeAutoCutCaptions(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const out_bytes: ?[*]abi.AutoCutCaptionSpan = if (getDirectBufferAddress(env, out)) |b| @ptrCast(@alignCast(b)) else null;
    var count: u32 = 0;
    const status = abi.goss_engine_autocut_captions(e, @intCast(@max(autocut, 0)), out_bytes, @intCast(@max(capacity, 0)), &count);
    if (status != .ok) return -1;
    return @intCast(count);
}

/// Answers the lens's length; a null out asks for the size, and a negative
/// answer is the failure.
export fn Java_com_gosslens_Gosslens_nativeAutoCutToOtio(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, prefix: jobject, prefix_len: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return -1;
    const prefix_bytes = getDirectBufferAddress(env, prefix) orelse return -1;
    const out_bytes: ?[*]u8 = if (getDirectBufferAddress(env, out)) |b| b else null;
    var needed: usize = 0;
    var losses: u32 = 0;
    const status = abi.goss_engine_autocut_to_otio(e, @intCast(@max(autocut, 0)), prefix_bytes, @intCast(@max(prefix_len, 0)), out_bytes, @intCast(@max(capacity, 0)), &needed, &losses);
    if (status != .ok) return -1;
    return @intCast(@min(needed, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeEditTransitionCount(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_edit_transition_count());
}

export fn Java_com_gosslens_Gosslens_nativeEditTransitionName(env: *JniEnv, cls: jobject, id: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out) orelse return -1;
    var needed: usize = 0;
    if (abi.goss_edit_transition_name(@intCast(@max(id, 0)), bytes, @intCast(@max(capacity, 0)), &needed) != .ok) return -1;
    return @intCast(@min(needed, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeEditImportedTransitionCount(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_edit_imported_transition_count());
}

export fn Java_com_gosslens_Gosslens_nativeEditImportedTransitionName(env: *JniEnv, cls: jobject, import_id: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out) orelse return -1;
    var needed: usize = 0;
    if (abi.goss_edit_imported_transition_name(@intCast(@max(import_id, 0)), bytes, @intCast(@max(capacity, 0)), &needed) != .ok) return -1;
    return @intCast(@min(needed, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeEditTransitionByName(env: *JniEnv, cls: jobject, name: jobject, name_len: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, name) orelse return -1;
    var id: u32 = 0;
    if (abi.goss_edit_transition_by_name(bytes, @intCast(@max(name_len, 0)), &id) != .ok) return -1;
    return @intCast(id);
}

export fn Java_com_gosslens_Gosslens_nativeAutoCutCutAt(env: *JniEnv, cls: jobject, engine: i64, autocut: i32, index: i32, cut_buffer: jobject) i32 {
    _ = cls;
    const e = engineFromHandle(engine) orelse return @backingInt(abi.Status.invalid_argument);
    const bytes = getDirectBufferAddress(env, cut_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const cut: *abi.AutoCutCut = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_engine_autocut_cut_at(e, @intCast(@max(autocut, 0)), @intCast(@max(index, 0)), cut));
}

export fn Java_com_gosslens_Gosslens_nativeObjectClassName(env: *JniEnv, cls: jobject, class_index: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return 0;
    const name = std.mem.span(abi.goss_object_class_name(@intCast(@max(class_index, 0))));
    const n: usize = @min(name.len, @as(usize, @intCast(@max(capacity, 0))));
    @memcpy(bytes[0..n], name[0..n]);
    return @intCast(n);
}

export fn Java_com_gosslens_Gosslens_nativeEnableClothingSegmentation(env: *JniEnv, cls: jobject, session: i64, model_buffer: jobject, model_len: i32, threads: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, model_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_clothing_segmentation(sessionFromHandle(session), bytes, @intCast(@max(model_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDisableClothingSegmentation(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_clothing_segmentation(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeSetUpscaler(env: *JniEnv, cls: jobject, session: i64, mode: i32, sharpness: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_upscaler(sessionFromHandle(session), @intCast(@max(mode, 0)), sharpness));
}

export fn Java_com_gosslens_Gosslens_nativeEnablePetFace(env: *JniEnv, cls: jobject, session: i64, dog_buffer: jobject, dog_len: i32, cat_buffer: jobject, cat_len: i32, threads: i32) i32 {
    _ = cls;
    const dog_model = getDirectBufferAddress(env, dog_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const cat_model = getDirectBufferAddress(env, cat_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_enable_pet_face(sessionFromHandle(session), dog_model, @intCast(@max(dog_len, 0)), cat_model, @intCast(@max(cat_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDisablePetFace(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_pet_face(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativePetFaceResult(env: *JniEnv, cls: jobject, session: i64, result_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, result_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const result: *abi.PetFaceResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_pet_face_result(sessionFromHandle(session), result));
}

export fn Java_com_gosslens_Gosslens_nativePetJoint(env: *JniEnv, cls: jobject, session: i64, joint: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const xyz: *[3]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_pet_joint(sessionFromHandle(session), @intCast(@max(joint, 0)), xyz));
}

export fn Java_com_gosslens_Gosslens_nativeFacePose(env: *JniEnv, cls: jobject, session: i64, matrix_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, matrix_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const matrix: *[16]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_face_pose(sessionFromHandle(session), matrix));
}

export fn Java_com_gosslens_Gosslens_nativeFaceRegion(env: *JniEnv, cls: jobject, session: i64, region: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[3]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_face_region(sessionFromHandle(session), @intCast(@max(region, 0)), out));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceBegin(env: *JniEnv, cls: jobject, session: i64, config: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, config) orelse return @backingInt(abi.Status.invalid_argument);
    const cfg: *const abi.AssuranceConfig = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_assurance_begin(sessionFromHandle(session), cfg));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceAttachModel(env: *JniEnv, cls: jobject, session: i64, kind: i32, model: jobject, model_len: i32, binding: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.AssuranceModel = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_session_assurance_attach_model(sessionFromHandle(session), @intCast(@max(kind, 0)), bytes, @intCast(@max(model_len, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceState(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.AssuranceState = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_assurance_state(sessionFromHandle(session), out));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceResult(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.AssuranceResult = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_assurance_result(sessionFromHandle(session), out));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceEnd(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_assurance_end(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceAgeBinding(env: *JniEnv, cls: jobject, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.AssuranceModel = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_assurance_age_binding(out));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceModelDigest(env: *JniEnv, cls: jobject, session: i64, kind: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[32]u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_assurance_model_digest(sessionFromHandle(session), @intCast(@max(kind, 0)), out));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyBegin(env: *JniEnv, cls: jobject, session: i64, config: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, config) orelse return @backingInt(abi.Status.invalid_argument);
    const cfg: *const abi.SafetyConfig = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_begin(sessionFromHandle(session), cfg));
}

export fn Java_com_gosslens_Gosslens_nativeSafetySubmit(env: *JniEnv, cls: jobject, session: i64, observations: jobject, count: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, observations) orelse return @backingInt(abi.Status.invalid_argument);
    const src: [*]const abi.SafetyObservation = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_submit(sessionFromHandle(session), src, @intCast(@max(count, 0))));
}

/// Answers how many verdicts the run holds, or a negative number on refusal,
/// writing up to capacity of them.
export fn Java_com_gosslens_Gosslens_nativeSafetyVerdicts(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const dst: [*]abi.SafetyVerdict = @ptrCast(@alignCast(bytes));
    var count: u32 = 0;
    if (abi.goss_session_safety_verdicts(sessionFromHandle(session), dst, @intCast(@max(capacity, 0)), &count) != .ok) return -1;
    return @intCast(@min(count, std.math.maxInt(i32)));
}

/// Answers how many bytes the normalised text took, or a negative number.
export fn Java_com_gosslens_Gosslens_nativeSafetyNormaliseText(env: *JniEnv, cls: jobject, text: jobject, length: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, text) orelse return -1;
    const dst = getDirectBufferAddress(env, out) orelse return -1;
    var wrote: usize = 0;
    if (abi.goss_safety_normalise_text(src, @intCast(@max(length, 0)), dst, @intCast(@max(capacity, 0)), &wrote) != .ok) return -1;
    return @intCast(@min(wrote, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyCalibrated(env: *JniEnv, cls: jobject, category: i32, language: jobject, language_length: i32, out_buffer: jobject) i32 {
    _ = cls;
    const tag = getDirectBufferAddress(env, language);
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const floats: [*]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_safety_calibrated(@intCast(@max(category, 0)), tag, @intCast(@max(language_length, 0)), &floats[0], &floats[1]));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyCompoundConfidence(env: *JniEnv, cls: jobject, heard: f32, translation: f32) f32 {
    _ = env;
    _ = cls;
    var out: f32 = 0;
    if (abi.goss_safety_compound_confidence(heard, translation, &out) != .ok) return 0;
    return out;
}

export fn Java_com_gosslens_Gosslens_nativeSafetySubmitTranslation(env: *JniEnv, cls: jobject, session: i64, translated: jobject, length: i32, heard_confidence: f32, translation_confidence: f32, into: jobject, into_length: i32, timestamp_us: i64) i32 {
    _ = cls;
    const body = getDirectBufferAddress(env, translated) orelse return @backingInt(abi.Status.invalid_argument);
    const tag = getDirectBufferAddress(env, into);
    return @backingInt(abi.goss_session_safety_submit_translation(sessionFromHandle(session), body, @intCast(@max(length, 0)), heard_confidence, translation_confidence, tag, @intCast(@max(into_length, 0)), timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyRequireTranscript(env: *JniEnv, cls: jobject, session: i64, floor: f32, languages: jobject, length: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, languages);
    return @backingInt(abi.goss_session_safety_require_transcript(sessionFromHandle(session), floor, bytes, @intCast(@max(length, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSafetySubmitTranscript(env: *JniEnv, cls: jobject, session: i64, said: jobject, length: i32, confidence: f32, language: jobject, language_length: i32, timestamp_us: i64) i32 {
    _ = cls;
    const body = getDirectBufferAddress(env, said) orelse return @backingInt(abi.Status.invalid_argument);
    const tag = getDirectBufferAddress(env, language);
    return @backingInt(abi.goss_session_safety_submit_transcript(sessionFromHandle(session), body, @intCast(@max(length, 0)), confidence, tag, @intCast(@max(language_length, 0)), timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeSafetySubmitText(env: *JniEnv, cls: jobject, session: i64, text: jobject, length: i32, timestamp_us: i64) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, text) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_safety_submit_text(sessionFromHandle(session), bytes, @intCast(@max(length, 0)), timestamp_us));
}

/// Answers the text's hash, or zero when it carries too few words to tell.
export fn Java_com_gosslens_Gosslens_nativeSafetyHashText(env: *JniEnv, cls: jobject, text: jobject, length: i32) i64 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, text) orelse return 0;
    var out: u64 = 0;
    if (abi.goss_safety_hash_text(bytes, @intCast(@max(length, 0)), &out) != .ok) return 0;
    return @bitCast(out);
}

/// Answers the window's hash, or zero for silence or a window too short.
export fn Java_com_gosslens_Gosslens_nativeSafetyHashAudio(env: *JniEnv, cls: jobject, samples: jobject, frame_count: i32) i64 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, samples) orelse return 0;
    const floats: [*]const f32 = @ptrCast(@alignCast(bytes));
    var out: u64 = 0;
    if (abi.goss_safety_hash_audio(floats, @intCast(@max(frame_count, 0)), &out) != .ok) return 0;
    return @bitCast(out);
}

export fn Java_com_gosslens_Gosslens_nativeSafetyAudioWindow(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_safety_audio_window());
}

/// Answers the picture's hash, or zero when it carries too little structure
/// to tell from any other blank one.
/// Answers how many regions were removed, or zero when none could be.
export fn Java_com_gosslens_Gosslens_nativeSafetyRedact(env: *JniEnv, cls: jobject, engine: i64, pixels: jobject, width: i32, height: i32, stride: i32, regions: jobject, count: i32) i32 {
    _ = cls;
    const plane = getDirectBufferAddress(env, pixels) orelse return 0;
    const bytes = getDirectBufferAddress(env, regions) orelse return 0;
    const src: [*]const abi.SafetyRedaction = @ptrCast(@alignCast(bytes));
    const done = abi.goss_safety_redact(engineFromHandle(engine), plane, @intCast(@max(width, 0)), @intCast(@max(height, 0)), @intCast(@max(stride, 0)), src, @intCast(@max(count, 0)));
    return @intCast(@min(done, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyExplicitBinding(env: *JniEnv, cls: jobject, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.SafetyModel = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_safety_explicit_binding(out));
}

/// Writes the tensor count then the named tensor's length into the buffer.
export fn Java_com_gosslens_Gosslens_nativeSafetyAttachActivity(env: *JniEnv, cls: jobject, session: i64, model: jobject, length: i32, binding: jobject) i32 {
    _ = cls;
    const model_bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.SafetyActivityModel = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_session_safety_attach_activity(sessionFromHandle(session), model_bytes, @intCast(@max(length, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyClipFilled(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const words: [*]u32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_clip_filled(sessionFromHandle(session), &words[0], &words[1]));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyAttachAudio(env: *JniEnv, cls: jobject, session: i64, model: jobject, length: i32, binding: jobject) i32 {
    _ = cls;
    const model_bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.SafetyAudioModel = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_session_safety_attach_audio(sessionFromHandle(session), model_bytes, @intCast(@max(length, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeSafetySubmitAudio(env: *JniEnv, cls: jobject, session: i64, samples: jobject, frame_count: i32, timestamp_us: i64) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, samples) orelse return @backingInt(abi.Status.invalid_argument);
    const floats: [*]const f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_submit_audio(sessionFromHandle(session), floats, @intCast(@max(frame_count, 0)), timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyAttachPrompts(env: *JniEnv, cls: jobject, session: i64, model: jobject, model_length: i32, table: jobject, table_length: i32, binding: jobject) i32 {
    _ = cls;
    const model_bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const table_bytes = getDirectBufferAddress(env, table) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.SafetyModel = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_session_safety_attach_prompts(sessionFromHandle(session), model_bytes, @intCast(@max(model_length, 0)), table_bytes, @intCast(@max(table_length, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyPromptedCount(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_safety_prompted_count());
}

/// Answers how many bytes the name took, or a negative number on refusal.
export fn Java_com_gosslens_Gosslens_nativeSafetyPromptedAt(env: *JniEnv, cls: jobject, index: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var wrote: usize = 0;
    if (abi.goss_safety_prompted_at(@intCast(@max(index, 0)), bytes, @intCast(@max(capacity, 0)), &wrote) != .ok) return -1;
    return @intCast(@min(wrote, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyRecommendedBinding(env: *JniEnv, cls: jobject, kind: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.SafetyModel = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_safety_recommended_binding(@intCast(@max(kind, 0)), out));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyRecommendedCount(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_safety_recommended_count());
}

export fn Java_com_gosslens_Gosslens_nativeSafetyOutputs(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const tensors: *u32 = @ptrCast(@alignCast(bytes));
    const length: *usize = @ptrFromInt(@intFromPtr(bytes) + 8);
    return @backingInt(abi.goss_session_safety_outputs(sessionFromHandle(session), tensors, length));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyMotion(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const words: [*]u32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_motion(sessionFromHandle(session), &words[0], &words[1]));
}

export fn Java_com_gosslens_Gosslens_nativeSafetySkipped(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const words: [*]u32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_skipped(sessionFromHandle(session), &words[0], &words[1]));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyProgress(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const words: [*]u32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_progress(sessionFromHandle(session), &words[0], &words[1]));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyHashPicture(env: *JniEnv, cls: jobject, luma: jobject, width: i32, height: i32, stride: i32) i64 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, luma) orelse return 0;
    var out: u64 = 0;
    if (abi.goss_safety_hash_picture(bytes, @intCast(@max(width, 0)), @intCast(@max(height, 0)), @intCast(@max(stride, 0)), &out) != .ok) return 0;
    return @bitCast(out);
}

export fn Java_com_gosslens_Gosslens_nativeSiteReferenceBytes(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_site_reference_bytes());
}

/// place_buffer holds one goss_site_place; out_buffer takes the stored bytes.
/// Answers how many bytes were written, or a negative number.
export fn Java_com_gosslens_Gosslens_nativeSiteCapture(env: *JniEnv, cls: jobject, place_buffer: jobject, luma: jobject, width: i32, height: i32, stride: i32, captured_us: i64, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const place: *const abi.SitePlace = @ptrCast(@alignCast(getDirectBufferAddress(env, place_buffer) orelse return -1));
    const pixels = getDirectBufferAddress(env, luma) orelse return -1;
    const dst = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var wrote: usize = 0;
    if (abi.goss_site_capture(place, pixels, @intCast(@max(width, 0)), @intCast(@max(height, 0)), @intCast(@max(stride, 0)), captured_us, dst, @intCast(@max(capacity, 0)), &wrote) != .ok) return -1;
    return @intCast(@min(wrote, std.math.maxInt(i32)));
}

/// out_buffer takes one goss_site_change.
export fn Java_com_gosslens_Gosslens_nativeSiteCompare(env: *JniEnv, cls: jobject, reference: jobject, reference_len: i32, place_buffer: jobject, luma: jobject, width: i32, height: i32, stride: i32, now_us: i64, out_buffer: jobject) i32 {
    _ = cls;
    const stored = getDirectBufferAddress(env, reference) orelse return @backingInt(abi.Status.invalid_argument);
    const place: *const abi.SitePlace = @ptrCast(@alignCast(getDirectBufferAddress(env, place_buffer) orelse return @backingInt(abi.Status.invalid_argument)));
    const pixels = getDirectBufferAddress(env, luma) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.SiteChange = @ptrCast(@alignCast(getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_site_compare(stored, @intCast(@max(reference_len, 0)), place, pixels, @intCast(@max(width, 0)), @intCast(@max(height, 0)), @intCast(@max(stride, 0)), now_us, out));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyReferences(env: *JniEnv, cls: jobject, session: i64, references: jobject, count: i32, threshold: f32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, references) orelse return @backingInt(abi.Status.invalid_argument);
    const src: [*]const abi.SafetyReference = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_safety_references(sessionFromHandle(session), src, @intCast(@max(count, 0)), threshold));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyMaxReferences(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_safety_max_references());
}

export fn Java_com_gosslens_Gosslens_nativeSafetyAttachModel(env: *JniEnv, cls: jobject, session: i64, model: jobject, length: i32, binding: jobject) i32 {
    _ = cls;
    const model_bytes = getDirectBufferAddress(env, model) orelse return @backingInt(abi.Status.invalid_argument);
    const bind_bytes = getDirectBufferAddress(env, binding) orelse return @backingInt(abi.Status.invalid_argument);
    const want: *const abi.SafetyModel = @ptrCast(@alignCast(bind_bytes));
    return @backingInt(abi.goss_session_safety_attach_model(sessionFromHandle(session), model_bytes, @intCast(@max(length, 0)), want));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyModelDigest(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_safety_model_digest(sessionFromHandle(session), bytes));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyEnd(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_safety_end(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyCategoryCount(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_safety_category_count());
}

/// Writes the category's number, modality and sense as three words, then its
/// name, and answers the name's length so one call carries the whole row.
export fn Java_com_gosslens_Gosslens_nativeSafetyCategoryAt(env: *JniEnv, cls: jobject, index: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return 0;
    const header: [*]u32 = @ptrCast(@alignCast(bytes));
    const room: usize = @intCast(@max(capacity - 12, 0));
    var len: usize = 0;
    if (abi.goss_safety_category_at(@intCast(@max(index, 0)), &header[0], &header[1], &header[2], bytes + 12, room, &len) != .ok) return 0;
    return @intCast(@min(len, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeSafetyTaxonomyVersion(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_safety_taxonomy_version());
}

export fn Java_com_gosslens_Gosslens_nativeAbiStructCount(env: *JniEnv, cls: jobject) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_abi_struct_count());
}

export fn Java_com_gosslens_Gosslens_nativeAbiStructBytes(env: *JniEnv, cls: jobject, index: i32) i32 {
    _ = env;
    _ = cls;
    return @intCast(abi.goss_abi_struct_bytes(@intCast(@max(index, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeAbiStructName(env: *JniEnv, cls: jobject, index: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return 0;
    var len: usize = 0;
    if (abi.goss_abi_struct_name(@intCast(@max(index, 0)), bytes, @intCast(@max(capacity, 0)), &len) != .ok) return 0;
    return @intCast(@min(len, std.math.maxInt(i32)));
}

export fn Java_com_gosslens_Gosslens_nativeAssuranceLivenessBinding(env: *JniEnv, cls: jobject, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *abi.AssuranceModel = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_assurance_liveness_binding(out));
}

export fn Java_com_gosslens_Gosslens_nativeBodyJoint(env: *JniEnv, cls: jobject, session: i64, joint: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[3]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_body_joint(sessionFromHandle(session), @intCast(@max(joint, 0)), out));
}

export fn Java_com_gosslens_Gosslens_nativeHandJoint(env: *JniEnv, cls: jobject, session: i64, hand_index: i32, joint: i32, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[3]f32 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_hand_joint(sessionFromHandle(session), @intCast(@max(hand_index, 0)), @intCast(@max(joint, 0)), out));
}

/// info_buffer receives {encoded_len: u64, width: u32, height: u32};
/// a too-small data buffer still fills it, so the caller can retry
/// with the exact size (the ABI's own probe contract).
export fn Java_com_gosslens_Gosslens_nativeCapturePhoto(env: *JniEnv, cls: jobject, engine: i64, session: i64, data_buffer: jobject, data_capacity: i64, info_buffer: jobject) i32 {
    _ = cls;
    const info_bytes = getDirectBufferAddress(env, info_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const info: *extern struct { encoded_len: u64, width: u32, height: u32 } = @ptrCast(@alignCast(info_bytes));
    const data = getDirectBufferAddress(env, data_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var encoded_len: usize = 0;
    var width: u32 = 0;
    var height: u32 = 0;
    const status = abi.goss_engine_capture_photo(engineFromHandle(engine), sessionFromHandle(session), @ptrCast(data), @intCast(@max(data_capacity, 0)), &encoded_len, &width, &height);
    info.encoded_len = encoded_len;
    info.width = width;
    info.height = height;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeCaptureStill(env: *JniEnv, cls: jobject, engine: i64, session: i64, width: i32, height: i32, supersample: i32, format: i32, quality: i32, color_space: i32, bit_depth: i32, data_buffer: jobject, data_capacity: i64, info_buffer: jobject) i32 {
    _ = cls;
    const info_bytes = getDirectBufferAddress(env, info_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const info: *extern struct { encoded_len: u64, width: u32, height: u32 } = @ptrCast(@alignCast(info_bytes));
    const data = getDirectBufferAddress(env, data_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var config: abi.CaptureConfig = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .supersample = @intCast(@max(supersample, 0)),
        .format = @intCast(@max(format, 0)),
        .quality = @intCast(@max(quality, 0)),
        .color_space = @intCast(@max(color_space, 0)),
        .bit_depth = @intCast(@max(bit_depth, 0)),
    };
    var encoded_len: usize = 0;
    var out_width: u32 = 0;
    var out_height: u32 = 0;
    const status = abi.goss_engine_capture_still(engineFromHandle(engine), sessionFromHandle(session), &config, @ptrCast(data), @intCast(@max(data_capacity, 0)), &encoded_len, &out_width, &out_height);
    info.encoded_len = encoded_len;
    info.width = out_width;
    info.height = out_height;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeCaptureLiveFrame(env: *JniEnv, cls: jobject, engine: i64, session: i64, format: i32, data_buffer: jobject, data_capacity: i64, info_buffer: jobject) i32 {
    _ = cls;
    const info_bytes = getDirectBufferAddress(env, info_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const info: *extern struct { width: u32, height: u32 } = @ptrCast(@alignCast(info_bytes));
    const data = getDirectBufferAddress(env, data_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var width: u32 = 0;
    var height: u32 = 0;
    const status = abi.goss_engine_capture_live_frame(engineFromHandle(engine), sessionFromHandle(session), @intCast(@max(format, 0)), @ptrCast(data), @intCast(@max(data_capacity, 0)), &width, &height);
    info.width = width;
    info.height = height;
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeRecordingStart(env: *JniEnv, cls: jobject, engine: i64, session: i64, path_buffer: jobject, path_len: i32, width: i32, height: i32, bitrate: i32, codec: i32, realtime: i32) i32 {
    _ = cls;
    const path = getDirectBufferAddress(env, path_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const config: abi.RecordingConfig = .{
        .width = @intCast(@max(width, 0)),
        .height = @intCast(@max(height, 0)),
        .bitrate_bps = @intCast(@max(bitrate, 0)),
        .codec = @intCast(@max(codec, 0)),
    };
    const set = abi.goss_engine_recording_set_realtime(engineFromHandle(engine), realtime != 0);
    if (set != .ok) return @backingInt(set);
    return @backingInt(abi.goss_engine_recording_start(engineFromHandle(engine), sessionFromHandle(session), @ptrCast(path), @intCast(@max(path_len, 0)), &config));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitAudio(env: *JniEnv, cls: jobject, session: i64, samples_buffer: jobject, frame_count: i32, sample_rate: i32, channels: i32, timestamp_us: i64) i32 {
    _ = cls;
    const samples = getDirectBufferAddress(env, samples_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_submit_audio(sessionFromHandle(session), @ptrCast(@alignCast(samples)), @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0)), timestamp_us));
}

/// state_buffer packs goss_world_state; planes_buffer and
/// anchors_buffer pack their arrays; light_buffer the light estimate.
export fn Java_com_gosslens_Gosslens_nativeSubmitWorld(env: *JniEnv, cls: jobject, session: i64, state_buffer: jobject, planes_buffer: jobject, plane_count: i32, anchors_buffer: jobject, anchor_count: i32, light_buffer: jobject) i32 {
    _ = cls;
    const state = getDirectBufferAddress(env, state_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const planes: ?[*]const abi.WorldPlane = if (plane_count > 0)
        @ptrCast(@alignCast(getDirectBufferAddress(env, planes_buffer) orelse return @backingInt(abi.Status.invalid_argument)))
    else
        null;
    const anchors: ?[*]const abi.WorldAnchor = if (anchor_count > 0)
        @ptrCast(@alignCast(getDirectBufferAddress(env, anchors_buffer) orelse return @backingInt(abi.Status.invalid_argument)))
    else
        null;
    const light: ?*const abi.WorldLight = if (getDirectBufferAddress(env, light_buffer)) |raw| @ptrCast(@alignCast(raw)) else null;
    return @backingInt(abi.goss_session_submit_world(sessionFromHandle(session), @ptrCast(@alignCast(state)), planes, @intCast(@max(plane_count, 0)), anchors, @intCast(@max(anchor_count, 0)), light));
}

export fn Java_com_gosslens_Gosslens_nativeRecordingStop(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_engine_recording_stop(engineFromHandle(engine)));
}

export fn Java_com_gosslens_Gosslens_nativeOpenClip(env: *JniEnv, cls: jobject, session: i64, path: jobject, path_len: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, path) orelse return -1;
    var clip: u32 = 0;
    if (abi.goss_session_open_clip(sessionFromHandle(session), bytes, @intCast(@max(path_len, 0)), &clip) != .ok) return -1;
    return @intCast(clip);
}

export fn Java_com_gosslens_Gosslens_nativeClipSubmitFrame(env: *JniEnv, cls: jobject, session: i64, clip: i32, timestamp_us: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_clip_submit_frame(sessionFromHandle(session), @intCast(@max(clip, 0)), timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeClipSeek(env: *JniEnv, cls: jobject, session: i64, clip: i32, target_us: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_clip_seek(sessionFromHandle(session), @intCast(@max(clip, 0)), target_us));
}

/// The clip info as a raw struct in a direct buffer, the same crossing the engine
/// and session reports take.
export fn Java_com_gosslens_Gosslens_nativeClipInfo(env: *JniEnv, cls: jobject, session: i64, clip: i32, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var info: abi.ClipInfo = undefined;
    const status = abi.goss_session_clip_info(sessionFromHandle(session), @intCast(@max(clip, 0)), &info);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.ClipInfo)], std.mem.asBytes(&info));
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeClipStep(env: *JniEnv, cls: jobject, session: i64, clip: i32, frames: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_clip_step(sessionFromHandle(session), @intCast(@max(clip, 0)), frames));
}

/// The perception record into a direct buffer, with the needed size answered when
/// it does not fit, so a caller sizes once rather than guessing.
export fn Java_com_gosslens_Gosslens_nativePerceptionSnapshot(env: *JniEnv, cls: jobject, session: i64, select: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var written: usize = 0;
    const status = abi.goss_session_perception_snapshot(sessionFromHandle(session), @bitCast(select), out_bytes, @intCast(@max(capacity, 0)), &written);
    if (status != .ok and status != .again) return -1;
    return @intCast(@min(written, @as(usize, std.math.maxInt(i32))));
}

/// Events into a direct buffer as their raw structs, returning the count, with the
/// drop count written into the first eight bytes of a second buffer.
export fn Java_com_gosslens_Gosslens_nativeAnnotate(env: *JniEnv, cls: jobject, session: i64, desc: jobject, text: jobject, text_len: i32) i32 {
    _ = cls;
    const desc_bytes = getDirectBufferAddress(env, desc) orelse return @backingInt(abi.Status.invalid_argument);
    var a: abi.AnnotationDesc = undefined;
    @memcpy(std.mem.asBytes(&a), desc_bytes[0..@sizeOf(abi.AnnotationDesc)]);
    const text_bytes = if (text_len > 0) getDirectBufferAddress(env, text) else null;
    return @backingInt(abi.goss_session_annotate(sessionFromHandle(session), &a, text_bytes, @intCast(@max(text_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeAnnotationRemove(env: *JniEnv, cls: jobject, session: i64, id: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_annotation_remove(sessionFromHandle(session), @bitCast(id)));
}

export fn Java_com_gosslens_Gosslens_nativeAnnotationClear(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_annotation_clear(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeAnnotationCount(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var count: u32 = 0;
    var refused: u64 = 0;
    if (abi.goss_session_annotation_count(sessionFromHandle(session), &count, &refused) != .ok) return -1;
    @memcpy(out_bytes[0..8], std.mem.asBytes(&refused));
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeEgressConfigure(env: *JniEnv, cls: jobject, session: i64, config: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, config) orelse return @backingInt(abi.Status.invalid_argument);
    var cfg: abi.EgressConfig = undefined;
    @memcpy(std.mem.asBytes(&cfg), bytes[0..@sizeOf(abi.EgressConfig)]);
    return @backingInt(abi.goss_session_egress_configure(sessionFromHandle(session), &cfg));
}

export fn Java_com_gosslens_Gosslens_nativeEgressRequest(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_egress_request(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeEgressDecide(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var decision: abi.EgressDecision = undefined;
    const status = abi.goss_session_egress_decide(sessionFromHandle(session), &decision);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.EgressDecision)], std.mem.asBytes(&decision));
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativePollEvents(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity: i32, dropped_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const dropped_bytes = getDirectBufferAddress(env, dropped_buffer) orelse return -1;
    var count: u32 = 0;
    var dropped: u64 = 0;
    const out: [*]abi.Event = @ptrCast(@alignCast(out_bytes));
    if (abi.goss_session_poll_events(sessionFromHandle(session), out, @intCast(@max(capacity, 0)), &count, &dropped) != .ok) return -1;
    @memcpy(dropped_bytes[0..8], std.mem.asBytes(&dropped));
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativePerceptionJson(env: *JniEnv, cls: jobject, session: i64, select: i32, out_buffer: jobject, capacity: i32) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    var written: usize = 0;
    const status = abi.goss_session_perception_json(sessionFromHandle(session), @bitCast(select), out_bytes, @intCast(@max(capacity, 0)), &written);
    if (status != .ok and status != .again) return -1;
    return @intCast(@min(written, @as(usize, std.math.maxInt(i32))));
}

export fn Java_com_gosslens_Gosslens_nativeMediaCapabilities(env: *JniEnv, cls: jobject, engine: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var caps: abi.MediaCapabilities = undefined;
    const status = abi.goss_engine_media_capabilities(engineFromHandle(engine), &caps);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.MediaCapabilities)], std.mem.asBytes(&caps));
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeCloseClip(env: *JniEnv, cls: jobject, session: i64, clip: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_close_clip(sessionFromHandle(session), @intCast(@max(clip, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeRecordingPause(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_engine_recording_pause(engineFromHandle(engine)));
}

export fn Java_com_gosslens_Gosslens_nativeRecordingResume(env: *JniEnv, cls: jobject, engine: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_engine_recording_resume(engineFromHandle(engine)));
}

export fn Java_com_gosslens_Gosslens_nativeReportInterruption(env: *JniEnv, cls: jobject, session: i64, kind: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_report_interruption(sessionFromHandle(session), kind));
}

/// The recording report as a raw struct in a direct buffer, the same one
/// crossing the engine and session reports take.
export fn Java_com_gosslens_Gosslens_nativeRecordingReport(env: *JniEnv, cls: jobject, engine: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    // Filled on the stack and copied out as bytes, the way every other report here is:
    // a direct ByteBuffer's address carries no alignment the type system can see.
    var report: abi.RecordingReport = undefined;
    const status = abi.goss_engine_recording_read_report(engineFromHandle(engine), &report);
    if (status == .ok) @memcpy(out_bytes[0..@sizeOf(abi.RecordingReport)], std.mem.asBytes(&report));
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeEnableBeauty(env: *JniEnv, cls: jobject, session: i64, path_buffer: jobject, path_len: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, path_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    // The op takes a NUL-terminated string and a direct ByteBuffer is not one, so the
    // path is copied and terminated rather than read past its end until a zero turns up.
    const len: usize = @intCast(@max(path_len, 0));
    if (len == 0 or len >= max_jni_embedding) return @backingInt(abi.Status.invalid_argument);
    var path: [max_jni_embedding]u8 = undefined;
    @memcpy(path[0..len], bytes[0..len]);
    path[len] = 0;
    return @backingInt(abi.goss_session_enable_beauty(sessionFromHandle(session), @ptrCast(&path)));
}

export fn Java_com_gosslens_Gosslens_nativeDisableBeauty(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_disable_beauty(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeSetBeauty(env: *JniEnv, cls: jobject, session: i64, effect: i32, value: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_beauty(sessionFromHandle(session), effect, value));
}

export fn Java_com_gosslens_Gosslens_nativeBeautifyFrame(
    env: *JniEnv,
    cls: jobject,
    session: i64,
    rgba_in: jobject,
    rgba_out: jobject,
    width: i32,
    height: i32,
) i32 {
    _ = cls;
    const source = getDirectBufferAddress(env, rgba_in) orelse return @backingInt(abi.Status.invalid_argument);
    const destination = getDirectBufferAddress(env, rgba_out) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_beautify_frame(sessionFromHandle(session), source, @intCast(@max(width, 0)), @intCast(@max(height, 0)), destination));
}

export fn Java_com_gosslens_Gosslens_nativeActivateLens(env: *JniEnv, cls: jobject, session: i64, manifest_buffer: jobject, manifest_len: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, manifest_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_activate_lens(sessionFromHandle(session), bytes, @intCast(@max(manifest_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeDeactivateLens(env: *JniEnv, cls: jobject, session: i64) void {
    _ = env;
    _ = cls;
    abi.goss_session_deactivate_lens(sessionFromHandle(session));
}

export fn Java_com_gosslens_Gosslens_nativeTickLens(env: *JniEnv, cls: jobject, session: i64, dt_us: i32, signals_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, signals_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const signals: *const abi.LensSignals = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_tick_lens(sessionFromHandle(session), @intCast(@max(dt_us, 0)), signals));
}

export fn Java_com_gosslens_Gosslens_nativeParameterValue(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, out_buffer: jobject) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *f32 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_session_parameter_value(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), out));
}

export fn Java_com_gosslens_Gosslens_nativeSetParameter(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, value: f32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_parameter(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), value));
}

export fn Java_com_gosslens_Gosslens_nativeLensRequirements(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *u32 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_session_lens_requirements(sessionFromHandle(session), out));
}

export fn Java_com_gosslens_Gosslens_nativeHitTest(env: *JniEnv, cls: jobject, session: i64, screen_x: f32, screen_y: f32, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[3]f32 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_session_hit_test(sessionFromHandle(session), screen_x, screen_y, out));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitWorldMesh(env: *JniEnv, cls: jobject, session: i64, vertices_buffer: jobject, vertex_count: i32, indices_buffer: jobject, index_count: i32) i32 {
    _ = cls;
    const vertices: ?[*]const f32 = if (getDirectBufferAddress(env, vertices_buffer)) |v| @ptrCast(@alignCast(v)) else null;
    const indices: ?[*]const u32 = if (getDirectBufferAddress(env, indices_buffer)) |i| @ptrCast(@alignCast(i)) else null;
    return @backingInt(abi.goss_session_submit_world_mesh(sessionFromHandle(session), vertices, @intCast(@max(vertex_count, 0)), indices, @intCast(@max(index_count, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeRaycastWorldMesh(env: *JniEnv, cls: jobject, session: i64, origin_buffer: jobject, direction_buffer: jobject, point_buffer: jobject, distance_buffer: jobject) i32 {
    _ = cls;
    const origin_bytes = getDirectBufferAddress(env, origin_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const direction_bytes = getDirectBufferAddress(env, direction_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const point_bytes = getDirectBufferAddress(env, point_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const origin: *const [3]f32 = @ptrCast(@alignCast(origin_bytes));
    const direction: *const [3]f32 = @ptrCast(@alignCast(direction_bytes));
    const point: *[3]f32 = @ptrCast(@alignCast(point_bytes));
    const distance: ?*f32 = if (getDirectBufferAddress(env, distance_buffer)) |d| @ptrCast(@alignCast(d)) else null;
    return @backingInt(abi.goss_session_raycast_world_mesh(sessionFromHandle(session), origin, direction, point, distance));
}

export fn Java_com_gosslens_Gosslens_nativeScopeVerbCount(env: *JniEnv, cls: jobject) i32 {
    _ = .{ env, cls };
    return @intCast(abi.goss_scope_verb_count());
}

export fn Java_com_gosslens_Gosslens_nativeScopeVerbName(env: *JniEnv, cls: jobject, verb: i32, out_buffer: jobject, capacity: i32, len_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const len_bytes = getDirectBufferAddress(env, len_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: [*]u8 = @ptrCast(out_bytes);
    const len: *usize = @ptrCast(@alignCast(len_bytes));
    return @backingInt(abi.goss_scope_verb_name(@intCast(@max(verb, 0)), out, @intCast(@max(capacity, 0)), len));
}

/// in_buffer holds the encoded png, out_buffer takes the rgba, and meta_buffer the
/// width, the height and the bytes the decode needs, which is the size even when
/// out_buffer is short or absent.
export fn Java_com_gosslens_Gosslens_nativeDecodePng(env: *JniEnv, cls: jobject, in_buffer: jobject, in_len: i32, out_buffer: jobject, capacity: i32, meta_buffer: jobject) i32 {
    _ = cls;
    const in_bytes = getDirectBufferAddress(env, in_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const meta_bytes = getDirectBufferAddress(env, meta_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const input: [*]const u8 = @ptrCast(in_bytes);
    const meta: [*]u32 = @ptrCast(@alignCast(meta_bytes));
    const out: ?[*]u8 = if (getDirectBufferAddress(env, out_buffer)) |o| @ptrCast(o) else null;
    var needed: usize = 0;
    const status = abi.goss_engine_decode_png(input, @intCast(@max(in_len, 0)), out, @intCast(@max(capacity, 0)), &meta[0], &meta[1], &needed);
    meta[2] = @intCast(@min(needed, std.math.maxInt(u32)));
    return @backingInt(status);
}

/// meta takes the width, the height and the reals the decode needs, even when
/// out_buffer is short or absent; the fourth word counts what the file held
/// that the reader does not carry.
export fn Java_com_gosslens_Gosslens_nativeDecodeExr(env: *JniEnv, cls: jobject, in_buffer: jobject, in_len: i32, out_buffer: jobject, capacity: i32, meta_buffer: jobject) i32 {
    _ = cls;
    const in_bytes = getDirectBufferAddress(env, in_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const meta_bytes = getDirectBufferAddress(env, meta_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const input: [*]const u8 = @ptrCast(in_bytes);
    const meta: [*]u32 = @ptrCast(@alignCast(meta_bytes));
    const out: ?[*]f32 = if (getDirectBufferAddress(env, out_buffer)) |o| @ptrCast(@alignCast(o)) else null;
    var needed: usize = 0;
    const status = abi.goss_engine_decode_exr(input, @intCast(@max(in_len, 0)), out, @intCast(@max(capacity, 0)), &meta[0], &meta[1], &needed, &meta[3]);
    meta[2] = @intCast(@min(needed, std.math.maxInt(u32)));
    return @backingInt(status);
}

/// meta's first word takes the bytes the encode needs, even when out_buffer is
/// short or absent.
export fn Java_com_gosslens_Gosslens_nativeEncodeExr(env: *JniEnv, cls: jobject, width: i32, height: i32, rgba_buffer: jobject, half: i32, out_buffer: jobject, capacity: i32, meta_buffer: jobject) i32 {
    _ = cls;
    const rgba_bytes = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const meta_bytes = getDirectBufferAddress(env, meta_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba: [*]const f32 = @ptrCast(@alignCast(rgba_bytes));
    const meta: [*]u32 = @ptrCast(@alignCast(meta_bytes));
    const out: ?[*]u8 = if (getDirectBufferAddress(env, out_buffer)) |o| @ptrCast(o) else null;
    var needed: usize = 0;
    const status = abi.goss_engine_encode_exr(@intCast(@max(width, 0)), @intCast(@max(height, 0)), rgba, @intCast(@max(half, 0)), out, @intCast(@max(capacity, 0)), &needed);
    meta[0] = @intCast(@min(needed, std.math.maxInt(u32)));
    return @backingInt(status);
}

/// out_buffer takes the path as xyz triples and count_buffer the number of points,
/// which is the count even when the buffer was short.
export fn Java_com_gosslens_Gosslens_nativePathAcrossWorld(env: *JniEnv, cls: jobject, session: i64, start_buffer: jobject, goal_buffer: jobject, out_buffer: jobject, capacity: i32, count_buffer: jobject) i32 {
    _ = cls;
    const start_bytes = getDirectBufferAddress(env, start_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const goal_bytes = getDirectBufferAddress(env, goal_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const count_bytes = getDirectBufferAddress(env, count_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const start: *const [3]f32 = @ptrCast(@alignCast(start_bytes));
    const goal: *const [3]f32 = @ptrCast(@alignCast(goal_bytes));
    const out: ?[*]f32 = if (getDirectBufferAddress(env, out_buffer)) |o| @ptrCast(@alignCast(o)) else null;
    const found: *usize = @ptrCast(@alignCast(count_bytes));
    return @backingInt(abi.goss_session_path_across_world(sessionFromHandle(session), start, goal, out, @intCast(@max(capacity, 0)), found));
}

export fn Java_com_gosslens_Gosslens_nativePlaneKind(env: *JniEnv, cls: jobject, session: i64, plane_id: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    // Two words out: the kind, then whether a thing can rest on it.
    const out: [*]u32 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_session_plane_kind(sessionFromHandle(session), @bitCast(plane_id), &out[0], &out[1]));
}

export fn Java_com_gosslens_Gosslens_nativeFloorPlane(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *u64 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_session_floor_plane(sessionFromHandle(session), out));
}

/// item_buffer holds the footprint, occupant_buffer the occupants, out_buffer the
/// placements, and count_buffer the number found, which is the count even when the
/// buffer was short.
export fn Java_com_gosslens_Gosslens_nativePlaceOn(env: *JniEnv, cls: jobject, session: i64, item_buffer: jobject, occupant_buffer: jobject, occupant_count: i32, out_buffer: jobject, capacity: i32, count_buffer: jobject) i32 {
    _ = cls;
    const item_bytes = getDirectBufferAddress(env, item_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const count_bytes = getDirectBufferAddress(env, count_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const item: *const abi.Footprint = @ptrCast(@alignCast(item_bytes));
    const occupants: ?[*]const abi.Occupant = if (getDirectBufferAddress(env, occupant_buffer)) |o| @ptrCast(@alignCast(o)) else null;
    const out: ?[*]abi.Placement = if (getDirectBufferAddress(env, out_buffer)) |o| @ptrCast(@alignCast(o)) else null;
    const found: *usize = @ptrCast(@alignCast(count_bytes));
    return @backingInt(abi.goss_session_place_on(
        sessionFromHandle(session),
        item,
        occupants,
        @intCast(@max(occupant_count, 0)),
        out,
        @intCast(@max(capacity, 0)),
        found,
    ));
}

/// out_buffer takes the metres, the sigma, and whether either end vouched for an
/// accuracy at all, in that order.
export fn Java_com_gosslens_Gosslens_nativeMeasureBetween(env: *JniEnv, cls: jobject, session: i64, from_buffer: jobject, from_accuracy: f32, to_buffer: jobject, to_accuracy: f32, out_buffer: jobject) i32 {
    _ = cls;
    const from_bytes = getDirectBufferAddress(env, from_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const to_bytes = getDirectBufferAddress(env, to_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const from: [*]const f32 = @ptrCast(@alignCast(from_bytes));
    const to: [*]const f32 = @ptrCast(@alignCast(to_bytes));
    const out: [*]f32 = @ptrCast(@alignCast(out_bytes));
    const known: *u32 = @ptrCast(&out[2]);
    return @backingInt(abi.goss_session_measure_between(sessionFromHandle(session), from, from_accuracy, to, to_accuracy, &out[0], &out[1], known));
}

export fn Java_com_gosslens_Gosslens_nativeSharedLandmarks(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity: i32, count_buffer: jobject) i32 {
    _ = cls;
    const count_bytes = getDirectBufferAddress(env, count_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: ?[*]abi.SharedLandmark = if (getDirectBufferAddress(env, out_buffer)) |o| @ptrCast(@alignCast(o)) else null;
    const found: *usize = @ptrCast(@alignCast(count_bytes));
    return @backingInt(abi.goss_session_shared_landmarks(sessionFromHandle(session), out, @intCast(@max(capacity, 0)), found));
}

/// out_buffer takes the sixteen column-major floats, then the fit, then the number
/// of landmarks that matched.
export fn Java_com_gosslens_Gosslens_nativeAlignShared(env: *JniEnv, cls: jobject, session: i64, their_buffer: jobject, count: i32, out_buffer: jobject) i32 {
    _ = cls;
    const their_bytes = getDirectBufferAddress(env, their_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const theirs: [*]const abi.SharedLandmark = @ptrCast(@alignCast(their_bytes));
    const out: [*]f32 = @ptrCast(@alignCast(out_bytes));
    const matched: *u32 = @ptrCast(&out[17]);
    return @backingInt(abi.goss_session_align_shared(sessionFromHandle(session), theirs, @intCast(@max(count, 0)), out, &out[16], matched));
}

export fn Java_com_gosslens_Gosslens_nativePullAudio(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, frames: i32) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: [*]i16 = @ptrCast(@alignCast(out_bytes));
    return @backingInt(abi.goss_session_pull_audio(sessionFromHandle(session), out, @intCast(@max(frames, 0))));
}

/// mic_buffer may be null to mix the lens sound over silence; out_buffer packs
/// frame_count*channels interleaved s16.
export fn Java_com_gosslens_Gosslens_nativeMixOutputAudio(env: *JniEnv, cls: jobject, session: i64, mic_buffer: jobject, out_buffer: jobject, frame_count: i32, sample_rate: i32, channels: i32) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: [*]i16 = @ptrCast(@alignCast(out_bytes));
    const mic: ?[*]const f32 = if (getDirectBufferAddress(env, mic_buffer)) |raw| @ptrCast(@alignCast(raw)) else null;
    return @backingInt(abi.goss_session_mix_output_audio(sessionFromHandle(session), mic, out, @intCast(@max(frame_count, 0)), @intCast(@max(sample_rate, 0)), @intCast(@max(channels, 0))));
}

/// buffer packs the 56-byte goss_camera_controls in native byte order.
export fn Java_com_gosslens_Gosslens_nativeSetCameraControls(env: *JniEnv, cls: jobject, session: i64, buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_camera_controls(sessionFromHandle(session), @ptrCast(@alignCast(bytes))));
}

export fn Java_com_gosslens_Gosslens_nativeSetRecordingPolicy(env: *JniEnv, cls: jobject, session: i64, buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_recording_policy(sessionFromHandle(session), @ptrCast(@alignCast(bytes))));
}

export fn Java_com_gosslens_Gosslens_nativeRecordingPolicy(env: *JniEnv, cls: jobject, session: i64, buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_recording_policy(sessionFromHandle(session), @ptrCast(@alignCast(bytes))));
}

export fn Java_com_gosslens_Gosslens_nativeSetCaptureUi(env: *JniEnv, cls: jobject, session: i64, buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_capture_ui(sessionFromHandle(session), @ptrCast(@alignCast(bytes))));
}

export fn Java_com_gosslens_Gosslens_nativeCaptureUi(env: *JniEnv, cls: jobject, session: i64, buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_capture_ui(sessionFromHandle(session), @ptrCast(@alignCast(bytes))));
}

export fn Java_com_gosslens_Gosslens_nativeCameraControls(env: *JniEnv, cls: jobject, session: i64, buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_camera_controls(sessionFromHandle(session), @ptrCast(@alignCast(bytes))));
}

export fn Java_com_gosslens_Gosslens_nativeFireEvent(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_fire_event(sessionFromHandle(session), name, @intCast(@max(name_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeDefineSource(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_define_source(sessionFromHandle(session), name, @intCast(@max(name_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeRemoveSource(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_remove_source(sessionFromHandle(session), name, @intCast(@max(name_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitSourceFrameRgba(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, rgba_buffer: jobject, width: i32, height: i32, stride: i32, pixel_format: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const desc: abi.FrameDesc = .{ .width = @intCast(@max(width, 0)), .height = @intCast(@max(height, 0)), .pixel_format = @intCast(@max(pixel_format, 0)), .color_standard = 0, .color_range = 1, .flags = 0, .timestamp_us = 0 };
    return @backingInt(abi.goss_session_submit_source_frame_rgba_copy(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), &desc, rgba, @intCast(@max(stride, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetSourceComposite(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, opacity: f32, key_mode: i32, key_r: f32, key_g: f32, key_b: f32, similarity: f32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_source_composite(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), opacity, @intCast(@max(key_mode, 0)), key_r, key_g, key_b, similarity));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitSourceMask(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, rgba_buffer: jobject, width: i32, height: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_submit_source_mask(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeEnableSourceSegmentation(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, model_buffer: jobject, model_len: i32, threads: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    // model_len 0 tears the segmenter down; its buffer may be empty or null.
    const model = if (model_len > 0) getDirectBufferAddress(env, model_buffer) else null;
    return @backingInt(abi.goss_session_enable_source_segmentation(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), model, @intCast(@max(model_len, 0)), threads));
}

export fn Java_com_gosslens_Gosslens_nativeDefineScreenShare(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_define_screen_share(sessionFromHandle(session), name, @intCast(@max(name_len, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetLayout(env: *JniEnv, cls: jobject, session: i64, arrangement: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_layout(sessionFromHandle(session), @intCast(@max(arrangement, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeSetPoseUpperBody(env: *JniEnv, cls: jobject, session: i64, enabled: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_pose_upper_body(sessionFromHandle(session), @intCast(@max(enabled, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeClearLayout(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_clear_layout(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeSubmitLocation(env: *JniEnv, cls: jobject, session: i64, latitude: f64, longitude: f64, accuracy_m: f32, timestamp_us: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_submit_location(sessionFromHandle(session), latitude, longitude, accuracy_m, timestamp_us));
}

export fn Java_com_gosslens_Gosslens_nativeSetGeofence(env: *JniEnv, cls: jobject, session: i64, latitude: f64, longitude: f64, radius_m: f64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_geofence(sessionFromHandle(session), latitude, longitude, radius_m));
}

export fn Java_com_gosslens_Gosslens_nativeClearGeofence(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_clear_geofence(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeSetGeofenceBbox(env: *JniEnv, cls: jobject, session: i64, min_lat: f64, min_lon: f64, max_lat: f64, max_lon: f64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_geofence_bbox(sessionFromHandle(session), min_lat, min_lon, max_lat, max_lon));
}

/// coords_buffer is a direct double buffer of vertex_count lat, lon pairs.
export fn Java_com_gosslens_Gosslens_nativeSetGeofencePolygon(env: *JniEnv, cls: jobject, session: i64, coords_buffer: jobject, vertex_count: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, coords_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const coords: [*]const f64 = @ptrCast(@alignCast(bytes));
    return @backingInt(abi.goss_session_set_geofence_polygon(sessionFromHandle(session), coords, @intCast(@max(vertex_count, 0))));
}

/// name_buffer is a direct byte buffer of the region name, name_len bytes.
export fn Java_com_gosslens_Gosslens_nativeSetNamedGeofence(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, latitude: f64, longitude: f64, radius_m: f64) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const name: [*]const u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_set_named_geofence(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), latitude, longitude, radius_m));
}

/// name_buffer is the region name; coords_buffer is vertex_count (lat, lon) f64 pairs.
export fn Java_com_gosslens_Gosslens_nativeSetNamedGeofencePolygon(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, coords_buffer: jobject, vertex_count: i32) i32 {
    _ = cls;
    const name: [*]const u8 = @ptrCast(getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument));
    const coords: [*]const f64 = @ptrCast(@alignCast(getDirectBufferAddress(env, coords_buffer) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_session_set_named_geofence_polygon(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), coords, @intCast(@max(vertex_count, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeClearNamedGeofences(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_clear_named_geofences(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeSetGeoAccuracy(env: *JniEnv, cls: jobject, session: i64, max_accuracy_m: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_set_geo_accuracy(sessionFromHandle(session), max_accuracy_m));
}

export fn Java_com_gosslens_Gosslens_nativeSetTrackingFilter(env: *JniEnv, cls: jobject, session: i64, buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, buffer) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_session_set_tracking_filter(sessionFromHandle(session), @ptrCast(@alignCast(bytes))));
}

export fn Java_com_gosslens_Gosslens_nativeBrushSetStyle(env: *JniEnv, cls: jobject, session: i64, r: f32, g: f32, b: f32, a: f32, width: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_set_style(sessionFromHandle(session), r, g, b, a, width));
}

/// rgba_buffer is a direct byte buffer of width*height RGBA8 pixels.
export fn Java_com_gosslens_Gosslens_nativeBrushSetStamp(env: *JniEnv, cls: jobject, session: i64, rgba_buffer: jobject, width: i32, height: i32) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, rgba_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const rgba: [*]const u8 = @ptrCast(bytes);
    return @backingInt(abi.goss_session_brush_set_stamp(sessionFromHandle(session), rgba, @intCast(@max(width, 0)), @intCast(@max(height, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeBrushBegin(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_begin(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeBrushPoint(env: *JniEnv, cls: jobject, session: i64, x: f32, y: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_point(sessionFromHandle(session), x, y));
}

export fn Java_com_gosslens_Gosslens_nativeBrushEnd(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_end(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeBrushUndo(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_undo(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeBrushRedo(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_redo(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeBrushClear(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_clear(sessionFromHandle(session)));
}

/// Reports the float count the finished ribbon needs; -1 on a bad session.
export fn Java_com_gosslens_Gosslens_nativeBrushVertexCount(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    var count: usize = 0;
    if (abi.goss_session_brush_vertices(sessionFromHandle(session), null, 0, &count) != .ok) return -1;
    return @intCast(count);
}

/// Fills out_buffer (a direct float buffer) with the ribbon; returns the float
/// count written, or -1 on a bad session or buffer.
export fn Java_com_gosslens_Gosslens_nativeBrushVertices(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject, capacity_floats: i32) i32 {
    _ = cls;
    const out_bytes = getDirectBufferAddress(env, out_buffer) orelse return -1;
    const out: [*]f32 = @ptrCast(@alignCast(out_bytes));
    var written: usize = 0;
    if (abi.goss_session_brush_vertices(sessionFromHandle(session), out, @intCast(@max(capacity_floats, 0)), &written) != .ok) return -1;
    return @intCast(written);
}

export fn Java_com_gosslens_Gosslens_nativeBrushSetMode(env: *JniEnv, cls: jobject, session: i64, mode: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_brush_set_mode(sessionFromHandle(session), @intCast(@max(mode, 0))));
}

/// Returns the number of strokes erased, or -1 on a bad session.
export fn Java_com_gosslens_Gosslens_nativeBrushEraseAt(env: *JniEnv, cls: jobject, session: i64, x: f32, y: f32, radius: f32) i32 {
    _ = env;
    _ = cls;
    var removed: usize = 0;
    if (abi.goss_session_brush_erase_at(sessionFromHandle(session), x, y, radius, &removed) != .ok) return -1;
    return @intCast(removed);
}

export fn Java_com_gosslens_Gosslens_nativeArBrushSetStyle(env: *JniEnv, cls: jobject, session: i64, r: f32, g: f32, b: f32, a: f32, width: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_set_style(sessionFromHandle(session), r, g, b, a, width));
}

export fn Java_com_gosslens_Gosslens_nativeArBrushSetMode(env: *JniEnv, cls: jobject, session: i64, mode: i32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_set_mode(sessionFromHandle(session), @intCast(@max(mode, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeArBrushBegin(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_begin(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeArBrushPoint(env: *JniEnv, cls: jobject, session: i64, x: f32, y: f32, z: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_point(sessionFromHandle(session), x, y, z));
}

export fn Java_com_gosslens_Gosslens_nativeArBrushEnd(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_end(sessionFromHandle(session)));
}

/// out_buffer takes five floats: x, y, w, h, then the turn in degrees.
export fn Java_com_gosslens_Gosslens_nativeSpriteTransform(env: *JniEnv, cls: jobject, session: i64, node_id_buffer: jobject, node_id_len: i32, out_buffer: jobject) i32 {
    _ = cls;
    const node_id = getDirectBufferAddress(env, node_id_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: [*]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_session_sprite_transform(sessionFromHandle(session), @ptrCast(node_id), @intCast(@max(node_id_len, 0)), &out[0], &out[1], &out[2], &out[3], &out[4]));
}

export fn Java_com_gosslens_Gosslens_nativeArBrushUndo(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_undo(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeArBrushRedo(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_redo(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeArBrushClear(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_ar_brush_clear(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeGrab(env: *JniEnv, cls: jobject, session: i64, x: f32, y: f32, z: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_grab(sessionFromHandle(session), x, y, z));
}

export fn Java_com_gosslens_Gosslens_nativeTouch(env: *JniEnv, cls: jobject, session: i64, phase: i32, pointer_id: i32, x: f32, y: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_touch(sessionFromHandle(session), @intCast(@max(phase, 0)), @intCast(@max(pointer_id, 0)), x, y));
}

export fn Java_com_gosslens_Gosslens_nativePullHaptic(env: *JniEnv, cls: jobject, session: i64, out_buffer: jobject) i32 {
    _ = cls;
    const bytes = getDirectBufferAddress(env, out_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    const out: *[2]f32 = @ptrCast(@alignCast(bytes));
    var style: u32 = 0;
    var intensity: f32 = 0;
    const rc = abi.goss_session_pull_haptic(sessionFromHandle(session), &style, &intensity);
    if (rc == .ok) {
        out[0] = @floatFromInt(style);
        out[1] = intensity;
    }
    return @backingInt(rc);
}

export fn Java_com_gosslens_Gosslens_nativeSubmitSourceFrame(env: *JniEnv, cls: jobject, session: i64, name_buffer: jobject, name_len: i32, plane0: i64, width: i32, height: i32, pixel_format: i32) i32 {
    _ = cls;
    const name = getDirectBufferAddress(env, name_buffer) orelse return @backingInt(abi.Status.invalid_argument);
    var desc: abi.FrameDesc = std.mem.zeroes(abi.FrameDesc);
    desc.width = @intCast(@max(width, 0));
    desc.height = @intCast(@max(height, 0));
    desc.pixel_format = @intCast(@max(pixel_format, 0));
    var planes: abi.FramePlanes = std.mem.zeroes(abi.FramePlanes);
    planes.plane_count = 1;
    planes.planes[0] = @bitCast(plane0);
    return @backingInt(abi.goss_session_submit_source_frame(sessionFromHandle(session), name, @intCast(@max(name_len, 0)), &desc, &planes));
}

export fn Java_com_gosslens_Gosslens_nativeFlashRisk(env: *JniEnv, cls: jobject, session: i64) f32 {
    _ = env;
    _ = cls;
    var risk: f32 = 0;
    _ = abi.goss_session_flash_risk(sessionFromHandle(session), &risk);
    return risk;
}

export fn Java_com_gosslens_Gosslens_nativeRelease(env: *JniEnv, cls: jobject, session: i64) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_release(sessionFromHandle(session)));
}

export fn Java_com_gosslens_Gosslens_nativeAddCollider(env: *JniEnv, cls: jobject, session: i64, x: f32, y: f32, z: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_add_collider(sessionFromHandle(session), x, y, z));
}

export fn Java_com_gosslens_Gosslens_nativeEraseCollider(env: *JniEnv, cls: jobject, session: i64, x: f32, y: f32, z: f32, radius: f32) i32 {
    _ = env;
    _ = cls;
    return @backingInt(abi.goss_session_erase_collider(sessionFromHandle(session), x, y, z, radius));
}

export fn Java_com_gosslens_Gosslens_nativeReportFrame(env: *JniEnv, cls: jobject, session: i64, frame_time_us: i32, thermal: i32) i32 {
    _ = env;
    _ = cls;
    return abi.goss_session_report_frame(sessionFromHandle(session), @intCast(@max(frame_time_us, 0)), thermal);
}

export fn Java_com_gosslens_Gosslens_nativeGradeCdlRead(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, out: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const held: [*]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument)));
    var unsupported: u32 = 0;
    const status = abi.goss_grade_cdl_read(
        engineFromHandle(engine),
        src,
        @intCast(@max(document_len, 0)),
        @ptrCast(held),
        @ptrCast(held + 3),
        @ptrCast(held + 6),
        &held[9],
        &unsupported,
    );
    held[10] = @floatFromInt(unsupported);
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeGradeCdlWrite(env: *JniEnv, cls: jobject, engine: i64, grade: jobject, out: jobject, capacity: i32) i32 {
    _ = cls;
    const held: [*]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, grade) orelse return @backingInt(abi.Status.invalid_argument)));
    const into: ?[*]u8 = if (getDirectBufferAddress(env, out)) |at| at else null;
    var written: usize = 0;
    if (abi.goss_grade_cdl_write(
        engineFromHandle(engine),
        @ptrCast(held),
        @ptrCast(held + 3),
        @ptrCast(held + 6),
        held[9],
        into,
        @intCast(@max(capacity, 0)),
        &written,
    ) != .ok) return -1;
    return @intCast(written);
}

export fn Java_com_gosslens_Gosslens_nativeGradeCdlApply(env: *JniEnv, cls: jobject, grade: jobject, rgb: jobject) i32 {
    _ = cls;
    const held: [*]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, grade) orelse return @backingInt(abi.Status.invalid_argument)));
    const colour: *[3]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, rgb) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_grade_cdl_apply(
        @ptrCast(held),
        @ptrCast(held + 3),
        @ptrCast(held + 6),
        held[9],
        colour,
        colour,
    ));
}

/// The documents a look or a configuration names, as the Kotlin side packs them:
/// one blob of name, zero, bytes, and a table of the two lengths each.
const ReferenceBlob = struct {
    paths: [256][*:0]const u8 = undefined,
    docs: [256][*]const u8 = undefined,
    sizes: [256]usize = undefined,
    count: usize = 0,

    fn unpack(env: *JniEnv, blob: jobject, lens: jobject, count: i32) ?ReferenceBlob {
        var out: ReferenceBlob = .{};
        out.count = @intCast(@max(count, 0));
        if (out.count > 256) return null;
        if (out.count == 0) return out;
        const bytes: [*]const u8 = @ptrCast(getDirectBufferAddress(env, blob) orelse return null);
        const pairs: [*]const i32 = @ptrCast(@alignCast(getDirectBufferAddress(env, lens) orelse return null));
        var at: usize = 0;
        for (0..out.count) |i| {
            const name_len: usize = @intCast(@max(pairs[i * 2], 0));
            const doc_len: usize = @intCast(@max(pairs[i * 2 + 1], 0));
            out.paths[i] = @ptrCast(bytes + at);
            at += name_len + 1;
            out.docs[i] = bytes + at;
            out.sizes[i] = doc_len;
            at += doc_len;
        }
        return out;
    }
};

export fn Java_com_gosslens_Gosslens_nativeGradeClfApplyWith(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, blob: jobject, lens: jobject, count: i32, rgb: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const colour: *[3]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, rgb) orelse return @backingInt(abi.Status.invalid_argument)));
    var refs = ReferenceBlob.unpack(env, blob, lens, count) orelse return @backingInt(abi.Status.invalid_argument);
    var unsupported: u32 = 0;
    return @backingInt(abi.goss_grade_clf_apply_with(
        engineFromHandle(engine),
        src,
        @intCast(@max(document_len, 0)),
        if (refs.count > 0) &refs.paths else null,
        if (refs.count > 0) &refs.docs else null,
        if (refs.count > 0) &refs.sizes else null,
        @intCast(refs.count),
        colour,
        colour,
        &unsupported,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeGradeConfigApply(env: *JniEnv, cls: jobject, engine: i64, config: jobject, config_len: i32, src: jobject, src_len: i32, dst: jobject, dst_len: i32, blob: jobject, lens: jobject, count: i32, rgb: jobject) i32 {
    _ = cls;
    const text = getDirectBufferAddress(env, config) orelse return @backingInt(abi.Status.invalid_argument);
    const from_name = getDirectBufferAddress(env, src) orelse return @backingInt(abi.Status.invalid_argument);
    const to_name = getDirectBufferAddress(env, dst) orelse return @backingInt(abi.Status.invalid_argument);
    const colour: *[3]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, rgb) orelse return @backingInt(abi.Status.invalid_argument)));
    var refs = ReferenceBlob.unpack(env, blob, lens, count) orelse return @backingInt(abi.Status.invalid_argument);
    var unsupported: u32 = 0;
    return @backingInt(abi.goss_grade_config_apply(
        engineFromHandle(engine),
        text,
        @intCast(@max(config_len, 0)),
        from_name,
        @intCast(@max(src_len, 0)),
        to_name,
        @intCast(@max(dst_len, 0)),
        if (refs.count > 0) &refs.paths else null,
        if (refs.count > 0) &refs.docs else null,
        if (refs.count > 0) &refs.sizes else null,
        @intCast(refs.count),
        colour,
        colour,
        &unsupported,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeGradeGamutCompress(env: *JniEnv, cls: jobject, rgb: jobject, params: jobject, invert: i32) i32 {
    _ = cls;
    const colour: *[3]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, rgb) orelse return @backingInt(abi.Status.invalid_argument)));
    const held: ?*const [7]f32 = if (params != null) @ptrCast(@alignCast(getDirectBufferAddress(env, params) orelse return @backingInt(abi.Status.invalid_argument))) else null;
    return @backingInt(abi.goss_grade_gamut_compress(colour, colour, held, @intCast(@max(invert, 0))));
}

export fn Java_com_gosslens_Gosslens_nativeGradeClfApply(env: *JniEnv, cls: jobject, engine: i64, document: jobject, document_len: i32, rgb: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, document) orelse return @backingInt(abi.Status.invalid_argument);
    const colour: *[3]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, rgb) orelse return @backingInt(abi.Status.invalid_argument)));
    var unsupported: u32 = 0;
    return @backingInt(abi.goss_grade_clf_apply(
        engineFromHandle(engine),
        src,
        @intCast(@max(document_len, 0)),
        colour,
        colour,
        &unsupported,
    ));
}

export fn Java_com_gosslens_Gosslens_nativeXrViewProjection(env: *JniEnv, cls: jobject, angles: jobject, near: f32, far: f32, out: jobject) i32 {
    _ = cls;
    const held: *const [4]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, angles) orelse return @backingInt(abi.Status.invalid_argument)));
    const into: *[16]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_xr_view_projection(held, near, far, into));
}

export fn Java_com_gosslens_Gosslens_nativeXrPoseMatrix(env: *JniEnv, cls: jobject, pose: jobject, out: jobject) i32 {
    _ = cls;
    const held: [*]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, pose) orelse return @backingInt(abi.Status.invalid_argument)));
    const into: *[16]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_xr_pose_matrix(@ptrCast(held), @ptrCast(held + 4), into));
}

export fn Java_com_gosslens_Gosslens_nativeFusionAssociateSound(env: *JniEnv, cls: jobject, level: f32, mouths: jobject, ids: jobject, count: i32, out: jobject) i32 {
    _ = cls;
    const heard: [*]const f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, mouths) orelse return @backingInt(abi.Status.invalid_argument)));
    const who: [*]const u32 = @ptrCast(@alignCast(getDirectBufferAddress(env, ids) orelse return @backingInt(abi.Status.invalid_argument)));
    const into: [*]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument)));
    var speaker: u32 = 0;
    var ambiguous: u32 = 0;
    const status = abi.goss_fusion_associate_sound(level, heard, who, @intCast(@max(count, 0)), &speaker, &into[1], &ambiguous);
    into[0] = @floatFromInt(speaker);
    into[2] = @floatFromInt(ambiguous);
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeFusionReadingStrangeness(env: *JniEnv, cls: jobject, reading: jobject, mean: jobject, spread: jobject, count: i32, past: f32, out: jobject) i32 {
    _ = cls;
    const read: [*]const f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, reading) orelse return @backingInt(abi.Status.invalid_argument)));
    const middle: [*]const f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, mean) orelse return @backingInt(abi.Status.invalid_argument)));
    const width: [*]const f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, spread) orelse return @backingInt(abi.Status.invalid_argument)));
    const into: [*]f32 = @ptrCast(@alignCast(getDirectBufferAddress(env, out) orelse return @backingInt(abi.Status.invalid_argument)));
    var abstains: u32 = 0;
    const status = abi.goss_fusion_reading_strangeness(read, middle, width, @intCast(@max(count, 0)), past, &into[0], &abstains);
    into[1] = @floatFromInt(abstains);
    return @backingInt(status);
}

export fn Java_com_gosslens_Gosslens_nativeFxBundleCount(env: *JniEnv, cls: jobject, path: jobject, path_len: i32) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, path) orelse return -1;
    var count: u32 = 0;
    if (abi.goss_fx_bundle_count(src, @intCast(@max(path_len, 0)), &count) != .ok) return -1;
    return @intCast(count);
}

export fn Java_com_gosslens_Gosslens_nativeFxBundleIdentifier(env: *JniEnv, cls: jobject, path: jobject, path_len: i32, index: i32, out: jobject, capacity: i32) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, path) orelse return -1;
    const into: ?[*]u8 = if (getDirectBufferAddress(env, out)) |at| at else null;
    var written: usize = 0;
    if (abi.goss_fx_bundle_identifier(src, @intCast(@max(path_len, 0)), @intCast(@max(index, 0)), into, @intCast(@max(capacity, 0)), &written) != .ok) return -1;
    return @intCast(written);
}

export fn Java_com_gosslens_Gosslens_nativeFxBundleRenderWindow(env: *JniEnv, cls: jobject, engine: i64, path: jobject, path_len: i32, index: i32, width: i32, height: i32, in_rgba: jobject, out_rgba: jobject, window: jobject, tile: i32) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, path) orelse return @backingInt(abi.Status.invalid_argument);
    const from = getDirectBufferAddress(env, in_rgba) orelse return @backingInt(abi.Status.invalid_argument);
    const into = getDirectBufferAddress(env, out_rgba) orelse return @backingInt(abi.Status.invalid_argument);
    const box: *const [4]i32 = @ptrCast(@alignCast(getDirectBufferAddress(env, window) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_fx_bundle_render_window(
        engineFromHandle(engine),
        src,
        @intCast(@max(path_len, 0)),
        @intCast(@max(index, 0)),
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        from,
        into,
        box,
        @intCast(@max(tile, 0)),
    ));
}

export fn Java_com_gosslens_Gosslens_nativeFxBundleOverlay(env: *JniEnv, cls: jobject, engine: i64, path: jobject, path_len: i32, index: i32, meta: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, path) orelse return @backingInt(abi.Status.invalid_argument);
    const answer: *u32 = @ptrCast(@alignCast(getDirectBufferAddress(env, meta) orelse return @backingInt(abi.Status.invalid_argument)));
    return @backingInt(abi.goss_fx_bundle_overlay(engineFromHandle(engine), src, @intCast(@max(path_len, 0)), @intCast(@max(index, 0)), answer));
}

export fn Java_com_gosslens_Gosslens_nativeFxBundleRender(env: *JniEnv, cls: jobject, engine: i64, path: jobject, path_len: i32, index: i32, width: i32, height: i32, in_rgba: jobject, out_rgba: jobject) i32 {
    _ = cls;
    const src = getDirectBufferAddress(env, path) orelse return @backingInt(abi.Status.invalid_argument);
    const from = getDirectBufferAddress(env, in_rgba) orelse return @backingInt(abi.Status.invalid_argument);
    const into = getDirectBufferAddress(env, out_rgba) orelse return @backingInt(abi.Status.invalid_argument);
    return @backingInt(abi.goss_fx_bundle_render(
        engineFromHandle(engine),
        src,
        @intCast(@max(path_len, 0)),
        @intCast(@max(index, 0)),
        @intCast(@max(width, 0)),
        @intCast(@max(height, 0)),
        from,
        into,
    ));
}
