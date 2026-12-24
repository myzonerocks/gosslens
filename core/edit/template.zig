//! The edit template: a named, versioned description of how an automatic cut
//! is paced, what it cuts with, how a still photo moves, and what music suits
//! it. Data, not code, so a template is authored, shipped and forked the way a
//! lens is. The parser is a trust boundary and fails closed.

const std = @import("std");
pub const transition = @import("transition.zig");

pub const max_name = 48;
pub const max_version = 16;
pub const max_cadence = 16;
pub const max_transitions = 8;
/// A template past this is malformed, not generous.
pub const max_bytes = 16 * 1024;
const max_depth = 8;

/// How a still photo moves while it is on screen, so a photo reel is never a
/// slideshow of frozen rectangles.
pub const PhotoMotion = enum(u32) {
    none = 0,
    /// Toward the busiest part of the picture, direction alternating per cut.
    auto = 1,
    zoom_in = 2,
    zoom_out = 3,
    pan_left = 4,
    pan_right = 5,

    pub fn fromName(name: []const u8) ?PhotoMotion {
        const info = @typeInfo(PhotoMotion).@"enum";
        inline for (info.field_names, info.field_values) |field, value| {
            if (std.mem.eql(u8, name, field)) return @fromBackingInt(@as(u32, value));
        }
        return null;
    }
};

/// A transition and how long it takes, named so the fixed walk and the
/// palette choice answer with the same type.
pub const Choice = struct { kind: u32, beats: f32 };

/// How much of the frame a shot's subject fills, as a template reads it.
pub const ShotKind = enum(u32) {
    unknown = 0,
    wide = 1,
    medium = 2,
    close = 3,
};

/// How a reel is laid out. Opening on the best frame and weakening from there
/// is worse than the order it arrived in, so building climbs into a placement
/// rather than sorting downward.
pub const Order = enum(u32) {
    given = 0,
    build = 1,

    pub fn fromName(name: []const u8) ?Order {
        const info = @typeInfo(Order).@"enum";
        inline for (info.field_names, info.field_values) |field, value| {
            if (std.mem.eql(u8, name, field)) return @fromBackingInt(@as(u32, value));
        }
        return null;
    }
};

/// Where in the track the first cut lands.
pub const Start = enum(u32) {
    /// The first bar line, which is what a listener hears as the beginning.
    downbeat = 0,
    beat = 1,
    /// The first passage change after the intro, so a reel opens on the drop.
    section = 2,

    pub fn fromName(name: []const u8) ?Start {
        const info = @typeInfo(Start).@"enum";
        inline for (info.field_names, info.field_values) |field, value| {
            if (std.mem.eql(u8, name, field)) return @fromBackingInt(@as(u32, value));
        }
        return null;
    }
};

