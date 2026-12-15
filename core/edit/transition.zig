//! How one cut gives way to the next. A template
//! and a document both name a transition; the number is an index into this
//! table and belongs to no contract outside the engine.

const std = @import("std");

const t = std.testing;

/// Where the behaviour comes from, so a caller can tell what the engine draws
/// itself from what an imported shader draws.
pub const Source = enum {
    native,
    gl_transition_v1,
};

pub const Descriptor = struct {
    /// The stable identity. A document, a template and a package all carry
    /// this, and it never changes once published.
    name: []const u8,
    /// What an OpenTimelineIO document calls it. Anything the published
    /// vocabulary does not name is Custom, with the name carried in metadata.
    otio_type: []const u8,
    source: Source = .native,
    /// Whether the two clips either side overlap for its duration. A cut does
    /// not, so a plan that treats every transition as an overlap loses time.
    overlaps: bool = true,
};

pub const otio_cut = "SMPTE_Cut";
pub const otio_dissolve = "SMPTE_Dissolve";
pub const otio_custom = "Custom";

pub const registry = [_]Descriptor{
    .{ .name = "cut", .otio_type = otio_cut, .overlaps = false },
    .{ .name = "crossfade", .otio_type = otio_dissolve },
    .{ .name = "wipe", .otio_type = otio_custom },
    .{ .name = "slide", .otio_type = otio_custom },
    .{ .name = "flash", .otio_type = otio_custom },
    .{ .name = "zoom", .otio_type = otio_custom },
};

/// What a transition reads and writes at one pixel and one instant, which is
/// the GL Transition v1 contract expressed without a GPU: where each frame is
/// sampled, how much of the incoming frame shows, and how much white is thrown
/// over the result.
pub const Sample = struct {
    /// Where the outgoing frame is read, in uv.
    from_uv: [2]f32,
    /// Where the incoming frame is read, in uv.
    to_uv: [2]f32,
    /// How much of the incoming frame shows, 0 to 1.
    mix: f32,
    /// White thrown over the blended result, 0 to 1.
    flash: f32 = 0,
};

/// How far the zoom transition pushes, as a fraction of the frame. Shared by
/// both sides so the outgoing frame's push in and the incoming frame's settle
/// out are the same distance.
const zoom_reach: f32 = 0.3;

fn scaleAbout(uv: [2]f32, factor: f32) [2]f32 {
    return .{ 0.5 + (uv[0] - 0.5) * factor, 0.5 + (uv[1] - 0.5) * factor };
}

/// What the transition draws at `uv` when it is `progress` of the way through.
/// Progress 0 MUST resolve to the outgoing frame untouched and 1 to the
/// incoming frame untouched, which is what makes a join seamless at both ends;
/// the vectors beside the published edition hold every kind to it.
pub fn sample(id: u32, uv: [2]f32, progress: f32) Sample {
    const p = std.math.clamp(progress, 0, 1);
    const entry = at(id) orelse return .{ .from_uv = uv, .to_uv = uv, .mix = if (p >= 1) 1 else 0 };
    if (std.mem.eql(u8, entry.name, "crossfade")) {
        return .{ .from_uv = uv, .to_uv = uv, .mix = p };
    } else if (std.mem.eql(u8, entry.name, "wipe")) {
        // A hard edge sweeping left to right: neither frame moves, and a pixel
        // belongs wholly to one of them.
        return .{ .from_uv = uv, .to_uv = uv, .mix = if (p > 0 and uv[0] <= p) 1 else 0 };
    } else if (std.mem.eql(u8, entry.name, "slide")) {
        // The incoming frame pushes the outgoing one off: both move, and the
        // seam is where the incoming frame's left edge has reached.
        return .{
            .from_uv = .{ uv[0] + p, uv[1] },
            .to_uv = .{ uv[0] - (1 - p), uv[1] },
            .mix = if (p > 0 and uv[0] >= 1 - p) 1 else 0,
        };
    } else if (std.mem.eql(u8, entry.name, "flash")) {
        // White peaks halfway and the swap happens behind it, so neither frame
        // is ever seen dissolving into the other.
        return .{
            .from_uv = uv,
            .to_uv = uv,
            .mix = if (p >= 0.5) 1 else 0,
            .flash = 1 - @abs(2 * p - 1),
        };
    } else if (std.mem.eql(u8, entry.name, "zoom")) {
        // The outgoing frame pushes in while the incoming one settles out of
        // being too close, so the join reads as one continuous move.
        return .{
            .from_uv = scaleAbout(uv, 1 - zoom_reach * p),
            .to_uv = scaleAbout(uv, 1 - zoom_reach * (1 - p)),
            .mix = p,
        };
    }
    // A cut has no middle: the frame either has changed or has not.
    return .{ .from_uv = uv, .to_uv = uv, .mix = if (p >= 0.5) 1 else 0 };
}

/// The cut, which is what a plan falls back to and what a first cut always is.
pub const hard_cut: u32 = 0;

pub fn count() u32 {
    return registry.len;
}

pub fn at(id: u32) ?Descriptor {
    if (id >= registry.len) return null;
    return registry[id];
}

pub fn byName(name: []const u8) ?u32 {
    for (registry, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.name, name)) return @intCast(index);
    }
    return null;
}

pub fn nameOf(id: u32) []const u8 {
    const entry = at(id) orelse return "";
    return entry.name;
}

pub fn overlaps(id: u32) bool {
    const entry = at(id) orelse return false;
    return entry.overlaps;
}

/// The id a document's transition_type names, where the published vocabulary
/// names one at all. Custom carries its name in metadata instead.
pub fn fromOtioType(otio_type: []const u8) ?u32 {
    if (std.mem.eql(u8, otio_type, otio_custom)) return null;
    for (registry, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.otio_type, otio_type)) return @intCast(index);
    }
    return null;
}

test "a transition is found by its own name and by what a document calls it" {
    try t.expectEqual(hard_cut, byName("cut").?);
    try t.expectEqualStrings("crossfade", nameOf(byName("crossfade").?));
    try t.expectEqual(byName("crossfade").?, fromOtioType(otio_dissolve).?);
    try t.expectEqual(hard_cut, fromOtioType(otio_cut).?);
    try t.expect(byName("no-such-transition") == null);
    try t.expect(at(count()) == null);
    try t.expectEqualStrings("", nameOf(count()));

    // Custom names many behaviours, so it resolves to none of them: the name
    // in metadata decides, not the document's type.
    try t.expect(fromOtioType(otio_custom) == null);

    // A cut takes no time from its neighbours and every other transition does.
    try t.expect(!overlaps(hard_cut));
    try t.expect(overlaps(byName("wipe").?));
}
