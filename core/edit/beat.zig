//! The musical grid an automatic edit cuts on. A track's onset-strength
//! envelope gives a tempo by weighted autocorrelation, a beat phase by comb
//! alignment, bar lines from the beat carrying the most onset energy, and
//! section changes from a per-bar novelty curve. Model-free and deterministic.

const std = @import("std");
const fft = @import("fft");

/// The analysis window and its advance. A 1024-sample window at 48 kHz is 21 ms
/// of signal every 11 ms, fine enough to place a beat well inside the 20 ms a
/// listener can tell apart and coarse enough that a three-minute track's
/// envelope stays under twenty thousand values.
pub const window_size = 1024;
pub const hop_size = 512;

/// The tempo range searched, and the log-normal prior that resolves the octave
/// ambiguity every autocorrelation has: 70 bpm and 140 bpm correlate alike, and
/// the prior picks the one a listener taps.
pub const min_bpm: f32 = 60.0;
pub const max_bpm: f32 = 190.0;
const prior_bpm: f32 = 118.0;
const prior_width: f32 = 0.9;

/// The most section changes a grid reports. A song with more than this many
/// distinct passages is past what a short montage can follow anyway.
pub const max_sections = 32;
/// Bars of accent an analysis keeps.
pub const max_accent: usize = 128;

/// A regular grid over a track: the tempo, the time of its first beat, and the
/// bar it falls in. Beats are derived rather than listed, so the grid stays one
/// small value a caller can hold and ask. Frozen layout.
pub const Grid = extern struct {
    tempo_bpm: f32 = 0,
    /// How peaked the tempo estimate was, 0 flat to 1 unmistakable. Speech or
    /// a field recording reads near zero and a caller should not cut to it.
    confidence: f32 = 0,
    first_beat_us: i64 = 0,
    beat_period_us: i64 = 0,
    duration_us: i64 = 0,
    beat_count: u32 = 0,
    beats_per_bar: u32 = 4,
    /// Which beat of the grid is a bar line: bars fall on this beat and every
    /// `beats_per_bar` after it.
    downbeat_index: u32 = 0,
    section_count: u32 = 0,

    /// The start of beat `index`, in microseconds from the track's start.
    pub fn beatUs(g: Grid, index: u32) i64 {
        return g.first_beat_us + @as(i64, index) * g.beat_period_us;
    }

    /// The beat nearest a time, clamped to the grid's own range.
    pub fn nearestBeat(g: Grid, t_us: i64) u32 {
        if (g.beat_period_us <= 0 or g.beat_count == 0) return 0;
        const rel = t_us - g.first_beat_us;
        if (rel <= 0) return 0;
        const half = @divTrunc(g.beat_period_us, 2);
        const idx = @divTrunc(rel + half, g.beat_period_us);
        return @intCast(std.math.clamp(idx, 0, @as(i64, g.beat_count - 1)));
    }

    /// The start of bar `bar`, counting the first whole bar as zero.
    pub fn barUs(g: Grid, bar: u32) i64 {
        return g.beatUs(g.downbeat_index + bar * g.beats_per_bar);
    }

    /// Whether the grid is worth cutting to: a tempo in range and a confident
    /// enough estimate that the beats are really where it says.
    pub fn usable(g: Grid) bool {
        return g.tempo_bpm >= min_bpm and g.tempo_bpm <= max_bpm and g.confidence >= 0.15 and g.beat_count >= 4;
    }
};

/// A grid plus the times its sections change, the first entry being the track's
/// own first bar. A caller that wants only the chorus cuts between two of these.
pub const Analysis = struct {
    grid: Grid = .{},
    sections: [max_sections]i64 = @splat(0),
    /// How hard each bar lands, 0 to 1 against the track's loudest bar. The
    /// curve that finds the sections, kept instead of dropped.
    accent: [max_accent]f32 = @splat(0),
    accent_len: u32 = 0,
    /// Bars a phrase runs for, or zero where the track did not say.
    phrase_bars: u32 = 0,

    pub fn accentSlice(a: *const Analysis) []const f32 {
        return a.accent[0..@min(a.accent_len, max_accent)];
    }

    pub fn sectionsSlice(a: *const Analysis) []const i64 {
        return a.sections[0..@min(a.grid.section_count, max_sections)];
    }
};

