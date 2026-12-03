//! Pet pipeline geometry: a cat or dog found by the object detector becomes the
//! square crop the animal keypoint model reads, and the model's per-axis
//! classification bins become 17 body points in frame pixels. The constants
//! mirror the pinned models' own preprocessing.

const std = @import("std");
const sampler = @import("sampler");

/// The published skeleton: the AP-10K animal scheme, in the model's order.
pub const landmark_count = 17;
/// Classification bins per axis: the crop side times the split ratio.
pub const simcc_bins = 512;
pub const simcc_split: f32 = 2.0;
/// The detector classes that count as a pet, in the detector's label order.
pub const detector_class_cat: u32 = 16;
pub const detector_class_dog: u32 = 17;

pub const Landmark = sampler.Landmark;

/// Which animal the detector found. Frozen values: they cross the C boundary.
pub const Kind = enum(u32) { none = 0, cat = 1, dog = 2 };

/// One published pet result, the shape that crosses the C boundary. Landmarks
/// are x, y in frame pixels with z zero (the model is planar); presences are
/// zero-to-one scores per point; box is the detector's x, y, width, height in
/// frame pixels. A zero landmark count means the frame held no pet. Frozen.
pub const Result = extern struct {
    frame_serial: u64,
    timestamp_us: i64,
    presence: f32,
    landmark_count: u32,
    kind: u32,
    reserved: u32,
    box: [4]f32,
    landmarks: [landmark_count * 3]f32,
    presences: [landmark_count]f32,
};

comptime {
    std.debug.assert(@offsetOf(Result, "landmarks") == 48);
    std.debug.assert(@sizeOf(Result) == 320);
}

/// Named points on the tracked animal, the model's own order, so a lens pins
/// content to an eye, the nose, or a paw. Left and right are the animal's own.
pub const Joint = enum(u32) {
    left_eye = 0,
    right_eye = 1,
    nose = 2,
    neck = 3,
    tail = 4,
    left_shoulder = 5,
    left_elbow = 6,
    left_front_paw = 7,
    right_shoulder = 8,
    right_elbow = 9,
    right_front_paw = 10,
    left_hip = 11,
    left_knee = 12,
    left_back_paw = 13,
    right_hip = 14,
    right_knee = 15,
    right_back_paw = 16,

    pub fn fromU32(value: u32) ?Joint {
        return switch (value) {
            0...16 => @fromBackingInt(@intCast(value)),
            else => null,
        };
    }
};

pub const joint_names = [landmark_count][]const u8{
    "left_eye",        "right_eye",      "nose",           "neck",           "tail",
    "left_shoulder",   "left_elbow",     "left_front_paw", "right_shoulder", "right_elbow",
    "right_front_paw", "left_hip",       "left_knee",      "left_back_paw",  "right_hip",
    "right_knee",      "right_back_paw",
};

/// The index of a joint by name, for the trigger grammar; null if unknown.
pub fn jointIndex(name: []const u8) ?u32 {
    for (joint_names, 0..) |candidate, i| {
        if (std.mem.eql(u8, candidate, name)) return @intCast(i);
    }
    return null;
}

pub fn jointPoint(landmarks: *const [landmark_count * 3]f32, joint: Joint) [3]f32 {
    const base = @as(usize, @backingInt(joint)) * 3;
    return .{ landmarks[base], landmarks[base + 1], landmarks[base + 2] };
}

pub fn kindName(kind: Kind) []const u8 {
    return switch (kind) {
        .none => "none",
        .cat => "cat",
        .dog => "dog",
    };
}

pub fn kindFromName(name: []const u8) ?Kind {
    if (std.mem.eql(u8, name, "cat")) return .cat;
    if (std.mem.eql(u8, name, "dog")) return .dog;
    return null;
}

/// The head anchor a lens hangs content on: centred between the eyes and the
/// nose, scaled by the eye distance, rolled by the eye line. Null while the
/// three face points are not all confident.
pub const Head = struct {
    center_x: f32,
    center_y: f32,
    /// Eye to eye, in frame pixels: the unit a head-anchored model scales by.
    scale: f32,
    /// Roll of the eye line in radians, positive when the animal's left eye
    /// sits lower in the image.
    roll: f32,
};

pub const head_floor: f32 = 0.3;

pub fn headAnchor(landmarks: *const [landmark_count * 3]f32, presences: *const [landmark_count]f32) ?Head {
    if (presences[0] < head_floor or presences[1] < head_floor or presences[2] < head_floor) return null;
    const le = jointPoint(landmarks, .left_eye);
    const re = jointPoint(landmarks, .right_eye);
    const nose = jointPoint(landmarks, .nose);
    const dx = le[0] - re[0];
    const dy = le[1] - re[1];
    const scale = @sqrt(dx * dx + dy * dy);
    if (scale <= 0) return null;
    return .{
        .center_x = (le[0] + re[0] + nose[0]) / 3.0,
        .center_y = (le[1] + re[1] + nose[1]) / 3.0,
        .scale = scale,
        .roll = std.math.atan2(dy, dx),
    };
}

