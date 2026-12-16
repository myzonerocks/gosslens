//! Scores a labelled corpus with the engine's own classifier, through the
//! engine's own inference runtime, so a measurement is of what ships rather
//! than of a copy of it elsewhere. The scores go out as JSON for the
//! calibration recipe to turn into rows.

const std = @import("std");
const ml_infer = @import("ml_infer");
const stb = @import("stb");

const input_size: usize = 224;

/// The head's own preparation, which is the binding the engine recommends for
/// it: 224 square, unit range, then centred on a half.
fn prepare(rgba: []const u8, width: usize, height: usize, out: []f32) void {
    for (0..input_size) |y| {
        const source_y = @min(height - 1, y * height / input_size);
        for (0..input_size) |x| {
            const source_x = @min(width - 1, x * width / input_size);
            const at = (source_y * width + source_x) * 4;
            for (0..3) |channel| {
                const value = @as(f32, @floatFromInt(rgba[at + channel])) / 255.0;
                out[channel * input_size * input_size + y * input_size + x] = (value - 0.5) / 0.5;
            }
        }
    }
}

fn logistic(value: f32) f32 {
    return 1.0 / (1.0 + @exp(-value));
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const model_path = args.next() orelse {
        std.debug.print("usage: corpus_score <model.onnx> <corpus-dir> <scores.json>\n", .{});
        return 2;
    };
    const corpus_path = args.next() orelse return 2;
    const output = args.next() orelse return 2;
    // The categories the head's outputs carry, in its own order, so the scores
    // come out named rather than as an index a reader has to guess at.
    const named = args.next() orelse return 2;

    const model = std.Io.Dir.cwd().readFileAlloc(init.io, model_path, gpa, .limited(512 << 20)) catch {
        std.debug.print("corpus_score: no model at '{s}', so nothing was scored\n", .{model_path});
        return 0;
    };
    var dir = std.Io.Dir.cwd().openDir(init.io, corpus_path, .{ .iterate = true }) catch {
        std.debug.print("corpus_score: no corpus at '{s}', so nothing was scored\n", .{corpus_path});
        return 0;
    };
    defer dir.close(init.io);

    const net = ml_infer.genericCreate(gpa, model, .{ .max_model_bytes = 512 << 20, .requested_input_side = input_size }, 4) catch {
        std.debug.print("corpus_score: the model would not load\n", .{});
        return 1;
    };
    defer ml_infer.genericDestroy(net);

    var names: std.ArrayList([]const u8) = .empty;
    var walker = dir.iterate();
    while (try walker.next(init.io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".jpg") and !std.mem.endsWith(u8, entry.name, ".jpeg")) continue;
        try names.append(gpa, try gpa.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    const input = try gpa.alloc(f32, 3 * input_size * input_size);
    var out: std.Io.Writer.Allocating = .init(gpa);
    const w = &out.writer;
    try w.writeAll("{");

    var scored: usize = 0;
    for (names.items) |name| {
        const encoded = dir.readFileAlloc(init.io, name, gpa, .limited(64 << 20)) catch continue;
        defer gpa.free(encoded);
        var width: c_int = 0;
        var height: c_int = 0;
        var channels: c_int = 0;
        const pixels = stb.stbi_load_from_memory(encoded.ptr, @intCast(encoded.len), &width, &height, &channels, 4) orelse continue;
        defer stb.stbi_image_free(pixels);
        if (width <= 0 or height <= 0) continue;

        prepare(pixels[0 .. @as(usize, @intCast(width)) * @as(usize, @intCast(height)) * 4], @intCast(width), @intCast(height), input);
        if (!ml_infer.genericWriteFloats(net, 0, input)) continue;
        if (!ml_infer.genericInvoke(net)) continue;
        const readings = ml_infer.genericOutput(net, 0);

        if (scored > 0) try w.writeAll(",");
        try w.print("\n  \"{s}\": {{", .{name});
        var categories = std.mem.splitScalar(u8, named, ',');
        var at: usize = 0;
        while (categories.next()) |category| : (at += 1) {
            if (at >= readings.len) break;
            if (at > 0) try w.writeAll(", ");
            try w.print("\"{s}\": {d:.6}", .{ category, logistic(readings[at]) });
        }
        try w.writeAll("}");
        scored += 1;
        if (scored % 100 == 0) std.debug.print("corpus_score: scored {d}\n", .{scored});
    }
    try w.writeAll("\n}\n");

    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = output, .data = out.written() });
    std.debug.print("corpus_score: wrote {s} over {d} image(s)\n", .{ output, scored });
    return 0;
}
