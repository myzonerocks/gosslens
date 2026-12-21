//! Trains the identity face over a directory of face crops and writes it as
//! ONNX. Every crop is one person's face as a camera saw it; what the net
//! learns is the code that carries a person and the drawing that brings them
//! back.

const std = @import("std");
const png = @import("png");
const model = @import("identity_model");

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
        for (0..model.pixels) |i| {
            const at = i * 4;
            // One channel of light: the shape of a face is what the code has
            // to carry, and colour is what the engine's own skin path does.
            const lit = 0.299 * @as(f32, @floatFromInt(image.pixels[at])) +
                0.587 * @as(f32, @floatFromInt(image.pixels[at + 1])) +
                0.114 * @as(f32, @floatFromInt(image.pixels[at + 2]));
            face[i] = lit / 255.0 - 0.5;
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

    var net: model.Net = undefined;
    var prng = std.Random.DefaultPrng.init(0xFA_CE_1D);
    net.seed(prng.random());

    // The last tenth is held back, so what the net is measured on is faces it
    // was never shown.
    const held_back = faces.items.len / 10;
    const learn_from = faces.items.len - held_back;
    const order = try gpa.alloc(usize, learn_from);
    defer gpa.free(order);
    for (order, 0..) |*o, i| o.* = i;

    var rate: f32 = 0.05;
    for (0..rounds) |round| {
        prng.random().shuffle(usize, order);
        var loss: f64 = 0;
        for (order) |at| loss += model.learn(&net, &faces.items[at], rate);
        var unseen: f64 = 0;
        for (faces.items[learn_from..]) |*face| {
            var he: [256]f32 = undefined;
            var held: [model.code]f32 = undefined;
            var hd: [256]f32 = undefined;
            var drawn: [model.pixels]f32 = undefined;
            net.encode(face, &he, &held);
            net.decode(&held, &hd, &drawn);
            var apart: f64 = 0;
            for (drawn, face.*) |d, f| apart += (d - f) * (d - f);
            unseen += apart / @as(f64, @floatFromInt(model.pixels));
        }
        std.debug.print("identity_train: round {d} loss {d:.5}, unseen {d:.5}\n", .{
            round,
            loss / @as(f64, @floatFromInt(order.len)),
            unseen / @as(f64, @floatFromInt(@max(held_back, 1))),
        });
        rate *= 0.975;
    }

    // What the model is for, read on faces it never saw: one person's code
    // draws that person back, and two people's codes are not one code.
    var apart_same: f64 = 0;
    var apart_other: f64 = 0;
    var counted: usize = 0;
    for (faces.items[learn_from..], 0..) |*face, i| {
        var he: [256]f32 = undefined;
        var mine: [model.code]f32 = undefined;
        net.encode(face, &he, &mine);
        const other_at = learn_from + (i + 1) % @max(held_back, 1);
        var theirs: [model.code]f32 = undefined;
        net.encode(&faces.items[other_at], &he, &theirs);
        var same: f64 = 0;
        var cross: f64 = 0;
        for (mine, theirs) |a, b| {
            same += 0;
            cross += (a - b) * (a - b);
        }
        var hd: [256]f32 = undefined;
        var drawn: [model.pixels]f32 = undefined;
        net.decode(&mine, &hd, &drawn);
        for (drawn, face.*) |d, f| same += (d - f) * (d - f);
        apart_same += @sqrt(same / @as(f64, @floatFromInt(model.pixels)));
        apart_other += @sqrt(cross / @as(f64, @floatFromInt(model.code)));
        counted += 1;
    }
    const drew = apart_same / @as(f64, @floatFromInt(@max(counted, 1)));
    const between = apart_other / @as(f64, @floatFromInt(@max(counted, 1)));
    std.debug.print("identity_train: a face it never saw is drawn back {d:.4} away, and two faces' codes sit {d:.4} apart\n", .{ drew, between });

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

    const face_in: i64 = model.pixels;
    const hidden_width: i64 = @intCast(net.be1.len);
    const code_width: i64 = model.code;
    var we1 = try a.alloc(f32, model.pixels * @as(usize, @intCast(hidden_width)));
    for (net.we1, 0..) |row, i| for (row, 0..) |v, j| {
        we1[i * row.len + j] = v;
    };
    var we2 = try a.alloc(f32, @as(usize, @intCast(hidden_width)) * model.code);
    for (net.we2, 0..) |row, i| for (row, 0..) |v, j| {
        we2[i * row.len + j] = v;
    };
    var wd1 = try a.alloc(f32, model.code * @as(usize, @intCast(hidden_width)));
    for (net.wd1, 0..) |row, i| for (row, 0..) |v, j| {
        wd1[i * row.len + j] = v;
    };
    var wd2 = try a.alloc(f32, @as(usize, @intCast(hidden_width)) * model.pixels);
    for (net.wd2, 0..) |row, i| for (row, 0..) |v, j| {
        wd2[i * row.len + j] = v;
    };

    var g: Pb = .{ .a = a };
    try g.bytesField(1, try node(a, "MatMul", &.{ "face", "we1" }, &.{"e1"}));
    try g.bytesField(1, try node(a, "Add", &.{ "e1", "be1" }, &.{"e1b"}));
    try g.bytesField(1, try node(a, "LeakyRelu", &.{"e1b"}, &.{"e1a"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "e1a", "we2" }, &.{"e2"}));
    try g.bytesField(1, try node(a, "Add", &.{ "e2", "be2" }, &.{"code"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "code", "wd1" }, &.{"d1"}));
    try g.bytesField(1, try node(a, "Add", &.{ "d1", "bd1" }, &.{"d1b"}));
    try g.bytesField(1, try node(a, "LeakyRelu", &.{"d1b"}, &.{"d1a"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "d1a", "wd2" }, &.{"d2"}));
    try g.bytesField(1, try node(a, "Add", &.{ "d2", "bd2" }, &.{"drawn"}));

    try g.bytesField(5, try initializer(a, "we1", &.{ face_in, hidden_width }, we1));
    try g.bytesField(5, try initializer(a, "be1", &.{hidden_width}, &net.be1));
    try g.bytesField(5, try initializer(a, "we2", &.{ hidden_width, code_width }, we2));
    try g.bytesField(5, try initializer(a, "be2", &.{code_width}, &net.be2));
    try g.bytesField(5, try initializer(a, "wd1", &.{ code_width, hidden_width }, wd1));
    try g.bytesField(5, try initializer(a, "bd1", &.{hidden_width}, &net.bd1));
    try g.bytesField(5, try initializer(a, "wd2", &.{ hidden_width, face_in }, wd2));
    try g.bytesField(5, try initializer(a, "bd2", &.{face_in}, &net.bd2));

    try g.bytesField(11, try valueInfo(a, "face", &.{ 1, face_in }));
    try g.bytesField(12, try valueInfo(a, "drawn", &.{ 1, face_in }));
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
