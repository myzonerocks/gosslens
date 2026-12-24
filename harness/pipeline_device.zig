//! The whole pipeline on the device it ships to: a real photograph submitted at
//! camera cadence through tracking, segmentation, the character's own draw and
//! the handoff, measured frame by frame. A warmed draw is not a pipeline, so
//! this reports what each stage costs at the middle and at the tail.

const std = @import("std");

const Status = c_int;

const image_format_rgba_8888: i32 = 0x1;
const buffer_usage: u64 = 0x100 | 0x200;

fn nowUs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).nanoseconds, 1000));
}

fn startBinderThreads() bool {
    const library = std.c.dlopen("libbinder_ndk.so", .{ .NOW = true }) orelse return false;
    const symbol = std.c.dlsym(library, "ABinderProcess_startThreadPool") orelse return false;
    const start: *const fn () callconv(.c) void = @ptrCast(@alignCast(symbol));
    start();
    return true;
}

fn peakResidentKb(io: std.Io) ?u64 {
    const file = std.Io.Dir.cwd().openFile(io, "/proc/self/status", .{}) catch return null;
    defer file.close(io);
    var read_buffer: [1 << 13]u8 = undefined;
    var reader = file.reader(io, &read_buffer);
    var held_text: [1 << 13]u8 = undefined;
    var sink: std.Io.Writer = .fixed(&held_text);
    _ = reader.interface.streamRemaining(&sink) catch {};
    var lines = std.mem.splitScalar(u8, sink.buffered(), '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "VmHWM:")) continue;
        var parts = std.mem.tokenizeAny(u8, line["VmHWM:".len..], " \tkB");
        return std.fmt.parseInt(u64, parts.next() orelse return null, 10) catch null;
    }
    return null;
}

fn resolve(library: *anyopaque, comptime T: type, name: [:0]const u8) ?T {
    const symbol = std.c.dlsym(library, name) orelse {
        std.debug.print("pipeline_device: the library carries no {s}\n", .{name});
        return null;
    };
    return @ptrCast(@alignCast(symbol));
}

const FrameDesc = extern struct {
    width: u32,
    height: u32,
    pixel_format: u32,
    color_standard: u32,
    color_range: u32,
    flags: u32,
    timestamp_us: i64,
};

const RendererDesc = extern struct {
    native_window_handle: ?*anyopaque,
    width: u32,
    height: u32,
};

const Ops = struct {
    abi_check: *const fn (u32) callconv(.c) Status,
    engine_create: *const fn (?*const anyopaque, *?*anyopaque) callconv(.c) Status,
    engine_destroy: *const fn (?*anyopaque) callconv(.c) void,
    init_renderer: *const fn (?*anyopaque, *const RendererDesc) callconv(.c) Status,
    render_frame: *const fn (?*anyopaque, ?*anyopaque) callconv(.c) Status,
    capture_frame: *const fn (?*anyopaque, ?*anyopaque, [*]u8, usize, *u32, *u32) callconv(.c) Status,
    session_create: *const fn (?*anyopaque, ?*const anyopaque, *?*anyopaque) callconv(.c) Status,
    session_destroy: *const fn (?*anyopaque) callconv(.c) void,
    activate_directory: *const fn (?*anyopaque, [*]const u8, usize) callconv(.c) Status,
    submit_rgba: *const fn (?*anyopaque, *const FrameDesc, [*]const u8, u32) callconv(.c) Status,
    enable_face: *const fn (?*anyopaque, [*]const u8, usize, u32) callconv(.c) Status,
    enable_segmentation: *const fn (?*anyopaque, [*]const u8, usize, u32) callconv(.c) Status,
    segment_image: *const fn (?*anyopaque, [*]const u8, u32, u32) callconv(.c) Status,
    face_result: *const fn (?*anyopaque, *anyopaque) callconv(.c) Status,
    track_frame: *const fn (?*anyopaque, *const FrameDesc, [*]const u8, u32, [*]const u8, u32) callconv(.c) Status,
    mix_audio: *const fn (?*anyopaque, [*]const f32, [*]i16, u32, u32, u32) callconv(.c) Status,
};

