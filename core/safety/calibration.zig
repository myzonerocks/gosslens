//! Which readings may call themselves calibrated: the list of measurements,
//! and the gate that holds a claim to it. The list is empty, which is the
//! honest state today and is recorded rather than hidden, so every reading is
//! raw and a binding claiming otherwise is refused.

const std = @import("std");
const taxonomy = @import("taxonomy.zig");

/// One measurement: a category, the language it was measured in, the corpus it
/// was measured against, and what the measurement found at the threshold it
/// was taken at. A row without a corpus digest is not a measurement, it is a
/// claim, which is why the field has no default.
pub const Row = struct {
    category: u16,
    /// An empty language means the measurement does not depend on one, which
    /// is true of a picture and false of a sentence.
    language: []const u8 = "",
    corpus_sha256: []const u8,
    threshold: f32,
    /// The share of annotated positives found at that threshold, and the share
    /// of negatives called positive. Both are needed: one of them alone can be
    /// made to look like anything.
    recall: f32,
    false_positive: f32,
};

/// Every measurement this build rests on. One row: fire, whose curve is in
/// docs/VALIDATION.md. Seventy-one positives is above the floor and still a
/// small number, so the interval around those rates is wide and the row says
/// what it measured rather than what it proves.

// Everything else is raw, the smoke category included: the same net names an
// output for smoke and never uses it.
pub const rows = [_]Row{
    .{
        .category = 50, // hazard.fire
        .corpus_sha256 = "f24cc590c6c1849331e591464fefa8699992c886bcb62dfba37f55c47fa02c9f",
        .threshold = 0.55,
        .recall = 0.9437,
        .false_positive = 0.0548,
    },
};

/// Whether a reading of this category in this language may call itself
/// calibrated. No row, no claim.
pub fn allows(category: u16, language: []const u8) bool {
    for (rows) |row| {
        if (row.category != category) continue;
        if (row.language.len == 0) return true;
        if (std.ascii.eqlIgnoreCase(row.language, language)) return true;
    }
    return false;
}

/// The measurement behind a claim, for a consumer that wants to see what the
/// number rests on rather than take the word calibrated on trust.
pub fn rowFor(category: u16, language: []const u8) ?Row {
    for (rows) |row| {
        if (row.category != category) continue;
        if (row.language.len == 0 or std.ascii.eqlIgnoreCase(row.language, language)) return row;
    }
    return null;
}

const t = std.testing;

test "a category is calibrated only where a row measured it" {
    const fire = taxonomy.byName("hazard.fire").?.id;
    try t.expect(allows(fire, ""));
    try t.expect(allows(fire, "en"));
    const measured = rowFor(fire, "").?;
    try t.expect(measured.recall > 0.9);
    try t.expect(measured.false_positive < 0.1);
    // Everything else, including the smoke the same net names an output for
    // and never uses, is raw.
    for (taxonomy.categories) |c| {
        if (c.id == fire) continue;
        try t.expect(!allows(c.id, ""));
        try t.expect(!allows(c.id, "en"));
        try t.expect(rowFor(c.id, "en") == null);
    }
}

test "every row names a category and carries both halves of its measurement" {
    for (rows) |row| {
        try t.expect(taxonomy.byId(row.category) != null);
        try t.expect(row.corpus_sha256.len == 64);
        try t.expect(row.threshold >= 0 and row.threshold <= 1);
        try t.expect(row.recall >= 0 and row.recall <= 1);
        try t.expect(row.false_positive >= 0 and row.false_positive <= 1);
    }
}

test "a language-free row answers for every language, a tagged one for its own" {
    const picture: Row = .{
        .category = 1,
        .corpus_sha256 = "0000000000000000000000000000000000000000000000000000000000000000",
        .threshold = 0.5,
        .recall = 0.8,
        .false_positive = 0.05,
    };
    const sentence: Row = .{
        .category = 80,
        .language = "en",
        .corpus_sha256 = "1111111111111111111111111111111111111111111111111111111111111111",
        .threshold = 0.5,
        .recall = 0.7,
        .false_positive = 0.1,
    };
    const table = [_]Row{ picture, sentence };
    // The same rule the public helpers use, over a table a test can own.
    const check = struct {
        fn allows(list: []const Row, category: u16, language: []const u8) bool {
            for (list) |row| {
                if (row.category != category) continue;
                if (row.language.len == 0) return true;
                if (std.ascii.eqlIgnoreCase(row.language, language)) return true;
            }
            return false;
        }
    };
    try t.expect(check.allows(&table, 1, ""));
    try t.expect(check.allows(&table, 1, "sw"));
    try t.expect(check.allows(&table, 80, "EN"));
    try t.expect(!check.allows(&table, 80, "sw"));
    try t.expect(!check.allows(&table, 2, "en"));
}
