//! Draws what the neural clothing transfer is taught on: a torso wearing one
//! garment, the garment it should wear instead, and the same torso wearing it.
//! The engine draws every side, so each pixel's answer is exact rather than
//! annotated and a lesson is never a guess about what a photograph meant.

const std = @import("std");
const png = @import("png");
const model = @import("wardrobe_transfer");

const side = model.side;
const cells = side * side;

/// One garment as this corpus states it: the colour it is, how far down the
/// torso it reaches, how wide it hangs at the hem against the shoulder, and
/// how its weave catches the light.
const Garment = struct {
    rgb: [3]f32,
    reach: f32,
    flare: f32,
    weave: f32,
    /// What the cloth is printed with, which the transfer has to carry across
    /// rather than average away into one colour.
    pattern: Pattern,
    /// The second colour a pattern is printed in, and how wide its repeat is
    /// as a fraction of the patch.
    ink: [3]f32,
    repeat: f32,
};

const Pattern = enum { plain, stripes, checks, spots };

fn randomGarment(rand: std.Random) Garment {
    return .{
        .rgb = .{ rand.float(f32) * 0.85 + 0.05, rand.float(f32) * 0.85 + 0.05, rand.float(f32) * 0.85 + 0.05 },
        .reach = 0.55 + rand.float(f32) * 0.35,
        .flare = 0.85 + rand.float(f32) * 0.5,
        .weave = rand.float(f32) * 0.35,
        .pattern = rand.enumValue(Pattern),
        .ink = .{ rand.float(f32) * 0.85 + 0.05, rand.float(f32) * 0.85 + 0.05, rand.float(f32) * 0.85 + 0.05 },
        .repeat = 0.06 + rand.float(f32) * 0.14,
    };
}

/// The colour the cloth is at one point, which is its own colour where it is
/// plain and the ink where the print covers it. A transfer that averaged a
/// stripe away would answer the first and never the second.
fn clothAt(garment: Garment, x: f32, y: f32) [3]f32 {
    const weave = garment.weave * @sin(y * @as(f32, @floatFromInt(side)) * 0.7);
    const inked = switch (garment.pattern) {
        .plain => false,
        .stripes => @mod(y, garment.repeat * 2) < garment.repeat,
        .checks => (@mod(x, garment.repeat * 2) < garment.repeat) != (@mod(y, garment.repeat * 2) < garment.repeat),
        .spots => blk: {
            const cx = @mod(x, garment.repeat * 2) - garment.repeat;
            const cy = @mod(y, garment.repeat * 2) - garment.repeat;
            break :blk cx * cx + cy * cy < garment.repeat * garment.repeat * 0.3;
        },
    };
    const base = if (inked) garment.ink else garment.rgb;
    return .{
        std.math.clamp(base[0] + weave, 0, 1),
        std.math.clamp(base[1] + weave, 0, 1),
        std.math.clamp(base[2] + weave, 0, 1),
    };
}

/// Where the torso sits in the patch, as the fractions a tracked body gives:
/// the shoulder line, the hip line and how wide across the shoulders.
const Figure = struct {
    shoulder: f32,
    hip: f32,
    across: f32,
    skin: [3]f32,
};

fn randomFigure(rand: std.Random) Figure {
    const tone = rand.float(f32);
    return .{
        .shoulder = 0.12 + rand.float(f32) * 0.1,
        .hip = 0.72 + rand.float(f32) * 0.14,
        .across = 0.34 + rand.float(f32) * 0.22,
        .skin = .{ 0.32 + tone * 0.55, 0.24 + tone * 0.5, 0.2 + tone * 0.45 },
    };
}

/// How far across the body is at one height, as a fraction of the patch. A
/// torso is wider at the shoulder than at the waist and widens again at the
/// hip, which is what makes a garment hang rather than sit flat.
fn acrossAt(figure: Figure, y: f32) f32 {
    if (y < figure.shoulder or y > figure.hip) return 0;
    const down = (y - figure.shoulder) / @max(figure.hip - figure.shoulder, 0.001);
    const taper = 1.0 - 0.18 * @sin(down * std.math.pi);
    return figure.across * taper;
}

