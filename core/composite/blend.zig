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
    /// The non-separable modes, which read all three channels at once because
    /// hue, saturation and luminosity are properties of a colour rather than
    /// of a channel.
    hue = 12,
    saturation = 13,
    color = 14,
    luminosity = 15,

    pub fn separable(self: Mode) bool {
        return @intFromEnum(self) < @intFromEnum(Mode.hue);
    }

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

/// The W3C's own helpers for the non-separable modes: a colour's luminosity
/// and saturation, and how to set either without moving the other.
fn luminosity(c: [3]f32) f32 {
    return 0.3 * c[0] + 0.59 * c[1] + 0.11 * c[2];
}

fn clipColor(c: [3]f32) [3]f32 {
    const l = luminosity(c);
    const lowest = @min(c[0], @min(c[1], c[2]));
    const highest = @max(c[0], @max(c[1], c[2]));
    var out = c;
    if (lowest < 0) {
        for (0..3) |i| out[i] = l + (out[i] - l) * l / @max(l - lowest, 1e-6);
    }
    if (highest > 1) {
        for (0..3) |i| out[i] = l + (out[i] - l) * (1 - l) / @max(highest - l, 1e-6);
    }
    return out;
}

fn setLuminosity(c: [3]f32, l: f32) [3]f32 {
    const d = l - luminosity(c);
    return clipColor(.{ c[0] + d, c[1] + d, c[2] + d });
}

fn saturationOf(c: [3]f32) f32 {
    return @max(c[0], @max(c[1], c[2])) - @min(c[0], @min(c[1], c[2]));
}

fn setSaturation(c: [3]f32, s: f32) [3]f32 {
    var order: [3]usize = .{ 0, 1, 2 };
    // Sort the channels so the middle one can be placed between the other two,
    // which is what the specification's own min, mid, max names stand for.
    if (c[order[0]] > c[order[1]]) std.mem.swap(usize, &order[0], &order[1]);
    if (c[order[1]] > c[order[2]]) std.mem.swap(usize, &order[1], &order[2]);
    if (c[order[0]] > c[order[1]]) std.mem.swap(usize, &order[0], &order[1]);

    var out: [3]f32 = .{ 0, 0, 0 };
    const lowest = c[order[0]];
    const middle = c[order[1]];
    const highest = c[order[2]];
    if (highest > lowest) {
        out[order[1]] = (middle - lowest) * s / (highest - lowest);
        out[order[2]] = s;
    }
    return out;
}

/// B(Cb, Cs) for a whole colour, which is what a non-separable mode needs.
pub fn blendColor(mode: Mode, cb: [3]f32, cs: [3]f32) [3]f32 {
    return switch (mode) {
        .hue => setLuminosity(setSaturation(cs, saturationOf(cb)), luminosity(cb)),
        .saturation => setLuminosity(setSaturation(cb, saturationOf(cs)), luminosity(cb)),
        .color => setLuminosity(cs, luminosity(cb)),
        .luminosity => setLuminosity(cb, luminosity(cs)),
        else => .{ blend(mode, cb[0], cs[0]), blend(mode, cb[1], cs[1]), blend(mode, cb[2], cs[2]) },
    };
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
        // A non-separable mode cannot answer for one channel; blendColor does.
        .hue, .saturation, .color, .luminosity => cs,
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

    var cb: [3]f32 = undefined;
    var cs: [3]f32 = undefined;
    for (0..3) |i| {
        cb[i] = std.math.clamp(backdrop[i], 0, 1);
        cs[i] = std.math.clamp(source[i], 0, 1);
    }
    const blended = blendColor(mode, cb, cs);

    var out: Color = .{ 0, 0, 0, ao };
    for (0..3) |i| {
        const premultiplied = as * (1 - ab) * cs[i] + as * ab * blended[i] + (1 - as) * ab * cb[i];
        out[i] = premultiplied / ao;
    }
    return out;
}

/// How a group composites: a plain group blends with what is behind it, an
/// isolated group blends only within itself, and a knocked-out group replaces
/// what is behind rather than compositing over it.
pub const Group = struct {
    isolated: bool = false,
    knockout: bool = false,
};

