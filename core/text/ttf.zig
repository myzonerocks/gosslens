//! A TrueType reader and glyph rasterizer: head, maxp, loca, glyf, cmap
//! formats 4 and 12, hhea and hmtx; simple and composite outlines flattened
//! into contours; a string laid out and filled through the shared scanline
//! rasterizer. Every offset is bounds-checked, so a hostile font fails closed.

const std = @import("std");
const raster = @import("raster.zig");

pub const Error = error{ BadFont, OutOfMemory };

/// Fonts past this many bytes are refused before parsing, and glyphs past this
/// many points or composite components are skipped, bounding the work a bundle
/// can ask for.
pub const max_font_bytes: usize = 16 << 20;
const max_glyph_points: usize = 4096;
const max_components: usize = 64;
const max_composite_depth: u32 = 4;

/// A parsed font: the table slices into the caller's bytes, which must outlive it.
pub const Font = struct {
    bytes: []const u8,
    units_per_em: f32,
    ascent: f32,
    descent: f32,
    loca: []const u8,
    long_loca: bool,
    glyf: []const u8,
    cmap: []const u8,
    hmtx: []const u8,
    num_glyphs: u32,
    num_hmetrics: u32,

    /// The glyph index for a code point, zero (the notdef glyph) when unmapped.
    pub fn glyphIndex(self: *const Font, cp: u32) u32 {
        return lookupCmap(self.cmap, cp) orelse 0;
    }

    /// The horizontal advance of a glyph in font units.
    pub fn advance(self: *const Font, glyph: u32) f32 {
        if (self.num_hmetrics == 0) return self.units_per_em * 0.5;
        const i = @min(glyph, self.num_hmetrics - 1);
        const at = @as(usize, i) * 4;
        if (at + 2 > self.hmtx.len) return self.units_per_em * 0.5;
        return @floatFromInt(std.mem.readInt(u16, self.hmtx[at..][0..2], .big));
    }
};

fn rd16(b: []const u8, at: usize) ?u16 {
    if (at + 2 > b.len) return null;
    return std.mem.readInt(u16, b[at..][0..2], .big);
}

fn rd32(b: []const u8, at: usize) ?u32 {
    if (at + 4 > b.len) return null;
    return std.mem.readInt(u32, b[at..][0..4], .big);
}

fn slice(b: []const u8, off: u32, len: u32) ?[]const u8 {
    const o: usize = off;
    const l: usize = len;
    if (o > b.len or l > b.len - o) return null;
    return b[o .. o + l];
}

