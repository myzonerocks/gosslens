//! Hearing a clip's own sound. A recogniser a host attaches reads windows of
//! audio and the engine decodes what it said with the same greedy CTC the
//! frame reader uses, so a caption comes out of the engine rather than out of
//! five hosts each writing their own.

const std = @import("std");
const text = @import("text");
const caption = @import("caption.zig");

const t = std.testing;

/// The classes a recogniser names, one token a line, the blank left out. The
/// same dictionary the frame reader takes, so one shape serves both.
pub const Dictionary = text.recognize.Dictionary;

/// Windows a clip's audio reaches the model in. A model states its own rate,
/// window and hop; nothing here guesses them.
pub const Binding = extern struct {
    /// Which output carries the class scores, -1 when nothing was named.
    logits_tensor: i32 = -1,
    /// How many classes that output holds, the blank included.
    class_count: u32 = 0,
    /// How many steps one window decodes into.
    time_steps: u32 = 0,
    /// The rate the model wants, which the engine resamples a clip to.
    sample_rate: u32 = 16000,
    window_samples: u32 = 16000,
    hop_samples: u32 = 8000,
    reserved: u32 = 0,
};

/// Whether a binding describes a model that can be run at all.
pub fn usable(b: Binding) bool {
    if (b.logits_tensor < 0) return false;
    if (b.class_count < 2 or b.class_count > 4096) return false;
    if (b.time_steps == 0 or b.time_steps > 4096) return false;
    if (b.sample_rate < 4000 or b.sample_rate > 192_000) return false;
    if (b.window_samples == 0 or b.window_samples > 1 << 20) return false;
    if (b.hop_samples == 0 or b.hop_samples > b.window_samples) return false;
    return true;
}

/// Where one window sits on the item's own clock.
pub fn windowStartUs(b: Binding, window_index: u64) i64 {
    const samples = window_index * b.hop_samples;
    return @intCast(samples * 1_000_000 / @max(b.sample_rate, 1));
}

pub fn windowEndUs(b: Binding, window_index: u64) i64 {
    const samples = window_index * b.hop_samples + b.window_samples;
    return @intCast(samples * 1_000_000 / @max(b.sample_rate, 1));
}

/// Turns one window's class scores into what was said. The confidence is the
/// decoder's own, which is a raw reading: it sorts and softens what a host
/// draws, and never decides anything on its own.
/// Turns one window's class scores into what was said, a word at a time. The
/// decode knows where each character sat in the window, so a word carries its
/// own moment rather than the whole window's: a sentence spoken across a cut
/// then lands on the cuts that actually hold its words.
pub fn readWindow(
    scores: []const f32,
    b: Binding,
    dict: Dictionary,
    item: u32,
    window_index: u64,
    out: []caption.Heard,
) u32 {
    if (out.len == 0) return 0;
    var said: [caption.max_text]u8 = undefined;
    var chars: [caption.max_text]text.recognize.Char = undefined;
    const reading = text.recognize.decode(scores, b.time_steps, b.class_count, dict, &said, &chars);
    if (reading.text.len == 0) return 0;

    const from = windowStartUs(b, window_index);
    const span_us = windowEndUs(b, window_index) - from;
    const confidence = std.math.clamp(reading.confidence, 0, 1);

    var n: u32 = 0;
    var word_start: usize = 0;
    var at: usize = 0;
    // The reading's characters and its text run together, so a character's
    // index is its place in the text as well as its place in the window.
    while (at <= reading.text.len) : (at += 1) {
        const ends = at == reading.text.len or reading.text[at] == ' ';
        if (!ends) continue;
        if (at > word_start) {
            const first = @min(word_start, reading.chars.len -| 1);
            const last = @min(at -| 1, reading.chars.len -| 1);
            var heard: caption.Heard = .{
                .item = item,
                .start_us = from + atOf(span_us, reading.chars, first, true),
                .end_us = from + atOf(span_us, reading.chars, last, false),
                .confidence = confidence,
            };
            const len = @min(at - word_start, caption.max_text);
            @memcpy(heard.text[0..len], reading.text[word_start..][0..len]);
            heard.text_len = @intCast(len);
            if (heard.end_us <= heard.start_us) heard.end_us = heard.start_us + 1;
            out[n] = heard;
            n += 1;
            if (n == out.len) return n;
        }
        word_start = at + 1;
    }
    return n;
}

/// Where a character sits in the window, in microseconds from its start.
fn atOf(span_us: i64, chars: []const text.recognize.Char, index: usize, start: bool) i64 {
    if (chars.len == 0) return 0;
    const c = chars[@min(index, chars.len - 1)];
    const fraction = std.math.clamp(if (start) c.start else c.end, 0, 1);
    return @intFromFloat(@as(f32, @floatFromInt(span_us)) * fraction);
}

