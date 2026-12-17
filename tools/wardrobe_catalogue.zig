//! Writes the wardrobe catalogue: worn pieces a person tries on rather than
//! becomes. Each is a package of the published lens format, its geometry built
//! in the space of whatever tracks it, so a ring rides a finger joint, a watch
//! a wrist, and eyewear the canonical face.

const std = @import("std");
const mesh = @import("mesh");
const geometry = @import("face_geometry");

const positions = geometry.canonical_positions;

/// What a piece rides. A face piece is built in the canonical face model's own
/// space; a hand piece is built around the joint it names.
const Mount = union(enum) {
    face,
    hand: u32,
};

/// How a piece is built: the shape, the colour, and the size it holds.
const Piece = struct {
    id: []const u8,
    name: []const u8,
    kind: Kind,
    mount: Mount,
    colour: [3]f32,
    scale: f32 = 1,
};

const Kind = enum {
    /// Two lenses and the arms between them, across the eyes.
    eyewear,
    /// A drop at each ear.
    earring,
    /// A band around the joint it is mounted on.
    band,
    /// A crown of plates over the forehead.
    hat,
    /// A cap over the end of a finger.
    nail,
};

fn landmark(index: usize) [3]f32 {
    return .{ positions[index * 3], positions[index * 3 + 1], positions[index * 3 + 2] };
}

/// The geometry one piece carries, in the space of whatever it rides. Each is
/// built from the shape it really is: a rim is a ring with a round section, a
/// drop is a ball on a link, a band wraps the joint it sits on.
fn build(gpa: std.mem.Allocator, piece: Piece) ![]u8 {
    var out_positions: std.ArrayList(f32) = .empty;
    var out_indices: std.ArrayList(u16) = .empty;
    switch (piece.kind) {
        .eyewear => {
            // A rim over each eye, the bridge between them, and an arm back
            // along each temple.
            const left = landmark(33);
            const right = landmark(263);
            for ([_][3]f32{ left, right }) |eye| {
                try mesh.appendTorus(&out_positions, &out_indices, gpa, .{ eye[0], eye[1], eye[2] + 0.8 }, .{ 0, 0, 1 }, 2.3 * piece.scale, 0.28 * piece.scale, 20, 7);
            }
            const bridge: [3]f32 = .{ (left[0] + right[0]) * 0.5, (left[1] + right[1]) * 0.5 + 0.4, (left[2] + right[2]) * 0.5 + 0.8 };
            try mesh.appendBlade(&out_positions, &out_indices, gpa, .{ bridge[0] - 1.2, bridge[1], bridge[2] }, .{ 1, 0, 0 }, 2.4, 0.5, 0.3);
            for ([_]struct { usize, f32 }{ .{ 234, -1 }, .{ 454, 1 } }) |temple| {
                const at = landmark(temple[0]);
                try mesh.appendBlade(&out_positions, &out_indices, gpa, .{ at[0], at[1] + 0.6, at[2] + 0.6 }, .{ temple[1] * 0.25, -0.05, -1 }, 4.2, 0.5, 0.25);
            }
        },
        .earring => {
            for ([_]usize{ 234, 454 }) |ear| {
                const at = landmark(ear);
                const hang: [3]f32 = .{ at[0], at[1] - 1.1, at[2] + 0.2 };
                try mesh.appendTorus(&out_positions, &out_indices, gpa, hang, .{ 0, 0, 1 }, 0.5 * piece.scale, 0.12 * piece.scale, 14, 6);
                try mesh.appendBall(&out_positions, &out_indices, gpa, .{ hang[0], hang[1] - 1.1 * piece.scale, hang[2] }, 0.55 * piece.scale, 7, 10);
            }
        },
        .hat => {
            // A band around the head with a crown over it.
            const brow = landmark(10);
            const seat: [3]f32 = .{ 0, brow[1] + 0.4, brow[2] - 1.4 };
            try mesh.appendTorus(&out_positions, &out_indices, gpa, seat, .{ 0, 1, 0 }, 6.4 * piece.scale, 0.8 * piece.scale, 24, 8);
            try mesh.appendBall(&out_positions, &out_indices, gpa, .{ seat[0], seat[1] + 1.6 * piece.scale, seat[2] }, 5.6 * piece.scale, 9, 16);
        },
        // A hand piece is built around the origin, because the joint it rides
        // is where the engine puts it.
        .band => try mesh.appendTorus(&out_positions, &out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 1.9 * piece.scale, 0.55 * piece.scale, 20, 8),
        .nail => {
            try mesh.appendTorus(&out_positions, &out_indices, gpa, .{ 0, 0.5, 0 }, .{ 0, 1, 0 }, 1.0 * piece.scale, 0.3 * piece.scale, 14, 6);
            try mesh.appendBlade(&out_positions, &out_indices, gpa, .{ 0, 0.5, 0 }, .{ 0, 1, 0.25 }, 1.4 * piece.scale, 1.6 * piece.scale, 0.3 * piece.scale);
        },
    }
    return mesh.pack(gpa, out_positions.items, out_indices.items, piece.colour, "worn");
}