/// Draws the figure, with a garment over it where one is given, into straight
/// RGBA. The mask says which pixels the garment covers.
fn drawFigure(figure: Figure, wearing: ?Garment, rgba: []u8, mask: ?[]f32, rand: std.Random) void {
    const room = [3]f32{ 0.1 + rand.float(f32) * 0.2, 0.12 + rand.float(f32) * 0.2, 0.14 + rand.float(f32) * 0.2 };
    for (0..side) |row| {
        const y = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(side));
        const half = acrossAt(figure, y) * 0.5;
        for (0..side) |column| {
            const x = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(side));
            const at = (row * side + column) * 4;
            const on_body = half > 0 and @abs(x - 0.5) <= half;
            var colour = room;
            var covered: f32 = 0;
            if (on_body) {
                colour = figure.skin;
                if (wearing) |garment| {
                    const down = (y - figure.shoulder) / @max(figure.hip - figure.shoulder, 0.001);
                    const hem = garment.reach;
                    if (down <= hem) {
                        // The garment hangs wider than the body at its hem, so
                        // its edge is where the cloth is rather than where the
                        // body is.
                        const spread = half * (1.0 + (garment.flare - 1.0) * down);
                        if (@abs(x - 0.5) <= spread) {
                            colour = clothAt(garment, x, y);
                            covered = 1;
                        }
                    }
                }
            }
            for (0..3) |channel| rgba[at + channel] = @intFromFloat(std.math.clamp(colour[channel] * 255.0, 0, 255));
            rgba[at + 3] = 255;
            if (mask) |into| into[row * side + column] = covered;
        }
    }
}

/// The garment on its own, as a reference picture: no wearer, just the cloth
/// against a plain ground, which is the shape a product photograph takes.
fn drawReference(garment: Garment, rgba: []u8, mask: []u8) void {
    for (0..side) |row| {
        const y = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(side));
        for (0..side) |column| {
            const x = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(side));
            const at = (row * side + column) * 4;
            const inside = y > 0.15 and y < 0.15 + garment.reach * 0.7 and @abs(x - 0.5) < 0.22 * garment.flare;
            const cloth = clothAt(garment, x, y);
            for (0..3) |channel| {
                const held = if (inside) cloth[channel] else 0.94;
                rgba[at + channel] = @intFromFloat(std.math.clamp(held * 255.0, 0, 255));
            }
            rgba[at + 3] = 255;
            mask[at] = if (inside) 255 else 0;
            mask[at + 1] = 0;
            mask[at + 2] = 0;
            mask[at + 3] = 255;
        }
    }
}

/// A lesson on a photograph: a real person from the matte corpus, their own
/// mask between the shoulder and hip lines as the garment region, and the
/// answer that region painted with the garment under the photograph's own
/// light. Real pixels outside the cloth, a known answer inside it.
fn drawPhotographLesson(gpa: std.mem.Allocator, io: std.Io, root: []const u8, stem: []const u8, want: Garment, wearing: []u8, target: []u8, worn: []f32) !bool {
    const img_bytes = std.Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(gpa, "{s}/{s}.img.png", .{ root, stem }), gpa, .limited(1 << 20)) catch return false;
    defer gpa.free(img_bytes);
    const msk_bytes = std.Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(gpa, "{s}/{s}.msk.png", .{ root, stem }), gpa, .limited(1 << 20)) catch return false;
    defer gpa.free(msk_bytes);
    const told = std.Io.Dir.cwd().readFileAlloc(io, try std.fmt.allocPrint(gpa, "{s}/{s}.json", .{ root, stem }), gpa, .limited(4 << 10)) catch return false;
    defer gpa.free(told);
    const img = png.decodeRgba(gpa, img_bytes) catch return false;
    defer img.deinit(gpa);
    const msk = png.decodeRgba(gpa, msk_bytes) catch return false;
    defer msk.deinit(gpa);
    if (img.width != side or img.height != side or msk.width != side or msk.height != side) return false;
    const shoulder = lineY(told, "\"head\"") orelse return false;
    const hip = lineY(told, "\"hip\"") orelse return false;
    if (hip <= shoulder + 0.05) return false;
    // One person, filling enough of the patch to be dressed: a crowd's edge
    // or a sliver of torso teaches the wrong lesson.
    if (std.mem.indexOf(u8, told, "\"people\": 1") == null) return false;
    @memcpy(wearing, img.pixels[0 .. cells * 4]);
    for (0..side) |row| {
        const y = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(side));
        for (0..side) |column| {
            const x = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(side));
            const at = (row * side + column) * 4;
            const on_person = msk.pixels[at] > 128;
            const down = (y - shoulder) / (hip - shoulder);
            const covered = on_person and down >= 0 and down <= want.reach;
            if (covered) {
                // The garment takes the light the photograph had on the body.
                const luma = (0.299 * @as(f32, @floatFromInt(img.pixels[at])) + 0.587 * @as(f32, @floatFromInt(img.pixels[at + 1])) + 0.114 * @as(f32, @floatFromInt(img.pixels[at + 2]))) / 255.0;
                const shade = 0.55 + 0.9 * luma;
                const cloth = clothAt(want, x, y);
                for (0..3) |channel| target[at + channel] = @intFromFloat(std.math.clamp(cloth[channel] * shade * 255.0, 0, 255));
                target[at + 3] = 255;
            } else {
                @memcpy(target[at..][0..4], img.pixels[at..][0..4]);
            }
            worn[row * side + column] = if (covered) 1 else 0;
        }
    }
    var region: usize = 0;
    for (worn) |w| region += @intFromBool(w > 0.5);
    return region >= cells / 12;
}

