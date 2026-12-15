//! A plan written out as a lens, so the engine draws its own edit. One sprite
//! per cut reads the host source holding that cut's media through a crop,
//! and triggers on the lens's own timer ramp each sprite's opacity and crop
//! at the cut's own time. Plain GLF a host can inspect.

const std = @import("std");
const plan_mod = @import("plan.zig");
const transition_registry = @import("transition.zig");

/// The timer the emitted triggers read. A lens timer counts from activation,
/// so a host only activates the lens and ticks it.
pub const timer_name = "reel";

/// How much of an edit this will write, which is the planner's own ceiling.
pub const max_cuts = plan_mod.max_cuts;

/// What one cut costs a manifest: a sprite, its opacity and its four crop
/// values, and the moves that drive them.
pub const per_cut_nodes: usize = 1;
pub const per_cut_parameters: usize = 5;
pub const per_cut_triggers: usize = 6;
const first_cut_triggers: usize = 4;

/// The runtime's own manifest ceilings, handed down rather than copied, so one
/// set of numbers governs what a lens may hold.
pub const Bounds = struct {
    parameters: usize,
    nodes: usize,
    triggers: usize,
};

/// How many cuts one manifest can carry inside those ceilings.
pub fn cutsPerLens(bounds: Bounds) usize {
    const by_parameters = bounds.parameters / per_cut_parameters;
    const by_nodes = bounds.nodes / per_cut_nodes;
    const by_triggers = if (bounds.triggers < first_cut_triggers)
        0
    else
        (bounds.triggers - first_cut_triggers) / per_cut_triggers + 1;
    return @min(by_parameters, @min(by_nodes, by_triggers));
}

/// Whether a lens can draw this join. A lens ramps a sprite's opacity, which
/// is a crossfade and nothing else: a wipe, a slide, a flash or a zoom drawn
/// as a fade is a different transition wearing the name. One that a lens
/// cannot draw is written as a cut, and a host that wants the real join reads
/// the cut's transition and draws it itself.
pub fn drawable(id: u32) bool {
    const name = transition_registry.nameOf(id);
    return std.mem.eql(u8, name, "cut") or std.mem.eql(u8, name, "crossfade");
}

fn seconds(us: i64) f64 {
    return @as(f64, @floatFromInt(us)) / 1_000_000.0;
}

fn millis(us: i64) i64 {
    return @max(@divTrunc(us, 1000), 0);
}

fn writeRectParams(w: *std.Io.Writer, index: usize, rect: [4]f32) !void {
    const names = [4][]const u8{ "cx", "cy", "cw", "ch" };
    const floors = [4]f32{ 0, 0, 0.05, 0.05 };
    for (names, 0..) |name, axis| {
        try w.print(",\n  {{\"name\": \"{s}{d}\", \"type\": \"float\", \"default\": {d:.4}, \"min\": {d:.2}, \"max\": 1.0}}", .{ name, index, rect[axis], floors[axis] });
    }
}

/// One parameter move at a time on the reel: a ramp when it has a length, a
/// set when it has none, because a ramp of no duration is not a ramp the
/// format accepts.
fn writeMove(w: *std.Io.Writer, at_s: f64, target_name: []const u8, index: usize, to: f32, duration_ms: i64) !void {
    if (duration_ms > 0) {
        try w.print("  {{\"when\": \"timer('{s}') >= {d:.3}\", \"action\": {{\"kind\": \"param_ramp\", \"target\": \"{s}{d}\", \"to\": {d:.4}, \"duration_ms\": {d}}}}}", .{ timer_name, at_s, target_name, index, to, duration_ms });
    } else {
        try w.print("  {{\"when\": \"timer('{s}') >= {d:.3}\", \"action\": {{\"kind\": \"param_set\", \"target\": \"{s}{d}\", \"to\": {d:.4}}}}}", .{ timer_name, at_s, target_name, index, to });
    }
}

