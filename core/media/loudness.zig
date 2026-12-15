//! Programme loudness by ITU-R BS.1770: K-weight each channel, mean-square it
//! over 400 ms blocks, gate the quiet ones away, and report the rest in LUFS.
//! EBU R128 is the same measurement with a target and a tolerance, so the
//! normalisation offset a caller needs is a subtraction, not another pass.

const std = @import("std");

/// R128's programme target. A caller normalising to it subtracts the measured
/// integrated loudness from this.
pub const r128_target_lufs: f64 = -23.0;

/// The absolute gate, below which a block is not programme at all.
pub const absolute_gate_lufs: f64 = -70.0;

/// How far below the ungated mean a block has to sit to be dropped.
pub const relative_gate_db: f64 = -10.0;

/// BS.1770's channel weights, in the order a caller hands channels over.
/// Front pairs count once; the surrounds count for more, which is the whole
/// of what the weighting does.
pub fn channelWeight(channel: usize, channels: usize) f64 {
    if (channels >= 5 and (channel == 3 or channel == 4)) return 1.41;
    return 1.0;
}

/// One biquad in direct form 1, which is the form the specification's own
/// coefficients are written in.
pub const Biquad = struct {
    b: [3]f64,
    a: [2]f64,
    x: [2]f64 = .{ 0, 0 },
    y: [2]f64 = .{ 0, 0 },

    pub fn reset(self: *Biquad) void {
        self.x = .{ 0, 0 };
        self.y = .{ 0, 0 };
    }

    pub fn step(self: *Biquad, sample: f64) f64 {
        const out = self.b[0] * sample + self.b[1] * self.x[0] + self.b[2] * self.x[1] - self.a[0] * self.y[0] - self.a[1] * self.y[1];
        // Written through temporaries: an array literal that reads the field it
        // is assigned to is built in place, so the second element would take
        // the value the first was just given.
        const last_x = self.x[0];
        const last_y = self.y[0];
        self.x = .{ sample, last_x };
        self.y = .{ out, last_y };
        return out;
    }
};

/// The high-frequency shelf of the K weighting: the head's own response, which
/// the specification states as an analog prototype and a bilinear transform.
pub fn shelf(rate: f64) Biquad {
    const f0: f64 = 1681.974450955533;
    const gain_db: f64 = 3.999843853973347;
    const q: f64 = 0.7071752369554196;

    const k = @tan(std.math.pi * f0 / rate);
    const vh = std.math.pow(f64, 10.0, gain_db / 20.0);
    const vb = std.math.pow(f64, vh, 0.4996667741545416);
    const denom = 1.0 + k / q + k * k;
    return .{
        .b = .{
            (vh + vb * k / q + k * k) / denom,
            2.0 * (k * k - vh) / denom,
            (vh - vb * k / q + k * k) / denom,
        },
        .a = .{
            2.0 * (k * k - 1.0) / denom,
            (1.0 - k / q + k * k) / denom,
        },
    };
}

/// The low-frequency cut of the K weighting, which keeps rumble out of the
/// measurement.
pub fn highPass(rate: f64) Biquad {
    const f0: f64 = 38.13547087602444;
    const q: f64 = 0.5003270373238773;
    const k = @tan(std.math.pi * f0 / rate);
    const denom = 1.0 + k / q + k * k;
    return .{
        .b = .{ 1.0, -2.0, 1.0 },
        .a = .{
            2.0 * (k * k - 1.0) / denom,
            (1.0 - k / q + k * k) / denom,
        },
    };
}

fn blockLoudness(mean_square: f64) f64 {
    if (mean_square <= 0) return -std.math.inf(f64);
    return -0.691 + 10.0 * std.math.log10(mean_square);
}

/// What one measurement answers. Momentary is the loudest 400 ms block, short
/// term the loudest 3 s window, integrated the gated mean of the whole.
pub const Measured = struct {
    integrated_lufs: f64,
    momentary_lufs: f64,
    short_term_lufs: f64,
    /// The largest absolute sample seen, in dBFS. Sample peak, not true peak:
    /// an inter-sample peak needs oversampling this does not do.
    sample_peak_dbfs: f64,
};

