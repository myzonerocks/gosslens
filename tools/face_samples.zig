//! Writes what the identity transformation actually looks like: faces the model
//! never saw, carried through the engine's own encode and decode, beside the
//! originals, with where each came from and under what licence. A distance is a
//! measurement; a person needs something to look at.

const std = @import("std");
const png = @import("png");
const identity = @import("identity_face");

/// The same hold-back rule the trainer uses, so a face shown here is one the
/// model was never taught: every fifth picture, by its place in the listing.
const held_back_every: usize = 5;

fn readFace(gpa: std.mem.Allocator, io: std.Io, path: []const u8, out: *[identity.pixels]f32) !bool {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 20)) catch return false;
    const image = png.decodeRgba(gpa, bytes) catch return false;
    if (image.width != identity.side or image.height != identity.side) return false;
    for (0..identity.side * identity.side) |i| {
        for (0..identity.channels) |c| {
            out[c * identity.side * identity.side + i] = @as(f32, @floatFromInt(image.pixels[i * 4 + c])) / 255.0 - 0.5;
        }
    }
    return true;
}

fn writeFace(gpa: std.mem.Allocator, io: std.Io, path: []const u8, values: *const [identity.pixels]f32) !void {
    const rgba = try gpa.alloc(u8, identity.side * identity.side * 4);
    defer gpa.free(rgba);
    for (0..identity.side * identity.side) |i| {
        for (0..identity.channels) |c| {
            const held = (values[c * identity.side * identity.side + i] + 0.5) * 255.0;
            rgba[i * 4 + c] = @intFromFloat(std.math.clamp(held, 0, 255));
        }
        rgba[i * 4 + 3] = 255;
    }
    var encoded: std.ArrayList(u8) = .empty;
    defer encoded.deinit(gpa);
    try png.encodeRgba(gpa, &encoded, rgba, identity.side, identity.side);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = encoded.items });
}

/// One held-back face: its mean error and three readings of the picture
/// itself, so the error can be split by the light on the face, its tone and
/// how far from frontal it is, without any label the corpus does not carry.
const Reading = struct { err: f64, light: f64, tone: f64, turn: f64 };

/// Light is the face's mean luma; tone is its mean red against blue; turn is
/// how unlike its own mirror image the face is, which rises as a head turns.
fn describe(face: *const [identity.pixels]f32, err: f64) Reading {
    const side = identity.side;
    const plane = side * side;
    var luma: f64 = 0;
    var red: f64 = 0;
    var blue: f64 = 0;
    var mirror: f64 = 0;
    for (0..side) |row| {
        for (0..side) |column| {
            const i = row * side + column;
            const r = face[i];
            const g = face[plane + i];
            const b = face[2 * plane + i];
            luma += 0.299 * r + 0.587 * g + 0.114 * b;
            red += r;
            blue += b;
            const j = row * side + (side - 1 - column);
            mirror += @abs(0.299 * (face[j] - r) + 0.587 * (face[plane + j] - g) + 0.114 * (face[2 * plane + j] - b));
        }
    }
    const n: f64 = @floatFromInt(plane);
    return .{ .err = err, .light = luma / n, .tone = (red - blue) / n, .turn = mirror / n };
}

