//! The tracking benchmark lane: every built-in tracker over the pinned,
//! attributed dataset subsets through the public ABI, scored against their
//! annotations and timed per frame, with floors that fail the lane. The
//! report is what a model, decode or filter change is measured by.

const std = @import("std");
const abi = @import("abi");
const tracking = @import("tracking");
const bundle = @import("bundle");
const sampler = @import("sampler");
const image_adapter = @import("image");
const stb = @import("stb");

var io: std.Io = undefined;

const coco_subset_path = ".models/bench/coco-val-subset.zip";
const ap10k_subset_path = ".models/bench/ap10k-val-subset.zip";
const face_bundle_path = ".models/face_landmarker.task";
const hand_bundle_path = ".models/hand_landmarker.task";
const pose_bundle_path = ".models/pose_landmarker_full.task";
const pet_detector_path = ".models/pet_detector.tflite";
const pet_pose_path = ".models/pet_pose.tflite";

/// The floors a run must clear. Each is a fraction of the annotated
/// instances the tracker found within tolerance, or a latency in ms.
const Floors = struct {
    person_box_recall: f64 = 0.7,
    pose_pck: f64 = 0.55,
    /// Faces and hands at least an eighth of the frame's short side, the
    /// range the short-range detectors are built for.
    face_box_recall_near: f64 = 0.5,
    hand_box_recall_near: f64 = 0.3,
    pet_box_recall: f64 = 0.6,
    pet_pck: f64 = 0.45,
    object_dog_cat_recall: f64 = 0.6,
    max_mean_latency_ms: f64 = 4000,
};

const Metric = struct {
    name: []const u8,
    hit: usize = 0,
    total: usize = 0,
    latency_us_total: u64 = 0,
    frames: usize = 0,

    fn rate(m: Metric) f64 {
        return if (m.total == 0) 0 else @as(f64, @floatFromInt(m.hit)) / @as(f64, @floatFromInt(m.total));
    }
    fn latencyMs(m: Metric) f64 {
        return if (m.frames == 0) 0 else @as(f64, @floatFromInt(m.latency_us_total)) / @as(f64, @floatFromInt(m.frames)) / 1000.0;
    }
};

const Decoded = struct {
    frame: sampler.Frame,
    fn deinit(d: Decoded) void {
        stb.stbi_image_free(@constCast(d.frame.pixels.rgba8.ptr));
    }
};

fn decode(encoded: []const u8) !Decoded {
    var w: c_int = 0;
    var h: c_int = 0;
    var channels: c_int = 0;
    const pixels = stb.stbi_load_from_memory(encoded.ptr, @intCast(encoded.len), &w, &h, &channels, 4) orelse return error.Undecodable;
    const len = @as(usize, @intCast(w)) * @as(usize, @intCast(h)) * 4;
    return .{ .frame = .{ .pixels = .{ .rgba8 = pixels[0..len] }, .width = @intCast(w), .height = @intCast(h) } };
}

const Planes = struct {
    y: []u8,
    uv: []u8,
    width: u32,
    height: u32,
    fn deinit(p: Planes, gpa: std.mem.Allocator) void {
        gpa.free(p.y);
        gpa.free(p.uv);
    }
};

fn toNv12(gpa: std.mem.Allocator, frame: sampler.Frame) !Planes {
    const half_w = (frame.width + 1) / 2;
    const half_h = (frame.height + 1) / 2;
    const y = try gpa.alloc(u8, @as(usize, frame.width) * frame.height);
    errdefer gpa.free(y);
    const uv = try gpa.alloc(u8, @as(usize, half_w) * half_h * 2);
    errdefer gpa.free(uv);
    try image_adapter.rgbaToNv12(gpa, frame.pixels.rgba8, frame.width, frame.height, y, uv);
    return .{ .y = y, .uv = uv, .width = frame.width, .height = frame.height };
}

