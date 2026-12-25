//! Reads a Universal Scene Description stage in its text form and composes
//! it: the layers it stacks, the prims it defines and the arcs between them in
//! the published strength order (local, inherits, variants, references,
//! payloads, specializes). What this does not carry it names.

const std = @import("std");
const usdc = @import("usdc.zig");

pub const Error = error{ OutOfMemory, Malformed };

/// The most prims one stage may hold here. A stage past this is a scene for a
/// tool that streams it, not for a reader that holds it all.
pub const max_prims: usize = 4096;

/// How deep one stage may reach through other layers: a reference inside a
/// sublayer inside a reference is composed; a chain longer than this is named
/// rather than followed, which is also what stops a cycle.
pub const max_arc_depth: usize = 8;

/// A layer another layer may name: the path it is named by and its text.
pub const Layer = struct {
    name: []const u8,
    source: []const u8,
};

/// What a prim is, as this reader carries it. A type outside this set is named
/// rather than read as something it is not.
pub const PrimKind = enum {
    xform,
    mesh,
    camera,
    light,
    scope,
    material,
    skeleton,

    fn fromName(name: []const u8) ?PrimKind {
        if (std.mem.eql(u8, name, "Xform") or std.mem.eql(u8, name, "SkelRoot")) return .xform;
        if (std.mem.eql(u8, name, "Skeleton")) return .skeleton;
        if (std.mem.eql(u8, name, "Mesh")) return .mesh;
        if (std.mem.eql(u8, name, "Camera")) return .camera;
        if (std.mem.eql(u8, name, "Scope")) return .scope;
        if (std.mem.eql(u8, name, "Material")) return .material;
        if (std.mem.endsWith(u8, name, "Light")) return .light;
        return null;
    }
};

/// What a camera prim states, in the schema's own units: millimetres for the
/// focal length and apertures, scene units for the clipping range and focus.
pub const Camera = struct {
    focal_length: f32 = 50,
    horizontal_aperture: f32 = 20.955,
    vertical_aperture: f32 = 15.2908,
    clip_near: f32 = 1,
    clip_far: f32 = 1_000_000,
    f_stop: f32 = 0,
    focus_distance: f32 = 0,
    orthographic: bool = false,

    pub fn values(self: Camera) [8]f32 {
        return .{ self.focal_length, self.horizontal_aperture, self.vertical_aperture, self.clip_near, self.clip_far, self.f_stop, self.focus_distance, if (self.orthographic) 1 else 0 };
    }
};

/// What a light prim states: its shape by the schema's type, its intensity
/// and exposure, its colour, its radius and, for a shaped light, its cone.
pub const LightShape = enum(u8) { sphere, distant, rect, disk, dome, cylinder, other };

pub const Light = struct {
    shape: LightShape = .other,
    intensity: f32 = 1,
    exposure: f32 = 0,
    color: [3]f32 = .{ 1, 1, 1 },
    radius: f32 = 0.5,
    cone_angle: f32 = 180,

    pub fn fromType(name: []const u8) LightShape {
        if (std.mem.eql(u8, name, "SphereLight")) return .sphere;
        if (std.mem.eql(u8, name, "DistantLight")) return .distant;
        if (std.mem.eql(u8, name, "RectLight")) return .rect;
        if (std.mem.eql(u8, name, "DiskLight")) return .disk;
        if (std.mem.eql(u8, name, "DomeLight")) return .dome;
        if (std.mem.eql(u8, name, "CylinderLight")) return .cylinder;
        return .other;
    }

    pub fn values(self: Light) [8]f32 {
        return .{ @floatFromInt(@backingInt(self.shape)), self.intensity, self.exposure, self.color[0], self.color[1], self.color[2], self.radius, self.cone_angle };
    }
};

/// One prim: its path in the stage, what it is, the transform it carries, and
/// what it points at.
pub const Prim = struct {
    path: []const u8,
    kind: PrimKind,
    /// The type the stage names, in its own words, so a stage written back
    /// says what was read rather than the nearest kind.
    type_name: []const u8 = "",
    /// The local transform, as the stage's own ops compose it. A stage that
    /// states none leaves this the identity.
    transform: [16]f64 = identity,
    /// How many points and faces a mesh states, which is what a reader needs
    /// to size what it will build.
    points: u32 = 0,
    faces: u32 = 0,
    /// The mesh itself, where the stage carries it: the points in the prim's
    /// own space, how many corners each face has, and which point each corner
    /// is. A reader that only counted these could not build the geometry.
    point_values: []const f32 = &.{},
    face_counts: []const u32 = &.{},
    face_indices: []const u32 = &.{},
    /// What a camera or a light states, where the prim is one.
    camera: ?Camera = null,
    light: ?Light = null,
    /// A skeleton's joints by path, with the rest and bind transform of each,
    /// sixteen numbers a joint; a skinned mesh's joint indices and weights,
    /// so many per point, and the skeleton it binds to.
    joints: []const []const u8 = &.{},
    rest_transforms: []const f32 = &.{},
    bind_transforms: []const f32 = &.{},
    joint_indices: []const u32 = &.{},
    joint_weights: []const f32 = &.{},
    influences: u32 = 0,
    skeleton: []const u8 = "",
    /// The layer or asset this prim references, where it states one, and the
    /// one it defers until something asks for it.
    reference: []const u8 = "",
    payload: []const u8 = "",
    /// The material bound to this prim, by the path the stage gives it.
    material: []const u8 = "",
    /// What the prim is for and whether it is drawn: a guide or a proxy is
    /// carried but not rendered, and an invisible prim is not drawn at all.
    purpose: []const u8 = "default",
    visible: bool = true,
    /// Whether the stage asks for this prim to be drawn as instances of one
    /// another, which is how a stage states a crowd without repeating it.
    instanceable: bool = false,
    /// Which variant set this prim carries and which variant the stage picks,
    /// where it states one.
    variant_set: []const u8 = "",
    variant: []const u8 = "",
};

pub const Stage = struct {
    /// The stage's own up axis and metres per unit, which decide what a
    /// coordinate means.
    up_axis: []const u8 = "Y",
    metres_per_unit: f64 = 1,
    /// The prim the stage names as its default, where it names one.
    default_prim: []const u8 = "",
    prims: []const Prim = &.{},
    /// How many layers the stage composed, the root included.
    layers: u32 = 1,
    /// What the stage held that this reader does not carry.
    diagnostics: []const []const u8 = &.{},
};

const identity: [16]f64 = .{
    1, 0, 0, 0,
    0, 1, 0, 0,
    0, 0, 1, 0,
    0, 0, 0, 1,
};

/// An arc to another prim: the layer it lives in, empty for this one, and the
/// prim path, empty for that layer's default prim.
const Arc = struct {
    asset: []const u8 = "",
    prim: []const u8 = "",
};

/// A prim's opinions as one layer states them. Every field is optional so a
/// stronger layer's word over a weaker one is a merge, never an overwrite.
const Spec = struct {
    path: []const u8,
    /// Whether any layer defines the prim; an over alone is not a prim.
    defined: bool = false,
    /// A class prim is a source for inherits and specializes, never drawn.
    class: bool = false,
    kind: ?PrimKind = null,
    type_name: ?[]const u8 = null,
    camera: ?Camera = null,
    light: ?Light = null,
    joints: ?[]const []const u8 = null,
    rest_transforms: ?[]const f32 = null,
    bind_transforms: ?[]const f32 = null,
    joint_indices: ?[]const u32 = null,
    joint_weights: ?[]const f32 = null,
    influences: ?u32 = null,
    skeleton: ?[]const u8 = null,
    transform: ?[16]f64 = null,
    point_values: ?[]const f32 = null,
    face_counts: ?[]const u32 = null,
    face_indices: ?[]const u32 = null,
    reference: ?Arc = null,
    payload: ?Arc = null,
    inherits: ?[]const u8 = null,
    specializes: ?[]const u8 = null,
    material: ?[]const u8 = null,
    purpose: ?[]const u8 = null,
    visible: ?bool = null,
    instanceable: ?bool = null,
    variant_set: ?[]const u8 = null,
    variant: ?[]const u8 = null,

    /// Takes every opinion this spec lacks from a weaker one.
    fn takeWeaker(self: *Spec, other: Spec) void {
        self.defined = self.defined or other.defined;
        if (self.kind == null) self.kind = other.kind;
        if (self.type_name == null) self.type_name = other.type_name;
        if (self.camera == null) self.camera = other.camera;
        if (self.light == null) self.light = other.light;
        if (self.joints == null) self.joints = other.joints;
        if (self.rest_transforms == null) self.rest_transforms = other.rest_transforms;
        if (self.bind_transforms == null) self.bind_transforms = other.bind_transforms;
        if (self.joint_indices == null) self.joint_indices = other.joint_indices;
        if (self.joint_weights == null) self.joint_weights = other.joint_weights;
        if (self.influences == null) self.influences = other.influences;
        if (self.skeleton == null) self.skeleton = other.skeleton;
        if (self.transform == null) self.transform = other.transform;
        if (self.point_values == null) self.point_values = other.point_values;
        if (self.face_counts == null) self.face_counts = other.face_counts;
        if (self.face_indices == null) self.face_indices = other.face_indices;
        if (self.reference == null) self.reference = other.reference;
        if (self.payload == null) self.payload = other.payload;
        if (self.inherits == null) self.inherits = other.inherits;
        if (self.specializes == null) self.specializes = other.specializes;
        if (self.material == null) self.material = other.material;
        if (self.purpose == null) self.purpose = other.purpose;
        if (self.visible == null) self.visible = other.visible;
        if (self.instanceable == null) self.instanceable = other.instanceable;
        if (self.variant_set == null) self.variant_set = other.variant_set;
        if (self.variant == null) self.variant = other.variant;
    }

    /// The same opinions spoken at another path, which is what an arc does.
    fn rebased(self: Spec, path: []const u8) Spec {
        var out = self;
        out.path = path;
        out.class = false;
        // An arc carries what the source says, never where the source itself
        // points next: the arcs are resolved at the source, once.
        out.reference = null;
        out.payload = null;
        out.inherits = null;
        out.specializes = null;
        return out;
    }
};

/// Opinions a layer states inside one variant of one set on one prim, held
/// apart until the stage's selection says which variant speaks.
const VariantSpec = struct {
    set: []const u8,
    value: []const u8,
    spec: Spec,
};

/// One layer as parsed: its metadata, the layers it stacks under itself, and
/// what its prims say.
const Parsed = struct {
    up_axis: ?[]const u8 = null,
    metres_per_unit: ?f64 = null,
    default_prim: ?[]const u8 = null,
    sublayers: []const []const u8 = &.{},
    specs: []Spec = &.{},
    variants: []VariantSpec = &.{},
};

const Specs = std.StringArrayHashMapUnmanaged(Spec);

fn quoted(text: []const u8) ?[]const u8 {
    const open = std.mem.indexOfScalar(u8, text, '"') orelse return null;
    const rest = text[open + 1 ..];
    const close = std.mem.indexOfScalar(u8, rest, '"') orelse return null;
    return rest[0..close];
}

/// The prim path a line names, between the format's own angle brackets.
fn bracketed(text: []const u8) ?[]const u8 {
    const open = std.mem.indexOfScalar(u8, text, '<') orelse return null;
    const rest = text[open + 1 ..];
    const close = std.mem.indexOfScalar(u8, rest, '>') orelse return null;
    return rest[0..close];
}

