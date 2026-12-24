//! Lottie, read as the animation it describes: the document's clock, its
//! layers, and the transform tracks each layer carries. Interpolation belongs
//! to whoever evaluates a timing, so a keyframe arrives with the control
//! points it was authored with rather than already flattened.

const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed };

/// The most layers and keyframes one document yields. A file past these is
/// refused rather than read half way.
pub const max_layers: usize = 256;
pub const max_keyframes: usize = 2048;

/// What a layer is. Anything outside this set is reported with its number, so
/// a document that leans on one says so.
pub const LayerKind = enum(u8) {
    precomposition = 0,
    solid = 1,
    image = 2,
    null_layer = 3,
    shape = 4,
    text = 5,

    pub fn fromNumber(value: i64) ?LayerKind {
        return switch (value) {
            0 => .precomposition,
            1 => .solid,
            2 => .image,
            3 => .null_layer,
            4 => .shape,
            5 => .text,
            else => null,
        };
    }
};

/// One keyframe: the frame it sits on, the value it holds, and the Bezier
/// control points that carry the value to the next one.
pub const Keyframe = struct {
    frame: f32,
    value: [3]f32 = @splat(0),
    /// The outgoing and incoming handles, as CSS easing reads them.
    out_control: [2]f32 = .{ 0, 0 },
    in_control: [2]f32 = .{ 1, 1 },
};

/// A property: one value, or a list of keyframes.
pub const Track = struct {
    value: [3]f32 = @splat(0),
    keyframes: []const Keyframe = &.{},

    pub fn animated(self: Track) bool {
        return self.keyframes.len > 0;
    }
};

pub const Transform = struct {
    anchor: Track = .{},
    position: Track = .{},
    scale: Track = .{ .value = .{ 100, 100, 100 } },
    rotation: Track = .{},
    opacity: Track = .{ .value = .{ 100, 0, 0 } },
};

/// What one item of a shape layer's contents is. A document names these by a
/// two letter type, and anything outside this set is reported rather than
/// drawn as something else.
pub const ShapeKind = enum(u8) {
    path,
    rectangle,
    ellipse,
    fill,
    stroke,
    group,

    fn fromName(name: []const u8) ?ShapeKind {
        if (std.mem.eql(u8, name, "sh")) return .path;
        if (std.mem.eql(u8, name, "rc")) return .rectangle;
        if (std.mem.eql(u8, name, "el")) return .ellipse;
        if (std.mem.eql(u8, name, "fl")) return .fill;
        if (std.mem.eql(u8, name, "st")) return .stroke;
        if (std.mem.eql(u8, name, "gr")) return .group;
        return null;
    }
};

/// One vertex of a path, with the tangents either side of it, which is how a
/// document states a bezier rather than as a run of commands.
pub const Vertex = struct {
    point: [2]f32 = .{ 0, 0 },
    in_tangent: [2]f32 = .{ 0, 0 },
    out_tangent: [2]f32 = .{ 0, 0 },
};

/// One item of a shape layer's contents: a path with its vertices, a primitive
/// with its size, or the fill or stroke drawn over what came before it.
pub const ShapeItem = struct {
    kind: ShapeKind,
    name: []const u8 = "",
    /// A path's own vertices, and whether it closes.
    vertices: []const Vertex = &.{},
    closed: bool = false,
    /// A rectangle's or an ellipse's position and size, in the layer's units.
    position: [2]f32 = .{ 0, 0 },
    size: [2]f32 = .{ 0, 0 },
    corner_radius: f32 = 0,
    /// A fill's or a stroke's colour and opacity, and a stroke's width.
    color: [4]f32 = .{ 0, 0, 0, 1 },
    width: f32 = 0,
    /// A group's own items, which is how a document nests a shape under a
    /// transform of its own.
    items: []const ShapeItem = &.{},
};

pub const Layer = struct {
    name: []const u8 = "",
    kind: LayerKind = .null_layer,
    in_frame: f32 = 0,
    out_frame: f32 = 0,
    /// Where the layer's own clock starts against the document's.
    start_frame: f32 = 0,
    transform: Transform = .{},
    /// A shape layer's own contents, in the order the document draws them.
    shapes: []const ShapeItem = &.{},
};