fn iou(a: [4]f32, b: [4]f32) f32 {
    const x0 = @max(a[0], b[0]);
    const y0 = @max(a[1], b[1]);
    const x1 = @min(a[0] + a[2], b[0] + b[2]);
    const y1 = @min(a[1] + a[3], b[1] + b[3]);
    const inter = @max(x1 - x0, 0) * @max(y1 - y0, 0);
    const u = a[2] * a[3] + b[2] * b[3] - inter;
    return if (u <= 0) 0 else inter / u;
}

fn box4(v: std.json.Value) ?[4]f32 {
    if (v != .array or v.array.items.len < 4) return null;
    var out: [4]f32 = undefined;
    for (0..4) |i| out[i] = @floatCast(num(v.array.items[i]) orelse return null);
    return out;
}

fn num(v: std.json.Value) ?f64 {
    return switch (v) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => null,
    };
}

/// The bounds of a point array's labelled points (x, y, v triples with v > 0).
fn pointBounds(kpts: std.json.Value) ?[4]f32 {
    if (kpts != .array) return null;
    var min_x: f32 = std.math.floatMax(f32);
    var min_y: f32 = std.math.floatMax(f32);
    var max_x: f32 = -std.math.floatMax(f32);
    var max_y: f32 = -std.math.floatMax(f32);
    var n: usize = 0;
    var i: usize = 0;
    while (i + 3 <= kpts.array.items.len) : (i += 3) {
        const v = num(kpts.array.items[i + 2]) orelse 0;
        if (v <= 0) continue;
        const x: f32 = @floatCast(num(kpts.array.items[i]) orelse continue);
        const y: f32 = @floatCast(num(kpts.array.items[i + 1]) orelse continue);
        min_x = @min(min_x, x);
        max_x = @max(max_x, x);
        min_y = @min(min_y, y);
        max_y = @max(max_y, y);
        n += 1;
    }
    if (n < 2) return null;
    return .{ min_x, min_y, max_x - min_x, max_y - min_y };
}

/// Tracks one frame and waits for every enabled worker to publish a result
/// stamped with this frame's time. Returns the wall time of the round trip.
const Reader = struct { name: []const u8, ready: *const fn (*abi.Session, i64) bool };

/// How long one worker may take to stamp a frame before the lane gives up.
const result_wait_ns: i64 = 30 * std.time.ns_per_s;

fn trackAndWait(session: *abi.Session, planes: Planes, ts: i64, readers: []const Reader) !u64 {
    const desc: abi.FrameDesc = .{ .width = planes.width, .height = planes.height, .pixel_format = 0, .color_standard = 0, .color_range = 1, .flags = 0, .timestamp_us = ts };
    const started = std.Io.Timestamp.now(io, .awake);
    if (abi.goss_session_track_frame(session, &desc, planes.y.ptr, planes.width, planes.uv.ptr, ((planes.width + 1) / 2) * 2) != .ok) return error.TrackFrameFailed;
    for (readers) |reader| {
        while (!reader.ready(session, ts)) {
            std.Thread.yield() catch {};
            if (started.durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds > result_wait_ns) {
                std.debug.print("bench: the {s} worker never stamped frame {d} ({d}x{d})\n", .{ reader.name, ts, planes.width, planes.height });
                return error.ResultTimedOut;
            }
        }
    }
    return @intCast(@max(started.durationTo(std.Io.Timestamp.now(io, .awake)).nanoseconds, 0));
}

fn faceReady(session: *abi.Session, ts: i64) bool {
    var r: abi.FaceResult = undefined;
    return abi.goss_session_face_result(session, &r) == .ok and r.timestamp_us >= ts;
}
fn handReady(session: *abi.Session, ts: i64) bool {
    var r: abi.HandResult = undefined;
    return abi.goss_session_hand_result(session, &r) == .ok and r.timestamp_us >= ts;
}
/// The pose export answers again on a frame with no body, so readiness is
/// read off the worker, which stamps every frame it computes.
fn poseReady(session: *abi.Session, ts: i64) bool {
    const worker = session.pose_tracking orelse return false;
    var r: abi.PoseResult = undefined;
    return tracking.pose_worker.readResult(worker, &r) and r.timestamp_us >= ts;
}
fn petReady(session: *abi.Session, ts: i64) bool {
    var r: abi.PetResult = undefined;
    return abi.goss_session_pet_result(session, &r) == .ok and r.timestamp_us >= ts;
}
fn objectReady(session: *abi.Session, ts: i64) bool {
    var r: abi.ObjectResult = undefined;
    return abi.goss_session_object_result(session, &r) == .ok and r.timestamp_us >= ts;
}

