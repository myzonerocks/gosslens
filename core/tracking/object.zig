//! Object tracking geometry: the pinned object detector's raw outputs become
//! boxes with class scores, the boxes are suppressed against each other, and a
//! short-memory tracker hands each surviving box a persistent id across
//! frames by overlap. The detector's anchor grid is the pet module's.

const std = @import("std");
const sampler = @import("sampler");
const pet = @import("pet");

/// The most objects a result carries.
pub const max_objects = 8;
/// The detector's label list, in its own order; "" marks an unused slot.
pub const class_names = [pet.detector_class_count][]const u8{
    "person",       "bicycle",      "car",           "motorcycle",    "airplane", "bus",        "train",        "truck",      "boat",         "traffic light",
    "fire hydrant", "",             "stop sign",     "parking meter", "bench",    "bird",       "cat",          "dog",        "horse",        "sheep",
    "cow",          "elephant",     "bear",          "zebra",         "giraffe",  "",           "backpack",     "umbrella",   "",             "",
    "handbag",      "tie",          "suitcase",      "frisbee",       "skis",     "snowboard",  "sports ball",  "kite",       "baseball bat", "baseball glove",
    "skateboard",   "surfboard",    "tennis racket", "bottle",        "",         "wine glass", "cup",          "fork",       "knife",        "spoon",
    "bowl",         "banana",       "apple",         "sandwich",      "orange",   "broccoli",   "carrot",       "hot dog",    "pizza",        "donut",
    "cake",         "chair",        "couch",         "potted plant",  "bed",      "",           "dining table", "",           "",             "toilet",
    "",             "tv",           "laptop",        "mouse",         "remote",   "keyboard",   "cell phone",   "microwave",  "oven",         "toaster",
    "sink",         "refrigerator", "",              "book",          "clock",    "vase",       "scissors",     "teddy bear", "hair drier",   "toothbrush",
};

/// The index of a class by name, for the trigger grammar; null if unknown.
pub fn classIndex(name: []const u8) ?u32 {
    for (class_names, 0..) |candidate, i| {
        if (candidate.len > 0 and std.mem.eql(u8, candidate, name)) return @intCast(i);
    }
    return null;
}

pub fn className(class: u32) []const u8 {
    return if (class < class_names.len) class_names[class] else "";
}

/// One tracked object as it crosses the C boundary: a persistent id, the
/// detector class, its score, and the box as x, y, width, height in frame
/// pixels. Frozen layout.
pub const Object = extern struct {
    id: u32,
    class: u32,
    score: f32,
    reserved: f32,
    box: [4]f32,
};

/// One published tracking result. A zero count means the frame held nothing
/// above the threshold. Frozen layout.
pub const Result = extern struct {
    frame_serial: u64,
    timestamp_us: i64,
    count: u32,
    reserved: u32,
    objects: [max_objects]Object,
};

comptime {
    std.debug.assert(@sizeOf(Object) == 32);
    std.debug.assert(@offsetOf(Result, "objects") == 24);
    std.debug.assert(@sizeOf(Result) == 24 + max_objects * 32);
}

pub const Detection = struct { class: u32, score: f32, box: [4]f32 };

fn sigmoid(x: f32) f32 {
    return 1.0 / (1.0 + @exp(-x));
}

fn iou(a: [4]f32, b: [4]f32) f32 {
    const x0 = @max(a[0], b[0]);
    const y0 = @max(a[1], b[1]);
    const x1 = @min(a[0] + a[2], b[0] + b[2]);
    const y1 = @min(a[1] + a[3], b[1] + b[3]);
    const inter = @max(x1 - x0, 0) * @max(y1 - y0, 0);
    const union_area = a[2] * a[3] + b[2] * b[3] - inter;
    return if (union_area <= 0) 0 else inter / union_area;
}

/// Decodes every anchor's best class above `threshold` into frame-pixel boxes,
/// suppresses overlapping boxes of the same class (IoU over `nms`), and keeps
/// the `out.len` most confident. Returns the kept slice.
pub fn decode(scores: []const f32, boxes: []const f32, square: sampler.Region, threshold: f32, nms: f32, out: []Detection) []Detection {
    std.debug.assert(scores.len >= pet.detector_anchor_count * pet.detector_class_count and boxes.len >= pet.detector_anchor_count * 4);
    // Pass one: the best class per anchor above the threshold, into a bounded
    // candidate list kept sorted by score so the strongest are never dropped.
    const cap = 64;
    var cands: [cap]Detection = undefined;
    var n: usize = 0;
    const side: f32 = @floatFromInt(pet.detector_side);
    const to_frame = square.side / side;
    for (0..pet.detector_anchor_count) |i| {
        var best_class: u32 = 0;
        var best_logit: f32 = -std.math.inf(f32);
        const row = scores[i * pet.detector_class_count ..][0..pet.detector_class_count];
        for (row, 0..) |logit, ci| {
            if (class_names[ci].len == 0) continue;
            if (logit > best_logit) {
                best_logit = logit;
                best_class = @intCast(ci);
            }
        }
        const score = sigmoid(best_logit);
        if (score < threshold) continue;
        if (n == cap and score <= cands[cap - 1].score) continue;
        const a = pet.anchorAt(i);
        const reg = boxes[i * 4 ..][0..4];
        const cy = reg[0] * a.h + a.cy;
        const cx = reg[1] * a.w + a.cx;
        const h = @exp(std.math.clamp(reg[2], -10.0, 10.0)) * a.h;
        const w = @exp(std.math.clamp(reg[3], -10.0, 10.0)) * a.w;
        const det: Detection = .{ .class = best_class, .score = score, .box = .{
            square.center_x + (cx - w * 0.5 - side * 0.5) * to_frame,
            square.center_y + (cy - h * 0.5 - side * 0.5) * to_frame,
            w * to_frame,
            h * to_frame,
        } };
        // Insert sorted descending by score.
        var at: usize = if (n < cap) n else cap - 1;
        while (at > 0 and cands[at - 1].score < score) : (at -= 1) {
            if (at < cap) cands[at] = cands[at - 1];
        }
        cands[at] = det;
        if (n < cap) n += 1;
    }
    // Pass two: non-maximum suppression within a class, strongest first.
    var kept: usize = 0;
    for (cands[0..n]) |cand| {
        if (kept == out.len) break;
        var suppressed = false;
        for (out[0..kept]) |k| {
            if (k.class == cand.class and iou(k.box, cand.box) > nms) {
                suppressed = true;
                break;
            }
        }
        if (!suppressed) {
            out[kept] = cand;
            kept += 1;
        }
    }
    return out[0..kept];
}

