//! Image-based lighting from an equirect environment image: the diffuse
//! irradiance projected onto nine spherical harmonics per channel, with the
//! cosine lobe folded in, so a lit shader reads an environment's ambient from
//! a surface normal with a handful of multiplies.

const std = @import("std");

/// Nine coefficients per channel, red then green then blue.
pub const coefficient_count = 27;
/// The same packed into seven vec4 for a shader uniform array.
pub const packed_count = 28;

/// The cosine-lobe convolution per band (Ramamoorthi and Hanrahan).
const band_scale = [3]f32{ std.math.pi, 2.0 * std.math.pi / 3.0, std.math.pi / 4.0 };

/// The nine real SH basis values at a unit direction, in the order the shader
/// reads them back.
fn basis(d: [3]f32, out: *[9]f32) void {
    out[0] = 0.282095;
    out[1] = 0.488603 * d[1];
    out[2] = 0.488603 * d[2];
    out[3] = 0.488603 * d[0];
    out[4] = 1.092548 * d[0] * d[1];
    out[5] = 1.092548 * d[1] * d[2];
    out[6] = 0.315392 * (3.0 * d[2] * d[2] - 1.0);
    out[7] = 1.092548 * d[0] * d[2];
    out[8] = 0.546274 * (d[0] * d[0] - d[1] * d[1]);
}

/// The world direction an equirect texel looks along, matching the envmap
/// pass: longitude from atan2(x, -z) across u, latitude from acos(y) down v.
pub fn direction(u: f32, v: f32) [3]f32 {
    const lon = (u - 0.5) * 2.0 * std.math.pi;
    const lat = v * std.math.pi;
    const sin_lat = @sin(lat);
    return .{ sin_lat * @sin(lon), @cos(lat), -sin_lat * @cos(lon) };
}

/// Projects an RGBA8 equirect onto the irradiance coefficients, sampling every
/// `step`-th texel (1 reads them all) weighted by its solid angle. Values are
/// in 0..1 linear-ish units, the image's own encoding.
pub fn project(rgba: []const u8, width: usize, height: usize, step: usize) [coefficient_count]f32 {
    var sum: [coefficient_count]f32 = @splat(0);
    var weight_total: f32 = 0;
    const stride = @max(step, 1);
    var sh: [9]f32 = undefined;
    var y: usize = 0;
    while (y < height) : (y += stride) {
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / @as(f32, @floatFromInt(height));
        const solid = @sin(v * std.math.pi);
        var x: usize = 0;
        while (x < width) : (x += stride) {
            const u = (@as(f32, @floatFromInt(x)) + 0.5) / @as(f32, @floatFromInt(width));
            basis(direction(u, v), &sh);
            const o = (y * width + x) * 4;
            const rgb = [3]f32{
                @as(f32, @floatFromInt(rgba[o])) / 255.0,
                @as(f32, @floatFromInt(rgba[o + 1])) / 255.0,
                @as(f32, @floatFromInt(rgba[o + 2])) / 255.0,
            };
            for (0..9) |i| {
                for (0..3) |ch| sum[ch * 9 + i] += rgb[ch] * sh[i] * solid;
            }
            weight_total += solid;
        }
    }
    if (weight_total <= 0) return sum;
    // Normalize to the sphere (4 pi steradians) and fold the cosine lobe in.
    const norm = 4.0 * std.math.pi / weight_total;
    for (0..3) |ch| {
        for (0..9) |i| {
            const band: usize = if (i == 0) 0 else if (i < 4) 1 else 2;
            sum[ch * 9 + i] *= norm * band_scale[band] / std.math.pi;
        }
    }
    return sum;
}

/// The coefficients laid into seven vec4 (the shader's uniform array).
pub fn pack(coefficients: [coefficient_count]f32) [packed_count]f32 {
    var out: [packed_count]f32 = @splat(0);
    @memcpy(out[0..coefficient_count], &coefficients);
    return out;
}

/// The irradiance the shader reconstructs for a normal, for tests and tools.
pub fn irradiance(coefficients: [coefficient_count]f32, n: [3]f32) [3]f32 {
    var sh: [9]f32 = undefined;
    basis(n, &sh);
    var out: [3]f32 = .{ 0, 0, 0 };
    for (0..3) |ch| {
        var acc: f32 = 0;
        for (0..9) |i| acc += coefficients[ch * 9 + i] * sh[i];
        out[ch] = @max(acc, 0);
    }
    return out;
}

const t = std.testing;

test "a uniform white environment lights every normal the same, close to one" {
    const w: usize = 32;
    const h: usize = 16;
    var rgba: [w * h * 4]u8 = @splat(255);
    const c = project(&rgba, w, h, 1);
    const up = irradiance(c, .{ 0, 1, 0 });
    const side = irradiance(c, .{ 1, 0, 0 });
    try t.expectApproxEqAbs(@as(f32, 1.0), up[0], 0.05);
    try t.expectApproxEqAbs(up[1], side[1], 0.02);
}

test "a sky lit from one side lights the normal facing it more than the one facing away" {
    const w: usize = 64;
    const h: usize = 32;
    var rgba: [w * h * 4]u8 = @splat(0);
    // Bright on the +x half of the sphere (longitude in the left half of the image), dark elsewhere.
    for (0..h) |y| for (0..w) |x| {
        const u = (@as(f32, @floatFromInt(x)) + 0.5) / @as(f32, @floatFromInt(w));
        const d = direction(u, (@as(f32, @floatFromInt(y)) + 0.5) / @as(f32, @floatFromInt(h)));
        const bright: u8 = if (d[0] > 0) 255 else 20;
        rgba[(y * w + x) * 4] = bright;
        rgba[(y * w + x) * 4 + 1] = bright;
        rgba[(y * w + x) * 4 + 2] = bright;
        rgba[(y * w + x) * 4 + 3] = 255;
    };
    const c = project(&rgba, w, h, 1);
    const toward = irradiance(c, .{ 1, 0, 0 });
    const away = irradiance(c, .{ -1, 0, 0 });
    try t.expect(toward[0] > away[0] * 2);
    const packed_sh = pack(c);
    try t.expectEqual(c[26], packed_sh[26]);
    try t.expectEqual(@as(f32, 0), packed_sh[27]);
}
