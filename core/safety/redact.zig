//! Removing a region from a picture at the engine, so a host that has to hide
//! something hides it once rather than every host writing the same blur. What
//! should be hidden is never decided here: a caller names the region and the
//! treatment, and this draws it.

const std = @import("std");
const evidence = @import("evidence.zig");

/// How a region is removed. A fill destroys the content, a pixelate keeps the
/// shape of what was there, and a blur keeps its colour and motion. None of
/// the three is reversible from the result.
pub const Style = enum(u8) {
    fill = 0,
    pixelate = 1,
    blur = 2,
};

/// A region of the picture in pixels, already clamped to it.
pub const Rect = struct {
    x: u32,
    y: u32,
    w: u32,
    h: u32,

    pub fn empty(r: Rect) bool {
        return r.w == 0 or r.h == 0;
    }
};

/// The pixel rectangle a normalized region covers, clamped to the picture. An
/// unset region means the whole frame on an observation and must mean nothing
/// here, because a number nobody can read has to hide nothing rather than
/// everything, so this validates the region instead of standing in for it.
pub fn rectOf(region: evidence.Region, width: u32, height: u32) Rect {
    const none: Rect = .{ .x = 0, .y = 0, .w = 0, .h = 0 };
    for ([_]f32{ region.x, region.y, region.w, region.h }) |v| {
        if (!std.math.isFinite(v)) return none;
    }
    if (!(region.w > 0 and region.h > 0)) return none;
    const cx = std.math.clamp(region.x, 0, 1);
    const cy = std.math.clamp(region.y, 0, 1);
    const r: evidence.Region = .{ .x = cx, .y = cy, .w = @min(region.w, 1 - cx), .h = @min(region.h, 1 - cy) };
    const fw: f32 = @floatFromInt(width);
    const fh: f32 = @floatFromInt(height);
    const x0 = std.math.clamp(r.x * fw, 0, fw);
    const y0 = std.math.clamp(r.y * fh, 0, fh);
    const x1 = std.math.clamp((r.x + r.w) * fw, 0, fw);
    const y1 = std.math.clamp((r.y + r.h) * fh, 0, fh);
    const ix0: u32 = @intFromFloat(@floor(x0));
    const iy0: u32 = @intFromFloat(@floor(y0));
    const ix1: u32 = @intFromFloat(@ceil(x1));
    const iy1: u32 = @intFromFloat(@ceil(y1));
    return .{
        .x = ix0,
        .y = iy0,
        .w = if (ix1 > ix0) @min(ix1 - ix0, width - ix0) else 0,
        .h = if (iy1 > iy0) @min(iy1 - iy0, height - iy0) else 0,
    };
}

/// How much scratch `apply` needs for a blur over this rectangle. Zero for
/// every other style, because they read only the pixel they write.
pub fn scratchFor(rect: Rect, style: Style) usize {
    if (style != .blur) return 0;
    return @as(usize, @max(rect.w, rect.h)) * 4;
}

fn fillRect(pixels: []u8, stride: u32, rect: Rect, rgba: [4]u8) void {
    for (0..rect.h) |row| {
        const base = (@as(usize, rect.y) + row) * stride + @as(usize, rect.x) * 4;
        for (0..rect.w) |col| {
            const at = base + col * 4;
            pixels[at + 0] = rgba[0];
            pixels[at + 1] = rgba[1];
            pixels[at + 2] = rgba[2];
            pixels[at + 3] = rgba[3];
        }
    }
}

fn pixelateRect(pixels: []u8, stride: u32, rect: Rect, block: u32) void {
    var by: u32 = 0;
    while (by < rect.h) : (by += block) {
        const rows = @min(block, rect.h - by);
        var bx: u32 = 0;
        while (bx < rect.w) : (bx += block) {
            const cols = @min(block, rect.w - bx);
            var total: [4]u32 = @splat(0);
            for (0..rows) |row| {
                const base = (@as(usize, rect.y) + by + row) * stride + (@as(usize, rect.x) + bx) * 4;
                for (0..cols) |col| {
                    inline for (0..4) |c| total[c] += pixels[base + col * 4 + c];
                }
            }
            const n = rows * cols;
            var mean: [4]u8 = @splat(0);
            inline for (0..4) |c| mean[c] = @intCast(total[c] / n);
            for (0..rows) |row| {
                const base = (@as(usize, rect.y) + by + row) * stride + (@as(usize, rect.x) + bx) * 4;
                for (0..cols) |col| {
                    inline for (0..4) |c| pixels[base + col * 4 + c] = mean[c];
                }
            }
        }
    }
}

