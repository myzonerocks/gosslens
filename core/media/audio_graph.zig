//! The offline audio graph: several tracks of clips placed on one timeline,
//! mixed to a bus at a stated rate. Sample-accurate by construction, since a
//! clip's position is a sample index rather than a time a float rounded.
//! Nothing here reads a clock: the same project renders the same bytes.

const std = @import("std");
const loudness = @import("loudness.zig");

pub const Error = error{ OutOfMemory, BadRate, BadLayout, TooLong };

/// The most audio one offline render holds, so a malformed project cannot ask
/// for a buffer the machine does not have. Four hours of stereo at 48 kHz.
pub const max_frames: usize = 48_000 * 60 * 60 * 4;

/// A fade shape. Linear is a straight line in amplitude; equal power holds the
/// loudness steady across a crossfade, which linear does not.
pub const Fade = enum(u8) { linear = 0, equal_power = 1 };

/// One piece of audio placed on a track. `samples` is interleaved at the
/// project's own channel count; the clip reads from `source_frame` and plays
/// at `start_frame` on the timeline.
pub const Clip = struct {
    samples: []const f32,
    channels: usize,
    start_frame: usize,
    source_frame: usize = 0,
    frames: usize,
    gain: f32 = 1,
    fade_in_frames: usize = 0,
    fade_out_frames: usize = 0,
    fade: Fade = .linear,
};

/// One track: clips, a track gain, and whether it ducks under another track.
pub const Track = struct {
    clips: []const Clip,
    gain: f32 = 1,
    /// Reduced by this many decibels whenever `duck_under` has audio. Zero
    /// leaves the track alone.
    duck_db: f32 = 0,
    /// The track index whose audio ducks this one, or null.
    duck_under: ?usize = null,
};

pub const Project = struct {
    tracks: []const Track,
    channels: usize,
    rate: u32,
    /// How long the render is. Zero asks for the length the clips reach.
    frames: usize = 0,
};

fn fadeGain(shape: Fade, position: f32) f32 {
    const held = std.math.clamp(position, 0, 1);
    return switch (shape) {
        .linear => held,
        .equal_power => @sin(held * std.math.pi / 2.0),
    };
}

fn clipGainAt(clip: Clip, offset: usize) f32 {
    var gain: f32 = clip.gain;
    if (clip.fade_in_frames > 0 and offset < clip.fade_in_frames) {
        gain *= fadeGain(clip.fade, @as(f32, @floatFromInt(offset)) / @as(f32, @floatFromInt(clip.fade_in_frames)));
    }
    if (clip.fade_out_frames > 0 and clip.frames > offset and clip.frames - offset <= clip.fade_out_frames) {
        const left = clip.frames - offset;
        gain *= fadeGain(clip.fade, @as(f32, @floatFromInt(left)) / @as(f32, @floatFromInt(clip.fade_out_frames)));
    }
    return gain;
}

/// How long the project's clips reach, which is the render length when the
/// project does not state one.
pub fn length(project: Project) usize {
    var frames: usize = 0;
    for (project.tracks) |track| {
        for (track.clips) |clip| frames = @max(frames, clip.start_frame + clip.frames);
    }
    return frames;
}

/// Renders one track into `out`, which is interleaved and already sized. A gap
/// between clips is silence, which is a fact about the project rather than an
/// absence of one: the samples are written, not left as they were.
fn renderTrack(track: Track, project: Project, out: []f32) void {
    @memset(out, 0);
    for (track.clips) |clip| {
        if (clip.channels != project.channels) continue;
        for (0..clip.frames) |offset| {
            const frame = clip.start_frame + offset;
            if (frame * project.channels >= out.len) break;
            const source = clip.source_frame + offset;
            if ((source + 1) * clip.channels > clip.samples.len) break;
            const gain = clipGainAt(clip, offset) * track.gain;
            for (0..project.channels) |channel| {
                out[frame * project.channels + channel] += clip.samples[source * clip.channels + channel] * gain;
            }
        }
    }
}

