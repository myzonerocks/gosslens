//! The grading metadata a colourist hands between tools, read and written
//! rather than flattened into pixels. The correction follows the published
//! decision list: each channel scaled, shifted and raised in that order, then
//! saturation against the luminance weights the list states.

const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed };

/// One correction. The identity is slope one, offset nothing, power one and
/// saturation one, which leaves a picture exactly as it was.
pub const Correction = struct {
    slope: [3]f64 = .{ 1, 1, 1 },
    offset: [3]f64 = .{ 0, 0, 0 },
    power: [3]f64 = .{ 1, 1, 1 },
    saturation: f64 = 1,
    /// What the list called this correction, where it named one.
    id: []const u8 = "",

    /// The luminance weights the list states, which is what saturation turns
    /// a colour toward.
    const luma = [3]f64{ 0.2126, 0.7152, 0.0722 };

    /// One colour through the correction. Values below zero stay as they are
    /// through the power step, which is what the list says to do rather than
    /// taking a root of a negative number.
    pub fn apply(self: Correction, rgb: [3]f64) [3]f64 {
        var held: [3]f64 = undefined;
        for (0..3) |at| {
            const scaled = rgb[at] * self.slope[at] + self.offset[at];
            held[at] = if (scaled <= 0) scaled else std.math.pow(f64, scaled, self.power[at]);
        }
        if (self.saturation == 1) return held;
        const grey = held[0] * luma[0] + held[1] * luma[1] + held[2] * luma[2];
        for (0..3) |at| held[at] = grey + self.saturation * (held[at] - grey);
        return held;
    }

    /// Whether this correction would leave a picture untouched, which is what
    /// a reader reports rather than writing a pass that does nothing.
    pub fn identity(self: Correction) bool {
        for (0..3) |at| {
            if (self.slope[at] != 1 or self.offset[at] != 0 or self.power[at] != 1) return false;
        }
        return self.saturation == 1;
    }
};

/// Reads a colour decision list, which is the exchange form a colourist
/// hands over. Only the elements the correction is made of are read; anything
/// else the document carries is named rather than silently dropped.
pub fn readCdl(arena: std.mem.Allocator, document: []const u8, unsupported: *std.ArrayListUnmanaged([]const u8)) Error!Correction {
    var held: Correction = .{};
    var seen_any = false;
    if (findBetween(document, "<Slope>", "</Slope>")) |text| {
        held.slope = try threeNumbers(text);
        seen_any = true;
    }
    if (findBetween(document, "<Offset>", "</Offset>")) |text| {
        held.offset = try threeNumbers(text);
        seen_any = true;
    }
    if (findBetween(document, "<Power>", "</Power>")) |text| {
        held.power = try threeNumbers(text);
        seen_any = true;
    }
    if (findBetween(document, "<Saturation>", "</Saturation>")) |text| {
        held.saturation = std.fmt.parseFloat(f64, std.mem.trim(u8, text, " \t\r\n")) catch return error.Malformed;
        seen_any = true;
    }
    if (findAttribute(document, "ColorCorrection", "id")) |named| held.id = try arena.dupe(u8, named);
    // What the document carries that the engine does not: named, so a host
    // knows what it would lose rather than finding out later.
    for ([_][]const u8{ "<LookupTable", "<SOPNode><Description", "<CCCId", "<InputDescription" }) |maybe| {
        if (std.mem.indexOf(u8, document, maybe) != null) {
            try unsupported.append(arena, try arena.dupe(u8, maybe[1..]));
        }
    }
    if (!seen_any) return error.Malformed;
    return held;
}

/// Writes a correction back out in the same exchange form, so a grade made
/// here leaves for another tool rather than staying inside this one.
pub fn writeCdl(arena: std.mem.Allocator, held: Correction) Error![]u8 {
    var out: std.Io.Writer.Allocating = .init(arena);
    out.writer.print(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<ColorDecisionList xmlns="urn:ASC:CDL:v1.2">
        \\  <ColorDecision>
        \\    <ColorCorrection id="{s}">
        \\      <SOPNode>
        \\        <Slope>{d:.6} {d:.6} {d:.6}</Slope>
        \\        <Offset>{d:.6} {d:.6} {d:.6}</Offset>
        \\        <Power>{d:.6} {d:.6} {d:.6}</Power>
        \\      </SOPNode>
        \\      <SatNode>
        \\        <Saturation>{d:.6}</Saturation>
        \\      </SatNode>
        \\    </ColorCorrection>
        \\  </ColorDecision>
        \\</ColorDecisionList>
        \\
    , .{
        if (held.id.len > 0) held.id else "goss",
        held.slope[0],
        held.slope[1],
        held.slope[2],
        held.offset[0],
        held.offset[1],
        held.offset[2],
        held.power[0],
        held.power[1],
        held.power[2],
        held.saturation,
    }) catch return error.OutOfMemory;
    return arena.dupe(u8, out.writer.buffered()) catch error.OutOfMemory;
}

