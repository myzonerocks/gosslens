//! Matching content against references the host already holds. The engine
//! knows nothing about who owns what: it reports that a picture resembles a
//! reference it was given, with how closely, and the host owns the rights and
//! the decision. A resemblance is a finding about pixels, never a licence.

const std = @import("std");
const taxonomy = @import("taxonomy.zig");
const evidence = @import("evidence.zig");

/// The side of the grid the hash is taken over, and the side of the
/// low-frequency block kept from it. Thirty-two into eight is the usual
/// trade: small enough to survive rescaling and recompression, large enough
/// that two unrelated pictures rarely land close together.
pub const grid = 32;
pub const block = 8;
pub const bits = block * block;

/// One reference the host registered. The number is the host's own: the engine
/// never learns what it names.
pub const Reference = struct {
    id: u32,
    hash: u64,
};

/// What the closest reference was and how close. `similarity` is one when
/// every bit agrees and zero when none does, which orders candidates and is
/// not a probability that two pictures are the same work.
pub const Hit = struct {
    id: u32,
    distance: u32,
    similarity: f32,
};

/// How many readings one cell averages in each axis. Averaging every pixel
/// under a cell would make the work grow with the frame for a hash that barely
/// changed; sixteen readings a cell survives rescaling and recompression and
/// costs the same at every resolution.
pub const per_cell = 4;

/// The mean of each cell of a `grid` by `grid` sampling of the picture's luma.
/// Sampling rather than scaling is what keeps this cheap enough to run on
/// every frame of a live camera, and the cost is the same whatever the frame.
pub fn sample(luma: []const u8, width: u32, height: u32, stride: u32, out: *[grid * grid]f32) bool {
    if (width == 0 or height == 0 or stride < width) return false;
    if (luma.len < @as(usize, stride) * (height - 1) + width) return false;
    for (0..grid) |gy| {
        const y0 = @as(usize, gy) * height / grid;
        const y1 = @max(y0 + 1, @as(usize, gy + 1) * height / grid);
        const ystep = @max(1, (y1 - y0) / per_cell);
        for (0..grid) |gx| {
            const x0 = @as(usize, gx) * width / grid;
            const x1 = @max(x0 + 1, @as(usize, gx + 1) * width / grid);
            const xstep = @max(1, (x1 - x0) / per_cell);
            var total: u32 = 0;
            var cells: u32 = 0;
            var y = y0;
            while (y < y1 and y < height) : (y += ystep) {
                var x = x0;
                while (x < x1 and x < width) : (x += xstep) {
                    total += luma[y * stride + x];
                    cells += 1;
                }
            }
            out[gy * grid + gx] = if (cells == 0) 0 else @as(f32, @floatFromInt(total)) / @as(f32, @floatFromInt(cells));
        }
    }
    return true;
}

fn dctRow(src: []const f32, dst: []f32) void {
    for (0..block) |u| {
        var total: f32 = 0;
        for (src, 0..) |v, x| {
            const angle = std.math.pi * (@as(f32, @floatFromInt(x)) + 0.5) * @as(f32, @floatFromInt(u)) / @as(f32, @floatFromInt(grid));
            total += v * @cos(angle);
        }
        dst[u] = total;
    }
}

/// The hash of a sampled grid: the low-frequency block of its 2D cosine
/// transform, each coefficient a bit for whether it sits above the median of
/// the block. The median rather than the mean is what keeps one very bright
/// corner from flipping every bit.
pub fn hashGrid(cells: *const [grid * grid]f32) u64 {
    var rows: [grid * block]f32 = @splat(0);
    for (0..grid) |y| dctRow(cells[y * grid ..][0..grid], rows[y * block ..][0..block]);
    var coeffs: [bits]f32 = @splat(0);
    var column: [grid]f32 = @splat(0);
    for (0..block) |u| {
        for (0..grid) |y| column[y] = rows[y * block + u];
        var out: [block]f32 = @splat(0);
        dctRow(&column, &out);
        for (0..block) |v| coeffs[v * block + u] = out[v];
    }
    // The DC term carries the picture's overall brightness, which says nothing
    // about what it shows, so it is held out of the median and of the hash.
    var rest: [bits - 1]f32 = @splat(0);
    var n: usize = 0;
    for (coeffs, 0..) |c, i| {
        if (i == 0) continue;
        rest[n] = c;
        n += 1;
    }
    std.mem.sort(f32, rest[0..n], {}, std.sort.asc(f32));
    const median = rest[n / 2];
    var out: u64 = 0;
    for (coeffs, 0..) |c, i| {
        if (i == 0) continue;
        if (c > median) out |= @as(u64, 1) << @intCast(i);
    }
    return out;
}

