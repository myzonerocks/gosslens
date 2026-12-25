//! An OpenColorIO configuration, read for what a colour pipeline asks of it:
//! the colour spaces it names, each with the transforms that take it to the
//! reference and back, the roles that alias them, and a processor from one
//! space to another built from those. The files a config points at come
//! from the host by name, as a look document's references do.
const std = @import("std");
const grade = @import("grade.zig");

pub const Error = error{ OutOfMemory, Malformed };

/// One transform as the config states it.
pub const Transform = union(enum) {
    matrix: grade.Matrix,
    exponent: [4]f64,
    cdl: grade.Correction,
    /// A decision list run backwards: the saturation, power, offset and slope undone in turn.
    cdl_reverse: grade.Correction,
    range: grade.Range,
    log: f64,
    /// A file by its name under the search path, and whether it runs inverse.
    file: struct { src: []const u8, inverse: bool },
    /// Another space's road to the reference, by the space's name.
    space: struct { src: []const u8, dst: []const u8 },
    group: []const Transform,
    /// A transform kind this reader does not run, by the name the config gave it.
    unsupported: []const u8,

    fn inverted(self: Transform) ?Transform {
        return switch (self) {
            .matrix => |m| if (invert3x4(m)) |inv| .{ .matrix = inv } else null,
            .exponent => |e| .{ .exponent = .{ 1 / e[0], 1 / e[1], 1 / e[2], 1 / e[3] } },
            .cdl => |c| .{ .cdl_reverse = c },
            .cdl_reverse => |c| .{ .cdl = c },
            .log => |b| .{ .log = -b },
            .file => |f| .{ .file = .{ .src = f.src, .inverse = !f.inverse } },
            .space => |s| .{ .space = .{ .src = s.dst, .dst = s.src } },
            else => null,
        };
    }
};

/// A colour space: its names, and its roads to and from the reference. A
/// space with only one road stated has the other derived by inversion.
pub const Space = struct {
    name: []const u8,
    family: []const u8 = "",
    to_reference: []const Transform = &.{},
    from_reference: []const Transform = &.{},
    has_to: bool = false,
    has_from: bool = false,
};

pub const Config = struct {
    spaces: []const Space,
    roles: []const [2][]const u8,
    search_path: []const []const u8,

    pub fn space(self: Config, name: []const u8) ?Space {
        for (self.roles) |role| if (std.mem.eql(u8, role[0], name)) return self.spaceNamed(role[1]);
        return self.spaceNamed(name);
    }

    fn spaceNamed(self: Config, name: []const u8) ?Space {
        for (self.spaces) |one| if (std.mem.eql(u8, one.name, name)) return one;
        return null;
    }
};

/// A file the host brings in by the name the config uses for it.
pub const Reference = grade.Reference;