/// How much of the detector's box the crop adds on each side, the keypoint
/// model's own padding.
const region_scale = 1.25;
/// A tracking crop never shrinks below this many pixels a side.
const min_region_side: f32 = 32.0;

/// The square crop for a detector box (x, y, width, height in frame pixels).
pub fn regionFromBox(box: [4]f32) sampler.Region {
    const side = @max(box[2], box[3]) * region_scale;
    return .{
        .center_x = box[0] + box[2] * 0.5,
        .center_y = box[1] + box[3] * 0.5,
        .side = @max(side, min_region_side),
        .rotation = 0,
    };
}

/// The next frame's crop from this frame's confident points: their bounds,
/// padded like a detection. Null when too few points are confident to bound.
pub fn regionFromLandmarks(landmarks: *const [landmark_count * 3]f32, presences: *const [landmark_count]f32, floor: f32) ?sampler.Region {
    var min_x: f32 = std.math.floatMax(f32);
    var min_y: f32 = std.math.floatMax(f32);
    var max_x: f32 = -std.math.floatMax(f32);
    var max_y: f32 = -std.math.floatMax(f32);
    var kept: usize = 0;
    for (0..landmark_count) |i| {
        if (presences[i] < floor) continue;
        kept += 1;
        min_x = @min(min_x, landmarks[i * 3]);
        max_x = @max(max_x, landmarks[i * 3]);
        min_y = @min(min_y, landmarks[i * 3 + 1]);
        max_y = @max(max_y, landmarks[i * 3 + 1]);
    }
    if (kept < 3) return null;
    return regionFromBox(.{ min_x, min_y, max_x - min_x, max_y - min_y });
}

/// Decodes the model's two classification tensors (17 x 512 each, x then y)
/// into frame-pixel landmarks and per-point scores. The bin with the highest
/// score is the coordinate, in crop pixels over the split ratio; the score is
/// the lower of the two axes' peaks.
pub fn decodeSimcc(simcc_x: []const f32, simcc_y: []const f32, crop: sampler.Region, side: f32, landmarks: *[landmark_count * 3]f32, presences: *[landmark_count]f32) void {
    std.debug.assert(simcc_x.len >= landmark_count * simcc_bins and simcc_y.len >= landmark_count * simcc_bins);
    const scale = crop.side / side;
    const half = side * 0.5;
    const cos = @cos(crop.rotation);
    const sin = @sin(crop.rotation);
    for (0..landmark_count) |i| {
        const px = peak(simcc_x[i * simcc_bins ..][0..simcc_bins]);
        const py = peak(simcc_y[i * simcc_bins ..][0..simcc_bins]);
        const cx = (@as(f32, @floatFromInt(px.index)) / simcc_split) - half;
        const cy = (@as(f32, @floatFromInt(py.index)) / simcc_split) - half;
        landmarks[i * 3] = crop.center_x + (cx * cos - cy * sin) * scale;
        landmarks[i * 3 + 1] = crop.center_y + (cx * sin + cy * cos) * scale;
        landmarks[i * 3 + 2] = 0;
        presences[i] = std.math.clamp(@min(px.value, py.value), 0.0, 1.0);
    }
}

const Peak = struct { index: usize, value: f32 };

fn peak(bins: []const f32) Peak {
    var best: Peak = .{ .index = 0, .value = bins[0] };
    for (bins[1..], 1..) |v, i| {
        if (v > best.value) best = .{ .index = i, .value = v };
    }
    return best;
}

/// The whole animal's presence from its points: the mean of the confident
/// scores, zero when fewer than three points are confident.
pub fn presenceFrom(presences: *const [landmark_count]f32, floor: f32) f32 {
    var sum: f32 = 0;
    var kept: f32 = 0;
    for (presences) |p| {
        if (p < floor) continue;
        sum += p;
        kept += 1;
    }
    if (kept < 3) return 0;
    return sum / kept;
}

/// Normalizes a unit-range rgb tensor in place to the keypoint model's input:
/// per-channel ImageNet mean and deviation over 0..255 values.
pub fn normalizeImagenet(tensor: []f32) void {
    const mean = [3]f32{ 123.675, 116.28, 103.53 };
    const dev = [3]f32{ 58.395, 57.12, 57.375 };
    var i: usize = 0;
    while (i + 3 <= tensor.len) : (i += 3) {
        inline for (0..3) |c| tensor[i + c] = (tensor[i + c] * 255.0 - mean[c]) / dev[c];
    }
}