pub const Document = struct {
    width: u32 = 0,
    height: u32 = 0,
    /// Frames a second, as the document states it.
    frame_rate: f32 = 0,
    in_frame: f32 = 0,
    out_frame: f32 = 0,
    version: []const u8 = "",
    layers: []const Layer = &.{},
    /// What the document holds that this reader does not carry.
    diagnostics: []const []const u8 = &.{},
};

fn numberOf(value: std.json.Value, fallback: f32) f32 {
    return switch (value) {
        .float => |f| @floatCast(f),
        .integer => |i| @floatFromInt(i),
        else => fallback,
    };
}

fn integerOf(object: std.json.ObjectMap, name: []const u8, fallback: i64) i64 {
    const value = object.get(name) orelse return fallback;
    return switch (value) {
        .integer => |i| i,
        .float => |f| @intFromFloat(f),
        else => fallback,
    };
}

fn vectorOf(value: std.json.Value) [3]f32 {
    var out: [3]f32 = @splat(0);
    switch (value) {
        .array => |a| {
            for (a.items, 0..) |item, index| {
                if (index >= out.len) break;
                out[index] = numberOf(item, 0);
            }
        },
        else => out[0] = numberOf(value, 0),
    }
    return out;
}

fn controlOf(value: ?std.json.Value, fallback: [2]f32) [2]f32 {
    const object = switch (value orelse return fallback) {
        .object => |o| o,
        else => return fallback,
    };
    var out = fallback;
    if (object.get("x")) |x| out[0] = vectorOf(x)[0];
    if (object.get("y")) |y| out[1] = vectorOf(y)[0];
    return out;
}

/// Reads one property, keyframed or not. A keyframe list arrives in the order
/// the document wrote it; nothing is sorted, because a document out of order
/// is a document to report rather than to repair.
fn readTrack(arena: std.mem.Allocator, value: ?std.json.Value, fallback: Track) Error!Track {
    const object = switch (value orelse return fallback) {
        .object => |o| o,
        else => return fallback,
    };
    const animated = integerOf(object, "a", 0) != 0;
    const held = object.get("k") orelse return fallback;
    if (!animated) return .{ .value = vectorOf(held) };

    const items = switch (held) {
        .array => |a| a.items,
        else => return .{ .value = vectorOf(held) },
    };
    var out: std.ArrayList(Keyframe) = .empty;
    for (items) |item| {
        const frame_object = switch (item) {
            .object => |o| o,
            else => continue,
        };
        if (out.items.len >= max_keyframes) return error.Malformed;
        var keyframe: Keyframe = .{ .frame = numberOf(frame_object.get("t") orelse continue, 0) };
        if (frame_object.get("s")) |start| keyframe.value = vectorOf(start);
        keyframe.out_control = controlOf(frame_object.get("o"), .{ 0, 0 });
        keyframe.in_control = controlOf(frame_object.get("i"), .{ 1, 1 });
        try out.append(arena, keyframe);
    }
    if (out.items.len == 0) return fallback;
    return .{ .value = out.items[0].value, .keyframes = try out.toOwnedSlice(arena) };
}

