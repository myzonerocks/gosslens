//! The shapes the catalogues wear and the glb that carries them: a tapered
//! horn, a ring with a round section, a ball and a flat blade. One writer, so a
//! character's ear and a worn band come out of the same geometry.

const std = @import("std");

/// A frame around a direction: two axes across it, so a ring of points can be
/// placed around any reach without the caller doing the trigonometry.
fn frameAround(reach: [3]f32) struct { [3]f32, [3]f32 } {
    const length = @sqrt(reach[0] * reach[0] + reach[1] * reach[1] + reach[2] * reach[2]);
    const unit: [3]f32 = if (length > 0)
        .{ reach[0] / length, reach[1] / length, reach[2] / length }
    else
        .{ 0, 1, 0 };
    // Any axis not parallel to the reach gives a first cross product.
    const helper: [3]f32 = if (@abs(unit[1]) < 0.9) .{ 0, 1, 0 } else .{ 1, 0, 0 };
    var across: [3]f32 = .{
        unit[1] * helper[2] - unit[2] * helper[1],
        unit[2] * helper[0] - unit[0] * helper[2],
        unit[0] * helper[1] - unit[1] * helper[0],
    };
    const across_len = @sqrt(across[0] * across[0] + across[1] * across[1] + across[2] * across[2]);
    if (across_len > 0) for (&across) |*axis| {
        axis.* /= across_len;
    };
    const through: [3]f32 = .{
        unit[1] * across[2] - unit[2] * across[1],
        unit[2] * across[0] - unit[0] * across[2],
        unit[0] * across[1] - unit[1] * across[0],
    };
    return .{ across, through };
}

/// A ring of points around a centre, in the plane the frame spans.
fn appendRing(positions: *std.ArrayList(f32), gpa: std.mem.Allocator, centre: [3]f32, across: [3]f32, through: [3]f32, radius: f32, segments: usize) !void {
    for (0..segments) |segment| {
        const turn = @as(f32, @floatFromInt(segment)) / @as(f32, @floatFromInt(segments)) * std.math.tau;
        for (0..3) |axis| {
            try positions.append(gpa, centre[axis] + (across[axis] * @cos(turn) + through[axis] * @sin(turn)) * radius);
        }
    }
}

/// Joins two rings of the same segment count into a band of triangles.
fn joinRings(indices: *std.ArrayList(u16), gpa: std.mem.Allocator, lower: u16, upper: u16, segments: usize) !void {
    for (0..segments) |segment| {
        const next: u16 = @intCast((segment + 1) % segments);
        const a = lower + @as(u16, @intCast(segment));
        const b = lower + next;
        const c = upper + @as(u16, @intCast(segment));
        const d = upper + next;
        try indices.appendSlice(gpa, &[_]u16{ a, b, d, a, d, c });
    }
}

/// A tapered horn: a tube of rings along a reach that bends as it rises and
/// narrows to a point, which is what an ear, a horn, a tusk and an antenna's
/// stalk all are at different bends and tapers.
pub fn appendHorn(positions: *std.ArrayList(f32), indices: *std.ArrayList(u16), gpa: std.mem.Allocator, base: [3]f32, reach: [3]f32, length: f32, radius: f32, bend: [3]f32, rings: usize, segments: usize) !void {
    const frame = frameAround(reach);
    var previous: ?u16 = null;
    for (0..rings) |ring| {
        const along = @as(f32, @floatFromInt(ring)) / @as(f32, @floatFromInt(rings - 1));
        // The centre of this ring: along the reach, pulled by the bend as it
        // climbs, so the piece curves instead of standing straight.
        var centre: [3]f32 = undefined;
        for (0..3) |axis| {
            centre[axis] = base[axis] + reach[axis] * length * along + bend[axis] * length * along * along;
        }
        // Thick at the base, fine at the tip, with a little swell low down.
        const taper = (1.0 - along) * (1.0 - along * 0.35);
        const first: u16 = @intCast(positions.items.len / 3);
        try appendRing(positions, gpa, centre, frame[0], frame[1], @max(radius * taper, radius * 0.04), segments);
        if (previous) |lower| try joinRings(indices, gpa, lower, first, segments);
        previous = first;
    }
    // Caps at both ends, so the piece is a closed solid: a surface that is
    // open where it meets the head shows its own inside when the head turns.
    const first_ring: u16 = @intCast((positions.items.len / 3) - @as(usize, @intCast(rings * segments)));
    const last_ring: u16 = @intCast(positions.items.len / 3 - segments);
    const base_centre: u16 = @intCast(positions.items.len / 3);
    for (0..3) |axis| try positions.append(gpa, base[axis]);
    var tip: [3]f32 = undefined;
    for (0..3) |axis| tip[axis] = base[axis] + reach[axis] * length + bend[axis] * length;
    const tip_centre: u16 = @intCast(positions.items.len / 3);
    for (0..3) |axis| try positions.append(gpa, tip[axis]);
    for (0..segments) |segment| {
        const next: u16 = @intCast((segment + 1) % segments);
        try indices.appendSlice(gpa, &[_]u16{ first_ring + @as(u16, @intCast(segment)), base_centre, first_ring + next });
        try indices.appendSlice(gpa, &[_]u16{ last_ring + @as(u16, @intCast(segment)), last_ring + next, tip_centre });
    }
}

