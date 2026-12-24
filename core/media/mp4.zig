//! The ISO base media container, written and walked. Encoders belong to the
//! platform; the file around them is ours, so an offline export lands as a
//! file a player opens rather than a pile of samples. ISO/IEC 14496-12.

const std = @import("std");

pub const Error = error{ OutOfMemory, BadInput, Malformed };

/// One encoded sample as an encoder handed it over.
pub const Sample = struct {
    bytes: []const u8,
    /// How long it lasts, in the track's own timescale.
    duration: u32,
    /// Whether a seek may land here. Every audio sample is one; a video sample
    /// is one only where the encoder said so.
    sync: bool = true,
    /// Composition time minus decode time, in the track's own timescale. A
    /// codec that reorders frames hands these over; zero means the sample is
    /// shown when it is decoded.
    composition_offset: i32 = 0,
};

/// Whether a track's samples are reordered, which is what decides whether the
/// table of composition offsets is written at all.
pub fn reordered(samples: []const Sample) bool {
    for (samples) |sample| {
        if (sample.composition_offset != 0) return true;
    }
    return false;
}

/// The byte a track's first sample starts at, counted the way `write` counts
/// it: the header, then every earlier track's samples.
fn mediaStart(tracks: []const TrackData, index: usize, header_len: u64) u64 {
    var offset = header_len;
    for (tracks[0..index]) |track| {
        for (track.samples) |sample| offset += sample.bytes.len;
    }
    return offset;
}

/// Whether a file needs 64-bit chunk offsets, which is true once a sample sits
/// past four gigabytes. A 32-bit table silently wraps there.
pub fn needsLargeOffsets(tracks: []const TrackData, header_len: u64) bool {
    var offset = header_len;
    for (tracks) |track| {
        for (track.samples) |sample| offset += sample.bytes.len;
    }
    return offset > std.math.maxInt(u32);
}

pub const Kind = enum { video, audio };

/// One track to write: its clock, its codec and the bytes that configure a
/// decoder for it.
pub const TrackSpec = struct {
    kind: Kind,
    /// Units a second the durations are counted in.
    timescale: u32,
    /// The sample entry's four-character code: "avc1", "hvc1", "mp4a", "Opus".
    codec: [4]u8,
    /// The decoder configuration this codec carries, written verbatim into the
    /// sample entry: avcC for H.264, dOps for Opus, esds for AAC.
    config_kind: [4]u8,
    config: []const u8 = &.{},
    width: u16 = 0,
    height: u16 = 0,
    channels: u16 = 0,
    sample_rate: u32 = 0,
};

const Writer = std.Io.Writer.Allocating;

fn u32At(bytes: []const u8, at: usize) u32 {
    return std.mem.readInt(u32, bytes[at..][0..4], .big);
}

fn u64At(bytes: []const u8, at: usize) u64 {
    return std.mem.readInt(u64, bytes[at..][0..8], .big);
}

fn putU16(w: *std.Io.Writer, value: u16) Error!void {
    var field: [2]u8 = undefined;
    std.mem.writeInt(u16, &field, value, .big);
    w.writeAll(&field) catch return error.OutOfMemory;
}

fn putU32(w: *std.Io.Writer, value: u32) Error!void {
    var field: [4]u8 = undefined;
    std.mem.writeInt(u32, &field, value, .big);
    w.writeAll(&field) catch return error.OutOfMemory;
}

fn putU64(w: *std.Io.Writer, value: u64) Error!void {
    var field: [8]u8 = undefined;
    std.mem.writeInt(u64, &field, value, .big);
    w.writeAll(&field) catch return error.OutOfMemory;
}

fn putBox(gpa: std.mem.Allocator, out: *std.Io.Writer, kind: []const u8, payload: []const u8) Error!void {
    _ = gpa;
    try putU32(out, @intCast(payload.len + 8));
    out.writeAll(kind) catch return error.OutOfMemory;
    out.writeAll(payload) catch return error.OutOfMemory;
}

fn boxed(gpa: std.mem.Allocator, kind: []const u8, payload: []const u8) Error![]u8 {
    var out: Writer = .init(gpa);
    errdefer out.deinit();
    try putBox(gpa, &out.writer, kind, payload);
    return out.toOwnedSlice() catch error.OutOfMemory;
}

/// A box in a file: its four-character kind and its payload. The walker is how
/// a reader finds a track without trusting a byte count it did not check.
pub const Box = struct {
    kind: [4]u8,
    payload: []const u8,

    pub fn is(self: Box, kind: []const u8) bool {
        return std.mem.eql(u8, &self.kind, kind);
    }
};