/// The pet detector's geometry: a 320-square input, five pyramid levels from
/// stride 8 to 128, nine anchors per cell (three octaves by three aspects),
/// box regressions relative to the anchor, class logits for the detector's
/// label list. The counts are the model's; a tensor that disagrees is refused.
pub const detector_side: u32 = 320;
pub const detector_class_count: usize = 90;
pub const detector_anchor_count: usize = 19206;
const anchor_scale: f32 = 3.0;
const anchor_min_level: u32 = 3;
const anchor_max_level: u32 = 7;
const octaves = [3]f32{ 0.0, 1.0 / 3.0, 2.0 / 3.0 };
const aspects = [3][2]f32{ .{ 1.0, 1.0 }, .{ 1.4, 0.7 }, .{ 0.7, 1.4 } };

pub const Anchor = struct { cy: f32, cx: f32, h: f32, w: f32 };

/// The anchor at a flat output index, in detector input pixels: levels in
/// order, cells row-major within a level, octave outer and aspect inner.
pub fn anchorAt(index: usize) Anchor {
    var remaining = index;
    var level = anchor_min_level;
    while (level <= anchor_max_level) : (level += 1) {
        const stride: u32 = @as(u32, 1) << @intCast(level);
        const cells: usize = (detector_side + stride - 1) / stride;
        const per_level = cells * cells * 9;
        if (remaining >= per_level) {
            remaining -= per_level;
            continue;
        }
        const cell = remaining / 9;
        const slot = remaining % 9;
        const row = cell / cells;
        const col = cell % cells;
        const base = anchor_scale * @as(f32, @floatFromInt(stride)) * std.math.pow(f32, 2.0, octaves[slot / 3]);
        return .{
            .cy = (@as(f32, @floatFromInt(row)) + 0.5) * @as(f32, @floatFromInt(stride)),
            .cx = (@as(f32, @floatFromInt(col)) + 0.5) * @as(f32, @floatFromInt(stride)),
            .h = base * aspects[slot % 3][1],
            .w = base * aspects[slot % 3][0],
        };
    }
    unreachable;
}

/// One pet the detector found: its kind, its score, and its box (x, y, width,
/// height) in frame pixels.
pub const Detection = struct { kind: Kind, score: f32, box: [4]f32 };

fn sigmoid(x: f32) f32 {
    return 1.0 / (1.0 + @exp(-x));
}

/// The most confident cat or dog over the raw detector outputs (class logits
/// anchor-major, box regressions ty tx th tw), mapped from the input square
/// into frame pixels. Null below the threshold.
pub fn bestPet(scores: []const f32, boxes: []const f32, square: sampler.Region, threshold: f32) ?Detection {
    std.debug.assert(scores.len >= detector_anchor_count * detector_class_count and boxes.len >= detector_anchor_count * 4);
    var best: ?Detection = null;
    var best_logit: f32 = -std.math.inf(f32);
    for (0..detector_anchor_count) |i| {
        const cat_logit = scores[i * detector_class_count + detector_class_cat];
        const dog_logit = scores[i * detector_class_count + detector_class_dog];
        const logit = @max(cat_logit, dog_logit);
        if (logit <= best_logit) continue;
        const score = sigmoid(logit);
        if (score < threshold) continue;
        best_logit = logit;
        const a = anchorAt(i);
        const reg = boxes[i * 4 ..][0..4];
        const cy = reg[0] * a.h + a.cy;
        const cx = reg[1] * a.w + a.cx;
        const h = @exp(std.math.clamp(reg[2], -10.0, 10.0)) * a.h;
        const w = @exp(std.math.clamp(reg[3], -10.0, 10.0)) * a.w;
        const to_frame = square.side / @as(f32, @floatFromInt(detector_side));
        const left = square.center_x + (cx - w * 0.5 - @as(f32, @floatFromInt(detector_side)) * 0.5) * to_frame;
        const top = square.center_y + (cy - h * 0.5 - @as(f32, @floatFromInt(detector_side)) * 0.5) * to_frame;
        best = .{
            .kind = if (dog_logit >= cat_logit) .dog else .cat,
            .score = score,
            .box = .{ left, top, w * to_frame, h * to_frame },
        };
    }
    return best;
}

const t = std.testing;