/// The time at the centre of envelope frame `n`, which is where the flux it
/// holds was measured.
fn frameUs(n: usize, sample_rate: u32) i64 {
    const samples = @as(f64, @floatFromInt(n * hop_size + window_size / 2));
    return @intFromFloat(samples * 1_000_000.0 / @as(f64, @floatFromInt(sample_rate)));
}

/// The onset-strength envelope: half-wave-rectified spectral flux per hop, with
/// its local mean removed and its spread normalized, so a quiet passage and a
/// loud one contribute alike. One value per hop; the caller owns the slice.
pub fn envelope(gpa: std.mem.Allocator, samples: []const f32, frame_count: u32, channels: u32) ![]f32 {
    if (frame_count < window_size or channels == 0) return gpa.alloc(f32, 0);
    const frames = (@as(usize, frame_count) - window_size) / hop_size + 1;
    const out = try gpa.alloc(f32, frames);
    errdefer gpa.free(out);

    var window: [window_size]f32 = undefined;
    for (&window, 0..) |*w, i| {
        const phase = 2.0 * std.math.pi * @as(f32, @floatFromInt(i)) / @as(f32, window_size - 1);
        w.* = 0.5 - 0.5 * @cos(phase);
    }
    var prev: [window_size / 2]f32 = @splat(0);
    var re: [window_size]f32 = undefined;
    var im: [window_size]f32 = undefined;

    for (0..frames) |n| {
        const base = n * hop_size;
        for (0..window_size) |i| {
            var sum: f32 = 0;
            const at = (base + i) * channels;
            for (0..channels) |c| sum += samples[at + c];
            re[i] = sum / @as(f32, @floatFromInt(channels)) * window[i];
            im[i] = 0;
        }
        fft.transform(window_size, &re, &im, false);
        var flux: f32 = 0;
        for (1..window_size / 2) |k| {
            const mag = @sqrt(re[k] * re[k] + im[k] * im[k]);
            flux += @max(mag - prev[k], 0);
            prev[k] = mag;
        }
        out[n] = flux;
    }
    try normalize(gpa, out);
    smooth(out);
    return out;
}

/// Spreads each onset with a binomial kernel wide enough that where a beat
/// falls inside its hop stops mattering. Without it a period of thirty-seven
/// and a half hops shapes every other onset differently, and the envelope
/// repeats more exactly at twice the tempo than at the real one.
const smooth_passes = 4;

fn smooth(env: []f32) void {
    if (env.len < 5) return;
    var pass: usize = 0;
    while (pass < smooth_passes) : (pass += 1) {
        var prev: f32 = env[0];
        var i: usize = 1;
        while (i + 1 < env.len) : (i += 1) {
            const here = env[i];
            env[i] = 0.25 * prev + 0.5 * here + 0.25 * env[i + 1];
            prev = here;
        }
    }
}

/// Removes each value's local mean and divides by the whole envelope's spread,
/// so the autocorrelation reads rhythm rather than loudness. The running mean
/// comes off a prefix sum of the original values, because writing the result
/// back into the same slice would otherwise poison the window behind it.
fn normalize(gpa: std.mem.Allocator, env: []f32) !void {
    if (env.len == 0) return;
    // Enough context to span a beat at any tempo in range, short enough to
    // follow a build.
    const span: usize = @max(8, env.len / 64);
    const prefix = try gpa.alloc(f64, env.len + 1);
    defer gpa.free(prefix);
    prefix[0] = 0;
    for (env, 0..) |v, i| prefix[i + 1] = prefix[i] + @as(f64, v);

    var sum: f64 = 0;
    var sum_sq: f64 = 0;
    for (0..env.len) |i| {
        const lo = if (i > span) i - span else 0;
        const hi = @min(i + span, env.len - 1);
        const local = (prefix[hi + 1] - prefix[lo]) / @as(f64, @floatFromInt(hi - lo + 1));
        const v = @max(@as(f64, env[i]) - local, 0);
        env[i] = @floatCast(v);
        sum += v;
        sum_sq += v * v;
    }
    const n: f64 = @floatFromInt(env.len);
    const mean = sum / n;
    const spread = @sqrt(@max(sum_sq / n - mean * mean, 0));
    if (spread <= 1e-9) return;
    for (env) |*v| v.* = @floatCast(@as(f64, v.*) / spread);
}