/// The name a line gives its value: everything before the equals sign, the
/// type and any list operation included, or the whole line without one.
fn attribute(line: []const u8) []const u8 {
    const at = std.mem.indexOfScalar(u8, line, '=') orelse return line;
    return std.mem.trim(u8, line[0..at], " \t");
}

/// The asset path a line names, between the format's own at-signs.
fn asset(line: []const u8) ?[]const u8 {
    const at = std.mem.indexOfScalar(u8, line, '@') orelse return null;
    const rest = line[at + 1 ..];
    const close = std.mem.indexOfScalar(u8, rest, '@') orelse return null;
    if (close == 0) return null;
    return rest[0..close];
}

/// An arc as a line states it: an asset, a prim path, or both.
fn arcOf(line: []const u8) ?Arc {
    const held_asset = asset(line);
    const held_prim = bracketed(line);
    if (held_asset == null and held_prim == null) return null;
    return .{ .asset = held_asset orelse "", .prim = held_prim orelse "" };
}

/// The numbers on a line, in order, so a vector or a matrix reads as what it
/// is rather than through a parser of its own.
fn numbers(text: []const u8, out: []f64) usize {
    var written: usize = 0;
    var at: usize = 0;
    while (at < text.len and written < out.len) {
        while (at < text.len and !(std.ascii.isDigit(text[at]) or text[at] == '-' or text[at] == '+' or text[at] == '.')) at += 1;
        if (at >= text.len) break;
        var end = at;
        while (end < text.len and (std.ascii.isDigit(text[end]) or text[end] == '-' or text[end] == '+' or text[end] == '.' or text[end] == 'e' or text[end] == 'E')) end += 1;
        out[written] = std.fmt.parseFloat(f64, text[at..end]) catch {
            at = end;
            continue;
        };
        written += 1;
        at = end;
    }
    return written;
}

fn multiply(a: [16]f64, b: [16]f64) [16]f64 {
    var out: [16]f64 = @splat(0);
    for (0..4) |row| {
        for (0..4) |column| {
            var sum: f64 = 0;
            for (0..4) |k| sum += a[row * 4 + k] * b[k * 4 + column];
            out[row * 4 + column] = sum;
        }
    }
    return out;
}

/// What a line opens: a prim, a variant set, one variant of it, or a block
/// this reader walks through without reading.
const Block = union(enum) {
    prim: usize,
    variant_set: []const u8,
    variant: []const u8,
    plain,
};

/// Reads one layer's text into what its prims say, variants held apart.
fn parseLayer(arena: std.mem.Allocator, source: []const u8, diagnostics: *std.ArrayList([]const u8)) Error!Parsed {
    if (std.mem.startsWith(u8, source, usdc.magic)) return parseCrate(arena, source, diagnostics);
    if (!std.mem.startsWith(u8, std.mem.trimStart(u8, source, " \t\r\n"), "#usda")) return error.Malformed;

    var out: Parsed = .{};
    var specs: std.ArrayList(Spec) = .empty;
    var variants: std.ArrayList(VariantSpec) = .empty;
    var sublayers: std.ArrayList([]const u8) = .empty;
    var blocks: std.ArrayList(Block) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    // A prim opened by its def line and not yet braced: its metadata lines
    // come between the two, and its own brace must not open a second block.
    var awaiting_brace = false;
    var in_sublayers = false;
    var in_selection = false;

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or std.mem.startsWith(u8, line, "#")) continue;
        const rhs = if (std.mem.indexOfScalar(u8, line, '=')) |at| line[at + 1 ..] else line;

        if (in_sublayers) {
            var rest = line;
            while (asset(rest)) |held| {
                try sublayers.append(arena, try arena.dupe(u8, held));
                const at = std.mem.indexOf(u8, rest, held).? + held.len + 1;
                rest = if (at < rest.len) rest[at..] else "";
            }
            if (std.mem.indexOfScalar(u8, line, ']') != null) in_sublayers = false;
            continue;
        }
        if (blocks.items.len == 0 and std.mem.startsWith(u8, line, "subLayers")) {
            in_sublayers = std.mem.indexOfScalar(u8, line, ']') == null;
            var rest = rhs;
            while (asset(rest)) |held| {
                try sublayers.append(arena, try arena.dupe(u8, held));
                const at = std.mem.indexOf(u8, rest, held).? + held.len + 1;
                rest = if (at < rest.len) rest[at..] else "";
            }
            continue;
        }
        if (blocks.items.len == 0 and std.mem.startsWith(u8, line, "upAxis")) {
            if (quoted(line)) |held| out.up_axis = try arena.dupe(u8, held);
            continue;
        }
        if (blocks.items.len == 0 and std.mem.startsWith(u8, line, "metersPerUnit")) {
            var held: [1]f64 = undefined;
            if (numbers(rhs, &held) == 1) out.metres_per_unit = held[0];
            continue;
        }
        if (blocks.items.len == 0 and std.mem.startsWith(u8, line, "defaultPrim")) {
            if (quoted(line)) |held| out.default_prim = try arena.dupe(u8, held);
            continue;
        }

        const is_def = std.mem.startsWith(u8, line, "def ");
        const is_over = std.mem.startsWith(u8, line, "over ");
        const is_class = std.mem.startsWith(u8, line, "class ");
        if (is_def or is_over or is_class) {
            const name = quoted(line) orelse continue;
            const head_len: usize = if (is_def) "def ".len else if (is_over) "over ".len else "class ".len;
            const type_end = std.mem.indexOfScalar(u8, line, '"') orelse line.len;
            const type_text = std.mem.trim(u8, line[head_len..type_end], " \t");
            const kind = PrimKind.fromName(type_text);
            if (is_def and kind == null and type_text.len > 0) {
                try diagnostics.append(arena, try std.fmt.allocPrint(arena, "prim type {s}", .{type_text}));
            }
            try names.append(arena, try arena.dupe(u8, name));
            var path: std.ArrayList(u8) = .empty;
            for (names.items) |part| {
                try path.append(arena, '/');
                try path.appendSlice(arena, part);
            }
            try specs.append(arena, .{ .path = try path.toOwnedSlice(arena), .defined = is_def, .class = is_class, .kind = kind, .type_name = try arena.dupe(u8, type_text) });
            try blocks.append(arena, .{ .prim = specs.items.len - 1 });
            awaiting_brace = std.mem.indexOfScalar(u8, line, '{') == null;
            continue;
        }

        if (std.mem.startsWith(u8, line, "variantSet ")) {
            const set = quoted(line) orelse continue;
            try blocks.append(arena, .{ .variant_set = try arena.dupe(u8, set) });
            awaiting_brace = std.mem.indexOfScalar(u8, line, '{') == null;
            continue;
        }

        const opens = std.mem.indexOfScalar(u8, line, '{') != null;
        const closes = std.mem.indexOfScalar(u8, line, '}') != null;
        if (opens and !closes) {
            // The prim's own brace stands alone; any other brace opens a block
            // of its own, the selection dictionary or a variant among them.
            if (awaiting_brace and line[0] == '{') {
                awaiting_brace = false;
            } else if (blocks.items.len > 0 and blocks.items[blocks.items.len - 1] == .variant_set and line[0] == '"') {
                try blocks.append(arena, .{ .variant = try arena.dupe(u8, quoted(line) orelse "") });
            } else {
                in_selection = std.mem.startsWith(u8, line, "variants");
                try blocks.append(arena, .plain);
            }
            continue;
        }
        if (closes and !opens) {
            if (blocks.items.len == 0) continue;
            switch (blocks.pop().?) {
                .prim => {
                    if (names.items.len > 0) _ = names.pop();
                },
                .plain => in_selection = false,
                else => {},
            }
            continue;
        }

        // The spec this line speaks for: the innermost variant's, else the
        // innermost prim's. A line outside any prim is stage metadata.
        var prim_index: ?usize = null;
        var variant_of: ?struct { set: []const u8, value: []const u8 } = null;
        var i = blocks.items.len;
        while (i > 0) {
            i -= 1;
            switch (blocks.items[i]) {
                .prim => |index| {
                    prim_index = index;
                    break;
                },
                .variant => |value| if (variant_of == null) {
                    var j = i;
                    while (j > 0) {
                        j -= 1;
                        if (blocks.items[j] == .variant_set) {
                            variant_of = .{ .set = blocks.items[j].variant_set, .value = value };
                            break;
                        }
                    }
                },
                else => {},
            }
        }
        const index = prim_index orelse continue;
        var held: *Spec = &specs.items[index];
        if (variant_of) |of| {
            var found: ?*Spec = null;
            for (variants.items) |*variant| {
                if (std.mem.eql(u8, variant.spec.path, specs.items[index].path) and std.mem.eql(u8, variant.set, of.set) and std.mem.eql(u8, variant.value, of.value)) found = &variant.spec;
            }
            if (found == null) {
                try variants.append(arena, .{ .set = of.set, .value = of.value, .spec = .{ .path = specs.items[index].path } });
                found = &variants.items[variants.items.len - 1].spec;
            }
            held = found.?;
        }

        // Inside the selection dictionary a line names a set and its pick.
        if (in_selection) {
            if (quoted(line)) |pick| {
                const set_start = std.mem.lastIndexOfScalar(u8, std.mem.trim(u8, line[0 .. std.mem.indexOfScalar(u8, line, '=') orelse 0], " \t"), ' ');
                const set_text = if (set_start) |at| std.mem.trim(u8, line[at + 1 .. std.mem.indexOfScalar(u8, line, '=') orelse at + 1], " \t") else "";
                if (set_text.len > 0) {
                    if (held.variant_set != null and !std.mem.eql(u8, held.variant_set.?, set_text)) {
                        try diagnostics.append(arena, try std.fmt.allocPrint(arena, "a second variant set on {s}: {s}", .{ held.path, set_text }));
                    } else {
                        held.variant_set = try arena.dupe(u8, set_text);
                        held.variant = try arena.dupe(u8, pick);
                    }
                }
            }
            continue;
        }

        // The attribute a line sets is the name before its equals sign; a value
        // that happens to spell an arc's name is never read as the arc.
        const attr = attribute(line);
        // Ops are listed in the order they apply to a point, so each new op
        // stands to the left of what came before: a translate after a scale
        // leaves the translation unscaled.
        if (std.mem.indexOf(u8, attr, "xformOp:transform") != null) {
            var values: [16]f64 = @splat(0);
            if (numbers(rhs, &values) == 16) held.transform = values;
        } else if (std.mem.indexOf(u8, attr, "xformOp:translate") != null) {
            var values: [3]f64 = @splat(0);
            if (numbers(rhs, &values) == 3) {
                held.transform = multiply(.{
                    1,         0,         0,         0,
                    0,         1,         0,         0,
                    0,         0,         1,         0,
                    values[0], values[1], values[2], 1,
                }, held.transform orelse identity);
            }
        } else if (std.mem.indexOf(u8, attr, "xformOp:scale") != null) {
            var values: [3]f64 = @splat(0);
            if (numbers(rhs, &values) == 3) {
                held.transform = multiply(.{
                    values[0], 0,         0,         0,
                    0,         values[1], 0,         0,
                    0,         0,         values[2], 0,
                    0,         0,         0,         1,
                }, held.transform orelse identity);
            }
        } else if (std.mem.indexOf(u8, attr, "xformOp:orient") != null) {
            var values: [4]f64 = @splat(0);
            // The stage writes a quaternion real part first, which is the
            // order the format states rather than the order a matrix wants.
            if (numbers(rhs, &values) == 4) held.transform = multiply(fromQuaternion(values[0], values[1], values[2], values[3]), held.transform orelse identity);
        } else if (std.mem.indexOf(u8, attr, "xformOp:rotateXYZ") != null) {
            var values: [3]f64 = @splat(0);
            if (numbers(rhs, &values) == 3) held.transform = multiply(fromEuler(values[0], values[1], values[2]), held.transform orelse identity);
        } else if (std.mem.indexOf(u8, attr, "xformOp:rotateX") != null) {
            var values: [1]f64 = @splat(0);
            if (numbers(rhs, &values) == 1) held.transform = multiply(fromEuler(values[0], 0, 0), held.transform orelse identity);
        } else if (std.mem.indexOf(u8, attr, "xformOp:rotateY") != null) {
            var values: [1]f64 = @splat(0);
            if (numbers(rhs, &values) == 1) held.transform = multiply(fromEuler(0, values[0], 0), held.transform orelse identity);
        } else if (std.mem.indexOf(u8, attr, "xformOp:rotateZ") != null) {
            var values: [1]f64 = @splat(0);
            if (numbers(rhs, &values) == 1) held.transform = multiply(fromEuler(0, 0, values[0]), held.transform orelse identity);
        } else if (cameraAttribute(attr, rhs, line, &held.camera) or lightAttribute(attr, rhs, line, &held.light)) {
            // Read into the camera or the light the prim is.
        } else if (std.mem.indexOf(u8, attr, "primvars:skel:jointIndices") != null) {
            held.joint_indices = try wholeNumbers(arena, line);
            if (elementSize(line)) |n| held.influences = n;
        } else if (std.mem.indexOf(u8, attr, "primvars:skel:jointWeights") != null) {
            held.joint_weights = try realNumbers(arena, line);
            if (elementSize(line)) |n| held.influences = n;
        } else if (std.mem.indexOf(u8, attr, "skel:skeleton") != null) {
            if (bracketed(line)) |skeleton| held.skeleton = try arena.dupe(u8, skeleton);
        } else if (std.mem.indexOf(u8, attr, "restTransforms") != null) {
            held.rest_transforms = try realNumbers(arena, line);
        } else if (std.mem.indexOf(u8, attr, "bindTransforms") != null) {
            held.bind_transforms = try realNumbers(arena, line);
        } else if (std.mem.indexOf(u8, attr, "token[] joints") != null) {
            held.joints = try quotedList(arena, rhs);
        } else if (std.mem.indexOf(u8, attr, "faceVertexCounts") != null) {
            held.face_counts = try wholeNumbers(arena, line);
        } else if (std.mem.indexOf(u8, attr, "faceVertexIndices") != null) {
            held.face_indices = try wholeNumbers(arena, line);
        } else if (std.mem.indexOf(u8, attr, "point3f[] points") != null) {
            held.point_values = try realNumbers(arena, line);
        } else if (std.mem.endsWith(u8, attr, "references")) {
            if (arcOf(line)) |arc| held.reference = arc;
        } else if (std.mem.endsWith(u8, attr, "payload")) {
            if (arcOf(line)) |arc| held.payload = arc;
        } else if (std.mem.endsWith(u8, attr, "inherits")) {
            if (bracketed(line)) |class_path| held.inherits = try arena.dupe(u8, class_path);
        } else if (std.mem.endsWith(u8, attr, "specializes")) {
            if (bracketed(line)) |base_path| held.specializes = try arena.dupe(u8, base_path);
        } else if (std.mem.indexOf(u8, attr, "material:binding") != null) {
            if (bracketed(line)) |material| held.material = try arena.dupe(u8, material);
        } else if (std.mem.endsWith(u8, attr, "purpose")) {
            if (quoted(line)) |held_text| held.purpose = try arena.dupe(u8, held_text);
        } else if (std.mem.endsWith(u8, attr, "visibility")) {
            if (quoted(line)) |held_text| held.visible = !std.mem.eql(u8, held_text, "invisible");
        } else if (std.mem.indexOf(u8, attr, "instanceable") != null) {
            held.instanceable = std.mem.indexOf(u8, rhs, "true") != null;
        } else if (std.mem.startsWith(u8, line, "variants = ") or std.mem.indexOf(u8, line, "string variantName") != null) {
            // A selection on one line: variants = { string shading = "red" }.
            if (quoted(line)) |pick| {
                if (std.mem.indexOf(u8, line, "string ")) |at| {
                    const after = line[at + "string ".len ..];
                    const end = std.mem.indexOfAny(u8, after, " =") orelse after.len;
                    held.variant_set = try arena.dupe(u8, after[0..end]);
                }
                held.variant = try arena.dupe(u8, pick);
            }
        }
    }

    out.sublayers = try sublayers.toOwnedSlice(arena);
    out.specs = try specs.toOwnedSlice(arena);
    out.variants = try variants.toOwnedSlice(arena);
    return out;
}

