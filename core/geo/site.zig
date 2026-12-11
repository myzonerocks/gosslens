//! A place watched over time: one frame stored as the reference for a site, and
//! a later frame of the same site read against it. The stored form is bytes the
//! host keeps, so a comparison spans sessions, devices and months rather than
//! the two consecutive frames a temporal reading sees.

const std = @import("std");
const geo = @import("geo.zig");
const safety = @import("safety");
const quality = safety.quality;
const change = safety.change;
const match = safety.match;
const evidence = safety.evidence;

pub const magic = "GOSSSITE";
pub const version: u16 = 1;

/// How far from the stored point a frame may be taken and still be the same
/// site, and how far its bearing may differ. Both are the caller's: a shoreline
/// read from a boat and a wall read from a doorway have different tolerances.
pub const Place = extern struct {
    lat: f64 = 0,
    lon: f64 = 0,
    radius_m: f32 = 0,
    bearing_deg: f32 = 0,
    bearing_tolerance_deg: f32 = 0,
};

/// Why a comparison was refused. A refusal is the point of this module: two
/// pictures of the same coordinates from different directions are a different
/// view, not a change, and reporting that as change would be an invention.
pub const Refusal = enum(u32) {
    accepted = 0,
    not_this_place = 1,
    not_this_bearing = 2,
    different_view = 3,
    unreadable = 4,
};

/// What changed at a site. `amount` is the whole-frame reading; the worst tile
/// says where. `comparable` is zero when the frame was refused, and then the
/// numbers are unset rather than zero-as-a-reading.
pub const Change = struct {
    amount: f32 = 0,
    changed_tiles: u32 = 0,
    worst: evidence.Region = .{},
    worst_amount: f32 = 0,
    resemblance: f32 = 0,
    elapsed_us: i64 = 0,
    comparable: u32 = 0,
    refusal: Refusal = .accepted,
};

/// What share of the frame may move before this is another picture rather than
/// a change at this site. The share that moved, not how much it moved, is the
/// discriminator: a demolished wall moves a corner, a different wall moves
/// everything.
pub const max_changed_share: f32 = 0.9;

/// A tile has changed when it passes this. The same threshold the temporal
/// reading uses, so a site's history and a session's reading agree.
pub const changed_at: f32 = 0.2;

/// The stored reference: the sampled grid the quality reading already makes,
/// the perceptual hash of the same frame, and the place and time it was taken.
pub const Reference = struct {
    place: Place,
    captured_us: i64,
    hash: u64,
    cells: [quality.grid * quality.grid]u8,
};

pub const bytes = magic.len + 2 + 2 + @sizeOf(Place) + 8 + 8 + quality.grid * quality.grid;

pub const Error = error{ BadMagic, BadVersion, ShortBuffer, Unreadable };

/// Reads the frame as a site reference. Null when the frame has no structure to
/// hash, because a blank reference would later match anything.
pub fn capture(
    place: Place,
    luma: []const u8,
    width: u32,
    height: u32,
    stride: u32,
    captured_us: i64,
) ?Reference {
    var reading: quality.Reading = .{};
    var cells: [quality.grid * quality.grid]u8 = @splat(0);
    if (!quality.read(luma, width, height, stride, &reading, &cells)) return null;
    const h = match.hash(luma, width, height, stride) orelse return null;
    return .{ .place = place, .captured_us = captured_us, .hash = h, .cells = cells };
}

/// Writes a reference as bytes a host can store. Fixed length, little-endian,
/// magic and version first, so a stored reference outlives the build that made
/// it and a foreign blob is refused rather than read as a picture.
pub fn save(ref: *const Reference, out: []u8) Error!usize {
    if (out.len < bytes) return error.ShortBuffer;
    var at: usize = 0;
    @memcpy(out[at..][0..magic.len], magic);
    at += magic.len;
    std.mem.writeInt(u16, out[at..][0..2], version, .little);
    at += 2;
    std.mem.writeInt(u16, out[at..][0..2], 0, .little);
    at += 2;
    const place_bytes = std.mem.asBytes(&ref.place);
    @memcpy(out[at..][0..place_bytes.len], place_bytes);
    at += place_bytes.len;
    std.mem.writeInt(i64, out[at..][0..8], ref.captured_us, .little);
    at += 8;
    std.mem.writeInt(u64, out[at..][0..8], ref.hash, .little);
    at += 8;
    @memcpy(out[at..][0..ref.cells.len], &ref.cells);
    at += ref.cells.len;
    return at;
}

