//! Writes what the voice conversion actually sounds like: recordings the model
//! never heard, carried onto each of its voices through the engine's own path,
//! beside the originals, with where each came from and under what licence. A
//! distance is a measurement; a listener needs something to listen to.

const std = @import("std");
const wav = @import("wav");
const formant = @import("formant");
const voice_convert = @import("voice_convert");

/// The conversion the engine makes, the way the engine makes it.
const SpeakingAs = struct {
    net: *const voice_convert.Net,
    who: u8,

    fn run(context: *const anyopaque, shape: *const [formant.convert_bands]f32, out: *[formant.convert_bands]f32) void {
        const held: *const SpeakingAs = @ptrCast(@alignCast(context));
        held.net.convert(shape, held.who, out);
    }
};

fn sayAs(gpa: std.mem.Allocator, io: std.Io, samples: []const f32, net: *const voice_convert.Net, who: u8, rate: u32, spent_ns: *u64) ![]f32 {
    const out = try gpa.alloc(f32, samples.len);
    var speaking: SpeakingAs = .{ .net = net, .who = who };
    const conversion: formant.Conversion = .{ .context = &speaking, .run = SpeakingAs.run, .amount = 1.0 };
    var channel: formant.Channel = undefined;
    channel.reset();
    const started = std.Io.Clock.awake.now(io);
    for (samples, out) |in, *held| {
        held.* = formant.processSampleConverted(&channel, in, 1.0, .{}, @floatFromInt(rate), conversion);
    }
    const spent = started.durationTo(std.Io.Clock.awake.now(io)).nanoseconds;
    spent_ns.* += @intCast(@max(spent, 0));
    return out;
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/speech/wav";
    const model_path = args.next() orelse ".models/voice_convert.onnx";
    const out_root = args.next() orelse "zig-out/voice-samples";
    const wanted: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 6;

    const bytes = try std.Io.Dir.cwd().readFileAlloc(io, model_path, gpa, .limited(32 << 20));
    const net = voice_convert.read(bytes) orelse {
        std.debug.print("voice_samples: {s} is not a voice this engine reads\n", .{model_path});
        return 1;
    };
    try std.Io.Dir.cwd().createDirPath(io, out_root);

    // What the evaluation page plays, with nothing in it saying which system
    // made which sample: the page shuffles them and labels them by number.
    var manifest: std.Io.Writer.Allocating = .init(gpa);
    try manifest.writer.writeAll("{\n  \"samples\": [\n");
    var manifest_count: usize = 0;

    var listing: std.Io.Writer.Allocating = .init(gpa);
    try listing.writer.writeAll(
        \\# What the converted voice sounds like
        \\
        \\Every recording here is one the model never heard: the fifth of each
        \\speaker's recordings is held back from training, and these are taken from
        \\that. Each original is beside the same words carried onto another voice
        \\the model learned, through the engine's own conversion path at full
        \\amount. The speech is LibriSpeech dev-clean, CC BY 4.0.
        \\
        \\| Original | Said as | Speaker | Seconds |
        \\|---|---|---|---|
        \\
    );

    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var speakers = dir.iterate();
    var written: usize = 0;
    var spent_ns: u64 = 0;
    var seconds: f64 = 0;
    var who: u8 = 0;
    while (try speakers.next(io)) |speaker| {
        if (speaker.kind != .directory or written >= wanted) continue;
        const speaker_path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, speaker.name });
        var inner = std.Io.Dir.cwd().openDir(io, speaker_path, .{ .iterate = true }) catch continue;
        defer inner.close(io);
        var files = inner.iterate();
        var at: usize = 0;
        while (try files.next(io)) |entry| {
            if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".wav")) continue;
            at += 1;
            // The same every-fifth recording the trainer holds back.
            if (at % 5 != 0) continue;
            const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ speaker_path, entry.name });
            const held = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(64 << 20)) catch continue;
            const sound = wav.decode(gpa, held) catch continue;
            if (sound.samples.len < sound.sample_rate) continue;
            // Whose voice it is carried onto: the next one along, so the pairs
            // across the set cover the catalogue rather than one voice.
            who = @intCast((@as(usize, who) + 1) % voice_convert.voices);
            const said = try sayAs(gpa, io, sound.samples, &net, who, sound.sample_rate, &spent_ns);
            const stem = entry.name[0 .. entry.name.len - 4];
            const original_out = try std.fmt.allocPrint(gpa, "{s}/{s}.wav", .{ out_root, stem });
            const said_out = try std.fmt.allocPrint(gpa, "{s}/{s}-as-voice-{d}.wav", .{ out_root, stem, who });
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = original_out, .data = held });
            const encoded = try wav.encode(gpa, said, 1, sound.sample_rate);
            try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = said_out, .data = encoded });
            const length = @as(f64, @floatFromInt(sound.samples.len)) / @as(f64, @floatFromInt(sound.sample_rate));
            seconds += length;
            try listing.writer.print("| `{s}.wav` | `{s}-as-voice-{d}.wav` | {s} | {d:.1} |\n", .{ stem, stem, who, speaker.name, length });
            for ([_][]const u8{ "", "-as-voice" }) |which| {
                if (manifest_count > 0) try manifest.writer.writeAll(",\n");
                if (which.len == 0) {
                    try manifest.writer.print("    {{\"file\": \"{s}.wav\", \"kind\": \"sound\"}}", .{stem});
                } else {
                    try manifest.writer.print("    {{\"file\": \"{s}-as-voice-{d}.wav\", \"kind\": \"sound\"}}", .{ stem, who });
                }
                manifest_count += 1;
            }
            written += 1;
            break;
        }
    }
    if (written == 0) {
        std.debug.print("voice_samples: no held-back recording under {s}\n", .{root});
        return 1;
    }
    // What the conversion costs in the time it has: a second of speech has a
    // second to be converted in, and anything near that is not real time.
    try manifest.writer.writeAll("\n  ]\n}\n");
    const spent = @as(f64, @floatFromInt(spent_ns)) / 1_000_000_000.0;
    try listing.writer.print("\nConverting {d:.1} seconds of speech took {d:.3} seconds, which is {d:.1} times faster than the speech itself.\n", .{ seconds, spent, seconds / @max(spent, 1e-9) });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "{s}/LISTEN.md", .{out_root}), .data = listing.writer.buffered() });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = try std.fmt.allocPrint(gpa, "{s}/samples.json", .{out_root}), .data = manifest.writer.buffered() });
    std.debug.print("voice_samples: wrote {d} pair(s) under {s}, {d:.1}x faster than the speech\n", .{ written, out_root, seconds / @max(spent, 1e-9) });
    return 0;
}