/// The y of a named line in a patch's json, written as a pair.
fn lineY(told: []const u8, key: []const u8) ?f32 {
    const at = std.mem.indexOf(u8, told, key) orelse return null;
    const open = std.mem.indexOfScalarPos(u8, told, at, '[') orelse return null;
    const comma = std.mem.indexOfScalarPos(u8, told, open, ',') orelse return null;
    const close = std.mem.indexOfScalarPos(u8, told, comma, ']') orelse return null;
    return std.fmt.parseFloat(f32, std.mem.trim(u8, told[comma + 1 .. close], " ")) catch null;
}

fn writeRgba(gpa: std.mem.Allocator, io: std.Io, path: []const u8, rgba: []const u8) !void {
    var bytes: std.ArrayList(u8) = .empty;
    defer bytes.deinit(gpa);
    try png.encodeRgba(gpa, &bytes, rgba, side, side);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = bytes.items });
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/wardrobe-drawn";
    const wanted: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 2000;
    const seed: u64 = if (args.next()) |n| try std.fmt.parseInt(u64, n, 10) else 0x5EED_C107;
    // A root of real patches, when given: every lesson after the drawn ones
    // dresses a photographed person, as many as the root holds.
    const photographs = args.next();

    try std.Io.Dir.cwd().createDirPath(io, root);
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();

    const wearing = try gpa.alloc(u8, cells * 4);
    const reference = try gpa.alloc(u8, cells * 4);
    const reference_mask = try gpa.alloc(u8, cells * 4);
    const target = try gpa.alloc(u8, cells * 4);
    const worn = try gpa.alloc(f32, cells);

    var written: usize = 0;
    for (0..wanted) |at| {
        const figure = randomFigure(rand);
        const had = randomGarment(rand);
        const want = randomGarment(rand);
        // A lesson where both garments are the same colour teaches nothing
        // about carrying a garment across, so it is drawn again.
        var apart: f32 = 0;
        for (had.rgb, want.rgb) |a, b| apart += @abs(a - b);
        if (apart < 0.3 and had.pattern == want.pattern) continue;

        drawFigure(figure, had, wearing, null, rand);
        drawReference(want, reference, reference_mask);
        drawFigure(figure, want, target, worn, rand);

        const stem = try std.fmt.allocPrint(gpa, "{s}/wear{d:0>6}", .{ root, at });
        try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.had.png", .{stem}), wearing);
        try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.ref.png", .{stem}), reference);
        try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.refmsk.png", .{stem}), reference_mask);
        try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.want.png", .{stem}), target);
        // The worn mask goes out as grey so the trainer reads it the same way
        // it reads every other picture.
        for (0..cells) |i| {
            const held: u8 = @intFromFloat(std.math.clamp(worn[i] * 255.0, 0, 255));
            reference_mask[i * 4] = held;
            reference_mask[i * 4 + 1] = held;
            reference_mask[i * 4 + 2] = held;
            reference_mask[i * 4 + 3] = 255;
        }
        try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.wornmsk.png", .{stem}), reference_mask);
        written += 1;
    }
    var photographed: usize = 0;
    if (photographs) |real_root| {
        var dir = try std.Io.Dir.cwd().openDir(io, real_root, .{ .iterate = true });
        defer dir.close(io);
        var walk = dir.iterate();
        while (try walk.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".json") or std.mem.endsWith(u8, entry.name, ".tracked.json")) continue;
            const stem = entry.name[0 .. entry.name.len - ".json".len];
            const want = randomGarment(rand);
            if (!try drawPhotographLesson(gpa, io, real_root, stem, want, wearing, target, worn)) continue;
            drawReference(want, reference, reference_mask);
            const lesson = try std.fmt.allocPrint(gpa, "{s}/photo{d:0>6}", .{ root, photographed });
            try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.had.png", .{lesson}), wearing);
            try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.ref.png", .{lesson}), reference);
            try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.refmsk.png", .{lesson}), reference_mask);
            try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.want.png", .{lesson}), target);
            for (0..cells) |i| {
                const held: u8 = @intFromFloat(std.math.clamp(worn[i] * 255.0, 0, 255));
                reference_mask[i * 4] = held;
                reference_mask[i * 4 + 1] = held;
                reference_mask[i * 4 + 2] = held;
                reference_mask[i * 4 + 3] = 255;
            }
            try writeRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}.wornmsk.png", .{lesson}), reference_mask);
            photographed += 1;
        }
    }
    std.debug.print("wardrobe_corpus: wrote {d} drawn lesson(s) and {d} on photographs under {s}\n", .{ written, photographed, root });
    return 0;
}
