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
    /// The layer or asset this prim references, where it states one.
    reference: []const u8 = "",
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
        } else if (std.mem.indexOf(u8, line, "xformOp:rotate") != null) {
            try diagnostics.append(arena, try arena.dupe(u8, "a rotation op, which this reader does not compose"));
        } else if (std.mem.indexOf(u8, line, "faceVertexCounts") != null) {
            held.faces = @intCast(countEntries(line));
        } else if (std.mem.indexOf(u8, line, "point3f[] points") != null) {
            held.points = @intCast(countEntries(line) / 3);
        } else if (std.mem.indexOf(u8, line, "references") != null) {
            if (std.mem.indexOfScalar(u8, line, '@')) |at| {
                const rest = line[at + 1 ..];
                if (std.mem.indexOfScalar(u8, rest, '@')) |close| held.reference = try arena.dupe(u8, rest[0..close]);
            }
        } else if (std.mem.indexOf(u8, line, "variantSet") != null or std.mem.indexOf(u8, line, "payload") != null or std.mem.indexOf(u8, line, "inherits") != null) {
            try diagnostics.append(arena, try arena.dupe(u8, line));
        }
    }

    out.prims = try prims.toOwnedSlice(arena);
    out.diagnostics = try diagnostics.toOwnedSlice(arena);
    return out;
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