/// The envelope read at a fractional position, so a period that is not a
/// whole number of hops is scored as fairly as one that is.
fn sampleAt(env: []const f32, x: f64) f32 {
    if (x < 0) return 0;
    const whole = @floor(x);
    const i: usize = @intFromFloat(whole);
    if (i >= env.len) return 0;
    if (i + 1 >= env.len) return env[i];
    const f: f32 = @floatCast(x - whole);
    return env[i] * (1.0 - f) + env[i + 1] * f;
}

/// The mean onset strength a comb of `period` spikes starting at `phase`
/// lands on.
fn combScore(env: []const f32, phase: f64, period: f64) f32 {
    if (period <= 1) return 0;
    var acc: f32 = 0;
    var hits: f32 = 0;
    var k: usize = 0;
    while (true) : (k += 1) {
        const at = phase + @as(f64, @floatFromInt(k)) * period;
        if (at >= @as(f64, @floatFromInt(env.len - 1))) break;
        acc += sampleAt(env, at);
        hits += 1;
    }
    return if (hits > 0) acc / hits else 0;
}

/// The best phase for a period, and what it scored.
fn bestPhase(env: []const f32, period: f64) struct { phase: f64, score: f32 } {
    const steps: usize = @max(1, @as(usize, @intFromFloat(@ceil(period))));
    var best: f64 = 0;
    var best_score: f32 = -1;
    for (0..steps) |p| {
        const phase: f64 = @floatFromInt(p);
        const score = combScore(env, phase, period);
        if (score > best_score) {
            best_score = score;
            best = phase;
        }
    }
    return .{ .phase = best, .score = best_score };
}

/// How finely the tempo search steps, in beats per minute.
const tempo_step: f32 = 0.5;
/// How far either side of the autocorrelation's pick the comb refines, and in
/// how many steps. Four percent covers the whole-hop bias without reaching
/// another beat level.
const refine_span: f64 = 0.04;
const refine_steps: usize = 160;

/// How much the envelope agrees with itself `lag` frames later. Read at a
/// fractional lag, because a tempo whose period is not a whole number of hops
/// would otherwise lose to twice itself, where the rounding happens to cancel.
fn autocorrelation(env: []const f32, lag: f64) f32 {
    const span = @as(f64, @floatFromInt(env.len)) - lag;
    if (span < 8) return 0;
    const upto: usize = @intFromFloat(span);
    var acc: f64 = 0;
    for (0..upto) |n| acc += @as(f64, env[n]) * @as(f64, sampleAt(env, @as(f64, @floatFromInt(n)) + lag));
    return @floatCast(acc / span);
}

const Estimate = struct { bpm: f32, phase: f64, confidence: f32 };

/// The tempo and beat phase the envelope most agrees with. Autocorrelation
/// scores a period and twice that period alike, which is what makes the
/// log-normal prior the thing that decides between them; the comb then places
/// the phase.
fn estimateGrid(env: []const f32, env_rate: f64) Estimate {
    const none: Estimate = .{ .bpm = 0, .phase = 0, .confidence = 0 };
    if (env.len < 32) return none;
    const steps: usize = @intFromFloat((max_bpm - min_bpm) / tempo_step);

    var best_bpm: f64 = 0;
    var best_weighted: f32 = -1;
    var total: f64 = 0;
    var counted: usize = 0;
    for (0..steps + 1) |i| {
        const bpm: f64 = @as(f64, min_bpm) + @as(f64, @floatFromInt(i)) * @as(f64, tempo_step);
        const lag = 60.0 * env_rate / bpm;
        if (lag * 2 >= @as(f64, @floatFromInt(env.len))) continue;
        const octave = std.math.log2(bpm / @as(f64, prior_bpm)) / @as(f64, prior_width);
        const weighted: f32 = @floatCast(@as(f64, autocorrelation(env, lag)) * @exp(-0.5 * octave * octave));
        total += weighted;
        counted += 1;
        if (weighted > best_weighted) {
            best_weighted = weighted;
            best_bpm = bpm;
        }
    }
    if (counted == 0 or best_weighted <= 0) return none;

    // Autocorrelation settles the octave but leans toward whole-hop lags, so
    // the comb refines period and phase together in a narrow window where
    // there is no octave left to confuse it.
    var bpm = best_bpm;
    var phase: f64 = 0;
    var best_fit: f32 = -1;
    var fine: usize = 0;
    while (fine <= refine_steps) : (fine += 1) {
        const candidate = best_bpm * (1.0 - refine_span) + @as(f64, @floatFromInt(fine)) * (best_bpm * 2.0 * refine_span / @as(f64, refine_steps));
        if (candidate < min_bpm or candidate > max_bpm) continue;
        const hit = bestPhase(env, 60.0 * env_rate / candidate);
        if (hit.score > best_fit) {
            best_fit = hit.score;
            bpm = candidate;
            phase = hit.phase;
        }
    }
    const mean = total / @as(f64, @floatFromInt(counted));
    const confidence = std.math.clamp(1.0 - mean / @as(f64, best_weighted), 0.0, 1.0);
    return .{ .bpm = @floatCast(bpm), .phase = phase, .confidence = @floatCast(confidence) };
}

