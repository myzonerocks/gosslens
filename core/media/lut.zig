//! The .cube lookup table a grading tool exports (a title, a domain,
//! `LUT_3D_SIZE n`, n*n*n rgb rows red-fastest), resampled into the engine's
//! LUT image, an 8x8 grid of 64x64 tiles with one tile per blue level, so a
//! lut.pass reads a .cube exactly the way it reads a PNG strip.

const std = @import("std");

pub const Error = error{ BadCube, OutOfMemory };

/// The engine's LUT image geometry: the grid of tiles and each tile's side.
pub const grid: u32 = 8;
pub const tile: u32 = 64;
pub const image_side: u32 = grid * tile;

/// A parsed cube: `size` samples per axis and size^3 rgb triples, red fastest.
pub const Cube = struct {
    size: u32,
    samples: []f32,
    domain_min: [3]f32,
    domain_max: [3]f32,

    pub fn deinit(self: *Cube, gpa: std.mem.Allocator) void {
        gpa.free(self.samples);
        self.* = undefined;
    }

    /// Trilinear lookup of an rgb in 0..1 through the table.
    pub fn sample(self: *const Cube, rgb: [3]f32) [3]f32 {
        const n = self.size;
        const nf: f32 = @floatFromInt(n - 1);
        var idx: [3]u32 = undefined;
        var frac: [3]f32 = undefined;
        for (0..3) |c| {
            const span = self.domain_max[c] - self.domain_min[c];
            const u = if (span > 0) (std.math.clamp(rgb[c], self.domain_min[c], self.domain_max[c]) - self.domain_min[c]) / span else 0;
            const p = u * nf;
            const i: u32 = @intFromFloat(@floor(p));
            idx[c] = @min(i, n - 2);
            frac[c] = p - @as(f32, @floatFromInt(idx[c]));
        }
        var out: [3]f32 = .{ 0, 0, 0 };
        for (0..8) |corner| {
            const dr: u32 = @intCast(corner & 1);
            const dg: u32 = @intCast((corner >> 1) & 1);
            const db: u32 = @intCast((corner >> 2) & 1);
            const w = (if (dr == 1) frac[0] else 1 - frac[0]) * (if (dg == 1) frac[1] else 1 - frac[1]) * (if (db == 1) frac[2] else 1 - frac[2]);
            const at = ((idx[2] + db) * n * n + (idx[1] + dg) * n + (idx[0] + dr)) * 3;
            out[0] += self.samples[at] * w;
            out[1] += self.samples[at + 1] * w;
            out[2] += self.samples[at + 2] * w;
        }
        return out;
    }
};

pub const max_size: u32 = 128;

/// Parses .cube text. Unknown keywords and comments are skipped; a 1D table,
/// a size outside 2..128, or too few rows fails closed.
pub fn parse(gpa: std.mem.Allocator, text: []const u8) Error!Cube {
    var size: u32 = 0;
    var domain_min: [3]f32 = .{ 0, 0, 0 };
    var domain_max: [3]f32 = .{ 1, 1, 1 };
    var samples: ?[]f32 = null;
    errdefer if (samples) |s| gpa.free(s);
    var filled: usize = 0;
    var lines = std.mem.splitAny(u8, text, "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t");
        if (line.len == 0 or line[0] == '#') continue;
        var it = std.mem.tokenizeAny(u8, line, " \t");
        const first = it.next() orelse continue;
        if (std.mem.eql(u8, first, "TITLE")) continue;
        if (std.mem.eql(u8, first, "LUT_1D_SIZE")) return error.BadCube;
        if (std.mem.eql(u8, first, "LUT_3D_SIZE")) {
            const n = std.fmt.parseInt(u32, it.next() orelse return error.BadCube, 10) catch return error.BadCube;
            if (n < 2 or n > max_size or samples != null) return error.BadCube;
            size = n;
            samples = try gpa.alloc(f32, @as(usize, n) * n * n * 3);
            continue;
        }
        if (std.mem.eql(u8, first, "DOMAIN_MIN") or std.mem.eql(u8, first, "DOMAIN_MAX")) {
            var v: [3]f32 = undefined;
            for (0..3) |c| v[c] = std.fmt.parseFloat(f32, it.next() orelse return error.BadCube) catch return error.BadCube;
            if (std.mem.eql(u8, first, "DOMAIN_MIN")) domain_min = v else domain_max = v;
            continue;
        }
        // A data row: three numbers.
        const buf = samples orelse return error.BadCube;
        if (filled + 3 > buf.len) return error.BadCube;
        buf[filled] = std.fmt.parseFloat(f32, first) catch return error.BadCube;
        buf[filled + 1] = std.fmt.parseFloat(f32, it.next() orelse return error.BadCube) catch return error.BadCube;
        buf[filled + 2] = std.fmt.parseFloat(f32, it.next() orelse return error.BadCube) catch return error.BadCube;
        for (buf[filled .. filled + 3]) |v| {
            if (!std.math.isFinite(v)) return error.BadCube;
        }
        filled += 3;
    }
    const buf = samples orelse return error.BadCube;
    if (filled != buf.len) return error.BadCube;
    return .{ .size = size, .samples = buf, .domain_min = domain_min, .domain_max = domain_max };
}

