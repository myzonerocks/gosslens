//! A RIFF WAVE reader for the files the engine itself writes and the ones a
//! host hands it: PCM 8, 16, 24 and 32 bit and 32-bit float, any channel
//! count, chunks in any order. Untrusted input, so every length is checked
//! against the bytes that are actually there and a malformed file is refused.

const std = @import("std");

pub const Error = error{ NotWave, Unsupported, Truncated, OutOfMemory };

pub const Decoded = struct {
    /// Interleaved samples in -1..1, `frame_count * channels` of them.
    samples: []f32,
    frame_count: u32,
    sample_rate: u32,
    channels: u32,

    pub fn deinit(self: Decoded, gpa: std.mem.Allocator) void {
        gpa.free(self.samples);
    }
};

/// The largest decode this will attempt, which is an hour of stereo at 48 kHz.
pub const max_frames: usize = 48_000 * 60 * 60;

const Format = struct {
    tag: u16,
    channels: u16,
    sample_rate: u32,
    bits: u16,
};

fn readU16(bytes: []const u8, at: usize) u16 {
    return std.mem.readInt(u16, bytes[at..][0..2], .little);
}

fn readU32(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at..][0..4], .little);
}

/// Decodes a WAVE file into float samples. The caller owns the result.
pub fn decode(gpa: std.mem.Allocator, bytes: []const u8) Error!Decoded {
    if (bytes.len < 12 or !std.mem.eql(u8, bytes[0..4], "RIFF") or !std.mem.eql(u8, bytes[8..12], "WAVE")) return error.NotWave;

    var format: ?Format = null;
    var data: ?[]const u8 = null;
    var at: usize = 12;
    while (at + 8 <= bytes.len) {
        const id = bytes[at..][0..4];
        const size: usize = readU32(bytes, at + 4);
        const body_start = at + 8;
        // A chunk claiming more than the file holds is a truncated file, not a
        // chunk to read past the end of.
        if (size > bytes.len - body_start) return error.Truncated;
        const body = bytes[body_start .. body_start + size];
        if (std.mem.eql(u8, id, "fmt ")) {
            if (body.len < 16) return error.Truncated;
            var tag = readU16(body, 0);
            // WAVE_FORMAT_EXTENSIBLE carries the real tag in its sub-format GUID.
            if (tag == 0xFFFE and body.len >= 26) tag = readU16(body, 24);
            format = .{ .tag = tag, .channels = readU16(body, 2), .sample_rate = readU32(body, 4), .bits = readU16(body, 14) };
        } else if (std.mem.eql(u8, id, "data")) {
            data = body;
        }
        // Chunks are word aligned; a trailing pad byte is not part of the next id.
        at = body_start + size + (size & 1);
    }
    const fmt = format orelse return error.NotWave;
    const pcm = data orelse return error.NotWave;
    if (fmt.channels == 0 or fmt.sample_rate == 0) return error.Unsupported;

    const bytes_per_sample: usize = switch (fmt.bits) {
        8, 16, 24, 32 => fmt.bits / 8,
        else => return error.Unsupported,
    };
    const is_float = fmt.tag == 3;
    if (is_float and fmt.bits != 32) return error.Unsupported;
    if (!is_float and fmt.tag != 1) return error.Unsupported;

    const frame_bytes = bytes_per_sample * fmt.channels;
    const frame_count = pcm.len / frame_bytes;
    if (frame_count == 0) return error.Truncated;
    if (frame_count > max_frames) return error.Unsupported;

    const total = frame_count * fmt.channels;
    const out = try gpa.alloc(f32, total);
    errdefer gpa.free(out);
    for (0..total) |i| {
        const src = pcm[i * bytes_per_sample ..][0..bytes_per_sample];
        out[i] = switch (fmt.bits) {
            8 => (@as(f32, @floatFromInt(src[0])) - 128.0) / 128.0,
            16 => @as(f32, @floatFromInt(std.mem.readInt(i16, src[0..2], .little))) / 32768.0,
            24 => blk: {
                const raw: i32 = ((@as(i32, src[2]) << 24) | (@as(i32, src[1]) << 16) | (@as(i32, src[0]) << 8)) >> 8;
                break :blk @as(f32, @floatFromInt(raw)) / 8_388_608.0;
            },
            32 => if (is_float)
                @as(f32, @bitCast(std.mem.readInt(u32, src[0..4], .little)))
            else
                @as(f32, @floatFromInt(std.mem.readInt(i32, src[0..4], .little))) / 2_147_483_648.0,
            else => unreachable,
        };
        if (!std.math.isFinite(out[i])) out[i] = 0;
    }
    return .{ .samples = out, .frame_count = @intCast(frame_count), .sample_rate = fmt.sample_rate, .channels = fmt.channels };
}

