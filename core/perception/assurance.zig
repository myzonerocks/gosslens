//! Age assurance over a tracked face: a quality gate, a liveness challenge the
//! person answers with their own face, an age estimate read from a model, and
//! an outcome per age threshold with the model's error honoured. Nothing here
//! keeps a picture; it keeps numbers about one, and only until it is ended.

const std = @import("std");

pub const max_thresholds = 4;
pub const max_challenges = 4;
/// Estimates kept for the median; a wider window a host asks for is clamped.
pub const max_window = 32;
/// Age bands a banded model may report, which bounds the calibration arrays.
pub const max_bands = 16;

pub const Outcome = enum(u32) { inconclusive = 0, pass = 1, fail = 2 };

/// What the person is asked to do. A challenge is met by a movement a replayed
/// picture cannot make and a printed one cannot time.
pub const Challenge = enum(u32) { none = 0, blink = 1, turn_left = 2, turn_right = 3, smile = 4, nod = 5 };

pub const Phase = enum(u32) { idle = 0, quality = 1, challenge = 2, estimating = 3, done = 4 };

pub const LivenessReason = enum(u32) {
    none = 0,
    challenges_met = 1,
    still_picture = 2,
    timed_out = 3,
    spoof_score = 4,
    face_lost = 5,
    not_asked = 6,
    /// The face in view stopped being the one the run started on.
    subject_changed = 7,
    /// A passive model was required and did not produce enough readings.
    no_passive_evidence = 8,
    /// Passive scores alone carried it, no challenge having been asked for.
    passive_scores = 9,
};

pub const quality_no_face: u32 = 1 << 0;
pub const quality_many_faces: u32 = 1 << 1;
pub const quality_too_small: u32 = 1 << 2;
pub const quality_too_blurry: u32 = 1 << 3;
pub const quality_too_dark: u32 = 1 << 4;
pub const quality_too_bright: u32 = 1 << 5;
pub const quality_turned_away: u32 = 1 << 6;

pub const Config = struct {
    thresholds: [max_thresholds]f32 = @splat(0),
    threshold_count: u32 = 0,
    challenges: [max_challenges]Challenge = @splat(.none),
    challenge_count: u32 = 0,
    /// Years either side of the estimate that an outcome must clear. Zero
    /// takes the attached model's own stated error.
    margin_years: f32 = 0,
    /// Estimates to take the median over before the run is done.
    window: u32 = 8,
    /// The face's side as a fraction of the frame's shorter side.
    min_face_fraction: f32 = 0.12,
    min_sharpness: f32 = 0.15,
    /// Frames allowed for each challenge, and for the estimate afterwards.
    challenge_frames: u32 = 150,
    /// Frames of a face that never moves before it is read as a picture.
    still_frames: u32 = 90,
    /// A passive live score below this marks a presentation attack.
    spoof_floor: f32 = 0.5,
    /// Liveness may not pass on challenges alone: a passive model's readings
    /// are required, and too few of them leave the run inconclusive.
    require_passive: bool = false,
    /// The fewest passive readings and age estimates a decision may rest on.
    min_live_scores: u32 = 0,
    min_estimates: u32 = 0,
    /// The whole run's frame budget, zero for none, so a run that never
    /// reaches its models ends rather than waiting for ever.
    max_frames: u32 = 0,
    /// How sure a banded estimate must be before it decides a threshold.
    confidence: f32 = 0.9,
    /// How far the face may move between frames, as a fraction of its own
    /// side, before it reads as a different person.
    subject_jump: f32 = 0.5,
};

/// One tracked frame reduced to the numbers the run needs.
pub const Observation = struct {
    faces: u32 = 0,
    face_fraction: f32 = 0,
    sharpness: f32 = 0,
    luma: f32 = 0,
    clipped: f32 = 0,
    /// Positive when the nose moves toward the picture's right; pitch
    /// positive when the chin drops.
    yaw: f32 = 0,
    pitch: f32 = 0,
    blink: f32 = 0,
    smile: f32 = 0,
    /// Landmark displacement since the last face, as a fraction of the face side.
    motion: f32 = 0,
    /// A fresh estimate from the age model, in years.
    age: ?f32 = null,
    /// A fresh passive liveness score, one for live.
    live: ?f32 = null,
    /// How far the face moved since the last frame, as a fraction of its side.
    jump: f32 = 0,
    /// A fresh age-band distribution, when the model reports one.
    bands: ?[max_bands]f32 = null,
    band_count: u32 = 0,
};