/// The layer a name resolves to among the ones provided: the whole name, or
/// its last path part, so a stage written beside its layers reads them.
fn find(layers: []const Layer, name: []const u8) ?Layer {
    for (layers) |layer| if (std.mem.eql(u8, layer.name, name)) return layer;
    const base = if (std.mem.lastIndexOfScalar(u8, name, '/')) |at| name[at + 1 ..] else name;
    for (layers) |layer| {
        const layer_base = if (std.mem.lastIndexOfScalar(u8, layer.name, '/')) |at| layer.name[at + 1 ..] else layer.name;
        if (std.mem.eql(u8, layer_base, base)) return layer;
    }
    return null;
}

/// Everything one layer stack says: the merged specs in the order they first
/// appear, strongest layer first, and the stack's own metadata.
const Composed = struct {
    specs: Specs = .empty,
    up_axis: ?[]const u8 = null,
    metres_per_unit: ?f64 = null,
    default_prim: ?[]const u8 = null,
    layers: u32 = 0,
};

const Context = struct {
    arena: std.mem.Allocator,
    layers: []const Layer,
    diagnostics: *std.ArrayList([]const u8),
};

/// Parses a layer and the layers it stacks, depth first and strongest first,
/// merging each one's specs beneath what stronger layers already said.
fn stack(ctx: Context, layer: Layer, into: *Composed, depth: usize) Error!void {
    if (depth >= max_arc_depth) {
        try ctx.diagnostics.append(ctx.arena, try std.fmt.allocPrint(ctx.arena, "layers nested past {d}: {s}", .{ max_arc_depth, layer.name }));
        return;
    }
    const parsed = try parseLayer(ctx.arena, layer.source, ctx.diagnostics);
    into.layers += 1;
    if (into.up_axis == null) into.up_axis = parsed.up_axis;
    if (into.metres_per_unit == null) into.metres_per_unit = parsed.metres_per_unit;
    if (into.default_prim == null) into.default_prim = parsed.default_prim;
    for (parsed.specs) |spec| {
        if (into.specs.getPtr(spec.path)) |held| {
            held.takeWeaker(spec);
        } else {
            try into.specs.put(ctx.arena, spec.path, spec);
        }
    }
    // A variant speaks only where the stack selects it, and beneath local
    // and inherited opinions; it is kept beside the prim until then.
    for (parsed.variants) |variant| {
        const key = try std.fmt.allocPrint(ctx.arena, "{s}{{{s}={s}}}", .{ variant.spec.path, variant.set, variant.value });
        if (into.specs.getPtr(key)) |held| {
            held.takeWeaker(variant.spec);
        } else {
            try into.specs.put(ctx.arena, key, variant.spec);
        }
    }
    for (parsed.sublayers) |name| {
        const sub = find(ctx.layers, name) orelse {
            try ctx.diagnostics.append(ctx.arena, try std.fmt.allocPrint(ctx.arena, "a layer this stage names is not provided: {s}", .{name}));
            continue;
        };
        try stack(ctx, sub, into, depth + 1);
    }
}

/// Speaks a source prim's subtree at another path, beneath what is there.
fn graft(ctx: Context, into: *Specs, source: *const Specs, source_path: []const u8, target_path: []const u8) Error!void {
    var it = source.iterator();
    while (it.next()) |entry| {
        const path = entry.key_ptr.*;
        if (std.mem.indexOfScalar(u8, path, '{') != null) continue;
        if (!std.mem.eql(u8, path, source_path) and !(std.mem.startsWith(u8, path, source_path) and path.len > source_path.len and path[source_path.len] == '/')) continue;
        const rebased_path = try std.fmt.allocPrint(ctx.arena, "{s}{s}", .{ target_path, path[source_path.len..] });
        const spoken = entry.value_ptr.rebased(rebased_path);
        if (into.getPtr(rebased_path)) |held| {
            held.takeWeaker(spoken);
        } else {
            try into.put(ctx.arena, rebased_path, spoken);
        }
    }
}

/// Resolves one arc on one prim: the source stack, the source prim, the graft.
fn follow(ctx: Context, into: *Specs, target_path: []const u8, arc: Arc, depth: usize, what: []const u8) Error!void {
    if (arc.asset.len == 0) {
        const source_path = if (arc.prim.len > 0) arc.prim else return;
        try graft(ctx, into, into, source_path, target_path);
        return;
    }
    const layer = find(ctx.layers, arc.asset) orelse {
        try ctx.diagnostics.append(ctx.arena, try std.fmt.allocPrint(ctx.arena, "a layer this {s} names is not provided: {s}", .{ what, arc.asset }));
        return;
    };
    var source = try composeSpecs(ctx, layer, depth + 1);
    const source_path = if (arc.prim.len > 0) arc.prim else if (source.default_prim) |name| try std.fmt.allocPrint(ctx.arena, "/{s}", .{name}) else {
        try ctx.diagnostics.append(ctx.arena, try std.fmt.allocPrint(ctx.arena, "a {s} to {s} names no prim and the layer has no default", .{ what, arc.asset }));
        return;
    };
    try graft(ctx, into, &source.specs, source_path, target_path);
}

/// Composes one layer stack and resolves every arc in the published strength
/// order, so what a prim says is local first, then inherited, then its chosen
/// variant, then referenced, then paid, then specialized.
fn composeSpecs(ctx: Context, root: Layer, depth: usize) Error!Composed {
    var out: Composed = .{};
    if (depth >= max_arc_depth) {
        try ctx.diagnostics.append(ctx.arena, try std.fmt.allocPrint(ctx.arena, "arcs nested past {d}: {s}", .{ max_arc_depth, root.name }));
        return out;
    }
    try stack(ctx, root, &out, depth);

    // The paths as the stack first spoke them: arcs add paths beneath these.
    var paths: std.ArrayList([]const u8) = .empty;
    for (out.specs.keys()) |path| if (std.mem.indexOfScalar(u8, path, '{') == null) try paths.append(ctx.arena, path);

    for (paths.items) |path| if (out.specs.get(path)) |spec| if (spec.inherits) |class_path| try graft(ctx, &out.specs, &out.specs, class_path, path);
    for (paths.items) |path| if (out.specs.get(path)) |spec| if (spec.variant_set) |set| if (spec.variant) |value| {
        const key = try std.fmt.allocPrint(ctx.arena, "{s}{{{s}={s}}}", .{ path, set, value });
        if (out.specs.get(key)) |chosen| {
            out.specs.getPtr(path).?.takeWeaker(chosen);
        } else {
            try ctx.diagnostics.append(ctx.arena, try std.fmt.allocPrint(ctx.arena, "{s} selects {s} of {s}, which no layer states", .{ path, value, set }));
        }
    };
    for (paths.items) |path| if (out.specs.get(path)) |spec| if (spec.reference) |arc| try follow(ctx, &out.specs, path, arc, depth, "reference");
    for (paths.items) |path| if (out.specs.get(path)) |spec| if (spec.payload) |arc| try follow(ctx, &out.specs, path, arc, depth, "payload");
    for (paths.items) |path| if (out.specs.get(path)) |spec| if (spec.specializes) |base_path| try graft(ctx, &out.specs, &out.specs, base_path, path);
    return out;
}

