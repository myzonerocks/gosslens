//! Every reference-lens asset that is generated rather than captured: the
//! morph quad, the animation clips, the skinned body, the shadow ground, the
//! backdrop, the environment map, the gif sprite and the geometric font. One
//! builder per asset, written or compared against what is committed.

const std = @import("std");
const ttf = @import("ttf");

/// Each picture asset's own size, named where it is used rather than shared,
/// because a backdrop, an environment map and a gif sprite are different
/// pictures that happen to be written by one tool.
const backdrop_side: u32 = 256;
const env_width: u32 = 128;
const env_height: u32 = 64;
const gif_side: u32 = 32;
const gif_frames: u32 = 6;

fn appendU16(out: *std.ArrayList(u8), gpa: std.mem.Allocator, v: u16) !void {
    try out.append(gpa, @intCast(v & 0xff));
    try out.append(gpa, @intCast(v >> 8));
}


fn crc32(data: []const u8) u32 {
    var crc: u32 = 0xFFFFFFFF;
    for (data) |byte| {
        crc ^= byte;
        var bit: u8 = 0;
        while (bit < 8) : (bit += 1) {
            crc = if (crc & 1 != 0) (crc >> 1) ^ 0xEDB88320 else crc >> 1;
        }
    }
    return crc ^ 0xFFFFFFFF;
}

fn adler32(data: []const u8) u32 {
    var a: u32 = 1;
    var b: u32 = 0;
    for (data) |x| {
        a = (a + x) % 65521;
        b = (b + a) % 65521;
    }
    return (b << 16) | a;
}

fn writeChunk(out: *std.ArrayList(u8), gpa: std.mem.Allocator, ctype: []const u8, data: []const u8) !void {
    var len4: [4]u8 = undefined;
    std.mem.writeInt(u32, &len4, @intCast(data.len), .big);
    try out.appendSlice(gpa, &len4);
    try out.appendSlice(gpa, ctype);
    try out.appendSlice(gpa, data);
    var typed: std.ArrayList(u8) = .empty;
    defer typed.deinit(gpa);
    try typed.appendSlice(gpa, ctype);
    try typed.appendSlice(gpa, data);
    var crc4: [4]u8 = undefined;
    std.mem.writeInt(u32, &crc4, crc32(typed.items), .big);
    try out.appendSlice(gpa, &crc4);
}

fn clamp8(v: f32) u8 {
    return @intFromFloat(std.math.clamp(v, 0.0, 1.0) * 255.0 + 0.5);
}




const palette = [_][3]u8{
    .{ 20, 20, 30 }, // 0 background
    .{ 240, 90, 70 }, // 1 bar
    .{ 90, 200, 120 }, // 2 accent
    .{ 60, 120, 240 }, // 3 accent
};

const Pt = [2]i16;

/// A stroke is a rectangle in a 1000-unit em; glyphs are unions of strokes,
/// each its own contour, which the non-zero fill reads as one shape.
fn bar(x0: i16, y0: i16, x1: i16, y1: i16) [4]Pt {
    return .{ .{ x0, y0 }, .{ x0, y1 }, .{ x1, y1 }, .{ x1, y0 } };
}


const Asset = struct {
    name: []const u8,
    paths: []const []const u8,
    build: *const fn (std.mem.Allocator) anyerror![]u8,
};

const assets = [_]Asset{
    .{ .name = "anim-mixer", .paths = &.{ "lenses/reference/anim-mixer/assets/body.glb" }, .build = buildAnimMixer },
    .{ .name = "backdrop", .paths = &.{ "lenses/reference/backdrop-flat/assets/backdrop.png" }, .build = buildBackdrop },
    .{ .name = "env", .paths = &.{ "lenses/reference/env-map/assets/sky.png" }, .build = buildEnv },
    .{ .name = "gif", .paths = &.{ "lenses/reference/gif-sprite/assets/clip.gif" }, .build = buildGif },
    .{ .name = "morph", .paths = &.{ "lenses/reference/morph-blend/assets/face.glb" }, .build = buildMorph },
    .{ .name = "reenact", .paths = &.{ "lenses/reference/face-reenact/assets/face.glb" }, .build = buildReenact },
    .{ .name = "skinned-body", .paths = &.{ "lenses/reference/skinned-body/assets/body.glb" }, .build = buildSkinnedBody },
    .{ .name = "trigger-anim", .paths = &.{ "lenses/reference/trigger-anim/assets/clip.glb" }, .build = buildTriggerAnim },
    .{ .name = "shadow", .paths = &.{ "lenses/reference/shadow-ground/assets/ground.glb", "lenses/reference/shadow-ground-flat/assets/ground.glb" }, .build = buildShadow },
    .{ .name = "visemes", .paths = &.{"lenses/reference/voice-visemes/assets/face.glb"}, .build = buildVisemes },
    .{ .name = "font", .paths = &.{"lenses/reference/text-truetype/assets/geometric.ttf"}, .build = buildFont },
};

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    var checking = false;
    var wanted: ?[]const u8 = null;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--check")) checking = true else wanted = arg;
    }

    var written: usize = 0;
    var drifted: usize = 0;
    for (assets) |asset| {
        if (wanted) |only| {
            if (!std.mem.eql(u8, only, asset.name)) continue;
        }
        const bytes = try asset.build(gpa);
        defer gpa.free(bytes);
        for (asset.paths) |path| {
            if (checking) {
                const held = std.Io.Dir.cwd().readFileAlloc(init.io, path, gpa, .limited(8 << 20)) catch {
                    drifted += 1;
                    continue;
                };
                defer gpa.free(held);
                if (!std.mem.eql(u8, held, bytes)) drifted += 1;
                continue;
            }
            const dir = std.fs.path.dirname(path) orelse ".";
            try std.Io.Dir.cwd().createDirPath(init.io, dir);
            try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = path, .data = bytes });
            written += 1;
        }
    }

    if (checking) {
        if (drifted > 0) {
            std.debug.print("reference_assets: {d} asset(s) differ from their builder; run zig build reference-assets\n", .{drifted});
            return 1;
        }
        std.debug.print("reference_assets: every generated asset matches its builder\n", .{});
        return 0;
    }
    std.debug.print("reference_assets: wrote {d} file(s)\n", .{written});
    return 0;
}