/// Reads a document. Shape contents, effects, masks and expressions are named
/// rather than carried: this reads the animation, not the artwork.
pub fn read(arena: std.mem.Allocator, source: []const u8) Error!Document {
    var parsed = std.json.parseFromSlice(std.json.Value, arena, source, .{}) catch return error.Malformed;
    defer parsed.deinit();
    const root = switch (parsed.value) {
        .object => |o| o,
        else => return error.Malformed,
    };
    if (root.get("layers") == null or root.get("fr") == null) return error.Malformed;

    var diagnostics: std.ArrayList([]const u8) = .empty;
    var document: Document = .{
        .width = @intCast(@max(integerOf(root, "w", 0), 0)),
        .height = @intCast(@max(integerOf(root, "h", 0), 0)),
        .frame_rate = numberOf(root.get("fr").?, 0),
        .in_frame = numberOf(root.get("ip") orelse std.json.Value{ .integer = 0 }, 0),
        .out_frame = numberOf(root.get("op") orelse std.json.Value{ .integer = 0 }, 0),
        .version = try arena.dupe(u8, switch (root.get("v") orelse std.json.Value{ .string = "" }) {
            .string => |text| text,
            else => "",
        }),
    };
    if (!(document.frame_rate > 0)) return error.Malformed;

    const items = switch (root.get("layers").?) {
        .array => |a| a.items,
        else => return error.Malformed,
    };
    if (items.len > max_layers) return error.Malformed;

    var layers: std.ArrayList(Layer) = .empty;
    for (items) |item| {
        const object = switch (item) {
            .object => |o| o,
            else => continue,
        };
        const kind_number = integerOf(object, "ty", 3);
        const kind = LayerKind.fromNumber(kind_number) orelse {
            try diagnostics.append(arena, try std.fmt.allocPrint(arena, "layer type {d}", .{kind_number}));
            continue;
        };
        var layer: Layer = .{
            .kind = kind,
            .name = try arena.dupe(u8, switch (object.get("nm") orelse std.json.Value{ .string = "" }) {
                .string => |text| text,
                else => "",
            }),
            .in_frame = numberOf(object.get("ip") orelse std.json.Value{ .integer = 0 }, 0),
            .out_frame = numberOf(object.get("op") orelse std.json.Value{ .integer = 0 }, 0),
            .start_frame = numberOf(object.get("st") orelse std.json.Value{ .integer = 0 }, 0),
        };
        if (object.get("ks")) |transform| {
            const fields = switch (transform) {
                .object => |o| o,
                else => return error.Malformed,
            };
            layer.transform = .{
                .anchor = try readTrack(arena, fields.get("a"), .{}),
                .position = try readTrack(arena, fields.get("p"), .{}),
                .scale = try readTrack(arena, fields.get("s"), .{ .value = .{ 100, 100, 100 } }),
                .rotation = try readTrack(arena, fields.get("r"), .{}),
                .opacity = try readTrack(arena, fields.get("o"), .{ .value = .{ 100, 0, 0 } }),
            };
        }
        if (object.get("shapes")) |contents| {
            layer.shapes = try readShapes(arena, &diagnostics, contents, 0);
        }
        for ([_][]const u8{ "ef", "masksProperties", "tt", "t" }) |name| {
            if (object.get(name) != null) {
                try diagnostics.append(arena, try std.fmt.allocPrint(arena, "layer {s}", .{name}));
            }
        }
        try layers.append(arena, layer);
    }

    document.layers = try layers.toOwnedSlice(arena);
    document.diagnostics = try diagnostics.toOwnedSlice(arena);
    return document;
}

/// A shape layer's contents, read item by item. Nesting is bounded because a
/// document that nests groups forever is a document nothing can draw.
fn readShapes(arena: std.mem.Allocator, diagnostics: *std.ArrayList([]const u8), value: std.json.Value, depth: u8) Error![]const ShapeItem {
    if (depth > 8) {
        try diagnostics.append(arena, try arena.dupe(u8, "shape groups nested past this reader's depth"));
        return &.{};
    }
    const items = switch (value) {
        .array => |a| a.items,
        else => return &.{},
    };
    var out: std.ArrayList(ShapeItem) = .empty;
    for (items) |item| {
        const object = switch (item) {
            .object => |o| o,
            else => continue,
        };
        const type_name = switch (object.get("ty") orelse std.json.Value{ .string = "" }) {
            .string => |text| text,
            else => "",
        };
        const kind = ShapeKind.fromName(type_name) orelse {
            try diagnostics.append(arena, try std.fmt.allocPrint(arena, "shape type {s}", .{type_name}));
            continue;
        };
        var shape: ShapeItem = .{
            .kind = kind,
            .name = try arena.dupe(u8, switch (object.get("nm") orelse std.json.Value{ .string = "" }) {
                .string => |text| text,
                else => "",
            }),
        };
        switch (kind) {
            .path => if (object.get("ks")) |ks| try readVertices(arena, diagnostics, ks, &shape),
            .rectangle, .ellipse => {
                shape.position = readPair(arena, object.get("p"));
                shape.size = readPair(arena, object.get("s"));
                shape.corner_radius = readScalar(object.get("r"), 0);
            },
            .fill, .stroke => {
                shape.color = readColor(object.get("c"));
                shape.color[3] = std.math.clamp(readScalar(object.get("o"), 100) / 100, 0, 1);
                shape.width = readScalar(object.get("w"), 0);
            },
            .group => {
                if (object.get("it")) |nested| shape.items = try readShapes(arena, diagnostics, nested, depth + 1);
            },
        }
        try out.append(arena, shape);
    }
    return out.toOwnedSlice(arena);
}

