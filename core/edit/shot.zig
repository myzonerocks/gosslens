//! Where a clip changes shot and how good each shot is. Frames feed in one at
//! a time; a colour histogram that jumps and settles marks a cut, and each
//! shot carries the sharpness, exposure and motion a planner picks on. No
//! model, no second pass over the pixels.

const std = @import("std");
const medialib = @import("medialib");

/// The grid every frame reduces to before it is measured. Small enough that a
/// long clip costs little, large enough that a Laplacian still reads focus.
pub const grid_side = 96;
/// Bins per colour channel in the cut histogram.
pub const hist_bins = 16;
const hist_len = hist_bins * 3;

/// A shot shorter than this is a flash or a dropped frame, not a shot.
pub const min_shot_us: i64 = 400_000;
/// How unlike the frame before a frame must be before it can start a shot.
const cut_floor: f32 = 0.12;
/// How many deviations above the recent average that jump must also stand.
const cut_sigma: f32 = 3.0;
/// The trailing frames the running average is taken over.
const cut_window = 30;

/// One shot of a clip and what a planner needs to choose it. `score` folds the
/// rest into a single 0..1 ranking. Frozen layout.
pub const Shot = extern struct {
    start_us: i64 = 0,
    end_us: i64 = 0,
    /// The middle of the best second inside this shot.
    best_us: i64 = 0,
    score: f32 = 0,
    sharpness: f32 = 0,
    motion: f32 = 0,
    exposure: f32 = 0,
    /// Where the detail sits across the shot, in normalized coordinates.
    focus_x: f32 = 0.5,
    focus_y: f32 = 0.5,
};

/// A stretch of a clip chosen to fill a cut.
pub const Window = struct { start_us: i64, end_us: i64 };

const Sample = struct {
    t_us: i64,
    cut: f32,
    sharp: f32,
    luma: f32,
    motion: f32,
    clipped: f32,
    focus_x: f32 = 0.5,
    focus_y: f32 = 0.5,
};

fn clamp01(v: f32) f32 {
    return std.math.clamp(v, 0.0, 1.0);
}

/// Sharpness on the fixed grid, scaled to 0..1. The half-way point sits where
/// a hand-held phone frame in focus lands, so a blurred frame reads low and a
/// crisp one high without a per-clip calibration.
fn sharpScore(v: f64) f32 {
    return @floatCast(v / (v + 300.0));
}

/// How well a shot's movement suits a montage: a little drift is alive, a
/// locked-off frame is dull and a whip pan is unusable.
fn motionFitness(m: f32) f32 {
    const d = (m - 0.12) / 0.18;
    return @exp(-d * d);
}

/// How well exposed a frame is: full marks in the middle, falling off into
/// crushed shadow or blown highlight, less whatever fraction is clipped.
fn exposureScore(luma: f32, clipped: f32) f32 {
    const dark = @max(0.0, 0.15 - luma) / 0.15;
    const blown = @max(0.0, luma - 0.85) / 0.15;
    return clamp01(1.0 - dark - blown - clipped);
}

/// What one frame measures to on its own, which is all a still photo needs.
pub const Quality = struct {
    sharpness: f32 = 0,
    luma: f32 = 0,
    clipped: f32 = 0,
    /// Where the detail is, in normalized frame coordinates: the centroid of
    /// the luma gradient. A model that knows better overrides it.
    focus_x: f32 = 0.5,
    focus_y: f32 = 0.5,
    exposure: f32 = 0,
    /// Sharpness and exposure folded into one 0..1 ranking.
    score: f32 = 0,
};

const Reduced = struct {
    grid: [grid_side * grid_side]u8,
    hist: [hist_len]f32,
    quality: Quality,
};

