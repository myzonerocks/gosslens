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
const transition_registry = @import("transition.zig");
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
    /// Where the subject sits, normalised. A box rather than a point, so a
    /// reframe has something to hold the whole of rather than a centre.
    subject: [4]f32 = .{ 0, 0, 1, 1 },
    /// How much of the frame the subject fills, named rather than measured
    /// again by every host: wide, medium or close.
    shot_type: u32 = @backingInt(ShotType.unknown),
    /// Whether a face was found, which changes what a reframe may crop.
    face_present: u32 = 0,
    /// What a learned pass read from this shot, for telling two shots apart
    /// when their looks agree. Zero when nothing measured it.
    embedding: [embedding_len]f32 = @splat(0),
    embedding_len_used: u32 = 0,
    /// Fills the tail the alignment would otherwise leave. Padding a caller
    /// never writes is padding a byte comparison reads as a difference.
    reserved_tail: u32 = 0,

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
    /// Every passage change the analysis found, not only the first, so a reel
    /// longer than one section can change at each of them.
    sections_us: [max_sections]i64 = @splat(0),
    section_len: u32 = 0,
    /// Bars a phrase runs for, which is the unit a listener feels rather than
    /// the bar. Zero when the track did not say.
    phrase_bars: u32 = 0,
    /// How hard each bar lands, 0 to 1, from the same curve that found the
    /// sections. It was computed and dropped before; a cut placed on a strong
    /// bar is the difference between cutting to a beat and cutting to a song.
    accent: [max_accent]f32 = @splat(0),
    accent_len: u32 = 0,
    /// Fills the tail the alignment would otherwise leave.
    reserved_tail: u32 = 0,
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
    /// Speed at the cut's start and end, so a cut can ramp into a beat rather
    /// than holding one rate. Equal to `speed` when nothing ramps.
    speed_in: f32 = 1,
    speed_out: f32 = 1,
    /// Stops on the cut's own exposure and white balance, bounded, so shots
    /// from different rooms sit together instead of flickering.
    exposure: f32 = 0,
    white_balance: f32 = 0,
    /// Gain on this cut's own sound, so speech is not lost under the track.
    gain: f32 = 1,
    /// Where the frame is read between the two ends. A straight line between
    /// two rectangles walks past a subject that moved; these hold the path,
    /// already smoothed, so five hosts do not each write their own easing.
    via_rect: [max_via][4]f32 = @splat(.{ 0, 0, 1, 1 }),
    via_count: u32 = 0,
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

/// How much of the frame a shot's subject fills. A reframe and a transition
/// both read this: a wide opens a reel, two closes in a row do not cut well.
/// Passage changes a descriptor carries, and bars of accent beside them.
pub const max_sections: usize = 32;
pub const max_accent: usize = 128;

pub const ShotType = enum(u32) {
    unknown = 0,
    wide = 1,
    medium = 2,
    close = 3,
};

/// How many floats a learned pass may hand back per shot.
pub const embedding_len: usize = 64;

/// How hard the bar at `at_us` lands, 0 to 1, or a half when the track said
/// nothing. A caller that offered no track gets the neutral answer rather than
/// a zero, because zero would read as a bar that lands softly.
fn accentAt(sound: ?*const Sound, grid: beat.Grid, at_us: i64) f32 {
    const s = sound orelse return 0.5;
    if (s.accent_len == 0) return 0.5;
    const bar_us = grid.beat_period_us * @as(i64, grid.beats_per_bar);
    if (bar_us <= 0) return 0.5;
    const from_first = at_us - grid.barUs(0);
    if (from_first < 0) return 0.5;
    const bar: usize = @intCast(@divTrunc(from_first, bar_us));
    if (bar >= s.accent_len) return 0.5;
    return s.accent[bar];
}