/// Generates lenses/reference/anim-mixer/assets/body.glb: a flat-colored
/// quad with two clips on one node, a spin rotation and a slide
/// translation held in +x, so a render proof can blend between them.
fn buildAnimMixer(gpa: std.mem.Allocator) ![]u8 {
    const positions = [4][3]f32{
        .{ -0.5, -0.5, 0.0 },
        .{ 0.5, -0.5, 0.0 },
        .{ 0.5, 0.5, 0.0 },
        .{ -0.5, 0.5, 0.0 },
    };
    const indices = [6]u16{ 0, 1, 2, 0, 2, 3 };
    const times = [3]f32{ 0.0, 1.0, 2.0 };
    // Clip 0 "spin": 0, 180, 360 degrees about z (the negated identity at
    // 360 keeps the turn going the same way instead of snapping back).
    const rotations = [3][4]f32{
        .{ 0.0, 0.0, 0.0, 1.0 },
        .{ 0.0, 0.0, 1.0, 0.0 },
        .{ 0.0, 0.0, 0.0, -1.0 },
    };
    // Clip 1 "slide": held at a +x offset across the whole clip, so even
    // at time zero it draws the quad shifted right of the spin clip.
    const translations = [3][3]f32{
        .{ 0.8, 0.0, 0.0 },
        .{ 0.8, 0.1, 0.0 },
        .{ 0.8, 0.0, 0.0 },
    };

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&positions)); // 0..48
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&indices)); // 48..60
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);
    const times_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&times)); // +12
    const rotations_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&rotations)); // +48
    const translations_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&translations)); // +36
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":48}},
        \\{{"buffer":0,"byteOffset":48,"byteLength":12}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":12}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":48}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":36}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[-0.5,-0.5,0.0],"max":[0.5,0.5,0.0]}},
        \\{{"bufferView":1,"componentType":5123,"count":6,"type":"SCALAR"}},
        \\{{"bufferView":2,"componentType":5126,"count":3,"type":"SCALAR"}},
        \\{{"bufferView":3,"componentType":5126,"count":3,"type":"VEC4"}},
        \\{{"bufferView":4,"componentType":5126,"count":3,"type":"VEC3"}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[1.0,0.35,0.1,1.0]}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1,"material":0}}]}}],
        \\"nodes":[{{"mesh":0,"name":"body"}}],
        \\"animations":[
        \\{{"name":"spin","samplers":[{{"input":2,"output":3,"interpolation":"LINEAR"}}],
        \\"channels":[{{"sampler":0,"target":{{"node":0,"path":"rotation"}}}}]}},
        \\{{"name":"slide","samplers":[{{"input":2,"output":4,"interpolation":"LINEAR"}}],
        \\"channels":[{{"sampler":0,"target":{{"node":0,"path":"translation"}}}}]}}],
        \\"scenes":[{{"nodes":[0]}}],"scene":0}}
    , .{ bin.items.len, times_offset, rotations_offset, translations_offset });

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
    return glb.items;
}

