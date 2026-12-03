//! Lens composition: a parent's `components` name bundle directories and map
//! their parameters onto the parent's; composition rewrites each component's
//! ids, wiring, parameter references and trigger targets under its id as a
//! prefix and splices them in, so the result is one ordinary manifest.

const std = @import("std");

pub const Error = error{ OutOfMemory, BadComponents, NestedComponents };

/// One `components` entry: the id the component's names are prefixed with, the
/// bundle directory under the parent's `components/`, and the component
/// parameters the parent drives with its own (component name to parent name).
pub const Ref = struct {
    id: []const u8,
    bundle: []const u8,
    mapping: []const Mapping,
};

pub const Mapping = struct { from: []const u8, to: []const u8 };

pub const max_components = 16;
pub const max_id_len = 32;

/// Reads the parent's `components` array. The returned refs and their strings
/// live in `arena`. An absent array is an empty list.
pub fn list(arena: std.mem.Allocator, parent_json: []const u8) Error![]Ref {
    var parsed = std.json.parseFromSlice(std.json.Value, arena, parent_json, .{}) catch return error.BadComponents;
    defer parsed.deinit();
    const root = switch (parsed.value) {
        .object => |o| o,
        else => return error.BadComponents,
    };
    const arr = root.get("components") orelse return &.{};
    if (arr != .array) return error.BadComponents;
    if (arr.array.items.len > max_components) return error.BadComponents;
    var out: std.ArrayList(Ref) = .empty;
    for (arr.array.items) |item| {
        if (item != .object) return error.BadComponents;
        const id = stringField(item.object, "id") orelse return error.BadComponents;
        const bundle = stringField(item.object, "bundle") orelse return error.BadComponents;
        if (!validId(id) or !validBundleName(bundle)) return error.BadComponents;
        var maps: std.ArrayList(Mapping) = .empty;
        if (item.object.get("params")) |pv| {
            if (pv != .object) return error.BadComponents;
            var it = pv.object.iterator();
            while (it.next()) |e| {
                if (e.value_ptr.* != .string) return error.BadComponents;
                try maps.append(arena, .{ .from = try arena.dupe(u8, e.key_ptr.*), .to = try arena.dupe(u8, e.value_ptr.string) });
            }
        }
        try out.append(arena, .{ .id = try arena.dupe(u8, id), .bundle = try arena.dupe(u8, bundle), .mapping = try maps.toOwnedSlice(arena) });
    }
    return out.toOwnedSlice(arena);
}

