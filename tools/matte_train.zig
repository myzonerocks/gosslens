//! Trains the instance matte over patches of real pictures, each one a person
//! with the mask that is theirs and the body line the engine already measures,
//! and writes the net as ONNX.

const std = @import("std");
const png = @import("png");
const model = @import("matte_model");
const engine = @import("instance_matte");

const Patch = struct {
    in: [model.input]f32,
    want: [model.pixels]f32,
    /// Whoever else is in the window, so the matte can be taught what is not
    /// the person it is keying as well as what is.
    others: [model.pixels]f32,
    /// The picture this patch was cut from. Nothing from one picture may sit
    /// on both sides of the split, or the measurement is of memory.
    source: u64,
    /// Whether this one was drawn here, where the coverage of every pixel is
    /// exact, or cut from a photograph, where the mask is somebody's outline.
    drawn: bool = false,
    /// How many of its cells are the person's own and nowhere near the line
    /// they stand along: an arm reached across is made of these, and a patch
    /// that holds them is worth reading twice.
    astray: u32 = 0,
};

fn readFloat(text: []const u8, key: []const u8, at: usize) ?f32 {
    const start = std.mem.indexOfPos(u8, text, at, key) orelse return null;
    var i = start + key.len;
    while (i < text.len and (text[i] == ' ' or text[i] == ':' or text[i] == '"' or text[i] == '[' or text[i] == ',')) i += 1;
    var j = i;
    while (j < text.len and (std.ascii.isDigit(text[j]) or text[j] == '.' or text[j] == '-' or text[j] == 'e')) j += 1;
    if (j == i) return null;
    return std.fmt.parseFloat(f32, text[i..j]) catch null;
}

/// One hand's share of a batch, gathered into that hand's own net. A third of
/// the lessons arrive without their guidance, so the matte learns to tell
/// people apart from the picture, and half arrive mirrored, so neither the
/// reach nor the person is learned as belonging to one side.
/// How the batch judges a reading, handed in rather than fixed: the weight on
/// taking a neighbour's cell was set when leakage was the fault and now trades
/// overlap away as a run goes on, which only a run that can change it shows.
var judgement: model.Judgement = .{};

fn gatherShare(one: *model.Net, patches: []const Patch, share: []const usize, loss: *f64, seed: u64) void {
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();
    for (share) |at| {
        var dressed = patches[at];
        if (rand.float(f32) < 0.35) @memset(dressed.in[model.pixels..][0..model.pixels], 0);
        if (rand.boolean()) mirror(&dressed);
        loss.* += model.gather(one, &dressed.in, &dressed.want, &dressed.others, judgement);
    }
}

/// The same lesson seen from the other side.
fn mirror(patch: *Patch) void {
    for (0..model.side) |row| {
        for (0..model.side / 2) |column| {
            const near_side = row * model.side + column;
            const far_side = row * model.side + (model.side - 1 - column);
            inline for (0..model.engine.planes) |plane| {
                std.mem.swap(f32, &patch.in[plane * model.pixels + near_side], &patch.in[plane * model.pixels + far_side]);
            }
            std.mem.swap(f32, &patch.want[near_side], &patch.want[far_side]);
            std.mem.swap(f32, &patch.others[near_side], &patch.others[far_side]);
        }
    }
}

var tracker_lined: usize = 0;