fn finiteOr(v: f32, fallback: f32) f32 {
    return if (std.math.isFinite(v)) v else fallback;
}

pub const Assurance = struct {
    config: Config,
    phase: Phase = .idle,
    frames: u32 = 0,
    face_frames: u32 = 0,
    quality: u32 = quality_no_face,
    quality_streak: u32 = 0,
    challenge_index: u32 = 0,
    challenge_stage: u32 = 0,
    /// The head's resting angle when a turn or nod began, so the movement is
    /// judged against the person's own rest rather than a fixed zero.
    challenge_rest: f32 = 0,
    phase_frames: u32 = 0,
    lost_frames: u32 = 0,
    still_run: u32 = 0,
    liveness: Outcome = .inconclusive,
    reason: LivenessReason = .none,
    estimates: [max_window]f32 = @splat(0),
    estimate_count: u32 = 0,
    live_scores: u32 = 0,
    live_low: u32 = 0,
    /// The attached age model's stated error, the margin when none is configured.
    error_years: f32 = 0,
    /// The age bands summed over every reading, with the edges each covers, so
    /// a threshold is answered as a probability rather than a margin around one
    /// number.
    band_total: [max_bands]f32 = @splat(0),
    band_low: [max_bands]f32 = @splat(0),
    band_high: [max_bands]f32 = @splat(0),
    band_count: u32 = 0,
    band_reads: u32 = 0,

    pub fn begin(config_in: Config) Assurance {
        var config = config_in;
        config.window = @max(1, @min(config.window, max_window));
        config.threshold_count = @min(config.threshold_count, max_thresholds);
        config.challenge_count = @min(config.challenge_count, max_challenges);
        config.margin_years = @max(0, finiteOr(config.margin_years, 0));
        config.min_face_fraction = std.math.clamp(finiteOr(config.min_face_fraction, 0.12), 0, 1);
        config.min_sharpness = std.math.clamp(finiteOr(config.min_sharpness, 0.15), 0, 1);
        config.spoof_floor = std.math.clamp(finiteOr(config.spoof_floor, 0.5), 0, 1);
        config.challenge_frames = @max(1, config.challenge_frames);
        config.still_frames = @max(1, config.still_frames);
        config.confidence = std.math.clamp(finiteOr(config.confidence, 0.9), 0.5, 1.0);
        config.subject_jump = @max(0, finiteOr(config.subject_jump, 0.5));
        config.min_live_scores = @min(config.min_live_scores, 1000);
        config.min_estimates = @min(config.min_estimates, max_window);
        for (&config.thresholds) |*years| years.* = @max(0, finiteOr(years.*, 0));
        return .{ .config = config, .phase = .quality };
    }

    fn qualityOf(a: *const Assurance, obs: Observation) u32 {
        if (obs.faces == 0) return quality_no_face;
        if (obs.faces > 1) return quality_many_faces;
        var flags: u32 = 0;
        if (!(obs.face_fraction >= a.config.min_face_fraction)) flags |= quality_too_small;
        if (!(obs.sharpness >= a.config.min_sharpness)) flags |= quality_too_blurry;
        if (!(obs.luma >= 0.2)) flags |= quality_too_dark;
        if (!(obs.luma <= 0.85) or !(obs.clipped <= 0.25)) flags |= quality_too_bright;
        if (!(@abs(obs.yaw) <= 0.5) or !(@abs(obs.pitch) <= 0.5)) flags |= quality_turned_away;
        return flags;
    }

    /// Whether the current challenge is met by this frame, advancing its stages.
    fn advanceChallenge(a: *Assurance, obs: Observation) bool {
        const which = a.config.challenges[a.challenge_index];
        const stage = a.challenge_stage;
        switch (which) {
            .none => return true,
            .blink => {
                if (stage == 0 and obs.blink < 0.3) a.challenge_stage = 1;
                if (stage == 1 and obs.blink > 0.6) a.challenge_stage = 2;
                if (stage == 2 and obs.blink < 0.3) return true;
            },
            .turn_left, .turn_right => {
                if (stage == 0) {
                    a.challenge_rest = obs.yaw;
                    a.challenge_stage = 1;
                    return false;
                }
                const moved = obs.yaw - a.challenge_rest;
                const away = if (which == .turn_left) moved < -0.3 else moved > 0.3;
                if (stage == 1 and away) a.challenge_stage = 2;
                if (stage == 2 and @abs(moved) < 0.1) return true;
            },
            .smile => {
                if (stage == 0 and obs.smile < 0.3) a.challenge_stage = 1;
                if (stage == 1 and obs.smile > 0.5) return true;
            },
            .nod => {
                if (stage == 0) {
                    a.challenge_rest = obs.pitch;
                    a.challenge_stage = 1;
                    return false;
                }
                const moved = obs.pitch - a.challenge_rest;
                if (stage == 1 and moved > 0.25) a.challenge_stage = 2;
                if (stage == 2 and @abs(moved) < 0.1) return true;
            },
        }
        return false;
    }

    fn finish(a: *Assurance, liveness: Outcome, reason: LivenessReason) void {
        a.liveness = liveness;
        a.reason = reason;
        a.phase = .done;
    }

    /// Takes the band centres an attached model reports and turns them into
    /// the edges each band covers, each boundary the midpoint between two
    /// centres, so the distribution integrates against an age.
    pub fn setBands(a: *Assurance, centres: []const f32, floor: f32, ceiling: f32) void {
        a.band_count = 0;
        a.band_reads = 0;
        a.band_total = @splat(0);
        const n = @min(centres.len, max_bands);
        if (n == 0) return;
        for (0..n) |i| {
            if (!std.math.isFinite(centres[i])) return;
            if (i > 0 and !(centres[i] > centres[i - 1])) return;
        }
        for (0..n) |i| {
            a.band_low[i] = if (i == 0) floor else (centres[i - 1] + centres[i]) * 0.5;
            a.band_high[i] = if (i + 1 == n) @max(ceiling, centres[i]) else (centres[i] + centres[i + 1]) * 0.5;
        }
        a.band_count = @intCast(n);
    }

    fn keepBands(a: *Assurance, bands: [max_bands]f32, count: u32) void {
        if (a.band_count == 0 or count != a.band_count) return;
        var total: f32 = 0;
        for (bands[0..a.band_count]) |p| {
            if (!(p >= 0 and p <= 1)) return;
            total += p;
        }
        if (!(total > 0)) return;
        for (0..a.band_count) |i| a.band_total[i] += bands[i] / total;
        a.band_reads +|= 1;
    }

    /// How likely the person is at least `threshold` years old, read off the
    /// mean band distribution with an even spread inside each band. Null when
    /// no banded reading landed.
    pub fn probability(a: *const Assurance, threshold: f32) ?f32 {
        if (a.band_reads == 0 or a.band_count == 0) return null;
        const reads: f32 = @floatFromInt(a.band_reads);
        var above: f32 = 0;
        var total: f32 = 0;
        for (0..a.band_count) |i| {
            const p = a.band_total[i] / reads;
            total += p;
            const low = a.band_low[i];
            const high = a.band_high[i];
            const span = high - low;
            const share: f32 = if (!(span > 0))
                (if (low >= threshold) 1 else 0)
            else
                std.math.clamp((high - threshold) / span, 0, 1);
            above += p * share;
        }
        if (!(total > 0)) return null;
        const value = above / total;
        return if (std.math.isFinite(value)) std.math.clamp(value, 0, 1) else null;
    }

    fn keepEstimate(a: *Assurance, years: f32) void {
        if (!std.math.isFinite(years) or a.estimate_count >= a.config.window) return;
        a.estimates[a.estimate_count] = std.math.clamp(years, 0, 120);
        a.estimate_count += 1;
    }

    /// Forgets every reading taken so far, which is what a model arriving
    /// mid-run forces: evidence from two different nets is not one body of
    /// evidence, and mixing them would decide on neither.
    pub fn forgetEvidence(a: *Assurance) void {
        a.estimate_count = 0;
        a.estimates = @splat(0);
        a.band_total = @splat(0);
        a.band_reads = 0;
        a.live_scores = 0;
        a.live_low = 0;
    }

    pub fn step(a: *Assurance, obs: Observation) void {
        if (a.phase == .done or a.phase == .idle) return;
        a.frames +|= 1;
        a.phase_frames +|= 1;
        // The whole run is bounded, not only each challenge: a person who never
        // clears the quality gate gets an answer rather than an open session.
        if (a.config.max_frames > 0 and a.frames >= a.config.max_frames) {
            a.finish(.inconclusive, .timed_out);
            return;
        }
        // A face that jumps across the frame is a different face. The first
        // tracked frame has nothing to jump from.
        if (obs.faces == 1 and a.face_frames > 0 and obs.jump > a.config.subject_jump) {
            a.finish(.fail, .subject_changed);
            return;
        }
        a.quality = a.qualityOf(obs);
        const good = a.quality == 0;
        if (obs.faces == 1) {
            a.face_frames +|= 1;
            if (obs.motion > 0.004) a.still_run = 0 else a.still_run +|= 1;
        }
        if (obs.live) |score| {
            a.live_scores +|= 1;
            if (!(score >= a.config.spoof_floor)) a.live_low +|= 1;
        }
        // An estimate is worth keeping on any good frame, so the challenge
        // frames also feed the median and the person waits less.
        if (good) {
            if (obs.age) |years| a.keepEstimate(years);
            if (obs.bands) |bands| a.keepBands(bands, obs.band_count);
        }
        // A face that never moves across the whole window is a picture, whatever
        // the model thinks of it. Only a run that asked for liveness judges it.
        if (a.config.challenge_count > 0 and a.still_run >= a.config.still_frames) {
            a.finish(.fail, .still_picture);
            return;
        }
        switch (a.phase) {
            .quality => {
                if (good) {
                    a.quality_streak += 1;
                    if (a.quality_streak >= 3) {
                        a.phase_frames = 0;
                        a.phase = if (a.config.challenge_count > 0) .challenge else .estimating;
                    }
                } else a.quality_streak = 0;
            },
            .challenge => {
                if (obs.faces != 1) {
                    a.lost_frames +|= 1;
                    if (a.lost_frames >= a.config.challenge_frames) {
                        a.finish(.fail, .face_lost);
                        return;
                    }
                } else {
                    a.lost_frames = 0;
                    if (a.advanceChallenge(obs)) {
                        a.challenge_index += 1;
                        a.challenge_stage = 0;
                        a.phase_frames = 0;
                        if (a.challenge_index >= a.config.challenge_count) {
                            a.phase = .estimating;
                            if (@max(a.estimate_count, a.band_reads) >= a.config.window) a.settle();
                        }
                        return;
                    }
                }
                if (a.phase_frames >= a.config.challenge_frames) a.finish(.inconclusive, .timed_out);
            },
            .estimating => {
                // A banded model may report only its distribution, so either
                // kind of reading fills the window.
                const reads = @max(a.estimate_count, a.band_reads);
                if (reads >= a.config.window or a.phase_frames >= a.config.challenge_frames) a.settle();
            },
            .idle, .done => {},
        }
    }

    /// Closes a run whose challenges are all met: the passive score has the
    /// last word, then the challenges themselves.
    fn settle(a: *Assurance) void {
        // Half the readings calling it a spoof is not a pass: an attempt has to
        // clear the floor on most of them, not merely tie.
        if (a.live_scores > 0 and a.live_low * 2 >= a.live_scores) return a.finish(.fail, .spoof_score);
        // A passive model that was required and produced too little is an
        // absence of evidence, which decides nothing either way.
        if (a.config.require_passive and a.live_scores < @max(1, a.config.min_live_scores)) {
            return a.finish(.inconclusive, .no_passive_evidence);
        }
        if (a.config.challenge_count == 0) {
            if (a.config.require_passive) return a.finish(.pass, .passive_scores);
            return a.finish(.inconclusive, .not_asked);
        }
        a.finish(.pass, .challenges_met);
    }

    pub fn done(a: *const Assurance) bool {
        return a.phase == .done;
    }

    /// The challenge the person should be asked for now, none outside that phase.
    pub fn currentChallenge(a: *const Assurance) Challenge {
        if (a.phase != .challenge or a.challenge_index >= a.config.challenge_count) return .none;
        return a.config.challenges[a.challenge_index];
    }

    /// The median of the estimates taken, or null before the first.
    pub fn estimate(a: *const Assurance) ?f32 {
        const n: usize = a.estimate_count;
        if (n == 0) return null;
        var sorted: [max_window]f32 = a.estimates;
        std.mem.sort(f32, sorted[0..n], {}, std.sort.asc(f32));
        if (n % 2 == 1) return sorted[n / 2];
        return (sorted[n / 2 - 1] + sorted[n / 2]) * 0.5;
    }

    /// Years either side of the estimate an outcome must clear: the configured
    /// margin, else the model's own error, and never under a year.
    pub fn margin(a: *const Assurance) f32 {
        if (a.config.margin_years > 0) return a.config.margin_years;
        return @max(1, finiteOr(a.error_years, 1));
    }

    /// Whether enough of what the run was told to gather actually landed.
    pub fn evidenceEnough(a: *const Assurance) bool {
        if (a.estimate_count < a.config.min_estimates) return false;
        if (a.config.require_passive and a.live_scores < @max(1, a.config.min_live_scores)) return false;
        return true;
    }

    /// Pass, inconclusive or fail at one age. A model reporting bands is
    /// answered as a probability against the run's confidence; one reporting a
    /// number falls back to the margin around it.
    pub fn outcome(a: *const Assurance, threshold: f32) Outcome {
        if (!a.evidenceEnough()) return .inconclusive;
        if (a.probability(threshold)) |p| {
            if (p >= a.config.confidence) return .pass;
            if (p <= 1 - a.config.confidence) return .fail;
            return .inconclusive;
        }
        const years = a.estimate() orelse return .inconclusive;
        const m = a.margin();
        if (years - m >= threshold) return .pass;
        if (years + m < threshold) return .fail;
        return .inconclusive;
    }
};