/// A strand of hair: a tube that follows a path from the scalp, bending by its
/// own curl as it falls. `curl` is how many turns it makes over its length and
/// `kink` how far each turn carries it sideways, which is what tells straight
/// hair from a wave, a curl and a coil.
pub fn appendStrand(positions: *std.ArrayList(f32), indices: *std.ArrayList(u16), gpa: std.mem.Allocator, base: [3]f32, reach: [3]f32, length: f32, radius: f32, curl: f32, kink: f32, rings: usize, segments: usize) !void {
    const frame = frameAround(reach);
    var previous: ?u16 = null;
    for (0..rings) |ring| {
        const along = @as(f32, @floatFromInt(ring)) / @as(f32, @floatFromInt(rings - 1));
        const turn = along * curl * std.math.tau;
        const sway = kink * length * along;
        var centre: [3]f32 = undefined;
        for (0..3) |axis| {
            centre[axis] = base[axis] + reach[axis] * length * along +
                frame[0][axis] * @cos(turn) * sway + frame[1][axis] * @sin(turn) * sway;
        }
        // Hair is thickest where it leaves the scalp and finest at the tip.
        const taper = 1.0 - along * 0.55;
        const first: u16 = @intCast(positions.items.len / 3);
        try appendRing(positions, gpa, centre, frame[0], frame[1], @max(radius * taper, radius * 0.15), segments);
        if (previous) |lower| try joinRings(indices, gpa, lower, first, segments);
        previous = first;
    }
    // Closed at both ends, so a strand is a solid like every other piece.
    const first_ring: u16 = @intCast((positions.items.len / 3) - @as(usize, @intCast(rings * segments)));
    const last_ring: u16 = @intCast(positions.items.len / 3 - segments);
    const root: u16 = @intCast(positions.items.len / 3);
    for (0..3) |axis| try positions.append(gpa, base[axis]);
    var tip: [3]f32 = undefined;
    for (0..3) |axis| tip[axis] = base[axis] + reach[axis] * length;
    const point: u16 = @intCast(positions.items.len / 3);
    for (0..3) |axis| try positions.append(gpa, tip[axis]);
    for (0..segments) |segment| {
        const next: u16 = @intCast((segment + 1) % segments);
        try indices.appendSlice(gpa, &[_]u16{ first_ring + @as(u16, @intCast(segment)), root, first_ring + next });
        try indices.appendSlice(gpa, &[_]u16{ last_ring + @as(u16, @intCast(segment)), last_ring + next, point });
    }
}

