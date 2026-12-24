//! Colour transforms, not colour tags. A pixel moved between spaces goes
//! through its transfer function, a matrix built from the primaries each
//! standard fixes, and back out through the destination's transfer. Tagging a
//! buffer is not converting it, and this is the converting half.

const std = @import("std");

/// How a signal encodes light. A transfer function is what separates a number
/// in a file from the light a display emits.
pub const Transfer = enum(u32) {
    /// Scene and display referred linear.
    linear = 0,
    /// IEC 61966-2-1, the sRGB piecewise curve.
    srgb = 1,
    /// ITU-R BT.709 camera encoding, which is not sRGB's curve.
    bt709 = 2,
    /// ITU-R BT.2100 perceptual quantiser, absolute to 10000 cd/m2.
    pq = 3,
    /// ITU-R BT.2100 hybrid log gamma, scene referred.
    hlg = 4,
    /// The Academy's own log encoding for grading, ACEScct, whose toe lifts
    /// the shadows a pure log curve leaves against the black point.
    acescct = 5,

    pub fn fromInt(value: u32) ?Transfer {
        return switch (value) {
            0 => .linear,
            1 => .srgb,
            2 => .bt709,
            3 => .pq,
            4 => .hlg,
            5 => .acescct,
            else => null,
        };
    }
};

/// The primaries a space is defined by. The display spaces are D65 and the
/// Academy's are D60, so moving between them adapts the white rather than
/// pretending the two are the same.
pub const Space = enum(u32) {
    srgb = 0,
    display_p3 = 1,
    rec2020 = 2,
    /// ACES2065-1, the Academy's archival space on the AP0 primaries.
    aces2065_1 = 3,
    /// ACEScg, the working space on the AP1 primaries.
    acescg = 4,

    pub fn fromInt(value: u32) ?Space {
        return switch (value) {
            0 => .srgb,
            1 => .display_p3,
            2 => .rec2020,
            3 => .aces2065_1,
            4 => .acescg,
            else => null,
        };
    }
};

/// The peak the perceptual quantiser is defined against, in candela per square
/// metre.
pub const pq_peak: f64 = 10_000.0;

const Chromaticity = struct { rx: f64, ry: f64, gx: f64, gy: f64, bx: f64, by: f64, wx: f64, wy: f64 };

const srgb_xy = Chromaticity{ .rx = 0.64, .ry = 0.33, .gx = 0.30, .gy = 0.60, .bx = 0.15, .by = 0.06, .wx = 0.3127, .wy = 0.3290 };
const p3_xy = Chromaticity{ .rx = 0.680, .ry = 0.320, .gx = 0.265, .gy = 0.690, .bx = 0.150, .by = 0.060, .wx = 0.3127, .wy = 0.3290 };
const rec2020_xy = Chromaticity{ .rx = 0.708, .ry = 0.292, .gx = 0.170, .gy = 0.797, .bx = 0.131, .by = 0.046, .wx = 0.3127, .wy = 0.3290 };
/// AP0 and AP1 as the Academy publishes them, both against the D60 white.
const ap0_xy = Chromaticity{ .rx = 0.7347, .ry = 0.2653, .gx = 0.0, .gy = 1.0, .bx = 0.0001, .by = -0.0770, .wx = 0.32168, .wy = 0.33767 };
const ap1_xy = Chromaticity{ .rx = 0.713, .ry = 0.293, .gx = 0.165, .gy = 0.830, .bx = 0.128, .by = 0.044, .wx = 0.32168, .wy = 0.33767 };

fn chromaticityOf(space: Space) Chromaticity {
    return switch (space) {
        .srgb => srgb_xy,
        .display_p3 => p3_xy,
        .rec2020 => rec2020_xy,
        .aces2065_1 => ap0_xy,
        .acescg => ap1_xy,
    };
}

pub const Matrix = [9]f64;

fn multiply(a: Matrix, b: Matrix) Matrix {
    var out: Matrix = @splat(0);
    for (0..3) |row| {
        for (0..3) |column| {
            var sum: f64 = 0;
            for (0..3) |k| sum += a[row * 3 + k] * b[k * 3 + column];
            out[row * 3 + column] = sum;
        }
    }
    return out;
}

fn invert(m: Matrix) Matrix {
    const det = m[0] * (m[4] * m[8] - m[5] * m[7]) - m[1] * (m[3] * m[8] - m[5] * m[6]) + m[2] * (m[3] * m[7] - m[4] * m[6]);
    const inv = 1.0 / det;
    return .{
        (m[4] * m[8] - m[5] * m[7]) * inv, (m[2] * m[7] - m[1] * m[8]) * inv, (m[1] * m[5] - m[2] * m[4]) * inv,
        (m[5] * m[6] - m[3] * m[8]) * inv, (m[0] * m[8] - m[2] * m[6]) * inv, (m[2] * m[3] - m[0] * m[5]) * inv,
        (m[3] * m[7] - m[4] * m[6]) * inv, (m[1] * m[6] - m[0] * m[7]) * inv, (m[0] * m[4] - m[1] * m[3]) * inv,
    };
}