const t = std.testing;

fn goodFace(age: ?f32) Observation {
    return .{ .faces = 1, .face_fraction = 0.3, .sharpness = 0.5, .luma = 0.5, .clipped = 0, .motion = 0.01, .age = age };
}

test "a run waits at the quality gate until a face is usable, then estimates" {
    var a = Assurance.begin(.{ .thresholds = .{ 16, 18, 0, 0 }, .threshold_count = 2, .window = 4 });
    try t.expectEqual(Phase.quality, a.phase);
    a.step(.{ .faces = 0 });
    try t.expect(a.quality & quality_no_face != 0);
    a.step(.{ .faces = 1, .face_fraction = 0.05, .sharpness = 0.5, .luma = 0.5 });
    try t.expect(a.quality & quality_too_small != 0);
    a.step(.{ .faces = 1, .face_fraction = 0.3, .sharpness = 0.01, .luma = 0.5 });
    try t.expect(a.quality & quality_too_blurry != 0);
    try t.expectEqual(Phase.quality, a.phase);
    for (0..3) |_| a.step(goodFace(null));
    try t.expectEqual(Phase.estimating, a.phase);
    for ([_]f32{ 23, 25, 24, 60 }) |years| a.step(goodFace(years));
    try t.expect(a.done());
    // The median shrugs off the one wild estimate.
    try t.expectApproxEqAbs(@as(f32, 24.5), a.estimate().?, 0.01);
    a.error_years = 4;
    try t.expectEqual(Outcome.pass, a.outcome(16));
    try t.expectEqual(Outcome.pass, a.outcome(18));
    try t.expectEqual(Outcome.inconclusive, a.outcome(22));
    try t.expectEqual(Outcome.fail, a.outcome(40));
    // Liveness was never asked for, and says so rather than passing.
    try t.expectEqual(Outcome.inconclusive, a.liveness);
    try t.expectEqual(LivenessReason.not_asked, a.reason);
}

