//! Measures a matte against a frozen evaluation set: the patches are named and
//! digested in spec/matte-benchmark.txt, so the same pictures are read every
//! time and two versions of a model can be compared rather than two corpora.
//! Writing the list is one mode, reading it back and scoring is the other.

const std = @import("std");
const png = @import("png");
const matte = @import("instance_matte");

const Patch = struct {
    name: []const u8,
    in: [matte.input]f32,
    want: [matte.pixels]f32,
    others: [matte.pixels]f32,
    drawn_here: bool,
};

fn digestOf(bytes: []const u8) [64]u8 {
    var sum: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &sum, .{});
    var held: [64]u8 = undefined;
    _ = std.fmt.bufPrint(&held, "{x}", .{&sum}) catch unreachable;
    return held;
}

/// One patch as the cutters and the drawer write it: the picture, the person
/// the matte is asked about, whoever else is in the window, and the line the
/// engine hands in beside it.
fn readPatch(gpa: std.mem.Allocator, io: std.Io, root: []const u8, name: []const u8, drawn_here: bool, out_digest: ?*[64]u8) !?Patch {
    const img_path = try std.fmt.allocPrint(gpa, "{s}/{s}.img.png", .{ root, name });
    const msk_path = try std.fmt.allocPrint(gpa, "{s}/{s}.msk.png", .{ root, name });
    const oth_path = try std.fmt.allocPrint(gpa, "{s}/{s}.oth.png", .{ root, name });
    const told_path = try std.fmt.allocPrint(gpa, "{s}/{s}.json", .{ root, name });
    const img_bytes = std.Io.Dir.cwd().readFileAlloc(io, img_path, gpa, .limited(8 << 20)) catch return null;
    const msk_bytes = std.Io.Dir.cwd().readFileAlloc(io, msk_path, gpa, .limited(8 << 20)) catch return null;
    const oth_bytes = std.Io.Dir.cwd().readFileAlloc(io, oth_path, gpa, .limited(8 << 20)) catch return null;
    const told = std.Io.Dir.cwd().readFileAlloc(io, told_path, gpa, .limited(4 << 10)) catch return null;
    if (out_digest) |held| {
        // The picture and the alpha together: a set is frozen by what it holds.
        const both = try std.mem.concat(gpa, u8, &.{ img_bytes, msk_bytes, oth_bytes, told });
        held.* = digestOf(both);
    }
    const image = png.decodeRgba(gpa, img_bytes) catch return null;
    const mask = png.decodeRgba(gpa, msk_bytes) catch return null;
    const theirs = png.decodeRgba(gpa, oth_bytes) catch return null;
    if (image.width != matte.side or mask.width != matte.side or theirs.width != matte.side) return null;

    var patch: Patch = .{ .name = name, .in = @splat(0), .want = @splat(0), .others = @splat(0), .drawn_here = drawn_here };
    matte.fillPicture(image.pixels, &patch.in);
    for (0..matte.pixels) |i| {
        const at = i * 4;
        patch.want[i] = @as(f32, @floatFromInt(mask.pixels[at])) / 255.0;
        patch.others[i] = @as(f32, @floatFromInt(theirs.pixels[at])) / 255.0;
    }
    var head: [2]f32 = .{ 0.5, 0.3 };
    var hip: [2]f32 = .{ 0.5, 0.7 };
    readLine(told, &head, &hip);
    var near: [matte.pixels]f32 = undefined;
    matte.nearness(head, hip, &near);
    @memcpy(patch.in[matte.pixels..][0..matte.pixels], &near);
    return patch;
}