/// Whether any prim above this path is a class, whose subtree is abstract.
fn underClass(specs: *const Specs, path: []const u8) bool {
    var end = path.len;
    while (std.mem.lastIndexOfScalar(u8, path[0..end], '/')) |at| {
        if (at == 0) return false;
        if (specs.get(path[0..at])) |above| if (above.class) return true;
        end = at;
    }
    return false;
}

/// Reads the stage. Every slice points into the source or into the arena the
/// caller passed, so nothing here outlives what the caller owns.
pub fn read(arena: std.mem.Allocator, source: []const u8) Error!Stage {
    return compose(arena, .{ .name = "", .source = source }, &.{});
}

/// Reads the stage with the layers it may name: sublayers under it and the
/// layers its references and payloads point at. A layer it names and is not
/// given is a diagnostic, never a guess.
pub fn compose(arena: std.mem.Allocator, root_in: Layer, layers_in: []const Layer) Error!Stage {
    var diagnostics: std.ArrayList([]const u8) = .empty;
    // A package is its layers: the first stage file inside is the root and
    // the rest stand beside the layers the caller brought, by their names.
    var root = root_in;
    var layers = layers_in;
    if (std.mem.startsWith(u8, root.source, "PK\x03\x04")) {
        const inside = try unpack(arena, root.source, &diagnostics);
        var first: ?Layer = null;
        for (inside) |one| if (first == null and isStageName(one.name)) {
            first = one;
        };
        root = first orelse return error.Malformed;
        const all = try arena.alloc(Layer, inside.len + layers_in.len);
        @memcpy(all[0..inside.len], inside);
        @memcpy(all[inside.len..], layers_in);
        layers = all;
    }
    const ctx: Context = .{ .arena = arena, .layers = layers, .diagnostics = &diagnostics };
    var composed = try composeSpecs(ctx, root, 0);

    var out: Stage = .{ .layers = composed.layers };
    if (composed.up_axis) |held| out.up_axis = held;
    if (composed.metres_per_unit) |held| out.metres_per_unit = held;
    if (composed.default_prim) |held| out.default_prim = held;

    var prims: std.ArrayList(Prim) = .empty;
    var it = composed.specs.iterator();
    while (it.next()) |entry| {
        const spec = entry.value_ptr.*;
        if (std.mem.indexOfScalar(u8, entry.key_ptr.*, '{') != null) continue;
        if (spec.class or underClass(&composed.specs, spec.path)) continue;
        if (!spec.defined) {
            try diagnostics.append(arena, try std.fmt.allocPrint(arena, "an over with nothing under it: {s}", .{spec.path}));
            continue;
        }
        const kind = spec.kind orelse {
            try diagnostics.append(arena, try std.fmt.allocPrint(arena, "prim type none stated: {s}", .{spec.path}));
            continue;
        };
        if (prims.items.len >= max_prims) return error.Malformed;
        const point_values = spec.point_values orelse &.{};
        const face_counts = spec.face_counts orelse &.{};
        try prims.append(arena, .{
            .path = spec.path,
            .kind = kind,
            .type_name = spec.type_name orelse "",
            .camera = if (kind == .camera) (spec.camera orelse Camera{}) else null,
            .light = if (kind == .light) lightOf(spec) else null,
            .joints = spec.joints orelse &.{},
            .rest_transforms = spec.rest_transforms orelse &.{},
            .bind_transforms = spec.bind_transforms orelse &.{},
            .joint_indices = spec.joint_indices orelse &.{},
            .joint_weights = spec.joint_weights orelse &.{},
            .influences = spec.influences orelse influencesOf(spec),
            .skeleton = spec.skeleton orelse "",
            .transform = spec.transform orelse identity,
            .points = @intCast(point_values.len / 3),
            .faces = @intCast(face_counts.len),
            .point_values = point_values,
            .face_counts = face_counts,
            .face_indices = spec.face_indices orelse &.{},
            .reference = if (spec.reference) |arc| arc.asset else "",
            .payload = if (spec.payload) |arc| arc.asset else "",
            .material = spec.material orelse "",
            .purpose = spec.purpose orelse "default",
            .visible = spec.visible orelse true,
            .instanceable = spec.instanceable orelse false,
            .variant_set = spec.variant_set orelse "",
            .variant = spec.variant orelse "",
        });
    }

    out.prims = try prims.toOwnedSlice(arena);
    out.diagnostics = try diagnostics.toOwnedSlice(arena);
    return out;
}

fn isStageName(name: []const u8) bool {
    return std.mem.endsWith(u8, name, ".usd") or std.mem.endsWith(u8, name, ".usda") or std.mem.endsWith(u8, name, ".usdc");
}

/// The files of a package, as the archive stores them: each stored entry by
/// its name, read off its local header. An entry packed another way is
/// named and left, since the package format asks for none.
fn unpack(arena: std.mem.Allocator, bytes: []const u8, diagnostics: *std.ArrayList([]const u8)) Error![]Layer {
    var out: std.ArrayList(Layer) = .empty;
    var at: usize = 0;
    while (at + 30 <= bytes.len and std.mem.readInt(u32, bytes[at..][0..4], .little) == 0x04034b50) {
        const flags = std.mem.readInt(u16, bytes[at + 6 ..][0..2], .little);
        const method = std.mem.readInt(u16, bytes[at + 8 ..][0..2], .little);
        const packed_len: usize = std.mem.readInt(u32, bytes[at + 18 ..][0..4], .little);
        const name_len: usize = std.mem.readInt(u16, bytes[at + 26 ..][0..2], .little);
        const extra_len: usize = std.mem.readInt(u16, bytes[at + 28 ..][0..2], .little);
        const name_at = at + 30;
        if (name_at + name_len + extra_len > bytes.len) return error.Malformed;
        const name = bytes[name_at .. name_at + name_len];
        const data_at = name_at + name_len + extra_len;
        if (flags & 8 != 0 or data_at + packed_len > bytes.len) return error.Malformed;
        if (method == 0) {
            try out.append(arena, .{ .name = name, .source = bytes[data_at .. data_at + packed_len] });
        } else {
            try diagnostics.append(arena, try std.fmt.allocPrint(arena, "a packed entry the package format does not allow: {s}", .{name}));
        }
        at = data_at + packed_len;
        if (out.items.len > 4096) return error.Malformed;
    }
    if (out.items.len == 0) return error.Malformed;
    return out.toOwnedSlice(arena);
}

/// One transform op a crate prim carries, kept until the order says when it applies.
const CrateOp = struct { name: []const u8, matrix: [16]f64 };

