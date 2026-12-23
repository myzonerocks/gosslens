//! The rigid-body world for lens content: Jolt behind a C shim, fixed
//! 60 Hz stepping for determinism, poses read back as column-major
//! transforms ready for the model draw path.

const std = @import("std");

/// Whether a real backend exists on this target.
pub const supported = true;

pub const Shape = enum(u32) {
    box = 0,
    sphere = 1,
    /// Axis vertical; size is radius, half-height.
    cylinder = 2,
    /// Axis vertical; size is radius, half-height of the cylinder part.
    capsule = 3,
};

pub const Motion = enum(u32) {
    static = 0,
    dynamic = 1,
    /// The engine drives its pose each step; chained bodies follow.
    kinematic = 2,
};

pub const invalid_body: u32 = std.math.maxInt(u32);

extern fn goss_physics_world_create(gravity_y: f32) ?*anyopaque;
extern fn goss_physics_world_destroy(handle: *anyopaque) void;
extern fn goss_physics_body_add(handle: *anyopaque, shape: u32, pos: *const [3]f32, size: *const [3]f32, motion: u32) u32;
extern fn goss_physics_body_add_oriented(handle: *anyopaque, shape: u32, pos: *const [3]f32, size: *const [3]f32, quat: *const [4]f32, motion: u32) u32;
extern fn goss_physics_body_add_material(handle: *anyopaque, shape: u32, pos: *const [3]f32, size: *const [3]f32, quat: *const [4]f32, friction: f32, restitution: f32, motion: u32, planar: u32) u32;
extern fn goss_physics_body_add_hull(handle: *anyopaque, points: [*]const f32, point_count: u32, pos: *const [3]f32, quat: *const [4]f32, friction: f32, restitution: f32, motion: u32, planar: u32) u32;
extern fn goss_physics_body_add_mesh(handle: *anyopaque, points: [*]const f32, point_count: u32, indices: [*]const u32, index_count: u32, pos: *const [3]f32, quat: *const [4]f32, friction: f32, restitution: f32) u32;
extern fn goss_physics_step(handle: *anyopaque, dt_seconds: f32) void;
extern fn goss_physics_body_set_motion(handle: *anyopaque, body: u32, motion: u32) void;
extern fn goss_physics_body_remove(handle: *anyopaque, body: u32) void;
extern fn goss_physics_body_wake(handle: *anyopaque, body: u32) void;
extern fn goss_physics_body_pose(handle: *anyopaque, body: u32, out: *[16]f32) i32;
extern fn goss_physics_constrain_distance(handle: *anyopaque, a: u32, b: u32, point_a: *const [3]f32, point_b: *const [3]f32, min: f32, max: f32) i32;
extern fn goss_physics_constrain_point(handle: *anyopaque, a: u32, b: u32, point_a: *const [3]f32, point_b: *const [3]f32) i32;
extern fn goss_physics_constrain_fixed(handle: *anyopaque, a: u32, b: u32) i32;
extern fn goss_physics_constrain_hinge(handle: *anyopaque, a: u32, b: u32, pivot: *const [3]f32, axis: *const [3]f32) i32;
extern fn goss_physics_constrain_spring(handle: *anyopaque, a: u32, b: u32, point_a: *const [3]f32, point_b: *const [3]f32, rest_length: f32, frequency: f32, damping: f32) i32;
extern fn goss_physics_body_move(handle: *anyopaque, body: u32, pos: *const [3]f32, dt: f32) void;
extern fn goss_physics_add_cloth(handle: *anyopaque, cols: u32, rows: u32, width: f32, height: f32, pos: *const [3]f32, compliance: f32) u32;
extern fn goss_physics_cloth_layer(handle: *anyopaque, body: u32, radius: f32, stride: u32) u32;
extern fn goss_physics_cloth_carry(handle: *anyopaque, body: u32, indices: [*]const u32, positions: [*]const f32, count: u32, dt_seconds: f32) u32;
extern fn goss_physics_add_softbody(handle: *anyopaque, verts: [*]const f32, vert_count: u32, faces: [*]const u32, face_count: u32, pressure: f32, pin_top: u32, pos: *const [3]f32) u32;
extern fn goss_physics_cloth_read(handle: *anyopaque, body: u32, out: [*]f32, max_vertices: u32) u32;
extern fn goss_physics_add_hair(handle: *anyopaque, strand_count: u32, verts: u32, length: f32, self_push: f32) u32;
extern fn goss_physics_remove_hair(handle: *anyopaque, hair_id: u32) u32;
extern fn goss_physics_hair_update(handle: *anyopaque, hair_id: u32, head_transform: [*]const f32, dt: f32) void;
extern fn goss_physics_hair_read(handle: *anyopaque, hair_id: u32, out: [*]f32, max_vertices: u32) u32;

