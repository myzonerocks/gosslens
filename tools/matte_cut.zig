//! Cuts instance-matte training patches out of openly licensed photographs
//! and their person masks: for each person a window the engine's own shape,
//! the picture's light inside it, that person's coverage, everybody else's,
//! and the body line the engine hands in beside the picture.

const std = @import("std");
const png = @import("png");
const photo = @import("photo");
const model = @import("matte_model");

const side = model.side;

/// A mask's own extent, which is the only box a whole-image mask carries.
const Box = struct { left: f32 = 1, right: f32 = 0, top: f32 = 1, bottom: f32 = 0 };

fn extent(mask: []const u8, wide: usize, high: usize) Box {
    var box: Box = .{};
    for (0..high) |row| {
        for (0..wide) |column| {
            if (mask[(row * wide + column) * 4] < 128) continue;
            const x = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(wide));
            const y = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(high));
            box.left = @min(box.left, x);
            box.right = @max(box.right, x);
            box.top = @min(box.top, y);
            box.bottom = @max(box.bottom, y);
        }
    }
    return box;
}

/// The mean of the source pixels one output cell covers, so a thin limb
/// survives being taken down instead of falling between two samples.
fn mean(from: []const u8, wide: usize, high: usize, channels: usize, pick: usize, x0: f32, y0: f32, x1: f32, y1: f32) f32 {
    const from_x = @min(@as(usize, @intFromFloat(@max(x0, 0) * @as(f32, @floatFromInt(wide)))), wide - 1);
    const from_y = @min(@as(usize, @intFromFloat(@max(y0, 0) * @as(f32, @floatFromInt(high)))), high - 1);
    const to_x = @max(from_x + 1, @min(@as(usize, @intFromFloat(@max(x1, 0) * @as(f32, @floatFromInt(wide)))), wide));
    const to_y = @max(from_y + 1, @min(@as(usize, @intFromFloat(@max(y1, 0) * @as(f32, @floatFromInt(high)))), high));
    var sum: f32 = 0;
    var counted: f32 = 0;
    for (from_y..to_y) |row| {
        for (from_x..to_x) |column| {
            const at = (row * wide + column) * channels;
            sum += if (pick == 3)
                0.299 * @as(f32, @floatFromInt(from[at])) + 0.587 * @as(f32, @floatFromInt(from[at + 1])) + 0.114 * @as(f32, @floatFromInt(from[at + 2]))
            else
                @as(f32, @floatFromInt(from[at + pick]));
            counted += 1;
        }
    }
    return sum / @max(counted, 1) / 255.0;
}

fn writeGrey(gpa: std.mem.Allocator, io: std.Io, path: []const u8, values: []const f32) !void {
    const rgba = try gpa.alloc(u8, side * side * 4);
    defer gpa.free(rgba);
    for (values, 0..) |v, i| {
        const held: u8 = @intFromFloat(std.math.clamp(v, 0, 1) * 255.0);
        rgba[i * 4 + 0] = held;
        rgba[i * 4 + 1] = held;
        rgba[i * 4 + 2] = held;
        rgba[i * 4 + 3] = 255;
    }
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(gpa);
    try png.encodeRgba(gpa, &bytes, rgba, side, side);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes.items });
}

