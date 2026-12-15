//! Compositing and blending, by the W3C Compositing and Blending Level 1
//! formulas. Colours are
//! non-premultiplied RGBA in 0..1; the spec's own premultiplied form is used
//! inside and undone on the way out.

const std = @import("std");

pub const Color = [4]f32;

/// The separable blend modes the profile adopts. Each is a function of one
/// backdrop channel and one source channel, which is what separable means.
pub const Mode = enum(u8) {
    normal = 0,
    multiply = 1,
    screen = 2,
    overlay = 3,
    darken = 4,
    lighten = 5,
    color_dodge = 6,
    color_burn = 7,
    hard_light = 8,
    soft_light = 9,
    difference = 10,
    exclusion = 11,

    pub fn fromName(name: []const u8) ?Mode {
        const info = @typeInfo(Mode).@"enum";
        inline for (info.field_names, info.field_values) |field, value| {
            if (std.mem.eql(u8, name, field)) return @fromBackingInt(@as(u8, value));
        }
        return null;
    }
};

fn softLight(cb: f32, cs: f32) f32 {
    const d = if (cb <= 0.25) ((16 * cb - 12) * cb + 4) * cb else @sqrt(cb);
    if (cs <= 0.5) return cb - (1 - 2 * cs) * cb * (1 - cb);
    return cb + (2 * cs - 1) * (d - cb);
}

/// B(Cb, Cs) for one channel.
pub fn blend(mode: Mode, cb: f32, cs: f32) f32 {
    return switch (mode) {
        .normal => cs,
        .multiply => cb * cs,
        .screen => cb + cs - cb * cs,
        .overlay => blend(.hard_light, cs, cb),
        .darken => @min(cb, cs),
        .lighten => @max(cb, cs),
        .color_dodge => if (cb == 0) 0 else if (cs == 1) 1 else @min(1, cb / (1 - cs)),
        .color_burn => if (cb == 1) 1 else if (cs == 0) 0 else 1 - @min(1, (1 - cb) / cs),
        .hard_light => if (cs <= 0.5) cb * (2 * cs) else blend(.screen, cb, 2 * cs - 1),
        .soft_light => softLight(cb, cs),
        .difference => @abs(cb - cs),
        .exclusion => cb + cs - 2 * cb * cs,
    };
}

/// Source-over composite of `source` onto `backdrop` with one blend mode, by
/// the spec's formula:
///
///   Co = as x (1 - ab) x Cs + as x ab x B(Cb, Cs) + (1 - as) x ab x Cb
pub fn over(backdrop: Color, source: Color, mode: Mode) Color {
    const ab = std.math.clamp(backdrop[3], 0, 1);
    const as = std.math.clamp(source[3], 0, 1);
    const ao = as + ab * (1 - as);
    if (ao == 0) return .{ 0, 0, 0, 0 };
    var out: Color = .{ 0, 0, 0, ao };
    for (0..3) |i| {
        const cb = std.math.clamp(backdrop[i], 0, 1);
        const cs = std.math.clamp(source[i], 0, 1);
        const premultiplied = as * (1 - ab) * cs + as * ab * blend(mode, cb, cs) + (1 - as) * ab * cb;
        out[i] = premultiplied / ao;
    }
    return out;
}

const t = std.testing;

fn near(want: f32, got: f32) !void {
    try t.expectApproxEqAbs(want, got, 0.0005);
}

test "a transparent source leaves the backdrop and a transparent backdrop leaves the source" {
    const backdrop: Color = .{ 0.2, 0.4, 0.6, 1 };
    const clear: Color = .{ 1, 1, 1, 0 };
    const held = over(backdrop, clear, .multiply);
    try near(backdrop[0], held[0]);
    try near(backdrop[2], held[2]);
    try near(1, held[3]);

    const source: Color = .{ 0.9, 0.1, 0.5, 1 };
    const onto_nothing = over(.{ 0, 0, 0, 0 }, source, .multiply);
    try near(source[0], onto_nothing[0]);
    try near(source[1], onto_nothing[1]);
    try near(1, onto_nothing[3]);

    // Nothing over nothing is nothing, rather than a divide by zero.
    try t.expectEqual(Color{ 0, 0, 0, 0 }, over(.{ 0, 0, 0, 0 }, .{ 1, 1, 1, 0 }, .normal));
}

test "each mode folds two colours the way the profile says" {
    try near(0.12, blend(.multiply, 0.3, 0.4));
    try near(0.58, blend(.screen, 0.3, 0.4));
    try near(0.3, blend(.darken, 0.3, 0.4));
    try near(0.4, blend(.lighten, 0.3, 0.4));
    try near(0.1, blend(.difference, 0.3, 0.4));
    try near(0.46, blend(.exclusion, 0.3, 0.4));
    try near(0.24, blend(.hard_light, 0.3, 0.4));
    // Overlay is hard-light with the two sides swapped, which is the whole
    // difference between them.
    try near(blend(.hard_light, 0.4, 0.3), blend(.overlay, 0.3, 0.4));
}

test "the modes that divide hold their edges" {
    try near(0, blend(.color_dodge, 0, 0.5));
    try near(1, blend(.color_dodge, 0.5, 1));
    try near(1, blend(.color_burn, 1, 0));
    try near(0, blend(.color_burn, 0.5, 0));
    try near(1, blend(.color_dodge, 0.6, 0.6));
}

test "soft light takes each of its three branches" {
    // A source below half darkens, above half lightens, and the dark branch of
    // the backdrop uses the polynomial rather than the root.
    try t.expect(blend(.soft_light, 0.5, 0.25) < 0.5);
    try t.expect(blend(.soft_light, 0.5, 0.75) > 0.5);
    try near(0.2, blend(.soft_light, 0.2, 0.5));
    const dark = blend(.soft_light, 0.1, 0.9);
    try t.expect(dark > 0.1 and dark < 0.4);
}

test "a mode is named, and an unknown name resolves to none" {
    try t.expectEqual(Mode.soft_light, Mode.fromName("soft_light").?);
    try t.expect(Mode.fromName("hue") == null);
}

test "a half-covering source over an opaque backdrop lands between them" {
    const held = over(.{ 0, 0, 0, 1 }, .{ 1, 1, 1, 0.5 }, .normal);
    try near(0.5, held[0]);
    try near(1, held[3]);
}
