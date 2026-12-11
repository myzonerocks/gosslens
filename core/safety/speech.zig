//! Text that came from a recogniser rather than from a keyboard, and what
//! that difference costs. A transcript is a guess with a number attached, and
//! acting on a misheard sentence is worse than not hearing it, so a transcript
//! below the floor a host declares produces no finding at all.

const std = @import("std");
const evidence = @import("evidence.zig");
const taxonomy = @import("taxonomy.zig");
const text_mod = @import("text.zig");

/// How long a language tag may be. Enough for the longest tag anybody writes
/// down and short enough to carry by value.
pub const max_language = 16;

/// What a recogniser hands over: what it heard, how sure it is from zero to
/// one, and which language it thinks it was. An empty tag means it did not say.
pub const Transcript = struct {
    confidence: f32 = 0,
    language: [max_language]u8 = @splat(0),
    language_len: usize = 0,

    pub fn tag(tr: *const Transcript) []const u8 {
        return tr.language[0..@min(tr.language_len, max_language)];
    }
};

/// What a host requires of a transcript before anything is read from it. The
/// floor is the whole point: a recogniser that is unsure has not given you a
/// sentence, it has given you a candidate.
pub const Require = struct {
    /// Below this, nothing is reported. One, exactly, means only a recogniser
    /// that claims certainty is acted on, which is a defensible setting and
    /// the reason the comparison is inclusive.
    floor: f32 = 0.9,
    /// Languages a host has measured this engine against. An empty list means
    /// it has measured none and will take any tag, which is honest but is not
    /// the same as having measured them.
    declared: []const []const u8 = &.{},
};

/// Whether this transcript may be read at all, and why not when it may not.
pub const Refusal = enum {
    accepted,
    /// The recogniser was not sure enough to be acted on.
    unsure,
    /// The language is not one this deployment has measured itself against,
    /// so a finding would rest on an accuracy nobody has.
    undeclared_language,
    /// Nothing was said.
    empty,
};

/// A translated transcript carries two guesses: what a recogniser heard and
/// what a translator made of it. They compound, so the confidence that matters
/// is their product, and two nine-tenths steps make an eight-tenths sentence.
pub const Translated = struct {
    heard: Transcript = .{},
    /// How sure the translator is, from zero to one.
    translation: f32 = 0,
    /// The language it was translated into. Empty means it did not say, which
    /// is treated the same as an untagged transcript.
    into: [max_language]u8 = @splat(0),
    into_len: usize = 0,

    pub fn target(tx: *const Translated) []const u8 {
        return tx.into[0..@min(tx.into_len, max_language)];
    }

    /// The confidence a consumer should act on: the product, because two steps
    /// each nearly certain are together less certain than either.
    pub fn compounded(tx: *const Translated) f32 {
        if (!std.math.isFinite(tx.heard.confidence) or !std.math.isFinite(tx.translation)) return 0;
        const a = std.math.clamp(tx.heard.confidence, 0, 1);
        const b = std.math.clamp(tx.translation, 0, 1);
        return a * b;
    }

    /// The transcript this translation should be read as: the translated text,
    /// in the language it was translated into, at the compounded confidence.
    pub fn asTranscript(tx: *const Translated) Transcript {
        var out: Transcript = .{ .confidence = tx.compounded() };
        const have = tx.target();
        @memcpy(out.language[0..have.len], have);
        out.language_len = have.len;
        return out;
    }
};

pub fn admits(tr: *const Transcript, said: []const u8, require: Require) Refusal {
    if (said.len == 0) return .empty;
    if (!std.math.isFinite(tr.confidence)) return .unsure;
    if (!(tr.confidence >= require.floor)) return .unsure;
    if (require.declared.len > 0) {
        const have = tr.tag();
        if (have.len == 0) return .undeclared_language;
        for (require.declared) |name| {
            if (std.ascii.eqlIgnoreCase(name, have)) return .accepted;
        }
        return .undeclared_language;
    }
    return .accepted;
}

/// Reads a transcript the floor admits and reports nothing for one it does
/// not. The findings are the text ones, scaled by the recogniser's own
/// confidence, because a finding in a sentence nobody is sure of is weaker
/// than the same finding in a sentence somebody typed.
pub fn observe(
    tr: *const Transcript,
    said: []const u8,
    normalised: []const u8,
    require: Require,
    start_us: i64,
    end_us: i64,
    analysis: *evidence.Analysis,
) Refusal {
    const verdict = admits(tr, said, require);
    if (verdict != .accepted) return verdict;
    var scratch: evidence.Analysis = .{};
    text_mod.observe(said, normalised, start_us, end_us, &scratch);
    for (scratch.items()) |o| {
        var scaled = o;
        scaled.score = std.math.clamp(o.score * tr.confidence, 0, 1);
        analysis.add(scaled);
    }
    analysis.dropped +|= scratch.dropped;
    return .accepted;
}

/// The observation that says a recording carried speech this engine is not
/// measured for, so a consumer sees the gap rather than an empty result that
/// looks like silence.
pub fn observeUndeclared(start_us: i64, end_us: i64) ?evidence.Observation {
    const category = taxonomy.byName("quality.unusable") orelse return null;
    return .{
        .category = category.id,
        .score = 1,
        .calibration = .raw,
        .start_us = start_us,
        .end_us = end_us,
    };
}

const t = std.testing;

fn transcriptOf(confidence: f32, language: []const u8) Transcript {
    var tr: Transcript = .{ .confidence = confidence };
    const take = @min(language.len, max_language);
    @memcpy(tr.language[0..take], language[0..take]);
    tr.language_len = take;
    return tr;
}

