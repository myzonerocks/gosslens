//! One descriptor both a picture and a piece of music answer to, so an engine
//! can pick the song that suits a set of photos. Four axes, each with a
//! correspondence that holds across the two senses rather than an invented one:
//! energy, pace, brightness and warmth.

const std = @import("std");
const fft = @import("fft");

pub const axis_count = 4;

/// Every axis runs 0 to 1.
///
/// `energy` is how much is going on: for a picture its contrast times its
/// colourfulness, for a track its loudness times how hard it is struck.
/// `pace` is how fast it moves: a video's motion or a still's edge density,
/// a track's tempo across the range a montage can cut to.
/// `brightness` is mean luma against spectral centroid, the oldest
/// cross-sense pairing there is. `warmth` is red against blue, and low
/// against high band. Frozen layout.
pub const Vibe = extern struct {
    energy: f32 = 0.5,
    pace: f32 = 0.5,
    brightness: f32 = 0.5,
    warmth: f32 = 0.5,

    pub fn axes(v: Vibe) [axis_count]f32 {
        return .{ v.energy, v.pace, v.brightness, v.warmth };
    }
};

/// The analysis window the audio descriptor reads a spectrum through.
const window_size = 1024;
/// How many windows are spread across a track. Enough to survive an intro
/// that sounds nothing like the song, cheap enough to run on every candidate.
const probe_count = 24;

fn clamp01(v: f32) f32 {
    return std.math.clamp(v, 0.0, 1.0);
}

/// The descriptor for a buffer of interleaved samples. `tempo_bpm` comes from
/// the beat grid; zero leaves pace at the middle rather than guessing.
pub fn fromAudio(samples: []const f32, frame_count: u32, sample_rate: u32, channels: u32, tempo_bpm: f32) Vibe {
    var out: Vibe = .{};
    if (frame_count < window_size or channels == 0 or sample_rate == 0) return out;

    var sum_sq: f64 = 0;
    var peak: f32 = 0;
    for (0..frame_count) |i| {
        var mono: f32 = 0;
        for (0..channels) |c| mono += samples[i * channels + c];
        mono /= @floatFromInt(channels);
        sum_sq += @as(f64, mono) * @as(f64, mono);
        peak = @max(peak, @abs(mono));
    }
    const rms: f32 = @floatCast(@sqrt(sum_sq / @as(f64, @floatFromInt(frame_count))));
    // Loudness on a decibel scale, -40 dBFS to full, because a listener hears
    // ratios rather than differences.
    const db = 20.0 * std.math.log10(@max(rms, 1e-5));
    const loud = clamp01((db + 40.0) / 40.0);
    // How hard it is struck: a drum loop peaks far above its average, a pad
    // barely at all.
    const crest = if (rms > 1e-6) clamp01((peak / rms - 1.5) / 6.0) else 0;

    var window: [window_size]f32 = undefined;
    for (&window, 0..) |*w, i| {
        const phase = 2.0 * std.math.pi * @as(f32, @floatFromInt(i)) / @as(f32, window_size - 1);
        w.* = 0.5 - 0.5 * @cos(phase);
    }
    var re: [window_size]f32 = undefined;
    var im: [window_size]f32 = undefined;
    const usable = frame_count - window_size;
    const step = @max(usable / probe_count, 1);
    var centroid_sum: f64 = 0;
    var low_sum: f64 = 0;
    var all_sum: f64 = 0;
    var probes: usize = 0;
    var base: usize = 0;
    while (base <= usable and probes < probe_count) : (base += step) {
        for (0..window_size) |i| {
            var mono: f32 = 0;
            const at = (base + i) * channels;
            for (0..channels) |c| mono += samples[at + c];
            re[i] = mono / @as(f32, @floatFromInt(channels)) * window[i];
            im[i] = 0;
        }
        fft.transform(window_size, &re, &im, false);
        var weighted: f64 = 0;
        var total: f64 = 0;
        var low: f64 = 0;
        for (1..window_size / 2) |k| {
            const mag = @sqrt(@as(f64, re[k]) * @as(f64, re[k]) + @as(f64, im[k]) * @as(f64, im[k]));
            const hz = @as(f64, @floatFromInt(k)) * @as(f64, @floatFromInt(sample_rate)) / @as(f64, window_size);
            weighted += mag * hz;
            total += mag;
            if (hz < 500.0) low += mag;
        }
        if (total > 1e-9) {
            centroid_sum += weighted / total;
            low_sum += low;
            all_sum += total;
            probes += 1;
        }
        if (step == 0) break;
    }

    out.energy = clamp01(0.65 * loud + 0.35 * crest);
    out.pace = if (tempo_bpm > 0) clamp01((tempo_bpm - 60.0) / 130.0) else 0.5;
    if (probes > 0) {
        const centroid = centroid_sum / @as(f64, @floatFromInt(probes));
        // 100 Hz to 6 kHz on a log scale spans everything from a bass line to
        // a cymbal, which is the range a listener calls dark to bright.
        const bright = (std.math.log2(@max(centroid, 100.0)) - std.math.log2(100.0)) / (std.math.log2(6000.0) - std.math.log2(100.0));
        out.brightness = clamp01(@floatCast(bright));
        out.warmth = clamp01(@floatCast(low_sum / @max(all_sum, 1e-9)));
    }
    return out;
}