/// Measures interleaved float samples. `channels` is how many are interleaved;
/// `frames` is how many samples each channel carries.
///
/// The caller owns no state: the measurement is a pure function of the buffer,
/// so the same audio measured twice answers twice the same.
pub fn measure(gpa: std.mem.Allocator, samples: []const f32, channels: usize, rate: u32) !Measured {
    if (channels == 0 or rate == 0) return error.BadInput;
    const frames = samples.len / channels;
    const block_frames = @max(rate * 400 / 1000, 1);
    const step_frames = @max(block_frames / 4, 1);

    var filters = try gpa.alloc([2]Biquad, channels);
    defer gpa.free(filters);
    for (filters) |*pair| pair.* = .{ shelf(@floatFromInt(rate)), highPass(@floatFromInt(rate)) };

    // One weighted square per frame, so a block mean is a window over this.
    var squares = try gpa.alloc(f64, frames);
    defer gpa.free(squares);

    var peak: f64 = 0;
    for (0..frames) |frame| {
        var sum: f64 = 0;
        for (0..channels) |channel| {
            const raw: f64 = samples[frame * channels + channel];
            peak = @max(peak, @abs(raw));
            const weighted = filters[channel][1].step(filters[channel][0].step(raw));
            sum += channelWeight(channel, channels) * weighted * weighted;
        }
        squares[frame] = sum;
    }

    var blocks: std.ArrayList(f64) = .empty;
    defer blocks.deinit(gpa);
    var start: usize = 0;
    while (start + block_frames <= frames) : (start += step_frames) {
        var sum: f64 = 0;
        for (squares[start .. start + block_frames]) |square| sum += square;
        try blocks.append(gpa, sum / @as(f64, @floatFromInt(block_frames)));
    }

    var momentary: f64 = -std.math.inf(f64);
    for (blocks.items) |mean_square| momentary = @max(momentary, blockLoudness(mean_square));

    // Short term is the same mean over three seconds rather than four hundred
    // milliseconds, which is seven and a half blocks of the step above.
    const short_blocks = @max(3000 / 100, 1);
    var short_term: f64 = -std.math.inf(f64);
    if (blocks.items.len >= short_blocks) {
        var at: usize = 0;
        while (at + short_blocks <= blocks.items.len) : (at += 1) {
            var sum: f64 = 0;
            for (blocks.items[at .. at + short_blocks]) |mean_square| sum += mean_square;
            short_term = @max(short_term, blockLoudness(sum / @as(f64, @floatFromInt(short_blocks))));
        }
    }

    // The two gates: anything below absolute silence is not programme, and
    // anything ten decibels under what remains is background.
    var kept: f64 = 0;
    var kept_count: usize = 0;
    for (blocks.items) |mean_square| {
        if (blockLoudness(mean_square) <= absolute_gate_lufs) continue;
        kept += mean_square;
        kept_count += 1;
    }
    var integrated: f64 = -std.math.inf(f64);
    if (kept_count > 0) {
        const relative = blockLoudness(kept / @as(f64, @floatFromInt(kept_count))) + relative_gate_db;
        var gated: f64 = 0;
        var gated_count: usize = 0;
        for (blocks.items) |mean_square| {
            const level = blockLoudness(mean_square);
            if (level <= absolute_gate_lufs or level <= relative) continue;
            gated += mean_square;
            gated_count += 1;
        }
        if (gated_count > 0) integrated = blockLoudness(gated / @as(f64, @floatFromInt(gated_count)));
    }

    return .{
        .integrated_lufs = integrated,
        .momentary_lufs = momentary,
        .short_term_lufs = short_term,
        .sample_peak_dbfs = if (peak > 0) 20.0 * std.math.log10(peak) else -std.math.inf(f64),
    };
}

/// The gain, in decibels, that moves a measured programme onto a target.
pub fn gainToTarget(measured: f64, target_lufs: f64) f64 {
    if (!std.math.isFinite(measured)) return 0;
    return target_lufs - measured;
}

const t = std.testing;

