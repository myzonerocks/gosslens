//! The editorial interchange: OpenTimelineIO read and written natively. The
//! model here is the engine's own; this file is the boundary where a document
//! becomes one, and where anything the subset cannot carry is reported rather
//! than dropped in silence.

const std = @import("std");
const rational = @import("rational.zig");

const t = std.testing;

pub const edition = "0.18.1";

/// The pinned edition in parts, so a capability answer and the text it comes
/// from are one thing rather than two that drift.
fn editionPart(which: usize) u32 {
    var parts = std.mem.splitScalar(u8, edition, '.');
    var at: usize = 0;
    while (parts.next()) |part| : (at += 1) {
        if (at == which) return std.fmt.parseInt(u32, part, 10) catch 0;
    }
    return 0;
}

pub const edition_major: u32 = editionPart(0);
pub const edition_minor: u32 = editionPart(1);
pub const edition_patch: u32 = editionPart(2);

pub const Error = error{ OutOfMemory, Malformed, Unsupported } || rational.Error;

pub const Time = rational.Time;
pub const Range = rational.Range;

pub const TrackKind = enum {
    video,
    audio,

    fn fromName(text: []const u8) ?TrackKind {
        if (std.mem.eql(u8, text, "Video")) return .video;
        if (std.mem.eql(u8, text, "Audio")) return .audio;
        return null;
    }

    fn name(self: TrackKind) []const u8 {
        return switch (self) {
            .video => "Video",
            .audio => "Audio",
        };
    }
};

/// What a clip plays. A reference with no target is a gap in everything but
/// name, so the distinction is kept rather than flattened.
pub const MediaReference = struct {
    target_url: []const u8 = "",
    available_range: ?Range = null,
    missing: bool = false,
};

/// A retime or another effect a document hangs on a clip. The scalar is read
/// where the effect is a linear time warp and ignored otherwise, so an effect
/// nobody here applies still travels rather than being dropped.
pub const Effect = struct {
    name: []const u8 = "",
    effect_name: []const u8 = "",
    schema: []const u8 = "Effect.1",
    time_scalar: ?f64 = null,
    metadata: []const u8 = "{}",
};

/// A point or a span somebody marked on a clip.
pub const Marker = struct {
    name: []const u8 = "",
    marked_range: ?Range = null,
    color: []const u8 = "",
    metadata: []const u8 = "{}",
};

pub const Clip = struct {
    name: []const u8 = "",
    source_range: ?Range = null,
    media: MediaReference = .{},
    metadata: []const u8 = "{}",
    effects: []const Effect = &.{},
    markers: []const Marker = &.{},
};

pub const Gap = struct {
    name: []const u8 = "",
    source_range: ?Range = null,
};

/// An overlap between the clips either side of it, measured from the cut.
pub const Transition = struct {
    name: []const u8 = "",
    transition_type: []const u8 = "SMPTE_Dissolve",
    in_offset: Time,
    out_offset: Time,
    metadata: []const u8 = "{}",
};

/// A composition inside a track: a stack of tracks that play together, which
/// is how a document carries a nested edit.
pub const Stack = struct {
    name: []const u8 = "",
    source_range: ?Range = null,
    tracks: []Track = &.{},
    metadata: []const u8 = "{}",
};

pub const Child = union(enum) {
    clip: Clip,
    gap: Gap,
    transition: Transition,
    stack: Stack,
};

pub const Track = struct {
    name: []const u8 = "",
    kind: TrackKind = .video,
    children: []Child = &.{},
    metadata: []const u8 = "{}",
};

pub const Timeline = struct {
    name: []const u8 = "",
    global_start_time: ?Time = null,
    tracks: []Track = &.{},
    metadata: []const u8 = "{}",
};

/// What the subset could not carry, named where it was found. A reader hands
/// these back so a caller reports loss instead of assuming fidelity.
pub const Diagnostic = struct {
    path: []const u8,
    schema: []const u8,
};

pub const Read = struct {
    timeline: Timeline,
    diagnostics: []Diagnostic,
};

fn schemaOf(object: std.json.ObjectMap) ?[]const u8 {
    const value = object.get("OTIO_SCHEMA") orelse return null;
    return switch (value) {
        .string => |s| s,
        else => null,
    };
}

