//! The applicable OpenXR lifecycle, held as the contract orders it: the
//! extensions a runtime grants, the session states and the calls each
//! allows, the frame calls in their order, a swapchain's images acquired,
//! waited on and released in turn, and actions bound by interaction
//! profile. A simulated runtime drives it end to end, so the engine's side
//! is proven before any headset is.
const std = @import("std");

/// The refusals the contract names for a call made at the wrong time.
pub const Error = error{
    OutOfMemory,
    ExtensionNotPresent,
    SessionNotReady,
    SessionNotStopping,
    SessionRunning,
    SessionNotRunning,
    CallOrderInvalid,
    SwapchainImageInFlight,
    ActionSetsAlreadyAttached,
    ActionSetNotAttached,
    PathUnsupported,
};

/// The published session states, in the published order.
pub const State = enum(u32) {
    unknown = 0,
    idle = 1,
    ready = 2,
    synchronized = 3,
    visible = 4,
    focused = 5,
    stopping = 6,
    loss_pending = 7,
    exiting = 8,

    pub fn draws(self: State) bool {
        return self == .visible or self == .focused;
    }
};

/// Extensions the runtime offers against the ones an application asks for:
/// every requested name must be offered, or the instance is refused with
/// the names that are missing.
pub fn negotiate(offered: []const []const u8, requested: []const []const u8, missing: *std.ArrayList([]const u8), arena: std.mem.Allocator) Error![]const []const u8 {
    for (requested) |want| {
        var found = false;
        for (offered) |have| if (std.mem.eql(u8, have, want)) {
            found = true;
            break;
        };
        if (!found) try missing.append(arena, want);
    }
    if (missing.items.len > 0) return error.ExtensionNotPresent;
    return requested;
}

/// A swapchain's images as a ring: an image is acquired, waited on, drawn
/// into and released, in that order, and no more than the ring holds are
/// out at once.
pub const Swapchain = struct {
    count: u32,
    next: u32 = 0,
    acquired: u32 = 0,
    waited: ?u32 = null,
    in_flight: std.ArrayList(u32) = .empty,

    pub fn acquire(self: *Swapchain, arena: std.mem.Allocator) Error!u32 {
        if (self.in_flight.items.len >= self.count) return error.SwapchainImageInFlight;
        const index = self.next;
        self.next = (self.next + 1) % self.count;
        try self.in_flight.append(arena, index);
        self.acquired += 1;
        return index;
    }

    /// Waits on the oldest acquired image, which is the one the contract hands
    /// to the next wait; waiting twice without a release is out of order.
    pub fn wait(self: *Swapchain) Error!u32 {
        if (self.in_flight.items.len == 0 or self.waited != null) return error.CallOrderInvalid;
        self.waited = self.in_flight.items[0];
        return self.waited.?;
    }

    pub fn release(self: *Swapchain) Error!void {
        if (self.waited == null) return error.CallOrderInvalid;
        _ = self.in_flight.orderedRemove(0);
        self.waited = null;
    }
};

/// An action: a named input of one kind in one set.
pub const ActionKind = enum { boolean, real, pose, vibration };

pub const Action = struct {
    set: []const u8,
    name: []const u8,
    kind: ActionKind,
    /// The state the last sync read for it.
    on: bool = false,
    value: f32 = 0,
    active: bool = false,
};

/// One suggested binding: an action to an input path under a profile.
pub const Binding = struct { action: []const u8, path: []const u8 };