/// Reads the configuration: the search path, the roles and every colour
/// space with its transforms. The format's own YAML is read for the subset a
/// configuration uses: keyed lines, nested lists and tagged flow mappings.
pub fn read(arena: std.mem.Allocator, document: []const u8) Error!Config {
    var spaces: std.ArrayList(Space) = .empty;
    var roles: std.ArrayList([2][]const u8) = .empty;
    var search: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, document, '\n');
    var section: enum { none, roles, spaces, search } = .none;
    var current: ?*Space = null;
    var road: enum { none, to, from } = .none;
    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, " \t\r");
        if (line.len == 0 or std.mem.trimStart(u8, line, " ")[0] == '#') continue;
        const indent = line.len - std.mem.trimStart(u8, line, " ").len;
        const text = line[indent..];
        if (indent == 0) {
            road = .none;
            current = null;
            if (std.mem.startsWith(u8, text, "roles:")) {
                section = .roles;
            } else if (std.mem.startsWith(u8, text, "colorspaces:")) {
                section = .spaces;
            } else if (std.mem.startsWith(u8, text, "search_path:")) {
                section = .search;
                const rest = std.mem.trim(u8, text["search_path:".len..], " ");
                if (rest.len > 0) {
                    var parts = std.mem.splitScalar(u8, std.mem.trim(u8, rest, "\"'"), ':');
                    while (parts.next()) |part| if (part.len > 0) try search.append(arena, part);
                }
            } else {
                section = .none;
            }
            continue;
        }
        switch (section) {
            .search => {
                if (std.mem.startsWith(u8, text, "- ")) try search.append(arena, std.mem.trim(u8, text[2..], " \"'"));
            },
            .roles => {
                const colon = std.mem.indexOfScalar(u8, text, ':') orelse continue;
                try roles.append(arena, .{ std.mem.trim(u8, text[0..colon], " "), std.mem.trim(u8, text[colon + 1 ..], " \"'") });
            },
            .spaces => {
                if (std.mem.startsWith(u8, text, "- !<ColorSpace>")) {
                    try spaces.append(arena, .{ .name = "" });
                    current = &spaces.items[spaces.items.len - 1];
                    road = .none;
                    continue;
                }
                const held = current orelse continue;
                if (std.mem.startsWith(u8, text, "name:")) {
                    held.name = std.mem.trim(u8, text["name:".len..], " \"'");
                } else if (std.mem.startsWith(u8, text, "family:")) {
                    held.family = std.mem.trim(u8, text["family:".len..], " \"'");
                } else if (std.mem.startsWith(u8, text, "to_reference:") or std.mem.startsWith(u8, text, "to_scene_reference:")) {
                    road = .to;
                    held.has_to = true;
                    const rest = std.mem.trim(u8, text[(std.mem.indexOfScalar(u8, text, ':').? + 1)..], " ");
                    if (rest.len > 0) held.to_reference = try transforms(arena, rest);
                } else if (std.mem.startsWith(u8, text, "from_reference:") or std.mem.startsWith(u8, text, "from_scene_reference:")) {
                    road = .from;
                    held.has_from = true;
                    const rest = std.mem.trim(u8, text[(std.mem.indexOfScalar(u8, text, ':').? + 1)..], " ");
                    if (rest.len > 0) held.from_reference = try transforms(arena, rest);
                } else if (std.mem.startsWith(u8, text, "- !<") and road != .none) {
                    // A child of a group spelled as a list under the road.
                    const one = try transform(arena, text[2..]);
                    const list = if (road == .to) &held.to_reference else &held.from_reference;
                    const grown = try arena.alloc(Transform, list.len + 1);
                    @memcpy(grown[0..list.len], list.*);
                    grown[list.len] = one;
                    list.* = grown;
                }
            },
            .none => {},
        }
    }
    const spaces_out = try spaces.toOwnedSlice(arena);
    errdefer arena.free(spaces_out);
    const roles_out = try roles.toOwnedSlice(arena);
    errdefer arena.free(roles_out);
    const search_out = try search.toOwnedSlice(arena);
    return .{ .spaces = spaces_out, .roles = roles_out, .search_path = search_out };
}

/// A road: one tagged transform, or a group whose children follow in a flow list.
fn transforms(arena: std.mem.Allocator, text: []const u8) Error![]const Transform {
    const one = try transform(arena, text);
    if (one == .group) return one.group;
    const out = try arena.alloc(Transform, 1);
    out[0] = one;
    return out;
}