fn schemaIs(object: std.json.ObjectMap, want: []const u8) bool {
    const found = schemaOf(object) orelse return false;
    const dot = std.mem.indexOfScalar(u8, found, '.') orelse found.len;
    return std.mem.eql(u8, found[0..dot], want);
}

fn numberOf(value: std.json.Value) ?f64 {
    return switch (value) {
        .integer => |i| @floatFromInt(i),
        .float => |f| f,
        else => null,
    };
}

fn readTime(value: std.json.Value) Error!Time {
    const object = switch (value) {
        .object => |o| o,
        else => return error.Malformed,
    };
    if (!schemaIs(object, "RationalTime")) return error.Malformed;
    const raw_rate = numberOf(object.get("rate") orelse return error.Malformed) orelse return error.Malformed;
    const raw_value = numberOf(object.get("value") orelse return error.Malformed) orelse return error.Malformed;
    if (!std.math.isFinite(raw_rate) or !std.math.isFinite(raw_value)) return error.Malformed;
    if (@abs(raw_rate) > 1e15 or @abs(raw_value) > 1e15) return error.Malformed;
    return Time.init(@intFromFloat(@round(raw_value)), @intFromFloat(@round(raw_rate)));
}

fn readRange(value: std.json.Value) Error!Range {
    const object = switch (value) {
        .object => |o| o,
        else => return error.Malformed,
    };
    if (!schemaIs(object, "TimeRange")) return error.Malformed;
    const start = try readTime(object.get("start_time") orelse return error.Malformed);
    const length = try readTime(object.get("duration") orelse return error.Malformed);
    return Range.fromLength(start, length);
}

fn textOf(object: std.json.ObjectMap, key: []const u8) []const u8 {
    const value = object.get(key) orelse return "";
    return switch (value) {
        .string => |s| s,
        else => "",
    };
}

fn metadataOf(arena: std.mem.Allocator, object: std.json.ObjectMap) Error![]const u8 {
    const value = object.get("metadata") orelse return "{}";
    var out: std.Io.Writer.Allocating = .init(arena);
    std.json.Stringify.value(value, .{}, &out.writer) catch return error.OutOfMemory;
    return out.toOwnedSlice() catch return error.OutOfMemory;
}

/// The tracks of one stack, which is both a timeline's own stack and a nested
/// composition inside a track. Written once, so a nested edit is read by the
/// code that reads the top level.
fn readTracks(arena: std.mem.Allocator, stack: std.json.ObjectMap, diagnostics: *std.ArrayList(Diagnostic)) Error![]Track {
    var tracks: std.ArrayList(Track) = .empty;
    const stack_children = switch (stack.get("children") orelse std.json.Value{ .array = .init(arena) }) {
        .array => |a| a.items,
        else => return error.Malformed,
    };
    for (stack_children, 0..) |entry, track_index| {
        const object = switch (entry) {
            .object => |o| o,
            else => return error.Malformed,
        };
        if (!schemaIs(object, "Track")) {
            try diagnostics.append(arena, .{
                .path = try std.fmt.allocPrint(arena, "tracks.children[{d}]", .{track_index}),
                .schema = try arena.dupe(u8, schemaOf(object) orelse "unnamed"),
            });
            continue;
        }
        var children: std.ArrayList(Child) = .empty;
        const items = switch (object.get("children") orelse std.json.Value{ .array = .init(arena) }) {
            .array => |a| a.items,
            else => return error.Malformed,
        };
        for (items, 0..) |item, item_index| {
            const child = switch (item) {
                .object => |o| o,
                else => return error.Malformed,
            };
            if (schemaIs(child, "Clip")) {
                var clip: Clip = .{
                    .name = try arena.dupe(u8, textOf(child, "name")),
                    .metadata = try metadataOf(arena, child),
                };
                if (child.get("source_range")) |value| {
                    if (value != .null) clip.source_range = try readRange(value);
                }
                if (child.get("media_reference")) |value| {
                    clip.media = try readMedia(arena, value);
                } else if (child.get("media_references")) |value| {
                    // The current clip schema holds its references in a map and
                    // names the live one, so a reader that knows only the older
                    // single reference finds no media at all.
                    clip.media = try readMediaMap(arena, value, textOf(child, "active_media_reference_key"));
                }
                clip.effects = try readEffects(arena, child.get("effects"));
                clip.markers = try readMarkers(arena, child.get("markers"));
                try children.append(arena, .{ .clip = clip });
            } else if (schemaIs(child, "Gap")) {
                var gap: Gap = .{ .name = try arena.dupe(u8, textOf(child, "name")) };
                if (child.get("source_range")) |value| {
                    if (value != .null) gap.source_range = try readRange(value);
                }
                try children.append(arena, .{ .gap = gap });
            } else if (schemaIs(child, "Transition")) {
                try children.append(arena, .{ .transition = .{
                    .name = try arena.dupe(u8, textOf(child, "name")),
                    .transition_type = try arena.dupe(u8, textOf(child, "transition_type")),
                    .in_offset = try readTime(child.get("in_offset") orelse return error.Malformed),
                    .out_offset = try readTime(child.get("out_offset") orelse return error.Malformed),
                    .metadata = try metadataOf(arena, child),
                } });
            } else if (schemaIs(child, "Stack")) {
                var nested: Stack = .{
                    .name = try arena.dupe(u8, textOf(child, "name")),
                    .metadata = try metadataOf(arena, child),
                };
                if (child.get("source_range")) |value| {
                    if (value != .null) nested.source_range = try readRange(value);
                }
                nested.tracks = try readTracks(arena, child, diagnostics);
                try children.append(arena, .{ .stack = nested });
            } else {
                try diagnostics.append(arena, .{
                    .path = try std.fmt.allocPrint(arena, "tracks.children[{d}].children[{d}]", .{ track_index, item_index }),
                    .schema = try arena.dupe(u8, schemaOf(child) orelse "unnamed"),
                });
            }
        }
        try tracks.append(arena, .{
            .name = try arena.dupe(u8, textOf(object, "name")),
            .kind = TrackKind.fromName(textOf(object, "kind")) orelse .video,
            .children = try children.toOwnedSlice(arena),
            .metadata = try metadataOf(arena, object),
        });
    }
    return tracks.toOwnedSlice(arena);
}