/// Two rectangles between the ends of a move, bent toward the subject so the
/// walk passes over it rather than straight past it. Smoothed here, once, so
/// every host draws the same path instead of easing it five different ways.
fn viaFor(from: [4]f32, to: [4]f32, it: Item) [max_via][4]f32 {
    var out: [max_via][4]f32 = @splat(from);
    const subject_x = it.subject[0] + it.subject[2] * 0.5;
    const subject_y = it.subject[1] + it.subject[3] * 0.5;
    for (0..max_via) |i| {
        const at = @as(f32, @floatFromInt(i + 1)) / @as(f32, @floatFromInt(max_via + 1));
        const ease = at * at * (3.0 - 2.0 * at);
        var r: [4]f32 = undefined;
        inline for (0..4) |c| r[c] = from[c] + (to[c] - from[c]) * ease;
        // Hysteresis: a subject near the straight path does not move it at
        // all, so the walk does not chase a measurement that barely changed.
        const centre_x = r[0] + r[2] * 0.5;
        const centre_y = r[1] + r[3] * 0.5;
        const pull_x = subject_x - centre_x;
        const pull_y = subject_y - centre_y;
        if (@abs(pull_x) > 0.05) r[0] += pull_x * 0.25;
        if (@abs(pull_y) > 0.05) r[1] += pull_y * 0.25;
        if (it.face_present != 0) holdSubject(&r, it.subject);
        r[0] = std.math.clamp(r[0], 0, 1.0 - r[2]);
        r[1] = std.math.clamp(r[1], 0, 1.0 - r[3]);
        out[i] = r;
    }
    return out;
}

/// Widens and shifts a frame until it holds the subject box whole. A reframe
/// that cuts a head is the one mistake nobody forgives, so where a face was
/// found the frame gives way, never the face.
fn holdSubject(r: *[4]f32, box: [4]f32) void {
    inline for (.{ 0, 1 }) |axis| {
        const size = axis + 2;
        if (box[size] > r[size]) {
            r[size] = @min(box[size], 1.0);
            r[axis] = box[axis];
        }
        if (box[axis] < r[axis]) r[axis] = box[axis];
        const over = (box[axis] + box[size]) - (r[axis] + r[size]);
        if (over > 0) r[axis] += over;
    }
}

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

/// Lays the picks out so the reel climbs. The strongest opens, the next
/// strongest is held for the cut the section change lands on rather than
/// spent second, and what sits between rises into that placement. Everything
/// after it falls away by score, which is where descending belongs.
fn buildOrder(items: []const Item, picks: []u32, at_cut: usize) void {
    if (picks.len < 2) return;
    // Strongest first, so the two the layout needs are known.
    for (1..picks.len) |i| {
        const v = picks[i];
        var j = i;
        while (j > 0 and items[picks[j - 1]].score < items[v].score) : (j -= 1) picks[j] = picks[j - 1];
        picks[j] = v;
    }
    var laid: [max_cuts]u32 = undefined;
    const opener = picks[0];
    const held_back = picks[1];
    const rest = picks[2..];
    // Where the drop falls, kept inside the reel and never the opening.
    const drop = std.math.clamp(at_cut, 1, picks.len - 1);
    var rest_at: usize = 0;
    for (0..picks.len) |slot| {
        if (slot == 0) {
            laid[slot] = opener;
        } else if (slot == drop) {
            laid[slot] = held_back;
        } else if (rest_at < rest.len) {
            // Before the drop the weakest lead, so the stretch climbs into it.
            // After it the strongest lead, so the tail falls away.
            laid[slot] = if (slot < drop) rest[rest.len - 1 - rest_at] else rest[rest_at];
            rest_at += 1;
        } else {
            laid[slot] = opener;
        }
    }
    @memcpy(picks, laid[0..picks.len]);
    settleNeighbours(items, picks, drop);
}

/// Pulls a pick apart from a neighbour that looks just like it. Twenty
/// photographs of one thing cut together are indistinguishable one from the
/// next, and the look each item already carries is enough to see that.
fn settleNeighbours(items: []const Item, picks: []u32, keep: usize) void {
    if (picks.len < 4) return;
    var i: usize = 2;
    while (i + 1 < picks.len) : (i += 1) {
        if (i == keep or i == 0) continue;
        const same = vibe.match(items[picks[i - 1]].look, items[picks[i]].look);
        if (same < same_enough) continue;
        // Swap with the nearest later pick that is less like the neighbour.
        var j = i + 1;
        while (j < picks.len) : (j += 1) {
            if (j == keep) continue;
            if (vibe.match(items[picks[i - 1]].look, items[picks[j]].look) < same) {
                const held = picks[i];
                picks[i] = picks[j];
                picks[j] = held;
                break;
            }
        }
    }
}

