//! The benchmark slice on the device it ships to, driven through the library a
//! host actually links: the engine is opened from libgosslens.so by name, the
//! reel is built from stills, read back as a project and paced for export.
//! Nothing here imports the engine; it calls the published surface.

const std = @import("std");

const Status = c_int;

fn nowUs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).nanoseconds, 1000));
}

/// The most this process has ever held, as the device itself reports it. A
/// measurement of memory that asks the allocator is a measurement of the
/// allocator.
fn peakResidentKb(io: std.Io, gpa: std.mem.Allocator) ?u64 {
    // A kernel file reports no size, so it is streamed rather than read by
    // the length it claims, which is zero and reads as nothing held.
    _ = gpa;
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
        const held = parts.next() orelse return null;
        return std.fmt.parseInt(u64, held, 10) catch null;
    }
    return null;
}

/// What the slice needs from the library. Each one is looked up by the name it
/// carries in the header, so a missing op says which rather than crashing.
const Ops = struct {
    abi_check: *const fn (u32) callconv(.c) Status,
    engine_create: *const fn (?*const anyopaque, *?*anyopaque) callconv(.c) Status,
    engine_destroy: *const fn (?*anyopaque) callconv(.c) void,
    autocut_open: *const fn (?*anyopaque, *u32) callconv(.c) Status,
    autocut_close: *const fn (?*anyopaque, u32) callconv(.c) void,
    autocut_add_photo: *const fn (?*anyopaque, u32, [*]const u8, u32, u32, *u32) callconv(.c) Status,
    autocut_plan: *const fn (?*anyopaque, u32, ?[*]const u8, usize, u32, u32, *anyopaque) callconv(.c) Status,
    project_from_autocut: *const fn (?*anyopaque, u32, [*]const u8, usize, *u32) callconv(.c) Status,
    project_close: *const fn (?*anyopaque, u32) callconv(.c) void,
    project_track_count: *const fn (?*anyopaque, u32, *u32) callconv(.c) Status,
    project_export_walk: *const fn (?*anyopaque, u32, i64, i64, i64, *anyopaque) callconv(.c) Status,
    verify_package: *const fn ([*]const u8, usize, [*]const u8, usize, [*]const u8, usize, *u32) callconv(.c) Status,
    add_track: *const fn (?*anyopaque, u32, u32, [*]const u8, usize, *u32) callconv(.c) Status,
    add_clip: *const fn (?*anyopaque, u32, u32, u32, [*]const u8, usize, [*]const u8, usize, i64, i64, i64) callconv(.c) Status,
    move_child: *const fn (?*anyopaque, u32, u32, u32, u32) callconv(.c) Status,
    remove_child: *const fn (?*anyopaque, u32, u32, u32) callconv(.c) Status,
    autocut_frame_at: *const fn (?*anyopaque, u32, i64, i64, *anyopaque) callconv(.c) Status,
    project_frame_at: *const fn (?*anyopaque, u32, i64, i64, *anyopaque) callconv(.c) Status,
    to_otio: *const fn (?*anyopaque, u32, ?[*]u8, usize, *usize, *u32) callconv(.c) Status,
    from_otio: *const fn (?*anyopaque, [*]const u8, usize, *u32, *u32) callconv(.c) Status,
};

fn resolve(library: *anyopaque, comptime T: type, name: [:0]const u8) ?T {
    const symbol = std.c.dlsym(library, name) orelse {
        std.debug.print("slice_device: the library carries no {s}\n", .{name});
        return null;
    };
    return @ptrCast(@alignCast(symbol));
}

