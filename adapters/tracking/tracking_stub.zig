//! Tracking on platforms without the compiled inference stack: every
//! entry refuses. The export layer reports the refusal as its own status
//! so an SDK can tell "not built here" from "no result yet".

const std = @import("std");
const face = @import("face");
const hand = @import("hand");
const pose = @import("pose");
const pet = @import("pet");
const pet_face = @import("pet_face");
const object = @import("object");
const math = @import("math");

pub const supported = false;

pub const CreateError = error{ Unsupported, InvalidBundle, OutOfMemory };

/// The hand worker's refusing twin, same surface as the real one; the
/// file-level supported/CreateError cover both workers here.
pub const hand_worker = struct {
    pub const HandTracking = struct {};

    pub fn create(gpa: std.mem.Allocator, task_bytes: []const u8, threads: i32) CreateError!*HandTracking {
        _ = gpa;
        _ = task_bytes;
        _ = threads;
        return error.Unsupported;
    }

    pub fn destroy(tracking: *HandTracking) void {
        _ = tracking;
    }

    pub fn submitNv12(
        tracking: *HandTracking,
        width: u32,
        height: u32,
        timestamp_us: i64,
        conversion: math.color.Conversion,
        y: [*]const u8,
        y_stride: u32,
        uv: [*]const u8,
        uv_stride: u32,
    ) void {
        _ = tracking;
        _ = width;
        _ = height;
        _ = timestamp_us;
        _ = conversion;
        _ = y;
        _ = y_stride;
        _ = uv;
        _ = uv_stride;
    }

    pub fn setFilter(tracking: *HandTracking, params: face.smoothing.Params) void {
        _ = tracking;
        _ = params;
    }

    pub fn readResult(tracking: *HandTracking, out: *hand.Result) bool {
        _ = tracking;
        _ = out;
        return false;
    }
};

pub const Tracking = struct {};

pub fn create(gpa: std.mem.Allocator, task_bytes: []const u8, threads: i32) CreateError!*Tracking {
    _ = gpa;
    _ = task_bytes;
    _ = threads;
    return error.Unsupported;
}

pub fn destroy(tracking: *Tracking) void {
    _ = tracking;
}

pub fn submitNv12(
    tracking: *Tracking,
    width: u32,
    height: u32,
    timestamp_us: i64,
    conversion: math.color.Conversion,
    y: [*]const u8,
    y_stride: u32,
    uv: [*]const u8,
    uv_stride: u32,
) void {
    _ = tracking;
    _ = width;
    _ = height;
    _ = timestamp_us;
    _ = conversion;
    _ = y;
    _ = y_stride;
    _ = uv;
    _ = uv_stride;
}

pub fn setFilter(tracking: *Tracking, params: face.smoothing.Params) void {
    _ = tracking;
    _ = params;
}

pub fn readResult(tracking: *Tracking, out: *face.Result) bool {
    _ = tracking;
    _ = out;
    return false;
}

/// The pose worker's refusing twin, same surface as the real one.
pub const pose_worker = struct {
    pub const PoseTracking = struct {};

    pub fn create(gpa: std.mem.Allocator, task_bytes: []const u8, threads: i32) CreateError!*PoseTracking {
        _ = gpa;
        _ = task_bytes;
        _ = threads;
        return error.Unsupported;
    }

    pub fn destroy(tracking: *PoseTracking) void {
        _ = tracking;
    }

    pub fn reset(tracking: *PoseTracking) void {
        _ = tracking;
    }

    pub fn submitNv12(
        tracking: *PoseTracking,
        width: u32,
        height: u32,
        timestamp_us: i64,
        conversion: math.color.Conversion,
        y: [*]const u8,
        y_stride: u32,
        uv: [*]const u8,
        uv_stride: u32,
    ) void {
        _ = tracking;
        _ = width;
        _ = height;
        _ = timestamp_us;
        _ = conversion;
        _ = y;
        _ = y_stride;
        _ = uv;
        _ = uv_stride;
    }

    pub fn setFilter(tracking: *PoseTracking, params: face.smoothing.Params) void {
        _ = tracking;
        _ = params;
    }

    pub fn readResult(tracking: *PoseTracking, out: *pose.Result) bool {
        _ = tracking;
        _ = out;
        return false;
    }
};

/// The pet worker's refusing twin, same surface as the real one.
pub const pet_worker = struct {
    pub const PetTracking = struct {};

    pub fn create(gpa: std.mem.Allocator, detector_bytes: []const u8, landmarks_bytes: []const u8, threads: i32) CreateError!*PetTracking {
        _ = gpa;
        _ = detector_bytes;
        _ = landmarks_bytes;
        _ = threads;
        return error.Unsupported;
    }

    pub fn destroy(tracking: *PetTracking) void {
        _ = tracking;
    }

    pub fn submitNv12(
        tracking: *PetTracking,
        width: u32,
        height: u32,
        timestamp_us: i64,
        conversion: math.color.Conversion,
        y: [*]const u8,
        y_stride: u32,
        uv: [*]const u8,
        uv_stride: u32,
    ) void {
        _ = tracking;
        _ = width;
        _ = height;
        _ = timestamp_us;
        _ = conversion;
        _ = y;
        _ = y_stride;
        _ = uv;
        _ = uv_stride;
    }

    pub fn setFilter(tracking: *PetTracking, params: face.smoothing.Params) void {
        _ = tracking;
        _ = params;
    }

    pub fn readResult(tracking: *PetTracking, out: *pet.Result) bool {
        _ = tracking;
        _ = out;
        return false;
    }

    pub fn attachFace(tracking: *PetTracking, dog_model: []const u8, cat_model: []const u8, threads: i32) CreateError!void {
        _ = tracking;
        _ = dog_model;
        _ = cat_model;
        _ = threads;
        return error.Unsupported;
    }

    pub fn detachFace(tracking: *PetTracking) void {
        _ = tracking;
    }

    pub fn readFace(tracking: *PetTracking, out: *pet_face.Result) bool {
        _ = tracking;
        _ = out;
        return false;
    }
};

/// The object worker's refusing twin, same surface as the real one.
pub const object_worker = struct {
    pub const ObjectTracking = struct {};

    pub fn create(gpa: std.mem.Allocator, model_bytes: []const u8, threads: i32) CreateError!*ObjectTracking {
        _ = gpa;
        _ = model_bytes;
        _ = threads;
        return error.Unsupported;
    }

    pub fn destroy(tracking: *ObjectTracking) void {
        _ = tracking;
    }

    pub fn submitNv12(
        tracking: *ObjectTracking,
        width: u32,
        height: u32,
        timestamp_us: i64,
        conversion: math.color.Conversion,
        y: [*]const u8,
        y_stride: u32,
        uv: [*]const u8,
        uv_stride: u32,
    ) void {
        _ = tracking;
        _ = width;
        _ = height;
        _ = timestamp_us;
        _ = conversion;
        _ = y;
        _ = y_stride;
        _ = uv;
        _ = uv_stride;
    }

    pub fn readResult(tracking: *ObjectTracking, out: *object.Result) bool {
        _ = tracking;
        _ = out;
        return false;
    }
};
