//! Trains the instance matte over patches of real pictures, each one a person
//! with the mask that is theirs and the body line the engine already measures,
//! and writes the net as ONNX.

const std = @import("std");
const png = @import("png");
const model = @import("matte_model");

const Patch = struct {
    in: [model.input]f32,
    want: [model.pixels]f32,
    /// Whoever else is in the window, so the matte can be taught what is not
    /// the person it is keying as well as what is.
    others: [model.pixels]f32,
    /// The picture this patch was cut from. Nothing from one picture may sit
    /// on both sides of the split, or the measurement is of memory.
    source: u64,
};

fn readFloat(text: []const u8, key: []const u8, at: usize) ?f32 {
    const start = std.mem.indexOfPos(u8, text, at, key) orelse return null;
    var i = start + key.len;
    while (i < text.len and (text[i] == ' ' or text[i] == ':' or text[i] == '"' or text[i] == '[' or text[i] == ',')) i += 1;
    var j = i;
    while (j < text.len and (std.ascii.isDigit(text[j]) or text[j] == '.' or text[j] == '-' or text[j] == 'e')) j += 1;
    if (j == i) return null;
    return std.fmt.parseFloat(f32, text[i..j]) catch null;
}

fn readPatches(gpa: std.mem.Allocator, io: std.Io, root: []const u8, into: *std.ArrayList(Patch)) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".img.png")) continue;
        const stem = entry.name[0 .. entry.name.len - ".img.png".len];
        const img_path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, entry.name });
        defer gpa.free(img_path);
        const msk_path = try std.fmt.allocPrint(gpa, "{s}/{s}.msk.png", .{ root, stem });
        defer gpa.free(msk_path);
        const told_path = try std.fmt.allocPrint(gpa, "{s}/{s}.json", .{ root, stem });
        defer gpa.free(told_path);

        const oth_path = try std.fmt.allocPrint(gpa, "{s}/{s}.oth.png", .{ root, stem });
        defer gpa.free(oth_path);
        const img_bytes = std.Io.Dir.cwd().readFileAlloc(io, img_path, gpa, .limited(4 << 20)) catch continue;
        defer gpa.free(img_bytes);
        const msk_bytes = std.Io.Dir.cwd().readFileAlloc(io, msk_path, gpa, .limited(4 << 20)) catch continue;
        defer gpa.free(msk_bytes);
        const told_text = std.Io.Dir.cwd().readFileAlloc(io, told_path, gpa, .limited(4 << 10)) catch continue;
        defer gpa.free(told_text);

        const oth_bytes = std.Io.Dir.cwd().readFileAlloc(io, oth_path, gpa, .limited(4 << 20)) catch continue;
        defer gpa.free(oth_bytes);
        const image = png.decodeRgba(gpa, img_bytes) catch continue;
        defer gpa.free(image.pixels);
        const mask = png.decodeRgba(gpa, msk_bytes) catch continue;
        defer gpa.free(mask.pixels);
        const theirs = png.decodeRgba(gpa, oth_bytes) catch continue;
        defer gpa.free(theirs.pixels);
        if (theirs.width != model.side or theirs.height != model.side) continue;
        if (image.width != model.side or image.height != model.side) continue;
        if (mask.width != model.side or mask.height != model.side) continue;

        var patch: Patch = undefined;
        for (0..model.pixels) |i| {
            const at = i * 4;
            const lit = 0.299 * @as(f32, @floatFromInt(image.pixels[at])) +
                0.587 * @as(f32, @floatFromInt(image.pixels[at + 1])) +
                0.114 * @as(f32, @floatFromInt(image.pixels[at + 2]));
            patch.in[i] = lit / 255.0 - 0.5;
            patch.want[i] = @as(f32, @floatFromInt(mask.pixels[at])) / 255.0;
            patch.others[i] = @as(f32, @floatFromInt(theirs.pixels[at])) / 255.0;
        }
        // Each pair is two numbers in the file, so the second is read from
        // where the first one ended rather than from the key again.
        const head_at = std.mem.indexOf(u8, told_text, "\"head\"") orelse 0;
        const hip_at = std.mem.indexOf(u8, told_text, "\"hip\"") orelse 0;
        const head = [2]f32{
            readFloat(told_text, "\"head\"", 0) orelse 0.5,
            readFloat(told_text, ",", head_at) orelse 0.2,
        };
        const hip = [2]f32{
            readFloat(told_text, "\"hip\"", 0) orelse 0.5,
            readFloat(told_text, ",", hip_at) orelse 0.9,
        };
        var near: [model.pixels]f32 = undefined;
        model.nearness(head, hip, &near);
        @memcpy(patch.in[model.pixels..], &near);
        // The picture, not the person: two people cut from one photograph
        // belong on the same side of the split.
        const cut = std.mem.indexOfScalar(u8, stem, '_') orelse stem.len;
        patch.source = std.hash.Wyhash.hash(0, stem[0..cut]);
        try into.append(gpa, patch);
    }
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/matte-patches";
    const out_path = args.next() orelse ".models/instance_matte.onnx";
    const rounds: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 24;

    var patches: std.ArrayList(Patch) = .empty;
    defer patches.deinit(gpa);
    try readPatches(gpa, io, root, &patches);
    if (patches.items.len < 200) {
        std.debug.print("matte_train: {d} patch(es) under {s}; more are needed\n", .{ patches.items.len, root });
        return 1;
    }
    std.debug.print("matte_train: {d} patches\n", .{patches.items.len});

    var net: model.Net = undefined;
    var prng = std.Random.DefaultPrng.init(0x3A_77E);
    net.seed(prng.random());

    // Split by the picture each patch was cut from: a model measured on a
    // patch of a picture it learned from is measured on its own memory.
    var learn_from: usize = 0;
    {
        var at: usize = 0;
        while (at < patches.items.len) : (at += 1) {
            if (patches.items[at].source % 10 == 7) continue;
            std.mem.swap(Patch, &patches.items[learn_from], &patches.items[at]);
            learn_from += 1;
        }
    }
    const held_back = patches.items.len - learn_from;
    if (held_back < 40 or learn_from < 200) {
        std.debug.print("matte_train: the split left {d} to learn from and {d} held back\n", .{ learn_from, held_back });
        return 1;
    }
    std.debug.print("matte_train: {d} patches to learn from, {d} held back by their own picture\n", .{ learn_from, held_back });
    const order = try gpa.alloc(usize, learn_from);
    defer gpa.free(order);
    for (order, 0..) |*o, i| o.* = i;

    var rate: f32 = 0.08;
    for (0..rounds) |round| {
        prng.random().shuffle(usize, order);
        var loss: f64 = 0;
        for (order) |at| {
            var patch = patches.items[at];
            // One lesson in five arrives without its guidance, so the matte
            // learns to tell people apart from the picture itself rather than
            // leaning on a line that is not always there.
            if (prng.random().float(f32) < 0.2) @memset(patch.in[model.pixels..], 0);
            loss += model.learn(&net, &patch.in, &patch.want, &patch.others, .{}, rate);
        }
        std.debug.print("matte_train: round {d} loss {d:.5}\n", .{ round, loss / @as(f64, @floatFromInt(order.len)) });
        rate *= 0.93;
    }

    // What the matte is for, on patches it never saw, by the measures a matte
    // is actually judged by: the overlap, the absolute and squared error on
    // the alpha, how well the edges survive, and what it takes from whoever
    // else is in the window.
    var overlap: f64 = 0;
    var kept_all: f64 = 0;
    var sad: f64 = 0;
    var mse: f64 = 0;
    var gradient: f64 = 0;
    var leaked: f64 = 0;
    var counted: usize = 0;
    for (patches.items[learn_from..]) |*patch| {
        var h1: [320]f32 = undefined;
        var h2: [320]f32 = undefined;
        var out: [model.pixels]f32 = undefined;
        net.matte(&patch.in, &h1, &h2, &out);
        var both: f64 = 0;
        var either: f64 = 0;
        var all: f64 = 0;
        var theirs: f64 = 0;
        var took: f64 = 0;
        for (out, patch.want, patch.others, 0..) |o, w, other, i| {
            const mine = if (o > 0.5) @as(f64, 1) else 0;
            both += mine * w;
            either += @max(mine, @as(f64, w));
            all += w;
            sad += @abs(@as(f64, o) - @as(f64, w));
            mse += (@as(f64, o) - @as(f64, w)) * (@as(f64, o) - @as(f64, w));
            const only_theirs = other * (1 - w);
            theirs += only_theirs;
            took += only_theirs * o;
            // How well the edges survive: the difference between neighbours
            // in the answer against the same difference in the truth.
            if (i % model.side + 1 < model.side) {
                const mine_step = @abs(@as(f64, o) - @as(f64, out[i + 1]));
                const want_step = @abs(@as(f64, w) - @as(f64, patch.want[i + 1]));
                gradient += @abs(mine_step - want_step);
            }
        }
        if (either > 0) overlap += both / either;
        if (all > 0) kept_all += both / all;
        if (theirs > 0) leaked += took / theirs;
        counted += 1;
    }
    const held = @as(f64, @floatFromInt(@max(counted, 1)));
    const cells = @as(f64, model.pixels);
    const iou = overlap / held;
    const kept = kept_all / held;
    std.debug.print("matte_train: on patches it never saw, {d:.4} of the person kept, overlap {d:.4}, SAD {d:.4}, MSE {d:.5}, gradient {d:.4}, leakage {d:.4}\n", .{ kept, iou, sad / held / cells, mse / held / cells, gradient / held / cells, leaked / held });

    const bytes = try exportOnnx(gpa, &net);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = bytes });
    std.debug.print("matte_train: wrote {s} ({d} bytes)\n", .{ out_path, bytes.len });
    return 0;
}

