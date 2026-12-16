//! Scalable vector graphics, read into the path a shape node draws. Only the
//! geometry: the elements and attributes that describe shapes, mapped into the
//! unit square. Anything else is reported, so a drawing that loses a gradient
//! says so rather than arriving quietly wrong.

const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed };

/// The most commands one drawing yields, which matches what a lens path holds.
pub const max_commands: usize = 4096;

pub const Op = enum(u8) { move, line, quad, cubic, close };

/// One command, in the unit square with the origin at the top left, which is
/// the space a shape node draws in.
pub const Command = struct {
    op: Op,
    p: [6]f32 = @splat(0),
};

/// One shape of a drawing: its path, and the paint the element asked for.
/// One stop of a gradient: where it sits along the gradient's own axis, and
/// the colour and opacity it holds there.
pub const Stop = struct {
    offset: f32 = 0,
    color: [4]f32 = .{ 0, 0, 0, 1 },
};

/// A gradient a drawing paints with, by the name it is referenced under. A
/// linear one runs between two points, a radial one out from a centre, both in
/// the same unit square the shapes land in.
pub const Gradient = struct {
    id: []const u8,
    kind: enum { linear, radial },
    /// A linear gradient's two ends, or a radial one's centre in the first
    /// pair with its radius in the first element of the second.
    from: [2]f32 = .{ 0, 0 },
    to: [2]f32 = .{ 1, 0 },
    stops: []const Stop = &.{},
};

pub const Shape = struct {
    commands: []const Command,
    fill: [4]f32 = .{ 0, 0, 0, 1 },
    stroke: [4]f32 = .{ 0, 0, 0, 0 },
    stroke_width: f32 = 0,
    even_odd: bool = false,
    /// The gradient this shape is painted with, by index into the read's own
    /// list, where its fill named one.
    fill_gradient: ?u32 = null,
};

pub const Read = struct {
    shapes: []const Shape,
    /// The gradients the drawing declared, which a shape's fill may name.
    gradients: []const Gradient = &.{},
    /// What the drawing held that this reader does not carry, by element or
    /// attribute name.
    diagnostics: []const []const u8,
    /// The box the coordinates were read against, so a caller knows what the
    /// unit square was scaled from.
    view_box: [4]f32 = .{ 0, 0, 1, 1 },
};

const Cursor = struct {
    text: []const u8,
    at: usize = 0,

    fn skipSpace(self: *Cursor) void {
        while (self.at < self.text.len and (std.ascii.isWhitespace(self.text[self.at]) or self.text[self.at] == ',')) self.at += 1;
    }

    fn number(self: *Cursor) ?f32 {
        self.skipSpace();
        const start = self.at;
        if (self.at < self.text.len and (self.text[self.at] == '-' or self.text[self.at] == '+')) self.at += 1;
        var digits = false;
        while (self.at < self.text.len and std.ascii.isDigit(self.text[self.at])) : (self.at += 1) digits = true;
        if (self.at < self.text.len and self.text[self.at] == '.') {
            self.at += 1;
            while (self.at < self.text.len and std.ascii.isDigit(self.text[self.at])) : (self.at += 1) digits = true;
        }
        if (!digits) {
            self.at = start;
            return null;
        }
        if (self.at < self.text.len and (self.text[self.at] == 'e' or self.text[self.at] == 'E')) {
            const mark = self.at;
            self.at += 1;
            if (self.at < self.text.len and (self.text[self.at] == '-' or self.text[self.at] == '+')) self.at += 1;
            var exponent = false;
            while (self.at < self.text.len and std.ascii.isDigit(self.text[self.at])) : (self.at += 1) exponent = true;
            if (!exponent) self.at = mark;
        }
        return std.fmt.parseFloat(f32, self.text[start..self.at]) catch null;
    }

    fn command(self: *Cursor) ?u8 {
        self.skipSpace();
        if (self.at >= self.text.len) return null;
        const held = self.text[self.at];
        if (std.ascii.isAlphabetic(held)) {
            self.at += 1;
            return held;
        }
        return null;
    }
};

