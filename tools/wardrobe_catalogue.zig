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
    /// Worn on the tracked figure rather than on its face or hands.
    body,
    /// Worn on one joint of the tracked figure: a shoe on an ankle, a bag on a
    /// shoulder, a band on an elbow. The pair is the joints it draws on.
    joints: [2]u32,
};

/// Which silhouette a piece is made in inside its own kind, and how big it is
/// drawn. A hoop is not a stud and a wide brim is not a beanie: the shape
/// picks what is built, the size how far it reaches.
const Form = struct {
    shape: u8 = 0,
    size: f32 = 1,
};

/// How a garment is cut: how far the sleeve runs and how wide it hangs, where
/// the hem falls and how far it opens out, how close the body it sits, and how
/// far the neck opening drops. Two garments with different cuts are two
/// garments; the same cut in another colour is one garment in another colour.
const Cut = struct {
    sleeve: f32 = 0.7,
    sleeve_wide: f32 = 0.12,
    hem: f32 = 0.95,
    flare: f32 = 0,
    close: f32 = 0.52,
    neck: f32 = 0.45,
};

/// How a piece is built: the shape, the colour, and the size it holds.
const Piece = struct {
    id: []const u8,
    name: []const u8,
    kind: Kind,
    mount: Mount,
    colour: [3]f32,
    /// Set on a hair piece: the cut it carries.
    hair: ?Hair = null,
    scale: f32 = 1,
    /// A piece that hangs trails its anchor and catches up afterwards, which
    /// is what tells an earring from a sticker.
    sway: ?[3]f32 = null,
    /// Set on a garment: the cut it is made to.
    cut: ?Cut = null,
    /// What the piece is made of, where its silhouette names a material.
    material: ?mesh.Material = null,
    /// Set on an accessory: the silhouette and size it is made in.
    form: Form = .{},
    /// How the piece's surface answers the light around it. A watch face and a
    /// chain carry the room; wool and hair do not.
    finish: mesh.Finish = .{},
    /// How wide the real piece is, in millimetres, across the part it is sized
    /// by: a frame's lens width, a watch case, a ring. Zero says the piece
    /// states no size, and the engine then states no fit for it.
    size_mm: f32 = 0,
};

/// How a garment reaches the frame: a recolour works inside the mask, an
/// overlay is geometry over what is worn, and a replacement takes the old
/// garment's own appearance out before it draws the new one.
const Garment = enum { recolour, overlay, replacement };

/// How a hairstyle is cut: where it is parted, how long it falls, how tightly
/// it curls, how far it stands off the scalp, and whether it is gathered into
/// a bun, a ponytail or a set of locs rather than left loose.
const Hair = struct {
    length: f32,
    curl: f32 = 0,
    kink: f32 = 0,
    volume: f32 = 1,
    /// How many strands ring the scalp. A coil or a braid reads as fewer,
    /// thicker lengths; loose hair as many fine ones.
    strands: usize = 28,
    thickness: f32 = 0.22,
    gather: Gather = .loose,
    /// How far back the style starts, as a share of the scalp ring: a fade or
    /// an undercut leaves the sides bare, a fringe comes forward.
    back: f32 = 0,
};

const Gather = enum { loose, bun, ponytail, locs, braids, crest };

