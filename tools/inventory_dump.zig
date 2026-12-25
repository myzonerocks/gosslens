//! Writes the inventory: every subsystem and every adapter this engine
//! carries, what each one is for, and which standards entries govern it. The
//! tree is walked rather than listed by hand, so a new subsystem that nobody
//! inventoried fails the check instead of going unnoticed.

const std = @import("std");

/// What a part of the engine is for, in one line. A part with no line here is
/// a part nobody has described, which the check refuses.
const Described = struct { name: []const u8, purpose: []const u8, domains: []const []const u8 };

const subsystems = [_]Described{
    .{ .name = "abi", .purpose = "The C ABI every host calls, its structs frozen and its revision checked", .domains = &.{"abi"} },
    .{ .name = "composite", .purpose = "Blending, layering and the join between two shots", .domains = &.{"composite"} },
    .{ .name = "diag", .purpose = "How the engine reports what it could not do", .domains = &.{} },
    .{ .name = "edit", .purpose = "The reel: rational time, plans, projects, transitions, captions and export cadence", .domains = &.{ "edit", "editorial" } },
    .{ .name = "fx", .purpose = "The OpenFX host: a plugin's lifecycle, the suites it is answered with and the frames it renders", .domains = &.{"fx"} },
    .{ .name = "geo", .purpose = "Places and the world mesh a session anchors to", .domains = &.{} },
    .{ .name = "graph", .purpose = "The node graph a lens and a material are both expressed in", .domains = &.{"lens"} },
    .{ .name = "input", .purpose = "Gestures a lens responds to", .domains = &.{} },
    .{ .name = "lens", .purpose = "The lens format, its runtime, its triggers and its animation", .domains = &.{ "lens", "animation" } },
    .{ .name = "material", .purpose = "Material graphs, validated and lowered to a shader", .domains = &.{"material"} },
    .{ .name = "math", .purpose = "The arithmetic every other subsystem shares", .domains = &.{} },
    .{ .name = "media", .purpose = "Pictures, sound, containers, colour and the graphics formats read at the boundary", .domains = &.{ "media", "audio", "color", "graphics" } },
    .{ .name = "memory", .purpose = "What an agent remembers across sessions", .domains = &.{} },
    .{ .name = "nav", .purpose = "Routes over a scanned world", .domains = &.{} },
    .{ .name = "particles", .purpose = "Particle systems and their fluid solver", .domains = &.{} },
    .{ .name = "perception", .purpose = "The perception record, its schema and what a snapshot carries", .domains = &.{"perception"} },
    .{ .name = "safety", .purpose = "Taxonomy, evidence, calibration and the decision point that abstains", .domains = &.{"security"} },
    .{ .name = "screen", .purpose = "Screen capture and what a shared surface carries", .domains = &.{} },
    .{ .name = "spatial", .purpose = "Spatial anchors and the world a session places things in", .domains = &.{} },
    .{ .name = "stroke", .purpose = "Drawing on a frame and on a shared board", .domains = &.{} },
    .{ .name = "text", .purpose = "Text shaping, fonts and the words a lens draws", .domains = &.{} },
    .{ .name = "tracking", .purpose = "Face, hand, body, pet and object tracking, and the bundles they load from", .domains = &.{} },
};

const adapters = [_]Described{
    .{ .name = "android", .purpose = "The JNI surface the Kotlin SDK calls", .domains = &.{"abi"} },
    .{ .name = "angle", .purpose = "The GL translation layer the web and desktop paths use", .domains = &.{} },
    .{ .name = "asset", .purpose = "Assets a package carries, read into what the renderer holds", .domains = &.{"graphics"} },
    .{ .name = "audio", .purpose = "Audio playback through the platform's own device", .domains = &.{"audio"} },
    .{ .name = "beauty", .purpose = "The beauty and retouch pipeline", .domains = &.{} },
    .{ .name = "bgfx", .purpose = "The renderer: passes, shaders and the composite chain", .domains = &.{"composite"} },
    .{ .name = "gltf", .purpose = "Models read at the boundary", .domains = &.{"graphics"} },
    .{ .name = "image", .purpose = "The one CPU conversion authority between pixel formats", .domains = &.{"color"} },
    .{ .name = "media", .purpose = "Recording, decoding and muxing through each platform's own codecs", .domains = &.{"media"} },
    .{ .name = "physics", .purpose = "Rigid bodies and cloth", .domains = &.{} },
    .{ .name = "screen", .purpose = "Capturing another window or display", .domains = &.{} },
    .{ .name = "script", .purpose = "The script engine a lens behaviour runs in", .domains = &.{"lens"} },
    .{ .name = "tracking", .purpose = "The inference runtimes the trackers and classifiers run on", .domains = &.{"perception"} },
};