/// Reads a document into the model. An element the subset does not carry is
/// recorded and skipped; one that is not a timeline at all is refused.
pub fn read(arena: std.mem.Allocator, source: []const u8) Error!Read {
    var parsed = std.json.parseFromSlice(std.json.Value, arena, source, .{}) catch return error.Malformed;
    defer parsed.deinit();
    const root = switch (parsed.value) {
        .object => |o| o,
        else => return error.Malformed,
    };
    if (!schemaIs(root, "Timeline")) return error.Unsupported;

    var diagnostics: std.ArrayList(Diagnostic) = .empty;
    var timeline: Timeline = .{
        .name = try arena.dupe(u8, textOf(root, "name")),
        .metadata = try metadataOf(arena, root),
    };
    if (root.get("global_start_time")) |value| {
        if (value != .null) timeline.global_start_time = try readTime(value);
    }

    const stack = switch (root.get("tracks") orelse return error.Malformed) {
        .object => |o| o,
        else => return error.Malformed,
    };
    if (!schemaIs(stack, "Stack")) return error.Malformed;

    timeline.tracks = try readTracks(arena, stack, &diagnostics);
    return .{ .timeline = timeline, .diagnostics = try diagnostics.toOwnedSlice(arena) };
}

fn readMedia(arena: std.mem.Allocator, value: std.json.Value) Error!MediaReference {
    const object = switch (value) {
        .object => |o| o,
        .null => return .{ .missing = true },
        else => return error.Malformed,
    };
    if (schemaIs(object, "MissingReference")) return .{ .missing = true };
    var media: MediaReference = .{ .target_url = try arena.dupe(u8, textOf(object, "target_url")) };
    if (object.get("available_range")) |range| {
        if (range != .null) media.available_range = try readRange(range);
    }
    return media;
}

/// The effects a clip carries, with a linear time warp's scalar read where one
/// is there. An effect this engine does not apply still travels.
fn readEffects(arena: std.mem.Allocator, value: ?std.json.Value) Error![]const Effect {
    const items = switch (value orelse return &.{}) {
        .array => |a| a.items,
        .null => return &.{},
        else => return error.Malformed,
    };
    var out: std.ArrayList(Effect) = .empty;
    for (items) |item| {
        const object = switch (item) {
            .object => |o| o,
            else => return error.Malformed,
        };
        var effect: Effect = .{
            .name = try arena.dupe(u8, textOf(object, "name")),
            .effect_name = try arena.dupe(u8, textOf(object, "effect_name")),
            .schema = try arena.dupe(u8, schemaOf(object) orelse "Effect.1"),
            .metadata = try metadataOf(arena, object),
        };
        if (object.get("time_scalar")) |scalar| {
            effect.time_scalar = switch (scalar) {
                .float => |f| f,
                .integer => |i| @floatFromInt(i),
                else => null,
            };
        }
        try out.append(arena, effect);
    }
    return out.toOwnedSlice(arena);
}

