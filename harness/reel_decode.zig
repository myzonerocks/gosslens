//! Runs the scheduler against real decoders on the device it will ship to: a
//! reel of more media than the budget holds, walked from end to end, with the
//! media the window needs opened, the media it has left behind closed, and a
//! frame decoded at every step from whatever is open.

const std = @import("std");
const recording = @import("media_recording");
const video = @import("media_video");
const edit = @import("edit");

const width: u32 = 320;
const height: u32 = 240;
const clip_frames: u32 = 30;
const frame_us: i64 = 33_333;
const items: usize = 4;
const budget: u32 = 2;

/// The platform's codecs talk over binder, and a process that never started
/// its binder threads is never handed a buffer back.
fn startBinderThreads() bool {
    const library = std.c.dlopen("libbinder_ndk.so", .{ .NOW = true }) orelse return false;
    const symbol = std.c.dlsym(library, "ABinderProcess_startThreadPool") orelse return false;
    const start: *const fn () callconv(.c) void = @ptrCast(@alignCast(symbol));
    start();
    return true;
}

fn writeClip(gpa: std.mem.Allocator, path: []const u8, shade: u8) !bool {
    var record = recording.Recording.start(path, .{ .width = width, .height = height, .codec = .h264 }) catch return false;
    const frame = try gpa.alloc(u8, @as(usize, width) * height * 4);
    defer gpa.free(frame);
    for (0..clip_frames) |index| {
        const moving: u8 = @intCast(@min(@as(usize, 255), shade + index * 4));
        for (0..@as(usize, width) * height) |pixel| {
            @memcpy(frame[pixel * 4 ..][0..4], &[_]u8{ moving, shade, 255 - moving, 255 });
        }
        record.submitRgba(frame, width * 4, @intCast(index * @as(usize, @intCast(frame_us)))) catch return false;
    }
    record.finish() catch return false;
    return true;
}

fn nowUs(io: std.Io) i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).nanoseconds, 1000));
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const directory = args.next() orelse "/data/local/tmp";

    if (!startBinderThreads()) {
        std.debug.print("reel_decode: binder threads would not start, so the platform codecs cannot answer\n", .{});
        return 1;
    }

    var paths: [items][]const u8 = undefined;
    for (0..items) |index| {
        paths[index] = try std.fmt.allocPrint(gpa, "{s}/goss-reel-{d}.mp4", .{ directory, index });
        if (!try writeClip(gpa, paths[index], @intCast(30 + index * 50))) {
            std.debug.print("reel_decode: {s} would not encode\n", .{paths[index]});
            return 1;
        }
    }

    // One cut per item, a second each, which is a reel of four on a budget of
    // two: the scheduler has to let media go to take the next.
    var cuts: [items]edit.plan.Cut = undefined;
    for (&cuts, 0..) |*cut, index| {
        const at: i64 = @intCast(index * 1_000_000);
        cut.* = .{ .item = @intCast(index), .start_us = at, .end_us = at + 1_000_000 };
    }
    const plan: edit.plan.Plan = .{ .cut_count = cuts.len };

    var scheduler = edit.schedule.Scheduler.init(budget);
    var open_decoders: [edit.schedule.max_resident]?struct { item: u32, decoder: video.Decoder } = @splat(null);
    const pixels = try gpa.alloc(u8, @as(usize, width) * height * 4);

    var opened: u32 = 0;
    var closed: u32 = 0;
    var starved: u32 = 0;
    var decoded: u32 = 0;
    var worst_open_us: i64 = 0;
    var worst_decode_us: i64 = 0;
    var total_decode_us: i64 = 0;

    var at: i64 = 0;
    while (at < cuts[items - 1].end_us) : (at += 100_000) {
        var closing: std.ArrayList(u32) = .empty;
        defer closing.deinit(gpa);
        const step = try scheduler.advance(
            gpa,
            plan,
            &cuts,
            .{ .value = at, .rate = 1_000_000 },
            .{ .value = 250_000, .rate = 1_000_000 },
            &closing,
        );
        for (step.close) |item| {
            for (&open_decoders) |*slot| {
                if (slot.*) |*held| {
                    if (held.item == item) {
                        held.decoder.close();
                        slot.* = null;
                        closed += 1;
                    }
                }
            }
        }
        for (step.open) |item| {
            const began = nowUs(init.io);
            const decoder = video.Decoder.open(paths[item]) orelse {
                std.debug.print("reel_decode: {s} would not open\n", .{paths[item]});
                return 1;
            };
            const cost = nowUs(init.io) - began;
            if (cost > worst_open_us) worst_open_us = cost;
            var placed = false;
            for (&open_decoders) |*slot| {
                if (slot.* != null) continue;
                slot.* = .{ .item = item, .decoder = decoder };
                placed = true;
                break;
            }
            if (!placed) {
                std.debug.print("reel_decode: the budget had no room for item {d}\n", .{item});
                return 1;
            }
            opened += 1;
        }
        starved += @intCast(step.starved.len);

        // The frame at the playhead, from whatever is open: a seek inside open
        // media, which is the whole point of holding it.
        const live = edit.evaluate.at(plan, &cuts, .{ .value = at, .rate = 1_000_000 }) catch continue;
        const playing = (live.from orelse continue).item;
        for (&open_decoders) |*slot| {
            if (slot.*) |*held| {
                if (held.item != playing) continue;
                const began = nowUs(init.io);
                if (!held.decoder.seek(@rem(at, 1_000_000))) continue;
                if (held.decoder.read(pixels) != .frame) {
                    std.debug.print("reel_decode: item {d} gave no frame at {d}us\n", .{ held.item, at });
                    return 1;
                }
                const cost = nowUs(init.io) - began;
                total_decode_us += cost;
                if (cost > worst_decode_us) worst_decode_us = cost;
                decoded += 1;
            }
        }

        var resident: u32 = 0;
        for (open_decoders) |slot| {
            if (slot != null) resident += 1;
        }
        if (resident > budget) {
            std.debug.print("reel_decode: the budget grew to {d} at {d}us\n", .{ resident, at });
            return 1;
        }
    }

    for (&open_decoders) |*slot| {
        if (slot.*) |*held| held.decoder.close();
        slot.* = null;
    }

    if (decoded == 0 or closed == 0) {
        std.debug.print("reel_decode: {d} frame(s) decoded and {d} close(s), so nothing was proven\n", .{ decoded, closed });
        return 1;
    }
    std.debug.print(
        "reel_decode: {d} item reel on a budget of {d}: {d} open(s), {d} close(s), {d} starved, {d} frame(s) decoded; worst open {d}us, worst decode {d}us, mean decode {d}us\n",
        .{ items, budget, opened, closed, starved, decoded, worst_open_us, worst_decode_us, @divTrunc(total_decode_us, decoded) },
    );
    return 0;
}