/// Generates lenses/reference/backdrop-flat/assets/backdrop.png: one flat
/// colour nothing in a camera frame carries, so a composite drawn over it
/// shows its own edge.
/// regenerate; output committed.
fn buildBackdrop(gpa: std.mem.Allocator) ![]u8 {
    // Filtered scanlines: each row is a filter byte (0, none) then RGBA.
    var raw: std.ArrayList(u8) = .empty;
    var y: u32 = 0;
    while (y < backdrop_side) : (y += 1) {
        try raw.append(gpa, 0);
        var x: u32 = 0;
        while (x < backdrop_side) : (x += 1) {
            // Flat magenta: red and blue high, green at nothing, so any green
            // left in a composite came from the frame behind the subject.
            try raw.appendSlice(gpa, &[_]u8{ 230, 0, 230, 255 });
        }
    }

    // zlib stream: header, one stored deflate block per 65535 bytes, adler.
    var zlib: std.ArrayList(u8) = .empty;
    try zlib.append(gpa, 0x78);
    try zlib.append(gpa, 0x01);
    var off: usize = 0;
    while (off < raw.items.len) {
        const remaining = raw.items.len - off;
        const block: usize = if (remaining > 65535) 65535 else remaining;
        const final: u8 = if (off + block >= raw.items.len) 1 else 0;
        try zlib.append(gpa, final);
        var len2: [2]u8 = undefined;
        std.mem.writeInt(u16, &len2, @intCast(block), .little);
        try zlib.appendSlice(gpa, &len2);
        std.mem.writeInt(u16, &len2, @intCast(~@as(u16, @intCast(block))), .little);
        try zlib.appendSlice(gpa, &len2);
        try zlib.appendSlice(gpa, raw.items[off .. off + block]);
        off += block;
    }
    var adler4: [4]u8 = undefined;
    std.mem.writeInt(u32, &adler4, adler32(raw.items), .big);
    try zlib.appendSlice(gpa, &adler4);

    var png: std.ArrayList(u8) = .empty;
    try png.appendSlice(gpa, &[_]u8{ 137, 80, 78, 71, 13, 10, 26, 10 });
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], backdrop_side, .big);
    std.mem.writeInt(u32, ihdr[4..8], backdrop_side, .big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // color type RGBA
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = 0;
    try writeChunk(&png, gpa, "IHDR", &ihdr);
    try writeChunk(&png, gpa, "IDAT", zlib.items);
    try writeChunk(&png, gpa, "IEND", &.{});
    return png.items;
}

/// Generates lenses/reference/env-map/assets/sky.png: a small equirect
/// environment - a blue sky over a warm ground with a single bright sun at
/// one longitude, so it is not rotationally symmetric and a yaw visibly pans
/// it.
fn buildEnv(gpa: std.mem.Allocator) ![]u8 {
    // Filtered scanlines: each row is a filter byte (0, none) then RGBA.
    var raw: std.ArrayList(u8) = .empty;
    var y: u32 = 0;
    while (y < env_height) : (y += 1) {
        try raw.append(gpa, 0);
        const lat: f32 = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(env_height));
        var x: u32 = 0;
        while (x < env_width) : (x += 1) {
            const lon: f32 = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(env_width));
            var r: f32 = 0;
            var g: f32 = 0;
            var b: f32 = 0;
            if (lat < 0.5) {
                // Sky: zenith blue fading to a pale horizon.
                const t = lat / 0.5;
                r = 0.2 + 0.65 * t;
                g = 0.45 + 0.5 * t;
                b = 0.9;
            } else {
                // Ground: warm earth darkening downward.
                const t = (lat - 0.5) / 0.5;
                r = 0.55 - 0.25 * t;
                g = 0.4 - 0.2 * t;
                b = 0.25 - 0.15 * t;
            }
            // A bright sun near one longitude and just above the horizon,
            // breaking the symmetry so a yaw pans the environment.
            const dl = lon - 0.25;
            const dv = lat - 0.42;
            const d2 = dl * dl + dv * dv;
            const sun = std.math.clamp(1.0 - d2 * 90.0, 0.0, 1.0);
            r += sun;
            g += sun * 0.95;
            b += sun * 0.7;
            try raw.append(gpa, clamp8(r));
            try raw.append(gpa, clamp8(g));
            try raw.append(gpa, clamp8(b));
            try raw.append(gpa, 255);
        }
    }

    // zlib stream: header, one stored deflate block per 65535 bytes, adler.
    var zlib: std.ArrayList(u8) = .empty;
    try zlib.append(gpa, 0x78);
    try zlib.append(gpa, 0x01);
    var off: usize = 0;
    while (off < raw.items.len) {
        const remaining = raw.items.len - off;
        const block: usize = if (remaining > 65535) 65535 else remaining;
        const final: u8 = if (off + block >= raw.items.len) 1 else 0;
        try zlib.append(gpa, final);
        var len2: [2]u8 = undefined;
        std.mem.writeInt(u16, &len2, @intCast(block), .little);
        try zlib.appendSlice(gpa, &len2);
        std.mem.writeInt(u16, &len2, @intCast(~@as(u16, @intCast(block))), .little);
        try zlib.appendSlice(gpa, &len2);
        try zlib.appendSlice(gpa, raw.items[off .. off + block]);
        off += block;
    }
    var adler4: [4]u8 = undefined;
    std.mem.writeInt(u32, &adler4, adler32(raw.items), .big);
    try zlib.appendSlice(gpa, &adler4);

    var png: std.ArrayList(u8) = .empty;
    try png.appendSlice(gpa, &[_]u8{ 137, 80, 78, 71, 13, 10, 26, 10 });
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], env_width, .big);
    std.mem.writeInt(u32, ihdr[4..8], env_height, .big);
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // color type RGBA
    ihdr[10] = 0;
    ihdr[11] = 0;
    ihdr[12] = 0;
    try writeChunk(&png, gpa, "IHDR", &ihdr);
    try writeChunk(&png, gpa, "IDAT", zlib.items);
    try writeChunk(&png, gpa, "IEND", &.{});
    return png.items;
}