/// Reads a binary crate layer into the same specs the text reader makes, so
/// the two compose as one.
fn parseCrate(arena: std.mem.Allocator, bytes: []const u8, diagnostics: *std.ArrayList([]const u8)) Error!Parsed {
    const crate = usdc.read(arena, bytes) catch return error.Malformed;
    var out: Parsed = .{};
    var held: Specs = .empty;
    var ops: std.StringArrayHashMapUnmanaged(std.ArrayList(CrateOp)) = .empty;
    var orders: std.StringArrayHashMapUnmanaged([]const []const u8) = .empty;
    for (crate.specs) |spec| {
        switch (spec.spec_type) {
            .pseudo_root => {
                if (spec.field("upAxis")) |rep| out.up_axis = crate.text(rep) catch null;
                if (spec.field("metersPerUnit")) |rep| out.metres_per_unit = crate.real(rep) catch null;
                if (spec.field("defaultPrim")) |rep| out.default_prim = crate.text(rep) catch null;
                if (spec.field("subLayers")) |rep| out.sublayers = crate.stringList(arena, rep) catch &.{};
            },
            .prim, .variant => {
                const entry = try held.getOrPut(arena, spec.path);
                if (!entry.found_existing) entry.value_ptr.* = .{ .path = spec.path };
                const prim = entry.value_ptr;
                if (spec.field("specifier")) |rep| {
                    const specifier = crate.integer(rep) catch 1;
                    prim.defined = specifier == 0;
                    prim.class = specifier == 2;
                }
                if (spec.spec_type == .variant) prim.defined = true;
                if (spec.field("typeName")) |rep| if (crate.text(rep)) |name| {
                    prim.type_name = name;
                    prim.kind = PrimKind.fromName(name);
                    if (prim.kind == .light) {
                        var light = prim.light orelse Light{};
                        light.shape = Light.fromType(name);
                        prim.light = light;
                    }
                    if (prim.defined and prim.kind == null and name.len > 0) try diagnostics.append(arena, try std.fmt.allocPrint(arena, "prim type {s}", .{name}));
                } else |_| {};
                if (spec.field("references")) |rep| if (crate.arcs(arena, rep)) |arcs| {
                    if (arcs.len > 0) prim.reference = .{ .asset = arcs[0].asset, .prim = if (std.mem.eql(u8, arcs[0].prim, "/")) "" else arcs[0].prim };
                } else |_| {};
                if (spec.field("payload")) |rep| if (crate.arcs(arena, rep)) |arcs| {
                    if (arcs.len > 0) prim.payload = .{ .asset = arcs[0].asset, .prim = if (std.mem.eql(u8, arcs[0].prim, "/")) "" else arcs[0].prim };
                } else |_| {};
                if (spec.field("inheritPaths")) |rep| if (crate.pathList(arena, rep)) |paths| {
                    if (paths.len > 0) prim.inherits = paths[0];
                } else |_| {};
                if (spec.field("specializes")) |rep| if (crate.pathList(arena, rep)) |paths| {
                    if (paths.len > 0) prim.specializes = paths[0];
                } else |_| {};
                if (spec.field("instanceable")) |rep| prim.instanceable = crate.boolean(rep) catch null;
                if (spec.field("variantSelection")) |rep| if (crate.selections(arena, rep)) |picks| {
                    if (picks.len > 0) {
                        prim.variant_set = picks[0][0];
                        prim.variant = picks[0][1];
                    }
                } else |_| {};
            },
            .attribute, .relationship => {
                const dot = std.mem.lastIndexOfScalar(u8, spec.path, '.') orelse continue;
                const parent = spec.path[0..dot];
                const name = spec.path[dot + 1 ..];
                const entry = try held.getOrPut(arena, parent);
                if (!entry.found_existing) entry.value_ptr.* = .{ .path = parent };
                const prim = entry.value_ptr;
                const rep = spec.field(if (spec.spec_type == .attribute) "default" else "targetPaths") orelse continue;
                if (std.mem.eql(u8, name, "points")) {
                    prim.point_values = crate.floats(arena, rep) catch null;
                } else if (std.mem.eql(u8, name, "faceVertexCounts") or std.mem.eql(u8, name, "faceVertexIndices")) {
                    const whole = crate.ints(arena, rep) catch continue;
                    const list = try arena.alloc(u32, whole.len);
                    for (whole, 0..) |one, i| list[i] = if (one < 0) 0 else @intCast(one);
                    if (name[10] == 'C') prim.face_counts = list else prim.face_indices = list;
                } else if (std.mem.eql(u8, name, "xformOpOrder")) {
                    try orders.put(arena, parent, crate.tokenList(arena, rep) catch continue);
                } else if (std.mem.startsWith(u8, name, "xformOp:")) {
                    const op = name["xformOp:".len..];
                    var matrix: ?[16]f64 = null;
                    if (std.mem.startsWith(u8, op, "transform")) {
                        matrix = crate.matrix4(rep) catch null;
                    } else if (std.mem.startsWith(u8, op, "translate")) {
                        if (crate.vec3(rep)) |v| matrix = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, v[0], v[1], v[2], 1 } else |_| {}
                    } else if (std.mem.startsWith(u8, op, "scale")) {
                        if (crate.vec3(rep)) |v| matrix = .{ v[0], 0, 0, 0, 0, v[1], 0, 0, 0, 0, v[2], 0, 0, 0, 0, 1 } else |_| {}
                    } else if (std.mem.startsWith(u8, op, "rotateXYZ")) {
                        if (crate.vec3(rep)) |v| matrix = fromEuler(v[0], v[1], v[2]) else |_| {}
                    } else if (std.mem.startsWith(u8, op, "rotateX")) {
                        if (crate.real(rep)) |v| matrix = fromEuler(v, 0, 0) else |_| {}
                    } else if (std.mem.startsWith(u8, op, "rotateY")) {
                        if (crate.real(rep)) |v| matrix = fromEuler(0, v, 0) else |_| {}
                    } else if (std.mem.startsWith(u8, op, "rotateZ")) {
                        if (crate.real(rep)) |v| matrix = fromEuler(0, 0, v) else |_| {}
                    } else if (std.mem.startsWith(u8, op, "orient")) {
                        // A quaternion lies in memory imaginary first, real last.
                        if (crate.quat(rep)) |q| matrix = fromQuaternion(q[3], q[0], q[1], q[2]) else |_| {}
                    }
                    if (matrix) |m| {
                        const slot = try ops.getOrPut(arena, parent);
                        if (!slot.found_existing) slot.value_ptr.* = .empty;
                        try slot.value_ptr.append(arena, .{ .name = name, .matrix = m });
                    }
                } else if (std.mem.startsWith(u8, name, "inputs:") or std.mem.eql(u8, name, "focalLength") or std.mem.eql(u8, name, "horizontalAperture") or std.mem.eql(u8, name, "verticalAperture") or std.mem.eql(u8, name, "clippingRange") or std.mem.eql(u8, name, "fStop") or std.mem.eql(u8, name, "focusDistance") or std.mem.eql(u8, name, "projection")) {
                    var one: [3]f64 = .{ 0, 0, 0 };
                    var count: usize = 0;
                    if (crate.real(rep)) |v| {
                        one[0] = v;
                        count = 1;
                    } else |_| if (crate.vec3(rep)) |v| {
                        one = v;
                        count = 3;
                    } else |_| if (crate.vec2(rep)) |v| {
                        one[0] = v[0];
                        one[1] = v[1];
                        count = 2;
                    } else |_| {}
                    const word = crate.text(rep) catch "";
                    cameraValue(name, one, count, word, &prim.camera);
                    lightValue(name, one, count, &prim.light);
                } else if (std.mem.eql(u8, name, "primvars:skel:jointIndices")) {
                    const whole = crate.ints(arena, rep) catch continue;
                    const list = try arena.alloc(u32, whole.len);
                    for (whole, 0..) |one, i| list[i] = if (one < 0) 0 else @intCast(one);
                    prim.joint_indices = list;
                    if (spec.field("elementSize")) |size| prim.influences = @intCast(@max(crate.integer(size) catch 0, 0));
                } else if (std.mem.eql(u8, name, "primvars:skel:jointWeights")) {
                    prim.joint_weights = crate.floats(arena, rep) catch null;
                    if (spec.field("elementSize")) |size| prim.influences = @intCast(@max(crate.integer(size) catch 0, 0));
                } else if (std.mem.eql(u8, name, "skel:skeleton")) {
                    if (crate.pathList(arena, rep)) |paths| {
                        if (paths.len > 0) prim.skeleton = paths[0];
                    } else |_| {}
                } else if (std.mem.eql(u8, name, "restTransforms") or std.mem.eql(u8, name, "bindTransforms")) {
                    const mats = crate.matrices(arena, rep) catch continue;
                    if (name[0] == 'r') prim.rest_transforms = mats else prim.bind_transforms = mats;
                } else if (std.mem.eql(u8, name, "joints")) {
                    prim.joints = crate.tokenList(arena, rep) catch null;
                } else if (std.mem.eql(u8, name, "purpose")) {
                    prim.purpose = crate.text(rep) catch null;
                } else if (std.mem.eql(u8, name, "visibility")) {
                    if (crate.text(rep)) |text| prim.visible = !std.mem.eql(u8, text, "invisible") else |_| {}
                } else if (std.mem.eql(u8, name, "material:binding")) {
                    if (crate.pathList(arena, rep)) |paths| {
                        if (paths.len > 0) prim.material = paths[0];
                    } else |_| {}
                }
            },
            else => {},
        }
    }
    // The ops in the order the prim states, else as they came, each standing
    // to the left of what came before, as the text reader composes them.
    var op_it = ops.iterator();
    while (op_it.next()) |entry| {
        const prim = held.getPtr(entry.key_ptr.*) orelse continue;
        var transform = identity;
        if (orders.get(entry.key_ptr.*)) |order| {
            for (order) |name| for (entry.value_ptr.items) |op| if (std.mem.eql(u8, op.name, name)) {
                transform = multiply(op.matrix, transform);
            };
        } else {
            for (entry.value_ptr.items) |op| transform = multiply(op.matrix, transform);
        }
        prim.transform = transform;
    }
    var specs: std.ArrayList(Spec) = .empty;
    var variants: std.ArrayList(VariantSpec) = .empty;
    for (held.values()) |spec| {
        if (std.mem.indexOfScalar(u8, spec.path, '{')) |open| {
            const close = std.mem.indexOfScalarPos(u8, spec.path, open, '}') orelse continue;
            const eq = std.mem.indexOfScalarPos(u8, spec.path, open, '=') orelse continue;
            if (close + 1 != spec.path.len) continue;
            var rebased = spec;
            rebased.path = spec.path[0..open];
            try variants.append(arena, .{ .set = spec.path[open + 1 .. eq], .value = spec.path[eq + 1 .. close], .spec = rebased });
        } else {
            try specs.append(arena, spec);
        }
    }
    out.specs = try specs.toOwnedSlice(arena);
    out.variants = try variants.toOwnedSlice(arena);
    return out;
}