/// Collects samples until a window is full, so a host feeds audio in whatever
/// sized pieces it has and the model still sees the window it asked for.
pub const Windower = struct {
    held: std.ArrayList(f32) = .empty,
    /// Where the samples in `held` begin, counted in hops.
    index: u64 = 0,
    /// Carried across feeds so a rate change does not restart the clock.
    phase: f32 = 0,

    /// Whether the tail has already been read, so a plan built twice does not
    /// hear the end of a clip twice.
    flushed: bool = false,

    pub fn deinit(self: *Windower, gpa: std.mem.Allocator) void {
        self.held.deinit(gpa);
    }

    /// Adds samples already at the model's own rate. Calls `run` once per full
    /// window, with the window and its index.
    pub fn feed(
        self: *Windower,
        gpa: std.mem.Allocator,
        b: Binding,
        samples: []const f32,
        context: anytype,
        comptime run: fn (@TypeOf(context), []const f32, u64) void,
    ) !void {
        try self.held.appendSlice(gpa, samples);
        while (self.held.items.len >= b.window_samples) {
            run(context, self.held.items[0..b.window_samples], self.index);
            const hop = @min(b.hop_samples, self.held.items.len);
            std.mem.copyForwards(f32, self.held.items[0 .. self.held.items.len - hop], self.held.items[hop..]);
            self.held.shrinkRetainingCapacity(self.held.items.len - hop);
            self.index += 1;
        }
    }

    /// Reads what is left once no more sound is coming, padded with silence to
    /// the window the model asked for. Without this a clip shorter than one
    /// window is never heard at all, and every clip loses its tail.
    pub fn flush(
        self: *Windower,
        gpa: std.mem.Allocator,
        b: Binding,
        context: anytype,
        comptime run: fn (@TypeOf(context), []const f32, u64) void,
    ) !void {
        if (self.flushed) return;
        self.flushed = true;
        if (self.held.items.len == 0) return;
        try self.held.appendNTimes(gpa, 0, b.window_samples - @min(self.held.items.len, b.window_samples));
        run(context, self.held.items[0..b.window_samples], self.index);
        self.index += 1;
        self.held.clearRetainingCapacity();
    }
};

/// Resamples to the model's rate by linear interpolation, writing into `out`
/// and answering how much it wrote. Channels are folded to one, because a
/// recogniser hears a voice, not a stereo image.
pub fn resample(samples: []const f32, channels: u32, from_rate: u32, to_rate: u32, out: []f32) usize {
    const lanes = @max(channels, 1);
    const frames = samples.len / lanes;
    if (frames == 0 or from_rate == 0 or to_rate == 0) return 0;
    if (from_rate == to_rate) {
        const held = @min(frames, out.len);
        for (0..held) |i| {
            var sum: f32 = 0;
            for (0..lanes) |c| sum += samples[i * lanes + c];
            out[i] = sum / @as(f32, @floatFromInt(lanes));
        }
        return held;
    }
    const ratio = @as(f64, @floatFromInt(from_rate)) / @as(f64, @floatFromInt(to_rate));
    const want = @min(@as(usize, @intFromFloat(@as(f64, @floatFromInt(frames)) / ratio)), out.len);
    for (0..want) |i| {
        const at = @as(f64, @floatFromInt(i)) * ratio;
        const low: usize = @intFromFloat(@floor(at));
        const high = @min(low + 1, frames - 1);
        const mix: f32 = @floatCast(at - @floor(at));
        var a: f32 = 0;
        var b_sum: f32 = 0;
        for (0..lanes) |c| {
            a += samples[low * lanes + c];
            b_sum += samples[high * lanes + c];
        }
        const lanes_f = @as(f32, @floatFromInt(lanes));
        out[i] = (a / lanes_f) * (1 - mix) + (b_sum / lanes_f) * mix;
    }
    return want;
}

test "a binding is refused unless it describes a model that can run" {
    try t.expect(!usable(.{}));
    try t.expect(!usable(.{ .logits_tensor = 0, .class_count = 1, .time_steps = 8 }));
    try t.expect(!usable(.{ .logits_tensor = 0, .class_count = 4, .time_steps = 0 }));
    try t.expect(!usable(.{ .logits_tensor = 0, .class_count = 4, .time_steps = 8, .hop_samples = 32_000 }));
    try t.expect(usable(.{ .logits_tensor = 0, .class_count = 4, .time_steps = 8 }));
}

test "a window lands where its samples do on the item's own clock" {
    const b: Binding = .{ .logits_tensor = 0, .class_count = 4, .time_steps = 4, .sample_rate = 16000, .window_samples = 16000, .hop_samples = 8000 };
    try t.expectEqual(@as(i64, 0), windowStartUs(b, 0));
    try t.expectEqual(@as(i64, 1_000_000), windowEndUs(b, 0));
    try t.expectEqual(@as(i64, 500_000), windowStartUs(b, 1));
    try t.expectEqual(@as(i64, 1_500_000), windowEndUs(b, 1));
}