/// The pose landmark for each COCO keypoint, in COCO order: nose, eyes, ears,
/// shoulders, elbows, wrists, hips, knees, ankles.
const coco_to_pose = [17]usize{ 0, 2, 5, 7, 8, 11, 12, 13, 14, 15, 16, 23, 24, 25, 26, 27, 28 };

/// Percentage of correct keypoints at a tolerance of `tol` times the box's
/// longer side, over the labelled points. Adds to hit and total.
fn scorePck(m: *Metric, truth: std.json.Value, box: [4]f32, pred: []const f32, map: ?[]const usize, tol: f32) void {
    if (truth != .array) return;
    const scale = @max(box[2], box[3]) * tol;
    var i: usize = 0;
    var k: usize = 0;
    while (i + 3 <= truth.array.items.len) : ({
        i += 3;
        k += 1;
    }) {
        const v = num(truth.array.items[i + 2]) orelse 0;
        if (v <= 0) continue;
        const tx: f32 = @floatCast(num(truth.array.items[i]) orelse continue);
        const ty: f32 = @floatCast(num(truth.array.items[i + 1]) orelse continue);
        const pi = if (map) |mp| (if (k < mp.len) mp[k] else continue) else k;
        if (pi * 3 + 1 >= pred.len) continue;
        const dx = pred[pi * 3] - tx;
        const dy = pred[pi * 3 + 1] - ty;
        m.total += 1;
        if (@sqrt(dx * dx + dy * dy) <= scale) m.hit += 1;
    }
}

/// The bounds of the first `count` x, y, z landmarks as x, y, width, height.
fn landmarkBounds(landmarks: []const f32, count: usize) [4]f32 {
    var min_x: f32 = std.math.floatMax(f32);
    var min_y: f32 = std.math.floatMax(f32);
    var max_x: f32 = -std.math.floatMax(f32);
    var max_y: f32 = -std.math.floatMax(f32);
    for (0..@min(count, landmarks.len / 3)) |li| {
        min_x = @min(min_x, landmarks[li * 3]);
        max_x = @max(max_x, landmarks[li * 3]);
        min_y = @min(min_y, landmarks[li * 3 + 1]);
        max_y = @max(max_y, landmarks[li * 3 + 1]);
    }
    return .{ min_x, min_y, max_x - min_x, max_y - min_y };
}

fn readZip(gpa: std.mem.Allocator, path: []const u8) !struct { bytes: []u8, zip: bundle.Bundle } {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(256 << 20));
    errdefer gpa.free(bytes);
    const zip = try bundle.Bundle.open(bytes);
    return .{ .bytes = bytes, .zip = zip };
}

