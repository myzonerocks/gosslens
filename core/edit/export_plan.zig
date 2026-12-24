//! What an export walks: the exact instants a file's frames land on, and the
//! samples that belong beside them. A rate like 30000/1001 has no exact
//! decimal, so every instant here is a rational and a frame index maps to one
//! without drift, however long the reel runs.

const std = @import("std");
const rational = @import("rational.zig");
const plan_mod = @import("plan.zig");

pub const Error = rational.Error || error{BadCadence};

/// A frame rate as it is written, not as it rounds: 30000/1001 rather than
/// 29.97.
pub const Cadence = struct {
    numerator: i64,
    denominator: i64 = 1,

    pub const film: Cadence = .{ .numerator = 24 };
    pub const ntsc: Cadence = .{ .numerator = 30_000, .denominator = 1001 };
    pub const ntsc_film: Cadence = .{ .numerator = 24_000, .denominator = 1001 };
    pub const pal: Cadence = .{ .numerator = 25 };
    pub const sixty: Cadence = .{ .numerator = 60 };

    pub fn valid(self: Cadence) bool {
        return self.numerator > 0 and self.denominator > 0;
    }

    /// The instant frame `index` opens on. Exact: the hundredth frame of a
    /// 30000/1001 export is 100 x 1001 / 30000 of a second, not a float that
    /// drifted a hundred times.
    pub fn timeOf(self: Cadence, index: i64) Error!rational.Time {
        if (!self.valid()) return error.BadCadence;
        return rational.Time.init(try mulChecked(index, self.denominator), self.numerator);
    }

    /// Which frame an instant falls in, which is the frame a seek lands on.
    pub fn frameAt(self: Cadence, when: rational.Time) Error!i64 {
        if (!self.valid()) return error.BadCadence;
        const scaled = try when.at(self.numerator);
        return @divFloor(scaled.value, self.denominator);
    }
};

fn mulChecked(a: i64, b: i64) rational.Error!i64 {
    const result = @mulWithOverflow(a, b);
    if (result[1] != 0) return error.Overflow;
    return result[0];
}

/// What one export covers: how many frames, how many audio samples, and the
/// instant each frame opens on.
pub const Walk = struct {
    cadence: Cadence,
    sample_rate: i64,
    frames: i64,
    duration: rational.Time,

    pub fn timeOf(self: Walk, index: i64) Error!rational.Time {
        return self.cadence.timeOf(index);
    }

    /// The first sample that belongs to frame `index`, so audio and video are
    /// placed against one clock rather than two that drift apart.
    pub fn sampleOf(self: Walk, index: i64) Error!i64 {
        const when = try self.cadence.timeOf(index);
        return when.floorAt(self.sample_rate);
    }

    /// How many samples the whole export carries.
    pub fn samples(self: Walk) Error!i64 {
        return self.duration.floorAt(self.sample_rate);
    }
};

/// The walk a reel of this length exports as. A reel whose duration does not
/// land on a frame boundary carries the frame it is inside: a file ends on a
/// whole frame, never on a fraction of one.
pub fn walk(duration: rational.Time, cadence: Cadence, sample_rate: i64) Error!Walk {
    if (!cadence.valid()) return error.BadCadence;
    if (sample_rate <= 0) return error.BadRate;
    const scaled = try duration.at(cadence.numerator);
    const whole = @divFloor(scaled.value, cadence.denominator);
    const exact = try cadence.timeOf(whole);
    const frames = if (try exact.order(duration) == .lt) whole + 1 else whole;
    return .{
        .cadence = cadence,
        .sample_rate = sample_rate,
        .frames = @max(frames, 0),
        .duration = duration,
    };
}

/// The walk a plan exports as, on the plan's own microsecond clock.
pub fn forPlan(plan: plan_mod.Plan, cadence: Cadence, sample_rate: i64) Error!Walk {
    return walk(try rational.Time.init(plan.duration_us, 1_000_000), cadence, sample_rate);
}

const t = std.testing;

test "a frame lands where the rate says, not where a float drifts to" {
    const hundred = try Cadence.ntsc.timeOf(100);
    try t.expectEqual(@as(i64, 100 * 1001), hundred.value);
    try t.expectEqual(@as(i64, 30_000), hundred.rate);

    // An hour of 30000/1001 covers 107893 frames: the last one opens inside
    // the hour and runs past its end, which is what a whole frame means.
    const hour = try rational.Time.init(3600, 1);
    const held = try walk(hour, Cadence.ntsc, 48_000);
    try t.expectEqual(@as(i64, 107_893), held.frames);
    const last = try held.timeOf(held.frames - 1);
    try t.expect(try last.order(hour) == .lt);
    const past = try held.timeOf(held.frames);
    try t.expect(try past.order(hour) != .lt);
}

test "a seek lands in the frame that holds it" {
    try t.expectEqual(@as(i64, 0), try Cadence.ntsc.frameAt(try rational.Time.init(0, 1000)));
    // Just before the second frame opens is still the first.
    try t.expectEqual(@as(i64, 0), try Cadence.ntsc.frameAt(try rational.Time.init(33, 1000)));
    try t.expectEqual(@as(i64, 1), try Cadence.ntsc.frameAt(try rational.Time.init(34, 1000)));
    try t.expectEqual(@as(i64, 24), try Cadence.film.frameAt(try rational.Time.init(1, 1)));
}

test "a reel that does not end on a frame boundary still ends on a whole frame" {
    // Half a frame past frame ten at twenty-five a second.
    const duration = try rational.Time.init(10 * 40 + 20, 1000);
    const held = try walk(duration, Cadence.pal, 48_000);
    try t.expectEqual(@as(i64, 11), held.frames);

    // Exactly on a boundary carries no extra frame.
    const exact = try walk(try rational.Time.init(400, 1000), Cadence.pal, 48_000);
    try t.expectEqual(@as(i64, 10), exact.frames);
}

test "audio is placed against the same clock the frames are" {
    const held = try walk(try rational.Time.init(2, 1), Cadence.ntsc, 48_000);
    try t.expectEqual(@as(i64, 0), try held.sampleOf(0));
    // Frame thirty of 30000/1001 opens at 1001/1000 of a second, which is
    // sample 48048 and not sample 48000.
    try t.expectEqual(@as(i64, 48_048), try held.sampleOf(30));
    try t.expectEqual(@as(i64, 96_000), try held.samples());
}

test "a plan exports at the cadence it is given" {
    const held = try forPlan(.{ .duration_us = 1_000_000 }, Cadence.sixty, 48_000);
    try t.expectEqual(@as(i64, 60), held.frames);
    try t.expectEqual(@as(i64, 48_000), try held.samples());

    try t.expectError(error.BadCadence, forPlan(.{ .duration_us = 1_000_000 }, .{ .numerator = 0 }, 48_000));
    try t.expectError(error.BadRate, forPlan(.{ .duration_us = 1_000_000 }, Cadence.pal, 0));
}

test "a cadence that would overflow says so rather than wrapping" {
    try t.expectError(error.Overflow, Cadence.ntsc.timeOf(std.math.maxInt(i64) / 2));
}
