//! Turning an audio classifier's outputs into observations. The shape differs
//! from the visual rail on purpose: a sound-event net publishes hundreds of
//! classes and a host wants a handful, scattered across them, so a binding
//! here names an output index per category rather than a contiguous run.

const std = @import("std");
const evidence = @import("evidence.zig");
const taxonomy = @import("taxonomy.zig");

/// How many of a net's outputs may be mapped. A net with five hundred classes
/// maps the ones that matter and leaves the rest unread.
pub const max_mapped = 32;

/// How the outputs are read, the same three ways the visual rail reads them.
pub const Map = enum(u8) {
    direct = 0,
    logistic = 1,
    softmax = 2,
};

/// One mapped output: which index of the net's output carries it, and which
/// category it means. A zero category marks an index a host wants ignored.
pub const Mapping = struct {
    index: u32 = 0,
    category: u16 = 0,
};

pub const Binding = struct {
    mapped: u32 = 0,
    map: Map = .direct,
    calibration: evidence.Calibration = .raw,
    entries: [max_mapped]Mapping = @splat(.{}),

    pub fn valid(b: *const Binding) bool {
        if (b.mapped == 0 or b.mapped > max_mapped) return false;
        for (b.entries[0..b.mapped]) |entry| {
            if (entry.category == 0) continue;
            if (taxonomy.byId(entry.category) == null) return false;
        }
        return true;
    }

    /// The highest output index the binding reads, which is what tells whether
    /// a net is wide enough for it before a single window is fed.
    pub fn widest(b: *const Binding) u32 {
        var top: u32 = 0;
        for (b.entries[0..@min(b.mapped, max_mapped)]) |entry| top = @max(top, entry.index);
        return top;
    }
};

/// Reads the mapped outputs out of a net's whole output vector into
/// observations. A softmax is taken over the whole vector rather than over the
/// mapped subset, because a distribution over part of a net's classes is not a
/// distribution at all.
pub fn observe(
    b: *const Binding,
    outputs: []const f32,
    start_us: i64,
    end_us: i64,
    model_digest: u64,
    scratch: []f32,
    analysis: *evidence.Analysis,
) bool {
    if (outputs.len == 0) return false;
    for (outputs) |v| if (!std.math.isFinite(v)) return false;
    if (b.widest() >= outputs.len) return false;
    var values = outputs;
    switch (b.map) {
        .direct => {
            for (outputs) |v| if (!(v >= 0 and v <= 1)) return false;
        },
        .logistic => {
            if (scratch.len < outputs.len) return false;
            for (outputs, 0..) |v, i| scratch[i] = 1.0 / (1.0 + @exp(-v));
            values = scratch[0..outputs.len];
        },
        .softmax => {
            if (scratch.len < outputs.len) return false;
            var top: f32 = -std.math.inf(f32);
            for (outputs) |v| top = @max(top, v);
            var total: f32 = 0;
            for (outputs, 0..) |v, i| {
                scratch[i] = @exp(v - top);
                total += scratch[i];
            }
            if (!(total > 0) or !std.math.isFinite(total)) return false;
            for (scratch[0..outputs.len]) |*v| v.* /= total;
            values = scratch[0..outputs.len];
        },
    }
    for (b.entries[0..@min(b.mapped, max_mapped)]) |entry| {
        if (entry.category == 0) continue;
        analysis.add(.{
            .category = entry.category,
            .score = std.math.clamp(values[entry.index], 0, 1),
            .calibration = b.calibration,
            .start_us = start_us,
            .end_us = end_us,
            .model_digest = model_digest,
        });
    }
    return true;
}

const t = std.testing;

fn twoCategory() Binding {
    var b: Binding = .{ .mapped = 3 };
    b.entries[0] = .{ .index = 7, .category = taxonomy.byName("audio.distress").?.id };
    b.entries[1] = .{ .index = 2, .category = 0 };
    b.entries[2] = .{ .index = 4, .category = taxonomy.byName("audio.alarm").?.id };
    return b;
}

test "a binding naming a category nobody declared is refused" {
    var b = twoCategory();
    try t.expect(b.valid());
    b.entries[0].category = 60000;
    try t.expect(!b.valid());
    b.mapped = 0;
    try t.expect(!b.valid());
}

test "a net narrower than the binding reads is refused rather than read past" {
    const b = twoCategory();
    try t.expectEqual(@as(u32, 7), b.widest());
    var scratch: [16]f32 = @splat(0);
    var analysis: evidence.Analysis = .{};
    const narrow = [_]f32{ 0, 0, 0, 0, 0 };
    try t.expect(!observe(&b, &narrow, 0, 0, 0, &scratch, &analysis));
    try t.expectEqual(@as(u32, 0), analysis.count);
}

test "scattered outputs land on their own categories and an ignored one does not" {
    const b = twoCategory();
    var scratch: [16]f32 = @splat(0);
    var analysis: evidence.Analysis = .{};
    var outputs: [8]f32 = @splat(0.1);
    outputs[7] = 0.9;
    outputs[4] = 0.4;
    outputs[2] = 0.95;
    try t.expect(observe(&b, &outputs, 100, 200, 5, &scratch, &analysis));
    try t.expectEqual(@as(u32, 2), analysis.count);
    try t.expectEqual(taxonomy.byName("audio.distress").?.id, analysis.observations[0].category);
    try t.expectApproxEqAbs(@as(f32, 0.9), analysis.observations[0].score, 0.0001);
    try t.expectEqual(taxonomy.byName("audio.alarm").?.id, analysis.observations[1].category);
    try t.expectEqual(@as(u64, 5), analysis.observations[0].model_digest);
}

test "a net emitting logits is read as logits, and nonsense is not read at all" {
    var b = twoCategory();
    b.map = .logistic;
    var scratch: [16]f32 = @splat(0);
    var analysis: evidence.Analysis = .{};
    var outputs: [8]f32 = @splat(-4);
    outputs[7] = 4;
    try t.expect(observe(&b, &outputs, 0, 0, 0, &scratch, &analysis));
    try t.expect(analysis.observations[0].score > 0.9);
    try t.expect(analysis.observations[1].score < 0.1);

    var broken: [8]f32 = @splat(0);
    broken[3] = std.math.nan(f32);
    var second: evidence.Analysis = .{};
    try t.expect(!observe(&b, &broken, 0, 0, 0, &scratch, &second));

    b.map = .direct;
    var out_of_range: [8]f32 = @splat(0.5);
    out_of_range[1] = 7;
    var third: evidence.Analysis = .{};
    try t.expect(!observe(&b, &out_of_range, 0, 0, 0, &scratch, &third));
}

test "a softmax covers the whole vector, not the mapped part of it" {
    var b = twoCategory();
    b.map = .softmax;
    var scratch: [16]f32 = @splat(0);
    var analysis: evidence.Analysis = .{};
    var outputs: [8]f32 = @splat(0);
    outputs[7] = 10;
    try t.expect(observe(&b, &outputs, 0, 0, 0, &scratch, &analysis));
    // The distress class takes nearly all the mass; the alarm class takes
    // almost none, which is only true if the whole vector normalised.
    try t.expect(analysis.observations[0].score > 0.9);
    try t.expect(analysis.observations[1].score < 0.05);
}
