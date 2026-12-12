//! The automatic edit itself: media, a music grid and a template go in, an
//! ordered list of cuts comes out, every boundary on a beat. A pure function
//! of its inputs and its seed, so the same selection always cuts the same way
//! and a caller can switch templates without re-analysing anything.

const std = @import("std");
const beat = @import("beat.zig");
const shot = @import("shot.zig");
const vibe = @import("vibe.zig");
const template = @import("template.zig");

const Template = template.Template;
const Transition = template.Transition;
const PhotoMotion = template.PhotoMotion;

/// The most cuts one plan holds. Past this a reel is a film, not a montage.
pub const max_cuts = 64;

pub const ItemKind = enum(u32) { photo = 0, clip = 1 };

/// One piece of media the planner can place. A photo leaves the source range
/// empty; a clip gives the stretch worth using and where its best moment sits.
/// Frozen layout.
pub const Item = extern struct {
    source_start_us: i64 = 0,
    source_end_us: i64 = 0,
    best_us: i64 = 0,
    kind: u32 = @backingInt(ItemKind.photo),
    /// 0..1, how good this media is. A clip's best shot, a photo's own.
    score: f32 = 0.5,
    /// Where the eye goes, in normalized frame coordinates, which is what a
    /// zoom or a pan moves toward.
    focus_x: f32 = 0.5,
    focus_y: f32 = 0.5,
    look: vibe.Vibe = .{},

    pub fn isClip(it: Item) bool {
        return it.kind == @backingInt(ItemKind.clip);
    }

    pub fn available(it: Item) i64 {
        return if (it.isClip()) @max(it.source_end_us - it.source_start_us, 0) else std.math.maxInt(i64);
    }
};

/// A candidate track, as its descriptor rather than its audio: a grid, where
/// its first passage change falls, and how it feels. Frozen layout.
pub const Sound = extern struct {
    grid: beat.Grid = .{},
    /// The first section change after the opening, or zero if it has none.
    first_section_us: i64 = 0,
    look: vibe.Vibe = .{},
    /// The caller's own id for this track, handed back in the plan.
    id: u32 = 0,
    reserved: u32 = 0,
};

/// One cut of the finished edit. `from_rect` and `to_rect` are the normalized
/// source rectangles the frame is read through at the cut's start and end, so
/// a still photo moves. Frozen layout.
pub const Cut = extern struct {
    source_in_us: i64 = 0,
    source_out_us: i64 = 0,
    start_us: i64 = 0,
    end_us: i64 = 0,
    /// How long the transition into this cut takes, zero for a hard cut.
    transition_us: i64 = 0,
    item: u32 = 0,
    transition: u32 = 0,
    speed: f32 = 1,
    reserved: u32 = 0,
    from_rect: [4]f32 = .{ 0, 0, 1, 1 },
    to_rect: [4]f32 = .{ 0, 0, 1, 1 },
};

/// What the planner decided. Frozen layout.
pub const Plan = extern struct {
    duration_us: i64 = 0,
    /// Where in the chosen track the reel starts playing.
    sound_start_us: i64 = 0,
    tempo_bpm: f32 = 0,
    /// Index into the sounds the caller gave, or `no_sound` when there were
    /// none and the plan fell back to its own cadence.
    sound: u32 = no_sound,
    /// The caller's id for that track, so it need not keep the order.
    sound_id: u32 = 0,
    cut_count: u32 = 0,
    /// How well the track suited the media, 0 to 1.
    match: f32 = 0,
    seed: u32 = 0,
    /// Which template cut this, as an index into the engine's own row, so a
    /// caller that let the engine choose can read back what it chose and name
    /// it through the same op that draws the row.
    template_index: u32 = 0,
    /// Fills the tail the alignment would otherwise leave. Padding a caller
    /// never writes is padding a byte comparison reads as a difference.
    reserved: u32 = 0,
};

pub const no_sound: u32 = 0xFFFF_FFFF;

/// The tempo a plan falls back to when no track was given, so a caller still
/// gets a usable reel from pictures alone.
pub const fallback_bpm: f32 = 112.0;

