//! The engine's own identity face: a face is read into a small code of what
//! that person looks like, and drawn back out of it. The shape the model has
//! and the way it is read live in the engine beside the reader; what is here
//! is how it is taught.

const std = @import("std");
const engine = @import("identity_face");
const conv = engine.conv;

pub const side = engine.side;
pub const channels = engine.channels;
pub const pixels = engine.pixels;
pub const code = engine.code;
pub const flat = engine.flat;
pub const weight_count = engine.weight_count;

const steps = [_]usize{ 96, 48, 24, 12, 6 };
const widths = [_]usize{ 3, 16, 24, 32, 48 };

const Down0 = conv.Layer(steps[0], widths[0], widths[1]);
const Down1 = conv.Layer(steps[1], widths[1], widths[2]);
const Down2 = conv.Layer(steps[2], widths[2], widths[3]);
const Down3 = conv.Layer(steps[3], widths[3], widths[4]);
const Up0 = conv.Layer(steps[4], widths[4], widths[3]);
const Up1 = conv.Layer(steps[3], widths[3], widths[2]);
const Up2 = conv.Layer(steps[2], widths[2], widths[1]);
const Up3 = conv.Layer(steps[1], widths[1], widths[0]);

/// The net as the trainer holds it: the engine's own, with a second copy of
/// every weight to gather a batch's gradients in and room for the slopes each
/// layer hands the one before it.
pub const Net = struct {
    net: engine.Net = .{},
    slopes: engine.Net = .{},
    block: []f32 = &.{},
    slope_block: []f32 = &.{},
    back: [9][]f32 = @splat(&.{}),
    drawn: [pixels]f32 = @splat(0),

    pub fn init(gpa: std.mem.Allocator) !Net {
        var self: Net = .{};
        self.block = try gpa.alloc(f32, weight_count + engine.work_count);
        @memset(self.block, 0);
        self.net.bind(self.block);
        self.slope_block = try gpa.alloc(f32, weight_count + engine.work_count);
        @memset(self.slope_block, 0);
        self.slopes.bind(self.slope_block);
        const room = [_]usize{
            steps[1] * steps[1] * widths[1], steps[2] * steps[2] * widths[2], steps[3] * steps[3] * widths[3],
            flat,                            code,                            flat,
            steps[3] * steps[3] * widths[3], steps[2] * steps[2] * widths[2], steps[1] * steps[1] * widths[1],
        };
        for (&self.back, room) |*held, wanted| held.* = try gpa.alloc(f32, wanted);
        return self;
    }

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        for (self.back) |held| gpa.free(held);
        gpa.free(self.block);
        gpa.free(self.slope_block);
        self.* = .{};
    }

    pub fn seed(self: *Net, rand: std.Random) void {
        const reading = [_]usize{ widths[0], widths[1], widths[2], widths[3] };
        const drawing = [_]usize{ widths[4], widths[3], widths[2], widths[1] };
        for (self.net.down_w, reading) |w, fan| spread(w, rand, 9 * fan);
        for (self.net.up_w, drawing) |w, fan| spread(w, rand, 9 * fan);
        spread(self.net.narrow_w, rand, flat);
        spread(self.net.wide_w, rand, code);
    }

    fn spread(w: []f32, rand: std.Random, fan_in: usize) void {
        const reach = @sqrt(2.0 / @as(f32, @floatFromInt(@max(fan_in, 1))));
        for (w) |*x| x.* = rand.floatNorm(f32) * reach;
    }

    pub fn encode(self: *Net, face: *const [pixels]f32, out: *[code]f32) void {
        self.net.encode(face, out);
    }

    pub fn decode(self: *Net, held: *const [code]f32, out: *[pixels]f32) void {
        self.net.decode(held, out);
    }

    pub fn takeWeights(self: *Net, from: *const Net) void {
        @memcpy(self.block[0..weight_count], from.block[0..weight_count]);
    }

    pub fn takeSlopes(self: *Net, from: *const Net) void {
        for (self.slope_block[0..weight_count], from.slope_block[0..weight_count]) |*into, held| into.* += held;
    }
};

pub fn forget(self: *Net) void {
    @memset(self.slope_block[0..weight_count], 0);
}

/// Moves the weights by what the batch gathered, with the step held to a
/// length: a face drawn badly early on can gather a slope steep enough to
/// throw every weight past where any face is, and a held step cannot.
pub fn apply(self: *Net, rate: f32) void {
    var length: f32 = 0;
    for (self.slope_block[0..weight_count]) |gathered| length += gathered * gathered;
    length = @sqrt(length);
    if (!std.math.isFinite(length)) return;
    const held = if (length > 1.0) rate / length else rate;
    for (self.block[0..weight_count], self.slope_block[0..weight_count]) |*weight, gathered| {
        weight.* -= held * gathered;
    }
}