fn stringField(o: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = o.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

fn validId(id: []const u8) bool {
    if (id.len == 0 or id.len > max_id_len) return false;
    for (id) |ch| {
        if (!(std.ascii.isAlphanumeric(ch) or ch == '_')) return false;
    }
    return true;
}

fn validBundleName(name: []const u8) bool {
    if (name.len == 0 or name.len > 64) return false;
    for (name) |ch| {
        if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-')) return false;
    }
    return true;
}

/// The prefixed form of a component-local name: `<id>.<name>`.
fn prefixed(arena: std.mem.Allocator, id: []const u8, name: []const u8) Error![]const u8 {
    return std.fmt.allocPrint(arena, "{s}.{s}", .{ id, name }) catch return error.OutOfMemory;
}

/// A component parameter's name in the parent: the mapped parent parameter when
/// the parent drives it, otherwise its prefixed own name.
fn mapParam(arena: std.mem.Allocator, ref: Ref, name: []const u8) Error![]const u8 {
    for (ref.mapping) |m| {
        if (std.mem.eql(u8, m.from, name)) return m.to;
    }
    return prefixed(arena, ref.id, name);
}

/// The heads whose quoted argument a `when` expression rewrites, and how.
const RewriteKind = enum { param, local };
const when_heads = [_]struct { head: []const u8, kind: RewriteKind }{
    .{ .head = "param('", .kind = .param },
    .{ .head = "counter('", .kind = .local },
    .{ .head = "timer('", .kind = .local },
    .{ .head = "scene.active('", .kind = .local },
    .{ .head = "hands.gesture('", .kind = .local },
};

/// Rewrites the quoted arguments of the component-local reads in a `when`
/// expression: parameters through the mapping, counters, timers, scenes and
/// custom gestures under the prefix. Canned gesture names are left alone.
fn rewriteWhen(arena: std.mem.Allocator, ref: Ref, source: []const u8, canned_gestures: []const []const u8) Error![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var i: usize = 0;
    outer: while (i < source.len) {
        for (when_heads) |wh| {
            if (std.mem.startsWith(u8, source[i..], wh.head)) {
                const arg_start = i + wh.head.len;
                const close = std.mem.indexOfPos(u8, source, arg_start, "'") orelse break;
                const arg = source[arg_start..close];
                try out.appendSlice(arena, wh.head);
                var keep = false;
                if (wh.kind == .local and std.mem.startsWith(u8, wh.head, "hands.gesture")) {
                    for (canned_gestures) |g| {
                        if (std.mem.eql(u8, g, arg)) keep = true;
                    }
                }
                const renamed = if (keep) arg else if (wh.kind == .param) try mapParam(arena, ref, arg) else try prefixed(arena, ref.id, arg);
                try out.appendSlice(arena, renamed);
                i = close;
                continue :outer;
            }
        }
        try out.append(arena, source[i]);
        i += 1;
    }
    return out.toOwnedSlice(arena);
}

const canned_gesture_names = [_][]const u8{ "None", "Closed_Fist", "Open_Palm", "Pointing_Up", "Thumb_Down", "Thumb_Up", "Victory", "ILoveYou" };

/// Node fields that name a bundle asset by a stem of their own rather than by
/// the node id, rewritten under the prefix so the staged copy is found.
const asset_fields = [_][2][]const u8{
    .{ "video", "source" },
    .{ "text", "font" },
    .{ "splat", "model" },
    .{ "ml", "model" },
    .{ "audio", "model" },
    .{ "temporal", "model" },
    .{ "particles", "sprite" },
    .{ "diffusion", "encoder" },
    .{ "diffusion", "unet" },
    .{ "diffusion", "decoder" },
    .{ "diffusion", "text_embedding" },
};

fn isNodeId(ids: []const []const u8, name: []const u8) bool {
    for (ids) |id| {
        if (std.mem.eql(u8, id, name)) return true;
    }
    return false;
}

/// Rewrites a parameter-naming string: a `$name` binding or a bare name.
fn rewriteParamString(arena: std.mem.Allocator, ref: Ref, value: []const u8) Error![]const u8 {
    if (value.len > 0 and value[0] == '$') {
        const mapped = try mapParam(arena, ref, value[1..]);
        return std.fmt.allocPrint(arena, "${s}", .{mapped}) catch return error.OutOfMemory;
    }
    return mapParam(arena, ref, value);
}

/// Walks one component node's object, rewriting every reference it carries.
fn rewriteNode(arena: std.mem.Allocator, ref: Ref, node: *std.json.ObjectMap, ids: []const []const u8) Error!void {
    if (node.getPtr("id")) |idv| {
        if (idv.* == .string) idv.* = .{ .string = try prefixed(arena, ref.id, idv.string) };
    }
    if (node.getPtr("inputs")) |inv| {
        if (inv.* == .object) {
            var it = inv.object.iterator();
            while (it.next()) |e| {
                if (e.value_ptr.* == .string and isNodeId(ids, e.value_ptr.string)) e.value_ptr.* = .{ .string = try prefixed(arena, ref.id, e.value_ptr.string) };
            }
        }
    }
    if (node.getPtr("params")) |pv| {
        if (pv.* == .object) {
            var it = pv.object.iterator();
            while (it.next()) |e| {
                if (e.value_ptr.* == .string and e.value_ptr.string.len > 0 and e.value_ptr.string[0] == '$') e.value_ptr.* = .{ .string = try rewriteParamString(arena, ref, e.value_ptr.string) };
            }
        }
    }
    for (asset_fields) |af| {
        if (node.getPtr(af[0])) |blockv| {
            if (blockv.* == .object) {
                if (blockv.object.getPtr(af[1])) |fv| {
                    if (fv.* == .string and fv.string.len > 0) fv.* = .{ .string = try prefixed(arena, ref.id, fv.string) };
                }
            }
        }
    }
    // A diffusion node's sprite names a node, not an asset.
    if (node.getPtr("diffusion")) |dv| {
        if (dv.* == .object) {
            if (dv.object.getPtr("sprite")) |sv| {
                if (sv.* == .string and isNodeId(ids, sv.string)) sv.* = .{ .string = try prefixed(arena, ref.id, sv.string) };
            }
        }
    }
    for ([_][]const u8{ "clip_weights", "morph_weights" }) |key| {
        if (node.getPtr(key)) |wv| {
            if (wv.* == .array) {
                for (wv.array.items) |*item| {
                    if (item.* == .string) item.* = .{ .string = try mapParam(arena, ref, item.string) };
                }
            }
        }
    }
    try rewriteParamKeys(arena, ref, node, 0);
}

/// Any string field whose key ends in `_param` names a parameter, at any depth
/// of the node's blocks, so every placement, opacity, slider and output binding
/// follows the mapping. Capped in depth against a hostile tree.
fn rewriteParamKeys(arena: std.mem.Allocator, ref: Ref, o: *std.json.ObjectMap, depth: u32) Error!void {
    if (depth > 6) return;
    var it = o.iterator();
    while (it.next()) |e| {
        if (e.value_ptr.* == .string and std.mem.endsWith(u8, e.key_ptr.*, "_param") and e.value_ptr.string.len > 0) {
            e.value_ptr.* = .{ .string = try mapParam(arena, ref, e.value_ptr.string) };
        } else if (e.value_ptr.* == .object) {
            try rewriteParamKeys(arena, ref, &e.value_ptr.object, depth + 1);
        }
    }
}

fn rewriteTrigger(arena: std.mem.Allocator, ref: Ref, trig: *std.json.ObjectMap, ids: []const []const u8) Error!void {
    if (trig.getPtr("when")) |wv| {
        if (wv.* == .string) wv.* = .{ .string = try rewriteWhen(arena, ref, wv.string, &canned_gesture_names) };
    }
    const av = trig.getPtr("action") orelse return;
    if (av.* != .object) return;
    const kind = stringField(av.object, "kind") orelse return;
    const tv = av.object.getPtr("target") orelse return;
    if (tv.* != .string) return;
    const target = tv.string;
    if (std.mem.eql(u8, kind, "param_set") or std.mem.eql(u8, kind, "param_ramp")) {
        tv.* = .{ .string = try mapParam(arena, ref, target) };
    } else if (std.mem.eql(u8, kind, "show") or std.mem.eql(u8, kind, "hide") or std.mem.eql(u8, kind, "swap_subgraph") or std.mem.eql(u8, kind, "play_animation")) {
        if (isNodeId(ids, target)) tv.* = .{ .string = try prefixed(arena, ref.id, target) };
    } else if (std.mem.eql(u8, kind, "reset_timer") or std.mem.eql(u8, kind, "increment_counter") or std.mem.eql(u8, kind, "reset_counter") or std.mem.eql(u8, kind, "set_counter") or std.mem.eql(u8, kind, "switch_scene")) {
        tv.* = .{ .string = try prefixed(arena, ref.id, target) };
    } else if (std.mem.eql(u8, kind, "play_sound")) {
        // A sound stays a file the mixer opens by path, so it points into the
        // component's own directory under the parent bundle.
        if (std.mem.startsWith(u8, target, "sounds/")) {
            tv.* = .{ .string = std.fmt.allocPrint(arena, "components/{s}/{s}", .{ ref.bundle, target }) catch return error.OutOfMemory };
        }
    }
}

/// Splices every component's manifest (`sources[i]` for `refs[i]`) into the
/// parent and returns the composed manifest JSON, with the `components` key
/// removed. A component that itself declares components is refused.
pub fn compose(arena: std.mem.Allocator, parent_json: []const u8, refs: []const Ref, sources: []const []const u8) Error![]u8 {
    if (refs.len != sources.len) return error.BadComponents;
    var parent = std.json.parseFromSliceLeaky(std.json.Value, arena, parent_json, .{}) catch return error.BadComponents;
    if (parent != .object) return error.BadComponents;
    _ = parent.object.orderedRemove("components");
    try ensureArray(arena, &parent.object, "nodes");
    try ensureArray(arena, &parent.object, "triggers");
    try ensureArray(arena, &parent.object, "parameters");
    try ensureArray(arena, &parent.object, "capabilities");

    for (refs, sources) |ref, source| {
        const comp = std.json.parseFromSliceLeaky(std.json.Value, arena, source, .{}) catch return error.BadComponents;
        if (comp != .object) return error.BadComponents;
        if (comp.object.get("components") != null) return error.NestedComponents;
        // The component's own node ids, so wiring to them can be told from "camera".
        var ids: std.ArrayList([]const u8) = .empty;
        if (comp.object.get("nodes")) |nv| {
            if (nv == .array) {
                for (nv.array.items) |item| {
                    if (item == .object) {
                        if (stringField(item.object, "id")) |id| try ids.append(arena, id);
                    }
                }
            }
        }
        if (comp.object.getPtr("nodes")) |nv| {
            if (nv.* == .array) {
                for (nv.array.items) |*item| {
                    if (item.* != .object) continue;
                    try rewriteNode(arena, ref, &item.object, ids.items);
                    try parent.object.getPtr("nodes").?.array.append(item.*);
                }
            }
        }
        if (comp.object.getPtr("parameters")) |pv| {
            if (pv.* == .array) {
                for (pv.array.items) |*item| {
                    if (item.* != .object) continue;
                    const name = stringField(item.object, "name") orelse continue;
                    var mapped = false;
                    for (ref.mapping) |m| {
                        if (std.mem.eql(u8, m.from, name)) mapped = true;
                    }
                    if (mapped) continue;
                    try item.object.put(arena, "name", .{ .string = try prefixed(arena, ref.id, name) });
                    try parent.object.getPtr("parameters").?.array.append(item.*);
                }
            }
        }
        if (comp.object.getPtr("triggers")) |tv| {
            if (tv.* == .array) {
                for (tv.array.items) |*item| {
                    if (item.* != .object) continue;
                    try rewriteTrigger(arena, ref, &item.object, ids.items);
                    try parent.object.getPtr("triggers").?.array.append(item.*);
                }
            }
        }
        if (comp.object.getPtr("scenes")) |sv| {
            if (sv.* == .array) {
                if (parent.object.get("scenes") == null) try parent.object.put(arena, "scenes", .{ .array = std.json.Array.init(arena) });
                for (sv.array.items) |*item| {
                    if (item.* != .object) continue;
                    if (item.object.getPtr("name")) |nm| {
                        if (nm.* == .string) nm.* = .{ .string = try prefixed(arena, ref.id, nm.string) };
                    }
                    if (item.object.getPtr("nodes")) |nn| {
                        if (nn.* == .array) {
                            for (nn.array.items) |*nid| {
                                if (nid.* == .string) nid.* = .{ .string = try prefixed(arena, ref.id, nid.string) };
                            }
                        }
                    }
                    try parent.object.getPtr("scenes").?.array.append(item.*);
                }
            }
        }
        if (comp.object.getPtr("gestures")) |gv| {
            if (gv.* == .array) {
                if (parent.object.get("gestures") == null) try parent.object.put(arena, "gestures", .{ .array = std.json.Array.init(arena) });
                for (gv.array.items) |*item| {
                    if (item.* != .object) continue;
                    if (item.object.getPtr("name")) |nm| {
                        if (nm.* == .string) nm.* = .{ .string = try prefixed(arena, ref.id, nm.string) };
                    }
                    try parent.object.getPtr("gestures").?.array.append(item.*);
                }
            }
        }
        if (comp.object.get("capabilities")) |cv| {
            if (cv == .array) {
                const caps = &parent.object.getPtr("capabilities").?.array;
                for (cv.array.items) |item| {
                    if (item != .string) continue;
                    var present = false;
                    for (caps.items) |existing| {
                        if (existing == .string and std.mem.eql(u8, existing.string, item.string)) present = true;
                    }
                    if (!present) try caps.append(item);
                }
            }
        }
    }
    return std.json.Stringify.valueAlloc(arena, parent, .{}) catch return error.OutOfMemory;
}

fn ensureArray(arena: std.mem.Allocator, o: *std.json.ObjectMap, key: []const u8) Error!void {
    if (o.get(key)) |v| {
        if (v != .array) return error.BadComponents;
        return;
    }
    try o.put(arena, key, .{ .array = std.json.Array.init(arena) });
}

const t = std.testing;

const parent_src =
    \\{"glf":"1.0","id":"com.example.parent","version":"1.0.0","display_name":"P","engine_compat":">=0.5",
    \\ "capabilities":["face"],
    \\ "parameters":[{"name":"intensity","type":"float","default":0.5,"min":0,"max":1}],
    \\ "nodes":[{"id":"base","type":"grade.pass","inputs":{"frame":"camera"},"params":{}}],
    \\ "triggers":[],
    \\ "components":[{"id":"glow","bundle":"glow-kit","params":{"strength":"intensity"}}]}
;

const component_src =
    \\{"glf":"1.0","id":"com.example.glow","version":"1.0.0","display_name":"G","engine_compat":">=0.5",
    \\ "capabilities":["face","hands"],
    \\ "parameters":[{"name":"strength","type":"float","default":0.2,"min":0,"max":1},{"name":"spin","type":"float","default":0,"min":0,"max":360}],
    \\ "nodes":[
    \\  {"id":"bloom","type":"bloom.pass","inputs":{"frame":"camera"},"params":{"amount":"$strength"}},
    \\  {"id":"badge","type":"sprite.2d","inputs":{"frame":"bloom"},"params":{},"sprite":{"rotation_param":"spin"}},
    \\  {"id":"clip","type":"video.texture","inputs":{"frame":"badge"},"params":{},"video":{"source":"intro"}}],
    \\ "triggers":[
    \\  {"when":"param('strength') > 0.5 && counter('hits') > 2 && hands.gesture('Thumb_Up')","action":{"kind":"param_ramp","target":"spin","to":90,"duration_ms":100}},
    \\  {"when":"tap","action":{"kind":"hide","target":"badge"}},
    \\  {"when":"face.present","action":{"kind":"play_sound","target":"sounds/ping.wav"}}],
    \\ "scenes":[{"name":"on","nodes":["badge"]}]}
;

test "list reads the parent's components and refuses a bad entry" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const refs = try list(arena.allocator(), parent_src);
    try t.expectEqual(@as(usize, 1), refs.len);
    try t.expectEqualStrings("glow", refs[0].id);
    try t.expectEqualStrings("glow-kit", refs[0].bundle);
    try t.expectEqualStrings("intensity", refs[0].mapping[0].to);
    try t.expectEqual(@as(usize, 0), (try list(arena.allocator(), "{\"nodes\":[]}")).len);
    try t.expectError(error.BadComponents, list(arena.allocator(), "{\"components\":[{\"id\":\"bad id\",\"bundle\":\"x\"}]}"));
}

test "compose prefixes the component and maps its parameter onto the parent's" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const refs = try list(a, parent_src);
    const out = try compose(a, parent_src, refs, &.{component_src});
    try t.expect(std.mem.indexOf(u8, out, "\"components\"") == null);
    try t.expect(std.mem.indexOf(u8, out, "\"id\":\"glow.bloom\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"frame\":\"glow.bloom\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"frame\":\"camera\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"amount\":\"$intensity\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"rotation_param\":\"glow.spin\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"source\":\"glow.intro\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"name\":\"glow.spin\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"name\":\"glow.strength\"") == null);
    try t.expect(std.mem.indexOf(u8, out, "param('intensity') > 0.5 && counter('glow.hits') > 2 && hands.gesture('Thumb_Up')") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"target\":\"glow.spin\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"target\":\"glow.badge\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"target\":\"components/glow-kit/sounds/ping.wav\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"name\":\"glow.on\"") != null);
    try t.expect(std.mem.indexOf(u8, out, "\"hands\"") != null);
    const nested = "{\"glf\":\"1.0\",\"components\":[{\"id\":\"x\",\"bundle\":\"y\"}]}";
    try t.expectError(error.NestedComponents, compose(a, parent_src, refs, &.{nested}));
}