fn apply(m: Matrix, v: [3]f64) [3]f64 {
    return .{
        m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
        m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
        m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
    };
}

/// Linear RGB to CIE XYZ for a space, built from its primaries rather than
/// copied from a table: a table is a number nobody can check.
pub fn toXyz(space: Space) Matrix {
    const c = chromaticityOf(space);
    const xyz: Matrix = .{
        c.rx / c.ry,                     c.gx / c.gy,                     c.bx / c.by,
        1.0,                             1.0,                             1.0,
        (1 - c.rx - c.ry) / c.ry,        (1 - c.gx - c.gy) / c.gy,        (1 - c.bx - c.by) / c.by,
    };
    const white: [3]f64 = .{ c.wx / c.wy, 1.0, (1 - c.wx - c.wy) / c.wy };
    const scale = apply(invert(xyz), white);
    return .{
        xyz[0] * scale[0], xyz[1] * scale[1], xyz[2] * scale[2],
        xyz[3] * scale[0], xyz[4] * scale[1], xyz[5] * scale[2],
        xyz[6] * scale[0], xyz[7] * scale[1], xyz[8] * scale[2],
    };
}

pub fn fromXyz(space: Space) Matrix {
    return invert(toXyz(space));
}

/// The Bradford cone response, which is what a chromatic adaptation is stated
/// in: a white is matched in this space rather than in XYZ, which is why the
/// result looks like the same colour under the other light.
const bradford: Matrix = .{
    0.8951,  0.2664, -0.1614,
    -0.7502, 1.7135, 0.0367,
    0.0389,  -0.0685, 1.0296,
};

fn whiteOf(space: Space) [3]f64 {
    const c = chromaticityOf(space);
    return .{ c.wx / c.wy, 1.0, (1 - c.wx - c.wy) / c.wy };
}

/// The matrix that carries XYZ measured under one white to XYZ under another,
/// by matching the two whites in the cone response.
pub fn adaptation(from: Space, to: Space) Matrix {
    const source = apply(bradford, whiteOf(from));
    const destination = apply(bradford, whiteOf(to));
    const scale: Matrix = .{
        destination[0] / source[0], 0,                          0,
        0,                          destination[1] / source[1], 0,
        0,                          0,                          destination[2] / source[2],
    };
    return multiply(invert(bradford), multiply(scale, bradford));
}

/// The matrix that carries linear RGB from one space to another, adapting the
/// white where the two are defined against different ones.
pub fn between(from: Space, to: Space) Matrix {
    const source_white = whiteOf(from);
    const destination_white = whiteOf(to);
    const same = @abs(source_white[0] - destination_white[0]) < 1e-9 and @abs(source_white[2] - destination_white[2]) < 1e-9;
    if (same) return multiply(fromXyz(to), toXyz(from));
    return multiply(fromXyz(to), multiply(adaptation(from, to), toXyz(from)));
}

/// ACEScct, the Academy's log encoding for grading: a log curve above its
/// break point and a straight toe below it, so the shadows have somewhere to
/// go when a grade pulls on them.
const acescct_break: f64 = 0.0078125;
const acescct_toe_slope: f64 = 10.5402377416545;
const acescct_toe_offset: f64 = 0.0729055341958355;
const acescct_break_encoded: f64 = 0.155251141552511;

fn acescctToLinear(value: f64) f64 {
    if (value <= acescct_break_encoded) return (value - acescct_toe_offset) / acescct_toe_slope;
    if (value < (@log2(65504.0) + 9.72) / 17.52) return std.math.pow(f64, 2.0, value * 17.52 - 9.72);
    return 65504.0;
}

fn acescctFromLinear(value: f64) f64 {
    if (value <= acescct_break) return acescct_toe_slope * value + acescct_toe_offset;
    return (@log2(value) + 9.72) / 17.52;
}

fn pqToLinear(value: f64) f64 {
    const m1: f64 = 2610.0 / 16384.0;
    const m2: f64 = 2523.0 / 4096.0 * 128.0;
    const c1: f64 = 3424.0 / 4096.0;
    const c2: f64 = 2413.0 / 4096.0 * 32.0;
    const c3: f64 = 2392.0 / 4096.0 * 32.0;
    const held = std.math.clamp(value, 0, 1);
    const powed = std.math.pow(f64, held, 1.0 / m2);
    const numerator = @max(powed - c1, 0.0);
    const denominator = c2 - c3 * powed;
    return std.math.pow(f64, numerator / denominator, 1.0 / m1);
}

fn pqFromLinear(value: f64) f64 {
    const m1: f64 = 2610.0 / 16384.0;
    const m2: f64 = 2523.0 / 4096.0 * 128.0;
    const c1: f64 = 3424.0 / 4096.0;
    const c2: f64 = 2413.0 / 4096.0 * 32.0;
    const c3: f64 = 2392.0 / 4096.0 * 32.0;
    const held = std.math.pow(f64, std.math.clamp(value, 0, 1), m1);
    return std.math.pow(f64, (c1 + c2 * held) / (1.0 + c3 * held), m2);
}

