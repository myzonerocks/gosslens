//! Pet face geometry: the crop a pet face landmark model reads, cut around the
//! body tracker's head points, and the model's flat normalized output turned
//! into frame-pixel points plus an expression reading. The dog scheme is the
//! 46-point DogFLW set, the cat scheme the 48-point CatFLW set.

const std = @import("std");
const sampler = @import("sampler");
const pet = @import("pet");

pub const dog_point_count = 46;
pub const cat_point_count = 48;
pub const max_points = 48;
/// The face models' square input side.
pub const input_side: u32 = 384;
/// The crop margin the models were trained with around the face box.
const margin: f32 = 0.1;
/// Eye-to-eye distances per face-box side, the box the body points imply.
const box_per_eye_distance: f32 = 2.6;

/// One published pet face result, the shape that crosses the C boundary.
/// Points are x, y in frame pixels, `point_count` of them in the scheme's
/// order; `expression` is the mouth opening relative to the eye distance,
/// 0 closed to 1 wide; box is the crop the points were read from. Frozen.
pub const Result = extern struct {
    frame_serial: u64,
    timestamp_us: i64,
    kind: u32,
    point_count: u32,
    presence: f32,
    expression: f32,
    box: [4]f32,
    points: [max_points * 2]f32,
};

comptime {
    std.debug.assert(@offsetOf(Result, "points") == 48);
    std.debug.assert(@sizeOf(Result) == 48 + max_points * 2 * 4);
}

/// The DogFLW points the readings use, by the scheme's own indices.
pub const dog = struct {
    pub const left_eye_inner = 16;
    pub const right_eye_inner = 17;
    pub const left_eye_outer = 18;
    pub const right_eye_outer = 19;
    pub const nose_bottom = 35;
    pub const upper_lip = 38;
    pub const lower_lip = 41;
    pub const chin = 42;
    pub const left_ear_tip = 6;
    pub const right_ear_tip = 7;
    pub const left_brow = 14;
    pub const right_brow = 15;
};

/// The CatFLW points the readings use, read off the cat model's own output
/// over the pinned subset's cats (tools/models/check_cat_face.py): one eye is
/// points 3..7 with pupil 36..38, the other 1 and 8..11 with pupil 39..41, the
/// nose and mouth 0, 2, 12..21, 44 and 45, the ears 22..26 and 27..31. Left
/// and right are the animal's own, so the image-right eye is its left.
pub const cat = struct {
    pub const left_eye_inner = 9;
    pub const right_eye_inner = 5;
    pub const left_eye_outer = 8;
    pub const right_eye_outer = 4;
    pub const nose_bottom = 16;
    pub const upper_lip = 0;
    pub const lower_lip = 2;
    pub const chin = 2;
    pub const left_ear_tip = 29;
    pub const right_ear_tip = 24;
};

/// The lip gap over the eye distance each species shows with its mouth
/// closed, taken off so a shut mouth reads near zero.
const dog_rest_ratio: f32 = 0.02;
const cat_rest_ratio: f32 = 0.12;

pub fn pointCount(kind: pet.Kind) u32 {
    return switch (kind) {
        .dog => dog_point_count,
        .cat => cat_point_count,
        .none => 0,
    };
}

/// The square crop a face model reads, from the body tracker's eye and nose
/// points: centred between them, sided by the eye distance, widened by the
/// training margin. Null while the head is not confidently tracked.
pub fn cropFromHead(head: pet.Head) sampler.Region {
    const side = @max(head.scale * box_per_eye_distance, 24.0) * (1.0 + 2.0 * margin);
    return .{ .center_x = head.center_x, .center_y = head.center_y, .side = side, .rotation = 0 };
}

/// The crop the next frame reads from the face just read: the points' bounds
/// made square, widened by the training margin on each side. Null when the
/// points collapse to nothing.
pub fn cropFromPoints(points: *const [max_points * 2]f32, count: u32) ?sampler.Region {
    const n: usize = @min(count, max_points);
    if (n < 3) return null;
    var min_x: f32 = std.math.floatMax(f32);
    var min_y: f32 = std.math.floatMax(f32);
    var max_x: f32 = -std.math.floatMax(f32);
    var max_y: f32 = -std.math.floatMax(f32);
    for (0..n) |i| {
        min_x = @min(min_x, points[i * 2]);
        max_x = @max(max_x, points[i * 2]);
        min_y = @min(min_y, points[i * 2 + 1]);
        max_y = @max(max_y, points[i * 2 + 1]);
    }
    const side = @max(max_x - min_x, max_y - min_y);
    if (side < 8) return null;
    return .{ .center_x = (min_x + max_x) * 0.5, .center_y = (min_y + max_y) * 0.5, .side = side * (1.0 + 2.0 * margin), .rotation = 0 };
}

