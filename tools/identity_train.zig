//! Trains the identity face over a directory of face crops and writes it as
//! ONNX. Every crop is one person's face as a camera saw it; what the net
//! learns is the code that carries a person and the drawing that brings them
//! back.

const std = @import("std");
const png = @import("png");
const model = @import("identity_model");

/// One hand's share of a batch, gathered into that hand's own net: every
/// face drawn back out of its own code, and every face pushed away from
/// somebody else's code, so the code carries the person and not the picture.
fn gatherShare(one: *model.Net, faces: []const [model.pixels]f32, share: []const usize, against: []const usize, loss: *f64) void {
    for (share, against) |at, other| {
        loss.* += model.gather(one, &faces[at]);
        var theirs: [model.code]f32 = undefined;
        one.encode(&faces[other], &theirs);
        loss.* += model.gatherApart(one, &faces[at], &theirs);
    }
}

fn readFaces(gpa: std.mem.Allocator, io: std.Io, root: []const u8, into: *std.ArrayList([model.pixels]f32)) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".png")) continue;
        const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, entry.name });
        defer gpa.free(path);
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 20)) catch continue;
        defer gpa.free(bytes);
        const image = png.decodeRgba(gpa, bytes) catch continue;
        defer gpa.free(image.pixels);
        if (image.width != model.side or image.height != model.side) continue;
        var face: [model.pixels]f32 = undefined;
        // In colour, because a face a viewer would take for real is a colour
        // a viewer would take for skin.
        for (0..model.side * model.side) |cell| {
            for (0..model.channels) |channel| {
                face[cell * model.channels + channel] =
                    @as(f32, @floatFromInt(image.pixels[cell * 4 + channel])) / 255.0 - 0.5;
            }
        }
        try into.append(gpa, face);
    }
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/faces48";
    const out_path = args.next() orelse ".models/identity_face.onnx";
    const rounds: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 12;

    var faces: std.ArrayList([model.pixels]f32) = .empty;
    defer faces.deinit(gpa);
    try readFaces(gpa, io, root, &faces);
    if (faces.items.len < 64) {
        std.debug.print("identity_train: {d} face(s) under {s}; more are needed\n", .{ faces.items.len, root });
        return 1;
    }
    std.debug.print("identity_train: {d} faces\n", .{faces.items.len});

    var net = try model.Net.init(gpa);
    defer net.deinit(gpa);
    var prng = std.Random.DefaultPrng.init(0xFA_CE_1D);
    net.seed(prng.random());

    // The last tenth is held back, so what the net is measured on is faces it
    // was never shown.
    const held_back = faces.items.len / 10;
    const learn_from = faces.items.len - held_back;
    const order = try gpa.alloc(usize, learn_from);
    defer gpa.free(order);
    for (order, 0..) |*o, i| o.* = i;

    // A batch is gathered across the machine's own cores and applied once.
    const hands = @max(1, @min(std.Thread.getCpuCount() catch 1, 6));
    const crew = try gpa.alloc(model.Net, hands);
    defer gpa.free(crew);
    for (crew) |*one| one.* = try model.Net.init(gpa);
    defer for (crew) |*one| one.deinit(gpa);
    const batch: usize = 48;

    // Whose code each face is pushed away from this round.
    const against = try gpa.alloc(usize, learn_from);
    defer gpa.free(against);

    var rate: f32 = 0.35;
    for (0..rounds) |round| {
        prng.random().shuffle(usize, order);
        for (against, 0..) |*other, i| {
            other.* = order[(i + 1 + prng.random().uintLessThan(usize, @max(order.len - 1, 1))) % order.len];
        }
        var loss: f64 = 0;
        var from: usize = 0;
        while (from < order.len) : (from += batch) {
            const until = @min(from + batch, order.len);
            const share = (until - from + hands - 1) / hands;
            const losses = try gpa.alloc(f64, hands);
            defer gpa.free(losses);
            @memset(losses, 0);
            const threads = try gpa.alloc(?std.Thread, hands);
            defer gpa.free(threads);
            for (crew, 0..) |*one, hand| {
                one.takeWeights(&net);
                model.forget(one);
                const first = from + hand * share;
                const last = @min(first + share, until);
                threads[hand] = if (first >= last) null else std.Thread.spawn(.{}, gatherShare, .{ one, faces.items, order[first..last], against[first..last], &losses[hand] }) catch null;
                if (threads[hand] == null and first < last) gatherShare(one, faces.items, order[first..last], against[first..last], &losses[hand]);
            }
            for (threads) |held| if (held) |thread| thread.join();
            model.forget(&net);
            for (crew) |*one| net.takeSlopes(one);
            model.apply(&net, rate / @as(f32, @floatFromInt(until - from)));
            for (losses) |held| loss += held;
        }
        var unseen: f64 = 0;
        for (faces.items[learn_from..]) |*face| {
            var held: [model.code]f32 = undefined;
            var drawn: [model.pixels]f32 = undefined;
            net.encode(face, &held);
            net.decode(&held, &drawn);
            var apart: f64 = 0;
            for (drawn, face.*) |d, f| apart += (d - f) * (d - f);
            unseen += apart / @as(f64, @floatFromInt(model.pixels));
        }
        std.debug.print("identity_train: round {d} loss {d:.5}, unseen {d:.5}\n", .{
            round,
            loss / @as(f64, @floatFromInt(order.len)),
            unseen / @as(f64, @floatFromInt(@max(held_back, 1))),
        });
        rate *= 0.985;
    }

    // What the model is for, read on faces it never saw: one person's code
    // draws that person back, and two people's codes are not one code.
    var apart_same: f64 = 0;
    var apart_other: f64 = 0;
    var counted: usize = 0;
    for (faces.items[learn_from..], 0..) |*face, i| {
        var mine: [model.code]f32 = undefined;
        net.encode(face, &mine);
        const other_at = learn_from + (i + 1) % @max(held_back, 1);
        var theirs: [model.code]f32 = undefined;
        net.encode(&faces.items[other_at], &theirs);
        var same: f64 = 0;
        var cross: f64 = 0;
        for (mine, theirs) |a, b| cross += (a - b) * (a - b);
        var drawn: [model.pixels]f32 = undefined;
        net.decode(&mine, &drawn);
        for (drawn, face.*) |d, f| same += (d - f) * (d - f);
        apart_same += @sqrt(same / @as(f64, @floatFromInt(model.pixels)));
        apart_other += @sqrt(cross / @as(f64, @floatFromInt(model.code)));
        counted += 1;
    }
    const drew = apart_same / @as(f64, @floatFromInt(@max(counted, 1)));
    const between = apart_other / @as(f64, @floatFromInt(@max(counted, 1)));

    // Whether the code carries the person rather than the picture, read
    // without any scale to argue about: the same face under a different light
    // and a small shift has to sit far nearer its own code than anybody
    // else's does.
    var within: f64 = 0;
    var counted_within: usize = 0;
    for (faces.items[learn_from..]) |*face| {
        var mine: [model.code]f32 = undefined;
        net.encode(face, &mine);
        var altered = face.*;
        for (0..model.side) |row| {
            for (0..model.side) |column| {
                const from_column = if (column + 2 < model.side) column + 2 else model.side - 1;
                for (0..model.channels) |channel| {
                    altered[(row * model.side + column) * model.channels + channel] =
                        face[(row * model.side + from_column) * model.channels + channel] + 0.05;
                }
            }
        }
        var again: [model.code]f32 = undefined;
        net.encode(&altered, &again);
        var near: f64 = 0;
        for (mine, again) |a, b| near += (a - b) * (a - b);
        within += @sqrt(near / @as(f64, @floatFromInt(model.code)));
        counted_within += 1;
    }
    const same_person = within / @as(f64, @floatFromInt(@max(counted_within, 1)));
    std.debug.print("identity_train: a face it never saw is drawn back {d:.4} away, two faces' codes sit {d:.4} apart, and one face under a different light and a shift sits {d:.4} from its own code\n", .{ drew, between, same_person });

    const bytes = try exportOnnx(gpa, &net);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = bytes });
    std.debug.print("identity_train: wrote {s} ({d} bytes)\n", .{ out_path, bytes.len });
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
    fn floatField(p: *Pb, field: u32, value: f32) !void {
        try p.tag(field, 5);
        var raw: [4]u8 = undefined;
        std.mem.writeInt(u32, &raw, @bitCast(value), .little);
        try p.buf.appendSlice(p.a, &raw);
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
    return nodeWith(a, op, inputs, outputs, &.{});
}