fn hlgToLinear(value: f64) f64 {
    const a: f64 = 0.17883277;
    const b: f64 = 0.28466892;
    const c: f64 = 0.55991073;
    const held = std.math.clamp(value, 0, 1);
    if (held <= 0.5) return held * held / 3.0;
    return (@exp((held - c) / a) + b) / 12.0;
}

fn hlgFromLinear(value: f64) f64 {
    const a: f64 = 0.17883277;
    const b: f64 = 0.28466892;
    const c: f64 = 0.55991073;
    const held = std.math.clamp(value, 0, 1);
    if (held <= 1.0 / 12.0) return @sqrt(3.0 * held);
    return a * @log(12.0 * held - b) + c;
}

/// Decodes one channel to linear light, normalised so 1.0 is the space's own
/// reference white. For the perceptual quantiser that is its 10000 cd/m2 peak.
pub fn toLinear(transfer: Transfer, value: f64) f64 {
    return switch (transfer) {
        .linear => value,
        .srgb => if (value <= 0.04045) value / 12.92 else std.math.pow(f64, (value + 0.055) / 1.055, 2.4),
        .bt709 => if (value < 0.081) value / 4.5 else std.math.pow(f64, (value + 0.099) / 1.099, 1.0 / 0.45),
        .pq => pqToLinear(value),
        .hlg => hlgToLinear(value),
        .acescct => acescctToLinear(value),
    };
}

/// Encodes one channel of linear light back into a signal.
pub fn fromLinear(transfer: Transfer, value: f64) f64 {
    return switch (transfer) {
        .linear => value,
        .srgb => if (value <= 0.0031308) value * 12.92 else 1.055 * std.math.pow(f64, value, 1.0 / 2.4) - 0.055,
        .bt709 => if (value < 0.018) value * 4.5 else 1.099 * std.math.pow(f64, value, 0.45) - 0.099,
        .pq => pqFromLinear(value),
        .hlg => hlgFromLinear(value),
        .acescct => acescctFromLinear(value),
    };
}

/// A tone map from a high dynamic range signal to a display-referred one, as
/// the Reinhard curve against a stated peak. Named because a tone map is a
/// choice, not a conversion: a different operator gives different pixels.
pub fn toneMapReinhard(linear: f64, peak: f64) f64 {
    if (peak <= 0) return linear;
    const held = @max(linear, 0);
    return held * (1.0 + held / (peak * peak)) / (1.0 + held);
}

/// Converts one encoded RGB triple between spaces and transfers. Values are
/// clamped into the destination's range, so a colour outside the destination
/// gamut lands on its edge rather than wrapping.
pub fn convert(rgb: [3]f64, from_space: Space, from_transfer: Transfer, to_space: Space, to_transfer: Transfer) [3]f64 {
    var linear: [3]f64 = undefined;
    for (0..3) |i| linear[i] = toLinear(from_transfer, rgb[i]);
    if (from_space != to_space) linear = apply(between(from_space, to_space), linear);
    var out: [3]f64 = undefined;
    for (0..3) |i| out[i] = std.math.clamp(fromLinear(to_transfer, std.math.clamp(linear[i], 0, 1)), 0, 1);
    return out;
}

/// Studio range to full range for eight-bit video: 16 becomes 0 and 235
/// becomes 255. A frame decoded as full when it was studio looks washed out,
/// and nothing in a tag prevents that; this is the arithmetic that does.
pub fn limitedToFull8(value: u8) u8 {
    const held = std.math.clamp(@as(f64, @floatFromInt(value)), 16.0, 235.0);
    return @intFromFloat(@round((held - 16.0) * 255.0 / 219.0));
}

pub fn fullToLimited8(value: u8) u8 {
    const held = @as(f64, @floatFromInt(value));
    return @intFromFloat(@round(held * 219.0 / 255.0 + 16.0));
}

/// A colour profile: the space a signal is in, how it encodes light, the
/// luminance its reference white sits at, and the peak it reaches. Written
/// down because a pipeline that does not say its working space is one where
/// every stage guesses.
pub const Profile = struct {
    space: Space,
    transfer: Transfer,
    /// Diffuse white in candela per square metre. BT.2408 puts it at 203 for
    /// high dynamic range; a display-referred signal sits at 100.
    reference_white_nits: f32 = 100,
    /// The brightest the signal goes, in the same units.
    peak_nits: f32 = 100,

    pub fn isHdr(self: Profile) bool {
        return self.transfer == .pq or self.transfer == .hlg or self.peak_nits > 400;
    }
};

/// The space this engine composites in: linear light on Rec.2020 primaries,
/// D65, with white where BT.2408 puts it. Everything arriving is brought here
/// and everything leaving is taken from here, so no stage has to guess.
pub const working: Profile = .{
    .space = .rec2020,
    .transfer = .linear,
    .reference_white_nits = 203,
    .peak_nits = 1000,
};

pub const srgb_display: Profile = .{ .space = .srgb, .transfer = .srgb, .reference_white_nits = 100, .peak_nits = 100 };
pub const p3_display: Profile = .{ .space = .display_p3, .transfer = .srgb, .reference_white_nits = 100, .peak_nits = 100 };
pub const pq_1000: Profile = .{ .space = .rec2020, .transfer = .pq, .reference_white_nits = 203, .peak_nits = 1000 };
pub const hlg_1000: Profile = .{ .space = .rec2020, .transfer = .hlg, .reference_white_nits = 203, .peak_nits = 1000 };

