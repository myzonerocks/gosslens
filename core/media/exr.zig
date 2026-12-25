//! Reads and writes OpenEXR scanline images: half and float channels, stored
//! plain or deflated line by line or sixteen lines at a time, with the
//! prediction and interleave the format applies before deflating. What a
//! file holds that this does not carry is named rather than guessed at.

const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed, Unsupported };

/// The magic the format opens with, and the version this reads and writes.
const magic: u32 = 20000630;
const version: u32 = 2;

/// The most pixels one image may hold here, which bounds every allocation a
/// header can ask for before a byte of pixels is read.
pub const max_pixels: usize = 64 << 20;

pub const PixelType = enum(u32) { uint = 0, half = 1, float = 2 };

pub const Compression = enum(u8) {
    none = 0,
    rle = 1,
    zips = 2,
    zip = 3,
    piz = 4,
    pxr24 = 5,
    b44 = 6,
    b44a = 7,
    dwaa = 8,
    dwab = 9,

    fn linesPerChunk(self: Compression) u32 {
        return switch (self) {
            .none, .rle, .zips => 1,
            .zip, .dwaa => 16,
            .piz, .pxr24, .b44, .b44a => 32,
            .dwab => 256,
        };
    }
};

/// One channel as the file names it and as this reader carries it: every
/// sample widened to a real, in the data window's scanline order.
pub const Channel = struct {
    name: []const u8,
    pixel_type: PixelType,
    samples: []f32,
};

pub const Image = struct {
    width: u32,
    height: u32,
    /// Where the data window sits in the display window, so a crop keeps
    /// its place.
    x: i32 = 0,
    y: i32 = 0,
    channels: []Channel,
    compression: Compression = .none,
    /// What the file held that this reader does not carry.
    diagnostics: []const []const u8 = &.{},

    pub fn channel(self: Image, name: []const u8) ?Channel {
        for (self.channels) |held| if (std.mem.eql(u8, held.name, name)) return held;
        return null;
    }

    /// The picture as interleaved reals, R G B A, a channel the file lacks
    /// filled as the format's own convention has it: colour zero, alpha one.
    pub fn rgba(self: Image, arena: std.mem.Allocator) Error![]f32 {
        const count = @as(usize, self.width) * self.height;
        const out = try arena.alloc(f32, count * 4);
        const names = [_][]const u8{ "R", "G", "B", "A" };
        for (names, 0..) |name, slot| {
            const held = self.channel(name);
            for (0..count) |i| out[i * 4 + slot] = if (held) |c| c.samples[i] else if (slot == 3) 1 else 0;
        }
        return out;
    }
};

fn readU32(bytes: []const u8, at: usize) Error!u32 {
    if (at + 4 > bytes.len) return error.Malformed;
    return std.mem.readInt(u32, bytes[at..][0..4], .little);
}

fn readI32(bytes: []const u8, at: usize) Error!i32 {
    if (at + 4 > bytes.len) return error.Malformed;
    return std.mem.readInt(i32, bytes[at..][0..4], .little);
}

fn readU64(bytes: []const u8, at: usize) Error!u64 {
    if (at + 8 > bytes.len) return error.Malformed;
    return std.mem.readInt(u64, bytes[at..][0..8], .little);
}

/// A zero-terminated string at `at`, and where the next byte after it is.
fn readText(bytes: []const u8, at: usize) Error!struct { text: []const u8, next: usize } {
    const end = std.mem.indexOfScalarPos(u8, bytes, at, 0) orelse return error.Malformed;
    if (end - at > 255) return error.Malformed;
    return .{ .text = bytes[at..end], .next = end + 1 };
}

const ChannelSpec = struct {
    name: []const u8,
    pixel_type: PixelType,
    x_sampling: i32,
    y_sampling: i32,

    fn bytesPerSample(self: ChannelSpec) usize {
        return if (self.pixel_type == .half) 2 else 4;
    }
};

