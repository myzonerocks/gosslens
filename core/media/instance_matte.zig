//! The engine's own instance matte: which pixels belong to the person a
//! composite is keying rather than to whoever stands beside them. The model
//! trained by tools/matte_train, read back from its ONNX and run over a patch
//! of the frame with the body line the engine already measures.

const std = @import("std");

pub const side: usize = 64;
pub const pixels: usize = side * side;
/// What a patch hands in: the light and how near the body line runs. Colour
/// was tried as two more planes and measured worse on the frozen set, 0.1999
/// against 0.4088 on photographs, so it is not carried.
pub const planes: usize = 2;
pub const input: usize = pixels * planes;

/// Under this an answer is noise rather than a reading, so the matte carries
/// nothing there; above it the matte carries the answer itself.
pub const floor: f32 = 0.25;

/// A stack of three-by-three layers whose reach doubles at each step, so a
/// cell is answered from the whole patch around it rather than from one flat
/// list. That is what links an arm back to the body it belongs to.
pub const chan: usize = 16;
pub const taps: usize = 9;
pub const dilations = [_]usize{ 1, 2, 4, 8, 16 };
pub const middles = dilations.len - 1;
pub const w_first: usize = taps * planes * chan;
pub const w_middle: usize = taps * chan * chan;
pub const weight_count: usize = w_first + chan + middles * (w_middle + chan) + chan + 1;

const V = @Vector(chan, f32);

/// The picture's own plane out of straight RGBA, in the published BT.601
/// weights. The body line is the plane after it and belongs to whoever
/// measured it, so it is left alone here.
pub fn fillPicture(rgba: []const u8, out: *[input]f32) void {
    for (0..pixels) |i| {
        const at = i * 4;
        const lit = 0.299 * @as(f32, @floatFromInt(rgba[at])) +
            0.587 * @as(f32, @floatFromInt(rgba[at + 1])) +
            0.114 * @as(f32, @floatFromInt(rgba[at + 2]));
        out[i] = lit / 255.0 - 0.5;
    }
}

/// Where a tap reads from, held at the patch's edge rather than falling off it.
fn tapAt(row: usize, column: usize, ty: isize, tx: isize, dilation: usize) usize {
    const reach: isize = @intCast(dilation);
    const last: isize = @intCast(side - 1);
    const sy = std.math.clamp(@as(isize, @intCast(row)) + ty * reach, 0, last);
    const sx = std.math.clamp(@as(isize, @intCast(column)) + tx * reach, 0, last);
    return @intCast(sy * @as(isize, @intCast(side)) + sx);
}

fn vec(from: []const f32, at: usize) V {
    return from[at..][0..chan].*;
}

fn leaky(x: V) V {
    return @select(f32, x > @as(V, @splat(0)), x, x * @as(V, @splat(0.1)));
}

