//! The object tracking core: the pinned object detector over the whole frame,
//! its boxes suppressed and handed persistent ids, synchronous and free of
//! threading. The host and android tiers wrap it in a worker
//! (object_tracking.zig); the web tier drives it directly.

const std = @import("std");
const runtime = @import("runtime");
const sampler = @import("sampler");
const pet = @import("pet");
const object = @import("object");
const graph = @import("graph");

pub const supported = true;

pub const CreateError = error{ Unsupported, InvalidBundle, OutOfMemory };

const detect_threshold = 0.45;
const nms_overlap = 0.4;

fn dimsMatch(engine: *const runtime.Engine, index: usize, expected: []const i32, input: bool) bool {
    var buf: [8]i32 = undefined;
    const dims = (if (input) engine.inputDims(index, &buf) else engine.outputDims(index, &buf)) catch return false;
    return std.mem.eql(i32, dims, expected);
}

pub const Core = struct {
    gpa: std.mem.Allocator,
    model_bytes: []u8,
    engine: runtime.Engine,
    scores_output: usize,
    boxes_output: usize,
    tensor: []f32,
    tracker: object.Tracker = .{},
    slot: graph.ResultSlot(object.Result) = .{},
    published: std.atomic.Value(u32) = .init(0),
    serial: u64 = 0,

    /// Copies the detector, stands it up, and verifies its tensor contract.
    pub fn init(gpa: std.mem.Allocator, model: []const u8, threads: i32) CreateError!*Core {
        const core = gpa.create(Core) catch return error.OutOfMemory;
        errdefer gpa.destroy(core);
        const model_bytes = gpa.dupe(u8, model) catch return error.OutOfMemory;
        errdefer gpa.free(model_bytes);
        var engine = runtime.Engine.init(model_bytes, threads) catch return error.InvalidBundle;
        errdefer engine.deinit();
        const side: i32 = @intCast(pet.detector_side);
        if (!dimsMatch(&engine, 0, &.{ 1, side, side, 3 }, true)) return error.InvalidBundle;
        if (engine.outputCount() != 2) return error.InvalidBundle;
        const anchors: i32 = @intCast(pet.detector_anchor_count);
        const classes: i32 = @intCast(pet.detector_class_count);
        var scores_output: usize = 0;
        var boxes_output: usize = 1;
        if (dimsMatch(&engine, 0, &.{ 1, anchors, 4 }, false)) {
            scores_output = 1;
            boxes_output = 0;
        }
        if (!dimsMatch(&engine, scores_output, &.{ 1, anchors, classes }, false)) return error.InvalidBundle;
        if (!dimsMatch(&engine, boxes_output, &.{ 1, anchors, 4 }, false)) return error.InvalidBundle;
        const tensor = gpa.alloc(f32, @as(usize, pet.detector_side) * pet.detector_side * 3) catch return error.OutOfMemory;
        errdefer gpa.free(tensor);
        core.* = .{ .gpa = gpa, .model_bytes = model_bytes, .engine = engine, .scores_output = scores_output, .boxes_output = boxes_output, .tensor = tensor };
        return core;
    }

    pub fn deinit(core: *Core) void {
        const gpa = core.gpa;
        core.engine.deinit();
        gpa.free(core.tensor);
        gpa.free(core.model_bytes);
        gpa.destroy(core);
    }

    /// Detects over the whole frame, assigns ids, and publishes. A failure
    /// publishes an empty result rather than leaving the last one current.
    pub fn compute(core: *Core, image: sampler.Frame, timestamp_us: i64) void {
        const square = sampler.frameSquare(image.width, image.height);
        sampler.sampleRegion(image, square, .symmetric, pet.detector_side, core.tensor);
        var result: object.Result = std.mem.zeroes(object.Result);
        result.frame_serial = core.serial + 1;
        result.timestamp_us = timestamp_us;
        core.engine.writeInput(0, std.mem.sliceAsBytes(core.tensor)) catch {
            core.publish(result);
            return;
        };
        core.engine.invoke() catch {
            core.publish(result);
            return;
        };
        const scores = core.engine.outputFloats(core.scores_output) catch {
            core.publish(result);
            return;
        };
        const boxes = core.engine.outputFloats(core.boxes_output) catch {
            core.publish(result);
            return;
        };
        var dets: [object.max_objects]object.Detection = undefined;
        const kept = object.decode(scores, boxes, square, detect_threshold, nms_overlap, &dets);
        core.tracker.assign(kept, &result.objects);
        result.count = @intCast(kept.len);
        core.publish(result);
    }

    pub fn readResult(core: *Core, out: *object.Result) bool {
        if (core.published.load(.acquire) == 0) return false;
        const published = core.slot.latest() orelse return false;
        out.* = published.value;
        return true;
    }

    fn publish(core: *Core, result: object.Result) void {
        core.serial = result.frame_serial;
        core.slot.publish(result, result.timestamp_us);
        core.published.store(1, .release);
    }
};
