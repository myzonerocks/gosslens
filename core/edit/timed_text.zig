//! Timed text: the cues a reel carries, read and written as WebVTT. A caption
//! is a track of the project like any other, not a loss reported at the edge,
//! and a cue's times are exact rather than a float that rounded.

const std = @import("std");
const rational = @import("rational.zig");

pub const Error = error{ OutOfMemory, Malformed };

/// The most cues one track holds, so a malformed file cannot ask for an
/// unbounded parse. An hour of dense speech is well under this.
pub const max_cues: usize = 4096;

pub const max_text = 192;
pub const max_language = 16;

/// One cue: when it shows, when it goes, and what it says. Times are on the
/// reel's own clock.
pub const Cue = struct {
    start: rational.Time,
    end: rational.Time,
    text: []const u8,
    language: []const u8 = "",
    /// How sure the recogniser was, where one wrote it. Zero means nobody said.
    confidence: f32 = 0,

    pub fn duration(self: Cue) rational.Error!rational.Time {
        return self.end.sub(self.start);
    }
};

/// What a read answers: the cues, and what the file held that this does not
/// carry. A cue setting nobody implements is named rather than dropped in
/// silence.
pub const Read = struct {
    cues: []Cue,
    diagnostics: []const []const u8,
};

fn writeTimestamp(w: *std.Io.Writer, time: rational.Time) !void {
    const total_ms = @divTrunc(time.value * 1000, time.rate);
    const millis = @mod(total_ms, 1000);
    const total_s = @divTrunc(total_ms, 1000);
    var field: [12]u8 = undefined;
    const written = std.fmt.bufPrint(&field, "{d:02}:{d:02}:{d:02}.{d:03}", .{
        @as(u64, @intCast(@divTrunc(total_s, 3600))),
        @as(u64, @intCast(@mod(@divTrunc(total_s, 60), 60))),
        @as(u64, @intCast(@mod(total_s, 60))),
        @as(u64, @intCast(millis)),
    }) catch unreachable;
    try w.writeAll(written);
}

/// Writes the cues as WebVTT. The caller owns the bytes.
pub fn writeVtt(gpa: std.mem.Allocator, cues: []const Cue) Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    w.writeAll("WEBVTT\n") catch return error.OutOfMemory;
    for (cues, 0..) |cue, index| {
        w.print("\n{d}\n", .{index + 1}) catch return error.OutOfMemory;
        writeTimestamp(w, cue.start) catch return error.OutOfMemory;
        w.writeAll(" --> ") catch return error.OutOfMemory;
        writeTimestamp(w, cue.end) catch return error.OutOfMemory;
        w.writeAll("\n") catch return error.OutOfMemory;
        // A cue payload cannot hold a blank line: that is what ends the cue.
        var lines = std.mem.splitScalar(u8, cue.text, '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            w.print("{s}\n", .{line}) catch return error.OutOfMemory;
        }
    }
    return out.toOwnedSlice() catch error.OutOfMemory;
}

fn parseTimestamp(text: []const u8) ?rational.Time {
    // hh:mm:ss.mmm or mm:ss.mmm, which is what the format permits.
    var hours: i64 = 0;
    var rest = text;
    var fields = std.mem.count(u8, text, ":");
    if (fields > 2) return null;
    if (fields == 2) {
        const cut = std.mem.indexOfScalar(u8, text, ':') orelse return null;
        hours = std.fmt.parseInt(i64, text[0..cut], 10) catch return null;
        rest = text[cut + 1 ..];
        fields = 1;
    }
    const colon = std.mem.indexOfScalar(u8, rest, ':') orelse return null;
    const minutes = std.fmt.parseInt(i64, rest[0..colon], 10) catch return null;
    const seconds_field = rest[colon + 1 ..];
    const dot = std.mem.indexOfScalar(u8, seconds_field, '.') orelse return null;
    const seconds = std.fmt.parseInt(i64, seconds_field[0..dot], 10) catch return null;
    const ms_text = seconds_field[dot + 1 ..];
    if (ms_text.len != 3) return null;
    const millis = std.fmt.parseInt(i64, ms_text, 10) catch return null;
    if (minutes > 59 or seconds > 59) return null;
    return .{ .value = ((hours * 3600 + minutes * 60 + seconds) * 1000 + millis), .rate = 1000 };
}