/// One entry of a look file: the shaper a value passes through before the
/// table, and the table itself.
pub const Lut = struct {
    /// How many samples each axis holds. A one-dimensional table holds one
    /// axis; a three-dimensional one holds the cube.
    size: u32,
    dimensions: u8,
    values: []const f32,

    /// One colour through a one-dimensional table, read between its samples.
    pub fn apply1d(self: Lut, rgb: [3]f64) [3]f64 {
        if (self.dimensions != 1 or self.size < 2) return rgb;
        var held: [3]f64 = undefined;
        for (0..3) |at| {
            const along = std.math.clamp(rgb[at], 0, 1) * @as(f64, @floatFromInt(self.size - 1));
            const low: usize = @intFromFloat(@floor(along));
            const high = @min(low + 1, self.size - 1);
            const part = along - @floor(along);
            const a = self.values[low * 3 + at];
            const b = self.values[high * 3 + at];
            held[at] = a + (b - a) * part;
        }
        return held;
    }
};

/// Reads a common look file: the process list's own shaper and table. What
/// the file holds that this reader does not run is named rather than ignored.
pub fn readClf(arena: std.mem.Allocator, document: []const u8, unsupported: *std.ArrayListUnmanaged([]const u8)) Error!Lut {
    const dimensions: u8 = if (std.mem.indexOf(u8, document, "<LUT3D") != null) 3 else 1;
    const open = if (dimensions == 3) "<LUT3D" else "<LUT1D";
    const at = std.mem.indexOf(u8, document, open) orelse return error.Malformed;
    const array_open = std.mem.indexOfPos(u8, document, at, "<Array") orelse return error.Malformed;
    const dim_text = findAttribute(document[array_open..], "Array", "dim") orelse return error.Malformed;
    var dims = std.mem.tokenizeAny(u8, dim_text, " ");
    const first = dims.next() orelse return error.Malformed;
    const size = std.fmt.parseInt(u32, first, 10) catch return error.Malformed;
    const body_open = std.mem.indexOfPos(u8, document, array_open, ">") orelse return error.Malformed;
    const body_close = std.mem.indexOfPos(u8, document, body_open, "</Array>") orelse return error.Malformed;
    var values: std.ArrayListUnmanaged(f32) = .empty;
    var walk = std.mem.tokenizeAny(u8, document[body_open + 1 .. body_close], " \t\r\n");
    while (walk.next()) |text| {
        const held = std.fmt.parseFloat(f32, text) catch continue;
        try values.append(arena, held);
    }
    if (values.items.len == 0) return error.Malformed;
    for ([_][]const u8{ "<Matrix", "<Range", "<Log", "<Exponent", "<ASC_CDL" }) |maybe| {
        if (std.mem.indexOf(u8, document, maybe) != null) {
            try unsupported.append(arena, try arena.dupe(u8, maybe[1..]));
        }
    }
    return .{ .size = size, .dimensions = dimensions, .values = try values.toOwnedSlice(arena) };
}

fn findBetween(document: []const u8, open: []const u8, close: []const u8) ?[]const u8 {
    const at = std.mem.indexOf(u8, document, open) orelse return null;
    const from = at + open.len;
    const to = std.mem.indexOfPos(u8, document, from, close) orelse return null;
    return document[from..to];
}

fn findAttribute(document: []const u8, element: []const u8, name: []const u8) ?[]const u8 {
    const at = std.mem.indexOf(u8, document, element) orelse return null;
    const from = std.mem.indexOfPos(u8, document, at, name) orelse return null;
    const quote = std.mem.indexOfPos(u8, document, from, "\"") orelse return null;
    const close = std.mem.indexOfPos(u8, document, quote + 1, "\"") orelse return null;
    return document[quote + 1 .. close];
}

fn threeNumbers(text: []const u8) Error![3]f64 {
    var held: [3]f64 = .{ 0, 0, 0 };
    var walk = std.mem.tokenizeAny(u8, text, " \t\r\n");
    for (0..3) |at| {
        const one = walk.next() orelse return error.Malformed;
        held[at] = std.fmt.parseFloat(f64, one) catch return error.Malformed;
    }
    return held;
}

