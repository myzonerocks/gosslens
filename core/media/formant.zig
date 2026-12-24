//! Real-time formant shifter: warps a voice's spectral envelope by a ratio
//! without moving its pitch. A short-time cepstrum splits each block into a
//! smooth envelope (the formants) and the pitch harmonics, warps the envelope,
//! then resynthesises with the harmonics and phase intact - pure, in-language FFT.
const std = @import("std");
const fft_mod = @import("fft");

/// Analysis/synthesis block and hop. A 512-tap block at 48 kHz resolves formants
/// to ~94 Hz bins with ~11 ms latency; a quarter-block hop gives the Hann pair a
/// constant overlap-add sum, so the reconstruction is flat when the ratio is one.
pub const block: usize = 512;
pub const hop: usize = 128;
const half: usize = block / 2;

/// Cepstral cutoff: quefrency below this is the spectral envelope (the formants),
/// above it the pitch harmonics. It sits well under a voiced period (a 150 Hz
/// voice peaks near quefrency 320), so the split keeps pitch out of the envelope.
const lifter: usize = 48;

/// Per-channel streaming state: the input ring the sliding block reads, the
/// overlap-add accumulator, and the output queue that holds the one-block latency.
pub const Channel = struct {
    ring: [block]f32 = @splat(0),
    w: usize = 0,
    since: usize = 0,
    ola: [block]f32 = @splat(0),
    out_q: [block]f32 = @splat(0),
    out_head: usize = 0,
    out_len: usize = 0,
    primed: bool = false,

    pub fn reset(self: *Channel) void {
        self.* = .{};
    }
};

/// The periodic Hann window, used for both analysis and synthesis so a
/// quarter-block hop overlaps to a constant. Built once at comptime.
const hann: [block]f32 = blk: {
    @setEvalBranchQuota(20000);
    var w: [block]f32 = undefined;
    for (&w, 0..) |*v, i| {
        const p = 2.0 * std.math.pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(block));
        v.* = @floatCast(0.5 - 0.5 * @cos(p));
    }
    break :blk w;
};

/// The overlap-add sum of the squared Hann across a quarter-block hop. Dividing
/// the resynthesised block by this makes a ratio-of-one pass through unchanged.
const wola_norm: f32 = blk: {
    @setEvalBranchQuota(20000);
    var acc: f64 = 0;
    const overlaps: isize = @intCast(block / hop);
    var m: isize = -overlaps;
    while (m <= overlaps) : (m += 1) {
        const idx = @as(isize, @intCast(half)) + m * @as(isize, @intCast(hop));
        if (idx >= 0 and idx < block) {
            const wv: f64 = hann[@intCast(idx)];
            acc += wv * wv;
        }
    }
    break :blk @floatCast(acc);
};

/// Runs the shared radix-2 FFT over one block.
fn fft(re: *[block]f32, im: *[block]f32, inverse: bool) void {
    fft_mod.transform(block, re, im, inverse);
}

/// Resamples the log-envelope's lower half (bins 0..=half) by `ratio`: bin k
/// reads the source envelope at k/ratio, so a ratio above one lifts the formants
/// toward higher frequencies and below one lowers them. Out-of-range reads clamp
/// to the band edge, holding the envelope flat past where it is defined.
pub fn warpEnvelope(env: []const f32, out: []f32, ratio: f32) void {
    const top = env.len - 1;
    for (out, 0..) |*o, k| {
        const src = @as(f32, @floatFromInt(k)) / ratio;
        if (src <= 0) {
            o.* = env[0];
        } else if (src >= @as(f32, @floatFromInt(top))) {
            o.* = env[top];
        } else {
            const i: usize = @intFromFloat(src);
            const frac = src - @as(f32, @floatFromInt(i));
            o.* = env[i] * (1.0 - frac) + env[i + 1] * frac;
        }
    }
}

/// What a voice is made of past its pitch: how the spectral envelope is
/// tilted, how much is pushed into the nasal band, and how much into the
/// chest. Each runs minus one to one with zero leaving the envelope alone.
pub const Timbre = struct {
    tilt: f32 = 0,
    nasal: f32 = 0,
    chest: f32 = 0,

    pub fn silent(self: Timbre) bool {
        return self.tilt == 0 and self.nasal == 0 and self.chest == 0;
    }

    /// The gain, in log magnitude, this timbre puts on one bin of the
    /// envelope. The bands are the ones a voice is described by: the chest
    /// around 250 Hz, the nasal band around 2.5 kHz, and the tilt across all
    /// of it.
    fn gainAt(self: Timbre, bin: usize, rate: f32) f32 {
        const hz = @as(f32, @floatFromInt(bin)) * rate / @as(f32, @floatFromInt(block));
        const across = std.math.clamp(hz / 6000.0, 0, 1);
        var gain = self.tilt * (across - 0.5) * 1.4;
        gain += self.chest * @exp(-((hz - 250.0) * (hz - 250.0)) / (2.0 * 220.0 * 220.0)) * 1.1;
        gain += self.nasal * @exp(-((hz - 2500.0) * (hz - 2500.0)) / (2.0 * 900.0 * 900.0)) * 1.1;
        return gain;
    }
};

