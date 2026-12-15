//! What an observation is, and how observations over time become one answer.
//! A score is a number a model produced; a verdict is what a run of them
//! supports. Nothing here decides what either means: it measures, says how
//! sure it is, names what produced it, and stops.

const std = @import("std");
const taxonomy = @import("taxonomy.zig");

/// Observations one analysis may hold. A frame that genuinely carries more
/// than this is reported up to the bound with the count it kept, never
/// silently truncated to look complete.
pub const max_observations = 32;
/// Categories one run aggregates over at once.
pub const max_tracked = 32;

/// Where in the frame an observation sits, normalized, or the whole frame when
/// a classifier has no region to give.
pub const Region = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 1,
    h: f32 = 1,

    pub fn whole(r: Region) bool {
        return r.x == 0 and r.y == 0 and r.w == 1 and r.h == 1;
    }

    /// A region a model reported, held inside the frame. A non-finite or
    /// inverted rectangle reads as the whole frame rather than as a crop
    /// nobody can draw.
    pub fn sane(r: Region) Region {
        for ([_]f32{ r.x, r.y, r.w, r.h }) |v| {
            if (!std.math.isFinite(v)) return .{};
        }
        if (!(r.w > 0 and r.h > 0)) return .{};
        const x = std.math.clamp(r.x, 0, 1);
        const y = std.math.clamp(r.y, 0, 1);
        return .{ .x = x, .y = y, .w = @min(r.w, 1 - x), .h = @min(r.h, 1 - y) };
    }
};

/// How much a score means. A model never measured against a corpus reports
/// `raw`: the number orders observations and nothing more. `calibrated` says
/// it is a probability a threshold may be compared against, and claiming that
/// without the measurement is the dishonesty this enum exists to prevent.
pub const Calibration = enum(u8) {
    raw = 0,
    calibrated = 1,
};

/// What a threshold comparison answers. A raw score orders observations and
/// says nothing about probability, so comparing one to a threshold answers
/// `abstain` rather than a verdict nobody measured.
pub const Decision = enum(u8) {
    below = 0,
    above = 1,
    abstain = 2,
};

/// Compares a reading to a threshold, or abstains. This is the only place a
/// score becomes a verdict, so reliability is never inferred from a number.
pub fn decide(score: f32, calibration: Calibration, threshold: f32) Decision {
    if (calibration != .calibrated) return .abstain;
    if (!std.math.isFinite(score) or !std.math.isFinite(threshold)) return .abstain;
    return if (score >= threshold) .above else .below;
}

/// One thing an analysis saw.
pub const Observation = struct {
    category: u16,
    score: f32,
    calibration: Calibration = .raw,
    region: Region = .{},
    /// The span this covers, equal when it is one instant.
    start_us: i64 = 0,
    end_us: i64 = 0,
    /// The first eight bytes of the model's SHA-256, so a record names what
    /// produced it without carrying the model.
    model_digest: u64 = 0,

    pub fn valid(o: Observation) bool {
        if (taxonomy.byId(o.category) == null) return false;
        if (!(o.score >= 0 and o.score <= 1)) return false;
        if (o.end_us < o.start_us) return false;
        return true;
    }
};

/// What one analysis produced, bounded so a hostile model cannot make a record
/// grow without end.
pub const Analysis = struct {
    observations: [max_observations]Observation = undefined,
    count: u32 = 0,
    /// Observations the analysis made past what it could hold, so a reader
    /// knows the list is partial rather than assuming it is whole.
    dropped: u32 = 0,

    pub fn add(a: *Analysis, o: Observation) void {
        if (!o.valid()) return;
        if (a.count >= max_observations) {
            a.dropped +|= 1;
            return;
        }
        var kept = o;
        kept.region = o.region.sane();
        a.observations[a.count] = kept;
        a.count += 1;
    }

    pub fn items(a: *const Analysis) []const Observation {
        return a.observations[0..@min(a.count, max_observations)];
    }

    /// The highest score for one category in this analysis, null when it was
    /// not seen.
    pub fn best(a: *const Analysis, category: u16) ?Observation {
        var top: ?Observation = null;
        for (a.items()) |o| {
            if (o.category != category) continue;
            if (top == null or o.score > top.?.score) top = o;
        }
        return top;
    }
};

/// How a category's observations settle over time. One frame is not an event:
/// a classifier that fires on a single frame of a long clip has seen a flicker,
/// and one that fires on a run of them has seen something.
pub const Aggregation = struct {
    /// A reading at or above this counts toward the run.
    threshold: f32 = 0.5,
    /// Readings above the threshold before the category is held present.
    enter: u32 = 3,
    /// Readings below it before it is held absent again, which is higher than
    /// `enter` on purpose: a thing that was there does not stop being there
    /// because one frame missed it.
    leave: u32 = 8,
    /// How many readings an old one's weight decays over. The mean a verdict
    /// reports is a running one weighted toward what just happened, so a long
    /// run costs no more memory than a short one.
    decay_over: u32 = 16,
};