/// The plan and the walk as the header lays them out, read by offset because
/// this probe deliberately knows the library only through its ABI.
const plan_bytes: usize = 128;
const walk_bytes: usize = 48;
const frame_struct_bytes: usize = 96;

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const path = args.next() orelse "/data/local/tmp/libgosslens.so";

    const library = std.c.dlopen(path, .{ .NOW = true }) orelse {
        // The loader's own reason, which is the difference between a missing
        // file and a library this device will not take.
        const why = std.c.dlerror() orelse "no reason given";
        std.debug.print("slice_device: {s} would not load: {s}\n", .{ path, why });
        return 1;
    };

    const ops: Ops = .{
        .abi_check = resolve(library, @FieldType(Ops, "abi_check"), "goss_abi_check") orelse return 1,
        .engine_create = resolve(library, @FieldType(Ops, "engine_create"), "goss_engine_create") orelse return 1,
        .engine_destroy = resolve(library, @FieldType(Ops, "engine_destroy"), "goss_engine_destroy") orelse return 1,
        .autocut_open = resolve(library, @FieldType(Ops, "autocut_open"), "goss_engine_autocut_open") orelse return 1,
        .autocut_close = resolve(library, @FieldType(Ops, "autocut_close"), "goss_engine_autocut_close") orelse return 1,
        .autocut_add_photo = resolve(library, @FieldType(Ops, "autocut_add_photo"), "goss_engine_autocut_add_photo") orelse return 1,
        .autocut_plan = resolve(library, @FieldType(Ops, "autocut_plan"), "goss_engine_autocut_plan") orelse return 1,
        .project_from_autocut = resolve(library, @FieldType(Ops, "project_from_autocut"), "goss_project_from_autocut") orelse return 1,
        .project_close = resolve(library, @FieldType(Ops, "project_close"), "goss_project_close") orelse return 1,
        .project_track_count = resolve(library, @FieldType(Ops, "project_track_count"), "goss_project_track_count") orelse return 1,
        .project_export_walk = resolve(library, @FieldType(Ops, "project_export_walk"), "goss_project_export_walk") orelse return 1,
        .verify_package = resolve(library, @FieldType(Ops, "verify_package"), "goss_lens_verify_package") orelse return 1,
        .add_track = resolve(library, @FieldType(Ops, "add_track"), "goss_project_add_track") orelse return 1,
        .add_clip = resolve(library, @FieldType(Ops, "add_clip"), "goss_project_add_clip") orelse return 1,
        .move_child = resolve(library, @FieldType(Ops, "move_child"), "goss_project_move_child") orelse return 1,
        .remove_child = resolve(library, @FieldType(Ops, "remove_child"), "goss_project_remove_child") orelse return 1,
        .autocut_frame_at = resolve(library, @FieldType(Ops, "autocut_frame_at"), "goss_engine_autocut_frame_at") orelse return 1,
        .project_frame_at = resolve(library, @FieldType(Ops, "project_frame_at"), "goss_project_frame_at") orelse return 1,
        .to_otio = resolve(library, @FieldType(Ops, "to_otio"), "goss_project_to_otio") orelse return 1,
        .from_otio = resolve(library, @FieldType(Ops, "from_otio"), "goss_project_from_otio") orelse return 1,
    };

    // A caller passes the major and the revision it compiled against, which
    // is what the library reports as its compat value, not its minor.
    const version_of: *const fn () callconv(.c) u32 = resolve(library, *const fn () callconv(.c) u32, "goss_abi_version") orelse return 1;
    const compat_of: *const fn () callconv(.c) u32 = resolve(library, *const fn () callconv(.c) u32, "goss_abi_compat") orelse return 1;
    const version = version_of();
    if (ops.abi_check((version & 0xffff0000) | compat_of()) != 0) {
        std.debug.print("slice_device: the library refuses its own revision\n", .{});
        return 1;
    }

    var engine: ?*anyopaque = null;
    const config: [2]u32 = .{ 0, 0 };
    if (ops.engine_create(&config, &engine) != 0) {
        std.debug.print("slice_device: the engine would not open on this device\n", .{});
        return 1;
    }
    defer ops.engine_destroy(engine);

    var autocut: u32 = 0;
    if (ops.autocut_open(engine, &autocut) != 0) return 1;
    defer ops.autocut_close(engine, autocut);

    // What each stage costs on this device, which is the measurement a budget
    // is held against rather than a host's own timing.
    var import_us: i64 = 0;
    var plan_us: i64 = 0;
    var project_us: i64 = 0;
    var walk_us: i64 = 0;

    const side: u32 = 64;
    // The stills a person hands a template, which is what the import stage is
    // measured over.
    const stills: usize = 8;
    const still = try gpa.alloc(u8, @as(usize, side) * side * 4);
    for (0..stills) |index| {
        for (0..@as(usize, side) * side) |pixel| {
            still[pixel * 4 + 0] = @intCast(40 + (index * 50) % 200);
            still[pixel * 4 + 1] = @intCast(90 + (pixel % 64));
            still[pixel * 4 + 2] = @intCast(200 - (index * 40) % 160);
            still[pixel * 4 + 3] = 255;
        }
        var item: u32 = 0;
        const began = nowUs(init.io);
        if (ops.autocut_add_photo(engine, autocut, still.ptr, side, side, &item) != 0) {
            std.debug.print("slice_device: still {d} was refused\n", .{index});
            return 1;
        }
        import_us += nowUs(init.io) - began;
    }

    var plan: [plan_bytes]u8 = @splat(0);
    const planned_at = nowUs(init.io);
    if (ops.autocut_plan(engine, autocut, null, 0, 0xFFFF_FFFF, 11, &plan) != 0) {
        std.debug.print("slice_device: the reel would not plan\n", .{});
        return 1;
    }
    plan_us = nowUs(init.io) - planned_at;
    const duration_us = std.mem.readInt(i64, plan[0..8], .little);

    var project: u32 = 0;
    const opened_at = nowUs(init.io);
    if (ops.project_from_autocut(engine, autocut, "item", 4, &project) != 0) return 1;
    project_us = nowUs(init.io) - opened_at;
    defer ops.project_close(engine, project);
    var tracks: u32 = 0;
    if (ops.project_track_count(engine, project, &tracks) != 0) return 1;

    var walk: [walk_bytes]u8 = @splat(0);
    const walked_at = nowUs(init.io);
    for (0..100) |_| {
        if (ops.project_export_walk(engine, project, 30_000, 1001, 48_000, &walk) != 0) return 1;
    }
    walk_us = @divTrunc(nowUs(init.io) - walked_at, 100);
    const frames = std.mem.readInt(i64, walk[0..8], .little);
    const samples = std.mem.readInt(i64, walk[8..16], .little);

    // Editing, seeking, scrubbing and the document round trip, which are the
    // rest of what an editor does between importing and exporting.
    var edit_us: i64 = 0;
    {
        var track: u32 = 0;
        var began = nowUs(init.io);
        if (ops.add_track(engine, project, 0, "spare", 5, &track) != 0) return 1;
        edit_us += nowUs(init.io) - began;
        began = nowUs(init.io);
        if (ops.add_clip(engine, project, track, 0, "held", 4, "item", 4, 0, 1_000_000, 1_000_000) != 0) return 1;
        if (ops.add_clip(engine, project, track, 1, "next", 4, "item", 4, 0, 1_000_000, 1_000_000) != 0) return 1;
        if (ops.move_child(engine, project, track, 0, 1) != 0) return 1;
        if (ops.remove_child(engine, project, track, 1) != 0) return 1;
        edit_us += nowUs(init.io) - began;
        edit_us = @divTrunc(edit_us, 5);
    }

    var cursor: u64 = 0x9E3779B97F4A7C15;
    var frame_bytes: [frame_struct_bytes]u8 = @splat(0);
    var seek_us: i64 = 0;
    var seeks: i64 = 0;
    for (0..500) |_| {
        cursor = cursor *% 6364136223846793005 +% 1442695040888963407;
        const when: i64 = @intCast(cursor % @as(u64, @intCast(@max(duration_us, 1))));
        const began = nowUs(init.io);
        if (ops.autocut_frame_at(engine, autocut, when, 1_000_000, &frame_bytes) != 0) continue;
        seek_us += nowUs(init.io) - began;
        seeks += 1;
    }
    var scrub_us: i64 = 0;
    var scrubs: i64 = 0;
    for (0..500) |_| {
        cursor = cursor *% 6364136223846793005 +% 1442695040888963407;
        const when: i64 = @intCast(cursor % @as(u64, @intCast(@max(duration_us, 1))));
        const began = nowUs(init.io);
        if (ops.project_frame_at(engine, project, when, 1_000_000, &frame_bytes) != 0) continue;
        scrub_us += nowUs(init.io) - began;
        scrubs += 1;
    }
    if (seeks == 0 or scrubs == 0) {
        std.debug.print("slice_device: the reel answered no instant on this device\n", .{});
        return 1;
    }
    seek_us = @divTrunc(seek_us, seeks);
    scrub_us = @divTrunc(scrub_us, scrubs);

    var document_us: i64 = 0;
    {
        const began = nowUs(init.io);
        var needed: usize = 0;
        var losses: u32 = 0;
        if (ops.to_otio(engine, project, null, 0, &needed, &losses) != 0) return 1;
        const document = try gpa.alloc(u8, needed);
        if (ops.to_otio(engine, project, document.ptr, document.len, &needed, &losses) != 0) return 1;
        var read_back: u32 = 0;
        var read_losses: u32 = 0;
        if (ops.from_otio(engine, document.ptr, document.len, &read_back, &read_losses) != 0) {
            std.debug.print("slice_device: the document this device wrote would not read back\n", .{});
            return 1;
        }
        ops.project_close(engine, read_back);
        document_us = nowUs(init.io) - began;
    }

    // And the signed package, where one has been pushed beside the library.
    var verified: u32 = 0;
    if (std.Io.Dir.cwd().readFileAlloc(init.io, "/data/local/tmp/paper-memories.glens", gpa, .limited(64 << 20))) |archive| {
        const key_text = try std.Io.Dir.cwd().readFileAlloc(init.io, "/data/local/tmp/paper-memories.key.pub", gpa, .limited(1 << 12));
        const signature_text = try std.Io.Dir.cwd().readFileAlloc(init.io, "/data/local/tmp/paper-memories.glens.sig", gpa, .limited(1 << 12));
        const key = try fromHex(gpa, key_text);
        const signature = try fromHex(gpa, signature_text);
        if (ops.verify_package(archive.ptr, archive.len, key.ptr, key.len, signature.ptr, signature.len, &verified) != 0) return 1;
        if (verified == 0) {
            std.debug.print("slice_device: the package does not verify on this device\n", .{});
            return 1;
        }
    } else |_| {}

    if (duration_us <= 0 or frames <= 0 or tracks == 0) {
        std.debug.print("slice_device: the reel came out empty: {d}us, {d} frame(s), {d} track(s)\n", .{ duration_us, frames, tracks });
        return 1;
    }
    const peak = peakResidentKb(init.io, gpa);
    std.debug.print(
        "slice_device: abi {d}.{d}; reel over {d}us as {d} track(s); export {d} frame(s) and {d} sample(s); package {s}; a still imported in {d}us, the reel planned in {d}us, opened as a project in {d}us, an export walked in {d}us, an edit applied in {d}us, an instant read in {d}us, the project scrubbed in {d}us, the document round tripped in {d}us; peak resident {d} kB\n",
        .{
            version >> 16,                 version & 0xffff,
            duration_us,                   tracks,
            frames,                        samples,
            if (verified != 0) "verifies" else "not pushed",
            @divTrunc(import_us, @as(i64, @intCast(stills))), plan_us,
            project_us,                    walk_us,
            edit_us,                       seek_us,
            scrub_us,                      document_us,
            peak orelse 0,
        },
    );

    // What a device holds this to: a still measured, a reel planned and a
    // project opened inside a frame each, and an export walk inside a
    // millisecond. A device slower than this is a device nobody can edit on.
    const budgets = [_]struct { name: []const u8, us: i64, budget: i64 }{
        .{ .name = "importing a still", .us = @divTrunc(import_us, @as(i64, @intCast(stills))), .budget = 33_333 },
        .{ .name = "planning the reel", .us = plan_us, .budget = 33_333 },
        .{ .name = "opening it as a project", .us = project_us, .budget = 33_333 },
        .{ .name = "walking an export", .us = walk_us, .budget = 1_000 },
        .{ .name = "applying an edit", .us = edit_us, .budget = 2_000 },
        .{ .name = "reading the reel at an instant", .us = seek_us, .budget = 200 },
        .{ .name = "scrubbing the project", .us = scrub_us, .budget = 500 },
        .{ .name = "the document round trip", .us = document_us, .budget = 20_000 },
    };
    if (peak orelse 0 > 512 * 1024) {
        std.debug.print("slice_device: editing held {d} kB against a ceiling of {d} kB\n", .{ peak orelse 0, 512 * 1024 });
        return 1;
    }
    var over: usize = 0;
    for (budgets) |held| {
        if (held.us <= held.budget) continue;
        std.debug.print("slice_device: {s} took {d}us against a budget of {d}us\n", .{ held.name, held.us, held.budget });
        over += 1;
    }
    if (over > 0) return 1;
    return 0;
}

fn fromHex(gpa: std.mem.Allocator, text: []const u8) ![]u8 {
    const trimmed = std.mem.trim(u8, text, " \n\r\t");
    const out = try gpa.alloc(u8, trimmed.len / 2);
    for (out, 0..) |*byte, at| byte.* = try std.fmt.parseInt(u8, trimmed[at * 2 ..][0..2], 16);
    return out;
}