/// Generates lenses/reference/gif-sprite/assets/clip.gif: a small looping
/// animation - a colored bar sweeping across the frame over six frames - so a
/// render proof can play it as a video texture and see the frame change.
fn buildGif(gpa: std.mem.Allocator) ![]u8 {
        var gifb: std.ArrayList(u8) = .empty;

    try gifb.appendSlice(gpa, "GIF89a");
    try appendU16(&gifb, gpa, @intCast(gif_side));
    try appendU16(&gifb, gpa, @intCast(gif_side));
    // Global color table present, 4 entries (2^(1+1)), so table size code 1.
    try gifb.append(gpa, 0x80 | 0x01);
    try gifb.append(gpa, 0); // background index
    try gifb.append(gpa, 0); // aspect ratio
    for (palette) |rgb| try gifb.appendSlice(gpa, &rgb);

    // Loop forever (NETSCAPE application extension).
    try gifb.appendSlice(gpa, &[_]u8{ 0x21, 0xFF, 0x0B });
    try gifb.appendSlice(gpa, "NETSCAPE2.0");
    try gifb.appendSlice(gpa, &[_]u8{ 0x03, 0x01, 0x00, 0x00, 0x00 });

    var f: u32 = 0;
    while (f < gif_frames) : (f += 1) {
        // Graphic control extension: 8 centiseconds per frame.
        try gifb.appendSlice(gpa, &[_]u8{ 0x21, 0xF9, 0x04, 0x00, 8, 0x00, 0x00, 0x00 });

        // Image descriptor covering the whole canvas.
        try gifb.append(gpa, 0x2C);
        try appendU16(&gifb, gpa, 0);
        try appendU16(&gifb, gpa, 0);
        try appendU16(&gifb, gpa, @intCast(gif_side));
        try appendU16(&gifb, gpa, @intCast(gif_side));
        try gifb.append(gpa, 0x00); // no local table, no interlace

        // A vertical bar sweeping left to right, with an accent stripe.
        const bar_x = (f * gif_side) / gif_frames;
        const indices = try gpa.alloc(u8, gif_side * gif_side);
        var y: u32 = 0;
        while (y < gif_side) : (y += 1) {
            var x: u32 = 0;
            while (x < gif_side) : (x += 1) {
                var idx: u8 = 0;
                if (x >= bar_x and x < bar_x + 5) idx = 1;
                if (y == gif_side / 2) idx = 2;
                if (x == bar_x) idx = 3;
                indices[y * gif_side + x] = idx;
            }
        }

        const min_code_size: u5 = 2;
        try gifb.append(gpa, min_code_size);
        const lzw = try encodeLzw(gpa, indices, min_code_size);
        // Split the LZW stream into sub-blocks of at most 255 bytes.
        var off: usize = 0;
        while (off < lzw.len) {
            const n: usize = if (lzw.len - off > 255) 255 else lzw.len - off;
            try gifb.append(gpa, @intCast(n));
            try gifb.appendSlice(gpa, lzw[off .. off + n]);
            off += n;
        }
        try gifb.append(gpa, 0x00); // sub-block terminator
    }
    try gifb.append(gpa, 0x3B); // trailer
    return gifb.items;
}

/// Generates lenses/reference/morph-blend/assets/face.glb: a flat quad
/// with one morph target that pushes its corners out, so weighting the
/// target expands it and a render proof can see the deform.
fn buildMorph(gpa: std.mem.Allocator) ![]u8 {
    const positions = [4][3]f32{
        .{ -0.5, -0.5, 0.0 },
        .{ 0.5, -0.5, 0.0 },
        .{ 0.5, 0.5, 0.0 },
        .{ -0.5, 0.5, 0.0 },
    };
    const indices = [6]u16{ 0, 1, 2, 0, 2, 3 };
    // Morph target: each corner's delta points further out, so at full
    // weight the quad doubles in size.
    const deltas = [4][3]f32{
        .{ -0.5, -0.5, 0.0 },
        .{ 0.5, -0.5, 0.0 },
        .{ 0.5, 0.5, 0.0 },
        .{ -0.5, 0.5, 0.0 },
    };

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&positions)); // 0..48
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&indices)); // 48..60
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);
    const deltas_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&deltas)); // +48
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":48}},
        \\{{"buffer":0,"byteOffset":48,"byteLength":12}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":48}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[-0.5,-0.5,0.0],"max":[0.5,0.5,0.0]}},
        \\{{"bufferView":1,"componentType":5123,"count":6,"type":"SCALAR"}},
        \\{{"bufferView":2,"componentType":5126,"count":4,"type":"VEC3","min":[-0.5,-0.5,0.0],"max":[0.5,0.5,0.0]}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[1.0,0.35,0.1,1.0]}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1,"material":0,"targets":[{{"POSITION":2}}]}}]}}],
        \\"nodes":[{{"mesh":0,"name":"face"}}],
        \\"scenes":[{{"nodes":[0]}}],"scene":0}}
    , .{ bin.items.len, deltas_offset });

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
    return glb.items;
}

