//! Where a point of the picture reads from in the camera frame under the frame's
//! quarter turns (clockwise, as the frame flags count them) and mirror. The mirror
//! is the picture's, a selfie's left-right, so it flips the picture's x before the
//! turn; the turn is inverted, since the pixel written asks which source lands on it.
const std = @import("std");

pub fn sourceAt(u: f32, v: f32, quarter_turns: u32, mirror: bool) [2]f32 {
    const x = if (mirror) 1.0 - u else u;
    return switch (quarter_turns % 4) {
        1 => .{ v, 1.0 - x },
        2 => .{ 1.0 - x, 1.0 - v },
        3 => .{ 1.0 - v, x },
        else => .{ x, v },
    };
}

/// The same read for a square grid of `side` cells, by index.
pub fn sourceCell(x: usize, y: usize, side: usize, quarter_turns: u32, mirror: bool) [2]usize {
    const px = if (mirror) side - 1 - x else x;
    return switch (quarter_turns % 4) {
        1 => .{ y, side - 1 - px },
        2 => .{ side - 1 - px, side - 1 - y },
        3 => .{ side - 1 - y, px },
        else => .{ px, y },
    };
}

test "an upright frame reads itself" {
    try std.testing.expectEqual([2]f32{ 0.25, 0.75 }, sourceAt(0.25, 0.75, 0, false));
}

test "a clockwise quarter turn reads across" {
    try std.testing.expectEqual([2]f32{ 0.75, 0.75 }, sourceAt(0.25, 0.75, 1, false));
    try std.testing.expectEqual([2]f32{ 0.75, 0.25 }, sourceAt(0.25, 0.75, 2, false));
    try std.testing.expectEqual([2]f32{ 0.25, 0.25 }, sourceAt(0.25, 0.75, 3, false));
}

test "a mirror flips the picture's x, whatever the turn" {
    try std.testing.expectEqual([2]f32{ 0.75, 0.75 }, sourceAt(0.25, 0.75, 0, true));
    try std.testing.expectEqual([2]f32{ 0.75, 0.25 }, sourceAt(0.25, 0.75, 1, true));
    try std.testing.expectEqual([2]f32{ 0.25, 0.75 }, sourceAt(0.25, 0.75, 3, true));
}

test "the grid read agrees with the continuous one at every pose" {
    const side: usize = 8;
    var turns: u32 = 0;
    while (turns < 4) : (turns += 1) {
        for ([_]bool{ false, true }) |mirror| {
            for (0..side) |y| for (0..side) |x| {
                const at = sourceAt((@as(f32, @floatFromInt(x)) + 0.5) / side, (@as(f32, @floatFromInt(y)) + 0.5) / side, turns, mirror);
                const cell = sourceCell(x, y, side, turns, mirror);
                try std.testing.expectEqual(cell[0], @as(usize, @intFromFloat(at[0] * side)));
                try std.testing.expectEqual(cell[1], @as(usize, @intFromFloat(at[1] * side)));
            };
        }
    }
}
