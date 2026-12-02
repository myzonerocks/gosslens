//! Harmonic/percussive source separation on the outgoing microphone: a
//! short-time spectrogram is median-filtered along time (what persists is
//! harmonic) and along frequency (what spans the band is percussive), the
//! two estimates become a soft mask, and the chosen part resynthesizes by
//! overlap-add. One channel is a fixed ring of magnitude frames, so the work
//! per hop is bounded and nothing allocates after the struct exists.

const std = @import("std");
const fft_mod = @import("fft");

pub const block: usize = 512;
pub const hop: usize = 128;
const half: usize = block / 2;
/// Frames the time median spans (odd), and bins the frequency median spans.
const time_span: usize = 9;
const freq_span: usize = 17;
const time_center: usize = time_span / 2;

pub const Part = enum(u8) {
    off,
    harmonic,
    percussive,

    pub fn fromName(name: []const u8) ?Part {
        if (std.mem.eql(u8, name, "off")) return .off;
        if (std.mem.eql(u8, name, "harmonic")) return .harmonic;
        if (std.mem.eql(u8, name, "percussive")) return .percussive;
        return null;
    }
};

const hann: [block]f32 = blk: {
    @setEvalBranchQuota(20000);
    var w: [block]f32 = undefined;
    for (&w, 0..) |*v, i| {
        const p = 2.0 * std.math.pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(block));
        v.* = @floatCast(0.5 - 0.5 * @cos(p));
    }
    break :blk w;
};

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

/// One frame of the spectrogram kept for the time median: magnitudes and the
/// complex bins they came from, so the centre frame resynthesizes with its own
/// phase once its neighbours on both sides have arrived.
const Frame = struct {
    mag: [half + 1]f32 = @splat(0),
    re: [block]f32 = @splat(0),
    im: [block]f32 = @splat(0),
};

/// Per-channel streaming state. The output lags the input by the time span's
/// half width in hops plus one block, a fixed latency the mix absorbs.
pub const Channel = struct {
    ring: [block]f32 = @splat(0),
    w: usize = 0,
    since: usize = 0,
    frames: [time_span]Frame = @splat(.{}),
    frame_at: usize = 0,
    frames_filled: usize = 0,
    ola: [block]f32 = @splat(0),
    out_q: [block]f32 = @splat(0),
    out_head: usize = 0,
    out_len: usize = 0,
    primed: bool = false,

    pub fn reset(self: *Channel) void {
        self.* = .{};
    }
};

fn fft(re: *[block]f32, im: *[block]f32, inverse: bool) void {
    fft_mod.transform(block, re, im, inverse);
}

/// The median of a small window by insertion sort over a copy: the spans are
/// tiny, so this is cheaper than any cleverer selection.
fn median(values: []f32) f32 {
    var i: usize = 1;
    while (i < values.len) : (i += 1) {
        const v = values[i];
        var j = i;
        while (j > 0 and values[j - 1] > v) : (j -= 1) values[j] = values[j - 1];
        values[j] = v;
    }
    return values[values.len / 2];
}

/// Processes one sample through the channel and returns the separated sample
/// one latency later. `strength` blends the separated part with the input
/// (one is the part alone, zero passes through). Allocation-free.
pub fn processSample(ch: *Channel, x: f32, part: Part, strength: f32) f32 {
    ch.ring[ch.w] = if (std.math.isFinite(x)) x else 0;
    ch.w = (ch.w + 1) % block;
    ch.since += 1;
    if (ch.since == hop) {
        ch.since = 0;
        analyzeBlock(ch, part, strength);
    }
    if (ch.out_len == 0) return 0;
    const y = ch.out_q[ch.out_head];
    ch.out_head = (ch.out_head + 1) % block;
    ch.out_len -= 1;
    return y;
}

