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

pub const Layer = struct {
    name: []const u8 = "",
    kind: LayerKind = .null_layer,
    in_frame: f32 = 0,
    out_frame: f32 = 0,
    /// Where the layer's own clock starts against the document's.
    start_frame: f32 = 0,
    transform: Transform = .{},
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
        for ([_][]const u8{ "ef", "masksProperties", "tt", "shapes", "t" }) |name| {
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
    \\  "shapes":[{"ty":"rc"}]},
    \\ {"ty":5,"nm":"caption","ip":0,"op":60,"ks":{}}]}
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

    // Text layers and shape contents are named rather than carried.
    try t.expect(document.diagnostics.len >= 1);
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
