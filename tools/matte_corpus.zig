//! Draws the engine's own training scenes for the instance matte: people
//! standing together, reaching across one another, at every tone and build,
//! with the coverage of each pixel known exactly because it was drawn rather
//! than annotated. Binary masks cannot teach partial coverage; these can.

const std = @import("std");
const png = @import("png");
const model = @import("matte_model");

const side = model.side;
/// Drawn larger and taken down, so an edge carries real partial coverage
/// rather than a staircase.

/// How a scene is drawn. A model taught on one kind of figure in one kind of
/// room learns that figure rather than what a person is, so a scene picks its
/// own build and its own room.
const Look = struct {
    boxy: bool = false,
    flat_room: bool = false,
    legs: bool = true,
    arm_thick: f32 = 0.16,
};

const Person = struct {
    /// Where they stand and how big, in the window's own coordinates.
    centre_x: f32,
    head_y: f32,
    hip_y: f32,
    across: f32,
    tone: f32,
    /// An arm reaching across, as a fraction of the window: zero for none.
    reach: f32 = 0,
    reach_y: f32 = 0,
};

/// How much of this pixel the person covers, nought to one.
fn coverage(who: Person, x: f32, y: f32, look: Look) f32 {
    var held: f32 = 0;
    const shoulder = who.head_y + (who.hip_y - who.head_y) * 0.18;
    const feet = who.hip_y + (who.hip_y - who.head_y) * 0.7;
    if (look.boxy) {
        // A build drawn as the blocks a cut-out matte is made of.
        const bottom = if (look.legs) feet else who.hip_y;
        if (x >= who.centre_x - who.across * 0.5 and x < who.centre_x + who.across * 0.5 and y >= who.head_y and y < bottom) held = 1;
    } else {
        // The body: a capsule from the shoulders to the hips.
        held = @max(held, capsule(x, y, who.centre_x, shoulder, who.centre_x, who.hip_y, who.across * 0.5));
        // The head.
        const head_r = who.across * 0.34;
        held = @max(held, circle(x, y, who.centre_x, who.head_y + head_r * 0.6, head_r));
        // The legs.
        if (look.legs) {
            const leg = who.across * 0.18;
            held = @max(held, capsule(x, y, who.centre_x - who.across * 0.2, who.hip_y, who.centre_x - who.across * 0.22, feet, leg));
            held = @max(held, capsule(x, y, who.centre_x + who.across * 0.2, who.hip_y, who.centre_x + who.across * 0.22, feet, leg));
        }
    }
    // And the arm reaching across, which is the thing a line between two
    // people cannot read.
    if (who.reach != 0) {
        const from_x = who.centre_x + who.across * 0.5 * std.math.sign(who.reach);
        held = @max(held, capsule(x, y, from_x, who.reach_y, who.centre_x + who.reach, who.reach_y + who.across * 0.08, who.across * look.arm_thick));
    }
    return held;
}

fn circle(x: f32, y: f32, cx: f32, cy: f32, r: f32) f32 {
    const dx = x - cx;
    const dy = y - cy;
    return if (dx * dx + dy * dy <= r * r) 1 else 0;
}

fn capsule(x: f32, y: f32, ax: f32, ay: f32, bx: f32, by: f32, r: f32) f32 {
    const dx = bx - ax;
    const dy = by - ay;
    const span = @max(dx * dx + dy * dy, 1e-6);
    const travel = std.math.clamp(((x - ax) * dx + (y - ay) * dy) / span, 0, 1);
    const px = x - (ax + dx * travel);
    const py = y - (ay + dy * travel);
    return if (px * px + py * py <= r * r) 1 else 0;
}

/// One scene: who is standing in it and the room they stand in. A patch is
/// drawn per person, over the window the engine reads for that person, so
/// what the model learns on is framed the way it is asked.
const Scene = struct {
    people: [3]Person,
    count: usize,
    sky: f32,
    floor: f32,
    look: Look,
};

/// What one person's window holds: the picture inside it, the coverage that
/// is theirs, the coverage that is everybody else's, and the body line the
/// engine hands in beside the picture.
const Patch = struct {
    picture: [side * side]f32 = @splat(0),
    mine: [side * side]f32 = @splat(0),
    theirs: [side * side]f32 = @splat(0),
    shoulder: [2]f32 = .{ 0.5, 0.3 },
    hip: [2]f32 = .{ 0.5, 0.7 },
    covered: f32 = 0,
};

