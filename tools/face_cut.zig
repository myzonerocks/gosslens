//! Cuts identity training faces out of openly licensed pictures: each face
//! box from the catalogue, squared off and read in colour at the size the
//! model reads, so the corpus is made the way the engine reads a donor.

const std = @import("std");
const png = @import("png");
const photo = @import("photo");
const model = @import("identity_model");

const side = model.side;

/// The box a face sits in, as the catalogue gives it: left, right, top,
/// bottom as fractions of the picture.
const Box = struct { left: f32, right: f32, top: f32, bottom: f32 };

/// Reads one number out of a flat list of them, from `at` onward.
fn number(text: []const u8, at: *usize) ?f32 {
    while (at.* < text.len and (text[at.*] == ' ' or text[at.*] == ',' or text[at.*] == '[')) at.* += 1;
    const from = at.*;
    while (at.* < text.len and (std.ascii.isDigit(text[at.*]) or text[at.*] == '.' or text[at.*] == '-' or text[at.*] == 'e')) at.* += 1;
    if (at.* == from) return null;
    return std.fmt.parseFloat(f32, text[from..at.*]) catch null;
}

/// The mean of the source pixels one output cell covers, per channel.
fn mean(from: []const u8, wide: usize, high: usize, channel: usize, x0: f32, y0: f32, x1: f32, y1: f32) f32 {
    const from_x = @min(@as(usize, @intFromFloat(std.math.clamp(x0, 0, 0.999) * @as(f32, @floatFromInt(wide)))), wide - 1);
    const from_y = @min(@as(usize, @intFromFloat(std.math.clamp(y0, 0, 0.999) * @as(f32, @floatFromInt(high)))), high - 1);
    const to_x = @max(from_x + 1, @min(@as(usize, @intFromFloat(std.math.clamp(x1, 0, 1) * @as(f32, @floatFromInt(wide)))), wide));
    const to_y = @max(from_y + 1, @min(@as(usize, @intFromFloat(std.math.clamp(y1, 0, 1) * @as(f32, @floatFromInt(high)))), high));
    var sum: f32 = 0;
    var counted: f32 = 0;
    for (from_y..to_y) |row| {
        for (from_x..to_x) |column| {
            sum += @floatFromInt(from[(row * wide + column) * 4 + channel]);
            counted += 1;
        }
    }
    return sum / @max(counted, 1) / 255.0;
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const pictures = args.next() orelse "/private/tmp/faces";
    const catalogue = args.next() orelse "/private/tmp/faces.json";
    const out_root = args.next() orelse "/private/tmp/faces-colour";
    try std.Io.Dir.cwd().createDirPath(io, out_root);

    const text = try std.Io.Dir.cwd().readFileAlloc(io, catalogue, gpa, .limited(64 << 20));
    var written: usize = 0;
    var dir = try std.Io.Dir.cwd().openDir(io, pictures, .{ .iterate = true });
    defer dir.close(io);
    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".jpg")) continue;
        const stem = entry.name[0 .. entry.name.len - 4];
        // The catalogue holds the box this face was listed with.
        const keyed = try std.fmt.allocPrint(gpa, "\"{s}\": {{", .{stem});
        defer gpa.free(keyed);
        const found = std.mem.indexOf(u8, text, keyed) orelse continue;
        const boxed = std.mem.indexOfPos(u8, text, found, "\"box\": [") orelse continue;
        var at = boxed + "\"box\": [".len;
        const box: Box = .{
            .left = number(text, &at) orelse continue,
            .right = number(text, &at) orelse continue,
            .top = number(text, &at) orelse continue,
            .bottom = number(text, &at) orelse continue,
        };
        if (!(box.right > box.left and box.bottom > box.top)) continue;

        const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ pictures, entry.name });
        defer gpa.free(path);
        const jpg = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(32 << 20)) catch continue;
        defer gpa.free(jpg);
        var wide: u32 = 0;
        var high: u32 = 0;
        photo.decode(jpg, &.{}, &wide, &high) catch {}; // failure ignored: a read with no room reports the size and nothing else
        if (wide == 0 or high == 0) continue;
        const rgba = gpa.alloc(u8, @as(usize, wide) * high * 4) catch continue;
        defer gpa.free(rgba);
        photo.decode(jpg, rgba, &wide, &high) catch continue;

        // Squared off around the face, because a model that reads squares
        // should be taught on squares.
        const centre_x = (box.left + box.right) * 0.5;
        const centre_y = (box.top + box.bottom) * 0.5;
        const across = @max(box.right - box.left, (box.bottom - box.top) * @as(f32, @floatFromInt(high)) / @as(f32, @floatFromInt(wide))) * 1.1;
        const tall = across * @as(f32, @floatFromInt(wide)) / @as(f32, @floatFromInt(high));
        const rgba_out = try gpa.alloc(u8, side * side * 4);
        defer gpa.free(rgba_out);
        for (0..side) |row| {
            for (0..side) |column| {
                const x0 = centre_x - across * 0.5 + across * @as(f32, @floatFromInt(column)) / side;
                const x1 = centre_x - across * 0.5 + across * @as(f32, @floatFromInt(column + 1)) / side;
                const y0 = centre_y - tall * 0.5 + tall * @as(f32, @floatFromInt(row)) / side;
                const y1 = centre_y - tall * 0.5 + tall * @as(f32, @floatFromInt(row + 1)) / side;
                const into = (row * side + column) * 4;
                for (0..3) |channel| {
                    rgba_out[into + channel] = @intFromFloat(std.math.clamp(mean(rgba, wide, high, channel, x0, y0, x1, y1), 0, 1) * 255.0);
                }
                rgba_out[into + 3] = 255;
            }
        }
        var bytes: std.ArrayList(u8) = .empty;
        defer bytes.deinit(gpa);
        try png.encodeRgba(gpa, &bytes, rgba_out, side, side);
        const out_path = try std.fmt.allocPrint(gpa, "{s}/{s}.png", .{ out_root, stem });
        defer gpa.free(out_path);
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = bytes.items });
        written += 1;
    }
    std.debug.print("face_cut: wrote {d} faces under {s}\n", .{ written, out_root });
    return 0;
}
