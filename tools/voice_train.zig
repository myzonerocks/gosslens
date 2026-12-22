//! Trains the voice conversion over a directory of speakers and writes the
//! net as ONNX. Each speaker is a folder of wav files; the net learns to say
//! any of them in any other's voice.

const std = @import("std");
const wav = @import("wav");
const model = @import("voice_model");

const Frames = struct {
    /// Each frame's own shape, which is the envelope with its loudness taken
    /// out: what the speaker is, rather than how close the microphone was.
    shape: std.ArrayList([model.bands]f32) = .empty,
};

fn readSpeaker(gpa: std.mem.Allocator, io: std.Io, dir_path: []const u8, held_back: *Frames) !Frames {
    var out: Frames = .{};
    var files: usize = 0;
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true });
    defer dir.close(io);
    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, ".wav")) continue;
        // Every fifth recording is kept back whole, so what the conversion is
        // measured on is speech it never heard rather than a frame beside one.
        files += 1;
        const keep_back = files % 5 == 0;
        const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ dir_path, entry.name });
        defer gpa.free(path);
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 << 20)) catch continue;
        defer gpa.free(bytes);
        const sound = wav.decode(gpa, bytes) catch continue;
        defer sound.deinit(gpa);
        var at: usize = 0;
        while (at + 512 < sound.samples.len) : (at += 256) {
            var energy: f32 = 0;
            for (sound.samples[at .. at + 512]) |s| energy += s * s;
            // Silence carries no voice, so it teaches nothing.
            if (energy / 512.0 < 1e-5) continue;
            var env: [model.bands]f32 = undefined;
            model.envelopeOf(sound.samples[at .. at + 512], &env);
            var shape: [model.bands]f32 = undefined;
            _ = model.shapeOf(&env, &shape);
            try (if (keep_back) held_back else &out).shape.append(gpa, shape);
        }
    }
    return out;
}

/// How many sounds the codebook holds. Every speaker's frames are sorted into
/// the same ones, so entry k means the same sound whoever is speaking, and
/// each speaker's own average of entry k is what they sound like saying it.
const sounds: usize = 64;

const Book = struct {
    centre: [sounds][model.bands]f32 = undefined,

    fn nearest(self: *const Book, shape: *const [model.bands]f32) usize {
        var best: usize = 0;
        var closest: f32 = std.math.floatMax(f32);
        for (self.centre, 0..) |c, i| {
            var apart: f32 = 0;
            for (c, shape) |a, b| apart += (a - b) * (a - b);
            if (apart < closest) {
                closest = apart;
                best = i;
            }
        }
        return best;
    }
};