pub const World = struct {
    handle: *anyopaque,

    pub fn create(gravity_y: f32) !World {
        return .{ .handle = goss_physics_world_create(gravity_y) orelse return error.WorldCreateFailed };
    }

    pub fn destroy(world: World) void {
        goss_physics_world_destroy(world.handle);
    }

    /// Half extents size a box; a sphere reads its radius from size[0].
    pub fn addBody(world: World, shape: Shape, position: [3]f32, size: [3]f32, motion: Motion) !u32 {
        const id = goss_physics_body_add(world.handle, @backingInt(shape), &position, &size, @backingInt(motion));
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Adds a body rotated by a quaternion (x, y, z, w), so an elongated
    /// shape can lie on its side or a static collider can tilt.
    pub fn addBodyOriented(world: World, shape: Shape, position: [3]f32, size: [3]f32, rotation: [4]f32, motion: Motion) !u32 {
        const id = goss_physics_body_add_oriented(world.handle, @backingInt(shape), &position, &size, &rotation, @backingInt(motion));
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Adds a rotated body with a surface material: friction (0 slippery,
    /// ~1 grippy) and restitution (0 dead, 1 bouncy). `planar` confines it to
    /// the z = 0 plane (x/y translation and z spin only) for a 2D world.
    pub fn addBodyMaterial(world: World, shape: Shape, position: [3]f32, size: [3]f32, rotation: [4]f32, friction: f32, restitution: f32, motion: Motion, planar: bool) !u32 {
        const id = goss_physics_body_add_material(world.handle, @backingInt(shape), &position, &size, &rotation, friction, restitution, @backingInt(motion), @intFromBool(planar));
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Adds a body whose shape is the convex hull of `points` (local space),
    /// an arbitrary faceted collider. Needs at least four points.
    pub fn addBodyHull(world: World, points: []const [3]f32, position: [3]f32, rotation: [4]f32, friction: f32, restitution: f32, motion: Motion, planar: bool) !u32 {
        const flat: [*]const f32 = @ptrCast(points.ptr);
        const id = goss_physics_body_add_hull(world.handle, flat, @intCast(points.len), &position, &rotation, friction, restitution, @backingInt(motion), @intFromBool(planar));
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Adds a static body whose collider is the concave triangle mesh of
    /// `points` and `indices` (three per triangle). Concave meshes are static.
    pub fn addBodyMesh(world: World, points: []const [3]f32, indices: []const u32, position: [3]f32, rotation: [4]f32, friction: f32, restitution: f32) !u32 {
        const flat: [*]const f32 = @ptrCast(points.ptr);
        const id = goss_physics_body_add_mesh(world.handle, flat, @intCast(points.len), indices.ptr, @intCast(indices.len), &position, &rotation, friction, restitution);
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Accumulates dt into fixed 60 Hz substeps - the determinism
    /// contract: the same dt sequence always lands the same poses.
    pub fn step(world: World, dt_seconds: f32) void {
        goss_physics_step(world.handle, dt_seconds);
    }

    /// Links two bodies with a distance constraint between local attach
    /// points - the chain link for content hanging off an anchor.
    pub fn constrainDistance(world: World, a: u32, b: u32, point_a: [3]f32, point_b: [3]f32, min: f32, max: f32) !void {
        if (goss_physics_constrain_distance(world.handle, a, b, &point_a, &point_b, min, max) != 0) return error.ConstraintFailed;
    }

    /// Pins two bodies at a single point (a ball joint): the point stays
    /// coincident while the bodies rotate freely about it - a pendulum pivot,
    /// unlike a distance constraint that only bounds separation.
    pub fn constrainPoint(world: World, a: u32, b: u32, point_a: [3]f32, point_b: [3]f32) !void {
        if (goss_physics_constrain_point(world.handle, a, b, &point_a, &point_b) != 0) return error.ConstraintFailed;
    }

    /// Welds two bodies together rigidly at their current relative pose (a
    /// fixed joint): no relative translation or rotation, so the body rides its
    /// anchor, unlike a point joint that lets it swing.
    pub fn constrainFixed(world: World, a: u32, b: u32) !void {
        if (goss_physics_constrain_fixed(world.handle, a, b) != 0) return error.ConstraintFailed;
    }

    /// Hinges two bodies at a world pivot about an axis: the body swings in the
    /// one plane perpendicular to the axis (a door or single-axis pendulum),
    /// unlike a point joint that swings every way.
    pub fn constrainHinge(world: World, a: u32, b: u32, pivot: [3]f32, axis: [3]f32) !void {
        if (goss_physics_constrain_hinge(world.handle, a, b, &pivot, &axis) != 0) return error.ConstraintFailed;
    }

    /// Tethers two bodies with a spring held at rest_length (frequency in
    /// Hz, damping 0..1): it stretches under load and bobs back, unlike the
    /// rigid distance chain.
    pub fn constrainSpring(world: World, a: u32, b: u32, point_a: [3]f32, point_b: [3]f32, rest_length: f32, frequency: f32, damping: f32) !void {
        if (goss_physics_constrain_spring(world.handle, a, b, &point_a, &point_b, rest_length, frequency, damping) != 0) return error.ConstraintFailed;
    }

    /// Drives a kinematic body toward a pose over dt; chained bodies
    /// swing after it.
    pub fn moveBody(world: World, body: u32, position: [3]f32, dt_seconds: f32) void {
        goss_physics_body_move(world.handle, body, &position, dt_seconds);
    }

    /// Switches a body's motion type at runtime - a dynamic body grabbed into
    /// a kinematic drag, then released back to dynamic so it flies off with
    /// the velocity the drag imparted.
    pub fn setBodyMotion(world: World, body: u32, motion: Motion) void {
        goss_physics_body_set_motion(world.handle, body, @backingInt(motion));
    }

    /// Removes a body from the world and destroys it - an erased live collider.
    pub fn removeBody(world: World, body: u32) void {
        goss_physics_body_remove(world.handle, body);
    }

    /// Wakes a body so it re-evaluates its support after a collider it rested
    /// on was erased.
    pub fn wakeBody(world: World, body: u32) void {
        goss_physics_body_wake(world.handle, body);
    }

    /// Adds a pinned-top cloth grid; its deformed vertices drive a mesh.
    /// `compliance` is how far the cloth gives under a newton: a stiff fabric
    /// gives less than a soft one. Zero asks for the solver's own middle.
    pub fn addCloth(world: World, cols: u32, rows: u32, width: f32, height: f32, position: [3]f32, compliance: f32) !u32 {
        const id = goss_physics_add_cloth(world.handle, cols, rows, width, height, &position, compliance);
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Adds a closed soft body from a mesh (verts + triangle faces) with an
    /// internal pressure: positive inflates the volume, zero leaves it limp.
    /// `pin_top` holds the top cap so it hangs in place. Reads back with clothRead.
    pub fn addSoftBody(world: World, verts: []const [3]f32, faces: []const u32, pressure: f32, pin_top: bool, position: [3]f32) !u32 {
        const flat: [*]const f32 = @ptrCast(verts.ptr);
        const id = goss_physics_add_softbody(world.handle, flat, @intCast(verts.len), faces.ptr, @intCast(faces.len / 3), pressure, @intFromBool(pin_top), &position);
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Gives a cloth a surface another cloth can rest on: spheres of `radius`
    /// metres on every `stride`-th vertex, carried onto those vertices at each
    /// step. Returns how many it made.
    pub fn clothLayer(world: World, body: u32, radius: f32, stride: u32) u32 {
        return goss_physics_cloth_layer(world.handle, body, radius, stride);
    }

    /// Carries a cloth's pinned vertices with whoever wears it: the named
    /// vertices are placed in world space and the velocity they moved at goes
    /// with them, so the sheet answers the walk rather than being teleported.
    pub fn clothCarry(world: World, body: u32, indices: []const u32, positions: []const f32, dt_seconds: f32) u32 {
        const count: u32 = @intCast(@min(indices.len, positions.len / 3));
        if (count == 0) return 0;
        return goss_physics_cloth_carry(world.handle, body, indices.ptr, positions.ptr, count, dt_seconds);
    }

    /// Reads the cloth's deformed world-space vertices (3 floats each)
    /// into out; returns the vertex count.
    pub fn clothRead(world: World, body: u32, out: []f32) u32 {
        return goss_physics_cloth_read(world.handle, body, out.ptr, @intCast(out.len / 3));
    }

    /// Adds a clump of strand_count strands, each `verts` long and
    /// `length` metres, rooted near the head. Returns a hair id.
    /// self_push is how hard strands that crowd each other push apart; zero
    /// lets them pass through one another.
    pub fn addHair(world: World, strand_count: u32, verts: u32, length: f32, self_push: f32) !u32 {
        const id = goss_physics_add_hair(world.handle, strand_count, verts, length, self_push);
        if (id == invalid_body) return error.BodyAddFailed;
        return id;
    }

    /// Releases one hair without waiting for world destroy; the id
    /// becomes a tombstone and other hair ids stay valid. Reports
    /// whether a live hair was actually removed.
    pub fn removeHair(world: World, hair_id: u32) bool {
        return goss_physics_remove_hair(world.handle, hair_id) != 0;
    }

    /// Moves the hair with the head (translation from the 16-float
    /// column-major transform) and steps it; the tips swing.
    pub fn hairUpdate(world: World, hair_id: u32, head_transform: [16]f32, dt_seconds: f32) void {
        goss_physics_hair_update(world.handle, hair_id, &head_transform, dt_seconds);
    }

    /// Reads simulated strand vertices (3 floats each); returns count.
    pub fn hairRead(world: World, hair_id: u32, out: []f32) u32 {
        return goss_physics_hair_read(world.handle, hair_id, out.ptr, @intCast(out.len / 3));
    }

    /// The body's column-major world transform.
    pub fn bodyPose(world: World, body: u32) ![16]f32 {
        var out: [16]f32 = undefined;
        if (goss_physics_body_pose(world.handle, body, &out) != 0) return error.BodyPoseFailed;
        return out;
    }
};

const t = std.testing;

test "a dropped sphere comes to rest on the floor" {
    const world = try World.create(-9.81);
    defer world.destroy();
    _ = try world.addBody(.box, .{ 0, -0.5, 0 }, .{ 10, 0.5, 10 }, .static);
    const ball = try world.addBody(.sphere, .{ 0, 3.0, 0 }, .{ 0.25, 0, 0 }, .dynamic);

    for (0..240) |_| world.step(1.0 / 60.0);
    const pose = try world.bodyPose(ball);
    // Resting height: floor top (0) plus the radius, less the solver's
    // documented penetration slop (0.02 by default).
    try t.expectApproxEqAbs(@as(f32, 0.25), pose[13], 0.03);
}

test "a point joint pins a body to its pivot instead of letting it fall" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const anchor = try world.addBody(.sphere, .{ 0, 2.0, 0 }, .{ 0.1, 0, 0 }, .static);
    const hung = try world.addBody(.sphere, .{ 0, 2.0, 0 }, .{ 0.1, 0, 0 }, .dynamic);
    try world.constrainPoint(anchor, hung, .{ 0, 0, 0 }, .{ 0, 0, 0 });

    for (0..240) |_| world.step(1.0 / 60.0);
    const pose = try world.bodyPose(hung);
    // The pivot pins its centre of mass at the anchor, so it never falls the
    // way an unconstrained body under -9.81 gravity would over four seconds.
    try t.expectApproxEqAbs(@as(f32, 2.0), pose[13], 0.05);
}

test "a point joint holds against a kinematic anchor" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const anchor = try world.addBody(.box, .{ 0, 2.0, 0 }, .{ 0.05, 0.05, 0.05 }, .kinematic);
    const hung = try world.addBody(.sphere, .{ 0, 2.0, 0 }, .{ 0.1, 0, 0 }, .dynamic);
    try world.constrainPoint(anchor, hung, .{ 0, 0, 0 }, .{ 0, 0, 0 });
    for (0..240) |_| world.step(1.0 / 60.0);
    const pose = try world.bodyPose(hung);
    // A kinematic anchor pins the constraint the same as a static one; the
    // body must not free-fall away from y = 2.
    try t.expectApproxEqAbs(@as(f32, 2.0), pose[13], 0.05);
}

test "a hinge joint swings a body in one plane about its axis" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const anchor = try world.addBody(.box, .{ 0, 2.0, 0 }, .{ 0.05, 0.05, 0.05 }, .kinematic);
    // The pendant starts out along +x in the anchor's z = 0 plane; a z-axis
    // hinge lets it swing down in that plane but pins its depth so it never
    // leaves z = 0 (rotation about z preserves the depth coordinate).
    const pend = try world.addBody(.sphere, .{ 0.5, 2.0, 0 }, .{ 0.08, 0, 0 }, .dynamic);
    try world.constrainHinge(anchor, pend, .{ 0, 2.0, 0 }, .{ 0, 0, 1 });

    for (0..240) |_| world.step(1.0 / 60.0);
    const p = try world.bodyPose(pend);
    // The hinge pins the depth exactly to its plane (z stays 0, the distinctive
    // single-axis behavior), and the pendant swings down under gravity within
    // its swing radius about the pivot.
    try t.expectApproxEqAbs(@as(f32, 0.0), p[14], 0.01);
    try t.expect(p[13] < 1.9);
    try t.expect(@abs(p[12]) <= 0.55);
}

test "a fixed joint welds a body rigidly to its anchor" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const anchor = try world.addBody(.box, .{ 0, 2.0, 0 }, .{ 0.05, 0.05, 0.05 }, .static);
    // The dynamic body sits offset from the anchor; a fixed joint must hold
    // that exact offset (no swing toward the anchor, no fall under gravity).
    const welded = try world.addBody(.sphere, .{ 0.5, 2.0, 0 }, .{ 0.1, 0, 0 }, .dynamic);
    try world.constrainFixed(anchor, welded);

    for (0..240) |_| world.step(1.0 / 60.0);
    const pose = try world.bodyPose(welded);
    try t.expectApproxEqAbs(@as(f32, 0.5), pose[12], 0.05); // keeps its x offset
    try t.expectApproxEqAbs(@as(f32, 2.0), pose[13], 0.05); // does not fall
}

test "a spring joint stretches under gravity and settles below its rest length" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const anchor = try world.addBody(.box, .{ 0, 2.0, 0 }, .{ 0.05, 0.05, 0.05 }, .kinematic);
    // The pendant starts exactly a rest length (0.5) below the anchor. A rigid
    // rope would hold it there; the spring is soft, so gravity stretches it and
    // it settles below that rest position, hanging straight down.
    const pend = try world.addBody(.sphere, .{ 0, 1.5, 0 }, .{ 0.08, 0, 0 }, .dynamic);
    try world.constrainSpring(anchor, pend, .{ 0, 0, 0 }, .{ 0, 0, 0 }, 0.5, 2.0, 0.5);

    for (0..240) |_| world.step(1.0 / 60.0);
    const p = try world.bodyPose(pend);
    // Stretched below the 1.5 rest position, but bounded by the spring (not a
    // free fall), and hanging straight under the anchor.
    try t.expect(p[13] < 1.48);
    try t.expect(p[13] > 1.30);
    try t.expect(@abs(p[12]) < 0.05);
    try t.expect(@abs(p[14]) < 0.05);
}

test "a cylinder rests upright at its half height, above where a sphere sits" {
    const world = try World.create(-9.81);
    defer world.destroy();
    _ = try world.addBody(.box, .{ 0, -0.1, 0 }, .{ 4, 0.1, 4 }, .static); // floor top at y = 0
    // A cylinder dropped straight down with no spin lands flat on its base and
    // rests with its centre a half height (0.3) above the floor.
    const cyl = try world.addBody(.cylinder, .{ 0, 1.0, 0 }, .{ 0.1, 0.3, 0.1 }, .dynamic);
    // A sphere of the same radius rests far lower, its centre one radius up.
    const ball = try world.addBody(.sphere, .{ 1.0, 1.0, 0 }, .{ 0.1, 0, 0 }, .dynamic);
    for (0..240) |_| world.step(1.0 / 60.0);
    const cyl_pose = try world.bodyPose(cyl);
    const ball_pose = try world.bodyPose(ball);
    try t.expectApproxEqAbs(@as(f32, 0.3), cyl_pose[13], 0.03);
    try t.expectApproxEqAbs(@as(f32, 0.1), ball_pose[13], 0.03);
    try t.expect(cyl_pose[13] > ball_pose[13] + 0.15);
}

test "a horizontal capsule bridges a gap a sphere falls through" {
    const world = try World.create(-9.81);
    defer world.destroy();
    _ = try world.addBody(.box, .{ 0, -0.1, 0 }, .{ 4, 0.1, 4 }, .static); // floor top at y = 0
    _ = try world.addBody(.box, .{ -0.5, 0.25, 0 }, .{ 0.1, 0.25, 0.4 }, .static); // pillar tops at y = 0.5,
    _ = try world.addBody(.box, .{ 0.5, 0.25, 0 }, .{ 0.1, 0.25, 0.4 }, .static); // inner faces at x = +-0.4
    // A capsule laid on its side (a quarter turn about z) spans wider than the
    // 0.8 gap, so it rests bridging the pillar tops well above the floor.
    const quarter_turn_z = [4]f32{ 0, 0, 0.70710678, 0.70710678 };
    const cap = try world.addBodyOriented(.capsule, .{ 0, 1.0, 0 }, .{ 0.12, 0.35, 0 }, quarter_turn_z, .dynamic);
    // A sphere of the capsule's radius drops straight through the gap to the floor.
    const ball = try world.addBody(.sphere, .{ 0, 1.0, 0 }, .{ 0.12, 0, 0 }, .dynamic);
    for (0..240) |_| world.step(1.0 / 60.0);
    const cap_pose = try world.bodyPose(cap);
    const ball_pose = try world.bodyPose(ball);
    try t.expect(cap_pose[13] > 0.4); // bridging, up near the pillar tops
    try t.expect(ball_pose[13] < 0.2); // fallen through, resting on the floor
    try t.expect(cap_pose[13] > ball_pose[13] + 0.3);
}

test "a jiggle chain trails a swept anchor with secondary motion" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const anchor = try world.addBody(.sphere, .{ 0, 1.0, 0 }, .{ 0.02, 0, 0 }, .kinematic);
    // Four soft spring links hanging below the anchor; the last body is the tip.
    const seg: f32 = 0.125;
    var prev = anchor;
    var prev_y: f32 = 1.0;
    var tip = anchor;
    var i: usize = 0;
    while (i < 4) : (i += 1) {
        const y = prev_y - seg;
        const b = try world.addBody(.sphere, .{ 0, y, 0 }, .{ 0.02, 0, 0 }, .dynamic);
        try world.constrainSpring(prev, b, .{ 0, 0, 0 }, .{ 0, 0, 0 }, seg, 2.0, 0.3);
        prev = b;
        prev_y = y;
        tip = b;
    }
    // Sweep the anchor to +x; the soft chain cannot keep up, so the tip trails
    // behind the anchor's x - the secondary motion a rigid attach never shows.
    var step: usize = 0;
    while (step < 48) : (step += 1) {
        const x = 0.8 * @as(f32, @floatFromInt(step + 1)) / 48.0;
        world.moveBody(anchor, .{ x, 1.0, 0 }, 1.0 / 60.0);
        world.step(1.0 / 60.0);
    }
    const anchor_pose = try world.bodyPose(anchor);
    const tip_pose = try world.bodyPose(tip);
    try t.expect(tip_pose[12] < anchor_pose[12] - 0.05); // lags well behind in x
    try t.expect(tip_pose[13] < anchor_pose[13] - 0.2); // still hanging below
}

test "friction decides whether a body grips a slope or slides down it" {
    const world = try World.create(-9.81);
    defer world.destroy();
    // A wide slab tilted a quarter turn's eighth (25 degrees about z) is a ramp.
    const tilt = [4]f32{ 0, 0, 0.21644, 0.97630 };
    _ = try world.addBodyMaterial(.box, .{ 0, 0, 0 }, .{ 1.5, 0.2, 0.8 }, tilt, 1.0, 0.0, .static, false);
    // Two blocks dropped onto the ramp aligned to it, apart in z so they never
    // touch: one grippy, one nearly frictionless. Blocks slide rather than
    // roll, so friction alone decides whether they hold or run down.
    const gripper = try world.addBodyMaterial(.box, .{ -0.1, 0.45, -0.3 }, .{ 0.1, 0.1, 0.1 }, tilt, 2.0, 0.0, .dynamic, false);
    const slider = try world.addBodyMaterial(.box, .{ -0.1, 0.45, 0.3 }, .{ 0.1, 0.1, 0.1 }, tilt, 0.02, 0.0, .dynamic, false);
    for (0..180) |_| world.step(1.0 / 60.0);
    const gripper_pose = try world.bodyPose(gripper);
    const slider_pose = try world.bodyPose(slider);
    // 25 degrees is below the grippy block's friction, so it holds near where it
    // sits; the slippery one runs down the slope a long way.
    try t.expect(@abs(gripper_pose[12]) < 0.35); // the grippy block holds near where it sits
    try t.expect(@abs(slider_pose[12]) > @abs(gripper_pose[12]) + 0.2); // the slippery one runs well past it
}

test "a convex hull collider gives a ball a slope to roll down" {
    const world = try World.create(-9.81);
    defer world.destroy();
    // A static wedge: a right-triangle prism whose long face rises to +x, so its
    // hull is a genuine ramp, not a box or sphere.
    const wedge = [_][3]f32{
        .{ -0.6, 0.0, -0.4 }, .{ 0.6, 0.0, -0.4 }, .{ 0.6, 0.6, -0.4 },
        .{ -0.6, 0.0, 0.4 },  .{ 0.6, 0.0, 0.4 },  .{ 0.6, 0.6, 0.4 },
    };
    _ = try world.addBodyHull(&wedge, .{ 0, 0, 0 }, .{ 0, 0, 0, 1 }, 0.5, 0.0, .static, false);
    // A ball set on the high side of the ramp rolls down to -x and off the low
    // edge; on a flat floor it would have stayed put.
    const ball = try world.addBody(.sphere, .{ 0.4, 1.0, 0 }, .{ 0.12, 0, 0 }, .dynamic);
    for (0..240) |_| world.step(1.0 / 60.0);
    const ball_pose = try world.bodyPose(ball);
    try t.expect(ball_pose[12] < -0.1); // rolled downhill from x = 0.4
}

test "restitution decides whether a ball bounces back or lands dead" {
    const world = try World.create(-9.81);
    defer world.destroy();
    _ = try world.addBody(.box, .{ 0, -0.3, 0 }, .{ 4, 0.3, 4 }, .static); // thick floor, top at y = 0
    const bouncy = try world.addBodyMaterial(.sphere, .{ -0.5, 0.8, 0 }, .{ 0.12, 0, 0 }, .{ 0, 0, 0, 1 }, 0.2, 0.7, .dynamic, false);
    const dead = try world.addBodyMaterial(.sphere, .{ 0.5, 0.8, 0 }, .{ 0.12, 0, 0 }, .{ 0, 0, 0, 1 }, 0.2, 0.0, .dynamic, false);
    // After the first impact the bouncy ball rebounds high while the dead one
    // just settles, so their peak heights over the rebound window diverge.
    var bouncy_peak: f32 = 0;
    var dead_peak: f32 = 0;
    for (0..200) |i| {
        world.step(1.0 / 60.0);
        if (i >= 40) {
            const bp = try world.bodyPose(bouncy);
            const dp = try world.bodyPose(dead);
            bouncy_peak = @max(bouncy_peak, bp[13]);
            dead_peak = @max(dead_peak, dp[13]);
        }
    }
    try t.expect(bouncy_peak > dead_peak + 0.1); // clearly rebounds higher than the dead ball
    try t.expect(dead_peak < 0.2); // stays down near rest
}

test "a concave mesh collider holds a ball in a valley a hull would fill" {
    const world = try World.create(-9.81);
    defer world.destroy();
    // A V-groove: two slanted strips meeting at the bottom, so its concavity
    // survives where a convex hull of the same points would fill it flat.
    const points = [_][3]f32{
        .{ -0.5, 0.4, -0.5 }, .{ 0.0, 0.0, -0.5 }, .{ 0.5, 0.4, -0.5 },
        .{ -0.5, 0.4, 0.5 },  .{ 0.0, 0.0, 0.5 },  .{ 0.5, 0.4, 0.5 },
    };
    const indices = [_]u32{ 0, 4, 1, 0, 3, 4, 1, 5, 2, 1, 4, 5 };
    _ = try world.addBodyMesh(&points, &indices, .{ 0, 0, 0 }, .{ 0, 0, 0, 1 }, 0.5, 0.0);
    const ball = try world.addBody(.sphere, .{ 0.2, 1.0, 0 }, .{ 0.12, 0, 0 }, .dynamic);
    for (0..240) |_| world.step(1.0 / 60.0);
    const ball_pose = try world.bodyPose(ball);
    // The ball rolls to the bottom of the groove: low and near centre, well
    // below the y=0.4 lip where a filled hull would hold it.
    try t.expect(ball_pose[13] < 0.25);
    try t.expect(@abs(ball_pose[12]) < 0.2);
}

test "pressure inflates a closed soft body" {
    // No gravity, so we measure pure inflation, not a fall.
    const world = try World.create(0.0);
    defer world.destroy();
    const r: f32 = 0.4;
    const verts = [_][3]f32{ .{ r, 0, 0 }, .{ -r, 0, 0 }, .{ 0, r, 0 }, .{ 0, -r, 0 }, .{ 0, 0, r }, .{ 0, 0, -r } };
    const faces = [_]u32{ 2, 4, 0, 2, 1, 4, 2, 5, 1, 2, 0, 5, 3, 0, 4, 3, 4, 1, 3, 1, 5, 3, 5, 0 };
    const inflated = try world.addSoftBody(&verts, &faces, 300.0, false, .{ 0, 0, 0 });
    const limp = try world.addSoftBody(&verts, &faces, 0.0, false, .{ 2, 0, 0 });
    for (0..180) |_| world.step(1.0 / 60.0);
    var ibuf: [6 * 3]f32 = undefined;
    var lbuf: [6 * 3]f32 = undefined;
    _ = world.clothRead(inflated, &ibuf);
    _ = world.clothRead(limp, &lbuf);
    const ir = maxRadius(&ibuf, .{ 0, 0, 0 });
    const lr = maxRadius(&lbuf, .{ 2, 0, 0 });
    try t.expect(ir > lr + 0.1); // pressure pushed the shell out past the limp one
}

fn maxRadius(buf: []const f32, center: [3]f32) f32 {
    var m: f32 = 0;
    var i: usize = 0;
    while (i + 3 <= buf.len) : (i += 3) {
        const dx = buf[i] - center[0];
        const dy = buf[i + 1] - center[1];
        const dz = buf[i + 2] - center[2];
        m = @max(m, @sqrt(dx * dx + dy * dy + dz * dz));
    }
    return m;
}

test "an unpinned soft body rests on a rigid floor" {
    const world = try World.create(-9.81);
    defer world.destroy();
    _ = try world.addBody(.box, .{ 0, -0.1, 0 }, .{ 4, 0.1, 4 }, .static); // floor top at y = 0
    const r: f32 = 0.3;
    const verts = [_][3]f32{ .{ r, 0, 0 }, .{ -r, 0, 0 }, .{ 0, r, 0 }, .{ 0, -r, 0 }, .{ 0, 0, r }, .{ 0, 0, -r } };
    const faces = [_]u32{ 2, 4, 0, 2, 1, 4, 2, 5, 1, 2, 0, 5, 3, 0, 4, 3, 4, 1, 3, 1, 5, 3, 5, 0 };
    const ball = try world.addSoftBody(&verts, &faces, 200.0, false, .{ 0, 0.8, 0 });
    for (0..240) |_| world.step(1.0 / 60.0);
    var buf: [6 * 3]f32 = undefined;
    _ = world.clothRead(ball, &buf);
    // Lowest vertex should rest at or just above the floor, not tunnel below it.
    var min_y: f32 = buf[1];
    var i: usize = 0;
    while (i + 3 <= buf.len) : (i += 3) min_y = @min(min_y, buf[i + 1]);
    try t.expect(min_y > -0.15); // did not fall through
    try t.expect(min_y < 0.3); // actually came down and rests near the floor
}

test "a planar body is confined to the z plane where a 3D body slides off in z" {
    const world = try World.create(-9.81);
    defer world.destroy();
    // An incline tilted about x, so its slope runs in z: a free body slides in
    // z, a planar body cannot leave the z = 0 plane.
    const tilt_x = [4]f32{ 0.2588, 0, 0, 0.9659 }; // 30 degrees about x
    _ = try world.addBodyMaterial(.box, .{ 0, 0, 0 }, .{ 1.0, 0.3, 1.0 }, tilt_x, 1.0, 0.0, .static, false);
    const free3d = try world.addBodyMaterial(.box, .{ -0.3, 0.5, 0 }, .{ 0.08, 0.08, 0.08 }, .{ 0, 0, 0, 1 }, 0.02, 0.0, .dynamic, false);
    const planar = try world.addBodyMaterial(.box, .{ 0.3, 0.5, 0 }, .{ 0.08, 0.08, 0.08 }, .{ 0, 0, 0, 1 }, 0.02, 0.0, .dynamic, true);
    for (0..180) |_| world.step(1.0 / 60.0);
    const p3 = try world.bodyPose(free3d);
    const pp = try world.bodyPose(planar);
    try t.expect(@abs(pp[14]) < 0.15); // planar held near the z = 0 plane
    try t.expect(@abs(p3[14]) > @abs(pp[14]) + 0.15); // the free body ran off in z, well past the planar one
}

test "a planar hull collider is confined to the z plane where a free hull slides off in z" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const tilt_x = [4]f32{ 0.2588, 0, 0, 0.9659 }; // 30 degrees about x
    _ = try world.addBodyMaterial(.box, .{ 0, 0, 0 }, .{ 1.0, 0.3, 1.0 }, tilt_x, 1.0, 0.0, .static, false);
    const cube = [_][3]f32{
        .{ -0.08, -0.08, -0.08 }, .{ 0.08, -0.08, -0.08 }, .{ 0.08, 0.08, -0.08 }, .{ -0.08, 0.08, -0.08 },
        .{ -0.08, -0.08, 0.08 },  .{ 0.08, -0.08, 0.08 },  .{ 0.08, 0.08, 0.08 },  .{ -0.08, 0.08, 0.08 },
    };
    const free3d = try world.addBodyHull(&cube, .{ -0.3, 0.5, 0 }, .{ 0, 0, 0, 1 }, 0.02, 0.0, .dynamic, false);
    const planar = try world.addBodyHull(&cube, .{ 0.3, 0.5, 0 }, .{ 0, 0, 0, 1 }, 0.02, 0.0, .dynamic, true);
    for (0..180) |_| world.step(1.0 / 60.0);
    const p3 = try world.bodyPose(free3d);
    const pp = try world.bodyPose(planar);
    try t.expect(@abs(pp[14]) < 0.15); // the planar polygon held near the z = 0 plane
    try t.expect(@abs(p3[14]) > @abs(pp[14]) + 0.15); // the free polygon ran off in z, well past the planar one
}

test "a 2D spring between two planar bodies stays in the plane while it stretches" {
    const world = try World.create(-9.81);
    defer world.destroy();
    // A planar anchor and a planar bob, joined by a soft spring: gravity pulls
    // the bob down, the spring stretches, and both stay in the z = 0 plane.
    const anchor = try world.addBodyMaterial(.sphere, .{ 0, 0.8, 0 }, .{ 0.03, 0, 0 }, .{ 0, 0, 0, 1 }, 0.5, 0.0, .kinematic, true);
    const bob = try world.addBodyMaterial(.sphere, .{ 0.2, 0.8, 0 }, .{ 0.05, 0, 0 }, .{ 0, 0, 0, 1 }, 0.5, 0.0, .dynamic, true);
    try world.constrainSpring(anchor, bob, .{ 0, 0, 0 }, .{ 0, 0, 0 }, 0.3, 2.0, 0.2);
    for (0..180) |_| world.step(1.0 / 60.0);
    const pa = try world.bodyPose(anchor);
    const pb = try world.bodyPose(bob);
    try t.expect(@abs(pb[14]) < 0.1); // the bob stays near the plane
    try t.expect(pb[13] < pa[13] - 0.1); // gravity stretched the spring, bob hangs below the anchor
}

test "two identical worlds land bit-identical poses" {
    var poses: [2][16]f32 = undefined;
    for (0..2) |run| {
        const world = try World.create(-9.81);
        defer world.destroy();
        _ = try world.addBody(.box, .{ 0, -0.5, 0 }, .{ 10, 0.5, 10 }, .static);
        const ball = try world.addBody(.sphere, .{ 0.3, 2.0, -0.1 }, .{ 0.2, 0, 0 }, .dynamic);
        for (0..90) |_| world.step(1.0 / 60.0);
        poses[run] = try world.bodyPose(ball);
    }
    try t.expectEqualSlices(f32, &poses[0], &poses[1]);
}

test "a chained pendant follows a moved kinematic anchor" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const anchor = try world.addBody(.sphere, .{ 0, 1.0, 0 }, .{ 0.02, 0, 0 }, .kinematic);
    const pendant = try world.addBody(.sphere, .{ 0, 0.9, 0 }, .{ 0.03, 0, 0 }, .dynamic);
    try world.constrainDistance(anchor, pendant, .{ 0, 0, 0 }, .{ 0, 0, 0 }, 0.0, 0.1);
    var i: usize = 0;
    while (i < 120) : (i += 1) {
        const x = 0.3 * @sin(@as(f32, @floatFromInt(i)) * 0.08);
        world.moveBody(anchor, .{ x, 1.0, 0 }, 1.0 / 60.0);
        world.step(1.0 / 60.0);
    }
    const anchor_pose = try world.bodyPose(anchor);
    const pendant_pose = try world.bodyPose(pendant);
    // The pendant hangs below the anchor within the chain length.
    try t.expect(pendant_pose[13] <= anchor_pose[13]);
    const dx = pendant_pose[12] - anchor_pose[12];
    const dy = pendant_pose[13] - anchor_pose[13];
    try t.expect(@sqrt(dx * dx + dy * dy) <= 0.16);
}

