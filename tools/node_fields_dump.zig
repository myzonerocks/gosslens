//! Writes the per-type node field schema from the engine's own structs, so the
//! published edition and the parser are one thing rather than two.

const std = @import("std");
const manifest = @import("manifest");

fn kindOf(comptime T: type) []const u8 {
    return switch (@typeInfo(T)) {
        .float => "number",
        .int => "integer",
        .bool => "boolean",
        .pointer => "string",
        .optional => |held| kindOf(held.child),
        .array => |held| if (held.child == u8) "string" else "array",
        .@"struct" => "object",
        .@"enum" => "string",
        else => "unknown",
    };
}

fn writeDefault(w: *std.Io.Writer, comptime T: type, value: T) !void {
    switch (@typeInfo(T)) {
        .float => try w.print("{d}", .{value}),
        .int => try w.print("{d}", .{value}),
        .bool => try w.print("{}", .{value}),
        .pointer => try w.print("{f}", .{std.json.fmt(value, .{})}),
        .optional => if (value) |held| try writeDefault(w, @TypeOf(held), held) else try w.writeAll("null"),
        .array => |held| if (held.child == u8) try w.print("{f}", .{std.json.fmt(&value, .{})}) else try w.writeAll("null"),
        else => try w.writeAll("null"),
    }
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const output = args.next() orelse {
        std.debug.print("usage: node_fields_dump <output.json>\n", .{});
        return 2;
    };

    var out: std.Io.Writer.Allocating = .init(gpa);
    const w = &out.writer;
    try w.writeAll(
        \\{
        \\  "edition": "glf-1.0",
        \\  "note": "The fields each node type's own settings object carries, generated from the engine's own structs. A document may carry a field outside this schema; it is reported and ignored rather than guessed at. The build checks this file against those structs, so one changing without the other fails.",
        \\  "settings": [
        \\
    );
    @setEvalBranchQuota(400_000);
    inline for (manifest.node_field_sets, 0..) |set, index| {
        try w.print("    {{ \"type\": \"{s}\", \"key\": \"{s}\", \"fields\": [", .{ set.type, set.key });
        const info = @typeInfo(set.Schema).@"struct";
        inline for (info.field_names, info.field_types, info.field_attrs, 0..) |field_name, FieldType, attrs, at| {
            if (at > 0) try w.writeAll(",");
            // A field with no default is one a document must carry, which is
            // the difference between an option and a requirement.
            const fallback = comptime attrs.defaultValue(FieldType);
            try w.print("\n      {{ \"name\": \"{s}\", \"kind\": \"{s}\", \"required\": {}, \"default\": ", .{ field_name, kindOf(FieldType), fallback == null });
            if (fallback) |value| try writeDefault(w, FieldType, value) else try w.writeAll("null");
            try w.writeAll(" }");
        }
        try w.writeAll(if (info.field_names.len > 0) "\n    ]" else "]");
        try w.writeAll(if (index + 1 < manifest.node_field_sets.len) "},\n" else "}\n");
    }
    try w.writeAll("  ]\n}\n");

    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = output, .data = out.written() });
    std.debug.print("node_fields_dump: wrote {s}\n", .{output});
    return 0;
}