/// Which beat of each bar carries the most onset energy, which is the bar line.
fn estimateDownbeat(env: []const f32, phase: f64, period: f64, beats_per_bar: u32) u32 {
    var best_at: u32 = 0;
    var best: f64 = -1;
    for (0..beats_per_bar) |b| {
        var acc: f64 = 0;
        var k: usize = 0;
        while (true) : (k += 1) {
            const beat = b + k * beats_per_bar;
            const at = phase + @as(f64, @floatFromInt(beat)) * period;
            const idx: usize = @intFromFloat(@round(at));
            if (idx >= env.len) break;
            acc += env[idx];
        }
        if (acc > best) {
            best = acc;
            best_at = @intCast(b);
        }
    }
    return best_at;
}

/// Bars whose loudness jumps from the bar before, which is where a passage
/// changes. Writes times into `out` and returns how many it found.
/// Scales a bar-energy curve into 0 to 1 against its own loudest bar, so an
/// accent means the same on a quiet track as on a loud one.
fn normaliseAccent(accent: []f32) void {
    var top: f32 = 0;
    for (accent) |v| top = @max(top, v);
    if (top <= 0) return;
    for (accent) |*v| v.* = v.* / top;
}

/// Bars a phrase runs for, read from the spacing of the passage changes the
/// analysis found. Zero when there were too few to say, because a guess here
/// would place cuts confidently in the wrong place.
fn phraseBars(sections: []const i64, grid: Grid) u32 {
    if (sections.len < 2) return 0;
    const bar_us = grid.beat_period_us * @as(i64, grid.beats_per_bar);
    if (bar_us <= 0) return 0;
    var shortest: i64 = std.math.maxInt(i64);
    for (1..sections.len) |i| {
        const gap = sections[i] - sections[i - 1];
        if (gap > 0) shortest = @min(shortest, gap);
    }
    if (shortest == std.math.maxInt(i64)) return 0;
    const bars = @divTrunc(shortest, bar_us);
    if (bars <= 0) return 0;
    return @intCast(@min(bars, 64));
}

fn findSections(samples: []const f32, frame_count: u32, sample_rate: u32, channels: u32, grid: Grid, out: *[max_sections]i64, accent: []f32, accent_len: *u32) u32 {
    if (grid.beat_period_us <= 0) return 0;
    const bar_us = grid.beat_period_us * @as(i64, grid.beats_per_bar);
    if (bar_us <= 0) return 0;
    const first = grid.barUs(0);
    const total_us = @divTrunc(@as(i64, frame_count) * 1_000_000, @as(i64, sample_rate));
    if (total_us <= first) return 0;
    const bars: usize = @intCast(@divTrunc(total_us - first, bar_us));
    if (bars < 2) return 0;

    out[0] = first;
    var count: u32 = 1;
    var prev_energy: f64 = -1;
    var last_bar: usize = 0;
    for (0..bars) |bar| {
        const start_us = first + @as(i64, @intCast(bar)) * bar_us;
        const a: usize = @intCast(@divTrunc(start_us * @as(i64, sample_rate), 1_000_000));
        const b: usize = @min(a + @as(usize, @intCast(@divTrunc(bar_us * @as(i64, sample_rate), 1_000_000))), frame_count);
        if (b <= a) continue;
        var acc: f64 = 0;
        for (a..b) |i| {
            var mono: f32 = 0;
            for (0..channels) |c| mono += samples[i * channels + c];
            mono /= @floatFromInt(channels);
            acc += @as(f64, mono) * @as(f64, mono);
        }
        const energy = @sqrt(acc / @as(f64, @floatFromInt(b - a)));
        defer prev_energy = energy;
        // The bar's own loudness, kept rather than dropped: this is the curve
        // that finds the sections, and a cut placed on a loud bar lands.
        if (bar < accent.len) {
            accent[bar] = @floatCast(energy);
            accent_len.* = @intCast(bar + 1);
        }
        if (prev_energy < 0 or bar == 0) continue;
        const novelty = @abs(energy - prev_energy) / (energy + prev_energy + 1e-6);
        // A quarter change in loudness, no closer than four bars to the last
        // one: the spacing a verse or a chorus actually keeps.
        if (novelty < 0.25 or bar - last_bar < 4) continue;
        if (count >= max_sections) break;
        out[count] = start_us;
        count += 1;
        last_bar = bar;
    }
    return count;
}

