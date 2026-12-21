//! The engine's own identity face: the model trained by tools/identity_train,
//! read back from its ONNX. A donor face goes in, the code of who that is
//! comes out, and the face the engine draws comes back from that code.

const std = @import("std");

pub const side: usize = 48;
pub const pixels: usize = side * side;
pub const code: usize = 48;
pub const hidden: usize = 256;

pub const Net = struct {
    we1: []f32 = &.{},
    be1: []f32 = &.{},
    we2: []f32 = &.{},
    be2: []f32 = &.{},
    wd1: []f32 = &.{},
    bd1: []f32 = &.{},
    wd2: []f32 = &.{},
    bd2: []f32 = &.{},
    owned: []f32 = &.{},

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        if (self.owned.len > 0) gpa.free(self.owned);
        self.* = .{};
    }

    /// Who this face is, as the code the model carries a person in.
    pub fn encode(self: *const Net, face: *const [pixels]f32, out: *[code]f32) void {
        var h: [hidden]f32 = undefined;
        for (&h, 0..) |*v, j| {
            var acc: f32 = self.be1[j];
            for (face, 0..) |x, i| acc += x * self.we1[i * hidden + j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.be2[j];
            for (h, 0..) |x, i| acc += x * self.we2[i * code + j];
            o.* = acc;
        }
    }

    /// The face that code draws as.
    pub fn decode(self: *const Net, held: *const [code]f32, out: *[pixels]f32) void {
        var h: [hidden]f32 = undefined;
        for (&h, 0..) |*v, j| {
            var acc: f32 = self.bd1[j];
            for (held, 0..) |x, i| acc += x * self.wd1[i * hidden + j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.bd2[j];
            for (h, 0..) |x, i| acc += x * self.wd2[i * pixels + j];
            o.* = acc;
        }
    }
};

/// Reads the model back out of the ONNX the trainer wrote: every weight is an
/// initializer named for what it is.
pub fn read(gpa: std.mem.Allocator, bytes: []const u8) ?Net {
    var graph: []const u8 = &.{};
    var walk = Fields{ .bytes = bytes };
    while (walk.next()) |f| {
        if (f.field == 7 and f.wire == 2) graph = f.bytes;
    }
    if (graph.len == 0) return null;

    const total = pixels * hidden + hidden + hidden * code + code +
        code * hidden + hidden + hidden * pixels + pixels;
    const owned = gpa.alloc(f32, total) catch return null;
    var net: Net = .{ .owned = owned };
    var at: usize = 0;
    net.we1 = owned[at .. at + pixels * hidden];
    at += pixels * hidden;
    net.be1 = owned[at .. at + hidden];
    at += hidden;
    net.we2 = owned[at .. at + hidden * code];
    at += hidden * code;
    net.be2 = owned[at .. at + code];
    at += code;
    net.wd1 = owned[at .. at + code * hidden];
    at += code * hidden;
    net.bd1 = owned[at .. at + hidden];
    at += hidden;
    net.wd2 = owned[at .. at + hidden * pixels];
    at += hidden * pixels;
    net.bd2 = owned[at .. at + pixels];

    var found: usize = 0;
    var in_graph = Fields{ .bytes = graph };
    while (in_graph.next()) |f| {
        if (f.field != 5 or f.wire != 2) continue;
        if (readTensor(f.bytes, &net)) found += 1;
    }
    if (found < 8) {
        net.deinit(gpa);
        return null;
    }
    return net;
}

const Field = struct { field: u32, wire: u3, bytes: []const u8 = &.{}, value: u64 = 0 };

const Fields = struct {
    bytes: []const u8,
    at: usize = 0,

    fn varint(self: *Fields) ?u64 {
        var shift: u6 = 0;
        var out: u64 = 0;
        while (self.at < self.bytes.len) {
            const byte = self.bytes[self.at];
            self.at += 1;
            out |= @as(u64, byte & 0x7f) << shift;
            if (byte & 0x80 == 0) return out;
            shift +|= 7;
            if (shift > 63) return null;
        }
        return null;
    }

    fn next(self: *Fields) ?Field {
        if (self.at >= self.bytes.len) return null;
        const key = self.varint() orelse return null;
        const field: u32 = @intCast(key >> 3);
        const wire: u3 = @intCast(key & 7);
        switch (wire) {
            0 => return .{ .field = field, .wire = wire, .value = self.varint() orelse return null },
            2 => {
                const len = self.varint() orelse return null;
                if (self.at + len > self.bytes.len) return null;
                const slice = self.bytes[self.at .. self.at + len];
                self.at += len;
                return .{ .field = field, .wire = wire, .bytes = slice };
            },
            5 => {
                if (self.at + 4 > self.bytes.len) return null;
                self.at += 4;
                return .{ .field = field, .wire = wire };
            },
            else => return null,
        }
    }
};

/// One initializer into the net, by the name the trainer gave it.
fn readTensor(bytes: []const u8, net: *Net) bool {
    var name: []const u8 = &.{};
    var raw: []const u8 = &.{};
    var walk = Fields{ .bytes = bytes };
    while (walk.next()) |f| {
        if (f.field == 8 and f.wire == 2) name = f.bytes;
        if (f.field == 9 and f.wire == 2) raw = f.bytes;
    }
    if (name.len == 0 or raw.len < 4) return false;
    if (std.mem.eql(u8, name, "we1")) return fill(raw, net.we1);
    if (std.mem.eql(u8, name, "be1")) return fill(raw, net.be1);
    if (std.mem.eql(u8, name, "we2")) return fill(raw, net.we2);
    if (std.mem.eql(u8, name, "be2")) return fill(raw, net.be2);
    if (std.mem.eql(u8, name, "wd1")) return fill(raw, net.wd1);
    if (std.mem.eql(u8, name, "bd1")) return fill(raw, net.bd1);
    if (std.mem.eql(u8, name, "wd2")) return fill(raw, net.wd2);
    if (std.mem.eql(u8, name, "bd2")) return fill(raw, net.bd2);
    return false;
}

fn fill(raw: []const u8, into: []f32) bool {
    const want = std.mem.sliceAsBytes(into);
    if (raw.len != want.len) return false;
    @memcpy(want, raw);
    return true;
}

const t = std.testing;
var test_threaded: std.Io.Threaded = .init_single_threaded;

test "the identity face reads back and carries a person" {
    const io = test_threaded.io();
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, ".models/identity_face.onnx", t.allocator, .limited(32 << 20)) catch return error.SkipZigTest;
    defer t.allocator.free(bytes);
    var net = read(t.allocator, bytes) orelse return error.NotANet;
    defer net.deinit(t.allocator);

    // Two faces that are not the same face: the codes have to differ, and
    // each has to draw back nearer to itself than to the other.
    var first: [pixels]f32 = undefined;
    var second: [pixels]f32 = undefined;
    for (0..side) |row| {
        for (0..side) |column| {
            const at = row * side + column;
            const x = @as(f32, @floatFromInt(column)) / side;
            const y = @as(f32, @floatFromInt(row)) / side;
            first[at] = @sin(x * 7) * 0.2 + @cos(y * 5) * 0.2;
            second[at] = @cos(x * 3) * 0.25 - @sin(y * 9) * 0.15;
        }
    }
    var mine: [code]f32 = undefined;
    var theirs: [code]f32 = undefined;
    net.encode(&first, &mine);
    net.encode(&second, &theirs);
    var apart: f32 = 0;
    for (mine, theirs) |a, b| apart += (a - b) * (a - b);
    try t.expect(apart > 0.01);

    var drawn: [pixels]f32 = undefined;
    net.decode(&mine, &drawn);
    var again: [code]f32 = undefined;
    net.encode(&drawn, &again);
    var to_self: f32 = 0;
    var to_other: f32 = 0;
    for (again, mine, theirs) |d, m, o| {
        to_self += (d - m) * (d - m);
        to_other += (d - o) * (d - o);
    }
    try t.expect(to_self < to_other);
}
