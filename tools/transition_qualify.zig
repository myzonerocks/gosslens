//! Qualifies a library of upstream transition shaders file by file: every
//! file is read, classified and reported, so what this engine can import is a
//! measurement over the library rather than a claim about one shader.

const std = @import("std");
const edit = @import("edit");

fn reasonName(reason: edit.gl_transition.Refusal) []const u8 {
    return @tagName(reason);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const library = args.next() orelse {
        std.debug.print("usage: transition_qualify <library-dir> [report.json]\n", .{});
        return 2;
    };
    const report_path = args.next();

    var dir = std.Io.Dir.cwd().openDir(init.io, library, .{ .iterate = true }) catch {
        std.debug.print("transition_qualify: no library at '{s}', so nothing was qualified\n", .{library});
        return 0;
    };
    defer dir.close(init.io);

    var names: std.ArrayList([]const u8) = .empty;
    var walker = dir.iterate();
    while (try walker.next(init.io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".glsl")) continue;
        try names.append(gpa, try gpa.dupe(u8, entry.name));
    }
    std.mem.sort([]const u8, names.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    var report: std.Io.Writer.Allocating = .init(gpa);
    try report.writer.writeAll("{\n  \"library\": \"");
    try report.writer.writeAll(library);
    try report.writer.writeAll("\",\n  \"shaders\": [\n");

    var tally: edit.gl_transition.Tally = .{};
    for (names.items, 0..) |name, at| {
        const source = try dir.readFileAlloc(init.io, name, gpa, .limited(1 << 20));
        const stem = std.fs.path.stem(name);
        const held = try edit.gl_transition.read(gpa, stem, source);
        tally.add(held);

        try report.writer.print(
            "    {{ \"name\": \"{s}\", \"author\": \"{s}\", \"license\": \"{s}\", \"parameters\": {d}, \"importable\": {}, \"refusals\": [",
            .{ stem, held.author, held.license, held.parameters.len, held.importable() },
        );
        for (held.refusals, 0..) |reason, r| {
            if (r > 0) try report.writer.writeAll(", ");
            try report.writer.print("\"{s}\"", .{reasonName(reason)});
        }
        try report.writer.writeAll("] }");
        if (at + 1 < names.items.len) try report.writer.writeByte(',');
        try report.writer.writeByte('\n');

        std.debug.print("transition_qualify: {s} by {s} under {s}: {s}\n", .{
            stem,
            if (held.author.len > 0) held.author else "nobody named",
            if (held.license.len > 0) held.license else "no licence",
            if (held.importable()) "importable" else if (held.refusals.len > 0) reasonName(held.refusals[0]) else "unlicensed",
        });
    }

    try report.writer.print(
        "  ],\n  \"files\": {d},\n  \"importable\": {d},\n  \"unlicensed\": {d},\n  \"refused\": {{",
        .{ tally.files, tally.importable, tally.unlicensed },
    );
    for (std.enums.values(edit.gl_transition.Refusal), 0..) |reason, f| {
        if (f > 0) try report.writer.writeByte(',');
        try report.writer.print(" \"{s}\": {d}", .{ reasonName(reason), tally.refused[f] });
    }
    try report.writer.writeAll(" }\n}\n");

    if (report_path) |path| {
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = report.written() });
        std.debug.print("transition_qualify: wrote {s}\n", .{path});
    }
    std.debug.print("transition_qualify: {d} of {d} file(s) are importable\n", .{ tally.importable, tally.files });
    return 0;
}
