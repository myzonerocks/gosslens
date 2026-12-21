//! The engine's own instance matte: which pixels belong to the person a
//! composite is keying rather than to whoever stands beside them. The model
//! trained by tools/matte_train, read back from its ONNX and run over a patch
//! of the frame with the body line the engine already measures.

const std = @import("std");

pub const side: usize = 24;
pub const pixels: usize = side * side;
pub const input: usize = pixels * 2;
pub const hidden: usize = 192;

pub const Net = struct {
    w1: []f32 = &.{},
    b1: []f32 = &.{},
    w2: []f32 = &.{},
    b2: []f32 = &.{},
    w3: []f32 = &.{},
    b3: []f32 = &.{},
    owned: []f32 = &.{},

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        if (self.owned.len > 0) gpa.free(self.owned);
        self.* = .{};
    }

    /// How much of each pixel in the patch is the keyed person's, zero to one.
    pub fn matte(self: *const Net, in: *const [input]f32, out: *[pixels]f32) void {
        var h1: [hidden]f32 = undefined;
        for (&h1, 0..) |*v, j| {
            var acc: f32 = self.b1[j];
            for (in, 0..) |x, i| acc += x * self.w1[i * hidden + j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        var h2: [hidden]f32 = undefined;
        for (&h2, 0..) |*v, j| {
            var acc: f32 = self.b2[j];
            for (h1, 0..) |x, i| acc += x * self.w2[i * hidden + j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.b3[j];
            for (h2, 0..) |x, i| acc += x * self.w3[i * pixels + j];
            o.* = 1.0 / (1.0 + @exp(-acc));
        }
    }
};

/// The prior channel the net reads beside the picture: one where a pixel sits
/// on the line the person's body runs along, falling away from it.
pub fn nearness(head: [2]f32, hip: [2]f32, out: *[pixels]f32) void {
    const along = [2]f32{ hip[0] - head[0], hip[1] - head[1] };
    const span = @max(along[0] * along[0] + along[1] * along[1], 1e-6);
    for (0..side) |row| {
        for (0..side) |column| {
            const x = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(side));
            const y = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(side));
            const travel = std.math.clamp(((x - head[0]) * along[0] + (y - head[1]) * along[1]) / span, 0, 1);
            const dx = x - (head[0] + along[0] * travel);
            const dy = y - (head[1] + along[1] * travel);
            out[row * side + column] = @exp(-(dx * dx + dy * dy) * 12.0);
        }
    }
}

/// Reads the model back out of the ONNX the trainer wrote.
pub fn read(gpa: std.mem.Allocator, bytes: []const u8) ?Net {
    var graph: []const u8 = &.{};
    var walk = Fields{ .bytes = bytes };
    while (walk.next()) |f| {
        if (f.field == 7 and f.wire == 2) graph = f.bytes;
    }
    if (graph.len == 0) return null;
    const total = input * hidden + hidden + hidden * hidden + hidden + hidden * pixels + pixels;
    const owned = gpa.alloc(f32, total) catch return null;
    var net: Net = .{ .owned = owned };
    var at: usize = 0;
    net.w1 = owned[at .. at + input * hidden];
    at += input * hidden;
    net.b1 = owned[at .. at + hidden];
    at += hidden;
    net.w2 = owned[at .. at + hidden * hidden];
    at += hidden * hidden;
    net.b2 = owned[at .. at + hidden];
    at += hidden;
    net.w3 = owned[at .. at + hidden * pixels];
    at += hidden * pixels;
    net.b3 = owned[at .. at + pixels];
    var found: usize = 0;
    var in_graph = Fields{ .bytes = graph };
    while (in_graph.next()) |f| {
        if (f.field != 5 or f.wire != 2) continue;
        if (readTensor(f.bytes, &net)) found += 1;
    }
    if (found < 6) {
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
    if (std.mem.eql(u8, name, "w1")) return fill(raw, net.w1);
    if (std.mem.eql(u8, name, "b1")) return fill(raw, net.b1);
    if (std.mem.eql(u8, name, "w2")) return fill(raw, net.w2);
    if (std.mem.eql(u8, name, "b2")) return fill(raw, net.b2);
    if (std.mem.eql(u8, name, "w3")) return fill(raw, net.w3);
    if (std.mem.eql(u8, name, "b3")) return fill(raw, net.b3);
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

test "the instance matte reads back and answers for the person it was told about" {
    const io = test_threaded.io();
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, ".models/instance_matte.onnx", t.allocator, .limited(32 << 20)) catch return error.SkipZigTest;
    defer t.allocator.free(bytes);
    var net = read(t.allocator, bytes) orelse return error.NotANet;
    defer net.deinit(t.allocator);

    // Two people in one patch, one on each side: the matte asked about the
    // left one has to keep more of the left than of the right.
    var in: [input]f32 = @splat(0);
    for (0..side) |row| {
        for (0..side) |column| {
            const left = column > 4 and column < 10 and row > 4 and row < 20;
            const right = column > 14 and column < 20 and row > 4 and row < 20;
            in[row * side + column] = if (left or right) 0.3 else -0.3;
        }
    }
    var near: [pixels]f32 = undefined;
    nearness(.{ 7.0 / 24.0, 5.0 / 24.0 }, .{ 7.0 / 24.0, 19.0 / 24.0 }, &near);
    @memcpy(in[pixels..], &near);
    var out: [pixels]f32 = undefined;
    net.matte(&in, &out);
    var kept_left: f32 = 0;
    var kept_right: f32 = 0;
    for (0..side) |row| {
        for (0..side) |column| {
            const held = out[row * side + column];
            if (column > 4 and column < 10 and row > 4 and row < 20) kept_left += held;
            if (column > 14 and column < 20 and row > 4 and row < 20) kept_right += held;
        }
    }
    try t.expect(kept_left > kept_right);
}