/// The protobuf the ONNX file is: just enough of it to write a graph of
/// matrix multiplies with their weights alongside.
const Pb = struct {
    buf: std.ArrayList(u8) = .empty,
    a: std.mem.Allocator,

    fn varint(p: *Pb, v_in: u64) !void {
        var v = v_in;
        while (true) {
            var byte: u8 = @truncate(v & 0x7f);
            v >>= 7;
            if (v != 0) byte |= 0x80;
            try p.buf.append(p.a, byte);
            if (v == 0) break;
        }
    }
    fn tag(p: *Pb, field: u32, wire: u3) !void {
        try p.varint((@as(u64, field) << 3) | wire);
    }
    fn varintField(p: *Pb, field: u32, value: i64) !void {
        try p.tag(field, 0);
        try p.varint(@bitCast(value));
    }
    fn bytesField(p: *Pb, field: u32, value: []const u8) !void {
        try p.tag(field, 2);
        try p.varint(value.len);
        try p.buf.appendSlice(p.a, value);
    }
};

fn valueInfo(a: std.mem.Allocator, name: []const u8, dims: []const i64) ![]u8 {
    var shape: Pb = .{ .a = a };
    for (dims) |d| {
        var dim: Pb = .{ .a = a };
        try dim.varintField(1, d);
        try shape.bytesField(1, dim.buf.items);
    }
    var tt: Pb = .{ .a = a };
    try tt.varintField(1, 1);
    try tt.bytesField(2, shape.buf.items);
    var typ: Pb = .{ .a = a };
    try typ.bytesField(1, tt.buf.items);
    var vi: Pb = .{ .a = a };
    try vi.bytesField(1, name);
    try vi.bytesField(2, typ.buf.items);
    return vi.buf.items;
}

