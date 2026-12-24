//! What a reel shows at one instant. A plan is a list of cuts on a clock; this
//! answers which media is live at a time, where each is read from, and how far
//! through a transition the join is. Pure: the same time always answers the
//! same way, however many times it is asked and in whatever order.

const std = @import("std");
const plan_mod = @import("plan.zig");
const rational = @import("rational.zig");
const transition_registry = @import("transition.zig");

pub const Error = rational.Error;

/// The clock a plan's microsecond fields are counted against.
pub const clock_rate: i64 = 1_000_000;

/// One source live at an instant: which media, where it is read from, and the
/// frame rectangle it is read through.
pub const Active = struct {
    /// Index into the media the plan was given.
    item: u32,
    /// Which cut this is, so a caller can reach the rest of its fields.
    cut: u32,
    /// Where in that media to read, on the plan's own clock.
    source_us: i64,
    /// The rectangle of the media the frame reads, between the cut's two ends.
    rect: [4]f32,
    /// The playback rate at this instant, ramped between the cut's two ends.
    speed: f32,
};

/// The reel at one instant: the outgoing source, the incoming source, and how
/// the join between them is drawn. With no join in progress only `from` is set
/// and `progress` is zero.
pub const Frame = struct {
    from: ?Active = null,
    to: ?Active = null,
    /// The transition registry id of the join, meaningful only with both sides.
    transition: u32 = transition_registry.hard_cut,
    /// How far through the join, 0 to 1.
    progress: f32 = 0,

    /// What the join draws at one point, which is the transition contract
    /// applied to this instant.
    pub fn sample(self: Frame, uv: [2]f32) transition_registry.Sample {
        return transition_registry.sample(self.transition, uv, self.progress);
    }
};

fn lerp(a: f32, b: f32, s: f32) f32 {
    return a + (b - a) * s;
}

fn rectAt(cut: plan_mod.Cut, s: f32) [4]f32 {
    var out: [4]f32 = undefined;
    for (&out, cut.from_rect, cut.to_rect) |*axis, from, to| axis.* = lerp(from, to, s);
    return out;
}

/// Where a cut is read at `s` of the way through it, honouring the cut's own
/// speed ramp: a cut that slows across its length does not read its source
/// linearly.
fn sourceAt(cut: plan_mod.Cut, s: f32) i64 {
    const span = cut.source_out_us - cut.source_in_us;
    if (span <= 0) return cut.source_in_us;
    // The mean of a linear ramp over 0..s is the rate at the midpoint of that
    // stretch, so the distance covered is s times that mean.
    const mean = (cut.speed_in + lerp(cut.speed_in, cut.speed_out, s)) / 2;
    const fraction = std.math.clamp(s * mean, 0, 1);
    return cut.source_in_us + @as(i64, @intFromFloat(@round(fraction * @as(f32, @floatFromInt(span)))));
}

fn activeFrom(cuts: []const plan_mod.Cut, index: usize, at_us: i64) Active {
    const cut = cuts[index];
    const length = cut.end_us - cut.start_us;
    const s: f32 = if (length <= 0) 0 else @as(f32, @floatFromInt(at_us - cut.start_us)) / @as(f32, @floatFromInt(length));
    const held = std.math.clamp(s, 0, 1);
    return .{
        .item = cut.item,
        .cut = @intCast(index),
        .source_us = sourceAt(cut, held),
        .rect = rectAt(cut, held),
        .speed = lerp(cut.speed_in, cut.speed_out, held),
    };
}

