//! Writes one corpus photograph out as the raw frame a device probe submits:
//! a width, a height and then RGBA rows. A device carries no image decoder of
//! this project's own, so the decode happens here and the bytes travel.

const std = @import("std");
const stb = @import("stb");

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const source = args.next() orelse ".models/corpus/face_frontal_b.jpg";
    const out_path = args.next() orelse "zig-out/device-frame.rgba";
    const wanted_width: u32 = if (args.next()) |held| std.fmt.parseInt(u32, held, 10) catch 720 else 720;

    const encoded = try std.Io.Dir.cwd().readFileAlloc(init.io, source, gpa, .limited(64 << 20));
    var source_width: c_int = 0;
    var source_height: c_int = 0;
    var channels: c_int = 0;
    const pixels = stb.stbi_load_from_memory(encoded.ptr, @intCast(encoded.len), &source_width, &source_height, &channels, 4) orelse {
        std.debug.print("frame_dump: {s} would not decode\n", .{source});
        return 1;
    };
    defer stb.stbi_image_free(pixels);

    // Scaled to the width a camera frame arrives at, keeping its own shape.
    const out_width = wanted_width;
    const out_height: u32 = @intCast(@divTrunc(@as(i64, source_height) * wanted_width, @as(i64, @intCast(source_width))));
    const out = try gpa.alloc(u8, @as(usize, out_width) * out_height * 4);
    for (0..out_height) |row| {
        const source_row = @divTrunc(row * @as(usize, @intCast(source_height)), out_height);
        for (0..out_width) |column| {
            const source_column = @divTrunc(column * @as(usize, @intCast(source_width)), out_width);
            const from = (source_row * @as(usize, @intCast(source_width)) + source_column) * 4;
            @memcpy(out[(row * out_width + column) * 4 ..][0..4], pixels[from..][0..4]);
        }
    }

    var file: std.ArrayList(u8) = .empty;
    var header: [8]u8 = undefined;
    std.mem.writeInt(u32, header[0..4], out_width, .little);
    std.mem.writeInt(u32, header[4..8], out_height, .little);
    try file.appendSlice(gpa, &header);
    try file.appendSlice(gpa, out);
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = out_path, .data = file.items });
    std.debug.print("frame_dump: wrote {s}, {d}x{d}\n", .{ out_path, out_width, out_height });
    return 0;
}