/// A ring with a round section: a band, a bracelet, a spectacle rim.
pub fn appendTorus(positions: *std.ArrayList(f32), indices: *std.ArrayList(u16), gpa: std.mem.Allocator, centre: [3]f32, axis_dir: [3]f32, radius: f32, thickness: f32, around: usize, section: usize) !void {
    const frame = frameAround(axis_dir);
    const first: u16 = @intCast(positions.items.len / 3);
    for (0..around) |ring| {
        const turn = @as(f32, @floatFromInt(ring)) / @as(f32, @floatFromInt(around)) * std.math.tau;
        // Where this part of the ring sits, and the axes its section turns in.
        var hub: [3]f32 = undefined;
        var outward: [3]f32 = undefined;
        for (0..3) |axis| {
            outward[axis] = frame[0][axis] * @cos(turn) + frame[1][axis] * @sin(turn);
            hub[axis] = centre[axis] + outward[axis] * radius;
        }
        for (0..section) |spoke| {
            const roll = @as(f32, @floatFromInt(spoke)) / @as(f32, @floatFromInt(section)) * std.math.tau;
            for (0..3) |axis| {
                try positions.append(gpa, hub[axis] + (outward[axis] * @cos(roll) + axis_dir[axis] * @sin(roll)) * thickness);
            }
        }
    }
    for (0..around) |ring| {
        const next_ring = (ring + 1) % around;
        for (0..section) |spoke| {
            const next_spoke = (spoke + 1) % section;
            const a = first + @as(u16, @intCast(ring * section + spoke));
            const b = first + @as(u16, @intCast(ring * section + next_spoke));
            const c = first + @as(u16, @intCast(next_ring * section + spoke));
            const d = first + @as(u16, @intCast(next_ring * section + next_spoke));
            try indices.appendSlice(gpa, &[_]u16{ a, d, b, a, c, d });
        }
    }
}

/// A ball, for a bead, a stone or an antenna's bulb.
pub fn appendBall(positions: *std.ArrayList(f32), indices: *std.ArrayList(u16), gpa: std.mem.Allocator, centre: [3]f32, radius: f32, rings: usize, segments: usize) !void {
    const first: u16 = @intCast(positions.items.len / 3);
    for (0..rings) |ring| {
        const lift = std.math.pi * @as(f32, @floatFromInt(ring)) / @as(f32, @floatFromInt(rings - 1));
        for (0..segments) |segment| {
            const turn = std.math.tau * @as(f32, @floatFromInt(segment)) / @as(f32, @floatFromInt(segments));
            try positions.append(gpa, centre[0] + radius * @sin(lift) * @cos(turn));
            try positions.append(gpa, centre[1] + radius * @cos(lift));
            try positions.append(gpa, centre[2] + radius * @sin(lift) * @sin(turn));
        }
    }
    for (0..rings - 1) |ring| {
        for (0..segments) |segment| {
            const next = (segment + 1) % segments;
            const a = first + @as(u16, @intCast(ring * segments + segment));
            const b = first + @as(u16, @intCast(ring * segments + next));
            const c = first + @as(u16, @intCast((ring + 1) * segments + segment));
            const d = first + @as(u16, @intCast((ring + 1) * segments + next));
            try indices.appendSlice(gpa, &[_]u16{ a, b, d, a, d, c });
        }
    }
}

/// A dome standing on its rim: the crown of a hat, a canopy, a skull cap. It
/// rises `height` above the rim it stands on and never dips below it.
pub fn appendDome(positions: *std.ArrayList(f32), indices: *std.ArrayList(u16), gpa: std.mem.Allocator, rim: [3]f32, radius: f32, height: f32, rings: usize, segments: usize) !void {
    const first: u16 = @intCast(positions.items.len / 3);
    for (0..rings) |ring| {
        const lift = std.math.pi * 0.5 * @as(f32, @floatFromInt(ring)) / @as(f32, @floatFromInt(rings - 1));
        for (0..segments) |segment| {
            const turn = std.math.tau * @as(f32, @floatFromInt(segment)) / @as(f32, @floatFromInt(segments));
            try positions.append(gpa, rim[0] + radius * @cos(lift) * @cos(turn));
            try positions.append(gpa, rim[1] + height * @sin(lift));
            try positions.append(gpa, rim[2] + radius * @cos(lift) * @sin(turn));
        }
    }
    for (0..rings - 1) |ring| {
        for (0..segments) |segment| {
            const next = (segment + 1) % segments;
            const a = first + @as(u16, @intCast(ring * segments + segment));
            const b = first + @as(u16, @intCast(ring * segments + next));
            const c = first + @as(u16, @intCast((ring + 1) * segments + segment));
            const d = first + @as(u16, @intCast((ring + 1) * segments + next));
            try indices.appendSlice(gpa, &[_]u16{ a, b, d, a, d, c });
        }
    }
}