fn readPatches(gpa: std.mem.Allocator, io: std.Io, root: []const u8, drawn_here: bool, into: *std.ArrayList(Patch)) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".img.png")) continue;
        const stem = entry.name[0 .. entry.name.len - ".img.png".len];
        const img_path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, entry.name });
        defer gpa.free(img_path);
        const msk_path = try std.fmt.allocPrint(gpa, "{s}/{s}.msk.png", .{ root, stem });
        defer gpa.free(msk_path);
        const told_path = try std.fmt.allocPrint(gpa, "{s}/{s}.json", .{ root, stem });
        defer gpa.free(told_path);

        const oth_path = try std.fmt.allocPrint(gpa, "{s}/{s}.oth.png", .{ root, stem });
        defer gpa.free(oth_path);
        const img_bytes = std.Io.Dir.cwd().readFileAlloc(io, img_path, gpa, .limited(4 << 20)) catch continue;
        defer gpa.free(img_bytes);
        const msk_bytes = std.Io.Dir.cwd().readFileAlloc(io, msk_path, gpa, .limited(4 << 20)) catch continue;
        defer gpa.free(msk_bytes);
        const cut_text = std.Io.Dir.cwd().readFileAlloc(io, told_path, gpa, .limited(4 << 10)) catch continue;
        defer gpa.free(cut_text);
        // The line the engine's own tracker gave for this person, where the
        // harness wrote one: that is the line the engine has at runtime, and a
        // photograph taught on any other line is taught on a signal it will
        // never be handed.
        const tracked_path = try std.fmt.allocPrint(gpa, "{s}/{s}.tracked.json", .{ root, stem });
        defer gpa.free(tracked_path);
        const tracked_text = std.Io.Dir.cwd().readFileAlloc(io, tracked_path, gpa, .limited(4 << 10)) catch null;
        defer if (tracked_text) |held| gpa.free(held);
        const told_text = tracked_text orelse cut_text;
        if (tracked_text != null) tracker_lined += 1;

        const oth_bytes = std.Io.Dir.cwd().readFileAlloc(io, oth_path, gpa, .limited(4 << 20)) catch continue;
        defer gpa.free(oth_bytes);
        const image = png.decodeRgba(gpa, img_bytes) catch continue;
        defer gpa.free(image.pixels);
        const mask = png.decodeRgba(gpa, msk_bytes) catch continue;
        defer gpa.free(mask.pixels);
        const theirs = png.decodeRgba(gpa, oth_bytes) catch continue;
        defer gpa.free(theirs.pixels);
        if (theirs.width != model.side or theirs.height != model.side) continue;
        if (image.width != model.side or image.height != model.side) continue;
        if (mask.width != model.side or mask.height != model.side) continue;

        var patch: Patch = undefined;
        model.engine.fillPicture(image.pixels, &patch.in);
        for (0..model.pixels) |i| {
            const at = i * 4;
            patch.want[i] = @as(f32, @floatFromInt(mask.pixels[at])) / 255.0;
            patch.others[i] = @as(f32, @floatFromInt(theirs.pixels[at])) / 255.0;
        }
        // Each pair is two numbers in the file, so the second is read from
        // where the first one ended rather than from the key again.
        const head_at = std.mem.indexOf(u8, told_text, "\"head\"") orelse 0;
        const hip_at = std.mem.indexOf(u8, told_text, "\"hip\"") orelse 0;
        const head = [2]f32{
            readFloat(told_text, "\"head\"", 0) orelse 0.5,
            readFloat(told_text, ",", head_at) orelse 0.2,
        };
        const hip = [2]f32{
            readFloat(told_text, "\"hip\"", 0) orelse 0.5,
            readFloat(told_text, ",", hip_at) orelse 0.9,
        };
        var near: [model.pixels]f32 = undefined;
        model.nearness(head, hip, &near);
        @memcpy(patch.in[model.pixels..][0..model.pixels], &near);
        // The picture, not the person: two people cut from one photograph
        // belong on the same side of the split.
        const cut = std.mem.indexOfScalar(u8, stem, '_') orelse stem.len;
        patch.source = std.hash.Wyhash.hash(0, stem[0..cut]);
        patch.drawn = drawn_here;
        patch.astray = 0;
        for (0..model.pixels) |i| {
            if (patch.want[i] > 0.5 and patch.in[model.pixels + i] < 0.25) patch.astray += 1;
        }
        try into.append(gpa, patch);
    }
}

/// How near a checkpoint stands to every acceptance target at once, read on
/// the development patches it was held back from. Overlap alone rewarded a
/// round that traded the arm away, and the frozen benchmark is not for picking
/// candidates: a set read often enough to choose by is no longer independent.
const Standing = struct {
    overlap: f64 = 0,
    leaked: f64 = 1,
    recovered: f64 = 0,
    calibration: f64 = 1,

    /// The fraction of the target met on the weakest measure. A release needs
    /// all four, so the weakest decides: an average let a round that answered
    /// almost nothing score well, because a matte that claims nothing leaks
    /// nothing, and one met target hid three failed ones.
    fn score(self: Standing) f64 {
        const met = [_]f64{
            @min(self.overlap / 0.95, 1.0),
            if (self.leaked > 0) @min(0.005 / self.leaked, 1.0) else 1.0,
            @min(self.recovered / 0.90, 1.0),
            if (self.calibration > 0) @min(0.01 / self.calibration, 1.0) else 1.0,
        };
        var weakest: f64 = 1.0;
        for (met) |one| weakest = @min(weakest, one);
        return weakest;
    }
};

