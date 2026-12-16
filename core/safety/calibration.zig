//! Which readings may call themselves calibrated: the list of measurements,
//! and the gate that holds a claim to it. One category has a row; every other
//! reading is raw, and a binding claiming otherwise is refused.

const std = @import("std");
const taxonomy = @import("taxonomy.zig");

/// One measurement: a category, the language it was measured in, the corpus it
/// was measured against, and what the measurement found at the threshold it
/// was taken at. A row without a corpus digest is not a measurement, it is a
/// claim, which is why the field has no default.
pub const Row = struct {
    category: u16,
    /// Which net was measured. A measurement is of a model on a corpus, not of
    /// a category in the abstract, so two nets may each carry their own row.
    model: []const u8,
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

/// Every measurement this build rests on, each naming the net and the corpus.
/// A row exists only where the curve reaches a point a consumer can use: nine
/// of ten positives found while fewer than one negative in twenty is called
/// positive. The curves, including the weak ones, are in docs/VALIDATION.md.
pub const rows = [_]Row{
    .{
        .category = 50, // hazard.fire
        .model = "fire_vit",
        .corpus_sha256 = "f24cc590c6c1849331e591464fefa8699992c886bcb62dfba37f55c47fa02c9f",
        // Its curve crosses at 0.55, where it calls one negative in eighteen
        // positive. The row is the first point on the same curve that meets
        // the rule below instead.
        .threshold = 0.70,
        .recall = 0.9300,
        .false_positive = 0.0480,
    },
    .{
        .category = 50, // hazard.fire, this project's own head
        .model = "content_classifier",
        .corpus_sha256 = "880f4fe78dd39d91c76483ff02e0f1ff6b355ba9803ea6e0c069e263023cbf36",
        .threshold = 0.30,
        .recall = 0.9577,
        .false_positive = 0.0301,
    },
    .{
        .category = 30, // regulated.alcohol
        .model = "content_classifier",
        .corpus_sha256 = "880f4fe78dd39d91c76483ff02e0f1ff6b355ba9803ea6e0c069e263023cbf36",
        .threshold = 0.40,
        .recall = 0.9774,
        .false_positive = 0.0319,
    },
    .{
        .category = 13, // violence.weapon, measured on knives
        .model = "content_classifier",
        .corpus_sha256 = "880f4fe78dd39d91c76483ff02e0f1ff6b355ba9803ea6e0c069e263023cbf36",
        .threshold = 0.45,
        .recall = 0.9620,
        .false_positive = 0.0347,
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

/// The measurement behind a claim by one named net, where a category carries
/// a row for more than one.
pub fn rowForModel(category: u16, language: []const u8, model: []const u8) ?Row {
    for (rows) |row| {
        if (row.category != category) continue;
        if (!std.mem.eql(u8, row.model, model)) continue;
        if (row.language.len == 0 or std.ascii.eqlIgnoreCase(row.language, language)) return row;
    }
    return null;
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
    // Two nets measured fire, and each row names its own.
    try t.expect(rowForModel(fire, "", "content_classifier").?.threshold == 0.30);
    try t.expect(rowForModel(fire, "", "fire_vit").?.threshold == 0.70);
    try t.expect(rowForModel(fire, "", "nothing_measured") == null);

    // Everything the measurement did not reach stays raw, the smoke the same
    // net names an output for and never uses included.
    const measured_ids = [_]u16{ 50, 30, 13 };
    for (taxonomy.categories) |c| {
        var carried = false;
        for (measured_ids) |id| {
            if (c.id == id) carried = true;
        }
        if (carried) continue;
        try t.expect(!allows(c.id, ""));
        try t.expect(!allows(c.id, "en"));
        try t.expect(rowFor(c.id, "en") == null);
    }
}

test "every row has an operating point a consumer can use" {
    // The rule the list states: a row exists only where the curve reaches at
    // least nine of ten positives found while calling fewer than one in twenty
    // negatives positive. A weak curve is published and stays raw.
    for (rows) |row| {
        try t.expect(row.recall >= 0.9);
        try t.expect(row.false_positive < 0.05);
        try t.expect(row.model.len > 0);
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
        .model = "a test's own net",
        .corpus_sha256 = "0000000000000000000000000000000000000000000000000000000000000000",
        .threshold = 0.5,
        .recall = 0.8,
        .false_positive = 0.05,
    };
    const sentence: Row = .{
        .category = 80,
        .model = "a test's own net",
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
