//! Temporal filtering for every landmark stream: a one-euro filter per
//! coordinate (a low-pass whose cutoff rises with speed, so a still face stops
//! jittering and a fast turn is not smeared), a velocity extrapolation ahead of
//! the tracked frame, and a hold that carries a subject through a dropped frame.

const std = @import("std");

/// The host-tunable filter contract, the POD that crosses the ABI as
/// goss_tracking_filter. Layout: 24 bytes, static-asserted below.
pub const Params = extern struct {
    /// The cutoff at rest in Hz. Lower is smoother and laggier.
    min_cutoff_hz: f32 = 1.0,
    /// How much speed raises the cutoff; higher follows fast motion sooner.
    beta: f32 = 5.0,
    /// The cutoff of the derivative's own low-pass, in Hz.
    derivative_cutoff_hz: f32 = 1.0,
    /// How far ahead of the tracked frame the output is extrapolated, in
    /// milliseconds, to cancel the tracker's latency. Zero predicts nothing.
    prediction_ms: f32 = 0,
    /// How long a lost subject is carried on its last predicted pose before
    /// it drops, in milliseconds, with its presence decaying over the window.
    hold_ms: f32 = 150,
    /// Zero bypasses the filter and the hold entirely.
    enabled: u32 = 1,

    pub fn finite(p: Params) bool {
        return std.math.isFinite(p.min_cutoff_hz) and std.math.isFinite(p.beta) and
            std.math.isFinite(p.derivative_cutoff_hz) and std.math.isFinite(p.prediction_ms) and
            std.math.isFinite(p.hold_ms);
    }

    /// The same contract clamped into its usable envelope, so a hostile or
    /// careless value never produces a NaN cutoff or a day-long hold.
    pub fn normalized(p: Params) Params {
        return .{
            .min_cutoff_hz = std.math.clamp(p.min_cutoff_hz, 0.01, 1000.0),
            .beta = std.math.clamp(p.beta, 0.0, 100.0),
            .derivative_cutoff_hz = std.math.clamp(p.derivative_cutoff_hz, 0.01, 1000.0),
            .prediction_ms = std.math.clamp(p.prediction_ms, 0.0, 200.0),
            .hold_ms = std.math.clamp(p.hold_ms, 0.0, 2000.0),
            .enabled = if (p.enabled != 0) 1 else 0,
        };
    }
};

comptime {
    std.debug.assert(@sizeOf(Params) == 24);
    std.debug.assert(@offsetOf(Params, "enabled") == 20);
}

/// A gap longer than this between samples reprimes the filter: the stream
/// stopped, and smoothing across the gap would drag the new pose toward a
/// stale one.
const reprime_gap_us: i64 = 1_000_000;

/// A landmark stream that moves more than this fraction of the frame between
/// two samples is a different subject in the slot, so the filter reprimes
/// instead of gliding the old one across the frame.
const jump_fraction: f32 = 0.25;

fn alphaFor(cutoff_hz: f32, dt_s: f32) f32 {
    const tau = 1.0 / (2.0 * std.math.pi * cutoff_hz);
    return 1.0 / (1.0 + tau / dt_s);
}

