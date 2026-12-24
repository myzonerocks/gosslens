//! A scanline polygon filler with anti-aliased coverage, shared by vector
//! shapes and TrueType glyphs: flattened contours in pixel space, several
//! sub-scanlines per row, spans with fractional ends, so an edge lands as a
//! graded pixel rather than a stair. Non-zero or even-odd winding.

const std = @import("std");

pub const Point = struct { x: f32, y: f32 };

/// A closed polyline; the last point joins back to the first.
pub const Contour = []const Point;

pub const FillRule = enum { non_zero, even_odd };

/// The coverage map one fill produces: one byte per pixel, 0 clear to 255 full.
pub const Coverage = struct {
    data: []u8,
    width: u32,
    height: u32,

    pub fn deinit(self: *Coverage, gpa: std.mem.Allocator) void {
        gpa.free(self.data);
        self.* = undefined;
    }
};

/// Sub-scanlines per pixel row; coverage resolves to this many vertical steps.
const samples: u32 = 4;
/// Contours past this many points in total are refused, so a hostile path
/// cannot ask for unbounded work.
pub const max_points: usize = 1 << 16;

const Crossing = struct { x: f32, dir: i8 };

fn lessX(_: void, a: Crossing, b: Crossing) bool {
    return a.x < b.x;
}

/// Fills `contours` into a fresh coverage map of width x height, allocating
/// the map and a crossing scratch sized to the contours once. Points outside
/// the map clip against it. Null on an empty or oversized path.
pub fn fill(gpa: std.mem.Allocator, contours: []const Contour, width: u32, height: u32, rule: FillRule) !?Coverage {
    var total: usize = 0;
    for (contours) |c| total += c.len;
    if (total < 3 or total > max_points or width == 0 or height == 0) return null;
    const data = try gpa.alloc(u8, @as(usize, width) * height);
    errdefer gpa.free(data);
    @memset(data, 0);
    // Each sub-scanline crosses each edge at most once.
    const scratch = try gpa.alloc(Crossing, total);
    defer gpa.free(scratch);
    const accum = try gpa.alloc(f32, width);
    defer gpa.free(accum);

    const step: f32 = 1.0 / @as(f32, @floatFromInt(samples));
    const fw: f32 = @floatFromInt(width);
    for (0..height) |row| {
        @memset(accum, 0);
        var any = false;
        for (0..samples) |si| {
            const sy = @as(f32, @floatFromInt(row)) + (@as(f32, @floatFromInt(si)) + 0.5) * step;
            var n: usize = 0;
            for (contours) |c| {
                if (c.len < 2) continue;
                for (c, 0..) |a, i| {
                    const b = c[(i + 1) % c.len];
                    if (!(std.math.isFinite(a.x) and std.math.isFinite(a.y) and std.math.isFinite(b.x) and std.math.isFinite(b.y))) continue;
                    if (a.y == b.y) continue;
                    const top = @min(a.y, b.y);
                    const bottom = @max(a.y, b.y);
                    if (sy < top or sy >= bottom) continue;
                    const frac = (sy - a.y) / (b.y - a.y);
                    scratch[n] = .{ .x = a.x + (b.x - a.x) * frac, .dir = if (b.y > a.y) 1 else -1 };
                    n += 1;
                }
            }
            if (n < 2) continue;
            std.sort.insertion(Crossing, scratch[0..n], {}, lessX);
            var winding: i32 = 0;
            for (scratch[0..n], 0..) |cr, i| {
                const before = winding;
                winding += cr.dir;
                const inside_before = switch (rule) {
                    .non_zero => before != 0,
                    .even_odd => @mod(before, 2) != 0,
                };
                const inside_after = switch (rule) {
                    .non_zero => winding != 0,
                    .even_odd => @mod(winding, 2) != 0,
                };
                if (inside_after and !inside_before and i + 1 < n) {
                    // A span opens here and closes at the next crossing that
                    // takes the winding back out; walk to it.
                    var w = winding;
                    var j = i + 1;
                    var close_x = scratch[j].x;
                    while (j < n) : (j += 1) {
                        w += scratch[j].dir;
                        close_x = scratch[j].x;
                        const inside = switch (rule) {
                            .non_zero => w != 0,
                            .even_odd => @mod(w, 2) != 0,
                        };
                        if (!inside) break;
                    }
                    addSpan(accum, @max(cr.x, 0), @min(close_x, fw), step);
                    any = true;
                }
            }
        }
        if (!any) continue;
        const out = data[row * width ..][0..width];
        for (out, accum) |*o, a| o.* = @intFromFloat(std.math.clamp(a, 0.0, 1.0) * 255.0 + 0.5);
    }
    return .{ .data = data, .width = width, .height = height };
}

