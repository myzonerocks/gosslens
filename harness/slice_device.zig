//! The benchmark slice on the device it ships to, driven through the library a
//! host actually links: the engine is opened from libgosslens.so by name, the
//! reel is built from stills, read back as a project and paced for export.
//! Nothing here imports the engine; it calls the published surface.

const std = @import("std");

const Status = c_int;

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

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const path = args.next() orelse "/data/local/tmp/libgosslens.so";

    const library = std.c.dlopen(path, .{ .NOW = true }) orelse {
        std.debug.print("slice_device: {s} would not load\n", .{path});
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
    };

    // The caller's own ABI is whatever this probe was built against, which is
    // the library's own major: a mismatch is the first thing to find out.
    const version_of: *const fn () callconv(.c) u32 = resolve(library, *const fn () callconv(.c) u32, "goss_abi_version") orelse return 1;
    const version = version_of();
    if (ops.abi_check(version) != 0) {
        std.debug.print("slice_device: the library refuses its own version\n", .{});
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

    const side: u32 = 64;
    const still = try gpa.alloc(u8, @as(usize, side) * side * 4);
    for (0..4) |index| {
        for (0..@as(usize, side) * side) |pixel| {
            still[pixel * 4 + 0] = @intCast(40 + index * 50);
            still[pixel * 4 + 1] = @intCast(90 + (pixel % 64));
            still[pixel * 4 + 2] = @intCast(200 - index * 40);
            still[pixel * 4 + 3] = 255;
        }
        var item: u32 = 0;
        if (ops.autocut_add_photo(engine, autocut, still.ptr, side, side, &item) != 0) {
            std.debug.print("slice_device: still {d} was refused\n", .{index});
            return 1;
        }
    }

    var plan: [plan_bytes]u8 = @splat(0);
    if (ops.autocut_plan(engine, autocut, null, 0, 0xFFFF_FFFF, 11, &plan) != 0) {
        std.debug.print("slice_device: the reel would not plan\n", .{});
        return 1;
    }
    const duration_us = std.mem.readInt(i64, plan[0..8], .little);

    var project: u32 = 0;
    if (ops.project_from_autocut(engine, autocut, "item", 4, &project) != 0) return 1;
    defer ops.project_close(engine, project);
    var tracks: u32 = 0;
    if (ops.project_track_count(engine, project, &tracks) != 0) return 1;

    var walk: [walk_bytes]u8 = @splat(0);
    if (ops.project_export_walk(engine, project, 30_000, 1001, 48_000, &walk) != 0) return 1;
    const frames = std.mem.readInt(i64, walk[0..8], .little);
    const samples = std.mem.readInt(i64, walk[8..16], .little);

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
    std.debug.print(
        "slice_device: abi {d}.{d}; reel over {d}us as {d} track(s); export {d} frame(s) and {d} sample(s); package {s}\n",
        .{ version >> 16, version & 0xffff, duration_us, tracks, frames, samples, if (verified != 0) "verifies" else "not pushed" },
    );
    return 0;
}

fn fromHex(gpa: std.mem.Allocator, text: []const u8) ![]u8 {
    const trimmed = std.mem.trim(u8, text, " \n\r\t");
    const out = try gpa.alloc(u8, trimmed.len / 2);
    for (out, 0..) |*byte, at| byte.* = try std.fmt.parseInt(u8, trimmed[at * 2 ..][0..2], 16);
    return out;
}