fn draw(rand: std.Random, scene: *Scene) void {
    const count: usize = if (rand.float(f32) < 0.35) 3 else 2;
    scene.count = count;
    // A room to stand in: a gradient with its own grain, so the picture is
    // not a flat colour the model can read nothing from.
    scene.look = .{
        .boxy = rand.float(f32) < 0.3,
        .flat_room = rand.float(f32) < 0.35,
        .legs = rand.float(f32) > 0.2,
        .arm_thick = 0.1 + rand.float(f32) * 0.2,
    };
    scene.sky = 0.55 + rand.float(f32) * 0.4;
    scene.floor = if (scene.look.flat_room) scene.sky else 0.2 + rand.float(f32) * 0.5;
    for (0..count) |i| {
        const slot = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(count));
        scene.people[i] = .{
            .centre_x = 0.16 + slot * 0.66 + rand.float(f32) * 0.1,
            .head_y = 0.1 + rand.float(f32) * 0.12,
            .hip_y = 0.52 + rand.float(f32) * 0.12,
            .across = 0.16 + rand.float(f32) * 0.12,
            .tone = 0.15 + rand.float(f32) * 0.7,
        };
    }
    // One of them reaches across somebody often enough that the model meets
    // the case in most scenes.
    if (count > 1 and rand.float(f32) < 0.75) {
        // Anybody reaches, either way, and whoever does is moved to the front
        // of the paint order so the arm is theirs in the picture as well as
        // in the truth. A corpus where the same side always reaches teaches
        // the side rather than the reach.
        const chosen = rand.uintLessThan(usize, count);
        std.mem.swap(Person, &scene.people[chosen], &scene.people[count - 1]);
        const who = count - 1;
        const toward = rand.uintLessThan(usize, who);
        scene.people[who].reach = (scene.people[toward].centre_x - scene.people[who].centre_x) * (0.7 + rand.float(f32) * 0.5);
        scene.people[who].reach_y = scene.people[who].head_y + (scene.people[who].hip_y - scene.people[who].head_y) * (0.3 + rand.float(f32) * 0.4);
    }
}

/// The window the engine reads for one person: their own box with room
/// around it, held inside the frame. The tracker sometimes carries a reached
/// arm and sometimes does not, so the box is drawn both ways, and how much
/// room it leaves depends on how much of the frame the person fills.
fn window(who: Person, with_reach: bool, look: Look, widen: f32) [3]f32 {
    var left = who.centre_x - who.across * 0.5;
    var right = who.centre_x + who.across * 0.5;
    const top = who.head_y;
    const bottom = if (look.legs) who.hip_y + (who.hip_y - who.head_y) * 0.7 else who.hip_y;
    if (with_reach and who.reach != 0) {
        left = @min(left, who.centre_x + who.reach);
        right = @max(right, who.centre_x + who.reach);
    }
    const wide = @min(1.0, @max(right - left, bottom - top) * widen);
    const from_x = std.math.clamp((left + right) * 0.5 - wide * 0.5, 0, 1 - wide);
    const from_y = std.math.clamp((top + bottom) * 0.5 - wide * 0.5, 0, 1 - wide);
    return .{ from_x, from_y, wide };
}

/// Draws one person's window: the picture, their own coverage and everybody
/// else's, each pixel read over its own square so an edge carries the
/// coverage it really has rather than a staircase.
fn drawPatch(scene: *const Scene, who: usize, with_reach: bool, widen: f32, patch: *Patch) void {
    const held = scene.people[who];
    const frame = window(held, with_reach, scene.look, widen);
    const taps: usize = 4;
    var mine_all: f32 = 0;
    for (0..side) |row| {
        for (0..side) |column| {
            var lit: f32 = 0;
            var mine: f32 = 0;
            var theirs: f32 = 0;
            for (0..taps) |sy| {
                for (0..taps) |sx| {
                    const in_x = (@as(f32, @floatFromInt(column)) + (@as(f32, @floatFromInt(sx)) + 0.5) / @as(f32, @floatFromInt(taps))) / @as(f32, @floatFromInt(side));
                    const in_y = (@as(f32, @floatFromInt(row)) + (@as(f32, @floatFromInt(sy)) + 0.5) / @as(f32, @floatFromInt(taps))) / @as(f32, @floatFromInt(side));
                    const x = frame[0] + in_x * frame[2];
                    const y = frame[1] + in_y * frame[2];
                    var tone = scene.sky + (scene.floor - scene.sky) * y;
                    // Whoever is drawn last is in front, which is what gives
                    // one person's arm over another its own ownership.
                    var at: usize = 0;
                    while (at < scene.count) : (at += 1) {
                        const drawn = scene.count - 1 - at;
                        if (coverage(scene.people[drawn], x, y, scene.look) > 0.5) {
                            tone = scene.people[drawn].tone;
                            if (drawn == who) mine += 1 else theirs += 1;
                            break;
                        }
                    }
                    lit += tone;
                }
            }
            const all = @as(f32, @floatFromInt(taps * taps));
            patch.picture[row * side + column] = lit / all;
            patch.mine[row * side + column] = mine / all;
            patch.theirs[row * side + column] = theirs / all;
            mine_all += mine / all;
        }
    }
    // The line the engine hands in: the shoulders and the hips, in the
    // window's own coordinates, which is where the engine puts them.
    const shoulder_y = held.head_y + (held.hip_y - held.head_y) * 0.18;
    patch.shoulder = .{ (held.centre_x - frame[0]) / frame[2], (shoulder_y - frame[1]) / frame[2] };
    patch.hip = .{ (held.centre_x - frame[0]) / frame[2], (held.hip_y - frame[1]) / frame[2] };
    patch.covered = mine_all / @as(f32, side * side);
}