/// One tagged flow mapping: `!<Kind> {key: value, key: [a, b]}`.
fn transform(arena: std.mem.Allocator, text: []const u8) Error!Transform {
    const open = std.mem.indexOf(u8, text, "!<") orelse return error.Malformed;
    const close = std.mem.indexOfScalarPos(u8, text, open, '>') orelse return error.Malformed;
    const kind = text[open + 2 .. close];
    // A group with no flow body lists its children on the lines below it.
    const body_start = std.mem.indexOfScalarPos(u8, text, close, '{') orelse return if (std.mem.eql(u8, kind, "GroupTransform")) .{ .group = &.{} } else .{ .unsupported = try arena.dupe(u8, kind) };
    const body_end = matching(text, body_start) orelse return error.Malformed;
    const body = text[body_start + 1 .. body_end];
    if (std.mem.eql(u8, kind, "MatrixTransform")) {
        var m: grade.Matrix = .{ .m = .{ .{ 1, 0, 0, 0 }, .{ 0, 1, 0, 0 }, .{ 0, 0, 1, 0 } } };
        var values: [16]f64 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };
        if (field(body, "matrix")) |list| _ = numbers(list, &values);
        var offset: [4]f64 = .{ 0, 0, 0, 0 };
        if (field(body, "offset")) |list| _ = numbers(list, &offset);
        for (0..3) |row| {
            for (0..3) |col| m.m[row][col] = values[row * 4 + col];
            m.m[row][3] = offset[row];
        }
        const held: Transform = .{ .matrix = m };
        return if (isInverse(body)) (held.inverted() orelse .{ .unsupported = "MatrixTransform inverse" }) else held;
    }
    if (std.mem.eql(u8, kind, "ExponentTransform")) {
        var e: [4]f64 = .{ 1, 1, 1, 1 };
        if (field(body, "value")) |list| {
            if (numbers(list, &e) == 1) e = .{ e[0], e[0], e[0], e[0] };
        }
        const held: Transform = .{ .exponent = e };
        return if (isInverse(body)) held.inverted().? else held;
    }
    if (std.mem.eql(u8, kind, "CDLTransform")) {
        var c: grade.Correction = .{};
        if (field(body, "slope")) |list| _ = numbers(list, &c.slope);
        if (field(body, "offset")) |list| _ = numbers(list, &c.offset);
        if (field(body, "power")) |list| _ = numbers(list, &c.power);
        if (field(body, "sat")) |list| {
            var s: [1]f64 = .{1};
            _ = numbers(list, &s);
            c.saturation = s[0];
        }
        return if (isInverse(body)) .{ .cdl_reverse = c } else .{ .cdl = c };
    }
    if (std.mem.eql(u8, kind, "RangeTransform")) {
        var r: grade.Range = .{};
        if (field(body, "min_in_value")) |v| r.min_in = number(v);
        if (field(body, "max_in_value")) |v| r.max_in = number(v);
        if (field(body, "min_out_value")) |v| r.min_out = number(v);
        if (field(body, "max_out_value")) |v| r.max_out = number(v);
        if (field(body, "style")) |v| r.clamp = !std.mem.eql(u8, std.mem.trim(u8, v, " \"'"), "noClamp");
        return .{ .range = r };
    }
    if (std.mem.eql(u8, kind, "LogTransform")) {
        var base: f64 = 2;
        if (field(body, "base")) |v| base = number(v) orelse 2;
        return .{ .log = if (isInverse(body)) -base else base };
    }
    if (std.mem.eql(u8, kind, "FileTransform")) {
        const src = field(body, "src") orelse return error.Malformed;
        return .{ .file = .{ .src = try arena.dupe(u8, std.mem.trim(u8, src, " \"'")), .inverse = isInverse(body) } };
    }
    if (std.mem.eql(u8, kind, "ColorSpaceTransform")) {
        const src = field(body, "src") orelse return error.Malformed;
        const dst = field(body, "dst") orelse return error.Malformed;
        return .{ .space = .{ .src = try arena.dupe(u8, std.mem.trim(u8, src, " \"'")), .dst = try arena.dupe(u8, std.mem.trim(u8, dst, " \"'")) } };
    }
    if (std.mem.eql(u8, kind, "GroupTransform")) {
        const children = field(body, "children") orelse return .{ .group = &.{} };
        var out: std.ArrayList(Transform) = .empty;
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, children, at, "!<")) |next| {
            const end = blk: {
                const brace = std.mem.indexOfScalarPos(u8, children, next, '{') orelse break :blk children.len;
                break :blk (matching(children, brace) orelse children.len - 1) + 1;
            };
            try out.append(arena, try transform(arena, children[next..end]));
            at = end;
        }
        return .{ .group = try out.toOwnedSlice(arena) };
    }
    return .{ .unsupported = try arena.dupe(u8, kind) };
}

fn isInverse(body: []const u8) bool {
    const d = field(body, "direction") orelse return false;
    return std.mem.eql(u8, std.mem.trim(u8, d, " \"'"), "inverse");
}

/// The index of the brace or bracket that closes the one at `open`.
fn matching(text: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    var i = open;
    while (i < text.len) : (i += 1) {
        switch (text[i]) {
            '{', '[' => depth += 1,
            '}', ']' => {
                depth -= 1;
                if (depth == 0) return i;
            },
            else => {},
        }
    }
    return null;
}