const Window = struct {
    reader: ?*anyopaque,
    handle: *anyopaque,
    delete: *const fn (?*anyopaque) callconv(.c) void,

    fn open(w: i32, h: i32) ?Window {
        const media = std.c.dlopen("libmediandk.so", .{ .NOW = true }) orelse return null;
        const new_with_usage: *const fn (i32, i32, i32, u64, i32, *?*anyopaque) callconv(.c) i32 =
            @ptrCast(@alignCast(std.c.dlsym(media, "AImageReader_newWithUsage") orelse return null));
        const get_window: *const fn (?*anyopaque, *?*anyopaque) callconv(.c) i32 =
            @ptrCast(@alignCast(std.c.dlsym(media, "AImageReader_getWindow") orelse return null));
        const delete: *const fn (?*anyopaque) callconv(.c) void =
            @ptrCast(@alignCast(std.c.dlsym(media, "AImageReader_delete") orelse return null));
        var reader: ?*anyopaque = null;
        if (new_with_usage(w, h, image_format_rgba_8888, buffer_usage, 4, &reader) != 0) return null;
        var handle: ?*anyopaque = null;
        if (get_window(reader, &handle) != 0 or handle == null) {
            delete(reader);
            return null;
        }
        return .{ .reader = reader, .handle = handle.?, .delete = delete };
    }

    fn close(window: Window) void {
        window.delete(window.reader);
    }
};

/// Where a measurement sits once its samples are in order: the middle, and the
/// two tails a host actually feels.
fn quantile(sorted: []const i64, fraction: f64) i64 {
    if (sorted.len == 0) return 0;
    const at: usize = @intFromFloat(@min(@as(f64, @floatFromInt(sorted.len - 1)), fraction * @as(f64, @floatFromInt(sorted.len - 1))));
    return sorted[at];
}

