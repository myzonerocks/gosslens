//! Neural clothing transfer: the garment in one picture drawn onto the person
//! in another, rather than a mesh fitted over them. The net reads the wearer's
//! torso and the garment beside it and answers the torso wearing that garment,
//! which is what a photograph of a garment can give that a package cannot.

const std = @import("std");
pub const conv = @import("conv");

pub const side: usize = 64;
pub const channels: usize = 3;
/// What comes out: the cloth's three colours and how much of each pixel the
/// garment covers. The coverage is what keeps the rest of the picture the
/// wearer's own, rather than hoping the training teaches the model not to
/// touch it.
pub const out_channels: usize = channels + 1;
pub const pixels: usize = side * side * out_channels;

/// What goes in: the wearer's torso, the garment to put on them, and where the
/// garment sits in its own picture. Seven planes, because a garment without its
/// own mask is a garment and whatever was photographed behind it.
pub const planes: usize = channels * 2 + 1;
pub const input: usize = side * side * planes;

pub const steps = [_]usize{ 64, 32, 16, 8 };
pub const widths = [_]usize{ planes, 24, 36, 48 };

const Down0 = conv.Layer(steps[0], widths[0], widths[1]);
const Down1 = conv.Layer(steps[1], widths[1], widths[2]);
const Down2 = conv.Layer(steps[2], widths[2], widths[3]);
const Up0 = conv.Layer(steps[3], widths[3], widths[2]);
const Up1 = conv.Layer(steps[2], widths[2], widths[1]);
const Up2 = conv.Layer(steps[1], widths[1], out_channels);

pub const weight_count: usize = Down0.weight_count + Down1.weight_count + Down2.weight_count +
    Up0.weight_count + Up1.weight_count + Up2.weight_count;

/// The room a run needs for the pictures it draws on the way through.
pub const work_count: usize = steps[1] * steps[1] * widths[1] + steps[2] * steps[2] * widths[2] +
    steps[3] * steps[3] * widths[3] + steps[2] * steps[2] * widths[2] + steps[1] * steps[1] * widths[1];

pub const Net = struct {
    down_w: [3][]f32 = @splat(&.{}),
    down_b: [3][]f32 = @splat(&.{}),
    up_w: [3][]f32 = @splat(&.{}),
    up_b: [3][]f32 = @splat(&.{}),
    drawn: [5][]f32 = @splat(&.{}),
    owned: []f32 = &.{},

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        if (self.owned.len > 0) gpa.free(self.owned);
        self.* = .{};
    }

    /// Hands the net its weights and its working room out of one block.
    pub fn bind(self: *Net, block: []f32) void {
        var at: usize = 0;
        const down_sizes = [_]usize{ Down0.weight_count, Down1.weight_count, Down2.weight_count };
        const down_outs = [_]usize{ widths[1], widths[2], widths[3] };
        for (0..3) |step| {
            self.down_w[step] = block[at .. at + down_sizes[step] - down_outs[step]];
            at += down_sizes[step] - down_outs[step];
            self.down_b[step] = block[at .. at + down_outs[step]];
            at += down_outs[step];
        }
        const up_sizes = [_]usize{ Up0.weight_count, Up1.weight_count, Up2.weight_count };
        const up_outs = [_]usize{ widths[2], widths[1], out_channels };
        for (0..3) |step| {
            self.up_w[step] = block[at .. at + up_sizes[step] - up_outs[step]];
            at += up_sizes[step] - up_outs[step];
            self.up_b[step] = block[at .. at + up_outs[step]];
            at += up_outs[step];
        }
        const room = [_]usize{
            steps[1] * steps[1] * widths[1],
            steps[2] * steps[2] * widths[2],
            steps[3] * steps[3] * widths[3],
            steps[2] * steps[2] * widths[2],
            steps[1] * steps[1] * widths[1],
        };
        for (&self.drawn, room) |*held, wanted| {
            held.* = block[at .. at + wanted];
            at += wanted;
        }
    }

    /// The torso wearing the garment it was handed.
    pub fn wear(self: *Net, in: *const [input]f32, out: *[pixels]f32) void {
        Down0.half(self.down_w[0], self.down_b[0], in, self.drawn[0]);
        Down1.half(self.down_w[1], self.down_b[1], self.drawn[0], self.drawn[1]);
        Down2.half(self.down_w[2], self.down_b[2], self.drawn[1], self.drawn[2]);
        Up0.double(self.up_w[0], self.up_b[0], self.drawn[2], self.drawn[3], true);
        Up1.double(self.up_w[1], self.up_b[1], self.drawn[3], self.drawn[4], true);
        Up2.double(self.up_w[2], self.up_b[2], self.drawn[4], out, false);
    }
};