/// Renders the project to interleaved float samples the caller owns.
///
/// Mixing is a sum, so two tracks that each peak at full scale can exceed it;
/// the caller is told by the measurement rather than having its audio quietly
/// clipped here.
pub fn render(gpa: std.mem.Allocator, project: Project) Error![]f32 {
    if (project.rate == 0) return error.BadRate;
    if (project.channels == 0 or project.channels > 8) return error.BadLayout;
    const frames = if (project.frames > 0) project.frames else length(project);
    if (frames > max_frames) return error.TooLong;
    const out = try gpa.alloc(f32, frames * project.channels);
    errdefer gpa.free(out);
    @memset(out, 0);
    if (frames == 0) return out;

    const scratch = try gpa.alloc(f32, frames * project.channels);
    defer gpa.free(scratch);

    // Ducking reads another track's rendered audio, so every track is rendered
    // once into its own pass and then summed.
    const rendered = try gpa.alloc([]f32, project.tracks.len);
    defer {
        for (rendered) |buffer| gpa.free(buffer);
        gpa.free(rendered);
    }
    for (rendered) |*buffer| buffer.* = &.{};
    for (project.tracks, 0..) |track, index| {
        rendered[index] = try gpa.alloc(f32, frames * project.channels);
        renderTrack(track, project, rendered[index]);
    }

    for (project.tracks, 0..) |track, index| {
        @memcpy(scratch, rendered[index]);
        if (track.duck_under) |other| {
            if (other < project.tracks.len and other != index and track.duck_db > 0) {
                const floor = std.math.pow(f32, 10.0, -track.duck_db / 20.0);
                for (0..frames) |frame| {
                    var loudest: f32 = 0;
                    for (0..project.channels) |channel| {
                        loudest = @max(loudest, @abs(rendered[other][frame * project.channels + channel]));
                    }
                    // Any audio at all on the other track ducks this one fully;
                    // the ramp belongs to the automation, not to the gate.
                    const gain = if (loudest > 0.0001) floor else 1;
                    for (0..project.channels) |channel| scratch[frame * project.channels + channel] *= gain;
                }
            }
        }
        for (out, scratch) |*sample, add| sample.* += add;
    }
    return out;
}

/// Renders and measures in one pass, which is what an export does: the file is
/// written and its programme loudness reported against the target.
pub const Rendered = struct {
    samples: []f32,
    measured: loudness.Measured,
};

pub fn renderMeasured(gpa: std.mem.Allocator, project: Project) !Rendered {
    const samples = try render(gpa, project);
    errdefer gpa.free(samples);
    return .{
        .samples = samples,
        .measured = try loudness.measure(gpa, samples, project.channels, project.rate),
    };
}

/// Converts between sample rates. The live mixer resamples 16-bit frames as
/// they arrive; this reads the float buffers an offline render holds, which is
/// a different signature over the same arithmetic rather than a second policy.
pub fn resample(gpa: std.mem.Allocator, samples: []const f32, channels: usize, from_rate: u32, to_rate: u32) Error![]f32 {
    if (from_rate == 0 or to_rate == 0) return error.BadRate;
    if (channels == 0) return error.BadLayout;
    if (from_rate == to_rate) return gpa.dupe(f32, samples);
    const frames = samples.len / channels;
    const out_frames = frames * to_rate / from_rate;
    const out = try gpa.alloc(f32, out_frames * channels);
    errdefer gpa.free(out);
    for (0..out_frames) |frame| {
        const position = @as(f64, @floatFromInt(frame)) * @as(f64, @floatFromInt(from_rate)) / @as(f64, @floatFromInt(to_rate));
        const left: usize = @intFromFloat(@floor(position));
        const fraction: f32 = @floatCast(position - @floor(position));
        const right = @min(left + 1, frames - 1);
        for (0..channels) |channel| {
            const a = samples[left * channels + channel];
            const b = samples[right * channels + channel];
            out[frame * channels + channel] = a + (b - a) * fraction;
        }
    }
    return out;
}

const t = std.testing;

fn tone(gpa: std.mem.Allocator, frames: usize, channels: usize, amplitude: f32) ![]f32 {
    const out = try gpa.alloc(f32, frames * channels);
    for (0..frames) |frame| {
        const value = amplitude * @as(f32, @floatCast(@sin(2.0 * std.math.pi * 440.0 * @as(f64, @floatFromInt(frame)) / 48_000.0)));
        for (0..channels) |channel| out[frame * channels + channel] = value;
    }
    return out;
}

test "a clip lands on the sample it was placed at, and a gap is written silence" {
    const gpa = t.allocator;
    const source = try tone(gpa, 100, 1, 0.5);
    defer gpa.free(source);
    const clips = [_]Clip{.{ .samples = source, .channels = 1, .start_frame = 480, .frames = 100 }};
    const tracks = [_]Track{.{ .clips = &clips }};
    const out = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000, .frames = 1000 });
    defer gpa.free(out);

    try t.expectEqual(@as(f32, 0), out[479]);
    try t.expectEqual(source[1], out[481]);
    try t.expectEqual(@as(f32, 0), out[580]);
}