/// Parses the font's table directory and the tables the rasterizer reads.
pub fn parse(bytes: []const u8) Error!Font {
    if (bytes.len > max_font_bytes or bytes.len < 12) return error.BadFont;
    const tag = rd32(bytes, 0) orelse return error.BadFont;
    // 0x00010000 and 'true' are TrueType outlines; 'OTTO' is CFF, which is not read here.
    if (tag != 0x00010000 and tag != 0x74727565) return error.BadFont;
    const num_tables = rd16(bytes, 4) orelse return error.BadFont;
    var head: ?[]const u8 = null;
    var maxp: ?[]const u8 = null;
    var loca: ?[]const u8 = null;
    var glyf: ?[]const u8 = null;
    var cmap: ?[]const u8 = null;
    var hhea: ?[]const u8 = null;
    var hmtx: ?[]const u8 = null;
    var i: usize = 0;
    while (i < num_tables) : (i += 1) {
        const rec = 12 + i * 16;
        const tag_v = rd32(bytes, rec) orelse return error.BadFont;
        const off = rd32(bytes, rec + 8) orelse return error.BadFont;
        const len = rd32(bytes, rec + 12) orelse return error.BadFont;
        const data = slice(bytes, off, len) orelse return error.BadFont;
        switch (tag_v) {
            0x68656164 => head = data,
            0x6d617870 => maxp = data,
            0x6c6f6361 => loca = data,
            0x676c7966 => glyf = data,
            0x636d6170 => cmap = data,
            0x68686561 => hhea = data,
            0x686d7478 => hmtx = data,
            else => {},
        }
    }
    const h = head orelse return error.BadFont;
    const upem = rd16(h, 18) orelse return error.BadFont;
    if (upem == 0) return error.BadFont;
    const loc_format = rd16(h, 50) orelse return error.BadFont;
    const mp = maxp orelse return error.BadFont;
    const num_glyphs = rd16(mp, 4) orelse return error.BadFont;
    const hh = hhea orelse return error.BadFont;
    const ascent: i16 = @bitCast(rd16(hh, 4) orelse return error.BadFont);
    const descent: i16 = @bitCast(rd16(hh, 6) orelse return error.BadFont);
    const num_hmetrics = rd16(hh, 34) orelse return error.BadFont;
    const lo = loca orelse return error.BadFont;
    const entry: usize = if (loc_format == 1) 4 else 2;
    if (lo.len < (@as(usize, num_glyphs) + 1) * entry) return error.BadFont;
    return .{
        .bytes = bytes,
        .units_per_em = @floatFromInt(upem),
        .ascent = @floatFromInt(ascent),
        .descent = @floatFromInt(descent),
        .loca = lo,
        .long_loca = loc_format == 1,
        .glyf = glyf orelse return error.BadFont,
        .cmap = cmap orelse return error.BadFont,
        .hmtx = hmtx orelse return error.BadFont,
        .num_glyphs = num_glyphs,
        .num_hmetrics = num_hmetrics,
    };
}

/// A code point's glyph through the first usable Unicode subtable: format 4
/// (BMP segments) or format 12 (groups). Null when no subtable maps it.
fn lookupCmap(cmap: []const u8, cp: u32) ?u32 {
    const n = rd16(cmap, 2) orelse return null;
    var best: ?u32 = null;
    var i: usize = 0;
    while (i < n) : (i += 1) {
        const rec = 4 + i * 8;
        const platform = rd16(cmap, rec) orelse return null;
        const encoding = rd16(cmap, rec + 2) orelse return null;
        const off = rd32(cmap, rec + 4) orelse return null;
        const unicode = platform == 0 or (platform == 3 and (encoding == 1 or encoding == 10));
        if (!unicode) continue;
        if (off >= cmap.len) continue;
        const sub = cmap[off..];
        const format = rd16(sub, 0) orelse continue;
        const found = switch (format) {
            4 => lookupFormat4(sub, cp),
            12 => lookupFormat12(sub, cp),
            else => null,
        };
        if (found) |g| {
            if (g != 0) return g;
            if (best == null) best = g;
        }
    }
    return best;
}

fn lookupFormat4(sub: []const u8, cp: u32) ?u32 {
    if (cp > 0xFFFF) return null;
    const seg_x2 = rd16(sub, 6) orelse return null;
    const segs: usize = seg_x2 / 2;
    const ends = 14;
    const starts = ends + segs * 2 + 2;
    const deltas = starts + segs * 2;
    const ranges = deltas + segs * 2;
    var lo: usize = 0;
    var hi: usize = segs;
    // Segments are sorted by end code, so a binary search finds the one that holds cp.
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        const end = rd16(sub, ends + mid * 2) orelse return null;
        if (cp > end) lo = mid + 1 else hi = mid;
    }
    if (lo >= segs) return null;
    const start = rd16(sub, starts + lo * 2) orelse return null;
    if (cp < start) return null;
    const delta = rd16(sub, deltas + lo * 2) orelse return null;
    const range_off = rd16(sub, ranges + lo * 2) orelse return null;
    if (range_off == 0) return (cp + delta) & 0xFFFF;
    const at = ranges + lo * 2 + range_off + (cp - start) * 2;
    const g = rd16(sub, at) orelse return null;
    if (g == 0) return 0;
    return (g + delta) & 0xFFFF;
}