/// Adds `weight` coverage over [x0, x1) with fractional ends.
fn addSpan(accum: []f32, x0: f32, x1: f32, weight: f32) void {
    if (!(x1 > x0)) return;
    const w: f32 = @floatFromInt(accum.len);
    const a = std.math.clamp(x0, 0, w);
    const b = std.math.clamp(x1, 0, w);
    if (!(b > a)) return;
    const ia: usize = @intFromFloat(@floor(a));
    const ib: usize = @intFromFloat(@floor(b));
    if (ia == ib) {
        accum[ia] += (b - a) * weight;
        return;
    }
    accum[ia] += (@as(f32, @floatFromInt(ia + 1)) - a) * weight;
    var x = ia + 1;
    while (x < ib and x < accum.len) : (x += 1) accum[x] += weight;
    if (ib < accum.len) accum[ib] += (b - @as(f32, @floatFromInt(ib))) * weight;
}

/// Flattens a quadratic Bezier from `p0` through control `c` to `p1` into
/// `out`, appending the points after p0 (p0 is already in the contour). The
/// segment count follows the control point's distance from the chord so a
/// tight curve gets more pieces and a flat one fewer, capped for safety.
pub fn flattenQuad(out: *std.ArrayList(Point), gpa: std.mem.Allocator, p0: Point, c: Point, p1: Point) !void {
    const mid_x = (p0.x + p1.x) * 0.5;
    const mid_y = (p0.y + p1.y) * 0.5;
    const dev = @sqrt((c.x - mid_x) * (c.x - mid_x) + (c.y - mid_y) * (c.y - mid_y));
    const n: usize = @intFromFloat(std.math.clamp(@ceil(@sqrt(dev * 2.0)), 1.0, 24.0));
    for (1..n + 1) |i| {
        const tp = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
        const u = 1.0 - tp;
        try out.append(gpa, .{
            .x = u * u * p0.x + 2.0 * u * tp * c.x + tp * tp * p1.x,
            .y = u * u * p0.y + 2.0 * u * tp * c.y + tp * tp * p1.y,
        });
    }
}

/// Flattens a cubic Bezier the same way, from p0 through c1 and c2 to p1.
pub fn flattenCubic(out: *std.ArrayList(Point), gpa: std.mem.Allocator, p0: Point, c1: Point, c2: Point, p1: Point) !void {
    const d1 = @sqrt((c1.x - p0.x) * (c1.x - p0.x) + (c1.y - p0.y) * (c1.y - p0.y));
    const d2 = @sqrt((c2.x - c1.x) * (c2.x - c1.x) + (c2.y - c1.y) * (c2.y - c1.y));
    const d3 = @sqrt((p1.x - c2.x) * (p1.x - c2.x) + (p1.y - c2.y) * (p1.y - c2.y));
    const n: usize = @intFromFloat(std.math.clamp(@ceil(@sqrt((d1 + d2 + d3) * 1.5)), 1.0, 32.0));
    for (1..n + 1) |i| {
        const tp = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
        const u = 1.0 - tp;
        const b0 = u * u * u;
        const b1 = 3.0 * u * u * tp;
        const b2 = 3.0 * u * tp * tp;
        const b3 = tp * tp * tp;
        try out.append(gpa, .{
            .x = b0 * p0.x + b1 * c1.x + b2 * c2.x + b3 * p1.x,
            .y = b0 * p0.y + b1 * c1.y + b2 * c2.y + b3 * p1.y,
        });
    }
}