/// The sets, their actions, the bindings suggested per interaction profile,
/// and which sets are attached, after which suggestions are refused.
pub const Actions = struct {
    arena: std.mem.Allocator,
    actions: std.ArrayList(Action) = .empty,
    suggestions: std.StringArrayHashMapUnmanaged(std.ArrayList(Binding)) = .empty,
    attached: std.ArrayList([]const u8) = .empty,
    /// The profile the runtime reports for the user's hands, once synced.
    current_profile: []const u8 = "",

    pub fn init(arena: std.mem.Allocator) Actions {
        return .{ .arena = arena };
    }

    pub fn create(self: *Actions, set: []const u8, name: []const u8, kind: ActionKind) Error!void {
        if (self.isAttached(set)) return error.ActionSetsAlreadyAttached;
        try self.actions.append(self.arena, .{ .set = set, .name = name, .kind = kind });
    }

    /// Bindings suggested for one interaction profile. Every path has to be a
    /// user path the profile can carry, and every action has to exist; a set
    /// already attached takes no more suggestions.
    pub fn suggest(self: *Actions, profile: []const u8, bindings: []const Binding) Error!void {
        if (!std.mem.startsWith(u8, profile, "/interaction_profiles/")) return error.PathUnsupported;
        for (bindings) |one| {
            if (!std.mem.startsWith(u8, one.path, "/user/")) return error.PathUnsupported;
            const action = self.find(one.action) orelse return error.PathUnsupported;
            if (self.isAttached(action.set)) return error.ActionSetsAlreadyAttached;
        }
        const slot = try self.suggestions.getOrPut(self.arena, profile);
        if (!slot.found_existing) slot.value_ptr.* = .empty;
        for (bindings) |one| try slot.value_ptr.append(self.arena, one);
    }

    /// Attaches the sets to the session, once: a second attach is refused,
    /// as is any later suggestion.
    pub fn attach(self: *Actions, sets: []const []const u8) Error!void {
        if (self.attached.items.len > 0) return error.ActionSetsAlreadyAttached;
        for (sets) |one| try self.attached.append(self.arena, one);
    }

    /// Reads the inputs the runtime reports under the profile it is using;
    /// an action whose set is not attached is refused, and one with no
    /// binding under this profile reads inactive.
    pub fn sync(self: *Actions, profile: []const u8, inputs: []const Input) Error!void {
        if (self.attached.items.len == 0) return error.ActionSetNotAttached;
        self.current_profile = profile;
        const bound = self.suggestions.get(profile);
        for (self.actions.items) |*action| {
            action.active = false;
            action.on = false;
            action.value = 0;
            if (!self.isAttached(action.set)) continue;
            const list = bound orelse continue;
            for (list.items) |binding| {
                if (!std.mem.eql(u8, binding.action, action.name)) continue;
                for (inputs) |input| if (std.mem.eql(u8, input.path, binding.path)) {
                    action.active = true;
                    action.on = input.value >= 0.5;
                    action.value = input.value;
                };
            }
        }
    }

    pub fn find(self: *const Actions, name: []const u8) ?*Action {
        for (self.actions.items) |*one| if (std.mem.eql(u8, one.name, name)) return one;
        return null;
    }

    fn isAttached(self: *const Actions, set: []const u8) bool {
        for (self.attached.items) |one| if (std.mem.eql(u8, one, set)) return true;
        return false;
    }
};

/// One input the runtime reports: its path and its value, a click being one.
pub const Input = struct { path: []const u8, value: f32 };

/// Where a session is in its frame: between frames, after a wait, after a
/// begin. The three frame calls come in that order, every frame.
const FramePhase = enum { idle, waited, begun };