/// Ranks the tracks against the media and the template, best first. Returns
/// the winning index, or null when none is usable.
pub fn pickSound(items: []const Item, sounds: []const Sound, tpl: *const Template) ?struct { index: u32, match: f32 } {
    if (sounds.len == 0 or items.len == 0) return null;
    var looks: [max_cuts]vibe.Vibe = undefined;
    const n = @min(items.len, max_cuts);
    for (0..n) |i| looks[i] = items[i].look;
    const want = vibe.mean(looks[0..n]);

    var best: ?u32 = null;
    var best_score: f32 = -1;
    var best_match: f32 = 0;
    for (sounds, 0..) |s, i| {
        if (!s.grid.usable()) continue;
        const matched = vibe.match(want, s.look);
        // Tempo carries the most weight, because cutting four beats of a fast
        // song and four of a slow one are different reels however alike the
        // two sound. Graded, so when nothing offered is in range the nearest
        // still wins rather than the feel deciding alone.
        const score = 0.45 * tpl.tempoFitness(s.grid.tempo_bpm) +
            0.20 * tpl.energyFitness(s.look.energy) +
            0.35 * matched;
        if (score > best_score) {
            best_score = score;
            best = @intCast(i);
            best_match = matched;
        }
    }
    if (best) |b| return .{ .index = b, .match = best_match };
    return null;
}

/// A sub-rectangle of the frame of relative size `size`, centred as near the
/// focus point as staying inside the frame allows.
fn focusRect(fx: f32, fy: f32, size: f32) [4]f32 {
    const s = std.math.clamp(size, 0.1, 1.0);
    const x = std.math.clamp(fx - s * 0.5, 0.0, 1.0 - s);
    const y = std.math.clamp(fy - s * 0.5, 0.0, 1.0 - s);
    return .{ x, y, s, s };
}

/// The move a cut makes across its item, as the rectangle it starts on and the
/// one it ends on.
fn motionFor(motion: PhotoMotion, amount: f32, it: Item, index: usize, seed: u32) struct { from: [4]f32, to: [4]f32 } {
    const full = [4]f32{ 0, 0, 1, 1 };
    const a = std.math.clamp(amount, 0.0, 0.45);
    if (motion == .none or a <= 0.001) return .{ .from = full, .to = full };
    const tight = focusRect(it.focus_x, it.focus_y, 1.0 - a);
    const wide = focusRect(it.focus_x, it.focus_y, 1.0);
    const resolved: PhotoMotion = switch (motion) {
        // Alternating by cut keeps a long reel from pumping one way the whole
        // way through; the seed lets a caller ask for the other phase.
        .auto => if ((index + seed) % 2 == 0) .zoom_in else .zoom_out,
        else => motion,
    };
    return switch (resolved) {
        .zoom_in => .{ .from = wide, .to = tight },
        .zoom_out => .{ .from = tight, .to = wide },
        .pan_left => .{
            .from = .{ a, 0, 1.0 - a, 1.0 - a },
            .to = .{ 0, 0, 1.0 - a, 1.0 - a },
        },
        .pan_right => .{
            .from = .{ 0, 0, 1.0 - a, 1.0 - a },
            .to = .{ a, 0, 1.0 - a, 1.0 - a },
        },
        else => .{ .from = full, .to = full },
    };
}

/// Chooses which media to use and in what order: the best scoring up to the
/// count that fits, then back into the order the caller gave, because a
/// selection's own order usually means something.
fn choose(items: []const Item, want: usize, out: *[max_cuts]u32) usize {
    const take = @min(@min(want, items.len), max_cuts);
    if (take == 0) return 0;
    var chosen: [max_cuts]u32 = undefined;
    var held: usize = 0;
    for (items, 0..) |it, i| {
        var at = held;
        while (at > 0 and items[chosen[at - 1]].score < it.score) : (at -= 1) {
            if (at < take) chosen[at] = chosen[at - 1];
        }
        if (at < take) {
            chosen[at] = @intCast(i);
            if (held < take) held += 1;
        }
    }
    // Back into the caller's order.
    for (0..held) |i| {
        const v = chosen[i];
        var j = i;
        while (j > 0 and chosen[j - 1] > v) : (j -= 1) chosen[j] = chosen[j - 1];
        chosen[j] = v;
    }
    @memcpy(out[0..held], chosen[0..held]);
    return held;
}