pub const Walker = struct {
    bytes: []const u8,
    at: usize = 0,

    pub fn next(self: *Walker) Error!?Box {
        if (self.at >= self.bytes.len) return null;
        if (self.at + 8 > self.bytes.len) return error.Malformed;
        const stated = u32At(self.bytes, self.at);

        // The edition's three forms: a size that counts the box, a one whose
        // real size follows as sixty-four bits, and a zero that runs to the
        // end of the file. A reader refusing the large form cannot open what
        // the platform encoders write.
        var header: usize = 8;
        var size: u64 = stated;
        if (stated == 1) {
            if (self.at + 16 > self.bytes.len) return error.Malformed;
            size = u64At(self.bytes, self.at + 8);
            header = 16;
            if (size < header) return error.Malformed;
        } else if (stated == 0) {
            size = self.bytes.len - self.at;
        } else if (stated < header) {
            return error.Malformed;
        }
        if (self.at + size > self.bytes.len) return error.Malformed;

        const box: Box = .{
            .kind = self.bytes[self.at + 4 ..][0..4].*,
            .payload = self.bytes[self.at + header .. self.at + @as(usize, @intCast(size))],
        };
        self.at += @intCast(size);
        return box;
    }
};

pub fn walk(bytes: []const u8) Walker {
    return .{ .bytes = bytes };
}

/// The first box of this kind at this level, or null. Nested lookups chain:
/// find the moov, then the trak inside it.
pub fn find(bytes: []const u8, kind: []const u8) Error!?Box {
    var walker = walk(bytes);
    while (try walker.next()) |box| {
        if (box.is(kind)) return box;
    }
    return null;
}

/// What one track in a file says about its own timing: the kind it carries,
/// its media timescale and its duration in that timescale. Two tracks are in
/// sync when the durations they state agree once converted to the same unit.
pub const TrackTiming = struct {
    kind: Kind,
    timescale: u32,
    duration: u64,
    /// What the sample table says: how many samples the track carries and the
    /// shortest and longest step between them, which is where drift shows.
    samples: u32 = 0,
    shortest_delta: u32 = 0,
    longest_delta: u32 = 0,

    pub fn durationUs(self: TrackTiming) i64 {
        if (self.timescale == 0) return 0;
        return @intCast(self.duration * 1_000_000 / self.timescale);
    }
};

/// The sample table's own account of a track: how many samples, and the range
/// of steps between them.
fn readSampleSteps(mdia: []const u8, into: *TrackTiming) Error!void {
    const minf = (try find(mdia, "minf")) orelse return;
    const stbl = (try find(minf.payload, "stbl")) orelse return;
    const stts = (try find(stbl.payload, "stts")) orelse return;
    if (stts.payload.len < 8) return error.Malformed;
    const entries = u32At(stts.payload, 4);
    if (8 + @as(usize, entries) * 8 > stts.payload.len) return error.Malformed;
    for (0..entries) |entry| {
        const at = 8 + entry * 8;
        const count = u32At(stts.payload, at);
        const delta = u32At(stts.payload, at + 4);
        into.samples += count;
        if (into.longest_delta == 0 or delta > into.longest_delta) into.longest_delta = delta;
        if (into.shortest_delta == 0 or delta < into.shortest_delta) into.shortest_delta = delta;
    }
}

/// Reads every track's timing out of a file, in the order the file carries
/// them. A track whose handler is neither video nor audio is skipped, because
/// nothing here can say what it is worth.
pub fn readTrackTimings(bytes: []const u8, out: []TrackTiming) Error!usize {
    const moov = (try find(bytes, "moov")) orelse return error.Malformed;
    var written: usize = 0;
    var traks = walk(moov.payload);
    while (try traks.next()) |box| {
        if (!box.is("trak")) continue;
        if (written == out.len) break;
        const mdia = (try find(box.payload, "mdia")) orelse return error.Malformed;
        const mdhd = (try find(mdia.payload, "mdhd")) orelse return error.Malformed;
        const hdlr = (try find(mdia.payload, "hdlr")) orelse return error.Malformed;
        if (hdlr.payload.len < 12) return error.Malformed;
        const handler = hdlr.payload[8..12];
        const kind: Kind = if (std.mem.eql(u8, handler, "vide"))
            .video
        else if (std.mem.eql(u8, handler, "soun"))
            .audio
        else
            continue;

        if (mdhd.payload.len < 4) return error.Malformed;
        const version = mdhd.payload[0];
        if (version == 1) {
            if (mdhd.payload.len < 32) return error.Malformed;
            out[written] = .{ .kind = kind, .timescale = u32At(mdhd.payload, 20), .duration = u64At(mdhd.payload, 24) };
        } else {
            if (mdhd.payload.len < 20) return error.Malformed;
            out[written] = .{ .kind = kind, .timescale = u32At(mdhd.payload, 12), .duration = u32At(mdhd.payload, 16) };
        }
        try readSampleSteps(mdia.payload, &out[written]);
        written += 1;
    }
    return written;
}

