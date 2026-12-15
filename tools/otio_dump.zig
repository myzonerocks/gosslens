//! Writes one interchange document from a plan, for the oracle lane to hand
//! to the upstream implementation. Deterministic: the same build writes the
//! same bytes, so a difference is the writer's and not the fixture's.

const std = @import("std");
const edit = @import("edit");

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const arena = gpa;

    const cuts = [_]edit.plan.Cut{
        .{ .item = 0, .start_us = 0, .end_us = 2_000_000, .source_in_us = 0, .source_out_us = 2_000_000 },
        .{
            .item = 1,
            .start_us = 2_000_000,
            .end_us = 4_000_000,
            .source_in_us = 1_000_000,
            .source_out_us = 3_000_000,
            .transition = edit.transition.byName("crossfade").?,
            .transition_us = 500_000,
            .gain = 0.5,
            .speed_in = 1,
            .speed_out = 0.75,
        },
    };
    const plan: edit.plan.Plan = .{
        .cut_count = cuts.len,
        .duration_us = 4_000_000,
        .sound = edit.plan.no_sound,
        .tempo_bpm = 120,
    };

    const built = try edit.project.fromPlan(arena, plan, &cuts, "media", &.{});
    const json = try edit.otio.write(gpa, built.timeline);
    defer gpa.free(json);

    var buffer: [4096]u8 = undefined;
    var out = std.Io.File.stdout().writer(init.io, &buffer);
    try out.interface.writeAll(json);
    try out.interface.flush();
    return 0;
}