/// A flat tapered blade: a fin's ray, a spectacle arm, a feather.
pub fn appendBlade(positions: *std.ArrayList(f32), indices: *std.ArrayList(u16), gpa: std.mem.Allocator, base: [3]f32, reach: [3]f32, length: f32, width: f32, thickness: f32) !void {
    const frame = frameAround(reach);
    const first: u16 = @intCast(positions.items.len / 3);
    for ([_]f32{ 0, 1 }) |along| {
        const taper = 1.0 - along * 0.8;
        for ([_][2]f32{ .{ -1, -1 }, .{ 1, -1 }, .{ 1, 1 }, .{ -1, 1 } }) |corner| {
            for (0..3) |axis| {
                try positions.append(gpa, base[axis] + reach[axis] * length * along +
                    frame[0][axis] * corner[0] * width * 0.5 * taper +
                    frame[1][axis] * corner[1] * thickness * 0.5);
            }
        }
    }
    for (0..4) |corner| {
        const next: u16 = @intCast((corner + 1) % 4);
        const a = first + @as(u16, @intCast(corner));
        const b = first + next;
        const c = first + 4 + @as(u16, @intCast(corner));
        const d = first + 4 + next;
        try indices.appendSlice(gpa, &[_]u16{ a, b, d, a, d, c });
    }
    try indices.appendSlice(gpa, &[_]u16{ first, first + 2, first + 1, first, first + 3, first + 2 });
    try indices.appendSlice(gpa, &[_]u16{ first + 4, first + 5, first + 6, first + 4, first + 6, first + 7 });
}

/// How a surface answers the light around it, as the glTF factors the lit
/// shader reads. The defaults are the format's own, so a piece that says
/// nothing is shaded as it was before it could say anything.
pub const Finish = struct { metallic: f32 = 1, roughness: f32 = 1 };

/// What a surface is made of. Metalness is near binary in the world the
/// format describes: a metal reflects at its own surface and a dielectric
/// does not, so these sit at the ends rather than in the middle, and the
/// roughness is the published figure for a finished sample of each.
pub const Material = enum {
    gold,
    silver,
    steel,
    pearl,
    glass,
    plastic,
    leather,
    wool,
    cotton,
    denim,
    silk,
    rubber,
    wood,
    stone,

    pub fn finish(self: Material) Finish {
        return switch (self) {
            .gold => .{ .metallic = 1.0, .roughness = 0.12 },
            .silver => .{ .metallic = 1.0, .roughness = 0.08 },
            .steel => .{ .metallic = 1.0, .roughness = 0.28 },
            .pearl => .{ .metallic = 0.0, .roughness = 0.14 },
            .glass => .{ .metallic = 0.0, .roughness = 0.05 },
            .plastic => .{ .metallic = 0.0, .roughness = 0.35 },
            .leather => .{ .metallic = 0.0, .roughness = 0.62 },
            .wool => .{ .metallic = 0.0, .roughness = 0.94 },
            .cotton => .{ .metallic = 0.0, .roughness = 0.82 },
            .denim => .{ .metallic = 0.0, .roughness = 0.88 },
            .silk => .{ .metallic = 0.0, .roughness = 0.26 },
            .rubber => .{ .metallic = 0.0, .roughness = 0.78 },
            .wood => .{ .metallic = 0.0, .roughness = 0.68 },
            .stone => .{ .metallic = 0.0, .roughness = 0.72 },
        };
    }

    pub fn label(self: Material) []const u8 {
        return @tagName(self);
    }
};

test "a material is a metal or it is not, and every one is rougher than a mirror" {
    for (std.enums.values(Material)) |held| {
        const read = held.finish();
        try std.testing.expect(read.metallic >= 0.9 or read.metallic <= 0.1);
        try std.testing.expect(read.roughness > 0.0);
        try std.testing.expect(read.roughness <= 1.0);
    }
    try std.testing.expect(Material.wool.finish().roughness > Material.silk.finish().roughness);
    try std.testing.expect(Material.pearl.finish().roughness < Material.leather.finish().roughness);
}

/// Packs positions, indices and one colour into a glb a lens can load.
pub fn pack(gpa: std.mem.Allocator, positions: []const f32, indices: []const u16, colour: [3]f32, name: []const u8) ![]u8 {
    return packFinished(gpa, positions, indices, colour, .{}, name);
}