fn writeRectRamps(w: *std.Io.Writer, wrote_any: *bool, index: usize, at_s: f64, rect: [4]f32, duration_ms: i64) !void {
    const names = [4][]const u8{ "cx", "cy", "cw", "ch" };
    for (names, 0..) |name, axis| {
        if (wrote_any.*) try w.writeAll(",\n");
        wrote_any.* = true;
        try writeMove(w, at_s, name, index, rect[axis], duration_ms);
    }
}

/// A window of the reel: where it starts and how many cuts it carries.
pub const Window = struct {
    first: usize = 0,
    count: usize = 0,
};

/// The window a lens can hold from `first`, bounded by what the manifest
/// admits rather than by the length of the reel.
pub fn windowFrom(plan: plan_mod.Plan, cuts: []const plan_mod.Cut, bounds: Bounds, first: usize) Window {
    const total: usize = @min(@min(plan.cut_count, cuts.len), max_cuts);
    if (first >= total) return .{ .first = first, .count = 0 };
    return .{ .first = first, .count = @min(total - first, cutsPerLens(bounds)) };
}

/// Writes the lens. Every cut's media is expected under a host source named
/// `<source_prefix><item index>`, defined and fed by the host before
/// activation. The caller owns the bytes.
///
/// A reel longer than one manifest admits is written a window at a time,
/// because a manifest holding every cut of a long reel is one the runtime
/// refuses to parse.
pub fn emit(gpa: std.mem.Allocator, plan: plan_mod.Plan, cuts: []const plan_mod.Cut, source_prefix: []const u8, bounds: Bounds, first: usize) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    const window = windowFrom(plan, cuts, bounds, first);
    const count: usize = window.count;

    try w.print("{{\"glf\": \"1.0\", \"id\": \"goss.autocut.reel\", \"version\": \"1.0.0\", \"display_name\": \"Reel\", \"engine_compat\": \">=0.5\", \"capabilities\": [],\n \"parameters\": [", .{});
    for (0..count) |k| {
        const cut = cuts[window.first + k];
        // The first cut opens visible; every other one opens hidden and is
        // ramped in by its trigger.
        const opacity: f32 = if (k == 0) 1.0 else 0.0;
        if (k > 0) try w.writeAll(",");
        try w.print("\n  {{\"name\": \"op{d}\", \"type\": \"float\", \"default\": {d:.1}, \"min\": 0.0, \"max\": 1.0}}", .{ k, opacity });
        try writeRectParams(w, k, cut.from_rect);
    }
    try w.writeAll("\n ],\n \"nodes\": [");
    for (0..count) |k| {
        const cut = cuts[window.first + k];
        if (k > 0) try w.writeAll(",");
        try w.print("\n  {{\"id\": \"cut{d}\", \"type\": \"sprite.2d\", \"inputs\": {{\"frame\": \"camera\"}}, \"params\": {{}}, \"sprite\": {{\"source\": \"{s}{d}\", \"x\": 0.0, \"y\": 0.0, \"w\": 1.0, \"h\": 1.0, \"opacity\": {d:.1}, \"opacity_param\": \"op{d}\", \"crop\": {{\"x\": {d:.4}, \"y\": {d:.4}, \"w\": {d:.4}, \"h\": {d:.4}, \"x_param\": \"cx{d}\", \"y_param\": \"cy{d}\", \"w_param\": \"cw{d}\", \"h_param\": \"ch{d}\"}}}}}}", .{ k, source_prefix, cut.item, @as(f32, if (k == 0) 1.0 else 0.0), k, cut.from_rect[0], cut.from_rect[1], cut.from_rect[2], cut.from_rect[3], k, k, k, k });
    }
    try w.writeAll("\n ],\n \"triggers\": [\n");
    // A timer a trigger reads exists from the moment the lens activates and
    // counts from zero, so every cut below is timed off activation itself.
    var wrote_any = false;
    const origin = plan.sound_start_us;
    for (0..count) |k| {
        const cut = cuts[window.first + k];
        const at_s = seconds(cut.start_us - origin);
        const length_ms = millis(cut.end_us - cut.start_us);
        if (k > 0) {
            // A hard cut is a ramp of no length; a crossfade is one as long as
            // the template asked for. A join a lens cannot draw is cut rather
            // than faded, so it is not drawn as a transition it is not.
            const fade_ms = if (drawable(cut.transition)) millis(cut.transition_us) else 0;
            if (wrote_any) try w.writeAll(",\n");
            wrote_any = true;
            try writeMove(w, at_s, "op", k, 1.0, fade_ms);
            try w.writeAll(",\n");
            try writeMove(w, at_s, "op", k - 1, 0.0, fade_ms);
        }
        try writeRectRamps(w, &wrote_any, k, at_s, cut.to_rect, length_ms);
    }
    try w.writeAll("\n ]}\n");
    return out.toOwnedSlice();
}