const Caught = struct {
    windows: usize = 0,
    first: f32 = 0,
    last_index: u64 = 0,

    fn take(self: *Caught, window: []const f32, index: u64) void {
        if (self.windows == 0) self.first = window[0];
        self.windows += 1;
        self.last_index = index;
    }
};

test "audio fed in uneven pieces still reaches the model one window at a time" {
    const b: Binding = .{ .logits_tensor = 0, .class_count = 4, .time_steps = 4, .sample_rate = 16000, .window_samples = 8, .hop_samples = 4 };
    var w: Windower = .{};
    defer w.deinit(t.allocator);
    var caught: Caught = .{};
    var ramp: [20]f32 = undefined;
    for (&ramp, 0..) |*v, i| v.* = @floatFromInt(i);
    try w.feed(t.allocator, b, ramp[0..3], &caught, Caught.take);
    try t.expectEqual(@as(usize, 0), caught.windows);
    try w.feed(t.allocator, b, ramp[3..20], &caught, Caught.take);
    // Twenty samples, an eight-sample window every four: windows at 0, 4 and 8.
    try t.expectEqual(@as(usize, 4), caught.windows);
    try t.expectEqual(@as(f32, 0), caught.first);
    try t.expectEqual(@as(u64, 3), caught.last_index);
}

test "a decoded window becomes a span on the item it was heard against" {
    const entries = [_][]const u8{ "a", "b" };
    const dict: Dictionary = .{ .entries = &entries };
    const b: Binding = .{ .logits_tensor = 0, .class_count = 3, .time_steps = 4, .sample_rate = 16000, .window_samples = 16000, .hop_samples = 16000 };
    // Steps: blank, class one, blank, class two.
    const scores = [_]f32{
        0.9, 0.05, 0.05,
        0.1, 0.8,  0.1,
        0.9, 0.05, 0.05,
        0.1, 0.1,  0.8,
    };
    var heard: [8]caption.Heard = @splat(.{});
    try t.expectEqual(@as(u32, 1), readWindow(&scores, b, dict, 2, 1, &heard));
    try t.expectEqualStrings("ab", heard[0].said());
    try t.expectEqual(@as(u32, 2), heard[0].item);
    try t.expect(heard[0].start_us >= 1_000_000);
    try t.expect(heard[0].end_us <= 2_000_000);
    try t.expect(heard[0].confidence > 0);

    // A window the model had nothing to say about is not a span at all.
    const silence = [_]f32{
        0.9, 0.05, 0.05,
        0.9, 0.05, 0.05,
        0.9, 0.05, 0.05,
        0.9, 0.05, 0.05,
    };
    try t.expectEqual(@as(u32, 0), readWindow(&silence, b, dict, 2, 0, &heard));
}

test "a window of several words is several spans, each at its own moment" {
    // Classes: blank, "a", a space, "b". Two words either side of the space.
    const entries = [_][]const u8{ "a", " ", "b" };
    const dict: Dictionary = .{ .entries = &entries };
    const b: Binding = .{ .logits_tensor = 0, .class_count = 4, .time_steps = 4, .sample_rate = 16000, .window_samples = 16000, .hop_samples = 16000 };
    const scores = [_]f32{
        0.1, 0.9, 0.0, 0.0,
        0.1, 0.0, 0.9, 0.0,
        0.9, 0.0, 0.0, 0.0,
        0.1, 0.0, 0.0, 0.9,
    };
    var heard: [8]caption.Heard = @splat(.{});
    try t.expectEqual(@as(u32, 2), readWindow(&scores, b, dict, 0, 0, &heard));
    try t.expectEqualStrings("a", heard[0].said());
    try t.expectEqualStrings("b", heard[1].said());
    // The second word is later in the window than the first, which is what
    // lets a sentence spoken across a cut land on the cuts holding its words.
    try t.expect(heard[1].start_us > heard[0].start_us);
    try t.expect(heard[0].end_us > heard[0].start_us);
}

test "a clip at another rate is heard at the rate the model wants" {
    var in: [96]f32 = undefined;
    for (&in, 0..) |*v, i| v.* = @as(f32, @floatFromInt(i % 2));
    var out: [96]f32 = undefined;
    // Half the rate, so half the frames, and stereo folded to one.
    const held = resample(&in, 2, 32000, 16000, &out);
    try t.expectEqual(@as(usize, 24), held);
    const same = resample(in[0..16], 1, 16000, 16000, &out);
    try t.expectEqual(@as(usize, 16), same);
    try t.expectEqual(@as(usize, 0), resample(&.{}, 1, 16000, 16000, &out));
}