/// Writes a stage as a binary crate layer: the adopted subset, every prim
/// with its type, transform, mesh, binding, purpose, visibility, arcs and
/// selection, in the tables the format reads.
pub fn writeCrate(arena: std.mem.Allocator, stage: Stage) Error![]u8 {
    var w = try usdc.Writer.init(arena);
    var root_fields: std.ArrayList(usdc.Field) = .empty;
    try root_fields.append(arena, .{ .name = "upAxis", .rep = try w.tokenRep(stage.up_axis) });
    try root_fields.append(arena, .{ .name = "metersPerUnit", .rep = try w.doubleRep(stage.metres_per_unit) });
    if (stage.default_prim.len > 0) try root_fields.append(arena, .{ .name = "defaultPrim", .rep = try w.tokenRep(stage.default_prim) });
    try root_fields.append(arena, .{ .name = "primChildren", .rep = try w.tokenVectorRep(try childNames(arena, stage, "/")) });
    try w.addSpec("/", .pseudo_root, root_fields.items);
    for (stage.prims) |prim| {
        var fields: std.ArrayList(usdc.Field) = .empty;
        try fields.append(arena, .{ .name = "specifier", .rep = w.specifierRep(0) });
        const type_name = if (prim.type_name.len > 0) prim.type_name else switch (prim.kind) {
            .skeleton => "Skeleton",
            .xform => "Xform",
            .mesh => "Mesh",
            .camera => "Camera",
            .light => "SphereLight",
            .scope => "Scope",
            .material => "Material",
        };
        try fields.append(arena, .{ .name = "typeName", .rep = try w.tokenRep(type_name) });
        const children = try childNames(arena, stage, prim.path);
        if (children.len > 0) try fields.append(arena, .{ .name = "primChildren", .rep = try w.tokenVectorRep(children) });
        if (prim.reference.len > 0) try fields.append(arena, .{ .name = "references", .rep = try w.arcRep(prim.reference, "/", false) });
        if (prim.payload.len > 0) try fields.append(arena, .{ .name = "payload", .rep = try w.arcRep(prim.payload, "/", true) });
        if (prim.instanceable) try fields.append(arena, .{ .name = "instanceable", .rep = w.boolRep(true) });
        if (prim.variant_set.len > 0) try fields.append(arena, .{ .name = "variantSelection", .rep = try w.selectionsRep(&.{.{ prim.variant_set, prim.variant }}) });
        var properties: std.ArrayList([]const u8) = .empty;
        const Property = struct { name: []const u8, type_name: []const u8, rep: usdc.Rep, relationship: bool = false, uniform: bool = false, element_size: u32 = 0 };
        var props: std.ArrayList(Property) = .empty;
        if (!std.mem.eql(f64, &prim.transform, &identity)) {
            try props.append(arena, .{ .name = "xformOp:transform", .type_name = "matrix4d", .rep = try w.matrix4Rep(prim.transform) });
            try props.append(arena, .{ .name = "xformOpOrder", .type_name = "token[]", .rep = try w.tokenArrayRep(&.{"xformOp:transform"}), .uniform = true });
        }
        if (prim.point_values.len > 0) try props.append(arena, .{ .name = "points", .type_name = "point3f[]", .rep = try w.vec3fArrayRep(prim.point_values) });
        if (prim.face_counts.len > 0) try props.append(arena, .{ .name = "faceVertexCounts", .type_name = "int[]", .rep = try w.intArrayRep(prim.face_counts) });
        if (prim.face_indices.len > 0) try props.append(arena, .{ .name = "faceVertexIndices", .type_name = "int[]", .rep = try w.intArrayRep(prim.face_indices) });
        if (!std.mem.eql(u8, prim.purpose, "default")) try props.append(arena, .{ .name = "purpose", .type_name = "token", .rep = try w.tokenRep(prim.purpose), .uniform = true });
        if (!prim.visible) try props.append(arena, .{ .name = "visibility", .type_name = "token", .rep = try w.tokenRep("invisible") });
        if (prim.material.len > 0) try props.append(arena, .{ .name = "material:binding", .type_name = "", .rep = try w.pathListRep(&.{prim.material}), .relationship = true });
        if (prim.camera) |camera| {
            try props.append(arena, .{ .name = "focalLength", .type_name = "float", .rep = try w.floatRep(camera.focal_length) });
            try props.append(arena, .{ .name = "horizontalAperture", .type_name = "float", .rep = try w.floatRep(camera.horizontal_aperture) });
            try props.append(arena, .{ .name = "verticalAperture", .type_name = "float", .rep = try w.floatRep(camera.vertical_aperture) });
            try props.append(arena, .{ .name = "clippingRange", .type_name = "float2", .rep = try w.vec2fRep(.{ camera.clip_near, camera.clip_far }) });
            try props.append(arena, .{ .name = "fStop", .type_name = "float", .rep = try w.floatRep(camera.f_stop) });
            try props.append(arena, .{ .name = "focusDistance", .type_name = "float", .rep = try w.floatRep(camera.focus_distance) });
            try props.append(arena, .{ .name = "projection", .type_name = "token", .rep = try w.tokenRep(if (camera.orthographic) "orthographic" else "perspective") });
        }
        if (prim.light) |light| {
            try props.append(arena, .{ .name = "inputs:intensity", .type_name = "float", .rep = try w.floatRep(light.intensity) });
            try props.append(arena, .{ .name = "inputs:exposure", .type_name = "float", .rep = try w.floatRep(light.exposure) });
            try props.append(arena, .{ .name = "inputs:color", .type_name = "color3f", .rep = try w.vec3fRep(.{ light.color[0], light.color[1], light.color[2] }) });
            try props.append(arena, .{ .name = "inputs:radius", .type_name = "float", .rep = try w.floatRep(light.radius) });
            if (light.cone_angle < 180) try props.append(arena, .{ .name = "inputs:shaping:cone:angle", .type_name = "float", .rep = try w.floatRep(light.cone_angle) });
        }
        if (prim.joints.len > 0) try props.append(arena, .{ .name = "joints", .type_name = "token[]", .rep = try w.tokenArrayRep(prim.joints), .uniform = true });
        if (prim.rest_transforms.len > 0) try props.append(arena, .{ .name = "restTransforms", .type_name = "matrix4d[]", .rep = try w.matrix4ArrayRep(prim.rest_transforms), .uniform = true });
        if (prim.bind_transforms.len > 0) try props.append(arena, .{ .name = "bindTransforms", .type_name = "matrix4d[]", .rep = try w.matrix4ArrayRep(prim.bind_transforms), .uniform = true });
        if (prim.joint_indices.len > 0) try props.append(arena, .{ .name = "primvars:skel:jointIndices", .type_name = "int[]", .rep = try w.intArrayRep(prim.joint_indices), .element_size = prim.influences });
        if (prim.joint_weights.len > 0) try props.append(arena, .{ .name = "primvars:skel:jointWeights", .type_name = "float[]", .rep = try w.floatArrayRep(prim.joint_weights), .element_size = prim.influences });
        if (prim.skeleton.len > 0) try props.append(arena, .{ .name = "skel:skeleton", .type_name = "", .rep = try w.pathListRep(&.{prim.skeleton}), .relationship = true });
        for (props.items) |one| try properties.append(arena, one.name);
        if (properties.items.len > 0) try fields.append(arena, .{ .name = "properties", .rep = try w.tokenVectorRep(properties.items) });
        try w.addSpec(prim.path, .prim, fields.items);
        for (props.items) |one| {
            const path = try std.fmt.allocPrint(arena, "{s}.{s}", .{ prim.path, one.name });
            // A relationship is uniform by the schema, as are the ops' order and the purpose.
            if (one.relationship) {
                try w.addSpec(path, .relationship, &.{ .{ .name = "variability", .rep = w.variabilityRep(true) }, .{ .name = "targetPaths", .rep = one.rep } });
            } else if (one.uniform) {
                try w.addSpec(path, .attribute, &.{ .{ .name = "typeName", .rep = try w.tokenRep(one.type_name) }, .{ .name = "variability", .rep = w.variabilityRep(true) }, .{ .name = "default", .rep = one.rep } });
            } else if (one.element_size > 0) {
                try w.addSpec(path, .attribute, &.{ .{ .name = "typeName", .rep = try w.tokenRep(one.type_name) }, .{ .name = "elementSize", .rep = w.intRep(@intCast(one.element_size)) }, .{ .name = "default", .rep = one.rep } });
            } else {
                try w.addSpec(path, .attribute, &.{ .{ .name = "typeName", .rep = try w.tokenRep(one.type_name) }, .{ .name = "default", .rep = one.rep } });
            }
        }
    }
    return w.finish();
}

/// The names of the prims directly under a path, in stage order.
fn childNames(arena: std.mem.Allocator, stage: Stage, parent: []const u8) Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    for (stage.prims) |prim| {
        const slash = std.mem.lastIndexOfScalar(u8, prim.path, '/') orelse continue;
        const above = if (slash == 0) "/" else prim.path[0..slash];
        if (std.mem.eql(u8, above, parent)) try out.append(arena, prim.path[slash + 1 ..]);
    }
    return out.toOwnedSlice(arena);
}

/// A light as the prim states it, its shape from the type it was declared with.
fn lightOf(spec: Spec) Light {
    var held = spec.light orelse Light{};
    held.shape = Light.fromType(spec.type_name orelse "");
    return held;
}

/// Reads a camera's attribute line, where the line is one; false otherwise.
fn cameraAttribute(attr: []const u8, rhs: []const u8, line: []const u8, into: *?Camera) bool {
    const name = attributeName(attr);
    var held: [3]f64 = .{ 0, 0, 0 };
    const count = numbers(rhs, &held);
    const word = quoted(line) orelse "";
    const before = into.*;
    cameraValue(name, held, count, word, into);
    return before == null and into.* != null or !std.meta.eql(before, into.*);
}

fn lightAttribute(attr: []const u8, rhs: []const u8, line: []const u8, into: *?Light) bool {
    _ = line;
    const name = attributeName(attr);
    var held: [3]f64 = .{ 0, 0, 0 };
    const count = numbers(rhs, &held);
    const before = into.*;
    lightValue(name, held, count, into);
    return before == null and into.* != null or !std.meta.eql(before, into.*);
}

/// The bare attribute name after its type and qualifiers.
fn attributeName(attr: []const u8) []const u8 {
    const space = std.mem.lastIndexOfScalar(u8, attr, ' ') orelse return attr;
    return attr[space + 1 ..];
}

fn cameraValue(name: []const u8, held: [3]f64, count: usize, word: []const u8, into: *?Camera) void {
    const known = std.mem.eql(u8, name, "focalLength") or std.mem.eql(u8, name, "horizontalAperture") or std.mem.eql(u8, name, "verticalAperture") or std.mem.eql(u8, name, "clippingRange") or std.mem.eql(u8, name, "fStop") or std.mem.eql(u8, name, "focusDistance") or std.mem.eql(u8, name, "projection");
    if (!known) return;
    var camera = into.* orelse Camera{};
    if (std.mem.eql(u8, name, "projection")) {
        camera.orthographic = std.mem.eql(u8, word, "orthographic");
    } else if (std.mem.eql(u8, name, "clippingRange")) {
        if (count >= 2) {
            camera.clip_near = @floatCast(held[0]);
            camera.clip_far = @floatCast(held[1]);
        }
    } else if (count >= 1) {
        const v: f32 = @floatCast(held[0]);
        if (std.mem.eql(u8, name, "focalLength")) camera.focal_length = v;
        if (std.mem.eql(u8, name, "horizontalAperture")) camera.horizontal_aperture = v;
        if (std.mem.eql(u8, name, "verticalAperture")) camera.vertical_aperture = v;
        if (std.mem.eql(u8, name, "fStop")) camera.f_stop = v;
        if (std.mem.eql(u8, name, "focusDistance")) camera.focus_distance = v;
    }
    into.* = camera;
}

fn lightValue(name: []const u8, held: [3]f64, count: usize, into: *?Light) void {
    if (!std.mem.startsWith(u8, name, "inputs:")) return;
    const input = name["inputs:".len..];
    const known = std.mem.eql(u8, input, "intensity") or std.mem.eql(u8, input, "exposure") or std.mem.eql(u8, input, "color") or std.mem.eql(u8, input, "radius") or std.mem.eql(u8, input, "shaping:cone:angle");
    if (!known or count == 0) return;
    var light = into.* orelse Light{};
    const v: f32 = @floatCast(held[0]);
    if (std.mem.eql(u8, input, "intensity")) light.intensity = v;
    if (std.mem.eql(u8, input, "exposure")) light.exposure = v;
    if (std.mem.eql(u8, input, "radius")) light.radius = v;
    if (std.mem.eql(u8, input, "shaping:cone:angle")) light.cone_angle = v;
    if (std.mem.eql(u8, input, "color") and count >= 3) light.color = .{ @floatCast(held[0]), @floatCast(held[1]), @floatCast(held[2]) };
    into.* = light;
}

/// The element size a primvar line states in its metadata, which is how
/// many influences each point carries.
fn elementSize(line: []const u8) ?u32 {
    const at = std.mem.indexOf(u8, line, "elementSize") orelse return null;
    var held: [1]f64 = .{0};
    const after = line[at + "elementSize".len ..];
    const eq = std.mem.indexOfScalar(u8, after, '=') orelse return null;
    if (numbers(after[eq + 1 ..], &held) < 1) return null;
    return @intFromFloat(@max(held[0], 0));
}

/// Influences per point where a mesh states none: the indices over the points.
fn influencesOf(spec: Spec) u32 {
    const indices = spec.joint_indices orelse return 0;
    const points = spec.point_values orelse return 0;
    if (points.len < 3) return 0;
    return @intCast(indices.len / (points.len / 3));
}

/// Every quoted word in a bracketed list, which is how joints are named.
fn quotedList(arena: std.mem.Allocator, text: []const u8) Error![]const []const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var rest = text;
    while (quoted(rest)) |word| {
        try out.append(arena, try arena.dupe(u8, word));
        const at = std.mem.indexOf(u8, rest, word).? + word.len + 1;
        rest = if (at < rest.len) rest[at..] else "";
    }
    return out.toOwnedSlice(arena);
}