fn describedIn(list: []const Described, name: []const u8) ?Described {
    for (list) |held| {
        if (std.mem.eql(u8, held.name, name)) return held;
    }
    return null;
}

/// Every directory under one root, which is what the engine actually carries.
fn walk(gpa: std.mem.Allocator, io: std.Io, root: []const u8) ![]const []const u8 {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var names: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .directory) continue;
        try names.append(gpa, try gpa.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);
    return names.toOwnedSlice(gpa);
}

fn writeTable(w: *std.Io.Writer, title: []const u8, root: []const u8, found: []const []const u8, list: []const Described, register: std.json.Value) !void {
    try w.print("\n## {s}\n\n| Part | What it is for | Standards entries | Status |\n|---|---|---|---|\n", .{title});
    for (found) |name| {
        const described = describedIn(list, name) orelse continue;
        var entries: std.ArrayList([]const u8) = .empty;
        defer entries.deinit(std.heap.page_allocator);
        var weakest: []const u8 = "none";
        for (register.object.get("entries").?.array.items) |item| {
            const domain = item.object.get("domain").?.string;
            for (described.domains) |held| {
                if (!std.mem.eql(u8, held, domain)) continue;
                try entries.append(std.heap.page_allocator, item.object.get("id").?.string);
                const status = item.object.get("status").?.string;
                weakest = weakestOf(weakest, status);
            }
        }
        try w.print("| `{s}/{s}` | {s} | ", .{ root, name, described.purpose });
        if (entries.items.len == 0) {
            try w.writeAll("none: it implements no published specification");
        } else {
            for (entries.items, 0..) |id, at| {
                if (at > 0) try w.writeAll(", ");
                try w.print("`{s}`", .{id});
            }
        }
        try w.print(" | {s} |\n", .{weakest});
    }
}

/// The weakest status among a part's entries, because a part is only as
/// qualified as its least qualified claim.
fn weakestOf(current: []const u8, candidate: []const u8) []const u8 {
    const order = [_][]const u8{ "intent", "partial", "qualified" };
    const rank = struct {
        fn of(status: []const u8, names: []const []const u8) usize {
            for (names, 0..) |held, at| {
                if (std.mem.eql(u8, held, status)) return at;
            }
            return names.len;
        }
    };
    if (std.mem.eql(u8, current, "none")) return candidate;
    return if (rank.of(candidate, &order) < rank.of(current, &order)) candidate else current;
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const output = args.next() orelse {
        std.debug.print("usage: inventory_dump <output.md>\n", .{});
        return 2;
    };

    const register_text = try std.Io.Dir.cwd().readFileAlloc(init.io, "docs/standards-register.json", gpa, .limited(4 << 20));
    var register = try std.json.parseFromSlice(std.json.Value, gpa, register_text, .{});
    defer register.deinit();

    const core = try walk(gpa, init.io, "core");
    const adapter_dirs = try walk(gpa, init.io, "adapters");

    // A part on disk that nobody described is a part nobody inventoried.
    var missing: usize = 0;
    for (core) |name| {
        if (describedIn(&subsystems, name) == null) {
            std.debug.print("inventory: core/{s} is not described\n", .{name});
            missing += 1;
        }
    }
    for (adapter_dirs) |name| {
        if (describedIn(&adapters, name) == null) {
            std.debug.print("inventory: adapters/{s} is not described\n", .{name});
            missing += 1;
        }
    }
    if (missing > 0) return 1;

    var out: std.Io.Writer.Allocating = .init(gpa);
    const w = &out.writer;
    try w.writeAll(
        \\# Inventory
        \\
        \\Every subsystem and every adapter this engine carries, what each is for,
        \\and the standards entries that govern it. A part's status is the weakest
        \\of its entries, because a part is only as qualified as its least
        \\qualified claim; a part governed by no published specification says so
        \\rather than borrowing one.
        \\
        \\This page is written by `zig build inventory`, which walks the tree and
        \\reads `standards-register.json`. A directory nobody has described fails
        \\that step, so the inventory cannot quietly fall behind the engine.
        \\
    );
    try writeTable(w, "Subsystems", "core", core, &subsystems, register.value);
    try writeTable(w, "Adapters", "adapters", adapter_dirs, &adapters, register.value);

    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = output, .data = out.written() });
    std.debug.print("inventory: wrote {s}\n", .{output});
    return 0;
}