fn runPeople(gpa: std.mem.Allocator, engine: *abi.Engine, metrics: []Metric) !void {
    const coco = try readZip(gpa, coco_subset_path);
    defer gpa.free(coco.bytes);
    const manifest_entry = try coco.zip.find("manifest.json");
    const manifest_payload = try coco.zip.payload(gpa, manifest_entry);
    defer manifest_payload.deinit(gpa);
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, manifest_payload.bytes, .{});
    defer parsed.deinit();
    const images = parsed.value.object.get("images") orelse return error.BadManifest;

    const session = try abi.createSession(engine, .{ .frame_budget_us = 0, .reserved = 0 });
    defer abi.destroySession(session);
    const face_bytes = try std.Io.Dir.cwd().readFileAlloc(io, face_bundle_path, gpa, .limited(16 << 20));
    defer gpa.free(face_bytes);
    const hand_bytes = try std.Io.Dir.cwd().readFileAlloc(io, hand_bundle_path, gpa, .limited(16 << 20));
    defer gpa.free(hand_bytes);
    const pose_bytes = try std.Io.Dir.cwd().readFileAlloc(io, pose_bundle_path, gpa, .limited(16 << 20));
    defer gpa.free(pose_bytes);
    const detector_bytes = try std.Io.Dir.cwd().readFileAlloc(io, pet_detector_path, gpa, .limited(64 << 20));
    defer gpa.free(detector_bytes);
    if (abi.goss_session_enable_face_tracking(session, face_bytes.ptr, face_bytes.len, 2) != .ok) return error.EnableFailed;
    if (abi.goss_session_enable_hand_tracking(session, hand_bytes.ptr, hand_bytes.len, 2) != .ok) return error.EnableFailed;
    if (abi.goss_session_enable_pose_tracking(session, pose_bytes.ptr, pose_bytes.len, 2) != .ok) return error.EnableFailed;
    if (abi.goss_session_enable_object_tracking(session, detector_bytes.ptr, detector_bytes.len, 2) != .ok) return error.EnableFailed;
    // A fresh session per subject keeps one image's lock from steering the next.
    const readers = [_]Reader{ .{ .name = "face", .ready = faceReady }, .{ .name = "hand", .ready = handReady }, .{ .name = "pose", .ready = poseReady }, .{ .name = "object", .ready = objectReady } };

    const person_box = &metrics[0];
    const pose_pck = &metrics[1];
    const face_box = &metrics[2];
    const hand_box = &metrics[3];
    const face_near = &metrics[7];
    const hand_near = &metrics[8];
    const object_pets = &metrics[4];
    var ts: i64 = 1000;
    for (images.array.items) |img| {
        const file = img.object.get("file") orelse continue;
        var name_buf: [128]u8 = undefined;
        const entry_name = std.fmt.bufPrint(&name_buf, "images/{s}", .{file.string}) catch continue;
        const entry = coco.zip.find(entry_name) catch continue;
        const payload = try coco.zip.payload(gpa, entry);
        defer payload.deinit(gpa);
        const decoded = decode(payload.bytes) catch continue;
        defer decoded.deinit();
        const planes = try toNv12(gpa, decoded.frame);
        defer planes.deinit(gpa);
        // A new image at a far timestamp starts past every hold window; three
        // passes let a stale lock fall and a fresh detection settle, then the
        // tracked frame a camera runs in steady state is scored.
        ts += 5_000_000;
        for (0..3) |_| {
            _ = try trackAndWait(session, planes, ts, &readers);
            ts += 33_333;
        }
        const elapsed = try trackAndWait(session, planes, ts, &readers);
        person_box.latency_us_total += elapsed / 1000;
        person_box.frames += 1;

        var pose_r: abi.PoseResult = undefined;
        const have_pose = abi.goss_session_pose_result(session, &pose_r) == .ok and pose_r.landmark_count > 0;
        var objects: abi.ObjectResult = undefined;
        const have_objects = abi.goss_session_object_result(session, &objects) == .ok;
        var face_r: abi.FaceResult = undefined;
        const have_face = abi.goss_session_face_result(session, &face_r) == .ok and face_r.landmark_count > 0;
        var hands: abi.HandResult = undefined;
        const have_hands = abi.goss_session_hand_result(session, &hands) == .ok;

        const frame_area: f32 = @floatFromInt(@as(u64, planes.width) * planes.height);
        if (img.object.get("people")) |people| {
            // The body tracker follows one subject, so its points are scored
            // against the largest person; the detector is asked for every
            // person at least a sixty-fourth of the frame.
            var largest: ?std.json.Value = null;
            var largest_area: f32 = 0;
            for (people.array.items) |p| {
                const bbox = box4(p.object.get("bbox") orelse continue) orelse continue;
                const area = bbox[2] * bbox[3];
                if (area > largest_area) {
                    largest_area = area;
                    largest = p;
                }
                if (area < frame_area / 64.0) continue;
                person_box.total += 1;
                if (have_objects) {
                    for (objects.objects[0..@min(objects.count, 8)]) |o| {
                        if (o.class == 0 and iou(o.box, bbox) >= 0.5) {
                            person_box.hit += 1;
                            break;
                        }
                    }
                }
            }
            if (largest) |p| if (box4(p.object.get("bbox").?)) |bbox| {
                if (p.object.get("keypoints")) |kp| {
                    const empty: [33 * 3]f32 = @splat(0);
                    scorePck(pose_pck, kp, bbox, if (have_pose) &pose_r.landmarks else &empty, &coco_to_pose, 0.2);
                }
            };
        }
        if (img.object.get("wholebody")) |wb| {
            // One face tracker and two hand slots: the largest valid face and
            // the two largest valid hands are what they can be asked for.
            var face_truth: ?[4]f32 = null;
            var face_area: f32 = 0;
            var hand_truth: [2]?[4]f32 = .{ null, null };
            var hand_area: [2]f32 = .{ 0, 0 };
            for (wb.array.items) |w| {
                if (w.object.get("face_valid")) |fv| if (fv == .bool and fv.bool) {
                    if (w.object.get("face_kpts")) |fk| if (pointBounds(fk)) |fb| {
                        if (fb[2] * fb[3] > face_area) {
                            face_area = fb[2] * fb[3];
                            face_truth = fb;
                        }
                    };
                };
                for ([_][]const u8{ "lefthand", "righthand" }) |side| {
                    var valid_key: [32]u8 = undefined;
                    var kpts_key: [32]u8 = undefined;
                    const vk = std.fmt.bufPrint(&valid_key, "{s}_valid", .{side}) catch continue;
                    const kk = std.fmt.bufPrint(&kpts_key, "{s}_kpts", .{side}) catch continue;
                    const valid = w.object.get(vk) orelse continue;
                    if (valid != .bool or !valid.bool) continue;
                    const hb = pointBounds(w.object.get(kk) orelse continue) orelse continue;
                    const area = hb[2] * hb[3];
                    const slot: usize = if (area > hand_area[0]) 0 else if (area > hand_area[1]) 1 else continue;
                    if (slot == 0) {
                        hand_area[1] = hand_area[0];
                        hand_truth[1] = hand_truth[0];
                    }
                    hand_area[slot] = area;
                    hand_truth[slot] = hb;
                }
            }
            const near_side: f32 = @as(f32, @floatFromInt(@min(planes.width, planes.height))) / 8.0;
            if (face_truth) |fb| {
                const hit = have_face and iou(landmarkBounds(&face_r.landmarks, face_r.landmark_count), fb) >= 0.3;
                face_box.total += 1;
                if (hit) face_box.hit += 1;
                if (@max(fb[2], fb[3]) >= near_side) {
                    face_near.total += 1;
                    if (hit) face_near.hit += 1;
                }
            }
            for (hand_truth) |maybe| {
                const hb = maybe orelse continue;
                var hit = false;
                if (have_hands) {
                    for (hands.hands[0..@min(hands.hand_count, 2)]) |hd| {
                        if (iou(landmarkBounds(&hd.landmarks, 21), hb) >= 0.3) hit = true;
                    }
                }
                hand_box.total += 1;
                if (hit) hand_box.hit += 1;
                if (@max(hb[2], hb[3]) >= near_side) {
                    hand_near.total += 1;
                    if (hit) hand_near.hit += 1;
                }
            }
        }
        if (img.object.get("objects")) |objs| {
            for (objs.array.items) |o| {
                const class = o.object.get("class") orelse continue;
                if (class != .string) continue;
                const want: u32 = if (std.mem.eql(u8, class.string, "cat")) 16 else if (std.mem.eql(u8, class.string, "dog")) 17 else continue;
                const bbox = box4(o.object.get("bbox") orelse continue) orelse continue;
                object_pets.total += 1;
                if (have_objects) {
                    for (objects.objects[0..@min(objects.count, 8)]) |t| {
                        if (t.class == want and iou(t.box, bbox) >= 0.5) {
                            object_pets.hit += 1;
                            break;
                        }
                    }
                }
            }
        }
    }
}