/// A separable box blur over the rectangle, one axis at a time, reading each
/// line into `scratch` first so the window sees the picture rather than what
/// the pass has already written.
fn blurRect(pixels: []u8, stride: u32, rect: Rect, radius: u32, scratch: []u8) void {
    const window = radius * 2 + 1;
    for (0..rect.h) |row| {
        const base = (@as(usize, rect.y) + row) * stride + @as(usize, rect.x) * 4;
        const line = scratch[0 .. @as(usize, rect.w) * 4];
        @memcpy(line, pixels[base..][0..line.len]);
        for (0..rect.w) |col| {
            var total: [4]u32 = @splat(0);
            var taken: u32 = 0;
            var k: i64 = @as(i64, @intCast(col)) - radius;
            while (k <= @as(i64, @intCast(col)) + radius) : (k += 1) {
                if (k < 0 or k >= rect.w) continue;
                const at = @as(usize, @intCast(k)) * 4;
                inline for (0..4) |c| total[c] += line[at + c];
                taken += 1;
            }
            _ = window;
            inline for (0..4) |c| pixels[base + col * 4 + c] = @intCast(total[c] / taken);
        }
    }
    for (0..rect.w) |col| {
        const line = scratch[0 .. @as(usize, rect.h) * 4];
        for (0..rect.h) |row| {
            const at = (@as(usize, rect.y) + row) * stride + (@as(usize, rect.x) + col) * 4;
            @memcpy(line[row * 4 ..][0..4], pixels[at..][0..4]);
        }
        for (0..rect.h) |row| {
            var total: [4]u32 = @splat(0);
            var taken: u32 = 0;
            var k: i64 = @as(i64, @intCast(row)) - radius;
            while (k <= @as(i64, @intCast(row)) + radius) : (k += 1) {
                if (k < 0 or k >= rect.h) continue;
                const at = @as(usize, @intCast(k)) * 4;
                inline for (0..4) |c| total[c] += line[at + c];
                taken += 1;
            }
            const out = (@as(usize, rect.y) + row) * stride + (@as(usize, rect.x) + col) * 4;
            inline for (0..4) |c| pixels[out + c] = @intCast(total[c] / taken);
        }
    }
}

/// Removes `region` from an RGBA picture. `strength` is one to a hundred and
/// scales to the region, so a hundred is one block for a pixelate. False when
/// the picture cannot hold its geometry, when the region rounds away, or when
/// a blur was asked for without scratch to do it.
pub fn apply(
    pixels: []u8,
    width: u32,
    height: u32,
    stride: u32,
    region: evidence.Region,
    style: Style,
    strength: u32,
    rgba: [4]u8,
    scratch: []u8,
) bool {
    if (width == 0 or height == 0 or stride < width * 4) return false;
    if (pixels.len < @as(usize, stride) * (height - 1) + @as(usize, width) * 4) return false;
    const rect = rectOf(region, width, height);
    if (rect.empty()) return false;
    if (scratch.len < scratchFor(rect, style)) return false;
    const amount = std.math.clamp(strength, 1, 100);
    switch (style) {
        .fill => fillRect(pixels, stride, rect, rgba),
        .pixelate => {
            const side = @max(2, @min(rect.w, rect.h) * amount / 100);
            pixelateRect(pixels, stride, rect, side);
        },
        .blur => {
            const radius = @max(1, @min(rect.w, rect.h) * amount / 200);
            blurRect(pixels, stride, rect, radius, scratch);
        },
    }
    return true;
}

const t = std.testing;

fn checker(width: u32, height: u32, buf: []u8) void {
    for (0..height) |y| {
        for (0..width) |x| {
            const on = ((x / 4) + (y / 4)) % 2 == 0;
            const at = (y * width + x) * 4;
            buf[at + 0] = if (on) 240 else 10;
            buf[at + 1] = if (on) 200 else 30;
            buf[at + 2] = if (on) 160 else 50;
            buf[at + 3] = 255;
        }
    }
}

fn variance(pixels: []const u8, width: u32, stride: u32, rect: Rect) f64 {
    var total: f64 = 0;
    var count: f64 = 0;
    _ = width;
    for (0..rect.h) |row| {
        const base = (@as(usize, rect.y) + row) * stride + @as(usize, rect.x) * 4;
        for (0..rect.w) |col| {
            total += @floatFromInt(pixels[base + col * 4]);
            count += 1;
        }
    }
    const mean = total / count;
    var sum: f64 = 0;
    for (0..rect.h) |row| {
        const base = (@as(usize, rect.y) + row) * stride + @as(usize, rect.x) * 4;
        for (0..rect.w) |col| {
            const v: f64 = @floatFromInt(pixels[base + col * 4]);
            sum += (v - mean) * (v - mean);
        }
    }
    return sum / count;
}

