//! One output frame, composed on the CPU. The reference the GPU path is held
//! to: the same join, the same blend arithmetic and the same sampling, so a
//! preview and an export can be compared rather than hoped about.

const std = @import("std");
const blend = @import("blend.zig");

/// Eight-bit RGBA, non-premultiplied, row-major with no padding.
pub const Image = struct {
    pixels: []const u8,
    width: u32,
    height: u32,

    pub fn valid(self: Image) bool {
        return self.width > 0 and self.height > 0 and
            self.pixels.len == @as(usize, self.width) * self.height * 4;
    }
};

fn texel(image: Image, x: i64, y: i64) blend.Color {
    const cx: usize = @intCast(std.math.clamp(x, 0, @as(i64, image.width) - 1));
    const cy: usize = @intCast(std.math.clamp(y, 0, @as(i64, image.height) - 1));
    const at = (cy * image.width + cx) * 4;
    return .{
        @as(f32, @floatFromInt(image.pixels[at])) / 255.0,
        @as(f32, @floatFromInt(image.pixels[at + 1])) / 255.0,
        @as(f32, @floatFromInt(image.pixels[at + 2])) / 255.0,
        @as(f32, @floatFromInt(image.pixels[at + 3])) / 255.0,
    };
}

/// Reads a point in uv, with the edges held rather than wrapped: a transition
/// that samples past an edge shows the edge, never the opposite side.
pub fn sampleBilinear(image: Image, u: f32, v: f32) blend.Color {
    const x = u * @as(f32, @floatFromInt(image.width)) - 0.5;
    const y = v * @as(f32, @floatFromInt(image.height)) - 0.5;
    const x0: i64 = @intFromFloat(@floor(x));
    const y0: i64 = @intFromFloat(@floor(y));
    const fx = x - @floor(x);
    const fy = y - @floor(y);

    const c00 = texel(image, x0, y0);
    const c10 = texel(image, x0 + 1, y0);
    const c01 = texel(image, x0, y0 + 1);
    const c11 = texel(image, x0 + 1, y0 + 1);

    var out: blend.Color = undefined;
    for (0..4) |i| {
        const top = c00[i] + (c10[i] - c00[i]) * fx;
        const bottom = c01[i] + (c11[i] - c01[i]) * fx;
        out[i] = top + (bottom - top) * fy;
    }
    return out;
}

/// One side of a join as the plan describes it: the frame, the rectangle of it
/// the cut reads, and the colour stops the cut carries. Exposure is in stops
/// and white balance is warm above zero, cool below.
pub const Layer = struct {
    image: Image,
    /// x, y, w, h of the source the cut reads, normalised.
    rect: [4]f32 = .{ 0, 0, 1, 1 },
    exposure: f32 = 0,
    white_balance: f32 = 0,
};

fn graded(color: blend.Color, exposure: f32, white_balance: f32) blend.Color {
    var out = color;
    if (exposure != 0) {
        const gain = std.math.pow(f32, 2, exposure);
        for (0..3) |i| out[i] *= gain;
    }
    if (white_balance != 0) {
        // Warm lifts red and drops blue; cool does the reverse. A tenth of the
        // channel per unit, which is the range a cut's stop is written in.
        out[0] = out[0] * (1 + white_balance * 0.1);
        out[2] = out[2] * (1 - white_balance * 0.1);
    }
    for (0..3) |i| out[i] = std.math.clamp(out[i], 0, 1);
    return out;
}

fn layerAt(layer: Layer, uv: [2]f32) blend.Color {
    const u = layer.rect[0] + uv[0] * layer.rect[2];
    const v = layer.rect[1] + uv[1] * layer.rect[3];
    return graded(sampleBilinear(layer.image, u, v), layer.exposure, layer.white_balance);
}

/// How a transition reads at one point, as the four values the registry's
/// sampling contract yields. Passed rather than imported, so the compositor
/// holds no opinion about which transitions exist.
pub const Join = struct {
    from_uv: [2]f32,
    to_uv: [2]f32,
    mix: f32,
    flash: f32 = 0,
    /// What the flash throws over the result. White unless a caller says.
    flash_rgb: [3]f32 = .{ 1, 1, 1 },
};

