//! What two modalities say about the same moments: events of one paired
//! with events of the other by time, the lag that lines their clocks up,
//! how far the two agree once paired, and a verdict that abstains where a
//! modality it needs said nothing. Nothing here guesses across a gap it
//! cannot measure.
const std = @import("std");
const fusion = @import("fusion.zig");

pub const Modality = fusion.Modality;

/// One thing a modality noticed: when, what it was about, and how sure.
pub const Event = struct {
    modality: Modality,
    at_us: i64,
    /// What the event is about, by the id both modalities would give it: the
    /// same person, the same object. Zero says it is about nothing in particular.
    subject: u64 = 0,
    confidence: f32 = 1,
};

/// Two events the engine took as the same moment, and how sure that is:
/// surest when they land together, falling to nothing at the window's edge.
pub const Pair = struct {
    first: Event,
    second: Event,
    gap_us: i64,
    confidence: f32,
};

/// Events of the second stream matched one to one against the first by
/// nearest time inside the window, closest pairs first, so a late event
/// never steals a partner from an earlier closer one. The leftovers of each
/// stream are counted rather than forced into a pair.
pub const Matched = struct {
    pairs: []const Pair,
    alone_first: u32,
    alone_second: u32,
};

pub fn pairByTime(arena: std.mem.Allocator, first: []const Event, second: []const Event, window_us: i64, offset_us: i64) !Matched {
    const Candidate = struct { a: usize, b: usize, gap: i64 };
    var candidates: std.ArrayList(Candidate) = .empty;
    for (first, 0..) |one, a| {
        for (second, 0..) |other, b| {
            const gap = (other.at_us - offset_us) - one.at_us;
            if (@abs(gap) > window_us) continue;
            try candidates.append(arena, .{ .a = a, .b = b, .gap = gap });
        }
    }
    std.mem.sort(Candidate, candidates.items, {}, struct {
        fn closer(_: void, x: Candidate, y: Candidate) bool {
            return @abs(x.gap) < @abs(y.gap);
        }
    }.closer);
    const taken_first = try arena.alloc(bool, first.len);
    const taken_second = try arena.alloc(bool, second.len);
    @memset(taken_first, false);
    @memset(taken_second, false);
    var pairs: std.ArrayList(Pair) = .empty;
    for (candidates.items) |one| {
        if (taken_first[one.a] or taken_second[one.b]) continue;
        taken_first[one.a] = true;
        taken_second[one.b] = true;
        const closeness = 1 - @as(f32, @floatFromInt(@abs(one.gap))) / @as(f32, @floatFromInt(@max(window_us, 1)));
        try pairs.append(arena, .{
            .first = first[one.a],
            .second = second[one.b],
            .gap_us = one.gap,
            .confidence = closeness * @min(first[one.a].confidence, second[one.b].confidence),
        });
    }
    var alone_first: u32 = 0;
    var alone_second: u32 = 0;
    for (taken_first) |held| if (!held) {
        alone_first += 1;
    };
    for (taken_second) |held| if (!held) {
        alone_second += 1;
    };
    return .{ .pairs = try pairs.toOwnedSlice(arena), .alone_first = alone_first, .alone_second = alone_second };
}

/// The lag between two streams' clocks, and how much of the two streams
/// lined up at it. Found by trying every lag the window allows at a fine
/// step and keeping the one that pairs the most with the smallest gaps.
pub const Sync = struct {
    offset_us: i64,
    /// Pairs made over the events the smaller stream had: one when every
    /// event found a partner.
    agreement: f32,
    mean_gap_us: i64,
};

/// Measures the lag. Null where the streams do not line up at any lag well
/// enough to say, which is the honest answer for two unrelated streams.
pub fn measureSync(arena: std.mem.Allocator, first: []const Event, second: []const Event, window_us: i64, reach_us: i64, floor: f32) !?Sync {
    if (first.len == 0 or second.len == 0) return null;
    const step: i64 = @max(@divFloor(window_us, 16), 1);
    var best: ?Sync = null;
    var offset: i64 = -reach_us;
    while (offset <= reach_us) : (offset += step) {
        const matched = try pairByTime(arena, first, second, window_us, offset);
        const smaller: f32 = @floatFromInt(@min(first.len, second.len));
        const agreement = @as(f32, @floatFromInt(matched.pairs.len)) / smaller;
        var gaps: i64 = 0;
        for (matched.pairs) |pair| gaps += @as(i64, @intCast(@abs(pair.gap_us)));
        const mean_gap: i64 = if (matched.pairs.len == 0) window_us else @divFloor(gaps, @as(i64, @intCast(matched.pairs.len)));
        const better = best == null or agreement > best.?.agreement or (agreement == best.?.agreement and mean_gap < best.?.mean_gap_us);
        if (better) best = .{ .offset_us = offset, .agreement = agreement, .mean_gap_us = mean_gap };
    }
    const held = best orelse return null;
    if (held.agreement < floor) return null;
    return held;
}

