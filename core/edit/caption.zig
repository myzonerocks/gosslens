//! Caption spans placed on a cut's own clock. A recogniser hands over what it
//! heard against a source clip; the engine decides which cut carries it, where
//! in that cut it lands, and what a reframe left visible. A host draws.

const std = @import("std");
const plan = @import("plan.zig");

const t = std.testing;

/// How long a language tag may be. The same bound the rest of the boundary
/// carries for a tag, repeated here because an edit reads no safety module.
pub const max_language = 16;
pub const max_text = 192;
pub const max_spans = 128;

/// What a recogniser heard against one item's own clock.
pub const Heard = extern struct {
    /// Which item the host added this against, not which cut it lands on.
    item: u32 = 0,
    reserved: u32 = 0,
    start_us: i64 = 0,
    end_us: i64 = 0,
    text: [max_text]u8 = @splat(0),
    text_len: u32 = 0,
    /// Zero to one. A recogniser that is unsure has given a candidate, not a
    /// sentence, so a floor decides whether it is drawn at all.
    confidence: f32 = 0,
    language: [max_language]u8 = @splat(0),
    language_len: u32 = 0,
    /// How sure a translator is, zero to one, and zero where nothing was
    /// translated. It compounds with the recogniser: two nine-tenths steps
    /// make an eight-tenths sentence.
    translation: f32 = 0,

    pub fn said(h: *const Heard) []const u8 {
        return h.text[0..@min(h.text_len, max_text)];
    }

    pub fn tag(h: *const Heard) []const u8 {
        return h.language[0..@min(h.language_len, max_language)];
    }

    /// The confidence that matters once a translation is in the chain.
    pub fn compounded(h: *const Heard) f32 {
        if (h.translation <= 0) return h.confidence;
        return h.confidence * h.translation;
    }
};

/// Where a span sits in the finished reel. Frozen layout.
pub const Span = extern struct {
    /// Index into the plan's cuts.
    cut: u32 = 0,
    reserved: u32 = 0,
    /// On the reel's clock, already carrying the cut's speed, so a host draws
    /// against the same timeline it plays.
    start_us: i64 = 0,
    end_us: i64 = 0,
    text: [max_text]u8 = @splat(0),
    text_len: u32 = 0,
    confidence: f32 = 0,
    language: [max_language]u8 = @splat(0),
    language_len: u32 = 0,
    /// Set where the span was cut short by the cut's end, so a host can draw
    /// a continuation rather than a sentence that stops mid-word.
    clipped: u32 = 0,

    pub fn said(s: *const Span) []const u8 {
        return s.text[0..@min(s.text_len, max_text)];
    }
};

/// What a host requires of a reading before it is drawn. The floor is the
/// whole point, and a language nobody measured is a language nobody measured.
pub const Require = struct {
    floor: f32 = 0.6,
    declared: []const []const u8 = &.{},
};

fn admitted(h: *const Heard, require: Require) bool {
    if (h.text_len == 0) return false;
    if (h.compounded() < require.floor) return false;
    if (require.declared.len == 0) return true;
    const tag = h.tag();
    if (tag.len == 0) return false;
    for (require.declared) |d| {
        if (std.ascii.eqlIgnoreCase(d, tag)) return true;
    }
    return false;
}

/// Maps a moment on an item's clock onto the reel's. A cut's rate ramps, so
/// the average of its two ends is what carries a span; a sentence placed by
/// the start rate alone drifts off the words by the cut's end.
fn onReel(c: *const plan.Cut, at_us: i64) i64 {
    const span_us = c.source_out_us - c.source_in_us;
    if (span_us <= 0) return c.start_us;
    const into = at_us - c.source_in_us;
    const rate = (c.speed_in + c.speed_out) * 0.5;
    const scaled: i64 = if (rate > 0.01)
        @intFromFloat(@as(f32, @floatFromInt(into)) / rate)
    else
        into;
    return c.start_us + scaled;
}

/// Places what was heard onto the cuts that survived the plan. One sentence
/// spoken across a boundary is drawn on both sides, each side marked, because
/// a caption that vanishes at a cut reads as a dropped word.
pub fn place(heard: []const Heard, cuts: []const plan.Cut, require: Require, out: []Span) u32 {
    var n: usize = 0;
    for (cuts, 0..) |c, ci| {
        for (heard) |h| {
            if (n >= out.len) return @intCast(n);
            if (h.item != c.item) continue;
            if (!admitted(&h, require)) continue;
            const from = @max(h.start_us, c.source_in_us);
            const to = @min(h.end_us, c.source_out_us);
            if (to <= from) continue;
            var s = Span{
                .cut = @intCast(ci),
                .start_us = onReel(&c, from),
                .end_us = onReel(&c, to),
                .text_len = @min(h.text_len, max_text),
                .confidence = h.compounded(),
                .language_len = @min(h.language_len, max_language),
                .clipped = if (h.end_us > c.source_out_us or h.start_us < c.source_in_us) 1 else 0,
            };
            s.text = h.text;
            s.language = h.language;
            if (s.end_us > c.end_us) s.end_us = c.end_us;
            out[n] = s;
            n += 1;
        }
    }
    return @intCast(n);
}