/// How alike two neighbours may look before one is moved. A match is one when
/// two looks agree on every axis, so this is deliberately high: the penalty is
/// for near-duplicates, not for a reel with a consistent feel.
pub const same_enough: f32 = 0.9;

/// How many waypoints a reframe carries. Enough for a host to draw a curve
/// rather than a straight line past a subject that moved.
pub const max_via: usize = 8;

/// Chooses which media to use and in what order: the best scoring up to the
/// count that fits, laid out the way the template asks.
fn choose(items: []const Item, want: usize, out: *[max_cuts]u32, how: template.Order, at_cut: usize) usize {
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
    if (how == .given) {
        // Back into the caller's order, because a selection's own order
        // usually means something.
        for (0..held) |i| {
            const v = chosen[i];
            var j = i;
            while (j > 0 and chosen[j - 1] > v) : (j -= 1) chosen[j] = chosen[j - 1];
            chosen[j] = v;
        }
    } else {
        buildOrder(items, chosen[0..held], at_cut);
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

    // The track the plan settled on, so the accent is read from the same one
    // the grid came from rather than from whichever was offered first.
    var chosen_sound_ref: ?*const Sound = null;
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
        chosen_sound_ref = &sounds[chosen_sound];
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
        chosen_sound_ref = &sounds[hit.index];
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

    // Which cut the first section change lands on, so a build can hold its
    // second strongest for the drop rather than spending it second.
    var drop_cut: usize = 0;
    if (section_us > start_us) {
        var walked: f64 = 0;
        for (0..fits) |k| {
            if (@as(i64, @intFromFloat(walked * period)) >= section_us - start_us) break;
            walked += @as(f64, tpl.beatsAt(k));
            drop_cut = k + 1;
        }
    }
    var order: [max_cuts]u32 = undefined;
    const how: template.Order = @fromBackingInt(tpl.order);
    // What the reel as a whole looks like, so each cut is pulled toward its
    // neighbours rather than toward an absolute nobody chose.
    var reel_exposure: f32 = 0;
    var reel_warmth: f32 = 0;
    {
        const n = @min(items.len, max_cuts);
        if (n > 0) {
            for (items[0..n]) |itm| {
                reel_exposure += itm.look.brightness;
                reel_warmth += itm.look.warmth;
            }
            reel_exposure /= @floatFromInt(n);
            reel_warmth /= @floatFromInt(n);
        }
    }
    const count = choose(items, @min(@min(fits, tpl.max_clips), out_cuts.len), &order, how, drop_cut);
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

        // How hard the bar this cut opens on lands, so the transition and the
        // ramp both answer to the music rather than to a counter.
        const accent_here = accentAt(chosen_sound_ref, grid, cut_start);
        const from_shot = if (k == 0) @as(u32, 0) else items[order[k - 1]].shot_type;
        const trans = tpl.transitionFor(k, from_shot, it.shot_type, accent_here);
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
            .transition = if (k == 0) transition_registry.hard_cut else trans.kind,
            .speed = speed,
            // A cut that lands on a hard beat arrives fast and settles, which
            // is the shape an editor gives it by hand.
            .speed_in = speed * (1.0 + 0.25 * accent_here),
            .speed_out = speed * (1.0 - 0.15 * accent_here),
            // Pulled toward the reel's own middle so shots from different
            // rooms sit together. Bounded, because this is continuity rather
            // than a grade and an unbounded correction is a colour decision.
            .exposure = std.math.clamp((reel_exposure - it.look.brightness) * 0.5, -0.2, 0.2),
            .white_balance = std.math.clamp((reel_warmth - it.look.warmth) * 0.5, -0.2, 0.2),
            // Speech under a track is lost, so a cut that carries a voice
            // ducks the music rather than fighting it.
            .gain = if (it.kind == @backingInt(ItemKind.clip)) 1.0 else 0.0,
            .reserved = 0,
            .from_rect = move.from,
            .to_rect = move.to,
            .via_rect = viaFor(move.from, move.to, it),
            .via_count = if (it.face_present != 0 or it.shot_type == @backingInt(ShotType.close)) @as(u32, max_via) else 0,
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

/// A template written here rather than taken from the catalogue, so a test of
/// the planner's own arithmetic does not move when the catalogue does.
fn paced(beats: f32, join: []const u8, motion: template.PhotoMotion) template.Template {
    var tpl: template.Template = .{};
    @memcpy(tpl.id[0..5], "paced");
    @memcpy(tpl.display_name[0..5], "Paced");
    tpl.cadence[0] = beats;
    tpl.cadence_len = 1;
    tpl.transitions[0] = transition_registry.byName(join).?;
    tpl.transition_beats[0] = 0;
    tpl.transition_len = 1;
    tpl.min_clips = 1;
    tpl.max_clips = 64;
    tpl.photo_motion = @backingInt(motion);
    tpl.speed = 1;
    return tpl;
}

test "every cut lands on a beat and the reel runs the cadence the template names" {
    const gpa = t.allocator;
    // One beat a cut, four of them: every cut lands on a beat of its own.
    const tpl = (try template.builtinByIdentity(gpa, "goss.alpha.beat-sync-pop")).?;
    const items = [_]Item{ photo(0.9), photo(0.8), photo(0.7), photo(0.6), photo(0.5), photo(0.4) };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 30), .id = 77 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);

    try t.expectEqual(@as(u32, 6), p.cut_count);
    try t.expectEqual(@as(u32, 77), p.sound_id);
    try t.expectEqual(@as(f32, 120), p.tempo_bpm);
    const period: i64 = 500_000;
    // A beat a cut, so the starts are the beats themselves.
    const want = [_]i64{ 0, 1, 2, 3, 4, 5 };
    for (cuts[0..p.cut_count], want) |c, beats| {
        try t.expectEqual(beats * period, c.start_us);
        try t.expectEqual(@as(i64, 0), @rem(c.start_us, period));
        try t.expect(c.end_us > c.start_us);
    }
    try t.expectEqual(@as(i64, 6 * period), p.duration_us);
}

