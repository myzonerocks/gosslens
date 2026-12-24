//! Runs an offline export on the device it will ship to: the composite's own
//! cpu pixels through the platform encoder, mixed audio through the same
//! recording, and then the written file read back to measure how far the two
//! tracks are apart.

const std = @import("std");
const recording = @import("media_recording");
const mp4 = @import("media").mp4;

/// The platform's codecs talk over binder, and a process that never started
/// its binder threads is never handed a buffer back. The entry point is on the
/// device but not in the toolchain's stub library, so it is looked up.
fn startBinderThreads() bool {
    const library = std.c.dlopen("libbinder_ndk.so", .{ .NOW = true }) orelse return false;
    const symbol = std.c.dlsym(library, "ABinderProcess_startThreadPool") orelse return false;
    const start: *const fn () callconv(.c) void = @ptrCast(@alignCast(symbol));
    start();
    return true;
}

const width: u32 = 640;
const height: u32 = 360;
const frame_count: u32 = 60;
const frame_us: i64 = 33_333;
const sample_rate: u32 = 48_000;
const channels: u32 = 2;

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const path = args.next() orelse "/data/local/tmp/goss-export-sync.mp4";

    if (!startBinderThreads()) {
        std.debug.print("export_sync: binder threads would not start, so the platform codecs cannot answer\n", .{});
        return 1;
    }

    if (!recording.supported) {
        std.debug.print("export_sync: this build has no recording backend, so nothing was measured\n", .{});
        return 0;
    }

    var record = recording.Recording.start(path, .{ .width = width, .height = height, .codec = .h264 }) catch |err| {
        std.debug.print("export_sync: the encoder would not start: {s}\n", .{@errorName(err)});
        return 1;
    };

    const frame = try gpa.alloc(u8, @as(usize, width) * height * 4);
    const chunk_frames: u32 = 1024;
    const audio = try gpa.alloc(f32, @as(usize, chunk_frames) * channels);

    var audio_written: u64 = 0;
    var phase: f32 = 0;
    for (0..frame_count) |index| {
        // A moving band, so a decoder reading this back sees motion rather
        // than one still colour the encoder could have guessed.
        const band: u32 = @intCast((index * height) / frame_count);
        for (0..height) |y| {
            const lit = y >= band and y < band + 24;
            for (0..width) |x| {
                const at = (y * width + x) * 4;
                frame[at + 0] = if (lit) 240 else 24;
                frame[at + 1] = @intCast((x * 255) / width);
                frame[at + 2] = if (lit) 24 else 200;
                frame[at + 3] = 255;
            }
        }
        const timestamp: i64 = @intCast(index * @as(usize, @intCast(frame_us)));
        record.submitRgba(frame, width * 4, timestamp) catch |err| {
            std.debug.print("export_sync: frame {d} was refused: {s}\n", .{ index, @errorName(err) });
            return 1;
        };

        // Audio for exactly the span this frame covers, so the two tracks are
        // meant to end together and any gap is the encoder's own.
        const wanted = @as(u64, @intCast((index + 1))) * @as(u64, @intCast(frame_us)) * sample_rate / 1_000_000;
        while (audio_written < wanted) {
            const take: u32 = @intCast(@min(@as(u64, chunk_frames), wanted - audio_written));
            for (0..take) |f| {
                const value = @sin(phase) * 0.25;
                phase += 2.0 * std.math.pi * 440.0 / @as(f32, @floatFromInt(sample_rate));
                audio[f * channels + 0] = value;
                audio[f * channels + 1] = value;
            }
            const stamp: i64 = @intCast(audio_written * 1_000_000 / sample_rate);
            record.submitAudio(audio[0 .. take * channels], take, sample_rate, channels, stamp) catch |err| {
                std.debug.print("export_sync: audio was refused at {d} frames: {s}\n", .{ audio_written, @errorName(err) });
                return 1;
            };
            audio_written += take;
        }
    }

    record.finish() catch |err| {
        std.debug.print("export_sync: the file would not close: {s}\n", .{@errorName(err)});
        return 1;
    };

    const written = std.Io.Dir.cwd().readFileAlloc(init.io, path, gpa, .limited(256 << 20)) catch |err| {
        std.debug.print("export_sync: the written file would not read back: {s}\n", .{@errorName(err)});
        return 1;
    };
    var timings: [8]mp4.TrackTiming = undefined;
    const found = mp4.readTrackTimings(written, &timings) catch |err| {
        std.debug.print("export_sync: the written file does not parse: {s}\n", .{@errorName(err)});
        return 1;
    };

    var video: ?mp4.TrackTiming = null;
    var audio_track: ?mp4.TrackTiming = null;
    for (timings[0..found]) |track| {
        switch (track.kind) {
            .video => video = track,
            .audio => audio_track = track,
        }
    }
    const v = video orelse {
        std.debug.print("export_sync: the written file carries no video track\n", .{});
        return 1;
    };
    const a = audio_track orelse {
        std.debug.print("export_sync: the written file carries no audio track\n", .{});
        return 1;
    };

    // Both tracks start at zero, so sync is the span each covers and how
    // evenly the video's frames are spaced. An encoder emits whole access
    // units and primes itself, so the audio runs a few of its own units past
    // the video; anything wider is drift a viewer would hear.
    const video_us = v.durationUs();
    const audio_us = a.durationUs();
    const unit_us: i64 = if (a.samples > 0) @divTrunc(audio_us, @as(i64, a.samples)) else 0;
    const allowed = unit_us * 3;
    const over = audio_us - video_us;
    const longest_frame_us: i64 = if (v.timescale > 0) @divTrunc(@as(i64, v.longest_delta) * 1_000_000, v.timescale) else 0;
    const shortest_frame_us: i64 = if (v.timescale > 0) @divTrunc(@as(i64, v.shortest_delta) * 1_000_000, v.timescale) else 0;

    std.debug.print(
        "export_sync: {d} cpu frames encoded into {d} bytes; video {d} samples over {d}us, frames {d}us to {d}us; audio {d} units over {d}us; audio runs {d}us past the video, {d} unit(s) of its own\n",
        .{ frame_count, written.len, v.samples, video_us, shortest_frame_us, longest_frame_us, a.samples, audio_us, over, @divTrunc(over, @max(unit_us, 1)) },
    );

    if (v.samples != frame_count) {
        std.debug.print("export_sync: FAIL {d} frames went in and {d} came out\n", .{ frame_count, v.samples });
        return 1;
    }
    // A frame spaced more than half a frame away from the cadence asked for is
    // a stutter, whatever the totals say.
    if (longest_frame_us - shortest_frame_us > @divTrunc(frame_us, 2)) {
        std.debug.print("export_sync: FAIL the video frames are unevenly spaced\n", .{});
        return 1;
    }
    if (over < 0 or over > allowed) {
        std.debug.print("export_sync: FAIL the audio is {d}us off the video, past the {d}us an encoder's priming explains\n", .{ over, allowed });
        return 1;
    }
    return 0;
}
