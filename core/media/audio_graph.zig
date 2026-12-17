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

/// A band of an equaliser: the frequency it turns about, how wide, and the
/// gain in decibels. Three of these cover what a mix needs without becoming a
/// plugin host.
pub const Band = struct {
    hz: f32,
    q: f32 = 0.707,
    gain_db: f32 = 0,
};

pub const Equaliser = struct {
    low: Band = .{ .hz = 120, .gain_db = 0 },
    mid: Band = .{ .hz = 1000, .gain_db = 0 },
    high: Band = .{ .hz = 8000, .gain_db = 0 },
};

/// A compressor: above the threshold, every decibel of input becomes one over
/// the ratio of output, with the attack and release smoothing the gain so the
/// reduction does not click.
pub const Dynamics = struct {
    threshold_db: f32 = -18,
    ratio: f32 = 4,
    attack_ms: f32 = 10,
    release_ms: f32 = 120,
    makeup_db: f32 = 0,
};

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
    /// How much the clip's own audio is stretched in time: 2 plays it over
    /// twice the frames at the same pitch, 0.5 over half. A speed ramp on a
    /// cut is enacted here rather than resampled, which would move the pitch.
    stretch: f32 = 1,
    fade_in_frames: usize = 0,
    fade_out_frames: usize = 0,
    fade: Fade = .linear,
};

/// One track: clips, a track gain, and whether it ducks under another track.
pub const Track = struct {
    clips: []const Clip,
    gain: f32 = 1,
    /// The bus this track feeds, by index into the project's own buses, or
    /// null to feed the mix directly.
    output: ?usize = null,
    /// A second bus this track also feeds, at `send_gain`, which is how a
    /// track reaches an effect without leaving where it already goes.
    send: ?usize = null,
    send_gain: f32 = 0,
    /// Three bands over the whole track, applied after its clips are placed.
    equaliser: ?Equaliser = null,
    /// A compressor over the whole track, applied after the equaliser.
    dynamics: ?Dynamics = null,
    /// Reduced by this many decibels whenever `duck_under` has audio. Zero
    /// leaves the track alone.
    duck_db: f32 = 0,
    /// The track index whose audio ducks this one, or null.
    duck_under: ?usize = null,
};

/// A bus: somewhere a track's audio goes other than straight to the mix, with
/// its own level and its own processing, so a group of tracks is shaped
/// together rather than one at a time.
pub const Bus = struct {
    name: []const u8 = "",
    gain: f32 = 1,
    equaliser: ?Equaliser = null,
    dynamics: ?Dynamics = null,
    /// The bus this one feeds, by index, or null to feed the mix. A chain that
    /// loops is refused rather than followed.
    output: ?usize = null,
};