test "a pinned cloth grid drapes and reads back deformed vertices" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const cloth = try world.addCloth(6, 6, 1.0, 1.0, .{ 0, 0, 0 }, 0);
    var i: usize = 0;
    while (i < 180) : (i += 1) world.step(1.0 / 60.0);
    var verts: [36 * 3]f32 = undefined;
    const n = world.clothRead(cloth, &verts);
    try t.expectEqual(@as(u32, 36), n);
    // Top-row centre stays high, bottom-row centre has draped below.
    const top_y = verts[(30 + 3) * 3 + 1];
    const bottom_y = verts[(0 + 3) * 3 + 1];
    try t.expect(top_y - bottom_y > 0.3);
}

test "a cloth draped over another rests on it rather than through it" {
    // Two sheets, the lower one pinned and given a surface of its own, the
    // upper one dropped onto it. The solver collides cloth with shapes rather
    // than with cloth, so the layer below has to bring a shape with it.
    const lowest = struct {
        fn of(verts: []const f32, count: u32) f32 {
            var held: f32 = 1e9;
            for (0..count) |i| held = @min(held, verts[i * 3 + 1]);
            return held;
        }
    }.of;

    var rested: f32 = 0;
    var through: f32 = 0;
    for ([_]bool{ false, true }) |layered| {
        const world = try World.create(-9.81);
        defer world.destroy();
        // The sheet below hangs with its own top row pinned; the sheet above
        // is pinned higher and long enough that its free rows reach it.
        const under = try world.addCloth(8, 8, 1.2, 0.5, .{ 0, 0.2, 0 }, 0);
        if (layered) try t.expect(world.clothLayer(under, 0.09, 1) > 0);
        const over = try world.addCloth(8, 8, 0.6, 0.9, .{ 0, 0.9, 0 }, 0);
        for (0..420) |_| world.step(1.0 / 60.0);
        var verts: [64 * 3]f32 = undefined;
        const n = world.clothRead(over, &verts);
        try t.expectEqual(@as(u32, 64), n);
        if (layered) rested = lowest(&verts, n) else through = lowest(&verts, n);
    }
    // The sheet that had something to land on stops higher than the one that
    // fell through the layer below it.
    if (!(rested > through + 0.02)) std.debug.print("cloth layers: rested {d:.4} against {d:.4} unlayered\n", .{ rested, through });
    try t.expect(rested > through + 0.02);
}

