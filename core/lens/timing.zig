//! Animation timing and easing, by the W3C profile rather than by whatever a
//! caller's loop did. A delay, a duration, iterations, a direction and a fill
//! turn a time into a progress; an easing function turns that progress into
//! the one a value is read at.

const std = @import("std");

/// CSS Easing Level 1: the linear and cubic Bezier families, and the step
/// family. The named keywords are cubic Beziers with the control points the
/// specification fixes.
pub const Easing = union(enum) {
    linear,
    /// Control points of the two interior knots; the ends are fixed at 0 and 1.
    cubic: struct { x1: f32, y1: f32, x2: f32, y2: f32 },
    /// A staircase: how many steps, and whether the jump happens at the start
    /// of each step, at the end, at both ends, or at neither.
    steps: struct { count: u32, position: StepPosition = .end },

    pub const ease: Easing = .{ .cubic = .{ .x1 = 0.25, .y1 = 0.1, .x2 = 0.25, .y2 = 1.0 } };
    pub const ease_in: Easing = .{ .cubic = .{ .x1 = 0.42, .y1 = 0, .x2 = 1, .y2 = 1 } };
    pub const ease_out: Easing = .{ .cubic = .{ .x1 = 0, .y1 = 0, .x2 = 0.58, .y2 = 1 } };
    pub const ease_in_out: Easing = .{ .cubic = .{ .x1 = 0.42, .y1 = 0, .x2 = 0.58, .y2 = 1 } };
};

pub const StepPosition = enum(u8) { start = 0, end = 1, jump_both = 2, jump_none = 3 };

/// Which way an iteration runs, per Web Animations.
pub const Direction = enum(u8) { normal = 0, reverse = 1, alternate = 2, alternate_reverse = 3 };

/// What is shown outside the active interval.
pub const Fill = enum(u8) { none = 0, forwards = 1, backwards = 2, both = 3 };

/// One animation's timing. Durations are microseconds, which is the clock the
/// engine counts in; iterations may be fractional, and zero means none.
pub const Timing = struct {
    delay_us: i64 = 0,
    duration_us: i64 = 0,
    end_delay_us: i64 = 0,
    iterations: f32 = 1,
    direction: Direction = .normal,
    fill: Fill = .none,
    easing: Easing = .linear,
};

/// What a time resolves to: whether the animation applies at all, and the
/// eased progress to read a value at when it does.
pub const Resolved = struct {
    /// False outside the active interval with no fill to cover it, which means
    /// a caller leaves the value alone rather than writing a default over it.
    applies: bool,
    progress: f32 = 0,
    /// Which iteration the time fell in, which a caller needs when a value
    /// accumulates rather than repeating.
    iteration: u32 = 0,
};

fn bezierAxis(p1: f32, p2: f32, at_t: f32) f32 {
    const u = 1 - at_t;
    return 3 * u * u * at_t * p1 + 3 * u * at_t * at_t * p2 + at_t * at_t * at_t;
}

/// Solves x(t) = progress for t, then reads y(t). Newton first, bisection
/// where the curve is flat enough that Newton does not move.
fn cubicAt(x1: f32, y1: f32, x2: f32, y2: f32, progress: f32) f32 {
    const target = std.math.clamp(progress, 0, 1);
    if (target <= 0 or target >= 1) return target;

    var guess = target;
    var iteration: usize = 0;
    while (iteration < 8) : (iteration += 1) {
        const x = bezierAxis(x1, x2, guess) - target;
        if (@abs(x) < 1e-5) return bezierAxis(y1, y2, guess);
        const u = 1 - guess;
        const slope = 3 * u * u * x1 + 6 * u * guess * (x2 - x1) + 3 * guess * guess * (1 - x2);
        if (@abs(slope) < 1e-6) break;
        guess -= x / slope;
    }

    var low: f32 = 0;
    var high: f32 = 1;
    guess = target;
    iteration = 0;
    while (iteration < 32) : (iteration += 1) {
        const x = bezierAxis(x1, x2, guess);
        if (@abs(x - target) < 1e-5) break;
        if (x < target) low = guess else high = guess;
        guess = (low + high) / 2;
    }
    return bezierAxis(y1, y2, guess);
}