/// The value of one attribute of an element, or null. Quotes are either kind,
/// as the format allows.
pub fn attribute(element: []const u8, name: []const u8) ?[]const u8 {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, element, at, name)) |found| {
        at = found + name.len;
        // The name must stand alone: "stroke" must not match "stroke-width".
        if (found > 0 and (std.ascii.isAlphanumeric(element[found - 1]) or element[found - 1] == '-')) continue;
        var cursor = at;
        while (cursor < element.len and std.ascii.isWhitespace(element[cursor])) cursor += 1;
        if (cursor >= element.len or element[cursor] != '=') continue;
        cursor += 1;
        while (cursor < element.len and std.ascii.isWhitespace(element[cursor])) cursor += 1;
        if (cursor >= element.len) return null;
        const quote = element[cursor];
        if (quote != '"' and quote != '\'') return null;
        cursor += 1;
        const end = std.mem.indexOfScalarPos(u8, element, cursor, quote) orelse return null;
        return element[cursor..end];
    }
    return null;
}

fn attributeFloat(element: []const u8, name: []const u8, fallback: f32) f32 {
    const text = attribute(element, name) orelse return fallback;
    var cursor: Cursor = .{ .text = text };
    return cursor.number() orelse fallback;
}

/// A colour by name, by hash, or none. Only the handful of keywords a drawing
/// actually uses; anything else is reported by the caller.
fn color(text: []const u8) ?[4]f32 {
    if (std.mem.eql(u8, text, "none")) return .{ 0, 0, 0, 0 };
    if (std.mem.eql(u8, text, "black")) return .{ 0, 0, 0, 1 };
    if (std.mem.eql(u8, text, "white")) return .{ 1, 1, 1, 1 };
    if (std.mem.eql(u8, text, "red")) return .{ 1, 0, 0, 1 };
    if (std.mem.eql(u8, text, "green")) return .{ 0, 0.5, 0, 1 };
    if (std.mem.eql(u8, text, "blue")) return .{ 0, 0, 1, 1 };
    if (text.len == 0 or text[0] != '#') return null;

    const digits = text[1..];
    const expand = digits.len == 3;
    if (digits.len != 3 and digits.len != 6) return null;
    var out: [4]f32 = .{ 0, 0, 0, 1 };
    for (0..3) |channel| {
        const slice = if (expand) digits[channel .. channel + 1] else digits[channel * 2 .. channel * 2 + 2];
        const value = std.fmt.parseInt(u16, slice, 16) catch return null;
        out[channel] = @as(f32, @floatFromInt(if (expand) value * 17 else value)) / 255.0;
    }
    return out;
}

/// A 2D affine transform in the order SVG writes it: a b c d e f, mapping
/// (x, y) to (a x + c y + e, b x + d y + f).
pub const Affine = [6]f32;

pub const identity: Affine = .{ 1, 0, 0, 1, 0, 0 };

fn compose(outer: Affine, inner: Affine) Affine {
    return .{
        outer[0] * inner[0] + outer[2] * inner[1],
        outer[1] * inner[0] + outer[3] * inner[1],
        outer[0] * inner[2] + outer[2] * inner[3],
        outer[1] * inner[2] + outer[3] * inner[3],
        outer[0] * inner[4] + outer[2] * inner[5] + outer[4],
        outer[1] * inner[4] + outer[3] * inner[5] + outer[5],
    };
}

/// A drawing's own transform attribute, as the list of operations it is: each
/// one applied in the order written, which is how SVG composes them.
pub fn readTransform(text: []const u8) Affine {
    var held: Affine = identity;
    var at: usize = 0;
    while (at < text.len) {
        const open = std.mem.indexOfScalarPos(u8, text, at, '(') orelse break;
        const close = std.mem.indexOfScalarPos(u8, text, open, ')') orelse break;
        const name = std.mem.trim(u8, text[at..open], " \t\r\n,");
        var cursor: Cursor = .{ .text = text[open + 1 .. close] };
        var numbers: [6]f32 = @splat(0);
        var count: usize = 0;
        while (count < numbers.len) : (count += 1) {
            numbers[count] = cursor.number() orelse break;
        }
        at = close + 1;

        const operation: ?Affine = if (std.mem.eql(u8, name, "translate"))
            .{ 1, 0, 0, 1, numbers[0], if (count > 1) numbers[1] else 0 }
        else if (std.mem.eql(u8, name, "scale"))
            .{ numbers[0], 0, 0, if (count > 1) numbers[1] else numbers[0], 0, 0 }
        else if (std.mem.eql(u8, name, "rotate")) blk: {
            const radians = numbers[0] * std.math.pi / 180.0;
            const turn: Affine = .{ @cos(radians), @sin(radians), -@sin(radians), @cos(radians), 0, 0 };
            if (count < 3) break :blk turn;
            // A rotation about a point is the point, the turn, and back.
            const to_point: Affine = .{ 1, 0, 0, 1, numbers[1], numbers[2] };
            const from_point: Affine = .{ 1, 0, 0, 1, -numbers[1], -numbers[2] };
            break :blk compose(compose(to_point, turn), from_point);
        } else if (std.mem.eql(u8, name, "matrix"))
            .{ numbers[0], numbers[1], numbers[2], numbers[3], numbers[4], numbers[5] }
        else if (std.mem.eql(u8, name, "skewX")) blk: {
            break :blk .{ 1, 0, @tan(numbers[0] * std.math.pi / 180.0), 1, 0, 0 };
        } else if (std.mem.eql(u8, name, "skewY")) blk: {
            break :blk .{ 1, @tan(numbers[0] * std.math.pi / 180.0), 0, 1, 0, 0 };
        } else null;

        if (operation) |held_operation| held = compose(held, held_operation);
    }
    return held;
}