/// A parsed template. Flat and fixed, so it holds no allocation and crosses
/// the boundary as one value. Frozen layout.
pub const Template = extern struct {
    /// NUL-padded, so a short id leaves the tail zero.
    id: [max_name]u8 = @splat(0),
    display_name: [max_name]u8 = @splat(0),
    /// Beats each cut lasts, repeating once the list runs out.
    cadence: [max_cadence]f32 = @splat(0),
    /// One transition per cut, repeating the same way.
    transitions: [max_transitions]u32 = @splat(0),
    transition_beats: [max_transitions]f32 = @splat(0),
    cadence_len: u32 = 0,
    transition_len: u32 = 0,
    min_clips: u32 = 1,
    max_clips: u32 = 32,
    photo_motion: u32 = @backingInt(PhotoMotion.auto),
    start: u32 = @backingInt(Start.downbeat),
    motion_amount: f32 = 0.12,
    speed: f32 = 1.0,
    tempo_min: f32 = 0,
    tempo_max: f32 = 0,
    energy_min: f32 = 0,
    energy_max: f32 = 1,
    /// How the chosen media is laid out along the reel. Given keeps the order
    /// the caller handed them. Build opens on the strongest, holds the next
    /// strongest for the first section change, and climbs into it.
    order: u32 = @backingInt(Order.given),
    /// Transitions the planner may draw from, chosen on the pair of shots it
    /// joins and how hard the beat lands, rather than walked in a fixed
    /// order. Empty falls back to the fixed list above.
    palette: [max_transitions]u32 = @splat(0),
    palette_len: u32 = 0,
    /// The author's revision, as the dotted number they wrote. Two templates
    /// may share an id across releases; the version says which one is held.
    version: [max_version]u8 = @splat(0),

    pub fn idSlice(tpl: *const Template) []const u8 {
        return std.mem.sliceTo(&tpl.id, 0);
    }

    pub fn versionSlice(tpl: *const Template) []const u8 {
        return std.mem.sliceTo(&tpl.version, 0);
    }

    pub fn nameSlice(tpl: *const Template) []const u8 {
        return std.mem.sliceTo(&tpl.display_name, 0);
    }

    /// Beats the cut at `index` lasts.
    pub fn beatsAt(tpl: *const Template, index: usize) f32 {
        if (tpl.cadence_len == 0) return 2;
        return tpl.cadence[index % tpl.cadence_len];
    }

    /// The transition into a cut, chosen for the two shots it joins and how
    /// hard the beat lands. A hard beat takes a cut, two closes in a row want
    /// something that moves, and a wide after a close can afford a dissolve.
    /// Falls back to the fixed list when the template declares no palette.
    pub fn transitionFor(tpl: *const Template, index: usize, from_shot: u32, to_shot: u32, accent: f32) Choice {
        if (tpl.palette_len == 0) return tpl.transitionAt(index);
        const walked = tpl.transitionAt(index);
        // A beat that lands hard is a cut: nothing reads as on-the-beat like
        // no transition at all.
        if (accent >= 0.75) return .{ .kind = transition.hard_cut, .beats = 0 };
        var want = transition.hard_cut;
        const close = @backingInt(ShotKind.close);
        const wide = @backingInt(ShotKind.wide);
        if (from_shot == close and to_shot == close) {
            want = transition.byName("zoom") orelse transition.hard_cut;
        } else if (from_shot == close and to_shot == wide) {
            want = transition.byName("crossfade") orelse transition.hard_cut;
        } else if (accent <= 0.25) {
            want = transition.byName("crossfade") orelse transition.hard_cut;
        }
        // Only what the template actually offered.
        for (tpl.palette[0..tpl.palette_len]) |p| {
            if (p == want) return .{ .kind = want, .beats = walked.beats };
        }
        return .{ .kind = tpl.palette[index % tpl.palette_len], .beats = walked.beats };
    }

    /// The transition into the cut at `index`, and how long it takes in beats.
    pub fn transitionAt(tpl: *const Template, index: usize) Choice {
        if (tpl.transition_len == 0) return .{ .kind = transition.hard_cut, .beats = 0 };
        const at = index % tpl.transition_len;
        return .{ .kind = tpl.transitions[at], .beats = tpl.transition_beats[at] };
    }

    /// Whether a track's tempo and energy fall inside what this template was
    /// written for. A template that names no range takes anything.
    pub fn suitsMusic(tpl: *const Template, tempo_bpm: f32, energy: f32) bool {
        if (tpl.tempo_min > 0 and tempo_bpm < tpl.tempo_min) return false;
        if (tpl.tempo_max > 0 and tempo_bpm > tpl.tempo_max) return false;
        return energy >= tpl.energy_min and energy <= tpl.energy_max;
    }

    /// How well a tempo suits this template, 1 inside its range and falling
    /// off by how far outside it lies. Graded rather than pass-or-fail,
    /// because when nothing a caller offers is inside the range the nearest
    /// should still win.
    pub fn tempoFitness(tpl: *const Template, tempo_bpm: f32) f32 {
        if (tempo_bpm <= 0) return 0;
        var outside: f32 = 0;
        if (tpl.tempo_min > 0 and tempo_bpm < tpl.tempo_min) outside = std.math.log2(tpl.tempo_min / tempo_bpm);
        if (tpl.tempo_max > 0 and tempo_bpm > tpl.tempo_max) outside = std.math.log2(tempo_bpm / tpl.tempo_max);
        if (outside <= 0) return 1;
        // Half an octave out is already a different kind of song.
        const d = outside / 0.5;
        return @exp(-d * d);
    }

    /// The same for energy, which is already a 0 to 1 scale.
    pub fn energyFitness(tpl: *const Template, energy: f32) f32 {
        if (energy < tpl.energy_min) return std.math.clamp(1.0 - (tpl.energy_min - energy), 0, 1);
        if (energy > tpl.energy_max) return std.math.clamp(1.0 - (energy - tpl.energy_max), 0, 1);
        return 1;
    }
};

