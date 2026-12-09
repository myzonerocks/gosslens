//! Spellings that differ between the pinned compiler and the development one
//! the shadow lane builds with, in one file, so a language change touches one
//! place rather than every caller.

const std = @import("std");

/// Tears a directory walker down on either compiler: the pinned one's deinit
/// takes nothing and the development one's takes the io the walk was opened
/// with. The arity is read at compile time, so only the call that exists is
/// ever analysed.
pub fn closeWalker(walker: anytype, io: std.Io) void {
    const info = @typeInfo(@TypeOf(@TypeOf(walker.*).deinit)).@"fn";
    const arity = comptime if (@hasField(@TypeOf(info), "param_types")) info.param_types.len else info.params.len;
    if (comptime arity == 2) walker.deinit(io) else walker.deinit();
}

test "a walker closes on this compiler" {
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io(), ".", .{ .iterate = true });
    defer dir.close(std.testing.io());
    var walker = try dir.walk(std.testing.allocator);
    closeWalker(&walker, std.testing.io());
}