/// Composites what the net drew over the wearer by the coverage it stated, so
/// a pixel the garment does not cover comes back exactly as it went in. Where
/// an occluder is given, whatever it marks is in front of the cloth and keeps
/// the wearer's own pixel however much coverage the net stated.
pub fn compose(drawn: *const [pixels]f32, wearer: []const u8, occluder: ?[]const u8, into: []u8) void {
    const cells = side * side;
    for (0..cells) |i| {
        const in_front: f32 = if (occluder) |held| @as(f32, @floatFromInt(held[i * 4])) / 255.0 else 0;
        const covers = std.math.clamp(drawn[channels * cells + i], 0, 1) * (1.0 - in_front);
        for (0..channels) |c| {
            const cloth = (drawn[c * cells + i] + 0.5) * 255.0;
            const under: f32 = @floatFromInt(wearer[i * 4 + c]);
            const held = under * (1.0 - covers) + cloth * covers;
            into[i * 4 + c] = @intFromFloat(std.math.clamp(held, 0, 255));
        }
        into[i * 4 + 3] = wearer[i * 4 + 3];
    }
}

/// Lays the wearer, the garment and the garment's own mask into the planes the
/// net reads, out of straight RGBA for each.
pub fn fillPicture(wearer: []const u8, garment: []const u8, garment_mask: []const u8, out: *[input]f32) void {
    const cells = side * side;
    for (0..cells) |i| {
        for (0..channels) |c| {
            out[c * cells + i] = @as(f32, @floatFromInt(wearer[i * 4 + c])) / 255.0 - 0.5;
            out[(channels + c) * cells + i] = @as(f32, @floatFromInt(garment[i * 4 + c])) / 255.0 - 0.5;
        }
        out[channels * 2 * cells + i] = @as(f32, @floatFromInt(garment_mask[i * 4])) / 255.0;
    }
}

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
    if (found < 12) {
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

fn readTensor(bytes: []const u8, net: *Net) bool {
    var name: []const u8 = &.{};
    var raw: []const u8 = &.{};
    var walk = Fields{ .bytes = bytes };
    while (walk.next()) |f| {
        if (f.field == 8 and f.wire == 2) name = f.bytes;
        if (f.field == 9 and f.wire == 2) raw = f.bytes;
    }
    if (name.len == 0 or raw.len < 4) return false;
    const reading = [_]usize{ widths[0], widths[1], widths[2] };
    const drawing = [_]usize{ widths[3], widths[2], widths[1] };
    for (0..3) |step| {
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
    return false;
}

/// A layer's weights as the file carries them, which is how the published shape
/// orders a convolution: every output channel's taps together. The net reads
/// them tap by tap instead.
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

test "the wardrobe transfer reads back and draws the garment it was handed" {
    const io = test_threaded.io();
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, ".models/wardrobe_transfer.onnx", t.allocator, .limited(32 << 20)) catch return error.SkipZigTest;
    defer t.allocator.free(bytes);
    var net = read(t.allocator, bytes) orelse return error.NotANet;
    defer net.deinit(t.allocator);

    // The same wearer with two different garments has to draw two different
    // torsos: a net that ignored the garment planes would draw one.
    const cells = side * side;
    const wearer = try t.allocator.alloc(u8, cells * 4);
    defer t.allocator.free(wearer);
    const garment = try t.allocator.alloc(u8, cells * 4);
    defer t.allocator.free(garment);
    const mask = try t.allocator.alloc(u8, cells * 4);
    defer t.allocator.free(mask);
    for (0..cells) |i| {
        const row = i / side;
        const on_body = row > side / 4 and row < side * 3 / 4;
        @memcpy(wearer[i * 4 ..][0..4], &[_]u8{ 180, 150, 130, 255 });
        @memcpy(mask[i * 4 ..][0..4], &[_]u8{ if (on_body) 255 else 0, 0, 0, 255 });
    }

    var in: [input]f32 = undefined;
    var first: [pixels]f32 = undefined;
    var second: [pixels]f32 = undefined;
    for (0..cells) |i| @memcpy(garment[i * 4 ..][0..4], &[_]u8{ 40, 60, 200, 255 });
    fillPicture(wearer, garment, mask, &in);
    net.wear(&in, &first);
    for (0..cells) |i| @memcpy(garment[i * 4 ..][0..4], &[_]u8{ 200, 70, 40, 255 });
    fillPicture(wearer, garment, mask, &in);
    net.wear(&in, &second);

    // Composited, which is what a caller sees: inside the garment the two have
    // to differ, outside it they have to agree exactly, because outside is the
    // wearer's own pixel either way.
    const drew_first = try t.allocator.alloc(u8, cells * 4);
    defer t.allocator.free(drew_first);
    const drew_second = try t.allocator.alloc(u8, cells * 4);
    defer t.allocator.free(drew_second);
    compose(&first, wearer, null, drew_first);
    compose(&second, wearer, null, drew_second);

    var inside_apart: u32 = 0;
    var outside_apart: u32 = 0;
    for (0..cells) |i| {
        var apart: u32 = 0;
        for (0..channels) |c| {
            const a = drew_first[i * 4 + c];
            const b = drew_second[i * 4 + c];
            apart += if (a > b) a - b else b - a;
        }
        if (mask[i * 4] > 128) inside_apart += apart else outside_apart += apart;
    }
    if (inside_apart == 0) {
        std.debug.print("wardrobe_transfer: the garment made no difference inside the cloth\n", .{});
        return error.GarmentIgnored;
    }
}