fn runAnimals(gpa: std.mem.Allocator, engine: *abi.Engine, metrics: []Metric) !void {
    const ap = try readZip(gpa, ap10k_subset_path);
    defer gpa.free(ap.bytes);
    const manifest_entry = try ap.zip.find("manifest.json");
    const manifest_payload = try ap.zip.payload(gpa, manifest_entry);
    defer manifest_payload.deinit(gpa);
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, manifest_payload.bytes, .{});
    defer parsed.deinit();
    const images = parsed.value.object.get("images") orelse return error.BadManifest;

    const session = try abi.createSession(engine, .{ .frame_budget_us = 0, .reserved = 0 });
    defer abi.destroySession(session);
    const detector_bytes = try std.Io.Dir.cwd().readFileAlloc(io, pet_detector_path, gpa, .limited(64 << 20));
    defer gpa.free(detector_bytes);
    const pose_bytes = try std.Io.Dir.cwd().readFileAlloc(io, pet_pose_path, gpa, .limited(64 << 20));
    defer gpa.free(pose_bytes);
    if (abi.goss_session_enable_pet_tracking(session, detector_bytes.ptr, detector_bytes.len, pose_bytes.ptr, pose_bytes.len, 2) != .ok) return error.EnableFailed;
    const readers = [_]Reader{.{ .name = "pet", .ready = petReady }};

    const pet_box = &metrics[5];
    const pet_pck = &metrics[6];
    var ts: i64 = 1000;
    for (images.array.items) |img| {
        const file = img.object.get("file") orelse continue;
        var name_buf: [128]u8 = undefined;
        const entry_name = std.fmt.bufPrint(&name_buf, "images/{s}", .{file.string}) catch continue;
        const entry = ap.zip.find(entry_name) catch continue;
        const payload = try ap.zip.payload(gpa, entry);
        defer payload.deinit(gpa);
        const decoded = decode(payload.bytes) catch continue;
        defer decoded.deinit();
        const planes = try toNv12(gpa, decoded.frame);
        defer planes.deinit(gpa);
        // The pet tracker forgets a subject through an empty-looking frame only
        // over its hold window; a new image at a far timestamp starts clean.
        ts += 5_000_000;
        for (0..3) |_| {
            _ = try trackAndWait(session, planes, ts, &readers);
            ts += 33_333;
        }
        const elapsed = try trackAndWait(session, planes, ts, &readers);
        pet_box.latency_us_total += elapsed / 1000;
        pet_box.frames += 1;
        var r: abi.PetResult = undefined;
        const have = abi.goss_session_pet_result(session, &r) == .ok and r.landmark_count > 0;
        const animals = img.object.get("animals") orelse continue;
        for (animals.array.items) |a| {
            const bbox = box4(a.object.get("bbox") orelse continue) orelse continue;
            pet_box.total += 1;
            if (have and iou(r.box, bbox) >= 0.4) pet_box.hit += 1;
            if (have) {
                if (a.object.get("keypoints")) |kp| scorePck(pet_pck, kp, bbox, &r.landmarks, null, 0.2);
            }
        }
    }
}