/// A path's vertices, as the document states them: a list of points with the
/// tangents either side. An animated path reports its first state, and says so.
fn readVertices(arena: std.mem.Allocator, diagnostics: *std.ArrayList([]const u8), value: std.json.Value, into: *ShapeItem) Error!void {
    const fields = switch (value) {
        .object => |o| o,
        else => return,
    };
    var shape_value = fields.get("k") orelse return;
    if (shape_value == .array) {
        try diagnostics.append(arena, try arena.dupe(u8, "an animated path, read at its first state"));
        const frames = shape_value.array.items;
        if (frames.len == 0) return;
        const first = switch (frames[0]) {
            .object => |o| o,
            else => return,
        };
        shape_value = first.get("s") orelse return;
        if (shape_value == .array and shape_value.array.items.len > 0) shape_value = shape_value.array.items[0];
    }
    const path = switch (shape_value) {
        .object => |o| o,
        else => return,
    };
    const points = switch (path.get("v") orelse return) {
        .array => |a| a.items,
        else => return,
    };
    const in_tangents: []const std.json.Value = switch (path.get("i") orelse std.json.Value{ .null = {} }) {
        .array => |a| a.items,
        else => &.{},
    };
    const out_tangents: []const std.json.Value = switch (path.get("o") orelse std.json.Value{ .null = {} }) {
        .array => |a| a.items,
        else => &.{},
    };
    into.closed = switch (path.get("c") orelse std.json.Value{ .bool = false }) {
        .bool => |held| held,
        else => false,
    };

    var vertices: std.ArrayList(Vertex) = .empty;
    for (points, 0..) |point, index| {
        var vertex: Vertex = .{ .point = pairOf(point) };
        if (index < in_tangents.len) vertex.in_tangent = pairOf(in_tangents[index]);
        if (index < out_tangents.len) vertex.out_tangent = pairOf(out_tangents[index]);
        try vertices.append(arena, vertex);
    }
    into.vertices = try vertices.toOwnedSlice(arena);
}

fn pairOf(value: std.json.Value) [2]f32 {
    const items = switch (value) {
        .array => |a| a.items,
        else => return .{ 0, 0 },
    };
    return .{
        if (items.len > 0) numberOf(items[0], 0) else 0,
        if (items.len > 1) numberOf(items[1], 0) else 0,
    };
}

/// A property that holds a pair, animated or not: the value, or the first
/// keyframe's, which is what a reader that does not animate it can say.
fn readPair(arena: std.mem.Allocator, value: ?std.json.Value) [2]f32 {
    _ = arena;
    const fields = switch (value orelse return .{ 0, 0 }) {
        .object => |o| o,
        else => return .{ 0, 0 },
    };
    const held = fields.get("k") orelse return .{ 0, 0 };
    if (held == .array and held.array.items.len > 0 and held.array.items[0] == .object) {
        const first = held.array.items[0].object;
        return pairOf(first.get("s") orelse return .{ 0, 0 });
    }
    return pairOf(held);
}

fn readScalar(value: ?std.json.Value, fallback: f32) f32 {
    const fields = switch (value orelse return fallback) {
        .object => |o| o,
        else => return fallback,
    };
    const held = fields.get("k") orelse return fallback;
    if (held == .array and held.array.items.len > 0 and held.array.items[0] == .object) {
        const first = held.array.items[0].object;
        const at = first.get("s") orelse return fallback;
        if (at == .array and at.array.items.len > 0) return numberOf(at.array.items[0], fallback);
        return numberOf(at, fallback);
    }
    return numberOf(held, fallback);
}

fn readColor(value: ?std.json.Value) [4]f32 {
    const fields = switch (value orelse return .{ 0, 0, 0, 1 }) {
        .object => |o| o,
        else => return .{ 0, 0, 0, 1 },
    };
    var held = fields.get("k") orelse return .{ 0, 0, 0, 1 };
    if (held == .array and held.array.items.len > 0 and held.array.items[0] == .object) {
        const first = held.array.items[0].object;
        held = first.get("s") orelse return .{ 0, 0, 0, 1 };
    }
    const items = switch (held) {
        .array => |a| a.items,
        else => return .{ 0, 0, 0, 1 },
    };
    var color: [4]f32 = .{ 0, 0, 0, 1 };
    for (items, 0..) |channel, index| {
        if (index > 3) break;
        color[index] = numberOf(channel, 0);
    }
    return color;
}