pub const Net = struct {
    /// The first layer reads the picture and the body line beside it; the
    /// middles read what came before them; the head answers one number a cell.
    first_w: []f32 = &.{},
    first_b: []f32 = &.{},
    middle_w: [middles][]f32 = @splat(&.{}),
    middle_b: [middles][]f32 = @splat(&.{}),
    head_w: []f32 = &.{},
    head_b: []f32 = &.{},
    /// Where a run keeps the layers it has drawn, so a caller needs no room
    /// of its own on a stack that may be small.
    work: [2][]f32 = @splat(&.{}),
    owned: []f32 = &.{},

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        if (self.owned.len > 0) gpa.free(self.owned);
        self.* = .{};
    }

    /// The first layer, the one that reads the planes the engine hands in.
    pub fn readFirst(self: *const Net, in: *const [input]f32, out: []f32) void {
        for (0..side) |row| {
            for (0..side) |column| {
                var acc: V = vec(self.first_b, 0);
                var tap: usize = 0;
                for ([_]isize{ -1, 0, 1 }) |ty| {
                    for ([_]isize{ -1, 0, 1 }) |tx| {
                        const from = tapAt(row, column, ty, tx, dilations[0]);
                        inline for (0..planes) |plane| {
                            acc += @as(V, @splat(in[plane * pixels + from])) *
                                vec(self.first_w, (tap * planes + plane) * chan);
                        }
                        tap += 1;
                    }
                }
                const held: [chan]f32 = leaky(acc);
                @memcpy(out[(row * side + column) * chan ..][0..chan], &held);
            }
        }
    }

    /// One of the layers that reads the layer before it, at its own reach.
    pub fn readMiddle(self: *const Net, which: usize, from: []const f32, out: []f32) void {
        const w = self.middle_w[which];
        for (0..side) |row| {
            for (0..side) |column| {
                var acc: V = vec(self.middle_b[which], 0);
                var tap: usize = 0;
                for ([_]isize{ -1, 0, 1 }) |ty| {
                    for ([_]isize{ -1, 0, 1 }) |tx| {
                        const at = tapAt(row, column, ty, tx, dilations[which + 1]) * chan;
                        for (0..chan) |ci| {
                            acc += @as(V, @splat(from[at + ci])) * vec(w, (tap * chan + ci) * chan);
                        }
                        tap += 1;
                    }
                }
                const held: [chan]f32 = leaky(acc);
                @memcpy(out[(row * side + column) * chan ..][0..chan], &held);
            }
        }
    }

    /// The head: one number for a cell, how much of it is the keyed person's.
    pub fn readHead(self: *const Net, from: []const f32, out: *[pixels]f32) void {
        const weights = vec(self.head_w, 0);
        for (out, 0..) |*o, p| {
            const acc = self.head_b[0] + @reduce(.Add, weights * vec(from, p * chan));
            o.* = 1.0 / (1.0 + @exp(-acc));
        }
    }

    /// How much of each pixel in the patch is the keyed person's, zero to one.
    pub fn matte(self: *Net, in: *const [input]f32, out: *[pixels]f32) void {
        self.readFirst(in, self.work[0]);
        for (0..middles) |which| {
            self.readMiddle(which, self.work[which % 2], self.work[(which + 1) % 2]);
        }
        self.readHead(self.work[middles % 2], out);
    }

    /// Hands the net its weights out of one block, in the order the trainer
    /// writes them and the reader fills them.
    pub fn bind(self: *Net, block: []f32) void {
        var at: usize = 0;
        self.first_w = block[at .. at + w_first];
        at += w_first;
        self.first_b = block[at .. at + chan];
        at += chan;
        for (0..middles) |which| {
            self.middle_w[which] = block[at .. at + w_middle];
            at += w_middle;
            self.middle_b[which] = block[at .. at + chan];
            at += chan;
        }
        self.head_w = block[at .. at + chan];
        at += chan;
        self.head_b = block[at .. at + 1];
        at += 1;
        self.work[0] = block[at .. at + pixels * chan];
        at += pixels * chan;
        self.work[1] = block[at .. at + pixels * chan];
    }
};