const Space = struct {
    origin: [2]f32,
    scale: [2]f32,
    /// The element's own transform, applied in the drawing's coordinates
    /// before the view box maps them into the unit square.
    transform: Affine = identity,

    fn map(self: Space, x: f32, y: f32) [2]f32 {
        const tx = self.transform[0] * x + self.transform[2] * y + self.transform[4];
        const ty = self.transform[1] * x + self.transform[3] * y + self.transform[5];
        return .{ (tx - self.origin[0]) * self.scale[0], (ty - self.origin[1]) * self.scale[1] };
    }
};

fn appendCurve(out: *std.ArrayList(Command), arena: std.mem.Allocator, space: Space, controls: [6]f32) Error!void {
    const c1 = space.map(controls[0], controls[1]);
    const c2 = space.map(controls[2], controls[3]);
    const end = space.map(controls[4], controls[5]);
    try out.append(arena, .{ .op = .cubic, .p = .{ c1[0], c1[1], c2[0], c2[1], end[0], end[1] } });
}

/// Reads a path's own `d` attribute. Arcs are reported rather than flattened,
/// because an arc drawn as a line is a drawing nobody authored.
fn readPath(arena: std.mem.Allocator, d: []const u8, space: Space, diagnostics: *std.ArrayList([]const u8)) Error![]const Command {
    var out: std.ArrayList(Command) = .empty;
    var cursor: Cursor = .{ .text = d };
    var pen: [2]f32 = .{ 0, 0 };
    var start: [2]f32 = .{ 0, 0 };
    var last_control: [2]f32 = .{ 0, 0 };
    var previous: u8 = 0;

    while (cursor.command()) |raw| {
        const relative = std.ascii.isLower(raw);
        const op = std.ascii.toUpper(raw);
        if (op == 'A') {
            try diagnostics.append(arena, "path arc");
            // Step over the arc's seven numbers so the rest of the path reads.
            for (0..7) |_| _ = cursor.number();
            previous = op;
            continue;
        }
        var first = true;
        while (true) {
            const before = cursor.at;
            switch (op) {
                'M', 'L', 'T' => {
                    const x = cursor.number() orelse break;
                    const y = cursor.number() orelse break;
                    const point: [2]f32 = if (relative) .{ pen[0] + x, pen[1] + y } else .{ x, y };
                    const mapped = space.map(point[0], point[1]);
                    if (op == 'M' and first) {
                        try out.append(arena, .{ .op = .move, .p = .{ mapped[0], mapped[1], 0, 0, 0, 0 } });
                        start = point;
                    } else if (op == 'T') {
                        // A smooth quadratic reflects the last control point.
                        const reflected: [2]f32 = if (previous == 'Q' or previous == 'T')
                            .{ 2 * pen[0] - last_control[0], 2 * pen[1] - last_control[1] }
                        else
                            pen;
                        const control = space.map(reflected[0], reflected[1]);
                        try out.append(arena, .{ .op = .quad, .p = .{ control[0], control[1], mapped[0], mapped[1], 0, 0 } });
                        last_control = reflected;
                    } else {
                        try out.append(arena, .{ .op = .line, .p = .{ mapped[0], mapped[1], 0, 0, 0, 0 } });
                    }
                    pen = point;
                },
                'H', 'V' => {
                    const value = cursor.number() orelse break;
                    const point: [2]f32 = if (op == 'H')
                        .{ if (relative) pen[0] + value else value, pen[1] }
                    else
                        .{ pen[0], if (relative) pen[1] + value else value };
                    const mapped = space.map(point[0], point[1]);
                    try out.append(arena, .{ .op = .line, .p = .{ mapped[0], mapped[1], 0, 0, 0, 0 } });
                    pen = point;
                },
                'C', 'S' => {
                    var c1: [2]f32 = undefined;
                    if (op == 'C') {
                        const x1 = cursor.number() orelse break;
                        const y1 = cursor.number() orelse break;
                        c1 = if (relative) .{ pen[0] + x1, pen[1] + y1 } else .{ x1, y1 };
                    } else {
                        c1 = if (previous == 'C' or previous == 'S')
                            .{ 2 * pen[0] - last_control[0], 2 * pen[1] - last_control[1] }
                        else
                            pen;
                    }
                    const x2 = cursor.number() orelse break;
                    const y2 = cursor.number() orelse break;
                    const x = cursor.number() orelse break;
                    const y = cursor.number() orelse break;
                    const c2: [2]f32 = if (relative) .{ pen[0] + x2, pen[1] + y2 } else .{ x2, y2 };
                    const end: [2]f32 = if (relative) .{ pen[0] + x, pen[1] + y } else .{ x, y };
                    try appendCurve(&out, arena, space, .{ c1[0], c1[1], c2[0], c2[1], end[0], end[1] });
                    last_control = c2;
                    pen = end;
                },
                'Q' => {
                    const x1 = cursor.number() orelse break;
                    const y1 = cursor.number() orelse break;
                    const x = cursor.number() orelse break;
                    const y = cursor.number() orelse break;
                    const control: [2]f32 = if (relative) .{ pen[0] + x1, pen[1] + y1 } else .{ x1, y1 };
                    const end: [2]f32 = if (relative) .{ pen[0] + x, pen[1] + y } else .{ x, y };
                    const mapped_control = space.map(control[0], control[1]);
                    const mapped_end = space.map(end[0], end[1]);
                    try out.append(arena, .{ .op = .quad, .p = .{ mapped_control[0], mapped_control[1], mapped_end[0], mapped_end[1], 0, 0 } });
                    last_control = control;
                    pen = end;
                },
                'Z' => {
                    try out.append(arena, .{ .op = .close });
                    pen = start;
                    break;
                },
                else => {
                    try diagnostics.append(arena, "path command");
                    break;
                },
            }
            first = false;
            if (cursor.at == before) break;
            if (out.items.len >= max_commands) return error.Malformed;
            cursor.skipSpace();
            if (cursor.at >= d.len or std.ascii.isAlphabetic(d[cursor.at])) break;
        }
        previous = op;
    }
    return out.toOwnedSlice(arena);
}