const t = std.testing;

/// The ceilings the lens runtime parses with, repeated here only because a
/// test cannot reach that module.
const test_bounds: Bounds = .{ .parameters = 256, .nodes = 128, .triggers = 256 };

test "a two-cut plan writes two source sprites, their crops and the ramps between them" {
    const gpa = t.allocator;
    const cuts = [_]plan_mod.Cut{
        .{ .item = 3, .start_us = 1_000_000, .end_us = 2_000_000, .from_rect = .{ 0, 0, 1, 1 }, .to_rect = .{ 0.1, 0.1, 0.8, 0.8 } },
        .{ .item = 1, .start_us = 2_000_000, .end_us = 3_000_000, .transition = transition_registry.byName("crossfade").?, .transition_us = 250_000, .from_rect = .{ 0.1, 0.1, 0.8, 0.8 }, .to_rect = .{ 0, 0, 1, 1 } },
    };
    const plan: plan_mod.Plan = .{ .cut_count = 2, .sound_start_us = 1_000_000, .duration_us = 2_000_000 };
    const json = try emit(gpa, plan, &cuts, "item", test_bounds, 0);
    defer gpa.free(json);
    try t.expect(std.mem.indexOf(u8, json, "\"source\": \"item3\"") != null);
    try t.expect(std.mem.indexOf(u8, json, "\"source\": \"item1\"") != null);
    try t.expect(std.mem.indexOf(u8, json, "\"opacity_param\": \"op1\"") != null);
    // No start condition: the grammar has none, and a timer a trigger reads
    // counts from activation on its own.
    try t.expect(std.mem.indexOf(u8, json, "\"when\": \"start\"") == null);
    // The second cut starts a second into the reel and fades over a quarter.
    try t.expect(std.mem.indexOf(u8, json, "timer('reel') >= 1.000\", \"action\": {\"kind\": \"param_ramp\", \"target\": \"op1\", \"to\": 1.0000, \"duration_ms\": 250}") != null);
    try t.expect(std.mem.indexOf(u8, json, "\"target\": \"op0\", \"to\": 0.0000, \"duration_ms\": 250}") != null);
    // A hard cut sets rather than ramps, since a ramp of no length is refused.
    const hard = [_]plan_mod.Cut{
        .{ .item = 0, .start_us = 0, .end_us = 500_000 },
        .{ .item = 1, .start_us = 500_000, .end_us = 1_000_000 },
    };
    const hard_json = try emit(gpa, .{ .cut_count = 2, .sound_start_us = 0 }, &hard, "item", test_bounds, 0);
    defer gpa.free(hard_json);
    try t.expect(std.mem.indexOf(u8, hard_json, "\"kind\": \"param_set\", \"target\": \"op1\", \"to\": 1.0000}") != null);
    try t.expect(std.mem.indexOf(u8, hard_json, "\"duration_ms\": 0") == null);
    // The first cut's crop ramps from its opening rect to its closing one.
    try t.expect(std.mem.indexOf(u8, json, "\"name\": \"cw0\", \"type\": \"float\", \"default\": 1.0000") != null);
    try t.expect(std.mem.indexOf(u8, json, "\"target\": \"cw0\", \"to\": 0.8000, \"duration_ms\": 1000}") != null);
    // What comes out is json a parser can read.
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, json, .{});
    defer parsed.deinit();
    try t.expect(parsed.value == .object);
}