/// The session lifecycle: the states the runtime moves it through and the
/// calls the application may make in each.
pub const Lifecycle = struct {
    state: State = .idle,
    running: bool = false,
    exit_requested: bool = false,
    phase: FramePhase = .idle,
    frames_ended: u64 = 0,
    frames_discarded: u64 = 0,
    /// Every state in the order the session passed through it.
    trail: std.ArrayList(State) = .empty,

    /// The runtime moves the session; only the transitions the contract
    /// publishes are taken, and the trail records each one.
    pub fn runtimeMoves(self: *Lifecycle, arena: std.mem.Allocator, to: State) Error!void {
        const ok = switch (self.state) {
            .idle => to == .ready or to == .exiting or to == .loss_pending,
            .ready => to == .synchronized or to == .idle or to == .loss_pending,
            .synchronized => to == .visible or to == .stopping or to == .loss_pending,
            .visible => to == .focused or to == .synchronized or to == .loss_pending,
            .focused => to == .visible or to == .loss_pending,
            .stopping => to == .idle or to == .loss_pending,
            .loss_pending => to == .exiting,
            .exiting, .unknown => false,
        };
        if (!ok) return error.CallOrderInvalid;
        // A session only leaves ready for synchronized once the application
        // began it, and only reaches idle from stopping once it ended it.
        if (self.state == .ready and to == .synchronized and !self.running) return error.SessionNotRunning;
        if (self.state == .stopping and to == .idle and self.running) return error.SessionRunning;
        self.state = to;
        try self.trail.append(arena, to);
    }

    pub fn begin(self: *Lifecycle) Error!void {
        if (self.running) return error.SessionRunning;
        if (self.state != .ready) return error.SessionNotReady;
        self.running = true;
    }

    pub fn end(self: *Lifecycle) Error!void {
        if (!self.running) return error.SessionNotRunning;
        if (self.state != .stopping) return error.SessionNotStopping;
        self.running = false;
        self.phase = .idle;
    }

    /// Asks the runtime to wind the session down; the runtime answers by
    /// moving it to stopping when it is ready to.
    pub fn requestExit(self: *Lifecycle) Error!void {
        if (!self.running) return error.SessionNotRunning;
        self.exit_requested = true;
    }

    pub fn waitFrame(self: *Lifecycle) Error!void {
        if (!self.running) return error.SessionNotRunning;
        if (self.phase == .waited) return error.CallOrderInvalid;
        self.phase = .waited;
    }

    pub fn beginFrame(self: *Lifecycle) Error!void {
        if (!self.running) return error.SessionNotRunning;
        if (self.phase != .waited and self.phase != .begun) return error.CallOrderInvalid;
        // A second begin without an end discards the frame in flight, which
        // the contract allows and counts.
        if (self.phase == .begun) self.frames_discarded += 1;
        self.phase = .begun;
    }

    /// Ends the frame; a frame is only drawn while the session is visible,
    /// and submitting nothing while it is not is the contract's own road.
    pub fn endFrame(self: *Lifecycle, drew: bool) Error!void {
        if (!self.running) return error.SessionNotRunning;
        if (self.phase != .begun) return error.CallOrderInvalid;
        if (drew and !self.state.draws()) return error.CallOrderInvalid;
        self.phase = .idle;
        self.frames_ended += 1;
    }
};

const t = std.testing;

test "a simulated runtime walks the whole lifecycle, and every call out of its turn is refused" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // Extensions: what the application needs must be offered.
    var missing: std.ArrayList([]const u8) = .empty;
    const offered = [_][]const u8{ "XR_KHR_composition_layer_depth", "XR_EXT_hand_tracking" };
    _ = try negotiate(&offered, &.{"XR_EXT_hand_tracking"}, &missing, arena);
    try t.expectError(error.ExtensionNotPresent, negotiate(&offered, &.{ "XR_EXT_hand_tracking", "XR_FB_passthrough" }, &missing, arena));
    try t.expectEqualStrings("XR_FB_passthrough", missing.items[0]);

    var life: Lifecycle = .{};
    // Before the runtime says ready, a begin is refused; a frame too.
    try t.expectError(error.SessionNotReady, life.begin());
    try t.expectError(error.SessionNotRunning, life.waitFrame());
    try life.runtimeMoves(arena, .ready);
    // The runtime cannot synchronise a session nobody began.
    try t.expectError(error.SessionNotRunning, life.runtimeMoves(arena, .synchronized));
    try life.begin();
    try t.expectError(error.SessionRunning, life.begin());
    try life.runtimeMoves(arena, .synchronized);
    // Synchronised but not visible: frames run and nothing is drawn.
    try life.waitFrame();
    try life.beginFrame();
    try t.expectError(error.CallOrderInvalid, life.endFrame(true));
    try life.endFrame(false);
    try life.runtimeMoves(arena, .visible);
    try life.runtimeMoves(arena, .focused);
    // The frame calls in order; a begin before a wait is out of order; a second
    // begin discards the frame in flight.
    try t.expectError(error.CallOrderInvalid, life.beginFrame());
    try life.waitFrame();
    try t.expectError(error.CallOrderInvalid, life.waitFrame());
    try life.beginFrame();
    try life.beginFrame();
    try t.expectEqual(@as(u64, 1), life.frames_discarded);
    try life.endFrame(true);
    // Winding down: the application asks, the runtime steps the session down,
    // and only in stopping may it be ended; the runtime cannot idle it first.
    try t.expectError(error.SessionNotStopping, life.end());
    try life.requestExit();
    try life.runtimeMoves(arena, .visible);
    try life.runtimeMoves(arena, .synchronized);
    try life.runtimeMoves(arena, .stopping);
    try t.expectError(error.SessionRunning, life.runtimeMoves(arena, .idle));
    try life.end();
    try life.runtimeMoves(arena, .idle);
    try life.runtimeMoves(arena, .exiting);
    try t.expectError(error.CallOrderInvalid, life.runtimeMoves(arena, .ready));
    const walked = [_]State{ .ready, .synchronized, .visible, .focused, .visible, .synchronized, .stopping, .idle, .exiting };
    try t.expectEqualSlices(State, &walked, life.trail.items);
    try t.expectEqual(@as(u64, 2), life.frames_ended);
}