/// The value of a key inside a flow mapping: a scalar up to the next comma
/// at depth zero, or a whole bracketed list.
fn field(body: []const u8, key: []const u8) ?[]const u8 {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, body, at, key)) |found| {
        const after = found + key.len;
        const before_ok = found == 0 or body[found - 1] == ' ' or body[found - 1] == ',' or body[found - 1] == '{';
        if (before_ok and after < body.len and body[after] == ':') {
            var start = after + 1;
            while (start < body.len and body[start] == ' ') start += 1;
            if (start < body.len and (body[start] == '[' or body[start] == '{')) {
                const end = matching(body, start) orelse return null;
                return body[start .. end + 1];
            }
            var end = start;
            var depth: usize = 0;
            while (end < body.len) : (end += 1) {
                if (body[end] == '[' or body[end] == '{') depth += 1;
                if (body[end] == ']' or body[end] == '}') {
                    if (depth == 0) break;
                    depth -= 1;
                }
                if (body[end] == ',' and depth == 0) break;
            }
            return std.mem.trim(u8, body[start..end], " ");
        }
        at = after;
    }
    return null;
}

fn numbers(text: []const u8, out: []f64) usize {
    var count: usize = 0;
    var pieces = std.mem.tokenizeAny(u8, text, "[], \t");
    while (pieces.next()) |piece| {
        if (count >= out.len) break;
        out[count] = std.fmt.parseFloat(f64, piece) catch continue;
        count += 1;
    }
    return count;
}

fn number(text: []const u8) ?f64 {
    return std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \"'")) catch null;
}

fn invert3x4(m: grade.Matrix) ?grade.Matrix {
    const a = m.m;
    const det = a[0][0] * (a[1][1] * a[2][2] - a[1][2] * a[2][1]) - a[0][1] * (a[1][0] * a[2][2] - a[1][2] * a[2][0]) + a[0][2] * (a[1][0] * a[2][1] - a[1][1] * a[2][0]);
    if (@abs(det) < 1e-12) return null;
    const d = 1 / det;
    var inv: [3][4]f64 = undefined;
    inv[0][0] = (a[1][1] * a[2][2] - a[1][2] * a[2][1]) * d;
    inv[0][1] = (a[0][2] * a[2][1] - a[0][1] * a[2][2]) * d;
    inv[0][2] = (a[0][1] * a[1][2] - a[0][2] * a[1][1]) * d;
    inv[1][0] = (a[1][2] * a[2][0] - a[1][0] * a[2][2]) * d;
    inv[1][1] = (a[0][0] * a[2][2] - a[0][2] * a[2][0]) * d;
    inv[1][2] = (a[0][2] * a[1][0] - a[0][0] * a[1][2]) * d;
    inv[2][0] = (a[1][0] * a[2][1] - a[1][1] * a[2][0]) * d;
    inv[2][1] = (a[0][1] * a[2][0] - a[0][0] * a[2][1]) * d;
    inv[2][2] = (a[0][0] * a[1][1] - a[0][1] * a[1][0]) * d;
    // The inverse offset undoes the forward one after the inverse matrix.
    for (0..3) |row| inv[row][3] = -(inv[row][0] * a[0][3] + inv[row][1] * a[1][3] + inv[row][2] * a[2][3]);
    return .{ .m = inv };
}

