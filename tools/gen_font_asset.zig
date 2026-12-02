//! Generates lenses/reference/text-truetype/assets/geometric.ttf, a TrueType
//! font of geometric capitals and digits built from straight strokes, so a
//! text.2d lens loads a font with no licence to carry. Regenerate with
//! `zig run --dep ttf -Mroot=tools/gen_font_asset.zig -Mttf=core/text/ttf.zig`.

const std = @import("std");
const ttf = @import("ttf");

const Pt = [2]i16;

/// A stroke is a rectangle in a 1000-unit em; glyphs are unions of strokes,
/// each its own contour, which the non-zero fill reads as one shape.
fn bar(x0: i16, y0: i16, x1: i16, y1: i16) [4]Pt {
    return .{ .{ x0, y0 }, .{ x0, y1 }, .{ x1, y1 }, .{ x1, y0 } };
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const t: i16 = 140;
    // Vertical and horizontal stems on a 0..700 box: left, right, middle;
    // bottom, middle, top.
    const L = bar(0, 0, t, 1000);
    const R = bar(700 - t, 0, 700, 1000);
    const M = bar(350 - t / 2, 0, 350 + t / 2, 1000);
    const B = bar(0, 0, 700, t);
    const C = bar(0, 500 - t / 2, 700, 500 + t / 2);
    const T = bar(0, 1000 - t, 700, 1000);
    const Lu = bar(0, 500, t, 1000);
    const Ru = bar(700 - t, 500, 700, 1000);
    const Ld = bar(0, 0, t, 500);
    const Rd = bar(700 - t, 0, 700, 500);
    const glyphs = [_]ttf.Builder.Glyph{
        .{ .codepoint = ' ', .advance = 500, .contours = &.{} },
        .{ .codepoint = 'A', .advance = 800, .contours = &.{ &L, &R, &T, &C } },
        .{ .codepoint = 'B', .advance = 800, .contours = &.{ &L, &R, &T, &C, &B } },
        .{ .codepoint = 'C', .advance = 800, .contours = &.{ &L, &T, &B } },
        .{ .codepoint = 'D', .advance = 800, .contours = &.{ &L, &Ru, &Rd, &T, &B } },
        .{ .codepoint = 'E', .advance = 800, .contours = &.{ &L, &T, &C, &B } },
        .{ .codepoint = 'F', .advance = 800, .contours = &.{ &L, &T, &C } },
        .{ .codepoint = 'G', .advance = 800, .contours = &.{ &L, &T, &B, &Rd, &bar(350, 500 - t / 2, 700, 500 + t / 2) } },
        .{ .codepoint = 'H', .advance = 800, .contours = &.{ &L, &R, &C } },
        .{ .codepoint = 'I', .advance = 800, .contours = &.{ &M, &T, &B } },
        .{ .codepoint = 'J', .advance = 800, .contours = &.{ &R, &B, &Ld } },
        .{ .codepoint = 'K', .advance = 800, .contours = &.{ &L, &C, &Ru, &Rd } },
        .{ .codepoint = 'L', .advance = 800, .contours = &.{ &L, &B } },
        .{ .codepoint = 'M', .advance = 800, .contours = &.{ &L, &R, &T, &bar(350 - t / 2, 400, 350 + t / 2, 1000) } },
        .{ .codepoint = 'N', .advance = 800, .contours = &.{ &L, &R, &T } },
        .{ .codepoint = 'O', .advance = 800, .contours = &.{ &L, &R, &T, &B } },
        .{ .codepoint = 'P', .advance = 800, .contours = &.{ &L, &T, &C, &Ru } },
        .{ .codepoint = 'Q', .advance = 800, .contours = &.{ &L, &R, &T, &B, &bar(350, 0, 700, t * 2) } },
        .{ .codepoint = 'R', .advance = 800, .contours = &.{ &L, &T, &C, &Ru, &Rd } },
        .{ .codepoint = 'S', .advance = 800, .contours = &.{ &T, &C, &B, &Lu, &Rd } },
        .{ .codepoint = 'T', .advance = 800, .contours = &.{ &M, &T } },
        .{ .codepoint = 'U', .advance = 800, .contours = &.{ &L, &R, &B } },
        .{ .codepoint = 'V', .advance = 800, .contours = &.{ &Lu, &Ru, &bar(0, 0, 700, t), &bar(0, 0, t, 500), &bar(700 - t, 0, 700, 500) } },
        .{ .codepoint = 'W', .advance = 800, .contours = &.{ &L, &R, &B, &bar(350 - t / 2, 0, 350 + t / 2, 600) } },
        .{ .codepoint = 'X', .advance = 800, .contours = &.{ &Lu, &Rd, &C, &bar(700 - t, 500, 700, 1000), &bar(0, 0, t, 500) } },
        .{ .codepoint = 'Y', .advance = 800, .contours = &.{ &Lu, &Ru, &C, &bar(350 - t / 2, 0, 350 + t / 2, 500) } },
        .{ .codepoint = 'Z', .advance = 800, .contours = &.{ &T, &B, &C, &Ru, &Ld } },
        .{ .codepoint = '0', .advance = 800, .contours = &.{ &L, &R, &T, &B } },
        .{ .codepoint = '1', .advance = 800, .contours = &.{ &M, &B } },
        .{ .codepoint = '2', .advance = 800, .contours = &.{ &T, &Ru, &C, &Ld, &B } },
        .{ .codepoint = '3', .advance = 800, .contours = &.{ &T, &R, &C, &B } },
        .{ .codepoint = '4', .advance = 800, .contours = &.{ &Lu, &C, &R } },
        .{ .codepoint = '5', .advance = 800, .contours = &.{ &T, &Lu, &C, &Rd, &B } },
        .{ .codepoint = '6', .advance = 800, .contours = &.{ &T, &L, &C, &Rd, &B } },
        .{ .codepoint = '7', .advance = 800, .contours = &.{ &T, &R } },
        .{ .codepoint = '8', .advance = 800, .contours = &.{ &L, &R, &T, &C, &B } },
        .{ .codepoint = '9', .advance = 800, .contours = &.{ &T, &Lu, &C, &R, &B } },
        .{ .codepoint = '.', .advance = 400, .contours = &.{&bar(100, 0, 100 + t, t)} },
        .{ .codepoint = '!', .advance = 400, .contours = &.{ &bar(100, 0, 100 + t, t), &bar(100, 300, 100 + t, 1000) } },
    };
    const bytes = try ttf.Builder.build(gpa, 1000, &glyphs);
    defer gpa.free(bytes);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = "lenses/reference/text-truetype/assets/geometric.ttf", .data = bytes });
    std.debug.print("gen_font_asset: wrote {d} bytes\n", .{bytes.len});
}