test "a drape answers the walk it is carried on" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const cols: u32 = 10;
    const rows: u32 = 8;
    const cloth = try world.addCloth(cols, rows, 1.0, 1.0, .{ 0, 0.6, 0 }, 0);
    // The pinned row is the top one, which is what a garment hangs from.
    var pinned: [cols]u32 = undefined;
    for (0..cols) |i| pinned[i] = @intCast((rows - 1) * cols + i);
    for (0..120) |_| world.step(1.0 / 60.0);

    var settled: [cols * rows * 3]f32 = undefined;
    _ = world.clothRead(cloth, &settled);
    const hem_at = struct {
        fn of(verts: []const f32, columns: u32) f32 {
            var sum: f32 = 0;
            for (0..columns) |i| sum += verts[i * 3];
            return sum / @as(f32, @floatFromInt(columns));
        }
    }.of;
    const hem_before = hem_at(&settled, cols);

    // Walk the shoulders a third of a metre sideways over half a second.
    var at: [cols * 3]f32 = undefined;
    for (0..120) |frame| {
        const walked = 0.33 * @min(1.0, @as(f32, @floatFromInt(frame)) / 30.0);
        for (0..cols) |i| {
            at[i * 3 + 0] = walked + 1.0 * (@as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(cols - 1)) - 0.5);
            at[i * 3 + 1] = 1.6;
            at[i * 3 + 2] = 0;
        }
        try t.expectEqual(cols, world.clothCarry(cloth, &pinned, &at, 1.0 / 60.0));
        world.step(1.0 / 60.0);
    }
    var walked_verts: [cols * rows * 3]f32 = undefined;
    _ = world.clothRead(cloth, &walked_verts);
    const hem_after = hem_at(&walked_verts, cols);
    // The hem follows the shoulders rather than staying where it hung.
    if (!(hem_after - hem_before > 0.1)) std.debug.print("drape walk: hem {d:.4} from {d:.4}\n", .{ hem_after, hem_before });
    try t.expect(hem_after - hem_before > 0.1);
}