/// A rotation in degrees about each axis in turn, as the format orders them.
fn fromEuler(x: f64, y: f64, z: f64) [16]f64 {
    const to_radians = std.math.pi / 180.0;
    const sx = @sin(x * to_radians);
    const cx = @cos(x * to_radians);
    const sy = @sin(y * to_radians);
    const cy = @cos(y * to_radians);
    const sz = @sin(z * to_radians);
    const cz = @cos(z * to_radians);
    const about_x: [16]f64 = .{ 1, 0, 0, 0, 0, cx, sx, 0, 0, -sx, cx, 0, 0, 0, 0, 1 };
    const about_y: [16]f64 = .{ cy, 0, -sy, 0, 0, 1, 0, 0, sy, 0, cy, 0, 0, 0, 0, 1 };
    const about_z: [16]f64 = .{ cz, sz, 0, 0, -sz, cz, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
    return multiply(multiply(about_x, about_y), about_z);
}

/// A quaternion as a matrix, real part first the way the format writes it.
fn fromQuaternion(w: f64, x: f64, y: f64, z: f64) [16]f64 {
    return .{
        1 - 2 * (y * y + z * z), 2 * (x * y + z * w),     2 * (x * z - y * w),     0,
        2 * (x * y - z * w),     1 - 2 * (x * x + z * z), 2 * (y * z + x * w),     0,
        2 * (x * z + y * w),     2 * (y * z - x * w),     1 - 2 * (x * x + y * y), 0,
        0,                       0,                       0,                       1,
    };
}

/// Every whole number a bracketed list holds, which is what a face list is.
fn wholeNumbers(arena: std.mem.Allocator, line: []const u8) Error![]const u32 {
    var out: std.ArrayList(u32) = .empty;
    // The list is the one after the name, not the brackets in the type.
    const named = std.mem.indexOfScalar(u8, line, '=') orelse 0;
    var at = named + (std.mem.indexOfScalar(u8, line[named..], '[') orelse return &.{});
    at += 1;
    while (at < line.len and line[at] != ']') {
        while (at < line.len and !std.ascii.isDigit(line[at]) and line[at] != ']') at += 1;
        const from = at;
        while (at < line.len and std.ascii.isDigit(line[at])) at += 1;
        if (at == from) break;
        try out.append(arena, std.fmt.parseInt(u32, line[from..at], 10) catch break);
    }
    return out.toOwnedSlice(arena);
}

/// Every real number a bracketed list holds, which is what a point list is.
fn realNumbers(arena: std.mem.Allocator, line: []const u8) Error![]const f32 {
    var out: std.ArrayList(f32) = .empty;
    const named = std.mem.indexOfScalar(u8, line, '=') orelse 0;
    var at = named + (std.mem.indexOfScalar(u8, line[named..], '[') orelse return &.{});
    at += 1;
    while (at < line.len and line[at] != ']') {
        while (at < line.len and !std.ascii.isDigit(line[at]) and line[at] != '-' and line[at] != '.' and line[at] != ']') at += 1;
        const from = at;
        if (at < line.len and (line[at] == '-' or line[at] == '.')) at += 1;
        while (at < line.len and (std.ascii.isDigit(line[at]) or line[at] == '.' or line[at] == 'e' or line[at] == '-')) at += 1;
        if (at == from) break;
        try out.append(arena, std.fmt.parseFloat(f32, line[from..at]) catch break);
    }
    return out.toOwnedSlice(arena);
}

const t = std.testing;

const sample =
    \\#usda 1.0
    \\(
    \\    defaultPrim = "world"
    \\    metersPerUnit = 0.01
    \\    upAxis = "Z"
    \\)
    \\
    \\def Xform "world"
    \\{
    \\    double3 xformOp:translate = (1, 2, 3)
    \\    float3 xformOp:scale = (2, 2, 2)
    \\
    \\    def Mesh "panel"
    \\    {
    \\        int[] faceVertexCounts = [4, 4]
    \\        point3f[] points = [(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)]
    \\    }
    \\
    \\    def "linked"
    \\    {
    \\        references = @props/chair.usd@</chair>
    \\    }
    \\}
;

fn primAt(stage: Stage, path: []const u8) ?Prim {
    for (stage.prims) |prim| if (std.mem.eql(u8, prim.path, path)) return prim;
    return null;
}

test "a stage reads its prims, their transforms and what it is not given" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const stage = try read(arena.allocator(), sample);
    try t.expectEqualStrings("world", stage.default_prim);
    try t.expectEqualStrings("Z", stage.up_axis);
    try t.expectEqual(@as(f64, 0.01), stage.metres_per_unit);
    try t.expectEqual(@as(usize, 2), stage.prims.len);
    const world = primAt(stage, "/world").?;
    try t.expectEqual(PrimKind.xform, world.kind);
    // Translate then scale, as the ops are listed: the scale lands in the
    // diagonal and the translation stays where the first op put it.
    try t.expectEqual(@as(f64, 2), world.transform[0]);
    try t.expectEqual(@as(f64, 1), world.transform[12]);
    const panel = primAt(stage, "/world/panel").?;
    try t.expectEqual(PrimKind.mesh, panel.kind);
    try t.expectEqual(@as(u32, 4), panel.points);
    try t.expectEqual(@as(u32, 2), panel.faces);
    try t.expectEqual(@as(usize, 12), panel.point_values.len);
    // The untyped prim with a reference to a layer nobody provided is named
    // twice: the missing layer, and the prim with no type to draw it as.
    try t.expect(stage.diagnostics.len >= 2);
}

test "a document that is not a stage is refused" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectError(error.Malformed, read(arena.allocator(), "{\"not\": \"usda\"}"));
}

test "a stage states its own matrix where it carries one" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const text =
        \\#usda 1.0
        \\def Xform "a"
        \\{
        \\    matrix4d xformOp:transform = ( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (5, 6, 7, 1) )
        \\}
    ;
    const stage = try read(arena.allocator(), text);
    try t.expectEqual(@as(f64, 5), stage.prims[0].transform[12]);
}

const shared_class =
    \\#usda 1.0
    \\class Xform "_chair"
    \\{
    \\    rel material:binding = </looks/oak>
    \\    double3 xformOp:translate = (0, 0, 9)
    \\    def Mesh "seat"
    \\    {
    \\        int[] faceVertexCounts = [3]
    \\        point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
    \\    }
    \\}
    \\def Xform "chair" (
    \\    inherits = </_chair>
    \\)
    \\{
    \\    double3 xformOp:translate = (1, 1, 1)
    \\}
;

test "an inherited class speaks beneath the prim's own word and brings its children" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const stage = try read(arena.allocator(), shared_class);
    const chair = primAt(stage, "/chair").?;
    try t.expectEqualStrings("/looks/oak", chair.material);
    // The local translate wins over the class's.
    try t.expectEqual(@as(f64, 1), chair.transform[14]);
    const seat = primAt(stage, "/chair/seat").?;
    try t.expectEqual(PrimKind.mesh, seat.kind);
    try t.expectEqual(@as(u32, 3), seat.points);
    // The class itself is never a prim.
    try t.expect(primAt(stage, "/_chair") == null);
    try t.expect(primAt(stage, "/_chair/seat") == null);
}

test "a sublayer speaks beneath the root and an over on its own is no prim" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const root =
        \\#usda 1.0
        \\(
        \\    subLayers = [
        \\        @set.usda@,
        \\        @shading.usda@
        \\    ]
        \\)
        \\over "table"
        \\{
        \\    double3 xformOp:translate = (5, 5, 5)
        \\}
    ;
    const set =
        \\#usda 1.0
        \\def Xform "table"
        \\{
        \\    double3 xformOp:translate = (1, 1, 1)
        \\    uniform token purpose = "proxy"
        \\}
        \\over "ghost"
        \\{
        \\    token visibility = "invisible"
        \\}
    ;
    const shading =
        \\#usda 1.0
        \\over "table"
        \\{
        \\    rel material:binding = </looks/walnut>
        \\    uniform token purpose = "render"
        \\}
    ;
    const stage = try compose(arena.allocator(), .{ .name = "root.usda", .source = root }, &.{
        .{ .name = "set.usda", .source = set },
        .{ .name = "shading.usda", .source = shading },
    });
    try t.expectEqual(@as(u32, 3), stage.layers);
    const table = primAt(stage, "/table").?;
    // Root over set over shading: the root's translate, the set's purpose, the
    // shading layer's material, each the strongest word spoken on it.
    try t.expectEqual(@as(f64, 5), table.transform[12]);
    try t.expectEqualStrings("proxy", table.purpose);
    try t.expectEqualStrings("/looks/walnut", table.material);
    try t.expect(primAt(stage, "/ghost") == null);
    var named = false;
    for (stage.diagnostics) |line| if (std.mem.indexOf(u8, line, "/ghost") != null) {
        named = true;
    };
    try t.expect(named);
}

test "a reference brings a prim from another layer beneath the local word" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const root =
        \\#usda 1.0
        \\def Xform "room"
        \\{
        \\    def Xform "seat" (
        \\        references = @props/chair.usda@</chair>
        \\    )
        \\    {
        \\        double3 xformOp:translate = (2, 0, 0)
        \\    }
        \\    def Xform "lamp" (
        \\        references = @props/lamp.usda@
        \\    )
        \\    {
        \\    }
        \\}
    ;
    const chair =
        \\#usda 1.0
        \\def Xform "chair"
        \\{
        \\    double3 xformOp:translate = (9, 9, 9)
        \\    rel material:binding = </looks/oak>
        \\    def Mesh "back"
        \\    {
        \\        int[] faceVertexCounts = [3]
        \\        point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
        \\    }
        \\}
    ;
    const lamp =
        \\#usda 1.0
        \\(
        \\    defaultPrim = "lamp"
        \\)
        \\def Xform "lamp"
        \\{
        \\    def SphereLight "bulb"
        \\    {
        \\    }
        \\}
    ;
    const stage = try compose(arena.allocator(), .{ .name = "root.usda", .source = root }, &.{
        .{ .name = "props/chair.usda", .source = chair },
        .{ .name = "props/lamp.usda", .source = lamp },
    });
    const seat = primAt(stage, "/room/seat").?;
    try t.expectEqual(@as(f64, 2), seat.transform[12]);
    try t.expectEqualStrings("/looks/oak", seat.material);
    try t.expectEqualStrings("props/chair.usda", seat.reference);
    const back = primAt(stage, "/room/seat/back").?;
    try t.expectEqual(PrimKind.mesh, back.kind);
    try t.expectEqual(@as(u32, 3), back.points);
    // A reference naming no prim takes the layer's default prim.
    try t.expectEqual(PrimKind.light, primAt(stage, "/room/lamp/bulb").?.kind);
    // The referenced layers' own prims do not appear at their own paths.
    try t.expect(primAt(stage, "/chair") == null);
    try t.expect(primAt(stage, "/lamp") == null);
}

test "the arcs speak in the published order: local, inherits, variants, references, payloads, specializes" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const root =
        \\#usda 1.0
        \\class "_inherited"
        \\{
        \\    uniform token purpose = "inherits"
        \\    token visibility = "invisible"
        \\}
        \\class "_specialized"
        \\{
        \\    uniform token purpose = "specializes"
        \\    token visibility = "inherited"
        \\    rel material:binding = </from/specializes>
        \\    bool instanceable = true
        \\}
        \\def Xform "thing" (
        \\    inherits = </_inherited>
        \\    references = @ref.usda@</thing>
        \\    payload = @pay.usda@</thing>
        \\    specializes = </_specialized>
        \\    variants = {
        \\        string look = "red"
        \\    }
        \\)
        \\{
        \\    variantSet "look" = {
        \\        "red" {
        \\            token visibility = "inherited"
        \\            rel material:binding = </from/variant>
        \\        }
        \\        "blue" {
        \\            rel material:binding = </from/blue>
        \\        }
        \\    }
        \\}
    ;
    const ref =
        \\#usda 1.0
        \\def Xform "thing"
        \\{
        \\    uniform token purpose = "reference"
        \\    rel material:binding = </from/reference>
        \\    double3 xformOp:translate = (3, 0, 0)
        \\}
    ;
    const pay =
        \\#usda 1.0
        \\def Xform "thing"
        \\{
        \\    double3 xformOp:translate = (7, 0, 0)
        \\    bool instanceable = false
        \\}
    ;
    const stage = try compose(arena.allocator(), .{ .name = "root.usda", .source = root }, &.{
        .{ .name = "ref.usda", .source = ref },
        .{ .name = "pay.usda", .source = pay },
    });
    const thing = primAt(stage, "/thing").?;
    // Purpose: inherits beats the reference and specializes.
    try t.expectEqualStrings("inherits", thing.purpose);
    // Visibility: inherits says invisible before the variant says inherited.
    try t.expect(!thing.visible);
    // Material: the chosen variant beats the reference and specializes, and
    // the unchosen variant never speaks.
    try t.expectEqualStrings("/from/variant", thing.material);
    // Transform: the reference beats the payload.
    try t.expectEqual(@as(f64, 3), thing.transform[12]);
    // Instanceable: the payload beats specializes.
    try t.expect(!thing.instanceable);
    try t.expectEqualStrings("look", thing.variant_set);
    try t.expectEqualStrings("red", thing.variant);
}