/// How much a picture's cells must vary before it is worth hashing at all.
/// Below this a frame is a wall, a lens cap or a fade, and every such frame
/// hashes alike: matching one against another would call two blank pictures
/// the same work.
pub const min_spread: f32 = 2.0;

/// How far the sampled cells spread around their own mean, in luma steps.
pub fn spread(cells: *const [grid * grid]f32) f32 {
    var total: f32 = 0;
    for (cells) |v| total += v;
    const mean = total / @as(f32, @floatFromInt(cells.len));
    var variance: f32 = 0;
    for (cells) |v| variance += (v - mean) * (v - mean);
    return @sqrt(variance / @as(f32, @floatFromInt(cells.len)));
}

/// The hash of a picture's luma plane. Null when the plane cannot be read, and
/// null when the picture carries too little structure to tell apart from any
/// other blank one, because a hash nobody should compare is worse than none.
pub fn hash(luma: []const u8, width: u32, height: u32, stride: u32) ?u64 {
    var cells: [grid * grid]f32 = @splat(0);
    if (!sample(luma, width, height, stride, &cells)) return null;
    if (!(spread(&cells) >= min_spread)) return null;
    return hashGrid(&cells);
}

/// The closest reference to `h`, or null when the host registered none. Every
/// reference is compared, because a host with a short list wants the closest
/// and one with a long list wants the same answer rather than a faster guess.
pub fn best(refs: []const Reference, h: u64) ?Hit {
    var hit: ?Hit = null;
    for (refs) |r| {
        const distance = @popCount(r.hash ^ h);
        if (hit == null or distance < hit.?.distance) {
            hit = .{
                .id = r.id,
                .distance = distance,
                .similarity = 1.0 - @as(f32, @floatFromInt(distance)) / @as(f32, @floatFromInt(bits)),
            };
        }
    }
    return hit;
}

/// An observation for a hit at or above `threshold`, and none below it. The
/// category is the visual-reference one: what the match means for a right to
/// publish is the host's, and the engine never says.
pub fn observe(hit: Hit, threshold: f32, start_us: i64, end_us: i64, model_digest: u64) ?evidence.Observation {
    if (!(hit.similarity >= threshold)) return null;
    const category = taxonomy.byName("match.reference_visual") orelse return null;
    return .{
        .category = category.id,
        .score = std.math.clamp(hit.similarity, 0, 1),
        .calibration = .raw,
        .start_us = start_us,
        .end_us = end_us,
        .model_digest = model_digest,
    };
}

const t = std.testing;

fn fill(buf: []u8, width: u32, height: u32, f: *const fn (u32, u32) u8) void {
    for (0..height) |y| {
        for (0..width) |x| buf[y * width + x] = f(@intCast(x), @intCast(y));
    }
}

fn ramp(x: u32, _: u32) u8 {
    return @intCast(@min(x * 2, 255));
}

fn bands(x: u32, y: u32) u8 {
    return if (((x / 8) + (y / 8)) % 2 == 0) 20 else 230;
}

test "the same picture at two sizes hashes close and a different one does not" {
    var big: [128 * 128]u8 = undefined;
    fill(&big, 128, 128, ramp);
    var small: [64 * 64]u8 = undefined;
    fill(&small, 64, 64, &struct {
        fn f(x: u32, _: u32) u8 {
            return @intCast(@min(x * 4, 255));
        }
    }.f);
    const a = hash(&big, 128, 128, 128).?;
    const b = hash(&small, 64, 64, 64).?;
    var other: [128 * 128]u8 = undefined;
    fill(&other, 128, 128, bands);
    const c = hash(&other, 128, 128, 128).?;
    const near = @popCount(a ^ b);
    const far = @popCount(a ^ c);
    try t.expect(near < far);
    try t.expect(near <= 8);
}

fn textured(x: u32, y: u32) u8 {
    const v = (x * 3 + y * 5) % 160 + (x *% y) % 40;
    return @intCast(@min(v, 200));
}