/// How a transition reads across the frame, which is a function of the point.
/// The caller hands one in so the per-pixel evaluation stays with whoever owns
/// the registry.
pub const JoinAt = *const fn (context: *const anyopaque, uv: [2]f32) Join;

/// Composes one frame of a join into `out`, which is RGBA8 and sized for the
/// frame. Either side may be absent: a join at its own start shows only the
/// outgoing frame, and one at its end only the incoming.
pub fn renderJoin(
    out: []u8,
    width: u32,
    height: u32,
    from: ?Image,
    to: ?Image,
    context: *const anyopaque,
    join_at: JoinAt,
) void {
    std.debug.assert(out.len == @as(usize, width) * height * 4);
    for (0..height) |row| {
        for (0..width) |column| {
            const uv: [2]f32 = .{
                (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(width)),
                (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(height)),
            };
            const join = join_at(context, uv);
            const left: blend.Color = if (from) |image| sampleBilinear(image, join.from_uv[0], join.from_uv[1]) else .{ 0, 0, 0, 0 };
            const right: blend.Color = if (to) |image| sampleBilinear(image, join.to_uv[0], join.to_uv[1]) else .{ 0, 0, 0, 0 };

            var color: blend.Color = undefined;
            const mix = std.math.clamp(join.mix, 0, 1);
            for (0..4) |i| color[i] = left[i] + (right[i] - left[i]) * mix;
            if (join.flash > 0) {
                const flash = std.math.clamp(join.flash, 0, 1);
                for (0..3) |i| color[i] += (join.flash_rgb[i] - color[i]) * flash;
                color[3] += (1 - color[3]) * flash;
            }

            const at = (row * width + column) * 4;
            for (0..4) |i| {
                out[at + i] = @intFromFloat(@round(std.math.clamp(color[i], 0, 1) * 255.0));
            }
        }
    }
}

/// Composes one frame of a join where each side is a layer: read through the
/// cut's own rectangle and with the cut's own colour stops applied, which is
/// what makes a planned field enacted rather than merely carried.
pub fn renderCut(
    out: []u8,
    width: u32,
    height: u32,
    from: ?Layer,
    to: ?Layer,
    context: *const anyopaque,
    join_at: JoinAt,
) void {
    std.debug.assert(out.len == @as(usize, width) * height * 4);
    for (0..height) |row| {
        for (0..width) |column| {
            const uv: [2]f32 = .{
                (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(width)),
                (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(height)),
            };
            const join = join_at(context, uv);
            const left: blend.Color = if (from) |layer| layerAt(layer, join.from_uv) else .{ 0, 0, 0, 0 };
            const right: blend.Color = if (to) |layer| layerAt(layer, join.to_uv) else .{ 0, 0, 0, 0 };

            var color: blend.Color = undefined;
            const mix = std.math.clamp(join.mix, 0, 1);
            for (0..4) |i| color[i] = left[i] + (right[i] - left[i]) * mix;
            if (join.flash > 0) {
                const flash = std.math.clamp(join.flash, 0, 1);
                for (0..3) |i| color[i] += (join.flash_rgb[i] - color[i]) * flash;
                color[3] += (1 - color[3]) * flash;
            }
            const at = (row * width + column) * 4;
            for (0..4) |i| out[at + i] = @intFromFloat(@round(std.math.clamp(color[i], 0, 1) * 255.0));
        }
    }
}

/// Composes one source over another with a blend mode, which is what a layer
/// stack does between its layers.
pub fn renderOver(out: []u8, width: u32, height: u32, backdrop: Image, source: Image, mode: blend.Mode) void {
    std.debug.assert(out.len == @as(usize, width) * height * 4);
    for (0..height) |row| {
        for (0..width) |column| {
            const u = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(width));
            const v = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(height));
            const held = blend.over(sampleBilinear(backdrop, u, v), sampleBilinear(source, u, v), mode);
            const at = (row * width + column) * 4;
            for (0..4) |i| out[at + i] = @intFromFloat(@round(std.math.clamp(held[i], 0, 1) * 255.0));
        }
    }
}

const t = std.testing;

fn flat(gpa: std.mem.Allocator, width: u32, height: u32, color: [4]u8) ![]u8 {
    const pixels = try gpa.alloc(u8, @as(usize, width) * height * 4);
    for (0..@as(usize, width) * height) |i| @memcpy(pixels[i * 4 ..][0..4], &color);
    return pixels;
}

