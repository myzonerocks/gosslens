//! Generates lenses/reference/shadow-ground/assets/ground.glb: a flat lit
//! quad with upward normals below the model origin, the receiver a cast
//! shadow lands on. Run `zig run tools/gen_shadow_asset.zig` to regenerate;
//! output committed.

const std = @import("std");

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const positions = [4][3]f32{
        .{ -2.0, -0.6, -2.0 },
        .{ 2.0, -0.6, -2.0 },
        .{ 2.0, -0.6, 2.0 },
        .{ -2.0, -0.6, 2.0 },
    };
    const normals = [4][3]f32{ .{ 0, 1, 0 }, .{ 0, 1, 0 }, .{ 0, 1, 0 }, .{ 0, 1, 0 } };
    const indices = [6]u16{ 0, 2, 1, 0, 3, 2 };

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&positions)); // 0..48
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&normals)); // 48..96
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&indices)); // 96..108
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":48}},
        \\{{"buffer":0,"byteOffset":48,"byteLength":48}},
        \\{{"buffer":0,"byteOffset":96,"byteLength":12}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[-2.0,-0.6,-2.0],"max":[2.0,-0.6,2.0]}},
        \\{{"bufferView":1,"componentType":5126,"count":4,"type":"VEC3"}},
        \\{{"bufferView":2,"componentType":5123,"count":6,"type":"SCALAR"}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[0.85,0.85,0.8,1.0],"metallicFactor":0.0,"roughnessFactor":1.0}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0,"NORMAL":1}},"indices":2,"material":0}}]}}],
        \\"nodes":[{{"mesh":0,"name":"ground"}}],
        \\"scenes":[{{"nodes":[0]}}],"scene":0}}
    , .{bin.items.len});

    var json_padded: std.ArrayList(u8) = .empty;
    try json_padded.appendSlice(gpa, json);
    while (json_padded.items.len % 4 != 0) try json_padded.append(gpa, ' ');

    var glb: std.ArrayList(u8) = .empty;
    const total: u32 = @intCast(12 + 8 + json_padded.items.len + 8 + bin.items.len);
    var scratch: [4]u8 = undefined;
    std.mem.writeInt(u32, &scratch, 0x46546C67, .little);
    try glb.appendSlice(gpa, &scratch);
    std.mem.writeInt(u32, &scratch, 2, .little);
    try glb.appendSlice(gpa, &scratch);
    std.mem.writeInt(u32, &scratch, total, .little);
    try glb.appendSlice(gpa, &scratch);
    std.mem.writeInt(u32, &scratch, @intCast(json_padded.items.len), .little);
    try glb.appendSlice(gpa, &scratch);
    std.mem.writeInt(u32, &scratch, 0x4E4F534A, .little);
    try glb.appendSlice(gpa, &scratch);
    try glb.appendSlice(gpa, json_padded.items);
    std.mem.writeInt(u32, &scratch, @intCast(bin.items.len), .little);
    try glb.appendSlice(gpa, &scratch);
    std.mem.writeInt(u32, &scratch, 0x004E4942, .little);
    try glb.appendSlice(gpa, &scratch);
    try glb.appendSlice(gpa, bin.items);

    for ([_][]const u8{ "lenses/reference/shadow-ground/assets", "lenses/reference/shadow-ground-flat/assets" }) |dir| {
        try std.Io.Dir.cwd().createDirPath(init.io, dir);
        const path = try std.fmt.allocPrint(gpa, "{s}/ground.glb", .{dir});
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = glb.items });
    }
    std.debug.print("gen_shadow_asset: wrote ground.glb ({d} bytes) to both shadow lenses\n", .{glb.items.len});
    return 0;
}