fn rectangleCommands(arena: std.mem.Allocator, space: Space, x: f32, y: f32, w: f32, h: f32) Error![]const Command {
    var out: std.ArrayList(Command) = .empty;
    const corners = [_][2]f32{ .{ x, y }, .{ x + w, y }, .{ x + w, y + h }, .{ x, y + h } };
    for (corners, 0..) |corner, index| {
        const mapped = space.map(corner[0], corner[1]);
        try out.append(arena, .{
            .op = if (index == 0) .move else .line,
            .p = .{ mapped[0], mapped[1], 0, 0, 0, 0 },
        });
    }
    try out.append(arena, .{ .op = .close });
    return out.toOwnedSlice(arena);
}

/// An ellipse as four cubics, which is the standard approximation and exact
/// enough that no eye finds the joins.
fn ellipseCommands(arena: std.mem.Allocator, space: Space, cx: f32, cy: f32, rx: f32, ry: f32) Error![]const Command {
    const k: f32 = 0.5522847498;
    var out: std.ArrayList(Command) = .empty;
    const start = space.map(cx + rx, cy);
    try out.append(arena, .{ .op = .move, .p = .{ start[0], start[1], 0, 0, 0, 0 } });
    const arcs = [_][6]f32{
        .{ cx + rx, cy + ry * k, cx + rx * k, cy + ry, cx, cy + ry },
        .{ cx - rx * k, cy + ry, cx - rx, cy + ry * k, cx - rx, cy },
        .{ cx - rx, cy - ry * k, cx - rx * k, cy - ry, cx, cy - ry },
        .{ cx + rx * k, cy - ry, cx + rx, cy - ry * k, cx + rx, cy },
    };
    for (arcs) |arc| try appendCurve(&out, arena, space, arc);
    try out.append(arena, .{ .op = .close });
    return out.toOwnedSlice(arena);
}