/// Converts one encoded triple from one profile to another, through the
/// working space. A signal coming down from a brighter peak is tone mapped;
/// one going between two high dynamic range profiles is not, because its
/// highlights have somewhere to go.
pub fn convertProfiles(rgb: [3]f64, from: Profile, to: Profile) [3]f64 {
    var linear: [3]f64 = undefined;
    for (0..3) |i| linear[i] = toLinear(from.transfer, rgb[i]);

    // The perceptual quantiser is absolute, so its one is the peak it was
    // defined against rather than the signal's own white.
    const from_scale: f64 = if (from.transfer == .pq) pq_peak / @as(f64, from.reference_white_nits) else 1;
    const to_scale: f64 = if (to.transfer == .pq) pq_peak / @as(f64, to.reference_white_nits) else 1;
    for (0..3) |i| linear[i] *= from_scale;

    if (from.space != to.space) linear = apply(between(from.space, to.space), linear);

    // Coming down to a dimmer peak needs the highlights brought in; going
    // between two high dynamic range profiles does not.
    if (from.peak_nits > to.peak_nits and !(from.isHdr() and to.isHdr())) {
        const headroom = @as(f64, from.peak_nits) / @as(f64, to.peak_nits);
        for (0..3) |i| linear[i] = toneMapReinhard(linear[i], headroom);
    }

    var out: [3]f64 = undefined;
    for (0..3) |i| out[i] = std.math.clamp(fromLinear(to.transfer, std.math.clamp(linear[i] / to_scale, 0, 1)), 0, 1);
    return out;
}

/// Converts a whole RGBA8 frame in place of a caller's own loop: the same
/// transforms as `convert`, applied per pixel, with alpha carried untouched
/// because alpha is coverage and not light. A peak above zero tone maps the
/// highlights on the way down.
pub fn convertFrame(
    out: []u8,
    in: []const u8,
    from_space: Space,
    from_transfer: Transfer,
    to_space: Space,
    to_transfer: Transfer,
    tone_map_peak: f64,
) void {
    std.debug.assert(out.len == in.len);
    const matrix = between(from_space, to_space);
    const same_space = from_space == to_space;
    var at: usize = 0;
    while (at + 4 <= in.len) : (at += 4) {
        var linear: [3]f64 = undefined;
        for (0..3) |i| linear[i] = toLinear(from_transfer, @as(f64, @floatFromInt(in[at + i])) / 255.0);
        if (!same_space) linear = apply(matrix, linear);
        if (tone_map_peak > 0) {
            for (0..3) |i| linear[i] = toneMapReinhard(linear[i], tone_map_peak);
        }
        for (0..3) |i| {
            const held = std.math.clamp(fromLinear(to_transfer, std.math.clamp(linear[i], 0, 1)), 0, 1);
            out[at + i] = @intFromFloat(@round(held * 255.0));
        }
        out[at + 3] = in[at + 3];
    }
}

/// How a subsampled chroma sample sits against the luma it belongs to. The
/// standards disagree: BT.601 sites chroma on the left luma column, BT.709 and
/// BT.2020 site it between the two, and reading one as the other shifts colour
/// by half a sample at every edge.
pub const Siting = enum(u32) {
    /// Chroma sits on the first luma sample of its pair.
    left = 0,
    /// Chroma sits halfway between the two luma samples.
    centre = 1,
};

/// How much a plane is subsampled against the luma plane.
pub const Sampling = enum(u32) {
    /// Every luma sample has its own chroma.
    full = 0,
    /// Half the columns, every row.
    half_width = 1,
    /// Half the columns and half the rows.
    half_both = 2,

    pub fn widthOf(self: Sampling, width: u32) u32 {
        return switch (self) {
            .full => width,
            .half_width, .half_both => (width + 1) / 2,
        };
    }

    pub fn heightOf(self: Sampling, height: u32) u32 {
        return switch (self) {
            .full, .half_width => height,
            .half_both => (height + 1) / 2,
        };
    }
};

/// Reads one chroma plane back at full resolution, interpolating between the
/// samples it has at the siting the standard states. The plane is one byte a
/// sample; `out` holds width * height of them.
pub fn upsampleChroma(out: []u8, plane: []const u8, width: u32, height: u32, sampling: Sampling, siting: Siting) void {
    const plane_width = sampling.widthOf(width);
    const plane_height = sampling.heightOf(height);
    std.debug.assert(out.len >= @as(usize, width) * height);
    std.debug.assert(plane.len >= @as(usize, plane_width) * plane_height);
    if (plane_width == 0 or plane_height == 0) return;

    // A left-sited sample names its own luma column, so the first of each pair
    // reads straight through; a centre-sited one sits half a sample later, so
    // every full-resolution sample is a weighted read of the two around it.
    const shift: f32 = if (siting == .centre) 0.25 else 0.0;
    for (0..height) |y| {
        const source_y: f32 = if (plane_height == height)
            @floatFromInt(y)
        else
            (@as(f32, @floatFromInt(y)) - 0.5 + 0.5) * 0.5;
        for (0..width) |x| {
            const source_x: f32 = if (plane_width == width)
                @floatFromInt(x)
            else
                @as(f32, @floatFromInt(x)) * 0.5 - shift;
            out[y * width + x] = sampleBilinear(plane, plane_width, plane_height, source_x, source_y);
        }
    }
}