const t = std.testing;

const sample_cdl =
    \\<?xml version="1.0" encoding="UTF-8"?>
    \\<ColorDecisionList xmlns="urn:ASC:CDL:v1.2">
    \\  <ColorDecision>
    \\    <ColorCorrection id="shot_0010">
    \\      <SOPNode>
    \\        <Slope>1.2 1.0 0.9</Slope>
    \\        <Offset>0.01 0.0 -0.02</Offset>
    \\        <Power>0.95 1.0 1.05</Power>
    \\      </SOPNode>
    \\      <SatNode>
    \\        <Saturation>1.1</Saturation>
    \\      </SatNode>
    \\    </ColorCorrection>
    \\  </ColorDecision>
    \\</ColorDecisionList>
;

test "a grade read from a decision list is the grade that was written" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    var unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const held = try readCdl(arena.allocator(), sample_cdl, &unsupported);
    try t.expectEqualStrings("shot_0010", held.id);
    try t.expectApproxEqAbs(@as(f64, 1.2), held.slope[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, -0.02), held.offset[2], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 1.05), held.power[2], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 1.1), held.saturation, 1e-9);
    try t.expect(!held.identity());

    // Out and back in: a grade leaving this engine arrives as itself.
    const written = try writeCdl(arena.allocator(), held);
    var again_unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const again = try readCdl(arena.allocator(), written, &again_unsupported);
    for (0..3) |at| {
        try t.expectApproxEqAbs(held.slope[at], again.slope[at], 1e-6);
        try t.expectApproxEqAbs(held.offset[at], again.offset[at], 1e-6);
        try t.expectApproxEqAbs(held.power[at], again.power[at], 1e-6);
    }
    try t.expectApproxEqAbs(held.saturation, again.saturation, 1e-6);
}

test "a correction moves a colour the way the list says, in order" {
    const held: Correction = .{ .slope = .{ 2, 1, 1 }, .offset = .{ 0.1, 0, 0 }, .power = .{ 1, 1, 1 } };
    const out = held.apply(.{ 0.25, 0.5, 0.75 });
    try t.expectApproxEqAbs(@as(f64, 0.6), out[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.5), out[1], 1e-9);

    // Saturation turns a colour toward its own luminance rather than toward grey.
    const flat: Correction = .{ .saturation = 0 };
    const grey = flat.apply(.{ 1, 0, 0 });
    try t.expectApproxEqAbs(grey[0], grey[1], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.2126), grey[0], 1e-6);

    // A negative value is left alone by the power step rather than made a
    // number nobody can use.
    const raised: Correction = .{ .power = .{ 0.5, 0.5, 0.5 } };
    const under = raised.apply(.{ -0.2, 0.25, 0 });
    try t.expectApproxEqAbs(@as(f64, -0.2), under[0], 1e-9);
    try t.expectApproxEqAbs(@as(f64, 0.5), under[1], 1e-9);

    try t.expect((Correction{}).identity());
}

test "a look file is read, and what it also carries is named" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document =
        \\<?xml version="1.0" ?>
        \\<ProcessList id="look" compCLFversion="3.0">
        \\  <Matrix inBitDepth="32f" outBitDepth="32f"><Array dim="3 3">1 0 0 0 1 0 0 0 1</Array></Matrix>
        \\  <LUT1D inBitDepth="32f" outBitDepth="32f">
        \\    <Array dim="3 3">
        \\      0.0 0.0 0.0
        \\      0.5 0.4 0.3
        \\      1.0 1.0 1.0
        \\    </Array>
        \\  </LUT1D>
        \\</ProcessList>
    ;
    var unsupported: std.ArrayListUnmanaged([]const u8) = .empty;
    const held = try readClf(arena.allocator(), document, &unsupported);
    try t.expectEqual(@as(u8, 1), held.dimensions);
    try t.expectEqual(@as(u32, 3), held.size);
    // The table is read between its samples rather than at them alone.
    const middle = held.apply1d(.{ 0.5, 0.5, 0.5 });
    try t.expectApproxEqAbs(@as(f64, 0.5), middle[0], 1e-6);
    try t.expectApproxEqAbs(@as(f64, 0.4), middle[1], 1e-6);
    const quarter = held.apply1d(.{ 0.25, 0.25, 0.25 });
    try t.expectApproxEqAbs(@as(f64, 0.25), quarter[0], 1e-6);
    // The matrix this reader does not run is named rather than ignored.
    try t.expect(unsupported.items.len >= 1);
}