/// How far two modalities agree about what they both saw, measured from
/// pairs whose subjects are known: a table per pair of modalities, and a
/// pair is calibrated only once it has been measured enough times.
pub const Reliability = struct {
    agreed: [Modality.count][Modality.count]u32 = @splat(@splat(0)),
    seen: [Modality.count][Modality.count]u32 = @splat(@splat(0)),
    /// How many measured pairs it takes before a number is trusted.
    enough: u32 = 20,

    pub fn note(self: *Reliability, pair: Pair) void {
        if (pair.first.subject == 0 or pair.second.subject == 0) return;
        const a = @backingInt(pair.first.modality);
        const b = @backingInt(pair.second.modality);
        self.seen[a][b] += 1;
        self.seen[b][a] += 1;
        if (pair.first.subject == pair.second.subject) {
            self.agreed[a][b] += 1;
            self.agreed[b][a] += 1;
        }
    }

    pub fn calibrated(self: Reliability, a: Modality, b: Modality) bool {
        return self.seen[@backingInt(a)][@backingInt(b)] >= self.enough;
    }

    /// The agreement rate, or null where the pair has not been measured enough
    /// to carry one.
    pub fn agreement(self: Reliability, a: Modality, b: Modality) ?f32 {
        if (!self.calibrated(a, b)) return null;
        return @as(f32, @floatFromInt(self.agreed[@backingInt(a)][@backingInt(b)])) / @as(f32, @floatFromInt(self.seen[@backingInt(a)][@backingInt(b)]));
    }

    /// What a cross-modal pair is worth: the pair's own confidence scaled by
    /// how far these two modalities have agreed, or nothing where that has
    /// not been measured.
    pub fn weigh(self: Reliability, pair: Pair) ?f32 {
        const rate = self.agreement(pair.first.modality, pair.second.modality) orelse return null;
        return pair.confidence * rate;
    }
};

/// What the engine says about a window once it has looked at every modality
/// it expected: a decision only where all of them spoke and the pairing is
/// calibrated, and otherwise the reason it abstains.
pub const Verdict = union(enum) {
    decided: struct { confidence: f32, subject: u64 },
    missing: Modality,
    uncalibrated: [2]Modality,
    nothing_paired,
};

pub fn verdict(window: fusion.Window, expected: []const Modality, pairs: []const Pair, reliability: Reliability) Verdict {
    var gap: [Modality.count]Modality = undefined;
    const missing = window.missing(expected, &gap);
    if (missing > 0) return .{ .missing = gap[0] };
    var best: ?Verdict = null;
    var best_confidence: f32 = 0;
    for (pairs) |pair| {
        const weight = reliability.weigh(pair) orelse return .{ .uncalibrated = .{ pair.first.modality, pair.second.modality } };
        if (pair.first.subject != pair.second.subject) continue;
        if (best == null or weight > best_confidence) {
            best_confidence = weight;
            best = .{ .decided = .{ .confidence = weight, .subject = pair.first.subject } };
        }
    }
    return best orelse .nothing_paired;
}

const t = std.testing;

fn stream(arena: std.mem.Allocator, modality: Modality, start_us: i64, step_us: i64, count: usize, subject: u64) ![]Event {
    const out = try arena.alloc(Event, count);
    for (out, 0..) |*one, i| one.* = .{ .modality = modality, .at_us = start_us + @as(i64, @intCast(i)) * step_us, .subject = subject };
    return out;
}