/// One step of a drawn outline, in the document's own coordinates. A reader
/// that only names its shapes cannot draw them; this is what a rasteriser
/// takes.
pub const Command = struct {
    pub const Op = enum { move, line, cubic, close };
    op: Op,
    /// A cubic carries its two controls then its end; a move or a line
    /// carries its point in the first pair.
    p: [6]f32 = @splat(0),
};

/// A track's value at a frame, interpolated between the keyframes it falls
/// between. A track with no keyframes holds its own value.
pub fn valueAt(track: Track, frame: f32) [3]f32 {
    const held = span(track, frame) orelse return track.value;
    const from = track.keyframes[held.from].value;
    const to = track.keyframes[held.to].value;
    var out: [3]f32 = undefined;
    for (0..3) |index| out[index] = from[index] + (to[index] - from[index]) * held.fraction;
    return out;
}

/// One shape item as the outline it draws, in the document's own coordinates.
/// A fill or a stroke draws nothing by itself and yields none.
pub fn outlineOf(arena: std.mem.Allocator, item: ShapeItem) Error![]const Command {
    var out: std.ArrayList(Command) = .empty;
    switch (item.kind) {
        .path => {
            if (item.vertices.len == 0) return &.{};
            try out.append(arena, .{ .op = .move, .p = .{ item.vertices[0].point[0], item.vertices[0].point[1], 0, 0, 0, 0 } });
            for (1..item.vertices.len) |index| {
                const from = item.vertices[index - 1];
                const to = item.vertices[index];
                try out.append(arena, cubicBetween(from, to));
            }
            if (item.closed and item.vertices.len > 1) {
                try out.append(arena, cubicBetween(item.vertices[item.vertices.len - 1], item.vertices[0]));
                try out.append(arena, .{ .op = .close });
            }
        },
        .rectangle => {
            const half: [2]f32 = .{ item.size[0] / 2, item.size[1] / 2 };
            const left = item.position[0] - half[0];
            const right = item.position[0] + half[0];
            const top = item.position[1] - half[1];
            const bottom = item.position[1] + half[1];
            try out.append(arena, .{ .op = .move, .p = .{ left, top, 0, 0, 0, 0 } });
            try out.append(arena, .{ .op = .line, .p = .{ right, top, 0, 0, 0, 0 } });
            try out.append(arena, .{ .op = .line, .p = .{ right, bottom, 0, 0, 0, 0 } });
            try out.append(arena, .{ .op = .line, .p = .{ left, bottom, 0, 0, 0, 0 } });
            try out.append(arena, .{ .op = .close });
        },
        .ellipse => {
            // Four cubics, which is how a circle is drawn with beziers.
            const rx = item.size[0] / 2;
            const ry = item.size[1] / 2;
            const k = 0.5522847498;
            const cx = item.position[0];
            const cy = item.position[1];
            try out.append(arena, .{ .op = .move, .p = .{ cx, cy - ry, 0, 0, 0, 0 } });
            try out.append(arena, .{ .op = .cubic, .p = .{ cx + rx * k, cy - ry, cx + rx, cy - ry * k, cx + rx, cy } });
            try out.append(arena, .{ .op = .cubic, .p = .{ cx + rx, cy + ry * k, cx + rx * k, cy + ry, cx, cy + ry } });
            try out.append(arena, .{ .op = .cubic, .p = .{ cx - rx * k, cy + ry, cx - rx, cy + ry * k, cx - rx, cy } });
            try out.append(arena, .{ .op = .cubic, .p = .{ cx - rx, cy - ry * k, cx - rx * k, cy - ry, cx, cy - ry } });
            try out.append(arena, .{ .op = .close });
        },
        .fill, .stroke, .group => return &.{},
    }
    return out.toOwnedSlice(arena);
}

fn cubicBetween(from: Vertex, to: Vertex) Command {
    return .{ .op = .cubic, .p = .{
        from.point[0] + from.out_tangent[0], from.point[1] + from.out_tangent[1],
        to.point[0] + to.in_tangent[0],      to.point[1] + to.in_tangent[1],
        to.point[0],                         to.point[1],
    } };
}