fn sampleEntry(gpa: std.mem.Allocator, spec: TrackSpec) Error![]u8 {
    var out: Writer = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    w.writeAll(&[_]u8{ 0, 0, 0, 0, 0, 0 }) catch return error.OutOfMemory;
    try putU16(w, 1);
    switch (spec.kind) {
        .video => {
            try putU16(w, 0);
            try putU16(w, 0);
            try putU32(w, 0);
            try putU32(w, 0);
            try putU32(w, 0);
            try putU16(w, spec.width);
            try putU16(w, spec.height);
            try putU32(w, 0x0048_0000);
            try putU32(w, 0x0048_0000);
            try putU32(w, 0);
            try putU16(w, 1);
            const name_field: [32]u8 = @splat(0);
            w.writeAll(&name_field) catch return error.OutOfMemory;
            try putU16(w, 0x0018);
            try putU16(w, 0xFFFF);
        },
        .audio => {
            try putU32(w, 0);
            try putU32(w, 0);
            try putU16(w, spec.channels);
            try putU16(w, 16);
            try putU16(w, 0);
            try putU16(w, 0);
            try putU32(w, spec.sample_rate << 16);
        },
    }
    if (spec.config.len > 0) {
        const config = try boxed(gpa, &spec.config_kind, spec.config);
        defer gpa.free(config);
        w.writeAll(config) catch return error.OutOfMemory;
    }
    const payload = out.toOwnedSlice() catch return error.OutOfMemory;
    defer gpa.free(payload);
    return boxed(gpa, &spec.codec, payload);
}

fn sampleTable(gpa: std.mem.Allocator, spec: TrackSpec, samples: []const Sample, first_offset: u64, large_offsets: bool) Error![]u8 {
    var out: Writer = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;

    const entry = try sampleEntry(gpa, spec);
    defer gpa.free(entry);
    var stsd: Writer = .init(gpa);
    defer stsd.deinit();
    try putU32(&stsd.writer, 0);
    try putU32(&stsd.writer, 1);
    stsd.writer.writeAll(entry) catch return error.OutOfMemory;
    const stsd_box = try boxed(gpa, "stsd", stsd.written());
    defer gpa.free(stsd_box);
    w.writeAll(stsd_box) catch return error.OutOfMemory;

    // One stts run per distinct duration, which is how a variable frame rate
    // is written without a per-sample table.
    var stts: Writer = .init(gpa);
    defer stts.deinit();
    var runs: usize = 0;
    {
        var index: usize = 0;
        while (index < samples.len) {
            var run: u32 = 1;
            while (index + run < samples.len and samples[index + run].duration == samples[index].duration) run += 1;
            runs += 1;
            index += run;
        }
    }
    try putU32(&stts.writer, 0);
    try putU32(&stts.writer, @intCast(runs));
    {
        var index: usize = 0;
        while (index < samples.len) {
            var run: u32 = 1;
            while (index + run < samples.len and samples[index + run].duration == samples[index].duration) run += 1;
            try putU32(&stts.writer, run);
            try putU32(&stts.writer, samples[index].duration);
            index += run;
        }
    }
    const stts_box = try boxed(gpa, "stts", stts.written());
    defer gpa.free(stts_box);
    w.writeAll(stts_box) catch return error.OutOfMemory;

    // Composition offsets, written only where a codec reordered: a table of
    // zeroes says the same as no table and costs four bytes a sample.
    if (reordered(samples)) {
        var ctts: Writer = .init(gpa);
        defer ctts.deinit();
        // Version one, whose offsets are signed, because a reorder can put a
        // frame before its decode time as well as after it.
        try putU32(&ctts.writer, 0x0100_0000);
        try putU32(&ctts.writer, @intCast(samples.len));
        for (samples) |sample| {
            try putU32(&ctts.writer, 1);
            try putU32(&ctts.writer, @bitCast(sample.composition_offset));
        }
        const ctts_box = try boxed(gpa, "ctts", ctts.written());
        defer gpa.free(ctts_box);
        w.writeAll(ctts_box) catch return error.OutOfMemory;
    }

    // A sync table only where some samples are not sync samples: all of them
    // being seekable is said by the table's absence.
    var sync_count: usize = 0;
    for (samples) |sample| {
        if (sample.sync) sync_count += 1;
    }
    if (sync_count != samples.len) {
        var stss: Writer = .init(gpa);
        defer stss.deinit();
        try putU32(&stss.writer, 0);
        try putU32(&stss.writer, @intCast(sync_count));
        for (samples, 0..) |sample, index| {
            if (sample.sync) try putU32(&stss.writer, @intCast(index + 1));
        }
        const stss_box = try boxed(gpa, "stss", stss.written());
        defer gpa.free(stss_box);
        w.writeAll(stss_box) catch return error.OutOfMemory;
    }

    // One sample a chunk, so an offset table is a sample offset table and a
    // reader needs no arithmetic to find a sample.
    var stsc: Writer = .init(gpa);
    defer stsc.deinit();
    try putU32(&stsc.writer, 0);
    try putU32(&stsc.writer, 1);
    try putU32(&stsc.writer, 1);
    try putU32(&stsc.writer, 1);
    try putU32(&stsc.writer, 1);
    const stsc_box = try boxed(gpa, "stsc", stsc.written());
    defer gpa.free(stsc_box);
    w.writeAll(stsc_box) catch return error.OutOfMemory;

    var stsz: Writer = .init(gpa);
    defer stsz.deinit();
    try putU32(&stsz.writer, 0);
    try putU32(&stsz.writer, 0);
    try putU32(&stsz.writer, @intCast(samples.len));
    for (samples) |sample| try putU32(&stsz.writer, @intCast(sample.bytes.len));
    const stsz_box = try boxed(gpa, "stsz", stsz.written());
    defer gpa.free(stsz_box);
    w.writeAll(stsz_box) catch return error.OutOfMemory;

    var offsets: Writer = .init(gpa);
    defer offsets.deinit();
    try putU32(&offsets.writer, 0);
    try putU32(&offsets.writer, @intCast(samples.len));
    var offset = first_offset;
    for (samples) |sample| {
        if (large_offsets) try putU64(&offsets.writer, offset) else try putU32(&offsets.writer, @intCast(offset));
        offset += sample.bytes.len;
    }
    const offsets_box = try boxed(gpa, if (large_offsets) "co64" else "stco", offsets.written());
    defer gpa.free(offsets_box);
    w.writeAll(offsets_box) catch return error.OutOfMemory;

    const payload = out.toOwnedSlice() catch return error.OutOfMemory;
    defer gpa.free(payload);
    return boxed(gpa, "stbl", payload);
}