test "a swapchain's images go round in order and no more are out than it holds" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var chain: Swapchain = .{ .count = 3 };
    try t.expectError(error.CallOrderInvalid, chain.wait());
    try t.expectEqual(@as(u32, 0), try chain.acquire(arena));
    try t.expectEqual(@as(u32, 0), try chain.wait());
    try t.expectError(error.CallOrderInvalid, chain.wait());
    try chain.release();
    try t.expectError(error.CallOrderInvalid, chain.release());
    try t.expectEqual(@as(u32, 1), try chain.acquire(arena));
    try t.expectEqual(@as(u32, 2), try chain.acquire(arena));
    try t.expectEqual(@as(u32, 0), try chain.acquire(arena));
    try t.expectError(error.SwapchainImageInFlight, chain.acquire(arena));
    try t.expectEqual(@as(u32, 1), try chain.wait());
    try chain.release();
    try t.expectEqual(@as(u32, 1), try chain.acquire(arena));
}

test "actions bind by interaction profile, attach once, and read what the runtime reports" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var actions = Actions.init(arena);
    try actions.create("gameplay", "select", .boolean);
    try actions.create("gameplay", "squeeze", .real);
    try actions.create("gameplay", "aim", .pose);
    const simple = "/interaction_profiles/khr/simple_controller";
    const touch = "/interaction_profiles/oculus/touch_controller";
    try actions.suggest(simple, &.{
        .{ .action = "select", .path = "/user/hand/left/input/select/click" },
        .{ .action = "aim", .path = "/user/hand/left/input/aim/pose" },
    });
    try actions.suggest(touch, &.{
        .{ .action = "select", .path = "/user/hand/left/input/trigger/value" },
        .{ .action = "squeeze", .path = "/user/hand/left/input/squeeze/value" },
    });
    // A path outside the user tree, an unknown action and a profile outside
    // the profile tree are refused.
    try t.expectError(error.PathUnsupported, actions.suggest(simple, &.{.{ .action = "select", .path = "/input/select/click" }}));
    try t.expectError(error.PathUnsupported, actions.suggest(simple, &.{.{ .action = "jump", .path = "/user/hand/left/input/select/click" }}));
    try t.expectError(error.PathUnsupported, actions.suggest("/hands", &.{}));
    // Nothing reads before the sets are attached; once attached, nothing more is suggested.
    try t.expectError(error.ActionSetNotAttached, actions.sync(simple, &.{}));
    try actions.attach(&.{"gameplay"});
    try t.expectError(error.ActionSetsAlreadyAttached, actions.attach(&.{"gameplay"}));
    try t.expectError(error.ActionSetsAlreadyAttached, actions.suggest(simple, &.{.{ .action = "select", .path = "/user/hand/right/input/select/click" }}));
    // The runtime reports the simple controller: select is on, squeeze has no binding there.
    try actions.sync(simple, &.{.{ .path = "/user/hand/left/input/select/click", .value = 1 }});
    try t.expect(actions.find("select").?.on);
    try t.expect(!actions.find("squeeze").?.active);
    // The runtime switches to the touch controller: the trigger drives select, the grip squeeze.
    try actions.sync(touch, &.{ .{ .path = "/user/hand/left/input/trigger/value", .value = 0.3 }, .{ .path = "/user/hand/left/input/squeeze/value", .value = 0.9 } });
    try t.expect(!actions.find("select").?.on);
    try t.expectApproxEqAbs(@as(f32, 0.9), actions.find("squeeze").?.value, 1e-6);
    try t.expectEqualStrings(touch, actions.current_profile);
}