const Fixed = struct {
    join: Join,
    fn at(context: *const anyopaque, uv: [2]f32) Join {
        const self: *const Fixed = @ptrCast(@alignCast(context));
        return .{
            .from_uv = uv,
            .to_uv = uv,
            .mix = self.join.mix,
            .flash = self.join.flash,
            .flash_rgb = self.join.flash_rgb,
        };
    }
};

const Wipe = struct {
    progress: f32,
    fn at(context: *const anyopaque, uv: [2]f32) Join {
        const self: *const Wipe = @ptrCast(@alignCast(context));
        return .{ .from_uv = uv, .to_uv = uv, .mix = if (self.progress > 0 and uv[0] <= self.progress) 1 else 0 };
    }
};

test "a join at half mix lands between its two frames" {
    const gpa = t.allocator;
    const red = try flat(gpa, 4, 4, .{ 255, 0, 0, 255 });
    defer gpa.free(red);
    const blue = try flat(gpa, 4, 4, .{ 0, 0, 255, 255 });
    defer gpa.free(blue);
    const out = try gpa.alloc(u8, 4 * 4 * 4);
    defer gpa.free(out);

    const fixed: Fixed = .{ .join = .{ .from_uv = .{ 0, 0 }, .to_uv = .{ 0, 0 }, .mix = 0.5 } };
    renderJoin(out, 4, 4, .{ .pixels = red, .width = 4, .height = 4 }, .{ .pixels = blue, .width = 4, .height = 4 }, &fixed, Fixed.at);
    try t.expectEqual(@as(u8, 128), out[0]);
    try t.expectEqual(@as(u8, 128), out[2]);
    try t.expectEqual(@as(u8, 255), out[3]);
}

test "a wipe hands pixels over by column, which a fade never does" {
    const gpa = t.allocator;
    const red = try flat(gpa, 8, 2, .{ 255, 0, 0, 255 });
    defer gpa.free(red);
    const blue = try flat(gpa, 8, 2, .{ 0, 0, 255, 255 });
    defer gpa.free(blue);
    const out = try gpa.alloc(u8, 8 * 2 * 4);
    defer gpa.free(out);

    const wipe: Wipe = .{ .progress = 0.5 };
    renderJoin(out, 8, 2, .{ .pixels = red, .width = 8, .height = 2 }, .{ .pixels = blue, .width = 8, .height = 2 }, &wipe, Wipe.at);
    // The left half is wholly the incoming frame and the right wholly the
    // outgoing: no pixel is a blend of the two.
    try t.expectEqual(@as(u8, 255), out[2]);
    try t.expectEqual(@as(u8, 0), out[0]);
    const right = (0 * 8 + 7) * 4;
    try t.expectEqual(@as(u8, 255), out[right]);
    try t.expectEqual(@as(u8, 0), out[right + 2]);
}

test "a flash throws its colour over whatever the join held" {
    const gpa = t.allocator;
    const black = try flat(gpa, 2, 2, .{ 0, 0, 0, 255 });
    defer gpa.free(black);
    const out = try gpa.alloc(u8, 2 * 2 * 4);
    defer gpa.free(out);

    const fixed: Fixed = .{ .join = .{ .from_uv = .{ 0, 0 }, .to_uv = .{ 0, 0 }, .mix = 0, .flash = 1 } };
    renderJoin(out, 2, 2, .{ .pixels = black, .width = 2, .height = 2 }, null, &fixed, Fixed.at);
    try t.expectEqual(@as(u8, 255), out[0]);
    try t.expectEqual(@as(u8, 255), out[1]);
    try t.expectEqual(@as(u8, 255), out[2]);
}