/// Undoes what the format does to a chunk before deflating it: a running
/// difference over the bytes, then the two halves interleaved back together.
fn reconstruct(buffer: []u8) void {
    var i: usize = 1;
    while (i < buffer.len) : (i += 1) {
        const value: i32 = @as(i32, buffer[i - 1]) + @as(i32, buffer[i]) - 128;
        buffer[i] = @intCast(@mod(value, 256));
    }
}

fn interleave(scratch: []u8, buffer: []u8) void {
    const half = (buffer.len + 1) / 2;
    var t1: usize = 0;
    var t2: usize = half;
    var i: usize = 0;
    while (i < buffer.len) {
        scratch[i] = buffer[t1];
        t1 += 1;
        i += 1;
        if (i >= buffer.len) break;
        scratch[i] = buffer[t2];
        t2 += 1;
        i += 1;
    }
    @memcpy(buffer, scratch[0..buffer.len]);
}

/// The forward of the two, as the writer applies them before deflating.
fn deinterleave(scratch: []u8, buffer: []u8) void {
    const half = (buffer.len + 1) / 2;
    var t1: usize = 0;
    var t2: usize = half;
    var i: usize = 0;
    while (i < buffer.len) {
        scratch[t1] = buffer[i];
        t1 += 1;
        i += 1;
        if (i >= buffer.len) break;
        scratch[t2] = buffer[i];
        t2 += 1;
        i += 1;
    }
    @memcpy(buffer, scratch[0..buffer.len]);
}

fn predict(buffer: []u8) void {
    var i: usize = buffer.len;
    while (i > 1) : (i -= 1) {
        const value: i32 = @as(i32, buffer[i - 1]) - @as(i32, buffer[i - 2]) + 128;
        buffer[i - 1] = @intCast(@mod(value, 256));
    }
}

fn inflate(gpa: std.mem.Allocator, compressed: []const u8, expected: usize) Error![]u8 {
    var reader: std.Io.Reader = .fixed(compressed);
    const window = gpa.alloc(u8, std.compress.flate.max_window_len) catch return error.OutOfMemory;
    defer gpa.free(window);
    var raw: std.ArrayList(u8) = .empty;
    defer raw.deinit(gpa);
    var writer: std.Io.Writer.Allocating = .fromArrayList(gpa, &raw);
    defer raw = writer.toArrayList();
    var decompress: std.compress.flate.Decompress = .init(&reader, .zlib, window);
    _ = decompress.reader.streamRemaining(&writer.writer) catch return error.Malformed;
    if (writer.written().len != expected) return error.Malformed;
    return gpa.dupe(u8, writer.written()) catch return error.OutOfMemory;
}

fn deflate(gpa: std.mem.Allocator, raw: []const u8) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    out.ensureTotalCapacity(gpa, raw.len + 64) catch return error.OutOfMemory;
    var writer: std.Io.Writer.Allocating = .fromArrayList(gpa, &out);
    defer out = writer.toArrayList();
    const window = gpa.alloc(u8, std.compress.flate.max_window_len) catch return error.OutOfMemory;
    defer gpa.free(window);
    var compress = std.compress.flate.Compress.init(&writer.writer, window, .zlib, .default) catch return error.OutOfMemory;
    compress.writer.writeAll(raw) catch return error.OutOfMemory;
    compress.finish() catch return error.OutOfMemory;
    return gpa.dupe(u8, writer.written()) catch return error.OutOfMemory;
}

