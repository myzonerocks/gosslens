//! Pitch detection and scale snapping for real-time pitch correction: a
//! normalized autocorrelation over a short mono window finds the voice's
//! fundamental, the nearest note of a chosen scale is the target, and the
//! ratio between them is what the voice shifter applies. Deterministic,
//! allocation-free, and bounded in work per window.

const std = @import("std");

/// The analysis window in samples at the analysis rate, and the rate itself:
/// the mic runs through a decimate-by-two before analysis so the lag scan is a
/// quarter of the work it would be at the full rate.
pub const window_len: usize = 1024;
pub const analysis_rate: f32 = 24000.0;

/// The fundamental range the detector looks in, in Hz: below a low voice and
/// above a high one, so a hum or a hiss is not mistaken for a note.
pub const min_hz: f32 = 70.0;
pub const max_hz: f32 = 1100.0;

pub const Scale = enum(u8) {
    chromatic,
    major,
    minor,

    pub fn fromName(name: []const u8) ?Scale {
        if (std.mem.eql(u8, name, "chromatic")) return .chromatic;
        if (std.mem.eql(u8, name, "major")) return .major;
        if (std.mem.eql(u8, name, "minor")) return .minor;
        return null;
    }

    /// The semitone offsets from the key that belong to the scale.
    fn degrees(self: Scale) []const u8 {
        return switch (self) {
            .chromatic => &.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 },
            .major => &.{ 0, 2, 4, 5, 7, 9, 11 },
            .minor => &.{ 0, 2, 3, 5, 7, 8, 10 },
        };
    }
};

/// The fundamental in Hz of one window, or null when it holds no clear
/// periodicity (silence, noise, or a tone outside the range). The window is
/// mean-removed, the autocorrelation is normalized by the energy of both
/// halves it compares, and the best lag refines by parabolic interpolation.
pub fn detect(window: *const [window_len]f32) ?f32 {
    var mean: f32 = 0;
    for (window) |v| mean += v;
    mean /= @floatFromInt(window_len);
    var energy: f32 = 0;
    for (window) |v| {
        const d = v - mean;
        energy += d * d;
    }
    if (!(energy > 1e-4 * @as(f32, @floatFromInt(window_len)))) return null;

    const min_lag: usize = @intFromFloat(analysis_rate / max_hz);
    const max_lag: usize = @min(@as(usize, @intFromFloat(analysis_rate / min_hz)), window_len / 2);
    var best_lag: usize = 0;
    var best_score: f32 = 0;
    var scores: [window_len / 2 + 1]f32 = undefined;
    var lag = min_lag;
    while (lag <= max_lag) : (lag += 1) {
        var num: f32 = 0;
        var e1: f32 = 0;
        var e2: f32 = 0;
        const n = window_len - lag;
        for (0..n) |i| {
            const a = window[i] - mean;
            const b = window[i + lag] - mean;
            num += a * b;
            e1 += a * a;
            e2 += b * b;
        }
        const score = if (e1 > 0 and e2 > 0) num / @sqrt(e1 * e2) else 0;
        scores[lag] = score;
        if (score > best_score) {
            best_score = score;
            best_lag = lag;
        }
    }
    // A clear period correlates strongly; noise does not. A pure tone scores
    // its octave below as well as itself, so the shortest lag that reaches
    // nearly the best score is the fundamental, not the first high peak.
    if (best_lag == 0 or best_score < 0.6) return null;
    lag = min_lag + 1;
    while (lag + 1 < best_lag) : (lag += 1) {
        if (scores[lag] >= best_score * 0.97 and scores[lag] >= scores[lag - 1] and scores[lag] >= scores[lag + 1]) {
            best_lag = lag;
            break;
        }
    }
    var refined: f32 = @floatFromInt(best_lag);
    if (best_lag > min_lag and best_lag < max_lag) {
        const l = scores[best_lag - 1];
        const c = scores[best_lag];
        const r = scores[best_lag + 1];
        const denom = l - 2 * c + r;
        if (denom < 0) refined += 0.5 * (l - r) / denom;
    }
    return analysis_rate / refined;
}

/// The frequency of the scale note nearest `hz`, for a scale rooted at `key`
/// (0 is C, 11 is B), on the equal-tempered A440 grid.
pub fn snap(hz: f32, scale: Scale, key: u8) f32 {
    if (!(hz > 0)) return hz;
    const semis = 12.0 * std.math.log2(hz / 440.0) + 69.0;
    const nearest: f32 = @round(semis);
    var best: f32 = nearest;
    var best_dist: f32 = std.math.inf(f32);
    // Walk the candidate notes around the nearest one and keep the closest that
    // is in the scale; a chromatic scale accepts the nearest at once.
    var step: i32 = -6;
    while (step <= 6) : (step += 1) {
        const note = nearest + @as(f32, @floatFromInt(step));
        const degree: i32 = @mod(@as(i32, @intFromFloat(note)) - @as(i32, key), 12);
        var in_scale = false;
        for (scale.degrees()) |d| {
            if (@as(i32, d) == degree) in_scale = true;
        }
        if (!in_scale) continue;
        const dist = @abs(note - semis);
        if (dist < best_dist) {
            best_dist = dist;
            best = note;
        }
    }
    return 440.0 * std.math.pow(f32, 2.0, (best - 69.0) / 12.0);
}