/// Reads bytes back. A blob whose magic or version is not ours is refused: the
/// grid is the whole payload, and misreading its offset would answer with a
/// number rather than an error.
pub fn open(in: []const u8) Error!Reference {
    if (in.len < bytes) return error.ShortBuffer;
    if (!std.mem.eql(u8, in[0..magic.len], magic)) return error.BadMagic;
    var at: usize = magic.len;
    if (std.mem.readInt(u16, in[at..][0..2], .little) != version) return error.BadVersion;
    at += 4;
    var ref: Reference = undefined;
    @memcpy(std.mem.asBytes(&ref.place), in[at..][0..@sizeOf(Place)]);
    at += @sizeOf(Place);
    ref.captured_us = std.mem.readInt(i64, in[at..][0..8], .little);
    at += 8;
    ref.hash = std.mem.readInt(u64, in[at..][0..8], .little);
    at += 8;
    @memcpy(&ref.cells, in[at..][0..ref.cells.len]);
    return ref;
}

/// How far apart two bearings are in degrees, the short way round, so 350 and
/// 10 are twenty apart rather than three hundred and forty.
pub fn bearingGap(a: f32, b: f32) f32 {
    const diff = @abs(@mod(a - b + 540.0, 360.0) - 180.0);
    return diff;
}

/// Whether a frame taken here, now, may be read against this reference, on the
/// caller's declared place and bearing alone. Whether the two frames show the
/// same thing is decided from the grid, in `compare`, because a 64-bit hash
/// moves as far for a local change as for a different scene and so cannot
/// tell the two apart.
pub fn admits(ref: *const Reference, place: Place) Refusal {
    if (ref.place.radius_m > 0) {
        const far = geo.distanceMeters(ref.place.lat, ref.place.lon, place.lat, place.lon);
        if (far > ref.place.radius_m) return .not_this_place;
    }
    if (ref.place.bearing_tolerance_deg > 0) {
        if (bearingGap(ref.place.bearing_deg, place.bearing_deg) > ref.place.bearing_tolerance_deg) return .not_this_bearing;
    }
    return .accepted;
}

/// Reads this frame against a stored reference of the same site.
pub fn compare(
    ref: *const Reference,
    place: Place,
    luma: []const u8,
    width: u32,
    height: u32,
    stride: u32,
    now_us: i64,
    tiles_out: *[change.tiles * change.tiles]change.Tile,
) Change {
    var reading: quality.Reading = .{};
    var cells: [quality.grid * quality.grid]u8 = @splat(0);
    if (!quality.read(luma, width, height, stride, &reading, &cells)) {
        return .{ .refusal = .unreadable };
    }
    const now_hash = match.hash(luma, width, height, stride) orelse {
        return .{ .refusal = .unreadable };
    };
    // Reported, never gating: a consumer weighing two readings can use it, and
    // the engine does not pretend it separates a change from another scene.
    const same_bits: u32 = @popCount(~(ref.hash ^ now_hash));
    const resemblance = @as(f32, @floatFromInt(same_bits)) / @as(f32, @floatFromInt(match.bits));
    const verdict = admits(ref, place);
    if (verdict != .accepted) {
        return .{ .refusal = verdict, .resemblance = resemblance };
    }

    change.tileChange(&ref.cells, &cells, tiles_out);
    var total: f32 = 0;
    for (tiles_out) |t| total += t.mean;
    const cells_count = change.tiles * change.tiles;
    const whole = std.math.clamp(total / @as(f32, @floatFromInt(cells_count)) / 64.0, 0, 1);
    const moved = change.spread(tiles_out, changed_at);
    const share = @as(f32, @floatFromInt(moved)) / @as(f32, @floatFromInt(cells_count));
    if (share >= max_changed_share) {
        return .{ .refusal = .different_view, .resemblance = resemblance };
    }
    const hottest = change.worst(tiles_out, changed_at);
    return .{
        .amount = whole,
        .changed_tiles = moved,
        .worst = if (hottest) |t| t.region else .{},
        .worst_amount = if (hottest) |t| t.amount else 0,
        .resemblance = resemblance,
        .elapsed_us = now_us - ref.captured_us,
        .comparable = 1,
        .refusal = .accepted,
    };
}