test "a sixteen times wider frame costs the same and still hashes close" {
    const pattern = struct {
        fn at(x: u32, y: u32, side: u32) u8 {
            const sx = x * 64 / side;
            const sy = y * 64 / side;
            return textured(sx, sy);
        }
    };
    var small: [64 * 64]u8 = undefined;
    for (0..64) |y| {
        for (0..64) |x| small[y * 64 + x] = pattern.at(@intCast(x), @intCast(y), 64);
    }
    const big = try std.testing.allocator.alloc(u8, 1024 * 1024);
    defer std.testing.allocator.free(big);
    for (0..1024) |y| {
        for (0..1024) |x| big[y * 1024 + x] = pattern.at(@intCast(x), @intCast(y), 1024);
    }
    const a = hash(&small, 64, 64, 64).?;
    const b = hash(big, 1024, 1024, 1024).?;
    try t.expect(@popCount(a ^ b) <= 8);
}

test "brightness alone does not change the hash" {
    var plain: [64 * 64]u8 = undefined;
    fill(&plain, 64, 64, textured);
    var brighter: [64 * 64]u8 = undefined;
    for (plain, 0..) |v, i| brighter[i] = @intCast(@min(@as(u32, v) + 20, 255));
    try t.expectEqual(hash(&plain, 64, 64, 64).?, hash(&brighter, 64, 64, 64).?);
}

test "a picture with nothing in it is not hashed, so two blanks never match" {
    var flat: [64 * 64]u8 = @splat(128);
    try t.expect(hash(&flat, 64, 64, 64) == null);
    // One bright pixel in four thousand is still a wall.
    flat[0] = 255;
    try t.expect(hash(&flat, 64, 64, 64) == null);
    var real: [64 * 64]u8 = undefined;
    fill(&real, 64, 64, textured);
    try t.expect(hash(&real, 64, 64, 64) != null);
}

test "a plane shorter than its own geometry is refused rather than read past" {
    var tiny: [16]u8 = @splat(0);
    try t.expect(hash(&tiny, 64, 64, 64) == null);
    try t.expect(hash(&tiny, 0, 64, 64) == null);
    try t.expect(hash(&tiny, 64, 64, 2) == null);
}

test "the closest reference wins and an empty set answers nothing" {
    const refs = [_]Reference{
        .{ .id = 7, .hash = 0b1011 },
        .{ .id = 9, .hash = 0b1111 },
    };
    const hit = best(&refs, 0b1111).?;
    try t.expectEqual(@as(u32, 9), hit.id);
    try t.expectEqual(@as(u32, 0), hit.distance);
    try t.expectEqual(@as(f32, 1), hit.similarity);
    try t.expect(best(&.{}, 0) == null);
}

test "a hit below the threshold is reported as nothing at all" {
    const weak: Hit = .{ .id = 3, .distance = 40, .similarity = 0.375 };
    try t.expect(observe(weak, 0.9, 0, 0, 0) == null);
    const strong: Hit = .{ .id = 3, .distance = 2, .similarity = 0.96875 };
    const o = observe(strong, 0.9, 100, 200, 5).?;
    try t.expect(o.valid());
    try t.expectEqual(taxonomy.byName("match.reference_visual").?.id, o.category);
    try t.expectEqual(@as(i64, 200), o.end_us);
    try t.expectEqual(@as(u64, 5), o.model_digest);
}

/// Words shorter than this carry no signal of their own and only make two
/// unrelated texts look alike.
pub const min_word = 2;

/// Folds a byte of text to the lower-case ASCII letter or digit it stands for,
/// or zero when it is a separator. Everything above ASCII folds to one letter
/// so a diacritic does not make a different word, which is crude and the same
/// crudeness both sides of a comparison.
fn foldByte(c: u8) u8 {
    if (c >= 'a' and c <= 'z') return c;
    if (c >= 'A' and c <= 'Z') return c + 32;
    if (c >= '0' and c <= '9') return c;
    if (c >= 0x80) return 'z';
    return 0;
}