/// Reads a scanline image. Every slice comes from the arena; the input is
/// not kept.
pub fn read(arena: std.mem.Allocator, bytes: []const u8) Error!Image {
    if ((try readU32(bytes, 0)) != magic) return error.Malformed;
    const version_field = try readU32(bytes, 4);
    if (version_field & 0xff != version) return error.Unsupported;
    if (version_field & 0x200 != 0) return error.Unsupported; // tiled
    if (version_field & 0x1000 != 0) return error.Unsupported; // multipart or deep
    if (version_field & 0x800 != 0) return error.Unsupported;

    var diagnostics: std.ArrayList([]const u8) = .empty;
    var specs: std.ArrayList(ChannelSpec) = .empty;
    var compression: Compression = .none;
    var data_window: [4]i32 = .{ 0, 0, -1, -1 };
    var saw_window = false;

    var at: usize = 8;
    while (true) {
        if (at >= bytes.len) return error.Malformed;
        if (bytes[at] == 0) {
            at += 1;
            break;
        }
        const name = try readText(bytes, at);
        const kind = try readText(bytes, name.next);
        const size: usize = @intCast(try readU32(bytes, kind.next));
        const body_at = kind.next + 4;
        if (body_at + size > bytes.len) return error.Malformed;
        const body = bytes[body_at .. body_at + size];
        if (std.mem.eql(u8, name.text, "channels") and std.mem.eql(u8, kind.text, "chlist")) {
            var cursor: usize = 0;
            while (cursor < body.len and body[cursor] != 0) {
                const channel_name = try readText(body, cursor);
                if (channel_name.next + 16 > body.len) return error.Malformed;
                const pixel_type_raw = try readU32(body, channel_name.next);
                const pixel_type: PixelType = switch (pixel_type_raw) {
                    0 => .uint,
                    1 => .half,
                    2 => .float,
                    else => return error.Malformed,
                };
                try specs.append(arena, .{
                    .name = try arena.dupe(u8, channel_name.text),
                    .pixel_type = pixel_type,
                    .x_sampling = try readI32(body, channel_name.next + 8),
                    .y_sampling = try readI32(body, channel_name.next + 12),
                });
                cursor = channel_name.next + 16;
            }
        } else if (std.mem.eql(u8, name.text, "compression")) {
            if (body.len < 1 or body[0] > 9) return error.Malformed;
            compression = @enumFromInt(body[0]);
        } else if (std.mem.eql(u8, name.text, "dataWindow")) {
            for (0..4) |i| data_window[i] = try readI32(body, i * 4);
            saw_window = true;
        } else if (std.mem.eql(u8, name.text, "lineOrder")) {
            // Each chunk names its own first line, so either order reads;
            // random order is a tiled image's and is refused with it.
            if (body.len < 1) return error.Malformed;
            if (body[0] == 2) return error.Unsupported;
        } else if (!std.mem.eql(u8, name.text, "displayWindow") and !std.mem.eql(u8, name.text, "pixelAspectRatio") and
            !std.mem.eql(u8, name.text, "screenWindowCenter") and !std.mem.eql(u8, name.text, "screenWindowWidth"))
        {
            try diagnostics.append(arena, try std.fmt.allocPrint(arena, "attribute {s} of type {s}", .{ name.text, kind.text }));
        }
        at = body_at + size;
    }
    if (!saw_window or specs.items.len == 0) return error.Malformed;
    for (specs.items) |spec| {
        if (spec.x_sampling != 1 or spec.y_sampling != 1) return error.Unsupported;
        if (spec.pixel_type == .uint) try diagnostics.append(arena, try std.fmt.allocPrint(arena, "channel {s} holds whole numbers, read as reals", .{spec.name}));
    }
    switch (compression) {
        .none, .zips, .zip => {},
        else => return error.Unsupported,
    }
    if (data_window[2] < data_window[0] or data_window[3] < data_window[1]) return error.Malformed;
    const width: u32 = @intCast(@as(i64, data_window[2]) - data_window[0] + 1);
    const height: u32 = @intCast(@as(i64, data_window[3]) - data_window[1] + 1);
    if (@as(usize, width) * height > max_pixels) return error.Unsupported;

    const lines_per_chunk = compression.linesPerChunk();
    const chunk_count: usize = (height + lines_per_chunk - 1) / lines_per_chunk;
    var channels = try arena.alloc(Channel, specs.items.len);
    for (specs.items, 0..) |spec, i| {
        channels[i] = .{ .name = spec.name, .pixel_type = spec.pixel_type, .samples = try arena.alloc(f32, @as(usize, width) * height) };
    }
    var line_bytes: usize = 0;
    for (specs.items) |spec| line_bytes += spec.bytesPerSample() * width;

    const table_at = at;
    var chunk_index: usize = 0;
    while (chunk_index < chunk_count) : (chunk_index += 1) {
        const offset = try readU64(bytes, table_at + chunk_index * 8);
        if (offset + 8 > bytes.len) return error.Malformed;
        const first_line = try readI32(bytes, @intCast(offset));
        const size: usize = @intCast(try readI32(bytes, @intCast(offset + 4)));
        const data_at: usize = @intCast(offset + 8);
        if (data_at + size > bytes.len) return error.Malformed;
        const row_start: i64 = @as(i64, first_line) - data_window[1];
        if (row_start < 0 or row_start >= height) return error.Malformed;
        const rows: usize = @min(lines_per_chunk, height - @as(u32, @intCast(row_start)));
        const expected = line_bytes * rows;
        const raw: []const u8 = if (compression == .none or size >= expected) blk: {
            if (size != expected) return error.Malformed;
            break :blk bytes[data_at .. data_at + size];
        } else blk: {
            const inflated = try inflate(arena, bytes[data_at .. data_at + size], expected);
            reconstruct(inflated);
            const scratch = try arena.alloc(u8, inflated.len);
            interleave(scratch, inflated);
            break :blk inflated;
        };
        var cursor: usize = 0;
        for (0..rows) |row_in_chunk| {
            const row: usize = @as(usize, @intCast(row_start)) + row_in_chunk;
            for (specs.items, 0..) |spec, c| {
                const samples = channels[c].samples[row * width .. (row + 1) * width];
                for (samples) |*sample| {
                    switch (spec.pixel_type) {
                        .half => {
                            const bits = std.mem.readInt(u16, raw[cursor..][0..2], .little);
                            sample.* = @floatCast(@as(f16, @bitCast(bits)));
                            cursor += 2;
                        },
                        .float => {
                            sample.* = @bitCast(std.mem.readInt(u32, raw[cursor..][0..4], .little));
                            cursor += 4;
                        },
                        .uint => {
                            sample.* = @floatFromInt(std.mem.readInt(u32, raw[cursor..][0..4], .little));
                            cursor += 4;
                        },
                    }
                }
            }
        }
    }
    return .{
        .width = width,
        .height = height,
        .x = data_window[0],
        .y = data_window[1],
        .channels = channels,
        .compression = compression,
        .diagnostics = try diagnostics.toOwnedSlice(arena),
    };
}