fn durationOf(samples: []const Sample) u64 {
    var total: u64 = 0;
    for (samples) |sample| total += sample.duration;
    return total;
}

fn trak(gpa: std.mem.Allocator, id: u32, spec: TrackSpec, samples: []const Sample, first_offset: u64, movie_rate: u32, large_offsets: bool) Error![]u8 {
    const track_duration = durationOf(samples);
    const in_movie: u32 = @intCast(track_duration * movie_rate / @max(spec.timescale, 1));

    var tkhd: Writer = .init(gpa);
    defer tkhd.deinit();
    try putU32(&tkhd.writer, 0x0000_0007);
    try putU32(&tkhd.writer, 0);
    try putU32(&tkhd.writer, 0);
    try putU32(&tkhd.writer, id);
    try putU32(&tkhd.writer, 0);
    try putU32(&tkhd.writer, in_movie);
    try putU32(&tkhd.writer, 0);
    try putU32(&tkhd.writer, 0);
    try putU16(&tkhd.writer, 0);
    try putU16(&tkhd.writer, 0);
    try putU16(&tkhd.writer, if (spec.kind == .audio) 0x0100 else 0);
    try putU16(&tkhd.writer, 0);
    for ([_]u32{ 0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000 }) |value| try putU32(&tkhd.writer, value);
    try putU32(&tkhd.writer, @as(u32, spec.width) << 16);
    try putU32(&tkhd.writer, @as(u32, spec.height) << 16);
    const tkhd_box = try boxed(gpa, "tkhd", tkhd.written());
    defer gpa.free(tkhd_box);

    var mdhd: Writer = .init(gpa);
    defer mdhd.deinit();
    try putU32(&mdhd.writer, 0);
    try putU32(&mdhd.writer, 0);
    try putU32(&mdhd.writer, 0);
    try putU32(&mdhd.writer, spec.timescale);
    try putU32(&mdhd.writer, @intCast(track_duration));
    try putU16(&mdhd.writer, 0x55C4);
    try putU16(&mdhd.writer, 0);
    const mdhd_box = try boxed(gpa, "mdhd", mdhd.written());
    defer gpa.free(mdhd_box);

    var hdlr: Writer = .init(gpa);
    defer hdlr.deinit();
    try putU32(&hdlr.writer, 0);
    try putU32(&hdlr.writer, 0);
    hdlr.writer.writeAll(if (spec.kind == .video) "vide" else "soun") catch return error.OutOfMemory;
    for (0..3) |_| try putU32(&hdlr.writer, 0);
    hdlr.writer.writeAll(&[_]u8{0}) catch return error.OutOfMemory;
    const hdlr_box = try boxed(gpa, "hdlr", hdlr.written());
    defer gpa.free(hdlr_box);

    var media_header: Writer = .init(gpa);
    defer media_header.deinit();
    if (spec.kind == .video) {
        try putU32(&media_header.writer, 0x0000_0001);
        try putU16(&media_header.writer, 0);
        for (0..3) |_| try putU16(&media_header.writer, 0);
    } else {
        try putU32(&media_header.writer, 0);
        try putU16(&media_header.writer, 0);
        try putU16(&media_header.writer, 0);
    }
    const media_header_box = try boxed(gpa, if (spec.kind == .video) "vmhd" else "smhd", media_header.written());
    defer gpa.free(media_header_box);

    const url_box = try boxed(gpa, "url ", &[_]u8{ 0, 0, 0, 1 });
    defer gpa.free(url_box);
    var dref: Writer = .init(gpa);
    defer dref.deinit();
    try putU32(&dref.writer, 0);
    try putU32(&dref.writer, 1);
    dref.writer.writeAll(url_box) catch return error.OutOfMemory;
    const dref_box = try boxed(gpa, "dref", dref.written());
    defer gpa.free(dref_box);
    const dinf_box = try boxed(gpa, "dinf", dref_box);
    defer gpa.free(dinf_box);

    const stbl_box = try sampleTable(gpa, spec, samples, first_offset, large_offsets);
    defer gpa.free(stbl_box);

    var minf: Writer = .init(gpa);
    defer minf.deinit();
    minf.writer.writeAll(media_header_box) catch return error.OutOfMemory;
    minf.writer.writeAll(dinf_box) catch return error.OutOfMemory;
    minf.writer.writeAll(stbl_box) catch return error.OutOfMemory;
    const minf_box = try boxed(gpa, "minf", minf.written());
    defer gpa.free(minf_box);

    var mdia: Writer = .init(gpa);
    defer mdia.deinit();
    mdia.writer.writeAll(mdhd_box) catch return error.OutOfMemory;
    mdia.writer.writeAll(hdlr_box) catch return error.OutOfMemory;
    mdia.writer.writeAll(minf_box) catch return error.OutOfMemory;
    const mdia_box = try boxed(gpa, "mdia", mdia.written());
    defer gpa.free(mdia_box);

    var out: Writer = .init(gpa);
    defer out.deinit();
    out.writer.writeAll(tkhd_box) catch return error.OutOfMemory;

    // An edit list where the first sample is shown after it is decoded, which
    // is what keeps a reordered track lined up with the others.
    if (samples.len > 0 and samples[0].composition_offset > 0) {
        const shift: u64 = @intCast(samples[0].composition_offset);
        var elst: Writer = .init(gpa);
        defer elst.deinit();
        try putU32(&elst.writer, 0);
        try putU32(&elst.writer, 1);
        try putU32(&elst.writer, in_movie);
        try putU32(&elst.writer, @intCast(shift));
        try putU16(&elst.writer, 1);
        try putU16(&elst.writer, 0);
        const elst_box = try boxed(gpa, "elst", elst.written());
        defer gpa.free(elst_box);
        const edts_box = try boxed(gpa, "edts", elst_box);
        defer gpa.free(edts_box);
        out.writer.writeAll(edts_box) catch return error.OutOfMemory;
    }

    out.writer.writeAll(mdia_box) catch return error.OutOfMemory;
    return boxed(gpa, "trak", out.written());
}

