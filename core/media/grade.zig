//! The grading metadata a colourist hands between tools, read and written
//! rather than flattened into pixels. The correction follows the published
//! decision list: each channel scaled, shifted and raised in that order, then
//! saturation against the luminance weights the list states.

const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed };

/// One correction. The identity is slope one, offset nothing, power one and
/// saturation one, which leaves a picture exactly as it was.
pub const Correction = struct {
    slope: [3]f64 = .{ 1, 1, 1 },
    offset: [3]f64 = .{ 0, 0, 0 },
    power: [3]f64 = .{ 1, 1, 1 },
    saturation: f64 = 1,
    /// What the list called this correction, where it named one.
    id: []const u8 = "",

    /// The luminance weights the list states, which is what saturation turns
    /// a colour toward.
    const luma = [3]f64{ 0.2126, 0.7152, 0.0722 };

    /// One colour through the correction. Values below zero stay as they are
    /// through the power step, which is what the list says to do rather than
    /// taking a root of a negative number.
    pub fn apply(self: Correction, rgb: [3]f64) [3]f64 {
        var held: [3]f64 = undefined;
        for (0..3) |at| {
            const scaled = rgb[at] * self.slope[at] + self.offset[at];
            held[at] = if (scaled <= 0) scaled else std.math.pow(f64, scaled, self.power[at]);
        }
        if (self.saturation == 1) return held;
        const grey = held[0] * luma[0] + held[1] * luma[1] + held[2] * luma[2];
        for (0..3) |at| held[at] = grey + self.saturation * (held[at] - grey);
        return held;
    }

    /// Whether this correction would leave a picture untouched, which is what
    /// a reader reports rather than writing a pass that does nothing.
    pub fn identity(self: Correction) bool {
        for (0..3) |at| {
            if (self.slope[at] != 1 or self.offset[at] != 0 or self.power[at] != 1) return false;
        }
        return self.saturation == 1;
    }
};

/// Reads a colour decision list, which is the exchange form a colourist
/// hands over. Only the elements the correction is made of are read; anything
/// else the document carries is named rather than silently dropped.
pub fn readCdl(arena: std.mem.Allocator, document: []const u8, unsupported: *std.ArrayListUnmanaged([]const u8)) Error!Correction {
    var held: Correction = .{};
    var seen_any = false;
    if (findBetween(document, "<Slope>", "</Slope>")) |text| {
        held.slope = try threeNumbers(text);
        seen_any = true;
    }
    if (findBetween(document, "<Offset>", "</Offset>")) |text| {
        held.offset = try threeNumbers(text);
        seen_any = true;
    }
    if (findBetween(document, "<Power>", "</Power>")) |text| {
        held.power = try threeNumbers(text);
        seen_any = true;
    }
    if (findBetween(document, "<Saturation>", "</Saturation>")) |text| {
        held.saturation = std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \t\r\n")) catch return error.Malformed;
        seen_any = true;
    }
    if (findAttribute(document, "ColorCorrection", "id")) |named| held.id = try arena.dupe(u8, named);
    // What the document carries that the engine does not: named, so a host
    // knows what it would lose rather than finding out later.
    for ([_][]const u8{ "<LookupTable", "<SOPNode><Description", "<CCCId", "<InputDescription" }) |maybe| {
        if (std.mem.indexOf(u8, document, maybe) != null) {
            try unsupported.append(arena, try arena.dupe(u8, maybe[1..]));
        }
    }
    if (!seen_any) return error.Malformed;
    return held;
}

/// Writes a correction back out in the same exchange form, so a grade made
/// here leaves for another tool rather than staying inside this one.
pub fn writeCdl(arena: std.mem.Allocator, held: Correction) Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    out.writer.print(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<ColorDecisionList xmlns="urn:ASC:CDL:v1.2">
        \\  <ColorDecision>
        \\    <ColorCorrection id="{s}">
        \\      <SOPNode>
        \\        <Slope>{d:.6} {d:.6} {d:.6}</Slope>
        \\        <Offset>{d:.6} {d:.6} {d:.6}</Offset>
        \\        <Power>{d:.6} {d:.6} {d:.6}</Power>
        \\      </SOPNode>
        \\      <SatNode>
        \\        <Saturation>{d:.6}</Saturation>
        \\      </SatNode>
        \\    </ColorCorrection>
        \\  </ColorDecision>
        \\</ColorDecisionList>
        \\
    , .{
        if (held.id.len > 0) held.id else "goss",
        held.slope[0],
        held.slope[1],
        held.slope[2],
        held.offset[0],
        held.offset[1],
        held.offset[2],
        held.power[0],
        held.power[1],
        held.power[2],
        held.saturation,
    }) catch return error.OutOfMemory;
    return arena.dupe(u8, out.writer.buffered()) catch error.OutOfMemory;
}

/// How wide a value runs at a stage of a look file: the integer depths the
/// format names, or a real. Every op is read down to the unit range, so a
/// list mixing depths speaks one scale from end to end.
fn depthScale(text: []const u8) ?f64 {
    if (std.mem.eql(u8, text, "8i")) return 255;
    if (std.mem.eql(u8, text, "10i")) return 1023;
    if (std.mem.eql(u8, text, "12i")) return 4095;
    if (std.mem.eql(u8, text, "16i")) return 65535;
    if (std.mem.eql(u8, text, "16f") or std.mem.eql(u8, text, "32f")) return 1;
    return null;
}