/// Reduces an RGBA frame to the fixed grid, its colour histogram and its
/// quality, which is the one pass every other measurement here reads.
fn reduce(rgba: []const u8, width: usize, height: usize) Reduced {
    var out: Reduced = .{ .grid = undefined, .hist = @splat(0), .quality = .{} };
    var luma_sum: f64 = 0;
    var clipped: usize = 0;
    for (0..grid_side) |gy| {
        const sy = gy * height / grid_side;
        for (0..grid_side) |gx| {
            const sx = gx * width / grid_side;
            const at = (sy * width + sx) * 4;
            const r = rgba[at];
            const g = rgba[at + 1];
            const b = rgba[at + 2];
            out.hist[@as(usize, r) * hist_bins / 256] += 1;
            out.hist[hist_bins + @as(usize, g) * hist_bins / 256] += 1;
            out.hist[hist_bins * 2 + @as(usize, b) * hist_bins / 256] += 1;
            const y = (@as(u32, r) * 54 + @as(u32, g) * 183 + @as(u32, b) * 19) >> 8;
            out.grid[gy * grid_side + gx] = @truncate(y);
            luma_sum += @as(f64, @floatFromInt(y)) / 255.0;
            if (y < 4 or y > 251) clipped += 1;
        }
    }
    const cells: f32 = @floatFromInt(grid_side * grid_side);
    for (&out.hist) |*h| h.* /= cells * 3.0;

    // The gradient centroid, which is where a viewer's eye lands when nothing
    // better has been detected.
    var weight: f64 = 0;
    var wx: f64 = 0;
    var wy: f64 = 0;
    var gy: usize = 1;
    while (gy + 1 < grid_side) : (gy += 1) {
        var gx: usize = 1;
        while (gx + 1 < grid_side) : (gx += 1) {
            const c = out.grid[gy * grid_side + gx];
            const dx = @abs(@as(i32, out.grid[gy * grid_side + gx + 1]) - @as(i32, c));
            const dy = @abs(@as(i32, out.grid[(gy + 1) * grid_side + gx]) - @as(i32, c));
            const g: f64 = @floatFromInt(dx + dy);
            weight += g;
            wx += g * (@as(f64, @floatFromInt(gx)) + 0.5);
            wy += g * (@as(f64, @floatFromInt(gy)) + 0.5);
        }
    }
    const side: f64 = @floatFromInt(grid_side);
    if (weight > 1e-6) {
        out.quality.focus_x = @floatCast(wx / weight / side);
        out.quality.focus_y = @floatCast(wy / weight / side);
    }
    out.quality.sharpness = sharpScore(medialib.sharpness(&out.grid, grid_side, grid_side));
    out.quality.luma = @floatCast(luma_sum / @as(f64, cells));
    out.quality.clipped = @as(f32, @floatFromInt(clipped)) / cells;
    out.quality.exposure = exposureScore(out.quality.luma, out.quality.clipped);
    out.quality.score = clamp01(0.6 * out.quality.sharpness + 0.4 * out.quality.exposure);
    return out;
}

/// Measures one still. A frame too small or a buffer too short comes back at
/// the neutral defaults rather than erroring.
pub fn measure(rgba: []const u8, width: usize, height: usize) Quality {
    if (width == 0 or height == 0 or rgba.len < width * height * 4) return .{};
    return reduce(rgba, width, height).quality;
}