/// A filter over `n` coordinates sharing one clock, sized once at the type.
pub fn Stream(comptime n: usize) type {
    return struct {
        const Self = @This();

        x: [n]f32 = @splat(0),
        dx: [n]f32 = @splat(0),
        last_us: i64 = 0,
        primed: bool = false,

        pub fn reset(self: *Self) void {
            self.* = .{};
        }

        /// Filters `values` in place against the stream's history, then steps
        /// the history to this sample. `extent` is the frame's width in the
        /// stream's units: speed is read as frames per second so beta means the
        /// same for pixels and for a unit range, and a mean displacement past a
        /// quarter of it reprimes (zero: unit scale, no jump check). The first
        /// sample after a reset, a backwards clock or a long gap primes too.
        pub fn apply(self: *Self, values: *[n]f32, timestamp_us: i64, p: Params, extent: f32) void {
            if (p.enabled == 0) {
                self.prime(values, timestamp_us);
                return;
            }
            const gap = timestamp_us - self.last_us;
            if (!self.primed or gap <= 0 or gap > reprime_gap_us) {
                self.prime(values, timestamp_us);
                return;
            }
            if (extent > 0 and self.displacement(values) > extent * jump_fraction) {
                self.prime(values, timestamp_us);
                return;
            }
            const unit: f32 = if (extent > 0) extent else 1;
            const dt: f32 = @as(f32, @floatFromInt(gap)) / 1_000_000.0;
            const a_d = alphaFor(p.derivative_cutoff_hz, dt);
            for (values, &self.x, &self.dx) |*v, *xp, *dxp| {
                if (!std.math.isFinite(v.*)) {
                    v.* = xp.*;
                    continue;
                }
                const raw_dx = (v.* - xp.*) / dt;
                const dx_hat = dxp.* + a_d * (raw_dx - dxp.*);
                const cutoff = p.min_cutoff_hz + p.beta * @abs(dx_hat) / unit;
                const a = alphaFor(cutoff, dt);
                const x_hat = xp.* + a * (v.* - xp.*);
                xp.* = x_hat;
                dxp.* = dx_hat;
                v.* = x_hat;
            }
            self.last_us = timestamp_us;
        }

        /// Writes the stream extrapolated `seconds` past its last sample into
        /// `values`, along its filtered velocity.
        pub fn extrapolate(self: *const Self, values: *[n]f32, seconds: f32) void {
            for (values, self.x, self.dx) |*v, xp, dxp| v.* = xp + dxp * seconds;
        }

        /// The stream `prediction_ms` ahead of its last sample, or the last
        /// filtered values as they stand when prediction is off.
        pub fn predict(self: *const Self, values: *[n]f32, p: Params) void {
            self.extrapolate(values, if (p.enabled != 0) p.prediction_ms / 1000.0 else 0);
        }

        /// Mean absolute filtered speed over the coordinates, in units per
        /// second: how fast the stream is moving right now.
        pub fn speed(self: *const Self) f32 {
            var sum: f32 = 0;
            for (self.dx) |d| sum += @abs(d);
            return sum / @as(f32, @floatFromInt(n));
        }

        /// Mean absolute distance from the filtered state to `values`.
        fn displacement(self: *const Self, values: *const [n]f32) f32 {
            var sum: f32 = 0;
            for (values, self.x) |v, xp| {
                if (std.math.isFinite(v)) sum += @abs(v - xp);
            }
            return sum / @as(f32, @floatFromInt(n));
        }

        fn prime(self: *Self, values: *const [n]f32, timestamp_us: i64) void {
            for (values, &self.x) |v, *xp| xp.* = if (std.math.isFinite(v)) v else 0;
            self.dx = @splat(0);
            self.last_us = timestamp_us;
            self.primed = true;
        }
    };
}

/// The presence a subject lost at `lost_us` still reports at `now_us`, decayed
/// linearly from its last tracked value to the tracked floor over the hold
/// window, or null once the window has passed or holding is off. Ending at
/// the floor keeps a held subject present to the last tick, so it never flickers.
pub fn heldPresence(last_presence: f32, lost_us: i64, now_us: i64, p: Params, floor: f32) ?f32 {
    if (p.enabled == 0 or p.hold_ms <= 0) return null;
    const elapsed = now_us - lost_us;
    if (elapsed < 0) return null;
    const window_us: i64 = @intFromFloat(p.hold_ms * 1000.0);
    if (elapsed >= window_us) return null;
    const frac: f32 = @as(f32, @floatFromInt(elapsed)) / @as(f32, @floatFromInt(window_us));
    const top = @max(last_presence, floor);
    return top + (floor - top) * frac;
}

/// Seconds between two sample clocks, for an extrapolation over a hold.
pub fn secondsBetween(from_us: i64, to_us: i64) f32 {
    return @as(f32, @floatFromInt(@max(to_us - from_us, 0))) / 1_000_000.0;
}

const t = std.testing;

