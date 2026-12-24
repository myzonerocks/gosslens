//! Reads a Universal Scene Description stage in its text form: the prims it
//! defines, what each one is, the transform it carries and the layers and
//! assets it points at. What this does not carry it names, so a caller knows
//! what it is not getting rather than finding out later.

const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed };

/// The most prims one stage may hold here. A stage past this is a scene for a
/// tool that streams it, not for a reader that holds it all.
pub const max_prims: usize = 4096;

/// What a prim is, as this reader carries it. A type outside this set is named
/// rather than read as something it is not.
pub const PrimKind = enum {
    xform,
    mesh,
    camera,
    light,
    scope,
    material,

    fn fromName(name: []const u8) ?PrimKind {
        if (std.mem.eql(u8, name, "Xform")) return .xform;
        if (std.mem.eql(u8, name, "Mesh")) return .mesh;
        if (std.mem.eql(u8, name, "Camera")) return .camera;
        if (std.mem.eql(u8, name, "Scope")) return .scope;
        if (std.mem.eql(u8, name, "Material")) return .material;
        if (std.mem.endsWith(u8, name, "Light")) return .light;
        return null;
    }
};

/// One prim: its path in the stage, what it is, the transform it carries, and
/// what it points at.
pub const Prim = struct {
    path: []const u8,
    kind: PrimKind,
    /// The local transform, as the stage's own ops compose it. A stage that
    /// states none leaves this the identity.
    transform: [16]f64 = .{
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    },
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
    /// What the stage held that this reader does not carry.
    diagnostics: []const []const u8 = &.{},
};

