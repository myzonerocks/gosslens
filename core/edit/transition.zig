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

/// How a transition draws, as data rather than as code. A new transition is a
/// new recipe, so the registry grows without the C ABI or any SDK changing.
pub const Behaviour = enum(u8) {
    /// The frame either has changed or has not.
    cut = 0,
    /// Both frames in place, mixed by progress.
    mix = 1,
    /// A hard edge sweeping across at an angle.
    wipe = 2,
    /// Both frames moving, the incoming one pushing the outgoing one off.
    slide = 3,
    /// Both frames scaling about the centre.
    zoom = 4,
    /// A colour thrown over the swap, peaking halfway.
    flash = 5,
};

/// The parameters a behaviour reads. A wipe's angle, a slide's direction, a
/// zoom's reach and a flash's colour are the whole of what distinguishes one
/// named transition from another of the same shape.
pub const Recipe = struct {
    behaviour: Behaviour = .cut,
    /// Turns of a full circle: 0 sweeps left to right, 0.25 top to bottom.
    angle: f32 = 0,
    /// How far a zoom pushes, as a fraction of the frame.
    reach: f32 = 0.3,
    /// What a flash throws over the result.
    color: [3]f32 = .{ 1, 1, 1 },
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
    recipe: Recipe = .{},
};

/// The most transitions a host may add on top of the built-in ones. Named
/// rather than unbounded, because a registry a document indexes into is state
/// every consumer shares.
pub const max_registered: usize = 64;

pub const otio_cut = "SMPTE_Cut";
pub const otio_dissolve = "SMPTE_Dissolve";
pub const otio_custom = "Custom";

pub const registry = [_]Descriptor{
    .{ .name = "cut", .otio_type = otio_cut, .overlaps = false, .recipe = .{ .behaviour = .cut } },
    .{ .name = "crossfade", .otio_type = otio_dissolve, .recipe = .{ .behaviour = .mix } },
    .{ .name = "wipe", .otio_type = otio_custom, .recipe = .{ .behaviour = .wipe } },
    .{ .name = "slide", .otio_type = otio_custom, .recipe = .{ .behaviour = .slide } },
    .{ .name = "flash", .otio_type = otio_custom, .recipe = .{ .behaviour = .flash } },
    .{ .name = "zoom", .otio_type = otio_custom, .recipe = .{ .behaviour = .zoom } },
};

/// Transitions a host added at run time, each named and each drawn by its own
/// recipe. The names are copied into fixed fields so the registry owns them.
var registered: [max_registered]Descriptor = @splat(.{ .name = "", .otio_type = otio_custom });
var registered_names: [max_registered][max_name]u8 = @splat(@splat(0));
var registered_types: [max_registered][max_name]u8 = @splat(@splat(0));
var registered_count: usize = 0;

pub const max_name: usize = 48;

pub const RegisterError = error{ NameTaken, NameTooLong, Full };

/// Adds a transition by name and recipe. A name already in the registry is
/// refused rather than shadowed: two transitions answering one name is a
/// lookup nobody can predict.
pub fn register(name: []const u8, otio_type: []const u8, overlaps_both: bool, recipe: Recipe) RegisterError!u32 {
    if (name.len == 0 or name.len >= max_name or otio_type.len >= max_name) return error.NameTooLong;
    if (byName(name) != null) return error.NameTaken;
    if (registered_count >= max_registered) return error.Full;

    const slot = registered_count;
    @memcpy(registered_names[slot][0..name.len], name);
    registered_names[slot][name.len] = 0;
    const held_type = if (otio_type.len == 0) otio_custom else otio_type;
    @memcpy(registered_types[slot][0..held_type.len], held_type);
    registered_types[slot][held_type.len] = 0;
    registered[slot] = .{
        .name = std.mem.sliceTo(&registered_names[slot], 0),
        .otio_type = std.mem.sliceTo(&registered_types[slot], 0),
        .overlaps = overlaps_both,
        .recipe = recipe,
    };
    registered_count += 1;
    return @intCast(registry.len + slot);
}