pub const Splitter = struct {
    gpa: std.mem.Allocator,
    samples: std.ArrayList(Sample) = .empty,
    prev_hist: [hist_len]f32 = @splat(0),
    prev_grid: [grid_side * grid_side]u8 = @splat(0),
    has_prev: bool = false,
    /// Boundaries settled so far, which is also the index of the shot being
    /// fed. A boundary cannot be judged until the frame after it arrives, so
    /// this lags one frame rather than guessing and taking it back.
    closed: u32 = 0,
    judged: usize = 0,
    last_cut_us: i64 = 0,

    pub fn init(gpa: std.mem.Allocator) Splitter {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Splitter) void {
        self.samples.deinit(self.gpa);
    }

    pub fn frameCount(self: *const Splitter) usize {
        return self.samples.items.len;
    }

    /// The sharpness of the frame most recently fed, so a caller can tell
    /// when a clip has reached a better frame than any before it.
    pub fn lastSharpness(self: *const Splitter) f32 {
        if (self.samples.items.len == 0) return 0;
        return self.samples.items[self.samples.items.len - 1].sharp;
    }

    pub fn duration(self: *const Splitter) i64 {
        if (self.samples.items.len == 0) return 0;
        return self.samples.items[self.samples.items.len - 1].t_us;
    }

    /// Measures one RGBA frame against the one before it. Frames must arrive in
    /// order; a frame out of order is ignored rather than corrupting the run.
    pub fn feed(self: *Splitter, rgba: []const u8, width: usize, height: usize, t_us: i64) !void {
        if (width == 0 or height == 0 or rgba.len < width * height * 4) return;
        if (self.samples.items.len > 0 and t_us <= self.samples.items[self.samples.items.len - 1].t_us) return;

        const m = reduce(rgba, width, height);
        const cells: f32 = @floatFromInt(grid_side * grid_side);

        var cut: f32 = 0;
        var motion: f32 = 0;
        if (self.has_prev) {
            var chi: f32 = 0;
            for (m.hist, self.prev_hist) |a, b| {
                const d = a - b;
                chi += d * d / (a + b + 1e-6);
            }
            // Chi-square over two unit-sum histograms tops out at two.
            cut = clamp01(chi / 2.0);
            var diff: u64 = 0;
            for (m.grid, self.prev_grid) |a, b| diff += @abs(@as(i32, a) - @as(i32, b));
            motion = clamp01(@as(f32, @floatFromInt(diff)) / cells / 255.0 * 6.0);
        }

        try self.samples.append(self.gpa, .{
            .t_us = t_us,
            .cut = cut,
            .sharp = m.quality.sharpness,
            .luma = m.quality.luma,
            .motion = motion,
            .clipped = m.quality.clipped,
            .focus_x = m.quality.focus_x,
            .focus_y = m.quality.focus_y,
        });
        self.prev_hist = m.hist;
        self.prev_grid = m.grid;
        self.has_prev = true;
        self.advanceBoundaries();
    }

    /// Whether sample `i` starts a new shot: a jump well above the recent
    /// average that the frames after it hold, so a camera flash is not a cut.
    fn isBoundary(self: *const Splitter, i: usize, last_cut_us: i64) bool {
        const s = self.samples.items;
        if (i == 0 or s[i].cut < cut_floor) return false;
        if (s[i].t_us - last_cut_us < min_shot_us) return false;
        // A cut comes out of a steady frame. Without this the frame that
        // returns from a flash reads as a second cut, because it is just as
        // unlike the white frame as the white frame was unlike the shot.
        if (s[i - 1].cut >= cut_floor) return false;
        const lo = if (i > cut_window) i - cut_window else 0;
        var sum: f32 = 0;
        var sq: f32 = 0;
        var n: f32 = 0;
        for (s[lo..i]) |p| {
            sum += p.cut;
            sq += p.cut * p.cut;
            n += 1;
        }
        if (n < 2) return s[i].cut >= cut_floor * 2;
        const mean = sum / n;
        const sd = @sqrt(@max(sq / n - mean * mean, 0));
        if (s[i].cut < mean + cut_sigma * sd) return false;
        // The new shot has to settle: a single frame that jumps and jumps back
        // is a flash or a dropped frame.
        if (i + 1 < s.len and s[i + 1].cut > s[i].cut * 0.6) return false;
        return true;
    }

    /// Every shot found, written into `out` in time order. Returns how many
    /// there were even when `out` could not hold them all, so a caller sizes a
    /// buffer and asks again.
    /// Which shot the frames arriving now belong to. Pairs with `shots`: the
    /// list it writes holds this many closed shots plus the open one.
    pub fn openShot(self: *const Splitter) u32 {
        return self.closed;
    }

    /// Settles every boundary question the newest frame made answerable.
    fn advanceBoundaries(self: *Splitter) void {
        const s = self.samples.items;
        if (s.len == 0) return;
        if (self.judged == 0 and self.closed == 0) self.last_cut_us = s[0].t_us;
        while (self.judged + 1 < s.len) {
            self.judged += 1;
            if (self.isBoundary(self.judged, self.last_cut_us)) {
                self.closed += 1;
                self.last_cut_us = s[self.judged].t_us;
            }
        }
    }

    pub fn shots(self: *const Splitter, out: []Shot) usize {
        const s = self.samples.items;
        if (s.len == 0) return 0;
        var found: usize = 0;
        var start: usize = 0;
        var last_cut_us: i64 = s[0].t_us;
        var i: usize = 1;
        while (i <= s.len) : (i += 1) {
            const ends = i == s.len or self.isBoundary(i, last_cut_us);
            if (!ends) continue;
            if (found < out.len) out[found] = self.summarize(start, i);
            found += 1;
            if (i < s.len) {
                last_cut_us = s[i].t_us;
                start = i;
            }
        }
        return found;
    }

    /// Folds samples `[from, to)` into one shot.
    fn summarize(self: *const Splitter, from: usize, to: usize) Shot {
        const s = self.samples.items[from..to];
        var sharp: f32 = 0;
        var luma: f32 = 0;
        var motion: f32 = 0;
        var clipped: f32 = 0;
        var fx: f32 = 0;
        var fy: f32 = 0;
        for (s) |p| {
            sharp += p.sharp;
            luma += p.luma;
            motion += p.motion;
            clipped += p.clipped;
            fx += p.focus_x;
            fy += p.focus_y;
        }
        const n: f32 = @floatFromInt(s.len);
        sharp /= n;
        luma /= n;
        motion /= n;
        clipped /= n;
        fx /= n;
        fy /= n;
        const exposure = exposureScore(luma, clipped);
        const end_us = if (to < self.samples.items.len) self.samples.items[to].t_us else s[s.len - 1].t_us;
        const best = self.bestWindow(s[0].t_us, end_us, 1_000_000);
        return .{
            .start_us = s[0].t_us,
            .end_us = end_us,
            .best_us = @divTrunc(best.start_us + best.end_us, 2),
            .score = clamp01(0.45 * sharp + 0.30 * exposure + 0.25 * motionFitness(motion)),
            .sharpness = sharp,
            .motion = motion,
            .exposure = exposure,
            .focus_x = fx,
            .focus_y = fy,
        };
    }

    /// The `want_us` stretch of `[start_us, end_us)` whose frames are sharpest
    /// and best exposed. A range shorter than what is wanted comes back whole.
    pub fn bestWindow(self: *const Splitter, start_us: i64, end_us: i64, want_us: i64) Window {
        const s = self.samples.items;
        if (s.len == 0 or end_us - start_us <= want_us or want_us <= 0) {
            return .{ .start_us = start_us, .end_us = end_us };
        }
        var best_from: i64 = start_us;
        var best_score: f32 = -1;
        for (s, 0..) |p, i| {
            if (p.t_us < start_us) continue;
            if (p.t_us + want_us > end_us) break;
            var acc: f32 = 0;
            var n: f32 = 0;
            for (s[i..]) |q| {
                if (q.t_us > p.t_us + want_us) break;
                acc += 0.6 * q.sharp + 0.4 * exposureScore(q.luma, q.clipped);
                n += 1;
            }
            if (n == 0) continue;
            const score = acc / n;
            if (score > best_score) {
                best_score = score;
                best_from = p.t_us;
            }
        }
        return .{ .start_us = best_from, .end_us = best_from + want_us };
    }
};

