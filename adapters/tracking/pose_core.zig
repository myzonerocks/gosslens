//! The pose inference core: detection plus the landmark model out of one
//! bundle, run detect-then-track, synchronous and free of threading. The host
//! and android tiers wrap it in a worker (pose_tracking.zig); the web tier,
//! whose wasm module is single-threaded, drives it directly.

const std = @import("std");
const bundle = @import("bundle");
const runtime = @import("runtime");
const detector = @import("detector");
const sampler = @import("sampler");
const smoothing = sampler.smoothing;
pub const smoothing_params_type = smoothing.Params;
const pose = @import("pose");
const graph = @import("graph");

pub const supported = true;

pub const CreateError = error{ Unsupported, InvalidBundle, OutOfMemory };

const max_candidates = 8;
const presence_floor = 0.5;
/// How often a carried lock is checked against the detector, in frames, and
/// how far a detection may sit from the lock and still be the same body.
const verify_every: u32 = 8;
/// How often an empty frame is read by quarters for a far person.
const far_every: u32 = 4;
const same_body_reach: f32 = 0.6;
/// The coarse frame a scene cut is read from, and how much of it has to change.
const thumb_side: u32 = 12;
const cut_change: f32 = 0.22;

fn engineInputSide(engine: *const runtime.Engine) ?u32 {
    const tensor = runtime.c.TfLiteInterpreterGetInputTensor(engine.interpreter, 0) orelse return null;
    if (runtime.c.TfLiteTensorNumDims(tensor) != 4) return null;
    return @intCast(runtime.c.TfLiteTensorDim(tensor, 1));
}

fn anchorTotal(engine: *const runtime.Engine) ?usize {
    const tensor = runtime.c.TfLiteInterpreterGetOutputTensor(engine.interpreter, 0) orelse return null;
    if (runtime.c.TfLiteTensorNumDims(tensor) < 2) return null;
    return @intCast(runtime.c.TfLiteTensorDim(tensor, 1));
}

fn outputFloatCount(engine: *const runtime.Engine, index: i32) usize {
    const tensor = runtime.c.TfLiteInterpreterGetOutputTensor(engine.interpreter, index) orelse return 0;
    return runtime.c.TfLiteTensorByteSize(tensor) / @sizeOf(f32);
}

fn score01(raw: f32) f32 {
    return if (raw < 0.0 or raw > 1.0) 1.0 / (1.0 + @exp(-raw)) else raw;
}