const pieces = [_]Piece{
    .{ .id = "eyewear-clear", .name = "Clear Frames", .kind = .eyewear, .mount = .face, .colour = .{ 0.2, 0.22, 0.26 } },
    .{ .id = "eyewear-tortoise", .name = "Tortoise Frames", .kind = .eyewear, .mount = .face, .colour = .{ 0.38, 0.24, 0.12 } },
    .{ .id = "eyewear-gold", .name = "Gold Rims", .kind = .eyewear, .mount = .face, .colour = .{ 0.82, 0.68, 0.28 }, .scale = 0.9 },
    .{ .id = "eyewear-sun", .name = "Sun Shades", .kind = .eyewear, .mount = .face, .colour = .{ 0.08, 0.08, 0.1 }, .scale = 1.1 },
    .{ .id = "eyewear-sport", .name = "Sport Visor", .kind = .eyewear, .mount = .face, .colour = .{ 0.1, 0.42, 0.72 }, .scale = 1.15 },
    .{ .id = "earring-stud", .name = "Studs", .kind = .earring, .mount = .face, .colour = .{ 0.86, 0.84, 0.8 }, .scale = 0.5 },
    .{ .id = "earring-drop", .name = "Drops", .kind = .earring, .mount = .face, .colour = .{ 0.84, 0.7, 0.3 } },
    .{ .id = "earring-hoop", .name = "Hoops", .kind = .earring, .mount = .face, .colour = .{ 0.78, 0.76, 0.74 }, .scale = 1.3 },
    .{ .id = "hat-cap", .name = "Cap", .kind = .hat, .mount = .face, .colour = .{ 0.16, 0.2, 0.3 } },
    .{ .id = "hat-sun", .name = "Sun Hat", .kind = .hat, .mount = .face, .colour = .{ 0.88, 0.8, 0.62 }, .scale = 1.2 },
    .{ .id = "hat-beanie", .name = "Beanie", .kind = .hat, .mount = .face, .colour = .{ 0.54, 0.2, 0.24 }, .scale = 0.9 },
    .{ .id = "watch-steel", .name = "Steel Watch", .kind = .band, .mount = .{ .hand = 0 }, .colour = .{ 0.78, 0.8, 0.84 }, .scale = 1.2 },
    .{ .id = "watch-leather", .name = "Leather Watch", .kind = .band, .mount = .{ .hand = 0 }, .colour = .{ 0.36, 0.2, 0.12 }, .scale = 1.2 },
    .{ .id = "band-fitness", .name = "Fitness Band", .kind = .band, .mount = .{ .hand = 0 }, .colour = .{ 0.12, 0.5, 0.62 } },
    .{ .id = "bracelet-beads", .name = "Beaded Bracelet", .kind = .band, .mount = .{ .hand = 0 }, .colour = .{ 0.68, 0.34, 0.5 }, .scale = 1.1 },
    .{ .id = "ring-band", .name = "Plain Ring", .kind = .band, .mount = .{ .hand = 14 }, .colour = .{ 0.84, 0.72, 0.34 }, .scale = 0.7 },
    .{ .id = "ring-stone", .name = "Stone Ring", .kind = .band, .mount = .{ .hand = 14 }, .colour = .{ 0.4, 0.68, 0.84 }, .scale = 0.8 },
    .{ .id = "ring-signet", .name = "Signet Ring", .kind = .band, .mount = .{ .hand = 14 }, .colour = .{ 0.76, 0.76, 0.8 }, .scale = 0.85 },
    .{ .id = "ring-index", .name = "Index Ring", .kind = .band, .mount = .{ .hand = 6 }, .colour = .{ 0.8, 0.66, 0.3 }, .scale = 0.7 },
    .{ .id = "nail-gloss", .name = "Glossy Nails", .kind = .nail, .mount = .{ .hand = 8 }, .colour = .{ 0.86, 0.3, 0.4 } },
    .{ .id = "nail-matte", .name = "Matte Nails", .kind = .nail, .mount = .{ .hand = 8 }, .colour = .{ 0.2, 0.2, 0.24 } },
    .{ .id = "nail-pearl", .name = "Pearl Nails", .kind = .nail, .mount = .{ .hand = 8 }, .colour = .{ 0.9, 0.86, 0.84 } },
};

/// What a garment recolour does: the clothes a person already wears, in another
/// colour, inside the mask that names them.
const Recolour = struct { id: []const u8, name: []const u8, colour: [3]f32, channel: []const u8 };