/// A processor from one space to another: the source's road to the reference,
/// then the destination's road from it, every file read through the host's
/// documents. What cannot run is named and the colour passes it unchanged.
pub const Processor = struct {
    steps: []const Step,
    unsupported: []const []const u8,

    const Step = union(enum) {
        matrix: grade.Matrix,
        exponent: [4]f64,
        cdl: grade.Correction,
        cdl_reverse: grade.Correction,
        range: grade.Range,
        log: f64,
        look: grade.ProcessList,
    };

    pub fn apply(self: Processor, rgb_in: [3]f64) [3]f64 {
        var rgb = rgb_in;
        for (self.steps) |step| rgb = switch (step) {
            .matrix => |m| m.apply(rgb),
            .exponent => |e| .{ power(rgb[0], e[0]), power(rgb[1], e[1]), power(rgb[2], e[2]) },
            .cdl => |c| c.apply(rgb),
            .cdl_reverse => |c| (grade.CdlOp{ .correction = c, .reverse = true, .clamp = false }).apply(rgb),
            .range => |r| r.apply(rgb),
            .log => |base| if (base > 0)
                .{ logOf(rgb[0], base), logOf(rgb[1], base), logOf(rgb[2], base) }
            else
                .{ std.math.pow(f64, -base, rgb[0]), std.math.pow(f64, -base, rgb[1]), std.math.pow(f64, -base, rgb[2]) },
            .look => |l| l.apply(rgb),
        };
        return rgb;
    }

    fn power(v: f64, e: f64) f64 {
        return if (v <= 0) 0 else std.math.pow(f64, v, e);
    }

    fn logOf(v: f64, base: f64) f64 {
        return @log(@max(v, 1e-10)) / @log(base);
    }
};

pub fn processor(arena: std.mem.Allocator, config: Config, src: []const u8, dst: []const u8, references: []const Reference) Error!Processor {
    var steps: std.ArrayList(Processor.Step) = .empty;
    var unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const from = config.space(src) orelse return error.Malformed;
    const to = config.space(dst) orelse return error.Malformed;
    try walk(arena, config, roadTo(arena, from) catch &.{}, references, &steps, &unsupported, 0);
    try walk(arena, config, roadFrom(arena, to) catch &.{}, references, &steps, &unsupported, 0);
    const steps_out = try steps.toOwnedSlice(arena);
    errdefer arena.free(steps_out);
    const unsupported_out = try unsupported.toOwnedSlice(arena);
    return .{ .steps = steps_out, .unsupported = unsupported_out };
}

/// A space's road to the reference: as stated, else the stated road from it inverted in reverse order.
fn roadTo(arena: std.mem.Allocator, space: Space) Error![]const Transform {
    if (space.has_to) return space.to_reference;
    return reversed(arena, space.from_reference);
}

fn roadFrom(arena: std.mem.Allocator, space: Space) Error![]const Transform {
    if (space.has_from) return space.from_reference;
    return reversed(arena, space.to_reference);
}

fn reversed(arena: std.mem.Allocator, road: []const Transform) Error![]const Transform {
    const out = try arena.alloc(Transform, road.len);
    for (road, 0..) |one, i| out[road.len - 1 - i] = one.inverted() orelse .{ .unsupported = "inverse" };
    return out;
}

fn walk(arena: std.mem.Allocator, config: Config, road: []const Transform, references: []const Reference, steps: *std.ArrayList(Processor.Step), unsupported: *std.ArrayListUnmanaged([]const u8), depth: u32) Error!void {
    if (depth > 8) return error.Malformed;
    for (road) |one| switch (one) {
        .matrix => |m| try steps.append(arena, .{ .matrix = m }),
        .exponent => |e| try steps.append(arena, .{ .exponent = e }),
        .cdl => |c| try steps.append(arena, .{ .cdl = c }),
        .cdl_reverse => |c| try steps.append(arena, .{ .cdl_reverse = c }),
        .range => |r| try steps.append(arena, .{ .range = r }),
        .log => |b| try steps.append(arena, .{ .log = b }),
        .group => |children| try walk(arena, config, children, references, steps, unsupported, depth + 1),
        .space => |s| {
            const inner = try processor(arena, config, s.src, s.dst, references);
            try steps.appendSlice(arena, inner.steps);
            try unsupported.appendSlice(arena, inner.unsupported);
        },
        .file => |f| {
            var found: ?[]const u8 = null;
            for (references) |ref| if (std.mem.eql(u8, ref.path, f.src) or std.mem.endsWith(u8, ref.path, f.src)) {
                found = ref.document;
                break;
            };
            const document = found orelse {
                try unsupported.append(arena, f.src);
                continue;
            };
            if (f.inverse) {
                try unsupported.append(arena, try std.fmt.allocPrint(arena, "{s} inverse", .{f.src}));
                continue;
            }
            const look = grade.readProcessListWith(arena, document, unsupported, references) catch {
                try unsupported.append(arena, f.src);
                continue;
            };
            try steps.append(arena, .{ .look = look });
        },
        .unsupported => |name| try unsupported.append(arena, name),
    };
}