/// A table out of a look file: one axis, or the cube. Values are kept in the
/// unit range whatever depth the file wrote them at.
pub const Lut = struct {
    size: u32,
    dimensions: u8,
    values: []const f32,
    /// Whether the cube is read by tetrahedra, as the file may ask, rather
    /// than by the eight corners of a cell.
    tetrahedral: bool = false,
    /// A half-domain table is indexed by the bits of the input as a half,
    /// one entry for every half there is, so it covers the whole real line.
    half_domain: bool = false,

    pub const half_domain_size: u32 = 65536;

    /// One colour through a one-dimensional table, read between its samples.
    /// A table with one column serves every channel.
    pub fn apply1d(self: Lut, rgb: [3]f64) [3]f64 {
        if (self.dimensions != 1 or self.size < 2) return rgb;
        const columns: usize = self.values.len / self.size;
        var held: [3]f64 = undefined;
        for (0..3) |at| {
            const column = if (columns >= 3) at else 0;
            if (self.half_domain) {
                const as_half: f16 = @floatCast(std.math.clamp(rgb[at], -65504.0, 65504.0));
                const index: usize = @as(u16, @bitCast(as_half));
                held[at] = self.values[@min(index, self.size - 1) * columns + column];
                continue;
            }
            const along = std.math.clamp(rgb[at], 0, 1) * @as(f64, @floatFromInt(self.size - 1));
            const low: usize = @intFromFloat(@floor(along));
            const high = @min(low + 1, self.size - 1);
            const part = along - @floor(along);
            const a = self.values[low * columns + column];
            const b = self.values[high * columns + column];
            held[at] = a + (b - a) * part;
        }
        return held;
    }

    /// One colour through the cube, red the slowest index as the file lays
    /// it out, by the eight corners of its cell or by the tetrahedron the
    /// colour falls in.
    pub fn apply3d(self: Lut, rgb: [3]f64) [3]f64 {
        if (self.dimensions != 3 or self.size < 2) return rgb;
        const n = self.size;
        const last: f64 = @floatFromInt(n - 1);
        var low: [3]usize = undefined;
        var part: [3]f64 = undefined;
        for (0..3) |at| {
            const along = std.math.clamp(rgb[at], 0, 1) * last;
            const floor = @floor(along);
            low[at] = @min(@as(usize, @intFromFloat(floor)), n - 2);
            part[at] = along - @as(f64, @floatFromInt(low[at]));
        }
        const corner = struct {
            fn at(lut: Lut, r: usize, g: usize, b: usize) [3]f64 {
                const size: usize = lut.size;
                const index = ((r * size + g) * size + b) * 3;
                return .{ lut.values[index], lut.values[index + 1], lut.values[index + 2] };
            }
        };
        const c000 = corner.at(self, low[0], low[1], low[2]);
        const c111 = corner.at(self, low[0] + 1, low[1] + 1, low[2] + 1);
        if (self.tetrahedral) {
            // The six tetrahedra of a cell, chosen by the order of the three
            // fractions, each a weighted sum of four corners.
            const r = part[0];
            const g = part[1];
            const b = part[2];
            var out: [3]f64 = undefined;
            for (0..3) |ch| {
                if (r >= g and g >= b) {
                    out[ch] = (1 - r) * c000[ch] + (r - g) * corner.at(self, low[0] + 1, low[1], low[2])[ch] + (g - b) * corner.at(self, low[0] + 1, low[1] + 1, low[2])[ch] + b * c111[ch];
                } else if (r >= b and b >= g) {
                    out[ch] = (1 - r) * c000[ch] + (r - b) * corner.at(self, low[0] + 1, low[1], low[2])[ch] + (b - g) * corner.at(self, low[0] + 1, low[1], low[2] + 1)[ch] + g * c111[ch];
                } else if (b >= r and r >= g) {
                    out[ch] = (1 - b) * c000[ch] + (b - r) * corner.at(self, low[0], low[1], low[2] + 1)[ch] + (r - g) * corner.at(self, low[0] + 1, low[1], low[2] + 1)[ch] + g * c111[ch];
                } else if (g >= r and r >= b) {
                    out[ch] = (1 - g) * c000[ch] + (g - r) * corner.at(self, low[0], low[1] + 1, low[2])[ch] + (r - b) * corner.at(self, low[0] + 1, low[1] + 1, low[2])[ch] + b * c111[ch];
                } else if (g >= b and b >= r) {
                    out[ch] = (1 - g) * c000[ch] + (g - b) * corner.at(self, low[0], low[1] + 1, low[2])[ch] + (b - r) * corner.at(self, low[0], low[1] + 1, low[2] + 1)[ch] + r * c111[ch];
                } else {
                    out[ch] = (1 - b) * c000[ch] + (b - g) * corner.at(self, low[0], low[1], low[2] + 1)[ch] + (g - r) * corner.at(self, low[0], low[1] + 1, low[2] + 1)[ch] + r * c111[ch];
                }
            }
            return out;
        }
        var out: [3]f64 = .{ 0, 0, 0 };
        for (0..8) |bit| {
            const dr: usize = bit & 1;
            const dg: usize = (bit >> 1) & 1;
            const db: usize = (bit >> 2) & 1;
            const weight = (if (dr == 1) part[0] else 1 - part[0]) * (if (dg == 1) part[1] else 1 - part[1]) * (if (db == 1) part[2] else 1 - part[2]);
            if (weight == 0) continue;
            const c = corner.at(self, low[0] + dr, low[1] + dg, low[2] + db);
            for (0..3) |ch| out[ch] += weight * c[ch];
        }
        return out;
    }
};

/// A matrix with its offset column, read down to the unit range.
pub const Matrix = struct {
    m: [3][4]f64,

    pub fn apply(self: Matrix, rgb: [3]f64) [3]f64 {
        var out: [3]f64 = undefined;
        for (0..3) |row| out[row] = self.m[row][0] * rgb[0] + self.m[row][1] * rgb[1] + self.m[row][2] * rgb[2] + self.m[row][3];
        return out;
    }
};

/// A range op: a scale from one span to another, clamped unless the file
/// says not to; with only an output bound stated it is a clamp alone.
pub const Range = struct {
    min_in: ?f64 = null,
    max_in: ?f64 = null,
    min_out: ?f64 = null,
    max_out: ?f64 = null,
    clamp: bool = true,

    pub fn apply(self: Range, rgb: [3]f64) [3]f64 {
        var out = rgb;
        for (0..3) |at| {
            var value = rgb[at];
            if (self.min_in != null and self.max_in != null and self.min_out != null and self.max_out != null) {
                const span_in = self.max_in.? - self.min_in.?;
                if (span_in != 0) value = (value - self.min_in.?) * (self.max_out.? - self.min_out.?) / span_in + self.min_out.?;
            }
            if (self.clamp) {
                if (self.min_out) |low| value = @max(value, low);
                if (self.max_out) |high| value = @min(value, high);
            }
            out[at] = value;
        }
        return out;
    }
};

/// A log op in the styles the format names, with the camera curve's
/// parameters where it states them; a linear segment below the break where
/// one is given.
pub const Log = struct {
    pub const Style = enum { log10, log2, anti_log10, anti_log2, lin_to_log, log_to_lin };
    style: Style,
    base: f64 = 2,
    log_side_slope: [3]f64 = .{ 1, 1, 1 },
    log_side_offset: [3]f64 = .{ 0, 0, 0 },
    lin_side_slope: [3]f64 = .{ 1, 1, 1 },
    lin_side_offset: [3]f64 = .{ 0, 0, 0 },
    lin_side_break: ?[3]f64 = null,
    linear_slope: ?[3]f64 = null,

    const tiny = 1e-10;

    fn logBase(self: Log, value: f64) f64 {
        return @log(@max(value, tiny)) / @log(self.base);
    }

    fn linToLog(self: Log, at: usize, x: f64) f64 {
        if (self.lin_side_break) |breaks| {
            const brk = breaks[at];
            if (x < brk) {
                const slope = self.linearSlope(at);
                const at_break = self.log_side_slope[at] * self.logBase(self.lin_side_slope[at] * brk + self.lin_side_offset[at]) + self.log_side_offset[at];
                return slope * (x - brk) + at_break;
            }
        }
        return self.log_side_slope[at] * self.logBase(self.lin_side_slope[at] * x + self.lin_side_offset[at]) + self.log_side_offset[at];
    }

    fn logToLin(self: Log, at: usize, y: f64) f64 {
        if (self.lin_side_break) |breaks| {
            const brk = breaks[at];
            const at_break = self.log_side_slope[at] * self.logBase(self.lin_side_slope[at] * brk + self.lin_side_offset[at]) + self.log_side_offset[at];
            if (y < at_break) return (y - at_break) / self.linearSlope(at) + brk;
        }
        return (std.math.pow(f64, self.base, (y - self.log_side_offset[at]) / self.log_side_slope[at]) - self.lin_side_offset[at]) / self.lin_side_slope[at];
    }

    /// The slope of the linear segment: the file's, or the curve's own at the break.
    fn linearSlope(self: Log, at: usize) f64 {
        if (self.linear_slope) |slopes| return slopes[at];
        const brk = self.lin_side_break.?[at];
        return self.log_side_slope[at] * self.lin_side_slope[at] / ((self.lin_side_slope[at] * brk + self.lin_side_offset[at]) * @log(self.base));
    }

    pub fn apply(self: Log, rgb: [3]f64) [3]f64 {
        var out: [3]f64 = undefined;
        for (0..3) |at| {
            out[at] = switch (self.style) {
                .log10 => @log10(@max(rgb[at], tiny)),
                .log2 => @log2(@max(rgb[at], tiny)),
                .anti_log10 => std.math.pow(f64, 10, rgb[at]),
                .anti_log2 => std.math.pow(f64, 2, rgb[at]),
                .lin_to_log => self.linToLog(at, rgb[at]),
                .log_to_lin => self.logToLin(at, rgb[at]),
            };
        }
        return out;
    }
};