/// Builds the edit. `chosen_sound` names a track the caller insists on;
/// `no_sound` lets the planner pick. Writes into `out_cuts` and returns what
/// it decided; a plan with no media comes back with no cuts rather than an
/// error.
pub fn build(items: []const Item, sounds: []const Sound, tpl: *const Template, chosen_sound: u32, seed: u32, out_cuts: []Cut) Plan {
    var result: Plan = .{ .seed = seed };
    if (items.len == 0) return result;

    var grid: beat.Grid = .{
        .tempo_bpm = fallback_bpm,
        .confidence = 0,
        .beat_period_us = @intFromFloat(60_000_000.0 / @as(f64, fallback_bpm)),
        .beats_per_bar = 4,
        .beat_count = std.math.maxInt(u32),
        .duration_us = std.math.maxInt(i64) / 4,
    };
    var section_us: i64 = 0;

    if (chosen_sound != no_sound and chosen_sound < sounds.len) {
        const s = sounds[chosen_sound];
        result.sound = chosen_sound;
        result.sound_id = s.id;
        if (s.grid.usable()) {
            grid = s.grid;
            section_us = s.first_section_us;
        }
        var looks: [max_cuts]vibe.Vibe = undefined;
        const n = @min(items.len, max_cuts);
        for (0..n) |i| looks[i] = items[i].look;
        result.match = vibe.match(vibe.mean(looks[0..n]), s.look);
    } else if (pickSound(items, sounds, tpl)) |hit| {
        const s = sounds[hit.index];
        result.sound = hit.index;
        result.sound_id = s.id;
        result.match = hit.match;
        grid = s.grid;
        section_us = s.first_section_us;
    }
    result.tempo_bpm = grid.tempo_bpm;

    const period: f64 = @floatFromInt(grid.beat_period_us);
    const start_us: i64 = switch (@as(template.Start, @fromBackingInt(@intCast(tpl.start)))) {
        .downbeat => grid.barUs(0),
        .beat => grid.first_beat_us,
        .section => if (section_us > 0) section_us else grid.barUs(0),
    };
    result.sound_start_us = start_us;
    const music_left: i64 = @max(grid.duration_us - start_us, 0);

    // How many cuts the music has room for at this cadence.
    var fits: usize = 0;
    var beats_used: f64 = 0;
    while (fits < max_cuts) : (fits += 1) {
        const next = beats_used + @as(f64, tpl.beatsAt(fits));
        if (@as(i64, @intFromFloat(next * period)) > music_left) break;
        beats_used = next;
    }
    if (fits == 0) return result;

    var order: [max_cuts]u32 = undefined;
    const count = choose(items, @min(@min(fits, tpl.max_clips), out_cuts.len), &order);
    if (count == 0) return result;

    // Beats accumulate rather than times, so a fractional cadence never drifts
    // off the grid over a long reel.
    var cursor: f64 = 0;
    for (0..count) |k| {
        const it = items[order[k]];
        const beats = tpl.beatsAt(k);
        const want_us: i64 = @intFromFloat(@as(f64, beats) * period);
        const cut_start = start_us + @as(i64, @intFromFloat(cursor * period));
        const cut_end = start_us + @as(i64, @intFromFloat((cursor + @as(f64, beats)) * period));

        // A clip with less material than the cut wants slows down to fill it,
        // to half speed at the slowest; past that it holds its last frame.
        var speed = tpl.speed;
        var in_us: i64 = 0;
        var out_us: i64 = want_us;
        if (it.isClip()) {
            const avail = it.available();
            const need: i64 = @intFromFloat(@as(f64, @floatFromInt(want_us)) * @as(f64, speed));
            if (avail < need and avail > 0) {
                speed = @max(@as(f32, @floatCast(@as(f64, @floatFromInt(avail)) / @as(f64, @floatFromInt(want_us)))), 0.5);
            }
            const span: i64 = @intFromFloat(@as(f64, @floatFromInt(want_us)) * @as(f64, speed));
            // Centre the clip's best moment in the cut where there is room.
            const centred = it.best_us - @divTrunc(span, 2);
            in_us = std.math.clamp(centred, it.source_start_us, @max(it.source_end_us - span, it.source_start_us));
            out_us = @min(in_us + span, it.source_end_us);
        }

        const trans = tpl.transitionAt(k);
        var trans_us: i64 = if (k == 0) 0 else @intFromFloat(@as(f64, trans.beats) * period);
        // A transition never eats more than half the cut it opens.
        trans_us = @min(trans_us, @divTrunc(cut_end - cut_start, 2));
        const move = motionFor(@fromBackingInt(@intCast(tpl.photo_motion)), tpl.motion_amount, it, k, seed);

        out_cuts[k] = .{
            .source_in_us = in_us,
            .source_out_us = out_us,
            .start_us = cut_start,
            .end_us = cut_end,
            .transition_us = trans_us,
            .item = order[k],
            .transition = if (k == 0) @backingInt(Transition.cut) else @backingInt(trans.kind),
            .speed = speed,
            .reserved = 0,
            .from_rect = move.from,
            .to_rect = move.to,
        };
        cursor += @as(f64, beats);
    }

    result.cut_count = @intCast(count);
    result.duration_us = out_cuts[count - 1].end_us - start_us;
    return result;
}

const t = std.testing;