test "a layer that names itself stops at the depth bound and says so" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const loop =
        \\#usda 1.0
        \\(
        \\    subLayers = [ @loop.usda@ ]
        \\)
        \\def Xform "a"
        \\{
        \\}
    ;
    const stage = try compose(arena.allocator(), .{ .name = "loop.usda", .source = loop }, &.{.{ .name = "loop.usda", .source = loop }});
    try t.expectEqual(@as(usize, 1), stage.prims.len);
    var named = false;
    for (stage.diagnostics) |line| if (std.mem.indexOf(u8, line, "nested past") != null) {
        named = true;
    };
    try t.expect(named);
}

test "a stage written as a crate reads back the same, alone and inside a package" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\#usda 1.0
        \\(
        \\    defaultPrim = "world"
        \\    metersPerUnit = 0.01
        \\    upAxis = "Z"
        \\)
        \\def Xform "world"
        \\{
        \\    double3 xformOp:translate = (1, 2, 3)
        \\    uniform token[] xformOpOrder = ["xformOp:translate"]
        \\    def Mesh "tri"
        \\    {
        \\        int[] faceVertexCounts = [3]
        \\        int[] faceVertexIndices = [0, 1, 2]
        \\        point3f[] points = [(0, 0, 0), (1, 0, 0), (0, 1, 0)]
        \\        rel material:binding = </looks/oak>
        \\        uniform token purpose = "proxy"
        \\        token visibility = "invisible"
        \\    }
        \\}
        \\def Material "looks"
        \\{
        \\}
    ;
    const first = try read(arena, text);
    const crate = try writeCrate(arena, first);
    try t.expect(std.mem.startsWith(u8, crate, usdc.magic));
    const again = try read(arena, crate);
    try t.expectEqualStrings("Z", again.up_axis);
    try t.expectApproxEqAbs(@as(f64, 0.01), again.metres_per_unit, 1e-12);
    try t.expectEqualStrings("world", again.default_prim);
    try t.expectEqual(first.prims.len, again.prims.len);
    const tri = again.prims[1];
    try t.expectEqualStrings("/world/tri", tri.path);
    try t.expectEqual(PrimKind.mesh, tri.kind);
    try t.expectEqualStrings("Mesh", tri.type_name);
    try t.expectEqual(@as(u32, 3), tri.points);
    try t.expectEqualSlices(u32, &.{ 0, 1, 2 }, tri.face_indices);
    try t.expectEqualStrings("/looks/oak", tri.material);
    try t.expectEqualStrings("proxy", tri.purpose);
    try t.expect(!tri.visible);
    try t.expectApproxEqAbs(@as(f64, 3), again.prims[0].transform[14], 1e-12);
    try t.expectEqual(@as(usize, 0), again.diagnostics.len);

    // The same crate inside a package, beside a text layer it references.
    const other =
        \\#usda 1.0
        \\def Xform "lamp"
        \\{
        \\}
    ;
    var package: std.ArrayList(u8) = .empty;
    try zipStored(arena, &package, "scene.usdc", crate);
    try zipStored(arena, &package, "lamp.usda", other);
    const unpacked = try read(arena, package.items);
    try t.expectEqual(first.prims.len, unpacked.prims.len);
    try t.expectEqualStrings("/world/tri", unpacked.prims[1].path);
}

fn zipStored(arena: std.mem.Allocator, into: *std.ArrayList(u8), name: []const u8, data: []const u8) !void {
    var head: [30]u8 = @splat(0);
    std.mem.writeInt(u32, head[0..4], 0x04034b50, .little);
    std.mem.writeInt(u16, head[4..6], 20, .little);
    std.mem.writeInt(u32, head[18..22], @intCast(data.len), .little);
    std.mem.writeInt(u32, head[22..26], @intCast(data.len), .little);
    std.mem.writeInt(u16, head[26..28], @intCast(name.len), .little);
    try into.appendSlice(arena, &head);
    try into.appendSlice(arena, name);
    try into.appendSlice(arena, data);
}

test "a crate the reference library wrote reads with its ops in order, its packed arrays and its variant" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // fixtures/upstream.usdc is fixtures/upstream.usda exported by the reference library.
    const stage = try read(arena, @embedFile("fixtures/upstream.usdc"));
    try t.expectEqualStrings("set", stage.default_prim);
    try t.expectEqual(@as(usize, 5), stage.prims.len);
    var set: ?Prim = null;
    var floor: ?Prim = null;
    var lamp: ?Prim = null;
    for (stage.prims) |prim| {
        if (std.mem.eql(u8, prim.path, "/set")) set = prim;
        if (std.mem.eql(u8, prim.path, "/set/floor")) floor = prim;
        if (std.mem.eql(u8, prim.path, "/set/lamp")) lamp = prim;
    }
    // Translate, then a quarter turn about Y, then a doubling, in the stated order.
    try t.expectApproxEqAbs(@as(f64, -2), set.?.transform[2], 1e-6);
    try t.expectApproxEqAbs(@as(f64, 2), set.?.transform[8], 1e-6);
    try t.expectApproxEqAbs(@as(f64, 4), set.?.transform[12], 1e-9);
    try t.expectEqualStrings("render", set.?.purpose);
    try t.expectEqualStrings("look", set.?.variant_set);
    try t.expectEqualStrings("night", set.?.variant);
    try t.expectEqual(@as(u32, 4), floor.?.points);
    try t.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 3, 2, 1, 0 }, floor.?.face_indices);
    try t.expectEqualStrings("/looks/stone", floor.?.material);
    try t.expect(!floor.?.visible);
    try t.expect(floor.?.instanceable);
    try t.expectEqualStrings("lamp.usda", lamp.?.reference);
    // The same text read directly agrees prim for prim.
    const text = try read(arena, @embedFile("fixtures/upstream.usda"));
    try t.expectEqual(text.prims.len, stage.prims.len);
}

test "a camera and a light carry their numbers through the text and the crate" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\#usda 1.0
        \\def Camera "cam"
        \\{
        \\    float focalLength = 35
        \\    float horizontalAperture = 36
        \\    float2 clippingRange = (0.1, 500)
        \\    float fStop = 2.8
        \\    token projection = "perspective"
        \\}
        \\def SphereLight "key"
        \\{
        \\    float inputs:intensity = 800
        \\    float inputs:exposure = 1.5
        \\    color3f inputs:color = (1, 0.9, 0.8)
        \\    float inputs:radius = 0.25
        \\    float inputs:shaping:cone:angle = 40
        \\}
    ;
    const first = try read(arena, text);
    const cam = first.prims[0].camera.?;
    try t.expectApproxEqAbs(@as(f32, 35), cam.focal_length, 1e-6);
    try t.expectApproxEqAbs(@as(f32, 36), cam.horizontal_aperture, 1e-6);
    try t.expectApproxEqAbs(@as(f32, 500), cam.clip_far, 1e-6);
    try t.expectApproxEqAbs(@as(f32, 2.8), cam.f_stop, 1e-6);
    try t.expect(!cam.orthographic);
    const key = first.prims[1].light.?;
    try t.expectEqual(LightShape.sphere, key.shape);
    try t.expectApproxEqAbs(@as(f32, 800), key.intensity, 1e-6);
    try t.expectApproxEqAbs(@as(f32, 0.9), key.color[1], 1e-6);
    try t.expectApproxEqAbs(@as(f32, 40), key.cone_angle, 1e-6);
    const again = try read(arena, try writeCrate(arena, first));
    try t.expectEqual(cam.values(), again.prims[0].camera.?.values());
    try t.expectEqual(key.values(), again.prims[1].light.?.values());
}

test "a skeleton and a skinned mesh carry their joints, transforms and weights through text and crate" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const text =
        \\#usda 1.0
        \\def SkelRoot "body"
        \\{
        \\    def Skeleton "rig"
        \\    {
        \\        uniform token[] joints = ["hip", "hip/knee"]
        \\        uniform matrix4d[] restTransforms = [( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1) ), ( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 2, 0, 1) )]
        \\        uniform matrix4d[] bindTransforms = [( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 0, 0, 1) ), ( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (0, 2, 0, 1) )]
        \\    }
        \\    def Mesh "skin"
        \\    {
        \\        point3f[] points = [(0, 0, 0), (0, 1, 0), (0, 2, 0)]
        \\        int[] faceVertexCounts = [3]
        \\        int[] faceVertexIndices = [0, 1, 2]
        \\        int[] primvars:skel:jointIndices = [0, 1, 0, 1, 0, 1] ( elementSize = 2 interpolation = "vertex" )
        \\        float[] primvars:skel:jointWeights = [1, 0, 0.5, 0.5, 0, 1] ( elementSize = 2 interpolation = "vertex" )
        \\        rel skel:skeleton = </body/rig>
        \\    }
        \\}
    ;
    const first = try read(arena, text);
    var rig: ?Prim = null;
    var skin: ?Prim = null;
    for (first.prims) |prim| {
        if (prim.kind == .skeleton) rig = prim;
        if (prim.kind == .mesh) skin = prim;
    }
    try t.expectEqual(@as(usize, 2), rig.?.joints.len);
    try t.expectEqualStrings("hip/knee", rig.?.joints[1]);
    try t.expectEqual(@as(usize, 32), rig.?.rest_transforms.len);
    try t.expectApproxEqAbs(@as(f32, 2), rig.?.rest_transforms[16 + 13], 1e-6);
    try t.expectEqual(@as(u32, 2), skin.?.influences);
    try t.expectEqualSlices(u32, &.{ 0, 1, 0, 1, 0, 1 }, skin.?.joint_indices);
    try t.expectApproxEqAbs(@as(f32, 0.5), skin.?.joint_weights[2], 1e-6);
    try t.expectEqualStrings("/body/rig", skin.?.skeleton);
    const again = try read(arena, try writeCrate(arena, first));
    for (again.prims) |prim| {
        if (prim.kind == .skeleton) {
            try t.expectEqualStrings("hip/knee", prim.joints[1]);
            try t.expectEqualSlices(f32, rig.?.rest_transforms, prim.rest_transforms);
            try t.expectEqualSlices(f32, rig.?.bind_transforms, prim.bind_transforms);
        }
        if (prim.kind == .mesh) {
            try t.expectEqual(@as(u32, 2), prim.influences);
            try t.expectEqualSlices(u32, skin.?.joint_indices, prim.joint_indices);
            try t.expectEqualSlices(f32, skin.?.joint_weights, prim.joint_weights);
            try t.expectEqualStrings("/body/rig", prim.skeleton);
        }
    }
}
