//! The plan as an editable project. A planner decides a reel; this turns that
//! decision into a timeline a person can open, move and save, with the parts
//! OpenTimelineIO does not carry portably written as a binding beside it
//! rather than dropped.

const std = @import("std");
const otio = @import("otio.zig");
const plan_mod = @import("plan.zig");
const rational = @import("rational.zig");
const transition = @import("transition.zig");
const caption_mod = @import("caption.zig");
const timed_text = @import("timed_text.zig");

const t = std.testing;

/// The plan counts in microseconds, so that is the clock the timeline keeps.
pub const clock: i64 = 1_000_000;

pub const Error = otio.Error || error{OutOfMemory};

pub const Built = struct {
    timeline: otio.Timeline,
    /// What the document cannot carry portably, named so a caller reports it.
    diagnostics: []otio.Diagnostic,
    /// The project's timed text, as cues on the reel's own clock. A caption is
    /// a track of the project, not a note about one.
    cues: []timed_text.Cue,
};

fn timeAt(us: i64) Error!rational.Time {
    return rational.Time.init(us, clock);
}

fn rangeOf(start_us: i64, end_us: i64) Error!rational.Range {
    return rational.Range.init(try timeAt(start_us), try timeAt(end_us));
}

fn bindingOf(arena: std.mem.Allocator, cut: plan_mod.Cut) Error![]const u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    const w = &out.writer;
    w.print("{{\"goss.composition/1\": {{\"transition\": \"{s}\", \"speed\": {d:.6}, \"speed_in\": {d:.6}, \"speed_out\": {d:.6}, \"exposure\": {d:.6}, \"white_balance\": {d:.6}, \"gain\": {d:.6}, \"from_rect\": [{d:.6}, {d:.6}, {d:.6}, {d:.6}], \"to_rect\": [{d:.6}, {d:.6}, {d:.6}, {d:.6}], \"via_rect\": [", .{
        transition.nameOf(cut.transition),
        cut.speed,
        cut.speed_in,
        cut.speed_out,
        cut.exposure,
        cut.white_balance,
        cut.gain,
        cut.from_rect[0], cut.from_rect[1], cut.from_rect[2], cut.from_rect[3],
        cut.to_rect[0],   cut.to_rect[1],   cut.to_rect[2],   cut.to_rect[3],
    }) catch return error.OutOfMemory;
    const held = @min(cut.via_count, cut.via_rect.len);
    for (cut.via_rect[0..held], 0..) |rect, index| {
        if (index > 0) w.writeAll(", ") catch return error.OutOfMemory;
        w.print("[{d:.6}, {d:.6}, {d:.6}, {d:.6}]", .{ rect[0], rect[1], rect[2], rect[3] }) catch return error.OutOfMemory;
    }
    w.writeAll("]}}") catch return error.OutOfMemory;
    return out.toOwnedSlice() catch return error.OutOfMemory;
}