pub fn main(init: std.process.Init) !u8 {
    // One arena for the index of masks, which lives for the whole run, and
    // one for a picture's own working memory, which is reset after each.
    var index_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer index_state.deinit();
    const index = index_state.allocator();
    var arena_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena_state.deinit();
    const gpa = arena_state.allocator();
    var threaded: std.Io.Threaded = .init_single_threaded;
    const io = threaded.io();

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const pictures = args.next() orelse "/private/tmp/matte-images";
    const masks_root = args.next() orelse "/private/tmp/matte-masks";
    const out_root = args.next() orelse "/private/tmp/matte-patches";
    try std.Io.Dir.cwd().createDirPath(io, out_root);

    // Every mask for a picture, so a person's window carries whoever else is
    // standing in it rather than pretending they are alone.
    var masks = try std.Io.Dir.cwd().openDir(io, masks_root, .{ .iterate = true });
    defer masks.close(io);
    var by_picture: std.StringArrayHashMapUnmanaged(std.ArrayList([]const u8)) = .empty;
    var walk = masks.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".png")) continue;
        const cut = std.mem.indexOfScalar(u8, entry.name, '_') orelse continue;
        const picture = try index.dupe(u8, entry.name[0..cut]);
        const held = try by_picture.getOrPut(index, picture);
        if (!held.found_existing) held.value_ptr.* = .empty;
        try held.value_ptr.append(index, try index.dupe(u8, entry.name));
    }

    var written: usize = 0;
    for (by_picture.keys(), by_picture.values()) |picture, named| {
        const jpg_path = try std.fmt.allocPrint(gpa, "{s}/{s}.jpg", .{ pictures, picture });
        const jpg = std.Io.Dir.cwd().readFileAlloc(io, jpg_path, gpa, .limited(32 << 20)) catch continue;
        var wide: u32 = 0;
        var high: u32 = 0;
        photo.decode(jpg, &.{}, &wide, &high) catch {}; // failure ignored: a read with no room reports the size and nothing else
        if (wide == 0 or high == 0) continue;
        const rgba = gpa.alloc(u8, @as(usize, wide) * high * 4) catch continue;
        photo.decode(jpg, rgba, &wide, &high) catch continue;

        // Each mask once as the keyed person, with the rest as the others.
        const held_masks = try gpa.alloc(png.Image, named.items.len);
        var read: usize = 0;
        for (named.items) |name| {
            const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ masks_root, name });
            const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(16 << 20)) catch continue;
            held_masks[read] = png.decodeRgba(gpa, bytes) catch continue;
            read += 1;
        }
        for (0..read) |who| {
            const mine_mask = held_masks[who];
            const box = extent(mine_mask.pixels, mine_mask.width, mine_mask.height);
            if (!(box.right > box.left and box.bottom > box.top)) continue;
            const window = @min(1.0, @max(box.right - box.left, box.bottom - box.top) * 1.25);
            const from_x = std.math.clamp((box.left + box.right) * 0.5 - window * 0.5, 0, 1 - window);
            const from_y = std.math.clamp((box.top + box.bottom) * 0.5 - window * 0.5, 0, 1 - window);

            var picture_cells: [side * side]f32 = undefined;
            var mine: [side * side]f32 = undefined;
            var theirs: [side * side]f32 = @splat(0);
            var covered: f32 = 0;
            for (0..side) |row| {
                for (0..side) |column| {
                    const x0 = from_x + @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(side)) * window;
                    const x1 = from_x + @as(f32, @floatFromInt(column + 1)) / @as(f32, @floatFromInt(side)) * window;
                    const y0 = from_y + @as(f32, @floatFromInt(row)) / @as(f32, @floatFromInt(side)) * window;
                    const y1 = from_y + @as(f32, @floatFromInt(row + 1)) / @as(f32, @floatFromInt(side)) * window;
                    const at = row * side + column;
                    picture_cells[at] = mean(rgba, wide, high, 4, 3, x0, y0, x1, y1);
                    mine[at] = mean(mine_mask.pixels, mine_mask.width, mine_mask.height, 4, 0, x0, y0, x1, y1);
                    covered += mine[at];
                    for (0..read) |other| {
                        if (other == who) continue;
                        const one = held_masks[other];
                        theirs[at] = @max(theirs[at], mean(one.pixels, one.width, one.height, 4, 0, x0, y0, x1, y1));
                    }
                }
            }
            covered /= @as(f32, side * side);
            // A window that is nearly all person, or nearly none, teaches the
            // model to answer everything or nothing.
            if (covered < 0.08 or covered > 0.92) continue;

            const stem = try std.fmt.allocPrint(gpa, "{s}/{s}_{d}", .{ out_root, picture, who });
            try writeGrey(gpa, io, try std.fmt.allocPrint(gpa, "{s}.img.png", .{stem}), &picture_cells);
            try writeGrey(gpa, io, try std.fmt.allocPrint(gpa, "{s}.msk.png", .{stem}), &mine);
            try writeGrey(gpa, io, try std.fmt.allocPrint(gpa, "{s}.oth.png", .{stem}), &theirs);
            // The line read off the person's own alpha rather than down the
            // middle of their box: overlap fell step for step with how far the
            // two disagreed, and the engine hands the model the real axis.
            const line = model.engine.lineFromAlpha(&mine);
            // The window the patch was cut from, in the picture's own fractions, so
            // a line read off the whole picture by a tracker can be carried into
            // the patch and measured against this one.
            const told = try std.fmt.allocPrint(gpa, "{{\"head\": [{d:.4}, {d:.4}], \"hip\": [{d:.4}, {d:.4}], \"wide\": {d:.4}, \"window\": [{d:.5}, {d:.5}, {d:.5}], \"picture\": \"{s}\", \"people\": {d}}}", .{ line.head[0], line.head[1], line.hip[0], line.hip[1], (box.right - box.left) / window, from_x, from_y, window, picture, read });
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "{s}.json", .{stem}), .data = told });
            written += 1;
        }
        _ = arena_state.reset(.retain_capacity);
    }
    std.debug.print("matte_cut: wrote {d} patches under {s}\n", .{ written, out_root });
    return 0;
}