const recolours = [_]Recolour{
    .{ .id = "garment-indigo", .name = "Indigo Garment", .colour = .{ 0.18, 0.24, 0.52 }, .channel = "clothes" },
    .{ .id = "garment-crimson", .name = "Crimson Garment", .colour = .{ 0.62, 0.14, 0.2 }, .channel = "clothes" },
    .{ .id = "garment-forest", .name = "Forest Garment", .colour = .{ 0.16, 0.38, 0.24 }, .channel = "clothes" },
    .{ .id = "garment-sand", .name = "Sand Garment", .colour = .{ 0.74, 0.66, 0.48 }, .channel = "clothes" },
    .{ .id = "garment-charcoal", .name = "Charcoal Garment", .colour = .{ 0.16, 0.16, 0.18 }, .channel = "clothes" },
    .{ .id = "garment-ivory", .name = "Ivory Garment", .colour = .{ 0.88, 0.86, 0.8 }, .channel = "clothes" },
    .{ .id = "dress-rose", .name = "Rose Dress", .colour = .{ 0.78, 0.44, 0.52 }, .channel = "dress" },
    .{ .id = "dress-midnight", .name = "Midnight Dress", .colour = .{ 0.12, 0.14, 0.26 }, .channel = "dress" },
};

fn settle(io: std.Io, gpa: std.mem.Allocator, path: []const u8, data: []const u8, checking: bool) !bool {
    if (!checking) {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
        return true;
    }
    const held = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 20)) catch return false;
    defer gpa.free(held);
    return std.mem.eql(u8, held, data);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    var checking = false;
    var root: []const u8 = "lenses/wardrobe";
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--check")) checking = true else root = arg;
    }

    var drifted: usize = 0;
    var catalogue: std.Io.Writer.Allocating = .init(gpa);
    try catalogue.writer.writeAll(
        \\# The wardrobe catalogue
        \\
        \\Pieces a person tries on rather than becomes. Each is a package of the
        \\published lens format: geometry built in the space of whatever tracks it, a
        \\colour, and the anchor it rides. A hand piece names the tracked joint it
        \\sits on, so a ring stays on its finger and a watch on the wrist.
        \\
        \\A recolour changes what somebody already wears, inside the mask that names
        \\it, and leaves the silhouette alone. None of this claims a measured fit: a
        \\piece is drawn at the scale its package states, and a scale read from a
        \\single camera is not a size.
        \\
        \\| Piece | Rides | Kind |
        \\|---|---|---|
        \\
    );

    for (pieces) |piece| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, piece.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, try std.fmt.allocPrint(gpa, "{s}/assets", .{directory}));

        var document: std.Io.Writer.Allocating = .init(gpa);
        const anchor = switch (piece.mount) {
            .face => "\"anchor\": \"face\"",
            .hand => |joint| try std.fmt.allocPrint(gpa, "\"anchor\": \"hand\", \"hand_joint\": {d}", .{joint}),
        };
        const capability = switch (piece.mount) {
            .face => "\"face\"",
            .hand => "\"hands\"",
        };
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.wardrobe.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": [{s}],
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "worn", "type": "model.gltf", "inputs": {{"frame": "camera"}}, "params": {{}}, {s}}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ piece.id, piece.name, capability, anchor });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;

        const glb = try build(gpa, piece);
        const glb_path = try std.fmt.allocPrint(gpa, "{s}/assets/worn.glb", .{directory});
        if (!try settle(init.io, gpa, glb_path, glb, checking)) drifted += 1;

        try catalogue.writer.print("| `{s}` | {s} | {s} |\n", .{
            piece.id,
            switch (piece.mount) {
                .face => "the tracked face",
                .hand => |joint| try std.fmt.allocPrint(gpa, "hand joint {d}", .{joint}),
            },
            @tagName(piece.kind),
        });
    }

    for (recolours) |recolour| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, recolour.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, directory);
        var document: std.Io.Writer.Allocating = .init(gpa);
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.wardrobe.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": ["segmentation"],
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "recolour", "type": "tint.pass", "inputs": {{"frame": "camera"}}, "params": {{}}, "tint": {{"color": [{d}, {d}, {d}], "opacity": 0.75, "mask": "{s}", "blend": "normal", "finish": "matte"}}}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ recolour.id, recolour.name, recolour.colour[0], recolour.colour[1], recolour.colour[2], recolour.channel });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;
        try catalogue.writer.print("| `{s}` | what is already worn | recolour |\n", .{recolour.id});
    }

    const catalogue_path = try std.fmt.allocPrint(gpa, "{s}/CATALOGUE.md", .{root});
    if (!try settle(init.io, gpa, catalogue_path, catalogue.writer.buffered(), checking)) drifted += 1;

    if (checking and drifted > 0) {
        std.debug.print("wardrobe_catalogue: {d} file(s) differ from the table; run zig build wardrobe-catalogue\n", .{drifted});
        return 1;
    }
    std.debug.print("wardrobe_catalogue: {s} {d} worn piece(s) and {d} recolour(s)\n", .{
        if (checking) "checked" else "wrote",
        pieces.len,
        recolours.len,
    });
    return 0;
}