pub fn packFinished(gpa: std.mem.Allocator, positions: []const f32, indices: []const u16, colour: [3]f32, finish: Finish, name: []const u8) ![]u8 {
    var min: [3]f32 = .{ std.math.floatMax(f32), std.math.floatMax(f32), std.math.floatMax(f32) };
    var max: [3]f32 = .{ -std.math.floatMax(f32), -std.math.floatMax(f32), -std.math.floatMax(f32) };
    var at: usize = 0;
    while (at < positions.len) : (at += 3) {
        for (0..3) |axis| {
            min[axis] = @min(min[axis], positions[at + axis]);
            max[axis] = @max(max[axis], positions[at + axis]);
        }
    }

    var bin: std.ArrayList(u8) = .empty;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(positions));
    const indices_offset = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(indices));
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);

    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":{d}}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":{d}}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":{d},"type":"VEC3","min":[{d},{d},{d}],"max":[{d},{d},{d}]}},
        \\{{"bufferView":1,"componentType":5123,"count":{d},"type":"SCALAR"}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[{d},{d},{d},1.0],"metallicFactor":{d},"roughnessFactor":{d}}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0}},"indices":1,"material":0}}]}}],
        \\"nodes":[{{"mesh":0,"name":"{s}"}}],
        \\"scenes":[{{"nodes":[0]}}],"scene":0}}
    , .{
        bin.items.len,              positions.len * 4,
        indices_offset,             indices.len * 2,
        positions.len / 3,    min[0],
        min[1],                     min[2],
        max[0],                     max[1],
        max[2],                     indices.len,
        colour[0],                  colour[1],
        colour[2],                  finish.metallic,
        finish.roughness,           name,
    });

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

/// A humanoid rig: the joints a tracked body carries, the limbs skinned to
/// them, and the glb a model.gltf node loads. Joint names follow the naming a
/// retarget reads, so the engine lands each joint on its own landmark.
pub const Humanoid = struct {
    /// How wide the figure is at the shoulders and the hips, how long its
    /// limbs are, and how thick they read, in the body's own units.
    shoulders: f32 = 0.42,
    hips: f32 = 0.3,
    torso: f32 = 0.62,
    arm: f32 = 0.56,
    leg: f32 = 0.86,
    thickness: f32 = 0.09,
    head: f32 = 0.16,
    colour: [3]f32 = .{ 0.62, 0.46, 0.36 },
};

/// The proportions a figure has to keep to read as a person rather than as a
/// doll: the head a share of the whole height, the arm reaching the thigh, the
/// legs about half the figure. Published figure-drawing proportions, held to a
/// range rather than to one number so a build still has room to differ.
pub fn humanoidProportions(figure: Humanoid) struct { heads: f32, arm_to_height: f32, leg_share: f32 } {
    const height = figure.torso + figure.leg + figure.head;
    return .{
        .heads = height / @max(figure.head, 1e-4),
        .arm_to_height = figure.arm / @max(height, 1e-4),
        .leg_share = figure.leg / @max(height, 1e-4),
    };
}

pub const humanoid_joints = [_][]const u8{
    "Hips",         "Spine",        "Neck",         "Head",
    "LeftArm",      "LeftForeArm",  "LeftHand",     "RightArm",
    "RightForeArm", "RightHand",    "LeftUpperLeg", "LeftLowerLeg",
    "LeftFoot",     "RightUpperLeg", "RightLowerLeg", "RightFoot",
};

/// Where each joint rests before a pose moves it, in the figure's own space.
fn humanoidRest(figure: Humanoid) [humanoid_joints.len][3]f32 {
    const sh = figure.shoulders * 0.5;
    const hp = figure.hips * 0.5;
    const top = figure.torso * 0.5;
    return .{
        .{ 0, -top, 0 }, // Hips
        .{ 0, 0, 0 }, // Spine
        .{ 0, top, 0 }, // Neck
        .{ 0, top + figure.head, 0 }, // Head
        .{ -sh, top * 0.85, 0 }, // LeftArm
        .{ -sh - figure.arm * 0.45, top * 0.85 - figure.arm * 0.35, 0 },
        .{ -sh - figure.arm * 0.8, top * 0.85 - figure.arm * 0.75, 0 },
        .{ sh, top * 0.85, 0 }, // RightArm
        .{ sh + figure.arm * 0.45, top * 0.85 - figure.arm * 0.35, 0 },
        .{ sh + figure.arm * 0.8, top * 0.85 - figure.arm * 0.75, 0 },
        .{ -hp, -top, 0 }, // LeftUpperLeg
        .{ -hp, -top - figure.leg * 0.5, 0 },
        .{ -hp, -top - figure.leg, 0 },
        .{ hp, -top, 0 }, // RightUpperLeg
        .{ hp, -top - figure.leg * 0.5, 0 },
        .{ hp, -top - figure.leg, 0 },
    };
}