/// The reel at `when`. A time before the first cut or past the last answers
/// with nothing live, which is how a caller tells a seek off the end from a
/// black frame inside the reel.
pub fn at(plan: plan_mod.Plan, cuts: []const plan_mod.Cut, when: rational.Time) Error!Frame {
    const count: usize = @min(@min(plan.cut_count, cuts.len), plan_mod.max_cuts);
    if (count == 0) return .{};
    const at_us = try when.floorAt(clock_rate);

    var index: usize = count;
    for (cuts[0..count], 0..) |cut, i| {
        if (at_us >= cut.start_us and at_us < cut.end_us) {
            index = i;
            break;
        }
    }
    if (index == count) return .{};

    const current = cuts[index];
    const frame: Frame = .{ .from = activeFrom(cuts, index, at_us) };

    // A join belongs to the cut it opens: while the incoming cut's first
    // transition_us are running, the cut before it is still on screen.
    if (index == 0 or current.transition_us <= 0) return frame;
    if (!transition_registry.overlaps(current.transition)) return frame;
    const into = at_us - current.start_us;
    if (into >= current.transition_us) return frame;

    const progress = @as(f32, @floatFromInt(into)) / @as(f32, @floatFromInt(current.transition_us));
    return .{
        .from = activeFrom(cuts, index - 1, at_us),
        .to = frame.from,
        .transition = current.transition,
        .progress = std.math.clamp(progress, 0, 1),
    };
}

/// The media a reel needs resident over a half-open time range, in the order
/// the cuts reach it and without repeats: bounded by overlapping cuts rather
/// than by the project's media. Returns the count written; a range needing
/// more than `out` holds fills it and reports `out.len`.
pub fn liveOver(plan: plan_mod.Plan, cuts: []const plan_mod.Cut, from: rational.Time, to: rational.Time, out: []u32) Error!usize {
    const count: usize = @min(@min(plan.cut_count, cuts.len), plan_mod.max_cuts);
    const from_us = try from.floorAt(clock_rate);
    const to_us = try to.floorAt(clock_rate);
    if (count == 0 or out.len == 0 or to_us <= from_us) return 0;

    var written: usize = 0;
    for (cuts[0..count], 0..) |cut, index| {
        // A join keeps the cut before it on screen, so a cut is live from the
        // moment its own join opens.
        const opens = cut.start_us;
        const closes = if (index + 1 < count and cuts[index + 1].transition_us > 0)
            cuts[index + 1].start_us + cuts[index + 1].transition_us
        else
            cut.end_us;
        if (closes <= from_us or opens >= to_us) continue;
        var seen = false;
        for (out[0..written]) |held| {
            if (held == cut.item) seen = true;
        }
        if (seen) continue;
        out[written] = cut.item;
        written += 1;
        if (written == out.len) return written;
    }
    return written;
}

/// Where a renderer must start to draw a frame correctly when the effects in
/// play depend on what came before. A seek into the middle of a trail, a
/// temporal blend or a stabiliser cannot simply jump: it starts early and runs
/// forward, and this says how early and for how many frames.
pub const Checkpoint = struct {
    /// Where to start rendering, never earlier than the cut's own start: a
    /// temporal effect does not reach across a cut, because the picture it
    /// would be blending is a different shot.
    start: rational.Time,
    /// How many frames to run before the one asked for, at the cadence given.
    warmup_frames: u32,
    /// Whether the frame can be drawn at all without a warm-up, which is true
    /// when nothing in play depends on history.
    immediate: bool,
};

/// The checkpoint for a time, given how far back the longest temporal effect
/// reaches and the cadence the frames are walked at. A warm-up window is
/// declared rather than guessed, and it never crosses a cut.
pub fn checkpointAt(
    plan: plan_mod.Plan,
    cuts: []const plan_mod.Cut,
    when: rational.Time,
    warmup_us: i64,
    frame_us: i64,
) Error!Checkpoint {
    const at_us = try when.floorAt(clock_rate);
    if (warmup_us <= 0 or frame_us <= 0) {
        return .{ .start = when, .warmup_frames = 0, .immediate = true };
    }

    // The cut holding this time bounds the warm-up: history from before a cut
    // belongs to another shot.
    var floor_us: i64 = 0;
    const count: usize = @min(@min(plan.cut_count, cuts.len), plan_mod.max_cuts);
    for (cuts[0..count]) |cut| {
        if (at_us >= cut.start_us and at_us < cut.end_us) {
            floor_us = cut.start_us;
            break;
        }
    }

    const wanted_us = @max(at_us - warmup_us, floor_us);
    const span_us = at_us - wanted_us;
    const frames: u32 = @intCast(@divFloor(span_us, frame_us));
    return .{
        .start = try rational.Time.init(wanted_us, clock_rate),
        .warmup_frames = frames,
        .immediate = frames == 0,
    };
}