/// What to write: the channels, each in the data window's scanline order.
pub const Request = struct {
    width: u32,
    height: u32,
    channels: []const Channel,
    compression: Compression = .zips,
};

fn appendAttribute(out: *std.ArrayList(u8), gpa: std.mem.Allocator, name: []const u8, kind: []const u8, body: []const u8) Error!void {
    try out.appendSlice(gpa, name);
    try out.append(gpa, 0);
    try out.appendSlice(gpa, kind);
    try out.append(gpa, 0);
    var size: [4]u8 = undefined;
    std.mem.writeInt(u32, &size, @intCast(body.len), .little);
    try out.appendSlice(gpa, &size);
    try out.appendSlice(gpa, body);
}

/// Writes a scanline image the way the format lays it out, plain or deflated
/// a line at a time. Channels are written in the order the format sorts
/// them, which is the order a reader expects their bytes in.
pub fn write(gpa: std.mem.Allocator, request: Request) Error![]u8 {
    if (request.channels.len == 0 or request.width == 0 or request.height == 0) return error.Malformed;
    if (request.compression != .none and request.compression != .zips) return error.Unsupported;
    const count = @as(usize, request.width) * request.height;
    for (request.channels) |held| if (held.samples.len != count or held.pixel_type == .uint) return error.Malformed;

    // Channels sorted by name, as the format orders a channel list.
    const order = try gpa.alloc(usize, request.channels.len);
    defer gpa.free(order);
    for (order, 0..) |*slot, i| slot.* = i;
    std.mem.sort(usize, order, request.channels, struct {
        fn lessThan(channels: []const Channel, a: usize, b: usize) bool {
            return std.mem.lessThan(u8, channels[a].name, channels[b].name);
        }
    }.lessThan);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var word: [4]u8 = undefined;
    std.mem.writeInt(u32, &word, magic, .little);
    try out.appendSlice(gpa, &word);
    std.mem.writeInt(u32, &word, version, .little);
    try out.appendSlice(gpa, &word);

    var chlist: std.ArrayList(u8) = .empty;
    defer chlist.deinit(gpa);
    for (order) |i| {
        const held = request.channels[i];
        try chlist.appendSlice(gpa, held.name);
        try chlist.append(gpa, 0);
        std.mem.writeInt(u32, &word, @intFromEnum(held.pixel_type), .little);
        try chlist.appendSlice(gpa, &word);
        try chlist.appendSlice(gpa, &.{ 0, 0, 0, 0 });
        std.mem.writeInt(u32, &word, 1, .little);
        try chlist.appendSlice(gpa, &word);
        try chlist.appendSlice(gpa, &word);
    }
    try chlist.append(gpa, 0);
    try appendAttribute(&out, gpa, "channels", "chlist", chlist.items);
    try appendAttribute(&out, gpa, "compression", "compression", &.{@intFromEnum(request.compression)});
    var box: [16]u8 = undefined;
    std.mem.writeInt(i32, box[0..4], 0, .little);
    std.mem.writeInt(i32, box[4..8], 0, .little);
    std.mem.writeInt(i32, box[8..12], @as(i32, @intCast(request.width)) - 1, .little);
    std.mem.writeInt(i32, box[12..16], @as(i32, @intCast(request.height)) - 1, .little);
    try appendAttribute(&out, gpa, "dataWindow", "box2i", &box);
    try appendAttribute(&out, gpa, "displayWindow", "box2i", &box);
    try appendAttribute(&out, gpa, "lineOrder", "lineOrder", &.{0});
    var real: [4]u8 = undefined;
    std.mem.writeInt(u32, &real, @bitCast(@as(f32, 1)), .little);
    try appendAttribute(&out, gpa, "pixelAspectRatio", "float", &real);
    try appendAttribute(&out, gpa, "screenWindowCenter", "v2f", &.{ 0, 0, 0, 0, 0, 0, 0, 0 });
    try appendAttribute(&out, gpa, "screenWindowWidth", "float", &real);
    try out.append(gpa, 0);

    // The offset table is filled once the chunks are laid out after it.
    const table_at = out.items.len;
    try out.appendNTimes(gpa, 0, @as(usize, request.height) * 8);

    var line_bytes: usize = 0;
    for (request.channels) |held| line_bytes += (if (held.pixel_type == .half) @as(usize, 2) else 4) * request.width;
    const line = try gpa.alloc(u8, line_bytes);
    defer gpa.free(line);
    const scratch = try gpa.alloc(u8, line_bytes);
    defer gpa.free(scratch);

    for (0..request.height) |y| {
        var cursor: usize = 0;
        for (order) |i| {
            const held = request.channels[i];
            for (held.samples[y * request.width .. (y + 1) * request.width]) |sample| {
                if (held.pixel_type == .half) {
                    std.mem.writeInt(u16, line[cursor..][0..2], @bitCast(@as(f16, @floatCast(sample))), .little);
                    cursor += 2;
                } else {
                    std.mem.writeInt(u32, line[cursor..][0..4], @bitCast(sample), .little);
                    cursor += 4;
                }
            }
        }
        var offset: [8]u8 = undefined;
        std.mem.writeInt(u64, &offset, @intCast(out.items.len), .little);
        @memcpy(out.items[table_at + y * 8 .. table_at + y * 8 + 8], &offset);
        std.mem.writeInt(i32, &word, @intCast(y), .little);
        try out.appendSlice(gpa, &word);
        if (request.compression == .zips) {
            deinterleave(scratch, line);
            predict(line);
            const packed_line = try deflate(gpa, line);
            defer gpa.free(packed_line);
            // The format keeps the plain line where deflating would not shrink it.
            if (packed_line.len < line.len) {
                std.mem.writeInt(i32, &word, @intCast(packed_line.len), .little);
                try out.appendSlice(gpa, &word);
                try out.appendSlice(gpa, packed_line);
            } else {
                reconstruct(line);
                interleave(scratch, line);
                std.mem.writeInt(i32, &word, @intCast(line.len), .little);
                try out.appendSlice(gpa, &word);
                try out.appendSlice(gpa, line);
            }
        } else {
            std.mem.writeInt(i32, &word, @intCast(line.len), .little);
            try out.appendSlice(gpa, &word);
            try out.appendSlice(gpa, line);
        }
    }
    return out.toOwnedSlice(gpa);
}