/// A 64-bit similarity hash over a text's words: each word votes on every bit
/// and the majority wins, so changing a few words moves a few bits rather
/// than all of them. It finds a copy and a lightly edited copy. It does not
/// find a paraphrase, and nothing here claims it does.
pub fn hashText(text: []const u8) ?u64 {
    var votes: [64]i32 = @splat(0);
    var word: [64]u8 = undefined;
    var len: usize = 0;
    var words: u32 = 0;
    var i: usize = 0;
    while (i <= text.len) : (i += 1) {
        const folded: u8 = if (i < text.len) foldByte(text[i]) else 0;
        if (folded != 0) {
            if (len < word.len) {
                word[len] = folded;
                len += 1;
            }
            continue;
        }
        if (len >= min_word) {
            const h = std.hash.Wyhash.hash(0, word[0..len]);
            for (0..64) |bit| {
                const set = (h >> @intCast(bit)) & 1 == 1;
                votes[bit] += if (set) 1 else -1;
            }
            words += 1;
        }
        len = 0;
    }
    // A text with almost no words in it hashes like every other, the same
    // reason a blank picture is refused rather than hashed.
    if (words < 3) return null;
    var out: u64 = 0;
    for (0..64) |bit| {
        if (votes[bit] > 0) out |= @as(u64, 1) << @intCast(bit);
    }
    return out;
}

/// How many samples one audio hash covers. A window shorter than this holds
/// too little to tell two recordings apart.
pub const audio_window = 4096;

/// A 64-bit hash of one window of mono audio: the sign of the change in energy
/// between neighbouring frequency bands, which is what survives a re-encode
/// and a change in volume. One window is not a match on its own; a host
/// enrols a track as a run of these and matches the run.
pub fn hashAudio(samples: []const f32) ?u64 {
    if (samples.len < audio_window) return null;
    const band_count = 65;
    var energy: [band_count]f64 = @splat(0);
    const per = samples.len / band_count;
    if (per == 0) return null;
    var total: f64 = 0;
    for (0..band_count) |b| {
        var sum: f64 = 0;
        for (samples[b * per ..][0..per]) |v| {
            if (!std.math.isFinite(v)) return null;
            sum += @as(f64, v) * @as(f64, v);
        }
        energy[b] = sum;
        total += sum;
    }
    // Silence hashes like every other silence.
    if (!(total > 0)) return null;
    var out: u64 = 0;
    for (0..64) |b| {
        if (energy[b + 1] > energy[b]) out |= @as(u64, 1) << @intCast(b);
    }
    return out;
}

test "a text and a lightly edited copy hash close, a different one does not" {
    const a = hashText("the quick brown fox jumps over the lazy dog near the river bank").?;
    const b = hashText("the quick brown fox jumped over the lazy dog near the river bank").?;
    const c = hashText("entirely unrelated prose about shipping containers and harbour cranes").?;
    try t.expect(@popCount(a ^ b) < @popCount(a ^ c));
    try t.expect(@popCount(a ^ b) <= 16);
}

test "case, punctuation and spacing do not change a text hash" {
    const a = hashText("the quick brown fox jumps over the lazy dog").?;
    const b = hashText("  THE,  quick... Brown   fox!! jumps -- over the LAZY dog?  ").?;
    try t.expectEqual(a, b);
}

test "a text with nothing in it is not hashed" {
    try t.expect(hashText("") == null);
    try t.expect(hashText("a b c") == null);
    try t.expect(hashText("!!! ??? ...") == null);
}

test "audio hashes by the shape of its spectrum, not its volume" {
    var quiet: [audio_window]f32 = undefined;
    var loud: [audio_window]f32 = undefined;
    for (0..audio_window) |i| {
        const x: f32 = @floatFromInt(i);
        const v = @sin(x * 0.05) * 0.1 + @sin(x * 0.31) * 0.05;
        quiet[i] = v;
        loud[i] = v * 8;
    }
    try t.expectEqual(hashAudio(&quiet).?, hashAudio(&loud).?);
    var other: [audio_window]f32 = undefined;
    for (0..audio_window) |i| {
        const x: f32 = @floatFromInt(i);
        other[i] = @sin(x * 1.7) * 0.4;
    }
    try t.expect(hashAudio(&other).? != hashAudio(&quiet).?);
}

test "silence and a window too short are refused rather than hashed" {
    var silent: [audio_window]f32 = @splat(0);
    try t.expect(hashAudio(&silent) == null);
    var short: [16]f32 = @splat(0.5);
    try t.expect(hashAudio(&short) == null);
    var broken: [audio_window]f32 = @splat(0.5);
    broken[10] = std.math.nan(f32);
    try t.expect(hashAudio(&broken) == null);
}