const t = std.testing;

/// Writes a canonical 44-byte-header PCM16 file around the given frames.
fn pcm16(gpa: std.mem.Allocator, frames: []const i16, channels: u16, rate: u32) ![]u8 {
    const data_len: u32 = @intCast(frames.len * 2);
    const out = try gpa.alloc(u8, 44 + data_len);
    @memcpy(out[0..4], "RIFF");
    std.mem.writeInt(u32, out[4..8], 36 + data_len, .little);
    @memcpy(out[8..12], "WAVE");
    @memcpy(out[12..16], "fmt ");
    std.mem.writeInt(u32, out[16..20], 16, .little);
    std.mem.writeInt(u16, out[20..22], 1, .little);
    std.mem.writeInt(u16, out[22..24], channels, .little);
    std.mem.writeInt(u32, out[24..28], rate, .little);
    std.mem.writeInt(u32, out[28..32], rate * channels * 2, .little);
    std.mem.writeInt(u16, out[32..34], channels * 2, .little);
    std.mem.writeInt(u16, out[34..36], 16, .little);
    @memcpy(out[36..40], "data");
    std.mem.writeInt(u32, out[40..44], data_len, .little);
    for (frames, 0..) |v, i| std.mem.writeInt(i16, out[44 + i * 2 ..][0..2], v, .little);
    return out;
}

test "a pcm16 stereo file decodes to the frames it holds, scaled to one" {
    const gpa = t.allocator;
    const frames = [_]i16{ 0, 16384, -32768, 32767 };
    const file = try pcm16(gpa, &frames, 2, 44100);
    defer gpa.free(file);
    const d = try decode(gpa, file);
    defer d.deinit(gpa);
    try t.expectEqual(@as(u32, 2), d.frame_count);
    try t.expectEqual(@as(u32, 2), d.channels);
    try t.expectEqual(@as(u32, 44100), d.sample_rate);
    try t.expectApproxEqAbs(@as(f32, 0.5), d.samples[1], 0.0001);
    try t.expectApproxEqAbs(@as(f32, -1.0), d.samples[2], 0.0001);
    try t.expect(d.samples[3] > 0.999);
}

test "a chunk the file cannot hold is refused, as is something that is not a wave" {
    const gpa = t.allocator;
    const frames = [_]i16{ 1, 2, 3, 4 };
    const file = try pcm16(gpa, &frames, 1, 8000);
    defer gpa.free(file);
    // Claim a data chunk far past the end.
    std.mem.writeInt(u32, file[40..44], 1 << 30, .little);
    try t.expectError(error.Truncated, decode(gpa, file));
    try t.expectError(error.NotWave, decode(gpa, "not a wave at all"));
    try t.expectError(error.NotWave, decode(gpa, file[0..10]));
}

test "a float file and a 24-bit file both read back in range" {
    const gpa = t.allocator;
    // Float: one frame, mono, value 0.25.
    var f32file = try pcm16(gpa, &[_]i16{ 0, 0 }, 1, 48000);
    defer gpa.free(f32file);
    std.mem.writeInt(u16, f32file[20..22], 3, .little); // IEEE float
    std.mem.writeInt(u16, f32file[34..36], 32, .little);
    std.mem.writeInt(u32, f32file[40..44], 4, .little);
    std.mem.writeInt(u32, f32file[44..48], @bitCast(@as(f32, 0.25)), .little);
    const fd = try decode(gpa, f32file);
    defer fd.deinit(gpa);
    try t.expectEqual(@as(u32, 1), fd.frame_count);
    try t.expectApproxEqAbs(@as(f32, 0.25), fd.samples[0], 0.0001);

    // 24-bit: one frame, mono, full negative.
    var f24 = try pcm16(gpa, &[_]i16{ 0, 0 }, 1, 48000);
    defer gpa.free(f24);
    std.mem.writeInt(u16, f24[34..36], 24, .little);
    std.mem.writeInt(u32, f24[40..44], 3, .little);
    f24[44] = 0x00;
    f24[45] = 0x00;
    f24[46] = 0x80;
    const d24 = try decode(gpa, f24);
    defer d24.deinit(gpa);
    try t.expectApproxEqAbs(@as(f32, -1.0), d24.samples[0], 0.0001);
}

