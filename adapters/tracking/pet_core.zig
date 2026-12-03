//! The pet inference core: the object detector finds a cat or dog, the animal
//! keypoint model reads the crop, run detect-then-track, synchronous and free
//! of threading. The host and android tiers wrap it in a worker
//! (pet_tracking.zig); the web tier drives it directly.

const std = @import("std");
const runtime = @import("runtime");
const sampler = @import("sampler");
const smoothing = sampler.smoothing;
pub const smoothing_params_type = smoothing.Params;
const pet = @import("pet");
const graph = @import("graph");

pub const supported = true;

pub const CreateError = error{ Unsupported, InvalidBundle, OutOfMemory };

const detect_threshold = 0.4;
const point_floor = 0.3;
const presence_floor = 0.3;
const landmark_side: u32 = 256;

fn dimsMatch(engine: *const runtime.Engine, index: usize, expected: []const i32, input: bool) bool {
    var buf: [8]i32 = undefined;
    const dims = (if (input) engine.inputDims(index, &buf) else engine.outputDims(index, &buf)) catch return false;
    return std.mem.eql(i32, dims, expected);
}

pub const Core = struct {
    gpa: std.mem.Allocator,
    detector_bytes: []u8,
    landmarks_bytes: []u8,
    detector_engine: runtime.Engine,
    landmarks_engine: runtime.Engine,
    /// Which detector output carries the class logits and which the boxes.
    scores_output: usize,
    boxes_output: usize,
    detector_tensor: []f32,
    landmark_tensor: []f32,

    /// The crop the last frame settled on, tracked from instead of detected.
    lock: ?sampler.Region = null,
    kind: pet.Kind = .none,
    box: [4]f32 = .{ 0, 0, 0, 0 },
    filter_params: smoothing.Params = .{},
    filter: smoothing.Stream(pet.landmark_count * 3) = .{},
    held: pet.Result = std.mem.zeroes(pet.Result),
    has_held: bool = false,
    slot: graph.ResultSlot(pet.Result) = .{},
    published: std.atomic.Value(u32) = .init(0),
    serial: u64 = 0,

    /// Copies both models, stands both engines up, and verifies every tensor
    /// contract, so computing a frame allocates nothing and a model that is
    /// not the pinned pair is refused here rather than run blind.
    pub fn init(gpa: std.mem.Allocator, detector_model: []const u8, landmarks_model: []const u8, threads: i32) CreateError!*Core {
        const core = gpa.create(Core) catch return error.OutOfMemory;
        errdefer gpa.destroy(core);
        const detector_bytes = gpa.dupe(u8, detector_model) catch return error.OutOfMemory;
        errdefer gpa.free(detector_bytes);
        const landmarks_bytes = gpa.dupe(u8, landmarks_model) catch return error.OutOfMemory;
        errdefer gpa.free(landmarks_bytes);

        var detector_engine = runtime.Engine.init(detector_bytes, threads) catch return error.InvalidBundle;
        errdefer detector_engine.deinit();
        var landmarks_engine = runtime.Engine.init(landmarks_bytes, threads) catch return error.InvalidBundle;
        errdefer landmarks_engine.deinit();

        const side: i32 = @intCast(pet.detector_side);
        if (!dimsMatch(&detector_engine, 0, &.{ 1, side, side, 3 }, true)) return error.InvalidBundle;
        if (detector_engine.outputCount() != 2) return error.InvalidBundle;
        const anchors: i32 = @intCast(pet.detector_anchor_count);
        const classes: i32 = @intCast(pet.detector_class_count);
        var scores_output: usize = 0;
        var boxes_output: usize = 1;
        if (dimsMatch(&detector_engine, 0, &.{ 1, anchors, 4 }, false)) {
            scores_output = 1;
            boxes_output = 0;
        }
        if (!dimsMatch(&detector_engine, scores_output, &.{ 1, anchors, classes }, false)) return error.InvalidBundle;
        if (!dimsMatch(&detector_engine, boxes_output, &.{ 1, anchors, 4 }, false)) return error.InvalidBundle;

        const lside: i32 = @intCast(landmark_side);
        if (!dimsMatch(&landmarks_engine, 0, &.{ 1, lside, lside, 3 }, true)) return error.InvalidBundle;
        if (landmarks_engine.outputCount() != 2) return error.InvalidBundle;
        const bins: i32 = @intCast(pet.simcc_bins);
        const points: i32 = @intCast(pet.landmark_count);
        if (!dimsMatch(&landmarks_engine, 0, &.{ 1, points, bins }, false)) return error.InvalidBundle;
        if (!dimsMatch(&landmarks_engine, 1, &.{ 1, points, bins }, false)) return error.InvalidBundle;

        const detector_tensor = gpa.alloc(f32, @as(usize, pet.detector_side) * pet.detector_side * 3) catch return error.OutOfMemory;
        errdefer gpa.free(detector_tensor);
        const landmark_tensor = gpa.alloc(f32, @as(usize, landmark_side) * landmark_side * 3) catch return error.OutOfMemory;
        errdefer gpa.free(landmark_tensor);

        core.* = .{
            .gpa = gpa,
            .detector_bytes = detector_bytes,
            .landmarks_bytes = landmarks_bytes,
            .detector_engine = detector_engine,
            .landmarks_engine = landmarks_engine,
            .scores_output = scores_output,
            .boxes_output = boxes_output,
            .detector_tensor = detector_tensor,
            .landmark_tensor = landmark_tensor,
        };
        return core;
    }

    pub fn deinit(core: *Core) void {
        const gpa = core.gpa;
        core.detector_engine.deinit();
        core.landmarks_engine.deinit();
        gpa.free(core.landmark_tensor);
        gpa.free(core.detector_tensor);
        gpa.free(core.landmarks_bytes);
        gpa.free(core.detector_bytes);
        gpa.destroy(core);
    }

    /// Runs detection when there is no lock, then the keypoint model, and
    /// publishes the result. Every failure publishes an empty result rather
    /// than leaving the last one to look current.
    pub fn compute(core: *Core, image: sampler.Frame, timestamp_us: i64) void {
        const crop = core.lock orelse detect: {
            const square = sampler.frameSquare(image.width, image.height);
            sampler.sampleRegion(image, square, .symmetric, pet.detector_side, core.detector_tensor);
            core.detector_engine.writeInput(0, std.mem.sliceAsBytes(core.detector_tensor)) catch {
                core.publishEmpty(timestamp_us);
                return;
            };
            core.detector_engine.invoke() catch {
                core.publishEmpty(timestamp_us);
                return;
            };
            const scores = core.detector_engine.outputFloats(core.scores_output) catch {
                core.publishEmpty(timestamp_us);
                return;
            };
            const boxes = core.detector_engine.outputFloats(core.boxes_output) catch {
                core.publishEmpty(timestamp_us);
                return;
            };
            const found = pet.bestPet(scores, boxes, square, detect_threshold) orelse {
                core.publishEmpty(timestamp_us);
                return;
            };
            core.kind = found.kind;
            core.box = found.box;
            const region = pet.regionFromBox(found.box);
            core.lock = region;
            break :detect region;
        };

        sampler.sampleRegion(image, crop, .unit, landmark_side, core.landmark_tensor);
        pet.normalizeImagenet(core.landmark_tensor);
        core.landmarks_engine.writeInput(0, std.mem.sliceAsBytes(core.landmark_tensor)) catch {
            core.publishEmpty(timestamp_us);
            return;
        };
        core.landmarks_engine.invoke() catch {
            core.publishEmpty(timestamp_us);
            return;
        };
        const simcc_x = core.landmarks_engine.outputFloats(0) catch {
            core.publishEmpty(timestamp_us);
            return;
        };
        const simcc_y = core.landmarks_engine.outputFloats(1) catch {
            core.publishEmpty(timestamp_us);
            return;
        };

        var result: pet.Result = std.mem.zeroes(pet.Result);
        pet.decodeSimcc(simcc_x, simcc_y, crop, @floatFromInt(landmark_side), &result.landmarks, &result.presences);
        const presence = pet.presenceFrom(&result.presences, point_floor);
        if (presence < presence_floor) {
            core.lock = null;
            core.publishEmpty(timestamp_us);
            return;
        }
        core.lock = pet.regionFromLandmarks(&result.landmarks, &result.presences, point_floor);
        // The tracked box follows the points once the detector's own is stale.
        if (core.lock) |next| core.box = .{ next.center_x - next.side * 0.4, next.center_y - next.side * 0.4, next.side * 0.8, next.side * 0.8 };

        result.frame_serial = core.serial + 1;
        result.timestamp_us = timestamp_us;
        result.presence = presence;
        result.landmark_count = pet.landmark_count;
        result.kind = @backingInt(core.kind);
        result.box = core.box;
        const p = core.filter_params;
        core.filter.apply(&result.landmarks, timestamp_us, p, @floatFromInt(image.width));
        core.held = result;
        core.has_held = true;
        core.filter.predict(&result.landmarks, p);
        core.publish(result);
    }

    /// The latest published result. False until the first frame has computed.
    pub fn readResult(core: *Core, out: *pet.Result) bool {
        if (core.published.load(.acquire) == 0) return false;
        const published = core.slot.latest() orelse return false;
        out.* = published.value;
        return true;
    }

    /// A frame with no pet: inside the hold window the last pet goes out on
    /// its extrapolated points with a decaying presence; past it the empty
    /// result publishes and the filter forgets the subject.
    fn publishEmpty(core: *Core, timestamp_us: i64) void {
        const p = core.filter_params;
        if (core.has_held) {
            if (smoothing.heldPresence(core.held.presence, core.held.timestamp_us, timestamp_us, p, presence_floor)) |presence| {
                var held = core.held;
                core.filter.extrapolate(&held.landmarks, smoothing.secondsBetween(core.held.timestamp_us, timestamp_us) + p.prediction_ms / 1000.0);
                held.presence = presence;
                held.frame_serial = core.serial + 1;
                held.timestamp_us = timestamp_us;
                core.publish(held);
                return;
            }
            core.has_held = false;
            core.filter.reset();
        }
        core.kind = .none;
        var result = std.mem.zeroes(pet.Result);
        result.frame_serial = core.serial + 1;
        result.timestamp_us = timestamp_us;
        core.publish(result);
    }

    fn publish(core: *Core, result: pet.Result) void {
        core.serial = result.frame_serial;
        core.slot.publish(result, result.timestamp_us);
        core.published.store(1, .release);
    }
};
