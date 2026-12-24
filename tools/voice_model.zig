//! Trains the engine's own voice conversion and writes it as ONNX, so the
//! timbre of one voice can be carried onto another by weights that are ours.
//! The envelope is what a voice sounds like past its pitch, and that is what
//! the net maps: a log envelope in, the target speaker's envelope out.

const std = @import("std");
const fft = @import("fft");
const wav = @import("wav");
const engine = @import("voice_convert");

/// The shapes the engine reads this model with, so the trainer and the engine
/// cannot drift apart: bands across the lower half of the spectrum, a voice
/// each with its own embedding, and the width between them.
pub const bands = engine.bands;
pub const voices = engine.voices;
pub const embedding = engine.embedding;
pub const hidden = engine.hidden;
const window: usize = 512;
const hop: usize = 256;

pub const Net = struct {
    /// The speaker embeddings, learned with the rest.
    voice: [voices][embedding]f32 = undefined,
    w1: [bands + embedding][hidden]f32 = undefined,
    b1: [hidden]f32 = @splat(0),
    w2: [hidden][hidden]f32 = undefined,
    b2: [hidden]f32 = @splat(0),
    w3: [hidden][bands]f32 = undefined,
    b3: [bands]f32 = @splat(0),

    pub fn seed(self: *Net, rand: std.Random) void {
        for (&self.voice) |*v| for (v) |*x| {
            x.* = rand.floatNorm(f32) * 0.5;
        };
        for (&self.w1) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.12;
        };
        for (&self.w2) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.14;
        };
        for (&self.w3) |*row| for (row) |*x| {
            x.* = rand.floatNorm(f32) * 0.14;
        };
    }

    /// The converted envelope, and the hidden activations the gradient needs.
    pub fn forward(self: *const Net, env: *const [bands]f32, who: usize, h1: *[hidden]f32, h2: *[hidden]f32, out: *[bands]f32) void {
        var input: [bands + embedding]f32 = undefined;
        @memcpy(input[0..bands], env);
        @memcpy(input[bands..], &self.voice[who]);
        for (h1, 0..) |*h, j| {
            var acc: f32 = self.b1[j];
            for (input, 0..) |x, i| acc += x * self.w1[i][j];
            h.* = std.math.tanh(acc);
        }
        for (h2, 0..) |*h, j| {
            var acc: f32 = self.b2[j];
            for (h1.*, 0..) |x, i| acc += x * self.w2[i][j];
            h.* = std.math.tanh(acc);
        }
        for (out, 0..) |*o, j| {
            var acc: f32 = self.b3[j];
            for (h2.*, 0..) |x, i| acc += x * self.w3[i][j];
            // The net moves an envelope rather than inventing one: it learns
            // the difference from what it was given, which is what keeps the
            // words in place while the voice changes.
            o.* = env[j] + acc;
        }
    }
};

/// One step of plain gradient descent over one frame: the loss is the squared
/// distance to the envelope the target speaker makes for that same sound.
pub fn learn(net: *Net, env: *const [bands]f32, who: usize, want: *const [bands]f32, rate: f32) f32 {
    var h1: [hidden]f32 = undefined;
    var h2: [hidden]f32 = undefined;
    var out: [bands]f32 = undefined;
    net.forward(env, who, &h1, &h2, &out);

    var d_out: [bands]f32 = undefined;
    var loss: f32 = 0;
    for (out, 0..) |o, j| {
        const diff = o - want[j];
        loss += diff * diff;
        d_out[j] = 2.0 * diff / @as(f32, @floatFromInt(bands));
    }

    var d_h2: [hidden]f32 = @splat(0);
    for (0..hidden) |i| {
        var acc: f32 = 0;
        for (0..bands) |j| {
            acc += d_out[j] * net.w3[i][j];
            net.w3[i][j] -= rate * d_out[j] * h2[i];
        }
        d_h2[i] = acc * (1.0 - h2[i] * h2[i]);
    }
    for (0..bands) |j| net.b3[j] -= rate * d_out[j];

    var d_h1: [hidden]f32 = @splat(0);
    for (0..hidden) |i| {
        var acc: f32 = 0;
        for (0..hidden) |j| {
            acc += d_h2[j] * net.w2[i][j];
            net.w2[i][j] -= rate * d_h2[j] * h1[i];
        }
        d_h1[i] = acc * (1.0 - h1[i] * h1[i]);
    }
    for (0..hidden) |j| net.b2[j] -= rate * d_h2[j];

    var input: [bands + embedding]f32 = undefined;
    @memcpy(input[0..bands], env);
    @memcpy(input[bands..], &net.voice[who]);
    for (0..bands + embedding) |i| {
        var acc: f32 = 0;
        for (0..hidden) |j| {
            acc += d_h1[j] * net.w1[i][j];
            net.w1[i][j] -= rate * d_h1[j] * input[i];
        }
        // The embedding learns too: a voice is what the net is told to be.
        if (i >= bands) net.voice[who][i - bands] -= rate * acc;
    }
    for (0..hidden) |j| net.b1[j] -= rate * d_h1[j];
    return loss / @as(f32, @floatFromInt(bands));
}

/// A voice's shape without its loudness: the mean is what a microphone's
/// distance sets, and the shape around it is what the speaker is.
pub fn shapeOf(env: *const [bands]f32, out: *[bands]f32) f32 {
    var mean: f32 = 0;
    for (env) |v| mean += v;
    mean /= @as(f32, @floatFromInt(bands));
    for (out, env) |*o, v| o.* = v - mean;
    return mean;
}

/// The log envelope of one window: the magnitude spectrum's lower half folded
/// into bands and taken in log, which is the shape a voice has.
pub fn envelopeOf(samples: []const f32, out: *[bands]f32) void {
    var re: [window]f32 = @splat(0);
    var im: [window]f32 = @splat(0);
    const take = @min(samples.len, window);
    for (0..take) |i| {
        const turn = 2.0 * std.math.pi * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(window - 1));
        re[i] = samples[i] * (0.5 - 0.5 * @cos(turn));
    }
    fft.transform(window, &re, &im, false);
    const per = (window / 2) / bands;
    for (out, 0..) |*o, b| {
        var acc: f32 = 0;
        for (0..per) |k| {
            const at = b * per + k;
            acc += re[at] * re[at] + im[at] * im[at];
        }
        o.* = @log(acc / @as(f32, @floatFromInt(per)) + 1e-8);
    }
}