/// Resamples the cube into the engine's LUT image: 512x512 RGBA, an 8x8 grid
/// of 64x64 tiles where the tile is the blue level and the pixel within it the
/// red (x) and green (y) levels, the layout fs_lut_pass samples. Caller frees.
pub fn toLutImage(gpa: std.mem.Allocator, cube: *const Cube) Error![]u8 {
    const side: usize = image_side;
    const rgba = try gpa.alloc(u8, side * side * 4);
    const steps: f32 = @floatFromInt(tile - 1);
    for (0..grid * grid) |b_index| {
        const tx = (b_index % grid) * tile;
        const ty = (b_index / grid) * tile;
        const b = @as(f32, @floatFromInt(b_index)) / steps;
        for (0..tile) |gy| {
            for (0..tile) |rx| {
                const rgb = cube.sample(.{ @as(f32, @floatFromInt(rx)) / steps, @as(f32, @floatFromInt(gy)) / steps, b });
                const o = ((ty + gy) * side + tx + rx) * 4;
                rgba[o] = @intFromFloat(std.math.clamp(rgb[0], 0, 1) * 255.0 + 0.5);
                rgba[o + 1] = @intFromFloat(std.math.clamp(rgb[1], 0, 1) * 255.0 + 0.5);
                rgba[o + 2] = @intFromFloat(std.math.clamp(rgb[2], 0, 1) * 255.0 + 0.5);
                rgba[o + 3] = 255;
            }
        }
    }
    return rgba;
}

const t = std.testing;

/// An identity cube of `n` steps as text.
fn identityText(gpa: std.mem.Allocator, n: u32) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    const head = try std.fmt.allocPrint(gpa, "TITLE \"identity\"\nLUT_3D_SIZE {d}\n", .{n});
    defer gpa.free(head);
    try out.appendSlice(gpa, head);
    for (0..n) |b| for (0..n) |g| for (0..n) |r| {
        const nf: f32 = @floatFromInt(n - 1);
        const row = try std.fmt.allocPrint(gpa, "{d:.4} {d:.4} {d:.4}\n", .{ @as(f32, @floatFromInt(r)) / nf, @as(f32, @floatFromInt(g)) / nf, @as(f32, @floatFromInt(b)) / nf });
        defer gpa.free(row);
        try out.appendSlice(gpa, row);
    };
    return out.toOwnedSlice(gpa);
}

test "an identity cube samples through to itself and refuses a broken file" {
    const text = try identityText(t.allocator, 5);
    defer t.allocator.free(text);
    var cube = try parse(t.allocator, text);
    defer cube.deinit(t.allocator);
    try t.expectEqual(@as(u32, 5), cube.size);
    const s = cube.sample(.{ 0.3, 0.6, 0.9 });
    try t.expectApproxEqAbs(@as(f32, 0.3), s[0], 0.01);
    try t.expectApproxEqAbs(@as(f32, 0.6), s[1], 0.01);
    try t.expectApproxEqAbs(@as(f32, 0.9), s[2], 0.01);
    try t.expectError(error.BadCube, parse(t.allocator, "LUT_3D_SIZE 2\n0 0 0\n"));
    try t.expectError(error.BadCube, parse(t.allocator, "LUT_1D_SIZE 4\n"));
    try t.expectError(error.BadCube, parse(t.allocator, "LUT_3D_SIZE 1\n"));
}

test "the lut image lays an identity cube out as the engine's tile grid" {
    const text = try identityText(t.allocator, 3);
    defer t.allocator.free(text);
    var cube = try parse(t.allocator, text);
    defer cube.deinit(t.allocator);
    const img = try toLutImage(t.allocator, &cube);
    defer t.allocator.free(img);
    // Tile 0 (blue 0): the pixel at red 63, green 0 is pure red.
    const o = (0 * image_side + 63) * 4;
    try t.expectEqual(@as(u8, 255), img[o]);
    try t.expectEqual(@as(u8, 0), img[o + 1]);
    try t.expectEqual(@as(u8, 0), img[o + 2]);
    // Tile 63 (blue 1) sits at grid cell (7, 7): its origin pixel is pure blue.
    const o2 = ((7 * tile) * image_side + 7 * tile) * 4;
    try t.expectEqual(@as(u8, 0), img[o2]);
    try t.expectEqual(@as(u8, 255), img[o2 + 2]);
}