/// Generates lenses/reference/face-reenact/assets/face.glb: the morph quad
/// whose single target is named jawOpen, so a retarget node binds it to the
/// jawOpen blendshape and an injected source performance drives the deform.
fn buildReenact(gpa: std.mem.Allocator) ![]u8 {
    const positions = [4][3]f32{
        .{ -0.5, -0.5, 0.0 },
        .{ 0.5, -0.5, 0.0 },
        .{ 0.5, 0.5, 0.0 },
        .{ -0.5, 0.5, 0.0 },
    };
    const indices = [6]u16{ 0, 1, 2, 0, 2, 3 };
    // Named jawOpen: each corner pushes further out, so the target at full
    // weight doubles the quad and a render proof can see the driven deform.
    const deltas = [4][3]f32{
        .{ -0.5, -0.5, 0.0 },
        .{ 0.5, -0.5, 0.0 },
        .{ 0.5, 0.5, 0.0 },
        .{ -0.5, 0.5, 0.0 },
    };

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&positions)); // 0..48
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&indices)); // 48..60
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);
    const deltas_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&deltas)); // +48
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":48}},
        \\{{"buffer":0,"byteOffset":48,"byteLength":12}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":48}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[-0.5,-0.5,0.0],"max":[0.5,0.5,0.0]}},
        \\{{"bufferView":1,"componentType":5123,"count":6,"type":"SCALAR"}},
        \\{{"bufferView":2,"componentType":5126,"count":4,"type":"VEC3","min":[-0.5,-0.5,0.0],"max":[0.5,0.5,0.0]}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[1.0,0.35,0.1,1.0]}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1,"material":0,"targets":[{{"POSITION":2}}]}}],"extras":{{"targetNames":["jawOpen"]}}}}],
        \\"nodes":[{{"mesh":0,"name":"face"}}],
        \\"scenes":[{{"nodes":[0]}}],"scene":0}}
    , .{ bin.items.len, deltas_offset });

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
    return glb.items;
}

/// Generates lenses/reference/skinned-body/assets/body.glb: a two-part
/// skinned mesh (torso quad on a "Hips" joint, hand quad on a "LeftHand"
/// joint) so moving the wrist landmark deforms the hand.
fn buildSkinnedBody(gpa: std.mem.Allocator) ![]u8 {
    // Torso quad (joint 0, around the hips) then hand quad (joint 1).
    const positions = [8][3]f32{
        .{ -0.15, -0.5, 0.0 },
        .{ 0.15, -0.5, 0.0 },
        .{ 0.15, -0.2, 0.0 },
        .{ -0.15, -0.2, 0.0 },
        .{ 0.30, 0.10, 0.0 },
        .{ 0.50, 0.10, 0.0 },
        .{ 0.50, 0.30, 0.0 },
        .{ 0.30, 0.30, 0.0 },
    };
    const indices = [12]u16{ 0, 1, 2, 0, 2, 3, 4, 5, 6, 4, 6, 7 };
    const joints = [8][4]u16{
        .{ 0, 0, 0, 0 },
        .{ 0, 0, 0, 0 },
        .{ 0, 0, 0, 0 },
        .{ 0, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
    };
    const weights = [8][4]f32{
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
        .{ 1, 0, 0, 0 },
    };
    // Inverse binds map model space into each joint's local frame by
    // subtracting the joint's bind position (hips at y -0.5, hand at
    // 0.4, 0.2). Column-major, translation in the last column.
    const inverse_bind = [2][16]f32{
        .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0.5, 0, 1 },
        .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -0.4, -0.2, 0, 1 },
    };

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&positions)); // 0..96
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&indices)); // 96..120
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&joints)); // 120..184
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&weights)); // 184..312
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&inverse_bind)); // 312..440
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":96}},
        \\{{"buffer":0,"byteOffset":96,"byteLength":24}},
        \\{{"buffer":0,"byteOffset":120,"byteLength":64}},
        \\{{"buffer":0,"byteOffset":184,"byteLength":128}},
        \\{{"buffer":0,"byteOffset":312,"byteLength":128}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":8,"type":"VEC3","min":[-0.15,-0.5,0.0],"max":[0.5,0.3,0.0]}},
        \\{{"bufferView":1,"componentType":5123,"count":12,"type":"SCALAR"}},
        \\{{"bufferView":2,"componentType":5123,"count":8,"type":"VEC4"}},
        \\{{"bufferView":3,"componentType":5126,"count":8,"type":"VEC4"}},
        \\{{"bufferView":4,"componentType":5126,"count":2,"type":"MAT4"}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[0.1,0.7,0.9,1.0]}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0,"JOINTS_0":2,"WEIGHTS_0":3}},"indices":1,"material":0}}]}}],
        \\"nodes":[{{"mesh":0,"skin":0,"name":"body"}},{{"name":"Hips"}},{{"name":"LeftHand"}}],
        \\"skins":[{{"joints":[1,2],"inverseBindMatrices":4}}],
        \\"scenes":[{{"nodes":[0,1,2]}}],"scene":0}}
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
    return glb.items;
}

