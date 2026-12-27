//! One timeline across everything the engine perceives. Pictures, sound, text
//! and sensors arrive on their own clocks and out of order; this puts them on
//! one clock, names the windows a modality said nothing in, and binds a sound
//! to the person who made it. What it cannot decide, it says it cannot.

const std = @import("std");

/// Two modalities about the same moments: paired by time, their clocks
/// aligned, their agreement measured, and a verdict that abstains with its reason.
pub const cross = @import("cross_modal.zig");

pub const Modality = enum(u32) {
    camera,
    audio,
    text,
    screen,
    sensor,
    spatial,

    pub const count = @typeInfo(Modality).@"enum".field_names.len;
};

/// One thing that arrived: when it was captured, when it reached the engine,
/// and how sure whatever produced it was.
pub const Arrival = struct {
    modality: Modality,
    /// On the engine's own clock, in microseconds.
    captured_us: i64,
    received_us: i64,
    /// What arrived, by the id its own rail gave it.
    id: u64 = 0,
    confidence: f32 = 1,

    /// How long it took to reach the engine, which is what a live budget is
    /// spent on rather than the processing afterwards.
    pub fn lateness(self: Arrival) i64 {
        return self.received_us - self.captured_us;
    }
};

/// What one window of time holds: which modalities spoke in it, how many
/// arrivals each carried, and the worst lateness any of them had.
pub const Window = struct {
    from_us: i64,
    to_us: i64,
    counts: [Modality.count]u32 = @splat(0),
    worst_late_us: i64 = 0,
    /// Arrivals that reached the engine after a later-captured one already
    /// had, which is the case a naive reader silently reorders.
    out_of_order: u32 = 0,

    pub fn spoke(self: Window, modality: Modality) bool {
        return self.counts[@backingInt(modality)] > 0;
    }

    /// The modalities this window expected and did not hear from.
    pub fn missing(self: Window, expected: []const Modality, out: []Modality) usize {
        var found: usize = 0;
        for (expected) |one| {
            if (self.spoke(one)) continue;
            if (found >= out.len) break;
            out[found] = one;
            found += 1;
        }
        return found;
    }
};

/// The timeline itself: arrivals go in as they come, windows come out in
/// order, and the same arrivals always give the same windows.
pub const Timeline = struct {
    window_us: i64,
    held: std.ArrayListUnmanaged(Arrival) = .empty,
    last_captured: [Modality.count]i64 = @splat(std.math.minInt(i64)),
    out_of_order: u32 = 0,

    pub fn init(window_us: i64) Timeline {
        return .{ .window_us = @max(window_us, 1) };
    }

    pub fn deinit(self: *Timeline, gpa: std.mem.Allocator) void {
        self.held.deinit(gpa);
        self.* = undefined;
    }

    pub fn arrive(self: *Timeline, gpa: std.mem.Allocator, one: Arrival) !void {
        const at = @backingInt(one.modality);
        if (one.captured_us < self.last_captured[at]) self.out_of_order += 1;
        self.last_captured[at] = @max(self.last_captured[at], one.captured_us);
        try self.held.append(gpa, one);
    }

    /// Every window from the first arrival to the last, in order, including
    /// the ones nothing arrived in: a gap is a reading, not an absence.
    pub fn windows(self: *const Timeline, out: []Window) usize {
        if (self.held.items.len == 0) return 0;
        var first: i64 = std.math.maxInt(i64);
        var last: i64 = std.math.minInt(i64);
        for (self.held.items) |one| {
            first = @min(first, one.captured_us);
            last = @max(last, one.captured_us);
        }
        const start = @divFloor(first, self.window_us) * self.window_us;
        var written: usize = 0;
        var at = start;
        while (at <= last and written < out.len) : (at += self.window_us) {
            var held: Window = .{ .from_us = at, .to_us = at + self.window_us };
            var seen_capture: i64 = std.math.minInt(i64);
            for (self.held.items) |one| {
                if (one.captured_us < at or one.captured_us >= at + self.window_us) continue;
                held.counts[@backingInt(one.modality)] += 1;
                held.worst_late_us = @max(held.worst_late_us, one.lateness());
                if (one.captured_us < seen_capture) held.out_of_order += 1;
                seen_capture = @max(seen_capture, one.captured_us);
            }
            out[written] = held;
            written += 1;
        }
        return written;
    }
};

/// Somebody the engine can see, and how much their mouth is moving.
pub const Speaker = struct {
    id: u32,
    mouth: f32,
};

/// Which visible person a sound belongs to, and how sure that is. A sound the
/// engine cannot place says so rather than guessing a face.
pub const Association = struct {
    speaker: ?u32,
    confidence: f32,
    /// Set where two people are moving their mouths so alike that choosing
    /// between them would be a guess.
    ambiguous: bool,
};