/// Composites a coverage map as a solid colour into an RGBA buffer of the same
/// size, over whatever is there (straight alpha).
pub fn paint(cov: Coverage, rgba: []u8, color: [4]u8) void {
    const n = @as(usize, cov.width) * cov.height;
    for (0..n) |i| {
        const c = cov.data[i];
        if (c == 0) continue;
        const a: u32 = (@as(u32, c) * color[3]) / 255;
        const dst = rgba[i * 4 ..][0..4];
        const inv = 255 - a;
        dst[0] = @intCast((@as(u32, color[0]) * a + @as(u32, dst[0]) * inv) / 255);
        dst[1] = @intCast((@as(u32, color[1]) * a + @as(u32, dst[1]) * inv) / 255);
        dst[2] = @intCast((@as(u32, color[2]) * a + @as(u32, dst[2]) * inv) / 255);
        dst[3] = @intCast(@min(255, @as(u32, dst[3]) + a - (@as(u32, dst[3]) * a) / 255));
    }
}

/// A colour that changes across the frame, which is what a gradient paints
/// with: the ramp's own ends in the same coordinates the coverage is in, and
/// the stops between them.
pub const Ramp = struct {
    pub const Stop = struct { offset: f32, color: [4]u8 };
    /// A linear ramp runs from `from` to `to`; a radial one runs out from
    /// `from` to the radius in `to[0]`.
    radial: bool = false,
    from: [2]f32,
    to: [2]f32,
    stops: []const Stop,

    fn at(self: Ramp, x: f32, y: f32) [4]u8 {
        if (self.stops.len == 0) return .{ 0, 0, 0, 0 };
        const position = if (self.radial) blk: {
            const radius = @max(self.to[0], 0.000001);
            break :blk @sqrt((x - self.from[0]) * (x - self.from[0]) + (y - self.from[1]) * (y - self.from[1])) / radius;
        } else blk: {
            const dx = self.to[0] - self.from[0];
            const dy = self.to[1] - self.from[1];
            const length = dx * dx + dy * dy;
            if (length <= 0.000001) break :blk 0;
            break :blk ((x - self.from[0]) * dx + (y - self.from[1]) * dy) / length;
        };
        const held = std.math.clamp(position, 0, 1);
        if (held <= self.stops[0].offset) return self.stops[0].color;
        for (1..self.stops.len) |index| {
            const left = self.stops[index - 1];
            const right = self.stops[index];
            if (held > right.offset) continue;
            const span = right.offset - left.offset;
            const fraction = if (span <= 0) 0 else (held - left.offset) / span;
            var out: [4]u8 = undefined;
            for (0..4) |channel| {
                const a: f32 = @floatFromInt(left.color[channel]);
                const b: f32 = @floatFromInt(right.color[channel]);
                out[channel] = @intFromFloat(@round(std.math.clamp(a + (b - a) * fraction, 0, 255)));
            }
            return out;
        }
        return self.stops[self.stops.len - 1].color;
    }
};

/// Paints coverage with a colour that changes across the frame rather than one
/// colour everywhere, which is what a drawing's own gradient asks for.
pub fn paintRamp(cov: Coverage, rgba: []u8, ramp: Ramp) void {
    for (0..cov.height) |row| {
        for (0..cov.width) |column| {
            const index = row * cov.width + column;
            const c = cov.data[index];
            if (c == 0) continue;
            const color = ramp.at(@floatFromInt(column), @floatFromInt(row));
            const a: u32 = (@as(u32, c) * color[3]) / 255;
            if (a == 0) continue;
            const dst = rgba[index * 4 ..][0..4];
            const inv = 255 - a;
            dst[0] = @intCast((@as(u32, color[0]) * a + @as(u32, dst[0]) * inv) / 255);
            dst[1] = @intCast((@as(u32, color[1]) * a + @as(u32, dst[1]) * inv) / 255);
            dst[2] = @intCast((@as(u32, color[2]) * a + @as(u32, dst[2]) * inv) / 255);
            dst[3] = @intCast(@min(255, @as(u32, dst[3]) + a - (@as(u32, dst[3]) * a) / 255));
        }
    }
}