fn pointsCommands(arena: std.mem.Allocator, space: Space, points: []const u8, closed: bool) Error![]const Command {
    var out: std.ArrayList(Command) = .empty;
    var cursor: Cursor = .{ .text = points };
    var first = true;
    while (true) {
        const x = cursor.number() orelse break;
        const y = cursor.number() orelse break;
        const mapped = space.map(x, y);
        try out.append(arena, .{ .op = if (first) .move else .line, .p = .{ mapped[0], mapped[1], 0, 0, 0, 0 } });
        first = false;
    }
    if (closed and out.items.len > 0) try out.append(arena, .{ .op = .close });
    return out.toOwnedSlice(arena);
}

fn paintOf(element: []const u8, name: []const u8, fallback: [4]f32, arena: std.mem.Allocator, diagnostics: *std.ArrayList([]const u8)) Error![4]f32 {
    const text = attribute(element, name) orelse return fallback;
    if (color(text)) |held| return held;
    // A gradient reference is resolved against the gradients the drawing
    // declared; anything else named this way is a paint nothing here reads.
    if (referenceOf(text) == null) {
        try diagnostics.append(arena, try std.fmt.allocPrint(arena, "{s} {s}", .{ name, text }));
    }
    return fallback;
}

/// Reads a drawing's shapes. Coordinates land in the unit square by the view
/// box, so a drawing scales to whatever rectangle a node draws at.
pub fn read(arena: std.mem.Allocator, source: []const u8) Error!Read {
    var shapes: std.ArrayList(Shape) = .empty;
    var diagnostics: std.ArrayList([]const u8) = .empty;

    var view_box: [4]f32 = .{ 0, 0, 1, 1 };
    if (std.mem.indexOf(u8, source, "<svg")) |svg_at| {
        const element_end = std.mem.indexOfScalarPos(u8, source, svg_at, '>') orelse return error.Malformed;
        const svg = source[svg_at..element_end];
        if (attribute(svg, "viewBox")) |box| {
            var cursor: Cursor = .{ .text = box };
            for (0..4) |index| view_box[index] = cursor.number() orelse return error.Malformed;
        } else {
            view_box[2] = attributeFloat(svg, "width", 1);
            view_box[3] = attributeFloat(svg, "height", 1);
        }
    } else return error.Malformed;
    if (!(view_box[2] > 0) or !(view_box[3] > 0)) return error.Malformed;

    const space: Space = .{
        .origin = .{ view_box[0], view_box[1] },
        .scale = .{ 1.0 / view_box[2], 1.0 / view_box[3] },
    };

    // The gradients first, so a shape naming one resolves it however the
    // drawing ordered its own elements.
    const gradients = try readGradients(arena, source, space);

    var at: usize = 0;
    while (std.mem.indexOfScalarPos(u8, source, at, '<')) |open| {
        const close = std.mem.indexOfScalarPos(u8, source, open, '>') orelse break;
        const element = source[open..close];
        at = close + 1;
        if (element.len < 2 or element[1] == '/' or element[1] == '?' or element[1] == '!') continue;

        var name_end: usize = 1;
        while (name_end < element.len and !std.ascii.isWhitespace(element[name_end])) name_end += 1;
        const tag = element[1..name_end];

        // An element's own transform acts in the drawing's coordinates, so it
        // rides the space the geometry is read through rather than being
        // reported as something the reader dropped.
        var drawn_space = space;
        if (attribute(element, "transform")) |text| drawn_space.transform = readTransform(text);

        const commands: ?[]const Command = if (std.mem.eql(u8, tag, "path")) blk: {
            const d = attribute(element, "d") orelse break :blk null;
            break :blk try readPath(arena, d, drawn_space, &diagnostics);
        } else if (std.mem.eql(u8, tag, "rect")) blk: {
            break :blk try rectangleCommands(
                arena,
                drawn_space,
                attributeFloat(element, "x", 0),
                attributeFloat(element, "y", 0),
                attributeFloat(element, "width", 0),
                attributeFloat(element, "height", 0),
            );
        } else if (std.mem.eql(u8, tag, "circle")) blk: {
            const r = attributeFloat(element, "r", 0);
            break :blk try ellipseCommands(arena, drawn_space, attributeFloat(element, "cx", 0), attributeFloat(element, "cy", 0), r, r);
        } else if (std.mem.eql(u8, tag, "ellipse")) blk: {
            break :blk try ellipseCommands(
                arena,
                drawn_space,
                attributeFloat(element, "cx", 0),
                attributeFloat(element, "cy", 0),
                attributeFloat(element, "rx", 0),
                attributeFloat(element, "ry", 0),
            );
        } else if (std.mem.eql(u8, tag, "line")) blk: {
            const from = space.map(attributeFloat(element, "x1", 0), attributeFloat(element, "y1", 0));
            const to = space.map(attributeFloat(element, "x2", 0), attributeFloat(element, "y2", 0));
            var out: std.ArrayList(Command) = .empty;
            try out.append(arena, .{ .op = .move, .p = .{ from[0], from[1], 0, 0, 0, 0 } });
            try out.append(arena, .{ .op = .line, .p = .{ to[0], to[1], 0, 0, 0, 0 } });
            break :blk try out.toOwnedSlice(arena);
        } else if (std.mem.eql(u8, tag, "polygon") or std.mem.eql(u8, tag, "polyline")) blk: {
            const points = attribute(element, "points") orelse break :blk null;
            break :blk try pointsCommands(arena, drawn_space, points, std.mem.eql(u8, tag, "polygon"));
        } else blk: {
            // Anything with its own drawing semantics this does not read.
            for ([_][]const u8{ "text", "image", "use", "clipPath", "mask", "filter", "pattern" }) |held| {
                if (std.mem.eql(u8, tag, held)) try diagnostics.append(arena, try arena.dupe(u8, held));
            }
            break :blk null;
        };

        if (commands) |held| {
            if (held.len == 0) continue;
            // A fill naming a gradient resolves to the one declared under
            // that name; a fill naming one nothing declared is reported.
            var fill_gradient: ?u32 = null;
            if (attribute(element, "fill")) |paint| {
                if (referenceOf(paint)) |name| {
                    for (gradients, 0..) |gradient, index| {
                        if (std.mem.eql(u8, gradient.id, name)) fill_gradient = @intCast(index);
                    }
                    if (fill_gradient == null) {
                        try diagnostics.append(arena, try std.fmt.allocPrint(arena, "a fill naming '{s}', which nothing declares", .{name}));
                    }
                }
            }
            try shapes.append(arena, .{
                .commands = held,
                .fill = try paintOf(element, "fill", .{ 0, 0, 0, 1 }, arena, &diagnostics),
                .stroke = try paintOf(element, "stroke", .{ 0, 0, 0, 0 }, arena, &diagnostics),
                .stroke_width = attributeFloat(element, "stroke-width", 0) * drawn_space.scale[0],
                .even_odd = std.mem.eql(u8, attribute(element, "fill-rule") orelse "", "evenodd"),
                .fill_gradient = fill_gradient,
            });
        }
    }

    return .{
        .shapes = try shapes.toOwnedSlice(arena),
        .gradients = gradients,
        .diagnostics = try diagnostics.toOwnedSlice(arena),
        .view_box = view_box,
    };
}