const t = std.testing;

/// A flat frame of one colour with a little deterministic detail, so sharpness
/// is not zero and two different colours are two different shots.
fn paint(buf: []u8, w: usize, h: usize, r: u8, g: u8, b: u8, detail: u8) void {
    for (0..w * h) |i| {
        const jitter: u8 = if ((i / 3 + i % 5) % 2 == 0) detail else 0;
        buf[i * 4] = r +| jitter;
        buf[i * 4 + 1] = g +| jitter;
        buf[i * 4 + 2] = b +| jitter;
        buf[i * 4 + 3] = 255;
    }
}

test "a clip that changes colour twice splits into three shots at the changes" {
    const gpa = t.allocator;
    const w = 128;
    const h = 128;
    const buf = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(buf);
    var sp = Splitter.init(gpa);
    defer sp.deinit();

    // Three seconds each, thirty frames a second, well past the shot floor.
    const colors = [3][3]u8{ .{ 200, 60, 60 }, .{ 60, 200, 60 }, .{ 60, 60, 200 } };
    var frame: i64 = 0;
    for (colors) |c| {
        for (0..90) |_| {
            paint(buf, w, h, c[0], c[1], c[2], 40);
            try sp.feed(buf, w, h, frame * 33_333);
            frame += 1;
        }
    }
    var out: [8]Shot = undefined;
    const n = sp.shots(&out);
    try t.expectEqual(@as(usize, 3), n);
    try t.expectEqual(@as(i64, 0), out[0].start_us);
    // Each boundary lands on the frame the colour changed.
    try t.expectApproxEqAbs(@as(f64, 3_000_000), @as(f64, @floatFromInt(out[1].start_us)), 40_000);
    try t.expectApproxEqAbs(@as(f64, 6_000_000), @as(f64, @floatFromInt(out[2].start_us)), 40_000);
    for (out[0..n]) |s| {
        try t.expect(s.end_us > s.start_us);
        try t.expect(s.best_us >= s.start_us and s.best_us <= s.end_us);
        try t.expect(s.score > 0);
    }
}