fn analyzeBlock(ch: *Channel, part: Part, strength: f32) void {
    // The newest block, windowed, into the ring slot that becomes this frame.
    const slot = &ch.frames[ch.frame_at];
    for (0..block) |i| {
        slot.re[i] = ch.ring[(ch.w + i) % block] * hann[i];
        slot.im[i] = 0;
    }
    fft(&slot.re, &slot.im, false);
    for (0..half + 1) |k| slot.mag[k] = @sqrt(slot.re[k] * slot.re[k] + slot.im[k] * slot.im[k]);
    ch.frame_at = (ch.frame_at + 1) % time_span;
    if (ch.frames_filled < time_span) ch.frames_filled += 1;
    if (ch.frames_filled < time_span) return;

    // The frame in the middle of the ring has a full neighbourhood on both sides.
    const center_index = (ch.frame_at + time_center) % time_span;
    const center = &ch.frames[center_index];
    var out_re: [block]f32 = undefined;
    var out_im: [block]f32 = undefined;
    var t_win: [time_span]f32 = undefined;
    var f_win: [freq_span]f32 = undefined;
    for (0..half + 1) |k| {
        for (0..time_span) |n| t_win[n] = ch.frames[n].mag[k];
        const h = median(&t_win);
        for (0..freq_span) |n| {
            const kk = @as(isize, @intCast(k)) + @as(isize, @intCast(n)) - @as(isize, @intCast(freq_span / 2));
            f_win[n] = if (kk < 0 or kk > @as(isize, @intCast(half))) 0 else center.mag[@intCast(kk)];
        }
        const p = median(&f_win);
        const h2 = h * h;
        const p2 = p * p;
        const denom = h2 + p2;
        const mask: f32 = if (denom > 1e-12) (if (part == .harmonic) h2 / denom else p2 / denom) else 0.5;
        const gain = 1.0 + (mask - 1.0) * std.math.clamp(strength, 0.0, 1.0);
        out_re[k] = center.re[k] * gain;
        out_im[k] = center.im[k] * gain;
        if (k > 0 and k < half) {
            out_re[block - k] = out_re[k];
            out_im[block - k] = -out_im[k];
        }
    }
    fft(&out_re, &out_im, true);
    const scale = 1.0 / wola_norm;
    for (0..block) |i| ch.ola[i] += out_re[i] * hann[i] * scale;
    // The first hop of the accumulator is complete; queue it and slide.
    for (0..hop) |i| {
        ch.out_q[(ch.out_head + ch.out_len) % block] = ch.ola[i];
        ch.out_len = @min(ch.out_len + 1, block);
    }
    for (0..block - hop) |i| ch.ola[i] = ch.ola[i + hop];
    for (block - hop..block) |i| ch.ola[i] = 0;
}

const t = std.testing;

/// Runs a whole buffer through a fresh channel and returns the RMS of the
/// output after the latency has passed.
fn separatedRms(input: []const f32, part: Part) f32 {
    var ch = Channel{};
    var energy: f32 = 0;
    var counted: usize = 0;
    for (input, 0..) |x, i| {
        const y = processSample(&ch, x, part, 1.0);
        if (i >= block * 4) {
            energy += y * y;
            counted += 1;
        }
    }
    return @sqrt(energy / @as(f32, @floatFromInt(@max(counted, 1))));
}

test "a steady tone survives the harmonic part and clicks survive the percussive part" {
    var tone: [block * 24]f32 = undefined;
    var clicks: [block * 24]f32 = @splat(0);
    for (&tone, 0..) |*v, i| v.* = 0.5 * @sin(2.0 * std.math.pi * 440.0 * @as(f32, @floatFromInt(i)) / 48000.0);
    var i: usize = 300;
    while (i < clicks.len) : (i += 1500) clicks[i] = 1.0;

    const tone_h = separatedRms(&tone, .harmonic);
    const tone_p = separatedRms(&tone, .percussive);
    try t.expect(tone_h > tone_p * 2);

    const click_h = separatedRms(&clicks, .harmonic);
    const click_p = separatedRms(&clicks, .percussive);
    try t.expect(click_p > click_h);
}

test "the mix of both parts reconstructs the input and strength zero passes through" {
    var input: [block * 20]f32 = undefined;
    var seed: u32 = 9;
    for (&input, 0..) |*v, i| {
        seed = seed *% 1664525 +% 1013904223;
        v.* = 0.3 * @sin(2.0 * std.math.pi * 330.0 * @as(f32, @floatFromInt(i)) / 48000.0) + 0.1 * (@as(f32, @floatFromInt(seed >> 16)) / 65535.0 - 0.5);
    }
    var ch_h = Channel{};
    var ch_p = Channel{};
    var ch_pass = Channel{};
    var err_sum: f32 = 0;
    var pass_err: f32 = 0;
    var ref: f32 = 0;
    const latency = block + hop * time_center;
    for (input, 0..) |x, i| {
        const h = processSample(&ch_h, x, .harmonic, 1.0);
        const p = processSample(&ch_p, x, .percussive, 1.0);
        const pass = processSample(&ch_pass, x, .harmonic, 0.0);
        if (i >= latency + block and i >= latency) {
            const src = input[i - latency];
            const d = (h + p) - src;
            err_sum += d * d;
            const dp = pass - src;
            pass_err += dp * dp;
            ref += src * src;
        }
    }
    try t.expect(err_sum < ref * 0.05);
    try t.expect(pass_err < ref * 0.05);
    try t.expectEqual(@as(?Part, .percussive), Part.fromName("percussive"));
    try t.expectEqual(@as(?Part, null), Part.fromName("drums"));
}