fn nodeWith(a: std.mem.Allocator, op: []const u8, inputs: []const []const u8, outputs: []const []const u8, attributes: []const []const u8) ![]u8 {
    var nd: Pb = .{ .a = a };
    for (inputs) |i| try nd.bytesField(1, i);
    for (outputs) |o| try nd.bytesField(2, o);
    try nd.bytesField(4, op);
    for (attributes) |at| try nd.bytesField(5, at);
    return nd.buf.items;
}

/// A layer's weights in the order the format gives a convolution: every
/// output channel's taps together, rather than the tap-first order the net
/// reads them in.
fn convWeights(a: std.mem.Allocator, held: []const f32, cin: usize) ![]f32 {
    const out = try a.alloc(f32, held.len);
    const cout = held.len / (9 * cin);
    for (0..cout) |co| {
        for (0..cin) |ci| {
            for (0..9) |tap| {
                out[(co * cin + ci) * 9 + tap] = held[(tap * cin + ci) * cout + co];
            }
        }
    }
    return out;
}

/// The attribute kinds the graph names, by the numbers the format gives them.
fn attributeInts(a: std.mem.Allocator, name: []const u8, values: []const i64) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 7);
    for (values) |v| try at.varintField(8, v);
    return at.buf.items;
}

fn attributeInt(a: std.mem.Allocator, name: []const u8, value: i64) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 2);
    try at.varintField(3, value);
    return at.buf.items;
}