/// The keyframes a frame falls between, as indices into the track. A frame
/// before the first or after the last holds that end.
pub fn span(track: Track, frame: f32) ?struct { from: usize, to: usize, fraction: f32 } {
    if (track.keyframes.len == 0) return null;
    if (frame <= track.keyframes[0].frame) return .{ .from = 0, .to = 0, .fraction = 0 };
    const last = track.keyframes.len - 1;
    if (frame >= track.keyframes[last].frame) return .{ .from = last, .to = last, .fraction = 0 };
    var index: usize = 0;
    while (index + 1 < track.keyframes.len) : (index += 1) {
        const from = track.keyframes[index];
        const to = track.keyframes[index + 1];
        if (frame < to.frame) {
            const length = to.frame - from.frame;
            const fraction = if (length <= 0) 0 else (frame - from.frame) / length;
            return .{ .from = index, .to = index + 1, .fraction = fraction };
        }
    }
    return .{ .from = last, .to = last, .fraction = 0 };
}

const t = std.testing;

const sample =
    \\{"v":"5.7.4","fr":30,"ip":0,"op":60,"w":512,"h":512,"layers":[
    \\ {"ty":4,"nm":"square","ip":0,"op":60,"st":0,"ks":{
    \\   "o":{"a":0,"k":100},
    \\   "p":{"a":1,"k":[
    \\     {"t":0,"s":[0,0],"o":{"x":0.33,"y":0},"i":{"x":0.67,"y":1}},
    \\     {"t":30,"s":[256,128]}]},
    \\   "s":{"a":0,"k":[100,100,100]},
    \\   "r":{"a":0,"k":45}},
    \\  "shapes":[{"ty":"gr","nm":"group","it":[
    \\     {"ty":"sh","nm":"edge","ks":{"a":0,"k":{"c":true,
    \\       "v":[[0,0],[64,0],[64,64]],"i":[[0,0],[-8,0],[0,-8]],"o":[[8,0],[0,8],[0,0]]}}},
    \\     {"ty":"rc","nm":"box","p":{"a":0,"k":[16,24]},"s":{"a":0,"k":[48,32]},"r":{"a":0,"k":4}},
    \\     {"ty":"fl","nm":"paint","c":{"a":0,"k":[0.2,0.4,0.9]},"o":{"a":0,"k":80}},
    \\     {"ty":"zz","nm":"unknown"}]}]},
    \\ {"ty":5,"nm":"caption","ip":0,"op":60,"ks":{},"t":{"d":{}}}]}
;

test "a document reads its clock, its layers and their tracks" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document = try read(arena.allocator(), sample);

    try t.expectEqualStrings("5.7.4", document.version);
    try t.expectEqual(@as(f32, 30), document.frame_rate);
    try t.expectEqual(@as(f32, 60), document.out_frame);
    try t.expectEqual(@as(u32, 512), document.width);
    try t.expectEqual(@as(usize, 2), document.layers.len);

    const first = document.layers[0];
    try t.expectEqual(LayerKind.shape, first.kind);
    try t.expectEqualStrings("square", first.name);
    try t.expectEqual(@as(f32, 45), first.transform.rotation.value[0]);
    try t.expect(!first.transform.rotation.animated());

    // The position is keyframed, and its handles arrive as authored rather
    // than flattened into a straight line.
    try t.expect(first.transform.position.animated());
    try t.expectEqual(@as(usize, 2), first.transform.position.keyframes.len);
    try t.expectApproxEqAbs(@as(f32, 0.33), first.transform.position.keyframes[0].out_control[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 256), first.transform.position.keyframes[1].value[0], 0.0001);

    // A shape layer's contents arrive as the document draws them: a group
    // holding a path with its own tangents, a rounded rectangle and a fill.
    try t.expectEqual(@as(usize, 1), first.shapes.len);
    const group = first.shapes[0];
    try t.expectEqual(ShapeKind.group, group.kind);
    try t.expectEqual(@as(usize, 3), group.items.len);
    const path = group.items[0];
    try t.expectEqual(ShapeKind.path, path.kind);
    try t.expect(path.closed);
    try t.expectEqual(@as(usize, 3), path.vertices.len);
    try t.expectApproxEqAbs(@as(f32, 64), path.vertices[1].point[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, -8), path.vertices[1].in_tangent[0], 0.0001);
    const box = group.items[1];
    try t.expectEqual(ShapeKind.rectangle, box.kind);
    try t.expectApproxEqAbs(@as(f32, 48), box.size[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 4), box.corner_radius, 0.0001);
    const paint = group.items[2];
    try t.expectEqual(ShapeKind.fill, paint.kind);
    try t.expectApproxEqAbs(@as(f32, 0.4), paint.color[1], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 0.8), paint.color[3], 0.0001);

    // What it does not carry it names: a shape type outside the set and a text
    // layer's own content.
    try t.expect(document.diagnostics.len >= 2);
}

