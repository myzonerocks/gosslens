//! The drawing passes on the device it ships to. A shell process has no screen,
//! so the probe makes a window a reader consumes, brings the engine's renderer
//! up on it, draws a join at both endpoints and the middle, and draws each
//! benchmark family from one flat frame. Nothing here imports the engine.

const std = @import("std");

const Status = c_int;

const image_format_rgba_8888: i32 = 0x1;
// A swapchain image is written by the GPU and read back by the reader, so the
// window is asked for both at once; a colour-output-only buffer is refused by
// the driver as a format it cannot present.
const usage_gpu_color_output: u64 = 0x200 | 0x100;

fn nowUs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).nanoseconds, 1000));
}

/// The platform's codecs talk over binder, and a process that never started
/// its binder threads is never handed a buffer back.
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
        std.debug.print("render_device: the library carries no {s}\n", .{name});
        return null;
    };
    return @ptrCast(@alignCast(symbol));
}

/// The frame description as the header freezes it.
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
    transition_by_name: *const fn ([*]const u8, usize, *u32) callconv(.c) Status,
    set_join: *const fn (?*anyopaque, [*]const u8, usize, [*]const u8, usize, u32, f32) callconv(.c) Status,
    define_source: *const fn (?*anyopaque, [*]const u8, usize) callconv(.c) Status,
    submit_source: *const fn (?*anyopaque, [*]const u8, usize, *const FrameDesc, [*]const u8, u32) callconv(.c) Status,
};