/// Forgets every transition a host added, which is what closing an engine
/// does. The built-in ones are not forgettable.
pub fn forgetRegistered() void {
    registered_count = 0;
}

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
    const recipe = entry.recipe;
    // The sweep axis, so one behaviour covers a wipe or a slide in any
    // direction rather than one named function per direction.
    const turns = recipe.angle * std.math.tau;
    const axis: [2]f32 = .{ @cos(turns), @sin(turns) };
    const along = uv[0] * axis[0] + uv[1] * axis[1];
    const reach = std.math.clamp(recipe.reach, 0, 1);

    return switch (recipe.behaviour) {
        .cut => .{ .from_uv = uv, .to_uv = uv, .mix = if (p >= 0.5) 1 else 0 },
        .mix => .{ .from_uv = uv, .to_uv = uv, .mix = p },
        // A hard edge: neither frame moves and a point belongs wholly to one.
        .wipe => .{ .from_uv = uv, .to_uv = uv, .mix = if (p > 0 and along <= p) 1 else 0 },
        // Both frames move along the axis, the incoming one pushing the
        // outgoing one off.
        .slide => .{
            .from_uv = .{ uv[0] + p * axis[0], uv[1] + p * axis[1] },
            .to_uv = .{ uv[0] - (1 - p) * axis[0], uv[1] - (1 - p) * axis[1] },
            .mix = if (p > 0 and along >= 1 - p) 1 else 0,
        },
        // The outgoing frame pushes in while the incoming one settles out of
        // being too close, so the join reads as one continuous move.
        .zoom => .{
            .from_uv = scaleAbout(uv, 1 - reach * p),
            .to_uv = scaleAbout(uv, 1 - reach * (1 - p)),
            .mix = p,
        },
        // The swap happens behind the colour, so neither frame is ever seen
        // dissolving into the other.
        .flash => .{
            .from_uv = uv,
            .to_uv = uv,
            .mix = if (p >= 0.5) 1 else 0,
            .flash = 1 - @abs(2 * p - 1),
        },
    };
}

/// What a flash throws over the join, which is white unless a recipe says
/// otherwise.
pub fn flashColor(id: u32) [3]f32 {
    const entry = at(id) orelse return .{ 1, 1, 1 };
    return entry.recipe.color;
}

/// The cut, which is what a plan falls back to and what a first cut always is.
pub const hard_cut: u32 = 0;

pub fn count() u32 {
    return @intCast(registry.len + registered_count);
}

pub fn at(id: u32) ?Descriptor {
    if (id < registry.len) return registry[id];
    const slot = id - registry.len;
    if (slot >= registered_count) return null;
    return registered[slot];
}

pub fn byName(name: []const u8) ?u32 {
    for (registry, 0..) |entry, index| {
        if (std.mem.eql(u8, entry.name, name)) return @intCast(index);
    }
    for (registered[0..registered_count], 0..) |entry, index| {
        if (std.mem.eql(u8, entry.name, name)) return @intCast(registry.len + index);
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

test "a transition a host adds draws by its own recipe" {
    defer forgetRegistered();
    const builtin = count();
    const down = try register("wipe.down", otio_custom, true, .{ .behaviour = .wipe, .angle = 0.25 });
    try t.expectEqual(builtin, down);
    try t.expectEqual(builtin + 1, count());
    try t.expectEqualStrings("wipe.down", nameOf(down));
    try t.expectEqual(down, byName("wipe.down").?);

    // Sweeping down hands the top over first, where the left-to-right wipe
    // hands the left over first: one behaviour, two transitions.
    try t.expectEqual(@as(f32, 1), sample(down, .{ 0.9, 0.25 }, 0.5).mix);
    try t.expectEqual(@as(f32, 0), sample(down, .{ 0.1, 0.75 }, 0.5).mix);
    const across = byName("wipe").?;
    try t.expectEqual(@as(f32, 0), sample(across, .{ 0.9, 0.25 }, 0.5).mix);

    // Endpoints hold for a registered transition exactly as for a built-in.
    try t.expectEqual(@as(f32, 0), sample(down, .{ 0.5, 0.5 }, 0).mix);
    try t.expectEqual(@as(f32, 1), sample(down, .{ 0.5, 0.5 }, 1).mix);

    // A name already registered is refused, and so is one past the field.
    try t.expectError(error.NameTaken, register("wipe.down", otio_custom, true, .{}));
    try t.expectError(error.NameTaken, register("cut", otio_custom, true, .{}));
    try t.expectError(error.NameTooLong, register("", otio_custom, true, .{}));

    // A flash carries its own colour rather than always throwing white.
    const amber = try register("flash.amber", otio_custom, true, .{ .behaviour = .flash, .color = .{ 1, 0.7, 0.2 } });
    try t.expectEqual(@as(f32, 0.7), flashColor(amber)[1]);
    try t.expectEqual(@as(f32, 1), flashColor(byName("flash").?)[0]);
}

test "the registry fills and says so rather than overwriting" {
    defer forgetRegistered();
    var buffer: [16]u8 = undefined;
    for (0..max_registered) |index| {
        const name = try std.fmt.bufPrint(&buffer, "extra.{d}", .{index});
        _ = try register(name, otio_custom, true, .{ .behaviour = .mix });
    }
    try t.expectError(error.Full, register("one.too.many", otio_custom, true, .{}));
}