/// Writes interleaved float samples as a 16-bit PCM WAVE file. Sixteen bit is
/// what every consumer reads; a float file doubles the bytes for headroom an
/// export has already used.
///
/// Samples outside -1..1 are clamped rather than wrapped: a sum of tracks can
/// exceed full scale, and wrapping turns that into noise instead of a ceiling.
pub fn encode(gpa: std.mem.Allocator, samples: []const f32, channels: u32, sample_rate: u32) Error![]u8 {
    if (channels == 0 or sample_rate == 0) return error.Unsupported;
    const frames = samples.len / channels;
    if (frames > max_frames) return error.Unsupported;

    const data_bytes = frames * channels * 2;
    const out = try gpa.alloc(u8, 44 + data_bytes);
    errdefer gpa.free(out);

    @memcpy(out[0..4], "RIFF");
    std.mem.writeInt(u32, out[4..8], @intCast(36 + data_bytes), .little);
    @memcpy(out[8..12], "WAVE");
    @memcpy(out[12..16], "fmt ");
    std.mem.writeInt(u32, out[16..20], 16, .little);
    std.mem.writeInt(u16, out[20..22], 1, .little);
    std.mem.writeInt(u16, out[22..24], @intCast(channels), .little);
    std.mem.writeInt(u32, out[24..28], sample_rate, .little);
    std.mem.writeInt(u32, out[28..32], sample_rate * channels * 2, .little);
    std.mem.writeInt(u16, out[32..34], @intCast(channels * 2), .little);
    std.mem.writeInt(u16, out[34..36], 16, .little);
    @memcpy(out[36..40], "data");
    std.mem.writeInt(u32, out[40..44], @intCast(data_bytes), .little);

    for (0..frames * channels) |i| {
        const held = std.math.clamp(samples[i], -1.0, 1.0);
        const value: i16 = @intFromFloat(@round(held * 32767.0));
        std.mem.writeInt(i16, out[44 + i * 2 ..][0..2], value, .little);
    }
    return out;
}

test "a file this writes is a file this reads" {
    const gpa = std.testing.allocator;
    const frames = 480;
    const samples = try gpa.alloc(f32, frames * 2);
    defer gpa.free(samples);
    for (0..frames) |frame| {
        const value: f32 = @floatCast(0.5 * @sin(2.0 * std.math.pi * 440.0 * @as(f64, @floatFromInt(frame)) / 48_000.0));
        samples[frame * 2] = value;
        samples[frame * 2 + 1] = -value;
    }

    const bytes = try encode(gpa, samples, 2, 48_000);
    defer gpa.free(bytes);
    const read = try decode(gpa, bytes);
    defer read.deinit(gpa);

    try std.testing.expectEqual(@as(u32, 2), read.channels);
    try std.testing.expectEqual(@as(u32, 48_000), read.sample_rate);
    try std.testing.expectEqual(@as(u32, frames), read.frame_count);
    for (samples, read.samples) |want, got| try std.testing.expectApproxEqAbs(want, got, 1.0 / 32767.0);
}

test "a sum past full scale meets a ceiling rather than wrapping" {
    const gpa = std.testing.allocator;
    const loud = [_]f32{ 1.8, -1.8, 0 };
    const bytes = try encode(gpa, &loud, 1, 48_000);
    defer gpa.free(bytes);
    const read = try decode(gpa, bytes);
    defer read.deinit(gpa);
    try std.testing.expect(read.samples[0] > 0.99);
    try std.testing.expect(read.samples[1] < -0.99);
    try std.testing.expectEqual(@as(f32, 0), read.samples[2]);
}

test "a file with no channels or no rate is refused" {
    const gpa = std.testing.allocator;
    try std.testing.expectError(error.Unsupported, encode(gpa, &.{}, 0, 48_000));
    try std.testing.expectError(error.Unsupported, encode(gpa, &.{}, 1, 0));
}