const Kind = enum {
    /// Hair worn on the tracked head: strands from the scalp ring, cut and
    /// curled by the style it carries.
    hair,
    /// A shoe around the joint it rides: a sole under it and a collar over it.
    shoe,
    /// A bag on a strap, hanging off the joint it rides.
    bag,
    /// A worn device: a shell behind the ear or a cuff on a limb.
    device,
    /// A shell over the torso: a shirt, a jacket, a dress.
    garment,
    /// A strand that lies around the neck: a chain, pearls, a choker.
    neckwear,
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

/// The canonical face is a face shell with no cranium, so a hat cannot be seated
/// by the mesh alone: the ears give the skull's centre in depth, the cheekbones
/// its breadth, and the brow the height a band rides at.
const head_half = landmark(454)[0];
const head_seat_y = landmark(10)[1] + 0.4;
const head_seat_z = landmark(234)[2];
/// A unit of the canonical face in millimetres, from the breadth across the ears
/// against the adult mean head breadth.
const unit_mm = 152.0 / (landmark(454)[0] - landmark(234)[0]);

/// How far out each hat silhouette reaches from the head's centre, in units of
/// the canonical face: a brim for the shapes that have one, the peak's reach
/// for the shapes that are a band and a peak.
const hat_brim = [_]f32{ 14.0, 8.2, 14.5, 19.0, 9.5, 8.2, 10.6, 14.0 };

/// The geometry one piece carries, in the space of whatever it rides. Each is
/// built from the shape it really is: a rim is a ring with a round section, a
/// drop is a ball on a link, a band wraps the joint it sits on.
fn build(gpa: std.mem.Allocator, piece: Piece) ![]u8 {
    var out_positions: std.ArrayList(f32) = .empty;
    var out_indices: std.ArrayList(u16) = .empty;
    try buildInto(gpa, piece, &out_positions, &out_indices);
    return mesh.packFinished(gpa, out_positions.items, out_indices.items, piece.colour, piece.finish, "worn");
}

fn buildInto(gpa: std.mem.Allocator, piece: Piece, out_positions: *std.ArrayList(f32), out_indices: *std.ArrayList(u16)) !void {
    switch (piece.kind) {
        .hair => {
            // The scalp ring the strands leave from, taken around the head
            // above the face rather than off the face's own landmarks, so a
            // style frames a face instead of covering it.
            const cut = piece.hair orelse Hair{ .length = 6 };
            const ring = cut.strands;
            for (0..ring) |strand| {
                const turn = @as(f32, @floatFromInt(strand)) / @as(f32, @floatFromInt(ring)) * std.math.tau;
                const around = @cos(turn);
                const front = @sin(turn);
                // A style with a back starts behind the temples.
                if (front > 1.0 - cut.back * 2.0) continue;
                const base: [3]f32 = .{
                    around * 7.0 * cut.volume,
                    5.6 + front * 1.6,
                    -1.2 + front * 4.6,
                };
                const outward: f32 = if (around < 0) -1 else 1;
                // A strand that starts at the front sweeps back over the head
                // rather than down across the face it grows above.
                const sweep = -@max(front, 0.0) * 0.8;
                var reach: [3]f32 = switch (cut.gather) {
                    .loose, .locs, .braids => .{ around * 0.22, -0.95, sweep - 0.1 },
                    .bun => .{ around * 0.1, 0.35, -0.9 },
                    .ponytail => .{ around * 0.08, -0.25, -0.95 },
                    .crest => .{ around * 0.05, 0.95, sweep },
                };
                // A fuller style stands further off the scalp before it falls.
                reach[0] += outward * (cut.volume - 1.0) * 0.5;
                const length = cut.length * (1.0 - @abs(front) * 0.12);
                const rings: usize = if (cut.curl > 1.0) 10 else 7;
                try mesh.appendStrand(out_positions, out_indices, gpa, base, reach, length, cut.thickness * piece.scale, cut.curl, cut.kink, rings, 6);
            }
            if (cut.gather == .bun or cut.gather == .ponytail) {
                // Where the length is gathered, the gather itself is a shape.
                const knot: [3]f32 = if (cut.gather == .bun) .{ 0, 6.4, -6.2 } else .{ 0, 1.2, -7.4 };
                try mesh.appendBall(out_positions, out_indices, gpa, knot, 2.4 * cut.volume * piece.scale, 9, 12);
            }
        },
        .eyewear => {
            // A rim over each eye in the frame's own silhouette, the bridge
            // between them, and an arm back along each temple.
            const size = piece.form.size * piece.scale;
            const left = landmark(33);
            const right = landmark(263);
            for ([_][3]f32{ left, right }) |eye| {
                const at: [3]f32 = .{ eye[0], eye[1], eye[2] + 0.8 };
                switch (piece.form.shape) {
                    // Round, and the oval that is the same rim drawn wider.
                    0 => try mesh.appendTorus(out_positions, out_indices, gpa, at, .{ 0, 0, 1 }, 2.3 * size, 0.28 * size, 20, 7),
                    5 => try mesh.appendTorus(out_positions, out_indices, gpa, .{ at[0], at[1], at[2] }, .{ 0, 0, 1 }, 2.9 * size, 0.22 * size, 22, 7),
                    // Square, as four sides rather than a ring.
                    1 => {
                        const half = 2.2 * size;
                        try mesh.appendBlade(out_positions, out_indices, gpa, .{ at[0] - half, at[1] + half * 0.7, at[2] }, .{ 1, 0, 0 }, half * 2, 0.3 * size, 0.25 * size);
                        try mesh.appendBlade(out_positions, out_indices, gpa, .{ at[0] - half, at[1] - half * 0.7, at[2] }, .{ 1, 0, 0 }, half * 2, 0.3 * size, 0.25 * size);
                        try mesh.appendBlade(out_positions, out_indices, gpa, .{ at[0] - half, at[1] - half * 0.7, at[2] }, .{ 0, 1, 0 }, half * 1.4, 0.3 * size, 0.25 * size);
                        try mesh.appendBlade(out_positions, out_indices, gpa, .{ at[0] + half, at[1] - half * 0.7, at[2] }, .{ 0, 1, 0 }, half * 1.4, 0.3 * size, 0.25 * size);
                    },
                    // Cat eye: a rim with a flick lifted off its outer corner.
                    2 => {
                        try mesh.appendTorus(out_positions, out_indices, gpa, at, .{ 0, 0, 1 }, 2.2 * size, 0.26 * size, 20, 7);
                        const outward: f32 = if (at[0] < 0) -1 else 1;
                        try mesh.appendBlade(out_positions, out_indices, gpa, .{ at[0] + outward * 1.8 * size, at[1] + 0.9 * size, at[2] }, .{ outward * 0.8, 0.6, 0 }, 1.6 * size, 0.5 * size, 0.22 * size);
                    },
                    // Aviator: a deeper rim that hangs below the eye.
                    3 => try mesh.appendTorus(out_positions, out_indices, gpa, .{ at[0], at[1] - 0.5 * size, at[2] }, .{ 0, 0, 1 }, 2.6 * size, 0.3 * size, 22, 7),
                    // Wrap: one shield across both eyes, drawn once a side.
                    else => try mesh.appendBlade(out_positions, out_indices, gpa, .{ at[0] - 2.4 * size, at[1] - 1.2 * size, at[2] }, .{ 1, 0, 0 }, 4.8 * size, 2.4 * size, 0.3 * size),
                }
            }
            const bridge: [3]f32 = .{ (left[0] + right[0]) * 0.5, (left[1] + right[1]) * 0.5 + 0.4, (left[2] + right[2]) * 0.5 + 0.8 };
            try mesh.appendBlade(out_positions, out_indices, gpa, .{ bridge[0] - 1.2, bridge[1], bridge[2] }, .{ 1, 0, 0 }, 2.4, 0.5 * size, 0.3);
            for ([_]struct { usize, f32 }{ .{ 234, -1 }, .{ 454, 1 } }) |temple| {
                const at = landmark(temple[0]);
                try mesh.appendBlade(out_positions, out_indices, gpa, .{ at[0], at[1] + 0.6, at[2] + 0.6 }, .{ temple[1] * 0.25, -0.05, -1 }, 4.2, 0.5 * size, 0.25);
            }
        },
        .earring => {
            const size = piece.form.size * piece.scale;
            for ([_]usize{ 234, 454 }) |ear| {
                const at = landmark(ear);
                // A lobe hangs outside the jaw and in front of it, not inside
                // the head: the piece steps away from the centre line first.
                const outward: f32 = if (at[0] < 0) -1.0 else 1.0;
                const hang: [3]f32 = .{ at[0] + outward * 0.7, at[1] - 1.2, at[2] + 0.2 };
                switch (piece.form.shape) {
                    // A stud sits on the lobe and goes no further.
                    0 => try mesh.appendBall(out_positions, out_indices, gpa, hang, 0.5 * size, 8, 10),
                    // A hoop is the ring itself, hanging from the lobe.
                    1 => try mesh.appendTorus(out_positions, out_indices, gpa, .{ hang[0], hang[1] - 0.8 * size, hang[2] }, .{ 0, 0, 1 }, 1.1 * size, 0.14 * size, 18, 6),
                    // A drop is a short chain with a weight on the end.
                    2 => {
                        try mesh.appendTorus(out_positions, out_indices, gpa, hang, .{ 0, 0, 1 }, 0.5 * size, 0.12 * size, 14, 6);
                        try mesh.appendBall(out_positions, out_indices, gpa, .{ hang[0], hang[1] - 1.4 * size, hang[2] }, 0.55 * size, 7, 10);
                    },
                    // A chandelier steps down in three.
                    3 => {
                        for (0..3) |step| {
                            const down = 0.7 * size * @as(f32, @floatFromInt(step + 1));
                            try mesh.appendBall(out_positions, out_indices, gpa, .{ hang[0], hang[1] - down, hang[2] }, (0.5 - @as(f32, @floatFromInt(step)) * 0.12) * size, 7, 9);
                        }
                    },
                    // A cuff climbs the ear rather than hanging from it.
                    else => try mesh.appendTorus(out_positions, out_indices, gpa, .{ hang[0], hang[1] + 1.1 * size, hang[2] }, .{ 1, 0, 0 }, 0.9 * size, 0.18 * size, 16, 6),
                }
            }
        },
        .hat => {
            // A hat rides the skull, not the face: the band circles the head at
            // the brow, centred where the ears put the head's own middle.
            const size = piece.form.size * piece.scale;
            const seat: [3]f32 = .{ 0, head_seat_y, head_seat_z };
            // The band and the crown fit the head whatever size the hat is: what a
            // size changes is how far the brim reaches and how tall the crown stands.
            const band = head_half + 0.5;
            const dome = head_half + 0.4;
            const brim = hat_brim[piece.form.shape] * size;
            switch (piece.form.shape) {
                // A cap: a band round the head, a shallow crown, a peak out front.
                0 => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, seat, .{ 0, 1, 0 }, band, 0.7 * size, 24, 8);
                    try mesh.appendDome(out_positions, out_indices, gpa, .{ seat[0], seat[1] + 0.4 * size, seat[2] }, dome, 5.0 * size, 9, 18);
                    try mesh.appendBlade(out_positions, out_indices, gpa, .{ seat[0], seat[1] - 0.2 * size, seat[2] + band * 0.9 }, .{ 0, 0, 1 }, brim - band, 2.0 * band, 0.6 * size);
                },
                // A beanie hugs the skull and nothing more.
                1 => try mesh.appendDome(out_positions, out_indices, gpa, .{ seat[0], seat[1] - 0.6 * size, seat[2] }, dome + 0.4, 7.6 * size, 10, 18),
                // A fedora: a brim all round and a tall crown over the band.
                2 => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, seat, .{ 0, 1, 0 }, brim, 0.6 * size, 28, 8);
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ seat[0], seat[1] + 1.0 * size, seat[2] }, .{ 0, 1, 0 }, band, 0.7 * size, 24, 8);
                    try mesh.appendDome(out_positions, out_indices, gpa, .{ seat[0], seat[1] + 1.0 * size, seat[2] }, dome, 8.0 * size, 9, 18);
                },
                // A wide brim, where the brim is the hat.
                3 => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, seat, .{ 0, 1, 0 }, brim, 0.5 * size, 32, 8);
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ seat[0], seat[1] + 0.3 * size, seat[2] }, .{ 0, 1, 0 }, (brim + band) * 0.5, 0.5 * size, 28, 8);
                    try mesh.appendDome(out_positions, out_indices, gpa, .{ seat[0], seat[1] + 0.3 * size, seat[2] }, dome, 6.5 * size, 9, 18);
                },
                // A beret sits flat on the skull and off to one side.
                4 => try mesh.appendDome(out_positions, out_indices, gpa, .{ seat[0] + 1.2 * size, seat[1] + 0.6 * size, seat[2] - 0.6 * size }, brim, 3.2 * size, 8, 18),
                // A crown is plates standing off a band.
                5 => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, seat, .{ 0, 1, 0 }, band, 0.9 * size, 24, 8);
                    for (0..8) |point| {
                        const turn = @as(f32, @floatFromInt(point)) / 8.0 * std.math.tau;
                        try mesh.appendBlade(out_positions, out_indices, gpa, .{ @cos(turn) * band, seat[1], seat[2] + @sin(turn) * band }, .{ 0, 1, 0 }, 3.0 * size, 1.4 * size, 0.4 * size);
                    }
                },
                // A bucket falls straight down from the crown.
                6 => {
                    try mesh.appendDome(out_positions, out_indices, gpa, .{ seat[0], seat[1] - 1.6 * size, seat[2] }, dome, 7.4 * size, 9, 18);
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ seat[0], seat[1] - 1.6 * size, seat[2] }, .{ 0, 1, 0 }, brim, 1.4 * size, 26, 8);
                },
                // A visor is the peak and the band, with the crown open.
                else => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, seat, .{ 0, 1, 0 }, band, 0.8 * size, 24, 8);
                    try mesh.appendBlade(out_positions, out_indices, gpa, .{ seat[0], seat[1] - 0.2 * size, seat[2] + band * 0.9 }, .{ 0, 0, 1 }, brim - band, 2.0 * band, 0.6 * size);
                },
            }
        },
        .neckwear => {
            // Something around the neck, in body space: how it sits is what
            // tells a choker from a tie.
            const size = piece.form.size * piece.scale;
            const radius: f32 = switch (piece.form.shape) {
                2 => 0.26,
                5 => 0.40,
                else => 0.34,
            };
            const beads: usize = switch (piece.form.shape) {
                1, 4 => 16,
                else => 22,
            };
            const bead_size: f32 = switch (piece.form.shape) {
                0 => 0.03,
                1 => 0.055,
                2 => 0.05,
                4 => 0.07,
                5 => 0.1,
                else => 0.035,
            };
            if (piece.form.shape != 6) {
                for (0..beads) |bead| {
                    const turn = @as(f32, @floatFromInt(bead)) / @as(f32, @floatFromInt(beads)) * std.math.tau;
                    const centre: [3]f32 = .{ @cos(turn) * radius * size, 0.52 - @abs(@sin(turn)) * 0.06, @sin(turn) * 0.2 * size };
                    try mesh.appendBall(out_positions, out_indices, gpa, centre, bead_size * size, 6, 8);
                }
            }
            switch (piece.form.shape) {
                // A pendant hangs where the strand meets at the front.
                3 => try mesh.appendBall(out_positions, out_indices, gpa, .{ 0, 0.42 * size, 0.2 * size }, 0.08 * size, 7, 10),
                // A scarf falls in two lengths down the chest.
                5 => {
                    for ([_]f32{ -1, 1 }) |side| {
                        try mesh.appendBlade(out_positions, out_indices, gpa, .{ side * 0.1 * size, 0.46, 0.18 * size }, .{ 0, -1, 0 }, 0.14 * size, 0.6 * size, 0.03 * size);
                    }
                },
                // A tie is one length with a knot at the collar.
                6 => {
                    try mesh.appendBall(out_positions, out_indices, gpa, .{ 0, 0.5, 0.2 * size }, 0.06 * size, 6, 8);
                    try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.05 * size, 0.46, 0.2 * size }, .{ 0, -1, 0 }, 0.1 * size, 0.55 * size, 0.03 * size);
                },
                else => {},
            }
        },
        .garment => {
            // A shell around the torso, cut as its own garment says: rings
            // from the shoulders to wherever the hem falls, drawn in at the
            // waist and opened out again by the flare, with a sleeve off each
            // shoulder as long and as wide as the cut asks for.
            const cut = piece.cut orelse Cut{};
            const rings: usize = @intFromFloat(@max(5, @round(cut.hem * 9)));
            for (0..rings) |ring| {
                const along = @as(f32, @floatFromInt(ring)) / @as(f32, @floatFromInt(rings - 1));
                const waisted = cut.close - 0.14 * @sin(along * std.math.pi) * (1 - cut.flare);
                const opened = waisted + cut.flare * along * along * 0.5;
                try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0.45 - along * cut.hem, 0 }, .{ 0, 1, 0 }, opened * piece.scale, 0.06 * piece.scale, 18, 7);
            }
            if (cut.sleeve > 0.05) {
                for ([_]f32{ -1, 1 }) |side| {
                    try mesh.appendHorn(out_positions, out_indices, gpa, .{ side * cut.close * piece.scale, 0.42, 0 }, .{ side * 0.6, -0.8, 0 }, cut.sleeve * piece.scale, cut.sleeve_wide * piece.scale, .{ 0, -0.1, 0 }, 6, 10);
                }
            }
            // The neck opening, as the ring the shell is cut away at.
            try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0.45 + (0.5 - cut.neck) * 0.2, 0 }, .{ 0, 1, 0 }, cut.neck * 0.4 * piece.scale, 0.04 * piece.scale, 16, 6);
        },
        // A hand piece is built around the origin, because the joint it rides
        // is where the engine puts it.
        .band => {
            const size = piece.form.size * piece.scale;
            switch (piece.form.shape) {
                // A watch: the strap and the face it carries.
                0 => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 1.9 * size, 0.35 * size, 20, 8);
                    try mesh.appendBall(out_positions, out_indices, gpa, .{ 0, 0, 1.9 * size }, 0.9 * size, 8, 10);
                },
                // A cuff is wide and solid, a bangle thin and open.
                1 => try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 1.9 * size, 0.9 * size, 20, 8),
                2 => try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 2.1 * size, 0.22 * size, 22, 8),
                // Beads around the joint, each its own.
                3 => {
                    for (0..14) |bead| {
                        const turn = @as(f32, @floatFromInt(bead)) / 14.0 * std.math.tau;
                        try mesh.appendBall(out_positions, out_indices, gpa, .{ @cos(turn) * 1.9 * size, 0, @sin(turn) * 1.9 * size }, 0.42 * size, 6, 8);
                    }
                },
                else => try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 1.9 * size, 0.55 * size, 20, 8),
            }
        },
        .nail => {
            // The cap over the end of a finger, as long and as pointed as the
            // shape it is filed to.
            const size = piece.form.size * piece.scale;
            const length: f32 = switch (piece.form.shape) {
                0 => 1.0,
                1 => 1.6,
                2 => 1.5,
                3 => 2.4,
                else => 2.0,
            };
            const tip: f32 = switch (piece.form.shape) {
                1 => 0.6,
                3 => 0.25,
                4 => 0.75,
                else => 1.0,
            };
            try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0.5, 0 }, .{ 0, 1, 0 }, 1.0 * size, 0.3 * size, 14, 6);
            try mesh.appendHorn(out_positions, out_indices, gpa, .{ 0, 0.5, 0 }, .{ 0, 1, 0.25 }, length * size, 0.34 * size * tip, .{ 0, 0, 0 }, 5, 8);
        },
        // A joint piece is built around the origin too: the joint it names is
        // where the engine puts it, turned along the bone that reaches it.
        .shoe => {
            // The foot ahead of the ankle, a sole under it, and a collar round
            // the ankle as high as this shoe stands.
            const size = piece.form.size * piece.scale;
            const collar: f32 = switch (piece.form.shape) {
                1 => 0.9,
                4 => 0.16,
                else => 0.3,
            };
            try mesh.appendBall(out_positions, out_indices, gpa, .{ 0, -0.22 * size, 0.24 * size }, 0.26 * size, 8, 12);
            try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.22 * size, -0.44 * size, -0.08 * size }, .{ 1, 0, 0.35 }, 0.46 * size, 0.62 * size, 0.1 * size);
            try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 0.22 * size, 0.08 * size * collar / 0.3, 16, 7);
            switch (piece.form.shape) {
                // A boot carries its collar up the shin.
                1 => try mesh.appendHorn(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, collar * size, 0.22 * size, .{ 0, 0, 0 }, 5, 10),
                // A heel stands the ankle off the ground on a post.
                2 => try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.06 * size, -0.78 * size, -0.12 * size }, .{ 0, 1, 0 }, 0.12 * size, 0.34 * size, 0.1 * size),
                // A sandal is straps across an open foot.
                3 => {
                    for ([_]f32{ 0.1, 0.26 }) |along| {
                        try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, -0.26 * size, along * size }, .{ 0, 0, 1 }, 0.2 * size, 0.04 * size, 14, 6);
                    }
                },
                else => {},
            }
        },
        .bag => {
            // A strap over the joint and the bag hanging below it, in the
            // shape this one is carried in.
            const size = piece.form.size * piece.scale;
            switch (piece.form.shape) {
                // A tote: an open box on two handles.
                0 => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, -0.3 * size, 0 }, .{ 0, 0, 1 }, 0.36 * size, 0.05 * size, 18, 6);
                    try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.3 * size, -0.95 * size, 0 }, .{ 1, 0, 0 }, 0.6 * size, 0.6 * size, 0.18 * size);
                },
                // A backpack sits square against the back.
                1 => {
                    try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.32 * size, -0.9 * size, -0.2 * size }, .{ 1, 0, 0 }, 0.64 * size, 0.8 * size, 0.3 * size);
                    for ([_]f32{ -1, 1 }) |side| {
                        try mesh.appendHorn(out_positions, out_indices, gpa, .{ side * 0.24 * size, -0.1 * size, -0.1 * size }, .{ 0, -1, 0.2 }, 0.8 * size, 0.06 * size, .{ 0, 0, 0 }, 5, 8);
                    }
                },
                // A crossbody hangs low on a long strap.
                2 => {
                    try mesh.appendHorn(out_positions, out_indices, gpa, .{ 0, -0.1 * size, 0 }, .{ 0.4, -1, 0 }, 1.0 * size, 0.04 * size, .{ 0, 0, 0 }, 5, 8);
                    try mesh.appendBall(out_positions, out_indices, gpa, .{ 0.3 * size, -1.0 * size, 0.05 * size }, 0.22 * size, 8, 12);
                },
                // A clutch is held, not hung.
                3 => try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.26 * size, -0.5 * size, 0.1 * size }, .{ 1, 0, 0 }, 0.52 * size, 0.26 * size, 0.1 * size),
                // A duffel is a long barrel on a shoulder strap.
                else => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, -0.3 * size, 0 }, .{ 0, 0, 1 }, 0.36 * size, 0.05 * size, 18, 6);
                    try mesh.appendHorn(out_positions, out_indices, gpa, .{ -0.4 * size, -0.8 * size, 0 }, .{ 1, 0, 0 }, 0.8 * size, 0.24 * size, .{ 0, 0, 0 }, 6, 10);
                },
            }
        },
        .device => {
            // A worn device: what it is decides where it sits and what hangs
            // off it.
            // A worn device rides a short bone, so it is built to read at that scale
            // rather than at the scale a shoe gets from an ankle.
            const size = piece.form.size * piece.scale * 2.2;
            switch (piece.form.shape) {
                // An earpiece: a shell with a lead curling off it.
                0 => {
                    try mesh.appendBall(out_positions, out_indices, gpa, .{ 0, 0, 0 }, 0.16 * size, 7, 10);
                    try mesh.appendHorn(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, -0.6, 0.4 }, 0.36 * size, 0.05 * size, .{ 0.1, -0.2, 0 }, 6, 8);
                },
                // A headset carries a band over the head and a boom forward.
                1 => {
                    try mesh.appendBall(out_positions, out_indices, gpa, .{ 0, 0, 0 }, 0.2 * size, 7, 10);
                    try mesh.appendHorn(out_positions, out_indices, gpa, .{ 0, 0.1 * size, 0 }, .{ 0, 1, -0.2 }, 0.5 * size, 0.05 * size, .{ 0, 0, 0 }, 6, 8);
                    try mesh.appendHorn(out_positions, out_indices, gpa, .{ 0, -0.05 * size, 0 }, .{ 0.3, -0.4, 0.9 }, 0.44 * size, 0.04 * size, .{ 0, 0, 0 }, 6, 8);
                },
                // A wrist device is a face on a strap.
                2 => {
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 0.22 * size, 0.05 * size, 18, 7);
                    try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.12 * size, 0, 0.18 * size }, .{ 1, 0, 0 }, 0.24 * size, 0.28 * size, 0.06 * size);
                },
                // An armband wraps the limb it is on.
                3 => try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0, 0 }, .{ 0, 1, 0 }, 0.26 * size, 0.12 * size, 18, 7),
                // A clip holds onto an edge.
                4 => {
                    try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.08 * size, -0.12 * size, 0 }, .{ 0, 1, 0 }, 0.16 * size, 0.24 * size, 0.05 * size);
                    try mesh.appendTorus(out_positions, out_indices, gpa, .{ 0, 0.14 * size, 0 }, .{ 0, 0, 1 }, 0.1 * size, 0.03 * size, 12, 6);
                },
                // A patch lies flat against the skin.
                else => try mesh.appendBlade(out_positions, out_indices, gpa, .{ -0.14 * size, -0.1 * size, 0 }, .{ 1, 0, 0 }, 0.28 * size, 0.2 * size, 0.03 * size),
            }
        },
    }
}