/// Generates lenses/reference/trigger-anim/assets/clip.glb: a flat-
/// colored quad with one rotation animation clip (three keyframes, 0
/// degrees to 360 around Z, linear interpolation).
fn buildTriggerAnim(gpa: std.mem.Allocator) ![]u8 {
    const positions = [4][3]f32{
        .{ -0.5, -0.5, 0.0 },
        .{ 0.5, -0.5, 0.0 },
        .{ 0.5, 0.5, 0.0 },
        .{ -0.5, 0.5, 0.0 },
    };
    const indices = [6]u16{ 0, 1, 2, 0, 2, 3 };
    const times = [3]f32{ 0.0, 1.0, 2.0 };
    // Rotation about Z as quaternions: 0, 180, then 360 as the negated
    // identity rather than back to (0,0,0,1), so a slerp keeps turning the
    // way the first leg started instead of snapping backward.
    const rotations = [3][4]f32{
        .{ 0.0, 0.0, 0.0, 1.0 },
        .{ 0.0, 0.0, 1.0, 0.0 },
        .{ 0.0, 0.0, 0.0, -1.0 },
    };

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&positions)); // 0..48
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&indices)); // 48..60
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0); // pad to 60->60 (already aligned)
    const times_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&times)); // +12
    const rotations_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&rotations)); // +48
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":48}},
        \\{{"buffer":0,"byteOffset":48,"byteLength":12}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":12}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":48}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[-0.5,-0.5,0.0],"max":[0.5,0.5,0.0]}},
        \\{{"bufferView":1,"componentType":5123,"count":6,"type":"SCALAR"}},
        \\{{"bufferView":2,"componentType":5126,"count":3,"type":"SCALAR"}},
        \\{{"bufferView":3,"componentType":5126,"count":3,"type":"VEC4"}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[1.0,0.35,0.1,1.0]}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1,"material":0}}]}}],
        \\"nodes":[{{"mesh":0,"name":"clip"}}],
        \\"animations":[{{"samplers":[{{"input":2,"output":3,"interpolation":"LINEAR"}}],
        \\"channels":[{{"sampler":0,"target":{{"node":0,"path":"rotation"}}}}]}}],
        \\"scenes":[{{"nodes":[0]}}],"scene":0}}
    , .{ bin.items.len, times_offset, rotations_offset });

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
    return glb.items;
}

/// Generates lenses/reference/shadow-ground/assets/ground.glb: a flat lit
/// quad with upward normals below the model origin, the receiver a cast
/// shadow lands on.
fn buildShadow(gpa: std.mem.Allocator) ![]u8 {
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
    return glb.items;
}