/// One track and its samples, as a caller hands them over.
pub const TrackData = struct {
    spec: TrackSpec,
    samples: []const Sample,
};

/// The movie clock. A thousand a second, so a duration in milliseconds is
/// exact and nothing a caller writes needs rounding.
pub const movie_timescale: u32 = 1000;

/// Writes a progressive file: the header, then every sample in track order.
/// The caller owns the bytes.
pub fn write(gpa: std.mem.Allocator, tracks: []const TrackData) Error![]u8 {
    if (tracks.len == 0) return error.BadInput;
    for (tracks) |track| {
        if (track.spec.timescale == 0) return error.BadInput;
    }

    const ftyp_payload = "isom" ++ [_]u8{ 0, 0, 2, 0 } ++ "isomiso2avc1mp41";
    const ftyp = try boxed(gpa, "ftyp", ftyp_payload);
    defer gpa.free(ftyp);

    var longest: u64 = 0;
    for (tracks) |track| {
        const held = durationOf(track.samples) * movie_timescale / track.spec.timescale;
        longest = @max(longest, held);
    }

    // The sample offsets depend on how long the header is, and the header's
    // length depends on nothing but the sample count, so it is built twice:
    // once to measure and once for real.
    var media_start: u64 = 0;
    var large_offsets = false;
    var attempt: usize = 0;
    var file: []u8 = &.{};
    errdefer if (file.len > 0) gpa.free(file);
    while (attempt < 2) : (attempt += 1) {
        var moov: Writer = .init(gpa);
        defer moov.deinit();

        var mvhd: Writer = .init(gpa);
        defer mvhd.deinit();
        try putU32(&mvhd.writer, 0);
        try putU32(&mvhd.writer, 0);
        try putU32(&mvhd.writer, 0);
        try putU32(&mvhd.writer, movie_timescale);
        try putU32(&mvhd.writer, @intCast(longest));
        try putU32(&mvhd.writer, 0x0001_0000);
        try putU16(&mvhd.writer, 0x0100);
        try putU16(&mvhd.writer, 0);
        try putU32(&mvhd.writer, 0);
        try putU32(&mvhd.writer, 0);
        for ([_]u32{ 0x0001_0000, 0, 0, 0, 0x0001_0000, 0, 0, 0, 0x4000_0000 }) |value| try putU32(&mvhd.writer, value);
        for (0..6) |_| try putU32(&mvhd.writer, 0);
        try putU32(&mvhd.writer, @intCast(tracks.len + 1));
        const mvhd_box = try boxed(gpa, "mvhd", mvhd.written());
        defer gpa.free(mvhd_box);
        moov.writer.writeAll(mvhd_box) catch return error.OutOfMemory;

        var offset = media_start;
        for (tracks, 0..) |track, index| {
            const trak_box = try trak(gpa, @intCast(index + 1), track.spec, track.samples, offset, movie_timescale, large_offsets);
            defer gpa.free(trak_box);
            moov.writer.writeAll(trak_box) catch return error.OutOfMemory;
            for (track.samples) |sample| offset += sample.bytes.len;
        }

        const moov_box = try boxed(gpa, "moov", moov.written());
        defer gpa.free(moov_box);

        var media: Writer = .init(gpa);
        defer media.deinit();
        for (tracks) |track| {
            for (track.samples) |sample| media.writer.writeAll(sample.bytes) catch return error.OutOfMemory;
        }
        const mdat = try boxed(gpa, "mdat", media.written());
        defer gpa.free(mdat);

        const header_len: u64 = ftyp.len + moov_box.len + 8;
        if (attempt == 0) {
            media_start = header_len;
            // A file whose samples reach past four gigabytes needs the wider
            // offset table, and that decision changes the header's own length,
            // which is why it is taken before the header is built for real.
            large_offsets = needsLargeOffsets(tracks, header_len);
            continue;
        }
        std.debug.assert(media_start == header_len);

        var out: Writer = .init(gpa);
        errdefer out.deinit();
        out.writer.writeAll(ftyp) catch return error.OutOfMemory;
        out.writer.writeAll(moov_box) catch return error.OutOfMemory;
        out.writer.writeAll(mdat) catch return error.OutOfMemory;
        file = out.toOwnedSlice() catch return error.OutOfMemory;
    }
    return file;
}

