//! The editing benchmark: import, edit, seek and export, each measured over
//! the templates this build ships rather than over one written for the test.
//! A stage slower than its budget fails, because an editor that cannot keep up
//! is not an editor.

const std = @import("std");
const abi = @import("abi");

var io: std.Io = undefined;

fn nowUs() i64 {
    return @intCast(@divTrunc(std.Io.Timestamp.now(io, .awake).nanoseconds, 1000));
}

/// What one stage cost and what it was allowed.
const Stage = struct {
    name: []const u8,
    operations: usize = 0,
    total_us: i64 = 0,
    budget_us_each: f64,

    fn each(self: Stage) f64 {
        if (self.operations == 0) return 0;
        return @as(f64, @floatFromInt(self.total_us)) / @as(f64, @floatFromInt(self.operations));
    }

    fn within(self: Stage) bool {
        return self.operations > 0 and self.each() <= self.budget_us_each;
    }
};

const side: u32 = 128;
const stills: usize = 60;

pub fn main(init: std.process.Init) !u8 {
    io = init.io;
    const gpa = init.gpa;
    const engine = try abi.createEngine(gpa, .{ .texture_pool_capacity = 0, .staging_pool_capacity = 0 });
    defer abi.destroyEngine(engine);

    var import_stage: Stage = .{ .name = "import a still and measure it", .budget_us_each = 20_000 };
    var plan_stage: Stage = .{ .name = "plan a reel with one template", .budget_us_each = 50_000 };
    var edit_stage: Stage = .{ .name = "one editing operation on a project", .budget_us_each = 2_000 };
    var seek_stage: Stage = .{ .name = "read the reel at an instant", .budget_us_each = 200 };
    var export_stage: Stage = .{ .name = "walk an export's cadence", .budget_us_each = 1_000 };
    var scrub_stage: Stage = .{ .name = "read the project at an instant", .budget_us_each = 500 };
    var document_stage: Stage = .{ .name = "write the project as a document and read it back", .budget_us_each = 20_000 };

    var autocut: u32 = 0;
    if (abi.goss_engine_autocut_open(engine, &autocut) != .ok) return 1;
    defer abi.goss_engine_autocut_close(engine, autocut);

    // Import: the stills a person hands the engine, measured as they arrive.
    const still = try gpa.alloc(u8, @as(usize, side) * side * 4);
    defer gpa.free(still);
    for (0..stills) |index| {
        for (0..@as(usize, side) * side) |pixel| {
            still[pixel * 4 + 0] = @intCast(20 + (index * 3) % 200);
            still[pixel * 4 + 1] = @intCast((pixel * 7) % 256);
            still[pixel * 4 + 2] = @intCast(200 - (index * 2) % 180);
            still[pixel * 4 + 3] = 255;
        }
        var item: u32 = 0;
        const began = nowUs();
        if (abi.goss_engine_autocut_add_photo(engine, autocut, still.ptr, side, side, &item) != .ok) return 1;
        import_stage.total_us += nowUs() - began;
        import_stage.operations += 1;
    }

    // Edit: a reel planned with every template this build ships, then opened
    // as a project and changed the way a person changes one.
    const templates = abi.goss_engine_template_count(engine);
    var longest: abi.AutoCutPlan = .{};
    for (0..templates) |index| {
        var held: abi.EditTemplate = .{};
        if (abi.goss_engine_template_at(engine, @intCast(index), &held) != .ok) continue;
        const id_len = std.mem.indexOfScalar(u8, &held.id, 0) orelse held.id.len;
        var plan: abi.AutoCutPlan = .{};
        const began = nowUs();
        if (abi.goss_engine_autocut_plan(engine, autocut, &held.id, id_len, 0xFFFF_FFFF, 5, &plan) != .ok) continue;
        plan_stage.total_us += nowUs() - began;
        plan_stage.operations += 1;
        if (plan.duration_us > longest.duration_us) longest = plan;
    }
    if (plan_stage.operations == 0 or longest.cut_count == 0) {
        std.debug.print("bench: no template planned a reel, so nothing was measured\n", .{});
        return 1;
    }

    var project: u32 = 0;
    if (abi.goss_project_from_autocut(engine, autocut, "item", 4, &project) != .ok) return 1;
    defer abi.goss_project_close(engine, project);

    var track: u32 = 0;
    {
        const began = nowUs();
        if (abi.goss_project_add_track(engine, project, 0, "V2", 2, &track) != .ok) return 1;
        edit_stage.total_us += nowUs() - began;
        edit_stage.operations += 1;
    }
    for (0..200) |index| {
        const began = nowUs();
        if (abi.goss_project_add_clip(engine, project, track, @intCast(index), "shot", 4, "item0", 5, 0, 1_000_000, 1_000_000) != .ok) return 1;
        edit_stage.total_us += nowUs() - began;
        edit_stage.operations += 1;
    }
    for (0..100) |index| {
        const began = nowUs();
        _ = abi.goss_project_move_child(engine, project, track, @intCast(index), @intCast(index + 1));
        edit_stage.total_us += nowUs() - began;
        edit_stage.operations += 1;
    }
    for (0..100) |_| {
        const began = nowUs();
        _ = abi.goss_project_remove_child(engine, project, track, 0);
        edit_stage.total_us += nowUs() - began;
        edit_stage.operations += 1;
    }

    // Seek: the reel at an instant, asked out of order the way a scrub asks.
    var cursor: u64 = 0x9E3779B97F4A7C15;
    for (0..2000) |_| {
        cursor = cursor *% 6364136223846793005 +% 1442695040888963407;
        const when: i64 = @intCast(cursor % @as(u64, @intCast(@max(longest.duration_us, 1))));
        var frame: abi.AutoCutFrame = .{};
        const began = nowUs();
        if (abi.goss_engine_autocut_frame_at(engine, autocut, when, 1_000_000, &frame) != .ok) continue;
        seek_stage.total_us += nowUs() - began;
        seek_stage.operations += 1;
    }

    // Export: the cadence an export walks, asked at the rates an export uses.
    for (0..500) |index| {
        var walk: abi.ExportWalk = .{};
        const rate: i64 = if (index % 2 == 0) 30_000 else 24_000;
        const began = nowUs();
        if (abi.goss_project_export_walk(engine, project, rate, 1001, 48_000, &walk) != .ok) continue;
        export_stage.total_us += nowUs() - began;
        export_stage.operations += 1;
    }

    // Scrubbing the project itself, which is what a timeline under a playhead
    // asks for, and the document a project is written out as and read back.
    for (0..2000) |_| {
        cursor = cursor *% 6364136223846793005 +% 1442695040888963407;
        const when: i64 = @intCast(cursor % @as(u64, @intCast(@max(longest.duration_us, 1))));
        var frame: abi.AutoCutFrame = .{};
        const began = nowUs();
        if (abi.goss_project_frame_at(engine, project, when, 1_000_000, &frame) != .ok) continue;
        scrub_stage.total_us += nowUs() - began;
        scrub_stage.operations += 1;
    }

    for (0..50) |_| {
        var needed: usize = 0;
        var losses: u32 = 0;
        const began = nowUs();
        if (abi.goss_project_to_otio(engine, project, null, 0, &needed, &losses) != .ok) continue;
        const document = try gpa.alloc(u8, needed);
        defer gpa.free(document);
        if (abi.goss_project_to_otio(engine, project, document.ptr, document.len, &needed, &losses) != .ok) continue;
        var read_back: u32 = 0;
        var read_losses: u32 = 0;
        if (abi.goss_project_from_otio(engine, document.ptr, document.len, &read_back, &read_losses) != .ok) continue;
        abi.goss_project_close(engine, read_back);
        document_stage.total_us += nowUs() - began;
        document_stage.operations += 1;
    }

    const stages = [_]Stage{ import_stage, plan_stage, edit_stage, seek_stage, scrub_stage, export_stage, document_stage };
    var failures: usize = 0;
    std.debug.print("bench: editing over the templates this build ships\n", .{});
    for (stages) |stage| {
        const ok = stage.within();
        if (!ok) failures += 1;
        std.debug.print("bench: {s}: {d} operation(s), {d:.1}us each (budget {d:.0}us) {s}\n", .{
            stage.name,
            stage.operations,
            stage.each(),
            stage.budget_us_each,
            if (ok) "ok" else "OVER BUDGET",
        });
    }
    if (failures > 0) {
        std.debug.print("bench: {d} stage(s) over budget\n", .{failures});
        return 1;
    }
    std.debug.print("bench: import, edit, seek and export all inside their budgets\n", .{});
    return 0;
}