/// Writes one chroma plane at its subsampled size by averaging the samples
/// each one covers, which is the inverse of reading it back.
pub fn downsampleChroma(out: []u8, full: []const u8, width: u32, height: u32, sampling: Sampling) void {
    const plane_width = sampling.widthOf(width);
    const plane_height = sampling.heightOf(height);
    std.debug.assert(out.len >= @as(usize, plane_width) * plane_height);
    const step_x: usize = if (plane_width == width) 1 else 2;
    const step_y: usize = if (plane_height == height) 1 else 2;
    for (0..plane_height) |y| {
        for (0..plane_width) |x| {
            var total: u32 = 0;
            var counted: u32 = 0;
            for (0..step_y) |dy| {
                const sy = y * step_y + dy;
                if (sy >= height) continue;
                for (0..step_x) |dx| {
                    const sx = x * step_x + dx;
                    if (sx >= width) continue;
                    total += full[sy * width + sx];
                    counted += 1;
                }
            }
            out[y * plane_width + x] = @intCast((total + counted / 2) / @max(counted, 1));
        }
    }
}

fn sampleBilinear(plane: []const u8, width: u32, height: u32, x: f32, y: f32) u8 {
    const clamped_x = std.math.clamp(x, 0, @as(f32, @floatFromInt(width - 1)));
    const clamped_y = std.math.clamp(y, 0, @as(f32, @floatFromInt(height - 1)));
    const x0: usize = @intFromFloat(@floor(clamped_x));
    const y0: usize = @intFromFloat(@floor(clamped_y));
    const x1 = @min(x0 + 1, width - 1);
    const y1 = @min(y0 + 1, height - 1);
    const fx = clamped_x - @floor(clamped_x);
    const fy = clamped_y - @floor(clamped_y);
    const top = std.math.lerp(@as(f32, @floatFromInt(plane[y0 * width + x0])), @as(f32, @floatFromInt(plane[y0 * width + x1])), fx);
    const bottom = std.math.lerp(@as(f32, @floatFromInt(plane[y1 * width + x0])), @as(f32, @floatFromInt(plane[y1 * width + x1])), fx);
    return @intFromFloat(@round(std.math.clamp(std.math.lerp(top, bottom, fy), 0, 255)));
}

/// How a frame is stored against how it is meant to be seen, in the eight
/// arrangements a camera records. The numbers are the EXIF ones, so a host
/// passing what it read from a file needs no table of its own.
pub const Orientation = enum(u32) {
    up = 1,
    up_mirrored = 2,
    down = 3,
    down_mirrored = 4,
    left_mirrored = 5,
    right = 6,
    right_mirrored = 7,
    left = 8,

    pub fn fromInt(value: u32) ?Orientation {
        return switch (value) {
            1...8 => @enumFromInt(value),
            else => null,
        };
    }

    /// Whether applying this orientation swaps the frame's width and height.
    pub fn swapsAxes(self: Orientation) bool {
        return switch (self) {
            .left_mirrored, .right, .right_mirrored, .left => true,
            else => false,
        };
    }
};

/// Draws a frame the way it is meant to be seen. `out` holds the same pixels
/// at the oriented size, which swaps width and height for the quarter turns.
pub fn applyOrientation(out: []u8, in: []const u8, width: u32, height: u32, orientation: Orientation) void {
    const out_width = if (orientation.swapsAxes()) height else width;
    const out_height = if (orientation.swapsAxes()) width else height;
    std.debug.assert(out.len >= @as(usize, out_width) * out_height * 4);
    std.debug.assert(in.len >= @as(usize, width) * height * 4);

    for (0..out_height) |y| {
        for (0..out_width) |x| {
            // Where this output pixel reads from, by the arrangement's own
            // definition rather than by a rotation composed at run time.
            const read: [2]usize = switch (orientation) {
                .up => .{ x, y },
                .up_mirrored => .{ out_width - 1 - x, y },
                .down => .{ out_width - 1 - x, out_height - 1 - y },
                .down_mirrored => .{ x, out_height - 1 - y },
                .left_mirrored => .{ y, x },
                .right => .{ y, out_width - 1 - x },
                .right_mirrored => .{ out_height - 1 - y, out_width - 1 - x },
                .left => .{ out_height - 1 - y, x },
            };
            const from = (read[1] * width + read[0]) * 4;
            const to = (y * out_width + x) * 4;
            @memcpy(out[to..][0..4], in[from..][0..4]);
        }
    }
}

const t = std.testing;

fn near(want: f64, got: f64, tolerance: f64) !void {
    try t.expectApproxEqAbs(want, got, tolerance);
}