fn gridAt(bpm: f32, seconds: f32) beat.Grid {
    const period: i64 = @intFromFloat(60_000_000.0 / @as(f64, bpm));
    const duration: i64 = @intFromFloat(@as(f64, seconds) * 1_000_000.0);
    return .{
        .tempo_bpm = bpm,
        .confidence = 0.8,
        .first_beat_us = 0,
        .beat_period_us = period,
        .duration_us = duration,
        .beat_count = @intCast(@divTrunc(duration, period)),
        .beats_per_bar = 4,
        .downbeat_index = 0,
        .section_count = 1,
    };
}

fn photo(score: f32) Item {
    return .{ .kind = @backingInt(ItemKind.photo), .score = score };
}

test "every cut lands on a beat and the reel runs the cadence the template names" {
    const gpa = t.allocator;
    const tpl = (try template.builtinAt(gpa, 0)).?; // punch: 1, 1, 2
    const items = [_]Item{ photo(0.9), photo(0.8), photo(0.7), photo(0.6), photo(0.5), photo(0.4) };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 30), .id = 77 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);

    try t.expectEqual(@as(u32, 6), p.cut_count);
    try t.expectEqual(@as(u32, 77), p.sound_id);
    try t.expectEqual(@as(f32, 120), p.tempo_bpm);
    const period: i64 = 500_000;
    // Punch cuts 1, 1, 2 beats and repeats, so the starts are 0, 1, 2, 4, 5, 6.
    const want = [_]i64{ 0, 1, 2, 4, 5, 6 };
    for (cuts[0..p.cut_count], want) |c, beats| {
        try t.expectEqual(beats * period, c.start_us);
        try t.expectEqual(@as(i64, 0), @rem(c.start_us, period));
        try t.expect(c.end_us > c.start_us);
    }
    try t.expectEqual(@as(i64, 8 * period), p.duration_us);
}

test "the same inputs plan the same bytes and a different template plans differently" {
    const gpa = t.allocator;
    const punch = (try template.builtinAt(gpa, 0)).?;
    const drift = (try template.builtinAt(gpa, 1)).?;
    const items = [_]Item{ photo(0.9), photo(0.8), photo(0.7), photo(0.6) };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 60), .id = 1 }};

    var a: [max_cuts]Cut = undefined;
    var b: [max_cuts]Cut = undefined;
    const pa = build(&items, &sounds, &punch, 0, 3, &a);
    const pb = build(&items, &sounds, &punch, 0, 3, &b);
    try t.expectEqualSlices(u8, std.mem.asBytes(&pa), std.mem.asBytes(&pb));
    try t.expectEqualSlices(u8, std.mem.sliceAsBytes(a[0..pa.cut_count]), std.mem.sliceAsBytes(b[0..pb.cut_count]));

    var c: [max_cuts]Cut = undefined;
    const pc = build(&items, &sounds, &drift, 0, 3, &c);
    // Drift holds each item four beats, so it covers the same media slower.
    try t.expect(pc.duration_us > pa.duration_us);
    try t.expectEqual(@as(i64, 2_000_000), c[1].start_us - c[0].start_us);
}

test "the best media is kept when there is more than the music holds, in the caller's order" {
    const gpa = t.allocator;
    const tpl = (try template.builtinAt(gpa, 2)).?; // flip: two beats a cut
    // Eight seconds at 120 bpm is sixteen beats, which flip fills with eight
    // cuts; the two weakest of ten pictures have to go.
    const items = [_]Item{
        photo(0.9), photo(0.1),  photo(0.8),  photo(0.7),  photo(0.6),
        photo(0.2), photo(0.95), photo(0.85), photo(0.75), photo(0.65),
    };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 8), .id = 5 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 8), p.cut_count);
    // The two lowest scores are gone and the rest keep their given order.
    var prev: u32 = 0;
    for (cuts[0..p.cut_count], 0..) |c, i| {
        try t.expect(c.item != 1 and c.item != 5);
        if (i > 0) try t.expect(c.item > prev);
        prev = c.item;
    }
}

test "a track the template suits wins over one that merely looks alike" {
    const gpa = t.allocator;
    const punch = (try template.builtinAt(gpa, 0)).?; // wants 105 bpm and up
    const items = [_]Item{
        .{ .score = 0.8, .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 } },
        .{ .score = 0.7, .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 } },
        .{ .score = 0.6, .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 } },
    };
    const sounds = [_]Sound{
        // A slow track that matches the pictures closely.
        .{ .grid = gridAt(70, 40), .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 }, .id = 10 },
        // A fast one that matches less well but is what punch was written for.
        .{ .grid = gridAt(150, 40), .look = .{ .energy = 0.7, .pace = 0.8, .brightness = 0.5, .warmth = 0.4 }, .id = 20 },
    };
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &punch, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 20), p.sound_id);
    try t.expect(p.match > 0.5);

    // A caller that insists gets what it asked for instead.
    const forced = build(&items, &sounds, &punch, 0, 0, &cuts);
    try t.expectEqual(@as(u32, 10), forced.sound_id);
}