/// How many bands a trained conversion reads a voice in. The envelope is
/// folded into these, converted, and unfolded back onto the bins.
pub const convert_bands: usize = 32;

/// A voice the caller has trained, carried in as the call that converts one
/// envelope shape into another so this module stays free of the net itself.
pub const Conversion = struct {
    context: *const anyopaque,
    run: *const fn (context: *const anyopaque, shape: *const [convert_bands]f32, out: *[convert_bands]f32) void,
    amount: f32 = 1,
};

/// Transforms one block: window, FFT, split the log-magnitude into a liftered
/// envelope and a residual, warp the envelope by `ratio`, shape it by the
/// timbre, convert it onto another voice where one is given, and reapply it
/// as a per-bin gain that keeps the original phase.
fn transformBlock(frame: *const [block]f32, ratio: f32, timbre: Timbre, rate: f32, convert: ?Conversion, out: *[block]f32) void {
    var re: [block]f32 = undefined;
    var im: [block]f32 = @splat(0);
    for (0..block) |i| re[i] = frame[i] * hann[i];
    fft(&re, &im, false);

    // Log-magnitude across the full symmetric spectrum.
    var lm: [block]f32 = undefined;
    const eps: f32 = 1e-9;
    for (0..block) |k| lm[k] = 0.5 * @log(re[k] * re[k] + im[k] * im[k] + eps);

    // Real cepstrum, then a rectangular low-quefrency lifter isolates the envelope.
    var cre: [block]f32 = lm;
    var cim: [block]f32 = @splat(0);
    fft(&cre, &cim, true);
    for (lifter..block - lifter + 1) |q| {
        cre[q] = 0;
        cim[q] = 0;
    }
    fft(&cre, &cim, false);

    // The smoothed log-envelope over the lower half, warped by the ratio.
    var env: [half + 1]f32 = undefined;
    for (0..half + 1) |k| env[k] = cre[k];
    var warped: [half + 1]f32 = undefined;
    warpEnvelope(&env, &warped, ratio);

    // The trained voice, where the caller gave one: the envelope's own shape
    // goes in and the voice's shape comes back, and what changed is carried
    // onto the bins as one more gain.
    var moved: [convert_bands]f32 = @splat(0);
    if (convert) |voice| {
        const per = half / convert_bands;
        var shape: [convert_bands]f32 = undefined;
        var mean: f32 = 0;
        for (&shape, 0..) |*band, b| {
            var acc: f32 = 0;
            for (0..per) |i| acc += warped[b * per + i];
            band.* = acc / @as(f32, @floatFromInt(per));
            mean += band.*;
        }
        mean /= @as(f32, @floatFromInt(convert_bands));
        for (&shape) |*band| band.* -= mean;
        var said: [convert_bands]f32 = undefined;
        voice.run(voice.context, &shape, &said);
        for (&moved, said, shape) |*m, a, b| m.* = (a - b) * voice.amount;
    }

    // Reapply as a gain that moves the formants but keeps the harmonic residual
    // and each bin's phase; mirror the gain onto the conjugate upper half.
    for (0..half + 1) |k| {
        const band = @min(k * convert_bands / @max(half, 1), convert_bands - 1);
        const g = @exp(warped[k] - env[k] + timbre.gainAt(k, rate) + moved[band]);
        re[k] *= g;
        im[k] *= g;
        if (k > 0 and k < half) {
            const mk = block - k;
            re[mk] *= g;
            im[mk] *= g;
        }
    }
    fft(&re, &im, true);
    const norm = 1.0 / wola_norm;
    for (0..block) |i| out[i] = re[i] * hann[i] * norm;
}

/// Runs the block whose newest sample just landed: it reads the last `block`
/// inputs from the ring, transforms them, overlaps the result into the
/// accumulator, and moves the finished hop into the output queue.
fn runBlock(ch: *Channel, ratio: f32, timbre: Timbre, rate: f32, convert: ?Conversion) void {
    var frame: [block]f32 = undefined;
    for (0..block) |i| frame[i] = ch.ring[(ch.w + i) % block];
    var out: [block]f32 = undefined;
    transformBlock(&frame, ratio, timbre, rate, convert, &out);
    for (0..block) |i| ch.ola[i] += out[i];

    // The oldest hop is complete: queue it, then slide the accumulator down.
    for (0..hop) |i| {
        const slot = (ch.out_head + ch.out_len + i) % block;
        ch.out_q[slot] = ch.ola[i];
    }
    ch.out_len += hop;
    for (0..block - hop) |i| ch.ola[i] = ch.ola[i + hop];
    for (block - hop..block) |i| ch.ola[i] = 0;
    ch.primed = true;
}