fn lookupFormat12(sub: []const u8, cp: u32) ?u32 {
    const groups = rd32(sub, 12) orelse return null;
    var lo: u32 = 0;
    var hi: u32 = groups;
    while (lo < hi) {
        const mid = (lo + hi) / 2;
        const rec = 16 + @as(usize, mid) * 12;
        const start = rd32(sub, rec) orelse return null;
        const end = rd32(sub, rec + 4) orelse return null;
        if (cp < start) {
            hi = mid;
        } else if (cp > end) {
            lo = mid + 1;
        } else {
            const first = rd32(sub, rec + 8) orelse return null;
            return first + (cp - start);
        }
    }
    return null;
}

fn glyphData(font: *const Font, glyph: u32) ?[]const u8 {
    if (glyph >= font.num_glyphs) return null;
    const g: usize = glyph;
    var start: usize = 0;
    var end: usize = 0;
    if (font.long_loca) {
        start = rd32(font.loca, g * 4) orelse return null;
        end = rd32(font.loca, g * 4 + 4) orelse return null;
    } else {
        start = @as(usize, rd16(font.loca, g * 2) orelse return null) * 2;
        end = @as(usize, rd16(font.loca, g * 2 + 2) orelse return null) * 2;
    }
    if (end <= start or end > font.glyf.len) return null;
    return font.glyf[start..end];
}

/// A 2x3 affine applied to a component glyph's points, in font units.
const Transform = struct {
    a: f32 = 1,
    b: f32 = 0,
    c: f32 = 0,
    d: f32 = 1,
    dx: f32 = 0,
    dy: f32 = 0,

    fn apply(self: Transform, x: f32, y: f32) raster.Point {
        return .{ .x = self.a * x + self.c * y + self.dx, .y = self.b * x + self.d * y + self.dy };
    }
};

/// The flattened contours of one glyph, in pixel space at `scale` pixels per
/// font unit with the pen at (ox, oy) and y pointing down, appended to `out`
/// as separate contours. Contour memory comes from `gpa`; the caller frees
/// each contour and the list.
pub fn glyphContours(gpa: std.mem.Allocator, font: *const Font, glyph: u32, scale: f32, ox: f32, oy: f32, out: *std.ArrayList([]raster.Point)) Error!void {
    const tf = Transform{ .a = scale, .d = -scale, .dx = ox, .dy = oy };
    try appendGlyph(gpa, font, glyph, tf, out, 0);
}

fn appendGlyph(gpa: std.mem.Allocator, font: *const Font, glyph: u32, tf: Transform, out: *std.ArrayList([]raster.Point), depth: u32) Error!void {
    const data = glyphData(font, glyph) orelse return;
    const n_contours: i16 = @bitCast(rd16(data, 0) orelse return);
    if (n_contours >= 0) {
        try appendSimple(gpa, data, @intCast(n_contours), tf, out);
    } else if (depth < max_composite_depth) {
        try appendComposite(gpa, font, data, tf, out, depth);
    }
}

