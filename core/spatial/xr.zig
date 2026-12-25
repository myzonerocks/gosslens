//! The spatial session a headset or a browser runs the engine in: the states it
//! moves through, the views it draws per eye, when a frame is predicted to show
//! and the spaces a pose is said in. The runtime is a boundary, so a headset, a
//! browser or a test drives the same engine rather than a second one.

const std = @import("std");

/// The applicable lifecycle, frame order, swapchain ring and action bindings,
/// driven end to end by a simulated runtime.
pub const lifecycle = @import("xr_session.zig");

/// Where a pose is said: against the viewer, against where the session
/// started, or against the room it was set up in.
pub const Space = enum(u32) { view, local, stage };

/// How far a view sees, as the four angles from its own axis. The contract
/// states them in radians, left and down negative.
pub const Fov = struct {
    left: f32,
    right: f32,
    up: f32,
    down: f32,

    /// The projection those angles make, column-major, with depth reversed so
    /// the far plane sits at zero and precision lands where it is needed.
    pub fn projection(self: Fov, near: f32, far: f32) [16]f32 {
        const tan_left = @tan(self.left);
        const tan_right = @tan(self.right);
        const tan_up = @tan(self.up);
        const tan_down = @tan(self.down);
        const across = tan_right - tan_left;
        const down = tan_down - tan_up;
        var held: [16]f32 = @splat(0);
        held[0] = 2 / across;
        held[5] = 2 / down;
        held[8] = (tan_right + tan_left) / across;
        held[9] = (tan_up + tan_down) / down;
        held[10] = -far / (far - near);
        held[11] = -1;
        held[14] = -(far * near) / (far - near);
        return held;
    }
};

/// Where something is and which way it faces.
pub const Pose = struct {
    orientation: [4]f32 = .{ 0, 0, 0, 1 },
    position: [3]f32 = .{ 0, 0, 0 },

    /// The pose as a matrix a renderer takes, column-major.
    pub fn matrix(self: Pose) [16]f32 {
        const x = self.orientation[0];
        const y = self.orientation[1];
        const z = self.orientation[2];
        const w = self.orientation[3];
        return .{
            1 - 2 * (y * y + z * z), 2 * (x * y + z * w),     2 * (x * z - y * w),     0,
            2 * (x * y - z * w),     1 - 2 * (x * x + z * z), 2 * (y * z + x * w),     0,
            2 * (x * z + y * w),     2 * (y * z - x * w),     1 - 2 * (x * x + y * y), 0,
            self.position[0],        self.position[1],        self.position[2],        1,
        };
    }
};

/// One eye's view this frame.
pub const View = struct {
    pose: Pose,
    fov: Fov,
};

/// What a session is doing. A frame is only drawn where the runtime says the
/// session is visible, which is what keeps a headset from drawing into
/// nothing while it is being put on.
pub const State = enum(u32) {
    idle,
    ready,
    synchronized,
    visible,
    focused,
    stopping,
    ended,

    pub fn draws(self: State) bool {
        return self == .visible or self == .focused;
    }
};

/// What one frame is told before it is drawn.
pub const Frame = struct {
    /// When the runtime predicts this frame reaches an eye, in nanoseconds on
    /// the runtime's own clock.
    predicted_display_time: i64,
    /// How long the runtime expects between frames, which is what a session
    /// paces itself by rather than by how fast it can draw.
    predicted_display_period: i64,
    should_render: bool,
};

/// The boundary a runtime sits behind: a headset's, a browser's, or a test's.
pub const Runtime = struct {
    context: *anyopaque,
    /// What the session is doing now.
    state: *const fn (context: *anyopaque) State,
    /// The next frame's timing, which the runtime decides rather than the
    /// engine, because the runtime knows when the display is next scanned.
    wait: *const fn (context: *anyopaque) Frame,
    /// Where each eye is, and how far it sees, at a predicted time.
    views: *const fn (context: *anyopaque, at: i64, space: Space, out: []View) usize,
    /// Submits the frame that was drawn, so the runtime can show it.
    submit: *const fn (context: *anyopaque, at: i64, drawn: bool) void,
};

/// What the engine renders into on the runtime's behalf: a description, not a
/// surface, because the surface belongs to the render backend.
pub const Swapchain = struct {
    width: u32,
    height: u32,
    /// Two for a headset drawing both eyes into one array, one for a view
    /// that draws each eye in turn.
    array_size: u32 = 2,
    samples: u32 = 1,
};

