//! The engine's own identity face, trained by tools/identity_train and read
//! back from its ONNX: a donor goes in, the code of who that is comes out, and
//! the face the engine draws comes back from that code, in colour and through
//! layers that halve and double a picture rather than one flat list.

const std = @import("std");
pub const conv = @import("conv");

pub const side: usize = 128;
pub const channels: usize = 3;
pub const pixels: usize = side * side * channels;
pub const code: usize = 96;

/// The ladder the picture is read down and drawn back up: the cells a step
/// holds and the channels it carries.
pub const steps = [_]usize{ 128, 64, 32, 16, 8 };
pub const widths = [_]usize{ 3, 20, 28, 40, 56 };
pub const narrow: usize = steps[steps.len - 1];
pub const deep: usize = widths[widths.len - 1];
pub const flat: usize = narrow * narrow * deep;

const Down0 = conv.Layer(steps[0], widths[0], widths[1]);
const Down1 = conv.Layer(steps[1], widths[1], widths[2]);
const Down2 = conv.Layer(steps[2], widths[2], widths[3]);
const Down3 = conv.Layer(steps[3], widths[3], widths[4]);
const Up0 = conv.Layer(steps[4], widths[4], widths[3]);
const Up1 = conv.Layer(steps[3], widths[3], widths[2]);
const Up2 = conv.Layer(steps[2], widths[2], widths[1]);
const Up3 = conv.Layer(steps[1], widths[1], widths[0]);

/// Every weight the model holds, in the order the trainer writes them and the
/// reader fills them.
pub const weight_count: usize = Down0.weight_count + Down1.weight_count + Down2.weight_count + Down3.weight_count +
    flat * code + code + code * flat + flat +
    Up0.weight_count + Up1.weight_count + Up2.weight_count + Up3.weight_count;

/// The room a run needs for the pictures it draws on the way through.
pub const work_count: usize = steps[1] * steps[1] * widths[1] + steps[2] * steps[2] * widths[2] +
    steps[3] * steps[3] * widths[3] + flat + flat +
    steps[3] * steps[3] * widths[3] + steps[2] * steps[2] * widths[2] + steps[1] * steps[1] * widths[1] + pixels;