test "a frame falls between the keyframes that hold it" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document = try read(arena.allocator(), sample);
    const position = document.layers[0].transform.position;

    const middle = span(position, 15).?;
    try t.expectEqual(@as(usize, 0), middle.from);
    try t.expectEqual(@as(usize, 1), middle.to);
    try t.expectApproxEqAbs(@as(f32, 0.5), middle.fraction, 0.0001);

    // Before the first and after the last, an end holds.
    try t.expectEqual(@as(usize, 0), span(position, -5).?.to);
    try t.expectEqual(@as(usize, 1), span(position, 100).?.from);
    try t.expect(span(document.layers[0].transform.rotation, 5) == null);
}

test "a document with no clock or no layers is refused" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectError(error.Malformed, read(arena.allocator(), "{\"fr\":30}"));
    try t.expectError(error.Malformed, read(arena.allocator(), "{\"layers\":[]}"));
    try t.expectError(error.Malformed, read(arena.allocator(), "{\"fr\":0,\"layers\":[]}"));
    try t.expectError(error.Malformed, read(arena.allocator(), "not json"));
}

test "a layer type this reader does not know is named rather than guessed" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document = try read(arena.allocator(),
        \\{"fr":24,"w":10,"h":10,"layers":[{"ty":13,"nm":"camera"},{"ty":3,"nm":"null"}]}
    );
    try t.expectEqual(@as(usize, 1), document.layers.len);
    try t.expectEqual(LayerKind.null_layer, document.layers[0].kind);
    try t.expectEqualStrings("layer type 13", document.diagnostics[0]);
}

test "a shape draws as the outline it is, in the document's own coordinates" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const rect: ShapeItem = .{ .kind = .rectangle, .position = .{ 10, 20 }, .size = .{ 40, 20 } };
    const outline = try outlineOf(a, rect);
    try t.expectEqual(@as(usize, 5), outline.len);
    try t.expectEqual(Command.Op.move, outline[0].op);
    try t.expectApproxEqAbs(@as(f32, -10), outline[0].p[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 10), outline[0].p[1], 0.0001);
    try t.expectEqual(Command.Op.close, outline[4].op);

    // A path keeps the tangents its author drew, as the controls of a cubic.
    const vertices = [_]Vertex{
        .{ .point = .{ 0, 0 }, .out_tangent = .{ 4, 0 } },
        .{ .point = .{ 10, 0 }, .in_tangent = .{ -4, 0 } },
    };
    const curved: ShapeItem = .{ .kind = .path, .vertices = &vertices };
    const drawn = try outlineOf(a, curved);
    try t.expectEqual(@as(usize, 2), drawn.len);
    try t.expectEqual(Command.Op.cubic, drawn[1].op);
    try t.expectApproxEqAbs(@as(f32, 4), drawn[1].p[0], 0.0001);
    try t.expectApproxEqAbs(@as(f32, 6), drawn[1].p[2], 0.0001);

    // A fill draws nothing by itself: it colours what came before it.
    try t.expectEqual(@as(usize, 0), (try outlineOf(a, .{ .kind = .fill })).len);

    // An ellipse closes with four cubics, which is a circle drawn in beziers.
    const round: ShapeItem = .{ .kind = .ellipse, .position = .{ 0, 0 }, .size = .{ 20, 20 } };
    const circle = try outlineOf(a, round);
    try t.expectEqual(@as(usize, 6), circle.len);
    try t.expectEqual(Command.Op.cubic, circle[1].op);
}

test "a track reads its value at a frame between keyframes" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document = try read(arena.allocator(), sample);
    const position = document.layers[0].transform.position;
    const half = valueAt(position, 15);
    try t.expect(half[0] > 0 and half[0] < 256);
    const start = valueAt(position, 0);
    try t.expectApproxEqAbs(@as(f32, 0), start[0], 0.0001);
    const end = valueAt(position, 30);
    try t.expectApproxEqAbs(@as(f32, 256), end[0], 0.0001);
}