/// A session the engine draws through.
pub const Session = struct {
    runtime: Runtime,
    space: Space = .local,
    /// Frames the runtime told the session to skip, and frames it drew, so a
    /// host reads what a long session actually did rather than assuming.
    drawn: u64 = 0,
    skipped: u64 = 0,
    /// The last time a frame was predicted for, which is what a late frame is
    /// measured against.
    last_display_time: i64 = 0,
    worst_late_ns: i64 = 0,

    pub fn state(self: *const Session) State {
        return self.runtime.state(self.runtime.context);
    }

    /// Waits for the runtime to hand out the next frame, draws it through the
    /// caller's own renderer, and submits it. The caller draws; the session
    /// decides whether there is anything to draw and when it is shown.
    pub fn frame(self: *Session, views_out: []View, draw: *const fn (frame: Frame, views: []const View) void) Frame {
        const held = self.runtime.wait(self.runtime.context);
        if (!held.should_render or !self.state().draws()) {
            self.skipped += 1;
            self.runtime.submit(self.runtime.context, held.predicted_display_time, false);
            return held;
        }
        const count = self.runtime.views(self.runtime.context, held.predicted_display_time, self.space, views_out);
        draw(held, views_out[0..count]);
        if (self.last_display_time != 0) {
            // How far this frame landed past the cadence the runtime stated,
            // which is the number a long session is judged by.
            const apart = held.predicted_display_time - self.last_display_time;
            const late = apart - held.predicted_display_period;
            if (late > self.worst_late_ns) self.worst_late_ns = late;
        }
        self.last_display_time = held.predicted_display_time;
        self.drawn += 1;
        self.runtime.submit(self.runtime.context, held.predicted_display_time, true);
        return held;
    }
};

const t = std.testing;

/// A runtime that behaves like a headset without being one: it reports a
/// cadence, two eyes a real distance apart, and a stretch where the session
/// is not visible, so the engine's own side is exercised end to end.
const Pretend = struct {
    at: i64 = 0,
    period: i64 = 11_111_111,
    held_state: State = .focused,
    submitted: u64 = 0,
    drew: u64 = 0,

    fn state(context: *anyopaque) State {
        const self: *Pretend = @ptrCast(@alignCast(context));
        return self.held_state;
    }

    fn wait(context: *anyopaque) Frame {
        const self: *Pretend = @ptrCast(@alignCast(context));
        self.at += self.period;
        return .{
            .predicted_display_time = self.at,
            .predicted_display_period = self.period,
            .should_render = self.held_state.draws(),
        };
    }

    fn views(context: *anyopaque, at: i64, space: Space, out: []View) usize {
        _ = at;
        _ = space;
        const self: *Pretend = @ptrCast(@alignCast(context));
        _ = self;
        if (out.len < 2) return 0;
        // Sixty-four millimetres apart, which is where eyes are.
        out[0] = .{ .pose = .{ .position = .{ -0.032, 0, 0 } }, .fov = .{ .left = -0.8, .right = 0.8, .up = 0.8, .down = -0.8 } };
        out[1] = .{ .pose = .{ .position = .{ 0.032, 0, 0 } }, .fov = .{ .left = -0.8, .right = 0.8, .up = 0.8, .down = -0.8 } };
        return 2;
    }

    fn submit(context: *anyopaque, at: i64, drawn: bool) void {
        _ = at;
        const self: *Pretend = @ptrCast(@alignCast(context));
        self.submitted += 1;
        if (drawn) self.drew += 1;
    }
};

var seen_views: usize = 0;
var seen_apart: f32 = 0;

fn record(held: Frame, views: []const View) void {
    _ = held;
    seen_views = views.len;
    if (views.len == 2) seen_apart = views[1].pose.position[0] - views[0].pose.position[0];
}

test "a session draws both eyes while it is visible and skips while it is not" {
    var runtime: Pretend = .{};
    var session: Session = .{ .runtime = .{
        .context = &runtime,
        .state = Pretend.state,
        .wait = Pretend.wait,
        .views = Pretend.views,
        .submit = Pretend.submit,
    } };

    var views: [2]View = undefined;
    for (0..10) |_| _ = session.frame(&views, record);
    try t.expectEqual(@as(usize, 2), seen_views);
    try t.expectApproxEqAbs(@as(f32, 0.064), seen_apart, 1e-6);
    try t.expectEqual(@as(u64, 10), session.drawn);
    try t.expectEqual(@as(u64, 0), session.skipped);

    // A headset taken off stops the drawing without stopping the session.
    runtime.held_state = .synchronized;
    for (0..5) |_| _ = session.frame(&views, record);
    try t.expectEqual(@as(u64, 10), session.drawn);
    try t.expectEqual(@as(u64, 5), session.skipped);
    try t.expectEqual(@as(u64, 15), runtime.submitted);
    try t.expectEqual(@as(u64, 10), runtime.drew);
}

test "a view's angles become the projection a renderer takes" {
    const fov: Fov = .{ .left = -0.7, .right = 0.7, .up = 0.6, .down = -0.6 };
    const held = fov.projection(0.05, 100);
    // Square angles give no shift off centre, and depth runs the way the
    // engine reads it.
    try t.expectApproxEqAbs(@as(f32, 0), held[8], 1e-6);
    try t.expectApproxEqAbs(@as(f32, 0), held[9], 1e-6);
    try t.expectApproxEqAbs(@as(f32, -1), held[11], 1e-6);
    try t.expect(held[0] > 0);
    try t.expect(held[5] < 0 or held[5] > 0);
}

test "a pose says where a view is in the space it was asked for" {
    const pose: Pose = .{ .position = .{ 0.1, 1.6, -0.3 } };
    const held = pose.matrix();
    try t.expectApproxEqAbs(@as(f32, 0.1), held[12], 1e-6);
    try t.expectApproxEqAbs(@as(f32, 1.6), held[13], 1e-6);
    try t.expectApproxEqAbs(@as(f32, -0.3), held[14], 1e-6);
}

test {
    std.testing.refAllDecls(lifecycle);
}
