//! Single-channel frames: thermal sensors, near-infrared cameras, and one band
//! of a multispectral stack. Eight bits or sixteen in either byte order becomes
//! RGBA8 through a palette. One pass to measure, one to paint, no allocation.

const std = @import("std");

pub const Depth = enum(u8) { bits8, bits16_le, bits16_be };

/// How counts become colour. Grey is the band itself; ironbow and rainbow are
/// the thermal conventions, where a reader judges by hue rather than lightness.
pub const Palette = enum(u8) { grey, ironbow, rainbow };

pub const Error = error{ BadDimensions, ShortBuffer, EmptySpan };

/// The window of raw counts a palette spans. A thermal scene occupies a few
/// hundred counts of sixteen bits, so painting the whole type range gives a
/// black frame; `measure` finds the window this frame actually fills.
pub const Span = struct {
    low: u32,
    high: u32,
};

/// What one frame holds, in the sensor's own counts. The hot and cold points
/// are where the extremes were first seen, in pixels from the top left.
pub const Reading = struct {
    low: u32 = 0,
    high: u32 = 0,
    mean: f64 = 0,
    hot_x: u32 = 0,
    hot_y: u32 = 0,
    cold_x: u32 = 0,
    cold_y: u32 = 0,
};

fn bytesPer(depth: Depth) usize {
    return if (depth == .bits8) 1 else 2;
}

fn sampleAt(depth: Depth, src: []const u8, stride: usize, x: usize, y: usize) u32 {
    return switch (depth) {
        .bits8 => src[y * stride + x],
        .bits16_le => @as(u32, src[y * stride + x * 2]) | (@as(u32, src[y * stride + x * 2 + 1]) << 8),
        .bits16_be => (@as(u32, src[y * stride + x * 2]) << 8) | @as(u32, src[y * stride + x * 2 + 1]),
    };
}

/// Reads one sample. Public so a caller that owns a region can read a point
/// without painting the frame.
pub fn sample(depth: Depth, src: []const u8, stride: usize, x: usize, y: usize) u32 {
    return sampleAt(depth, src, stride, x, y);
}

fn checkBounds(depth: Depth, src: []const u8, stride: usize, width: usize, height: usize) Error!void {
    if (width == 0 or height == 0) return error.BadDimensions;
    const bpp = bytesPer(depth);
    if (stride < width * bpp) return error.BadDimensions;
    if (src.len < stride * (height - 1) + width * bpp) return error.ShortBuffer;
}

/// Walks the frame once for its extremes, its mean and where the extremes are.
pub fn measure(depth: Depth, src: []const u8, stride: usize, width: usize, height: usize) Error!Reading {
    try checkBounds(depth, src, stride, width, height);
    var out: Reading = .{ .low = std.math.maxInt(u32), .high = 0 };
    var total: u64 = 0;
    for (0..height) |y| {
        for (0..width) |x| {
            const v = sampleAt(depth, src, stride, x, y);
            total += v;
            if (v < out.low) {
                out.low = v;
                out.cold_x = @intCast(x);
                out.cold_y = @intCast(y);
            }
            if (v > out.high) {
                out.high = v;
                out.hot_x = @intCast(x);
                out.hot_y = @intCast(y);
            }
        }
    }
    out.mean = @as(f64, @floatFromInt(total)) / @as(f64, @floatFromInt(width * height));
    return out;
}

/// The span `measure` found, widened by one count when a frame is flat, so a
/// uniform frame paints as the palette's floor rather than dividing by zero.
pub fn spanOf(r: Reading) Span {
    return .{ .low = r.low, .high = if (r.high > r.low) r.high else r.low + 1 };
}

/// Ironbow: black through purple and red to white, the ramp a thermal reader
/// expects. Four straight segments rather than a table, so there is nothing
/// to keep in step with the palette list.
fn ironbow(t: f32) [3]u8 {
    const c = std.math.clamp(t, 0, 1);
    const r = std.math.clamp(c * 2.4, 0, 1);
    const g = std.math.clamp((c - 0.35) * 1.9, 0, 1);
    const b = if (c < 0.35) std.math.clamp(c * 2.3, 0, 1) else std.math.clamp((c - 0.75) * 4.0, 0, 1);
    return .{ @intFromFloat(r * 255), @intFromFloat(g * 255), @intFromFloat(b * 255) };
}

/// Rainbow: blue through green to red, hue only, for a band where a reader
/// wants equal weight at both ends instead of ironbow's bright top.
fn rainbow(t: f32) [3]u8 {
    const c = std.math.clamp(t, 0, 1);
    const r = std.math.clamp((c - 0.5) * 2.4, 0, 1);
    const g = std.math.clamp(1.4 - @abs(c - 0.5) * 2.8, 0, 1);
    const b = std.math.clamp((0.5 - c) * 2.4, 0, 1);
    return .{ @intFromFloat(r * 255), @intFromFloat(g * 255), @intFromFloat(b * 255) };
}