/// Offsets every point of a contour outward along the average of its edge
/// normals by `half_width`, so a closed shape gets a stroke band when the
/// outset and the original are filled even-odd together. Appends to `out`.
pub fn outset(out: *std.ArrayList(Point), gpa: std.mem.Allocator, contour: Contour, half_width: f32) !void {
    const n = contour.len;
    if (n < 3) return;
    // The contour's orientation decides which side is outward.
    var area: f32 = 0;
    for (contour, 0..) |p, i| {
        const q = contour[(i + 1) % n];
        area += p.x * q.y - q.x * p.y;
    }
    const sign: f32 = if (area >= 0) 1 else -1;
    for (contour, 0..) |p, i| {
        const prev = contour[(i + n - 1) % n];
        const next = contour[(i + 1) % n];
        var nx = (p.y - prev.y) + (next.y - p.y);
        var ny = -((p.x - prev.x) + (next.x - p.x));
        const len = @sqrt(nx * nx + ny * ny);
        if (len > 1e-6) {
            nx /= len;
            ny /= len;
        }
        try out.append(gpa, .{ .x = p.x + nx * half_width * sign, .y = p.y + ny * half_width * sign });
    }
}

const t = std.testing;

test "a square fills its interior fully and its exterior not at all, edges graded" {
    const square = [_]Point{ .{ .x = 2, .y = 2 }, .{ .x = 6, .y = 2 }, .{ .x = 6, .y = 6 }, .{ .x = 2, .y = 6 } };
    var cov = (try fill(t.allocator, &.{&square}, 8, 8, .non_zero)).?;
    defer cov.deinit(t.allocator);
    try t.expectEqual(@as(u8, 255), cov.data[3 * 8 + 3]);
    try t.expectEqual(@as(u8, 0), cov.data[0]);
    try t.expectEqual(@as(u8, 0), cov.data[7 * 8 + 7]);
    const half = [_]Point{ .{ .x = 2.5, .y = 2 }, .{ .x = 6, .y = 2 }, .{ .x = 6, .y = 6 }, .{ .x = 2.5, .y = 6 } };
    var cov2 = (try fill(t.allocator, &.{&half}, 8, 8, .non_zero)).?;
    defer cov2.deinit(t.allocator);
    try t.expect(cov2.data[3 * 8 + 2] > 100 and cov2.data[3 * 8 + 2] < 160);
}

test "even-odd leaves a hole where non-zero fills it" {
    const outer = [_]Point{ .{ .x = 1, .y = 1 }, .{ .x = 9, .y = 1 }, .{ .x = 9, .y = 9 }, .{ .x = 1, .y = 9 } };
    const inner = [_]Point{ .{ .x = 3, .y = 3 }, .{ .x = 7, .y = 3 }, .{ .x = 7, .y = 7 }, .{ .x = 3, .y = 7 } };
    var eo = (try fill(t.allocator, &.{ &outer, &inner }, 10, 10, .even_odd)).?;
    defer eo.deinit(t.allocator);
    var nz = (try fill(t.allocator, &.{ &outer, &inner }, 10, 10, .non_zero)).?;
    defer nz.deinit(t.allocator);
    try t.expectEqual(@as(u8, 0), eo.data[5 * 10 + 5]);
    try t.expectEqual(@as(u8, 255), eo.data[2 * 10 + 2]);
    try t.expectEqual(@as(u8, 255), nz.data[5 * 10 + 5]);
    // The hole drawn the other way round is a hole under non-zero too.
    const inner_rev = [_]Point{ .{ .x = 3, .y = 3 }, .{ .x = 3, .y = 7 }, .{ .x = 7, .y = 7 }, .{ .x = 7, .y = 3 } };
    var nz2 = (try fill(t.allocator, &.{ &outer, &inner_rev }, 10, 10, .non_zero)).?;
    defer nz2.deinit(t.allocator);
    try t.expectEqual(@as(u8, 0), nz2.data[5 * 10 + 5]);
}

