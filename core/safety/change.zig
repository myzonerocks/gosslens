//! Where a picture changed, not just whether it did: a consumer inspecting a
//! structure or a shoreline needs the part that moved, not the frame. This is
//! arithmetic over two sampled grids, so no model, no licence, and the same
//! answer on every target.

const std = @import("std");
const evidence = @import("evidence.zig");
const taxonomy = @import("taxonomy.zig");
const quality = @import("quality.zig");

/// How many cells a side the picture is divided into for localising. Eight is
/// coarse enough to be stable against noise and fine enough to point at a
/// quarter of a wall rather than at the wall.
pub const tiles = 8;

/// One tile's reading. Two numbers, not one: `amount` saturates where the
/// whole-frame reading does so a score means the same at both scales, and
/// `mean` is the unsaturated difference, because once two tiles saturate a
/// score can no longer say which moved more and that is the question.
pub const Tile = struct {
    region: evidence.Region,
    amount: f32,
    mean: f32,
};

/// How much each tile changed between two sampled grids. The grid is the one
/// the quality reading already produces, so localising costs nothing a frame
/// was not already paying.
pub fn tileChange(
    before: *const [quality.grid * quality.grid]u8,
    after: *const [quality.grid * quality.grid]u8,
    out: *[tiles * tiles]Tile,
) void {
    const side = quality.grid / tiles;
    const span: f32 = 1.0 / @as(f32, @floatFromInt(tiles));
    for (0..tiles) |ty| {
        for (0..tiles) |tx| {
            var total: u32 = 0;
            for (0..side) |y| {
                const row = (ty * side + y) * quality.grid + tx * side;
                for (0..side) |x| {
                    total += @abs(@as(i32, before[row + x]) - @as(i32, after[row + x]));
                }
            }
            const cells: f32 = @floatFromInt(side * side);
            const mean = @as(f32, @floatFromInt(total)) / cells;
            out[ty * tiles + tx] = .{
                .region = .{
                    .x = @as(f32, @floatFromInt(tx)) * span,
                    .y = @as(f32, @floatFromInt(ty)) * span,
                    .w = span,
                    .h = span,
                },
                .amount = std.math.clamp(mean / 64.0, 0, 1),
                .mean = mean,
            };
        }
    }
}

/// The tile that changed most, or null when nothing reached the threshold.
pub fn worst(all: *const [tiles * tiles]Tile, threshold: f32) ?Tile {
    if (!(threshold > 0)) return null;
    var best: ?Tile = null;
    for (all) |tile| {
        if (!(tile.amount >= threshold)) continue;
        if (best == null or tile.mean > best.?.mean) best = tile;
    }
    return best;
}

/// How many tiles changed, which is what separates something moving in a frame
/// from the whole frame moving. One tile is a thing; most of them is a camera.
pub fn spread(all: *const [tiles * tiles]Tile, threshold: f32) u32 {
    if (!(threshold > 0)) return 0;
    var count: u32 = 0;
    for (all) |tile| {
        if (tile.amount >= threshold) count += 1;
    }
    return count;
}

/// An observation localising the change to where it happened, so a consumer
/// reads a region rather than a whole frame. Nothing when no tile reached the
/// threshold, and nothing when most of the frame changed, because that is the
/// camera moving and the whole-frame reading already says so.
pub fn observe(
    all: *const [tiles * tiles]Tile,
    threshold: f32,
    start_us: i64,
    end_us: i64,
) ?evidence.Observation {
    const changed = spread(all, threshold);
    if (changed == 0) return null;
    if (changed * 2 > tiles * tiles) return null;
    const tile = worst(all, threshold) orelse return null;
    const category = taxonomy.byName("temporal.scene_change") orelse return null;
    return .{
        .category = category.id,
        .score = tile.amount,
        .calibration = .raw,
        .region = tile.region,
        .start_us = start_us,
        .end_us = end_us,
    };
}

const t = std.testing;

fn flatGrid(value: u8) [quality.grid * quality.grid]u8 {
    return @splat(value);
}

fn paintTile(g: *[quality.grid * quality.grid]u8, tx: usize, ty: usize, value: u8) void {
    const side = quality.grid / tiles;
    for (0..side) |y| {
        const row = (ty * side + y) * quality.grid + tx * side;
        for (0..side) |x| g[row + x] = value;
    }
}

test "a still picture changes nowhere" {
    const before = flatGrid(60);
    const after = flatGrid(60);
    var all: [tiles * tiles]Tile = undefined;
    tileChange(&before, &after, &all);
    for (all) |tile| try t.expectEqual(@as(f32, 0), tile.amount);
    try t.expectEqual(@as(u32, 0), spread(&all, 0.2));
    try t.expect(observe(&all, 0.2, 0, 0) == null);
}

test "one corner changing is localised to that corner" {
    const before = flatGrid(40);
    var after = flatGrid(40);
    paintTile(&after, 7, 7, 240);
    var all: [tiles * tiles]Tile = undefined;
    tileChange(&before, &after, &all);
    try t.expectEqual(@as(u32, 1), spread(&all, 0.2));
    const o = observe(&all, 0.2, 10, 20).?;
    try t.expect(o.valid());
    // The last tile of the last row, which is the bottom right eighth.
    try t.expectApproxEqAbs(@as(f32, 0.875), o.region.x, 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.875), o.region.y, 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.125), o.region.w, 0.0001);
    try t.expectEqual(@as(i64, 20), o.end_us);
    // Every other tile is untouched, which is the whole point of localising.
    var quiet: u32 = 0;
    for (all) |tile| {
        if (tile.amount == 0) quiet += 1;
    }
    try t.expectEqual(@as(u32, tiles * tiles - 1), quiet);
}

test "the tile that moved most is reported even when both saturate" {
    const before = flatGrid(40);
    var after = flatGrid(40);
    paintTile(&after, 1, 1, 120);
    paintTile(&after, 5, 2, 250);
    var all: [tiles * tiles]Tile = undefined;
    tileChange(&before, &after, &all);
    try t.expectEqual(@as(u32, 2), spread(&all, 0.2));
    // Both tiles saturate the reported score, so ordering has to read the
    // unsaturated difference or it would simply return whichever came first.
    try t.expectEqual(@as(f32, 1), all[1 * tiles + 1].amount);
    try t.expectEqual(@as(f32, 1), all[2 * tiles + 5].amount);
    const o = observe(&all, 0.2, 0, 0).?;
    try t.expectApproxEqAbs(@as(f32, 0.625), o.region.x, 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.25), o.region.y, 0.0001);
}

test "a whole frame changing is the camera, and localises to nothing" {
    const before = flatGrid(20);
    const after = flatGrid(220);
    var all: [tiles * tiles]Tile = undefined;
    tileChange(&before, &after, &all);
    try t.expectEqual(@as(u32, tiles * tiles), spread(&all, 0.2));
    // Most of the frame moving is not a region worth pointing at, and the
    // whole-frame reading already says the scene changed.
    try t.expect(observe(&all, 0.2, 0, 0) == null);
}

test "a threshold of zero reports nothing rather than everything" {
    const before = flatGrid(20);
    var after = flatGrid(20);
    paintTile(&after, 0, 0, 220);
    var all: [tiles * tiles]Tile = undefined;
    tileChange(&before, &after, &all);
    try t.expectEqual(@as(u32, 0), spread(&all, 0));
    try t.expect(worst(&all, 0) == null);
    try t.expect(observe(&all, 0, 0, 0) == null);
}