/// An exponent op in the styles the format names: the plain power with its
/// treatment of the negatives, and the monitor curve with its linear toe.
pub const Exponent = struct {
    pub const Style = enum { basic_fwd, basic_rev, basic_mirror_fwd, basic_mirror_rev, basic_pass_thru_fwd, basic_pass_thru_rev, mon_curve_fwd, mon_curve_rev, mon_curve_mirror_fwd, mon_curve_mirror_rev };
    style: Style,
    exponent: [3]f64 = .{ 1, 1, 1 },
    offset: [3]f64 = .{ 0, 0, 0 },

    fn monCurveFwd(e: f64, o: f64, x: f64) f64 {
        if (o <= 0 or e <= 1) return if (x <= 0) 0 else std.math.pow(f64, x, e);
        const x_break = o / (e - 1);
        const s = ((e - 1) / o) * std.math.pow(f64, (e * o) / ((e - 1) * (1 + o)), e);
        return if (x >= x_break) std.math.pow(f64, (x + o) / (1 + o), e) else x * s;
    }

    fn monCurveRev(e: f64, o: f64, y: f64) f64 {
        if (o <= 0 or e <= 1) return if (y <= 0) 0 else std.math.pow(f64, y, 1 / e);
        const y_break = std.math.pow(f64, (e * o) / ((e - 1) * (1 + o)), e);
        const s = ((e - 1) / o) * std.math.pow(f64, (e * o) / ((e - 1) * (1 + o)), e);
        return if (y >= y_break) (1 + o) * std.math.pow(f64, y, 1 / e) - o else y / s;
    }

    pub fn apply(self: Exponent, rgb: [3]f64) [3]f64 {
        var out: [3]f64 = undefined;
        for (0..3) |at| {
            const e = self.exponent[at];
            const o = self.offset[at];
            const x = rgb[at];
            const sign: f64 = if (x < 0) -1 else 1;
            out[at] = switch (self.style) {
                .basic_fwd => std.math.pow(f64, @max(x, 0), e),
                .basic_rev => std.math.pow(f64, @max(x, 0), 1 / e),
                .basic_mirror_fwd => sign * std.math.pow(f64, @abs(x), e),
                .basic_mirror_rev => sign * std.math.pow(f64, @abs(x), 1 / e),
                .basic_pass_thru_fwd => if (x < 0) x else std.math.pow(f64, x, e),
                .basic_pass_thru_rev => if (x < 0) x else std.math.pow(f64, x, 1 / e),
                .mon_curve_fwd => monCurveFwd(e, o, @max(x, 0)),
                .mon_curve_rev => monCurveRev(e, o, @max(x, 0)),
                .mon_curve_mirror_fwd => sign * monCurveFwd(e, o, @abs(x)),
                .mon_curve_mirror_rev => sign * monCurveRev(e, o, @abs(x)),
            };
        }
        return out;
    }
};

/// A decision list inside a look file, forward or reversed, clamped to the
/// unit range between its steps unless the file says not to.
pub const CdlOp = struct {
    correction: Correction,
    reverse: bool = false,
    clamp: bool = true,

    fn clamped(self: CdlOp, rgb: [3]f64) [3]f64 {
        if (!self.clamp) return rgb;
        return .{ std.math.clamp(rgb[0], 0, 1), std.math.clamp(rgb[1], 0, 1), std.math.clamp(rgb[2], 0, 1) };
    }

    pub fn apply(self: CdlOp, rgb: [3]f64) [3]f64 {
        const c = self.correction;
        if (!self.reverse) {
            var held: [3]f64 = undefined;
            for (0..3) |at| {
                const scaled = rgb[at] * c.slope[at] + c.offset[at];
                held[at] = if (scaled <= 0) scaled else std.math.pow(f64, scaled, c.power[at]);
            }
            held = self.clamped(held);
            const grey = held[0] * Correction.luma[0] + held[1] * Correction.luma[1] + held[2] * Correction.luma[2];
            for (0..3) |at| held[at] = grey + c.saturation * (held[at] - grey);
            return self.clamped(held);
        }
        var held = self.clamped(rgb);
        const grey = held[0] * Correction.luma[0] + held[1] * Correction.luma[1] + held[2] * Correction.luma[2];
        if (c.saturation != 0) for (0..3) |at| {
            held[at] = grey + (held[at] - grey) / c.saturation;
        };
        held = self.clamped(held);
        for (0..3) |at| {
            const unraised = if (held[at] <= 0) held[at] else std.math.pow(f64, held[at], 1 / c.power[at]);
            held[at] = if (c.slope[at] != 0) (unraised - c.offset[at]) / c.slope[at] else unraised;
        }
        return held;
    }
};

/// One process node of a look file, in the order the file lists them.
/// The ACES reference gamut compression: each channel's distance from the
/// achromatic axis is bent toward the limit above its threshold with the
/// published curve, and the inverse unbends it. The defaults are ACES 1.3's.
pub const GamutCompress = struct {
    threshold: [3]f64 = .{ 0.815, 0.803, 0.880 },
    limit: [3]f64 = .{ 1.147, 1.264, 1.312 },
    power: f64 = 1.2,

    pub fn fromParams(params: [7]f64) GamutCompress {
        return .{ .threshold = .{ params[0], params[1], params[2] }, .limit = .{ params[3], params[4], params[5] }, .power = params[6] };
    }

    pub fn valid(self: GamutCompress) bool {
        for (0..3) |i| {
            if (!(self.threshold[i] >= 0 and self.threshold[i] < 1)) return false;
            if (!(self.limit[i] > 1.0001)) return false;
        }
        return self.power >= 1;
    }

    pub fn apply(self: GamutCompress, rgb: [3]f64) [3]f64 {
        return self.run(rgb, false);
    }

    pub fn invert(self: GamutCompress, rgb: [3]f64) [3]f64 {
        return self.run(rgb, true);
    }

    fn run(self: GamutCompress, rgb: [3]f64, inverse: bool) [3]f64 {
        const ach = @max(rgb[0], @max(rgb[1], rgb[2]));
        if (ach == 0) return rgb;
        const scale = @abs(ach);
        var out: [3]f64 = undefined;
        for (0..3) |i| {
            const distance = (ach - rgb[i]) / scale;
            const bent = self.bend(distance, self.threshold[i], self.limit[i], inverse);
            out[i] = ach - bent * scale;
        }
        return out;
    }

    fn bend(self: GamutCompress, distance: f64, threshold: f64, limit: f64, inverse: bool) f64 {
        if (distance < threshold) return distance;
        const p = self.power;
        const s = (limit - threshold) / std.math.pow(f64, std.math.pow(f64, (1 - threshold) / (limit - threshold), -p) - 1, 1 / p);
        const x = (distance - threshold) / s;
        if (!inverse) return threshold + s * x / std.math.pow(f64, 1 + std.math.pow(f64, x, p), 1 / p);
        if (distance >= limit) return distance;
        const xp = std.math.pow(f64, x, p);
        return threshold + s * std.math.pow(f64, -(xp / (xp - 1)), 1 / p);
    }
};