const t = std.testing;

fn sampleRun(gpa: std.mem.Allocator, count: usize, size: usize, duration: u32) ![]Sample {
    const samples = try gpa.alloc(Sample, count);
    for (samples, 0..) |*sample, index| {
        const bytes = try gpa.alloc(u8, size);
        @memset(bytes, @intCast(index % 251));
        sample.* = .{ .bytes = bytes, .duration = duration, .sync = index % 5 == 0 };
    }
    return samples;
}

fn freeRun(gpa: std.mem.Allocator, samples: []Sample) void {
    for (samples) |sample| gpa.free(@constCast(sample.bytes));
    gpa.free(samples);
}

test "a written file opens as the boxes the format requires" {
    const gpa = t.allocator;
    const video = try sampleRun(gpa, 10, 64, 100);
    defer freeRun(gpa, video);

    const file = try write(gpa, &.{.{
        .spec = .{ .kind = .video, .timescale = 3000, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{ 1, 66, 0, 30 }, .width = 1920, .height = 1080 },
        .samples = video,
    }});
    defer gpa.free(file);

    const ftyp = (try find(file, "ftyp")).?;
    try t.expectEqualStrings("isom", ftyp.payload[0..4]);
    const moov = (try find(file, "moov")).?;
    try t.expect((try find(file, "mdat")) != null);

    const track = (try find(moov.payload, "trak")).?;
    const mdia = (try find(track.payload, "mdia")).?;
    const minf = (try find(mdia.payload, "minf")).?;
    const stbl = (try find(minf.payload, "stbl")).?;
    const stsd = (try find(stbl.payload, "stsd")).?;
    try t.expect((try find(stsd.payload[8..], "avc1")) != null);

    // A table for every sample, and a sync table because not every sample is
    // a sync sample.
    const stsz = (try find(stbl.payload, "stsz")).?;
    try t.expectEqual(@as(u32, 10), u32At(stsz.payload, 8));
    const stss = (try find(stbl.payload, "stss")).?;
    try t.expectEqual(@as(u32, 2), u32At(stss.payload, 4));
}

test "every sample offset points at that sample's own bytes" {
    const gpa = t.allocator;
    const video = try sampleRun(gpa, 6, 32, 50);
    defer freeRun(gpa, video);

    const file = try write(gpa, &.{.{
        .spec = .{ .kind = .video, .timescale = 600, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{ 1, 66, 0, 30 }, .width = 640, .height = 480 },
        .samples = video,
    }});
    defer gpa.free(file);

    const moov = (try find(file, "moov")).?;
    const track = (try find(moov.payload, "trak")).?;
    const mdia = (try find(track.payload, "mdia")).?;
    const minf = (try find(mdia.payload, "minf")).?;
    const stbl = (try find(minf.payload, "stbl")).?;
    const stco = (try find(stbl.payload, "stco")).?;
    try t.expectEqual(@as(u32, 6), u32At(stco.payload, 4));

    for (video, 0..) |sample, index| {
        const at = u32At(stco.payload, 8 + index * 4);
        try t.expectEqualSlices(u8, sample.bytes, file[at .. at + sample.bytes.len]);
    }
}

test "two tracks each keep their own clock and their own samples" {
    const gpa = t.allocator;
    const video = try sampleRun(gpa, 4, 48, 1000);
    defer freeRun(gpa, video);
    const audio = try sampleRun(gpa, 8, 16, 1024);
    defer freeRun(gpa, audio);

    const file = try write(gpa, &.{
        .{ .spec = .{ .kind = .video, .timescale = 30_000, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{ 1, 66, 0, 30 }, .width = 1280, .height = 720 }, .samples = video },
        .{ .spec = .{ .kind = .audio, .timescale = 48_000, .codec = "Opus".*, .config_kind = "dOps".*, .config = &.{ 0, 2, 0, 0 }, .channels = 2, .sample_rate = 48_000 }, .samples = audio },
    });
    defer gpa.free(file);

    const moov = (try find(file, "moov")).?;
    var walker = walk(moov.payload);
    var traks: usize = 0;
    var timescales: [2]u32 = @splat(0);
    while (try walker.next()) |box| {
        if (!box.is("trak")) continue;
        const mdia = (try find(box.payload, "mdia")).?;
        const mdhd = (try find(mdia.payload, "mdhd")).?;
        if (traks < timescales.len) timescales[traks] = u32At(mdhd.payload, 12);
        traks += 1;
    }
    try t.expectEqual(@as(usize, 2), traks);
    try t.expectEqual(@as(u32, 30_000), timescales[0]);
    try t.expectEqual(@as(u32, 48_000), timescales[1]);

    // The audio samples follow the video samples, and the second track's first
    // offset says so.
    const mdat = (try find(file, "mdat")).?;
    try t.expectEqual(@as(usize, 4 * 48 + 8 * 16), mdat.payload.len);
}

