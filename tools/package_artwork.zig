//! Draws the reference packages' own artwork: a paper sheet, the torn edge it
//! reveals through, and the lights a seasonal package lays over its frame.
//! Each comes from a seed and this generator's version, so the same artwork
//! comes back and a package can say where its pictures came from.

const std = @import("std");
const png = @import("png");

pub const version: u32 = 1;

const side: u32 = 512;

/// A hash over a lattice point, which is where the noise comes from: the same
/// point gives the same value for a given seed, so the sheet is reproducible.
fn lattice(seed: u32, x: i32, y: i32) f32 {
    var held: u32 = @bitCast(x *% 374_761_393 +% y *% 668_265_263 +% @as(i32, @bitCast(seed)) *% 362_437);
    held = (held ^ (held >> 13)) *% 1_274_126_177;
    held ^= held >> 16;
    return @as(f32, @floatFromInt(held % 4096)) / 4095.0;
}

fn smooth(t: f32) f32 {
    return t * t * (3.0 - 2.0 * t);
}

/// Value noise at one point, interpolated between the lattice around it.
fn noise(seed: u32, x: f32, y: f32) f32 {
    const x0: i32 = @intFromFloat(@floor(x));
    const y0: i32 = @intFromFloat(@floor(y));
    const fx = smooth(x - @floor(x));
    const fy = smooth(y - @floor(y));
    const top = std.math.lerp(lattice(seed, x0, y0), lattice(seed, x0 + 1, y0), fx);
    const bottom = std.math.lerp(lattice(seed, x0, y0 + 1), lattice(seed, x0 + 1, y0 + 1), fx);
    return std.math.lerp(top, bottom, fy);
}

/// Noise over several scales, which is what gives paper both its grain and its
/// larger blotches.
fn fibre(seed: u32, x: f32, y: f32) f32 {
    var total: f32 = 0;
    var amplitude: f32 = 0.5;
    var scale: f32 = 4;
    for (0..5) |_| {
        total += noise(seed, x * scale, y * scale) * amplitude;
        amplitude *= 0.5;
        scale *= 2;
    }
    return total;
}

/// The paper sheet: a warm off-white with its own fibre, a little blotching,
/// and the edges a sheet of paper loses light at.
fn drawPaper(pixels: []u8, seed: u32) void {
    for (0..side) |y| {
        const v = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(side));
        for (0..side) |x| {
            const u = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(side));
            // The fibres run along the sheet, so the noise is stretched across
            // it rather than square.
            const grain = fibre(seed, u * 3.0, v * 24.0);
            const blotch = noise(seed +% 7, u * 2.0, v * 2.0);
            const edge = @min(@min(u, 1 - u), @min(v, 1 - v));
            const shade = 0.93 + grain * 0.07 + blotch * 0.03 - (1.0 - smooth(std.math.clamp(edge * 6, 0, 1))) * 0.08;
            const at = (y * side + x) * 4;
            pixels[at + 0] = channel(shade * 1.00);
            pixels[at + 1] = channel(shade * 0.965);
            pixels[at + 2] = channel(shade * 0.895);
            pixels[at + 3] = 255;
        }
    }
}

/// The torn edge: an alpha matte that is paper on one side, nothing on the
/// other, and fibres along the tear itself.
fn drawTear(pixels: []u8, seed: u32) void {
    for (0..side) |y| {
        const v = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(side));
        const wander = (noise(seed +% 19, 0.5, v * 9.0) - 0.5) * 0.09 + (noise(seed +% 23, 0.5, v * 31.0) - 0.5) * 0.03;
        for (0..side) |x| {
            const u = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(side));
            const tear = 0.5 + wander;
            const fibres = (noise(seed +% 29, u * 60.0, v * 60.0) - 0.5) * 0.012;
            const alpha = std.math.clamp((tear + fibres - u) * 40.0, 0, 1);
            const at = (y * side + x) * 4;
            pixels[at + 0] = 250;
            pixels[at + 1] = 243;
            pixels[at + 2] = 228;
            pixels[at + 3] = channel(alpha);
        }
    }
}

