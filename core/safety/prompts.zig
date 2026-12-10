//! The declared prompt set for the categories no trained classifier covers.
//!
//! An image-text model answers a category by how close a picture sits to a
//! sentence. The sentences are declared here rather than invented at runtime,
//! because a prompt is the question asked and a question nobody wrote down is
//! a measurement nobody can repeat.
//!
//! Only the text side needs a tokenizer, and it needs it once: the sentences
//! are embedded offline and shipped as a small table, so a device runs the
//! image tower and a dot product and carries no tokenizer at all.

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
