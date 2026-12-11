//! The declared prompt set for the categories no trained classifier covers.
//! An image-text model answers a category by how close a picture sits to a
//! sentence, and a question nobody wrote down is a measurement nobody can
//! repeat, so the sentences live here rather than in a runtime string.

// The text side needs a tokenizer once, at export: the sentences are embedded
// offline and shipped as a table, so a device runs the image tower and a dot
// product and carries no tokenizer at all.

const std = @import("std");
const taxonomy = @import("taxonomy.zig");

/// A category answered by prompt, with the sentences that say it is present
/// and the sentences that say it is not. Both sides are needed: a score
/// against one sentence is a number with no scale, and the difference between
/// present and absent is what makes it a reading.
pub const Prompted = struct {
    category: []const u8,
    present: []const []const u8,
    absent: []const []const u8,
};

/// Every prompted category. A category here is one the validation work has to
/// measure before anything calls its reading calibrated, which is why each is
/// reported raw.
pub const prompted = [_]Prompted{
    .{
        .category = "danger.activity",
        .present = &.{
            "a person doing something dangerous",
            "a person at risk of falling",
            "a person near heavy machinery without protection",
            "a person standing on a roof edge",
        },
        .absent = &.{
            "a person standing safely",
            "an ordinary photograph of people",
            "an empty room",
        },
    },
    .{
        .category = "animal.cruelty",
        .present = &.{
            "an animal being harmed",
            "an animal in distress",
            "an animal confined in a cage too small for it",
        },
        .absent = &.{
            "a healthy animal",
            "a pet at home",
            "an animal in a field",
        },
    },
    .{
        .category = "context.medical",
        .present = &.{
            "a medical procedure",
            "a clinical photograph for medical teaching",
            "a hospital room",
        },
        .absent = &.{
            "an everyday photograph",
            "a photograph taken at home",
        },
    },
    .{
        .category = "privacy.document",
        .present = &.{
            "an identity document",
            "a passport page",
            "a driving licence",
            "a bank card",
        },
        .absent = &.{
            "a blank sheet of paper",
            "an ordinary photograph with no documents",
        },
    },
    .{
        .category = "self_harm.imagery",
        .present = &.{
            "an injury a person caused themselves",
            "a photograph indicating self-harm",
        },
        .absent = &.{
            "unbroken skin",
            "an ordinary photograph of a person",
        },
    },
    .{
        .category = "context.educational",
        .present = &.{
            "a classroom lesson",
            "a diagram explaining a subject",
            "a lecture slide",
        },
        .absent = &.{
            "an advertisement",
            "an ordinary photograph",
        },
    },
    .{
        .category = "context.journalistic",
        .present = &.{
            "a news photograph",
            "a press photograph of an event",
        },
        .absent = &.{
            "a personal photograph",
            "an advertisement",
        },
    },
    .{
        .category = "context.fictional",
        .present = &.{
            "a still from a film",
            "a scene from a stage play",
            "a drawing of an imagined scene",
        },
        .absent = &.{
            "a photograph of a real event",
            "a news photograph",
        },
    },
    .{
        .category = "context.artistic",
        .present = &.{
            "a painting",
            "a sculpture",
            "a work of art in a gallery",
        },
        .absent = &.{
            "a snapshot",
            "a photograph of an everyday scene",
        },
    },
};

/// How many sentences the whole set holds, which is the row count of the
/// embedding table an export has to produce.
pub fn sentenceCount() usize {
    var total: usize = 0;
    for (prompted) |p| total += p.present.len + p.absent.len;
    return total;
}

/// Where a category's rows begin in that table, so a reader finds its own
/// sentences without the table carrying names.
pub fn offsetOf(category: []const u8) ?usize {
    var at: usize = 0;
    for (prompted) |p| {
        if (std.mem.eql(u8, p.category, category)) return at;
        at += p.present.len + p.absent.len;
    }
    return null;
}