/// The mean error over every held-back face, then by terciles of each
/// reading, lowest third first, so a weakness under one light, one tone or
/// one angle shows against the other two thirds.
fn reportBreakdown(readings: []Reading) void {
    if (readings.len < 3) return;
    var total: f64 = 0;
    for (readings) |r| total += r.err;
    std.debug.print("face_samples: {d} held-back faces redrawn {d:.4} away on average\n", .{ readings.len, total / @as(f64, @floatFromInt(readings.len)) });
    const axes = [_]struct { name: []const u8, key: enum { light, tone, turn } }{
        .{ .name = "light, darkest third to brightest", .key = .light },
        .{ .name = "tone, bluest third to reddest", .key = .tone },
        .{ .name = "turn, most frontal third to most turned", .key = .turn },
    };
    for (axes) |axis| {
        const key = axis.key;
        std.mem.sort(Reading, readings, key, struct {
            fn less(k: @TypeOf(key), a: Reading, b: Reading) bool {
                return switch (k) {
                    .light => a.light < b.light,
                    .tone => a.tone < b.tone,
                    .turn => a.turn < b.turn,
                };
            }
        }.less);
        var thirds: [3]f64 = .{ 0, 0, 0 };
        var counts: [3]usize = .{ 0, 0, 0 };
        for (readings, 0..) |r, at| {
            const third = @min(at * 3 / readings.len, 2);
            thirds[third] += r.err;
            counts[third] += 1;
        }
        std.debug.print("face_samples: by {s}: {d:.4}, {d:.4}, {d:.4}\n", .{ axis.name, thirds[0] / @as(f64, @floatFromInt(@max(counts[0], 1))), thirds[1] / @as(f64, @floatFromInt(@max(counts[1], 1))), thirds[2] / @as(f64, @floatFromInt(@max(counts[2], 1))) });
    }
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/faces-colour";
    const model_path = args.next() orelse ".models/identity_face.onnx";
    const out_root = args.next() orelse "zig-out/face-samples";
    const wanted: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 8;

    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, model_path, gpa, .limited(64 << 20));
    var net = identity.read(gpa, bytes) orelse {
        std.debug.print("face_samples: {s} is not a face this engine reads\n", .{model_path});
        return 1;
    };
    defer net.deinit(gpa);
    try std.Io.Dir.cwd().createDirPath(io, out_root);

    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".png")) continue;
        try names.append(gpa, try gpa.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    var manifest: std.Io.Writer.Allocating = .init(gpa);
    try manifest.writer.writeAll("{\n  \"samples\": [");
    var listing: std.Io.Writer.Allocating = .init(gpa);
    try listing.writer.writeAll(
        \\# What the identity transformation looks like
        \\
        \\Every face here is one the model never saw: every fifth picture is held
        \\back from training and these come from that. Each original is beside what
        \\the engine's own encode and decode drew from it, at the resolution the
        \\model works at. The faces are Open Images, CC BY 2.0, with each picture's
        \\author and licence recorded beside the corpus it was cut from.
        \\
        \\| Original | Drawn | Mean error |
        \\|---|---|---|
        \\
    );

    var face: [identity.pixels]f32 = undefined;
    var drawn: [identity.pixels]f32 = undefined;
    var held: [identity.code]f32 = undefined;
    var written: usize = 0;
    // Every held-back face is read for the breakdown, by the light on it, its
    // tone and how far from frontal it is, all read off the picture itself.
    var readings: std.ArrayList(Reading) = .empty;
    for (names.items, 0..) |name, at| {
        if (at % held_back_every != held_back_every - 1) continue;
        const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, name });
        if (!try readFace(gpa, io, path, &face)) continue;
        net.encode(&face, &held);
        net.decode(&held, &drawn);

        var error_sum: f64 = 0;
        for (face, drawn) |want, got| error_sum += @abs(want - got);
        try readings.append(gpa, describe(&face, error_sum / @as(f64, @floatFromInt(identity.pixels))));
        if (written >= wanted) continue;
        const stem = name[0 .. name.len - 4];
        const original = try std.fmt.allocPrint(gpa, "{s}/{s}.png", .{ out_root, stem });
        const redrawn = try std.fmt.allocPrint(gpa, "{s}/{s}-drawn.png", .{ out_root, stem });
        try writeFace(gpa, io, original, &face);
        try writeFace(gpa, io, redrawn, &drawn);
        try listing.writer.print("| `{s}.png` | `{s}-drawn.png` | {d:.4} |\n", .{ stem, stem, error_sum / @as(f64, @floatFromInt(identity.pixels)) });
        // The original and what was drawn from it go in under the same shape,
        // so neither the page nor the participant can tell them apart by the
        // manifest.
        try manifest.writer.print("{s}\n    {{\"file\": \"{s}.png\", \"kind\": \"picture\"}},\n    {{\"file\": \"{s}-drawn.png\", \"kind\": \"picture\"}}", .{
            if (written == 0) "" else ",",
            stem,
            stem,
        });
        written += 1;
    }

    try manifest.writer.writeAll("\n  ]\n}\n");
    const listing_path = try std.fmt.allocPrint(gpa, "{s}/LOOK.md", .{out_root});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = listing_path, .data = listing.writer.buffered() });
    const manifest_path = try std.fmt.allocPrint(gpa, "{s}/samples.json", .{out_root});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = manifest_path, .data = manifest.writer.buffered() });
    std.debug.print("face_samples: wrote {d} pair(s) under {s}\n", .{ written, out_root });
    reportBreakdown(readings.items);
    return 0;
}
