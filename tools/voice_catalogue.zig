//! Writes the voice catalogue: what a person sounds like while they are
//! wearing a look, as packages of the published lens format over the engine's
//! own voice transform. A voice here is a setting of that transform, named for
//! what it sounds like; the same setting under another name is not a voice.

const std = @import("std");

/// One voice: how far the pitch moves, how far the formants move with it,
/// how much of it is machine, and the tuning it is pulled to. A voice is
/// counted by what it does to the signal, not by its name.
const Voice = struct {
    id: []const u8,
    name: []const u8,
    pitch: f32 = 1,
    formant: f32 = 1,
    robot: f32 = 0,
    /// What the voice is made of past its pitch: the tilt of its envelope and
    /// how much of it sits in the nasal and chest bands.
    tilt: f32 = 0,
    nasal: f32 = 0,
    chest: f32 = 0,
    tune: f32 = 0,
    /// The scale a tuned voice is pulled to, and the part of the signal a
    /// separated voice keeps, by the names the lens edition publishes.
    scale: []const u8 = "chromatic",
    key: u8 = 0,
    separate: []const u8 = "off",
    separate_strength: f32 = 1,
};

const voices = [_]Voice{
    .{ .id = "voice-deep-well", .name = "Deep Well", .pitch = 0.62, .formant = 0.72 },
    .{ .id = "voice-low-roll", .name = "Low Roll", .pitch = 0.7, .formant = 0.8 },
    .{ .id = "voice-grounded", .name = "Grounded", .pitch = 0.78, .formant = 0.88 },
    .{ .id = "voice-warm-reader", .name = "Warm Reader", .pitch = 0.86, .formant = 0.94 },
    .{ .id = "voice-steady", .name = "Steady", .pitch = 0.92, .formant = 0.98 },
    .{ .id = "voice-near-own", .name = "Near Own", .pitch = 0.97, .formant = 1.0 },
    .{ .id = "voice-light-lift", .name = "Light Lift", .pitch = 1.06, .formant = 1.02 },
    .{ .id = "voice-bright", .name = "Bright", .pitch = 1.14, .formant = 1.08 },
    .{ .id = "voice-quick-spark", .name = "Quick Spark", .pitch = 1.24, .formant = 1.14 },
    .{ .id = "voice-high-bell", .name = "High Bell", .pitch = 1.38, .formant = 1.2 },
    .{ .id = "voice-sprite", .name = "Sprite", .pitch = 1.52, .formant = 1.3 },
    .{ .id = "voice-piccolo", .name = "Piccolo", .pitch = 1.7, .formant = 1.4 },

    .{ .id = "voice-big-room", .name = "Big Room", .pitch = 1.0, .formant = 0.74 },
    .{ .id = "voice-broad", .name = "Broad", .pitch = 1.0, .formant = 0.84 },
    .{ .id = "voice-wide-throat", .name = "Wide Throat", .pitch = 0.94, .formant = 0.78 },
    .{ .id = "voice-small-room", .name = "Small Room", .pitch = 1.0, .formant = 1.18 },
    .{ .id = "voice-narrow", .name = "Narrow", .pitch = 1.0, .formant = 1.3 },
    .{ .id = "voice-tiny-throat", .name = "Tiny Throat", .pitch = 1.08, .formant = 1.44 },
    .{ .id = "voice-giant", .name = "Giant", .pitch = 0.55, .formant = 0.62 },
    .{ .id = "voice-colossus", .name = "Colossus", .pitch = 0.48, .formant = 0.56 },
    .{ .id = "voice-imp", .name = "Imp", .pitch = 1.62, .formant = 1.5 },
    .{ .id = "voice-pixie", .name = "Pixie", .pitch = 1.8, .formant = 1.58 },

    .{ .id = "voice-child-young", .name = "Young", .pitch = 1.44, .formant = 1.36 },
    .{ .id = "voice-teen", .name = "Teenage", .pitch = 1.18, .formant = 1.12 },
    .{ .id = "voice-elder-soft", .name = "Elder, Soft", .pitch = 0.9, .formant = 0.86, .robot = 0.06 },
    .{ .id = "voice-elder-rough", .name = "Elder, Rough", .pitch = 0.82, .formant = 0.8, .robot = 0.12 },

    .{ .id = "voice-robot-faint", .name = "Robot, Faint", .robot = 0.22 },
    .{ .id = "voice-robot-half", .name = "Robot, Half", .robot = 0.48 },
    .{ .id = "voice-robot-full", .name = "Robot, Full", .robot = 0.85 },
    .{ .id = "voice-machine", .name = "Machine", .pitch = 0.8, .formant = 0.9, .robot = 0.7 },
    .{ .id = "voice-android", .name = "Android", .pitch = 1.06, .formant = 1.04, .robot = 0.6 },
    .{ .id = "voice-broadcast", .name = "Broadcast", .pitch = 0.94, .formant = 0.92, .robot = 0.3 },
    .{ .id = "voice-handset", .name = "Handset", .pitch = 1.02, .formant = 1.16, .robot = 0.34 },
    .{ .id = "voice-tannoy", .name = "Tannoy", .pitch = 0.88, .formant = 1.1, .robot = 0.44 },
    .{ .id = "voice-static", .name = "Static", .pitch = 1.0, .formant = 1.0, .robot = 0.95 },

    .{ .id = "voice-sung-c-major", .name = "Sung, C Major", .tune = 0.9, .scale = "major", .key = 0 },
    .{ .id = "voice-sung-b-minor", .name = "Sung, B Minor", .tune = 0.9, .scale = "minor", .key = 11 },
    .{ .id = "voice-sung-g-major", .name = "Sung, G Major", .tune = 0.8, .scale = "major", .key = 7 },
    .{ .id = "voice-sung-c-minor", .name = "Sung, C Minor", .tune = 0.8, .scale = "minor", .key = 0 },
    .{ .id = "voice-sung-f-major", .name = "Sung, F Major", .tune = 0.7, .scale = "major", .key = 5 },
    .{ .id = "voice-sung-f-sharp-minor", .name = "Sung, F Sharp Minor", .tune = 0.7, .scale = "minor", .key = 6 },
    .{ .id = "voice-sung-chromatic", .name = "Sung, Chromatic", .tune = 0.85, .scale = "chromatic", .key = 0 },
    .{ .id = "voice-sung-high", .name = "Sung, High", .pitch = 1.3, .formant = 1.18, .tune = 0.9, .scale = "major", .key = 0 },
    .{ .id = "voice-sung-low", .name = "Sung, Low", .pitch = 0.72, .formant = 0.82, .tune = 0.9, .scale = "minor", .key = 11 },
    .{ .id = "voice-sung-robot", .name = "Sung, Machine", .robot = 0.5, .tune = 0.9, .scale = "major", .key = 7 },

    .{ .id = "voice-breath", .name = "Breath", .separate = "percussive", .separate_strength = 0.8 },
    .{ .id = "voice-breath-high", .name = "Breath, High", .pitch = 1.26, .formant = 1.16, .separate = "percussive", .separate_strength = 0.7 },
    .{ .id = "voice-tone-only", .name = "Tone Only", .separate = "harmonic", .separate_strength = 0.9 },
    .{ .id = "voice-tone-deep", .name = "Tone, Deep", .pitch = 0.7, .formant = 0.8, .separate = "harmonic", .separate_strength = 0.85 },
    .{ .id = "voice-whisper", .name = "Whisper", .formant = 1.1, .separate = "percussive", .separate_strength = 0.95 },
    .{ .id = "voice-rasp", .name = "Rasp", .pitch = 0.86, .robot = 0.2, .separate = "percussive", .separate_strength = 0.5 },

    .{ .id = "voice-bright-edge", .name = "Bright Edge", .tilt = 0.8 },
    .{ .id = "voice-dark-wood", .name = "Dark Wood", .tilt = -0.8 },
    .{ .id = "voice-nasal", .name = "Nasal", .nasal = 0.85 },
    .{ .id = "voice-clear-of-nose", .name = "Clear Of Nose", .nasal = -0.7 },
    .{ .id = "voice-chesty", .name = "Chesty", .chest = 0.9 },
    .{ .id = "voice-light-chest", .name = "Light Chest", .chest = -0.7 },
    .{ .id = "voice-warm-broadcast", .name = "Warm Broadcast", .pitch = 0.92, .tilt = -0.4, .chest = 0.6 },
    .{ .id = "voice-crisp-presenter", .name = "Crisp Presenter", .pitch = 1.04, .tilt = 0.5, .nasal = 0.2 },

    .{ .id = "voice-creature-low", .name = "Creature, Low", .pitch = 0.58, .formant = 0.68, .robot = 0.18 },
    .{ .id = "voice-creature-high", .name = "Creature, High", .pitch = 1.46, .formant = 1.52, .robot = 0.18 },
    .{ .id = "voice-dragon", .name = "Dragon", .pitch = 0.5, .formant = 0.64, .robot = 0.3 },
    .{ .id = "voice-ghost", .name = "Ghost", .pitch = 1.12, .formant = 0.86, .robot = 0.4, .separate = "percussive", .separate_strength = 0.6 },
    .{ .id = "voice-swarm", .name = "Swarm", .pitch = 1.34, .formant = 0.92, .robot = 0.55 },
    .{ .id = "voice-oracle", .name = "Oracle", .pitch = 0.76, .formant = 1.12, .robot = 0.36, .tune = 0.6, .scale = "minor", .key = 6 },
    .{ .id = "voice-herald", .name = "Herald", .pitch = 1.1, .formant = 0.96, .tune = 0.5, .scale = "major", .key = 5 },
    .{ .id = "voice-narrator", .name = "Narrator", .pitch = 0.88, .formant = 0.9 },
    .{ .id = "voice-announcer", .name = "Announcer", .pitch = 0.84, .formant = 0.94, .robot = 0.14 },
    .{ .id = "voice-storyteller", .name = "Storyteller", .pitch = 0.96, .formant = 0.92 },
};