test "two tracks sum, and a fade reaches silence at its own end" {
    const gpa = t.allocator;
    const source = try tone(gpa, 480, 2, 0.25);
    defer gpa.free(source);
    const a = [_]Clip{.{ .samples = source, .channels = 2, .start_frame = 0, .frames = 480 }};
    const b = [_]Clip{.{ .samples = source, .channels = 2, .start_frame = 0, .frames = 480, .fade_in_frames = 480 }};
    const tracks = [_]Track{ .{ .clips = &a }, .{ .clips = &b } };
    const out = try render(gpa, .{ .tracks = &tracks, .channels = 2, .rate = 48_000 });
    defer gpa.free(out);

    // At the first sample the faded track contributes nothing, so the mix is
    // the other track alone.
    try t.expectApproxEqAbs(source[0], out[0], 1e-6);
    // Halfway through, a linear fade contributes half.
    const half = 240 * 2;
    try t.expectApproxEqAbs(source[half] * 1.5, out[half], 1e-5);
}

test "an equal power fade holds its level where a linear one dips" {
    try t.expectApproxEqAbs(@as(f32, 0.5), fadeGain(.linear, 0.5), 1e-6);
    try t.expectApproxEqAbs(@as(f32, 0.7071), fadeGain(.equal_power, 0.5), 1e-4);
    // Both shapes still start at silence and end at full.
    for ([_]Fade{ .linear, .equal_power }) |shape| {
        try t.expectEqual(@as(f32, 0), fadeGain(shape, 0));
        try t.expectApproxEqAbs(@as(f32, 1), fadeGain(shape, 1), 1e-6);
    }
}

test "a music track ducks under speech and comes back when it stops" {
    const gpa = t.allocator;
    const music = try tone(gpa, 960, 1, 0.5);
    defer gpa.free(music);
    const speech = try tone(gpa, 480, 1, 0.5);
    defer gpa.free(speech);

    const speech_clips = [_]Clip{.{ .samples = speech, .channels = 1, .start_frame = 0, .frames = 480 }};
    const music_clips = [_]Clip{.{ .samples = music, .channels = 1, .start_frame = 0, .frames = 960 }};
    const tracks = [_]Track{
        .{ .clips = &speech_clips },
        .{ .clips = &music_clips, .duck_db = 12, .duck_under = 0 },
    };
    const out = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000 });
    defer gpa.free(out);

    // Under speech the music is twelve decibels down; past it, whole again.
    const ducked = out[100] - speech[100];
    try t.expectApproxEqAbs(music[100] * 0.2512, ducked, 1e-4);
    try t.expectApproxEqAbs(music[700], out[700], 1e-6);
}

test "a render answers its own loudness, and a resample keeps the programme" {
    const gpa = t.allocator;
    const source = try tone(gpa, 48_000 * 4, 1, 0.1);
    defer gpa.free(source);
    const clips = [_]Clip{.{ .samples = source, .channels = 1, .start_frame = 0, .frames = 48_000 * 4 }};
    const tracks = [_]Track{.{ .clips = &clips }};
    const held = try renderMeasured(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000 });
    defer gpa.free(held.samples);
    try t.expect(held.measured.integrated_lufs < -18 and held.measured.integrated_lufs > -28);

    const at_44 = try resample(gpa, held.samples, 1, 48_000, 44_100);
    defer gpa.free(at_44);
    try t.expectEqual(@as(usize, 48_000 * 4 * 44_100 / 48_000), at_44.len);
    const after = try loudness.measure(gpa, at_44, 1, 44_100);
    try t.expectApproxEqAbs(held.measured.integrated_lufs, after.integrated_lufs, 0.3);
}

test "a project that asks for more than the engine renders is refused" {
    const gpa = t.allocator;
    const tracks = [_]Track{.{ .clips = &.{} }};
    try t.expectError(error.TooLong, render(gpa, .{ .tracks = &tracks, .channels = 2, .rate = 48_000, .frames = max_frames + 1 }));
    try t.expectError(error.BadRate, render(gpa, .{ .tracks = &tracks, .channels = 2, .rate = 0 }));
    try t.expectError(error.BadLayout, render(gpa, .{ .tracks = &tracks, .channels = 0, .rate = 48_000 }));

    const empty = try render(gpa, .{ .tracks = &tracks, .channels = 2, .rate = 48_000 });
    defer gpa.free(empty);
    try t.expectEqual(@as(usize, 0), empty.len);
}