fn appendSimple(gpa: std.mem.Allocator, data: []const u8, n_contours: usize, tf: Transform, out: *std.ArrayList([]raster.Point)) Error!void {
    if (n_contours == 0) return;
    const ends_at: usize = 10;
    const n_points: usize = @as(usize, rd16(data, ends_at + (n_contours - 1) * 2) orelse return) + 1;
    if (n_points > max_glyph_points) return;
    const instr_len: usize = rd16(data, ends_at + n_contours * 2) orelse return;
    var at = ends_at + n_contours * 2 + 2 + instr_len;
    // Flags, run-length packed.
    const flags = try gpa.alloc(u8, n_points);
    defer gpa.free(flags);
    var i: usize = 0;
    while (i < n_points) {
        if (at >= data.len) return;
        const f = data[at];
        at += 1;
        flags[i] = f;
        i += 1;
        if (f & 0x08 != 0) {
            if (at >= data.len) return;
            var rep = data[at];
            at += 1;
            while (rep > 0 and i < n_points) : (rep -= 1) {
                flags[i] = f;
                i += 1;
            }
        }
    }
    const xs = try gpa.alloc(i32, n_points);
    defer gpa.free(xs);
    const ys = try gpa.alloc(i32, n_points);
    defer gpa.free(ys);
    var v: i32 = 0;
    for (flags, 0..) |f, k| {
        if (f & 0x02 != 0) {
            if (at >= data.len) return;
            const d: i32 = data[at];
            at += 1;
            v += if (f & 0x10 != 0) d else -d;
        } else if (f & 0x10 == 0) {
            const d: i16 = @bitCast(rd16(data, at) orelse return);
            at += 2;
            v += d;
        }
        xs[k] = v;
    }
    v = 0;
    for (flags, 0..) |f, k| {
        if (f & 0x04 != 0) {
            if (at >= data.len) return;
            const d: i32 = data[at];
            at += 1;
            v += if (f & 0x20 != 0) d else -d;
        } else if (f & 0x20 == 0) {
            const d: i16 = @bitCast(rd16(data, at) orelse return);
            at += 2;
            v += d;
        }
        ys[k] = v;
    }
    var start: usize = 0;
    var c: usize = 0;
    while (c < n_contours) : (c += 1) {
        const end: usize = rd16(data, ends_at + c * 2) orelse return;
        if (end < start or end >= n_points) return;
        try emitContour(gpa, flags[start .. end + 1], xs[start .. end + 1], ys[start .. end + 1], tf, out);
        start = end + 1;
    }
}

/// Walks one quadratic contour, splitting implied on-curve midpoints between
/// consecutive off-curve controls, and flattens it into a polyline.
fn emitContour(gpa: std.mem.Allocator, flags: []const u8, xs: []const i32, ys: []const i32, tf: Transform, out: *std.ArrayList([]raster.Point)) Error!void {
    const n = flags.len;
    if (n == 0) return;
    var pts: std.ArrayList(raster.Point) = .empty;
    errdefer pts.deinit(gpa);
    const on = struct {
        fn f(fl: u8) bool {
            return fl & 0x01 != 0;
        }
    }.f;
    const pt = struct {
        fn f(tr: Transform, x: i32, y: i32) raster.Point {
            return tr.apply(@floatFromInt(x), @floatFromInt(y));
        }
    }.f;
    // Start at an on-curve point, or the midpoint of the first two off-curve ones.
    var start_idx: usize = 0;
    var start_pt: raster.Point = undefined;
    var found = false;
    for (0..n) |k| {
        if (on(flags[k])) {
            start_idx = k;
            start_pt = pt(tf, xs[k], ys[k]);
            found = true;
            break;
        }
    }
    if (!found) {
        const a = pt(tf, xs[0], ys[0]);
        const b = pt(tf, xs[1 % n], ys[1 % n]);
        start_pt = .{ .x = (a.x + b.x) * 0.5, .y = (a.y + b.y) * 0.5 };
    }
    try pts.append(gpa, start_pt);
    var prev_on = start_pt;
    var ctrl: ?raster.Point = null;
    var k: usize = 1;
    while (k <= n) : (k += 1) {
        const idx = (start_idx + k) % n;
        const p = pt(tf, xs[idx], ys[idx]);
        const is_on = on(flags[idx]);
        if (is_on) {
            if (ctrl) |cpt| {
                try raster.flattenQuad(&pts, gpa, prev_on, cpt, p);
                ctrl = null;
            } else try pts.append(gpa, p);
            prev_on = p;
        } else if (ctrl) |cpt| {
            const mid: raster.Point = .{ .x = (cpt.x + p.x) * 0.5, .y = (cpt.y + p.y) * 0.5 };
            try raster.flattenQuad(&pts, gpa, prev_on, cpt, mid);
            prev_on = mid;
            ctrl = p;
        } else ctrl = p;
    }
    if (ctrl) |cpt| try raster.flattenQuad(&pts, gpa, prev_on, cpt, start_pt);
    if (pts.items.len >= 3) {
        try out.append(gpa, try pts.toOwnedSlice(gpa));
    } else pts.deinit(gpa);
}

