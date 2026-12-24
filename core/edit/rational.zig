//! Exact time for an edit. A frame at 29.97 is 1001/30000 of a second and no
//! binary float holds it, so every edit time here is an integer pair and every
//! operation that could overflow says so rather than wrapping.

const std = @import("std");

const t = std.testing;

pub const Error = error{ Overflow, BadRate };

/// A time in seconds as value over rate. The rate is the clock it was counted
/// against: frames a second for a project, samples a second for audio.
pub const Time = struct {
    value: i64,
    rate: i64,

    pub fn init(value: i64, rate: i64) Error!Time {
        if (rate <= 0) return error.BadRate;
        return .{ .value = value, .rate = rate };
    }

    pub fn zero(rate: i64) Error!Time {
        return init(0, rate);
    }

    pub fn isZero(self: Time) bool {
        return self.value == 0;
    }

    /// The same instant counted against another clock, rounded to nearest and
    /// away from zero on a tie. Rounding is named because a time that cannot
    /// be held exactly must land somewhere a reader can predict.
    pub fn at(self: Time, rate: i64) Error!Time {
        if (rate <= 0) return error.BadRate;
        if (rate == self.rate) return self;
        const scaled = try mul(self.value, rate);
        const half = @divTrunc(self.rate, 2);
        const toward = if (scaled >= 0) half else -half;
        const sum = try add(scaled, toward);
        return .{ .value = @divTrunc(sum, self.rate), .rate = rate };
    }

    /// Whole units of `rate` that have elapsed, which is the frame a time
    /// falls in rather than the frame it rounds to.
    pub fn floorAt(self: Time, rate: i64) Error!i64 {
        if (rate <= 0) return error.BadRate;
        const scaled = try mul(self.value, rate);
        return @divFloor(scaled, self.rate);
    }

    pub fn add_(self: Time, other: Time) Error!Time {
        const common = try commonRate(self, other);
        const a = try self.at(common);
        const b = try other.at(common);
        return .{ .value = try add(a.value, b.value), .rate = common };
    }

    pub fn sub(self: Time, other: Time) Error!Time {
        const common = try commonRate(self, other);
        const a = try self.at(common);
        const b = try other.at(common);
        return .{ .value = try add(a.value, try negate(b.value)), .rate = common };
    }

    pub fn order(self: Time, other: Time) Error!std.math.Order {
        const left = try mul(self.value, other.rate);
        const right = try mul(other.value, self.rate);
        return std.math.order(left, right);
    }

    pub fn lessThan(self: Time, other: Time) Error!bool {
        return (try self.order(other)) == .lt;
    }

    /// Seconds as a float, for a caller that draws rather than decides. No
    /// arithmetic here reads it back.
    pub fn seconds(self: Time) f64 {
        return @as(f64, @floatFromInt(self.value)) / @as(f64, @floatFromInt(self.rate));
    }
};

/// Where a frame begins on its own clock: frame n at n/rate exactly.
pub fn frameStart(index: i64, rate: i64) Error!Time {
    return Time.init(index, rate);
}

fn commonRate(a: Time, b: Time) Error!i64 {
    if (a.rate == b.rate) return a.rate;
    const g = gcd(a.rate, b.rate);
    return mul(@divTrunc(a.rate, g), b.rate);
}

fn gcd(a: i64, b: i64) i64 {
    var x = if (a < 0) -a else a;
    var y = if (b < 0) -b else b;
    while (y != 0) {
        const next = @mod(x, y);
        x = y;
        y = next;
    }
    return if (x == 0) 1 else x;
}

fn mul(a: i64, b: i64) Error!i64 {
    const product = @mulWithOverflow(a, b);
    if (product[1] != 0) return error.Overflow;
    return product[0];
}

fn add(a: i64, b: i64) Error!i64 {
    const sum = @addWithOverflow(a, b);
    if (sum[1] != 0) return error.Overflow;
    return sum[0];
}

fn negate(a: i64) Error!i64 {
    if (a == std.math.minInt(i64)) return error.Overflow;
    return -a;
}

/// Half-open: `start` is inside, `end` is not. A range of no length holds
/// nothing, which is what lets ranges sit end to end without overlapping.
pub const Range = struct {
    start: Time,
    end: Time,

    pub fn init(start: Time, end: Time) Error!Range {
        if (try end.lessThan(start)) return error.Overflow;
        return .{ .start = start, .end = end };
    }

    pub fn fromLength(start: Time, length: Time) Error!Range {
        return init(start, try start.add_(length));
    }

    pub fn duration(self: Range) Error!Time {
        return self.end.sub(self.start);
    }

    pub fn holds(self: Range, at_time: Time) Error!bool {
        if (try at_time.lessThan(self.start)) return false;
        return try at_time.lessThan(self.end);
    }

    pub fn overlaps(self: Range, other: Range) Error!bool {
        if (!try self.start.lessThan(other.end)) return false;
        return try other.start.lessThan(self.end);
    }
};

test "a time converts between clocks without drifting off the frame it names" {
    const at_30 = try Time.init(3, 30);
    try t.expectEqual(@as(i64, 100), (try at_30.at(1000)).value);

    // 29.97: frame 1001 begins at exactly 1001 * 1001/30000 seconds, and the
    // float a reader would reach for lands elsewhere.
    const drop = try Time.init(1001, 30000);
    try t.expectEqual(@as(i64, 1001), drop.value);
    try t.expectEqual(@as(i64, 30000), drop.rate);
    const in_ms = try drop.at(1000);
    try t.expectEqual(@as(i64, 33), in_ms.value);
    try t.expectEqual(@as(i64, 0), (try Time.init(1, 30)).floorAt(10));
}

test "a clock that is not a clock, and arithmetic that would wrap, are refused" {
    try t.expectError(error.BadRate, Time.init(1, 0));
    try t.expectError(error.BadRate, Time.init(1, -30));
    const huge = try Time.init(std.math.maxInt(i64), 1);
    try t.expectError(error.Overflow, huge.at(2));
    try t.expectError(error.Overflow, huge.add_(huge));
}

test "ranges sit end to end without overlapping or losing the instant between" {
    const first = try Range.init(try Time.init(0, 30), try Time.init(30, 30));
    const second = try Range.init(try Time.init(30, 30), try Time.init(60, 30));
    try t.expect(!try first.overlaps(second));
    // The instant the first ends is the instant the second holds, and only one
    // of them holds it.
    try t.expect(!try first.holds(try Time.init(30, 30)));
    try t.expect(try second.holds(try Time.init(30, 30)));
    try t.expectEqual(@as(i64, 30), (try first.duration()).value);

    // Clocks need not match to compare.
    try t.expect(try first.overlaps(try Range.init(try Time.init(500, 1000), try Time.init(1500, 1000))));
    try t.expectError(error.Overflow, Range.init(try Time.init(30, 30), try Time.init(0, 30)));
}