/// Why a template was refused. Static text, so refusing costs no allocation.
pub const Reason = []const u8;

pub const Parsed = union(enum) {
    ok: Template,
    fail: Reason,
};

fn copyName(dst: *[max_name]u8, text: []const u8) bool {
    if (text.len == 0 or text.len > max_name) return false;
    @memset(dst, 0);
    @memcpy(dst[0..text.len], text);
    return true;
}

fn jsonDepth(v: std.json.Value) usize {
    return switch (v) {
        .object => |o| blk: {
            var deepest: usize = 0;
            var it = o.iterator();
            while (it.next()) |e| deepest = @max(deepest, jsonDepth(e.value_ptr.*));
            break :blk deepest + 1;
        },
        .array => |a| blk: {
            var deepest: usize = 0;
            for (a.items) |e| deepest = @max(deepest, jsonDepth(e));
            break :blk deepest + 1;
        },
        else => 1,
    };
}

fn number(v: std.json.Value) ?f32 {
    const value: f32 = switch (v) {
        .integer => |i| @floatFromInt(i),
        .float => |f| @floatCast(f),
        else => return null,
    };
    if (!std.math.isFinite(value)) return null;
    return value;
}

/// A whole number inside a range, refused rather than clamped or wrapped. The
/// cast is where a document's number becomes the engine's, and an unchecked
/// one there is how a template nobody wrote becomes a template that parses.
fn whole(v: std.json.Value, low: u32, high: u32) ?u32 {
    const value = number(v) orelse return null;
    if (!(value >= @as(f32, @floatFromInt(low)) and value <= @as(f32, @floatFromInt(high)))) return null;
    if (value != @trunc(value)) return null;
    return @intFromFloat(value);
}

/// A number inside a range, refused rather than clamped: clamping accepts a
/// template nobody wrote and then cuts by it.
fn bounded(v: std.json.Value, low: f32, high: f32) ?f32 {
    const value = number(v) orelse return null;
    if (!(value >= low and value <= high)) return null;
    return value;
}

const template_members = [_][]const u8{
    "get",         "id",           "version",        "display_name", "cadence", "transitions",
    "palette",     "order",        "clips",          "photo_motion", "speed",   "start",
    "motion_amount", "music",
};
const transition_members = [_][]const u8{ "kind", "beats" };
const clips_members = [_][]const u8{ "min", "max" };
const music_members = [_][]const u8{ "tempo_min", "tempo_max", "energy_min", "energy_max" };

/// The first member this format does not define, so a misspelling is refused
/// rather than read as an absence and filled with a default.
fn unknownMember(object: std.json.ObjectMap, defined: []const []const u8) ?[]const u8 {
    var it = object.iterator();
    while (it.next()) |entry| {
        for (defined) |name| {
            if (std.mem.eql(u8, entry.key_ptr.*, name)) break;
        } else return entry.key_ptr.*;
    }
    return null;
}