fn writeGrey(gpa: std.mem.Allocator, io: std.Io, path: []const u8, values: []const f32) !void {
    const rgba = try gpa.alloc(u8, side * side * 4);
    defer gpa.free(rgba);
    for (values, 0..) |v, i| {
        const held: u8 = @intFromFloat(std.math.clamp(v, 0, 1) * 255.0);
        rgba[i * 4 + 0] = held;
        rgba[i * 4 + 1] = held;
        rgba[i * 4 + 2] = held;
        rgba[i * 4 + 3] = 255;
    }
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
    const root = args.next() orelse "/private/tmp/matte-drawn";
    const scenes: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 2000;
    const seed: u64 = if (args.next()) |n| try std.fmt.parseInt(u64, n, 10) else 0xD2A_117;

    try std.Io.Dir.cwd().createDirPath(io, root);
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    const scene = try gpa.create(Scene);
    const patch = try gpa.create(Patch);
    defer gpa.destroy(scene);
    defer gpa.destroy(patch);

    var written: usize = 0;
    var reached: usize = 0;
    for (0..scenes) |at| {
        draw(rand, scene);
        for (0..scene.count) |who| {
            // Both framings of the same person: the one a tracker gives when
            // it carries a reached arm, and the one it gives when it does not.
            const with_reach = scene.people[who].reach != 0 and rand.float(f32) < 0.5;
            // A body the engine reads nearly frame tall leaves it the whole
            // frame to read, and a small one leaves it a tight window, so the
            // model is taught at both.
            const widen: f32 = if (rand.float(f32) < 0.5) 1.25 else 1.25 + rand.float(f32) * 2.75;
            drawPatch(scene, who, with_reach, widen, patch);
            // A person who is barely in the window teaches the model to
            // answer nothing, which it does well enough already.
            if (patch.covered < 0.06) continue;
            const stem = try std.fmt.allocPrint(gpa, "{s}/drawn{d:0>6}_{d}", .{ root, at, who });
            defer gpa.free(stem);
            const img_path = try std.fmt.allocPrint(gpa, "{s}.img.png", .{stem});
            defer gpa.free(img_path);
            const msk_path = try std.fmt.allocPrint(gpa, "{s}.msk.png", .{stem});
            defer gpa.free(msk_path);
            const oth_path = try std.fmt.allocPrint(gpa, "{s}.oth.png", .{stem});
            defer gpa.free(oth_path);
            const told_path = try std.fmt.allocPrint(gpa, "{s}.json", .{stem});
            defer gpa.free(told_path);
            try writeGrey(gpa, io, img_path, &patch.picture);
            try writeGrey(gpa, io, msk_path, &patch.mine);
            try writeGrey(gpa, io, oth_path, &patch.theirs);
            const held = scene.people[who];
            const told = try std.fmt.allocPrint(gpa, "{{\"head\": [{d:.4}, {d:.4}], \"hip\": [{d:.4}, {d:.4}], \"wide\": {d:.4}}}", .{ patch.shoulder[0], patch.shoulder[1], patch.hip[0], patch.hip[1], held.across });
            defer gpa.free(told);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = told_path, .data = told });
            written += 1;
            if (held.reach != 0) reached += 1;
        }
    }
    std.debug.print("matte_corpus: wrote {d} drawn patches under {s}, {d} of them reaching across somebody\n", .{ written, root, reached });
    return 0;
}