fn settle(io: std.Io, gpa: std.mem.Allocator, path: []const u8, data: []const u8, checking: bool) !bool {
    if (!checking) {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
        return true;
    }
    const held = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(1 << 20)) catch return false;
    defer gpa.free(held);
    return std.mem.eql(u8, held, data);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    var checking = false;
    var root: []const u8 = "lenses/voices";
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--check")) checking = true else root = arg;
    }

    var drifted: usize = 0;
    var catalogue: std.Io.Writer.Allocating = .init(gpa);
    try catalogue.writer.writeAll(
        \\# The voice catalogue
        \\
        \\What a person sounds like while they wear a look. Each is a package of the
        \\published lens format over the engine's own voice transform: the pitch it
        \\moves, the formants it moves with it, how much of it is machine, the tuning
        \\it is pulled to, and the part of the signal it keeps.
        \\
        \\A voice here is a setting of that transform, named for what it sounds like.
        \\None of these is a recording of a person, and none imitates one.
        \\
        \\| Voice | Pitch | Formant | Machine | Tuned |
        \\|---|---|---|---|---|
        \\
    );

    for (voices) |voice| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, voice.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, directory);

        var document: std.Io.Writer.Allocating = .init(gpa);
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.voice.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": [],
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "voice", "type": "voice.transform", "inputs": {{"frame": "camera"}}, "params": {{}}, "voice": {{"pitch": {d}, "formant": {d}, "robot": {d}, "tilt": {d}, "nasal": {d}, "chest": {d}, "tune": {d}, "scale": "{s}", "key": {d}, "separate": "{s}", "separate_strength": {d}}}}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ voice.id, voice.name, voice.pitch, voice.formant, voice.robot, voice.tilt, voice.nasal, voice.chest, voice.tune, voice.scale, voice.key, voice.separate, voice.separate_strength });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;

        try catalogue.writer.print("| `{s}` | {d:.2} | {d:.2} | {d:.2} | {s} |\n", .{ voice.id, voice.pitch, voice.formant, voice.robot, if (voice.tune > 0) "yes" else "no" });
    }

    const catalogue_path = try std.fmt.allocPrint(gpa, "{s}/CATALOGUE.md", .{root});
    if (!try settle(init.io, gpa, catalogue_path, catalogue.writer.buffered(), checking)) drifted += 1;

    if (checking and drifted > 0) {
        std.debug.print("voice_catalogue: {d} file(s) differ from the table; run zig build voice-catalogue\n", .{drifted});
        return 1;
    }
    std.debug.print("voice_catalogue: {s} {d} voice(s)\n", .{ if (checking) "checked" else "wrote", voices.len });
    return 0;
}