test "each transfer function decodes to the light its standard states" {
    // sRGB's midpoint is not half the light, which is the whole reason the
    // curve exists.
    try near(0.2140, toLinear(.srgb, 0.5), 0.0005);
    try near(0.5, fromLinear(.srgb, 0.2140), 0.0005);
    try near(0.0, toLinear(.srgb, 0.0), 1e-9);
    try near(1.0, toLinear(.srgb, 1.0), 1e-9);

    // BT.709 is a different curve from sRGB, and reading one as the other is
    // a visible error rather than a rounding one.
    try t.expect(@abs(toLinear(.bt709, 0.5) - toLinear(.srgb, 0.5)) > 0.01);

    // The perceptual quantiser is absolute: full signal is its peak, and the
    // reference white of 100 cd/m2 sits near 0.51.
    try near(1.0, toLinear(.pq, 1.0), 1e-6);
    try near(0.01, toLinear(.pq, 0.5081), 0.0005);
    try near(0.5081, fromLinear(.pq, 0.01), 0.0005);

    // Hybrid log gamma's lower half is a square root and its upper half a log.
    try near(1.0 / 12.0, hlgToLinear(0.5), 1e-9);
    try near(0.5, hlgFromLinear(1.0 / 12.0), 1e-9);
}

test "every transfer round trips through its own inverse" {
    for ([_]Transfer{ .linear, .srgb, .bt709, .pq, .hlg }) |transfer| {
        var step: f64 = 0;
        while (step <= 1.0) : (step += 0.05) {
            const held = fromLinear(transfer, toLinear(transfer, step));
            try near(step, held, 0.0005);
        }
    }
}

test "the primaries matrix carries white to white and red where it belongs" {
    for ([_]Space{ .srgb, .display_p3, .rec2020 }) |space| {
        const white = apply(toXyz(space), .{ 1, 1, 1 });
        // D65 in XYZ with Y at one.
        try near(0.9505, white[0], 0.001);
        try near(1.0, white[1], 0.001);
        try near(1.0890, white[2], 0.001);
    }

    // Rec.2020's red is outside sRGB, so converting it lands on the edge
    // rather than inside the gamut.
    const wide_red = convert(.{ 1, 0, 0 }, .rec2020, .linear, .srgb, .linear);
    try near(1.0, wide_red[0], 0.0001);
    try t.expectEqual(@as(f64, 0), wide_red[1]);
}

test "a colour inside both gamuts survives the round trip" {
    const grey: [3]f64 = .{ 0.5, 0.5, 0.5 };
    const out = convert(convert(grey, .srgb, .srgb, .display_p3, .srgb), .display_p3, .srgb, .srgb, .srgb);
    for (grey, out) |want, got| try near(want, got, 0.001);

    // White is white in every one of these spaces, by construction.
    const white = convert(.{ 1, 1, 1 }, .srgb, .srgb, .rec2020, .srgb);
    for (white) |channel| try near(1.0, channel, 0.001);
}

test "a tone map brings a highlight back inside range without flattening mid grey" {
    const mapped = toneMapReinhard(4.0, 4.0);
    try t.expect(mapped <= 1.0001 and mapped > 0.9);
    const mid = toneMapReinhard(0.18, 4.0);
    try t.expect(mid > 0.15 and mid < 0.18);
    try t.expectEqual(@as(f64, 0), toneMapReinhard(0, 4));
}

test "studio range maps to full range at both ends" {
    try t.expectEqual(@as(u8, 0), limitedToFull8(16));
    try t.expectEqual(@as(u8, 255), limitedToFull8(235));
    try t.expectEqual(@as(u8, 0), limitedToFull8(0));
    try t.expectEqual(@as(u8, 255), limitedToFull8(255));
    try t.expectEqual(@as(u8, 16), fullToLimited8(0));
    try t.expectEqual(@as(u8, 235), fullToLimited8(255));
    // Back and forth returns where it started, give or take the rounding
    // eight bits forces.
    for ([_]u8{ 0, 32, 128, 200, 255 }) |value| {
        const held = limitedToFull8(fullToLimited8(value));
        try t.expect(@abs(@as(i32, held) - @as(i32, value)) <= 1);
    }
}

test "an unknown space or transfer resolves to none rather than to a default" {
    try t.expect(Space.fromInt(9) == null);
    try t.expect(Transfer.fromInt(9) == null);
    try t.expectEqual(Space.rec2020, Space.fromInt(2).?);
    try t.expectEqual(Transfer.hlg, Transfer.fromInt(4).?);
}