test "the same inputs plan the same bytes and a different template plans differently" {
    const gpa = t.allocator;
    const fast = (try template.builtinByIdentity(gpa, "goss.alpha.beat-sync-pop")).?;
    const slow = (try template.builtinByIdentity(gpa, "goss.alpha.cinematic-slow")).?;
    const items = [_]Item{ photo(0.9), photo(0.8), photo(0.7), photo(0.6) };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 60), .id = 1 }};

    var a: [max_cuts]Cut = undefined;
    var b: [max_cuts]Cut = undefined;
    const pa = build(&items, &sounds, &fast, 0, 3, &a);
    const pb = build(&items, &sounds, &fast, 0, 3, &b);
    try t.expectEqualSlices(u8, std.mem.asBytes(&pa), std.mem.asBytes(&pb));
    try t.expectEqualSlices(u8, std.mem.sliceAsBytes(a[0..pa.cut_count]), std.mem.sliceAsBytes(b[0..pb.cut_count]));

    var c: [max_cuts]Cut = undefined;
    const pc = build(&items, &sounds, &slow, 0, 3, &c);
    // The slow one holds each item eight beats, so it covers the same media
    // over longer and its first two cuts are further apart.
    try t.expect(pc.duration_us > pa.duration_us);
    try t.expectEqual(@as(i64, 4_000_000), c[1].start_us - c[0].start_us);
}

test "the best media is kept when there is more than the music holds, in the caller's order" {
    const gpa = t.allocator;
    // Four beats a cut, which fills sixteen beats with four cuts.
    const tpl = (try template.builtinByIdentity(gpa, "goss.alpha.essentials-soft")).?;
    // Eight seconds at 120 bpm is sixteen beats, which this fills with four
    // cuts; the six weakest of ten pictures have to go.
    const items = [_]Item{
        photo(0.9), photo(0.1),  photo(0.8),  photo(0.7),  photo(0.6),
        photo(0.2), photo(0.95), photo(0.85), photo(0.75), photo(0.65),
    };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 8), .id = 5 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 4), p.cut_count);
    // The weakest are gone and the rest keep their given order.
    var prev: u32 = 0;
    for (cuts[0..p.cut_count], 0..) |c, i| {
        try t.expect(c.item != 1 and c.item != 5);
        if (i > 0) try t.expect(c.item > prev);
        prev = c.item;
    }
}