const t = std.testing;

test "a configuration's spaces, roles and roads read, and a processor runs one space to another" {
    var arena_state = std.heap.ArenaAllocator.init(t.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const config_text =
        \\ocio_profile_version: 2
        \\
        \\search_path: luts
        \\
        \\roles:
        \\  scene_linear: lin
        \\  color_timing: log
        \\
        \\colorspaces:
        \\  - !<ColorSpace>
        \\    name: lin
        \\    family: scene
        \\
        \\  - !<ColorSpace>
        \\    name: half
        \\    to_reference: !<MatrixTransform> {matrix: [0.5, 0, 0, 0, 0, 0.5, 0, 0, 0, 0, 0.5, 0, 0, 0, 0, 1], offset: [0.1, 0.1, 0.1, 0]}
        \\
        \\  - !<ColorSpace>
        \\    name: log
        \\    from_reference: !<GroupTransform>
        \\      children:
        \\        - !<ExponentTransform> {value: [2, 2, 2, 1]}
        \\        - !<CDLTransform> {slope: [1, 1, 1], offset: [0.05, 0.05, 0.05], power: [1, 1, 1], sat: 1}
        \\
        \\  - !<ColorSpace>
        \\    name: looked
        \\    to_reference: !<FileTransform> {src: warm.clf, interpolation: linear}
        \\
        \\  - !<ColorSpace>
        \\    name: strange
        \\    to_reference: !<BuiltinTransform> {style: ACES-AP1_to_CIE-XYZ-D65_BFD}
    ;
    const config = try read(arena, config_text);
    try t.expectEqual(@as(usize, 5), config.spaces.len);
    try t.expectEqualStrings("lin", config.space("scene_linear").?.name);
    // half -> reference: halve and add a tenth; reference -> log: square, then lift.
    const p = try processor(arena, config, "half", "color_timing", &.{});
    try t.expectEqual(@as(usize, 0), p.unsupported.len);
    const out = p.apply(.{ 1, 0.5, 0 });
    try t.expectApproxEqAbs(@as(f64, 0.36 + 0.05), out[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.1225 + 0.05), out[1], 1e-9);
    // The road stated one way serves the other way, inverted and reversed.
    const back = try processor(arena, config, "lin", "half", &.{});
    const half = back.apply(.{ 0.6, 0.6, 0.6 });
    try t.expectApproxEqAbs(@as(f64, 1.0), half[0], 1e-9);
    // The other way round the group inverts and reverses: the lift comes off,
    // then the square root, which is what the reference library answers.
    const unlog = try processor(arena, config, "color_timing", "half", &.{});
    try t.expectEqual(@as(usize, 0), unlog.unsupported.len);
    try t.expectApproxEqAbs(@as(f64, 0.521107), unlog.apply(.{ 0.18, 0.5, 0.9 })[0], 1e-5);
    // A file comes from the host; without it the space names what is missing.
    const warm =
        \\<ProcessList id="warm" compCLFversion="3.0">
        \\  <Matrix inBitDepth="32f" outBitDepth="32f"><Array dim="3 3 3">2 0 0 0 1 0 0 0 1</Array></Matrix>
        \\</ProcessList>
    ;
    const looked = try processor(arena, config, "looked", "lin", &.{.{ .path = "luts/warm.clf", .document = warm }});
    try t.expectEqual(@as(usize, 0), looked.unsupported.len);
    try t.expectApproxEqAbs(@as(f64, 0.5), looked.apply(.{ 0.25, 0.25, 0.25 })[0], 1e-9);
    const missing = try processor(arena, config, "looked", "lin", &.{});
    try t.expectEqualStrings("warm.clf", missing.unsupported[0]);
    // A transform kind outside this reader is named, never guessed.
    const strange = try processor(arena, config, "strange", "lin", &.{});
    try t.expectEqualStrings("BuiltinTransform", strange.unsupported[0]);
}