/// The shared codebook, by plain k-means over every speaker's frames.
fn buildBook(speakers: []const Frames, rounds: usize) Book {
    var book: Book = undefined;
    var prng = std.Random.DefaultPrng.init(0x5_0_0_4);
    const rand = prng.random();
    for (&book.centre) |*c| {
        const who = rand.intRangeLessThan(usize, 0, speakers.len);
        const at = rand.intRangeLessThan(usize, 0, speakers[who].shape.items.len);
        c.* = speakers[who].shape.items[at];
    }
    var sum: [sounds][model.bands]f32 = undefined;
    var counted: [sounds]f32 = undefined;
    for (0..rounds) |_| {
        for (&sum) |*row| @memset(row, 0);
        @memset(&counted, 0);
        for (speakers) |s| {
            for (s.shape.items) |shape| {
                const at = book.nearest(&shape);
                for (&sum[at], shape) |*acc, v| acc.* += v;
                counted[at] += 1;
            }
        }
        for (&book.centre, sum, counted) |*c, row, n| {
            if (n < 1) continue;
            for (c, row) |*x, v| x.* = v / n;
        }
    }
    return book;
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/speech/wav";
    const out_path = args.next() orelse ".models/voice_convert.onnx";
    const rounds: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 6;

    var speakers: std.ArrayList(Frames) = .empty;
    defer {
        for (speakers.items) |*f| f.shape.deinit(gpa);
        speakers.deinit(gpa);
    }
    var unheard_by: std.ArrayList(Frames) = .empty;
    defer {
        for (unheard_by.items) |*f| f.shape.deinit(gpa);
        unheard_by.deinit(gpa);
    }
    var names: std.ArrayList([]u8) = .empty;
    defer {
        for (names.items) |n| gpa.free(n);
        names.deinit(gpa);
    }
    {
        var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
        defer dir.close(io);
        var walk = dir.iterate();
        while (try walk.next(io)) |entry| {
            if (entry.kind != .directory) continue;
            if (speakers.items.len >= model.voices) break;
            const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, entry.name });
            defer gpa.free(path);
            var unheard: Frames = .{};
            const held = try readSpeaker(gpa, io, path, &unheard);
            if (held.shape.items.len < 200) {
                var drop = held;
                drop.shape.deinit(gpa);
                unheard.shape.deinit(gpa);
                continue;
            }
            try names.append(gpa, try gpa.dupe(u8, entry.name));
            try speakers.append(gpa, held);
            try unheard_by.append(gpa, unheard);
        }
    }
    if (speakers.items.len < 2) {
        std.debug.print("voice_train: {d} speaker(s) under {s}; two or more are needed\n", .{ speakers.items.len, root });
        return 1;
    }
    std.debug.print("voice_train: {d} speakers, frames:", .{speakers.items.len});
    for (speakers.items) |s| std.debug.print(" {d}", .{s.shape.items.len});
    std.debug.print("\n", .{});

    var net: model.Net = undefined;
    var prng = std.Random.DefaultPrng.init(0x56_4f_49_43);
    net.seed(prng.random());

    // The shared sounds, and what each speaker's voice does with each of them.
    const book = buildBook(speakers.items, 8);
    var says: [model.voices][sounds][model.bands]f32 = undefined;
    for (&says) |*voice| for (voice) |*row| @memset(row, 0);
    var said: [model.voices][sounds]f32 = undefined;
    for (&said) |*voice| @memset(voice, 0);
    for (speakers.items, 0..) |s, who| {
        for (s.shape.items) |shape| {
            const at = book.nearest(&shape);
            for (&says[who][at], shape) |*acc, v| acc.* += v;
            said[who][at] += 1;
        }
    }
    for (&says, said) |*voice, counts| {
        for (voice, counts) |*row, n| {
            if (n < 1) continue;
            for (row) |*x| x.* /= n;
        }
    }

    // Every lesson the net has: one speaker's frame, and the voice it is to
    // be said in. Gathered once and shuffled each round, so no pair gets the
    // last word just by coming last.
    const Lesson = struct { source: u16, target: u16, frame: u32, sound: u16 };
    var lessons: std.ArrayList(Lesson) = .empty;
    defer lessons.deinit(gpa);
    for (speakers.items, 0..) |*from, source| {
        var at: usize = 0;
        while (at < from.shape.items.len) : (at += 2) {
            const sound = book.nearest(&from.shape.items[at]);
            for (speakers.items, 0..) |_, target| {
                if (source == target) continue;
                // Nothing to learn where the target speaker never made that
                // sound: an average of no frames is not a voice.
                if (said[target][sound] < 2) continue;
                try lessons.append(gpa, .{ .source = @intCast(source), .target = @intCast(target), .frame = @intCast(at), .sound = @intCast(sound) });
            }
        }
    }

    var shuffle = std.Random.DefaultPrng.init(0x1E_55_0_45);
    var rate: f32 = 0.004;
    for (0..rounds) |round| {
        shuffle.random().shuffle(Lesson, lessons.items);
        var loss: f64 = 0;
        for (lessons.items) |lesson| {
            loss += model.learn(
                &net,
                &speakers.items[lesson.source].shape.items[lesson.frame],
                lesson.target,
                &says[lesson.target][lesson.sound],
                rate,
            );
        }
        std.debug.print("voice_train: round {d} loss {d:.5} over {d} lessons\n", .{ round, loss / @as(f64, @floatFromInt(@max(lessons.items.len, 1))), lessons.items.len });
        rate *= 0.94;
    }

    // What the training was for, read on recordings it never heard: the
    // converted shape has to sit nearer the target voice than the source's
    // own shape did, or the net has learned nothing about a voice.
    var moved_to: f64 = 0;
    var stayed: f64 = 0;
    var read: usize = 0;
    for (unheard_by.items, 0..) |unheard, source| {
        for (unheard.shape.items, 0..) |frame, at| {
            if (at % 7 != 0) continue;
            const target = (source + 1) % speakers.items.len;
            // The sound this frame is nearest in the target's own book, which
            // is what that voice saying this sound looks like.
            var nearest: usize = 0;
            var nearest_at: f64 = std.math.floatMax(f64);
            for (says[target], 0..) |spoken, sound| {
                var span: f64 = 0;
                for (spoken, frame) |a, b| span += (a - b) * (a - b);
                if (span < nearest_at) {
                    nearest_at = span;
                    nearest = sound;
                }
            }
            const want = &says[target][nearest];
            var h1: [model.hidden]f32 = undefined;
            var h2: [model.hidden]f32 = undefined;
            var out: [model.bands]f32 = undefined;
            net.forward(&frame, target, &h1, &h2, &out);
            var after: f64 = 0;
            var before: f64 = 0;
            for (out, frame, want.*) |o, f, w| {
                after += (o - w) * (o - w);
                before += (f - w) * (f - w);
            }
            moved_to += @sqrt(after / @as(f64, model.bands));
            stayed += @sqrt(before / @as(f64, model.bands));
            read += 1;
        }
    }
    const closer = stayed / @max(moved_to, 1e-9);
    std.debug.print("voice_train: on speech it never heard, converted {d:.4} from the target against {d:.4} unconverted, {d:.2}x nearer over {d} frames\n", .{ moved_to / @as(f64, @floatFromInt(read)), stayed / @as(f64, @floatFromInt(read)), closer, read });

    const bytes = try exportOnnx(gpa, &net);
    defer gpa.free(bytes);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = bytes });
    std.debug.print("voice_train: wrote {s} ({d} bytes) for {d} voices\n", .{ out_path, bytes.len, speakers.items.len });
    return 0;
}