/// The same piece mirrored across the body's centre line, with its triangles
/// turned back the right way out: mirroring alone would leave every face
/// pointing into the mesh.
fn buildMirrored(gpa: std.mem.Allocator, piece: Piece) ![]u8 {
    var out_positions: std.ArrayList(f32) = .empty;
    var out_indices: std.ArrayList(u16) = .empty;
    try buildInto(gpa, piece, &out_positions, &out_indices);
    var at: usize = 0;
    while (at < out_positions.items.len) : (at += 3) out_positions.items[at] = -out_positions.items[at];
    var triangle: usize = 0;
    while (triangle + 2 < out_indices.items.len) : (triangle += 3) {
        const held = out_indices.items[triangle + 1];
        out_indices.items[triangle + 1] = out_indices.items[triangle + 2];
        out_indices.items[triangle + 2] = held;
    }
    return mesh.packFinished(gpa, out_positions.items, out_indices.items, piece.colour, piece.finish, "worn");
}

const hand_pieces = [_]Piece{
    .{ .id = "eyewear-clear", .name = "Clear Frames", .kind = .eyewear, .mount = .face, .colour = .{ 0.2, 0.22, 0.26 } },
    .{ .id = "eyewear-tortoise", .name = "Tortoise Frames", .kind = .eyewear, .mount = .face, .colour = .{ 0.38, 0.24, 0.12 } },
    .{ .id = "eyewear-gold", .name = "Gold Rims", .kind = .eyewear, .mount = .face, .colour = .{ 0.82, 0.68, 0.28 }, .scale = 0.9 },
    .{ .id = "eyewear-sun", .name = "Sun Shades", .kind = .eyewear, .mount = .face, .colour = .{ 0.08, 0.08, 0.1 }, .scale = 1.1 },
    .{ .id = "eyewear-sport", .name = "Sport Visor", .kind = .eyewear, .mount = .face, .colour = .{ 0.1, 0.42, 0.72 }, .scale = 1.15 },
    .{ .id = "earring-stud", .name = "Studs", .kind = .earring, .mount = .face, .colour = .{ 0.86, 0.84, 0.8 }, .scale = 0.5 },
    .{ .id = "earring-drop", .name = "Drops", .kind = .earring, .mount = .face, .colour = .{ 0.84, 0.7, 0.3 } },
    .{ .id = "earring-hoop", .name = "Hoops", .kind = .earring, .mount = .face, .colour = .{ 0.78, 0.76, 0.74 }, .scale = 1.3 },
    .{ .id = "earring-drop-swing", .name = "Swinging Drops", .kind = .earring, .mount = .face, .colour = .{ 0.84, 0.72, 0.36 }, .sway = .{ 7.0, 0.22, 0.45 } },
    .{ .id = "earring-chandelier", .name = "Chandelier Drops", .kind = .earring, .mount = .face, .colour = .{ 0.9, 0.86, 0.72 }, .scale = 1.4, .sway = .{ 5.0, 0.18, 0.6 } },
    .{ .id = "hair-straight-long", .name = "Long Straight", .kind = .hair, .mount = .face, .colour = .{ 0.18, 0.13, 0.11 }, .hair = .{ .length = 16.0, .curl = 0, .kink = 0, .strands = 34, .thickness = 0.2 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-straight-mid", .name = "Straight Shoulder", .kind = .hair, .mount = .face, .colour = .{ 0.26, 0.18, 0.12 }, .hair = .{ .length = 10.0, .curl = 0, .kink = 0, .strands = 32, .thickness = 0.2 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-straight-bob", .name = "Bob", .kind = .hair, .mount = .face, .colour = .{ 0.12, 0.10, 0.10 }, .hair = .{ .length = 6.5, .curl = 0.2, .kink = 0.02, .strands = 34, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-straight-pixie", .name = "Pixie", .kind = .hair, .mount = .face, .colour = .{ 0.30, 0.20, 0.14 }, .hair = .{ .length = 3.2, .curl = 0.3, .kink = 0.05, .strands = 30, .thickness = 0.24 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-wavy-long", .name = "Long Waves", .kind = .hair, .mount = .face, .colour = .{ 0.34, 0.22, 0.14 }, .hair = .{ .length = 15.0, .curl = 1.2, .kink = 0.05, .strands = 30, .thickness = 0.22, .volume = 1.1 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-wavy-mid", .name = "Shoulder Waves", .kind = .hair, .mount = .face, .colour = .{ 0.50, 0.34, 0.18 }, .hair = .{ .length = 10.0, .curl = 1.4, .kink = 0.06, .strands = 30, .thickness = 0.22, .volume = 1.1 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-wavy-beach", .name = "Beach Waves", .kind = .hair, .mount = .face, .colour = .{ 0.62, 0.46, 0.26 }, .hair = .{ .length = 12.0, .curl = 1.0, .kink = 0.07, .strands = 28, .thickness = 0.24, .volume = 1.15 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-curly-long", .name = "Long Curls", .kind = .hair, .mount = .face, .colour = .{ 0.20, 0.12, 0.08 }, .hair = .{ .length = 12.0, .curl = 2.6, .kink = 0.1, .strands = 28, .thickness = 0.26, .volume = 1.2 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-curly-mid", .name = "Curly Shoulder", .kind = .hair, .mount = .face, .colour = .{ 0.30, 0.16, 0.10 }, .hair = .{ .length = 8.0, .curl = 3.0, .kink = 0.12, .strands = 28, .thickness = 0.26, .volume = 1.2 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-curly-short", .name = "Short Curls", .kind = .hair, .mount = .face, .colour = .{ 0.14, 0.10, 0.08 }, .hair = .{ .length = 4.5, .curl = 3.2, .kink = 0.14, .strands = 30, .thickness = 0.28, .volume = 1.2 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-coily-afro", .name = "Afro", .kind = .hair, .mount = .face, .colour = .{ 0.10, 0.08, 0.07 }, .hair = .{ .length = 5.0, .curl = 4.5, .kink = 0.22, .strands = 34, .thickness = 0.3, .volume = 1.35 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-coily-tapered", .name = "Tapered Coils", .kind = .hair, .mount = .face, .colour = .{ 0.12, 0.09, 0.08 }, .hair = .{ .length = 3.4, .curl = 4.2, .kink = 0.2, .strands = 32, .thickness = 0.3, .volume = 1.2 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-coily-high-top", .name = "High Top", .kind = .hair, .mount = .face, .colour = .{ 0.10, 0.08, 0.07 }, .hair = .{ .length = 5.5, .curl = 4.0, .kink = 0.18, .strands = 26, .thickness = 0.32, .volume = 1.1, .gather = .crest }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-coily-twist-out", .name = "Twist Out", .kind = .hair, .mount = .face, .colour = .{ 0.16, 0.11, 0.09 }, .hair = .{ .length = 7.0, .curl = 3.6, .kink = 0.2, .strands = 30, .thickness = 0.3, .volume = 1.3 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-locs-long", .name = "Long Locs", .kind = .hair, .mount = .face, .colour = .{ 0.09, 0.07, 0.06 }, .hair = .{ .length = 15.0, .curl = 0.4, .kink = 0.04, .strands = 20, .thickness = 0.42, .gather = .locs }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-locs-mid", .name = "Shoulder Locs", .kind = .hair, .mount = .face, .colour = .{ 0.12, 0.09, 0.07 }, .hair = .{ .length = 9.0, .curl = 0.4, .kink = 0.04, .strands = 20, .thickness = 0.42, .gather = .locs }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-locs-bun", .name = "Loc Bun", .kind = .hair, .mount = .face, .colour = .{ 0.10, 0.08, 0.06 }, .hair = .{ .length = 6.0, .curl = 0.5, .kink = 0.05, .strands = 18, .thickness = 0.4, .gather = .bun }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-braids-box", .name = "Box Braids", .kind = .hair, .mount = .face, .colour = .{ 0.08, 0.07, 0.07 }, .hair = .{ .length = 14.0, .curl = 0.3, .kink = 0.03, .strands = 22, .thickness = 0.36, .gather = .braids }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-braids-cornrow", .name = "Cornrows", .kind = .hair, .mount = .face, .colour = .{ 0.10, 0.08, 0.07 }, .hair = .{ .length = 7.0, .curl = 0.2, .kink = 0.02, .strands = 14, .thickness = 0.34, .gather = .braids, .back = 0.25 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-braids-fulani", .name = "Fulani Braids", .kind = .hair, .mount = .face, .colour = .{ 0.14, 0.10, 0.08 }, .hair = .{ .length = 12.0, .curl = 0.25, .kink = 0.03, .strands = 18, .thickness = 0.34, .gather = .braids }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-braids-knotless", .name = "Knotless Braids", .kind = .hair, .mount = .face, .colour = .{ 0.10, 0.08, 0.07 }, .hair = .{ .length = 16.0, .curl = 0.3, .kink = 0.03, .strands = 20, .thickness = 0.32, .gather = .braids }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-twists-senegalese", .name = "Senegalese Twists", .kind = .hair, .mount = .face, .colour = .{ 0.12, 0.09, 0.08 }, .hair = .{ .length = 13.0, .curl = 0.9, .kink = 0.05, .strands = 20, .thickness = 0.34, .gather = .braids }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-twists-two-strand", .name = "Two Strand Twists", .kind = .hair, .mount = .face, .colour = .{ 0.16, 0.12, 0.09 }, .hair = .{ .length = 6.0, .curl = 1.4, .kink = 0.08, .strands = 24, .thickness = 0.32 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-bun-high", .name = "High Bun", .kind = .hair, .mount = .face, .colour = .{ 0.22, 0.15, 0.10 }, .hair = .{ .length = 5.0, .curl = 0.3, .kink = 0.03, .strands = 26, .thickness = 0.22, .gather = .bun }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-bun-low", .name = "Low Bun", .kind = .hair, .mount = .face, .colour = .{ 0.30, 0.20, 0.12 }, .hair = .{ .length = 4.5, .curl = 0.3, .kink = 0.03, .strands = 26, .thickness = 0.22, .gather = .bun }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-bun-topknot", .name = "Topknot", .kind = .hair, .mount = .face, .colour = .{ 0.14, 0.10, 0.09 }, .hair = .{ .length = 4.0, .curl = 0.2, .kink = 0.02, .strands = 22, .thickness = 0.24, .gather = .bun }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-ponytail-high", .name = "High Ponytail", .kind = .hair, .mount = .face, .colour = .{ 0.24, 0.16, 0.10 }, .hair = .{ .length = 12.0, .curl = 0.4, .kink = 0.04, .strands = 26, .thickness = 0.24, .gather = .ponytail }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-ponytail-low", .name = "Low Ponytail", .kind = .hair, .mount = .face, .colour = .{ 0.40, 0.28, 0.16 }, .hair = .{ .length = 11.0, .curl = 0.3, .kink = 0.03, .strands = 26, .thickness = 0.24, .gather = .ponytail }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-ponytail-braided", .name = "Braided Ponytail", .kind = .hair, .mount = .face, .colour = .{ 0.12, 0.09, 0.08 }, .hair = .{ .length = 13.0, .curl = 0.6, .kink = 0.05, .strands = 18, .thickness = 0.34, .gather = .ponytail }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-buzz-cut", .name = "Buzz Cut", .kind = .hair, .mount = .face, .colour = .{ 0.16, 0.13, 0.12 }, .hair = .{ .length = 1.0, .curl = 0.2, .kink = 0.02, .strands = 36, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-fade-taper", .name = "Taper Fade", .kind = .hair, .mount = .face, .colour = .{ 0.12, 0.10, 0.10 }, .hair = .{ .length = 2.2, .curl = 0.6, .kink = 0.05, .strands = 30, .thickness = 0.24, .back = 0.18 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-waves-360", .name = "Waves", .kind = .hair, .mount = .face, .colour = .{ 0.10, 0.09, 0.08 }, .hair = .{ .length = 1.4, .curl = 1.6, .kink = 0.06, .strands = 34, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-pompadour", .name = "Pompadour", .kind = .hair, .mount = .face, .colour = .{ 0.18, 0.14, 0.11 }, .hair = .{ .length = 4.6, .curl = 0.5, .kink = 0.05, .strands = 24, .thickness = 0.26, .gather = .crest, .back = 0.1 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-undercut", .name = "Undercut", .kind = .hair, .mount = .face, .colour = .{ 0.20, 0.14, 0.10 }, .hair = .{ .length = 7.0, .curl = 0.4, .kink = 0.04, .strands = 22, .thickness = 0.24, .back = 0.3 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-shag-layered", .name = "Layered Shag", .kind = .hair, .mount = .face, .colour = .{ 0.46, 0.30, 0.16 }, .hair = .{ .length = 9.0, .curl = 1.1, .kink = 0.07, .strands = 30, .thickness = 0.22, .volume = 1.1 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-fringe-blunt", .name = "Blunt Fringe", .kind = .hair, .mount = .face, .colour = .{ 0.14, 0.11, 0.10 }, .hair = .{ .length = 8.0, .curl = 0.2, .kink = 0.02, .strands = 32, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-curtain-part", .name = "Curtain Part", .kind = .hair, .mount = .face, .colour = .{ 0.34, 0.24, 0.14 }, .hair = .{ .length = 7.5, .curl = 0.6, .kink = 0.05, .strands = 28, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-half-up", .name = "Half Up", .kind = .hair, .mount = .face, .colour = .{ 0.28, 0.18, 0.12 }, .hair = .{ .length = 11.0, .curl = 0.8, .kink = 0.05, .strands = 28, .thickness = 0.22, .gather = .ponytail }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-mohawk", .name = "Mohawk", .kind = .hair, .mount = .face, .colour = .{ 0.10, 0.08, 0.09 }, .hair = .{ .length = 6.5, .curl = 0.5, .kink = 0.04, .strands = 16, .thickness = 0.3, .gather = .crest, .back = 0.08 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-silver-long", .name = "Long Silver", .kind = .hair, .mount = .face, .colour = .{ 0.78, 0.76, 0.74 }, .hair = .{ .length = 14.0, .curl = 0.8, .kink = 0.05, .strands = 30, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-receding", .name = "Receding Hairline", .kind = .hair, .mount = .face, .colour = .{ 0.20, 0.16, 0.13 }, .hair = .{ .length = 5.0, .curl = 0.5, .kink = 0.04, .strands = 24, .thickness = 0.24, .back = 0.42 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-hairline-early", .name = "Hairline, Early", .kind = .hair, .mount = .face, .colour = .{ 0.20, 0.16, 0.13 }, .hair = .{ .length = 5.4, .curl = 0.5, .kink = 0.04, .strands = 26, .thickness = 0.24, .back = 0.28 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-hairline-high", .name = "Hairline, High", .kind = .hair, .mount = .face, .colour = .{ 0.24, 0.2, 0.17 }, .hair = .{ .length = 4.4, .curl = 0.5, .kink = 0.04, .strands = 20, .thickness = 0.22, .back = 0.56 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-thinning-crown", .name = "Thinning Crown", .kind = .hair, .mount = .face, .colour = .{ 0.3, 0.27, 0.24 }, .hair = .{ .length = 4.0, .curl = 0.45, .kink = 0.03, .strands = 14, .thickness = 0.18, .back = 0.34 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-thinning", .name = "Thinning", .kind = .hair, .mount = .face, .colour = .{ 0.30, 0.24, 0.20 }, .hair = .{ .length = 4.0, .curl = 0.6, .kink = 0.05, .strands = 16, .thickness = 0.18, .back = 0.2 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-bald-crown", .name = "Bald Crown", .kind = .hair, .mount = .face, .colour = .{ 0.24, 0.20, 0.17 }, .hair = .{ .length = 3.0, .curl = 0.4, .kink = 0.03, .strands = 18, .thickness = 0.22, .back = 0.55 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-peak", .name = "Peaked Hairline", .kind = .hair, .mount = .face, .colour = .{ 0.14, 0.11, 0.10 }, .hair = .{ .length = 7.0, .curl = 0.5, .kink = 0.04, .strands = 28, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-grey-streak", .name = "Grey Streak", .kind = .hair, .mount = .face, .colour = .{ 0.52, 0.50, 0.50 }, .hair = .{ .length = 9.0, .curl = 0.9, .kink = 0.05, .strands = 28, .thickness = 0.22 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "hair-salt-pepper", .name = "Salt and Pepper", .kind = .hair, .mount = .face, .colour = .{ 0.56, 0.54, 0.52 }, .hair = .{ .length = 5.0, .curl = 1.0, .kink = 0.06, .strands = 30, .thickness = 0.24 }, .sway = .{ 5.0, 0.3, 0.5 } },
    .{ .id = "shoe-trainer", .name = "Trainers", .kind = .shoe, .mount = .{ .joints = .{ 27, 28 } }, .colour = .{ 0.9, 0.9, 0.92 } },
    .{ .id = "shoe-boot", .name = "Boots", .kind = .shoe, .mount = .{ .joints = .{ 27, 28 } }, .colour = .{ 0.28, 0.18, 0.12 }, .scale = 1.15 },
    .{ .id = "shoe-sandal", .name = "Sandals", .kind = .shoe, .mount = .{ .joints = .{ 27, 28 } }, .colour = .{ 0.72, 0.56, 0.34 }, .scale = 0.85 },
    .{ .id = "shoe-court", .name = "Court Shoes", .kind = .shoe, .mount = .{ .joints = .{ 27, 28 } }, .colour = .{ 0.12, 0.1, 0.12 }, .scale = 0.9 },
    .{ .id = "bag-shoulder", .name = "Shoulder Bag", .kind = .bag, .mount = .{ .joints = .{ 12, 11 } }, .colour = .{ 0.4, 0.26, 0.2 } },
    .{ .id = "bag-satchel", .name = "Satchel", .kind = .bag, .mount = .{ .joints = .{ 11, 12 } }, .colour = .{ 0.26, 0.3, 0.38 }, .scale = 1.2 },
    .{ .id = "bag-sling", .name = "Sling Bag", .kind = .bag, .mount = .{ .joints = .{ 12, 11 } }, .colour = .{ 0.16, 0.44, 0.42 }, .scale = 0.85, .sway = .{ 5.0, 0.3, 0.3 } },
    .{ .id = "device-hearing-aid", .name = "Hearing Aid", .kind = .device, .mount = .face, .colour = .{ 0.72, 0.68, 0.64 }, .scale = 1.6 },
    .{ .id = "device-earpiece", .name = "Earpiece", .kind = .device, .mount = .face, .colour = .{ 0.16, 0.16, 0.18 }, .scale = 1.4 },
    .{ .id = "device-wrist-monitor", .name = "Wrist Monitor", .kind = .device, .mount = .{ .hand = 0 }, .colour = .{ 0.2, 0.46, 0.6 }, .scale = 1.3 },
    .{ .id = "device-elbow-brace", .name = "Elbow Brace", .kind = .device, .mount = .{ .joints = .{ 13, 14 } }, .colour = .{ 0.34, 0.36, 0.4 }, .scale = 1.5 },
    .{ .id = "device-knee-brace", .name = "Knee Brace", .kind = .device, .mount = .{ .joints = .{ 25, 26 } }, .colour = .{ 0.3, 0.32, 0.36 }, .scale = 1.6 },
    .{ .id = "neck-pendant-swing", .name = "Swinging Pendant", .kind = .neckwear, .mount = .body, .colour = .{ 0.74, 0.62, 0.3 }, .sway = .{ 6.0, 0.25, 0.4 } },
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
    // Overlays: geometry worn over what somebody already has on, which is what
    // a garment is until it is fitted to a measured body.
    .{ .id = "overlay-denim-jacket", .name = "Denim Jacket", .kind = .garment, .mount = .body, .colour = .{ 0.24, 0.32, 0.46 } },
    .{ .id = "overlay-knit-jumper", .name = "Knit Jumper", .kind = .garment, .mount = .body, .colour = .{ 0.62, 0.3, 0.28 } },
    .{ .id = "overlay-field-coat", .name = "Field Coat", .kind = .garment, .mount = .body, .colour = .{ 0.3, 0.34, 0.22 }, .scale = 1.1 },
    .{ .id = "overlay-silk-blouse", .name = "Silk Blouse", .kind = .garment, .mount = .body, .colour = .{ 0.86, 0.8, 0.74 }, .scale = 0.95 },
    .{ .id = "overlay-track-top", .name = "Track Top", .kind = .garment, .mount = .body, .colour = .{ 0.12, 0.16, 0.2 } },
    .{ .id = "overlay-summer-dress", .name = "Summer Dress", .kind = .garment, .mount = .body, .colour = .{ 0.8, 0.6, 0.68 }, .scale = 1.05 },
    // Neckwear: what lies on the skin rather than over it.
    .{ .id = "neck-pearls", .name = "Pearl Strand", .kind = .neckwear, .mount = .body, .colour = .{ 0.94, 0.92, 0.88 } },
    .{ .id = "neck-gold-chain", .name = "Gold Chain", .kind = .neckwear, .mount = .body, .colour = .{ 0.86, 0.72, 0.32 }, .scale = 0.9 },
    .{ .id = "neck-silver-chain", .name = "Silver Chain", .kind = .neckwear, .mount = .body, .colour = .{ 0.82, 0.84, 0.86 }, .scale = 0.9 },
    .{ .id = "neck-choker", .name = "Velvet Choker", .kind = .neckwear, .mount = .body, .colour = .{ 0.26, 0.1, 0.18 }, .scale = 0.8 },
    .{ .id = "neck-pendant", .name = "Stone Pendant", .kind = .neckwear, .mount = .body, .colour = .{ 0.34, 0.56, 0.6 }, .scale = 1.05 },
    .{ .id = "neck-beads", .name = "Wooden Beads", .kind = .neckwear, .mount = .body, .colour = .{ 0.46, 0.3, 0.18 }, .scale = 1.1 },
};

/// A sleeve, by how far down the arm it runs and how wide it hangs there.
const Sleeve = struct { id: []const u8, name: []const u8, length: f32, wide: f32 };

/// A hem, by where it falls and how far it opens out below the waist.
const Hem = struct { id: []const u8, name: []const u8, falls: f32, flare: f32 };

/// A family of clothing: the garment everybody would name it by, and the
/// sleeves and hems it is actually cut in. The catalogue is the cross of the
/// two, because a sleeveless crop and a long-sleeved coat are not one garment.
const Family = struct {
    id: []const u8,
    name: []const u8,
    colour: [3]f32,
    close: f32 = 0.52,
    neck: f32 = 0.45,
    scale: f32 = 1,
    sleeves: []const Sleeve,
    hems: []const Hem,
};

const top_sleeves = [_]Sleeve{
    .{ .id = "sleeveless", .name = "Sleeveless", .length = 0, .wide = 0 },
    .{ .id = "cap", .name = "Cap Sleeve", .length = 0.22, .wide = 0.13 },
    .{ .id = "short", .name = "Short Sleeve", .length = 0.42, .wide = 0.12 },
    .{ .id = "long", .name = "Long Sleeve", .length = 0.8, .wide = 0.1 },
    .{ .id = "bell", .name = "Bell Sleeve", .length = 0.78, .wide = 0.2 },
};

const top_hems = [_]Hem{
    .{ .id = "crop", .name = "Cropped", .falls = 0.6, .flare = 0 },
    .{ .id = "hip", .name = "Hip", .falls = 0.95, .flare = 0.04 },
    .{ .id = "tunic", .name = "Tunic", .falls = 1.25, .flare = 0.1 },
};

const long_hems = [_]Hem{
    .{ .id = "knee", .name = "Knee", .falls = 1.5, .flare = 0.18 },
    .{ .id = "calf", .name = "Calf", .falls = 1.85, .flare = 0.26 },
    .{ .id = "full", .name = "Full Length", .falls = 2.2, .flare = 0.34 },
};

const families = [_]Family{
    .{ .id = "tee", .name = "Tee", .colour = .{ 0.84, 0.84, 0.86 }, .close = 0.5, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "shirt", .name = "Shirt", .colour = .{ 0.7, 0.78, 0.88 }, .neck = 0.52, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "blouse", .name = "Blouse", .colour = .{ 0.9, 0.84, 0.78 }, .close = 0.48, .neck = 0.56, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "jumper", .name = "Jumper", .colour = .{ 0.62, 0.3, 0.28 }, .close = 0.56, .neck = 0.38, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "hoodie", .name = "Hoodie", .colour = .{ 0.3, 0.33, 0.38 }, .close = 0.6, .neck = 0.6, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "jacket", .name = "Jacket", .colour = .{ 0.24, 0.32, 0.46 }, .close = 0.58, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "blazer", .name = "Blazer", .colour = .{ 0.18, 0.2, 0.26 }, .close = 0.55, .neck = 0.6, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "vest", .name = "Vest", .colour = .{ 0.4, 0.36, 0.3 }, .close = 0.5, .neck = 0.5, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "tunic-top", .name = "Tunic", .colour = .{ 0.76, 0.66, 0.44 }, .close = 0.54, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "track-top", .name = "Track Top", .colour = .{ 0.12, 0.16, 0.2 }, .close = 0.54, .sleeves = &top_sleeves, .hems = &top_hems },
    .{ .id = "dress", .name = "Dress", .colour = .{ 0.8, 0.6, 0.68 }, .close = 0.5, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "gown", .name = "Gown", .colour = .{ 0.3, 0.16, 0.32 }, .close = 0.48, .neck = 0.6, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "coat", .name = "Coat", .colour = .{ 0.3, 0.34, 0.22 }, .close = 0.6, .scale = 1.05, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "parka", .name = "Parka", .colour = .{ 0.22, 0.28, 0.3 }, .close = 0.64, .scale = 1.08, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "robe", .name = "Robe", .colour = .{ 0.56, 0.2, 0.22 }, .close = 0.58, .neck = 0.6, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "kaftan", .name = "Kaftan", .colour = .{ 0.86, 0.72, 0.4 }, .close = 0.62, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "wrap-dress", .name = "Wrap Dress", .colour = .{ 0.24, 0.42, 0.44 }, .close = 0.5, .neck = 0.58, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "overall", .name = "Overall", .colour = .{ 0.3, 0.36, 0.5 }, .close = 0.56, .neck = 0.34, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "uniform", .name = "Uniform", .colour = .{ 0.2, 0.3, 0.4 }, .close = 0.54, .neck = 0.5, .sleeves = &top_sleeves, .hems = &long_hems },
    .{ .id = "cloak", .name = "Cloak", .colour = .{ 0.16, 0.18, 0.24 }, .close = 0.66, .scale = 1.1, .sleeves = &top_sleeves, .hems = &long_hems },
};

/// A kind of accessory, the silhouettes it is made in and the sizes it is
/// made at. An accessory is counted by its shape, not its colour: a hoop is
/// not a stud, and the same hoop in brass is the same hoop.
const Accessory = struct {
    id: []const u8,
    name: []const u8,
    kind: Kind,
    mount: Mount,
    colour: [3]f32,
    sway: ?[3]f32 = null,
    finish: mesh.Finish = .{},
    /// The real width of this kind at its regular size, in millimetres; a
    /// piece made larger or smaller carries that size scaled with it.
    size_mm: f32 = 0,
    /// Where that measurement comes from: the published system that governs
    /// how this kind of product is measured and sized, so the number is a
    /// reading rather than an opinion.
    measured_by: []const u8 = "",
    /// What the measurement is of, since a frame is measured across one lens
    /// and a hat around a head.
    measure_of: []const u8 = "",
    shapes: []const Silhouette,
    sizes: []const Sizing,
};

const Sizing = struct { id: []const u8, name: []const u8, size: f32 };

/// One silhouette a kind is made in, by the name a person would call it, and
/// what that one is made of where it differs from the rest of its family.
/// `across` is how wide this shape is drawn, in units of the part it rides, for
/// the kinds whose silhouette sets the width rather than the family.
const Silhouette = struct { id: []const u8, name: []const u8, material: ?mesh.Material = null, across: f32 = 1 };

fn silhouettes(comptime pairs: anytype) []const Silhouette {
    comptime var all: [pairs.len]Silhouette = undefined;
    inline for (pairs, 0..) |pair, i| all[i] = if (pair.len > 3)
        .{ .id = pair[0], .name = pair[1], .material = pair[2], .across = pair[3] }
    else if (pair.len > 2)
        .{ .id = pair[0], .name = pair[1], .material = pair[2] }
    else
        .{ .id = pair[0], .name = pair[1] };
    const held = all;
    return &held;
}

const four_sizes = [_]Sizing{
    .{ .id = "small", .name = "Small", .size = 0.78 },
    .{ .id = "regular", .name = "Regular", .size = 1.0 },
    .{ .id = "large", .name = "Large", .size = 1.22 },
    .{ .id = "oversize", .name = "Oversize", .size = 1.45 },
};

const three_sizes = [_]Sizing{
    .{ .id = "narrow", .name = "Narrow", .size = 0.82 },
    .{ .id = "regular", .name = "Regular", .size = 1.0 },
    .{ .id = "wide", .name = "Wide", .size = 1.25 },
};

const accessories = [_]Accessory{
    .{ .id = "eyewear", .name = "Frames", .kind = .eyewear, .mount = .face, .colour = .{ 0.2, 0.22, 0.26 }, .finish = .{ .metallic = 0.3, .roughness = 0.25 }, .size_mm = 52.0, .measured_by = "ISO 8624", .measure_of = "the boxed lens width of one eye", .shapes = silhouettes(.{ .{ "round", "Round", mesh.Material.steel }, .{ "square", "Square", mesh.Material.plastic }, .{ "cat", "Cat Eye", mesh.Material.plastic }, .{ "aviator", "Aviator", mesh.Material.steel }, .{ "wrap", "Wrap", mesh.Material.plastic }, .{ "oval", "Oval", mesh.Material.steel } }), .sizes = &four_sizes },
    .{ .id = "earring", .name = "Earrings", .kind = .earring, .mount = .face, .colour = .{ 0.86, 0.72, 0.3 }, .sway = .{ 90, 7, 0.5 }, .finish = .{ .metallic = 0.9, .roughness = 0.18 }, .size_mm = 22.0, .measured_by = "measured here", .measure_of = "the drop from the lobe", .shapes = silhouettes(.{ .{ "stud", "Stud", mesh.Material.gold }, .{ "hoop", "Hoop", mesh.Material.gold }, .{ "drop", "Drop", mesh.Material.pearl }, .{ "chandelier", "Chandelier", mesh.Material.silver }, .{ "cuff", "Ear Cuff", mesh.Material.steel } }), .sizes = &four_sizes },
    .{ .id = "hat", .name = "Hat", .kind = .hat, .mount = .face, .colour = .{ 0.24, 0.26, 0.3 }, .finish = .{ .metallic = 0.0, .roughness = 0.85 }, .size_mm = 0, .measured_by = "EN 13402-3", .measure_of = "the brim across, over a head of the standard breadth", .shapes = silhouettes(.{ .{ "cap", "Cap", mesh.Material.cotton, 16.3 }, .{ "beanie", "Beanie", mesh.Material.wool, 16.1 }, .{ "fedora", "Fedora", mesh.Material.wool, 29.0 }, .{ "wide-brim", "Wide Brim", mesh.Material.wool, 38.0 }, .{ "beret", "Beret", mesh.Material.wool, 19.0 }, .{ "crown", "Crown", mesh.Material.gold, 16.3 }, .{ "bucket", "Bucket", mesh.Material.cotton, 21.2 }, .{ "visor", "Visor", mesh.Material.plastic, 16.3 } }), .sizes = &three_sizes },
    .{ .id = "neck", .name = "Neckwear", .kind = .neckwear, .mount = .body, .colour = .{ 0.84, 0.76, 0.46 }, .finish = .{ .metallic = 0.85, .roughness = 0.2 }, .size_mm = 420.0, .measured_by = "measured here", .measure_of = "the chain's own length", .shapes = silhouettes(.{ .{ "chain", "Chain", mesh.Material.gold }, .{ "pearls", "Pearls", mesh.Material.pearl }, .{ "choker", "Choker", mesh.Material.leather }, .{ "pendant", "Pendant", mesh.Material.silver }, .{ "beads", "Beads", mesh.Material.glass }, .{ "scarf", "Scarf", mesh.Material.wool }, .{ "tie", "Tie", mesh.Material.silk } }), .sizes = &four_sizes },
    .{ .id = "band", .name = "Wristwear", .kind = .band, .mount = .{ .hand = 0 }, .colour = .{ 0.7, 0.72, 0.76 }, .finish = .{ .metallic = 0.8, .roughness = 0.22 }, .size_mm = 40.0, .measured_by = "measured here", .measure_of = "the case across", .shapes = silhouettes(.{ .{ "watch", "Watch", mesh.Material.steel }, .{ "cuff", "Cuff", mesh.Material.leather }, .{ "bangle", "Bangle", mesh.Material.gold }, .{ "beaded", "Beaded", mesh.Material.glass }, .{ "wide", "Wide Band", mesh.Material.leather } }), .sizes = &four_sizes },
    .{ .id = "nail", .name = "Nails", .kind = .nail, .mount = .{ .hand = 8 }, .colour = .{ 0.84, 0.3, 0.42 }, .finish = .{ .metallic = 0.2, .roughness = 0.2 }, .size_mm = 14.0, .measured_by = "measured here", .measure_of = "the nail plate across", .shapes = silhouettes(.{ .{ "short", "Short", mesh.Material.plastic }, .{ "almond", "Almond", mesh.Material.plastic }, .{ "square", "Square", mesh.Material.plastic }, .{ "stiletto", "Stiletto", mesh.Material.glass }, .{ "coffin", "Coffin", mesh.Material.glass } }), .sizes = &four_sizes },
    .{ .id = "shoe", .name = "Footwear", .kind = .shoe, .mount = .{ .joints = .{ 27, 28 } }, .colour = .{ 0.2, 0.2, 0.24 }, .finish = .{ .metallic = 0.05, .roughness = 0.5 }, .size_mm = 270.0, .measured_by = "ISO 9407", .measure_of = "foot length", .shapes = silhouettes(.{ .{ "sneaker", "Sneaker", mesh.Material.rubber }, .{ "boot", "Boot", mesh.Material.leather }, .{ "heel", "Heel", mesh.Material.leather }, .{ "sandal", "Sandal", mesh.Material.rubber }, .{ "loafer", "Loafer", mesh.Material.leather } }), .sizes = &four_sizes },
    .{ .id = "bag", .name = "Bag", .kind = .bag, .mount = .{ .joints = .{ 11, 12 } }, .colour = .{ 0.36, 0.26, 0.2 }, .sway = .{ 70, 6, 0.4 }, .finish = .{ .metallic = 0.05, .roughness = 0.55 }, .size_mm = 320.0, .measured_by = "measured here", .measure_of = "the body of the bag across", .shapes = silhouettes(.{ .{ "tote", "Tote", mesh.Material.cotton }, .{ "backpack", "Backpack", mesh.Material.cotton }, .{ "crossbody", "Crossbody", mesh.Material.leather }, .{ "clutch", "Clutch", mesh.Material.silk }, .{ "duffel", "Duffel", mesh.Material.leather } }), .sizes = &four_sizes },
    .{ .id = "device", .name = "Worn Device", .kind = .device, .mount = .{ .joints = .{ 13, 14 } }, .colour = .{ 0.18, 0.2, 0.22 }, .finish = .{ .metallic = 0.4, .roughness = 0.3 }, .size_mm = 45.0, .measured_by = "measured here", .measure_of = "the case across", .shapes = silhouettes(.{ .{ "earpiece", "Earpiece", mesh.Material.plastic }, .{ "headset", "Headset", mesh.Material.plastic }, .{ "wrist", "Wrist Device", mesh.Material.steel }, .{ "armband", "Armband", mesh.Material.rubber }, .{ "clip", "Clip", mesh.Material.steel }, .{ "patch", "Patch", mesh.Material.rubber } }), .sizes = &four_sizes },
};

/// How many pieces the accessory table comes to, which is what the generated
/// array has to be sized by.
const accessory_count = blk: {
    var total: usize = 0;
    for (accessories) |held| total += held.shapes.len * held.sizes.len;
    break :blk total;
};

/// Every accessory in every silhouette and size it is made in.
const worn = blk: {
    @setEvalBranchQuota(400_000);
    var all: [accessory_count]Piece = undefined;
    var at: usize = 0;
    for (accessories) |held| {
        for (held.shapes, 0..) |shape, index| {
            for (held.sizes) |sizing| {
                all[at] = .{
                    .id = held.id ++ "-" ++ shape.id ++ "-" ++ sizing.id,
                    .name = held.name ++ ", " ++ shape.name ++ ", " ++ sizing.name,
                    .kind = held.kind,
                    .mount = held.mount,
                    .colour = held.colour,
                    .sway = held.sway,
                    .form = .{ .shape = @intCast(index), .size = sizing.size },
                    .finish = if (shape.material) |made_of| made_of.finish() else held.finish,
                    .material = shape.material,
                    // A hat is sized by the head it fits, which is a girth; what the engine
                    // draws is a width, and the brim is wider than the head by this shape's own
                    // share. Everything else already states a width.
                    .size_mm = (if (held.kind == .hat) shape.across * unit_mm else held.size_mm) * sizing.size,
                };
                at += 1;
            }
        }
    }
    break :blk all;
};

/// Every family in every sleeve and hem it is cut in, as pieces the catalogue
/// writes beside the hand and face pieces.
const clothing = blk: {
    @setEvalBranchQuota(400_000);
    var all: [families.len * top_sleeves.len * 3]Piece = undefined;
    var at: usize = 0;
    for (families) |family| {
        for (family.sleeves) |sleeve| {
            for (family.hems) |hem| {
                all[at] = .{
                    .id = "clothes-" ++ family.id ++ "-" ++ sleeve.id ++ "-" ++ hem.id,
                    .name = family.name ++ ", " ++ sleeve.name ++ ", " ++ hem.name,
                    .kind = .garment,
                    .mount = .body,
                    .colour = family.colour,
                    .scale = family.scale,
                    .cut = .{
                        .sleeve = sleeve.length,
                        .sleeve_wide = sleeve.wide,
                        .hem = hem.falls,
                        .flare = hem.flare,
                        .close = family.close,
                        .neck = family.neck,
                    },
                };
                at += 1;
            }
        }
    }
    break :blk all;
};

/// Everything the catalogue writes: the pieces worn on a face, a hand or a
/// joint, and every garment the families are cut into.
const pieces = hand_pieces ++ clothing ++ worn;

/// What a garment recolour does: the clothes a person already wears, in another
/// colour, inside the mask that names them.
const Recolour = struct {
    id: []const u8,
    name: []const u8,
    colour: [3]f32,
    channel: []const u8,
    how: Garment = .recolour,
};

/// A body build a host applies to whoever is in frame: the reshape.body bank's
/// own amounts, named so a person picks a shape rather than nine sliders.
const Build = struct {
    id: []const u8,
    name: []const u8,
    body: []const u8,
};

const builds = [_]Build{
    .{ .id = "build-aged-upright", .name = "Aged, Upright", .body = "\"stoop\": 0.45, \"chest_size\": -0.18, \"shoulder_width\": -0.18" },
    .{ .id = "build-aged-stooped", .name = "Aged, Stooped", .body = "\"stoop\": 0.9, \"chest_size\": -0.25, \"shoulder_width\": -0.3, \"height\": -0.2" },
    .{ .id = "build-slender", .name = "Slender", .body = "\"torso_slim\": 0.35, \"waist_slim\": 0.3, \"arm_slim\": 0.3, \"leg_slim\": 0.25" },
    .{ .id = "build-athletic", .name = "Athletic", .body = "\"shoulder_width\": 0.3, \"chest_size\": 0.25, \"waist_slim\": 0.25, \"arm_slim\": -0.1" },
    .{ .id = "build-full", .name = "Full", .body = "\"chest_size\": 0.3, \"waist_slim\": -0.35, \"hip_width\": 0.3, \"arm_slim\": -0.2" },
    .{ .id = "build-curvy", .name = "Curvy", .body = "\"hip_width\": 0.4, \"waist_slim\": 0.3, \"chest_size\": 0.2" },
    .{ .id = "build-stocky", .name = "Stocky", .body = "\"shoulder_width\": 0.3, \"chest_size\": 0.3, \"height\": -0.2, \"leg_length\": -0.2" },
    .{ .id = "build-lean", .name = "Lean", .body = "\"torso_slim\": 0.25, \"arm_slim\": 0.3, \"leg_slim\": 0.3, \"chest_size\": -0.1" },
    .{ .id = "build-tall", .name = "Tall", .body = "\"height\": 0.35, \"leg_length\": 0.3, \"neck_length\": 0.15" },
    .{ .id = "build-short", .name = "Short", .body = "\"height\": -0.35, \"leg_length\": -0.3" },
    .{ .id = "build-broad-shoulder", .name = "Broad Shouldered", .body = "\"shoulder_width\": 0.45, \"chest_size\": 0.2, \"waist_slim\": 0.15" },
    .{ .id = "build-narrow-shoulder", .name = "Narrow Shouldered", .body = "\"shoulder_width\": -0.3, \"chest_size\": -0.1" },
    .{ .id = "build-long-limb", .name = "Long Limbed", .body = "\"leg_length\": 0.35, \"arm_slim\": 0.15, \"neck_length\": 0.2" },
    .{ .id = "build-pear", .name = "Pear", .body = "\"hip_width\": 0.45, \"shoulder_width\": -0.15, \"waist_slim\": 0.2" },
};

/// A whole figure that follows the tracked skeleton: a skinned humanoid whose
/// joints carry the names a retarget reads, so each lands on its own landmark
/// and the body moves the way the person does.
const Avatar = struct {
    id: []const u8,
    name: []const u8,
    figure: mesh.Humanoid,
};

const avatars = [_]Avatar{
    .{ .id = "avatar-slim", .name = "Slim Avatar", .figure = .{ .shoulders = 0.36, .hips = 0.26, .torso = 0.6, .arm = 0.58, .leg = 0.9, .head = 0.231, .thickness = 0.07, .colour = .{ 0.74, 0.58, 0.46 } } },
    .{ .id = "avatar-athletic", .name = "Athletic Avatar", .figure = .{ .shoulders = 0.48, .hips = 0.3, .torso = 0.62, .arm = 0.56, .leg = 0.88, .head = 0.231, .thickness = 0.1, .colour = .{ 0.62, 0.46, 0.34 } } },
    .{ .id = "avatar-full", .name = "Full Avatar", .figure = .{ .shoulders = 0.46, .hips = 0.42, .torso = 0.6, .arm = 0.54, .leg = 0.82, .head = 0.219, .thickness = 0.13, .colour = .{ 0.5, 0.36, 0.28 } } },
    .{ .id = "avatar-tall", .name = "Tall Avatar", .figure = .{ .shoulders = 0.44, .hips = 0.3, .torso = 0.7, .arm = 0.64, .leg = 1.0, .head = 0.262, .thickness = 0.09, .colour = .{ 0.36, 0.26, 0.21 } } },
    .{ .id = "avatar-short", .name = "Short Avatar", .figure = .{ .shoulders = 0.4, .hips = 0.3, .torso = 0.54, .arm = 0.48, .leg = 0.72, .head = 0.194, .thickness = 0.1, .colour = .{ 0.85, 0.7, 0.58 } } },
    .{ .id = "avatar-child", .name = "Child Avatar", .figure = .{ .shoulders = 0.32, .hips = 0.26, .torso = 0.46, .arm = 0.4, .leg = 0.6, .thickness = 0.085, .head = 0.236, .colour = .{ 0.8, 0.64, 0.52 } } },
    .{ .id = "avatar-curvy", .name = "Curvy Avatar", .figure = .{ .shoulders = 0.42, .hips = 0.44, .torso = 0.6, .arm = 0.54, .leg = 0.84, .head = 0.222, .thickness = 0.115, .colour = .{ 0.28, 0.2, 0.17 } } },
    .{ .id = "avatar-broad", .name = "Broad Avatar", .figure = .{ .shoulders = 0.54, .hips = 0.34, .torso = 0.64, .arm = 0.58, .leg = 0.86, .head = 0.231, .thickness = 0.12, .colour = .{ 0.68, 0.52, 0.4 } } },
};

/// An age a host dials on whoever is in frame: the skin filter that deepens or
/// evens what the face already carries, the sculpt that moves with the years,
/// and how far the hair has gone grey.
const AgeLook = struct {
    id: []const u8,
    name: []const u8,
    younger: bool,
    sculpt: []const u8,
    amount: f32,
    /// How far an older look draws the creases a face folds into, and how much
    /// of the skin's own grain it carries. Both zero on a younger look.
    lines: f32 = 0,
    texture: f32 = 0,
    grey: f32,
};

const ages = [_]AgeLook{
    .{ .id = "age-child", .name = "Child", .younger = true, .sculpt = "\"cheek_fullness_l\": 0.16, \"cheek_fullness_r\": 0.16, \"eye_scale\": 0.12, \"nose_scale\": -0.12", .amount = 0.5, .grey = 0.00 },
    .{ .id = "age-teen", .name = "Teen", .younger = true, .sculpt = "\"cheek_fullness_l\": 0.1, \"cheek_fullness_r\": 0.1, \"jaw_slim\": 0.07, \"eye_scale\": 0.06", .amount = 0.60, .grey = 0.00 },
    .{ .id = "age-young-adult", .name = "Young Adult", .younger = true, .sculpt = "\"jaw_v_line\": 0.06, \"cheek_fullness_l\": 0.04, \"cheek_fullness_r\": 0.04", .amount = 0.35, .grey = 0.00 },
    .{ .id = "age-adult", .name = "Adult", .younger = false, .sculpt = "\"cheek_lower_slim\": 0.1", .amount = 0.00, .grey = 0.00 },
    .{ .id = "age-mature", .name = "Mature", .younger = false, .sculpt = "\"cheek_lower_slim\": 0.12, \"jaw_angle\": 0.07, \"jaw_slack\": 0.18, \"brow_height_l\": -0.06, \"brow_height_r\": -0.06", .amount = 0.45, .lines = 0.3, .texture = 0.25, .grey = 0.25 },
    .{ .id = "age-senior", .name = "Senior", .younger = false, .sculpt = "\"jaw_slack\": 0.42, \"cheek_slim_l\": 0.14, \"cheek_slim_r\": 0.14, \"eye_lower\": 0.1, \"lip_size\": -0.08, \"brow_height_l\": -0.1, \"brow_height_r\": -0.1", .amount = 0.70, .lines = 0.6, .texture = 0.5, .grey = 0.55 },
    .{ .id = "age-elder", .name = "Elder", .younger = false, .sculpt = "\"jaw_slack\": 0.7, \"cheek_slim_l\": 0.2, \"cheek_slim_r\": 0.2, \"eye_lower\": 0.14, \"lip_size\": -0.12, \"brow_height_l\": -0.14, \"brow_height_r\": -0.14", .amount = 0.90, .lines = 0.9, .texture = 0.75, .grey = 0.85 },
};

/// A garment that hangs rather than rides: a simulated sheet pinned on the
/// tracked figure, so it drapes and settles instead of holding one shape.
const Drape = struct {
    id: []const u8,
    name: []const u8,
    cloth: []const u8,
};

const drapes = [_]Drape{
    // Each states how stiff its fabric is: a wool cape holds a fold a silk
    // veil does not, and the solver gives by that rather than by one number
    // for every garment.
    .{ .id = "drape-cape", .name = "Cape", .cloth = "\"cols\": 14, \"rows\": 10, \"width\": 1.6, \"height\": 1.3, \"stiffness\": 0.6" },
    .{ .id = "drape-shawl", .name = "Shawl", .cloth = "\"cols\": 12, \"rows\": 8, \"width\": 1.3, \"height\": 0.8, \"stiffness\": 0.35" },
    .{ .id = "drape-skirt", .name = "Skirt", .cloth = "\"cols\": 16, \"rows\": 8, \"width\": 1.2, \"height\": 0.9, \"stiffness\": 0.45, \"from_hip\": true" },
    .{ .id = "drape-scarf", .name = "Scarf", .cloth = "\"cols\": 8, \"rows\": 16, \"width\": 0.4, \"height\": 1.6, \"stiffness\": 0.2" },
    .{ .id = "drape-veil", .name = "Veil", .cloth = "\"cols\": 12, \"rows\": 12, \"width\": 1.0, \"height\": 1.2, \"stiffness\": 0.08" },
    // An under layer states its own thickness, so a drape worn over it rests
    // on it rather than hanging through it.
    .{ .id = "drape-underlayer", .name = "Under Layer", .cloth = "\"cols\": 14, \"rows\": 8, \"width\": 1.3, \"height\": 0.6, \"thickness\": 0.05" },
};

// Every recolour reads the garment mask the person segmenter gives, which every host carries.
// The finer dress mask wants a second model, and an option nobody can turn on is not an option.
const recolours = [_]Recolour{
    .{ .id = "garment-indigo", .name = "Indigo Garment", .colour = .{ 0.18, 0.24, 0.52 }, .channel = "clothes" },
    .{ .id = "garment-crimson", .name = "Crimson Garment", .colour = .{ 0.62, 0.14, 0.2 }, .channel = "clothes" },
    .{ .id = "garment-forest", .name = "Forest Garment", .colour = .{ 0.16, 0.38, 0.24 }, .channel = "clothes" },
    .{ .id = "garment-sand", .name = "Sand Garment", .colour = .{ 0.74, 0.66, 0.48 }, .channel = "clothes" },
    .{ .id = "garment-charcoal", .name = "Charcoal Garment", .colour = .{ 0.16, 0.16, 0.18 }, .channel = "clothes" },
    .{ .id = "garment-ivory", .name = "Ivory Garment", .colour = .{ 0.88, 0.86, 0.8 }, .channel = "clothes" },
    .{ .id = "dress-rose", .name = "Rose Dress", .colour = .{ 0.78, 0.44, 0.52 }, .channel = "clothes" },
    .{ .id = "dress-midnight", .name = "Midnight Dress", .colour = .{ 0.12, 0.14, 0.26 }, .channel = "clothes" },
    // Replacements: the old garment's own pattern leaves the region first, so
    // what is drawn is the new garment rather than the old one tinted.
    .{ .id = "replace-slate-shirt", .name = "Slate Shirt", .colour = .{ 0.28, 0.32, 0.38 }, .channel = "clothes", .how = .replacement },
    .{ .id = "replace-oxblood-jacket", .name = "Oxblood Jacket", .colour = .{ 0.34, 0.12, 0.14 }, .channel = "clothes", .how = .replacement },
    .{ .id = "replace-linen-shirt", .name = "Linen Shirt", .colour = .{ 0.84, 0.8, 0.7 }, .channel = "clothes", .how = .replacement },
    .{ .id = "replace-olive-coat", .name = "Olive Coat", .colour = .{ 0.3, 0.34, 0.2 }, .channel = "clothes", .how = .replacement },
    .{ .id = "replace-ink-dress", .name = "Ink Dress", .colour = .{ 0.14, 0.14, 0.2 }, .channel = "clothes", .how = .replacement },
    .{ .id = "replace-sand-dress", .name = "Sand Dress", .colour = .{ 0.8, 0.72, 0.56 }, .channel = "clothes", .how = .replacement },
};

test "a piece is finished by what it is made of, not by its family" {
    var pearl: ?Piece = null;
    var chain: ?Piece = null;
    var scarf: ?Piece = null;
    for (pieces) |held| {
        if (std.mem.eql(u8, held.id, "neck-pearls-regular")) pearl = held;
        if (std.mem.eql(u8, held.id, "neck-chain-regular")) chain = held;
        if (std.mem.eql(u8, held.id, "neck-scarf-regular")) scarf = held;
    }
    const beads = pearl orelse return error.MissingPiece;
    const links = chain orelse return error.MissingPiece;
    const wool = scarf orelse return error.MissingPiece;
    // One family, three materials: the wool scatters the room, the beads hold
    // it, and only the chain answers as a metal.
    try std.testing.expect(wool.finish.roughness > beads.finish.roughness);
    try std.testing.expect(wool.finish.roughness > links.finish.roughness);
    try std.testing.expect(links.finish.metallic > 0.9);
    try std.testing.expect(wool.finish.metallic < 0.1);
    try std.testing.expect(beads.finish.metallic < 0.1);
}

test "every avatar keeps a person's own proportions" {
    for (avatars) |held| {
        const read = mesh.humanoidProportions(held.figure);
        // A grown figure runs about seven and a half heads tall and a child
        // nearer five; nothing in the catalogue is a doll or a giant.
        try std.testing.expect(read.heads > 4.5);
        try std.testing.expect(read.heads < 9.0);
        // An arm reaches the thigh: between a third and a half of the height.
        try std.testing.expect(read.arm_to_height > 0.3);
        try std.testing.expect(read.arm_to_height < 0.52);
        // The legs are about half a standing figure.
        try std.testing.expect(read.leg_share > 0.4);
        try std.testing.expect(read.leg_share < 0.62);
    }
}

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
        \\| Piece | Rides | Kind | Made of |
        \\|---|---|---|---|
        \\
    );

    for (pieces) |piece| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, piece.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, try std.fmt.allocPrint(gpa, "{s}/assets", .{directory}));

        var document: std.Io.Writer.Allocating = .init(gpa);
        // A piece that knows its own real size says so, which is what a host
        // reads against the measured fit before it claims anything.
        const stated = if (piece.size_mm > 0) try std.fmt.allocPrint(gpa, ", \"size_mm\": {d}", .{piece.size_mm}) else "";
        const anchor = switch (piece.mount) {
            .face => try std.fmt.allocPrint(gpa, "\"anchor\": \"face\"{s}", .{stated}),
            .hand => |joint| try std.fmt.allocPrint(gpa, "\"anchor\": \"hand\", \"hand_joint\": {d}{s}", .{ joint, stated }),
            .body => if (piece.kind == .garment) try std.fmt.allocPrint(gpa, "\"anchor\": \"body\", \"fit\": true{s}", .{stated}) else try std.fmt.allocPrint(gpa, "\"anchor\": \"body\"{s}", .{stated}),
            .joints => |pair| try std.fmt.allocPrint(gpa, "\"anchor\": \"body\", \"body_joint\": {d}{s}", .{ pair[0], stated }),
        };
        const capability = switch (piece.mount) {
            // A face piece asks for segmentation too: hair in front of it is
            // what the strand matte keys back over it.
            .face => "\"face\", \"segmentation\"",
            .hand => "\"hands\"",
            .body, .joints => "\"segmentation\"",
        };
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.wardrobe.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": [{s}],
            \\  "light": {{"direction": [0.0, -0.25, -1.0], "color": [1.0, 0.98, 0.94], "intensity": 0.85, "ambient": 0.3}},
            \\  "parameters": [],
            \\  "nodes": [
            \\
        , .{ piece.id, piece.name, capability });
        const worn_tail: []const u8 = if (piece.mount == .face or piece.mount == .joints) "}},\n" else "}}\n";
        if (piece.sway) |hang| {
            try document.writer.print("    {{\"id\": \"worn\", \"type\": \"model.gltf\", \"inputs\": {{\"frame\": \"camera\"}}, \"params\": {{}}, {s}, \"sway\": {{\"stiffness\": {d}, \"damping\": {d}, \"reach\": {d}{s}", .{ anchor, hang[0], hang[1], hang[2], worn_tail });
        } else {
            try document.writer.print("    {{\"id\": \"worn\", \"type\": \"model.gltf\", \"inputs\": {{\"frame\": \"camera\"}}, \"params\": {{}}, {s}{s}", .{ anchor, worn_tail[1..] });
        }
        if (piece.mount == .face) {
            try document.writer.writeAll("    {\"id\": \"strands\", \"type\": \"occluder.pass\", \"inputs\": {\"frame\": \"worn\"}, \"params\": {}, \"occluder\": {\"expand\": 0.0, \"softness\": 0.03, \"mask\": \"hair_matte\"}}\n");
        }
        if (piece.mount == .joints) {
            try document.writer.print("    {{\"id\": \"worn_other\", \"type\": \"model.gltf\", \"inputs\": {{\"frame\": \"worn\"}}, \"params\": {{}}, \"anchor\": \"body\", \"body_joint\": {d}}}\n", .{piece.mount.joints[1]});
        }
        try document.writer.writeAll(
            \\  ],
            \\  "triggers": []
            \\}
            \\
        );
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;

        const glb = try build(gpa, piece);
        const glb_path = try std.fmt.allocPrint(gpa, "{s}/assets/worn.glb", .{directory});
        if (!try settle(init.io, gpa, glb_path, glb, checking)) drifted += 1;
        if (piece.mount == .joints) {
            // The other side is the same piece mirrored, so a left shoe is a
            // left shoe rather than a second right one.
            const other = try buildMirrored(gpa, piece);
            const other_path = try std.fmt.allocPrint(gpa, "{s}/assets/worn_other.glb", .{directory});
            if (!try settle(init.io, gpa, other_path, other, checking)) drifted += 1;
        }
        try catalogue.writer.print("| `{s}` | {s} | {s} | {s} |\n", .{
            piece.id,
            switch (piece.mount) {
                .face => "the tracked face",
                .hand => |joint| try std.fmt.allocPrint(gpa, "hand joint {d}", .{joint}),
                .body => "the tracked figure",
                .joints => |pair| try std.fmt.allocPrint(gpa, "body joints {d} and {d}", .{ pair[0], pair[1] }),
            },
            @tagName(piece.kind),
            if (piece.material) |made_of| made_of.label() else "as its family",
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
            \\
        , .{ recolour.id, recolour.name });
        // A replacement takes the garment that is there out of the frame
        // first: what is drawn after that is the new garment, not the old one
        // under a colour.
        var over: []const u8 = "camera";
        if (recolour.how == .replacement) {
            try document.writer.print("    {{\"id\": \"clear\", \"type\": \"inpaint.pass\", \"inputs\": {{\"frame\": \"camera\"}}, \"params\": {{}}, \"inpaint\": {{\"mask\": \"{s}\", \"radius\": 0.16, \"coherence\": 1.0}}}},\n", .{recolour.channel});
            over = "clear";
        }
        try document.writer.print(
            "    {{\"id\": \"recolour\", \"type\": \"tint.pass\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"tint\": {{\"color\": [{d}, {d}, {d}], \"opacity\": {d}, \"mask\": \"{s}\", \"blend\": \"normal\", \"finish\": \"matte\"}}}}\n",
            .{ over, recolour.colour[0], recolour.colour[1], recolour.colour[2], @as(f32, if (recolour.how == .replacement) 0.95 else 0.75), recolour.channel },
        );
        try document.writer.writeAll(
            \\  ],
            \\  "triggers": []
            \\}
            \\
        );
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;
        try catalogue.writer.print("| `{s}` | what is already worn | {s} | as what it recolours |\n", .{ recolour.id, @tagName(recolour.how) });
    }

    for (builds) |shape| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, shape.id });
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
            \\    {{"id": "build", "type": "reshape.body", "inputs": {{"frame": "camera"}}, "params": {{}}, "body": {{{s}}}}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ shape.id, shape.name, shape.body });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;
        try catalogue.writer.print("| `{s}` | the tracked figure | build | skin |\n", .{shape.id});
    }

    for (avatars) |avatar| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, avatar.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, try std.fmt.allocPrint(gpa, "{s}/assets", .{directory}));
        var document: std.Io.Writer.Allocating = .init(gpa);
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.wardrobe.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": [],
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "figure", "type": "model.gltf", "inputs": {{"frame": "camera"}}, "params": {{}}, "anchor": "body"}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ avatar.id, avatar.name });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;
        const glb = try mesh.packHumanoid(gpa, avatar.figure, "figure");
        const glb_path = try std.fmt.allocPrint(gpa, "{s}/assets/figure.glb", .{directory});
        if (!try settle(init.io, gpa, glb_path, glb, checking)) drifted += 1;
        try catalogue.writer.print("| `{s}` | the tracked skeleton | avatar | skin |\n", .{avatar.id});
    }

    for (ages) |look| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, look.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, directory);
        var document: std.Io.Writer.Allocating = .init(gpa);
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.wardrobe.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": ["face", "segmentation"],
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "shape", "type": "reshape.bank", "inputs": {{"frame": "camera"}}, "params": {{}}, "reshape": {{{s}}}}},
            \\    {{"id": "skin", "type": "retouch.pass", "inputs": {{"frame": "shape"}}, "params": {{}}, "retouch": {{"mode": "{s}", "amount": {d}, "lines": {d}, "texture": {d}, "mask": "head"}}}},
            \\    {{"id": "silver", "type": "tint.pass", "inputs": {{"frame": "skin"}}, "params": {{}}, "tint": {{"color": [0.82, 0.81, 0.79], "opacity": {d}, "mask": "hair"}}}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ look.id, look.name, look.sculpt, if (look.younger) "youth" else "age", look.amount, look.lines, look.texture, look.grey });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;
        try catalogue.writer.print("| `{s}` | the tracked face | age | skin |\n", .{look.id});
    }

    for (drapes) |drape| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, drape.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, directory);
        var document: std.Io.Writer.Allocating = .init(gpa);
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.wardrobe.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": [],
            \\  "light": {{"direction": [0.2, -0.5, -1.0], "color": [1.0, 0.98, 0.94], "intensity": 0.9, "ambient": 0.35}},
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "sheet", "type": "model.gltf", "inputs": {{"frame": "camera"}}, "params": {{}}, "anchor": "body", "cloth": {{{s}}}}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ drape.id, drape.name, drape.cloth });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;
        try catalogue.writer.print("| `{s}` | the tracked figure | drape | cotton |\n", .{drape.id});
    }

    // Where each kind's stated size comes from. A number with no measuring
    // system behind it is an opinion, and a host reads these against the body
    // part the engine measured.
    try catalogue.writer.writeAll(
        \\
        \\## What a stated size is measured by
        \\
        \\| Kind | At its regular size | What is measured | Measured by |
        \\|---|---|---|---|
        \\
    );
    for (accessories) |held| {
        if (held.size_mm <= 0) continue;
        try catalogue.writer.print("| {s} | {d:.0} mm | {s} | {s} |\n", .{ held.name, held.size_mm, held.measure_of, held.measured_by });
    }

    const catalogue_path = try std.fmt.allocPrint(gpa, "{s}/CATALOGUE.md", .{root});
    if (!try settle(init.io, gpa, catalogue_path, catalogue.writer.buffered(), checking)) drifted += 1;

    if (checking and drifted > 0) {
        std.debug.print("wardrobe_catalogue: {d} file(s) differ from the table; run zig build wardrobe-catalogue\n", .{drifted});
        return 1;
    }
    std.debug.print("wardrobe_catalogue: {s} {d} worn piece(s), {d} garment change(s) and {d} build(s)\n", .{
        if (checking) "checked" else "wrote",
        pieces.len,
        recolours.len,
        builds.len + avatars.len + ages.len + drapes.len,
    });
    return 0;
}