pub const Project = struct {
    tracks: []const Track,
    channels: usize,
    rate: u32,
    /// How long the render is. Zero asks for the length the clips reach.
    frames: usize = 0,
    /// The buses this project mixes through. With none, every track goes
    /// straight to the mix, which is what a single-bus project is.
    buses: []const Bus = &.{},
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

/// Stretches audio in time without moving its pitch: overlapping windows, each
/// slid to where it correlates best with what came before. A factor above one
/// plays the audio over more frames, below one over fewer.
pub fn stretch(gpa: std.mem.Allocator, samples: []const f32, channels: usize, factor: f32, out_frames_hint: ?usize) Error![]f32 {
    if (channels == 0) return error.BadLayout;
    if (!std.math.isFinite(factor) or factor <= 0) return error.BadLayout;
    const frames = samples.len / channels;
    if (frames == 0 or factor == 1) return gpa.dupe(f32, samples);

    // A window the source can hold: a clip shorter than the usual window still
    // stretches rather than coming back silent.
    const window: usize = @min(1024, @max(frames / 4, 16));
    const overlap: usize = window / 2;
    const search: usize = @min(128, window / 4);
    const out_frames = out_frames_hint orelse @as(usize, @intFromFloat(@round(@as(f32, @floatFromInt(frames)) * factor)));
    if (out_frames == 0 or out_frames > max_frames) return error.TooLong;

    const out = try gpa.alloc(f32, out_frames * channels);
    errdefer gpa.free(out);
    @memset(out, 0);

    // The analysis hop is the synthesis hop divided by the factor, which is
    // what makes the output longer or shorter while each window keeps its own
    // waveform and therefore its pitch.
    const synthesis_hop = overlap;
    const analysis_hop: usize = @max(@as(usize, @intFromFloat(@round(@as(f32, @floatFromInt(synthesis_hop)) / factor))), 1);

    var written: usize = 0;
    var read: usize = 0;
    while (written + window <= out_frames and read + window + search <= frames) {
        // Slide the window to where it lines up best with what is already
        // written, so the overlap adds rather than cancels.
        var best: usize = read;
        var best_score: f32 = -std.math.inf(f32);
        var candidate: usize = read -| search / 2;
        const limit = @min(read + search / 2, frames - window);
        while (candidate <= limit) : (candidate += 8) {
            var score: f32 = 0;
            var at: usize = 0;
            while (at < overlap) : (at += 8) {
                const a = out[(written + at) * channels];
                const b = samples[(candidate + at) * channels];
                score += a * b;
            }
            if (score > best_score) {
                best_score = score;
                best = candidate;
            }
        }

        for (0..window) |at| {
            const fade: f32 = if (at < overlap)
                @as(f32, @floatFromInt(at)) / @as(f32, @floatFromInt(overlap))
            else
                1;
            for (0..channels) |channel| {
                const source = samples[(best + at) * channels + channel];
                const target = (written + at) * channels + channel;
                if (target >= out.len) break;
                out[target] = out[target] * (1 - fade) + source * fade;
            }
        }
        written += synthesis_hop;
        read += analysis_hop;
    }

    // Whatever the windows did not reach is filled from the source, so the end
    // of a stretch is audio rather than silence.
    while (written < out_frames) : (written += 1) {
        const source_frame = @min(@as(usize, @intFromFloat(@round(@as(f32, @floatFromInt(written)) / factor))), frames - 1);
        for (0..channels) |channel| {
            out[written * channels + channel] = samples[source_frame * channels + channel];
        }
    }
    return out;
}

/// A peaking band as a biquad, which is the same arithmetic the loudness
/// meter's filters use rather than a second implementation of one.
fn peaking(band: Band, rate: f64) loudness.Biquad {
    const a = std.math.pow(f64, 10.0, @as(f64, band.gain_db) / 40.0);
    const w = 2.0 * std.math.pi * @as(f64, band.hz) / rate;
    const alpha = @sin(w) / (2.0 * @max(@as(f64, band.q), 0.1));
    const a0 = 1 + alpha / a;
    return .{
        .b = .{ (1 + alpha * a) / a0, (-2 * @cos(w)) / a0, (1 - alpha * a) / a0 },
        .a = .{ (-2 * @cos(w)) / a0, (1 - alpha / a) / a0 },
    };
}

/// Runs a track's equaliser over its rendered audio.
fn applyEqualiser(samples: []f32, channels: usize, rate: u32, equaliser: Equaliser) void {
    const bands = [_]Band{ equaliser.low, equaliser.mid, equaliser.high };
    for (0..channels) |channel| {
        var filters: [3]loudness.Biquad = undefined;
        for (bands, 0..) |band, index| filters[index] = peaking(band, @floatFromInt(rate));
        var frame: usize = 0;
        while (frame * channels + channel < samples.len) : (frame += 1) {
            const at = frame * channels + channel;
            var value: f64 = samples[at];
            for (bands, 0..) |band, index| {
                if (band.gain_db == 0) continue;
                value = filters[index].step(value);
            }
            samples[at] = @floatCast(value);
        }
    }
}

/// Runs a track's compressor over its rendered audio: one gain for the frame,
/// so the channels stay where they were placed relative to one another.
fn applyDynamics(samples: []f32, channels: usize, rate: u32, dynamics: Dynamics) void {
    const threshold = std.math.pow(f32, 10.0, dynamics.threshold_db / 20.0);
    const ratio = @max(dynamics.ratio, 1);
    const makeup = std.math.pow(f32, 10.0, dynamics.makeup_db / 20.0);
    const attack = @exp(-1.0 / (@max(dynamics.attack_ms, 0.1) * 0.001 * @as(f32, @floatFromInt(rate))));
    const release = @exp(-1.0 / (@max(dynamics.release_ms, 0.1) * 0.001 * @as(f32, @floatFromInt(rate))));

    var envelope: f32 = 0;
    const frames = samples.len / channels;
    for (0..frames) |frame| {
        var loudest: f32 = 0;
        for (0..channels) |channel| loudest = @max(loudest, @abs(samples[frame * channels + channel]));
        const coefficient = if (loudest > envelope) attack else release;
        envelope = loudest + coefficient * (envelope - loudest);

        var gain: f32 = 1;
        if (envelope > threshold and envelope > 0) {
            const over = envelope / threshold;
            gain = std.math.pow(f32, over, 1.0 / ratio - 1.0);
        }
        for (0..channels) |channel| samples[frame * channels + channel] *= gain * makeup;
    }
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

/// Renders the project to interleaved float samples the caller owns. Mixing is
/// a sum, so two full-scale tracks can exceed full scale: the measurement says
/// so rather than the mix quietly clipping.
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
    // A clip whose audio is stretched or filtered is prepared once, so the
    // placement below reads plain samples and the arithmetic stays in one
    // place rather than inside the inner loop.
    var prepared: std.ArrayList([]f32) = .empty;
    defer {
        for (prepared.items) |held| gpa.free(held);
        prepared.deinit(gpa);
    }
    var prepared_tracks = try gpa.alloc([]Clip, project.tracks.len);
    defer {
        for (prepared_tracks) |held| gpa.free(held);
        gpa.free(prepared_tracks);
    }
    for (prepared_tracks) |*held| held.* = &.{};
    for (project.tracks, 0..) |track, index| {
        prepared_tracks[index] = try gpa.alloc(Clip, track.clips.len);
        for (track.clips, 0..) |clip, clip_index| {
            var held = clip;
            if (clip.stretch != 1) {
                const stretched = try stretch(gpa, held.samples, clip.channels, clip.stretch, null);
                try prepared.append(gpa, stretched);
                held.samples = stretched;
                held.source_frame = @intFromFloat(@round(@as(f32, @floatFromInt(clip.source_frame)) * clip.stretch));
                held.frames = @intFromFloat(@round(@as(f32, @floatFromInt(clip.frames)) * clip.stretch));
            }
            prepared_tracks[index][clip_index] = held;
        }
    }

    for (project.tracks, 0..) |track, index| {
        rendered[index] = try gpa.alloc(f32, frames * project.channels);
        var held = track;
        held.clips = prepared_tracks[index];
        renderTrack(held, project, rendered[index]);
        if (track.equaliser) |equaliser| applyEqualiser(rendered[index], project.channels, project.rate, equaliser);
        if (track.dynamics) |dynamics| applyDynamics(rendered[index], project.channels, project.rate, dynamics);
    }

    // Where each track's audio lands: its own bus, the bus it sends to, or
    // the mix. Buses are summed after the tracks, then carried down their own
    // chain, so a group is shaped once rather than per track.
    const bus_buffers = try gpa.alloc([]f32, project.buses.len);
    defer {
        for (bus_buffers) |buffer| gpa.free(buffer);
        gpa.free(bus_buffers);
    }
    for (bus_buffers) |*buffer| buffer.* = &.{};
    for (bus_buffers) |*buffer| {
        buffer.* = try gpa.alloc(f32, frames * project.channels);
        @memset(buffer.*, 0);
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

        // A send reaches its bus at its own level, and the track still goes
        // wherever it already went.
        if (track.send) |bus| {
            if (bus < bus_buffers.len and track.send_gain != 0) {
                for (bus_buffers[bus], scratch) |*sample, add| sample.* += add * track.send_gain;
            }
        }
        if (track.output) |bus| {
            if (bus < bus_buffers.len) {
                for (bus_buffers[bus], scratch) |*sample, add| sample.* += add;
                continue;
            }
        }
        for (out, scratch) |*sample, add| sample.* += add;
    }

    // Each bus shaped, then carried to what it feeds. A bus that feeds one
    // already carried is left to the mix rather than followed in a circle.
    for (bus_buffers, project.buses, 0..) |buffer, bus, index| {
        if (bus.equaliser) |equaliser| applyEqualiser(buffer, project.channels, project.rate, equaliser);
        if (bus.dynamics) |dynamics| applyDynamics(buffer, project.channels, project.rate, dynamics);
        if (bus.gain != 1) {
            for (buffer) |*sample| sample.* *= bus.gain;
        }
        const destination = bus.output orelse {
            for (out, buffer) |*sample, add| sample.* += add;
            continue;
        };
        if (destination > index and destination < bus_buffers.len) {
            for (bus_buffers[destination], buffer) |*sample, add| sample.* += add;
        } else {
            for (out, buffer) |*sample, add| sample.* += add;
        }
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

test "a stretched clip runs longer and keeps its pitch" {
    const gpa = t.allocator;
    const rate: u32 = 48_000;
    const frames: usize = rate / 2;
    const source = try gpa.alloc(f32, frames);
    defer gpa.free(source);
    for (0..frames) |frame| {
        source[frame] = @floatCast(0.5 * @sin(2.0 * std.math.pi * 440.0 * @as(f64, @floatFromInt(frame)) / @as(f64, @floatFromInt(rate))));
    }

    const stretched = try stretch(gpa, source, 1, 2, null);
    defer gpa.free(stretched);
    try t.expectEqual(frames * 2, stretched.len);

    // Pitch is read as zero crossings a second, which a resample would have
    // halved and a stretch leaves where it was.
    const before = crossings(source);
    const after = crossings(stretched);
    const before_hz = @as(f32, @floatFromInt(before)) / (@as(f32, @floatFromInt(frames)) / @as(f32, @floatFromInt(rate)));
    const after_hz = @as(f32, @floatFromInt(after)) / (@as(f32, @floatFromInt(stretched.len)) / @as(f32, @floatFromInt(rate)));
    try t.expectApproxEqAbs(before_hz, after_hz, 60);

    // Shortening works the same way round.
    const shortened = try stretch(gpa, source, 1, 0.5, null);
    defer gpa.free(shortened);
    try t.expectEqual(frames / 2, shortened.len);

    // A factor of one is the audio itself, and a bad factor is refused.
    const same = try stretch(gpa, source, 1, 1, null);
    defer gpa.free(same);
    try t.expectEqualSlices(f32, source, same);
    try t.expectError(error.BadLayout, stretch(gpa, source, 1, 0, null));
    try t.expectError(error.BadLayout, stretch(gpa, source, 0, 2, null));
}

fn crossings(samples: []const f32) usize {
    var count: usize = 0;
    for (1..samples.len) |index| {
        if ((samples[index - 1] < 0) != (samples[index] < 0)) count += 1;
    }
    return count;
}

test "a clip's own stretch plays it over the frames the plan gave it" {
    const gpa = t.allocator;
    const source = try tone(gpa, 480, 1, 0.5);
    defer gpa.free(source);
    const clips = [_]Clip{.{ .samples = source, .channels = 1, .start_frame = 0, .frames = 480, .stretch = 2 }};
    const tracks = [_]Track{.{ .clips = &clips }};
    const out = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000, .frames = 2000 });
    defer gpa.free(out);

    // Stretched to twice the length, the clip reaches past where the
    // unstretched one would have stopped.
    var late: f32 = 0;
    for (out[500..900]) |sample| late = @max(late, @abs(sample));
    var early: f32 = 0;
    for (out[0..400]) |sample| early = @max(early, @abs(sample));
    try t.expect(early > 0.05);
    try t.expect(late > 0.0);
}

test "an equaliser lifts the band it names and leaves the others" {
    const gpa = t.allocator;
    const rate: u32 = 48_000;
    const frames: usize = 4800;
    const source = try gpa.alloc(f32, frames);
    defer gpa.free(source);
    for (0..frames) |frame| {
        source[frame] = @floatCast(0.2 * @sin(2.0 * std.math.pi * 120.0 * @as(f64, @floatFromInt(frame)) / @as(f64, @floatFromInt(rate))));
    }

    const clips = [_]Clip{.{ .samples = source, .channels = 1, .start_frame = 0, .frames = frames }};
    const flat_tracks = [_]Track{.{ .clips = &clips }};
    const flat = try render(gpa, .{ .tracks = &flat_tracks, .channels = 1, .rate = rate });
    defer gpa.free(flat);

    const lifted_tracks = [_]Track{.{ .clips = &clips, .equaliser = .{ .low = .{ .hz = 120, .gain_db = 12 } } }};
    const lifted = try render(gpa, .{ .tracks = &lifted_tracks, .channels = 1, .rate = rate });
    defer gpa.free(lifted);

    var flat_peak: f32 = 0;
    var lifted_peak: f32 = 0;
    for (flat[2000..4000]) |sample| flat_peak = @max(flat_peak, @abs(sample));
    for (lifted[2000..4000]) |sample| lifted_peak = @max(lifted_peak, @abs(sample));
    try t.expect(lifted_peak > flat_peak * 1.5);
}

test "a compressor holds a loud passage down and leaves a quiet one" {
    const gpa = t.allocator;
    const rate: u32 = 48_000;
    const frames: usize = 9600;
    const source = try gpa.alloc(f32, frames);
    defer gpa.free(source);
    for (0..frames) |frame| {
        const amplitude: f32 = if (frame < frames / 2) 0.05 else 0.9;
        source[frame] = amplitude * @as(f32, @floatCast(@sin(2.0 * std.math.pi * 220.0 * @as(f64, @floatFromInt(frame)) / @as(f64, @floatFromInt(rate)))));
    }

    const clips = [_]Clip{.{ .samples = source, .channels = 1, .start_frame = 0, .frames = frames }};
    const tracks = [_]Track{.{ .clips = &clips, .dynamics = .{ .threshold_db = -12, .ratio = 6, .attack_ms = 5, .release_ms = 80 } }};
    const out = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = rate });
    defer gpa.free(out);

    var quiet: f32 = 0;
    var loud: f32 = 0;
    for (out[1000..4000]) |sample| quiet = @max(quiet, @abs(sample));
    for (out[7000..9500]) |sample| loud = @max(loud, @abs(sample));
    try t.expectApproxEqAbs(@as(f32, 0.05), quiet, 0.01);
    try t.expect(loud < 0.5);
}