fn heldBackStanding(net: *model.Net, held_back: []const Patch) Standing {
    var overlap: f64 = 0;
    var leaked: f64 = 0;
    var leaked_of: f64 = 0;
    var recovered: f64 = 0;
    var astray_cells: f64 = 0;
    var said: [10]f64 = @splat(0);
    var was: [10]f64 = @splat(0);
    var in_band: [10]f64 = @splat(0);
    var counted: f64 = 0;
    var out: [model.pixels]f32 = undefined;
    for (held_back) |patch| {
        if (patch.drawn) continue;
        net.net.matte(&patch.in, &out);
        var both: f64 = 0;
        var either: f64 = 0;
        var theirs: f64 = 0;
        var took: f64 = 0;
        for (out, patch.want, patch.others, 0..) |o, w, other, i| {
            const mine: f64 = if (o < model.engine.floor) 0 else o;
            both += mine * w;
            either += @max(mine, @as(f64, w));
            const only_theirs = other * (1 - w);
            theirs += only_theirs;
            took += only_theirs * mine;
            // The cells the body line puts elsewhere, which is the arm reached
            // across measured where it actually is.
            if (w > 0.5 and patch.in[model.pixels + i] < 0.25) {
                astray_cells += 1;
                recovered += mine;
            }
            const band = @min(@as(usize, @intFromFloat(@max(o, 0) * 10)), 9);
            said[band] += o;
            was[band] += w;
            in_band[band] += 1;
        }
        if (either > 0) overlap += both / either;
        if (theirs > 0) {
            leaked += took / theirs;
            leaked_of += 1;
        }
        counted += 1;
    }
    if (counted < 1) return .{};
    var calibration: f64 = 0;
    var cells: f64 = 0;
    for (said, was, in_band) |s_band, w_band, n| {
        if (n < 1) continue;
        calibration += @abs(s_band - w_band);
        cells += n;
    }
    return .{
        .overlap = overlap / counted,
        .leaked = if (leaked_of > 0) leaked / leaked_of else 0,
        .recovered = if (astray_cells > 0) recovered / astray_cells else 0,
        .calibration = if (cells > 0) calibration / cells else 1,
    };
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/matte-patches";
    const out_path = args.next() orelse ".models/instance_matte.onnx";
    const rounds: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 24;
    // The drawn set is read after the rounds, so the argument order stays
    // root, model, rounds, drawn.


    var patches: std.ArrayList(Patch) = .empty;
    defer patches.deinit(gpa);
    readPatches(gpa, io, root, false, &patches) catch {}; // failure ignored: a run on drawings alone is a run, and the count below says whether there is enough
    // The scenes this engine drew itself, where the coverage of every pixel
    // is known exactly rather than annotated, and where an arm reaching
    // across somebody is a case the model meets rather than guesses.
    const drawn = args.next() orelse "/private/tmp/matte-drawn";
    // The step for one lesson. A wider first layer gathers a longer gradient
    // from the same picture, so what the model reads decides this rather than
    // a number written once and left.
    const given_rate: f32 = if (args.next()) |n| try std.fmt.parseFloat(f32, n) else 1.5;
    if (args.next()) |n| judgement.leakage = try std.fmt.parseFloat(f32, n);
    // Whatever follows is another corpus of photographs. Real pictures are the
    // one thing that has moved the photographed half, so reading several roots
    // costs nothing and the alternative is copying directories around.
    while (args.next()) |another| {
        readPatches(gpa, io, another, false, &patches) catch continue;
    }
    const photographed_all = patches.items.len;
    readPatches(gpa, io, drawn, true, &patches) catch {}; // failure ignored: the count below says whether there is enough to learn from
    std.debug.print("matte_train: {d} photographed and {d} drawn, {d} of the photographs on the tracker's own line\n", .{ photographed_all, patches.items.len - photographed_all, tracker_lined });
    if (patches.items.len < 200) {
        std.debug.print("matte_train: {d} patch(es) under {s}; more are needed\n", .{ patches.items.len, root });
        return 1;
    }
    std.debug.print("matte_train: {d} patches\n", .{patches.items.len});

    var net = try model.Net.init(gpa);
    defer net.deinit(gpa);
    var prng = std.Random.DefaultPrng.init(0x3A_77E);
    net.seed(prng.random());
    // A model already at the path is where this run starts: a long run is
    // stopped and continued rather than begun again, and the checkpoints below
    // are what it continues from.
    var carried_on = false;
    if (std.Io.Dir.cwd().readFileAlloc(io, out_path, gpa, .limited(32 << 20))) |held| {
        defer gpa.free(held);
        if (model.engine.read(gpa, held)) |carried| {
            var taken = carried;
            defer taken.deinit(gpa);
            @memcpy(net.block[0..model.weight_count], taken.owned[0..model.weight_count]);
            carried_on = true;
            std.debug.print("matte_train: carrying on from {s}\n", .{out_path});
        }
    } else |_| {}

    // Split by the picture each patch was cut from: a model measured on a
    // patch of a picture it learned from is measured on its own memory.
    var learn_from: usize = 0;
    {
        var at: usize = 0;
        while (at < patches.items.len) : (at += 1) {
            if (patches.items[at].source % 10 == 7) continue;
            std.mem.swap(Patch, &patches.items[learn_from], &patches.items[at]);
            learn_from += 1;
        }
    }
    const held_back = patches.items.len - learn_from;
    if (held_back < 40 or learn_from < 200) {
        std.debug.print("matte_train: the split left {d} to learn from and {d} held back\n", .{ learn_from, held_back });
        return 1;
    }
    std.debug.print("matte_train: {d} patches to learn from, {d} held back by their own picture\n", .{ learn_from, held_back });
    // A patch that carries the case the line cannot see is read twice a
    // round, because it is the case the model is being built for.
    var ordering: std.ArrayList(usize) = .empty;
    defer ordering.deinit(gpa);
    // Whichever half is the minority is read twice, so the model is not taught
    // mostly one kind of picture. Tripling the photographs made the frozen set
    // worse, not better, which is what an unbalanced round does.
    var real: usize = 0;
    for (0..learn_from) |i| {
        if (!patches.items[i].drawn) real += 1;
    }
    const double_real = real * 2 < learn_from;
    const double_drawn = (learn_from - real) * 2 < learn_from;
    for (0..learn_from) |i| {
        const held = patches.items[i];
        try ordering.append(gpa, i);
        if (double_real and !held.drawn) try ordering.append(gpa, i);
        if (double_drawn and held.drawn) try ordering.append(gpa, i);
        if (held.astray > 20) try ordering.append(gpa, i);
    }
    const order = ordering.items;
    std.debug.print("matte_train: {d} readings a round, {d} of them the case the line cannot see\n", .{ order.len, order.len - learn_from });

    // A batch is gathered across the machine's own cores and applied once,
    // so a round costs what one core would cost divided by them.
    // Every core the machine has, less one for whatever else is running: a
    // round is hours of arithmetic and a held-back core buys nothing.
    const hands = @max(1, (std.Thread.getCpuCount() catch 2) - 1);
    const crew = try gpa.alloc(model.Net, hands);
    defer gpa.free(crew);
    for (crew) |*one| one.* = try model.Net.init(gpa);
    defer for (crew) |*one| one.deinit(gpa);
    const batch: usize = 128;

    // The step is taken on the batch's mean gradient, so the rate is the
    // rate for one lesson rather than for all of them at once.
    var rate: f32 = given_rate;
    // The best any checkpoint has stood against every acceptance target at
    // once, on the development patches rather than the frozen benchmark. A run
    // carrying on from a model starts at what that model stands, or the first
    // checkpoint of a later leg would overwrite a better earlier one.
    var best: f64 = if (carried_on) heldBackStanding(&net, patches.items[learn_from..]).score() else 0;
    if (carried_on) std.debug.print("matte_train: the model carried on from stands {d:.4}\n", .{best});
    for (0..rounds) |round| {
        prng.random().shuffle(usize, order);
        var loss: f64 = 0;
        var from: usize = 0;
        while (from < order.len) : (from += batch) {
            const until = @min(from + batch, order.len);
            const share = (until - from + hands - 1) / hands;
            var losses = try gpa.alloc(f64, hands);
            defer gpa.free(losses);
            @memset(losses, 0);
            var threads = try gpa.alloc(?std.Thread, hands);
            defer gpa.free(threads);
            for (crew, 0..) |*one, hand| {
                one.takeWeights(&net);
                model.forget(one);
                const first = from + hand * share;
                const last = @min(first + share, until);
                const seed = @as(u64, round) *% 0x9E3779B97F4A7C15 +% first;
                threads[hand] = if (first >= last) null else std.Thread.spawn(.{}, gatherShare, .{ one, patches.items, order[first..last], &losses[hand], seed }) catch null;
                if (threads[hand] == null and first < last) gatherShare(one, patches.items, order[first..last], &losses[hand], seed);
            }
            for (threads) |held| if (held) |thread| thread.join();
            model.forget(&net);
            for (crew) |*one| net.takeSlopes(one);
            model.apply(&net, rate / @as(f32, @floatFromInt(until - from)));
            for (losses) |held| loss += held;
        }
        std.debug.print("matte_train: round {d} loss {d:.5}\n", .{ round, loss / @as(f64, @floatFromInt(order.len)) });
        rate *= 0.971;
        // A long run that writes nothing until it ends loses everything if it
        // is stopped. It writes the best round rather than the latest, because
        // a later round is not always a better model: one traded six points of
        // overlap for arm recovery and overwrote the round that had them both.
        if (round > 0 and round % 10 == 0) {
            const standing = heldBackStanding(&net, patches.items[learn_from..]);
            const now = standing.score();
            if (now > best) {
                best = now;
                const held = exportOnnx(gpa, &net) catch continue;
                defer gpa.free(held);
                std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = held }) catch continue;
                std.debug.print("matte_train: round {d} stands {d:.4} of the targets, overlap {d:.4} leaked {d:.4} arm {d:.4} calibration {d:.4}, written to {s}\n", .{ round, now, standing.overlap, standing.leaked, standing.recovered, standing.calibration, out_path });
            } else {
                std.debug.print("matte_train: round {d} stands {d:.4} against the best {d:.4}, overlap {d:.4} arm {d:.4}, not written\n", .{ round, now, best, standing.overlap, standing.recovered });
            }
        }
    }

    // What the matte is for, on patches it never saw, by the measures a matte
    // is actually judged by: the overlap, the absolute and squared error on
    // the alpha, how well the edges survive, and what it takes from whoever
    // else is in the window.
    var overlap: f64 = 0;
    var kept_all: f64 = 0;
    var sad: f64 = 0;
    var mse: f64 = 0;
    var gradient: f64 = 0;
    var leaked: f64 = 0;
    var astray_all: f64 = 0;
    var astray_kept: f64 = 0;
    var counted: usize = 0;
    // Leakage where the line cannot see, against leakage everywhere else: a
    // model that recovers an arm by taking its neighbour has not recovered
    // anything, and one number over both hides which it did.
    var leaked_reaching: f64 = 0;
    var reaching_counted: f64 = 0;
    var leaked_plain: f64 = 0;
    var plain_counted: f64 = 0;
    // How sure the model says it is against how often it is right, in ten
    // buckets: a confidence nobody checked is a number, not a measurement.
    var bucket_said: [10]f64 = @splat(0);
    var bucket_was: [10]f64 = @splat(0);
    var bucket_counted: [10]f64 = @splat(0);
    var drawn_overlap: f64 = 0;
    var drawn_held: f64 = 0;
    var shot_overlap: f64 = 0;
    var shot_held: f64 = 0;
    for (patches.items[learn_from..]) |*patch| {
        var out: [model.pixels]f32 = undefined;
        net.matte(&patch.in, &out);
        var both: f64 = 0;
        var either: f64 = 0;
        var all: f64 = 0;
        var theirs: f64 = 0;
        var took: f64 = 0;
        for (out, patch.want, patch.others, 0..) |o, w, other, i| {
            const mine = if (o > 0.5) @as(f64, 1) else 0;
            // The case the line cannot see: a cell that is the person's own
            // and that the line they stand along puts somewhere else.
            if (w > 0.5 and patch.in[model.pixels + i] < 0.25) {
                astray_all += 1;
                astray_kept += mine;
            }
            both += mine * w;
            either += @max(mine, @as(f64, w));
            all += w;
            sad += @abs(@as(f64, o) - @as(f64, w));
            mse += (@as(f64, o) - @as(f64, w)) * (@as(f64, o) - @as(f64, w));
            const only_theirs = other * (1 - w);
            theirs += only_theirs;
            took += only_theirs * o;
            // How well the edges survive: the difference between neighbours
            // in the answer against the same difference in the truth.
            if (i % model.side + 1 < model.side) {
                const mine_step = @abs(@as(f64, o) - @as(f64, out[i + 1]));
                const want_step = @abs(@as(f64, w) - @as(f64, patch.want[i + 1]));
                gradient += @abs(mine_step - want_step);
            }
        }
        if (either > 0) overlap += both / either;
        if (all > 0) kept_all += both / all;
        if (theirs > 0) leaked += took / theirs;
        if (theirs > 0 and patch.astray > 20) {
            leaked_reaching += took / theirs;
            reaching_counted += 1;
        } else if (theirs > 0) {
            leaked_plain += took / theirs;
            plain_counted += 1;
        }
        for (out, patch.want) |o, w| {
            const bucket = @min(@as(usize, @intFromFloat(o * 10)), 9);
            bucket_said[bucket] += o;
            bucket_was[bucket] += w;
            bucket_counted[bucket] += 1;
        }
        // Drawn and photographed are reported apart: one carries the exact
        // coverage of every pixel, the other somebody's outline of a person.
        if (either > 0 and patch.drawn) {
            drawn_overlap += both / either;
            drawn_held += 1;
        } else if (either > 0) {
            shot_overlap += both / either;
            shot_held += 1;
        }
        counted += 1;
    }
    const held = @as(f64, @floatFromInt(@max(counted, 1)));
    const cells = @as(f64, model.pixels);
    const iou = overlap / held;
    const kept = kept_all / held;
    std.debug.print("matte_train: on patches it never saw, {d:.4} of the person kept, overlap {d:.4}, SAD {d:.4}, MSE {d:.5}, gradient {d:.4}, leakage {d:.4}, and {d:.4} of their own cells the line puts elsewhere\n", .{ kept, iou, sad / held / cells, mse / held / cells, gradient / held / cells, leaked / held, astray_kept / @max(astray_all, 1) });

    // The last round is not the best round, and writing it over the best was
    // quietly throwing away the model the run chose: a leg that ended worse
    // than its own checkpoint carried the worse one into the next leg.
    const bytes = try exportOnnx(gpa, &net);
    const ended = heldBackStanding(&net, patches.items[learn_from..]);
    if (ended.score() >= best) {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = bytes });
        std.debug.print("matte_train: the last round stands {d:.4}, written to {s} ({d} bytes)\n", .{ ended.score(), out_path, bytes.len });
    } else {
        std.debug.print("matte_train: the last round stands {d:.4} against the best {d:.4}, so {s} keeps the better one\n", .{ ended.score(), best, out_path });
    }

    // What the engine reads back has to be what was taught, cell for cell:
    // the file orders a convolution one way and the engine reads it another,
    // and nothing else would catch that being wrong.
    var engine_side = engine.read(gpa, bytes) orelse {
        std.debug.print("matte_train: the engine cannot read back what was written\n", .{});
        return 1;
    };
    defer engine_side.deinit(gpa);
    var worst: f32 = 0;
    for (patches.items[learn_from..]) |*patch| {
        var taught: [model.pixels]f32 = undefined;
        var read_back: [model.pixels]f32 = undefined;
        net.matte(&patch.in, &taught);
        engine_side.matte(&patch.in, &read_back);
        for (taught, read_back) |a_side, b_side| worst = @max(worst, @abs(a_side - b_side));
    }
    std.debug.print("matte_train: drawn patches it never saw overlap {d:.4} over {d:.0}, photographed ones {d:.4} over {d:.0}\n", .{ drawn_overlap / @max(drawn_held, 1), drawn_held, shot_overlap / @max(shot_held, 1), shot_held });
    std.debug.print("matte_train: leaked {d:.4} on patches carrying the case the line cannot see, {d:.4} on the rest\n", .{ leaked_reaching / @max(reaching_counted, 1), leaked_plain / @max(plain_counted, 1) });

    // How far the answer is from the truth it stands for, bucket by bucket,
    // and the average of those gaps weighted by how many cells each holds.
    var calibration_gap: f64 = 0;
    var cells_seen: f64 = 0;
    for (bucket_counted) |in_bucket| cells_seen += in_bucket;
    for (bucket_said, bucket_was, bucket_counted, 0..) |said, was, in_bucket, bucket| {
        if (in_bucket < 1) continue;
        const mean_said = said / in_bucket;
        const mean_was = was / in_bucket;
        calibration_gap += in_bucket * @abs(mean_said - mean_was);
        std.debug.print("matte_train: said {d:.2} to {d:.2}, meant {d:.4}, was {d:.4}, over {d:.0} cell(s)\n", .{ @as(f64, @floatFromInt(bucket)) / 10.0, @as(f64, @floatFromInt(bucket + 1)) / 10.0, mean_said, mean_was, in_bucket });
    }
    std.debug.print("matte_train: what it says is off what is true by {d:.4} on average\n", .{calibration_gap / @max(cells_seen, 1)});
    std.debug.print("matte_train: the engine answers what was taught within {d:.7}\n", .{worst});
    if (worst > 1e-5) {
        std.debug.print("matte_train: the engine does not answer what was taught\n", .{});
        return 1;
    }
    return 0;
}