fn initializer(a: std.mem.Allocator, name: []const u8, dims: []const i64, values: []const f32) ![]u8 {
    var t: Pb = .{ .a = a };
    for (dims) |d| try t.varintField(1, d);
    try t.varintField(2, 1);
    var raw: std.ArrayList(u8) = .empty;
    for (values) |v| {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, @bitCast(v), .little);
        try raw.appendSlice(a, &b);
    }
    try t.bytesField(9, raw.items);
    try t.bytesField(8, name);
    return t.buf.items;
}

fn node(a: std.mem.Allocator, op: []const u8, inputs: []const []const u8, outputs: []const []const u8) ![]u8 {
    var nd: Pb = .{ .a = a };
    for (inputs) |i| try nd.bytesField(1, i);
    for (outputs) |o| try nd.bytesField(2, o);
    try nd.bytesField(4, op);
    return nd.buf.items;
}

fn exportOnnx(gpa: std.mem.Allocator, net: *const model.Net) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    const in_width: i64 = model.input;
    const hidden_width: i64 = @intCast(net.b1.len);
    const out_width: i64 = model.pixels;
    var w1 = try a.alloc(f32, model.input * @as(usize, @intCast(hidden_width)));
    for (net.w1, 0..) |row, i| for (row, 0..) |v, j| {
        w1[i * row.len + j] = v;
    };
    var w2 = try a.alloc(f32, @as(usize, @intCast(hidden_width * hidden_width)));
    for (net.w2, 0..) |row, i| for (row, 0..) |v, j| {
        w2[i * row.len + j] = v;
    };
    var w3 = try a.alloc(f32, @as(usize, @intCast(hidden_width)) * model.pixels);
    for (net.w3, 0..) |row, i| for (row, 0..) |v, j| {
        w3[i * row.len + j] = v;
    };

    var g: Pb = .{ .a = a };
    try g.bytesField(1, try node(a, "MatMul", &.{ "patch", "w1" }, &.{"m1"}));
    try g.bytesField(1, try node(a, "Add", &.{ "m1", "b1" }, &.{"a1"}));
    try g.bytesField(1, try node(a, "LeakyRelu", &.{"a1"}, &.{"h1"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "h1", "w2" }, &.{"m2"}));
    try g.bytesField(1, try node(a, "Add", &.{ "m2", "b2" }, &.{"a2"}));
    try g.bytesField(1, try node(a, "LeakyRelu", &.{"a2"}, &.{"h2"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "h2", "w3" }, &.{"m3"}));
    try g.bytesField(1, try node(a, "Add", &.{ "m3", "b3" }, &.{"a3"}));
    try g.bytesField(1, try node(a, "Sigmoid", &.{"a3"}, &.{"alpha"}));

    try g.bytesField(5, try initializer(a, "w1", &.{ in_width, hidden_width }, w1));
    try g.bytesField(5, try initializer(a, "b1", &.{hidden_width}, &net.b1));
    try g.bytesField(5, try initializer(a, "w2", &.{ hidden_width, hidden_width }, w2));
    try g.bytesField(5, try initializer(a, "b2", &.{hidden_width}, &net.b2));
    try g.bytesField(5, try initializer(a, "w3", &.{ hidden_width, out_width }, w3));
    try g.bytesField(5, try initializer(a, "b3", &.{out_width}, &net.b3));

    try g.bytesField(11, try valueInfo(a, "patch", &.{ 1, in_width }));
    try g.bytesField(12, try valueInfo(a, "alpha", &.{ 1, out_width }));
    try g.bytesField(2, "goss.matte.instance");

    var m: Pb = .{ .a = a };
    try m.varintField(1, 7);
    try m.bytesField(2, "gosslens");
    var opset: Pb = .{ .a = a };
    try opset.bytesField(1, "");
    try opset.varintField(2, 13);
    try m.bytesField(8, opset.buf.items);
    try m.bytesField(7, g.buf.items);
    return gpa.dupe(u8, m.buf.items);
}

fn initializerI64(a: std.mem.Allocator, name: []const u8, dims: []const i64, values: []const i64) ![]u8 {
    var t: Pb = .{ .a = a };
    for (dims) |d| try t.varintField(1, d);
    try t.varintField(2, 7);
    var raw: std.ArrayList(u8) = .empty;
    for (values) |v| {
        var b: [8]u8 = undefined;
        std.mem.writeInt(i64, &b, v, .little);
        try raw.appendSlice(a, &b);
    }
    try t.bytesField(9, raw.items);
    try t.bytesField(8, name);
    return t.buf.items;
}