fn quoted(text: []const u8) ?[]const u8 {
    const open = std.mem.indexOfScalar(u8, text, '"') orelse return null;
    const rest = text[open + 1 ..];
    const close = std.mem.indexOfScalar(u8, rest, '"') orelse return null;
    return rest[0..close];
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

/// Reads the stage. Every slice points into the source or into the arena the
/// caller passed, so nothing here outlives what the caller owns.
pub fn read(arena: std.mem.Allocator, source: []const u8) Error!Stage {
    if (!std.mem.startsWith(u8, std.mem.trimStart(u8, source, " \t\r\n"), "#usda")) return error.Malformed;

    var out: Stage = .{};
    var prims: std.ArrayList(Prim) = .empty;
    var diagnostics: std.ArrayList([]const u8) = .empty;

    // One prim still open, and the nesting it was opened at, so a stage of
    // prims inside prims closes each at its own brace.
    const Open = struct { prim: Prim, depth: usize };
    var open: std.ArrayList(Open) = .empty;
    var names: std.ArrayList([]const u8) = .empty;
    var depth: usize = 0;

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or std.mem.startsWith(u8, line, "#")) continue;
        const rhs = if (std.mem.indexOfScalar(u8, line, '=')) |at| line[at + 1 ..] else line;

        if (std.mem.startsWith(u8, line, "upAxis")) {
            if (quoted(line)) |held| out.up_axis = try arena.dupe(u8, held);
            continue;
        }
        if (std.mem.startsWith(u8, line, "metersPerUnit")) {
            var held: [1]f64 = undefined;
            if (numbers(rhs, &held) == 1) out.metres_per_unit = held[0];
            continue;
        }
        if (std.mem.startsWith(u8, line, "defaultPrim")) {
            if (quoted(line)) |held| out.default_prim = try arena.dupe(u8, held);
            continue;
        }

        if (std.mem.startsWith(u8, line, "def ") or std.mem.startsWith(u8, line, "over ") or std.mem.startsWith(u8, line, "class ")) {
            const name = quoted(line) orelse continue;
            if (!std.mem.startsWith(u8, line, "def ")) {
                try diagnostics.append(arena, try std.fmt.allocPrint(arena, "a prim this reader does not compose: {s}", .{line}));
                continue;
            }
            const type_end = std.mem.indexOfScalar(u8, line, '"') orelse line.len;
            const type_text = std.mem.trim(u8, line["def ".len..type_end], " \t");
            const kind = PrimKind.fromName(type_text) orelse {
                try diagnostics.append(arena, try std.fmt.allocPrint(arena, "prim type {s}", .{if (type_text.len > 0) type_text else "none stated"}));
                continue;
            };
            try names.append(arena, try arena.dupe(u8, name));
            var path: std.ArrayList(u8) = .empty;
            for (names.items) |part| {
                try path.append(arena, '/');
                try path.appendSlice(arena, part);
            }
            try open.append(arena, .{ .prim = .{ .path = try path.toOwnedSlice(arena), .kind = kind }, .depth = depth });
            continue;
        }

        if (std.mem.indexOfScalar(u8, line, '{') != null) {
            depth += 1;
            continue;
        }
        if (std.mem.indexOfScalar(u8, line, '}') != null) {
            if (depth > 0) depth -= 1;
            if (open.items.len > 0 and open.items[open.items.len - 1].depth == depth) {
                if (prims.items.len >= max_prims) return error.Malformed;
                try prims.append(arena, open.pop().?.prim);
                if (names.items.len > 0) _ = names.pop();
            }
            continue;
        }

        if (open.items.len == 0) continue;
        const held = &open.items[open.items.len - 1].prim;
        if (std.mem.indexOf(u8, line, "xformOp:transform") != null) {
            var values: [16]f64 = @splat(0);
            if (numbers(rhs, &values) == 16) held.transform = values;
        } else if (std.mem.indexOf(u8, line, "xformOp:translate") != null) {
            var values: [3]f64 = @splat(0);
            if (numbers(rhs, &values) == 3) {
                held.transform = multiply(held.transform, .{
                    1,         0,         0,         0,
                    0,         1,         0,         0,
                    0,         0,         1,         0,
                    values[0], values[1], values[2], 1,
                });
            }
        } else if (std.mem.indexOf(u8, line, "xformOp:scale") != null) {
            var values: [3]f64 = @splat(0);
            if (numbers(rhs, &values) == 3) {
                held.transform = multiply(held.transform, .{
                    values[0], 0,         0,         0,
                    0,         values[1], 0,         0,
                    0,         0,         values[2], 0,
                    0,         0,         0,         1,
                });
            }
        } else if (std.mem.indexOf(u8, line, "xformOp:orient") != null) {
            var values: [4]f64 = @splat(0);
            // The stage writes a quaternion real part first, which is the
            // order the format states rather than the order a matrix wants.
            if (numbers(rhs, &values) == 4) held.transform = multiply(held.transform, fromQuaternion(values[0], values[1], values[2], values[3]));
        } else if (std.mem.indexOf(u8, line, "xformOp:rotateXYZ") != null) {
            var values: [3]f64 = @splat(0);
            if (numbers(rhs, &values) == 3) held.transform = multiply(held.transform, fromEuler(values[0], values[1], values[2]));
        } else if (std.mem.indexOf(u8, line, "xformOp:rotateX") != null) {
            var values: [1]f64 = @splat(0);
            if (numbers(rhs, &values) == 1) held.transform = multiply(held.transform, fromEuler(values[0], 0, 0));
        } else if (std.mem.indexOf(u8, line, "xformOp:rotateY") != null) {
            var values: [1]f64 = @splat(0);
            if (numbers(rhs, &values) == 1) held.transform = multiply(held.transform, fromEuler(0, values[0], 0));
        } else if (std.mem.indexOf(u8, line, "xformOp:rotateZ") != null) {
            var values: [1]f64 = @splat(0);
            if (numbers(rhs, &values) == 1) held.transform = multiply(held.transform, fromEuler(0, 0, values[0]));
        } else if (std.mem.indexOf(u8, line, "faceVertexCounts") != null) {
            held.face_counts = try wholeNumbers(arena, line);
            held.faces = @intCast(held.face_counts.len);
        } else if (std.mem.indexOf(u8, line, "faceVertexIndices") != null) {
            held.face_indices = try wholeNumbers(arena, line);
        } else if (std.mem.indexOf(u8, line, "point3f[] points") != null) {
            held.point_values = try realNumbers(arena, line);
            held.points = @intCast(held.point_values.len / 3);
        } else if (std.mem.indexOf(u8, line, "references") != null) {
            if (asset(line)) |held_asset| held.reference = try arena.dupe(u8, held_asset);
        } else if (std.mem.indexOf(u8, line, "payload") != null) {
            if (asset(line)) |held_asset| held.payload = try arena.dupe(u8, held_asset);
        } else if (std.mem.indexOf(u8, line, "material:binding") != null) {
            if (std.mem.indexOfScalar(u8, line, '<')) |at| {
                const rest = line[at + 1 ..];
                if (std.mem.indexOfScalar(u8, rest, '>')) |close| held.material = try arena.dupe(u8, rest[0..close]);
            }
        } else if (std.mem.startsWith(u8, line, "uniform token purpose")) {
            if (quoted(line)) |held_text| held.purpose = try arena.dupe(u8, held_text);
        } else if (std.mem.startsWith(u8, line, "token visibility")) {
            if (quoted(line)) |held_text| held.visible = !std.mem.eql(u8, held_text, "invisible");
        } else if (std.mem.indexOf(u8, line, "instanceable") != null) {
            held.instanceable = std.mem.indexOf(u8, rhs, "true") != null;
        } else if (std.mem.startsWith(u8, line, "variantSet ")) {
            if (quoted(line)) |held_text| held.variant_set = try arena.dupe(u8, held_text);
        } else if (std.mem.startsWith(u8, line, "variants = ") or std.mem.indexOf(u8, line, "string variantName") != null) {
            if (quoted(line)) |held_text| held.variant = try arena.dupe(u8, held_text);
        } else if (std.mem.indexOf(u8, line, "inherits") != null or std.mem.indexOf(u8, line, "specializes") != null) {
            try diagnostics.append(arena, try arena.dupe(u8, line));
        }
    }

    out.prims = try prims.toOwnedSlice(arena);
    out.diagnostics = try diagnostics.toOwnedSlice(arena);
    return out;
}