test "a clip shorter than its cut slows to fill it and never reads past its end" {
    const gpa = t.allocator;
    const tpl = (try template.builtinAt(gpa, 1)).?; // drift: four beats a cut
    const items = [_]Item{
        // Two seconds of material for a two-second cut: plays as shot.
        .{ .kind = @backingInt(ItemKind.clip), .source_start_us = 0, .source_end_us = 2_000_000, .best_us = 1_000_000, .score = 0.9 },
        // Only one second: has to run at half speed.
        .{ .kind = @backingInt(ItemKind.clip), .source_start_us = 0, .source_end_us = 1_000_000, .best_us = 500_000, .score = 0.8 },
    };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 30), .id = 1 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 2), p.cut_count);
    try t.expectEqual(@as(f32, 1.0), cuts[0].speed);
    try t.expectEqual(@as(f32, 0.5), cuts[1].speed);
    for (cuts[0..p.cut_count], items) |c, it| {
        try t.expect(c.source_in_us >= it.source_start_us);
        try t.expect(c.source_out_us <= it.source_end_us);
    }
}

test "a zoom moves toward what the eye goes to and stays inside the frame" {
    const gpa = t.allocator;
    const tpl = (try template.builtinAt(gpa, 0)).?; // punch zooms in
    const items = [_]Item{
        .{ .score = 0.9, .focus_x = 0.9, .focus_y = 0.1 },
        .{ .score = 0.8, .focus_x = 0.5, .focus_y = 0.5 },
    };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 20), .id = 1 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 2), p.cut_count);
    for (cuts[0..p.cut_count]) |c| {
        for ([_][4]f32{ c.from_rect, c.to_rect }) |r| {
            try t.expect(r[0] >= 0 and r[1] >= 0);
            try t.expect(r[0] + r[2] <= 1.0001 and r[1] + r[3] <= 1.0001);
            try t.expect(r[2] > 0 and r[3] > 0);
        }
        // Zooming in ends tighter than it began.
        try t.expect(c.to_rect[2] < c.from_rect[2]);
    }
    // The corner subject pulls the tight rect to the corner it sits in.
    try t.expect(cuts[0].to_rect[0] > cuts[1].to_rect[0]);
    try t.expect(cuts[0].to_rect[1] < cuts[1].to_rect[1]);
}

test "pictures with no track still cut, and no media is no plan" {
    const gpa = t.allocator;
    const tpl = (try template.builtinAt(gpa, 0)).?;
    const items = [_]Item{ photo(0.9), photo(0.8) };
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &.{}, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 2), p.cut_count);
    try t.expectEqual(no_sound, p.sound);
    try t.expectEqual(fallback_bpm, p.tempo_bpm);
    try t.expect(p.duration_us > 0);

    const none = build(&.{}, &.{}, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 0), none.cut_count);
    try t.expectEqual(@as(i64, 0), none.duration_us);

    // A track with no usable grid is the same as none at all.
    const unmusical = [_]Sound{.{ .grid = .{}, .id = 3 }};
    const speech = build(&items, &unmusical, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(no_sound, speech.sound);
    try t.expectEqual(@as(u32, 2), speech.cut_count);
}

test "the first cut opens without a transition and no transition eats its cut" {
    const gpa = t.allocator;
    const tpl = (try template.builtinAt(gpa, 1)).?; // drift crossfades a beat
    const items = [_]Item{ photo(0.9), photo(0.8), photo(0.7) };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 40), .id = 1 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(i64, 0), cuts[0].transition_us);
    try t.expectEqual(@backingInt(Transition.cut), cuts[0].transition);
    for (cuts[1..p.cut_count]) |c| {
        try t.expectEqual(@backingInt(Transition.crossfade), c.transition);
        try t.expect(c.transition_us > 0);
        try t.expect(c.transition_us * 2 <= c.end_us - c.start_us);
    }
}

test "the plan and its cut hold the frozen layouts the boundary carries" {
    try t.expectEqual(@as(usize, 56), @sizeOf(Item));
    try t.expectEqual(@as(usize, 80), @sizeOf(Sound));
    try t.expectEqual(@as(usize, 88), @sizeOf(Cut));
    try t.expectEqual(@as(usize, 48), @sizeOf(Plan));
    try t.expectEqual(@as(usize, 56), @offsetOf(Cut, "from_rect"));
}