/// The name inside a url(#name) paint, or null where the paint is a colour.
fn referenceOf(paint: []const u8) ?[]const u8 {
    const open = std.mem.indexOfScalar(u8, paint, '#') orelse return null;
    if (!std.mem.startsWith(u8, std.mem.trimStart(u8, paint, " "), "url(")) return null;
    const close = std.mem.indexOfScalarPos(u8, paint, open, ')') orelse return null;
    return std.mem.trim(u8, paint[open + 1 .. close], " \"'");
}

/// Every gradient the drawing declares, with its stops. A gradient's own
/// coordinates are mapped the way a shape's are, so the two agree.
fn readGradients(arena: std.mem.Allocator, source: []const u8, space: Space) Error![]const Gradient {
    var out: std.ArrayList(Gradient) = .empty;
    var at: usize = 0;
    while (std.mem.indexOfScalarPos(u8, source, at, '<')) |open| {
        const close = std.mem.indexOfScalarPos(u8, source, open, '>') orelse break;
        const element = source[open..close];
        at = close + 1;
        const linear = std.mem.startsWith(u8, element, "<linearGradient");
        const radial = std.mem.startsWith(u8, element, "<radialGradient");
        if (!linear and !radial) continue;

        var gradient: Gradient = .{
            .id = try arena.dupe(u8, attribute(element, "id") orelse ""),
            .kind = if (linear) .linear else .radial,
        };
        if (linear) {
            gradient.from = space.map(attributeFloat(element, "x1", 0), attributeFloat(element, "y1", 0));
            gradient.to = space.map(attributeFloat(element, "x2", view_box_width(space)), attributeFloat(element, "y2", 0));
        } else {
            gradient.from = space.map(attributeFloat(element, "cx", 0), attributeFloat(element, "cy", 0));
            gradient.to = .{ attributeFloat(element, "r", 0) * space.scale[0], 0 };
        }

        // The stops between this element and the matching close tag.
        var stops: std.ArrayList(Stop) = .empty;
        var stop_at = at;
        while (std.mem.indexOfScalarPos(u8, source, stop_at, '<')) |stop_open| {
            const stop_close = std.mem.indexOfScalarPos(u8, source, stop_open, '>') orelse break;
            const stop_element = source[stop_open..stop_close];
            stop_at = stop_close + 1;
            if (std.mem.startsWith(u8, stop_element, "</linearGradient") or std.mem.startsWith(u8, stop_element, "</radialGradient")) break;
            if (!std.mem.startsWith(u8, stop_element, "<stop")) continue;
            var stop: Stop = .{ .offset = attributeFloat(stop_element, "offset", 0) };
            if (attribute(stop_element, "stop-color")) |text| stop.color = color(text) orelse stop.color;
            stop.color[3] = attributeFloat(stop_element, "stop-opacity", 1);
            try stops.append(arena, stop);
        }
        gradient.stops = try stops.toOwnedSlice(arena);
        try out.append(arena, gradient);
    }
    return out.toOwnedSlice(arena);
}