fn f2dot14(v: u16) f32 {
    const s: i16 = @bitCast(v);
    return @as(f32, @floatFromInt(s)) / 16384.0;
}

fn appendComposite(gpa: std.mem.Allocator, font: *const Font, data: []const u8, tf: Transform, out: *std.ArrayList([]raster.Point), depth: u32) Error!void {
    var at: usize = 10;
    var count: usize = 0;
    while (count < max_components) : (count += 1) {
        const flags = rd16(data, at) orelse return;
        const index = rd16(data, at + 2) orelse return;
        at += 4;
        var dx: f32 = 0;
        var dy: f32 = 0;
        if (flags & 0x0001 != 0) {
            const x: i16 = @bitCast(rd16(data, at) orelse return);
            const y: i16 = @bitCast(rd16(data, at + 2) orelse return);
            at += 4;
            if (flags & 0x0002 != 0) {
                dx = @floatFromInt(x);
                dy = @floatFromInt(y);
            }
        } else {
            if (at + 2 > data.len) return;
            if (flags & 0x0002 != 0) {
                dx = @floatFromInt(@as(i8, @bitCast(data[at])));
                dy = @floatFromInt(@as(i8, @bitCast(data[at + 1])));
            }
            at += 2;
        }
        var local = Transform{ .dx = dx, .dy = dy };
        if (flags & 0x0008 != 0) {
            const s = f2dot14(rd16(data, at) orelse return);
            at += 2;
            local.a = s;
            local.d = s;
        } else if (flags & 0x0040 != 0) {
            local.a = f2dot14(rd16(data, at) orelse return);
            local.d = f2dot14(rd16(data, at + 2) orelse return);
            at += 4;
        } else if (flags & 0x0080 != 0) {
            local.a = f2dot14(rd16(data, at) orelse return);
            local.b = f2dot14(rd16(data, at + 2) orelse return);
            local.c = f2dot14(rd16(data, at + 4) orelse return);
            local.d = f2dot14(rd16(data, at + 6) orelse return);
            at += 8;
        }
        // Compose: the component's local transform first, then the parent's.
        const composed = Transform{
            .a = tf.a * local.a + tf.c * local.b,
            .b = tf.b * local.a + tf.d * local.b,
            .c = tf.a * local.c + tf.c * local.d,
            .d = tf.b * local.c + tf.d * local.d,
            .dx = tf.a * local.dx + tf.c * local.dy + tf.dx,
            .dy = tf.b * local.dx + tf.d * local.dy + tf.dy,
        };
        try appendGlyph(gpa, font, index, composed, out, depth + 1);
        if (flags & 0x0020 == 0) break;
    }
}

pub const Raster = struct { rgba: []u8, width: u32, height: u32 };

/// How wide a string lays out at `px` pixels per em, in pixels.
pub fn measure(font: *const Font, text: []const u8, px: f32) f32 {
    const scale = px / font.units_per_em;
    var w: f32 = 0;
    var it = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp == '\n') continue;
        w += font.advance(font.glyphIndex(cp)) * scale;
    }
    return w;
}