test "hair reads back at the density it was asked for, not the density it is simulated at" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const strands: u32 = 40;
    const verts: u32 = 16;
    const hair = try world.addHair(strands, verts, 0.5, 0);
    const identity = [16]f32{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
    for (0..30) |_| world.hairUpdate(hair, identity, 1.0 / 60.0);
    var held: [strands * verts * 3]f32 = undefined;
    const n = world.hairRead(hair, &held);
    // A solver that simulates a tenth of the strands and carries the rest
    // reads back every one of them, not the tenth.
    try t.expect(n > strands * verts / 4);
}

test "a hair clump hangs and reads back strand vertices" {
    const world = try World.create(-9.81);
    defer world.destroy();
    const hair = try world.addHair(2, 16, 0.5, 0);
    var i: usize = 0;
    const identity = [16]f32{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
    while (i < 60) : (i += 1) world.hairUpdate(hair, identity, 1.0 / 60.0);
    var verts: [128 * 3]f32 = undefined;
    const n = world.hairRead(hair, &verts);
    try t.expect(n > 0);
    // Some tip vertex hangs below the pinned root region.
    var min_y: f32 = 1e9;
    for (0..n) |v| min_y = @min(min_y, verts[v * 3 + 1]);
    try t.expect(min_y < 0.4);
}

test "strands that crowd each other push apart" {
    // The same clump shaken the same way twice, once with the strands allowed
    // to pass through one another and once pushing apart: a clump that pushes
    // keeps more of its own width instead of collapsing into a rope.
    const shaken = struct {
        fn of(self_push: f32) !f32 {
            const world = try World.create(-9.81);
            defer world.destroy();
            const hair = try world.addHair(24, 16, 0.5, self_push);
            var stamp = [16]f32{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
            for (0..180) |step| {
                const at = @as(f32, @floatFromInt(step)) / 60.0;
                stamp[12] = @sin(at * 12.0) * 0.12;
                world.hairUpdate(hair, stamp, 1.0 / 60.0);
            }
            var verts: [24 * 16 * 3]f32 = undefined;
            const n = world.hairRead(hair, &verts);
            var widest: f32 = 0;
            for (0..n) |v| {
                for (v + 1..n) |other| {
                    const dx = verts[v * 3] - verts[other * 3];
                    const dz = verts[v * 3 + 2] - verts[other * 3 + 2];
                    widest = @max(widest, dx * dx + dz * dz);
                }
            }
            return @sqrt(widest);
        }
    }.of;
    const passing = try shaken(0);
    const pushing = try shaken(0.9);
    try t.expect(pushing > passing);
}

test "hair survives a second world lifecycle and removal tombstones the id" {
    const identity = [16]f32{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
    var verts: [64 * 3]f32 = undefined;
    // First lifecycle: destroying the last world tears the type registry
    // down, so the second one proves hair re-registers in the fresh one.
    var pass: usize = 0;
    while (pass < 2) : (pass += 1) {
        const world = try World.create(-9.81);
        defer world.destroy();
        const hair = try world.addHair(1, 8, 0.4, 0);
        world.hairUpdate(hair, identity, 1.0 / 60.0);
        try t.expect(world.hairRead(hair, &verts) > 0);
        try t.expect(world.removeHair(hair));
        // A removed id is a tombstone: reads empty, a second remove is a no-op,
        // and updating it must not crash.
        try t.expectEqual(@as(u32, 0), world.hairRead(hair, &verts));
        try t.expect(!world.removeHair(hair));
        world.hairUpdate(hair, identity, 1.0 / 60.0);
        // New hair after a removal still gets a fresh, working slot.
        const again = try world.addHair(1, 8, 0.4, 0);
        try t.expect(world.hairRead(again, &verts) > 0);
    }
}