test "a blink and a turn answer the challenges, and a timed out one is inconclusive" {
    var a = Assurance.begin(.{ .challenges = .{ .blink, .turn_left, .none, .none }, .challenge_count = 2, .window = 2, .challenge_frames = 20 });
    for (0..3) |_| a.step(goodFace(30));
    try t.expectEqual(Phase.challenge, a.phase);
    try t.expectEqual(Challenge.blink, a.currentChallenge());
    var open = goodFace(30);
    open.blink = 0.1;
    var shut = goodFace(30);
    shut.blink = 0.9;
    a.step(open);
    a.step(shut);
    a.step(open);
    try t.expectEqual(Challenge.turn_left, a.currentChallenge());
    // The turn is judged from where the head rested, not from zero.
    var rest = goodFace(30);
    rest.yaw = 0.2;
    var turned = goodFace(30);
    turned.yaw = -0.3;
    a.step(rest);
    a.step(turned);
    a.step(rest);
    try t.expect(a.done());
    try t.expectEqual(Outcome.pass, a.liveness);
    try t.expectEqual(LivenessReason.challenges_met, a.reason);

    var b = Assurance.begin(.{ .challenges = .{ .smile, .none, .none, .none }, .challenge_count = 1, .challenge_frames = 5 });
    for (0..3) |_| b.step(goodFace(null));
    for (0..6) |_| b.step(goodFace(null));
    try t.expect(b.done());
    try t.expectEqual(Outcome.inconclusive, b.liveness);
    try t.expectEqual(LivenessReason.timed_out, b.reason);
}