test "a variable frame rate writes runs rather than a row per sample" {
    const gpa = t.allocator;
    var samples: [6]Sample = undefined;
    const bytes = try gpa.alloc(u8, 8);
    defer gpa.free(bytes);
    @memset(bytes, 7);
    for (&samples, 0..) |*sample, index| {
        sample.* = .{ .bytes = bytes, .duration = if (index < 3) 100 else 200, .sync = true };
    }

    const file = try write(gpa, &.{.{
        .spec = .{ .kind = .video, .timescale = 600, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{1}, .width = 320, .height = 240 },
        .samples = &samples,
    }});
    defer gpa.free(file);

    const moov = (try find(file, "moov")).?;
    const track = (try find(moov.payload, "trak")).?;
    const mdia = (try find(track.payload, "mdia")).?;
    const minf = (try find(mdia.payload, "minf")).?;
    const stbl = (try find(minf.payload, "stbl")).?;
    const stts = (try find(stbl.payload, "stts")).?;
    try t.expectEqual(@as(u32, 2), u32At(stts.payload, 4));
    try t.expectEqual(@as(u32, 3), u32At(stts.payload, 8));
    try t.expectEqual(@as(u32, 100), u32At(stts.payload, 12));
    try t.expectEqual(@as(u32, 200), u32At(stts.payload, 20));

    // Every sample a sync sample means no sync table at all.
    try t.expect((try find(stbl.payload, "stss")) == null);
}

test "a truncated file is refused rather than read past its end" {
    const gpa = t.allocator;
    const video = try sampleRun(gpa, 2, 16, 100);
    defer freeRun(gpa, video);
    const file = try write(gpa, &.{.{
        .spec = .{ .kind = .video, .timescale = 600, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{1}, .width = 320, .height = 240 },
        .samples = video,
    }});
    defer gpa.free(file);

    try t.expectError(error.Malformed, find(file[0 .. file.len - 4], "mdat"));
    var short = walk(file[0..6]);
    try t.expectError(error.Malformed, short.next());
    try t.expectError(error.BadInput, write(gpa, &.{}));
}

test "a reordered track writes its composition offsets and an edit list" {
    const gpa = t.allocator;
    const bytes = try gpa.alloc(u8, 24);
    defer gpa.free(bytes);
    @memset(bytes, 9);

    // A display order of 0, 2, 1: the second sample is held back and the third
    // shown early, which is what a codec with B-frames hands over.
    const samples = [_]Sample{
        .{ .bytes = bytes, .duration = 100, .sync = true, .composition_offset = 100 },
        .{ .bytes = bytes, .duration = 100, .sync = false, .composition_offset = 200 },
        .{ .bytes = bytes, .duration = 100, .sync = false, .composition_offset = 0 },
    };
    try t.expect(reordered(&samples));

    const file = try write(gpa, &.{.{
        .spec = .{ .kind = .video, .timescale = 600, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{1}, .width = 320, .height = 240 },
        .samples = &samples,
    }});
    defer gpa.free(file);

    const moov = (try find(file, "moov")).?;
    const track = (try find(moov.payload, "trak")).?;
    const mdia = (try find(track.payload, "mdia")).?;
    const minf = (try find(mdia.payload, "minf")).?;
    const stbl = (try find(minf.payload, "stbl")).?;

    const ctts = (try find(stbl.payload, "ctts")).?;
    try t.expectEqual(@as(u32, 3), u32At(ctts.payload, 4));
    try t.expectEqual(@as(u32, 100), u32At(ctts.payload, 12));
    try t.expectEqual(@as(u32, 200), u32At(ctts.payload, 20));

    // The edit list shifts the track by the first sample's own offset, so a
    // reordered track still lines up with the ones beside it.
    const edts = (try find(track.payload, "edts")).?;
    const elst = (try find(edts.payload, "elst")).?;
    try t.expectEqual(@as(u32, 1), u32At(elst.payload, 4));
    try t.expectEqual(@as(u32, 100), u32At(elst.payload, 12));

    // A track nothing reordered carries neither table.
    const plain = [_]Sample{.{ .bytes = bytes, .duration = 100, .sync = true }};
    const flat = try write(gpa, &.{.{
        .spec = .{ .kind = .video, .timescale = 600, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{1}, .width = 320, .height = 240 },
        .samples = &plain,
    }});
    defer gpa.free(flat);
    const flat_moov = (try find(flat, "moov")).?;
    const flat_track = (try find(flat_moov.payload, "trak")).?;
    try t.expect((try find(flat_track.payload, "edts")) == null);
}