/// A window with a reader on the other end of it, which is how a process with
/// no screen still has somewhere to present.
const Window = struct {
    reader: ?*anyopaque,
    handle: *anyopaque,
    delete: *const fn (?*anyopaque) callconv(.c) void,

    fn open(width: i32, height: i32) ?Window {
        const media = std.c.dlopen("libmediandk.so", .{ .NOW = true }) orelse return null;
        const new_with_usage: *const fn (i32, i32, i32, u64, i32, *?*anyopaque) callconv(.c) i32 =
            @ptrCast(@alignCast(std.c.dlsym(media, "AImageReader_newWithUsage") orelse return null));
        const get_window: *const fn (?*anyopaque, *?*anyopaque) callconv(.c) i32 =
            @ptrCast(@alignCast(std.c.dlsym(media, "AImageReader_getWindow") orelse return null));
        const delete: *const fn (?*anyopaque) callconv(.c) void =
            @ptrCast(@alignCast(std.c.dlsym(media, "AImageReader_delete") orelse return null));

        var reader: ?*anyopaque = null;
        if (new_with_usage(width, height, image_format_rgba_8888, usage_gpu_color_output, 4, &reader) != 0) return null;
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

const side: u32 = 64;
const shot_capacity: usize = 1920 * 1080 * 4;
const steady_frames: usize = 30;

fn settle(ops: Ops, engine: ?*anyopaque) void {
    for (0..10) |_| _ = ops.render_frame(engine, null);
}

/// The mean of a channel over every covered pixel, which is what tells one
/// grade from another without asking either to be a particular colour.
fn meanChannel(shot: []const u8, channel: usize) f64 {
    var total: f64 = 0;
    var counted: f64 = 0;
    var at: usize = 0;
    while (at + 4 <= shot.len) : (at += 4) {
        if (shot[at + 3] == 0) continue;
        total += @floatFromInt(shot[at + channel]);
        counted += 1;
    }
    if (counted == 0) return -1;
    return total / counted;
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const path = args.next() orelse "/data/local/tmp/libgosslens.so";
    const packages = args.next() orelse "/data/local/tmp/lens-packages";
    // How long the drawing is held up for, which is what a thermal pass asks:
    // a phone that only ever drew one frame never got warm.
    const sustain_seconds: i64 = if (args.next()) |held| std.fmt.parseInt(i64, held, 10) catch 0 else 0;

    _ = startBinderThreads();

    const library = std.c.dlopen(path, .{ .NOW = true }) orelse {
        const why = std.c.dlerror() orelse "no reason given";
        std.debug.print("render_device: {s} would not load: {s}\n", .{ path, why });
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
        .transition_by_name = resolve(library, @FieldType(Ops, "transition_by_name"), "goss_edit_transition_by_name") orelse return 1,
        .set_join = resolve(library, @FieldType(Ops, "set_join"), "goss_session_set_join") orelse return 1,
        .define_source = resolve(library, @FieldType(Ops, "define_source"), "goss_session_define_source") orelse return 1,
        .submit_source = resolve(library, @FieldType(Ops, "submit_source"), "goss_session_submit_source_frame_rgba_copy") orelse return 1,
    };

    const version_of: *const fn () callconv(.c) u32 = resolve(library, *const fn () callconv(.c) u32, "goss_abi_version") orelse return 1;
    const compat_of: *const fn () callconv(.c) u32 = resolve(library, *const fn () callconv(.c) u32, "goss_abi_compat") orelse return 1;
    const version = version_of();
    if (ops.abi_check((version & 0xffff0000) | compat_of()) != 0) {
        std.debug.print("render_device: the library refuses its own revision\n", .{});
        return 1;
    }

    const window = Window.open(400, 300) orelse {
        std.debug.print("render_device: this device would not give a windowless process a surface\n", .{});
        return 1;
    };
    defer window.close();

    var engine: ?*anyopaque = null;
    const engine_config: [2]u32 = .{ 0, 0 };
    if (ops.engine_create(&engine_config, &engine) != 0) {
        std.debug.print("render_device: the engine would not open on this device\n", .{});
        return 1;
    }
    defer ops.engine_destroy(engine);

    // The window answers for itself before the renderer is handed it, so a
    // surface a shell process cannot really have fails here by name.
    if (std.c.dlopen("libandroid.so", .{ .NOW = true })) |android| {
        if (std.c.dlsym(android, "ANativeWindow_getWidth")) |symbol| {
            const width_of: *const fn (*anyopaque) callconv(.c) i32 = @ptrCast(@alignCast(symbol));
            std.debug.print("render_device: the surface measures {d} across\n", .{width_of(window.handle)});
        }
    }

    const renderer: RendererDesc = .{ .native_window_handle = window.handle, .width = 400, .height = 300 };
    const brought_up = nowUs(init.io);
    if (ops.init_renderer(engine, &renderer) != 0) {
        std.debug.print("render_device: the renderer would not come up on this device's surface\n", .{});
        return 1;
    }
    const renderer_us = nowUs(init.io) - brought_up;

    const frame = try gpa.alloc(u8, @as(usize, side) * side * 4);
    for (0..@as(usize, side) * side) |pixel| @memcpy(frame[pixel * 4 ..][0..4], &[_]u8{ 128, 120, 112, 255 });
    const desc: FrameDesc = .{ .width = side, .height = side, .pixel_format = 4, .color_standard = 0, .color_range = 1, .flags = 0, .timestamp_us = 33_333 };
    const shot = try gpa.alloc(u8, shot_capacity);

    // The two sides of the join, far enough apart in red that the endpoints
    // cannot read alike unless the device drew only one of them.
    const outgoing = try gpa.alloc(u8, @as(usize, side) * side * 4);
    const incoming = try gpa.alloc(u8, @as(usize, side) * side * 4);
    for (0..@as(usize, side) * side) |pixel| {
        @memcpy(outgoing[pixel * 4 ..][0..4], &[_]u8{ 230, 40, 40, 255 });
        @memcpy(incoming[pixel * 4 ..][0..4], &[_]u8{ 30, 60, 220, 255 });
    }

    // The join at both endpoints and halfway, which is the endpoint rule
    // drawn by this device's own GPU rather than by a host's.
    var crossfade: u32 = 0;
    if (ops.transition_by_name("crossfade", 9, &crossfade) != 0) return 1;
    var join_mean: [3]f64 = @splat(0);
    var draw_us: i64 = 0;
    {
        var session: ?*anyopaque = null;
        if (ops.session_create(engine, null, &session) != 0) return 1;
        defer ops.session_destroy(session);
        if (ops.define_source(session, "from", 4) != 0 or ops.define_source(session, "to", 2) != 0 or
            ops.submit_source(session, "from", 4, &desc, outgoing.ptr, side * 4) != 0 or
            ops.submit_source(session, "to", 2, &desc, incoming.ptr, side * 4) != 0)
        {
            std.debug.print("render_device: the join's sources would not be defined on this device\n", .{});
            return 1;
        }
        for ([_]f32{ 0, 0.5, 1 }, 0..) |progress, index| {
            if (ops.set_join(session, "from", 4, "to", 2, crossfade, progress) != 0) {
                std.debug.print("render_device: the join would not be set at progress {d}\n", .{progress});
                return 1;
            }
            var step = desc;
            step.timestamp_us = @intCast((index + 1) * 33_333);
            _ = ops.submit_rgba(session, &step, frame.ptr, side * 4);
            // The first frames of a backend compile its programs, so the cost
            // a budget is held against is what a warmed session then draws.
            settle(ops, engine);
            const began = nowUs(init.io);
            for (0..steady_frames) |_| _ = ops.render_frame(engine, session);
            draw_us += @divTrunc(nowUs(init.io) - began, steady_frames);
            var shot_width: u32 = 0;
            var shot_height: u32 = 0;
            if (ops.capture_frame(engine, session, shot.ptr, shot.len, &shot_width, &shot_height) != 0) {
                std.debug.print("render_device: the device drew nothing to capture at progress {d}\n", .{progress});
                return 1;
            }
            join_mean[index] = meanChannel(shot[0 .. @as(usize, shot_width) * shot_height * 4], 0);
        }
    }
    draw_us = @divTrunc(draw_us, 3);
    if (!(join_mean[0] >= 0 and join_mean[1] >= 0 and join_mean[2] >= 0)) {
        std.debug.print("render_device: the join drew nothing covered\n", .{});
        return 1;
    }
    if (@abs(join_mean[0] - join_mean[2]) < 1) {
        std.debug.print("render_device: both endpoints of the join draw the same frame, {d:.1} against {d:.1}\n", .{ join_mean[0], join_mean[2] });
        return 1;
    }

    // Every benchmark family, each drawing its own look from one flat frame.
    const families = [_][]const u8{ "classic", "paper-memories", "golden-memories", "digital-rush", "holiday-cinema" };
    var looks: [families.len][2]f64 = undefined;
    for (families, 0..) |family, index| {
        const bundle = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ packages, family });
        var session: ?*anyopaque = null;
        if (ops.session_create(engine, null, &session) != 0) return 1;
        defer ops.session_destroy(session);
        if (ops.activate_directory(session, bundle.ptr, bundle.len) != 0) {
            std.debug.print("render_device: the family '{s}' would not activate from {s}\n", .{ family, bundle });
            return 1;
        }
        for (0..20) |step_index| {
            var step = desc;
            step.timestamp_us = @intCast((step_index + 1) * 33_333);
            _ = ops.submit_rgba(session, &step, frame.ptr, side * 4);
            _ = ops.render_frame(engine, session);
        }
        settle(ops, engine);
        var shot_width: u32 = 0;
        var shot_height: u32 = 0;
        if (ops.capture_frame(engine, session, shot.ptr, shot.len, &shot_width, &shot_height) != 0) {
            std.debug.print("render_device: the family '{s}' drew nothing to capture\n", .{family});
            return 1;
        }
        const drawn = shot[0 .. @as(usize, shot_width) * shot_height * 4];
        looks[index] = .{ meanChannel(drawn, 0), meanChannel(drawn, 2) };
    }

    // Two families that grade alike are one family with two names.
    var closest: f64 = std.math.floatMax(f64);
    var pair: [2]usize = .{ 0, 0 };
    for (looks, 0..) |left, i| {
        for (looks[i + 1 ..], i + 1..) |right, j| {
            const apart = @abs(left[0] - right[0]) + @abs(left[1] - right[1]);
            if (apart < closest) {
                closest = apart;
                pair = .{ i, j };
            }
        }
    }
    if (closest < 2) {
        std.debug.print("render_device: '{s}' and '{s}' draw the same look on this device, {d:.2} apart\n", .{ families[pair[0]], families[pair[1]], closest });
        return 1;
    }

    // Sustained drawing, where a device that throttles shows it as a frame
    // that costs more at the end than it did at the start.
    var early_us: i64 = 0;
    var late_us: i64 = 0;
    if (sustain_seconds > 0) {
        var session: ?*anyopaque = null;
        if (ops.session_create(engine, null, &session) != 0) return 1;
        defer ops.session_destroy(session);
        const bundle = try std.fmt.allocPrint(gpa, "{s}/classic", .{packages});
        if (ops.activate_directory(session, bundle.ptr, bundle.len) != 0) return 1;
        settle(ops, engine);
        var drawn: i64 = 0;
        var early_frames: i64 = 0;
        var late_frames: i64 = 0;
        const began = nowUs(init.io);
        const ends_at = began + sustain_seconds * 1_000_000;
        while (nowUs(init.io) < ends_at) {
            var step = desc;
            step.timestamp_us = @intCast(@as(i64, 33_333) * (drawn + 1));
            _ = ops.submit_rgba(session, &step, frame.ptr, side * 4);
            const frame_began = nowUs(init.io);
            _ = ops.render_frame(engine, session);
            const cost = nowUs(init.io) - frame_began;
            if (nowUs(init.io) - began < 2_000_000) {
                early_us += cost;
                early_frames += 1;
            } else {
                late_us += cost;
                late_frames += 1;
            }
            drawn += 1;
        }
        if (early_frames == 0 or late_frames == 0) {
            std.debug.print("render_device: the sustained draw never reached its second stretch\n", .{});
            return 1;
        }
        early_us = @divTrunc(early_us, early_frames);
        late_us = @divTrunc(late_us, late_frames);
        std.debug.print(
            "render_device: {d} frame(s) drawn over {d}s, {d}us each at the start against {d}us at the end\n",
            .{ drawn, sustain_seconds, early_us, late_us },
        );
    }

    const peak = peakResidentKb(init.io) orelse 0;
    std.debug.print(
        "render_device: abi {d}.{d}; the renderer came up on a windowless surface in {d}us; a join drew in {d}us a frame, reading {d:.1}, {d:.1} and {d:.1} across its endpoints; {d} famil(ies) each drew their own look, the closest two {d:.2} apart; peak resident {d} kB\n",
        .{ version >> 16, version & 0xffff, renderer_us, draw_us, join_mean[0], join_mean[1], join_mean[2], families.len, closest, peak },
    );

    // What a device is held to: a frame drawn inside its budget, and a
    // drawing engine that stays inside the memory a camera app is given.
    if (draw_us > 33_333) {
        std.debug.print("render_device: a drawn frame costs {d}us against a budget of 33333us\n", .{draw_us});
        return 1;
    }
    // A device that halves its own drawing rate under load is a device that
    // gets hot, whatever a one-frame measurement said.
    if (late_us > @divTrunc(early_us * 3, 2) and late_us - early_us > 500) {
        std.debug.print("render_device: sustained drawing slowed from {d}us to {d}us a frame\n", .{ early_us, late_us });
        return 1;
    }
    if (peak > 512 * 1024) {
        std.debug.print("render_device: the drawing held {d} kB against a ceiling of {d} kB\n", .{ peak, 512 * 1024 });
        return 1;
    }
    return 0;
}