/// Persistent ids across frames: a detection takes the id of the live track
/// of its class it overlaps most (IoU above `match`), else a new id; a track
/// unseen for `max_age` frames is forgotten.
pub const Tracker = struct {
    const Track = struct { id: u32, class: u32, box: [4]f32, age: u32 };
    tracks: [max_objects * 2]Track = undefined,
    count: usize = 0,
    next_id: u32 = 1,
    match: f32 = 0.3,
    max_age: u32 = 15,

    pub fn reset(self: *Tracker) void {
        self.count = 0;
    }

    /// Assigns ids to `dets` in place of their order, writing `out[i].id`, and
    /// ages out the tracks the frame did not see.
    pub fn assign(self: *Tracker, dets: []const Detection, out: []Object) void {
        var claimed: [max_objects * 2]bool = @splat(false);
        for (dets, 0..) |d, di| {
            var best: ?usize = null;
            var best_iou: f32 = self.match;
            for (self.tracks[0..self.count], 0..) |tr, ti| {
                if (claimed[ti] or tr.class != d.class) continue;
                const o = iou(tr.box, d.box);
                if (o > best_iou) {
                    best_iou = o;
                    best = ti;
                }
            }
            var id: u32 = undefined;
            if (best) |ti| {
                claimed[ti] = true;
                self.tracks[ti].box = d.box;
                self.tracks[ti].age = 0;
                id = self.tracks[ti].id;
            } else {
                id = self.next_id;
                self.next_id +%= 1;
                if (self.next_id == 0) self.next_id = 1;
                if (self.count < self.tracks.len) {
                    self.tracks[self.count] = .{ .id = id, .class = d.class, .box = d.box, .age = 0 };
                    claimed[self.count] = true;
                    self.count += 1;
                }
            }
            out[di] = .{ .id = id, .class = d.class, .score = d.score, .reserved = 0, .box = d.box };
        }
        // Age the unseen, dropping the stale, compacting in place.
        var w: usize = 0;
        for (0..self.count) |ti| {
            var tr = self.tracks[ti];
            if (!claimed[ti]) tr.age += 1;
            if (tr.age <= self.max_age) {
                self.tracks[w] = tr;
                w += 1;
            }
        }
        self.count = w;
    }
};

const t = std.testing;

test "decode keeps the strongest box per class and suppresses its overlaps" {
    var scores: [pet.detector_anchor_count * pet.detector_class_count]f32 = @splat(-10);
    var boxes: [pet.detector_anchor_count * 4]f32 = @splat(0);
    // Two neighbouring anchors both say dog; the stronger one survives. A
    // far anchor says cat and survives beside it.
    scores[0 * pet.detector_class_count + 17] = 3.0;
    scores[9 * pet.detector_class_count + 17] = 2.0;
    scores[(pet.detector_anchor_count - 1) * pet.detector_class_count + 16] = 1.5;
    var out: [max_objects]Detection = undefined;
    const square: sampler.Region = .{ .center_x = 160, .center_y = 160, .side = 320, .rotation = 0 };
    const kept = decode(&scores, &boxes, square, 0.5, 0.3, &out);
    try t.expectEqual(@as(usize, 2), kept.len);
    try t.expectEqual(@as(u32, 17), kept[0].class);
    try t.expectEqual(@as(u32, 16), kept[1].class);
    try t.expectEqual(@as(?u32, 17), classIndex("dog"));
    try t.expect(classIndex("unicorn") == null);
}

test "the tracker keeps an id across overlapping frames and forgets a gone track" {
    var tr: Tracker = .{ .max_age = 1 };
    var out: [max_objects]Object = undefined;
    tr.assign(&.{.{ .class = 17, .score = 0.9, .box = .{ 10, 10, 50, 50 } }}, &out);
    const first = out[0].id;
    tr.assign(&.{.{ .class = 17, .score = 0.9, .box = .{ 14, 12, 50, 50 } }}, &out);
    try t.expectEqual(first, out[0].id);
    // A different class at the same place is a new object.
    tr.assign(&.{ .{ .class = 17, .score = 0.9, .box = .{ 14, 12, 50, 50 } }, .{ .class = 16, .score = 0.8, .box = .{ 14, 12, 50, 50 } } }, &out);
    try t.expect(out[1].id != first);
    // Two empty frames age the dog out; it comes back with a new id.
    tr.assign(&.{}, &out);
    tr.assign(&.{}, &out);
    tr.assign(&.{.{ .class = 17, .score = 0.9, .box = .{ 14, 12, 50, 50 } }}, &out);
    try t.expect(out[0].id != first);
}
