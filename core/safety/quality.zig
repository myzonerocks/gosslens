//! Whether a picture is worth reading at all. This needs no model: exposure,
//! clipping and focus are arithmetic over the frame the engine already has,
//! and a classifier asked about a picture nobody can see reports noise with
//! the same confidence it reports a finding.

const std = @import("std");
const evidence = @import("evidence.zig");
const taxonomy = @import("taxonomy.zig");

/// The side of the grid the picture is sampled over. Sixty-four cells a side
/// is enough for exposure and focus and the same work at every resolution.
pub const grid = 64;

/// What the sampling found, each from zero to one.
pub const Reading = struct {
    /// Mean brightness. Near zero is a dark frame, near one a blown one.
    luma: f32 = 0,
    /// The share of cells at the top of the range, which is what a light
    /// shining into the lens looks like.
    clipped: f32 = 0,
    /// Focus, squashed so a number near zero means nothing is sharp.
    sharpness: f32 = 0,
    /// How much the picture varies at all. A wall, a lens cap and a fade all
    /// read near zero, and none of them is content.
    spread: f32 = 0,
};

/// How far from the middle of the range the exposure may sit, and how little
/// detail a picture may carry, before it is not worth reading. These are the
/// thresholds a reading is compared against, stated once here rather than
/// repeated at each call site.
pub const Limits = struct {
    dark: f32 = 0.10,
    bright: f32 = 0.92,
    clipped: f32 = 0.35,
    soft: f32 = 0.12,
    flat: f32 = 0.02,
};

/// The variance of the grid's second difference, which is high where edges
/// are and near zero where a picture is soft. Written here rather than reached
/// for across a module boundary, so this measurement carries no dependency.
fn laplacianVariance(cells: *const [grid * grid]u8) f64 {
    var sum: f64 = 0;
    var sum_sq: f64 = 0;
    var n: f64 = 0;
    for (1..grid - 1) |y| {
        for (1..grid - 1) |x| {
            const at = y * grid + x;
            const centre = @as(i32, cells[at]) * 4;
            const around = @as(i32, cells[at - 1]) + cells[at + 1] +
                @as(i32, cells[at - grid]) + cells[at + grid];
            const value: f64 = @floatFromInt(centre - around);
            sum += value;
            sum_sq += value * value;
            n += 1;
        }
    }
    if (n == 0) return 0;
    const mean = sum / n;
    return @max(0, sum_sq / n - mean * mean);
}

/// Samples the luma plane onto a fixed grid and measures it. False when the
/// plane cannot hold the geometry it claims.
pub fn read(luma: []const u8, width: u32, height: u32, stride: u32, out: *Reading, cells: *[grid * grid]u8) bool {
    if (width == 0 or height == 0 or stride < width) return false;
    if (luma.len < @as(usize, stride) * (height - 1) + width) return false;
    var total: u64 = 0;
    var clipped: u32 = 0;
    for (0..grid) |gy| {
        const y = @min(@as(usize, gy) * height / grid, height - 1);
        for (0..grid) |gx| {
            const x = @min(@as(usize, gx) * width / grid, width - 1);
            const v = luma[y * stride + x];
            cells[gy * grid + gx] = v;
            total += v;
            if (v >= 250) clipped += 1;
        }
    }
    const count: f32 = @floatFromInt(grid * grid);
    out.luma = @as(f32, @floatFromInt(total)) / (count * 255.0);
    out.clipped = @as(f32, @floatFromInt(clipped)) / count;
    const sharp = laplacianVariance(cells);
    out.sharpness = @floatCast(sharp / (sharp + 300.0));
    var variance: f32 = 0;
    const mean = out.luma * 255.0;
    for (cells) |v| {
        const d = @as(f32, @floatFromInt(v)) - mean;
        variance += d * d;
    }
    out.spread = @sqrt(variance / count) / 255.0;
    return true;
}

/// How unusable the picture is, from zero to one, and what made it so. The
/// score is the worst of the reasons rather than their sum, because a frame
/// ruined one way is not ruined twice over.
pub fn unusable(r: Reading, limits: Limits) f32 {
    var worst: f32 = 0;
    if (r.luma < limits.dark and limits.dark > 0) {
        worst = @max(worst, (limits.dark - r.luma) / limits.dark);
    }
    if (r.luma > limits.bright and limits.bright < 1) {
        worst = @max(worst, (r.luma - limits.bright) / (1 - limits.bright));
    }
    if (r.clipped > limits.clipped and limits.clipped < 1) {
        worst = @max(worst, (r.clipped - limits.clipped) / (1 - limits.clipped));
    }
    if (r.sharpness < limits.soft and limits.soft > 0) {
        worst = @max(worst, (limits.soft - r.sharpness) / limits.soft);
    }
    if (r.spread < limits.flat and limits.flat > 0) {
        worst = @max(worst, (limits.flat - r.spread) / limits.flat);
    }
    return std.math.clamp(worst, 0, 1);
}

/// The observation for a picture not worth reading, and none for one that is.
/// The calibration is raw on purpose: this is a measurement of the recording
/// rather than a probability about its subject.
pub fn observe(r: Reading, limits: Limits, start_us: i64, end_us: i64) ?evidence.Observation {
    const score = unusable(r, limits);
    if (!(score > 0)) return null;
    const category = taxonomy.byName("quality.unusable") orelse return null;
    return .{
        .category = category.id,
        .score = score,
        .calibration = .raw,
        .start_us = start_us,
        .end_us = end_us,
    };
}