/// Lays `text` out left to right at `px` pixels per em (a newline starts a new
/// line) and fills it in `color` into a fresh RGBA raster sized to the text.
/// Undefined code points draw the font's notdef glyph. Allocates the raster,
/// the contours, and the coverage; the caller frees `rgba`.
pub fn rasterize(gpa: std.mem.Allocator, font: *const Font, text: []const u8, px: f32, color: [4]u8) Error!Raster {
    const scale = px / font.units_per_em;
    const line_h = (font.ascent - font.descent) * scale;
    var lines: u32 = 1;
    var widest: f32 = 0;
    var line_w: f32 = 0;
    var it = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp == '\n') {
            lines += 1;
            widest = @max(widest, line_w);
            line_w = 0;
            continue;
        }
        line_w += font.advance(font.glyphIndex(cp)) * scale;
    }
    widest = @max(widest, line_w);
    const width: u32 = @intFromFloat(std.math.clamp(@ceil(widest) + 2, 1, 4096));
    const height: u32 = @intFromFloat(std.math.clamp(@ceil(line_h * @as(f32, @floatFromInt(lines))) + 2, 1, 4096));

    var contours: std.ArrayList([]raster.Point) = .empty;
    defer {
        for (contours.items) |c| gpa.free(c);
        contours.deinit(gpa);
    }
    var pen_x: f32 = 1;
    var baseline: f32 = 1 + font.ascent * scale;
    it = std.unicode.Utf8View.initUnchecked(text).iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp == '\n') {
            pen_x = 1;
            baseline += line_h;
            continue;
        }
        const g = font.glyphIndex(cp);
        try glyphContours(gpa, font, g, scale, pen_x, baseline, &contours);
        pen_x += font.advance(g) * scale;
    }
    const rgba = try gpa.alloc(u8, @as(usize, width) * height * 4);
    errdefer gpa.free(rgba);
    @memset(rgba, 0);
    const views = try gpa.alloc(raster.Contour, contours.items.len);
    defer gpa.free(views);
    for (contours.items, 0..) |c, i| views[i] = c;
    if (try raster.fill(gpa, views, width, height, .non_zero)) |cov| {
        var coverage = cov;
        defer coverage.deinit(gpa);
        raster.paint(coverage, rgba, color);
    }
    return .{ .rgba = rgba, .width = width, .height = height };
}