/// A TrueType font of geometric capitals and digits built from straight
/// strokes, so a text.2d lens loads a font with no licence to carry.
fn buildFont(gpa: std.mem.Allocator) ![]u8 {
    const t: i16 = 140;
    // Vertical and horizontal stems on a 0..700 box: left, right, middle;
    // bottom, middle, top.
    const L = bar(0, 0, t, 1000);
    const R = bar(700 - t, 0, 700, 1000);
    const M = bar(350 - t / 2, 0, 350 + t / 2, 1000);
    const B = bar(0, 0, 700, t);
    const C = bar(0, 500 - t / 2, 700, 500 + t / 2);
    const T = bar(0, 1000 - t, 700, 1000);
    const Lu = bar(0, 500, t, 1000);
    const Ru = bar(700 - t, 500, 700, 1000);
    const Ld = bar(0, 0, t, 500);
    const Rd = bar(700 - t, 0, 700, 500);
    const glyphs = [_]ttf.Builder.Glyph{
        .{ .codepoint = ' ', .advance = 500, .contours = &.{} },
        .{ .codepoint = 'A', .advance = 800, .contours = &.{ &L, &R, &T, &C } },
        .{ .codepoint = 'B', .advance = 800, .contours = &.{ &L, &R, &T, &C, &B } },
        .{ .codepoint = 'C', .advance = 800, .contours = &.{ &L, &T, &B } },
        .{ .codepoint = 'D', .advance = 800, .contours = &.{ &L, &Ru, &Rd, &T, &B } },
        .{ .codepoint = 'E', .advance = 800, .contours = &.{ &L, &T, &C, &B } },
        .{ .codepoint = 'F', .advance = 800, .contours = &.{ &L, &T, &C } },
        .{ .codepoint = 'G', .advance = 800, .contours = &.{ &L, &T, &B, &Rd, &bar(350, 500 - t / 2, 700, 500 + t / 2) } },
        .{ .codepoint = 'H', .advance = 800, .contours = &.{ &L, &R, &C } },
        .{ .codepoint = 'I', .advance = 800, .contours = &.{ &M, &T, &B } },
        .{ .codepoint = 'J', .advance = 800, .contours = &.{ &R, &B, &Ld } },
        .{ .codepoint = 'K', .advance = 800, .contours = &.{ &L, &C, &Ru, &Rd } },
        .{ .codepoint = 'L', .advance = 800, .contours = &.{ &L, &B } },
        .{ .codepoint = 'M', .advance = 800, .contours = &.{ &L, &R, &T, &bar(350 - t / 2, 400, 350 + t / 2, 1000) } },
        .{ .codepoint = 'N', .advance = 800, .contours = &.{ &L, &R, &T } },
        .{ .codepoint = 'O', .advance = 800, .contours = &.{ &L, &R, &T, &B } },
        .{ .codepoint = 'P', .advance = 800, .contours = &.{ &L, &T, &C, &Ru } },
        .{ .codepoint = 'Q', .advance = 800, .contours = &.{ &L, &R, &T, &B, &bar(350, 0, 700, t * 2) } },
        .{ .codepoint = 'R', .advance = 800, .contours = &.{ &L, &T, &C, &Ru, &Rd } },
        .{ .codepoint = 'S', .advance = 800, .contours = &.{ &T, &C, &B, &Lu, &Rd } },
        .{ .codepoint = 'T', .advance = 800, .contours = &.{ &M, &T } },
        .{ .codepoint = 'U', .advance = 800, .contours = &.{ &L, &R, &B } },
        .{ .codepoint = 'V', .advance = 800, .contours = &.{ &Lu, &Ru, &bar(0, 0, 700, t), &bar(0, 0, t, 500), &bar(700 - t, 0, 700, 500) } },
        .{ .codepoint = 'W', .advance = 800, .contours = &.{ &L, &R, &B, &bar(350 - t / 2, 0, 350 + t / 2, 600) } },
        .{ .codepoint = 'X', .advance = 800, .contours = &.{ &Lu, &Rd, &C, &bar(700 - t, 500, 700, 1000), &bar(0, 0, t, 500) } },
        .{ .codepoint = 'Y', .advance = 800, .contours = &.{ &Lu, &Ru, &C, &bar(350 - t / 2, 0, 350 + t / 2, 500) } },
        .{ .codepoint = 'Z', .advance = 800, .contours = &.{ &T, &B, &C, &Ru, &Ld } },
        .{ .codepoint = '0', .advance = 800, .contours = &.{ &L, &R, &T, &B } },
        .{ .codepoint = '1', .advance = 800, .contours = &.{ &M, &B } },
        .{ .codepoint = '2', .advance = 800, .contours = &.{ &T, &Ru, &C, &Ld, &B } },
        .{ .codepoint = '3', .advance = 800, .contours = &.{ &T, &R, &C, &B } },
        .{ .codepoint = '4', .advance = 800, .contours = &.{ &Lu, &C, &R } },
        .{ .codepoint = '5', .advance = 800, .contours = &.{ &T, &Lu, &C, &Rd, &B } },
        .{ .codepoint = '6', .advance = 800, .contours = &.{ &T, &L, &C, &Rd, &B } },
        .{ .codepoint = '7', .advance = 800, .contours = &.{ &T, &R } },
        .{ .codepoint = '8', .advance = 800, .contours = &.{ &L, &R, &T, &C, &B } },
        .{ .codepoint = '9', .advance = 800, .contours = &.{ &T, &Lu, &C, &R, &B } },
        .{ .codepoint = '.', .advance = 400, .contours = &.{&bar(100, 0, 100 + t, t)} },
        .{ .codepoint = '!', .advance = 400, .contours = &.{ &bar(100, 0, 100 + t, t), &bar(100, 300, 100 + t, 1000) } },
    };
    return ttf.Builder.build(gpa, 1000, &glyphs);
}