test "a region rounds to pixels inside the picture and never outside it" {
    const r = rectOf(.{ .x = 0.5, .y = 0.5, .w = 1, .h = 1 }, 64, 32);
    try t.expectEqual(@as(u32, 32), r.x);
    try t.expectEqual(@as(u32, 16), r.y);
    try t.expect(r.x + r.w <= 64);
    try t.expect(r.y + r.h <= 32);
    // A region nobody can read hides nothing rather than everything, which is
    // the opposite of what the observation default would have meant.
    try t.expect(rectOf(.{ .x = 0.5, .y = 0.5, .w = 0, .h = 0 }, 64, 32).empty());
    try t.expect(rectOf(.{ .x = 0, .y = 0, .w = std.math.nan(f32), .h = 1 }, 64, 32).empty());
    try t.expect(rectOf(.{ .x = 0, .y = 0, .w = -1, .h = 1 }, 64, 32).empty());
}

test "a fill destroys the region and leaves the rest of the picture alone" {
    var buf: [64 * 32 * 4]u8 = undefined;
    checker(64, 32, &buf);
    const before = buf[0];
    try t.expect(apply(&buf, 64, 32, 64 * 4, .{ .x = 0.25, .y = 0.25, .w = 0.5, .h = 0.5 }, .fill, 50, .{ 0, 0, 0, 255 }, &.{}));
    const rect = rectOf(.{ .x = 0.25, .y = 0.25, .w = 0.5, .h = 0.5 }, 64, 32);
    try t.expectEqual(@as(f64, 0), variance(&buf, 64, 64 * 4, rect));
    try t.expectEqual(before, buf[0]);
}

test "a pixelate and a blur both flatten the region without emptying it" {
    const rect_region: evidence.Region = .{ .x = 0.25, .y = 0.25, .w = 0.5, .h = 0.5 };
    var plain: [64 * 32 * 4]u8 = undefined;
    checker(64, 32, &plain);
    const rect = rectOf(rect_region, 64, 32);
    const busy = variance(&plain, 64, 64 * 4, rect);
    try t.expect(busy > 100);

    var pixelated: [64 * 32 * 4]u8 = undefined;
    @memcpy(&pixelated, &plain);
    try t.expect(apply(&pixelated, 64, 32, 64 * 4, rect_region, .pixelate, 100, .{ 0, 0, 0, 255 }, &.{}));
    try t.expect(variance(&pixelated, 64, 64 * 4, rect) < busy);

    var scratch: [64 * 4]u8 = undefined;
    var blurred: [64 * 32 * 4]u8 = undefined;
    @memcpy(&blurred, &plain);
    try t.expect(apply(&blurred, 64, 32, 64 * 4, rect_region, .blur, 100, .{ 0, 0, 0, 255 }, &scratch));
    try t.expect(variance(&blurred, 64, 64 * 4, rect) < busy);
    // Neither treatment is the other, and neither is a fill.
    try t.expect(!std.mem.eql(u8, &pixelated, &blurred));
    try t.expect(variance(&blurred, 64, 64 * 4, rect) > 0);
}

test "a blur asked for without scratch is refused rather than half drawn" {
    var buf: [64 * 32 * 4]u8 = undefined;
    checker(64, 32, &buf);
    var before: [64 * 32 * 4]u8 = undefined;
    @memcpy(&before, &buf);
    try t.expect(!apply(&buf, 64, 32, 64 * 4, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, .blur, 50, .{ 0, 0, 0, 255 }, &.{}));
    try t.expect(std.mem.eql(u8, &buf, &before));
}

test "a picture that cannot hold its own geometry is refused" {
    var small: [16]u8 = @splat(0);
    try t.expect(!apply(&small, 64, 32, 64 * 4, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, .fill, 50, .{ 0, 0, 0, 255 }, &.{}));
    try t.expect(!apply(&small, 0, 32, 0, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, .fill, 50, .{ 0, 0, 0, 255 }, &.{}));
    try t.expect(!apply(&small, 4, 4, 4, .{ .x = 0, .y = 0, .w = 1, .h = 1 }, .fill, 50, .{ 0, 0, 0, 255 }, &.{}));
}