/// Reads a template from its JSON. Malformed input yields a reason, never a
/// partly filled template and never a crash.
pub fn parse(gpa: std.mem.Allocator, source: []const u8) error{OutOfMemory}!Parsed {
    if (source.len == 0) return .{ .fail = "a template is empty" };
    if (source.len > max_bytes) return .{ .fail = "a template is larger than the format allows" };

    var parsed = std.json.parseFromSlice(std.json.Value, gpa, source, .{
        .duplicate_field_behavior = .@"error",
    }) catch {
        return .{ .fail = "a template is not valid json" };
    };
    defer parsed.deinit();
    if (jsonDepth(parsed.value) > max_depth) return .{ .fail = "a template nests deeper than the format allows" };
    if (parsed.value != .object) return .{ .fail = "a template's root is not an object" };
    const root = parsed.value.object;

    if (unknownMember(root, &template_members)) |_| return .{ .fail = "a template carries a member this format does not define" };

    const marker = root.get("get") orelse return .{ .fail = "a template carries no get version" };
    if (marker != .string or !std.mem.startsWith(u8, marker.string, "1.")) {
        return .{ .fail = "a template's get version is not one this engine reads" };
    }

    var tpl: Template = .{};
    const id = root.get("id") orelse return .{ .fail = "a template carries no id" };
    if (id != .string or !copyName(&tpl.id, id.string)) return .{ .fail = "a template's id is empty or too long" };
    const name = root.get("display_name") orelse id;
    if (name != .string or !copyName(&tpl.display_name, name.string)) return .{ .fail = "a template's display name is empty or too long" };

    if (root.get("cadence")) |c| {
        if (c != .array or c.array.items.len == 0) return .{ .fail = "a template's cadence is not a list of beats" };
        for (c.array.items) |item| {
            if (tpl.cadence_len >= max_cadence) return .{ .fail = "a template's cadence is longer than this engine holds" };
            const beats = number(item) orelse return .{ .fail = "a template's cadence holds something that is not a number" };
            // A cut shorter than a sixteenth of a beat is a flicker, and one
            // longer than eight bars is not a cut.
            if (!(beats >= 0.25 and beats <= 32.0)) return .{ .fail = "a template's cadence is outside a quarter beat to thirty-two" };
            tpl.cadence[tpl.cadence_len] = beats;
            tpl.cadence_len += 1;
        }
    } else return .{ .fail = "a template carries no cadence" };

    if (root.get("transitions")) |tv| {
        if (tv != .array) return .{ .fail = "a template's transitions are not a list" };
        for (tv.array.items) |item| {
            if (tpl.transition_len >= max_transitions) return .{ .fail = "a template has more transitions than this engine holds" };
            if (item != .object) return .{ .fail = "a template's transition is not an object" };
            if (unknownMember(item.object, &transition_members)) |_| return .{ .fail = "a template's transition carries a member this format does not define" };
            const kind_v = item.object.get("kind") orelse return .{ .fail = "a template's transition names no kind" };
            if (kind_v != .string) return .{ .fail = "a template's transition kind is not a name" };
            const kind = transition.byName(kind_v.string) orelse return .{ .fail = "a template names a transition this engine does not draw" };
            var beats: f32 = 0;
            if (item.object.get("beats")) |b| {
                beats = number(b) orelse return .{ .fail = "a template's transition length is not a number" };
                if (!(beats >= 0 and beats <= 8)) return .{ .fail = "a template's transition is longer than eight beats" };
            }
            tpl.transitions[tpl.transition_len] = kind;
            tpl.transition_beats[tpl.transition_len] = beats;
            tpl.transition_len += 1;
        }
    }
    if (tpl.transition_len == 0) {
        tpl.transitions[0] = transition.hard_cut;
        tpl.transition_len = 1;
    }

    if (root.get("clips")) |c| {
        if (c != .object) return .{ .fail = "a template's clip range is not an object" };
        if (unknownMember(c.object, &clips_members)) |_| return .{ .fail = "a template's clip range carries a member this format does not define" };
        if (c.object.get("min")) |v| tpl.min_clips = whole(v, 1, 4096) orelse return .{ .fail = "a template's least clip count is not a whole number in range" };
        if (c.object.get("max")) |v| tpl.max_clips = whole(v, 1, 4096) orelse return .{ .fail = "a template's most clip count is not a whole number in range" };
        if (tpl.max_clips < tpl.min_clips) return .{ .fail = "a template wants fewer clips at most than at least" };
    }

    if (root.get("photo_motion")) |v| {
        if (v != .string) return .{ .fail = "a template's photo motion is not a name" };
        const motion = PhotoMotion.fromName(v.string) orelse return .{ .fail = "a template names a photo motion this engine does not move" };
        tpl.photo_motion = @backingInt(motion);
    }
    if (root.get("order")) |v| {
        if (v != .string) return .{ .fail = "a template's order is not a name" };
        const order = Order.fromName(v.string) orelse return .{ .fail = "a template names an order this engine does not lay out" };
        tpl.order = @backingInt(order);
    }

    if (root.get("version")) |v| {
        if (v != .string) return .{ .fail = "a template's version is not a dotted number" };
        if (v.string.len == 0 or v.string.len >= max_version) return .{ .fail = "a template's version is longer than this engine holds" };
        for (v.string) |ch| {
            if (ch != '.' and (ch < '0' or ch > '9')) return .{ .fail = "a template's version is not a dotted number" };
        }
        @memcpy(tpl.version[0..v.string.len], v.string);
    }

    if (root.get("palette")) |pv| {
        if (pv != .array) return .{ .fail = "a template's palette is not a list" };
        for (pv.array.items) |item| {
            if (tpl.palette_len >= max_transitions) return .{ .fail = "a template's palette is larger than this engine holds" };
            if (item != .string) return .{ .fail = "a template's palette holds something that is not a name" };
            const kind = transition.byName(item.string) orelse return .{ .fail = "a template's palette names a transition this engine does not draw" };
            tpl.palette[tpl.palette_len] = kind;
            tpl.palette_len += 1;
        }
    }

    if (root.get("start")) |v| {
        if (v != .string) return .{ .fail = "a template's start is not a name" };
        const start = Start.fromName(v.string) orelse return .{ .fail = "a template names a start this engine does not find" };
        tpl.start = @backingInt(start);
    }
    if (root.get("motion_amount")) |v| {
        const amount = number(v) orelse return .{ .fail = "a template's motion amount is not a number" };
        if (!(amount >= 0 and amount <= 0.5)) return .{ .fail = "a template's motion amount is outside none to half the frame" };
        tpl.motion_amount = amount;
    }
    if (root.get("speed")) |v| {
        const speed = number(v) orelse return .{ .fail = "a template's speed is not a number" };
        if (!(speed >= 0.25 and speed <= 4.0)) return .{ .fail = "a template's speed is outside a quarter to four times" };
        tpl.speed = speed;
    }
    if (root.get("music")) |m| {
        if (m != .object) return .{ .fail = "a template's music preference is not an object" };
        if (unknownMember(m.object, &music_members)) |_| return .{ .fail = "a template's music preference carries a member this format does not define" };
        if (m.object.get("tempo_min")) |v| tpl.tempo_min = bounded(v, 0, 400) orelse return .{ .fail = "a template's least tempo is not a number from none to four hundred" };
        if (m.object.get("tempo_max")) |v| tpl.tempo_max = bounded(v, 0, 400) orelse return .{ .fail = "a template's most tempo is not a number from none to four hundred" };
        if (m.object.get("energy_min")) |v| tpl.energy_min = bounded(v, 0, 1) orelse return .{ .fail = "a template's least energy is not a number from none to one" };
        if (m.object.get("energy_max")) |v| tpl.energy_max = bounded(v, 0, 1) orelse return .{ .fail = "a template's most energy is not a number from none to one" };
        if (tpl.tempo_max > 0 and tpl.tempo_max < tpl.tempo_min) return .{ .fail = "a template wants a slower top tempo than its floor" };
        if (tpl.energy_max < tpl.energy_min) return .{ .fail = "a template wants less energy at most than at least" };
    }
    return .{ .ok = tpl };
}