pub const Presence = enum(u8) { absent = 0, rising = 1, present = 2, falling = 3 };

/// One category followed across a run.
pub const Tracked = struct {
    category: u16 = 0,
    presence: Presence = .absent,
    above: u32 = 0,
    below: u32 = 0,
    readings: u32 = 0,
    /// The running mean and the peak, so a verdict reports what the readings
    /// have been rather than what the last one was.
    sum: f32 = 0,
    weighted: u32 = 0,
    peak: f32 = 0,
    /// When the category was first held present and last seen, so a consumer
    /// can point at the moment rather than the clip.
    began_us: i64 = 0,
    last_us: i64 = 0,
    /// The model behind the readings. A category fed by two models reports
    /// zero rather than naming one of them.
    model_digest: u64 = 0,
    mixed_models: bool = false,
    calibration: Calibration = .raw,

    pub fn mean(s: *const Tracked) f32 {
        if (s.weighted == 0) return 0;
        return s.sum / @as(f32, @floatFromInt(s.weighted));
    }

    /// What this category's readings support, as a verdict rather than a
    /// state. Readings nothing measured abstain however many of them agreed:
    /// a count of raw scores past a threshold is still raw.
    pub fn verdict(s: *const Tracked, threshold: f32) Decision {
        if (s.calibration != .calibrated) return .abstain;
        if (s.presence == .present or s.presence == .rising) return decide(s.peak, s.calibration, threshold);
        return decide(s.mean(), s.calibration, threshold);
    }
};

/// A run of analyses over one piece of content, which is where a frame becomes
/// an event. Holds no media and no identity: categories, counts and times.
pub const Run = struct {
    config: Aggregation = .{},
    tracked: [max_tracked]Tracked = @splat(.{}),
    count: u32 = 0,
    analyses: u32 = 0,

    pub fn begin(config: Aggregation) Run {
        var c = config;
        c.threshold = std.math.clamp(if (std.math.isFinite(c.threshold)) c.threshold else 0.5, 0, 1);
        c.enter = @max(1, @min(c.enter, 10_000));
        c.leave = @max(1, @min(c.leave, 10_000));
        c.decay_over = @max(1, @min(c.decay_over, 10_000));
        return .{ .config = c };
    }

    /// Drops every reading while keeping the run's own settings. What a model
    /// read before it was replaced says nothing about what the new one would,
    /// so the evidence starts again rather than two nets being averaged.
    pub fn forget(r: *Run) void {
        r.tracked = @splat(.{});
        r.count = 0;
        r.analyses = 0;
    }

    fn slotFor(r: *Run, category: u16) ?*Tracked {
        for (r.tracked[0..r.count]) |*s| {
            if (s.category == category) return s;
        }
        if (r.count >= max_tracked) return null;
        const s = &r.tracked[r.count];
        s.* = .{ .category = category };
        r.count += 1;
        return s;
    }

    /// Feeds one analysis in. Every category the analysis names is advanced;
    /// every category already followed and not named this time is advanced as
    /// a reading below the threshold, because an absence is evidence too.
    pub fn step(r: *Run, a: *const Analysis) void {
        r.analyses +|= 1;
        var seen: [max_tracked]bool = @splat(false);
        for (a.items()) |o| {
            const slot = r.slotFor(o.category) orelse continue;
            const index = (@intFromPtr(slot) - @intFromPtr(&r.tracked[0])) / @sizeOf(Tracked);
            if (index < seen.len) seen[index] = true;
            r.advance(slot, o.score, o);
        }
        for (r.tracked[0..r.count], 0..) |*s, i| {
            if (i < seen.len and seen[i]) continue;
            r.advance(s, 0, null);
        }
    }

    fn advance(r: *Run, s: *Tracked, score: f32, o: ?Observation) void {
        const value = if (std.math.isFinite(score)) std.math.clamp(score, 0, 1) else 0;
        s.readings +|= 1;
        // A running mean without a buffer: until it has filled it is a plain
        // average, and after that each reading takes one reading's share of
        // the weight from the ones before it.
        if (s.weighted < r.config.decay_over) {
            s.weighted += 1;
            s.sum += value;
        } else {
            s.sum += value - s.mean();
        }
        s.peak = @max(s.peak, value);
        if (o) |obs| {
            s.last_us = obs.end_us;
            if (obs.calibration == .calibrated) s.calibration = .calibrated;
            if (s.model_digest == 0) {
                s.model_digest = obs.model_digest;
            } else if (obs.model_digest != 0 and obs.model_digest != s.model_digest) {
                s.mixed_models = true;
                s.model_digest = 0;
            }
        }
        if (value >= r.config.threshold) {
            s.above +|= 1;
            s.below = 0;
            if (s.presence == .absent or s.presence == .falling) s.presence = .rising;
            if (s.presence == .rising and s.above >= r.config.enter) {
                s.presence = .present;
                if (s.began_us == 0) s.began_us = if (o) |obs| obs.start_us else 0;
            }
        } else {
            s.below +|= 1;
            s.above = 0;
            if (s.presence == .present or s.presence == .rising) s.presence = .falling;
            if (s.presence == .falling and s.below >= r.config.leave) s.presence = .absent;
        }
    }

    /// What the run holds for one category, null when it was never seen.
    pub fn read(r: *const Run, category: u16) ?Tracked {
        for (r.tracked[0..r.count]) |s| {
            if (s.category == category) return s;
        }
        return null;
    }

    /// Whether a category is held present now. A consumer acting on one frame
    /// is acting on a flicker; this is the question worth asking.
    pub fn present(r: *const Run, category: u16) bool {
        const s = r.read(category) orelse return false;
        return s.presence == .present;
    }
};