/// Builds the project. Each clip keeps the identity the planner gave it, so a
/// reopened project still names the same media.
pub fn fromPlan(
    arena: std.mem.Allocator,
    plan: plan_mod.Plan,
    cuts: []const plan_mod.Cut,
    source_prefix: []const u8,
    captions: []const caption_mod.Span,
) Error!Built {
    var diagnostics: std.ArrayList(otio.Diagnostic) = .empty;
    var children: std.ArrayList(otio.Child) = .empty;
    const drawn = cuts[0..@min(@min(plan.cut_count, cuts.len), plan_mod.max_cuts)];

    for (drawn, 0..) |cut, index| {
        if (index > 0 and cut.transition_us > 0 and transition.overlaps(cut.transition)) {
            const half = try timeAt(@divTrunc(cut.transition_us, 2));
            try children.append(arena, .{ .transition = .{
                .name = try std.fmt.allocPrint(arena, "transition.{d}", .{index}),
                .transition_type = (transition.at(cut.transition) orelse unreachable).otio_type,
                .in_offset = half,
                .out_offset = half,
                .metadata = try bindingOf(arena, cut),
            } });
        }
        try children.append(arena, .{ .clip = .{
            .name = try std.fmt.allocPrint(arena, "cut.{d}", .{index}),
            .source_range = try rangeOf(cut.source_in_us, cut.source_out_us),
            .media = .{ .target_url = try std.fmt.allocPrint(arena, "{s}{d}", .{ source_prefix, cut.item }) },
            .metadata = try bindingOf(arena, cut),
        } });
    }

    var tracks: std.ArrayList(otio.Track) = .empty;
    try tracks.append(arena, .{
        .name = "V1",
        .kind = .video,
        .children = try children.toOwnedSlice(arena),
    });

    if (plan.sound != plan_mod.no_sound and plan.duration_us > 0) {
        var audio: std.ArrayList(otio.Child) = .empty;
        try audio.append(arena, .{ .clip = .{
            .name = try std.fmt.allocPrint(arena, "sound.{d}", .{plan.sound_id}),
            .source_range = try rangeOf(plan.sound_start_us, plan.sound_start_us + plan.duration_us),
            .media = .{ .target_url = try std.fmt.allocPrint(arena, "sound{d}", .{plan.sound_id}) },
        } });
        try tracks.append(arena, .{
            .name = "A1",
            .kind = .audio,
            .children = try audio.toOwnedSlice(arena),
        });
    }

    // A caption is a track of the project. OpenTimelineIO has no timed-text
    // schema at this edition, so the track carries its text in a binding and
    // the same cues are written as WebVTT, which does have one.
    var cues: std.ArrayList(timed_text.Cue) = .empty;
    if (captions.len > 0) {
        var text_children: std.ArrayList(otio.Child) = .empty;
        for (captions, 0..) |span, index| {
            const said = span.said();
            try cues.append(arena, .{
                .start = try timeAt(span.start_us),
                .end = try timeAt(span.end_us),
                .text = try arena.dupe(u8, said),
                .language = try arena.dupe(u8, span.language[0..@min(span.language_len, span.language.len)]),
                .confidence = span.confidence,
            });
            try text_children.append(arena, .{ .clip = .{
                .name = try std.fmt.allocPrint(arena, "caption.{d}", .{index}),
                .source_range = try rangeOf(span.start_us, span.end_us),
                .metadata = try std.fmt.allocPrint(
                    arena,
                    "{{\"goss.text/1\": {{\"text\": {f}, \"confidence\": {d:.4}, \"clipped\": {d}}}}}",
                    .{ std.json.fmt(said, .{}), span.confidence, span.clipped },
                ),
            } });
        }
        try tracks.append(arena, .{
            .name = "T1",
            .kind = .video,
            .children = try text_children.toOwnedSlice(arena),
        });
    }

    return .{
        .timeline = .{
            .name = "reel",
            .global_start_time = try timeAt(0),
            .tracks = try tracks.toOwnedSlice(arena),
            .metadata = try std.fmt.allocPrint(
                arena,
                "{{\"goss.plan/1\": {{\"template_index\": {d}, \"seed\": {d}, \"tempo_bpm\": {d:.4}, \"match\": {d:.4}, \"captions\": {d}}}}}",
                .{ plan.template_index, plan.seed, plan.tempo_bpm, plan.match, captions.len },
            ),
        },
        .diagnostics = try diagnostics.toOwnedSlice(arena),
        .cues = try cues.toOwnedSlice(arena),
    };
}