test "a frame converts pixel by pixel and keeps its alpha" {
    const gpa = t.allocator;
    const frame = try gpa.alloc(u8, 4 * 4);
    defer gpa.free(frame);
    const out = try gpa.alloc(u8, frame.len);
    defer gpa.free(out);

    // A luminance ramp with four different alphas.
    for (0..4) |i| {
        const value: u8 = @intCast(i * 60);
        @memcpy(frame[i * 4 ..][0..4], &[_]u8{ value, value, value, @intCast(i * 20) });
    }

    convertFrame(out, frame, .srgb, .srgb, .rec2020, .srgb, 0);
    for (0..4) |i| {
        try t.expectEqual(frame[i * 4 + 3], out[i * 4 + 3]);
    }
    // Grey stays grey across a change of primaries, because every one of these
    // spaces is the same white.
    try t.expectApproxEqAbs(@as(f32, @floatFromInt(out[4])), @as(f32, @floatFromInt(out[6])), 2);

    // Black and white are fixed points of any of these conversions.
    try t.expectEqual(@as(u8, 0), out[0]);
    convertFrame(out[0..4], &[_]u8{ 255, 255, 255, 255 }, .srgb, .srgb, .display_p3, .srgb, 0);
    try t.expect(out[0] > 250 and out[1] > 250 and out[2] > 250);
}

test "a tone map brings a bright frame back inside range" {
    const gpa = t.allocator;
    const bright = [_]u8{ 255, 200, 150, 255 };
    const out = try gpa.alloc(u8, bright.len);
    defer gpa.free(out);

    // Read as the perceptual quantiser, full signal is its peak, and mapping
    // it to a display without a tone map clips.
    convertFrame(out, &bright, .rec2020, .pq, .srgb, .srgb, 0);
    try t.expectEqual(@as(u8, 255), out[0]);

    // With a peak the highlight comes down instead.
    const mapped = try gpa.alloc(u8, bright.len);
    defer gpa.free(mapped);
    convertFrame(mapped, &bright, .rec2020, .pq, .srgb, .srgb, 1.0);
    try t.expect(mapped[0] <= out[0]);
    try t.expectEqual(bright[3], mapped[3]);
}

test "the working space is written down, and white stays white through it" {
    try t.expectEqual(Space.rec2020, working.space);
    try t.expectEqual(Transfer.linear, working.transfer);
    try t.expectApproxEqAbs(@as(f32, 203), working.reference_white_nits, 0.001);
    try t.expect(working.isHdr());
    try t.expect(!srgb_display.isHdr());

    // Display white into display white comes back as white.
    const white = convertProfiles(.{ 1, 1, 1 }, srgb_display, srgb_display);
    for (white) |channel| try near(1.0, channel, 0.001);

    // And a mid grey survives a trip to another display space and back.
    const grey: [3]f64 = .{ 0.5, 0.5, 0.5 };
    const out = convertProfiles(convertProfiles(grey, srgb_display, p3_display), p3_display, srgb_display);
    for (grey, out) |want, got| try near(want, got, 0.002);
}

test "a high dynamic range signal keeps its headroom moving to another one" {
    // Reference white in the perceptual quantiser is 203 nits, which lands at
    // the signal level BT.2408 states.
    const white_pq = convertProfiles(.{ 1, 1, 1 }, srgb_display, pq_1000);
    try t.expect(white_pq[0] > 0.55 and white_pq[0] < 0.62);

    // Between two high dynamic range profiles, a highlight is not tone mapped
    // away: the signal stays bright rather than being pulled to display white.
    const highlight = convertProfiles(.{ 0.8, 0.8, 0.8 }, pq_1000, hlg_1000);
    try t.expect(highlight[0] > 0.6);

    // Coming down to a display, the same highlight is brought inside range.
    const mapped = convertProfiles(.{ 0.8, 0.8, 0.8 }, pq_1000, srgb_display);
    for (mapped) |channel| try t.expect(channel <= 1.0);
}

test "coming back from a brighter peak costs the tone map, and keeps the order" {
    // A trip up to a brighter peak and back is not an identity: the way down
    // tone maps, which is the point of it. What must hold is that nothing
    // overtakes anything else and nothing leaves the range.
    const held: [3]f64 = .{ 0.25, 0.5, 0.75 };
    const up = convertProfiles(held, srgb_display, pq_1000);
    const down = convertProfiles(up, pq_1000, srgb_display);
    try t.expect(down[0] < down[1] and down[1] < down[2]);
    for (down) |channel| try t.expect(channel >= 0 and channel <= 1);

    // Between two profiles at the same peak the trip is an identity, because
    // nothing has to be brought in.
    const flat = convertProfiles(convertProfiles(held, srgb_display, p3_display), p3_display, srgb_display);
    for (held, flat) |want, got| try near(want, got, 0.002);
}

test "a subsampled chroma plane reads back at the siting its standard states" {
    const width: u32 = 8;
    const height: u32 = 4;
    // A horizontal ramp, which is where a half-sample shift shows.
    var full: [32]u8 = undefined;
    for (0..height) |y| {
        for (0..width) |x| full[y * width + x] = @intCast(x * 32);
    }

    var half: [8]u8 = undefined;
    downsampleChroma(&half, &full, width, height, .half_both);
    // Each written sample is the average of the four it covers.
    try t.expectEqual(@as(u8, 16), half[0]);
    try t.expectEqual(@as(u8, 208), half[3]);

    var centre: [32]u8 = undefined;
    var left: [32]u8 = undefined;
    upsampleChroma(&centre, &half, width, height, .half_both, .centre);
    upsampleChroma(&left, &half, width, height, .half_both, .left);
    // The two sitings do not agree, which is the whole reason the field
    // exists; and the centred read stays closer to the ramp it came from.
    var centre_error: u32 = 0;
    var left_error: u32 = 0;
    var differ = false;
    for (0..width * height) |at| {
        centre_error += @abs(@as(i32, centre[at]) - @as(i32, full[at]));
        left_error += @abs(@as(i32, left[at]) - @as(i32, full[at]));
        if (centre[at] != left[at]) differ = true;
    }
    try t.expect(differ);
    try t.expect(centre_error < left_error);
}