/// The protobuf the ONNX file is: just enough of it to write a graph of
/// matrix multiplies with their weights alongside.
const Pb = struct {
    buf: std.ArrayList(u8) = .empty,
    a: std.mem.Allocator,

    fn varint(p: *Pb, v_in: u64) !void {
        var v = v_in;
        while (true) {
            var byte: u8 = @truncate(v & 0x7f);
            v >>= 7;
            if (v != 0) byte |= 0x80;
            try p.buf.append(p.a, byte);
            if (v == 0) break;
        }
    }
    fn tag(p: *Pb, field: u32, wire: u3) !void {
        try p.varint((@as(u64, field) << 3) | wire);
    }
    fn varintField(p: *Pb, field: u32, value: i64) !void {
        try p.tag(field, 0);
        try p.varint(@bitCast(value));
    }
    fn bytesField(p: *Pb, field: u32, value: []const u8) !void {
        try p.tag(field, 2);
        try p.varint(value.len);
        try p.buf.appendSlice(p.a, value);
    }
    fn floatField(p: *Pb, field: u32, value: f32) !void {
        try p.tag(field, 5);
        var raw: [4]u8 = undefined;
        std.mem.writeInt(u32, &raw, @bitCast(value), .little);
        try p.buf.appendSlice(p.a, &raw);
    }
};