pub const Core = struct {
    gpa: std.mem.Allocator,
    task_bytes: []u8,
    detector_payload: bundle.Payload,
    landmarks_payload: bundle.Payload,
    detector_engine: runtime.Engine,
    landmarks_engine: runtime.Engine,

    detector_side: u32,
    landmark_side: u32,
    anchors: []detector.Anchor,
    detector_tensor: []f32,
    landmark_tensor: []f32,

    /// The region the last frame settled on, which the next frame tracks from
    /// instead of detecting again.
    lock: ?sampler.Region = null,
    /// Frames the lock has been carried without the detector confirming a
    /// body is still there. The landmark model's flag stays high on a crop
    /// holding a different person, so the detector lets go of a lock carried
    /// across a cut or onto a neighbour, not the flag.
    locked_frames: u32 = 0,
    /// Frames in a row with nobody found, which paces the far pass.
    empty_frames: u32 = 0,
    /// A coarse picture of the last frame, so a frame that changed wholesale
    /// reads as the cut it is and drops the lock at once.
    thumb: [thumb_side * thumb_side * 3]f32 = @splat(0),
    has_thumb: bool = false,
    /// The filter the next compute applies, written by the thread that calls compute.
    filter_params: smoothing.Params = .{},
    filter: smoothing.Stream(pose.landmark_count * 3) = .{},
    /// The last tracked body, carried through an empty frame by the hold.
    held: pose.Result = std.mem.zeroes(pose.Result),
    has_held: bool = false,
    slot: graph.ResultSlot(pose.Result) = .{},
    /// Whether a result has ever been published. A u32 because wasm32 has no
    /// 64-bit atomic, and a flag is all a reader needs: the sequence-locked slot
    /// below is what makes the value itself safe to read across threads.
    published: std.atomic.Value(u32) = .init(0),
    serial: u64 = 0,

    /// Copies the bundle, stands both engines up, and verifies the landmark
    /// model's output contract. Every tensor it will ever need is allocated
    /// here, so computing a frame allocates nothing.
    pub fn init(gpa: std.mem.Allocator, task_bytes: []const u8, threads: i32) CreateError!*Core {
        const core = gpa.create(Core) catch return error.OutOfMemory;
        errdefer gpa.destroy(core);

        const owned_bytes = gpa.dupe(u8, task_bytes) catch return error.OutOfMemory;
        errdefer gpa.free(owned_bytes);

        const task = bundle.Bundle.open(owned_bytes) catch return error.InvalidBundle;
        const detector_entry = task.find("pose_detector.tflite") catch return error.InvalidBundle;
        const landmarks_entry = task.find("pose_landmarks_detector.tflite") catch return error.InvalidBundle;

        const detector_payload = task.payload(gpa, detector_entry) catch return error.InvalidBundle;
        errdefer detector_payload.deinit(gpa);
        const landmarks_payload = task.payload(gpa, landmarks_entry) catch return error.InvalidBundle;
        errdefer landmarks_payload.deinit(gpa);

        var detector_engine = runtime.Engine.init(detector_payload.bytes, threads) catch return error.InvalidBundle;
        errdefer detector_engine.deinit();
        var landmarks_engine = runtime.Engine.init(landmarks_payload.bytes, threads) catch return error.InvalidBundle;
        errdefer landmarks_engine.deinit();

        const detector_side = engineInputSide(&detector_engine) orelse return error.InvalidBundle;
        const landmark_side = engineInputSide(&landmarks_engine) orelse return error.InvalidBundle;
        const total = anchorTotal(&detector_engine) orelse return error.InvalidBundle;
        const plan = detector.planForModel(detector_side, total) orelse return error.InvalidBundle;

        // The landmark model's output contract: the five-value raw points at
        // zero and the pose flag at one. A bundle whose sizes disagree is a
        // wiring defect to refuse, not to run with.
        if (outputFloatCount(&landmarks_engine, 0) != pose.raw_landmark_count * pose.raw_values_per_landmark) return error.InvalidBundle;
        if (outputFloatCount(&landmarks_engine, 1) != 1) return error.InvalidBundle;

        const anchors = gpa.alloc(detector.Anchor, total) catch return error.OutOfMemory;
        errdefer gpa.free(anchors);
        detector.generateAnchors(detector_side, plan, anchors);

        const detector_tensor = gpa.alloc(f32, @as(usize, detector_side) * detector_side * 3) catch return error.OutOfMemory;
        errdefer gpa.free(detector_tensor);
        const landmark_tensor = gpa.alloc(f32, @as(usize, landmark_side) * landmark_side * 3) catch return error.OutOfMemory;
        errdefer gpa.free(landmark_tensor);

        core.* = .{
            .gpa = gpa,
            .task_bytes = owned_bytes,
            .detector_payload = detector_payload,
            .landmarks_payload = landmarks_payload,
            .detector_engine = detector_engine,
            .landmarks_engine = landmarks_engine,
            .detector_side = detector_side,
            .landmark_side = landmark_side,
            .anchors = anchors,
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
        gpa.free(core.anchors);
        core.landmarks_payload.deinit(gpa);
        core.detector_payload.deinit(gpa);
        gpa.free(core.task_bytes);
        gpa.destroy(core);
    }

    /// Whether the detector finds a body near a carried lock. False on any
    /// failure, because a lock nobody can confirm is a lock to let go of.
    /// The detector over one region of the frame: the region the most
    /// confident body in it would be read from, or null for nobody.
    fn detectIn(core: *Core, image: sampler.Frame, region: sampler.Region, floor: f32) ?sampler.Region {
        // Symmetric input, the pose detector's own tensor range - the face
        // detector's convention, not the palm detector's.
        sampler.sampleRegion(image, region, .symmetric, core.detector_side, core.detector_tensor);
        core.detector_engine.writeInput(0, std.mem.sliceAsBytes(core.detector_tensor)) catch return null;
        core.detector_engine.invoke() catch return null;
        const raw_boxes = core.detector_engine.outputFloats(0) catch return null;
        const raw_scores = core.detector_engine.outputFloats(1) catch return null;
        var candidates: [max_candidates]detector.pose.Detection = undefined;
        const found = detector.pose.decode(raw_boxes, raw_scores, core.anchors, @floatFromInt(core.detector_side), floor, &candidates);
        if (found.len == 0) return null;
        return pose.regionFromDetection(found[0], region);
    }

    /// Nine overlapping tiles of the frame, each read at more than twice the
    /// detail of the whole, for a person too small to be found in it. A
    /// lower detector floor than the whole frame's, since the landmark
    /// model's own presence still gates what is published.
    fn detectFar(core: *Core, image: sampler.Frame, square: sampler.Region) ?sampler.Region {
        const tile_side = square.side * 0.45;
        const steps = [_]f32{ -0.275, 0, 0.275 };
        for (steps) |down| {
            for (steps) |across| {
                const tile: sampler.Region = .{
                    .center_x = square.center_x + across * square.side,
                    .center_y = square.center_y + down * square.side,
                    .side = tile_side,
                    .rotation = 0,
                };
                if (core.detectIn(image, tile, 0.35)) |region| return region;
            }
        }
        return null;
    }

    fn detectorSeesBodyNear(core: *Core, image: sampler.Frame, square: sampler.Region, held: sampler.Region) bool {
        sampler.sampleRegion(image, square, .symmetric, core.detector_side, core.detector_tensor);
        core.detector_engine.writeInput(0, std.mem.sliceAsBytes(core.detector_tensor)) catch return false;
        core.detector_engine.invoke() catch return false;
        const raw_boxes = core.detector_engine.outputFloats(0) catch return false;
        const raw_scores = core.detector_engine.outputFloats(1) catch return false;
        var candidates: [max_candidates]detector.pose.Detection = undefined;
        const found = detector.pose.decode(raw_boxes, raw_scores, core.anchors, @floatFromInt(core.detector_side), 0.5, &candidates);
        for (found) |one| {
            const region = pose.regionFromDetection(one, square);
            const dx = region.center_x - held.center_x;
            const dy = region.center_y - held.center_y;
            if (@sqrt(dx * dx + dy * dy) < held.side * same_body_reach) return true;
        }
        return false;
    }

    /// Runs detection when there is no lock, then the landmark model, and
    /// publishes the result. Every failure publishes an empty result rather
    /// than leaving the last one to look current.
    /// Nobody is being followed: no lock, no hold, no thumbnail to read a cut
    /// against, and a filter with no history.
    pub fn forget(core: *Core) void {
        core.lock = null;
        core.locked_frames = 0;
        core.has_thumb = false;
        core.has_held = false;
        core.empty_frames = 0;
        core.filter = .{};
    }

    pub fn compute(core: *Core, image: sampler.Frame, timestamp_us: i64) void {
        const square = sampler.frameSquare(image.width, image.height);
        // A frame that changed wholesale is a cut: whoever was tracked is not
        // in it, whatever the landmark model's flag says about the crop.
        var thumb: [thumb_side * thumb_side * 3]f32 = undefined;
        sampler.sampleRegion(image, square, .unit, thumb_side, &thumb);
        if (core.has_thumb and core.lock != null) {
            var changed: f32 = 0;
            for (thumb, core.thumb) |now, was| changed += @abs(now - was);
            if (changed / @as(f32, thumb.len) > cut_change) {
                // A cut is a different scene: the body that was being held is
                // not in it, so the hold goes with the lock rather than being
                // republished over the new picture at a fading presence.
                core.lock = null;
                core.has_held = false;
            }
        }
        core.thumb = thumb;
        core.has_thumb = true;
        // A lock carried long enough is asked of the detector: a body has to
        // still be detected where the lock says, or the lock is let go.
        if (core.lock) |held| {
            core.locked_frames += 1;
            if (core.locked_frames >= verify_every) {
                core.locked_frames = 0;
                if (!core.detectorSeesBodyNear(image, square, held)) {
                    core.lock = null;
                }
            }
        }
        const crop = core.lock orelse detect: {
            core.locked_frames = 0;
            var region = core.detectIn(image, square, 0.5);
            if (region == null) {
                // A person far from the camera is a few pixels to a detector
                // reading the whole frame, so when the frame holds nobody the
                // four quarters are read at twice the size, now and then.
                if (core.empty_frames % far_every == 0) region = core.detectFar(image, square);
                core.empty_frames +%= 1;
            }
            const found = region orelse {
                core.publishEmpty(timestamp_us);
                return;
            };
            core.empty_frames = 0;
            core.lock = found;
            break :detect found;
        };

        sampler.sampleRegion(image, crop, .unit, core.landmark_side, core.landmark_tensor);
        core.landmarks_engine.writeInput(0, std.mem.sliceAsBytes(core.landmark_tensor)) catch {
            core.publishEmpty(timestamp_us);
            return;
        };
        core.landmarks_engine.invoke() catch {
            core.publishEmpty(timestamp_us);
            return;
        };
        const raw_landmarks = core.landmarks_engine.outputFloats(0) catch {
            core.publishEmpty(timestamp_us);
            return;
        };
        const presence_out = core.landmarks_engine.outputFloats(1) catch {
            core.publishEmpty(timestamp_us);
            return;
        };
        const presence = score01(presence_out[0]);
        if (presence < presence_floor) {
            core.lock = null;
            core.publishEmpty(timestamp_us);
            return;
        }

        var landmarks: [pose.raw_landmark_count]pose.Landmark = undefined;
        var visibilities: [pose.raw_landmark_count]f32 = undefined;
        var presences: [pose.raw_landmark_count]f32 = undefined;
        pose.decodeLandmarks(raw_landmarks, crop, @floatFromInt(core.landmark_side), &landmarks, &visibilities, &presences);
        core.lock = pose.regionFromLandmarks(&landmarks);

        var result: pose.Result = undefined;
        result.frame_serial = core.serial + 1;
        result.timestamp_us = timestamp_us;
        result.presence = presence;
        result.landmark_count = pose.landmark_count;
        for (0..pose.landmark_count) |at| {
            result.landmarks[at * 3] = landmarks[at].x;
            result.landmarks[at * 3 + 1] = landmarks[at].y;
            result.landmarks[at * 3 + 2] = landmarks[at].z;
            result.visibilities[at] = visibilities[at];
            result.presences[at] = presences[at];
        }
        const p = core.filter_params;
        core.filter.apply(&result.landmarks, timestamp_us, p, @floatFromInt(image.width));
        core.held = result;
        core.has_held = true;
        core.filter.predict(&result.landmarks, p);
        core.publish(result);
    }

    /// The latest published result. False until the first frame has computed.
    pub fn readResult(core: *Core, out: *pose.Result) bool {
        if (core.published.load(.acquire) == 0) return false;
        const published = core.slot.latest() orelse return false;
        out.* = published.value;
        return true;
    }

    /// A frame with no body: inside the hold window the last body goes out on
    /// its extrapolated pose with a decaying presence; past it the empty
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
        var result = std.mem.zeroes(pose.Result);
        result.frame_serial = core.serial + 1;
        result.timestamp_us = timestamp_us;
        core.publish(result);
    }

    fn publish(core: *Core, result: pose.Result) void {
        core.serial = result.frame_serial;
        core.slot.publish(result, result.timestamp_us);
        core.published.store(1, .release);
    }
};