test "a single flashed frame is not a cut" {
    const gpa = t.allocator;
    const w = 64;
    const h = 64;
    const buf = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(buf);
    var sp = Splitter.init(gpa);
    defer sp.deinit();
    for (0..120) |i| {
        // One white frame in the middle of a steady grey shot.
        if (i == 60) paint(buf, w, h, 255, 255, 255, 0) else paint(buf, w, h, 90, 95, 100, 30);
        try sp.feed(buf, w, h, @as(i64, @intCast(i)) * 33_333);
    }
    var out: [8]Shot = undefined;
    try t.expectEqual(@as(usize, 1), sp.shots(&out));
}

test "the blurred half of a shot loses to the sharp half when a window is picked" {
    const gpa = t.allocator;
    const w = 96;
    const h = 96;
    const buf = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(buf);
    var sp = Splitter.init(gpa);
    defer sp.deinit();
    for (0..120) |i| {
        // The back half carries detail; the front half is flat and soft.
        paint(buf, w, h, 100, 110, 120, if (i < 60) 1 else 90);
        try sp.feed(buf, w, h, @as(i64, @intCast(i)) * 33_333);
    }
    const win = sp.bestWindow(0, 4_000_000, 1_000_000);
    try t.expect(win.start_us >= 1_800_000);
    try t.expectEqual(win.start_us + 1_000_000, win.end_us);
    // A window longer than the range comes back as the whole range.
    const whole = sp.bestWindow(0, 500_000, 1_000_000);
    try t.expectEqual(@as(i64, 0), whole.start_us);
    try t.expectEqual(@as(i64, 500_000), whole.end_us);
}