/// The attribute kinds the graph names, by the numbers the format gives them.
fn attributeInts(a: std.mem.Allocator, name: []const u8, values: []const i64) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 7);
    for (values) |v| try at.varintField(8, v);
    return at.buf.items;
}

fn attributeString(a: std.mem.Allocator, name: []const u8, value: []const u8) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 3);
    try at.bytesField(4, value);
    return at.buf.items;
}

fn attributeInt(a: std.mem.Allocator, name: []const u8, value: i64) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 2);
    try at.varintField(3, value);
    return at.buf.items;
}

fn attributeFloat(a: std.mem.Allocator, name: []const u8, value: f32) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 1);
    try at.floatField(2, value);
    return at.buf.items;
}

fn valueInfo(a: std.mem.Allocator, name: []const u8, dims: []const i64) ![]u8 {
    var shape: Pb = .{ .a = a };
    for (dims) |d| {
        var dim: Pb = .{ .a = a };
        try dim.varintField(1, d);
        try shape.bytesField(1, dim.buf.items);
    }
    var tt: Pb = .{ .a = a };
    try tt.varintField(1, 1);
    try tt.bytesField(2, shape.buf.items);
    var typ: Pb = .{ .a = a };
    try typ.bytesField(1, tt.buf.items);
    var vi: Pb = .{ .a = a };
    try vi.bytesField(1, name);
    try vi.bytesField(2, typ.buf.items);
    return vi.buf.items;
}