/// The markers a clip carries, each with the span somebody marked.
fn readMarkers(arena: std.mem.Allocator, value: ?std.json.Value) Error![]const Marker {
    const items = switch (value orelse return &.{}) {
        .array => |a| a.items,
        .null => return &.{},
        else => return error.Malformed,
    };
    var out: std.ArrayList(Marker) = .empty;
    for (items) |item| {
        const object = switch (item) {
            .object => |o| o,
            else => return error.Malformed,
        };
        var marker: Marker = .{
            .name = try arena.dupe(u8, textOf(object, "name")),
            .color = try arena.dupe(u8, textOf(object, "color")),
            .metadata = try metadataOf(arena, object),
        };
        if (object.get("marked_range")) |range| {
            if (range != .null) marker.marked_range = try readRange(range);
        }
        try out.append(arena, marker);
    }
    return out.toOwnedSlice(arena);
}

/// The live reference of a clip that carries several, by the key the document
/// names. A map with no live key falls back to the only entry it has.
fn readMediaMap(arena: std.mem.Allocator, value: std.json.Value, active: []const u8) Error!MediaReference {
    const object = switch (value) {
        .object => |o| o,
        .null => return .{ .missing = true },
        else => return error.Malformed,
    };
    if (object.get(active)) |held| return readMedia(arena, held);
    var it = object.iterator();
    if (it.next()) |entry| return readMedia(arena, entry.value_ptr.*);
    return .{ .missing = true };
}

/// What a clip carries that this subset does not: an effect or a marker is a
/// decision about the picture, and dropping one in silence is the loss this
/// reader exists to report.
fn carriesExtras(object: std.json.ObjectMap) Error!?[]const u8 {
    if (object.get("effects")) |value| {
        if (value == .array and value.array.items.len > 0) return "Effect.1";
    }
    if (object.get("markers")) |value| {
        if (value == .array and value.array.items.len > 0) return "Marker.2";
    }
    return null;
}

fn writeTime(w: *std.Io.Writer, time: Time) !void {
    try w.print("{{\"OTIO_SCHEMA\": \"RationalTime.1\", \"rate\": {d}, \"value\": {d}}}", .{ time.rate, time.value });
}

fn writeRange(w: *std.Io.Writer, range: Range) !void {
    const length = try range.duration();
    try w.writeAll("{\"OTIO_SCHEMA\": \"TimeRange.1\", \"start_time\": ");
    try writeTime(w, range.start);
    try w.writeAll(", \"duration\": ");
    try writeTime(w, length);
    try w.writeAll("}");
}

/// Writes the model as a document. The caller owns the bytes.
pub fn write(gpa: std.mem.Allocator, timeline: Timeline) ![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeAll("{\"OTIO_SCHEMA\": \"Timeline.1\", \"name\": ");
    try std.json.Stringify.value(timeline.name, .{}, w);
    try w.writeAll(", \"global_start_time\": ");
    if (timeline.global_start_time) |start| try writeTime(w, start) else try w.writeAll("null");
    try w.print(", \"metadata\": {s}, \"tracks\": {{\"OTIO_SCHEMA\": \"Stack.1\", \"name\": \"tracks\", \"children\": [", .{timeline.metadata});
    for (timeline.tracks, 0..) |track, index| {
        if (index > 0) try w.writeAll(", ");
        try writeTrack(w, track);
    }
    try w.writeAll("]}}");
    return out.toOwnedSlice();
}

fn writeTrack(w: *std.Io.Writer, track: Track) (std.Io.Writer.Error || Error)!void {
    try w.writeAll("{\"OTIO_SCHEMA\": \"Track.1\", \"name\": ");
    try std.json.Stringify.value(track.name, .{}, w);
    try w.print(", \"kind\": \"{s}\", \"metadata\": {s}, \"children\": [", .{ track.kind.name(), track.metadata });
    for (track.children, 0..) |child, child_index| {
        if (child_index > 0) try w.writeAll(", ");
        try writeChild(w, child);
    }
    try w.writeAll("]}");
}