const t = std.testing;

fn observation(category: u16, score: f32, at_us: i64) Observation {
    return .{ .category = category, .score = score, .start_us = at_us, .end_us = at_us, .model_digest = 7 };
}

test "an analysis refuses what it cannot mean, and says what it dropped" {
    var a: Analysis = .{};
    const drugs = taxonomy.byName("regulated.drugs").?.id;
    a.add(observation(drugs, 0.9, 10));
    a.add(observation(60000, 0.9, 10));
    a.add(observation(drugs, std.math.nan(f32), 10));
    a.add(observation(drugs, 1.5, 10));
    try t.expectEqual(@as(u32, 1), a.count);
    try t.expectEqual(@as(usize, 1), a.items().len);
    try t.expectApproxEqAbs(@as(f32, 0.9), a.best(drugs).?.score, 0.001);
    try t.expectEqual(@as(?Observation, null), a.best(taxonomy.byName("hazard.fire").?.id));

    var full: Analysis = .{};
    for (0..max_observations + 4) |i| full.add(observation(drugs, 0.5, @intCast(i)));
    try t.expectEqual(@as(u32, max_observations), full.count);
    try t.expectEqual(@as(u32, 4), full.dropped);
}

test "a region a model invented is held inside the frame" {
    const whole: Region = .{};
    try t.expect(whole.whole());
    const wild: Region = .{ .x = -1, .y = 0.5, .w = 9, .h = 9 };
    const held = wild.sane();
    try t.expectApproxEqAbs(@as(f32, 0), held.x, 0.001);
    try t.expectApproxEqAbs(@as(f32, 0.5), held.y, 0.001);
    try t.expectApproxEqAbs(@as(f32, 1), held.w, 0.001);
    try t.expectApproxEqAbs(@as(f32, 0.5), held.h, 0.001);
    const broken: Region = .{ .x = std.math.nan(f32) };
    try t.expect(broken.sane().whole());
    const inverted: Region = .{ .w = 0 };
    try t.expect(inverted.sane().whole());
}

test "one frame is a flicker and a run is an event" {
    const fire = taxonomy.byName("hazard.fire").?.id;
    var run = Run.begin(.{ .threshold = 0.5, .enter = 3, .leave = 4, .decay_over = 8 });
    var one: Analysis = .{};
    one.add(observation(fire, 0.9, 1000));
    run.step(&one);
    try t.expect(!run.present(fire));
    try t.expectEqual(Presence.rising, run.read(fire).?.presence);

    // Two more readings carry it over.
    run.step(&one);
    run.step(&one);
    try t.expect(run.present(fire));
    try t.expectEqual(@as(i64, 1000), run.read(fire).?.began_us);

    // One frame missing it does not end it; a run of them does.
    var none: Analysis = .{};
    run.step(&none);
    try t.expect(!run.present(fire));
    try t.expectEqual(Presence.falling, run.read(fire).?.presence);
    for (0..3) |_| run.step(&none);
    try t.expectEqual(Presence.absent, run.read(fire).?.presence);
    try t.expect(run.read(fire).?.peak > 0.8);
}