/// The templates every build carries: the qualified catalogue beside this
/// file, so an engine with no authored content still cuts, and what it cuts
/// with is what the catalogue page lists and the suite proves.
pub const builtin_json = [_][]const u8{
    @embedFile("templates/analog-film.json"),
    @embedFile("templates/analog-super8.json"),
    @embedFile("templates/artistic-paint.json"),
    @embedFile("templates/audio-reactive-pulse.json"),
    @embedFile("templates/beat-sync-pop.json"),
    @embedFile("templates/celebration-party.json"),
    @embedFile("templates/cinematic-slow.json"),
    @embedFile("templates/cinematic-wide.json"),
    @embedFile("templates/collage-grid.json"),
    @embedFile("templates/depth-parallax.json"),
    @embedFile("templates/digital-glitch.json"),
    @embedFile("templates/digital-scan.json"),
    @embedFile("templates/editorial-feature.json"),
    @embedFile("templates/essentials-montage.json"),
    @embedFile("templates/essentials-soft.json"),
    @embedFile("templates/memories-year.json"),
    @embedFile("templates/optical-prism.json"),
    @embedFile("templates/paper-letters.json"),
    @embedFile("templates/paper-scrapbook.json"),
    @embedFile("templates/photobooth-strip.json"),
    @embedFile("templates/seasonal-winter.json"),
    @embedFile("templates/speed-ramp.json"),
    @embedFile("templates/storytelling-chapter.json"),
    @embedFile("templates/travel-recap.json"),
    @embedFile("templates/typography-titles.json"),
};

pub const builtin_count = builtin_json.len;

/// The built-in with this id, which is how a caller names the template it
/// means rather than an index into a catalogue that grows.
pub fn builtinByIdentity(gpa: std.mem.Allocator, id: []const u8) error{OutOfMemory}!?Template {
    for (0..builtin_count) |index| {
        const held = (try builtinAt(gpa, index)) orelse continue;
        if (std.mem.eql(u8, held.idSlice(), id)) return held;
    }
    return null;
}

