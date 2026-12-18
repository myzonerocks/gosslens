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

/// Packs positions, indices and one colour into a glb a lens can load.
pub fn pack(gpa: std.mem.Allocator, positions: []const f32, indices: []const u16, colour: [3]f32, name: []const u8) ![]u8 {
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
        \\"materials":[{{"pbrMetallicRoughness":{{"baseColorFactor":[{d},{d},{d},1.0]}}}}],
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
        colour[2],                  name,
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