/// One layer composited into a group, which is where isolation and knock-out
/// mean something: an isolated group has no backdrop to blend with, and a
/// knocked-out one takes the source where the source is opaque.
pub fn overInGroup(backdrop: Color, source: Color, mode: Mode, group: Group) Color {
    if (group.knockout and source[3] >= 1) return source;
    const held: Color = if (group.isolated) .{ backdrop[0], backdrop[1], backdrop[2], 0 } else backdrop;
    const blended = over(held, source, mode);
    if (!group.isolated) return blended;
    // An isolated group's own result composites over the backdrop with no
    // blend mode, which is what isolation means.
    return over(backdrop, blended, .normal);
}

const t = std.testing;

fn near(want: f32, got: f32) !void {
    try t.expectApproxEqAbs(want, got, 0.0005);
}

fn within(want: f32, got: f32, tolerance: f32) !void {
    try t.expectApproxEqAbs(want, got, tolerance);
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
    // Hue is a mode now, and a name nothing defines still resolves to none.
    try t.expectEqual(Mode.hue, Mode.fromName("hue").?);
    try t.expect(Mode.fromName("dodge_burn") == null);
}

test "a half-covering source over an opaque backdrop lands between them" {
    const held = over(.{ 0, 0, 0, 1 }, .{ 1, 1, 1, 0.5 }, .normal);
    try near(0.5, held[0]);
    try near(1, held[3]);
}

test "a non-separable mode reads the whole colour" {
    const red: [3]f32 = .{ 0.8, 0.2, 0.2 };
    const blue: [3]f32 = .{ 0.2, 0.2, 0.8 };

    // Hue takes the source's hue and keeps the backdrop's brightness, so the
    // result is neither colour but sits at the backdrop's luminosity.
    const hue = blendColor(.hue, red, blue);
    try within(luminosity(red), luminosity(hue), 0.01);
    try t.expect(hue[2] > hue[0]);

    // Luminosity is the other way round: the backdrop's colour at the source's
    // brightness.
    const lum = blendColor(.luminosity, red, blue);
    try within(luminosity(blue), luminosity(lum), 0.01);
    try t.expect(lum[0] > lum[2]);

    // Colour keeps the backdrop's brightness and takes everything else.
    const colour = blendColor(.color, red, blue);
    try within(luminosity(red), luminosity(colour), 0.01);

    // Saturation keeps the backdrop's hue and brightness at the source's
    // saturation, and a grey source flattens it.
    const flat = blendColor(.saturation, red, .{ 0.5, 0.5, 0.5 });
    try within(0, saturationOf(flat), 0.01);

    try t.expect(Mode.multiply.separable());
    try t.expect(!Mode.hue.separable());
}

test "a non-separable mode composites with its alpha like any other" {
    const held = over(.{ 0.8, 0.2, 0.2, 1 }, .{ 0.2, 0.2, 0.8, 0 }, .hue);
    try within(0.8, held[0], 0.001);
    const full = over(.{ 0.8, 0.2, 0.2, 1 }, .{ 0.2, 0.2, 0.8, 1 }, .luminosity);
    try within(luminosity(.{ 0.2, 0.2, 0.8 }), luminosity(.{ full[0], full[1], full[2] }), 0.01);
}

test "isolation keeps a blend inside its group, and knockout replaces" {
    const backdrop: Color = .{ 0, 0.4, 0, 1 };
    const source: Color = .{ 0.6, 0.6, 0.6, 0.5 };

    // Plain: the multiply sees the backdrop, so the green is darkened.
    const plain = overInGroup(backdrop, source, .multiply, .{});
    // Isolated: the multiply has nothing behind it, so the source arrives as
    // itself over the backdrop.
    const isolated = overInGroup(backdrop, source, .multiply, .{ .isolated = true });
    try t.expect(isolated[0] > plain[0]);

    // Knocked out by an opaque source: the backdrop is replaced rather than
    // blended with.
    const knocked = overInGroup(backdrop, .{ 0.6, 0.6, 0.6, 1 }, .multiply, .{ .knockout = true });
    try within(0.6, knocked[1], 0.001);
}
