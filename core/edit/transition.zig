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