test "curves flatten into more pieces when they bend more, and a stroke outsets" {
    var pts: std.ArrayList(Point) = .empty;
    defer pts.deinit(t.allocator);
    try flattenQuad(&pts, t.allocator, .{ .x = 0, .y = 0 }, .{ .x = 50, .y = 80 }, .{ .x = 100, .y = 0 });
    const bent = pts.items.len;
    pts.clearRetainingCapacity();
    try flattenQuad(&pts, t.allocator, .{ .x = 0, .y = 0 }, .{ .x = 50, .y = 1 }, .{ .x = 100, .y = 0 });
    try t.expect(bent > pts.items.len);
    pts.clearRetainingCapacity();
    try flattenCubic(&pts, t.allocator, .{ .x = 0, .y = 0 }, .{ .x = 0, .y = 60 }, .{ .x = 100, .y = 60 }, .{ .x = 100, .y = 0 });
    try t.expectApproxEqAbs(@as(f32, 100.0), pts.items[pts.items.len - 1].x, 0.01);
    const square = [_]Point{ .{ .x = 2, .y = 2 }, .{ .x = 6, .y = 2 }, .{ .x = 6, .y = 6 }, .{ .x = 2, .y = 6 } };
    pts.clearRetainingCapacity();
    try outset(&pts, t.allocator, &square, 1.0);
    try t.expect(pts.items[0].x < 2 and pts.items[0].y < 2);
    try t.expect(pts.items[2].x > 6 and pts.items[2].y > 6);
}

test "paint composites coverage as colour over the buffer and refuses an oversized path" {
    const square = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 4, .y = 0 }, .{ .x = 4, .y = 4 }, .{ .x = 0, .y = 4 } };
    var cov = (try fill(t.allocator, &.{&square}, 4, 4, .non_zero)).?;
    defer cov.deinit(t.allocator);
    var rgba: [4 * 4 * 4]u8 = @splat(0);
    paint(cov, &rgba, .{ 255, 0, 0, 255 });
    try t.expectEqual(@as(u8, 255), rgba[0]);
    try t.expectEqual(@as(u8, 255), rgba[3]);
    const two = [_]Point{ .{ .x = 0, .y = 0 }, .{ .x = 1, .y = 1 } };
    try t.expectEqual(@as(?Coverage, null), try fill(t.allocator, &.{&two}, 4, 4, .non_zero));
}

test "a ramp reads its colour where the drawing says it changes" {
    const stops = [_]Ramp.Stop{
        .{ .offset = 0, .color = .{ 255, 0, 0, 255 } },
        .{ .offset = 1, .color = .{ 0, 0, 255, 255 } },
    };
    const ramp: Ramp = .{ .from = .{ 0, 0 }, .to = .{ 100, 0 }, .stops = &stops };
    try std.testing.expectEqual(@as(u8, 255), ramp.at(0, 0)[0]);
    try std.testing.expectEqual(@as(u8, 255), ramp.at(100, 0)[2]);
    const middle = ramp.at(50, 0);
    try std.testing.expect(middle[0] > 100 and middle[0] < 160);
    try std.testing.expect(middle[2] > 100 and middle[2] < 160);
    // Past either end the ramp holds its own ends rather than running on.
    try std.testing.expectEqual(@as(u8, 255), ramp.at(-50, 0)[0]);
    try std.testing.expectEqual(@as(u8, 255), ramp.at(400, 0)[2]);

    // A radial ramp runs out from its centre to its radius.
    const radial: Ramp = .{ .radial = true, .from = .{ 50, 50 }, .to = .{ 50, 0 }, .stops = &stops };
    try std.testing.expectEqual(@as(u8, 255), radial.at(50, 50)[0]);
    try std.testing.expectEqual(@as(u8, 255), radial.at(100, 50)[2]);
}