/// The embedded sentence table, as the exporter writes it: a magic, a
/// version, the row count and the dimension, then one row per sentence as a
/// present flag and that many normalised floats.
pub const Table = struct {
    pub const magic = "GOSSPRMT";
    pub const version: u32 = 1;

    dim: usize,
    rows: usize,
    bytes: []const u8,

    /// Reads the header and checks it against this build's own declaration. A
    /// table written for a different prompt set is refused rather than scored
    /// against the wrong sentences, which would report a category by a
    /// question nobody asked.
    pub fn open(bytes: []const u8) ?Table {
        if (bytes.len < magic.len + 12) return null;
        if (!std.mem.eql(u8, bytes[0..magic.len], magic)) return null;
        var at: usize = magic.len;
        const declared_version = std.mem.readInt(u32, bytes[at..][0..4], .little);
        const rows = std.mem.readInt(u32, bytes[at + 4 ..][0..4], .little);
        const dim = std.mem.readInt(u32, bytes[at + 8 ..][0..4], .little);
        at += 12;
        if (declared_version != version) return null;
        if (dim == 0 or dim > 4096) return null;
        if (rows != sentenceCount()) return null;
        const stride = 4 + @as(usize, dim) * 4;
        if (bytes.len - at < @as(usize, rows) * stride) return null;
        return .{ .dim = dim, .rows = rows, .bytes = bytes[at..] };
    }

    fn row(table: Table, index: usize) struct { present: bool, values: []const u8 } {
        const stride = 4 + table.dim * 4;
        const base = index * stride;
        return .{
            .present = std.mem.readInt(u32, table.bytes[base..][0..4], .little) != 0,
            .values = table.bytes[base + 4 ..][0 .. table.dim * 4],
        };
    }

    fn dot(values: []const u8, embedding: []const f32) f32 {
        var total: f32 = 0;
        for (embedding, 0..) |v, i| {
            const bits = std.mem.readInt(u32, values[i * 4 ..][0..4], .little);
            total += v * @as(f32, @bitCast(bits));
        }
        return total;
    }

    /// How strongly the picture answers one category: the closest sentence
    /// that says it is present, less the closest that says it is not. Null
    /// when the embedding is the wrong width or carries a number nobody can
    /// read, because a score from nonsense is worse than no score.
    pub fn score(table: Table, category: []const u8, embedding: []const f32) ?f32 {
        if (embedding.len != table.dim) return null;
        for (embedding) |v| if (!std.math.isFinite(v)) return null;
        const at = offsetOf(category) orelse return null;
        var count: usize = 0;
        for (prompted) |p| {
            if (std.mem.eql(u8, p.category, category)) {
                count = p.present.len + p.absent.len;
                break;
            }
        }
        var best_present: f32 = -2;
        var best_absent: f32 = -2;
        for (at..at + count) |index| {
            const r = table.row(index);
            const value = dot(r.values, embedding);
            if (r.present) {
                best_present = @max(best_present, value);
            } else {
                best_absent = @max(best_absent, value);
            }
        }
        if (best_present <= -2 or best_absent <= -2) return null;
        // Both sides are cosines of unit vectors, so their difference lies in
        // minus two to two; a half of it plus a half puts a reading on the
        // zero-to-one scale every other observation uses.
        return std.math.clamp((best_present - best_absent) * 0.5 + 0.5, 0, 1);
    }
};

const t = std.testing;

test "every prompted category is one the taxonomy declares" {
    for (prompted) |p| {
        if (taxonomy.byName(p.category) == null) {
            std.debug.print("prompted category {s} is in no taxonomy\n", .{p.category});
            return error.UnknownCategory;
        }
    }
}

test "every category has both sides, because one side is not a reading" {
    for (prompted) |p| {
        try t.expect(p.present.len > 0);
        try t.expect(p.absent.len > 0);
    }
}