/// The whole grid for a buffer of interleaved samples. An unmusical buffer
/// comes back with a zero confidence rather than an error, so a caller tests
/// `usable` instead of branching on a failure.
pub fn analyze(gpa: std.mem.Allocator, samples: []const f32, frame_count: u32, sample_rate: u32, channels: u32) !Analysis {
    var result: Analysis = .{};
    if (frame_count == 0 or sample_rate == 0 or channels == 0) return result;
    result.grid.duration_us = @divTrunc(@as(i64, frame_count) * 1_000_000, @as(i64, sample_rate));

    const env = try envelope(gpa, samples, frame_count, channels);
    defer gpa.free(env);
    if (env.len < 16) return result;

    const env_rate = @as(f64, @floatFromInt(sample_rate)) / @as(f64, hop_size);
    const tempo = estimateGrid(env, env_rate);
    if (tempo.bpm <= 0) return result;

    const period = 60.0 * env_rate / @as(f64, tempo.bpm);
    const phase = tempo.phase;
    const beats_per_bar: u32 = 4;

    result.grid.tempo_bpm = tempo.bpm;
    result.grid.confidence = tempo.confidence;
    result.grid.beat_period_us = @intFromFloat(60_000_000.0 / @as(f64, tempo.bpm));
    result.grid.first_beat_us = frameUs(@intFromFloat(@round(phase)), sample_rate);
    result.grid.beats_per_bar = beats_per_bar;
    result.grid.downbeat_index = estimateDownbeat(env, phase, period, beats_per_bar);
    const span = result.grid.duration_us - result.grid.first_beat_us;
    result.grid.beat_count = if (span > 0) @intCast(@divTrunc(span, result.grid.beat_period_us)) else 0;
    result.grid.section_count = findSections(samples, frame_count, sample_rate, channels, result.grid, &result.sections, &result.accent, &result.accent_len);
    normaliseAccent(result.accent[0..result.accent_len]);
    result.phrase_bars = phraseBars(result.sections[0..result.grid.section_count], result.grid);
    return result;
}

const t = std.testing;

/// A click track: one percussive hit every beat, accented every `accent_every`.
/// The hit decays over fifty milliseconds like a real drum, which is several
/// analysis hops; a click shorter than one hop would be asking the detector to
/// resolve below its own frame rate.
fn clickTrack(gpa: std.mem.Allocator, bpm: f32, seconds: f32, sample_rate: u32, accent_every: u32) ![]f32 {
    const frames: usize = @intFromFloat(seconds * @as(f32, @floatFromInt(sample_rate)));
    const out = try gpa.alloc(f32, frames);
    @memset(out, 0);
    const period = 60.0 / bpm * @as(f32, @floatFromInt(sample_rate));
    var seed: u32 = 0x1234567;
    var beat: u32 = 0;
    while (true) : (beat += 1) {
        const at: usize = @intFromFloat(@as(f32, @floatFromInt(beat)) * period);
        if (at >= frames) break;
        const burst = sample_rate / 20;
        const gain: f32 = if (accent_every > 0 and beat % accent_every == 0) 1.0 else 0.4;
        for (0..burst) |i| {
            if (at + i >= frames) break;
            seed = seed *% 1664525 +% 1013904223;
            const noise = @as(f32, @floatFromInt(seed >> 16)) / 32768.0 - 1.0;
            const decay = 1.0 - @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(burst));
            out[at + i] = noise * decay * gain;
        }
    }
    return out;
}