fn writeChild(w: *std.Io.Writer, child: Child) (std.Io.Writer.Error || Error)!void {
    switch (child) {
        .clip => |clip| {
            // The current clip schema holds its references in a map and names
            // the live one.
            try w.writeAll("{\"OTIO_SCHEMA\": \"Clip.2\", \"name\": ");
            try std.json.Stringify.value(clip.name, .{}, w);
            try w.print(", \"metadata\": {s}, \"source_range\": ", .{clip.metadata});
            if (clip.source_range) |range| try writeRange(w, range) else try w.writeAll("null");
            try w.writeAll(", \"active_media_reference_key\": \"DEFAULT_MEDIA\", \"media_references\": {\"DEFAULT_MEDIA\": ");
            if (clip.media.missing) {
                try w.writeAll("{\"OTIO_SCHEMA\": \"MissingReference.1\"}");
            } else {
                try w.writeAll("{\"OTIO_SCHEMA\": \"ExternalReference.1\", \"target_url\": ");
                try std.json.Stringify.value(clip.media.target_url, .{}, w);
                try w.writeAll(", \"available_range\": ");
                if (clip.media.available_range) |range| try writeRange(w, range) else try w.writeAll("null");
                try w.writeAll("}");
            }
            try w.writeAll("}");
            try w.writeAll(", \"effects\": [");
            for (clip.effects, 0..) |effect, index| {
                if (index > 0) try w.writeAll(", ");
                try w.print("{{\"OTIO_SCHEMA\": \"{s}\", \"name\": ", .{effect.schema});
                try std.json.Stringify.value(effect.name, .{}, w);
                try w.print(", \"effect_name\": ", .{});
                try std.json.Stringify.value(effect.effect_name, .{}, w);
                try w.print(", \"metadata\": {s}", .{effect.metadata});
                if (effect.time_scalar) |scalar| try w.print(", \"time_scalar\": {d}", .{scalar});
                try w.writeAll("}");
            }
            try w.writeAll("], \"markers\": [");
            for (clip.markers, 0..) |marker, index| {
                if (index > 0) try w.writeAll(", ");
                try w.writeAll("{\"OTIO_SCHEMA\": \"Marker.2\", \"name\": ");
                try std.json.Stringify.value(marker.name, .{}, w);
                try w.print(", \"color\": ", .{});
                try std.json.Stringify.value(marker.color, .{}, w);
                try w.print(", \"metadata\": {s}, \"marked_range\": ", .{marker.metadata});
                if (marker.marked_range) |range| try writeRange(w, range) else try w.writeAll("null");
                try w.writeAll("}");
            }
            try w.writeAll("]}");
        },
        .gap => |gap| {
            try w.writeAll("{\"OTIO_SCHEMA\": \"Gap.1\", \"name\": ");
            try std.json.Stringify.value(gap.name, .{}, w);
            try w.writeAll(", \"source_range\": ");
            if (gap.source_range) |range| try writeRange(w, range) else try w.writeAll("null");
            try w.writeAll("}");
        },
        .stack => |nested| {
            try w.writeAll("{\"OTIO_SCHEMA\": \"Stack.1\", \"name\": ");
            try std.json.Stringify.value(nested.name, .{}, w);
            try w.print(", \"metadata\": {s}, \"source_range\": ", .{nested.metadata});
            if (nested.source_range) |range| try writeRange(w, range) else try w.writeAll("null");
            try w.writeAll(", \"children\": [");
            for (nested.tracks, 0..) |track, index| {
                if (index > 0) try w.writeAll(", ");
                try writeTrack(w, track);
            }
            try w.writeAll("]}");
        },
        .transition => |transition| {
            try w.writeAll("{\"OTIO_SCHEMA\": \"Transition.1\", \"name\": ");
            try std.json.Stringify.value(transition.name, .{}, w);
            try w.print(", \"transition_type\": \"{s}\", \"metadata\": {s}, \"in_offset\": ", .{ transition.transition_type, transition.metadata });
            try writeTime(w, transition.in_offset);
            try w.writeAll(", \"out_offset\": ");
            try writeTime(w, transition.out_offset);
            try w.writeAll("}");
        },
    }
}