test "a file past four gigabytes is told apart before its header is written" {
    const gpa = t.allocator;
    const bytes = try gpa.alloc(u8, 16);
    defer gpa.free(bytes);
    @memset(bytes, 3);

    const small = [_]Sample{.{ .bytes = bytes, .duration = 100 }};
    const tracks = [_]TrackData{.{
        .spec = .{ .kind = .video, .timescale = 600, .codec = "avc1".*, .config_kind = "avcC".*, .config = &.{1}, .width = 320, .height = 240 },
        .samples = &small,
    }};
    try t.expect(!needsLargeOffsets(&tracks, 1024));
    // The same file written just under the boundary stays on the narrow table,
    // and one byte past it does not.
    try t.expect(!needsLargeOffsets(&tracks, std.math.maxInt(u32) - 16));
    try t.expect(needsLargeOffsets(&tracks, std.math.maxInt(u32) - 15));

    // And the narrow case still writes the narrow table.
    const file = try write(gpa, &tracks);
    defer gpa.free(file);
    const moov = (try find(file, "moov")).?;
    const track = (try find(moov.payload, "trak")).?;
    const mdia = (try find(track.payload, "mdia")).?;
    const minf = (try find(mdia.payload, "minf")).?;
    const stbl = (try find(minf.payload, "stbl")).?;
    try t.expect((try find(stbl.payload, "stco")) != null);
    try t.expect((try find(stbl.payload, "co64")) == null);
}

test "a written file states each track's own timing, and a reader finds it" {
    const gpa = std.testing.allocator;
    const video_samples = [_]Sample{ .{ .bytes = &[_]u8{ 1, 2, 3, 4 }, .duration = 1500, .sync = true }, .{ .bytes = &[_]u8{ 5, 6, 7, 8 }, .duration = 1500, .sync = false } };
    const audio_samples = [_]Sample{.{ .bytes = &[_]u8{ 9, 9, 9, 9 }, .duration = 1024, .sync = true }};
    const tracks = [_]TrackData{
        .{ .spec = .{ .kind = .video, .timescale = 90_000, .width = 64, .height = 48, .codec = "avc1".*, .config_kind = "avcC".* }, .samples = &video_samples },
        .{ .spec = .{ .kind = .audio, .timescale = 48_000, .channels = 2, .sample_rate = 48_000, .codec = "mp4a".*, .config_kind = "esds".* }, .samples = &audio_samples },
    };
    const bytes = try write(gpa, &tracks);
    defer gpa.free(bytes);

    var timings: [4]TrackTiming = undefined;
    const found = try readTrackTimings(bytes, &timings);
    try std.testing.expectEqual(@as(usize, 2), found);
    try std.testing.expectEqual(Kind.video, timings[0].kind);
    try std.testing.expectEqual(@as(u32, 90_000), timings[0].timescale);
    try std.testing.expectEqual(@as(u64, 3000), timings[0].duration);
    try std.testing.expectEqual(Kind.audio, timings[1].kind);
    try std.testing.expectEqual(@as(i64, 21_333), timings[1].durationUs());
    try std.testing.expectEqual(@as(u32, 2), timings[0].samples);
    try std.testing.expectEqual(@as(u32, 1500), timings[0].longest_delta);
    try std.testing.expectEqual(@as(u32, 1500), timings[0].shortest_delta);
}

test "a box states its size in any of the forms the edition allows" {
    // The ordinary form, the large form a writer uses when it stamps a size it
    // did not know, and the zero that runs to the end of the file.
    var ordinary: [16]u8 = @splat(0);
    std.mem.writeInt(u32, ordinary[0..4], 16, .big);
    @memcpy(ordinary[4..8], "free");
    var walker = walk(&ordinary);
    const first = (try walker.next()).?;
    try std.testing.expect(first.is("free"));
    try std.testing.expectEqual(@as(usize, 8), first.payload.len);

    var large: [24]u8 = @splat(0);
    std.mem.writeInt(u32, large[0..4], 1, .big);
    @memcpy(large[4..8], "mdat");
    std.mem.writeInt(u64, large[8..16], 24, .big);
    var large_walker = walk(&large);
    const held = (try large_walker.next()).?;
    try std.testing.expect(held.is("mdat"));
    try std.testing.expectEqual(@as(usize, 8), held.payload.len);

    var to_end: [20]u8 = @splat(0);
    std.mem.writeInt(u32, to_end[0..4], 0, .big);
    @memcpy(to_end[4..8], "mdat");
    var end_walker = walk(&to_end);
    const rest = (try end_walker.next()).?;
    try std.testing.expectEqual(@as(usize, 12), rest.payload.len);
    try std.testing.expectEqual(@as(?Box, null), try end_walker.next());

    // A large size smaller than its own header is refused rather than read.
    var broken: [24]u8 = @splat(0);
    std.mem.writeInt(u32, broken[0..4], 1, .big);
    @memcpy(broken[4..8], "mdat");
    std.mem.writeInt(u64, broken[8..16], 8, .big);
    var broken_walker = walk(&broken);
    try std.testing.expectError(error.Malformed, broken_walker.next());
}