test "events pair by nearest time, closest first, and the leftovers are counted" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const seen = [_]Event{ .{ .modality = .camera, .at_us = 1_000 }, .{ .modality = .camera, .at_us = 2_000 }, .{ .modality = .camera, .at_us = 9_000 } };
    const heard = [_]Event{ .{ .modality = .audio, .at_us = 1_100 }, .{ .modality = .audio, .at_us = 1_900, .confidence = 0.5 }, .{ .modality = .audio, .at_us = 5_000 } };
    const matched = try pairByTime(arena, &seen, &heard, 500, 0);
    try t.expectEqual(@as(usize, 2), matched.pairs.len);
    // The closest pair comes first, and the half-sure event halves its pair.
    try t.expectEqual(@as(i64, 100), matched.pairs[0].gap_us);
    try t.expectApproxEqAbs(@as(f32, 0.8), matched.pairs[0].confidence, 1e-6);
    try t.expectApproxEqAbs(@as(f32, 0.4), matched.pairs[1].confidence, 1e-6);
    try t.expectEqual(@as(u32, 1), matched.alone_first);
    try t.expectEqual(@as(u32, 1), matched.alone_second);
}

test "the lag between two clocks is found where the streams line up, and not found where they do not" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Sound reaches the engine 40 ms after the picture of the same beats.
    const seen = try stream(arena, .camera, 0, 100_000, 12, 1);
    const heard = try stream(arena, .audio, 40_000, 100_000, 12, 1);
    const found = (try measureSync(arena, seen, heard, 20_000, 80_000, 0.8)).?;
    try t.expectApproxEqAbs(@as(f32, 1), found.agreement, 1e-6);
    try t.expect(@abs(found.offset_us - 40_000) <= 1_250);
    // A stream at an unrelated cadence lines up with nothing well enough to say.
    const other = try stream(arena, .audio, 13_000, 37_000, 12, 1);
    try t.expectEqual(@as(?Sync, null), try measureSync(arena, seen, other, 5_000, 80_000, 0.8));
}

test "agreement between modalities is measured before it is trusted, and a verdict abstains for the reason it has" {
    var reliability: Reliability = .{ .enough = 4 };
    const pair = Pair{ .first = .{ .modality = .camera, .at_us = 0, .subject = 7 }, .second = .{ .modality = .audio, .at_us = 0, .subject = 7 }, .gap_us = 0, .confidence = 1 };
    var disagree = pair;
    disagree.second.subject = 8;
    try t.expectEqual(@as(?f32, null), reliability.agreement(.camera, .audio));
    reliability.note(pair);
    reliability.note(pair);
    reliability.note(pair);
    try t.expect(!reliability.calibrated(.camera, .audio));
    reliability.note(disagree);
    try t.expectApproxEqAbs(@as(f32, 0.75), reliability.agreement(.camera, .audio).?, 1e-6);
    try t.expectApproxEqAbs(@as(f32, 0.75), reliability.weigh(pair).?, 1e-6);
    // A pair of modalities never measured carries no weight at all.
    var unmeasured = pair;
    unmeasured.second.modality = .text;
    try t.expectEqual(@as(?f32, null), reliability.weigh(unmeasured));

    // A window where the sound never arrived abstains on the sound, before
    // any pair is weighed; one with both but an unmeasured pair says so; one
    // with everything decides on the best agreeing pair.
    var timeline = fusion.Timeline.init(1_000_000);
    defer timeline.deinit(t.allocator);
    try timeline.arrive(t.allocator, .{ .modality = .camera, .captured_us = 10, .received_us = 20 });
    var windows: [1]fusion.Window = undefined;
    try t.expectEqual(@as(usize, 1), timeline.windows(&windows));
    const expected = [_]Modality{ .camera, .audio };
    try t.expectEqual(Verdict{ .missing = .audio }, verdict(windows[0], &expected, &.{pair}, reliability));
    try timeline.arrive(t.allocator, .{ .modality = .audio, .captured_us = 30, .received_us = 40 });
    _ = timeline.windows(&windows);
    try t.expectEqual(Verdict{ .uncalibrated = .{ .camera, .text } }, verdict(windows[0], &expected, &.{unmeasured}, reliability));
    const decided = verdict(windows[0], &expected, &.{ disagree, pair }, reliability);
    try t.expectEqual(@as(u64, 7), decided.decided.subject);
    try t.expectApproxEqAbs(@as(f32, 0.75), decided.decided.confidence, 1e-6);
    try t.expectEqual(Verdict.nothing_paired, verdict(windows[0], &expected, &.{disagree}, reliability));
}
