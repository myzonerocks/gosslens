//! The engine's own identity face: a face is read into a small code of what
//! that person looks like, and drawn back out of it. The code is the identity
//! a swap carries, and the drawing is what the engine puts on the frame.

const std = @import("std");

/// The face the model reads and writes, in its own small square.
pub const side: usize = 48;
pub const pixels: usize = side * side;
/// How much of a person the code holds. Small enough to train here, large
/// enough that two people do not share one.
pub const code: usize = 48;
const hidden: usize = 256;

pub const Net = struct {
    /// Down: the face into its code.
    we1: [pixels][hidden]f32 = undefined,
    be1: [hidden]f32 = @splat(0),
    we2: [hidden][code]f32 = undefined,
    be2: [code]f32 = @splat(0),
    /// And back up: the code into a face.
    wd1: [code][hidden]f32 = undefined,
    bd1: [hidden]f32 = @splat(0),
    wd2: [hidden][pixels]f32 = undefined,
    bd2: [pixels]f32 = @splat(0),

    pub fn seed(self: *Net, rand: std.Random) void {
        for (&self.we1) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.02;
        };
        for (&self.we2) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.05;
        };
        for (&self.wd1) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.08;
        };
        for (&self.wd2) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.05;
        };
    }

    /// The code a face reads as: who the engine would say this is.
    pub fn encode(self: *const Net, face: *const [pixels]f32, h: *[hidden]f32, out: *[code]f32) void {
        for (h, 0..) |*v, j| {
            var acc: f32 = self.be1[j];
            for (face, 0..) |x, i| acc += x * self.we1[i][j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.be2[j];
            for (h.*, 0..) |x, i| acc += x * self.we2[i][j];
            o.* = acc;
        }
    }

    /// The face a code draws as: what the engine puts on the frame.
    pub fn decode(self: *const Net, held: *const [code]f32, h: *[hidden]f32, out: *[pixels]f32) void {
        for (h, 0..) |*v, j| {
            var acc: f32 = self.bd1[j];
            for (held, 0..) |x, i| acc += x * self.wd1[i][j];
            v.* = if (acc > 0) acc else acc * 0.1;
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.bd2[j];
            for (h.*, 0..) |x, i| acc += x * self.wd2[i][j];
            o.* = acc;
        }
    }
};

/// One step down the gradient for one face: the loss is how far the face it
/// drew sits from the face it read, so the code has to carry the person.
pub fn learn(net: *Net, face: *const [pixels]f32, rate: f32) f32 {
    var he: [hidden]f32 = undefined;
    var held: [code]f32 = undefined;
    net.encode(face, &he, &held);
    var hd: [hidden]f32 = undefined;
    var drawn: [pixels]f32 = undefined;
    net.decode(&held, &hd, &drawn);

    var d_out: [pixels]f32 = undefined;
    var loss: f32 = 0;
    const scale = 2.0 / @as(f32, @floatFromInt(pixels));
    for (drawn, 0..) |d, i| {
        const diff = d - face[i];
        loss += diff * diff;
        d_out[i] = diff * scale;
    }

    var d_hd: [hidden]f32 = @splat(0);
    for (0..hidden) |i| {
        var acc: f32 = 0;
        const h = hd[i];
        for (0..pixels) |j| {
            acc += d_out[j] * net.wd2[i][j];
            net.wd2[i][j] -= rate * d_out[j] * h;
        }
        d_hd[i] = acc * (if (h > 0) @as(f32, 1) else 0.1);
    }
    for (0..pixels) |j| net.bd2[j] -= rate * d_out[j];

    var d_code: [code]f32 = @splat(0);
    for (0..code) |i| {
        var acc: f32 = 0;
        for (0..hidden) |j| {
            acc += d_hd[j] * net.wd1[i][j];
            net.wd1[i][j] -= rate * d_hd[j] * held[i];
        }
        d_code[i] = acc;
    }
    for (0..hidden) |j| net.bd1[j] -= rate * d_hd[j];

    var d_he: [hidden]f32 = @splat(0);
    for (0..hidden) |i| {
        var acc: f32 = 0;
        const h = he[i];
        for (0..code) |j| {
            acc += d_code[j] * net.we2[i][j];
            net.we2[i][j] -= rate * d_code[j] * h;
        }
        d_he[i] = acc * (if (h > 0) @as(f32, 1) else 0.1);
    }
    for (0..code) |j| net.be2[j] -= rate * d_code[j];

    for (0..pixels) |i| {
        const x = face[i];
        if (x == 0) continue;
        for (0..hidden) |j| net.we1[i][j] -= rate * d_he[j] * x;
    }
    for (0..hidden) |j| net.be1[j] -= rate * d_he[j];
    return loss / @as(f32, @floatFromInt(pixels));
}