/// How far two sampled grids of the same scene differ, from zero to one. A
/// cut reads near one, a pan reads in the middle, and a still camera reads
/// near zero whatever is moving in front of it.
pub fn change(before: *const [grid * grid]u8, after: *const [grid * grid]u8) f32 {
    var total: u32 = 0;
    for (before, after) |a, b| {
        total += @abs(@as(i32, a) - @as(i32, b));
    }
    const mean = @as(f32, @floatFromInt(total)) / @as(f32, @floatFromInt(grid * grid));
    // Sixty-four steps of mean difference is a different picture, not a
    // changed one, so that is where the reading saturates.
    return std.math.clamp(mean / 64.0, 0, 1);
}

/// The observation for a scene that changed enough to be worth saying so, and
/// none for one that did not. A consumer uses this to localise an event to the
/// moment it began rather than to the frame a classifier happened to answer on.
pub fn observeChange(amount: f32, threshold: f32, start_us: i64, end_us: i64) ?evidence.Observation {
    if (!(amount >= threshold) or !(threshold > 0)) return null;
    const category = taxonomy.byName("temporal.scene_change") orelse return null;
    return .{
        .category = category.id,
        .score = std.math.clamp(amount, 0, 1),
        .calibration = .raw,
        .start_us = start_us,
        .end_us = end_us,
    };
}

const t = std.testing;

fn flat(value: u8, buf: []u8) void {
    @memset(buf, value);
}

fn textured(buf: []u8, width: u32, height: u32) void {
    for (0..height) |y| {
        for (0..width) |x| {
            const on = ((x / 3) + (y / 3)) % 2 == 0;
            buf[y * width + x] = if (on) 200 else 60;
        }
    }
}

test "a good picture reports nothing wrong with it" {
    var buf: [128 * 96]u8 = undefined;
    textured(&buf, 128, 96);
    var cells: [grid * grid]u8 = undefined;
    var r: Reading = .{};
    try t.expect(read(&buf, 128, 96, 128, &r, &cells));
    try t.expect(r.spread > 0.1);
    try t.expect(r.sharpness > 0.12);
    try t.expectEqual(@as(f32, 0), unusable(r, .{}));
    try t.expect(observe(r, .{}, 0, 0) == null);
}

test "a dark frame, a blown frame and a wall are each unusable" {
    var cells: [grid * grid]u8 = undefined;
    var r: Reading = .{};
    var buf: [128 * 96]u8 = undefined;

    flat(2, &buf);
    try t.expect(read(&buf, 128, 96, 128, &r, &cells));
    try t.expect(unusable(r, .{}) > 0.5);

    flat(254, &buf);
    try t.expect(read(&buf, 128, 96, 128, &r, &cells));
    try t.expect(unusable(r, .{}) > 0.5);

    flat(128, &buf);
    try t.expect(read(&buf, 128, 96, 128, &r, &cells));
    const o = observe(r, .{}, 10, 20).?;
    try t.expect(o.valid());
    try t.expectEqual(taxonomy.byName("quality.unusable").?.id, o.category);
    try t.expectEqual(@as(i64, 20), o.end_us);
}

test "the score is the worst reason, never their sum" {
    const only_dark: Reading = .{ .luma = 0.05, .clipped = 0, .sharpness = 0.5, .spread = 0.3 };
    const dark_and_soft: Reading = .{ .luma = 0.05, .clipped = 0, .sharpness = 0.06, .spread = 0.3 };
    const a = unusable(only_dark, .{});
    const b = unusable(dark_and_soft, .{});
    try t.expect(a > 0 and b > 0);
    try t.expect(b <= 1);
    try t.expect(b >= a);
}

test "a plane that cannot hold its own geometry is refused" {
    var cells: [grid * grid]u8 = undefined;
    var r: Reading = .{};
    var tiny: [16]u8 = @splat(0);
    try t.expect(!read(&tiny, 128, 96, 128, &r, &cells));
    try t.expect(!read(&tiny, 0, 96, 0, &r, &cells));
    try t.expect(!read(&tiny, 4, 4, 2, &r, &cells));
}

test "a cut reads as a change and a still camera does not" {
    var a: [grid * grid]u8 = @splat(40);
    var b: [grid * grid]u8 = @splat(40);
    try t.expectEqual(@as(f32, 0), change(&a, &b));
    try t.expect(observeChange(change(&a, &b), 0.2, 0, 0) == null);
    // One cell moving is movement in the frame, not a new scene.
    b[0] = 240;
    try t.expect(change(&a, &b) < 0.2);
    @memset(&b, 200);
    const cut = change(&a, &b);
    try t.expect(cut > 0.9);
    const o = observeChange(cut, 0.2, 5, 9).?;
    try t.expect(o.valid());
    try t.expectEqual(taxonomy.byName("temporal.scene_change").?.id, o.category);
    try t.expectEqual(@as(i64, 9), o.end_us);
}

test "a threshold of zero reports nothing rather than everything" {
    var a: [grid * grid]u8 = @splat(0);
    var b: [grid * grid]u8 = @splat(255);
    try t.expect(observeChange(change(&a, &b), 0, 0, 0) == null);
}