pub const Op = union(enum) {
    matrix: Matrix,
    range: Range,
    log: Log,
    exponent: Exponent,
    cdl: CdlOp,
    lut1d: Lut,
    lut3d: Lut,

    pub fn apply(self: Op, rgb: [3]f64) [3]f64 {
        return switch (self) {
            .matrix => |held| held.apply(rgb),
            .range => |held| held.apply(rgb),
            .log => |held| held.apply(rgb),
            .exponent => |held| held.apply(rgb),
            .cdl => |held| held.apply(rgb),
            .lut1d => |held| held.apply1d(rgb),
            .lut3d => |held| held.apply3d(rgb),
        };
    }
};

/// A look file as a whole: its process nodes in order, each read down to the
/// unit range, so a colour goes through the list the way the file means it.
pub const ProcessList = struct {
    id: []const u8 = "",
    ops: []const Op = &.{},

    pub fn apply(self: ProcessList, rgb: [3]f64) [3]f64 {
        var held = rgb;
        for (self.ops) |op| held = op.apply(held);
        return held;
    }
};

/// Where one element runs in the document: from its open tag to the end of
/// its close tag, or to the end of a self-closing tag.
fn elementEnd(document: []const u8, at: usize, name: []const u8) ?usize {
    const tag_close = std.mem.indexOfPos(u8, document, at, ">") orelse return null;
    if (tag_close > 0 and document[tag_close - 1] == '/') return tag_close + 1;
    var depth: usize = 0;
    var cursor = at;
    while (true) {
        const open = std.mem.indexOfPos(u8, document, cursor + 1, "<") orelse return null;
        if (std.mem.startsWith(u8, document[open..], "</")) {
            const close_name = document[open + 2 ..];
            if (std.mem.startsWith(u8, close_name, name)) {
                if (depth == 0) return (std.mem.indexOfPos(u8, document, open, ">") orelse return null) + 1;
                depth -= 1;
            }
        } else if (std.mem.startsWith(u8, document[open + 1 ..], name) and !std.ascii.isAlphanumeric(document[@min(open + 1 + name.len, document.len - 1)])) {
            const this_close = std.mem.indexOfPos(u8, document, open, ">") orelse return null;
            if (document[this_close - 1] != '/') depth += 1;
        }
        cursor = open;
    }
}

/// The value of an attribute inside one open tag, or nothing.
fn tagAttribute(tag: []const u8, name: []const u8) ?[]const u8 {
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, tag, from, name)) |at| {
        const after = at + name.len;
        const before_ok = at == 0 or tag[at - 1] == ' ' or tag[at - 1] == '\t' or tag[at - 1] == '\n';
        if (before_ok and after < tag.len and (tag[after] == '=' or tag[after] == ' ')) {
            const eq = std.mem.indexOfPos(u8, tag, after, "=") orelse return null;
            const quote = std.mem.indexOfAnyPos(u8, tag, eq, "\"'") orelse return null;
            const close = std.mem.indexOfScalarPos(u8, tag, quote + 1, tag[quote]) orelse return null;
            return tag[quote + 1 .. close];
        }
        from = after;
    }
    return null;
}

fn numbersIn(arena: std.mem.Allocator, text: []const u8) Error![]f64 {
    var out: std.ArrayListUnmanaged(f64) = .empty;
    var walk = std.mem.tokenizeAny(u8, text, " \t\r\n");
    while (walk.next()) |piece| {
        const held = std.fmt.parseFloat(f64, piece) catch continue;
        try out.append(arena, held);
    }
    return out.toOwnedSlice(arena);
}

/// Three numbers off an attribute or a text, one spelled thrice.
fn triple(text: ?[]const u8, fallback: [3]f64) [3]f64 {
    const held = text orelse return fallback;
    var out = fallback;
    var walk = std.mem.tokenizeAny(u8, held, " \t\r\n");
    var count: usize = 0;
    while (walk.next()) |piece| : (count += 1) {
        if (count >= 3) break;
        out[count] = std.fmt.parseFloat(f64, piece) catch return fallback;
    }
    if (count == 1) return .{ out[0], out[0], out[0] };
    return out;
}

/// Another document a look file refers to by path, handed in by the host,
/// which is the one that knows where files are.
pub const Reference = struct { path: []const u8, document: []const u8 };

/// Reads a look file: every process node in order, each with its depths read
/// down to the unit range. What the file holds that this reader does not run
/// is named rather than ignored, and a node it cannot read refuses the file.
pub fn readProcessList(arena: std.mem.Allocator, document: []const u8, unsupported: *std.ArrayListUnmanaged([]const u8)) Error!ProcessList {
    return readProcessListWith(arena, document, unsupported, &.{});
}

/// As [readProcessList], with the documents a Reference node may name, each
/// followed in place as the format orders, up to a depth no real look reaches.
pub fn readProcessListWith(arena: std.mem.Allocator, document: []const u8, unsupported: *std.ArrayListUnmanaged([]const u8), references: []const Reference) Error!ProcessList {
    var ops: std.ArrayListUnmanaged(Op) = .empty;
    try readOps(arena, document, unsupported, references, &ops, 0);
    if (ops.items.len == 0) return error.Malformed;
    var out: ProcessList = .{};
    if (findAttribute(document, "ProcessList", "id")) |named| out.id = try arena.dupe(u8, named);
    out.ops = try ops.toOwnedSlice(arena);
    return out;
}

