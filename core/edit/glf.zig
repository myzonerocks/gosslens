//! A plan written out as a lens, so the engine draws its own edit. One sprite
//! per cut reads the host source holding that cut's media through a crop,
//! and triggers on the lens's own timer ramp each sprite's opacity and crop
//! at the cut's own time. Plain GLF a host can inspect.

const std = @import("std");
const plan_mod = @import("plan.zig");
const template = @import("template.zig");

/// The timer the emitted triggers read. A lens timer counts from activation,
/// so a host only activates the lens and ticks it.
pub const timer_name = "reel";

/// How much of an edit this will write, which is the planner's own ceiling.
pub const max_cuts = plan_mod.max_cuts;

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

fn writeRectRamps(w: *std.Io.Writer, first: *bool, index: usize, at_s: f64, rect: [4]f32, duration_ms: i64) !void {
    const names = [4][]const u8{ "cx", "cy", "cw", "ch" };
    for (names, 0..) |name, axis| {
        if (!first.*) try w.writeAll(",\n");
        first.* = false;
        try writeMove(w, at_s, name, index, rect[axis], duration_ms);
    }
}

/// Writes the lens. Every cut's media is expected under a host source named
/// `<source_prefix><item index>`, defined and fed by the host before
/// activation. The caller owns the bytes.
pub fn emit(gpa: std.mem.Allocator, plan: plan_mod.Plan, cuts: []const plan_mod.Cut, source_prefix: []const u8) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    const count: usize = @min(@min(plan.cut_count, cuts.len), max_cuts);

    try w.print("{{\"glf\": \"1.0\", \"id\": \"goss.autocut.reel\", \"version\": \"1.0.0\", \"display_name\": \"Reel\", \"engine_compat\": \">=0.5\", \"capabilities\": [],\n \"parameters\": [", .{});
    for (0..count) |k| {
        const cut = cuts[k];
        // The first cut opens visible; every other one opens hidden and is
        // ramped in by its trigger.
        const opacity: f32 = if (k == 0) 1.0 else 0.0;
        if (k > 0) try w.writeAll(",");
        try w.print("\n  {{\"name\": \"op{d}\", \"type\": \"float\", \"default\": {d:.1}, \"min\": 0.0, \"max\": 1.0}}", .{ k, opacity });
        try writeRectParams(w, k, cut.from_rect);
    }
    try w.writeAll("\n ],\n \"nodes\": [");
    for (0..count) |k| {
        const cut = cuts[k];
        if (k > 0) try w.writeAll(",");
        try w.print("\n  {{\"id\": \"cut{d}\", \"type\": \"sprite.2d\", \"inputs\": {{\"frame\": \"camera\"}}, \"params\": {{}}, \"sprite\": {{\"source\": \"{s}{d}\", \"x\": 0.0, \"y\": 0.0, \"w\": 1.0, \"h\": 1.0, \"opacity\": {d:.1}, \"opacity_param\": \"op{d}\", \"crop\": {{\"x\": {d:.4}, \"y\": {d:.4}, \"w\": {d:.4}, \"h\": {d:.4}, \"x_param\": \"cx{d}\", \"y_param\": \"cy{d}\", \"w_param\": \"cw{d}\", \"h_param\": \"ch{d}\"}}}}}}", .{ k, source_prefix, cut.item, @as(f32, if (k == 0) 1.0 else 0.0), k, cut.from_rect[0], cut.from_rect[1], cut.from_rect[2], cut.from_rect[3], k, k, k, k });
    }
    try w.writeAll("\n ],\n \"triggers\": [\n");
    // A timer a trigger reads exists from the moment the lens activates and
    // counts from zero, so every cut below is timed off activation itself.
    var first = true;
    const origin = plan.sound_start_us;
    for (0..count) |k| {
        const cut = cuts[k];
        const at_s = seconds(cut.start_us - origin);
        const length_ms = millis(cut.end_us - cut.start_us);
        if (k > 0) {
            // A hard cut is a ramp of no length; a transition is one as long as
            // the template asked for.
            const fade_ms = millis(cut.transition_us);
            if (!first) try w.writeAll(",\n");
            first = false;
            try writeMove(w, at_s, "op", k, 1.0, fade_ms);
            try w.writeAll(",\n");
            try writeMove(w, at_s, "op", k - 1, 0.0, fade_ms);
        }
        try writeRectRamps(w, &first, k, at_s, cut.to_rect, length_ms);
    }
    try w.writeAll("\n ]}\n");
    return out.toOwnedSlice();
}

const t = std.testing;

test "a two-cut plan writes two source sprites, their crops and the ramps between them" {
    const gpa = t.allocator;
    const cuts = [_]plan_mod.Cut{
        .{ .item = 3, .start_us = 1_000_000, .end_us = 2_000_000, .from_rect = .{ 0, 0, 1, 1 }, .to_rect = .{ 0.1, 0.1, 0.8, 0.8 } },
        .{ .item = 1, .start_us = 2_000_000, .end_us = 3_000_000, .transition = @backingInt(template.Transition.crossfade), .transition_us = 250_000, .from_rect = .{ 0.1, 0.1, 0.8, 0.8 }, .to_rect = .{ 0, 0, 1, 1 } },
    };
    const plan: plan_mod.Plan = .{ .cut_count = 2, .sound_start_us = 1_000_000, .duration_us = 2_000_000 };
    const json = try emit(gpa, plan, &cuts, "item");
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
    const hard_json = try emit(gpa, .{ .cut_count = 2, .sound_start_us = 0 }, &hard, "item");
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
    const json = try emit(gpa, .{}, &.{}, "item");
    defer gpa.free(json);
    var parsed = try std.json.parseFromSlice(std.json.Value, gpa, json, .{});
    defer parsed.deinit();
    try t.expectEqual(@as(usize, 0), parsed.value.object.get("nodes").?.array.items.len);
}