/// One face's gradients, gathered into what the batch holds: the face is read
/// into its code, drawn back out of it, and the distance between what was
/// drawn and what was read is what moves every weight.
pub fn gather(self: *Net, face: *const [pixels]f32) f32 {
    var held: [code]f32 = undefined;
    self.net.encode(face, &held);
    self.net.decode(&held, &self.drawn);

    var loss: f32 = 0;
    var d_out: [pixels]f32 = undefined;
    const scale = 2.0 / @as(f32, @floatFromInt(pixels));
    for (self.drawn, face.*, 0..) |drew, want, i| {
        const diff = drew - want;
        loss += diff * diff;
        d_out[i] = diff * scale;
    }

    // Back up the drawing, layer by layer.
    Up3.doubleBack(self.net.up_w[3], self.slopes.up_w[3], self.slopes.up_b[3], self.net.drawn[8], &self.drawn, &d_out, self.back[8], false, true);
    Up2.doubleBack(self.net.up_w[2], self.slopes.up_w[2], self.slopes.up_b[2], self.net.drawn[7], self.net.drawn[8], self.back[8], self.back[7], true, true);
    Up1.doubleBack(self.net.up_w[1], self.slopes.up_w[1], self.slopes.up_b[1], self.net.drawn[6], self.net.drawn[7], self.back[7], self.back[6], true, true);
    Up0.doubleBack(self.net.up_w[0], self.slopes.up_w[0], self.slopes.up_b[0], self.net.drawn[5], self.net.drawn[6], self.back[6], self.back[5], true, true);

    // Through the layer that makes a picture out of the code, and the one
    // that made the code out of a picture.
    @memset(self.back[4], 0);
    for (self.net.drawn[5], 0..) |drew, j| {
        const d = self.back[5][j] * conv.slope(drew);
        self.slopes.wide_b[j] += d;
        for (0..code) |i| {
            self.back[4][i] += self.net.wide_w[i * flat + j] * d;
            self.slopes.wide_w[i * flat + j] += self.net.drawn[4][i] * d;
        }
    }
    @memset(self.back[3], 0);
    for (0..code) |j| {
        const d = self.back[4][j];
        self.slopes.narrow_b[j] += d;
        for (self.net.drawn[3], 0..) |x, i| {
            self.back[3][i] += self.net.narrow_w[i * code + j] * d;
            self.slopes.narrow_w[i * code + j] += x * d;
        }
    }

    backEncoder(self, face);
    return loss / @as(f32, @floatFromInt(pixels));
}

/// The reading on the way back, from the slope on the code down to the
/// picture it was read from.
fn backEncoder(self: *Net, face: *const [pixels]f32) void {
    @memset(self.back[3], 0);
    for (0..code) |j| {
        const d = self.back[4][j];
        self.slopes.narrow_b[j] += d;
        for (self.net.drawn[3], 0..) |x, i| {
            self.back[3][i] += self.net.narrow_w[i * code + j] * d;
            self.slopes.narrow_w[i * code + j] += x * d;
        }
    }
    Down3.halfBack(self.net.down_w[3], self.slopes.down_w[3], self.slopes.down_b[3], self.net.drawn[2], self.net.drawn[3], self.back[3], self.back[2], true);
    Down2.halfBack(self.net.down_w[2], self.slopes.down_w[2], self.slopes.down_b[2], self.net.drawn[1], self.net.drawn[2], self.back[2], self.back[1], true);
    Down1.halfBack(self.net.down_w[1], self.slopes.down_w[1], self.slopes.down_b[1], self.net.drawn[0], self.net.drawn[1], self.back[1], self.back[0], true);
    Down0.halfBack(self.net.down_w[0], self.slopes.down_w[0], self.slopes.down_b[0], face, self.net.drawn[0], self.back[0], &.{}, false);
}

/// How far apart two people's codes are asked to sit. A code that only has to
/// draw a face back can carry the picture rather than the person; this is
/// what makes it carry the person.
pub const apart: f32 = 3.0;

/// One pair of faces, gathered as the distance between who they are: if their
/// codes sit closer together than they are asked to, both are pushed away
/// from each other.
pub fn gatherApart(self: *Net, face: *const [pixels]f32, against: *const [code]f32) f32 {
    var held: [code]f32 = undefined;
    self.net.encode(face, &held);
    var span: f32 = 0;
    for (held, against.*) |a, b| span += (a - b) * (a - b);
    span = @sqrt(span);
    if (span >= apart) return 0;
    // Away from the other code, by how far short of the distance they are.
    const short = apart - span;
    const scale = 2.0 * short / @max(span, 1e-4) / @as(f32, @floatFromInt(code));
    for (0..code) |j| self.back[4][j] = -scale * (held[j] - against[j]);
    backEncoder(self, face);
    return short * short;
}

/// One step for one face, for a caller that is not gathering a batch.
pub fn learn(self: *Net, face: *const [pixels]f32, rate: f32) f32 {
    forget(self);
    const loss = gather(self, face);
    apply(self, rate);
    return loss;
}
