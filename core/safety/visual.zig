//! Turning a visual classifier's raw outputs into observations the evidence
//! rail can aggregate. The mapping from an output to a category is the host's,
//! declared once when the model is attached, because only the host knows what
//! the weights it supplied were trained to say.

const std = @import("std");
const taxonomy = @import("taxonomy.zig");
const evidence = @import("evidence.zig");

/// How many outputs of one classifier may be mapped. A net with more than this
/// many heads maps the ones that matter and leaves the rest unread.
pub const max_outputs = 32;

/// How a net's outputs are turned into scores: a net that already emits
/// probabilities needs neither, one emitting independent logits needs the
/// logistic, and one emitting a single distribution needs the softmax.
pub const Map = enum(u8) {
    direct = 0,
    logistic = 1,
    softmax = 2,
};

/// What a host declares when it attaches a classifier. `category` holds the
/// taxonomy number each output means, and zero marks an output that says the
/// content holds nothing, which is reported as no observation at all rather
/// than as a finding about an absence.
pub const Binding = struct {
    outputs: u32 = 0,
    map: Map = .direct,
    calibration: evidence.Calibration = .raw,
    category: [max_outputs]u16 = @splat(0),

    /// A binding that names no output, or one output past what may be mapped,
    /// cannot produce evidence and is refused rather than half honoured.
    pub fn valid(b: *const Binding) bool {
        if (b.outputs == 0 or b.outputs > max_outputs) return false;
        for (b.category[0..b.outputs]) |id| {
            if (id != 0 and taxonomy.byId(id) == null) return false;
        }
        return true;
    }
};

/// Normalises `scores` in place according to the binding's map. Returns false
/// when the net's own numbers cannot be read as scores at all, in which case
/// nothing is reported rather than a guess being recorded as a measurement.
pub fn normalise(b: *const Binding, scores: []f32) bool {
    for (scores) |v| if (!std.math.isFinite(v)) return false;
    switch (b.map) {
        .direct => for (scores) |v| if (!(v >= 0 and v <= 1)) return false,
        .logistic => for (scores) |*v| {
            v.* = 1.0 / (1.0 + @exp(-v.*));
        },
        .softmax => {
            var top: f32 = -std.math.inf(f32);
            for (scores) |v| top = @max(top, v);
            var total: f32 = 0;
            for (scores) |*v| {
                v.* = @exp(v.* - top);
                total += v.*;
            }
            if (!(total > 0) or !std.math.isFinite(total)) return false;
            for (scores) |*v| v.* /= total;
        },
    }
    return true;
}

/// Writes one observation per mapped output into `analysis`, skipping the
/// outputs the binding declares as an absence. The region and span are the
/// caller's, because the classifier saw whatever the caller fed it.
pub fn observe(
    b: *const Binding,
    scores: []const f32,
    region: evidence.Region,
    start_us: i64,
    end_us: i64,
    model_digest: u64,
    analysis: *evidence.Analysis,
) void {
    const count = @min(@min(b.outputs, scores.len), max_outputs);
    for (0..count) |i| {
        const id = b.category[i];
        if (id == 0) continue;
        analysis.add(.{
            .category = id,
            .score = std.math.clamp(scores[i], 0, 1),
            .calibration = b.calibration,
            .region = region,
            .start_us = start_us,
            .end_us = end_us,
            .model_digest = model_digest,
        });
    }
}

const t = std.testing;

test "a binding is refused unless every output it names is a category" {
    var b: Binding = .{ .outputs = 2 };
    b.category[0] = taxonomy.byName("sexual.explicit").?.id;
    b.category[1] = 0;
    try t.expect(b.valid());
    b.category[1] = 60000;
    try t.expect(!b.valid());
    b.outputs = 0;
    try t.expect(!b.valid());
}

test "a softmax turns logits into a distribution and refuses nonsense" {
    var b: Binding = .{ .outputs = 3, .map = .softmax };
    var scores = [_]f32{ 2, 1, 0 };
    try t.expect(normalise(&b, &scores));
    var total: f32 = 0;
    for (scores) |v| total += v;
    try t.expectApproxEqAbs(@as(f32, 1), total, 0.0001);
    try t.expect(scores[0] > scores[1] and scores[1] > scores[2]);
    var broken = [_]f32{ std.math.nan(f32), 0, 0 };
    try t.expect(!normalise(&b, &broken));
}

test "a direct net claiming a score outside zero to one is not read" {
    var b: Binding = .{ .outputs = 2, .map = .direct };
    var ok = [_]f32{ 0.25, 0.75 };
    try t.expect(normalise(&b, &ok));
    var bad = [_]f32{ 0.25, 7 };
    try t.expect(!normalise(&b, &bad));
}

test "an absence output is reported as no observation rather than a finding" {
    var b: Binding = .{ .outputs = 3, .calibration = .raw };
    const explicit = taxonomy.byName("sexual.explicit").?.id;
    const suggestive = taxonomy.byName("sexual.suggestive").?.id;
    b.category[0] = explicit;
    b.category[1] = 0;
    b.category[2] = suggestive;
    var analysis: evidence.Analysis = .{};
    observe(&b, &.{ 0.9, 0.95, 0.1 }, .{}, 100, 200, 7, &analysis);
    try t.expectEqual(@as(u32, 2), analysis.count);
    try t.expectEqual(explicit, analysis.observations[0].category);
    try t.expectEqual(suggestive, analysis.observations[1].category);
    try t.expectEqual(@as(u64, 7), analysis.observations[0].model_digest);
    try t.expectEqual(@as(i64, 200), analysis.observations[0].end_us);
}

test "a net with more outputs than the binding maps leaves the rest unread" {
    var b: Binding = .{ .outputs = 1 };
    b.category[0] = taxonomy.byName("sexual.explicit").?.id;
    var analysis: evidence.Analysis = .{};
    observe(&b, &.{ 0.5, 0.9, 0.9 }, .{}, 0, 0, 0, &analysis);
    try t.expectEqual(@as(u32, 1), analysis.count);
}