test "a hat rides the skull and never covers the face" {
    const gpa = std.testing.allocator;
    // The brow of the canonical face, and the eye line a hat must stay clear of.
    const eye_line = landmark(159)[1];
    for (worn) |piece| {
        if (piece.kind != .hat) continue;
        var built: std.ArrayList(f32) = .empty;
        defer built.deinit(gpa);
        var order: std.ArrayList(u16) = .empty;
        defer order.deinit(gpa);
        try buildInto(gpa, piece, &built, &order);
        var low: f32 = std.math.floatMax(f32);
        var wide: f32 = 0;
        var near: f32 = std.math.floatMax(f32);
        var far: f32 = -std.math.floatMax(f32);
        var at: usize = 0;
        while (at < built.items.len) : (at += 3) {
            low = @min(low, built.items[at + 1]);
            wide = @max(wide, @abs(built.items[at]));
            near = @min(near, built.items[at + 2]);
            far = @max(far, built.items[at + 2]);
        }
        try std.testing.expect(low > eye_line + 1.0);
        // A hat wraps behind the ears; a peak may still carry its middle forward.
        try std.testing.expect(near < head_seat_z);
        try std.testing.expect(@abs((near + far) * 0.5 - head_seat_z) < 5.0);
        try std.testing.expect(wide > head_half and wide < head_half * 3.5);
    }
}