/// Feeds mono samples at the full rate, decimating by two into a sliding
/// window, and holds the latest correction ratio: target over detected
/// fundamental, blended toward one by `strength`, smoothed so the shift does
/// not step note to note. Allocation-free; the window is the struct.
pub const Tuner = struct {
    window: [window_len]f32 = @splat(0),
    at: usize = 0,
    toggle: bool = false,
    /// Samples fed since the last analysis; the window is analysed every hop.
    since: usize = 0,
    ratio: f32 = 1,
    target_ratio: f32 = 1,

    pub const hop: usize = 256;

    pub fn reset(self: *Tuner) void {
        self.* = .{};
    }

    /// Feeds one full-rate mono sample. Returns true when a new analysis ran.
    pub fn feed(self: *Tuner, sample: f32, scale: Scale, key: u8, strength: f32) bool {
        self.toggle = !self.toggle;
        if (self.toggle) return false;
        self.window[self.at] = if (std.math.isFinite(sample)) sample else 0;
        self.at = (self.at + 1) % window_len;
        self.since += 1;
        if (self.since < hop) return false;
        self.since = 0;
        var ordered: [window_len]f32 = undefined;
        for (0..window_len) |i| ordered[i] = self.window[(self.at + i) % window_len];
        if (detect(&ordered)) |f0| {
            const target = snap(f0, scale, key);
            const raw = std.math.clamp(target / f0, 0.5, 2.0);
            self.target_ratio = 1.0 + (raw - 1.0) * std.math.clamp(strength, 0.0, 1.0);
        } else {
            self.target_ratio = 1;
        }
        return true;
    }

    /// Eases the applied ratio toward the latest target, called once per
    /// output sample so the glide is a short fixed portamento.
    pub fn step(self: *Tuner) f32 {
        self.ratio += (self.target_ratio - self.ratio) * 0.002;
        return self.ratio;
    }
};

const t = std.testing;

fn fillTone(window: *[window_len]f32, hz: f32) void {
    for (window, 0..) |*v, i| v.* = 0.5 * @sin(2.0 * std.math.pi * hz * @as(f32, @floatFromInt(i)) / analysis_rate);
}

test "detect finds a tone's fundamental and rejects silence and noise" {
    var w: [window_len]f32 = undefined;
    fillTone(&w, 220.0);
    try t.expectApproxEqAbs(@as(f32, 220.0), detect(&w).?, 2.0);
    fillTone(&w, 440.0);
    try t.expectApproxEqAbs(@as(f32, 440.0), detect(&w).?, 3.0);
    w = @splat(0);
    try t.expectEqual(@as(?f32, null), detect(&w));
    var seed: u32 = 3;
    for (&w) |*v| {
        seed = seed *% 1664525 +% 1013904223;
        v.* = (@as(f32, @floatFromInt(seed >> 16)) / 65535.0 - 0.5);
    }
    try t.expectEqual(@as(?f32, null), detect(&w));
}

test "snap lands on the nearest scale note" {
    // 450 Hz is a flat A; chromatic and C major both snap it to A440.
    try t.expectApproxEqAbs(@as(f32, 440.0), snap(450.0, .chromatic, 0), 0.01);
    try t.expectApproxEqAbs(@as(f32, 440.0), snap(450.0, .major, 0), 0.01);
    // 466 Hz is A sharp: chromatic keeps it, C major has no A sharp and picks
    // a neighbour, A or B, both a semitone away.
    try t.expectApproxEqAbs(@as(f32, 466.16), snap(466.0, .chromatic, 0), 0.1);
    const major_pick = snap(466.0, .major, 0);
    try t.expect(@abs(major_pick - 440.0) < 0.1 or @abs(major_pick - 493.88) < 0.1);
    // In A minor, G sharp (415 Hz) is out and the nearest in-scale note is A or G.
    const snapped = snap(415.0, .minor, 9);
    try t.expect(@abs(snapped - 440.0) < 0.1 or @abs(snapped - 392.0) < 0.1);
    try t.expectEqual(@as(?Scale, .major), Scale.fromName("major"));
    try t.expectEqual(@as(?Scale, null), Scale.fromName("blues"));
}

test "the tuner pulls a detuned tone toward its note and leaves silence alone" {
    var tuner = Tuner{};
    // 450 Hz fed at the full 48 kHz rate: the tuner decimates to 24 kHz.
    var i: usize = 0;
    var analysed = false;
    while (i < 48000) : (i += 1) {
        const s = 0.5 * @sin(2.0 * std.math.pi * 450.0 * @as(f32, @floatFromInt(i)) / 48000.0);
        if (tuner.feed(s, .chromatic, 0, 1.0)) analysed = true;
    }
    try t.expect(analysed);
    try t.expectApproxEqAbs(@as(f32, 440.0 / 450.0), tuner.target_ratio, 0.01);
    // Half strength halves the correction.
    i = 0;
    while (i < 4096) : (i += 1) {
        const s = 0.5 * @sin(2.0 * std.math.pi * 450.0 * @as(f32, @floatFromInt(i)) / 48000.0);
        _ = tuner.feed(s, .chromatic, 0, 0.5);
    }
    try t.expectApproxEqAbs(@as(f32, 1.0 + (440.0 / 450.0 - 1.0) * 0.5), tuner.target_ratio, 0.01);
    // The applied ratio glides toward the target and silence resets it to one.
    var r: f32 = 1;
    for (0..4000) |_| r = tuner.step();
    try t.expect(r < 1.0 and r > tuner.target_ratio - 0.001);
    i = 0;
    while (i < 8192) : (i += 1) _ = tuner.feed(0, .chromatic, 0, 1.0);
    try t.expectEqual(@as(f32, 1.0), tuner.target_ratio);
}
