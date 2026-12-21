//! The engine's own instance matte: which pixels belong to the person a
//! composite is keying, rather than to whoever is standing beside them. The
//! net reads a patch of the frame and where the person it is asked about
//! stands, and says how much of that patch is theirs.

const std = @import("std");

/// The patch the net reads, in its own small square.
pub const side: usize = 32;
pub const pixels: usize = side * side;
/// What the net is told besides the pixels: a second channel holding how near
/// each pixel is to the person's own body line, which is what the engine
/// already measures at keying time and what tells one person from another.
pub const told: usize = pixels;
pub const input: usize = pixels + told;

/// The prior channel: one where a pixel sits on the line the person's body
/// runs along, falling away from it across the patch.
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
const hidden: usize = 320;

pub const Net = struct {
    w1: [input][hidden]f32 = undefined,
    b1: [hidden]f32 = @splat(0),
    w2: [hidden][hidden]f32 = undefined,
    b2: [hidden]f32 = @splat(0),
    w3: [hidden][pixels]f32 = undefined,
    b3: [pixels]f32 = @splat(0),

    pub fn seed(self: *Net, rand: std.Random) void {
        for (&self.w1) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.05;
        };
        for (&self.w2) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.1;
        };
        for (&self.w3) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.08;
        };
    }

    /// How much of each pixel belongs to the person the net was told about,
    /// zero to one.
    pub fn matte(self: *const Net, in: *const [input]f32, h1: *[hidden]f32, h2: *[hidden]f32, out: *[pixels]f32) void {
        for (h1, 0..) |*v, j| {
            var acc: f32 = self.b1[j];
            for (in, 0..) |x, i| acc += x * self.w1[i][j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        for (h2, 0..) |*v, j| {
            var acc: f32 = self.b2[j];
            for (h1.*, 0..) |x, i| acc += x * self.w2[i][j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.b3[j];
            for (h2.*, 0..) |x, i| acc += x * self.w3[i][j];
            o.* = 1.0 / (1.0 + @exp(-acc));
        }
    }
};

/// One step down the gradient for one patch, against the matte the picture
/// came with. The loss is the plain squared error on the alpha.
pub fn learn(net: *Net, in: *const [input]f32, want: *const [pixels]f32, rate: f32) f32 {
    var h1: [hidden]f32 = undefined;
    var h2: [hidden]f32 = undefined;
    var out: [pixels]f32 = undefined;
    net.matte(in, &h1, &h2, &out);

    var d_out: [pixels]f32 = undefined;
    var loss: f32 = 0;
    const scale = 2.0 / @as(f32, @floatFromInt(pixels));
    for (out, 0..) |o, i| {
        const diff = o - want[i];
        loss += diff * diff;
        // Through the sigmoid on the way back.
        d_out[i] = diff * scale * o * (1 - o);
    }

    var d_h2: [hidden]f32 = @splat(0);
    for (0..hidden) |i| {
        var acc: f32 = 0;
        const h = h2[i];
        for (0..pixels) |j| {
            acc += d_out[j] * net.w3[i][j];
            net.w3[i][j] -= rate * d_out[j] * h;
        }
        d_h2[i] = acc * (if (h > 0) @as(f32, 1) else 0.1);
    }
    for (0..pixels) |j| net.b3[j] -= rate * d_out[j];

    var d_h1: [hidden]f32 = @splat(0);
    for (0..hidden) |i| {
        var acc: f32 = 0;
        const h = h1[i];
        for (0..hidden) |j| {
            acc += d_h2[j] * net.w2[i][j];
            net.w2[i][j] -= rate * d_h2[j] * h;
        }
        d_h1[i] = acc * (if (h > 0) @as(f32, 1) else 0.1);
    }
    for (0..hidden) |j| net.b2[j] -= rate * d_h2[j];

    for (0..input) |i| {
        const x = in[i];
        if (x == 0) continue;
        for (0..hidden) |j| net.w1[i][j] -= rate * d_h1[j] * x;
    }
    for (0..hidden) |j| net.b1[j] -= rate * d_h1[j];
    return loss / @as(f32, @floatFromInt(pixels));
}