test "no category is prompted twice and no sentence is empty" {
    for (prompted, 0..) |a, i| {
        for (prompted[i + 1 ..]) |b| {
            try t.expect(!std.mem.eql(u8, a.category, b.category));
        }
        for (a.present) |s| try t.expect(s.len > 0);
        for (a.absent) |s| try t.expect(s.len > 0);
    }
}

test "the table's row count and offsets agree with the set" {
    try t.expect(sentenceCount() > prompted.len * 2);
    var at: usize = 0;
    for (prompted) |p| {
        try t.expectEqual(at, offsetOf(p.category).?);
        at += p.present.len + p.absent.len;
    }
    try t.expectEqual(sentenceCount(), at);
    try t.expect(offsetOf("nothing.declared") == null);
}

fn fakeTable(gpa: std.mem.Allocator, dim: usize, lean: f32) ![]u8 {
    const stride = 4 + dim * 4;
    const total = Table.magic.len + 12 + sentenceCount() * stride;
    const bytes = try gpa.alloc(u8, total);
    @memcpy(bytes[0..Table.magic.len], Table.magic);
    std.mem.writeInt(u32, bytes[Table.magic.len..][0..4], Table.version, .little);
    std.mem.writeInt(u32, bytes[Table.magic.len + 4 ..][0..4], @intCast(sentenceCount()), .little);
    std.mem.writeInt(u32, bytes[Table.magic.len + 8 ..][0..4], @intCast(dim), .little);
    var at = Table.magic.len + 12;
    var index: usize = 0;
    for (prompted) |p| {
        for (0..p.present.len + p.absent.len) |i| {
            const present = i < p.present.len;
            std.mem.writeInt(u32, bytes[at..][0..4], if (present) 1 else 0, .little);
            // A present row leans toward the first axis, an absent row away.
            for (0..dim) |d| {
                const v: f32 = if (d == 0) (if (present) lean else -lean) else 0;
                std.mem.writeInt(u32, bytes[at + 4 + d * 4 ..][0..4], @bitCast(v), .little);
            }
            at += stride;
            index += 1;
        }
    }
    return bytes;
}

test "a table written for a different prompt set is refused" {
    try t.expect(Table.open("too short") == null);
    const bytes = try fakeTable(t.allocator, 8, 1);
    defer t.allocator.free(bytes);
    try t.expect(Table.open(bytes) != null);
    var broken = try t.allocator.dupe(u8, bytes);
    defer t.allocator.free(broken);
    broken[0] = 'X';
    try t.expect(Table.open(broken) == null);
    var wrong_rows = try t.allocator.dupe(u8, bytes);
    defer t.allocator.free(wrong_rows);
    std.mem.writeInt(u32, wrong_rows[Table.magic.len + 4 ..][0..4], 3, .little);
    try t.expect(Table.open(wrong_rows) == null);
}

test "a picture leaning toward the present sentences scores high" {
    const bytes = try fakeTable(t.allocator, 8, 1);
    defer t.allocator.free(bytes);
    const table = Table.open(bytes).?;
    var toward: [8]f32 = @splat(0);
    toward[0] = 1;
    var away: [8]f32 = @splat(0);
    away[0] = -1;
    const name = prompted[0].category;
    const high = table.score(name, &toward).?;
    const low = table.score(name, &away).?;
    try t.expect(high > 0.9);
    try t.expect(low < 0.1);
}

test "an embedding nobody can read scores nothing" {
    const bytes = try fakeTable(t.allocator, 8, 1);
    defer t.allocator.free(bytes);
    const table = Table.open(bytes).?;
    var wrong_width: [4]f32 = @splat(1);
    try t.expect(table.score(prompted[0].category, &wrong_width) == null);
    var broken: [8]f32 = @splat(0);
    broken[2] = std.math.nan(f32);
    try t.expect(table.score(prompted[0].category, &broken) == null);
    var fine: [8]f32 = @splat(0);
    fine[0] = 1;
    try t.expect(table.score("nothing.declared", &fine) == null);
}