test "a frame drawn the way it is meant to be seen lands quadrant by quadrant" {
    const width: u32 = 4;
    const height: u32 = 2;
    var in: [width * height * 4]u8 = @splat(0);
    // A marker in the top-left pixel and another in the bottom-right, so the
    // arrangement is read from where they end up rather than from an average.
    @memcpy(in[0..4], &[_]u8{ 10, 20, 30, 255 });
    @memcpy(in[(width * height - 1) * 4 ..][0..4], &[_]u8{ 40, 50, 60, 255 });

    var upright: [width * height * 4]u8 = @splat(0);
    applyOrientation(&upright, &in, width, height, .up);
    try t.expectEqualSlices(u8, &in, &upright);

    var mirrored: [width * height * 4]u8 = @splat(0);
    applyOrientation(&mirrored, &in, width, height, .up_mirrored);
    try t.expectEqual(@as(u8, 10), mirrored[(width - 1) * 4]);

    // A quarter turn swaps the axes, so the marker lands in the other corner
    // of a frame that is now taller than it is wide.
    var turned: [width * height * 4]u8 = @splat(0);
    applyOrientation(&turned, &in, width, height, .right);
    try t.expectEqual(@as(u8, 10), turned[(height - 1) * 4]);
    try t.expect(Orientation.right.swapsAxes());
    try t.expect(!Orientation.down.swapsAxes());
    try t.expectEqual(Orientation.left, Orientation.fromInt(8).?);
    try t.expect(Orientation.fromInt(9) == null);
}

test "the academy's own spaces carry their published primaries and white" {
    // AP0 to XYZ, as the Academy publishes it. A matrix built from the
    // primaries must land on the published numbers, or the primaries are wrong.
    const ap0 = toXyz(.aces2065_1);
    try near(0.9525523959, ap0[0], 1e-6);
    try near(0.0000000000, ap0[1], 1e-6);
    try near(0.0000936786, ap0[2], 1e-6);
    try near(0.3439664498, ap0[3], 1e-6);
    try near(0.7281660966, ap0[4], 1e-6);
    try near(-0.0721325464, ap0[5], 1e-6);
    try near(0.0000000000, ap0[6], 1e-6);
    try near(0.0000000000, ap0[7], 1e-6);
    try near(1.0088251844, ap0[8], 1e-6);

    // AP1 to XYZ, the working space's own matrix.
    const ap1 = toXyz(.acescg);
    try near(0.6624541811, ap1[0], 1e-6);
    try near(0.1340042065, ap1[1], 1e-6);
    try near(0.1561876870, ap1[2], 1e-6);
    try near(0.2722287168, ap1[3], 1e-6);
    try near(0.6740817658, ap1[4], 1e-6);
    try near(0.0536895174, ap1[5], 1e-6);
}

test "a white is adapted between the display spaces and the academy's" {
    // The two are defined against different whites, so a conversion that did
    // not adapt would move the white point: a sRGB white must land on an ACES
    // white, which is what the adaptation is for.
    const white: [3]f64 = .{ 1, 1, 1 };
    const into_aces = apply(between(.srgb, .acescg), white);
    try near(1.0, into_aces[0], 0.002);
    try near(1.0, into_aces[1], 0.002);
    try near(1.0, into_aces[2], 0.002);

    // And back again, which is the round trip a grade takes.
    const back = apply(between(.acescg, .srgb), into_aces);
    try near(1.0, back[0], 1e-9);
    try near(1.0, back[1], 1e-9);
    try near(1.0, back[2], 1e-9);

    // Without adaptation the same white would land off by more than a
    // thousandth, which is what this proves is being corrected.
    const unadapted = apply(multiply(fromXyz(.acescg), toXyz(.srgb)), white);
    try t.expect(@abs(unadapted[0] - unadapted[2]) > 0.01);
}

test "the academy's log encoding has a toe below its break and a log above it" {
    // The break point and its encoded value are the Academy's own numbers.
    try near(acescct_break_encoded, fromLinear(.acescct, acescct_break), 1e-9);
    try near(acescct_break, toLinear(.acescct, acescct_break_encoded), 1e-9);

    // Mid grey sits where the curve puts it, and a round trip returns.
    const grey = 0.18;
    const encoded = fromLinear(.acescct, grey);
    try near(0.4135884, encoded, 1e-6);
    try near(grey, toLinear(.acescct, encoded), 1e-9);

    // Below the break the curve is a straight line, so two steps of equal
    // size in light are equal steps in signal.
    const low = fromLinear(.acescct, 0.001);
    const lower = fromLinear(.acescct, 0.002);
    try near(acescct_toe_slope * 0.001, lower - low, 1e-9);
}