const BitWriter = struct {
    out: *std.ArrayList(u8),
    gpa: std.mem.Allocator,
    acc: u32 = 0,
    nbits: u5 = 0,

    fn put(self: *BitWriter, code: u16, wid: u5) !void {
        self.acc |= @as(u32, code) << self.nbits;
        self.nbits += wid;
        while (self.nbits >= 8) {
            try self.out.append(self.gpa, @intCast(self.acc & 0xFF));
            self.acc >>= 8;
            self.nbits -= 8;
        }
    }

    fn flush(self: *BitWriter) !void {
        if (self.nbits > 0) {
            try self.out.append(self.gpa, @intCast(self.acc & 0xFF));
            self.acc = 0;
            self.nbits = 0;
        }
    }
};
fn encodeLzw(gpa: std.mem.Allocator, indices: []const u8, min_code_size: u5) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var bw = BitWriter{ .out = &out, .gpa = gpa };

    const clear_code: u16 = @intCast(@as(u32, 1) << min_code_size);
    const end_code: u16 = clear_code + 1;
    var code_size: u5 = min_code_size + 1;
    var next_code: u16 = end_code + 1;
    var first_after_clear = true;

    try bw.put(clear_code, code_size);
    for (indices) |idx| {
        try bw.put(idx, code_size);
        if (first_after_clear) {
            first_after_clear = false;
        } else {
            next_code += 1;
            if (@as(u32, next_code) == (@as(u32, 1) << code_size) and code_size < 12) code_size += 1;
        }
        if (next_code >= 4094) {
            try bw.put(clear_code, code_size);
            code_size = min_code_size + 1;
            next_code = end_code + 1;
            first_after_clear = true;
        }
    }
    try bw.put(end_code, code_size);
    try bw.flush();
    return out.toOwnedSlice(gpa);
}

/// Three visemes on one quad for a talking avatar: jawOpen drops the lower
/// edge, mouthFunnel draws the sides in, mouthStretchLeft pushes them out, so
/// a render proof can see which sound the audio drove.
fn buildVisemes(gpa: std.mem.Allocator) ![]u8 {
    const positions = [4][3]f32{
        .{ -0.5, -0.5, 0.0 },
        .{ 0.5, -0.5, 0.0 },
        .{ 0.5, 0.5, 0.0 },
        .{ -0.5, 0.5, 0.0 },
    };
    const indices = [6]u16{ 0, 1, 2, 0, 2, 3 };
    const jaw = [4][3]f32{
        .{ 0.0, -0.6, 0.0 },
        .{ 0.0, -0.6, 0.0 },
        .{ 0.0, 0.0, 0.0 },
        .{ 0.0, 0.0, 0.0 },
    };
    const funnel = [4][3]f32{
        .{ 0.35, 0.0, 0.0 },
        .{ -0.35, 0.0, 0.0 },
        .{ -0.35, 0.0, 0.0 },
        .{ 0.35, 0.0, 0.0 },
    };
    const smile = [4][3]f32{
        .{ -0.6, 0.0, 0.0 },
        .{ 0.6, 0.0, 0.0 },
        .{ 0.6, 0.0, 0.0 },
        .{ -0.6, 0.0, 0.0 },
    };

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&positions));
    const indices_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&indices));
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);
    const jaw_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&jaw));
    const funnel_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&funnel));
    const smile_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(&smile));

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":48}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":12}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":48}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":48}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":48}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":4,"type":"VEC3","min":[-0.5,-0.5,0.0],"max":[0.5,0.5,0.0]}},
        \\{{"bufferView":1,"componentType":5123,"count":6,"type":"SCALAR"}},
        \\{{"bufferView":2,"componentType":5126,"count":4,"type":"VEC3","min":[-0.6,-0.6,0.0],"max":[0.6,0.6,0.0]}},
        \\{{"bufferView":3,"componentType":5126,"count":4,"type":"VEC3","min":[-0.6,-0.6,0.0],"max":[0.6,0.6,0.0]}},
        \\{{"bufferView":4,"componentType":5126,"count":4,"type":"VEC3","min":[-0.6,-0.6,0.0],"max":[0.6,0.6,0.0]}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[0.95,0.55,0.35,1.0]}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1,"material":0,"targets":[{{"POSITION":2}},{{"POSITION":3}},{{"POSITION":4}}]}}],"extras":{{"targetNames":["jawOpen","mouthFunnel","mouthStretchLeft"]}}}}],
        \\"nodes":[{{"mesh":0,"name":"face"}}],
        \\"scenes":[{{"nodes":[0]}}],"scene":0}}
    , .{ bin.items.len, indices_offset, jaw_offset, funnel_offset, smile_offset });

    var json_padded: std.ArrayList(u8) = .empty;
    try json_padded.appendSlice(gpa, json);
    while (json_padded.items.len % 4 != 0) try json_padded.append(gpa, ' ');

    var glb: std.ArrayList(u8) = .empty;
    const total: u32 = @intCast(12 + 8 + json_padded.items.len + 8 + bin.items.len);
    var scratch: [4]u8 = undefined;
    for ([_]u32{ 0x46546C67, 2, total, @intCast(json_padded.items.len), 0x4E4F534A }) |held| {
        std.mem.writeInt(u32, &scratch, held, .little);
        try glb.appendSlice(gpa, &scratch);
    }
    try glb.appendSlice(gpa, json_padded.items);
    for ([_]u32{ @intCast(bin.items.len), 0x004E4942 }) |held| {
        std.mem.writeInt(u32, &scratch, held, .little);
        try glb.appendSlice(gpa, &scratch);
    }
    try glb.appendSlice(gpa, bin.items);
    return glb.items;
}