/// The eased progress for a linear one.
pub fn ease(easing: Easing, progress: f32) f32 {
    const p = std.math.clamp(progress, 0, 1);
    return switch (easing) {
        .linear => p,
        .cubic => |c| cubicAt(c.x1, c.y1, c.x2, c.y2, p),
        .steps => |s| blk: {
            const count: f32 = @floatFromInt(@max(s.count, 1));
            const raised: f32 = switch (s.position) {
                .start, .jump_both => 1,
                .end, .jump_none => 0,
            };
            const divisor: f32 = switch (s.position) {
                .jump_both => count + 1,
                .jump_none => count - 1,
                else => count,
            };
            const step = @floor(p * count);
            const held = @min(step + raised, divisor);
            break :blk std.math.clamp(if (divisor <= 0) 0 else held / divisor, 0, 1);
        },
    };
}

/// Resolves a time against a timing. `local_us` is measured from the start of
/// the animation, delay included.
pub fn at(timing: Timing, local_us: i64) Resolved {
    const duration = @max(timing.duration_us, 0);
    const iterations = if (timing.iterations < 0 or !std.math.isFinite(timing.iterations)) 0 else timing.iterations;
    const active: i64 = @intFromFloat(@as(f64, @floatFromInt(duration)) * @as(f64, iterations));
    const start = timing.delay_us;
    const finish = start + active;

    const before = local_us < start;
    const after = local_us >= finish;
    if (before and !(timing.fill == .backwards or timing.fill == .both)) return .{ .applies = false };
    if (after and !(timing.fill == .forwards or timing.fill == .both)) return .{ .applies = false };
    if (duration == 0 or iterations == 0) {
        // Nothing runs, so the fill decides and the progress is an endpoint.
        const held: f32 = if (after) 1 else 0;
        return .{ .applies = true, .progress = ease(timing.easing, held), .iteration = 0 };
    }

    const held_us = std.math.clamp(local_us - start, 0, active);
    const overall = @as(f64, @floatFromInt(held_us)) / @as(f64, @floatFromInt(duration));
    var iteration: u32 = @intFromFloat(@floor(@min(overall, @as(f64, iterations))));
    var fraction: f32 = @floatCast(overall - @floor(overall));
    // The end of the last iteration belongs to that iteration, not to the one
    // after it, which is what makes a fill show the finished value.
    if (after or overall >= @as(f64, iterations)) {
        const whole = @floor(@as(f64, iterations));
        iteration = @intFromFloat(@max(whole - if (iterations == whole) @as(f64, 1) else 0, 0));
        fraction = if (iterations == whole) 1 else @floatCast(@as(f64, iterations) - whole);
    }

    const reversed = switch (timing.direction) {
        .normal => false,
        .reverse => true,
        .alternate => iteration % 2 == 1,
        .alternate_reverse => iteration % 2 == 0,
    };
    const directed = if (reversed) 1 - fraction else fraction;
    return .{ .applies = true, .progress = ease(timing.easing, directed), .iteration = iteration };
}

const t = std.testing;

test "the named curves are the control points the specification fixes" {
    // Halfway through, ease is ahead of linear and ease-in is behind it.
    try t.expect(ease(Easing.ease, 0.5) > 0.5);
    try t.expect(ease(Easing.ease_in, 0.5) < 0.5);
    try t.expect(ease(Easing.ease_out, 0.5) > 0.5);
    try t.expectApproxEqAbs(@as(f32, 0.5), ease(Easing.ease_in_out, 0.5), 0.01);

    // Every easing is pinned at both ends, whatever it does between them.
    for ([_]Easing{ .linear, Easing.ease, Easing.ease_in, Easing.ease_out, Easing.ease_in_out }) |easing| {
        try t.expectApproxEqAbs(@as(f32, 0), ease(easing, 0), 0.0001);
        try t.expectApproxEqAbs(@as(f32, 1), ease(easing, 1), 0.0001);
    }
}