fn initializer(a: std.mem.Allocator, name: []const u8, dims: []const i64, values: []const f32) ![]u8 {
    var t: Pb = .{ .a = a };
    for (dims) |d| try t.varintField(1, d);
    try t.varintField(2, 1);
    var raw: std.ArrayList(u8) = .empty;
    for (values) |v| {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, @bitCast(v), .little);
        try raw.appendSlice(a, &b);
    }
    try t.bytesField(9, raw.items);
    try t.bytesField(8, name);
    return t.buf.items;
}

fn node(a: std.mem.Allocator, op: []const u8, inputs: []const []const u8, outputs: []const []const u8) ![]u8 {
    return nodeWith(a, op, inputs, outputs, &.{});
}

fn nodeWith(a: std.mem.Allocator, op: []const u8, inputs: []const []const u8, outputs: []const []const u8, attributes: []const []const u8) ![]u8 {
    var nd: Pb = .{ .a = a };
    for (inputs) |i| try nd.bytesField(1, i);
    for (outputs) |o| try nd.bytesField(2, o);
    try nd.bytesField(4, op);
    for (attributes) |at| try nd.bytesField(5, at);
    return nd.buf.items;
}

/// The layer's weights in the order the format gives a convolution: every
/// output channel's taps together, rather than the tap-first order the net
/// reads them in.
fn convWeights(a: std.mem.Allocator, held: []const f32, cin: usize) ![]f32 {
    const out = try a.alloc(f32, held.len);
    for (0..model.chan) |co| {
        for (0..cin) |ci| {
            for (0..model.taps) |tap| {
                out[(co * cin + ci) * model.taps + tap] = held[(tap * cin + ci) * model.chan + co];
            }
        }
    }
    return out;
}