/// The built-in at `index`, or null if there is none there or its file is
/// malformed, which a test catches before a build ships.
pub fn builtinAt(gpa: std.mem.Allocator, index: usize) error{OutOfMemory}!?Template {
    if (index >= builtin_count) return null;
    return switch (try parse(gpa, builtin_json[index])) {
        .ok => |tpl| tpl,
        .fail => null,
    };
}

/// Orders two dotted versions by their numbers rather than their text, so
/// 1.10.0 is past 1.9.0. A part that is missing counts as zero.
pub fn versionOrder(a: []const u8, b: []const u8) std.math.Order {
    var left = std.mem.splitScalar(u8, a, '.');
    var right = std.mem.splitScalar(u8, b, '.');
    while (true) {
        const l = left.next();
        const r = right.next();
        if (l == null and r == null) return .eq;
        const lv = std.fmt.parseUnsigned(u32, l orelse "0", 10) catch 0;
        const rv = std.fmt.parseUnsigned(u32, r orelse "0", 10) catch 0;
        if (lv != rv) return if (lv < rv) .lt else .gt;
    }
}

const t = std.testing;

test "every built-in template parses and reads back what its file says" {
    const gpa = t.allocator;
    var seen_beat_sync = false;
    for (0..builtin_count) |i| {
        const tpl = (try builtinAt(gpa, i)) orelse return error.BuiltinRefused;
        try t.expect(tpl.idSlice().len > 0);
        try t.expect(tpl.nameSlice().len > 0);
        try t.expect(tpl.cadence_len > 0);
        try t.expect(tpl.transition_len > 0);
        try t.expect(tpl.max_clips >= tpl.min_clips);
        // Every one of them states the music it suits and the clips it wants,
        // which is what makes a catalogue a set of choices rather than a list.
        try t.expect(tpl.tempo_max >= tpl.tempo_min);
        try t.expect(tpl.energy_max >= tpl.energy_min);
        if (std.mem.eql(u8, tpl.idSlice(), "goss.alpha.beat-sync-pop")) {
            seen_beat_sync = true;
            try t.expectEqualStrings("Beat Sync Pop", tpl.nameSlice());
            try t.expectEqual(@as(u32, 4), tpl.cadence_len);
            try t.expectEqual(@as(f32, 1), tpl.beatsAt(0));
            try t.expectEqual(@as(f32, 1), tpl.beatsAt(3));
            try t.expectEqual(transition.byName("flash").?, tpl.transitionAt(1).kind);
            try t.expectEqual(PhotoMotion.zoom_in, @as(PhotoMotion, @fromBackingInt(@intCast(tpl.photo_motion))));
            try t.expect(tpl.suitsMusic(130, 0.8));
            try t.expect(!tpl.suitsMusic(60, 0.8));
            try t.expect(!tpl.suitsMusic(130, 0.1));
            // Graded: in range is one, and the further out the lower.
            try t.expectEqual(@as(f32, 1.0), tpl.tempoFitness(130));
            try t.expect(tpl.tempoFitness(90) > tpl.tempoFitness(60));
            try t.expect(tpl.tempoFitness(60) > 0);
            try t.expectEqual(@as(f32, 0.0), tpl.tempoFitness(0));
            try t.expectEqual(@as(f32, 1.0), tpl.energyFitness(0.8));
            try t.expect(tpl.energyFitness(0.2) < 1.0);
        }
    }
    try t.expect(seen_beat_sync);
    try t.expectEqual(@as(?Template, null), try builtinAt(gpa, builtin_count));
}

test "no two built-in templates are the same template twice" {
    const gpa = t.allocator;
    for (0..builtin_count) |i| {
        const left = (try builtinAt(gpa, i)) orelse return error.BuiltinRefused;
        for (i + 1..builtin_count) |j| {
            const right = (try builtinAt(gpa, j)) orelse return error.BuiltinRefused;
            try t.expect(!std.mem.eql(u8, left.idSlice(), right.idSlice()));
        }
    }
}