test "an empty plan is an empty but valid lens" {
    const gpa = t.allocator;
    const json = try emit(gpa, .{}, &.{}, "item", test_bounds, 0);
    defer gpa.free(json);
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, json, .{});
    defer parsed.deinit();
    try t.expectEqual(@as(usize, 0), parsed.value.object.get("nodes").?.array.items.len);
}

test "a reel longer than one manifest is written a window at a time" {
    const gpa = t.allocator;
    var cuts: [64]plan_mod.Cut = undefined;
    for (&cuts, 0..) |*cut, k| {
        const at: i64 = @intCast(k * 500_000);
        cut.* = .{ .item = @intCast(k), .start_us = at, .end_us = at + 500_000 };
    }
    const plan: plan_mod.Plan = .{ .cut_count = cuts.len, .duration_us = 32_000_000 };

    // Five parameters and six triggers a cut put sixty-four cuts past what the
    // runtime parses, so the window is what one manifest can carry.
    const per_lens = cutsPerLens(test_bounds);
    try t.expect(per_lens < cuts.len);
    try t.expectEqual(per_lens, windowFrom(plan, &cuts, test_bounds, 0).count);

    const first = try emit(gpa, plan, &cuts, "item", test_bounds, 0);
    defer gpa.free(first);
    var head = try std.json.parseFromSlice(std.json.Value, gpa, first, .{});
    defer head.deinit();
    try t.expectEqual(per_lens, head.value.object.get("nodes").?.array.items.len);
    try t.expect(head.value.object.get("parameters").?.array.items.len <= test_bounds.parameters);
    try t.expect(head.value.object.get("triggers").?.array.items.len <= test_bounds.triggers);

    // The next window carries the rest and starts on the cut after the first.
    const rest = windowFrom(plan, &cuts, test_bounds, per_lens);
    try t.expectEqual(cuts.len - per_lens, rest.count);
    const tail = try emit(gpa, plan, &cuts, "item", test_bounds, per_lens);
    defer gpa.free(tail);
    var tail_parsed = try std.json.parseFromSlice(std.json.Value, gpa, tail, .{});
    defer tail_parsed.deinit();
    try t.expectEqual(rest.count, tail_parsed.value.object.get("nodes").?.array.items.len);
    const expected = try std.fmt.allocPrint(gpa, "\"source\": \"item{d}\"", .{per_lens});
    defer gpa.free(expected);
    try t.expect(std.mem.indexOf(u8, tail, expected) != null);
}

test "a join a lens cannot draw is cut rather than drawn as a fade" {
    const gpa = t.allocator;
    const cuts = [_]plan_mod.Cut{
        .{ .item = 0, .start_us = 0, .end_us = 1_000_000 },
        .{ .item = 1, .start_us = 1_000_000, .end_us = 2_000_000, .transition = transition_registry.byName("wipe").?, .transition_us = 400_000 },
    };
    const json = try emit(gpa, .{ .cut_count = 2 }, &cuts, "item", test_bounds, 0);
    defer gpa.free(json);
    try t.expect(std.mem.indexOf(u8, json, "\"duration_ms\": 400") == null);
    try t.expect(std.mem.indexOf(u8, json, "\"kind\": \"param_set\", \"target\": \"op1\", \"to\": 1.0000}") != null);

    try t.expect(drawable(transition_registry.byName("crossfade").?));
    try t.expect(!drawable(transition_registry.byName("flash").?));
}