/// The descriptor for one RGBA image. `motion` is 0 for a still and the
/// measured frame-to-frame movement for a video, which is what sets its pace
/// above the still's own busyness.
pub fn fromImage(rgba: []const u8, width: usize, height: usize, motion: f32) Vibe {
    var out: Vibe = .{};
    if (width == 0 or height == 0 or rgba.len < width * height * 4) return out;

    var luma_sum: f64 = 0;
    var luma_sq: f64 = 0;
    var rg_sum: f64 = 0;
    var rg_sq: f64 = 0;
    var yb_sum: f64 = 0;
    var yb_sq: f64 = 0;
    var warm_sum: f64 = 0;
    const n: f64 = @floatFromInt(width * height);
    for (0..width * height) |i| {
        const r = @as(f64, @floatFromInt(rgba[i * 4])) / 255.0;
        const g = @as(f64, @floatFromInt(rgba[i * 4 + 1])) / 255.0;
        const b = @as(f64, @floatFromInt(rgba[i * 4 + 2])) / 255.0;
        const y = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        luma_sum += y;
        luma_sq += y * y;
        const rg = r - g;
        const yb = 0.5 * (r + g) - b;
        rg_sum += rg;
        rg_sq += rg * rg;
        yb_sum += yb;
        yb_sq += yb * yb;
        warm_sum += r - b;
    }
    const luma_mean = luma_sum / n;
    const contrast = @sqrt(@max(luma_sq / n - luma_mean * luma_mean, 0));
    // Colourfulness the way Hasler and Suesstrunk measured it against human
    // judgement: the spread of the two opponent axes plus a little of their
    // offset.
    const rg_mean = rg_sum / n;
    const yb_mean = yb_sum / n;
    const rg_sd = @sqrt(@max(rg_sq / n - rg_mean * rg_mean, 0));
    const yb_sd = @sqrt(@max(yb_sq / n - yb_mean * yb_mean, 0));
    const colourful = @sqrt(rg_sd * rg_sd + yb_sd * yb_sd) + 0.3 * @sqrt(rg_mean * rg_mean + yb_mean * yb_mean);

    out.brightness = clamp01(@floatCast(luma_mean));
    out.warmth = clamp01(@floatCast(warm_sum / n * 2.0 + 0.5));
    // A quarter of the range is already a punchy picture, and 0.4 of the
    // colourfulness scale is already a saturated one.
    out.energy = clamp01(@floatCast(0.6 * @min(contrast / 0.25, 1.0) + 0.4 * @min(colourful / 0.4, 1.0)));
    out.pace = clamp01(@max(motion, @as(f32, @floatCast(edgeDensity(rgba, width, height)))));
    return out;
}

/// The mean absolute luma gradient, which is how much detail an image carries.
/// A busy street reads high and an empty sky low.
pub fn edgeDensity(rgba: []const u8, width: usize, height: usize) f64 {
    if (width < 2 or height < 2) return 0;
    var acc: f64 = 0;
    var count: usize = 0;
    var y: usize = 0;
    while (y + 1 < height) : (y += 1) {
        var x: usize = 0;
        while (x + 1 < width) : (x += 1) {
            const at = (y * width + x) * 4;
            const right = (y * width + x + 1) * 4;
            const down = ((y + 1) * width + x) * 4;
            const l0 = luma(rgba, at);
            acc += @abs(luma(rgba, right) - l0) + @abs(luma(rgba, down) - l0);
            count += 1;
        }
    }
    if (count == 0) return 0;
    // A tenth of the range per pixel pair is already a highly detailed frame.
    return @min(acc / @as(f64, @floatFromInt(count)) / 0.1, 1.0);
}