/// The asset path a line names, between the format's own at-signs.
fn asset(line: []const u8) ?[]const u8 {
    const at = std.mem.indexOfScalar(u8, line, '@') orelse return null;
    const rest = line[at + 1 ..];
    const close = std.mem.indexOfScalar(u8, rest, '@') orelse return null;
    if (close == 0) return null;
    return rest[0..close];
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

/// How many values a bracketed list holds, counted by its separators so a
/// reader sizes what it would build without parsing every number.
fn countEntries(line: []const u8) usize {
    const open = std.mem.indexOfScalar(u8, line, '[') orelse return 0;
    const close = std.mem.lastIndexOfScalar(u8, line, ']') orelse return 0;
    if (close <= open + 1) return 0;
    const inner = line[open + 1 .. close];
    var count: usize = 1;
    for (inner) |char| {
        if (char == ',') count += 1;
    }
    return count;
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

test "a stage reads its prims, their transforms and what it is not given" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const stage = try read(arena.allocator(), sample);

    try t.expectEqualStrings("Z", stage.up_axis);
    try t.expectEqualStrings("world", stage.default_prim);
    try t.expectApproxEqAbs(@as(f64, 0.01), stage.metres_per_unit, 1e-9);
    try t.expectEqual(@as(usize, 2), stage.prims.len);

    // The mesh closes first, so it is the first prim read, at its own path.
    const mesh = stage.prims[0];
    try t.expectEqual(PrimKind.mesh, mesh.kind);
    try t.expectEqualStrings("/world/panel", mesh.path);
    try t.expectEqual(@as(u32, 2), mesh.faces);
    try t.expectEqual(@as(u32, 4), mesh.points);

    const world = stage.prims[1];
    try t.expectEqual(PrimKind.xform, world.kind);
    try t.expectEqualStrings("/world", world.path);
    // Translated then scaled, which is the order the stage wrote them.
    try t.expectApproxEqAbs(@as(f64, 2), world.transform[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 2), world.transform[12], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 6), world.transform[14], 1e-9);

    // The untyped prim carrying a reference is named rather than read.
    try t.expect(stage.diagnostics.len >= 1);
}

test "a document that is not a stage is refused" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectError(error.Malformed, read(arena.allocator(), "{\"not\": \"a stage\"}"));
    try t.expectError(error.Malformed, read(arena.allocator(), ""));
}

test "a stage states its own matrix where it carries one" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const stage = try read(arena.allocator(),
        \\#usda 1.0
        \\def Xform "rig"
        \\{
        \\    matrix4d xformOp:transform = ( (1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (4, 5, 6, 1) )
        \\}
    );
    try t.expectEqual(@as(usize, 1), stage.prims.len);
    try t.expectApproxEqAbs(@as(f64, 4), stage.prims[0].transform[12], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 6), stage.prims[0].transform[14], 1e-9);
}