test "one side absent shows the other, and neither shows nothing" {
    const gpa = t.allocator;
    const green = try flat(gpa, 2, 2, .{ 0, 255, 0, 255 });
    defer gpa.free(green);
    const out = try gpa.alloc(u8, 2 * 2 * 4);
    defer gpa.free(out);

    const start: Fixed = .{ .join = .{ .from_uv = .{ 0, 0 }, .to_uv = .{ 0, 0 }, .mix = 0 } };
    renderJoin(out, 2, 2, .{ .pixels = green, .width = 2, .height = 2 }, null, &start, Fixed.at);
    try t.expectEqual(@as(u8, 255), out[1]);

    const end: Fixed = .{ .join = .{ .from_uv = .{ 0, 0 }, .to_uv = .{ 0, 0 }, .mix = 1 } };
    renderJoin(out, 2, 2, null, .{ .pixels = green, .width = 2, .height = 2 }, &end, Fixed.at);
    try t.expectEqual(@as(u8, 255), out[1]);

    renderJoin(out, 2, 2, null, null, &end, Fixed.at);
    try t.expectEqual(@as(u8, 0), out[3]);
}

test "sampling holds the edge rather than wrapping to the far side" {
    const gpa = t.allocator;
    const pixels = try gpa.alloc(u8, 2 * 1 * 4);
    defer gpa.free(pixels);
    @memcpy(pixels[0..4], &[_]u8{ 255, 0, 0, 255 });
    @memcpy(pixels[4..8], &[_]u8{ 0, 0, 255, 255 });
    const image: Image = .{ .pixels = pixels, .width = 2, .height = 1 };
    try t.expect(image.valid());

    // Past the left edge is the left pixel, not the right one wrapped round.
    const left = sampleBilinear(image, -0.5, 0.5);
    try t.expectApproxEqAbs(@as(f32, 1), left[0], 0.001);
    const right = sampleBilinear(image, 1.5, 0.5);
    try t.expectApproxEqAbs(@as(f32, 1), right[2], 0.001);
    // And the midpoint is half of each.
    const middle = sampleBilinear(image, 0.5, 0.5);
    try t.expectApproxEqAbs(@as(f32, 0.5), middle[0], 0.01);
}

test "a layer over another uses the profile's own arithmetic" {
    const gpa = t.allocator;
    const backdrop = try flat(gpa, 2, 2, .{ 128, 128, 128, 255 });
    defer gpa.free(backdrop);
    const source = try flat(gpa, 2, 2, .{ 128, 128, 128, 255 });
    defer gpa.free(source);
    const out = try gpa.alloc(u8, 2 * 2 * 4);
    defer gpa.free(out);

    renderOver(out, 2, 2, .{ .pixels = backdrop, .width = 2, .height = 2 }, .{ .pixels = source, .width = 2, .height = 2 }, .multiply);
    // Half times half is a quarter, which is what multiply means.
    try t.expectApproxEqAbs(@as(f32, 64), @as(f32, @floatFromInt(out[0])), 2);
}

test "a cut reads through its own rectangle and wears its own stops" {
    const gpa = t.allocator;
    const pixels = try gpa.alloc(u8, 4 * 1 * 4);
    defer gpa.free(pixels);
    for (0..4) |column| {
        const value: u8 = @intCast(column * 60);
        @memcpy(pixels[column * 4 ..][0..4], &[_]u8{ value, value, value, 255 });
    }
    const image: Image = .{ .pixels = pixels, .width = 4, .height = 1 };
    const out = try gpa.alloc(u8, 2 * 1 * 4);
    defer gpa.free(out);

    // The right half of the source, so the output opens on what was the third
    // column rather than the first.
    const fixed: Fixed = .{ .join = .{ .from_uv = .{ 0, 0 }, .to_uv = .{ 0, 0 }, .mix = 0 } };
    renderCut(out, 2, 1, .{ .image = image, .rect = .{ 0.5, 0, 0.5, 1 } }, null, &fixed, Fixed.at);
    try t.expect(out[0] > 100);

    // A stop of exposure doubles the light against the same frame read flat.
    const ungraded: Layer = .{ .image = image };
    renderCut(out, 2, 1, ungraded, null, &fixed, Fixed.at);
    const plain = out[0];
    const brighter: Layer = .{ .image = image, .exposure = 1 };
    renderCut(out, 2, 1, brighter, null, &fixed, Fixed.at);
    try t.expectApproxEqAbs(@as(f32, @floatFromInt(plain)) * 2, @as(f32, @floatFromInt(out[0])), 2);

    // Warm lifts red over blue, which is the whole of what the stop says.
    const warm: Layer = .{ .image = image, .white_balance = 1 };
    renderCut(out, 2, 1, warm, null, &fixed, Fixed.at);
    try t.expect(out[0] > out[2]);
}