/// Builds a minimal valid TrueType file from glyph outlines, for the tests and
/// for the engine's own generated reference fonts: one Unicode cmap (format 4)
/// mapping each glyph's code point, square metrics, and simple glyphs only.
pub const Builder = struct {
    pub const Glyph = struct {
        codepoint: u32,
        advance: u16,
        /// Closed contours of on-curve points in font units (y up).
        contours: []const []const [2]i16,
    };

    pub fn build(gpa: std.mem.Allocator, units_per_em: u16, glyphs: []const Glyph) ![]u8 {
        var glyf: std.ArrayList(u8) = .empty;
        defer glyf.deinit(gpa);
        var loca: std.ArrayList(u8) = .empty;
        defer loca.deinit(gpa);
        var hmtx: std.ArrayList(u8) = .empty;
        defer hmtx.deinit(gpa);
        // Glyph 0 is the empty notdef: it starts and ends at zero, so loca holds
        // one entry more than there are glyphs.
        try appendU32(&loca, gpa, 0);
        try appendU32(&loca, gpa, 0);
        try appendU16(&hmtx, gpa, units_per_em / 2);
        try appendU16(&hmtx, gpa, 0);
        for (glyphs) |g| {
            try appendU16(&glyf, gpa, @intCast(g.contours.len));
            try appendU16(&glyf, gpa, 0);
            try appendU16(&glyf, gpa, 0);
            try appendU16(&glyf, gpa, @bitCast(@as(i16, @intCast(units_per_em))));
            try appendU16(&glyf, gpa, @bitCast(@as(i16, @intCast(units_per_em))));
            var total: u16 = 0;
            for (g.contours) |c| {
                total += @intCast(c.len);
                try appendU16(&glyf, gpa, total - 1);
            }
            try appendU16(&glyf, gpa, 0);
            for (g.contours) |c| for (c) |_| try glyf.append(gpa, 0x01);
            var px: i16 = 0;
            for (g.contours) |c| for (c) |p| {
                try appendU16(&glyf, gpa, @bitCast(p[0] - px));
                px = p[0];
            };
            var py: i16 = 0;
            for (g.contours) |c| for (c) |p| {
                try appendU16(&glyf, gpa, @bitCast(p[1] - py));
                py = p[1];
            };
            while (glyf.items.len % 4 != 0) try glyf.append(gpa, 0);
            try appendU32(&loca, gpa, @intCast(glyf.items.len));
            try appendU16(&hmtx, gpa, g.advance);
            try appendU16(&hmtx, gpa, 0);
        }
        // cmap format 4, one segment per glyph plus the 0xFFFF terminator.
        var cmap: std.ArrayList(u8) = .empty;
        defer cmap.deinit(gpa);
        try appendU16(&cmap, gpa, 0);
        try appendU16(&cmap, gpa, 1);
        try appendU16(&cmap, gpa, 3);
        try appendU16(&cmap, gpa, 1);
        try appendU32(&cmap, gpa, 12);
        const segs: u16 = @intCast(glyphs.len + 1);
        try appendU16(&cmap, gpa, 4);
        try appendU16(&cmap, gpa, 16 + segs * 8);
        try appendU16(&cmap, gpa, 0);
        try appendU16(&cmap, gpa, segs * 2);
        try appendU16(&cmap, gpa, 0);
        try appendU16(&cmap, gpa, 0);
        try appendU16(&cmap, gpa, 0);
        for (glyphs) |g| try appendU16(&cmap, gpa, @intCast(g.codepoint));
        try appendU16(&cmap, gpa, 0xFFFF);
        try appendU16(&cmap, gpa, 0);
        for (glyphs) |g| try appendU16(&cmap, gpa, @intCast(g.codepoint));
        try appendU16(&cmap, gpa, 0xFFFF);
        for (glyphs, 0..) |g, i| try appendU16(&cmap, gpa, @intCast((@as(u32, @intCast(i + 1)) + 0x10000 - g.codepoint) & 0xFFFF));
        try appendU16(&cmap, gpa, 1);
        for (glyphs) |_| try appendU16(&cmap, gpa, 0);
        try appendU16(&cmap, gpa, 0);

        var head: [54]u8 = @splat(0);
        std.mem.writeInt(u16, head[18..20], units_per_em, .big);
        std.mem.writeInt(u16, head[50..52], 1, .big);
        var maxp: [6]u8 = @splat(0);
        std.mem.writeInt(u16, maxp[4..6], @intCast(glyphs.len + 1), .big);
        var hhea: [36]u8 = @splat(0);
        std.mem.writeInt(u16, hhea[4..6], @bitCast(@as(i16, @intCast(units_per_em))), .big);
        std.mem.writeInt(u16, hhea[6..8], @bitCast(@as(i16, 0)), .big);
        std.mem.writeInt(u16, hhea[34..36], @intCast(glyphs.len + 1), .big);

        const Table = struct { tag: u32, data: []const u8 };
        const tables = [_]Table{
            .{ .tag = 0x636d6170, .data = cmap.items },
            .{ .tag = 0x676c7966, .data = glyf.items },
            .{ .tag = 0x68656164, .data = &head },
            .{ .tag = 0x68686561, .data = &hhea },
            .{ .tag = 0x686d7478, .data = hmtx.items },
            .{ .tag = 0x6c6f6361, .data = loca.items },
            .{ .tag = 0x6d617870, .data = &maxp },
        };
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(gpa);
        try appendU32(&out, gpa, 0x00010000);
        try appendU16(&out, gpa, tables.len);
        try appendU16(&out, gpa, 0);
        try appendU16(&out, gpa, 0);
        try appendU16(&out, gpa, 0);
        var offset: u32 = 12 + tables.len * 16;
        for (tables) |tb| {
            try appendU32(&out, gpa, tb.tag);
            try appendU32(&out, gpa, 0);
            try appendU32(&out, gpa, offset);
            try appendU32(&out, gpa, @intCast(tb.data.len));
            offset += @intCast((tb.data.len + 3) & ~@as(usize, 3));
        }
        for (tables) |tb| {
            try out.appendSlice(gpa, tb.data);
            while (out.items.len % 4 != 0) try out.append(gpa, 0);
        }
        return out.toOwnedSlice(gpa);
    }

    fn appendU16(list: *std.ArrayList(u8), gpa: std.mem.Allocator, v: u16) !void {
        var b: [2]u8 = undefined;
        std.mem.writeInt(u16, &b, v, .big);
        try list.appendSlice(gpa, &b);
    }

    fn appendU32(list: *std.ArrayList(u8), gpa: std.mem.Allocator, v: u32) !void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .big);
        try list.appendSlice(gpa, &b);
    }
};