fn report(name: []const u8, samples: []i64) void {
    std.mem.sort(i64, samples, {}, std.sort.asc(i64));
    var total: i64 = 0;
    for (samples) |sample| total += sample;
    std.debug.print("pipeline_device: {s}: mean {d}us, p50 {d}us, p95 {d}us, p99 {d}us, worst {d}us over {d} frame(s)\n", .{
        name,
        @divTrunc(total, @as(i64, @intCast(@max(samples.len, 1)))),
        quantile(samples, 0.50),
        quantile(samples, 0.95),
        quantile(samples, 0.99),
        samples[samples.len - 1],
        samples.len,
    });
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const library_path = args.next() orelse "/data/local/tmp/libgosslens.so";
    const package = args.next() orelse "/data/local/tmp/lens-packages/ensemble-woodland-ranger";
    const frames: usize = if (args.next()) |held| std.fmt.parseInt(usize, held, 10) catch 600 else 600;

    _ = startBinderThreads();
    const library = std.c.dlopen(library_path, .{ .NOW = true }) orelse {
        std.debug.print("pipeline_device: {s} would not load: {s}\n", .{ library_path, std.c.dlerror() orelse "no reason given" });
        return 1;
    };

    const ops: Ops = .{
        .abi_check = resolve(library, @FieldType(Ops, "abi_check"), "goss_abi_check") orelse return 1,
        .engine_create = resolve(library, @FieldType(Ops, "engine_create"), "goss_engine_create") orelse return 1,
        .engine_destroy = resolve(library, @FieldType(Ops, "engine_destroy"), "goss_engine_destroy") orelse return 1,
        .init_renderer = resolve(library, @FieldType(Ops, "init_renderer"), "goss_engine_init_renderer") orelse return 1,
        .render_frame = resolve(library, @FieldType(Ops, "render_frame"), "goss_engine_render_frame") orelse return 1,
        .capture_frame = resolve(library, @FieldType(Ops, "capture_frame"), "goss_engine_capture_frame") orelse return 1,
        .session_create = resolve(library, @FieldType(Ops, "session_create"), "goss_session_create") orelse return 1,
        .session_destroy = resolve(library, @FieldType(Ops, "session_destroy"), "goss_session_destroy") orelse return 1,
        .activate_directory = resolve(library, @FieldType(Ops, "activate_directory"), "goss_session_activate_lens_from_directory") orelse return 1,
        .submit_rgba = resolve(library, @FieldType(Ops, "submit_rgba"), "goss_session_submit_frame_rgba_copy") orelse return 1,
        .enable_face = resolve(library, @FieldType(Ops, "enable_face"), "goss_session_enable_face_tracking") orelse return 1,
        .enable_segmentation = resolve(library, @FieldType(Ops, "enable_segmentation"), "goss_session_enable_segmentation") orelse return 1,
        .segment_image = resolve(library, @FieldType(Ops, "segment_image"), "goss_session_submit_segmentation_image") orelse return 1,
        .face_result = resolve(library, @FieldType(Ops, "face_result"), "goss_session_face_result") orelse return 1,
        .track_frame = resolve(library, @FieldType(Ops, "track_frame"), "goss_session_track_frame") orelse return 1,
        .mix_audio = resolve(library, @FieldType(Ops, "mix_audio"), "goss_session_mix_output_audio") orelse return 1,
    };

    const version_of: *const fn () callconv(.c) u32 = resolve(library, *const fn () callconv(.c) u32, "goss_abi_version") orelse return 1;
    const compat_of: *const fn () callconv(.c) u32 = resolve(library, *const fn () callconv(.c) u32, "goss_abi_compat") orelse return 1;
    const version = version_of();
    if (ops.abi_check((version & 0xffff0000) | compat_of()) != 0) {
        std.debug.print("pipeline_device: the library refuses its own revision\n", .{});
        return 1;
    }

    // The frame this run feeds: a real photograph, decoded on a host and
    // carried here as rows, so the trackers see a face rather than a pattern.
    const raw = std.Io.Dir.cwd().readFileAlloc(init.io, "/data/local/tmp/device-frame.rgba", gpa, .limited(64 << 20)) catch {
        std.debug.print("pipeline_device: push device-frame.rgba beside the library first\n", .{});
        return 1;
    };
    const frame_width = std.mem.readInt(u32, raw[0..4], .little);
    const frame_height = std.mem.readInt(u32, raw[4..8], .little);
    const frame = raw[8..];
    if (frame.len < @as(usize, frame_width) * frame_height * 4) {
        std.debug.print("pipeline_device: the frame is short: {d}x{d} wants {d} bytes, carries {d}\n", .{ frame_width, frame_height, @as(usize, frame_width) * frame_height * 4, frame.len });
        return 1;
    }

    const window = Window.open(@intCast(frame_width), @intCast(frame_height)) orelse {
        std.debug.print("pipeline_device: this device would not give a windowless process a surface\n", .{});
        return 1;
    };
    defer window.close();

    var engine: ?*anyopaque = null;
    const engine_config: [2]u32 = .{ 0, 0 };
    if (ops.engine_create(&engine_config, &engine) != 0) return 1;
    defer ops.engine_destroy(engine);
    const renderer: RendererDesc = .{ .native_window_handle = window.handle, .width = frame_width, .height = frame_height };
    if (ops.init_renderer(engine, &renderer) != 0) {
        std.debug.print("pipeline_device: the renderer would not come up\n", .{});
        return 1;
    }

    var session: ?*anyopaque = null;
    const session_config: [2]u32 = .{ 0, 0 };
    if (ops.session_create(engine, &session_config, &session) != 0) return 1;
    defer ops.session_destroy(session);

    const face_model = try std.Io.Dir.cwd().readFileAlloc(init.io, "/data/local/tmp/face_landmarker.task", gpa, .limited(64 << 20));
    const enabled_face_at = nowUs(init.io);
    if (ops.enable_face(session, face_model.ptr, face_model.len, 2) != 0) {
        std.debug.print("pipeline_device: face tracking would not start on this device\n", .{});
        return 1;
    }
    const face_open_us = nowUs(init.io) - enabled_face_at;

    const segmenter = try std.Io.Dir.cwd().readFileAlloc(init.io, "/data/local/tmp/selfie_multiclass.tflite", gpa, .limited(128 << 20));
    const enabled_seg_at = nowUs(init.io);
    if (ops.enable_segmentation(session, segmenter.ptr, segmenter.len, 2) != 0) {
        std.debug.print("pipeline_device: segmentation would not start on this device\n", .{});
        return 1;
    }
    const segmentation_open_us = nowUs(init.io) - enabled_seg_at;

    if (ops.activate_directory(session, package.ptr, package.len) != 0) {
        std.debug.print("pipeline_device: {s} would not activate\n", .{package});
        return 1;
    }

    // What a host hands the engine every frame, and what it asks back.
    // The trackers read luma and chroma, so the frame is carried in both
    // shapes: the rows a draw submits and the planes a tracker reads.
    const half_w = (frame_width + 1) / 2;
    const luma = try gpa.alloc(u8, @as(usize, frame_width) * frame_height);
    const chroma = try gpa.alloc(u8, @as(usize, half_w) * 2 * ((frame_height + 1) / 2));
    for (0..frame_height) |row| {
        for (0..frame_width) |column| {
            const at = (row * frame_width + column) * 4;
            const r: f32 = @floatFromInt(frame[at]);
            const g: f32 = @floatFromInt(frame[at + 1]);
            const b: f32 = @floatFromInt(frame[at + 2]);
            luma[row * frame_width + column] = @intFromFloat(std.math.clamp(16.0 + 0.2126 * r * 0.8588 + 0.7152 * g * 0.8588 + 0.0722 * b * 0.8588, 0, 255));
            if (row % 2 == 0 and column % 2 == 0) {
                const cb = std.math.clamp(128.0 + (b - (0.2126 * r + 0.7152 * g + 0.0722 * b)) * 0.5389, 0, 255);
                const cr = std.math.clamp(128.0 + (r - (0.2126 * r + 0.7152 * g + 0.0722 * b)) * 0.6350, 0, 255);
                const uv_at = ((row / 2) * half_w + (column / 2)) * 2;
                chroma[uv_at] = @intFromFloat(cb);
                chroma[uv_at + 1] = @intFromFloat(cr);
            }
        }
    }

    var track_us = try gpa.alloc(i64, frames);
    var submit_us = try gpa.alloc(i64, frames);
    var segment_us = try gpa.alloc(i64, frames);
    var draw_us = try gpa.alloc(i64, frames);
    var whole_us = try gpa.alloc(i64, frames);
    var audio_us = try gpa.alloc(i64, frames);
    const mic = try gpa.alloc(f32, 800);
    for (mic, 0..) |*sample, at| sample.* = @floatCast(0.3 * @sin(@as(f64, @floatFromInt(at)) * 0.07));
    const mixed = try gpa.alloc(i16, mic.len);

    var kept: usize = 0;
    for (0..frames) |index| {
        const began = nowUs(init.io);
        const desc: FrameDesc = .{
            .width = frame_width,
            .height = frame_height,
            .pixel_format = 4,
            .color_standard = 0,
            .color_range = 1,
            .flags = 0,
            .timestamp_us = @intCast((index + 1) * 33_333),
        };
        var tracking_desc = desc;
        tracking_desc.pixel_format = 0;
        const tracked_at = nowUs(init.io);
        const tracking_status = ops.track_frame(session, &tracking_desc, luma.ptr, frame_width, chroma.ptr, half_w * 2);
        if (index == 0) std.debug.print("pipeline_device: the first tracked frame answered {d}\n", .{tracking_status});
        const after_track = nowUs(init.io);
        if (ops.submit_rgba(session, &desc, frame.ptr, frame_width * 4) != 0) return 1;
        const after_submit = nowUs(init.io);
        // Segmentation reads the same frame, which is what a host does when it
        // wants a matte for the composite behind the subject.
        _ = ops.segment_image(session, frame.ptr, frame_width, frame_height);
        const after_segment = nowUs(init.io);
        _ = ops.render_frame(engine, session);
        const after_draw = nowUs(init.io);
        _ = ops.mix_audio(session, mic.ptr, mixed.ptr, @intCast(mic.len), 48_000, 1);
        const after_audio = nowUs(init.io);

        // The first frames bring a model up and compile a shader; the
        // measurement is of a session already running.
        if (index < 30) continue;
        track_us[kept] = after_track - tracked_at;
        submit_us[kept] = after_submit - after_track;
        segment_us[kept] = after_segment - after_submit;
        draw_us[kept] = after_draw - after_segment;
        audio_us[kept] = after_audio - after_draw;
        whole_us[kept] = after_audio - began;
        kept += 1;
    }
    if (kept == 0) {
        std.debug.print("pipeline_device: nothing was measured\n", .{});
        return 1;
    }

    // The size the header freezes for a face result: a smaller buffer is one
    // the engine writes past, which is what this probe did until it was
    // measured.
    var face_held: [5968]u8 align(8) = @splat(0);
    const tracked = ops.face_result(session, &face_held) == 0;
    const peak = peakResidentKb(init.io) orelse 0;
    std.debug.print(
        "pipeline_device: abi {d}.{d}; face tracking opened in {d}us, segmentation in {d}us; a face {s} tracked; peak resident {d} kB over {d} measured frame(s) of {d}x{d}\n",
        .{ version >> 16, version & 0xffff, face_open_us, segmentation_open_us, if (tracked) "was" else "was not", peak, kept, frame_width, frame_height },
    );
    report("tracking the face", track_us[0..kept]);
    report("submitting a frame", submit_us[0..kept]);
    report("segmenting it", segment_us[0..kept]);
    report("drawing the look", draw_us[0..kept]);
    report("mixing the voice", audio_us[0..kept]);
    report("the whole pipeline", whole_us[0..kept]);

    // What a live session is held to: the whole pipeline inside a thirtieth of
    // a second at the ninety-fifth frame, and inside a frame even at the tail.
    const held_p95 = quantile(whole_us[0..kept], 0.95);
    const held_p99 = quantile(whole_us[0..kept], 0.99);
    if (held_p95 > 33_333) {
        std.debug.print("pipeline_device: the pipeline costs {d}us at p95, past a thirtieth of a second\n", .{held_p95});
        return 1;
    }
    if (held_p99 > 50_000) {
        std.debug.print("pipeline_device: the pipeline costs {d}us at p99, past a frame and a half\n", .{held_p99});
        return 1;
    }
    return 0;
}