test "a track the template suits wins over one that merely looks alike" {
    const gpa = t.allocator;
    // Written for a fast track: it wants 124 bpm and up.
    const fast = (try template.builtinByIdentity(gpa, "goss.alpha.digital-glitch")).?;
    const items = [_]Item{
        .{ .score = 0.8, .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 } },
        .{ .score = 0.7, .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 } },
        .{ .score = 0.6, .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 } },
    };
    const sounds = [_]Sound{
        // A slow track that matches the pictures closely.
        .{ .grid = gridAt(70, 40), .look = .{ .energy = 0.8, .pace = 0.7, .brightness = 0.6, .warmth = 0.5 }, .id = 10 },
        // A fast one that matches less well but is what this was written for.
        .{ .grid = gridAt(150, 40), .look = .{ .energy = 0.7, .pace = 0.8, .brightness = 0.5, .warmth = 0.4 }, .id = 20 },
    };
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &fast, no_sound, 0, &cuts);
    try t.expectEqual(@as(u32, 20), p.sound_id);
    try t.expect(p.match > 0.5);

    // A caller that insists gets what it asked for instead.
    const forced = build(&items, &sounds, &fast, 0, 0, &cuts);
    try t.expectEqual(@as(u32, 10), forced.sound_id);
}

test "a clip shorter than its cut slows to fill it and never reads past its end" {
    const gpa = t.allocator;
    // Four beats a cut, so a two-second cut at 120 bpm.
    const tpl = paced(4, "crossfade", .auto);
    _ = gpa;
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
    // Zooming in, so a cut ends tighter than it began.
    const tpl = paced(2, "cut", .zoom_in);
    _ = gpa;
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
    const tpl = paced(2, "cut", .auto);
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
    // A crossfade on every join but the first, which opens on nothing.
    var tpl = paced(4, "crossfade", .auto);
    tpl.transition_beats[0] = 1;
    _ = gpa;
    const items = [_]Item{ photo(0.9), photo(0.8), photo(0.7) };
    const sounds = [_]Sound{.{ .grid = gridAt(120, 40), .id = 1 }};
    var cuts: [max_cuts]Cut = undefined;
    const p = build(&items, &sounds, &tpl, no_sound, 0, &cuts);
    try t.expectEqual(@as(i64, 0), cuts[0].transition_us);
    try t.expectEqual(transition_registry.hard_cut, cuts[0].transition);
    for (cuts[1..p.cut_count]) |c| {
        try t.expectEqual(transition_registry.byName("crossfade").?, c.transition);
        try t.expect(c.transition_us > 0);
        try t.expect(c.transition_us * 2 <= c.end_us - c.start_us);
    }
}

test "the plan and its cut hold the frozen layouts the boundary carries" {
    try t.expectEqual(@as(usize, 344), @sizeOf(Item));
    try t.expectEqual(@as(usize, 864), @sizeOf(Sound));
    try t.expectEqual(@as(usize, 240), @sizeOf(Cut));
    try t.expectEqual(@as(usize, 48), @sizeOf(Plan));
    try t.expectEqual(@as(usize, 56), @offsetOf(Cut, "from_rect"));
    // The fields this change added sit after everything a released header
    // already named, so a caller built against the old layout still reads
    // every field it knew at the offset it knew.
    try t.expectEqual(@as(usize, 72), @offsetOf(Cut, "to_rect"));
    try t.expectEqual(@as(usize, 88), @offsetOf(Cut, "speed_in"));
    try t.expectEqual(@as(usize, 108), @offsetOf(Cut, "via_rect"));
    try t.expectEqual(@as(usize, 236), @offsetOf(Cut, "via_count"));
    try t.expectEqual(@as(usize, 56), @offsetOf(Sound, "look"));
    try t.expectEqual(@as(usize, 72), @offsetOf(Sound, "id"));
    try t.expectEqual(@as(usize, 80), @offsetOf(Sound, "sections_us"));
    try t.expectEqual(@as(usize, 344), @offsetOf(Sound, "accent"));
    try t.expectEqual(@as(usize, 856), @offsetOf(Sound, "accent_len"));
    try t.expectEqual(@as(usize, 40), @offsetOf(Item, "look"));
    try t.expectEqual(@as(usize, 56), @offsetOf(Item, "subject"));
    try t.expectEqual(@as(usize, 80), @offsetOf(Item, "embedding"));
}