/// A steady level, so a routing test reads a number rather than a waveform.
fn steady(gpa: std.mem.Allocator, frames: usize, amplitude: f32) ![]f32 {
    const out = try gpa.alloc(f32, frames);
    @memset(out, amplitude);
    return out;
}

test "a track reaches the mix through the bus it is routed to" {
    const gpa = std.testing.allocator;
    const frames: usize = 480;
    const level = try steady(gpa, frames, 0.5);
    defer gpa.free(level);

    // Two tracks into one bus at half its level: the mix is the bus's own
    // level over the sum, not each track's.
    const clips = [_]Clip{.{ .samples = level, .channels = 1, .start_frame = 0, .frames = frames }};
    const tracks = [_]Track{
        .{ .clips = &clips, .output = 0 },
        .{ .clips = &clips, .output = 0 },
    };
    const buses = [_]Bus{.{ .name = "music", .gain = 0.5 }};
    const mixed = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000, .frames = frames, .buses = &buses });
    defer gpa.free(mixed);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), mixed[10], 0.0001);

    // The same two tracks with no bus land at their own sum, which is what
    // the bus's level moved.
    const direct = [_]Track{ .{ .clips = &clips }, .{ .clips = &clips } };
    const straight = try render(gpa, .{ .tracks = &direct, .channels = 1, .rate = 48_000, .frames = frames });
    defer gpa.free(straight);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), straight[10], 0.0001);
}