fn heardOf(item: u32, start_us: i64, end_us: i64, said: []const u8, confidence: f32) Heard {
    var h = Heard{ .item = item, .start_us = start_us, .end_us = end_us, .confidence = confidence };
    const len = @min(said.len, max_text);
    @memcpy(h.text[0..len], said[0..len]);
    h.text_len = @intCast(len);
    @memcpy(h.language[0..2], "en");
    h.language_len = 2;
    return h;
}

test "a span lands on the cut that drew its moment, on the reel's clock" {
    const cuts = [_]plan.Cut{
        .{ .item = 0, .source_in_us = 0, .source_out_us = 1_000_000, .start_us = 0, .end_us = 1_000_000 },
        .{ .item = 1, .source_in_us = 5_000_000, .source_out_us = 6_000_000, .start_us = 1_000_000, .end_us = 2_000_000 },
    };
    const heard = [_]Heard{
        heardOf(1, 5_200_000, 5_600_000, "the second clip speaks", 0.9),
    };
    var out: [max_spans]Span = undefined;
    const placed = place(&heard, &cuts, .{}, &out);
    try t.expectEqual(@as(u32, 1), placed);
    try t.expectEqual(@as(u32, 1), out[0].cut);
    try t.expectEqual(@as(i64, 1_200_000), out[0].start_us);
    try t.expectEqual(@as(i64, 1_600_000), out[0].end_us);
    try t.expectEqual(@as(u32, 0), out[0].clipped);
    try t.expectEqualStrings("the second clip speaks", out[0].said());
}

test "a sentence cut in half is drawn on both sides and marked" {
    const cuts = [_]plan.Cut{
        .{ .item = 0, .source_in_us = 0, .source_out_us = 500_000, .start_us = 0, .end_us = 500_000 },
        .{ .item = 0, .source_in_us = 500_000, .source_out_us = 900_000, .start_us = 500_000, .end_us = 900_000 },
    };
    const heard = [_]Heard{heardOf(0, 400_000, 700_000, "across the join", 0.95)};
    var out: [max_spans]Span = undefined;
    try t.expectEqual(@as(u32, 2), place(&heard, &cuts, .{}, &out));
    try t.expectEqual(@as(u32, 1), out[0].clipped);
    try t.expectEqual(@as(u32, 1), out[1].clipped);
    try t.expectEqual(@as(i64, 500_000), out[0].end_us);
    try t.expectEqual(@as(i64, 500_000), out[1].start_us);
}

test "an unsure reading and an unmeasured language are not drawn" {
    const cuts = [_]plan.Cut{
        .{ .item = 0, .source_in_us = 0, .source_out_us = 1_000_000, .start_us = 0, .end_us = 1_000_000 },
    };
    const unsure = [_]Heard{heardOf(0, 0, 100_000, "maybe this", 0.2)};
    var out: [max_spans]Span = undefined;
    try t.expectEqual(@as(u32, 0), place(&unsure, &cuts, .{}, &out));

    const sure = [_]Heard{heardOf(0, 0, 100_000, "this for certain", 0.95)};
    try t.expectEqual(@as(u32, 1), place(&sure, &cuts, .{ .declared = &.{"en"} }, &out));
    try t.expectEqual(@as(u32, 0), place(&sure, &cuts, .{ .declared = &.{"fr"} }, &out));
}

test "a translation compounds with what was heard" {
    const cuts = [_]plan.Cut{
        .{ .item = 0, .source_in_us = 0, .source_out_us = 1_000_000, .start_us = 0, .end_us = 1_000_000 },
    };
    var h = heardOf(0, 0, 100_000, "deux fois neuf dixiemes", 0.9);
    h.translation = 0.9;
    try t.expect(@abs(h.compounded() - 0.81) < 0.001);
    var out: [max_spans]Span = undefined;
    try t.expectEqual(@as(u32, 1), place(&.{h}, &cuts, .{ .floor = 0.8 }, &out));
    try t.expectEqual(@as(u32, 0), place(&.{h}, &cuts, .{ .floor = 0.85 }, &out));
}

test "a span carries the frozen layout the boundary carries" {
    try t.expectEqual(@as(usize, 248), @sizeOf(Heard));
    try t.expectEqual(@as(usize, 248), @sizeOf(Span));
}