const t = std.testing;

const two_cuts = [_]plan_mod.Cut{
    .{ .item = 0, .start_us = 0, .end_us = 1_000_000, .source_in_us = 0, .source_out_us = 1_000_000, .to_rect = .{ 0.1, 0.1, 0.8, 0.8 } },
    .{ .item = 1, .start_us = 1_000_000, .end_us = 2_000_000, .source_in_us = 5_000_000, .source_out_us = 6_000_000, .transition_us = 400_000 },
};

fn secondsAt(us: i64) rational.Time {
    return .{ .value = us, .rate = 1_000_000 };
}

test "a seek answers the same whatever order the times are asked in" {
    var cuts = two_cuts;
    cuts[1].transition = transition_registry.byName("crossfade").?;
    const plan: plan_mod.Plan = .{ .cut_count = 2, .duration_us = 2_000_000 };

    const forward = try at(plan, &cuts, secondsAt(1_200_000));
    const backward = blk: {
        _ = try at(plan, &cuts, secondsAt(1_900_000));
        _ = try at(plan, &cuts, secondsAt(100_000));
        break :blk try at(plan, &cuts, secondsAt(1_200_000));
    };
    try t.expectEqual(forward.progress, backward.progress);
    try t.expectEqual(forward.from.?.item, backward.from.?.item);
    try t.expectEqual(forward.to.?.source_us, backward.to.?.source_us);
}

test "a join holds both sources and ends on the incoming one" {
    var cuts = two_cuts;
    cuts[1].transition = transition_registry.byName("wipe").?;
    const plan: plan_mod.Plan = .{ .cut_count = 2 };

    const mid = try at(plan, &cuts, secondsAt(1_200_000));
    try t.expectEqual(@as(u32, 0), mid.from.?.item);
    try t.expectEqual(@as(u32, 1), mid.to.?.item);
    try t.expectEqual(@as(f32, 0.5), mid.progress);
    // A wipe at the halfway point has handed the left half over and not the
    // right, which a fade never does.
    try t.expectEqual(@as(f32, 1), mid.sample(.{ 0.25, 0.5 }).mix);
    try t.expectEqual(@as(f32, 0), mid.sample(.{ 0.75, 0.5 }).mix);

    const after = try at(plan, &cuts, secondsAt(1_500_000));
    try t.expect(after.to == null);
    try t.expectEqual(@as(u32, 1), after.from.?.item);
}

test "a hard cut never shows two sources" {
    const plan: plan_mod.Plan = .{ .cut_count = 2 };
    const frame = try at(plan, &two_cuts, secondsAt(1_100_000));
    try t.expect(frame.to == null);
    try t.expectEqual(@as(u32, 1), frame.from.?.item);
}

test "a time outside the reel holds nothing" {
    const plan: plan_mod.Plan = .{ .cut_count = 2 };
    try t.expect((try at(plan, &two_cuts, secondsAt(5_000_000))).from == null);
    try t.expect((try at(plan, &.{}, secondsAt(0))).from == null);
}

test "a cut reads its source through its own speed ramp" {
    var cuts = two_cuts;
    cuts[0].speed_in = 1;
    cuts[0].speed_out = 0.5;
    const plan: plan_mod.Plan = .{ .cut_count = 2 };
    const half = try at(plan, &cuts, secondsAt(500_000));
    // Slowing to half across the cut covers less source than a steady rate.
    try t.expect(half.from.?.source_us < 500_000);
    try t.expectEqual(@as(f32, 0.75), half.from.?.speed);
    // The rectangle walks from the cut's opening frame to its closing one.
    try t.expectApproxEqAbs(@as(f32, 0.05), half.from.?.rect[0], 0.0001);
}