fn readLine(told: []const u8, head: *[2]f32, hip: *[2]f32) void {
    const pairs = [_]struct { key: []const u8, into: *[2]f32 }{ .{ .key = "\"head\": [", .into = head }, .{ .key = "\"hip\": [", .into = hip } };
    for (pairs) |pair| {
        const at = std.mem.indexOf(u8, told, pair.key) orelse continue;
        var walk = std.mem.splitScalar(u8, told[at + pair.key.len ..], ',');
        const first = walk.next() orelse continue;
        const second = walk.next() orelse continue;
        pair.into[0] = std.fmt.parseFloat(f32, std.mem.trim(u8, first, " ")) catch pair.into[0];
        pair.into[1] = std.fmt.parseFloat(f32, std.mem.trimEnd(u8, std.mem.trim(u8, second, " "), "]")) catch pair.into[1];
    }
}

const Score = struct {
    overlap: f64 = 0,
    kept: f64 = 0,
    leaked: f64 = 0,
    astray_kept: f64 = 0,
    astray_all: f64 = 0,
    gap: f64 = 0,
    cells: f64 = 0,
    said: [10]f64 = @splat(0),
    was: [10]f64 = @splat(0),
    in_bucket: [10]f64 = @splat(0),
    counted: f64 = 0,

    fn read(self: *Score, net: *matte.Net, patch: *const Patch) void {
        var out: [matte.pixels]f32 = undefined;
        net.matte(&patch.in, &out);
        var both: f64 = 0;
        var either: f64 = 0;
        var all: f64 = 0;
        var theirs: f64 = 0;
        var took: f64 = 0;
        for (out, patch.want, patch.others, 0..) |o, w, other, i| {
            const mine: f64 = if (o > 0.5) 1 else 0;
            both += mine * w;
            either += @max(mine, @as(f64, w));
            all += w;
            const only_theirs = other * (1 - w);
            theirs += only_theirs;
            took += only_theirs * mine;
            self.gap += @abs(@as(f64, o) - @as(f64, w));
            self.cells += 1;
            const bucket = @min(@as(usize, @intFromFloat(o * 10)), 9);
            self.said[bucket] += o;
            self.was[bucket] += w;
            self.in_bucket[bucket] += 1;
            if (w > 0.5 and patch.in[matte.pixels + i] < 0.25) {
                self.astray_all += 1;
                self.astray_kept += mine;
            }
        }
        if (either > 0) self.overlap += both / either;
        if (all > 0) self.kept += both / all;
        if (theirs > 0) self.leaked += took / theirs;
        self.counted += 1;
    }

    /// How far what it says sits from how often it is right, over ten bands.
    fn calibration(self: *const Score) f64 {
        var off: f64 = 0;
        for (self.said, self.was, self.in_bucket) |said, was, cells| {
            if (cells < 1) continue;
            off += cells * @abs(said / cells - was / cells);
        }
        return off / @max(self.cells, 1);
    }

    fn say(self: *const Score, name: []const u8) void {
        const held = @max(self.counted, 1);
        std.debug.print("matte_eval: {s}: overlap {d:.4}, kept {d:.4}, leaked {d:.4}, recovered {d:.4} of what the line puts elsewhere, absolute error {d:.4}, confidence off by {d:.4}, over {d:.0} patch(es)\n", .{
            name,
            self.overlap / held,
            self.kept / held,
            self.leaked / held,
            self.astray_kept / @max(self.astray_all, 1),
            self.gap / @max(self.cells, 1),
            self.calibration(),
            self.counted,
        });
    }
};

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const mode = args.next() orelse "--read";
    // Two sets, never mixed: the frozen one is read as often as a change needs
    // reading, the sealed one is read at the end and every read is recorded.
    const sealed = std.mem.endsWith(u8, mode, "-sealed");
    const listing_path = if (sealed) "spec/matte-final.txt" else "spec/matte-benchmark.txt";
    const ledger_path = "spec/matte-final-reads.txt";

    if (std.mem.startsWith(u8, mode, "--write")) {
        // Freezing the set: every patch under the given roots, named and
        // digested, so a later run reads the same pictures or says it cannot.
        var listing: std.Io.Writer.Allocating = .init(gpa);
        try listing.writer.writeAll(if (sealed)
            \\# The sealed set the instance matte is judged on once a version is finished.
            \\# Nothing here is in the frozen set or in any training corpus: it comes from
            \\# a split neither has touched. Every read is appended to
            \\# spec/matte-final-reads.txt, so tuning against it would be plain to see.
            \\
        else
            \\# The frozen set the instance matte is measured on: each line a patch and the
            \\# digest of its picture, alpha, other people and body line. Drawn ones come
            \\# from this engine, photographed ones from openly licensed pictures and their
            \\# published masks. A line names the corpus, never a path.
            \\
        );
        // A sealed line the frozen set already holds is not sealed at all.
        const frozen = std.Io.Dir.cwd().readFileAlloc(io, "spec/matte-benchmark.txt", gpa, .limited(16 << 20)) catch "";
        var written: usize = 0;
        var overlapping: usize = 0;
        while (args.next()) |root| {
            const drawn_here = std.mem.indexOf(u8, root, "drawn") != null;
            const corpus: []const u8 = if (drawn_here) "drawn" else "photographed";
            var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch continue;
            defer dir.close(io);
            var walk = dir.iterate();
            while (try walk.next(io)) |entry| {
                if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".img.png")) continue;
                const name = entry.name[0 .. entry.name.len - ".img.png".len];
                var digest: [64]u8 = undefined;
                const patch = try readPatch(gpa, io, root, name, drawn_here, &digest);
                if (patch == null) continue;
                // By digest, never by name: the drawer numbers its patches from
                // zero whatever seed it draws at, so names collide across sets
                // that hold entirely different pictures.
                if (sealed and std.mem.indexOf(u8, frozen, &digest) != null) {
                    overlapping += 1;
                    continue;
                }
                try listing.writer.print("{s} {s} {s}\n", .{ corpus, name, digest });
                written += 1;
            }
        }
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = listing_path, .data = listing.writer.buffered() });
        std.debug.print("matte_eval: froze {d} patch(es) into {s}, {d} left out as already frozen\n", .{ written, listing_path, overlapping });
        return 0;
    }

    // A diagnosis rather than a score: the photographed half read with its
    // line, with no line, and binned by how far the line sat from the person,
    // so a fault in the conditioning shows apart from one in the picture.
    const diagnose = std.mem.eql(u8, mode, "--diagnose");
    const model_path = args.next() orelse ".models/instance_matte.onnx";
    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, model_path, gpa, .limited(32 << 20));
    const model_digest = digestOf(bytes);
    var net = matte.read(gpa, bytes) orelse {
        std.debug.print("matte_eval: {s} is not a matte this engine reads\n", .{model_path});
        return 1;
    };
    const listing = std.Io.Dir.cwd().readFileAlloc(io, listing_path, gpa, .limited(16 << 20)) catch {
        std.debug.print("matte_eval: {s} is not there; write it first with --write\n", .{listing_path});
        return 1;
    };

    var drawn_score: Score = .{};
    var shot_score: Score = .{};
    var with_line: Score = .{};
    var without_line: Score = .{};
    var drift_scores: [4]Score = @splat(.{});
    var missing: usize = 0;
    var changed: usize = 0;
    // Where each corpus sits on this machine: the manifest names the corpus,
    // never a path, so the set is the same set wherever it is kept.
    const drawn_root = args.next() orelse "/private/tmp/matte-bench-drawn";
    const shot_root = args.next() orelse "/private/tmp/matte-bench-shot";
    var lines = std.mem.splitScalar(u8, listing, '\n');
    while (lines.next()) |line| {
        if (line.len == 0 or line[0] == '#') continue;
        var parts = std.mem.splitScalar(u8, line, ' ');
        const corpus = parts.next() orelse continue;
        const name = parts.next() orelse continue;
        const want_digest = parts.next() orelse continue;
        const drawn_here = std.mem.eql(u8, corpus, "drawn");
        const root = if (drawn_here) drawn_root else shot_root;
        var digest: [64]u8 = undefined;
        const patch = try readPatch(gpa, io, root, name, drawn_here, &digest);
        if (patch == null) {
            missing += 1;
            continue;
        }
        if (!std.mem.eql(u8, &digest, want_digest)) {
            changed += 1;
            continue;
        }
        if (diagnose and !patch.?.drawn_here) {
            var held = patch.?;
            // Where the person actually is against where the line says: the
            // mean column of their alpha against the line's own column.
            var mass: f64 = 0;
            var column_sum: f64 = 0;
            var line_x: f64 = 0;
            for (0..matte.pixels) |i| {
                mass += held.want[i];
                column_sum += held.want[i] * @as(f64, @floatFromInt(i % matte.side));
                if (held.in[matte.pixels + i] > 0.98) line_x = @floatFromInt(i % matte.side);
            }
            const drift = if (mass > 0) @abs(column_sum / mass - line_x) / @as(f64, matte.side) else 0;
            const bin: usize = @min(@as(usize, @intFromFloat(drift * 20)), 3);
            drift_scores[bin].read(&net, &held);
            with_line.read(&net, &held);
            @memset(held.in[matte.pixels..][0..matte.pixels], 0);
            without_line.read(&net, &held);
            continue;
        }
        if (patch.?.drawn_here) drawn_score.read(&net, &patch.?) else shot_score.read(&net, &patch.?);
    }
    if (diagnose) {
        with_line.say("photographed, with the line it was given");
        without_line.say("photographed, with no line at all");
        const names = [_][]const u8{ "line within 5% of the person", "line 5 to 10% off", "line 10 to 15% off", "line over 15% off" };
        for (drift_scores, names) |score, name| {
            if (score.counted > 0) score.say(name);
        }
        return 0;
    }
    if (drawn_score.counted + shot_score.counted < 1) {
        std.debug.print("matte_eval: nothing of the frozen set is on disk; {d} missing, {d} changed\n", .{ missing, changed });
        return 1;
    }
    drawn_score.say("drawn here");
    shot_score.say("photographed");
    var both: Score = .{};
    inline for (.{ drawn_score, shot_score }) |held| {
        for (&both.said, &both.was, &both.in_bucket, held.said, held.was, held.in_bucket) |*a, *b, *c, x, y, z| {
            a.* += x;
            b.* += y;
            c.* += z;
        }
        both.overlap += held.overlap;
        both.kept += held.kept;
        both.leaked += held.leaked;
        both.astray_kept += held.astray_kept;
        both.astray_all += held.astray_all;
        both.gap += held.gap;
        both.cells += held.cells;
        both.counted += held.counted;
    }
    both.say(if (sealed) "the sealed set" else "the frozen set");
    if (sealed) {
        // Every read recorded, whatever it said: a set judged in private is
        // not a sealed set, and a reading nobody can count is not evidence.
        const had = std.Io.Dir.cwd().readFileAlloc(io, ledger_path, gpa, .limited(1 << 20)) catch
            \\# Every read of the sealed set, in order. The digest is the model read, so
            \\# a version judged twice, or many versions judged in a row, is plain here.
            \\
        ;
        var ledger: std.Io.Writer.Allocating = .init(gpa);
        try ledger.writer.writeAll(had);
        const seen = std.mem.indexOf(u8, had, &model_digest) != null;
        try ledger.writer.print("{s} drawn {d:.0} patch(es) overlap {d:.4} photographed {d:.0} patch(es) overlap {d:.4}\n", .{
            model_digest,
            drawn_score.counted,
            if (drawn_score.counted > 0) drawn_score.overlap / drawn_score.counted else 0,
            shot_score.counted,
            if (shot_score.counted > 0) shot_score.overlap / shot_score.counted else 0,
        });
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ledger_path, .data = ledger.writer.buffered() });
        if (seen) std.debug.print("matte_eval: this model has read the sealed set before; the reading stands, the repeat is recorded\n", .{});
    }
    if (missing > 0 or changed > 0) {
        std.debug.print("matte_eval: {d} patch(es) of the set are missing and {d} differ from what was frozen\n", .{ missing, changed });
    }
    return 0;
}