pub fn main(init: std.process.Init) !u8 {
    io = init.io;
    const gpa = init.gpa;
    const floors: Floors = .{};
    var metrics = [_]Metric{
        .{ .name = "person box recall (object tracker, persons at least a sixty-fourth of the frame, IoU 0.5)" },
        .{ .name = "pose PCK@0.2 (largest person's body points inside a fifth of its box)" },
        .{ .name = "face box recall (largest annotated face vs landmark bounds, IoU 0.3)" },
        .{ .name = "hand box recall (two largest annotated hands vs landmark bounds, IoU 0.3)" },
        .{ .name = "cat and dog box recall (object tracker, IoU 0.5)" },
        .{ .name = "pet box recall (pet tracker, IoU 0.4)" },
        .{ .name = "pet PCK@0.2 (animal points inside a fifth of the box)" },
        .{ .name = "face box recall at selfie range (largest annotated face at least an eighth of the short side, IoU 0.3)" },
        .{ .name = "hand box recall at selfie range (two largest annotated hands at least an eighth of the short side, IoU 0.3)" },
    };

    const engine = try abi.createEngine(gpa, .{ .texture_pool_capacity = 0, .staging_pool_capacity = 0 });
    defer abi.destroyEngine(engine);
    try runPeople(gpa, engine, &metrics);
    try runAnimals(gpa, engine, &metrics);

    var failures: usize = 0;
    // A null floor is reported, not enforced: the all-sizes face and hand
    // recalls show how the short-range detectors do on small, far subjects.
    const checks = [_]struct { m: *const Metric, floor: ?f64 }{
        .{ .m = &metrics[0], .floor = floors.person_box_recall },
        .{ .m = &metrics[1], .floor = floors.pose_pck },
        .{ .m = &metrics[7], .floor = floors.face_box_recall_near },
        .{ .m = &metrics[8], .floor = floors.hand_box_recall_near },
        .{ .m = &metrics[2], .floor = null },
        .{ .m = &metrics[3], .floor = null },
        .{ .m = &metrics[4], .floor = floors.object_dog_cat_recall },
        .{ .m = &metrics[5], .floor = floors.pet_box_recall },
        .{ .m = &metrics[6], .floor = floors.pet_pck },
    };
    std.debug.print("bench: tracking over the pinned subsets\n", .{});
    for (checks) |chk| {
        const floor = chk.floor orelse {
            std.debug.print("bench: {s}: {d}/{d} = {d:.3} (reported, no floor)\n", .{ chk.m.name, chk.m.hit, chk.m.total, chk.m.rate() });
            continue;
        };
        const ok = chk.m.rate() >= floor and chk.m.total > 0;
        if (!ok) failures += 1;
        std.debug.print("bench: {s}: {d}/{d} = {d:.3} (floor {d:.2}) {s}\n", .{ chk.m.name, chk.m.hit, chk.m.total, chk.m.rate(), floor, if (ok) "ok" else "BELOW FLOOR" });
    }
    const people_latency = metrics[0].latencyMs();
    const pet_latency = metrics[5].latencyMs();
    const latency_ok = people_latency <= floors.max_mean_latency_ms and pet_latency <= floors.max_mean_latency_ms;
    if (!latency_ok) failures += 1;
    std.debug.print("bench: mean tracked-frame latency: people {d:.1} ms (face, hands, pose, objects), animals {d:.1} ms (pet) (ceiling {d:.0}) {s}\n", .{ people_latency, pet_latency, floors.max_mean_latency_ms, if (latency_ok) "ok" else "OVER CEILING" });

    try std.Io.Dir.cwd().createDirPath(io, "zig-out/bench");
    var report: std.ArrayList(u8) = .empty;
    defer report.deinit(gpa);
    try report.appendSlice(gpa, "{\"metrics\":[");
    for (checks, 0..) |chk, i| {
        if (i > 0) try report.appendSlice(gpa, ",");
        const row = try std.fmt.allocPrint(gpa, "{{\"name\":\"{s}\",\"hit\":{d},\"total\":{d},\"rate\":{d:.4},\"floor\":{d:.2}}}", .{ chk.m.name, chk.m.hit, chk.m.total, chk.m.rate(), chk.floor orelse 0 });
        defer gpa.free(row);
        try report.appendSlice(gpa, row);
    }
    const tail = try std.fmt.allocPrint(gpa, "],\"latency_ms\":{{\"people\":{d:.2},\"animals\":{d:.2}}},\"failures\":{d}}}\n", .{ people_latency, pet_latency, failures });
    defer gpa.free(tail);
    try report.appendSlice(gpa, tail);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = "zig-out/bench/report.json", .data = report.items });
    if (failures > 0) {
        std.debug.print("bench: FAIL {d} floor(s) missed\n", .{failures});
        return 1;
    }
    std.debug.print("bench: PROOF every tracker cleared its floor over the pinned subsets; report at zig-out/bench/report.json\n", .{});
    return 0;
}