test "a staircase jumps where its position says" {
    const end: Easing = .{ .steps = .{ .count = 4, .position = .end } };
    try t.expectApproxEqAbs(@as(f32, 0), ease(end, 0.1), 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.25), ease(end, 0.3), 0.0001);
    try t.expectApproxEqAbs(@as(f32, 1), ease(end, 1), 0.0001);

    const start: Easing = .{ .steps = .{ .count = 4, .position = .start } };
    try t.expectApproxEqAbs(@as(f32, 0.25), ease(start, 0.1), 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.5), ease(start, 0.3), 0.0001);

    // Jump-both reaches neither end mid-run, and jump-none reaches both.
    const both: Easing = .{ .steps = .{ .count = 4, .position = .jump_both } };
    try t.expect(ease(both, 0.1) > 0 and ease(both, 0.1) < 0.25);
    const none: Easing = .{ .steps = .{ .count = 4, .position = .jump_none } };
    try t.expectApproxEqAbs(@as(f32, 0), ease(none, 0.1), 0.0001);
    try t.expectApproxEqAbs(@as(f32, 1), ease(none, 0.9), 0.0001);
}

test "a delay holds the animation off, and a fill decides what shows outside it" {
    const timing: Timing = .{ .delay_us = 1_000, .duration_us = 2_000 };
    try t.expect(!at(timing, 0).applies);
    try t.expect(at(timing, 1_500).applies);
    try t.expect(!at(timing, 4_000).applies);

    var filled = timing;
    filled.fill = .both;
    try t.expect(at(filled, 0).applies);
    try t.expectApproxEqAbs(@as(f32, 0), at(filled, 0).progress, 0.0001);
    try t.expect(at(filled, 9_000).applies);
    try t.expectApproxEqAbs(@as(f32, 1), at(filled, 9_000).progress, 0.0001);
}

test "iterations count, and alternate runs every other one backwards" {
    const timing: Timing = .{ .duration_us = 1_000, .iterations = 3, .direction = .alternate, .fill = .both };
    try t.expectEqual(@as(u32, 0), at(timing, 250).iteration);
    try t.expectApproxEqAbs(@as(f32, 0.25), at(timing, 250).progress, 0.0001);

    // The second iteration runs backwards, so a quarter in reads as
    // three-quarters through the value.
    try t.expectEqual(@as(u32, 1), at(timing, 1_250).iteration);
    try t.expectApproxEqAbs(@as(f32, 0.75), at(timing, 1_250).progress, 0.0001);

    try t.expectEqual(@as(u32, 2), at(timing, 2_500).iteration);
    // And the end of the last iteration is the end of it, not the start of a
    // fourth that never runs.
    try t.expectApproxEqAbs(@as(f32, 1), at(timing, 3_000).progress, 0.0001);
}

test "a fractional iteration count stops partway through its last run" {
    const timing: Timing = .{ .duration_us = 1_000, .iterations = 2.5, .fill = .forwards };
    const held = at(timing, 5_000);
    try t.expect(held.applies);
    try t.expectApproxEqAbs(@as(f32, 0.5), held.progress, 0.0001);
    try t.expectEqual(@as(u32, 2), held.iteration);
}

test "a timing that runs for no time still answers" {
    const none: Timing = .{ .duration_us = 0, .fill = .both };
    try t.expect(at(none, 0).applies);
    try t.expectApproxEqAbs(@as(f32, 1), at(none, 1).progress, 0.0001);

    const never: Timing = .{ .duration_us = 1_000, .iterations = 0 };
    try t.expect(!at(never, 500).applies);
    const bad: Timing = .{ .duration_us = 1_000, .iterations = std.math.nan(f32), .fill = .both };
    try t.expect(at(bad, 500).applies);
}