/// The net as ONNX: three matrix multiplies with their biases, the first two
/// through tanh, and the input's own envelope added back at the end.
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
};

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
    var nd: Pb = .{ .a = a };
    for (inputs) |i| try nd.bytesField(1, i);
    for (outputs) |o| try nd.bytesField(2, o);
    try nd.bytesField(4, op);
    return nd.buf.items;
}

fn exportOnnx(gpa: std.mem.Allocator, net: *const model.Net) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    const in_width: i64 = model.bands + model.embedding;
    var w1: [(model.bands + model.embedding) * model.hidden]f32 = undefined;
    for (net.w1, 0..) |row, i| for (row, 0..) |v, j| {
        w1[i * row.len + j] = v;
    };
    var w2: [model.hidden * model.hidden]f32 = undefined;
    for (net.w2, 0..) |row, i| for (row, 0..) |v, j| {
        w2[i * row.len + j] = v;
    };
    var w3: [model.hidden * model.bands]f32 = undefined;
    for (net.w3, 0..) |row, i| for (row, 0..) |v, j| {
        w3[i * row.len + j] = v;
    };
    const hidden_width: i64 = @intCast(net.b1.len);

    var g: Pb = .{ .a = a };
    try g.bytesField(1, try node(a, "MatMul", &.{ "x", "w1" }, &.{"m1"}));
    try g.bytesField(1, try node(a, "Add", &.{ "m1", "b1" }, &.{"a1"}));
    try g.bytesField(1, try node(a, "Tanh", &.{"a1"}, &.{"h1"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "h1", "w2" }, &.{"m2"}));
    try g.bytesField(1, try node(a, "Add", &.{ "m2", "b2" }, &.{"a2"}));
    try g.bytesField(1, try node(a, "Tanh", &.{"a2"}, &.{"h2"}));
    try g.bytesField(1, try node(a, "MatMul", &.{ "h2", "w3" }, &.{"m3"}));
    try g.bytesField(1, try node(a, "Add", &.{ "m3", "b3" }, &.{"shift"}));
    // The envelope the caller gave, carried through so the net only has to
    // learn the difference between one voice and another.
    try g.bytesField(1, try node(a, "Slice", &.{ "x", "env_from", "env_to", "env_axis" }, &.{"env"}));
    try g.bytesField(1, try node(a, "Add", &.{ "env", "shift" }, &.{"y"}));

    try g.bytesField(5, try initializer(a, "w1", &.{ in_width, hidden_width }, w1[0..@intCast(in_width * hidden_width)]));
    try g.bytesField(5, try initializer(a, "b1", &.{hidden_width}, &net.b1));
    try g.bytesField(5, try initializer(a, "w2", &.{ hidden_width, hidden_width }, w2[0..@intCast(hidden_width * hidden_width)]));
    try g.bytesField(5, try initializer(a, "b2", &.{hidden_width}, &net.b2));
    try g.bytesField(5, try initializer(a, "w3", &.{ hidden_width, model.bands }, w3[0..@intCast(hidden_width * @as(i64, model.bands))]));
    try g.bytesField(5, try initializer(a, "b3", &.{model.bands}, &net.b3));
    try g.bytesField(5, try initializerI64(a, "env_from", &.{1}, &.{0}));
    try g.bytesField(5, try initializerI64(a, "env_to", &.{1}, &.{model.bands}));
    try g.bytesField(5, try initializerI64(a, "env_axis", &.{1}, &.{1}));
    // The learned voices, so a caller reads the embedding it wants to speak as.
    var voices_flat: [model.voices * model.embedding]f32 = undefined;
    for (net.voice, 0..) |v, i| for (v, 0..) |x, j| {
        voices_flat[i * model.embedding + j] = x;
    };
    try g.bytesField(5, try initializer(a, "voices", &.{ model.voices, model.embedding }, &voices_flat));

    try g.bytesField(11, try valueInfo(a, "x", &.{ 1, in_width }));
    try g.bytesField(12, try valueInfo(a, "y", &.{ 1, model.bands }));
    try g.bytesField(2, "goss.voice.convert");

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