test "a blown frame scores below a well exposed one and an empty run reports nothing" {
    const gpa = t.allocator;
    const w = 64;
    const h = 64;
    const buf = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(buf);

    var blown = Splitter.init(gpa);
    defer blown.deinit();
    var fine = Splitter.init(gpa);
    defer fine.deinit();
    for (0..60) |i| {
        paint(buf, w, h, 254, 254, 254, 1);
        try blown.feed(buf, w, h, @as(i64, @intCast(i)) * 33_333);
        paint(buf, w, h, 120, 125, 130, 60);
        try fine.feed(buf, w, h, @as(i64, @intCast(i)) * 33_333);
    }
    var a: [2]Shot = undefined;
    var b: [2]Shot = undefined;
    _ = blown.shots(&a);
    _ = fine.shots(&b);
    try t.expect(b[0].exposure > a[0].exposure);
    try t.expect(b[0].score > a[0].score);

    var empty = Splitter.init(gpa);
    defer empty.deinit();
    var none: [1]Shot = undefined;
    try t.expectEqual(@as(usize, 0), empty.shots(&none));
    try t.expectEqual(@as(i64, 0), empty.duration());
    // A frame out of order never lands.
    try fine.feed(buf, w, h, 0);
    try t.expectEqual(@as(usize, 60), fine.frameCount());
}

test "a still is measured on its own and its focus lands on the detail" {
    const gpa = t.allocator;
    const w = 64;
    const h = 64;
    const buf = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(buf);
    // A flat field with a busy square in the lower right quarter.
    paint(buf, w, h, 110, 110, 110, 0);
    var seed: u32 = 5;
    for (40..60) |y| for (40..60) |x| {
        seed = seed *% 1664525 +% 1013904223;
        const v: u8 = @truncate(seed >> 20);
        buf[(y * w + x) * 4] = v;
        buf[(y * w + x) * 4 + 1] = v;
        buf[(y * w + x) * 4 + 2] = v;
    };
    const q = measure(buf, w, h);
    try t.expect(q.focus_x > 0.6 and q.focus_y > 0.6);
    try t.expect(q.sharpness > 0);
    try t.expect(q.exposure > 0.9);
    try t.expect(q.score > 0);
    // A buffer that cannot hold the frame is neutral, not a crash.
    try t.expectEqual(@as(f32, 0.5), measure(buf[0..16], w, h).focus_x);
    try t.expectEqual(@as(f32, 0), measure(buf, 0, 0).score);
}

test "a clip reports the sharpness of the frame just fed" {
    const gpa = t.allocator;
    const w = 64;
    const h = 64;
    const buf = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(buf);
    var sp = Splitter.init(gpa);
    defer sp.deinit();
    try t.expectEqual(@as(f32, 0), sp.lastSharpness());
    paint(buf, w, h, 100, 100, 100, 2);
    try sp.feed(buf, w, h, 0);
    const soft = sp.lastSharpness();
    paint(buf, w, h, 100, 100, 100, 90);
    try sp.feed(buf, w, h, 33_333);
    try t.expect(sp.lastSharpness() > soft);
}

test "the shot holds the frozen layout the boundary carries" {
    try t.expectEqual(@as(usize, 48), @sizeOf(Shot));
    try t.expectEqual(@as(usize, 24), @offsetOf(Shot, "score"));
    try t.expectEqual(@as(usize, 40), @offsetOf(Shot, "focus_x"));
}

test "the open shot index keeps step with the shots a split would report" {
    const gpa = t.allocator;
    const w = 128;
    const h = 128;
    const buf = try gpa.alloc(u8, w * h * 4);
    defer gpa.free(buf);
    var sp = Splitter.init(gpa);
    defer sp.deinit();
    try t.expectEqual(@as(u32, 0), sp.openShot());

    const colors = [3][3]u8{ .{ 200, 60, 60 }, .{ 60, 200, 60 }, .{ 60, 60, 200 } };
    var frame: i64 = 0;
    var out: [8]Shot = undefined;
    for (colors) |c| {
        for (0..90) |_| {
            paint(buf, w, h, c[0], c[1], c[2], 40);
            try sp.feed(buf, w, h, frame * 33_333);
            frame += 1;
            // The walk settles a boundary one frame late, which is the most
            // the open index may ever trail what a full split would say.
            const split = sp.shots(&out);
            try t.expect(sp.openShot() + 1 == split or sp.openShot() + 2 == split);
        }
    }
    try t.expectEqual(@as(usize, 3), sp.shots(&out));
    try t.expectEqual(@as(u32, 2), sp.openShot());
}