const t = std.testing;

fn ramp(arena: std.mem.Allocator, count: usize, scale: f32) ![]f32 {
    const out = try arena.alloc(f32, count);
    for (out, 0..) |*v, i| v.* = @as(f32, @floatFromInt(i)) * scale;
    return out;
}

test "a float image written plain comes back as itself, channels sorted as the format sorts them" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const r = try ramp(a, 6, 0.5);
    const g = try ramp(a, 6, -1);
    const b = try ramp(a, 6, 100);
    const bytes = try write(t.allocator, .{ .width = 3, .height = 2, .compression = .none, .channels = &.{
        .{ .name = "R", .pixel_type = .float, .samples = r },
        .{ .name = "G", .pixel_type = .float, .samples = g },
        .{ .name = "B", .pixel_type = .float, .samples = b },
    } });
    defer t.allocator.free(bytes);
    const image = try read(a, bytes);
    try t.expectEqual(@as(u32, 3), image.width);
    try t.expectEqual(@as(u32, 2), image.height);
    try t.expectEqual(@as(usize, 3), image.channels.len);
    try t.expectEqualStrings("B", image.channels[0].name);
    try t.expectEqualSlices(f32, r, image.channel("R").?.samples);
    try t.expectEqualSlices(f32, b, image.channel("B").?.samples);
    const pixels = try image.rgba(a);
    try t.expectEqual(@as(f32, 1), pixels[3]);
    try t.expectEqual(@as(f32, 0.5), pixels[4]);
    try t.expectEqual(@as(usize, 0), image.diagnostics.len);
}