test "a face that never moves is a picture, and a low passive score is a spoof" {
    var a = Assurance.begin(.{ .challenges = .{ .blink, .none, .none, .none }, .challenge_count = 1, .still_frames = 10, .challenge_frames = 100 });
    var frozen = goodFace(null);
    frozen.motion = 0;
    for (0..12) |_| a.step(frozen);
    try t.expect(a.done());
    try t.expectEqual(Outcome.fail, a.liveness);
    try t.expectEqual(LivenessReason.still_picture, a.reason);

    var b = Assurance.begin(.{ .challenges = .{ .smile, .none, .none, .none }, .challenge_count = 1, .window = 1 });
    var flat = goodFace(30);
    flat.live = 0.1;
    for (0..4) |_| b.step(flat);
    var grin = flat;
    grin.smile = 0.9;
    b.step(grin);
    try t.expect(b.done());
    try t.expectEqual(Outcome.fail, b.liveness);
    try t.expectEqual(LivenessReason.spoof_score, b.reason);
}

fn bandedFace(bands: [max_bands]f32, count: u32) Observation {
    var obs = goodFace(null);
    obs.bands = bands;
    obs.band_count = count;
    return obs;
}

test "a banded estimate answers a threshold as a probability, not a margin" {
    var a = Assurance.begin(.{ .thresholds = .{ 18, 0, 0, 0 }, .threshold_count = 1, .window = 2, .confidence = 0.9 });
    // Bands centred like a published age model's, mostly adult.
    a.setBands(&.{ 1, 5, 10, 17.5, 28.5, 40.5, 50.5, 80 }, 0, 100);
    var p: [max_bands]f32 = @splat(0);
    p[4] = 0.8;
    p[5] = 0.2;
    for (0..3) |_| a.step(goodFace(null));
    a.step(bandedFace(p, 8));
    a.step(bandedFace(p, 8));
    try t.expect(a.done());
    // Every band sits above 23, so eighteen is cleared outright where an
    // eight-year margin around the mean could not have decided it.
    try t.expectApproxEqAbs(@as(f32, 1.0), a.probability(18).?, 0.001);
    try t.expectEqual(Outcome.pass, a.outcome(18));
    try t.expectEqual(Outcome.fail, a.outcome(60));
    // Half the mass under a threshold decides neither way.
    var split: [max_bands]f32 = @splat(0);
    split[3] = 0.5;
    split[4] = 0.5;
    var b = Assurance.begin(.{ .thresholds = .{ 18, 0, 0, 0 }, .threshold_count = 1, .window = 1, .confidence = 0.9 });
    b.setBands(&.{ 1, 5, 10, 17.5, 28.5, 40.5, 50.5, 80 }, 0, 100);
    for (0..3) |_| b.step(goodFace(null));
    b.step(bandedFace(split, 8));
    try t.expectEqual(Outcome.inconclusive, b.outcome(18));
}