test "a malformed template is refused with a reason and never half read" {
    const gpa = t.allocator;
    const cases = [_][]const u8{
        "",
        "not json",
        "[]",
        "{}",
        "{\"get\": \"9.0\", \"id\": \"x\", \"cadence\": [1]}",
        "{\"get\": \"1.0\", \"cadence\": [1]}",
        "{\"get\": \"1.0\", \"id\": \"x\"}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": []}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [0.01]}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [\"fast\"]}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [1], \"transitions\": [{\"kind\": \"melt\"}]}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [1], \"photo_motion\": \"spin\"}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [1], \"speed\": 99}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [1], \"motion_amount\": 2.0}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [1], \"clips\": {\"min\": 8, \"max\": 2}}",
        "{\"get\": \"1.0\", \"id\": \"x\", \"cadence\": [1], \"music\": {\"tempo_min\": 150, \"tempo_max\": 90}}",
    };
    for (cases) |source| {
        switch (try parse(gpa, source)) {
            .ok => {
                std.debug.print("template accepted what it should refuse: {s}\n", .{source});
                return error.AcceptedMalformed;
            },
            .fail => |reason| try t.expect(reason.len > 0),
        }
    }
}

test "a template bigger than the format allows is refused before it is read" {
    const gpa = t.allocator;
    const big = try gpa.alloc(u8, max_bytes + 1);
    defer gpa.free(big);
    @memset(big, ' ');
    try t.expect((try parse(gpa, big)) == .fail);
}

test "a minimal template takes the documented defaults" {
    const gpa = t.allocator;
    const r = try parse(gpa, "{\"get\": \"1.0\", \"id\": \"goss.template.bare\", \"cadence\": [2]}");
    const tpl = switch (r) {
        .ok => |v| v,
        .fail => |why| {
            std.debug.print("a minimal template was refused: {s}\n", .{why});
            return error.RefusedMinimal;
        },
    };
    try t.expectEqualStrings("goss.template.bare", tpl.idSlice());
    try t.expectEqualStrings("goss.template.bare", tpl.nameSlice());
    try t.expectEqual(transition.hard_cut, tpl.transitionAt(0).kind);
    try t.expectEqual(@as(f32, 1.0), tpl.speed);
    try t.expectEqual(Start.downbeat, @as(Start, @fromBackingInt(@intCast(tpl.start))));
    try t.expect(tpl.suitsMusic(200, 1.0));
}

test "the template holds the layout the boundary carries" {
    try t.expectEqual(@as(usize, 0), @offsetOf(Template, "id"));
    try t.expectEqual(@as(usize, 48), @offsetOf(Template, "display_name"));
    try t.expectEqual(@as(usize, 96), @offsetOf(Template, "cadence"));
    try t.expectEqual(@as(usize, 224), @offsetOf(Template, "cadence_len"));
    try t.expectEqual(@as(usize, 272), @offsetOf(Template, "order"));
    try t.expectEqual(@as(usize, 312), @offsetOf(Template, "version"));
    try t.expectEqual(@as(usize, 328), @sizeOf(Template));
}

test "a version is read as its numbers, not its text" {
    try t.expectEqual(std.math.Order.gt, versionOrder("1.10.0", "1.9.0"));
    try t.expectEqual(std.math.Order.eq, versionOrder("1.2", "1.2.0"));
    try t.expectEqual(std.math.Order.lt, versionOrder("0.9.9", "1.0.0"));
    const refused = try parse(t.allocator, "{\"get\":\"1.0\",\"id\":\"a.b\",\"version\":\"v2\"}");
    try t.expect(refused == .fail);
    const held = try parse(t.allocator, "{\"get\":\"1.0\",\"id\":\"a.b\",\"version\":\"2.3.4\",\"cadence\":[2]}");
    try t.expectEqualStrings("2.3.4", held.ok.versionSlice());
}

test "a template the engine cannot hold is refused, not quietly shortened" {
    var long_cadence: std.ArrayList(u8) = .empty;
    defer long_cadence.deinit(t.allocator);
    try long_cadence.appendSlice(t.allocator, "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[");
    for (0..max_cadence + 1) |index| {
        if (index > 0) try long_cadence.append(t.allocator, ',');
        try long_cadence.appendSlice(t.allocator, "1");
    }
    try long_cadence.appendSlice(t.allocator, "]}");
    try t.expect((try parse(t.allocator, long_cadence.items)) == .fail);

    // A cadence the engine does hold still parses, so the refusal is the
    // length and not the shape.
    try t.expect((try parse(t.allocator, "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[1,2]}")) == .ok);
}