test "a click track reports its own tempo, its first beat and its bar line" {
    const gpa = t.allocator;
    const rate: u32 = 48000;
    const samples = try clickTrack(gpa, 120.0, 12.0, rate, 4);
    defer gpa.free(samples);

    const a = try analyze(gpa, samples, @intCast(samples.len), rate, 1);
    try t.expectApproxEqAbs(@as(f32, 120.0), a.grid.tempo_bpm, 2.0);
    try t.expect(a.grid.confidence > 0.3);
    try t.expect(a.grid.usable());
    // The first click sits at zero, so the first beat lands within half a hop.
    try t.expect(a.grid.first_beat_us < 30_000);
    // The period follows the tempo, which the tracker places within a fifth
    // of a beat per minute rather than exactly.
    try t.expectApproxEqAbs(@as(f64, 500_000), @as(f64, @floatFromInt(a.grid.beat_period_us)), 5_000);
    // Twelve seconds at two beats a second, less the phase offset.
    try t.expect(a.grid.beat_count >= 22 and a.grid.beat_count <= 24);
    // The accent falls on every fourth click, so the bar line is that beat.
    try t.expectEqual(@as(u32, 0), a.grid.downbeat_index);
    try t.expectEqual(@as(i64, 0), a.grid.barUs(0) - a.grid.first_beat_us);
}

test "a faster track reads faster and the grid places its beats and bars" {
    const gpa = t.allocator;
    const rate: u32 = 48000;
    const samples = try clickTrack(gpa, 150.0, 10.0, rate, 4);
    defer gpa.free(samples);
    const a = try analyze(gpa, samples, @intCast(samples.len), rate, 1);
    try t.expectApproxEqAbs(@as(f32, 150.0), a.grid.tempo_bpm, 3.0);
    try t.expectApproxEqAbs(@as(f64, 400_000), @as(f64, @floatFromInt(a.grid.beat_period_us)), 4_000);
    const g = a.grid;
    try t.expectEqual(g.first_beat_us + 3 * g.beat_period_us, g.beatUs(3));
    try t.expectEqual(@as(u32, 3), g.nearestBeat(g.beatUs(3) + 10_000));
    try t.expectEqual(@as(u32, 4), g.nearestBeat(g.beatUs(3) + 290_000));
    try t.expectEqual(g.beatUs(g.downbeat_index + 4), g.barUs(1));
}

test "silence is not a grid and a caller is told so rather than given one" {
    const gpa = t.allocator;
    const quiet = try gpa.alloc(f32, 48000 * 4);
    defer gpa.free(quiet);
    @memset(quiet, 0);
    const a = try analyze(gpa, quiet, @intCast(quiet.len), 48000, 1);
    try t.expect(!a.grid.usable());
    try t.expectEqual(@as(u32, 0), a.grid.section_count);
    // An empty buffer is the same answer, not a crash.
    const none = try analyze(gpa, quiet[0..0], 0, 48000, 1);
    try t.expect(!none.grid.usable());
}

test "a track that doubles its loudness partway reports the change as a section" {
    const gpa = t.allocator;
    const rate: u32 = 48000;
    const samples = try clickTrack(gpa, 120.0, 20.0, rate, 4);
    defer gpa.free(samples);
    // The back half comes in four times as loud, which is a passage change.
    for (samples[samples.len / 2 ..]) |*v| v.* *= 4.0;
    const a = try analyze(gpa, samples, @intCast(samples.len), rate, 1);
    try t.expect(a.grid.section_count >= 2);
    const sections = a.sectionsSlice();
    var saw_change = false;
    for (sections[1..]) |s| {
        if (@abs(s - 10_000_000) < 2_000_000) saw_change = true;
    }
    try t.expect(saw_change);
}

test "the grid holds the frozen layout the boundary carries" {
    try t.expectEqual(@as(usize, 48), @sizeOf(Grid));
    try t.expectEqual(@as(usize, 8), @offsetOf(Grid, "first_beat_us"));
    try t.expectEqual(@as(usize, 32), @offsetOf(Grid, "beat_count"));
}