test "a required passive model that says nothing leaves liveness inconclusive" {
    var a = Assurance.begin(.{
        .challenges = .{ .blink, .none, .none, .none },
        .challenge_count = 1,
        .window = 1,
        .require_passive = true,
        .min_live_scores = 3,
    });
    for (0..3) |_| a.step(goodFace(30));
    var open = goodFace(30);
    open.blink = 0.1;
    var shut = goodFace(30);
    shut.blink = 0.9;
    a.step(open);
    a.step(shut);
    a.step(open);
    try t.expect(a.done());
    try t.expectEqual(Outcome.inconclusive, a.liveness);
    try t.expectEqual(LivenessReason.no_passive_evidence, a.reason);
    // And the age outcome refuses to stand on evidence the run required.
    try t.expectEqual(Outcome.inconclusive, a.outcome(18));

    // Exactly half the readings calling it a spoof is a refusal, not a pass.
    var b = Assurance.begin(.{ .challenges = .{ .smile, .none, .none, .none }, .challenge_count = 1, .window = 1 });
    for (0..3) |_| b.step(goodFace(30));
    var low = goodFace(30);
    low.live = 0.1;
    var high = goodFace(30);
    high.live = 0.9;
    b.step(low);
    b.step(high);
    var grin = goodFace(30);
    grin.smile = 0.9;
    b.step(grin);
    try t.expect(b.done());
    try t.expectEqual(Outcome.fail, b.liveness);
    try t.expectEqual(LivenessReason.spoof_score, b.reason);
}