fn view_box_width(space: Space) f32 {
    return if (space.scale[0] > 0) 1.0 / space.scale[0] else 1;
}

const t = std.testing;

test "a rectangle lands in the unit square the view box describes" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read_back = try read(arena.allocator(),
        \\<svg viewBox="0 0 100 50"><rect x="10" y="10" width="40" height="20" fill="#ff0000"/></svg>
    );
    try t.expectEqual(@as(usize, 1), read_back.shapes.len);
    const shape = read_back.shapes[0];
    try t.expectEqual(@as(usize, 5), shape.commands.len);
    try t.expectEqual(Op.move, shape.commands[0].op);
    try t.expectApproxEqAbs(@as(f32, 0.1), shape.commands[0].p[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.2), shape.commands[0].p[1], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.5), shape.commands[1].p[0], 0.0001);
    try t.expectEqual(Op.close, shape.commands[4].op);
    try t.expectApproxEqAbs(@as(f32, 1), shape.fill[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0), shape.fill[1], 0.0001);
}

test "a path reads its own commands, relative ones included" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read_back = try read(arena.allocator(),
        \\<svg viewBox="0 0 10 10"><path d="M 1 1 L 9 1 l 0 8 C 9 9 1 9 1 9 Z" stroke="black" stroke-width="1" fill="none"/></svg>
    );
    const shape = read_back.shapes[0];
    try t.expectEqual(Op.move, shape.commands[0].op);
    try t.expectEqual(Op.line, shape.commands[1].op);
    try t.expectApproxEqAbs(@as(f32, 0.9), shape.commands[1].p[0], 0.0001);
    // The relative line moved down from where the pen was, not from the origin.
    try t.expectApproxEqAbs(@as(f32, 0.9), shape.commands[2].p[1], 0.0001);
    try t.expectEqual(Op.cubic, shape.commands[3].op);
    try t.expectEqual(Op.close, shape.commands[4].op);
    // Fill none is transparent, and a stroke width scales with the view box.
    try t.expectApproxEqAbs(@as(f32, 0), shape.fill[3], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.1), shape.stroke_width, 0.0001);
}

test "an arc is reported rather than drawn as something else" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read_back = try read(arena.allocator(),
        \\<svg viewBox="0 0 10 10"><path d="M 1 1 A 5 5 0 0 1 9 9 L 9 1 Z"/></svg>
    );
    try t.expectEqual(@as(usize, 1), read_back.diagnostics.len);
    try t.expectEqualStrings("path arc", read_back.diagnostics[0]);
    // The rest of the path still reads, so one arc does not lose a drawing.
    try t.expect(read_back.shapes[0].commands.len >= 3);
}