/// The lights a seasonal package lays over its frame: warm discs, each soft at
/// its own edge, on nothing at all.
fn drawLights(pixels: []u8, seed: u32) void {
    @memset(pixels, 0);
    const lights: usize = 48;
    for (0..lights) |index| {
        const at: f32 = @floatFromInt(index);
        const cx = lattice(seed +% 101, @intFromFloat(at), 3) * 1.1 - 0.05;
        const cy = lattice(seed +% 211, @intFromFloat(at), 7) * 1.1 - 0.05;
        const radius = 0.015 + lattice(seed +% 307, @intFromFloat(at), 11) * 0.045;
        const warmth = lattice(seed +% 401, @intFromFloat(at), 13);
        for (0..side) |y| {
            const v = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(side));
            for (0..side) |x| {
                const u = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(side));
                const distance = @sqrt((u - cx) * (u - cx) + (v - cy) * (v - cy));
                if (distance > radius) continue;
                const fall = smooth(std.math.clamp(1.0 - distance / radius, 0, 1));
                const to = (y * side + x) * 4;
                pixels[to + 0] = channel(@max(@as(f32, @floatFromInt(pixels[to + 0])) / 255.0, 1.0 * fall));
                pixels[to + 1] = channel(@max(@as(f32, @floatFromInt(pixels[to + 1])) / 255.0, (0.78 + warmth * 0.2) * fall));
                pixels[to + 2] = channel(@max(@as(f32, @floatFromInt(pixels[to + 2])) / 255.0, (0.45 + warmth * 0.3) * fall));
                pixels[to + 3] = channel(@max(@as(f32, @floatFromInt(pixels[to + 3])) / 255.0, fall * 0.9));
            }
        }
    }
}

fn channel(value: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(value, 0, 1) * 255.0));
}

fn write(gpa: std.mem.Allocator, io: std.Io, path: []const u8, pixels: []const u8) !u64 {
    var encoded: std.ArrayList(u8) = .empty;
    defer encoded.deinit(gpa);
    try png.encodeRgba(gpa, &encoded, pixels, side, side);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = encoded.items });
    return std.hash.Fnv1a_64.hash(encoded.items);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const directory = args.next() orelse {
        std.debug.print("usage: package_artwork <assets-dir> [seed]\n", .{});
        return 2;
    };
    const seed: u32 = if (args.next()) |text| std.fmt.parseInt(u32, text, 10) catch 1 else 1;

    const pixels = try gpa.alloc(u8, @as(usize, side) * side * 4);
    try std.Io.Dir.cwd().createDirPath(init.io, directory);

    // Which pictures this package carries, by the package's own name.
    const seasonal = std.mem.indexOf(u8, directory, "holiday") != null;
    var first_digest: u64 = 0;
    var second_digest: u64 = 0;
    var first_path: []const u8 = "";
    var second_path: []const u8 = "";
    if (seasonal) {
        drawLights(pixels, seed);
        first_path = try std.fmt.allocPrint(gpa, "{s}/lights.png", .{directory});
        first_digest = try write(gpa, init.io, first_path, pixels);
        second_path = first_path;
        second_digest = first_digest;
    } else {
        drawPaper(pixels, seed);
        first_path = try std.fmt.allocPrint(gpa, "{s}/sheet.png", .{directory});
        first_digest = try write(gpa, init.io, first_path, pixels);

        drawTear(pixels, seed);
        second_path = try std.fmt.allocPrint(gpa, "{s}/tear.png", .{directory});
        second_digest = try write(gpa, init.io, second_path, pixels);
    }

    // Where the pictures came from, beside them: a reader can regenerate them
    // and compare rather than taking the artwork on trust.
    const note = try std.fmt.allocPrint(gpa,
        \\{{
        \\  "generator": "package_artwork",
        \\  "version": {d},
        \\  "seed": {d},
        \\  "side": {d},
        \\  "files": {{ "{s}": "{x}", "{s}": "{x}" }}
        \\}}
        \\
    , .{ version, seed, side, std.fs.path.basename(first_path), first_digest, std.fs.path.basename(second_path), second_digest });
    // Beside the package rather than in it: a bundle carries its manifest, its
    // shaders, its assets, its sounds, its components and its templates.
    const package = std.fs.path.basename(std.fs.path.dirname(directory) orelse directory);
    const note_path = try std.fmt.allocPrint(gpa, "{s}/../../{s}.artwork.json", .{ directory, package });
    try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = note_path, .data = note });

    std.debug.print("package_artwork: wrote {s} and {s} from seed {d}\n", .{ first_path, second_path, seed });
    return 0;
}