fn exportOnnx(gpa: std.mem.Allocator, net: *const model.Net) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    const wide: i64 = model.side;
    const channels: i64 = model.chan;
    var g: Pb = .{ .a = a };

    // Every layer reads three by three at its own reach, over a patch held at
    // its edges rather than falling off them, which is what the engine reads
    // back. The reach doubles at each step so a cell is answered from the
    // whole patch around it.
    var feeding: []const u8 = "patch";
    inline for (model.dilations, 0..) |dilation, step| {
        const reach: i64 = dilation;
        const held = try std.fmt.allocPrint(a, "held{d}", .{step});
        const drawn = try std.fmt.allocPrint(a, "drawn{d}", .{step});
        const answered = try std.fmt.allocPrint(a, "answered{d}", .{step});
        const edges = try std.fmt.allocPrint(a, "edges{d}", .{step});
        const weights = try std.fmt.allocPrint(a, "w{d}", .{step});
        const bias = try std.fmt.allocPrint(a, "b{d}", .{step});
        try g.bytesField(5, try initializerI64(a, edges, &.{8}, &.{ 0, 0, reach, reach, 0, 0, reach, reach }));
        try g.bytesField(1, try nodeWith(a, "Pad", &.{ feeding, edges }, &.{held}, &.{try attributeString(a, "mode", "edge")}));
        try g.bytesField(1, try nodeWith(a, "Conv", &.{ held, weights, bias }, &.{drawn}, &.{
            try attributeInts(a, "kernel_shape", &.{ 3, 3 }),
            try attributeInts(a, "dilations", &.{ reach, reach }),
            try attributeInts(a, "pads", &.{ 0, 0, 0, 0 }),
            try attributeInt(a, "group", 1),
        }));
        try g.bytesField(1, try nodeWith(a, "LeakyRelu", &.{drawn}, &.{answered}, &.{try attributeFloat(a, "alpha", 0.1)}));
        const reading: i64 = if (step == 0) model.engine.planes else channels;
        const w = if (step == 0) net.net.first_w else net.net.middle_w[step - 1];
        const b = if (step == 0) net.net.first_b else net.net.middle_b[step - 1];
        try g.bytesField(5, try initializer(a, weights, &.{ channels, reading, 3, 3 }, try convWeights(a, w, @intCast(reading))));
        try g.bytesField(5, try initializer(a, bias, &.{channels}, b));
        feeding = answered;
    }

    // The head: one number for a cell, how much of it is the keyed person's.
    try g.bytesField(1, try nodeWith(a, "Conv", &.{ feeding, "hw", "hb" }, &.{"scored"}, &.{
        try attributeInts(a, "kernel_shape", &.{ 1, 1 }),
        try attributeInt(a, "group", 1),
    }));
    try g.bytesField(1, try node(a, "Sigmoid", &.{"scored"}, &.{"alpha"}));
    try g.bytesField(5, try initializer(a, "hw", &.{ 1, channels, 1, 1 }, net.net.head_w));
    try g.bytesField(5, try initializer(a, "hb", &.{1}, net.net.head_b));

    try g.bytesField(11, try valueInfo(a, "patch", &.{ 1, model.engine.planes, wide, wide }));
    try g.bytesField(12, try valueInfo(a, "alpha", &.{ 1, 1, wide, wide }));
    try g.bytesField(2, "goss.matte.instance");

    var m: Pb = .{ .a = a };
    try m.varintField(1, 7);
    try m.bytesField(2, "gosslens");
    var opset: Pb = .{ .a = a };
    try opset.bytesField(1, "");
    try opset.varintField(2, 13);
    try m.bytesField(8, opset.buf.items);
    try m.bytesField(7, g.buf.items);
    return gpa.dupe(u8, m.buf.items);
}

fn initializerI64(a: std.mem.Allocator, name: []const u8, dims: []const i64, values: []const i64) ![]u8 {
    var t: Pb = .{ .a = a };
    for (dims) |d| try t.varintField(1, d);
    try t.varintField(2, 7);
    var raw: std.ArrayList(u8) = .empty;
    for (values) |v| {
        var b: [8]u8 = undefined;
        std.mem.writeInt(i64, &b, v, .little);
        try raw.appendSlice(a, &b);
    }
    try t.bytesField(9, raw.items);
    try t.bytesField(8, name);
    return t.buf.items;
}