test "a reference survives a round trip through its stored form" {
    var ref: Reference = .{
        .place = .{ .lat = 51.5, .lon = -0.12, .radius_m = 25, .bearing_deg = 90, .bearing_tolerance_deg = 15 },
        .captured_us = 1_700_000_000_000_000,
        .hash = 0xdeadbeefcafef00d,
        .cells = @splat(0),
    };
    for (&ref.cells, 0..) |*c, i| c.* = @intCast(i % 251);
    var buf: [bytes]u8 = @splat(0);
    const wrote = try save(&ref, &buf);
    try std.testing.expectEqual(bytes, wrote);
    const back = try open(&buf);
    try std.testing.expectEqual(ref.hash, back.hash);
    try std.testing.expectEqual(ref.captured_us, back.captured_us);
    try std.testing.expectEqual(ref.place.lat, back.place.lat);
    try std.testing.expectEqual(ref.place.bearing_deg, back.place.bearing_deg);
    try std.testing.expect(std.mem.eql(u8, &ref.cells, &back.cells));
}

test "a foreign blob is refused rather than read" {
    var buf: [bytes]u8 = @splat(7);
    try std.testing.expectError(error.BadMagic, open(&buf));
    @memcpy(buf[0..magic.len], magic);
    std.mem.writeInt(u16, buf[magic.len..][0..2], 99, .little);
    try std.testing.expectError(error.BadVersion, open(&buf));
    try std.testing.expectError(error.ShortBuffer, open(buf[0 .. bytes - 1]));
}

test "bearings compare the short way round" {
    try std.testing.expectApproxEqAbs(@as(f32, 20), bearingGap(350, 10), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0), bearingGap(90, 90), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 180), bearingGap(0, 180), 0.01);
}

test "a frame from the wrong place or bearing is refused before it is read" {
    const ref: Reference = .{
        .place = .{ .lat = 51.5, .lon = -0.12, .radius_m = 25, .bearing_deg = 90, .bearing_tolerance_deg = 15 },
        .captured_us = 0,
        .hash = 0,
        .cells = @splat(0),
    };
    // Same spot, same bearing.
    try std.testing.expectEqual(Refusal.accepted, admits(&ref, ref.place));
    // A kilometre away is not this site.
    var far = ref.place;
    far.lat = 51.52;
    try std.testing.expectEqual(Refusal.not_this_place, admits(&ref, far));
    // Here, but facing elsewhere.
    var turned = ref.place;
    turned.bearing_deg = 200;
    try std.testing.expectEqual(Refusal.not_this_bearing, admits(&ref, turned));
}

test "a reference with no declared place admits any location" {
    const ref: Reference = .{ .place = .{}, .captured_us = 0, .hash = 0, .cells = @splat(0) };
    try std.testing.expectEqual(Refusal.accepted, admits(&ref, .{ .lat = 10, .lon = 10 }));
}

test "the hash is reported and never decides comparability" {
    // Two unrelated 64-bit hashes agree on about half their bits by chance, and
    // a local change moves a global hash about as far, so no threshold on it
    // separates a change at this place from a picture of another one.
    const a: u64 = 0x0f0f0f0f0f0f0f0f;
    const b: u64 = 0x0f0f0f0ff0f0f0f0;
    const same: u32 = @popCount(~(a ^ b));
    const resemblance = @as(f32, @floatFromInt(same)) / @as(f32, @floatFromInt(match.bits));
    try std.testing.expect(resemblance > 0.4 and resemblance < 0.6);
}
