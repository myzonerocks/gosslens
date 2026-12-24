//! Imports one upstream transition shader: reads what it is and who owns it,
//! then writes the pass this engine compiles. A file with no licence, or a
//! body outside the subset, is refused rather than imported.

const std = @import("std");
const edit = @import("edit");

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const input = args.next() orelse {
        std.debug.print("usage: transition_import <input.glsl> <output.sc>\n", .{});
        return 2;
    };
    const output = args.next() orelse {
        std.debug.print("usage: transition_import <input.glsl> <output.sc>\n", .{});
        return 2;
    };

    const source = try std.Io.Dir.cwd().readFileAlloc(init.io, input, gpa, .limited(1 << 20));
    const name = std.fs.path.stem(input);
    const held = try edit.gl_transition.read(gpa, name, source);
    if (!held.importable()) {
        std.debug.print("transition_import: '{s}' is not importable: {d} refusal(s), licence '{s}'\n", .{ name, held.refusals.len, held.license });
        return 1;
    }

    const pass = try edit.gl_transition.toPassSource(gpa, held, source);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = output, .data = pass });
    return 0;
}