test "a range names only the media it needs resident, however long the reel is" {
    var cuts: [32]plan_mod.Cut = undefined;
    for (&cuts, 0..) |*cut, k| {
        const at_us: i64 = @intCast(k * 1_000_000);
        cut.* = .{ .item = @intCast(k), .start_us = at_us, .end_us = at_us + 1_000_000 };
    }
    const plan: plan_mod.Plan = .{ .cut_count = cuts.len };

    var live: [8]u32 = @splat(0);
    const one = try liveOver(plan, &cuts, secondsAt(3_200_000), secondsAt(3_800_000), &live);
    try t.expectEqual(@as(usize, 1), one);
    try t.expectEqual(@as(u32, 3), live[0]);

    // Four seconds of a thirty-two cut reel is four pieces of media, not
    // thirty-two: what a host holds follows the window, not the project.
    const few = try liveOver(plan, &cuts, secondsAt(2_000_000), secondsAt(6_000_000), &live);
    try t.expectEqual(@as(usize, 4), few);

    // A caller that sized for fewer layers than the range needs is told so by
    // the count rather than by a write past its buffer.
    var two: [2]u32 = @splat(0);
    try t.expectEqual(@as(usize, 2), try liveOver(plan, &cuts, secondsAt(0), secondsAt(32_000_000), &two));

    // An empty range and an empty reel both need nothing.
    try t.expectEqual(@as(usize, 0), try liveOver(plan, &cuts, secondsAt(1_000_000), secondsAt(1_000_000), &live));
    try t.expectEqual(@as(usize, 0), try liveOver(.{}, &.{}, secondsAt(0), secondsAt(1_000_000), &live));
}

test "a join keeps the outgoing media resident until it finishes" {
    var cuts = two_cuts;
    cuts[1].transition = transition_registry.byName("crossfade").?;
    const plan: plan_mod.Plan = .{ .cut_count = 2 };
    var live: [4]u32 = @splat(0);
    const held = try liveOver(plan, &cuts, secondsAt(1_100_000), secondsAt(1_200_000), &live);
    try t.expectEqual(@as(usize, 2), held);
}

test "a seek into a temporal effect starts early, and never before the cut" {
    const plan: plan_mod.Plan = .{ .cut_count = 2, .duration_us = 2_000_000 };
    const frame_us: i64 = 33_333;

    // Nothing temporal in play: the frame is drawn where it is asked for.
    const plain = try checkpointAt(plan, &two_cuts, secondsAt(1_500_000), 0, frame_us);
    try t.expect(plain.immediate);
    try t.expectEqual(@as(u32, 0), plain.warmup_frames);

    // Half a second of history, asked for well inside a cut: the renderer
    // starts half a second early and runs the frames between.
    const inside = try checkpointAt(plan, &two_cuts, secondsAt(1_800_000), 500_000, frame_us);
    try t.expect(!inside.immediate);
    try t.expectEqual(@as(i64, 1_300_000), inside.start.value);
    try t.expectEqual(@as(u32, 15), inside.warmup_frames);

    // Asked for just after a cut, the warm-up stops at the cut: the picture
    // before it is a different shot.
    const after_cut = try checkpointAt(plan, &two_cuts, secondsAt(1_100_000), 500_000, frame_us);
    try t.expectEqual(@as(i64, 1_000_000), after_cut.start.value);
    try t.expectEqual(@as(u32, 3), after_cut.warmup_frames);

    // And a time outside the reel keeps its own position rather than inventing
    // a cut to hang off.
    const outside = try checkpointAt(plan, &two_cuts, secondsAt(9_000_000), 500_000, frame_us);
    try t.expect(outside.start.value <= 9_000_000);
}