/// The bones the skin wraps: each is a pair of joints with the thickness it
/// carries, so a torso reads heavier than a forearm.
const humanoid_bones = [_]struct { usize, usize, f32 }{
    .{ 0, 1, 2.2 }, .{ 1, 2, 2.0 }, .{ 2, 3, 0.85 },
    .{ 2, 4, 1.0 }, .{ 4, 5, 0.8 }, .{ 5, 6, 0.6 },
    .{ 2, 7, 1.0 }, .{ 7, 8, 0.8 }, .{ 8, 9, 0.6 },
    .{ 0, 10, 1.25 }, .{ 10, 11, 1.0 }, .{ 11, 12, 0.75 },
    .{ 0, 13, 1.25 }, .{ 13, 14, 1.0 }, .{ 14, 15, 0.75 },
};

/// Writes a skinned humanoid glb: a tube around every bone, each ring bound
/// to the joint it sits nearest, with the inverse binds the skin needs.
pub fn packHumanoid(gpa: std.mem.Allocator, figure: Humanoid, name: []const u8) ![]u8 {
    const rest = humanoidRest(figure);
    const segments = 7;
    var positions: std.ArrayList(f32) = .empty;
    defer positions.deinit(gpa);
    var indices: std.ArrayList(u16) = .empty;
    defer indices.deinit(gpa);
    var joints: std.ArrayList(u16) = .empty;
    defer joints.deinit(gpa);
    var weights: std.ArrayList(f32) = .empty;
    defer weights.deinit(gpa);

    for (humanoid_bones) |bone| {
        const from = rest[bone[0]];
        const to = rest[bone[1]];
        var reach: [3]f32 = undefined;
        for (0..3) |axis| reach[axis] = to[axis] - from[axis];
        const frame = frameAround(reach);
        const radius = figure.thickness * bone[2];
        var ring: usize = 0;
        while (ring < 2) : (ring += 1) {
            const along: f32 = @floatFromInt(ring);
            var centre: [3]f32 = undefined;
            for (0..3) |axis| centre[axis] = from[axis] + reach[axis] * along;
            const first: u16 = @intCast(positions.items.len / 3);
            try appendRing(&positions, gpa, centre, frame[0], frame[1], radius, segments);
            // Every vertex of a ring rides the joint that ring sits on, which
            // is what makes an elbow bend where the pose bends it.
            const rides: u16 = @intCast(if (ring == 0) bone[0] else bone[1]);
            for (0..segments) |_| {
                try joints.appendSlice(gpa, &[_]u16{ rides, 0, 0, 0 });
                try weights.appendSlice(gpa, &[_]f32{ 1, 0, 0, 0 });
            }
            if (ring == 1) try joinRings(&indices, gpa, first - @as(u16, @intCast(segments)), first, segments);
        }
    }

    // The head is a volume on its own joint, not a line to it, so a figure
    // reads as a person rather than as a stick.
    const head_from: usize = positions.items.len / 3;
    try appendBall(&positions, &indices, gpa, rest[3], figure.head, 8, 10);
    const head_to: usize = positions.items.len / 3;
    for (head_from..head_to) |_| {
        try joints.appendSlice(gpa, &[_]u16{ 3, 0, 0, 0 });
        try weights.appendSlice(gpa, &[_]f32{ 1, 0, 0, 0 });
    }

    var min: [3]f32 = .{ std.math.floatMax(f32), std.math.floatMax(f32), std.math.floatMax(f32) };
    var max: [3]f32 = .{ -std.math.floatMax(f32), -std.math.floatMax(f32), -std.math.floatMax(f32) };
    var at: usize = 0;
    while (at < positions.items.len) : (at += 3) {
        for (0..3) |axis| {
            min[axis] = @min(min[axis], positions.items[at + axis]);
            max[axis] = @max(max[axis], positions.items[at + axis]);
        }
    }

    var inverse_bind: std.ArrayList(f32) = .empty;
    defer inverse_bind.deinit(gpa);
    for (rest) |joint| {
        // Column-major, the joint's own rest position subtracted out.
        try inverse_bind.appendSlice(gpa, &[_]f32{
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            -joint[0], -joint[1], -joint[2], 1,
        });
    }

    var bin: std.ArrayList(u8) = .empty;
    defer bin.deinit(gpa);
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(positions.items));
    const indices_at = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(indices.items));
    while (bin.items.len % 4 != 0) try bin.append(gpa, 0);
    const joints_at = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(joints.items));
    const weights_at = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(weights.items));
    const binds_at = bin.items.len;
    try bin.appendSlice(gpa, std.mem.sliceAsBytes(inverse_bind.items));

    var joint_nodes: std.Io.Writer.Allocating = .init(gpa);
    defer joint_nodes.deinit();
    var joint_list: std.Io.Writer.Allocating = .init(gpa);
    defer joint_list.deinit();
    // Every joint is a node of the scene as well as a joint of the skin: a
    // reader that walks the scene has to reach them.
    var scene_list: std.Io.Writer.Allocating = .init(gpa);
    defer scene_list.deinit();
    try scene_list.writer.writeAll("0");
    for (humanoid_joints, 0..) |joint_name, index| {
        if (index > 0) {
            try joint_nodes.writer.writeAll(",");
            try joint_list.writer.writeAll(",");
        }
        try joint_nodes.writer.print("{{\"name\":\"{s}\"}}", .{joint_name});
        try joint_list.writer.print("{d}", .{index + 1});
        try scene_list.writer.print(",{d}", .{index + 1});
    }

    const vertex_count = positions.items.len / 3;
    const json = try std.fmt.allocPrint(gpa,
        \\{{"asset":{{"version":"2.0"}},
        \\"buffers":[{{"byteLength":{d}}}],
        \\"bufferViews":[
        \\{{"buffer":0,"byteOffset":0,"byteLength":{d}}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":{d}}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":{d}}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":{d}}},
        \\{{"buffer":0,"byteOffset":{d},"byteLength":{d}}}],
        \\"accessors":[
        \\{{"bufferView":0,"componentType":5126,"count":{d},"type":"VEC3","min":[{d},{d},{d}],"max":[{d},{d},{d}]}},
        \\{{"bufferView":1,"componentType":5123,"count":{d},"type":"SCALAR"}},
        \\{{"bufferView":2,"componentType":5123,"count":{d},"type":"VEC4"}},
        \\{{"bufferView":3,"componentType":5126,"count":{d},"type":"VEC4"}},
        \\{{"bufferView":4,"componentType":5126,"count":{d},"type":"MAT4"}}],
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[{d},{d},{d},1.0]}}}}],
        \\"meshes":[{{"primitives":[{{"attributes":{{"POSITION":0,"JOINTS_0":2,"WEIGHTS_0":3}},"indices":1,"material":0}}]}}],
        \\"nodes":[{{"mesh":0,"skin":0,"name":"{s}"}},{s}],
        \\"skins":[{{"joints":[{s}],"inverseBindMatrices":4}}],
        \\"scenes":[{{"nodes":[{s}]}}],"scene":0}}
    , .{
        bin.items.len,              positions.items.len * 4,
        indices_at,                 indices.items.len * 2,
        joints_at,                  joints.items.len * 2,
        weights_at,                 weights.items.len * 4,
        binds_at,                   inverse_bind.items.len * 4,
        vertex_count,               min[0],
        min[1],                     min[2],
        max[0],                     max[1],
        max[2],                     indices.items.len,
        vertex_count,               vertex_count,
        humanoid_joints.len,        figure.colour[0],
        figure.colour[1],           figure.colour[2],
        name,                       joint_nodes.writer.buffered(),
        joint_list.writer.buffered(), scene_list.writer.buffered(),
    });
    defer gpa.free(json);

    var json_padded: std.ArrayList(u8) = .empty;
    defer json_padded.deinit(gpa);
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