fn luma(rgba: []const u8, at: usize) f64 {
    const r = @as(f64, @floatFromInt(rgba[at])) / 255.0;
    const g = @as(f64, @floatFromInt(rgba[at + 1])) / 255.0;
    const b = @as(f64, @floatFromInt(rgba[at + 2])) / 255.0;
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

/// The middle of a set of descriptors, which is what a whole selection of
/// photos feels like.
pub fn mean(list: []const Vibe) Vibe {
    if (list.len == 0) return .{};
    var acc: [axis_count]f64 = @splat(0);
    for (list) |v| {
        const a = v.axes();
        for (0..axis_count) |i| acc[i] += a[i];
    }
    const n: f64 = @floatFromInt(list.len);
    return .{
        .energy = @floatCast(acc[0] / n),
        .pace = @floatCast(acc[1] / n),
        .brightness = @floatCast(acc[2] / n),
        .warmth = @floatCast(acc[3] / n),
    };
}

/// How far apart two descriptors are, 0 identical to 1 opposite.
pub fn distance(a: Vibe, b: Vibe) f32 {
    const x = a.axes();
    const y = b.axes();
    var acc: f32 = 0;
    for (0..axis_count) |i| {
        const d = x[i] - y[i];
        acc += d * d;
    }
    return clamp01(@sqrt(acc / @as(f32, axis_count)));
}

/// How well a track suits a set of pictures, 1 best. The inverse of distance,
/// named for how a caller reads it.
pub fn match(a: Vibe, b: Vibe) f32 {
    return 1.0 - distance(a, b);
}

const t = std.testing;

fn flat(gpa: std.mem.Allocator, w: usize, h: usize, r: u8, g: u8, b: u8) ![]u8 {
    const out = try gpa.alloc(u8, w * h * 4);
    for (0..w * h) |i| {
        out[i * 4] = r;
        out[i * 4 + 1] = g;
        out[i * 4 + 2] = b;
        out[i * 4 + 3] = 255;
    }
    return out;
}

test "a bright warm picture reads bright and warm, a dark cool one the other way" {
    const gpa = t.allocator;
    const sunset = try flat(gpa, 32, 32, 240, 150, 90);
    defer gpa.free(sunset);
    const night = try flat(gpa, 32, 32, 20, 30, 70);
    defer gpa.free(night);

    const a = fromImage(sunset, 32, 32, 0);
    const b = fromImage(night, 32, 32, 0);
    try t.expect(a.brightness > b.brightness);
    try t.expect(a.warmth > b.warmth);
    // A flat fill has no detail, so neither is in a hurry.
    try t.expect(a.pace < 0.1 and b.pace < 0.1);
}

test "a busy picture reads faster than an empty one and a moving clip faster still" {
    const gpa = t.allocator;
    const w = 32;
    const h = 32;
    const noisy = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(noisy);
    var seed: u32 = 99;
    for (0..w * h) |i| {
        seed = seed *% 1664525 +% 1013904223;
        const v: u8 = @truncate(seed >> 20);
        noisy[i * 4] = v;
        noisy[i * 4 + 1] = v;
        noisy[i * 4 + 2] = v;
        noisy[i * 4 + 3] = 255;
    }
    const calm = try flat(gpa, w, h, 128, 128, 128);
    defer gpa.free(calm);
    try t.expect(fromImage(noisy, w, h, 0).pace > fromImage(calm, w, h, 0).pace);
    try t.expect(fromImage(calm, w, h, 0.8).pace > 0.7);
    // Contrast and colour both feed energy, so static beats a grey card.
    try t.expect(fromImage(noisy, w, h, 0).energy > fromImage(calm, w, h, 0).energy);
}

test "a bright noisy track reads brighter than a low sine and matching ranks them" {
    const gpa = t.allocator;
    const rate: u32 = 48000;
    const frames: usize = rate * 2;
    const hiss = try gpa.alloc(f32, frames);
    defer gpa.free(hiss);
    const hum = try gpa.alloc(f32, frames);
    defer gpa.free(hum);
    var seed: u32 = 7;
    for (0..frames) |i| {
        seed = seed *% 1664525 +% 1013904223;
        hiss[i] = (@as(f32, @floatFromInt(seed >> 16)) / 32768.0 - 1.0) * 0.5;
        const phase = 2.0 * std.math.pi * 80.0 * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(rate));
        hum[i] = @sin(phase) * 0.5;
    }
    const bright = fromAudio(hiss, @intCast(frames), rate, 1, 140);
    const dark = fromAudio(hum, @intCast(frames), rate, 1, 70);
    try t.expect(bright.brightness > dark.brightness);
    try t.expect(dark.warmth > bright.warmth);
    try t.expect(bright.pace > dark.pace);

    // A bright busy picture should prefer the bright track over the dark one.
    const lively: Vibe = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.8, .warmth = 0.3 };
    try t.expect(match(lively, bright) > match(lively, dark));
}

test "distance is zero against itself, one against the opposite, and the mean sits between" {
    const a: Vibe = .{ .energy = 0, .pace = 0, .brightness = 0, .warmth = 0 };
    const b: Vibe = .{ .energy = 1, .pace = 1, .brightness = 1, .warmth = 1 };
    try t.expectEqual(@as(f32, 0), distance(a, a));
    try t.expectApproxEqAbs(@as(f32, 1.0), distance(a, b), 0.001);
    try t.expectApproxEqAbs(@as(f32, 1.0), match(a, a), 0.001);
    const m = mean(&.{ a, b });
    try t.expectApproxEqAbs(@as(f32, 0.5), m.energy, 0.001);
    try t.expectEqual(@as(usize, 16), @sizeOf(Vibe));
    try t.expectEqual(@as(Vibe, .{}), mean(&.{}));
}