test "half channels deflated a line at a time survive the prediction and the interleave" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const width: u32 = 64;
    const height: u32 = 5;
    const count = @as(usize, width) * height;
    const y = try a.alloc(f32, count);
    for (y, 0..) |*v, i| v.* = @as(f32, @floatFromInt(i % width)) / 64.0;
    const alpha = try a.alloc(f32, count);
    @memset(alpha, 1);
    const bytes = try write(t.allocator, .{ .width = width, .height = height, .compression = .zips, .channels = &.{
        .{ .name = "Y", .pixel_type = .half, .samples = y },
        .{ .name = "A", .pixel_type = .half, .samples = alpha },
    } });
    defer t.allocator.free(bytes);
    // A gentle ramp deflates: the file is smaller than its plain pixels.
    try t.expect(bytes.len < count * 4);
    const image = try read(a, bytes);
    try t.expectEqual(Compression.zips, image.compression);
    const back = image.channel("Y").?.samples;
    for (y, back) |expected, got| try t.expectApproxEqAbs(expected, got, 1e-3);
    try t.expectEqual(@as(f32, 1), image.channel("A").?.samples[count - 1]);
}

test "what this reader does not carry is refused or named, never guessed" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try t.expectError(error.Malformed, read(a, "not an exr file at all"));
    const samples = try ramp(a, 4, 1);
    const bytes = try write(t.allocator, .{ .width = 2, .height = 2, .compression = .none, .channels = &.{.{ .name = "R", .pixel_type = .float, .samples = samples }} });
    defer t.allocator.free(bytes);
    // The same bytes with the compression byte turned to a scheme this
    // reader has no code for are refused rather than decoded wrongly.
    const copy = try a.dupe(u8, bytes);
    const at = std.mem.indexOf(u8, copy, "compression\x00compression\x00").? + "compression\x00compression\x00".len + 4;
    copy[at] = @intFromEnum(Compression.piz);
    try t.expectError(error.Unsupported, read(a, copy));
    // A tiled flag is refused the same way.
    const tiled = try a.dupe(u8, bytes);
    tiled[5] |= 0x02;
    try t.expectError(error.Unsupported, read(a, tiled));
}