const sample =
    \\{"OTIO_SCHEMA": "Timeline.1", "name": "reel",
    \\ "global_start_time": {"OTIO_SCHEMA": "RationalTime.1", "rate": 30000, "value": 0},
    \\ "metadata": {"goss": {"template": "punch"}},
    \\ "tracks": {"OTIO_SCHEMA": "Stack.1", "children": [
    \\   {"OTIO_SCHEMA": "Track.1", "name": "V1", "kind": "Video", "children": [
    \\     {"OTIO_SCHEMA": "Clip.1", "name": "first",
    \\      "source_range": {"OTIO_SCHEMA": "TimeRange.1",
    \\        "start_time": {"OTIO_SCHEMA": "RationalTime.1", "rate": 30000, "value": 1001},
    \\        "duration": {"OTIO_SCHEMA": "RationalTime.1", "rate": 30000, "value": 30030}},
    \\      "media_reference": {"OTIO_SCHEMA": "ExternalReference.1", "target_url": "first.mov"}},
    \\     {"OTIO_SCHEMA": "Transition.1", "name": "x", "transition_type": "SMPTE_Dissolve",
    \\      "in_offset": {"OTIO_SCHEMA": "RationalTime.1", "rate": 30000, "value": 7507},
    \\      "out_offset": {"OTIO_SCHEMA": "RationalTime.1", "rate": 30000, "value": 7507}},
    \\     {"OTIO_SCHEMA": "Gap.1", "name": "hold",
    \\      "source_range": {"OTIO_SCHEMA": "TimeRange.1",
    \\        "start_time": {"OTIO_SCHEMA": "RationalTime.1", "rate": 30000, "value": 0},
    \\        "duration": {"OTIO_SCHEMA": "RationalTime.1", "rate": 30000, "value": 15015}}},
    \\     {"OTIO_SCHEMA": "Marker.1", "name": "note"}
    \\   ]}
    \\ ]}}
;

test "a document reads into the model and writes back to the same shape" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const first = try read(arena, sample);
    try t.expectEqualStrings("reel", first.timeline.name);
    try t.expectEqual(@as(usize, 1), first.timeline.tracks.len);
    try t.expectEqual(TrackKind.video, first.timeline.tracks[0].kind);
    try t.expectEqual(@as(usize, 3), first.timeline.tracks[0].children.len);

    // The frame at 29.97 survives as the exact pair it arrived as.
    const clip = first.timeline.tracks[0].children[0].clip;
    try t.expectEqual(@as(i64, 1001), clip.source_range.?.start.value);
    try t.expectEqual(@as(i64, 30000), clip.source_range.?.start.rate);
    try t.expectEqualStrings("first.mov", clip.media.target_url);

    // A marker is outside the subset, so it is named rather than dropped in
    // silence or mistaken for a clip.
    try t.expectEqual(@as(usize, 1), first.diagnostics.len);
    try t.expectEqualStrings("Marker.1", first.diagnostics[0].schema);

    // Metadata the engine does not own is carried through untouched.
    try t.expect(std.mem.indexOf(u8, first.timeline.metadata, "punch") != null);

    const written = try write(t.allocator, first.timeline);
    defer t.allocator.free(written);
    const second = try read(arena, written);
    try t.expectEqualStrings(first.timeline.name, second.timeline.name);
    try t.expectEqual(@as(usize, 0), second.diagnostics.len);
    const again = second.timeline.tracks[0].children[0].clip;
    try t.expectEqual(clip.source_range.?.start.value, again.source_range.?.start.value);
    try t.expectEqual(clip.source_range.?.start.rate, again.source_range.?.start.rate);
    try t.expectEqual(
        first.timeline.tracks[0].children[1].transition.in_offset.value,
        second.timeline.tracks[0].children[1].transition.in_offset.value,
    );
    try t.expect(std.mem.indexOf(u8, second.timeline.metadata, "punch") != null);
}

test "a document that is not a timeline, or is malformed, is refused" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    try t.expectError(error.Unsupported, read(arena, "{\"OTIO_SCHEMA\": \"Clip.1\"}"));
    try t.expectError(error.Malformed, read(arena, "[]"));
    try t.expectError(error.Malformed, read(arena, "{\"OTIO_SCHEMA\": \"Timeline.1\"}"));
}
