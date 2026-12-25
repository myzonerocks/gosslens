//! The engine's own voice conversion: the net trained by tools/voice_train
//! read back from its ONNX and run over the spectral envelope, so a speaker
//! can be carried onto another voice rather than merely shifted.

const std = @import("std");

pub const bands: usize = 32;
pub const embedding: usize = 12;
pub const hidden: usize = 64;
pub const voices: usize = 40;

pub const Net = struct {
    voice: [voices][embedding]f32 = @splat(@splat(0)),
    w1: [bands + embedding][hidden]f32 = @splat(@splat(0)),
    b1: [hidden]f32 = @splat(0),
    w2: [hidden][hidden]f32 = @splat(@splat(0)),
    b2: [hidden]f32 = @splat(0),
    w3: [hidden][bands]f32 = @splat(@splat(0)),
    b3: [bands]f32 = @splat(0),

    /// The converted shape of one envelope, said in voice `who`. The net
    /// learned the difference between voices, so what it writes is the shape
    /// it was given plus what that voice does to it.
    pub fn convert(self: *const Net, shape: *const [bands]f32, who: usize, out: *[bands]f32) void {
        const said = @min(who, voices - 1);
        var input: [bands + embedding]f32 = undefined;
        @memcpy(input[0..bands], shape);
        @memcpy(input[bands..], &self.voice[said]);
        var h1: [hidden]f32 = undefined;
        for (&h1, 0..) |*h, j| {
            var acc: f32 = self.b1[j];
            for (input, 0..) |x, i| acc += x * self.w1[i][j];
            h.* = std.math.tanh(acc);
        }
        var h2: [hidden]f32 = undefined;
        for (&h2, 0..) |*h, j| {
            var acc: f32 = self.b2[j];
            for (h1, 0..) |x, i| acc += x * self.w2[i][j];
            h.* = std.math.tanh(acc);
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.b3[j];
            for (h2, 0..) |x, i| acc += x * self.w3[i][j];
            o.* = shape[j] + acc;
        }
    }
};

/// Reads the net back out of the ONNX the trainer wrote: every weight is an
/// initializer named for what it is, so the reader walks the graph's
/// initializers and takes the ones it knows by name.
pub fn read(bytes: []const u8) ?Net {
    var net: Net = .{};
    var graph: []const u8 = &.{};
    var walk = Fields{ .bytes = bytes };
    while (walk.next()) |f| {
        if (f.field == 7 and f.wire == 2) graph = f.bytes;
    }
    if (graph.len == 0) return null;
    var found: usize = 0;
    var in_graph = Fields{ .bytes = graph };
    while (in_graph.next()) |f| {
        if (f.field != 5 or f.wire != 2) continue;
        if (readTensor(f.bytes, &net)) found += 1;
    }
    // Six weight blocks and the voices: a net missing any of them is not one.
    return if (found >= 7) net else null;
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
                // A varint length is a u64; an index is a usize, 32 bits on the web.
                const span: usize = std.math.cast(usize, len) orelse return null;
                if (self.at + span > self.bytes.len) return null;
                const slice = self.bytes[self.at .. self.at + span];
                self.at += span;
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

/// One initializer into the net, by the name the trainer gave it. Anything
/// else in the graph is left where it is.
fn readTensor(bytes: []const u8, net: *Net) bool {
    var name: []const u8 = &.{};
    var raw: []const u8 = &.{};
    var walk = Fields{ .bytes = bytes };
    while (walk.next()) |f| {
        if (f.field == 8 and f.wire == 2) name = f.bytes;
        if (f.field == 9 and f.wire == 2) raw = f.bytes;
    }
    if (name.len == 0 or raw.len < 4) return false;
    if (std.mem.eql(u8, name, "w1")) return fill(raw, std.mem.sliceAsBytes(&net.w1));
    if (std.mem.eql(u8, name, "b1")) return fill(raw, std.mem.sliceAsBytes(&net.b1));
    if (std.mem.eql(u8, name, "w2")) return fill(raw, std.mem.sliceAsBytes(&net.w2));
    if (std.mem.eql(u8, name, "b2")) return fill(raw, std.mem.sliceAsBytes(&net.b2));
    if (std.mem.eql(u8, name, "w3")) return fill(raw, std.mem.sliceAsBytes(&net.w3));
    if (std.mem.eql(u8, name, "b3")) return fill(raw, std.mem.sliceAsBytes(&net.b3));
    if (std.mem.eql(u8, name, "voices")) return fill(raw, std.mem.sliceAsBytes(&net.voice));
    return false;
}

fn fill(raw: []const u8, into: []u8) bool {
    if (raw.len != into.len) return false;
    @memcpy(into, raw);
    return true;
}

const t = std.testing;

var test_threaded: std.Io.Threaded = .init_single_threaded;

test "a net reads back out of the onnx it was written to" {
    const io = test_threaded.io();
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, ".models/voice_convert.onnx", t.allocator, .limited(4 << 20)) catch return error.SkipZigTest;
    defer t.allocator.free(bytes);
    const net = read(bytes) orelse return error.NotANet;
    // A voice has to be something: a net of zeros converts nothing.
    var any: f32 = 0;
    for (net.w3) |row| for (row) |v| {
        any += @abs(v);
    };
    try t.expect(any > 0.1);

    // And the conversion has to move the envelope it is given, differently
    // for different voices, or the voices are one voice under many names.
    var shape: [bands]f32 = undefined;
    for (&shape, 0..) |*s, i| s.* = @sin(@as(f32, @floatFromInt(i)) * 0.4) * 0.8;
    var first: [bands]f32 = undefined;
    var second: [bands]f32 = undefined;
    net.convert(&shape, 0, &first);
    net.convert(&shape, 3, &second);
    var moved: f32 = 0;
    var apart: f32 = 0;
    for (shape, first, second) |s, a, b| {
        moved += @abs(a - s);
        apart += @abs(a - b);
    }
    try t.expect(moved > 0.5);
    try t.expect(apart > 0.1);
}