test "a still coordinate under jitter settles far below the input variance" {
    var s = Stream(1){};
    const p = Params{};
    var in_var: f32 = 0;
    var out_var: f32 = 0;
    var seed: u32 = 7;
    var clock: i64 = 0;
    var n: usize = 0;
    while (n < 200) : (n += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const jitter = (@as(f32, @floatFromInt(seed >> 16)) / 65535.0 - 0.5) * 0.02;
        var v = [1]f32{0.5 + jitter};
        clock += 33_333;
        s.apply(&v, clock, p, 0);
        if (n >= 50) {
            in_var += jitter * jitter;
            const d = v[0] - 0.5;
            out_var += d * d;
        }
    }
    try t.expect(out_var * 4 < in_var);
}

test "a fast sweep is followed within two frames of lag" {
    var s = Stream(1){};
    const p = Params{};
    var clock: i64 = 0;
    var n: usize = 0;
    var last_in: f32 = 0;
    var last_out: f32 = 0;
    while (n < 60) : (n += 1) {
        clock += 33_333;
        last_in = @as(f32, @floatFromInt(n)) * 0.02;
        var v = [1]f32{last_in};
        s.apply(&v, clock, p, 0);
        last_out = v[0];
    }
    // Two frames of the sweep is 0.04 of travel.
    try t.expect(last_in - last_out < 0.04);
    try t.expect(last_out <= last_in);
}

test "the filter is deterministic and disabled passes through" {
    var a = Stream(3){};
    var b = Stream(3){};
    const p = Params{};
    var clock: i64 = 0;
    var n: usize = 0;
    while (n < 20) : (n += 1) {
        clock += 16_667;
        const f: f32 = @floatFromInt(n);
        var va = [3]f32{ f * 0.1, @sin(f), 1.0 };
        var vb = va;
        a.apply(&va, clock, p, 0);
        b.apply(&vb, clock, p, 0);
        try t.expectEqualSlices(f32, &va, &vb);
    }
    var off = Stream(3){};
    var v = [3]f32{ 0.3, 0.6, 0.9 };
    off.apply(&v, 1000, .{ .enabled = 0 }, 0);
    v = .{ 0.9, 0.6, 0.3 };
    off.apply(&v, 2000, .{ .enabled = 0 }, 0);
    try t.expectEqualSlices(f32, &[3]f32{ 0.9, 0.6, 0.3 }, &v);
}

test "prediction extrapolates along the filtered velocity" {
    var s = Stream(1){};
    const p = Params{ .min_cutoff_hz = 1000, .beta = 0, .derivative_cutoff_hz = 1000, .prediction_ms = 100 };
    var clock: i64 = 0;
    var n: usize = 0;
    while (n < 10) : (n += 1) {
        clock += 100_000;
        var v = [1]f32{@as(f32, @floatFromInt(n)) * 0.1};
        s.apply(&v, clock, p, 0);
    }
    var ahead: [1]f32 = undefined;
    s.predict(&ahead, p);
    // Nine samples in, the stream sits at 0.9 moving 1.0/s; 100 ms ahead is 1.0.
    try t.expectApproxEqAbs(@as(f32, 1.0), ahead[0], 0.02);
    s.predict(&ahead, .{ .prediction_ms = 0 });
    try t.expectApproxEqAbs(@as(f32, 0.9), ahead[0], 0.001);
    s.extrapolate(&ahead, 0.5);
    try t.expectApproxEqAbs(@as(f32, 1.4), ahead[0], 0.02);
}