fn readOps(arena: std.mem.Allocator, document: []const u8, unsupported: *std.ArrayListUnmanaged([]const u8), references: []const Reference, ops: *std.ArrayListUnmanaged(Op), depth: u32) Error!void {
    const names = [_][]const u8{ "Matrix", "Range", "Log", "Exponent", "ASC_CDL", "LUT1D", "LUT3D", "Reference", "Lut1D" };
    var cursor: usize = std.mem.indexOf(u8, document, "<ProcessList") orelse 0;
    while (true) {
        // The next process node, whichever kind comes first.
        var next: ?usize = null;
        var which: usize = 0;
        for (names, 0..) |name, index| {
            var from = cursor;
            while (std.mem.indexOfPos(u8, document, from, "<")) |at| {
                const after = at + 1;
                if (std.mem.startsWith(u8, document[after..], name) and after + name.len < document.len and (document[after + name.len] == ' ' or document[after + name.len] == '>' or document[after + name.len] == '/')) {
                    if (next == null or at < next.?) {
                        next = at;
                        which = index;
                    }
                    break;
                }
                from = at + 1;
                if (from >= document.len) break;
            }
        }
        const at = next orelse break;
        const name = names[which];
        const end = elementEnd(document, at, name) orelse return error.Malformed;
        const tag_end = (std.mem.indexOfPos(u8, document, at, ">") orelse return error.Malformed) + 1;
        const tag = document[at..tag_end];
        const body = document[tag_end..end];
        cursor = end;
        const in_scale = depthScale(tagAttribute(tag, "inBitDepth") orelse "32f") orelse return error.Malformed;
        const out_scale = depthScale(tagAttribute(tag, "outBitDepth") orelse "32f") orelse return error.Malformed;
        const style = tagAttribute(tag, "style") orelse "";
        if (std.mem.eql(u8, name, "Reference")) {
            // The path or alias the node names, followed through the documents the host
            // handed in; a document the host did not bring is named rather than guessed.
            const wanted = tagAttribute(tag, "path") orelse tagAttribute(tag, "alias") orelse return error.Malformed;
            var followed = false;
            for (references) |one| {
                if (!std.mem.eql(u8, one.path, wanted)) continue;
                if (depth >= 8) return error.Malformed;
                try readOps(arena, one.document, unsupported, references, ops, depth + 1);
                followed = true;
                break;
            }
            if (!followed) try unsupported.append(arena, try arena.dupe(u8, name));
            continue;
        }
        if (std.mem.eql(u8, name, "Matrix")) {
            const array_open = std.mem.indexOf(u8, body, "<Array") orelse return error.Malformed;
            const array_tag_end = std.mem.indexOfPos(u8, body, array_open, ">") orelse return error.Malformed;
            const dim = tagAttribute(body[array_open .. array_tag_end + 1], "dim") orelse return error.Malformed;
            const dims = try numbersIn(arena, dim);
            const array_close = std.mem.indexOfPos(u8, body, array_tag_end, "</Array>") orelse return error.Malformed;
            const values = try numbersIn(arena, body[array_tag_end + 1 .. array_close]);
            if (dims.len < 2) return error.Malformed;
            const rows: usize = @intFromFloat(dims[0]);
            const columns: usize = @intFromFloat(dims[1]);
            if (rows < 3 or columns < 3 or values.len < rows * columns) return error.Malformed;
            var m: Matrix = .{ .m = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 } } };
            for (0..3) |row| {
                for (0..3) |column| m.m[row][column] = values[row * columns + column] * in_scale / out_scale;
                m.m[row][3] = if (columns >= 4) values[row * columns + 3] / out_scale else 0;
            }
            try ops.append(arena, .{ .matrix = m });
        } else if (std.mem.eql(u8, name, "Range")) {
            var range: Range = .{ .clamp = !std.mem.eql(u8, style, "noClamp") };
            if (findBetween(body, "<minInValue>", "</minInValue>")) |text| range.min_in = (std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \t\r\n")) catch return error.Malformed) / in_scale;
            if (findBetween(body, "<maxInValue>", "</maxInValue>")) |text| range.max_in = (std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \t\r\n")) catch return error.Malformed) / in_scale;
            if (findBetween(body, "<minOutValue>", "</minOutValue>")) |text| range.min_out = (std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \t\r\n")) catch return error.Malformed) / out_scale;
            if (findBetween(body, "<maxOutValue>", "</maxOutValue>")) |text| range.max_out = (std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \t\r\n")) catch return error.Malformed) / out_scale;
            try ops.append(arena, .{ .range = range });
        } else if (std.mem.eql(u8, name, "Log")) {
            var log: Log = .{ .style = if (std.mem.eql(u8, style, "log10")) .log10 else if (std.mem.eql(u8, style, "log2")) .log2 else if (std.mem.eql(u8, style, "antiLog10")) .anti_log10 else if (std.mem.eql(u8, style, "antiLog2")) .anti_log2 else if (std.mem.eql(u8, style, "linToLog") or std.mem.eql(u8, style, "cameraLinToLog")) .lin_to_log else if (std.mem.eql(u8, style, "logToLin") or std.mem.eql(u8, style, "cameraLogToLin")) .log_to_lin else return error.Malformed };
            // Parameters may come once for every channel or once per channel.
            var from: usize = 0;
            while (std.mem.indexOfPos(u8, body, from, "<LogParams")) |params_at| {
                const params_end = std.mem.indexOfPos(u8, body, params_at, ">") orelse return error.Malformed;
                const params = body[params_at .. params_end + 1];
                from = params_end;
                const channel = tagAttribute(params, "channel");
                const which_channels: [3]bool = if (channel) |c| .{ std.mem.eql(u8, c, "R"), std.mem.eql(u8, c, "G"), std.mem.eql(u8, c, "B") } else .{ true, true, true };
                if (tagAttribute(params, "base")) |text| log.base = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                for (0..3) |ch| {
                    if (!which_channels[ch]) continue;
                    if (tagAttribute(params, "logSideSlope")) |text| log.log_side_slope[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                    if (tagAttribute(params, "logSideOffset")) |text| log.log_side_offset[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                    if (tagAttribute(params, "linSideSlope")) |text| log.lin_side_slope[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                    if (tagAttribute(params, "linSideOffset")) |text| log.lin_side_offset[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                    if (tagAttribute(params, "linSideBreak")) |text| {
                        if (log.lin_side_break == null) log.lin_side_break = .{ 0, 0, 0 };
                        log.lin_side_break.?[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                    }
                    if (tagAttribute(params, "linearSlope")) |text| {
                        if (log.linear_slope == null) log.linear_slope = .{ 0, 0, 0 };
                        log.linear_slope.?[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                    }
                }
            }
            try ops.append(arena, .{ .log = log });
        } else if (std.mem.eql(u8, name, "Exponent")) {
            var exponent: Exponent = .{ .style = if (std.mem.eql(u8, style, "basicFwd")) .basic_fwd else if (std.mem.eql(u8, style, "basicRev")) .basic_rev else if (std.mem.eql(u8, style, "basicMirrorFwd")) .basic_mirror_fwd else if (std.mem.eql(u8, style, "basicMirrorRev")) .basic_mirror_rev else if (std.mem.eql(u8, style, "basicPassThruFwd")) .basic_pass_thru_fwd else if (std.mem.eql(u8, style, "basicPassThruRev")) .basic_pass_thru_rev else if (std.mem.eql(u8, style, "monCurveFwd")) .mon_curve_fwd else if (std.mem.eql(u8, style, "monCurveRev")) .mon_curve_rev else if (std.mem.eql(u8, style, "monCurveMirrorFwd")) .mon_curve_mirror_fwd else if (std.mem.eql(u8, style, "monCurveMirrorRev")) .mon_curve_mirror_rev else return error.Malformed };
            var from: usize = 0;
            while (std.mem.indexOfPos(u8, body, from, "<ExponentParams")) |params_at| {
                const params_end = std.mem.indexOfPos(u8, body, params_at, ">") orelse return error.Malformed;
                const params = body[params_at .. params_end + 1];
                from = params_end;
                const channel = tagAttribute(params, "channel");
                const which_channels: [3]bool = if (channel) |c| .{ std.mem.eql(u8, c, "R"), std.mem.eql(u8, c, "G"), std.mem.eql(u8, c, "B") } else .{ true, true, true };
                for (0..3) |ch| {
                    if (!which_channels[ch]) continue;
                    if (tagAttribute(params, "exponent")) |text| exponent.exponent[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                    if (tagAttribute(params, "offset")) |text| exponent.offset[ch] = std.fmt.parseFloat(f64, text) catch return error.Malformed;
                }
            }
            try ops.append(arena, .{ .exponent = exponent });
        } else if (std.mem.eql(u8, name, "ASC_CDL")) {
            var correction: Correction = .{};
            if (findBetween(body, "<Slope>", "</Slope>")) |text| correction.slope = try threeNumbers(text);
            if (findBetween(body, "<Offset>", "</Offset>")) |text| correction.offset = try threeNumbers(text);
            if (findBetween(body, "<Power>", "</Power>")) |text| correction.power = try threeNumbers(text);
            if (findBetween(body, "<Saturation>", "</Saturation>")) |text| correction.saturation = std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \t\r\n")) catch return error.Malformed;
            try ops.append(arena, .{ .cdl = .{
                .correction = correction,
                .reverse = std.mem.startsWith(u8, style, "Rev"),
                .clamp = std.mem.indexOf(u8, style, "NoClamp") == null,
            } });
        } else {
            const cube = std.mem.eql(u8, name, "LUT3D");
            const half_domain = !cube and if (tagAttribute(tag, "halfDomain")) |text| std.mem.eql(u8, text, "true") else false;
            const raw_halfs = !cube and if (tagAttribute(tag, "rawHalfs")) |text| std.mem.eql(u8, text, "true") else false;
            const array_open = std.mem.indexOf(u8, body, "<Array") orelse return error.Malformed;
            const array_tag_end = std.mem.indexOfPos(u8, body, array_open, ">") orelse return error.Malformed;
            const dim = tagAttribute(body[array_open .. array_tag_end + 1], "dim") orelse return error.Malformed;
            const dims = try numbersIn(arena, dim);
            if (dims.len < 2) return error.Malformed;
            const size: u32 = @intFromFloat(dims[0]);
            const array_close = std.mem.indexOfPos(u8, body, array_tag_end, "</Array>") orelse return error.Malformed;
            var values: std.ArrayListUnmanaged(f32) = .empty;
            var walk = std.mem.tokenizeAny(u8, body[array_tag_end + 1 .. array_close], " \t\r\n");
            while (walk.next()) |text| {
                if (raw_halfs) {
                    // The entry is the bits of a half, written as an integer.
                    const bits = std.fmt.parseInt(u16, text, 10) catch continue;
                    const as_half: f16 = @bitCast(bits);
                    try values.append(arena, @floatCast(@as(f64, @floatCast(as_half)) / out_scale));
                    continue;
                }
                const held = std.fmt.parseFloat(f64, text) catch continue;
                try values.append(arena, @floatCast(held / out_scale));
            }
            const needed: usize = if (cube) @as(usize, size) * size * size * 3 else @as(usize, size) * @as(usize, @intFromFloat(dims[dims.len - 1]));
            if (size < 2 or values.items.len < needed) return error.Malformed;
            if (half_domain and size != Lut.half_domain_size) return error.Malformed;
            const lut: Lut = .{
                .size = size,
                .dimensions = if (cube) 3 else 1,
                .values = try values.toOwnedSlice(arena),
                .tetrahedral = if (tagAttribute(tag, "interpolation")) |text| std.mem.eql(u8, text, "tetrahedral") else false,
                .half_domain = half_domain,
            };
            try ops.append(arena, if (cube) .{ .lut3d = lut } else .{ .lut1d = lut });
        }
    }
}

fn findBetween(document: []const u8, open: []const u8, close: []const u8) ?[]const u8 {
    const at = std.mem.indexOf(u8, document, open) orelse return null;
    const from = at + open.len;
    const to = std.mem.indexOfPos(u8, document, from, close) orelse return null;
    return document[from..to];
}

fn findAttribute(document: []const u8, element: []const u8, name: []const u8) ?[]const u8 {
    const at = std.mem.indexOf(u8, document, element) orelse return null;
    const from = std.mem.indexOfPos(u8, document, at, name) orelse return null;
    const quote = std.mem.indexOfPos(u8, document, from, "\"") orelse return null;
    const close = std.mem.indexOfPos(u8, document, quote + 1, "\"") orelse return null;
    return document[quote + 1 .. close];
}

fn threeNumbers(text: []const u8) Error![3]f64 {
    var held: [3]f64 = .{ 0, 0, 0 };
    var walk = std.mem.tokenizeAny(u8, text, " \t\r\n");
    for (0..3) |at| {
        const one = walk.next() orelse return error.Malformed;
        held[at] = std.fmt.parseFloat(f64, one) catch return error.Malformed;
    }
    return held;
}

const t = std.testing;

const sample_cdl =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<ColorDecisionList xmlns="urn:ASC:CDL:v1.2">
    \\  <ColorDecision>
    \\    <ColorCorrection id="shot_0010">
    \\      <SOPNode>
    \\        <Slope>1.2 1.0 0.9</Slope>
    \\        <Offset>0.01 0.0 -0.02</Offset>
    \\        <Power>0.95 1.0 1.05</Power>
    \\      </SOPNode>
    \\      <SatNode>
    \\        <Saturation>1.1</Saturation>
    \\      </SatNode>
    \\    </ColorCorrection>
    \\  </ColorDecision>
    \\</ColorDecisionList>
;

test "a grade read from a decision list is the grade that was written" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const held = try readCdl(arena.allocator(), sample_cdl, &unsupported);
    try t.expectEqualStrings("shot_0010", held.id);
    try t.expectApproxEqAbs(@as(f64, 1.2), held.slope[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, -0.02), held.offset[2], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 1.05), held.power[2], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 1.1), held.saturation, 1e-9);
    try t.expect(!held.identity());

    // Out and back in: a grade leaving this engine arrives as itself.
    const written = try writeCdl(arena.allocator(), held);
    var again_unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const again = try readCdl(arena.allocator(), written, &again_unsupported);
    for (0..3) |at| {
        try t.expectApproxEqAbs(held.slope[at], again.slope[at], 1e-6);
        try t.expectApproxEqAbs(held.offset[at], again.offset[at], 1e-6);
        try t.expectApproxEqAbs(held.power[at], again.power[at], 1e-6);
    }
    try t.expectApproxEqAbs(held.saturation, again.saturation, 1e-6);
}

test "a correction moves a colour the way the list says, in order" {
    const held: Correction = .{ .slope = .{ 2, 1, 1 }, .offset = .{ 0.1, 0, 0 }, .power = .{ 1, 1, 1 } };
    const out = held.apply(.{ 0.25, 0.5, 0.75 });
    try t.expectApproxEqAbs(@as(f64, 0.6), out[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.5), out[1], 1e-9);

    // Saturation turns a colour toward its own luminance rather than toward grey.
    const flat: Correction = .{ .saturation = 0 };
    const grey = flat.apply(.{ 1, 0, 0 });
    try t.expectApproxEqAbs(grey[0], grey[1], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.2126), grey[0], 1e-6);

    // A negative value is left alone by the power step rather than made a
    // number nobody can use.
    const raised: Correction = .{ .power = .{ 0.5, 0.5, 0.5 } };
    const under = raised.apply(.{ -0.2, 0.25, 0 });
    try t.expectApproxEqAbs(@as(f64, -0.2), under[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.5), under[1], 1e-9);

    try t.expect((Correction{}).identity());
}

test "a look file runs every node in order, each read down to the unit range" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document =
        \\<?xml version="1.0" ?>
        \\<ProcessList id="look" compCLFversion="3.0">
        \\  <Matrix inBitDepth="10i" outBitDepth="32f">
        \\    <Array dim="3 4">1023 0 0 0  0 1023 0 0  0 0 1023 0</Array>
        \\  </Matrix>
        \\  <Range inBitDepth="32f" outBitDepth="32f">
        \\    <minInValue>0</minInValue><maxInValue>1</maxInValue>
        \\    <minOutValue>0</minOutValue><maxOutValue>0.5</maxOutValue>
        \\  </Range>
        \\  <Exponent inBitDepth="32f" outBitDepth="32f" style="basicFwd">
        \\    <ExponentParams exponent="2" />
        \\  </Exponent>
        \\  <ASC_CDL inBitDepth="32f" outBitDepth="32f" style="FwdNoClamp">
        \\    <SOPNode><Slope>2 2 2</Slope><Offset>0 0 0</Offset><Power>1 1 1</Power></SOPNode>
        \\  </ASC_CDL>
        \\  <LUT1D inBitDepth="32f" outBitDepth="10i">
        \\    <Array dim="3 3">
        \\      0 0 0
        \\      511.5 409.2 306.9
        \\      1023 1023 1023
        \\    </Array>
        \\  </LUT1D>
        \\  <Reference path="other.clf" />
        \\</ProcessList>
    ;
    var unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const held = try readProcessList(arena.allocator(), document, &unsupported);
    try t.expectEqualStrings("look", held.id);
    try t.expectEqual(@as(usize, 5), held.ops.len);
    // The ten-bit identity matrix reads as the unit identity; the range halves;
    // the exponent squares; the decision list doubles; the table maps a half
    // to its stated samples (0.5, 0.4, 0.3 at ten bits).
    const out = held.apply(.{ 1, 1, 1 });
    try t.expectApproxEqAbs(@as(f64, 0.5), out[0], 1e-6);
    try t.expectApproxEqAbs(@as(f64, 0.4), out[1], 1e-6);
    try t.expectApproxEqAbs(@as(f64, 0.3), out[2], 1e-6);
    // The reference to another file is named rather than ignored.
    try t.expectEqual(@as(usize, 1), unsupported.items.len);
    try t.expectEqualStrings("Reference", unsupported.items[0]);
}

test "a log op goes out and comes back, with and without its linear toe" {
    const plain: Log = .{ .style = .log2 };
    try t.expectApproxEqAbs(@as(f64, 3), plain.apply(.{ 8, 8, 8 })[0], 1e-9);
    const back: Log = .{ .style = .anti_log2 };
    try t.expectApproxEqAbs(@as(f64, 8), back.apply(.{ 3, 3, 3 })[0], 1e-9);
    const camera: Log = .{ .style = .lin_to_log, .base = 10, .log_side_slope = .{ 0.25, 0.25, 0.25 }, .log_side_offset = .{ 0.4, 0.4, 0.4 }, .lin_side_slope = .{ 5.5, 5.5, 5.5 }, .lin_side_offset = .{ 0.05, 0.05, 0.05 }, .lin_side_break = .{ 0.01, 0.01, 0.01 } };
    var inverse = camera;
    inverse.style = .log_to_lin;
    for ([_]f64{ 0.001, 0.005, 0.01, 0.18, 1, 8 }) |x| {
        const y = camera.apply(.{ x, x, x })[0];
        try t.expectApproxEqAbs(x, inverse.apply(.{ y, y, y })[0], 1e-6);
    }
    // Below the break the curve is a line, continuous with the log above it.
    const just_below = camera.apply(.{ 0.0099, 0.0099, 0.0099 })[0];
    const just_above = camera.apply(.{ 0.0101, 0.0101, 0.0101 })[0];
    try t.expect(@abs(just_above - just_below) < 0.01);
}

test "the exponent styles treat the negatives as named, and the monitor curve meets its toe" {
    const basic: Exponent = .{ .style = .basic_fwd, .exponent = .{ 2, 2, 2 } };
    try t.expectEqual(@as(f64, 0), basic.apply(.{ -0.5, 0, 0 })[0]);
    const mirror: Exponent = .{ .style = .basic_mirror_fwd, .exponent = .{ 2, 2, 2 } };
    try t.expectApproxEqAbs(@as(f64, -0.25), mirror.apply(.{ -0.5, 0, 0 })[0], 1e-9);
    const through: Exponent = .{ .style = .basic_pass_thru_fwd, .exponent = .{ 2, 2, 2 } };
    try t.expectApproxEqAbs(@as(f64, -0.5), through.apply(.{ -0.5, 0, 0 })[0], 1e-9);
    // The sRGB-shaped monitor curve: forward then reverse returns the value,
    // and the toe meets the curve where the file's parameters put the break.
    const mon: Exponent = .{ .style = .mon_curve_fwd, .exponent = .{ 2.4, 2.4, 2.4 }, .offset = .{ 0.055, 0.055, 0.055 } };
    const rev: Exponent = .{ .style = .mon_curve_rev, .exponent = .{ 2.4, 2.4, 2.4 }, .offset = .{ 0.055, 0.055, 0.055 } };
    for ([_]f64{ 0.01, 0.03, 0.2, 0.5, 1 }) |x| {
        const y = mon.apply(.{ x, x, x })[0];
        try t.expectApproxEqAbs(x, rev.apply(.{ y, y, y })[0], 1e-6);
    }
    try t.expectApproxEqAbs(@as(f64, 0.2140), mon.apply(.{ 0.5, 0.5, 0.5 })[0], 1e-3);
}

test "a cube is read by its corners or by its tetrahedra and a decision list reverses" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    // A two-point cube that is the identity, red the slowest index.
    var values: [24]f32 = undefined;
    var index: usize = 0;
    for (0..2) |r| for (0..2) |g| for (0..2) |b| {
        values[index] = @floatFromInt(r);
        values[index + 1] = @floatFromInt(g);
        values[index + 2] = @floatFromInt(b);
        index += 3;
    };
    const cube: Lut = .{ .size = 2, .dimensions = 3, .values = &values };
    const out = cube.apply3d(.{ 0.25, 0.5, 0.75 });
    try t.expectApproxEqAbs(@as(f64, 0.25), out[0], 1e-6);
    try t.expectApproxEqAbs(@as(f64, 0.75), out[2], 1e-6);
    var tetra = cube;
    tetra.tetrahedral = true;
    const out_t = tetra.apply3d(.{ 0.25, 0.5, 0.75 });
    try t.expectApproxEqAbs(@as(f64, 0.5), out_t[1], 1e-6);

    const forward: CdlOp = .{ .correction = .{ .slope = .{ 1.2, 1, 0.9 }, .offset = .{ 0.01, 0, -0.02 }, .power = .{ 0.95, 1, 1.05 }, .saturation = 1.1 }, .clamp = false };
    var reverse = forward;
    reverse.reverse = true;
    const colour: [3]f64 = .{ 0.3, 0.5, 0.7 };
    const back = reverse.apply(forward.apply(colour));
    for (0..3) |at| try t.expectApproxEqAbs(colour[at], back[at], 1e-6);
    // The forward clamped style holds the unit range between its steps.
    const clamped: CdlOp = .{ .correction = .{ .slope = .{ 4, 4, 4 } } };
    try t.expectEqual(@as(f64, 1), clamped.apply(.{ 0.9, 0.9, 0.9 })[0]);
}

test "the reference gamut compression bends only past the threshold and comes back" {
    const rgc: GamutCompress = .{};
    try std.testing.expect(rgc.valid());
    const inside = rgc.apply(.{ 0.5, 0.4, 0.3 });
    try std.testing.expectApproxEqAbs(@as(f64, 0.4), inside[1], 1e-12);
    const wild: [3]f64 = .{ 1.0, -0.2, 0.1 };
    const bent = rgc.apply(wild);
    try std.testing.expect(bent[1] > wild[1]);
    try std.testing.expect(bent[1] < 1.0 - rgc.threshold[1] + 1e-9 or bent[1] > wild[1]);
    try std.testing.expectApproxEqAbs(wild[0], bent[0], 1e-12);
    const back = rgc.invert(bent);
    for (0..3) |i| try std.testing.expectApproxEqAbs(wild[i], back[i], 1e-9);
    const limit_reach = rgc.apply(.{ 1.0, -100.0, 1.0 });
    try std.testing.expect(1.0 - limit_reach[1] < rgc.limit[1]);
    try std.testing.expect(!(GamutCompress{ .power = 0.5 }).valid());
}

test "a reference is followed through the document the host brings, and a half-domain table is read by the half's bits" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const outer =
        \\<ProcessList id="outer" compCLFversion="3.0">
        \\  <Reference path="inner.clf" />
        \\  <Lut1D inBitDepth="32f" outBitDepth="32f"><Array dim="2 1">0 2</Array></Lut1D>
        \\</ProcessList>
    ;
    const inner =
        \\<ProcessList id="inner" compCLFversion="3.0">
        \\  <Matrix inBitDepth="32f" outBitDepth="32f"><Array dim="3 3 3">2 0 0 0 2 0 0 0 2</Array></Matrix>
        \\</ProcessList>
    ;
    const look = try readProcessListWith(arena, outer, &unsupported, &.{.{ .path = "inner.clf", .document = inner }});
    try std.testing.expectEqual(@as(usize, 2), look.ops.len);
    try std.testing.expectEqual(@as(usize, 0), unsupported.items.len);
    const out = look.apply(.{ 0.25, 0.25, 0.25 });
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), out[0], 1e-9);
    // Without the document, the reference is named, as before.
    var missing: std.ArrayListUnmanaged([]const u8) = .empty;
    _ = try readProcessList(arena, outer, &missing);
    try std.testing.expectEqualStrings("Reference", missing.items[0]);

    // A half-domain table: every half has its entry; 1.0 is half 0x3C00, so
    // the entry there is what 1.0 maps to, and nothing is read between.
    var table = std.ArrayListUnmanaged(u8).empty;
    try table.appendSlice(arena, "<ProcessList id=\"half\" compCLFversion=\"3.0\"><LUT1D inBitDepth=\"32f\" outBitDepth=\"32f\" halfDomain=\"true\"><Array dim=\"65536 1\">");
    for (0..65536) |i| {
        if (i == 0x3C00) try table.appendSlice(arena, "7 ") else try table.appendSlice(arena, "0 ");
    }
    try table.appendSlice(arena, "</Array></LUT1D></ProcessList>");
    var half_unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const half = try readProcessList(arena, table.items, &half_unsupported);
    try std.testing.expectEqual(@as(usize, 0), half_unsupported.items.len);
    try std.testing.expectApproxEqAbs(@as(f64, 7), half.apply(.{ 1, 1, 1 })[0], 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0), half.apply(.{ 0.5, 0.5, 0.5 })[0], 1e-9);
}