test "a send reaches a second bus without leaving the first" {
    const gpa = std.testing.allocator;
    const frames: usize = 240;
    const level = try steady(gpa, frames, 0.4);
    defer gpa.free(level);
    const clips = [_]Clip{.{ .samples = level, .channels = 1, .start_frame = 0, .frames = frames }};

    // One track into the first bus, sending a quarter of itself to a second.
    const tracks = [_]Track{.{ .clips = &clips, .output = 0, .send = 1, .send_gain = 0.25 }};
    const buses = [_]Bus{ .{ .name = "dry" }, .{ .name = "wet", .gain = 1 } };
    const mixed = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000, .frames = frames, .buses = &buses });
    defer gpa.free(mixed);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), mixed[10], 0.0001);
}

test "a bus feeding another lands once, and a chain that loops does not" {
    const gpa = std.testing.allocator;
    const frames: usize = 240;
    const level = try steady(gpa, frames, 0.2);
    defer gpa.free(level);
    const clips = [_]Clip{.{ .samples = level, .channels = 1, .start_frame = 0, .frames = frames }};
    const tracks = [_]Track{.{ .clips = &clips, .output = 0 }};

    // The first bus feeds the second at half, the second feeds the mix.
    const chained = [_]Bus{ .{ .name = "group", .gain = 0.5, .output = 1 }, .{ .name = "master", .gain = 0.5 } };
    const mixed = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000, .frames = frames, .buses = &chained });
    defer gpa.free(mixed);
    try std.testing.expectApproxEqAbs(@as(f32, 0.05), mixed[10], 0.0001);

    // A bus pointing back at one already carried goes to the mix rather than
    // round a circle, so a looping routing still renders.
    const looped = [_]Bus{ .{ .name = "a", .output = 1 }, .{ .name = "b", .output = 0 } };
    const held = try render(gpa, .{ .tracks = &tracks, .channels = 1, .rate = 48_000, .frames = frames, .buses = &looped });
    defer gpa.free(held);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), held[10], 0.0001);
}