test "a long gap, a backwards clock, or a jump reprimes instead of dragging" {
    var s = Stream(1){};
    const p = Params{ .min_cutoff_hz = 0.1, .beta = 0 };
    var v = [1]f32{0.0};
    s.apply(&v, 1_000_000, p, 0);
    v = .{1.0};
    s.apply(&v, 1_033_333, p, 0);
    try t.expect(v[0] < 0.5);
    v = .{1.0};
    s.apply(&v, 5_000_000, p, 0);
    try t.expectEqual(@as(f32, 1.0), v[0]);
    v = .{0.0};
    s.apply(&v, 4_000_000, p, 0);
    try t.expectEqual(@as(f32, 0.0), v[0]);
    // A leap past a quarter of the extent is a new subject, taken as it stands.
    v = .{0.9};
    s.apply(&v, 4_033_333, p, 2.0);
    try t.expectEqual(@as(f32, 0.9), v[0]);
    v = .{0.95};
    s.apply(&v, 4_066_666, p, 2.0);
    try t.expect(v[0] < 0.95 and v[0] > 0.9);
}

test "speed is read in frames per second, so pixel streams smooth like unit ones" {
    var unit = Stream(1){};
    var pixels = Stream(1){};
    const p = Params{};
    var seed: u32 = 5;
    var clock: i64 = 0;
    var unit_var: f32 = 0;
    var px_var: f32 = 0;
    var n: usize = 0;
    while (n < 200) : (n += 1) {
        seed = seed *% 1664525 +% 1013904223;
        const jitter = (@as(f32, @floatFromInt(seed >> 16)) / 65535.0 - 0.5) * 0.02;
        clock += 33_333;
        var a = [1]f32{0.5 + jitter};
        var b = [1]f32{(0.5 + jitter) * 1280.0};
        unit.apply(&a, clock, p, 1.0);
        pixels.apply(&b, clock, p, 1280.0);
        if (n >= 50) {
            unit_var += (a[0] - 0.5) * (a[0] - 0.5);
            const d = b[0] / 1280.0 - 0.5;
            px_var += d * d;
        }
    }
    try t.expectApproxEqRel(unit_var, px_var, 0.01);
}

test "a non-finite sample is replaced by the last filtered value" {
    var s = Stream(1){};
    var v = [1]f32{0.4};
    s.apply(&v, 1000, .{}, 0);
    v = .{std.math.nan(f32)};
    s.apply(&v, 34_333, .{}, 0);
    try t.expectEqual(@as(f32, 0.4), v[0]);
}

test "held presence decays to the floor over the window and then drops" {
    const p = Params{ .hold_ms = 100 };
    try t.expectApproxEqAbs(@as(f32, 0.9), heldPresence(0.9, 0, 0, p, 0.5).?, 0.001);
    try t.expectApproxEqAbs(@as(f32, 0.7), heldPresence(0.9, 0, 50_000, p, 0.5).?, 0.001);
    try t.expect(heldPresence(0.9, 0, 99_000, p, 0.5).? >= 0.5);
    try t.expectEqual(@as(?f32, null), heldPresence(0.9, 0, 100_000, p, 0.5));
    try t.expectEqual(@as(?f32, null), heldPresence(0.9, 0, 50_000, .{ .enabled = 0 }, 0.5));
    try t.expectEqual(@as(?f32, null), heldPresence(0.9, 0, 50_000, .{ .hold_ms = 0 }, 0.5));
    try t.expectEqual(@as(?f32, null), heldPresence(0.9, 10, 5, p, 0.5));
    try t.expectApproxEqAbs(@as(f32, 0.05), secondsBetween(1_000_000, 1_050_000), 0.0001);
    try t.expectEqual(@as(f32, 0.0), secondsBetween(5, 1));
}

test "normalized clamps every field into its envelope" {
    const n = (Params{ .min_cutoff_hz = -1, .beta = 1e9, .derivative_cutoff_hz = 0, .prediction_ms = 5000, .hold_ms = -3, .enabled = 7 }).normalized();
    try t.expectEqual(@as(f32, 0.01), n.min_cutoff_hz);
    try t.expectEqual(@as(f32, 100.0), n.beta);
    try t.expectEqual(@as(f32, 0.01), n.derivative_cutoff_hz);
    try t.expectEqual(@as(f32, 200.0), n.prediction_ms);
    try t.expectEqual(@as(f32, 0.0), n.hold_ms);
    try t.expectEqual(@as(u32, 1), n.enabled);
    try t.expect(!(Params{ .beta = std.math.nan(f32) }).finite());
}