fn sine(gpa: std.mem.Allocator, hz: f64, amplitude: f64, seconds: f64, channels: usize, rate: u32) ![]f32 {
    const frames: usize = @intFromFloat(seconds * @as(f64, @floatFromInt(rate)));
    const out = try gpa.alloc(f32, frames * channels);
    for (0..frames) |frame| {
        const value = amplitude * @sin(2.0 * std.math.pi * hz * @as(f64, @floatFromInt(frame)) / @as(f64, @floatFromInt(rate)));
        for (0..channels) |channel| out[frame * channels + channel] = @floatCast(value);
    }
    return out;
}

test "the K weighting matches the coefficients the specification prints at 48 kHz" {
    const s = shelf(48_000);
    try t.expectApproxEqAbs(@as(f64, 1.53512485958697), s.b[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, -2.69169618940638), s.b[1], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 1.19839281085285), s.b[2], 1e-9);
    try t.expectApproxEqAbs(@as(f64, -1.69065929318241), s.a[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.73248077421585), s.a[1], 1e-9);

    const h = highPass(48_000);
    try t.expectApproxEqAbs(@as(f64, -1.99004745483398), h.a[0], 1e-8);
    try t.expectApproxEqAbs(@as(f64, 0.99007225036621), h.a[1], 1e-8);
}

test "a 1 kHz tone reads the level the specification says it does" {
    const gpa = t.allocator;
    // A mono tone at minus twenty decibels full scale reads minus 23.0 LUFS:
    // minus 23.7 for the level, and the weighting's own 0.7 decibels at one
    // kilohertz. The same tone in both channels of a stereo pair reads three
    // decibels louder, because the weighting sums the channels.
    const mono = try sine(gpa, 1000, 0.1, 5, 1, 48_000);
    defer gpa.free(mono);
    const mono_read = try measure(gpa, mono, 1, 48_000);
    try t.expectApproxEqAbs(@as(f64, -23.00), mono_read.integrated_lufs, 0.1);
    try t.expectApproxEqAbs(@as(f64, -20.0), mono_read.sample_peak_dbfs, 0.1);

    const stereo = try sine(gpa, 1000, 0.1, 5, 2, 48_000);
    defer gpa.free(stereo);
    const stereo_read = try measure(gpa, stereo, 2, 48_000);
    try t.expectApproxEqAbs(@as(f64, -19.99), stereo_read.integrated_lufs, 0.1);
    try t.expectApproxEqAbs(stereo_read.integrated_lufs, stereo_read.momentary_lufs, 0.2);
    try t.expectApproxEqAbs(stereo_read.integrated_lufs, stereo_read.short_term_lufs, 0.2);
}

test "silence between passages does not pull the programme down" {
    const gpa = t.allocator;
    const rate: u32 = 48_000;
    const tone = try sine(gpa, 1000, 0.1, 4, 1, rate);
    defer gpa.free(tone);

    const quiet_frames = rate * 4;
    const mixed = try gpa.alloc(f32, tone.len + quiet_frames);
    defer gpa.free(mixed);
    @memcpy(mixed[0..tone.len], tone);
    @memset(mixed[tone.len..], 0);

    const read = try measure(gpa, mixed, 1, rate);
    // Without gating, half an hour of silence would read as half the loudness.
    try t.expectApproxEqAbs(@as(f64, -23.00), read.integrated_lufs, 0.2);
}

test "the gain to a target is the distance to it, and silence asks for none" {
    try t.expectApproxEqAbs(@as(f64, 3.0), gainToTarget(-26.0, r128_target_lufs), 0.0001);
    try t.expectEqual(@as(f64, 0), gainToTarget(-std.math.inf(f64), r128_target_lufs));

    const gpa = t.allocator;
    const quiet = try gpa.alloc(f32, 48_000);
    defer gpa.free(quiet);
    @memset(quiet, 0);
    const read = try measure(gpa, quiet, 1, 48_000);
    try t.expect(!std.math.isFinite(read.integrated_lufs));
}

test "a rate other than forty-eight thousand measures the same tone the same" {
    const gpa = t.allocator;
    const at_44 = try sine(gpa, 1000, 0.1, 5, 1, 44_100);
    defer gpa.free(at_44);
    const read = try measure(gpa, at_44, 1, 44_100);
    try t.expectApproxEqAbs(@as(f64, -23.00), read.integrated_lufs, 0.15);
}