/// Paints `src` into `dst` RGBA8, mapping `span` across the palette. Counts
/// outside the span clamp to its ends, which is what a declared span is for:
/// one scale held across frames so two frames are comparable.
pub fn toRgba(
    depth: Depth,
    palette: Palette,
    span: Span,
    src: []const u8,
    src_stride: usize,
    dst: []u8,
    dst_stride: usize,
    width: usize,
    height: usize,
) Error!void {
    try checkBounds(depth, src, src_stride, width, height);
    if (dst_stride < width * 4) return error.BadDimensions;
    if (dst.len < dst_stride * (height - 1) + width * 4) return error.ShortBuffer;
    if (span.high <= span.low) return error.EmptySpan;

    const low: f32 = @floatFromInt(span.low);
    const reach: f32 = @floatFromInt(span.high - span.low);
    for (0..height) |y| {
        const row = y * dst_stride;
        for (0..width) |x| {
            const v: f32 = @floatFromInt(sampleAt(depth, src, src_stride, x, y));
            const t = std.math.clamp((v - low) / reach, 0, 1);
            const rgb = switch (palette) {
                .grey => blk: {
                    const g: u8 = @intFromFloat(t * 255);
                    break :blk [3]u8{ g, g, g };
                },
                .ironbow => ironbow(t),
                .rainbow => rainbow(t),
            };
            const at = row + x * 4;
            dst[at] = rgb[0];
            dst[at + 1] = rgb[1];
            dst[at + 2] = rgb[2];
            dst[at + 3] = 255;
        }
    }
}

/// A count in kelvin for a sensor that reports radiometrically: `scale` kelvin
/// per count and `offset` kelvin at zero. A caller that declares no scale gets
/// no temperature, because a number invented from counts would read as one
/// that was measured.
pub fn kelvin(counts: u32, scale: f32, offset: f32) f32 {
    return @as(f32, @floatFromInt(counts)) * scale + offset;
}

test "measure finds the extremes and where they are" {
    const w = 4;
    const h = 2;
    var src: [w * h]u8 = .{ 10, 20, 30, 40, 50, 60, 70, 80 };
    const r = try measure(.bits8, &src, w, w, h);
    try std.testing.expectEqual(@as(u32, 10), r.low);
    try std.testing.expectEqual(@as(u32, 80), r.high);
    try std.testing.expectEqual(@as(u32, 0), r.cold_x);
    try std.testing.expectEqual(@as(u32, 3), r.hot_x);
    try std.testing.expectEqual(@as(u32, 1), r.hot_y);
    try std.testing.expectEqual(@as(f64, 45), r.mean);
}

test "sixteen bit reads both byte orders" {
    var src: [4]u8 = .{ 0x01, 0x02, 0x00, 0x10 };
    try std.testing.expectEqual(@as(u32, 0x0201), sample(.bits16_le, &src, 4, 0, 0));
    try std.testing.expectEqual(@as(u32, 0x0102), sample(.bits16_be, &src, 4, 0, 0));
}

test "a narrow thermal span still paints across the palette" {
    // Sixteen bits holding a 40-count scene: the full type range would be flat.
    const w = 2;
    const h = 1;
    var src: [w * h * 2]u8 = .{ 0x10, 0x75, 0x38, 0x75 };
    const r = try measure(.bits16_le, &src, w * 2, w, h);
    var dst: [w * h * 4]u8 = @splat(0);
    try toRgba(.bits16_le, .grey, spanOf(r), &src, w * 2, &dst, w * 4, w, h);
    try std.testing.expectEqual(@as(u8, 0), dst[0]);
    try std.testing.expectEqual(@as(u8, 255), dst[4]);
}

test "a flat frame paints rather than dividing by zero" {
    const w = 2;
    const h = 2;
    var src: [w * h]u8 = @splat(77);
    const r = try measure(.bits8, &src, w, w, h);
    var dst: [w * h * 4]u8 = @splat(9);
    try toRgba(.bits8, .ironbow, spanOf(r), &src, w, &dst, w * 4, w, h);
    try std.testing.expectEqual(@as(u8, 255), dst[3]);
}

test "a declared span clamps instead of rescaling" {
    const w = 3;
    const h = 1;
    var src: [w * h]u8 = .{ 0, 128, 255 };
    var dst: [w * h * 4]u8 = @splat(0);
    try toRgba(.bits8, .grey, .{ .low = 100, .high = 150 }, &src, w, &dst, w * 4, w, h);
    try std.testing.expectEqual(@as(u8, 0), dst[0]);
    try std.testing.expectEqual(@as(u8, 255), dst[8]);
}

test "kelvin applies the declared scale" {
    try std.testing.expectApproxEqAbs(@as(f32, 300.15), kelvin(30015, 0.01, 0), 0.01);
}