fn attributeFloat(a: std.mem.Allocator, name: []const u8, value: f32) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 1);
    try at.floatField(2, value);
    return at.buf.items;
}

fn attributeString(a: std.mem.Allocator, name: []const u8, value: []const u8) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 3);
    try at.bytesField(4, value);
    return at.buf.items;
}

fn exportOnnx(gpa: std.mem.Allocator, net: *const model.Net) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    var steps: [5]i64 = undefined;
    var widths: [5]i64 = undefined;
    for (model.steps, model.widths, 0..) |step, width, at| {
        steps[at] = @intCast(step);
        widths[at] = @intCast(width);
    }
    const code_width: i64 = model.code;
    const flat_width: i64 = model.flat;
    var g: Pb = .{ .a = a };

    // Down the ladder: every step reads three by three and halves the
    // picture, each over a picture held at its edges rather than zeroed.
    var feeding: []const u8 = "face";
    inline for (0..4) |step| {
        const held = try std.fmt.allocPrint(a, "dheld{d}", .{step});
        const drawn = try std.fmt.allocPrint(a, "ddrawn{d}", .{step});
        const answered = try std.fmt.allocPrint(a, "dout{d}", .{step});
        const edges = try std.fmt.allocPrint(a, "dedges{d}", .{step});
        const weights = try std.fmt.allocPrint(a, "dw{d}", .{step});
        const bias = try std.fmt.allocPrint(a, "db{d}", .{step});
        try g.bytesField(5, try initializerI64(a, edges, &.{8}, &.{ 0, 0, 1, 1, 0, 0, 1, 1 }));
        try g.bytesField(1, try nodeWith(a, "Pad", &.{ feeding, edges }, &.{held}, &.{try attributeString(a, "mode", "edge")}));
        try g.bytesField(1, try nodeWith(a, "Conv", &.{ held, weights, bias }, &.{drawn}, &.{
            try attributeInts(a, "kernel_shape", &.{ 3, 3 }),
            try attributeInts(a, "strides", &.{ 2, 2 }),
            try attributeInts(a, "pads", &.{ 0, 0, 0, 0 }),
            try attributeInt(a, "group", 1),
        }));
        try g.bytesField(1, try nodeWith(a, "LeakyRelu", &.{drawn}, &.{answered}, &.{try attributeFloat(a, "alpha", 0.1)}));
        try g.bytesField(5, try initializer(a, weights, &.{ widths[step + 1], widths[step], 3, 3 }, try convWeights(a, net.net.down_w[step], @intCast(widths[step]))));
        try g.bytesField(5, try initializer(a, bias, &.{widths[step + 1]}, net.net.down_b[step]));
        feeding = answered;
    }

    // The code, and the picture it is made back into.
    try g.bytesField(1, try node(a, "Flatten", &.{feeding}, &.{"flatread"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "flatread", "nw" }, &.{"codemul"}));
    try g.bytesField(1, try node(a, "Add", &.{ "codemul", "nb" }, &.{"code"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "code", "ww" }, &.{"widemul"}));
    try g.bytesField(1, try node(a, "Add", &.{ "widemul", "wb" }, &.{"wideflat"}));
    try g.bytesField(1, try nodeWith(a, "LeakyRelu", &.{"wideflat"}, &.{"widea"}, &.{try attributeFloat(a, "alpha", 0.1)}));
    try g.bytesField(5, try initializerI64(a, "wideshape", &.{4}, &.{ 1, widths[4], steps[4], steps[4] }));
    try g.bytesField(1, try node(a, "Reshape", &.{ "widea", "wideshape" }, &.{"wide"}));
    try g.bytesField(5, try initializer(a, "nw", &.{ flat_width, code_width }, net.net.narrow_w));
    try g.bytesField(5, try initializer(a, "nb", &.{code_width}, net.net.narrow_b));
    try g.bytesField(5, try initializer(a, "ww", &.{ code_width, flat_width }, net.net.wide_w));
    try g.bytesField(5, try initializer(a, "wb", &.{flat_width}, net.net.wide_b));

    // And back up: every step doubles the picture and reads it.
    feeding = "wide";
    inline for (0..4) |step| {
        const bigger = try std.fmt.allocPrint(a, "ubigger{d}", .{step});
        const held = try std.fmt.allocPrint(a, "uheld{d}", .{step});
        const drawn = try std.fmt.allocPrint(a, "udrawn{d}", .{step});
        const answered = try std.fmt.allocPrint(a, "uout{d}", .{step});
        const edges = try std.fmt.allocPrint(a, "uedges{d}", .{step});
        const sizes = try std.fmt.allocPrint(a, "usizes{d}", .{step});
        const weights = try std.fmt.allocPrint(a, "uw{d}", .{step});
        const bias = try std.fmt.allocPrint(a, "ub{d}", .{step});
        const reading = widths[4 - step];
        const writing = widths[3 - step];
        const wide_out = steps[4 - step] * 2;
        try g.bytesField(5, try initializerI64(a, sizes, &.{4}, &.{ 1, reading, wide_out, wide_out }));
        try g.bytesField(1, try nodeWith(a, "Resize", &.{ feeding, "", "", sizes }, &.{bigger}, &.{try attributeString(a, "mode", "nearest")}));
        try g.bytesField(5, try initializerI64(a, edges, &.{8}, &.{ 0, 0, 1, 1, 0, 0, 1, 1 }));
        try g.bytesField(1, try nodeWith(a, "Pad", &.{ bigger, edges }, &.{held}, &.{try attributeString(a, "mode", "edge")}));
        try g.bytesField(1, try nodeWith(a, "Conv", &.{ held, weights, bias }, &.{drawn}, &.{
            try attributeInts(a, "kernel_shape", &.{ 3, 3 }),
            try attributeInts(a, "pads", &.{ 0, 0, 0, 0 }),
            try attributeInt(a, "group", 1),
        }));
        if (step < 3) {
            try g.bytesField(1, try nodeWith(a, "LeakyRelu", &.{drawn}, &.{answered}, &.{try attributeFloat(a, "alpha", 0.1)}));
            feeding = answered;
        } else {
            feeding = drawn;
        }
        try g.bytesField(5, try initializer(a, weights, &.{ writing, reading, 3, 3 }, try convWeights(a, net.net.up_w[step], @intCast(reading))));
        try g.bytesField(5, try initializer(a, bias, &.{writing}, net.net.up_b[step]));
    }
    try g.bytesField(1, try node(a, "Identity", &.{feeding}, &.{"drawn"}));

    try g.bytesField(11, try valueInfo(a, "face", &.{ 1, widths[0], steps[0], steps[0] }));
    try g.bytesField(12, try valueInfo(a, "drawn", &.{ 1, widths[0], steps[0], steps[0] }));
    try g.bytesField(12, try valueInfo(a, "code", &.{ 1, code_width }));
    try g.bytesField(2, "goss.identity.face");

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