/// Reads WebVTT into cues. Text is allocated from `arena`, so the caller frees
/// one thing. A file that is not WebVTT is refused; a cue setting this does
/// not carry is reported rather than dropped.
pub fn readVtt(arena: std.mem.Allocator, source: []const u8) Error!Read {
    var body = source;
    if (std.mem.startsWith(u8, body, "\xEF\xBB\xBF")) body = body[3..];
    if (!std.mem.startsWith(u8, body, "WEBVTT")) return error.Malformed;

    var cues: std.ArrayList(Cue) = .empty;
    var diagnostics: std.ArrayList([]const u8) = .empty;

    var lines = std.mem.splitScalar(u8, body, '\n');
    _ = lines.next();
    var pending_start: ?rational.Time = null;
    var pending_end: ?rational.Time = null;
    var text: std.ArrayList(u8) = .empty;

    while (lines.next()) |raw| {
        const line = std.mem.trimEnd(u8, raw, "\r");
        if (std.mem.indexOf(u8, line, "-->")) |arrow| {
            if (pending_start != null) {
                try cues.append(arena, .{
                    .start = pending_start.?,
                    .end = pending_end.?,
                    .text = try arena.dupe(u8, std.mem.trimEnd(u8, text.items, "\n")),
                });
                text.clearRetainingCapacity();
            }
            const left = std.mem.trim(u8, line[0..arrow], " \t");
            const right_all = std.mem.trim(u8, line[arrow + 3 ..], " \t");
            // Cue settings sit after the end timestamp: named, not applied.
            var right_parts = std.mem.splitScalar(u8, right_all, ' ');
            const right = right_parts.next() orelse return error.Malformed;
            while (right_parts.next()) |setting| {
                if (setting.len == 0) continue;
                try diagnostics.append(arena, try arena.dupe(u8, setting));
            }
            pending_start = parseTimestamp(left) orelse return error.Malformed;
            pending_end = parseTimestamp(right) orelse return error.Malformed;
            if (pending_end.?.value <= pending_start.?.value) return error.Malformed;
            if (cues.items.len >= max_cues) return error.Malformed;
            continue;
        }
        if (pending_start == null) continue;
        if (line.len == 0) {
            if (text.items.len > 0) {
                try cues.append(arena, .{
                    .start = pending_start.?,
                    .end = pending_end.?,
                    .text = try arena.dupe(u8, std.mem.trimEnd(u8, text.items, "\n")),
                });
                text.clearRetainingCapacity();
                pending_start = null;
                pending_end = null;
            }
            continue;
        }
        try text.appendSlice(arena, line);
        try text.append(arena, '\n');
    }
    if (pending_start != null and text.items.len > 0) {
        try cues.append(arena, .{
            .start = pending_start.?,
            .end = pending_end.?,
            .text = try arena.dupe(u8, std.mem.trimEnd(u8, text.items, "\n")),
        });
    }

    return .{
        .cues = try cues.toOwnedSlice(arena),
        .diagnostics = try diagnostics.toOwnedSlice(arena),
    };
}

/// The cue live at a time, or none. A caller drawing a frame asks this rather
/// than walking the track itself.
pub fn at(cues: []const Cue, when: rational.Time) rational.Error!?Cue {
    for (cues) |cue| {
        const after_start = try cue.start.order(when) != .gt;
        const before_end = try when.order(cue.end) == .lt;
        if (after_start and before_end) return cue;
    }
    return null;
}

const t = std.testing;

fn ms(value: i64) rational.Time {
    return .{ .value = value, .rate = 1000 };
}

test "cues written as WebVTT read back as the same cues" {
    const gpa = t.allocator;
    const cues = [_]Cue{
        .{ .start = ms(0), .end = ms(1_500), .text = "first line" },
        .{ .start = ms(3_725_250), .end = ms(3_726_000), .text = "an hour in" },
    };
    const bytes = try writeVtt(gpa, &cues);
    defer gpa.free(bytes);
    try t.expect(std.mem.startsWith(u8, bytes, "WEBVTT\n"));
    try t.expect(std.mem.indexOf(u8, bytes, "00:00:00.000 --> 00:00:01.500") != null);
    try t.expect(std.mem.indexOf(u8, bytes, "01:02:05.250 --> 01:02:06.000") != null);

    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const read = try readVtt(arena.allocator(), bytes);
    try t.expectEqual(@as(usize, 2), read.cues.len);
    try t.expectEqualStrings("first line", read.cues[0].text);
    try t.expectEqual(@as(i64, 1_500), (try read.cues[0].end.at(1000)).value);
    try t.expectEqualStrings("an hour in", read.cues[1].text);
}

test "a file that is not WebVTT, and a cue that ends before it starts, are refused" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectError(error.Malformed, readVtt(arena.allocator(), "SUBRIP\n\n1\n00:00:00,000 --> 00:00:01,000\nhi\n"));
    try t.expectError(error.Malformed, readVtt(arena.allocator(), "WEBVTT\n\n00:00:02.000 --> 00:00:01.000\nhi\n"));
    try t.expectError(error.Malformed, readVtt(arena.allocator(), "WEBVTT\n\n00:00:00.00 --> 00:00:01.000\nhi\n"));
}

test "a cue setting this does not carry is named rather than dropped" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read = try readVtt(arena.allocator(), "WEBVTT\n\n00:00:00.000 --> 00:00:01.000 line:90% align:start\nhi\n");
    try t.expectEqual(@as(usize, 1), read.cues.len);
    try t.expectEqual(@as(usize, 2), read.diagnostics.len);
    try t.expectEqualStrings("line:90%", read.diagnostics[0]);
}

test "a multi-line cue keeps its lines and a blank line ends it" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const read = try readVtt(arena.allocator(),
        \\WEBVTT
        \\
        \\00:00:00.000 --> 00:00:02.000
        \\one
        \\two
        \\
        \\00:00:02.000 --> 00:00:03.000
        \\three
        \\
    );
    try t.expectEqual(@as(usize, 2), read.cues.len);
    try t.expectEqualStrings("one\ntwo", read.cues[0].text);
    try t.expectEqualStrings("three", read.cues[1].text);
}

test "the cue live at a time is the one holding it" {
    const cues = [_]Cue{
        .{ .start = ms(0), .end = ms(1_000), .text = "a" },
        .{ .start = ms(1_000), .end = ms(2_000), .text = "b" },
    };
    try t.expectEqualStrings("a", (try at(&cues, ms(999))).?.text);
    // Half open: the boundary belongs to the cue that opens there.
    try t.expectEqualStrings("b", (try at(&cues, ms(1_000))).?.text);
    try t.expect((try at(&cues, ms(2_000))) == null);
}
