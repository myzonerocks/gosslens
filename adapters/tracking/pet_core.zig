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
const pet_face = @import("pet_face");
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
    /// The face stage, attached after the fact: one landmark model per
    /// species over the crop the body points imply, its own tensor and slot.
    face: ?FaceStage = null,
    face_slot: graph.ResultSlot(pet_face.Result) = .{},
    face_published: std.atomic.Value(u32) = .init(0),
    face_serial: u64 = 0,

    pub const FaceStage = struct {
        dog_bytes: []u8,
        cat_bytes: []u8,
        dog_engine: runtime.Engine,
        cat_engine: runtime.Engine,
        tensor: []f32,
        filter: smoothing.Stream(pet_face.max_points * 2) = .{},
        /// The crop the next face is read from: the last face's own bounds once
        /// one has been read, so the body tracker's coarse head points only
        /// seed the first crop and reseed it when the head leaves the crop.
        crop: ?sampler.Region = null,

        /// Stands both face models up and checks their contracts: a 384 square
        /// input and a flat point output of the scheme's length.
        pub fn init(gpa: std.mem.Allocator, dog_model: []const u8, cat_model: []const u8, threads: i32) CreateError!FaceStage {
            const dog_bytes = gpa.dupe(u8, dog_model) catch return error.OutOfMemory;
            errdefer gpa.free(dog_bytes);
            const cat_bytes = gpa.dupe(u8, cat_model) catch return error.OutOfMemory;
            errdefer gpa.free(cat_bytes);
            var dog_engine = runtime.Engine.init(dog_bytes, threads) catch return error.InvalidBundle;
            errdefer dog_engine.deinit();
            var cat_engine = runtime.Engine.init(cat_bytes, threads) catch return error.InvalidBundle;
            errdefer cat_engine.deinit();
            const side: i32 = @intCast(pet_face.input_side);
            if (!dimsMatch(&dog_engine, 0, &.{ 1, side, side, 3 }, true) or !dimsMatch(&dog_engine, 0, &.{ 1, pet_face.dog_point_count * 2 }, false)) return error.InvalidBundle;
            if (!dimsMatch(&cat_engine, 0, &.{ 1, side, side, 3 }, true) or !dimsMatch(&cat_engine, 0, &.{ 1, pet_face.cat_point_count * 2 }, false)) return error.InvalidBundle;
            const tensor = gpa.alloc(f32, @as(usize, pet_face.input_side) * pet_face.input_side * 3) catch return error.OutOfMemory;
            return .{ .dog_bytes = dog_bytes, .cat_bytes = cat_bytes, .dog_engine = dog_engine, .cat_engine = cat_engine, .tensor = tensor };
        }

        pub fn deinit(stage: *FaceStage, gpa: std.mem.Allocator) void {
            stage.dog_engine.deinit();
            stage.cat_engine.deinit();
            gpa.free(stage.tensor);
            gpa.free(stage.dog_bytes);
            gpa.free(stage.cat_bytes);
        }
    };

    /// Installs a face stage (built off the worker thread), replacing any
    /// earlier one. Called on the compute thread between frames.
    pub fn attachFace(core: *Core, stage: FaceStage) void {
        if (core.face) |*old| old.deinit(core.gpa);
        core.face = stage;
    }

    pub fn detachFace(core: *Core) void {
        if (core.face) |*old| old.deinit(core.gpa);
        core.face = null;
        core.face_published.store(0, .release);
    }

    pub fn readFace(core: *Core, out: *pet_face.Result) bool {
        if (core.face_published.load(.acquire) == 0) return false;
        const published = core.face_slot.latest() orelse return false;
        out.* = published.value;
        return true;
    }

    fn publishFace(core: *Core, result: pet_face.Result) void {
        core.face_serial = result.frame_serial;
        core.face_slot.publish(result, result.timestamp_us);
        core.face_published.store(1, .release);
    }

    /// Runs the species' face model over the crop the body's head points
    /// imply and publishes the points; with no confident head the face
    /// result reads empty for the frame.
    fn computeFace(core: *Core, image: sampler.Frame, body: *const pet.Result, timestamp_us: i64) void {
        const stage = &(core.face orelse return);
        var result: pet_face.Result = std.mem.zeroes(pet_face.Result);
        result.frame_serial = core.face_serial + 1;
        result.timestamp_us = timestamp_us;
        result.kind = body.kind;
        const kind: pet.Kind = @fromBackingInt(@intCast(body.kind));
        const head = pet.headAnchor(&body.landmarks, &body.presences) orelse {
            stage.crop = null;
            core.publishFace(result);
            return;
        };
        const seed = pet_face.cropFromHead(head);
        const crop = if (stage.crop) |held| blk: {
            const away = @max(@abs(seed.center_x - held.center_x), @abs(seed.center_y - held.center_y));
            break :blk if (away < held.side * 0.5 and seed.side > held.side * 0.5 and seed.side < held.side * 2.0) held else seed;
        } else seed;
        stage.crop = crop;
        sampler.sampleRegion(image, crop, .unit, pet_face.input_side, stage.tensor);
        const engine = switch (kind) {
            .dog => &stage.dog_engine,
            .cat => &stage.cat_engine,
            .none => {
                core.publishFace(result);
                return;
            },
        };
        engine.writeInput(0, std.mem.sliceAsBytes(stage.tensor)) catch {
            core.publishFace(result);
            return;
        };
        engine.invoke() catch {
            core.publishFace(result);
            return;
        };
        const flat = engine.outputFloats(0) catch {
            core.publishFace(result);
            return;
        };
        const count = pet_face.pointCount(kind);
        pet_face.decode(flat, count, crop, &result.points);
        stage.filter.apply(&result.points, timestamp_us, core.filter_params, @floatFromInt(image.width));
        // The next crop follows the face itself, padded like the training crop.
        if (pet_face.cropFromPoints(&result.points, count)) |next| stage.crop = next;
        result.point_count = count;
        result.presence = body.presence;
        result.box = .{ crop.center_x - crop.side * 0.5, crop.center_y - crop.side * 0.5, crop.side, crop.side };
        result.expression = pet_face.expression(kind, &result.points);
        core.publishFace(result);
    }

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
        if (core.face) |*stage| stage.deinit(gpa);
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
        core.computeFace(image, &result, timestamp_us);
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
        if (core.face != null) {
            var face_result = std.mem.zeroes(pet_face.Result);
            face_result.frame_serial = core.face_serial + 1;
            face_result.timestamp_us = timestamp_us;
            core.publishFace(face_result);
        }
    }

    fn publish(core: *Core, result: pet.Result) void {
        core.serial = result.frame_serial;
        core.slot.publish(result, result.timestamp_us);
        core.published.store(1, .release);
    }
};