/// Where the shoulders and hips of a masked person are, as the centre of mass
/// of two bands of their own alpha at the fractions of their height the drawn
/// corpus uses. This is a training and diagnostic line: at runtime the line
/// comes from the tracker, which never sees an alpha.
pub fn lineFromAlpha(alpha: *const [pixels]f32) struct { head: [2]f32, hip: [2]f32 } {
    var top: usize = side;
    var bottom: usize = 0;
    for (0..side) |row| {
        var any: f32 = 0;
        for (0..side) |column| any = @max(any, alpha[row * side + column]);
        if (any > 0.5) {
            top = @min(top, row);
            bottom = @max(bottom, row);
        }
    }
    if (bottom <= top) return .{ .head = .{ 0.5, 0.3 }, .hip = .{ 0.5, 0.7 } };
    const tall = @as(f32, @floatFromInt(bottom - top));
    const band = struct {
        fn centre(a: *const [pixels]f32, from_row: f32, to_row: f32) [2]f32 {
            var mass: f32 = 0;
            var sx: f32 = 0;
            var sy: f32 = 0;
            for (0..side) |row| {
                const y = @as(f32, @floatFromInt(row));
                if (y < from_row or y > to_row) continue;
                for (0..side) |column| {
                    const w = a[row * side + column];
                    mass += w;
                    sx += w * (@as(f32, @floatFromInt(column)) + 0.5);
                    sy += w * (y + 0.5);
                }
            }
            if (mass <= 0) return .{ 0.5 * @as(f32, @floatFromInt(side)), (from_row + to_row) * 0.5 };
            return .{ sx / mass, sy / mass };
        }
    }.centre;
    const top_f = @as(f32, @floatFromInt(top));
    const shoulder = band(alpha, top_f + tall * 0.10, top_f + tall * 0.26);
    const hip = band(alpha, top_f + tall * 0.52, top_f + tall * 0.68);
    const scale = 1.0 / @as(f32, @floatFromInt(side));
    return .{
        .head = .{ shoulder[0] * scale, shoulder[1] * scale },
        .hip = .{ hip[0] * scale, hip[1] * scale },
    };
}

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
/// Reads the model back out of the ONNX the trainer wrote.
pub fn read(gpa: std.mem.Allocator, bytes: []const u8) ?Net {
    var graph: []const u8 = &.{};
    var walk = Fields{ .bytes = bytes };
    while (walk.next()) |f| {
        if (f.field == 7 and f.wire == 2) graph = f.bytes;
    }
    if (graph.len == 0) return null;
    const block = gpa.alloc(f32, weight_count + 2 * pixels * chan) catch return null;
    @memset(block, 0);
    var net: Net = .{ .owned = block };
    net.bind(block);
    var found: usize = 0;
    var in_graph = Fields{ .bytes = graph };
    while (in_graph.next()) |f| {
        if (f.field != 5 or f.wire != 2) continue;
        if (readTensor(f.bytes, &net)) found += 1;
    }
    if (found < 2 + middles * 2 + 2) {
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
    if (std.mem.eql(u8, name, "w0")) return fillConv(raw, net.first_w, planes);
    if (std.mem.eql(u8, name, "b0")) return fill(raw, net.first_b);
    for (0..middles) |which| {
        var named: [4]u8 = undefined;
        if (std.mem.eql(u8, name, std.fmt.bufPrint(&named, "w{d}", .{which + 1}) catch return false)) {
            return fillConv(raw, net.middle_w[which], chan);
        }
        if (std.mem.eql(u8, name, std.fmt.bufPrint(&named, "b{d}", .{which + 1}) catch return false)) {
            return fill(raw, net.middle_b[which]);
        }
    }
    if (std.mem.eql(u8, name, "hw")) return fill(raw, net.head_w);
    if (std.mem.eql(u8, name, "hb")) return fill(raw, net.head_b);
    return false;
}

/// A layer's weights as the file carries them, which is how the published
/// shape orders a convolution: every output channel's taps together. The net
/// reads them tap by tap instead, so they are laid out as it reads them.
fn fillConv(raw: []const u8, into: []f32, cin: usize) bool {
    if (raw.len != into.len * @sizeOf(f32) or into.len != taps * cin * chan) return false;
    const held = std.mem.bytesAsSlice(f32, raw);
    for (0..chan) |co| {
        for (0..cin) |ci| {
            for (0..taps) |tap| {
                into[(tap * cin + ci) * chan + co] = held[(co * cin + ci) * taps + tap];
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
            const x = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(side));
            const y = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(side));
            const standing = y > 0.2 and y < 0.8;
            const left = standing and x > 0.2 and x < 0.4;
            const right = standing and x > 0.55 and x < 0.75;
            in[row * side + column] = if (left or right) 0.2 else -0.3;
        }
    }
    var near: [pixels]f32 = undefined;
    nearness(.{ 0.3, 0.25 }, .{ 0.3, 0.7 }, &near);
    @memcpy(in[pixels..][0..pixels], &near);
    var out: [pixels]f32 = undefined;
    net.matte(&in, &out);
    var kept_left: f32 = 0;
    var kept_right: f32 = 0;
    for (0..side) |row| {
        for (0..side) |column| {
            const x = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(side));
            const y = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(side));
            if (!(y > 0.2 and y < 0.8)) continue;
            const held = out[row * side + column];
            if (x > 0.2 and x < 0.4) kept_left += held;
            if (x > 0.55 and x < 0.75) kept_right += held;
        }
    }
    try t.expect(kept_left > kept_right);
}
