//! Bayer demosaic for raw camera frames: a 2x2 colour filter mosaic in one of
//! the four pattern orders, 8-bit or 16-bit little-endian, becomes RGBA8 by
//! bilinear reconstruction of each pixel's two missing channels from its
//! neighbours. One pass over the frame, no allocation, clamped at the edges.

const std = @import("std");

pub const Pattern = enum(u8) { rggb, bggr, grbg, gbrg };

pub const Depth = enum(u8) { bits8, bits16 };

pub const Error = error{ BadDimensions, ShortBuffer };

/// The colour of the mosaic cell at (x, y) for a pattern: 0 red, 1 green, 2 blue.
fn cellColor(pattern: Pattern, x: usize, y: usize) u8 {
    const odd_x = x & 1;
    const odd_y = y & 1;
    return switch (pattern) {
        .rggb => if (odd_y == 0) (if (odd_x == 0) @as(u8, 0) else 1) else (if (odd_x == 0) @as(u8, 1) else 2),
        .bggr => if (odd_y == 0) (if (odd_x == 0) @as(u8, 2) else 1) else (if (odd_x == 0) @as(u8, 1) else 0),
        .grbg => if (odd_y == 0) (if (odd_x == 0) @as(u8, 1) else 0) else (if (odd_x == 0) @as(u8, 2) else 1),
        .gbrg => if (odd_y == 0) (if (odd_x == 0) @as(u8, 1) else 2) else (if (odd_x == 0) @as(u8, 0) else 1),
    };
}

/// Demosaics `src` (stride in bytes per mosaic row) of width x height into
/// `dst` RGBA8 (dst_stride bytes per row). 16-bit samples scale by their top
/// byte so a 12-bit sensor packed left-aligned reads at full range.
pub fn toRgba(pattern: Pattern, depth: Depth, src: []const u8, src_stride: usize, dst: []u8, dst_stride: usize, width: usize, height: usize) Error!void {
    if (width < 2 or height < 2) return error.BadDimensions;
    const bpp: usize = if (depth == .bits8) 1 else 2;
    if (src_stride < width * bpp or dst_stride < width * 4) return error.BadDimensions;
    if (src.len < src_stride * (height - 1) + width * bpp or dst.len < dst_stride * (height - 1) + width * 4) return error.ShortBuffer;

    const sample = struct {
        fn at(d: Depth, s: []const u8, stride: usize, x: usize, y: usize) u32 {
            return switch (d) {
                .bits8 => s[y * stride + x],
                .bits16 => s[y * stride + x * 2 + 1],
            };
        }
    }.at;

    for (0..height) |y| {
        const ym = if (y == 0) 1 else y - 1;
        const yp = if (y + 1 >= height) height - 2 else y + 1;
        for (0..width) |x| {
            const xm = if (x == 0) 1 else x - 1;
            const xp = if (x + 1 >= width) width - 2 else x + 1;
            const center = sample(depth, src, src_stride, x, y);
            const left = sample(depth, src, src_stride, xm, y);
            const right = sample(depth, src, src_stride, xp, y);
            const up = sample(depth, src, src_stride, x, ym);
            const down = sample(depth, src, src_stride, x, yp);
            const ul = sample(depth, src, src_stride, xm, ym);
            const ur = sample(depth, src, src_stride, xp, ym);
            const dl = sample(depth, src, src_stride, xm, yp);
            const dr = sample(depth, src, src_stride, xp, yp);
            const cross = (left + right + up + down) / 4;
            const horizontal = (left + right) / 2;
            const vertical = (up + down) / 2;
            const diagonal = (ul + ur + dl + dr) / 4;
            var r: u32 = 0;
            var g: u32 = 0;
            var b: u32 = 0;
            switch (cellColor(pattern, x, y)) {
                0 => {
                    r = center;
                    g = cross;
                    b = diagonal;
                },
                2 => {
                    b = center;
                    g = cross;
                    r = diagonal;
                },
                else => {
                    // A green cell: the red and blue neighbours sit on opposite
                    // axes, which axis depends on the row's colour.
                    g = center;
                    const row_has_red = cellColor(pattern, if (x == 0) 1 else x - 1, y) == 0 or cellColor(pattern, x + 1, y) == 0;
                    if (row_has_red) {
                        r = horizontal;
                        b = vertical;
                    } else {
                        r = vertical;
                        b = horizontal;
                    }
                },
            }
            const o = y * dst_stride + x * 4;
            dst[o] = @intCast(@min(r, 255));
            dst[o + 1] = @intCast(@min(g, 255));
            dst[o + 2] = @intCast(@min(b, 255));
            dst[o + 3] = 255;
        }
    }
}

const t = std.testing;

test "a flat red mosaic demosaics to red and a flat gray one to gray in every pattern" {
    const w: usize = 6;
    const h: usize = 4;
    var src: [w * h]u8 = undefined;
    var dst: [w * h * 4]u8 = undefined;
    for ([_]Pattern{ .rggb, .bggr, .grbg, .gbrg }) |pat| {
        // Red cells 200, everything else 0: the whole frame is pure red.
        for (0..h) |y| for (0..w) |x| {
            src[y * w + x] = if (cellColor(pat, x, y) == 0) 200 else 0;
        };
        try toRgba(pat, .bits8, &src, w, &dst, w * 4, w, h);
        for (0..h) |y| for (0..w) |x| {
            const o = (y * w + x) * 4;
            try t.expectEqual(@as(u8, 200), dst[o]);
            try t.expectEqual(@as(u8, 0), dst[o + 1]);
            try t.expectEqual(@as(u8, 0), dst[o + 2]);
            try t.expectEqual(@as(u8, 255), dst[o + 3]);
        };
        @memset(&src, 90);
        try toRgba(pat, .bits8, &src, w, &dst, w * 4, w, h);
        for (0..w * h) |i| {
            try t.expectEqual(@as(u8, 90), dst[i * 4]);
            try t.expectEqual(@as(u8, 90), dst[i * 4 + 1]);
            try t.expectEqual(@as(u8, 90), dst[i * 4 + 2]);
        }
    }
}

test "sixteen-bit samples read their top byte and bad sizes are refused" {
    const w: usize = 4;
    const h: usize = 2;
    var src: [w * h * 2]u8 = undefined;
    for (0..w * h) |i| {
        src[i * 2] = 0x34;
        src[i * 2 + 1] = 0x80;
    }
    var dst: [w * h * 4]u8 = undefined;
    try toRgba(.rggb, .bits16, &src, w * 2, &dst, w * 4, w, h);
    try t.expectEqual(@as(u8, 0x80), dst[0]);
    try t.expectEqual(@as(u8, 0x80), dst[5]);
    try t.expectError(error.BadDimensions, toRgba(.rggb, .bits8, &src, 1, &dst, w * 4, w, h));
    try t.expectError(error.ShortBuffer, toRgba(.rggb, .bits8, src[0..3], w, &dst, w * 4, w, h));
}