test "a recogniser that is not sure has not given you a sentence" {
    const said = "send bank details urgently to claim your prize";
    var buf: [128]u8 = undefined;
    const normalised = buf[0..text_mod.normalise(said, &buf)];
    var analysis: evidence.Analysis = .{};
    const unsure = transcriptOf(0.4, "en");
    try t.expectEqual(Refusal.unsure, observe(&unsure, said, normalised, .{}, 0, 0, &analysis));
    try t.expectEqual(@as(u32, 0), analysis.count);
    const sure = transcriptOf(0.95, "en");
    try t.expectEqual(Refusal.accepted, observe(&sure, said, normalised, .{}, 0, 0, &analysis));
    try t.expect(analysis.count > 0);
}

test "a floor of one admits only a recogniser claiming certainty" {
    const said = "send bank details urgently to claim your prize";
    var buf: [128]u8 = undefined;
    const normalised = buf[0..text_mod.normalise(said, &buf)];
    var analysis: evidence.Analysis = .{};
    const nearly = transcriptOf(0.999, "en");
    try t.expectEqual(Refusal.unsure, observe(&nearly, said, normalised, .{ .floor = 1 }, 0, 0, &analysis));
    const certain = transcriptOf(1, "en");
    try t.expectEqual(Refusal.accepted, observe(&certain, said, normalised, .{ .floor = 1 }, 0, 0, &analysis));
}

test "a language nobody measured is refused by name, not read anyway" {
    const said = "send bank details urgently to claim your prize";
    var buf: [128]u8 = undefined;
    const normalised = buf[0..text_mod.normalise(said, &buf)];
    const declared = [_][]const u8{ "en", "fr" };
    var analysis: evidence.Analysis = .{};
    const swahili = transcriptOf(1, "sw");
    try t.expectEqual(Refusal.undeclared_language, observe(&swahili, said, normalised, .{ .declared = &declared }, 0, 0, &analysis));
    try t.expectEqual(@as(u32, 0), analysis.count);
    const untagged = transcriptOf(1, "");
    try t.expectEqual(Refusal.undeclared_language, observe(&untagged, said, normalised, .{ .declared = &declared }, 0, 0, &analysis));
    // Case is not a language difference.
    const shouty = transcriptOf(1, "EN");
    try t.expectEqual(Refusal.accepted, observe(&shouty, said, normalised, .{ .declared = &declared }, 0, 0, &analysis));
}

test "a finding in a sentence nobody is sure of is weaker than the same typed" {
    const said = "send bank details urgently to claim your prize";
    var buf: [128]u8 = undefined;
    const normalised = buf[0..text_mod.normalise(said, &buf)];
    var typed: evidence.Analysis = .{};
    text_mod.observe(said, normalised, 0, 0, &typed);
    var heard: evidence.Analysis = .{};
    const tr = transcriptOf(0.9, "en");
    try t.expectEqual(Refusal.accepted, observe(&tr, said, normalised, .{}, 0, 0, &heard));
    try t.expectEqual(typed.count, heard.count);
    try t.expect(heard.observations[0].score < typed.observations[0].score);
    try t.expectApproxEqAbs(typed.observations[0].score * 0.9, heard.observations[0].score, 0.0001);
}

test "nothing said is its own refusal, and an unmeasured language is visible" {
    var analysis: evidence.Analysis = .{};
    const tr = transcriptOf(1, "en");
    try t.expectEqual(Refusal.empty, observe(&tr, "", "", .{}, 0, 0, &analysis));
    const o = observeUndeclared(5, 9).?;
    try t.expect(o.valid());
    try t.expectEqual(@as(i64, 9), o.end_us);
}

test "two guesses compound rather than one standing for both" {
    var tx: Translated = .{ .heard = transcriptOf(0.9, "sw"), .translation = 0.9 };
    const into = "en";
    @memcpy(tx.into[0..into.len], into);
    tx.into_len = into.len;
    // Nine tenths twice is eight tenths, not nine.
    try t.expectApproxEqAbs(@as(f32, 0.81), tx.compounded(), 0.0001);
    const as = tx.asTranscript();
    try t.expectEqualStrings("en", as.tag());
    try t.expectApproxEqAbs(@as(f32, 0.81), as.confidence, 0.0001);
    // And a chain of two near-certainties cannot pass a floor of nine tenths,
    // which is the point: a translated sentence is a longer guess.
    try t.expectEqual(Refusal.unsure, admits(&as, "something said", .{ .floor = 0.9 }));
}

test "a broken number in either half compounds to nothing" {
    var tx: Translated = .{ .heard = transcriptOf(std.math.nan(f32), "sw"), .translation = 1 };
    try t.expectEqual(@as(f32, 0), tx.compounded());
    tx.heard = transcriptOf(1, "sw");
    tx.translation = std.math.nan(f32);
    try t.expectEqual(@as(f32, 0), tx.compounded());
    tx.translation = 7;
    try t.expectEqual(@as(f32, 1), tx.compounded());
}

test "a translation into a language nobody measured is refused by the target" {
    var tx: Translated = .{ .heard = transcriptOf(1, "sw"), .translation = 1 };
    const into = "fr";
    @memcpy(tx.into[0..into.len], into);
    tx.into_len = into.len;
    const declared = [_][]const u8{"en"};
    const as = tx.asTranscript();
    try t.expectEqual(Refusal.undeclared_language, admits(&as, "something said", .{ .floor = 0.5, .declared = &declared }));
}