test "a number that is not finite or not whole never reaches a field" {
    const nan = "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[1],\"motion_amount\":1e400}";
    try t.expect((try parse(t.allocator, nan)) == .fail);
    const fractional = "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[1],\"clips\":{\"min\":1.5,\"max\":4}}";
    try t.expect((try parse(t.allocator, fractional)) == .fail);
    const past_range = "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[1],\"clips\":{\"min\":1,\"max\":99999}}";
    try t.expect((try parse(t.allocator, past_range)) == .fail);
    const sound = "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[1],\"clips\":{\"min\":2,\"max\":8}}";
    try t.expect((try parse(t.allocator, sound)) == .ok);
}

/// The published edition this parser answers to. Its vectors live beside the
/// text in spec/ and run in spec/conformance.zig.
pub const edition = "get-1.0";

test "the template parser survives deterministic mutation fuzzing" {
    // A template is untrusted input from an authoring tool or a package, so
    // the parser must always return a value or a reason and never read past
    // what it was given.
    const base =
        \\{"get":"1.0","id":"org.goss.fuzz","version":"1.2.3","display_name":"Fuzz","cadence":[1,1,2],"transitions":[{"kind":"crossfade","beats":0.5}],"palette":["wipe"],"order":"build","clips":{"min":4,"max":12},"photo_motion":"zoom_in","motion_amount":0.2,"speed":1.5,"start":"section","music":{"tempo_min":90,"tempo_max":140,"energy_min":0.2,"energy_max":0.9}}
    ;
    var prng = std.Random.DefaultPrng.init(0x5851f42d4c957f2d);
    const rand = prng.random();
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(t.allocator);

    var round: usize = 0;
    while (round < 3000) : (round += 1) {
        buf.clearRetainingCapacity();
        try buf.appendSlice(t.allocator, base);
        var edits = 1 + rand.uintLessThan(usize, 6);
        while (edits > 0) : (edits -= 1) {
            if (buf.items.len == 0) break;
            switch (rand.uintLessThan(u8, 4)) {
                0 => buf.items[rand.uintLessThan(usize, buf.items.len)] = rand.int(u8),
                1 => try buf.insert(t.allocator, rand.uintLessThan(usize, buf.items.len), rand.int(u8)),
                2 => _ = buf.orderedRemove(rand.uintLessThan(usize, buf.items.len)),
                3 => buf.shrinkRetainingCapacity(rand.uintLessThan(usize, buf.items.len)),
                else => unreachable,
            }
        }
        const read = parse(t.allocator, buf.items) catch |err| switch (err) {
            error.OutOfMemory => continue,
        };
        switch (read) {
            .fail => {},
            .ok => |value| {
                // Whatever survives mutation still obeys the field bounds: a
                // parse that accepts is a parse that held every limit.
                var tpl = value;
                try t.expect(tpl.cadence_len > 0 and tpl.cadence_len <= max_cadence);
                try t.expect(tpl.transition_len > 0 and tpl.transition_len <= max_transitions);
                try t.expect(tpl.palette_len <= max_transitions);
                try t.expect(tpl.min_clips >= 1 and tpl.max_clips >= tpl.min_clips);
                try t.expect(tpl.idSlice().len > 0 and tpl.idSlice().len < max_name);
                try t.expect(std.math.isFinite(tpl.speed) and tpl.speed >= 0.25 and tpl.speed <= 4);
                try t.expect(std.math.isFinite(tpl.motion_amount) and tpl.motion_amount >= 0 and tpl.motion_amount <= 0.5);
                for (tpl.cadence[0..tpl.cadence_len]) |beats| {
                    try t.expect(beats >= 0.25 and beats <= 32);
                }
            },
        }
    }
}

test "a number past what a field holds is refused at the cast, not wrapped" {
    const gpa = t.allocator;
    // Every integer field goes through one checked cast, so the cases that
    // would wrap a u32 are refused by the same code that bounds the range.
    const cases = [_][]const u8{
        "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[2],\"clips\":{\"min\":4294967296}}",
        "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[2],\"clips\":{\"max\":1e30}}",
        "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[2],\"clips\":{\"min\":-1}}",
        "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[2],\"music\":{\"tempo_max\":1e40}}",
        "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[1e39]}",
        "{\"get\":\"1.0\",\"id\":\"a.b\",\"cadence\":[2],\"speed\":1e39}",
    };
    for (cases) |source| {
        const read = try parse(gpa, source);
        try t.expect(read == .fail);
    }
}