/// Binds heard speech to a seen speaker. The loudest mouth wins, but only
/// where it is enough ahead of the next one to mean anything, and only where
/// the sound is loud enough to belong to anybody at all.
pub fn associate(sound: f32, speakers: []const Speaker) Association {
    if (sound < 0.05 or speakers.len == 0) return .{ .speaker = null, .confidence = 0, .ambiguous = false };
    var best: ?Speaker = null;
    var next: f32 = 0;
    for (speakers) |one| {
        if (best == null or one.mouth > best.?.mouth) {
            if (best) |held| next = @max(next, held.mouth);
            best = one;
        } else {
            next = @max(next, one.mouth);
        }
    }
    const held = best orelse return .{ .speaker = null, .confidence = 0, .ambiguous = false };
    if (held.mouth < 0.05) return .{ .speaker = null, .confidence = 0, .ambiguous = false };
    const ahead = held.mouth - next;
    // Two mouths moving alike is a reading nobody should act on.
    if (speakers.len > 1 and ahead < 0.1) {
        return .{ .speaker = null, .confidence = ahead / 0.1 * 0.5, .ambiguous = true };
    }
    return .{ .speaker = held.id, .confidence = @min(1, ahead / 0.3) * @min(1, sound * 2), .ambiguous = false };
}

/// How far a reading sits from the readings a model was shown, as the
/// distance from their middle in units of their own spread. A reading far
/// outside what was seen is not a reading to act on.
pub fn strangeness(reading: []const f32, mean: []const f32, spread: []const f32) f32 {
    if (reading.len == 0 or reading.len != mean.len or reading.len != spread.len) return std.math.inf(f32);
    var held: f32 = 0;
    for (reading, mean, spread) |value, middle, width| {
        const apart = (value - middle) / @max(width, 1e-6);
        held += apart * apart;
    }
    return @sqrt(held / @as(f32, @floatFromInt(reading.len)));
}

/// Whether a reading is far enough outside what was seen to abstain on.
pub fn abstains(reading: []const f32, mean: []const f32, spread: []const f32, past: f32) bool {
    return strangeness(reading, mean, spread) > past;
}

const t = std.testing;

test "arrivals on their own clocks land in one timeline, with gaps named" {
    var line = Timeline.init(100_000);
    defer line.deinit(t.allocator);

    // Pictures every frame, sound in bursts, nothing from the screen at all.
    for (0..10) |at| {
        const when: i64 = @intCast(at * 33_000);
        try line.arrive(t.allocator, .{ .modality = .camera, .captured_us = when, .received_us = when + 4_000 });
    }
    try line.arrive(t.allocator, .{ .modality = .audio, .captured_us = 10_000, .received_us = 12_000 });
    try line.arrive(t.allocator, .{ .modality = .audio, .captured_us = 250_000, .received_us = 290_000 });

    var held: [8]Window = undefined;
    const count = line.windows(&held);
    try t.expect(count >= 3);
    try t.expect(held[0].spoke(.camera));
    try t.expect(held[0].spoke(.audio));
    // The second window heard pictures and no sound, which is a gap rather
    // than a silence nobody noticed.
    try t.expect(held[1].spoke(.camera));
    try t.expect(!held[1].spoke(.audio));
    var missing: [2]Modality = undefined;
    const absent = held[1].missing(&.{ .camera, .audio }, &missing);
    try t.expectEqual(@as(usize, 1), absent);
    try t.expectEqual(Modality.audio, missing[0]);
    // The late burst is read as late rather than as on time.
    try t.expect(held[2].worst_late_us >= 40_000);
}

test "an arrival that reaches the engine behind a later one is counted, not reordered away" {
    var line = Timeline.init(1_000_000);
    defer line.deinit(t.allocator);
    try line.arrive(t.allocator, .{ .modality = .sensor, .captured_us = 500, .received_us = 600 });
    try line.arrive(t.allocator, .{ .modality = .sensor, .captured_us = 200, .received_us = 700 });
    try t.expectEqual(@as(u32, 1), line.out_of_order);
    var held: [2]Window = undefined;
    const count = line.windows(&held);
    try t.expectEqual(@as(usize, 1), count);
    try t.expectEqual(@as(u32, 1), held[0].out_of_order);
}

test "a sound is bound to the mouth that made it, and refused where two are alike" {
    const alone = associate(0.8, &.{.{ .id = 7, .mouth = 0.6 }});
    try t.expectEqual(@as(?u32, 7), alone.speaker);
    try t.expect(alone.confidence > 0.5);

    const apart = associate(0.8, &.{ .{ .id = 1, .mouth = 0.7 }, .{ .id = 2, .mouth = 0.1 } });
    try t.expectEqual(@as(?u32, 1), apart.speaker);

    // Two people speaking alike: nobody is named.
    const alike = associate(0.8, &.{ .{ .id = 1, .mouth = 0.5 }, .{ .id = 2, .mouth = 0.48 } });
    try t.expectEqual(@as(?u32, null), alike.speaker);
    try t.expect(alike.ambiguous);

    // Silence belongs to nobody.
    const quiet = associate(0.01, &.{.{ .id = 1, .mouth = 0.9 }});
    try t.expectEqual(@as(?u32, null), quiet.speaker);
}

test "a reading far outside what was seen is abstained on" {
    const mean = [_]f32{ 0.5, 0.5 };
    const spread = [_]f32{ 0.1, 0.1 };
    try t.expect(!abstains(&.{ 0.52, 0.49 }, &mean, &spread, 3));
    try t.expect(abstains(&.{ 1.4, 0.5 }, &mean, &spread, 3));
}

test {
    std.testing.refAllDecls(cross);
}