/// Decodes the model's flat normalized points into frame pixels.
pub fn decode(flat: []const f32, count: u32, crop: sampler.Region, points: *[max_points * 2]f32) void {
    const n: usize = @min(count, max_points);
    std.debug.assert(flat.len >= n * 2);
    const origin_x = crop.center_x - crop.side * 0.5;
    const origin_y = crop.center_y - crop.side * 0.5;
    for (0..n) |i| {
        points[i * 2] = origin_x + std.math.clamp(flat[i * 2], 0.0, 1.0) * crop.side;
        points[i * 2 + 1] = origin_y + std.math.clamp(flat[i * 2 + 1], 0.0, 1.0) * crop.side;
    }
}

fn at(points: *const [max_points * 2]f32, i: usize) [2]f32 {
    return .{ points[i * 2], points[i * 2 + 1] };
}

fn dist(a: [2]f32, b: [2]f32) f32 {
    const dx = a[0] - b[0];
    const dy = a[1] - b[1];
    return @sqrt(dx * dx + dy * dy);
}

/// The mouth opening over the eye distance, 0 closed to 1 wide open.
pub fn expression(kind: pet.Kind, points: *const [max_points * 2]f32) f32 {
    const idx: struct { le: usize, re: usize, up: usize, lo: usize, rest: f32 } = switch (kind) {
        .dog => .{ .le = dog.left_eye_inner, .re = dog.right_eye_inner, .up = dog.upper_lip, .lo = dog.lower_lip, .rest = dog_rest_ratio },
        .cat => .{ .le = cat.left_eye_inner, .re = cat.right_eye_inner, .up = cat.upper_lip, .lo = cat.lower_lip, .rest = cat_rest_ratio },
        .none => return 0,
    };
    const eyes = dist(at(points, idx.le), at(points, idx.re));
    if (eyes <= 0) return 0;
    const gap = dist(at(points, idx.up), at(points, idx.lo));
    return std.math.clamp((gap / eyes - idx.rest) * 1.5, 0.0, 1.0);
}

const t = std.testing;

test "decode maps normalized points into the crop and a wide mouth reads as expression" {
    var flat: [dog_point_count * 2]f32 = @splat(0.5);
    // Eyes a tenth of the crop apart, lips a tenth apart: open mouth.
    flat[dog.left_eye_inner * 2] = 0.45;
    flat[dog.right_eye_inner * 2] = 0.55;
    flat[dog.upper_lip * 2 + 1] = 0.60;
    flat[dog.lower_lip * 2 + 1] = 0.70;
    var points: [max_points * 2]f32 = undefined;
    const crop: sampler.Region = .{ .center_x = 100, .center_y = 100, .side = 200, .rotation = 0 };
    decode(&flat, dog_point_count, crop, &points);
    try t.expectApproxEqAbs(@as(f32, 90), points[dog.left_eye_inner * 2], 0.01);
    try t.expectApproxEqAbs(@as(f32, 140), points[dog.lower_lip * 2 + 1], 0.01);
    try t.expectApproxEqAbs(@as(f32, 1.0), expression(.dog, &points), 0.001);
    flat[dog.lower_lip * 2 + 1] = 0.60;
    decode(&flat, dog_point_count, crop, &points);
    try t.expectEqual(@as(f32, 0), expression(.dog, &points));
    try t.expectEqual(@as(u32, 48), pointCount(.cat));
    const c = cropFromHead(.{ .center_x = 10, .center_y = 20, .scale = 10, .roll = 0 });
    try t.expectApproxEqAbs(@as(f32, 31.2), c.side, 0.01);
    const next = cropFromPoints(&points, dog_point_count).?;
    try t.expectApproxEqAbs(@as(f32, 100), next.center_x, 0.01);
    try t.expect(next.side > 20);
}