test "a plan becomes a timeline that keeps every field it was given" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const cuts = [_]plan_mod.Cut{
        .{ .item = 3, .source_in_us = 0, .source_out_us = 500_000, .start_us = 0, .end_us = 500_000, .gain = 0.5 },
        .{
            .item = 1,
            .source_in_us = 2_000_000,
            .source_out_us = 2_750_000,
            .start_us = 500_000,
            .end_us = 1_250_000,
            .transition = transition.byName("crossfade").?,
            .transition_us = 250_000,
            .speed_in = 1.25,
            .speed_out = 0.85,
            .exposure = -0.1,
            .white_balance = 0.05,
            .via_count = 2,
        },
    };
    const plan: plan_mod.Plan = .{ .cut_count = 2, .duration_us = 1_250_000, .sound = 0, .sound_id = 7, .tempo_bpm = 120 };
    const spoken = [_]caption_mod.Span{
        .{ .cut = 0, .start_us = 0, .end_us = 900_000, .text = blk: {
            var text: [caption_mod.max_text]u8 = @splat(0);
            @memcpy(text[0..5], "hello");
            break :blk text;
        }, .text_len = 5, .confidence = 0.9 },
    };
    const built = try fromPlan(arena, plan, &cuts, "item", &spoken);

    // Video, the chosen sound, and the text the recogniser heard.
    try t.expectEqual(@as(usize, 3), built.timeline.tracks.len);
    const video = built.timeline.tracks[0];
    try t.expectEqual(otio.TrackKind.video, video.kind);
    // Two clips with the transition between them.
    try t.expectEqual(@as(usize, 3), video.children.len);
    try t.expectEqualStrings("cut.0", video.children[0].clip.name);
    try t.expectEqualStrings("SMPTE_Dissolve", video.children[1].transition.transition_type);
    try t.expectEqualStrings("cut.1", video.children[2].clip.name);

    // The source range is the media's own, not the reel's.
    const second = video.children[2].clip;
    try t.expectEqual(@as(i64, 2_000_000), second.source_range.?.start.value);
    try t.expectEqual(clock, second.source_range.?.start.rate);
    try t.expectEqualStrings("item1", second.media.target_url);

    // Everything the document cannot carry travels in the binding.
    try t.expect(std.mem.indexOf(u8, second.metadata, "\"transition\": \"crossfade\"") != null);
    try t.expect(std.mem.indexOf(u8, second.metadata, "\"speed_in\": 1.25") != null);
    try t.expect(std.mem.indexOf(u8, second.metadata, "\"exposure\": -0.1") != null);
    try t.expect(std.mem.indexOf(u8, built.timeline.tracks[0].children[0].clip.metadata, "\"gain\": 0.5") != null);

    // A caption is a track of the project and a cue a caller can write out,
    // not a loss reported at the edge.
    try t.expectEqual(@as(usize, 0), built.diagnostics.len);
    try t.expectEqual(@as(usize, 1), built.cues.len);
    try t.expectEqualStrings("hello", built.cues[0].text);
    const text_track = built.timeline.tracks[built.timeline.tracks.len - 1];
    try t.expectEqualStrings("T1", text_track.name);
    try t.expect(std.mem.indexOf(u8, text_track.children[0].clip.metadata, "\"text\": \"hello\"") != null);

    // A sound the planner chose becomes its own track.
    try t.expectEqual(otio.TrackKind.audio, built.timeline.tracks[1].kind);

    // And the whole thing is a document a reader takes back.
    const written = try otio.write(t.allocator, built.timeline);
    defer t.allocator.free(written);
    const read_back = try otio.read(arena, written);
    try t.expectEqual(@as(usize, 0), read_back.diagnostics.len);
    try t.expectEqualStrings("cut.1", read_back.timeline.tracks[0].children[2].clip.name);
    try t.expectEqual(
        second.source_range.?.start.value,
        read_back.timeline.tracks[0].children[2].clip.source_range.?.start.value,
    );
}

test "a hard cut takes no time from its neighbours" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const cuts = [_]plan_mod.Cut{
        .{ .item = 0, .source_out_us = 500_000, .end_us = 500_000 },
        .{ .item = 1, .source_in_us = 0, .source_out_us = 500_000, .start_us = 500_000, .end_us = 1_000_000, .transition_us = 250_000 },
    };
    const built = try fromPlan(arena, .{ .cut_count = 2, .sound = plan_mod.no_sound }, &cuts, "item", &.{});
    // Two clips and nothing between them: the second cut is hard, whatever
    // length it carries.
    try t.expectEqual(@as(usize, 2), built.timeline.tracks[0].children.len);
    try t.expectEqual(@as(usize, 1), built.timeline.tracks.len);
}