test "a passive-only run passes on its scores, and a swapped model forgets what it read" {
    var a = Assurance.begin(.{ .thresholds = .{ 18, 0, 0, 0 }, .threshold_count = 1, .window = 2, .require_passive = true, .min_live_scores = 2 });
    for (0..3) |_| a.step(goodFace(null));
    var live = goodFace(30);
    live.live = 0.9;
    a.step(live);
    a.step(live);
    try t.expect(a.done());
    try t.expectEqual(Outcome.pass, a.liveness);
    try t.expectEqual(LivenessReason.passive_scores, a.reason);
    try t.expectEqual(@as(u32, 2), a.live_scores);

    a.forgetEvidence();
    try t.expectEqual(@as(u32, 0), a.estimate_count);
    try t.expectEqual(@as(u32, 0), a.live_scores);
    try t.expectEqual(@as(?f32, null), a.estimate());
}

test "a face that jumps is a different face, and a run that never settles ends" {
    var a = Assurance.begin(.{ .thresholds = .{ 18, 0, 0, 0 }, .threshold_count = 1, .subject_jump = 0.4 });
    for (0..3) |_| a.step(goodFace(null));
    var jumped = goodFace(null);
    jumped.jump = 0.9;
    a.step(jumped);
    try t.expect(a.done());
    try t.expectEqual(Outcome.fail, a.liveness);
    try t.expectEqual(LivenessReason.subject_changed, a.reason);

    var b = Assurance.begin(.{ .thresholds = .{ 18, 0, 0, 0 }, .threshold_count = 1, .max_frames = 5 });
    for (0..6) |_| b.step(.{ .faces = 0 });
    try t.expect(b.done());
    try t.expectEqual(LivenessReason.timed_out, b.reason);
    try t.expectEqual(Outcome.inconclusive, b.outcome(18));
}

test "the configuration is clamped and a hostile number cannot reach a cast" {
    var a = Assurance.begin(.{ .window = 1000, .margin_years = std.math.nan(f32), .thresholds = .{ std.math.inf(f32), -3, 0, 0 }, .threshold_count = 9 });
    try t.expectEqual(@as(u32, max_window), a.config.window);
    try t.expectEqual(@as(u32, max_thresholds), a.config.threshold_count);
    try t.expectEqual(@as(f32, 0), a.config.margin_years);
    try t.expectEqual(@as(f32, 0), a.config.thresholds[1]);
    for (0..3) |_| a.step(goodFace(null));
    a.step(goodFace(std.math.nan(f32)));
    try t.expectEqual(@as(u32, 0), a.estimate_count);
    try t.expectEqual(Outcome.inconclusive, a.outcome(16));
}