test "the reference library's own look files read and answer as it answers them" {
    // fixtures/clf holds files from OpenColorIO's test data (BSD-3, Contributors to
    // the OpenColorIO Project); the expected colours are what OpenColorIO 2.6 gives
    // for (0.18, 0.5, 0.9) through each, linear interpolation.
    const cases = [_]struct { []const u8, [3]f64 }{
        .{ "difficult_syntax.clf", .{ 0.000000, 0.839776, 0.827431 } },
        .{ "xyz_to_rgb.clf", .{ 0.000000, 0.839776, 0.827431 } },
        .{ "lut1d_comp.clf", .{ 0.552884, 0.653380, 0.748049 } },
        .{ "inverseOf_id_test.clf", .{ 0.462243, 0.732041, 0.953694 } },
        .{ "multiple_ops.clf", .{ 0.017844, 0.773933, 0.886966 } },
        .{ "exponent_all_styles.clf", .{ 0.249621, 0.238420, 0.777004 } },
        .{ "log_all_styles.clf", .{ 0.199842, 0.490695, 0.963711 } },
        .{ "cdl_all_styles.clf", .{ 0.314104, 0.482056, 0.702953 } },
        .{ "lut1d_example.clf", .{ 0.280532, 0.923544, 1.240462 } },
        .{ "lut3d_bizarre.clf", .{ -0.017204, 0.277615, 0.871945 } },
        .{ "matrix_3x4_example.clf", .{ 0.129478, 0.468644, 0.731366 } },
        .{ "range_test1_noclamp.clf", .{ 0.186424, 0.498090, 0.887674 } },
        .{ "range_test1_clamp.clf", .{ -0.166295, 0.744420, 1.882812 } },
        .{ "lut3d_as_matrix.clf", .{ -0.461960, 0.549978, 0.972263 } },
    };
    const documents = [_][]const u8{
        @embedFile("fixtures/clf/difficult_syntax.clf"),
        @embedFile("fixtures/clf/xyz_to_rgb.clf"),
        @embedFile("fixtures/clf/lut1d_comp.clf"),
        @embedFile("fixtures/clf/inverseOf_id_test.clf"),
        @embedFile("fixtures/clf/multiple_ops.clf"),
        @embedFile("fixtures/clf/exponent_all_styles.clf"),
        @embedFile("fixtures/clf/log_all_styles.clf"),
        @embedFile("fixtures/clf/cdl_all_styles.clf"),
        @embedFile("fixtures/clf/lut1d_example.clf"),
        @embedFile("fixtures/clf/lut3d_bizarre.clf"),
        @embedFile("fixtures/clf/matrix_3x4_example.clf"),
        @embedFile("fixtures/clf/range_test1_noclamp.clf"),
        @embedFile("fixtures/clf/range_test1_clamp.clf"),
        @embedFile("fixtures/clf/lut3d_as_matrix.clf"),
    };
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (cases, documents) |case, document| {
        var unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
        const look = readProcessList(arena, document, &unsupported) catch |failed| {
            std.debug.print("{s}: {s}\n", .{ case[0], @errorName(failed) });
            return failed;
        };
        try std.testing.expectEqual(@as(usize, 0), unsupported.items.len);
        const out = look.apply(.{ 0.18, 0.5, 0.9 });
        for (0..3) |i| std.testing.expectApproxEqAbs(case[1][i], out[i], 3e-4) catch |failed| {
            std.debug.print("{s}: channel {d} ours {d:.6} theirs {d:.6}\n", .{ case[0], i, out[i], case[1][i] });
            return failed;
        };
    }
}