test "a category fed by two models names neither, and calibration is never assumed" {
    const hate = taxonomy.byName("speech.hate").?.id;
    var run = Run.begin(.{});
    var a: Analysis = .{};
    a.add(.{ .category = hate, .score = 0.8, .model_digest = 11 });
    run.step(&a);
    try t.expectEqual(@as(u64, 11), run.read(hate).?.model_digest);
    try t.expectEqual(Calibration.raw, run.read(hate).?.calibration);

    var b: Analysis = .{};
    b.add(.{ .category = hate, .score = 0.8, .model_digest = 12, .calibration = .calibrated });
    run.step(&b);
    try t.expect(run.read(hate).?.mixed_models);
    try t.expectEqual(@as(u64, 0), run.read(hate).?.model_digest);
    try t.expectEqual(Calibration.calibrated, run.read(hate).?.calibration);
}

test "the mean decays toward what just happened, and a hostile number cannot reach it" {
    const spam = taxonomy.byName("speech.spam").?.id;
    var run = Run.begin(.{ .threshold = 0.5, .enter = 1, .leave = 1, .decay_over = 4 });
    var high: Analysis = .{};
    high.add(observation(spam, 1.0, 0));
    for (0..8) |_| run.step(&high);
    try t.expectApproxEqAbs(@as(f32, 1.0), run.read(spam).?.mean(), 0.001);
    var low: Analysis = .{};
    low.add(observation(spam, 0.0, 0));
    for (0..4) |_| run.step(&low);
    const after_four = run.read(spam).?.mean();
    try t.expect(after_four < 0.5);
    for (0..8) |_| run.step(&low);
    // It keeps falling rather than settling where it was.
    try t.expect(run.read(spam).?.mean() < after_four / 2);

    var wild = Run.begin(.{ .threshold = std.math.nan(f32), .enter = 0, .leave = 0, .decay_over = 0 });
    try t.expectApproxEqAbs(@as(f32, 0.5), wild.config.threshold, 0.001);
    try t.expectEqual(@as(u32, 1), wild.config.enter);
    try t.expectEqual(@as(u32, 1), wild.config.decay_over);
    var nan_reading: Analysis = .{};
    nan_reading.add(.{ .category = spam, .score = 1.0 });
    wild.step(&nan_reading);
    try t.expect(wild.read(spam).?.mean() <= 1.0);
}

test "a run follows more categories than it can hold without growing" {
    var run = Run.begin(.{});
    var a: Analysis = .{};
    for (taxonomy.categories) |c| a.add(.{ .category = c.id, .score = 0.9 });
    run.step(&a);
    try t.expect(run.count <= max_tracked);
    try t.expect(run.count > 0);
}

test "a run that forgets keeps its settings and drops its readings" {
    const id = taxonomy.byName("hazard.fire").?.id;
    var run = Run.begin(.{ .threshold = 0.4, .enter = 2, .leave = 3 });
    var a: Analysis = .{};
    a.add(.{ .category = id, .score = 0.9 });
    run.step(&a);
    run.step(&a);
    try t.expect(run.present(id));
    run.forget();
    try t.expect(!run.present(id));
    try t.expectEqual(@as(u32, 0), run.count);
    try t.expectEqual(@as(f32, 0.4), run.config.threshold);
    try t.expectEqual(@as(u32, 2), run.config.enter);
}

test "a raw score abstains rather than answering a threshold" {
    try t.expectEqual(Decision.abstain, decide(0.99, .raw, 0.5));
    try t.expectEqual(Decision.above, decide(0.99, .calibrated, 0.5));
    try t.expectEqual(Decision.below, decide(0.2, .calibrated, 0.5));
    // The boundary belongs to above, and a number that is not a number
    // answers nothing at all.
    try t.expectEqual(Decision.above, decide(0.5, .calibrated, 0.5));
    try t.expectEqual(Decision.abstain, decide(std.math.nan(f32), .calibrated, 0.5));
    try t.expectEqual(Decision.abstain, decide(0.9, .calibrated, std.math.nan(f32)));
}

test "a presence built from raw readings reports no verdict" {
    const hate = taxonomy.byName("speech.hate").?.id;
    var run = Run.begin(.{ .threshold = 0.5, .enter = 1, .leave = 2 });
    var seen: Analysis = .{};
    seen.add(.{ .category = hate, .score = 0.9, .model_digest = 7 });
    for (0..4) |_| run.step(&seen);
    const raw = run.read(hate).?;
    try t.expectEqual(Presence.present, raw.presence);
    try t.expectEqual(Decision.abstain, raw.verdict(0.5));

    var measured = Run.begin(.{ .threshold = 0.5, .enter = 1, .leave = 2 });
    var measured_seen: Analysis = .{};
    measured_seen.add(.{ .category = hate, .score = 0.9, .model_digest = 7, .calibration = .calibrated });
    for (0..4) |_| measured.step(&measured_seen);
    try t.expectEqual(Decision.above, measured.read(hate).?.verdict(0.5));
}