pub const Net = struct {
    down_w: [4][]f32 = @splat(&.{}),
    down_b: [4][]f32 = @splat(&.{}),
    narrow_w: []f32 = &.{},
    narrow_b: []f32 = &.{},
    wide_w: []f32 = &.{},
    wide_b: []f32 = &.{},
    up_w: [4][]f32 = @splat(&.{}),
    up_b: [4][]f32 = @splat(&.{}),
    /// Where a run keeps each picture it draws on the way through.
    drawn: [9][]f32 = @splat(&.{}),
    owned: []f32 = &.{},

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        if (self.owned.len > 0) gpa.free(self.owned);
        self.* = .{};
    }

    /// Hands the net its weights and its working room out of one block.
    pub fn bind(self: *Net, block: []f32) void {
        var at: usize = 0;
        const sizes = [_]usize{ Down0.weight_count, Down1.weight_count, Down2.weight_count, Down3.weight_count };
        const outs = [_]usize{ widths[1], widths[2], widths[3], widths[4] };
        for (0..4) |step| {
            self.down_w[step] = block[at .. at + sizes[step] - outs[step]];
            at += sizes[step] - outs[step];
            self.down_b[step] = block[at .. at + outs[step]];
            at += outs[step];
        }
        self.narrow_w = block[at .. at + flat * code];
        at += flat * code;
        self.narrow_b = block[at .. at + code];
        at += code;
        self.wide_w = block[at .. at + code * flat];
        at += code * flat;
        self.wide_b = block[at .. at + flat];
        at += flat;
        const up_sizes = [_]usize{ Up0.weight_count, Up1.weight_count, Up2.weight_count, Up3.weight_count };
        const up_outs = [_]usize{ widths[3], widths[2], widths[1], widths[0] };
        for (0..4) |step| {
            self.up_w[step] = block[at .. at + up_sizes[step] - up_outs[step]];
            at += up_sizes[step] - up_outs[step];
            self.up_b[step] = block[at .. at + up_outs[step]];
            at += up_outs[step];
        }
        const room = [_]usize{
            steps[1] * steps[1] * widths[1], steps[2] * steps[2] * widths[2], steps[3] * steps[3] * widths[3],
            flat,                            code,                            flat,
            steps[3] * steps[3] * widths[3], steps[2] * steps[2] * widths[2], steps[1] * steps[1] * widths[1],
        };
        for (&self.drawn, room) |*held, wanted| {
            held.* = block[at .. at + wanted];
            at += wanted;
        }
    }

    /// Who this face is, as the code the model carries a person in.
    pub fn encode(self: *Net, face: *const [pixels]f32, out: *[code]f32) void {
        Down0.half(self.down_w[0], self.down_b[0], face, self.drawn[0]);
        Down1.half(self.down_w[1], self.down_b[1], self.drawn[0], self.drawn[1]);
        Down2.half(self.down_w[2], self.down_b[2], self.drawn[1], self.drawn[2]);
        Down3.half(self.down_w[3], self.down_b[3], self.drawn[2], self.drawn[3]);
        for (out, 0..) |*o, j| {
            var acc: f32 = self.narrow_b[j];
            for (self.drawn[3], 0..) |x, i| acc += x * self.narrow_w[i * code + j];
            o.* = acc;
        }
        @memcpy(self.drawn[4], out);
    }

    /// The face that code draws as.
    pub fn decode(self: *Net, held: *const [code]f32, out: *[pixels]f32) void {
        for (self.drawn[5], 0..) |*v, j| {
            var acc: f32 = self.wide_b[j];
            for (held, 0..) |x, i| acc += x * self.wide_w[i * flat + j];
            v.* = conv.leaky(acc);
        }
        Up0.double(self.up_w[0], self.up_b[0], self.drawn[5], self.drawn[6], true);
        Up1.double(self.up_w[1], self.up_b[1], self.drawn[6], self.drawn[7], true);
        Up2.double(self.up_w[2], self.up_b[2], self.drawn[7], self.drawn[8], true);
        Up3.double(self.up_w[3], self.up_b[3], self.drawn[8], out, false);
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

    const block = gpa.alloc(f32, weight_count + work_count) catch return null;
    @memset(block, 0);
    var net: Net = .{ .owned = block };
    net.bind(block);

    var found: usize = 0;
    var in_graph = Fields{ .bytes = graph };
    while (in_graph.next()) |f| {
        if (f.field != 5 or f.wire != 2) continue;
        if (readTensor(f.bytes, &net)) found += 1;
    }
    if (found < 20) {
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
    const reading = [_]usize{ widths[0], widths[1], widths[2], widths[3] };
    const drawing = [_]usize{ widths[4], widths[3], widths[2], widths[1] };
    for (0..4) |step| {
        var named: [8]u8 = undefined;
        if (std.mem.eql(u8, name, std.fmt.bufPrint(&named, "dw{d}", .{step}) catch return false)) {
            return fillConv(raw, net.down_w[step], reading[step]);
        }
        if (std.mem.eql(u8, name, std.fmt.bufPrint(&named, "db{d}", .{step}) catch return false)) {
            return fill(raw, net.down_b[step]);
        }
        if (std.mem.eql(u8, name, std.fmt.bufPrint(&named, "uw{d}", .{step}) catch return false)) {
            return fillConv(raw, net.up_w[step], drawing[step]);
        }
        if (std.mem.eql(u8, name, std.fmt.bufPrint(&named, "ub{d}", .{step}) catch return false)) {
            return fill(raw, net.up_b[step]);
        }
    }
    if (std.mem.eql(u8, name, "nw")) return fill(raw, net.narrow_w);
    if (std.mem.eql(u8, name, "nb")) return fill(raw, net.narrow_b);
    if (std.mem.eql(u8, name, "ww")) return fill(raw, net.wide_w);
    if (std.mem.eql(u8, name, "wb")) return fill(raw, net.wide_b);
    return false;
}

/// A layer's weights as the file carries them, which is how the published
/// shape orders a convolution: every output channel's taps together. The net
/// reads them tap by tap instead.
fn fillConv(raw: []const u8, into: []f32, cin: usize) bool {
    if (raw.len != into.len * @sizeOf(f32)) return false;
    const cout = into.len / (9 * cin);
    const held = std.mem.bytesAsSlice(f32, raw);
    for (0..cout) |co| {
        for (0..cin) |ci| {
            for (0..9) |tap| {
                into[(tap * cin + ci) * cout + co] = held[(co * cin + ci) * 9 + tap];
            }
        }
    }
    return true;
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
            const x = @as(f32, @floatFromInt(column)) / side;
            const y = @as(f32, @floatFromInt(row)) / side;
            for (0..channels) |channel| {
                const at = (row * side + column) * channels + channel;
                const tint = @as(f32, @floatFromInt(channel)) * 0.05;
                first[at] = @sin(x * 7) * 0.2 + @cos(y * 5) * 0.2 + tint;
                second[at] = @cos(x * 3) * 0.25 - @sin(y * 9) * 0.15 - tint;
            }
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