/// Streams one sample through the shifter, returning the shifted sample delayed
/// by one block. Before the first block fills, the dry sample passes through so
/// the effect ramps in rather than opening on silence.
pub fn processSample(ch: *Channel, x: f32, ratio: f32) f32 {
    return processSampleShaped(ch, x, ratio, .{}, 48000);
}

/// The same stream with the envelope shaped by a timbre as well as warped by
/// the ratio, which is what tells one voice from another at the same pitch.
pub fn processSampleShaped(ch: *Channel, x: f32, ratio: f32, timbre: Timbre, rate: f32) f32 {
    return processSampleConverted(ch, x, ratio, timbre, rate, null);
}

/// The same, with a voice the caller trained carried onto the envelope.
pub fn processSampleConverted(ch: *Channel, x: f32, ratio: f32, timbre: Timbre, rate: f32, convert: ?Conversion) f32 {
    ch.ring[ch.w] = x;
    ch.w = (ch.w + 1) % block;
    ch.since += 1;
    if (ch.since == hop) {
        ch.since = 0;
        runBlock(ch, ratio, timbre, rate, convert);
    }
    if (!ch.primed or ch.out_len == 0) return x;
    const y = ch.out_q[ch.out_head];
    ch.out_head = (ch.out_head + 1) % block;
    ch.out_len -= 1;
    return y;
}

const t = std.testing;

test "a timbre moves the balance of a voice without moving its pitch" {
    const rate: f32 = 48000;
    const band = struct {
        /// How much energy a shaped tone carries low against high.
        fn balance(timbre: Timbre) f32 {
            var ch = Channel{};
            var low: f32 = 0;
            var high: f32 = 0;
            var phase: f32 = 0;
            // A buzz with harmonics across both bands, so a tilt has something
            // to move rather than one tone to scale.
            for (0..block * 8) |i| {
                phase += 2.0 * std.math.pi * 150.0 / rate;
                const x = @sin(phase) * 0.5 + @sin(phase * 3.0) * 0.3 + @sin(phase * 17.0) * 0.2;
                const y = processSampleShaped(&ch, x, 1.0, timbre, rate);
                if (i < block * 4) continue;
                const at = @as(f32, @floatFromInt(i)) / rate;
                low += @abs(y * @sin(2.0 * std.math.pi * 150.0 * at));
                high += @abs(y * @sin(2.0 * std.math.pi * 2550.0 * at));
            }
            return low / @max(high, 1e-6);
        }
    }.balance;

    const flat = band(.{});
    const bright = band(.{ .tilt = 0.9 });
    const chesty = band(.{ .chest = 0.9 });
    try t.expect(bright < flat);
    try t.expect(chesty > flat);
}

test "the overlap-add reconstructs a tone unchanged at a ratio of one" {
    var ch = Channel{};
    const sr: f32 = 48000;
    const freq: f32 = 300;
    const n = block * 8;
    var dry: [block * 8]f32 = undefined;
    var wet: [block * 8]f32 = undefined;
    for (0..n) |i| {
        const s = @sin(2.0 * std.math.pi * freq * @as(f32, @floatFromInt(i)) / sr);
        dry[i] = s;
        wet[i] = processSample(&ch, s, 1.0);
    }
    // A ratio of one is a spectral identity, so the wet output is the input
    // delayed by the pipeline's latency. Find the delay that lines them up and
    // assert the residual is tiny, over a steady region past the priming ramp.
    var best_err: f32 = 1e9;
    for (block - hop..block + hop) |d| {
        var m: f32 = 0;
        for (block * 3..n) |i| {
            const e = @abs(wet[i] - dry[i - d]);
            if (e > m) m = e;
        }
        if (m < best_err) best_err = m;
    }
    try t.expect(best_err < 0.02);
}

test "warping the envelope moves a formant peak by the ratio" {
    // A triangular bump standing in for a formant, peaking at bin 40.
    var env: [half + 1]f32 = @splat(0);
    const peak: usize = 40;
    for (0..half + 1) |k| {
        const d: f32 = @abs(@as(f32, @floatFromInt(@as(i32, @intCast(k)))) - @as(f32, @floatFromInt(peak)));
        env[k] = @max(0.0, 20.0 - d);
    }
    var warped: [half + 1]f32 = undefined;
    warpEnvelope(&env, &warped, 1.5);

    // The peak should now sit near bin 60 (40 * 1.5).
    var arg: usize = 0;
    var best: f32 = -1e9;
    for (warped, 0..) |v, k| {
        if (v > best) {
            best = v;
            arg = k;
        }
    }
    try t.expect(arg >= 58 and arg <= 62);
}

test "a ratio of one leaves the warped envelope identical" {
    var env: [half + 1]f32 = undefined;
    for (0..half + 1) |k| env[k] = @sin(@as(f32, @floatFromInt(k)) * 0.1);
    var warped: [half + 1]f32 = undefined;
    warpEnvelope(&env, &warped, 1.0);
    for (0..half + 1) |k| try t.expectApproxEqAbs(env[k], warped[k], 1e-5);
}