const t = std.testing;

/// A two-glyph test font: 'I' a tall bar and 'O' a square ring with a hole.
fn testFont(gpa: std.mem.Allocator) ![]u8 {
    const bar = [_][2]i16{ .{ 300, 0 }, .{ 300, 1000 }, .{ 700, 1000 }, .{ 700, 0 } };
    const outer = [_][2]i16{ .{ 100, 0 }, .{ 100, 1000 }, .{ 900, 1000 }, .{ 900, 0 } };
    const inner = [_][2]i16{ .{ 300, 200 }, .{ 700, 200 }, .{ 700, 800 }, .{ 300, 800 } };
    return Builder.build(gpa, 1000, &.{
        .{ .codepoint = 'I', .advance = 1000, .contours = &.{&bar} },
        .{ .codepoint = 'O', .advance = 1000, .contours = &.{ &outer, &inner } },
    });
}

test "a built font parses, maps its glyphs, and refuses junk" {
    const bytes = try testFont(t.allocator);
    defer t.allocator.free(bytes);
    const font = try parse(bytes);
    try t.expectEqual(@as(u32, 1), font.glyphIndex('I'));
    try t.expectEqual(@as(u32, 2), font.glyphIndex('O'));
    try t.expectEqual(@as(u32, 0), font.glyphIndex('Z'));
    try t.expectEqual(@as(f32, 1000), font.advance(1));
    try t.expectError(error.BadFont, parse("not a font at all"));
    try t.expectError(error.BadFont, parse(bytes[0..40]));
}

test "a glyph rasterizes with its hole and the same bytes twice" {
    const bytes = try testFont(t.allocator);
    defer t.allocator.free(bytes);
    const font = try parse(bytes);
    const a = try rasterize(t.allocator, &font, "O", 40, .{ 255, 255, 255, 255 });
    defer t.allocator.free(a.rgba);
    const b = try rasterize(t.allocator, &font, "O", 40, .{ 255, 255, 255, 255 });
    defer t.allocator.free(b.rgba);
    try t.expect(std.mem.eql(u8, a.rgba, b.rgba));
    // The ring: an edge pixel inside the outer square is set, the centre is the hole.
    const cx = a.width / 2;
    const cy = a.height / 2;
    try t.expectEqual(@as(u8, 0), a.rgba[(cy * a.width + cx) * 4 + 3]);
    const ring_x: u32 = @intFromFloat(0.15 * 40.0 + 1.0);
    try t.expect(a.rgba[(cy * a.width + ring_x) * 4 + 3] > 200);
    // Two glyphs lay out side by side, so the raster is about twice as wide.
    const two = try rasterize(t.allocator, &font, "IO", 40, .{ 255, 0, 0, 255 });
    defer t.allocator.free(two.rgba);
    try t.expect(two.width > a.width + 30);
    try t.expectApproxEqAbs(@as(f32, 80.0), measure(&font, "IO", 40), 0.01);
}