test "simcc peaks decode to crop pixels and the lower axis score is the point's" {
    var sx: [landmark_count * simcc_bins]f32 = @splat(0);
    var sy: [landmark_count * simcc_bins]f32 = @splat(0);
    // Point 2 (the nose) peaks at bin 256 in x (crop centre) and bin 128 in y.
    sx[2 * simcc_bins + 256] = 0.9;
    sy[2 * simcc_bins + 128] = 0.6;
    var landmarks: [landmark_count * 3]f32 = undefined;
    var presences: [landmark_count]f32 = undefined;
    const crop: sampler.Region = .{ .center_x = 100, .center_y = 200, .side = 512, .rotation = 0 };
    decodeSimcc(&sx, &sy, crop, 256, &landmarks, &presences);
    try t.expectApproxEqAbs(@as(f32, 100), landmarks[6], 0.01);
    try t.expectApproxEqAbs(@as(f32, 200 - 128), landmarks[7], 0.01);
    try t.expectApproxEqAbs(@as(f32, 0.6), presences[2], 0.0001);
    try t.expectEqual(@as(f32, 0), presences[0]);
}

test "a head anchor sits between the eyes and the nose and rolls with the eye line" {
    var landmarks: [landmark_count * 3]f32 = @splat(0);
    var presences: [landmark_count]f32 = @splat(0);
    landmarks[0] = 10;
    landmarks[1] = 10;
    landmarks[3] = 0;
    landmarks[4] = 0;
    landmarks[6] = 5;
    landmarks[7] = 20;
    presences[0] = 0.9;
    presences[1] = 0.9;
    try t.expect(headAnchor(&landmarks, &presences) == null);
    presences[2] = 0.9;
    const head = headAnchor(&landmarks, &presences).?;
    try t.expectApproxEqAbs(@as(f32, 5), head.center_x, 0.01);
    try t.expectApproxEqAbs(@as(f32, 10), head.center_y, 0.01);
    try t.expectApproxEqAbs(@sqrt(@as(f32, 200)), head.scale, 0.01);
    try t.expectApproxEqAbs(std.math.pi / 4.0, head.roll, 0.01);
}

test "a box pads into a square crop and confident landmarks bound the next one" {
    const r = regionFromBox(.{ 10, 20, 40, 20 });
    try t.expectApproxEqAbs(@as(f32, 30), r.center_x, 0.01);
    try t.expectApproxEqAbs(@as(f32, 30), r.center_y, 0.01);
    try t.expectApproxEqAbs(@as(f32, 50), r.side, 0.01);
    var landmarks: [landmark_count * 3]f32 = @splat(0);
    var presences: [landmark_count]f32 = @splat(0);
    try t.expect(regionFromLandmarks(&landmarks, &presences, 0.3) == null);
    for (0..3) |i| {
        landmarks[i * 3] = @floatFromInt(i * 100);
        landmarks[i * 3 + 1] = 50;
        presences[i] = 0.8;
    }
    const next = regionFromLandmarks(&landmarks, &presences, 0.3).?;
    try t.expectApproxEqAbs(@as(f32, 100), next.center_x, 0.01);
    try t.expectApproxEqAbs(@as(f32, 250), next.side, 0.01);
    try t.expectEqual(@as(?u32, 2), jointIndex("nose"));
    try t.expectEqual(@as(?Kind, .dog), kindFromName("dog"));
    try t.expectApproxEqAbs(@as(f32, 0.8), presenceFrom(&presences, 0.3), 0.0001);
}

test "imagenet normalization maps black and white to the model's range" {
    var tensor = [_]f32{ 0, 0, 0, 1, 1, 1 };
    normalizeImagenet(&tensor);
    try t.expectApproxEqAbs(@as(f32, -123.675 / 58.395), tensor[0], 0.001);
    try t.expectApproxEqAbs(@as(f32, (255.0 - 103.53) / 57.375), tensor[5], 0.001);
}

test "the detector's anchors count out and decode a box back into the frame" {
    const first = anchorAt(0);
    try t.expectApproxEqAbs(@as(f32, 4), first.cx, 0.001);
    try t.expectApproxEqAbs(@as(f32, 24), first.w, 0.001);
    const last = anchorAt(detector_anchor_count - 1);
    try t.expect(last.cx > 300 and last.w > 300);
    var scores: [detector_anchor_count * detector_class_count]f32 = @splat(-10);
    var boxes: [detector_anchor_count * 4]f32 = @splat(0);
    // Anchor 0 is a 24-pixel square at (4, 4): a dog there with no regression.
    scores[detector_class_dog] = 2.0;
    const square: sampler.Region = .{ .center_x = 160, .center_y = 160, .side = 320, .rotation = 0 };
    const found = bestPet(&scores, &boxes, square, 0.5).?;
    try t.expectEqual(Kind.dog, found.kind);
    try t.expectApproxEqAbs(@as(f32, -8), found.box[0], 0.01);
    try t.expectApproxEqAbs(@as(f32, 24), found.box[2], 0.01);
    try t.expect(bestPet(&scores, &boxes, square, 0.9) == null);
}