test "a circle becomes four curves and a polygon closes itself" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read_back = try read(arena.allocator(),
        \\<svg viewBox="0 0 100 100"><circle cx="50" cy="50" r="25"/><polygon points="0,0 100,0 50,100"/></svg>
    );
    try t.expectEqual(@as(usize, 2), read_back.shapes.len);
    try t.expectEqual(@as(usize, 6), read_back.shapes[0].commands.len);
    try t.expectEqual(Op.cubic, read_back.shapes[0].commands[1].op);
    // The circle's first point is its rightmost, half way down.
    try t.expectApproxEqAbs(@as(f32, 0.75), read_back.shapes[0].commands[0].p[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.5), read_back.shapes[0].commands[0].p[1], 0.0001);

    const polygon = read_back.shapes[1];
    try t.expectEqual(@as(usize, 4), polygon.commands.len);
    try t.expectEqual(Op.close, polygon.commands[3].op);
}

test "what the reader does not carry is named, not dropped in silence" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read_back = try read(arena.allocator(),
        \\<svg viewBox="0 0 10 10"><rect width="10" height="10" fill="url(#missing)"/><text x="1" y="1">hi</text><pattern id="p"/></svg>
    );
    var named: usize = 0;
    for (read_back.diagnostics) |held| {
        if (std.mem.eql(u8, held, "text")) named += 1;
        if (std.mem.eql(u8, held, "pattern")) named += 1;
        if (std.mem.indexOf(u8, held, "missing") != null) named += 1;
    }
    try t.expectEqual(@as(usize, 3), named);
}

test "a transform moves the geometry it is written on" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read_back = try read(arena.allocator(),
        \\<svg viewBox="0 0 100 100"><rect width="10" height="10" transform="translate(50 20) scale(2)"/></svg>
    );
    try t.expectEqual(@as(usize, 1), read_back.shapes.len);
    const shape = read_back.shapes[0];
    // The rectangle starts at the origin, is scaled to twice its size and
    // moved, so its first point lands where the transform puts it.
    try t.expectApproxEqAbs(@as(f32, 0.5), shape.commands[0].p[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.2), shape.commands[0].p[1], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.7), shape.commands[1].p[0], 0.0001);

    // A rotation about a point turns the geometry around that point rather
    // than around the drawing's origin.
    const turned = try read(arena.allocator(),
        \\<svg viewBox="0 0 100 100"><rect x="40" y="40" width="20" height="20" transform="rotate(90 50 50)"/></svg>
    );
    const box = turned.shapes[0];
    try t.expectApproxEqAbs(@as(f32, 0.6), box.commands[0].p[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.4), box.commands[0].p[1], 0.0001);
}

test "a gradient is read with its stops, and a shape names the one it paints with" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read_back = try read(arena.allocator(),
        \\<svg viewBox="0 0 100 100">
        \\<linearGradient id="sky" x1="0" y1="0" x2="100" y2="0">
        \\<stop offset="0" stop-color="#ff0000"/>
        \\<stop offset="1" stop-color="#0000ff" stop-opacity="0.5"/>
        \\</linearGradient>
        \\<radialGradient id="glow" cx="50" cy="50" r="25"/>
        \\<rect width="100" height="100" fill="url(#sky)"/>
        \\</svg>
    );
    try t.expectEqual(@as(usize, 2), read_back.gradients.len);
    const sky = read_back.gradients[0];
    try t.expectEqualStrings("sky", sky.id);
    try t.expectEqual(@as(usize, 2), sky.stops.len);
    try t.expectApproxEqAbs(@as(f32, 1), sky.stops[0].color[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.5), sky.stops[1].color[3], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 1), sky.to[0], 0.0001);

    const glow = read_back.gradients[1];
    try t.expectApproxEqAbs(@as(f32, 0.5), glow.from[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.25), glow.to[0], 0.0001);

    // The shape says which gradient paints it rather than losing the
    // reference, and nothing is reported as dropped.
    try t.expectEqual(@as(?u32, 0), read_back.shapes[0].fill_gradient);
    try t.expectEqual(@as(usize, 0), read_back.diagnostics.len);
}

test "a document that is not a drawing, or has no box, is refused" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectError(error.Malformed, read(arena.allocator(), "<html><body/></html>"));
    try t.expectError(error.Malformed, read(arena.allocator(), "<svg viewBox=\"0 0 0 10\"><rect/></svg>"));
}
