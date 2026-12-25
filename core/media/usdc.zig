//! The binary crate layer, as the project's own file format lays it out:
//! a table of contents, tokens and strings, fields and field sets, paths
//! and specs, every table packed the way the format packs it. Read into
//! the tables and written back from them, so a stage this engine holds
//! can leave in the form the rest of the pipeline reads.
const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed };

pub const magic = "PXR-USDC";
const version: [3]u8 = .{ 0, 8, 0 };
const bootstrap_len = 88;

/// What a value rep says it is, by the numbers the format assigns.
pub const Kind = enum(u8) {
    invalid = 0,
    bool = 1,
    uchar = 2,
    int = 3,
    uint = 4,
    int64 = 5,
    uint64 = 6,
    half = 7,
    float = 8,
    double = 9,
    string = 10,
    token = 11,
    asset_path = 12,
    matrix2d = 13,
    matrix3d = 14,
    matrix4d = 15,
    quatd = 16,
    quatf = 17,
    quath = 18,
    vec2d = 19,
    vec2f = 20,
    vec2h = 21,
    vec2i = 22,
    vec3d = 23,
    vec3f = 24,
    vec3h = 25,
    vec3i = 26,
    vec4d = 27,
    vec4f = 28,
    vec4h = 29,
    vec4i = 30,
    dictionary = 31,
    token_list_op = 32,
    string_list_op = 33,
    path_list_op = 34,
    reference_list_op = 35,
    int_list_op = 36,
    int64_list_op = 37,
    uint_list_op = 38,
    uint64_list_op = 39,
    path_vector = 40,
    token_vector = 41,
    specifier = 42,
    permission = 43,
    variability = 44,
    variant_selection_map = 45,
    time_samples = 46,
    payload = 47,
    double_vector = 48,
    layer_offset_vector = 49,
    string_vector = 50,
    value_block = 51,
    value = 52,
    unregistered_value = 53,
    unregistered_value_list_op = 54,
    payload_list_op = 55,
    time_code = 56,
    _,
};

/// One packed value: what it is, whether it is an array, held in the rep
/// itself, or packed, and the payload or the offset the rest sits at.
pub const Rep = struct {
    bits: u64,

    pub fn kind(self: Rep) Kind {
        return @fromBackingInt(@intCast(@as(u8, @truncate(self.bits >> 48))));
    }
    pub fn isArray(self: Rep) bool {
        return self.bits & (1 << 63) != 0;
    }
    pub fn isInlined(self: Rep) bool {
        return self.bits & (1 << 62) != 0;
    }
    pub fn isCompressed(self: Rep) bool {
        return self.bits & (1 << 61) != 0;
    }
    pub fn payload(self: Rep) u64 {
        return self.bits & ((1 << 48) - 1);
    }
    pub fn make(k: Kind, array: bool, inlined: bool, compressed: bool, load: u64) Rep {
        var bits: u64 = (@as(u64, @backingInt(k)) << 48) | (load & ((1 << 48) - 1));
        if (array) bits |= 1 << 63;
        if (inlined) bits |= 1 << 62;
        if (compressed) bits |= 1 << 61;
        return .{ .bits = bits };
    }
};

/// What a spec is, by the numbers the format assigns.
pub const SpecType = enum(u32) {
    unknown = 0,
    attribute = 1,
    connection = 2,
    expression = 3,
    mapper = 4,
    mapper_arg = 5,
    prim = 6,
    pseudo_root = 7,
    relationship = 8,
    relationship_target = 9,
    variant = 10,
    variant_set = 11,
    _,
};

pub const Field = struct { name: []const u8, rep: Rep };

pub const Spec = struct {
    path: []const u8,
    spec_type: SpecType,
    fields: []const Field,

    pub fn field(self: Spec, name: []const u8) ?Rep {
        for (self.fields) |one| if (std.mem.eql(u8, one.name, name)) return one.rep;
        return null;
    }
};

/// A read crate: its tables, and the bytes every offset points into.
pub const Crate = struct {
    bytes: []const u8,
    tokens: []const []const u8,
    strings: []const []const u8,
    paths: []const []const u8,
    specs: []const Spec,

    pub fn spec(self: Crate, path: []const u8) ?Spec {
        for (self.specs) |one| if (std.mem.eql(u8, one.path, path)) return one;
        return null;
    }

    fn token(self: Crate, index: u64) Error![]const u8 {
        if (index >= self.tokens.len) return error.Malformed;
        return self.tokens[@intCast(index)];
    }

    fn string(self: Crate, index: u64) Error![]const u8 {
        if (index >= self.strings.len) return error.Malformed;
        return self.strings[@intCast(index)];
    }

    fn pathAt(self: Crate, index: u64) Error![]const u8 {
        if (index >= self.paths.len) return error.Malformed;
        return self.paths[@intCast(index)];
    }

    fn at(self: Crate, offset: u64, len: usize) Error![]const u8 {
        if (offset > self.bytes.len or self.bytes.len - offset < len) return error.Malformed;
        return self.bytes[@intCast(offset)..][0..len];
    }

    /// A token or string value, inlined by index as the format keeps them.
    pub fn text(self: Crate, rep: Rep) Error![]const u8 {
        return switch (rep.kind()) {
            .token, .asset_path => self.token(rep.payload()),
            .string => self.string(rep.payload()),
            else => error.Malformed,
        };
    }

    pub fn boolean(self: Crate, rep: Rep) Error!bool {
        _ = self;
        if (rep.kind() != .bool or !rep.isInlined()) return error.Malformed;
        return rep.payload() & 0xFFFF_FFFF != 0;
    }

    pub fn integer(self: Crate, rep: Rep) Error!i64 {
        return switch (rep.kind()) {
            .int, .specifier, .permission, .variability => if (rep.isInlined()) @as(i32, @bitCast(@as(u32, @truncate(rep.payload())))) else std.mem.readInt(i32, (try self.at(rep.payload(), 4))[0..4], .little),
            .uint => @as(u32, @truncate(rep.payload())),
            .int64 => std.mem.readInt(i64, (try self.at(rep.payload(), 8))[0..8], .little),
            else => error.Malformed,
        };
    }

    pub fn real(self: Crate, rep: Rep) Error!f64 {
        return switch (rep.kind()) {
            .float => if (rep.isInlined()) @as(f32, @bitCast(@as(u32, @truncate(rep.payload())))) else @as(f32, @bitCast(std.mem.readInt(u32, (try self.at(rep.payload(), 4))[0..4], .little))),
            .double => if (rep.isInlined()) @as(f32, @bitCast(@as(u32, @truncate(rep.payload())))) else @as(f64, @bitCast(std.mem.readInt(u64, (try self.at(rep.payload(), 8))[0..8], .little))),
            .int => @floatFromInt(try self.integer(rep)),
            else => error.Malformed,
        };
    }

    /// A vector of three reals, in the three precisions the format has; an
    /// inlined one holds a signed byte per axis.
    pub fn vec3(self: Crate, rep: Rep) Error![3]f64 {
        if (rep.isInlined()) {
            const load = rep.payload();
            var out: [3]f64 = undefined;
            for (0..3) |i| out[i] = @floatFromInt(@as(i8, @bitCast(@as(u8, @truncate(load >> @intCast(8 * i))))));
            return out;
        }
        return switch (rep.kind()) {
            .vec3f => blk: {
                const raw = try self.at(rep.payload(), 12);
                var out: [3]f64 = undefined;
                for (0..3) |i| out[i] = @as(f32, @bitCast(std.mem.readInt(u32, raw[i * 4 ..][0..4], .little)));
                break :blk out;
            },
            .vec3d => blk: {
                const raw = try self.at(rep.payload(), 24);
                var out: [3]f64 = undefined;
                for (0..3) |i| out[i] = @bitCast(std.mem.readInt(u64, raw[i * 8 ..][0..8], .little));
                break :blk out;
            },
            .vec3h => blk: {
                const raw = try self.at(rep.payload(), 6);
                var out: [3]f64 = undefined;
                for (0..3) |i| out[i] = @as(f16, @bitCast(std.mem.readInt(u16, raw[i * 2 ..][0..2], .little)));
                break :blk out;
            },
            else => error.Malformed,
        };
    }

    /// A vector of two reals; an inlined one holds a signed byte per axis.
    pub fn vec2(self: Crate, rep: Rep) Error![2]f64 {
        if (rep.isInlined()) {
            const load = rep.payload();
            var out: [2]f64 = undefined;
            for (0..2) |i| out[i] = @floatFromInt(@as(i8, @bitCast(@as(u8, @truncate(load >> @intCast(8 * i))))));
            return out;
        }
        return switch (rep.kind()) {
            .vec2f => blk: {
                const raw = try self.at(rep.payload(), 8);
                break :blk .{ @as(f32, @bitCast(std.mem.readInt(u32, raw[0..4], .little))), @as(f32, @bitCast(std.mem.readInt(u32, raw[4..8], .little))) };
            },
            .vec2d => blk: {
                const raw = try self.at(rep.payload(), 16);
                break :blk .{ @bitCast(std.mem.readInt(u64, raw[0..8], .little)), @bitCast(std.mem.readInt(u64, raw[8..16], .little)) };
            },
            else => error.Malformed,
        };
    }

    /// A quaternion as it lies in memory: imaginary x, y, z then the real part.
    pub fn quat(self: Crate, rep: Rep) Error![4]f64 {
        var out: [4]f64 = undefined;
        switch (rep.kind()) {
            .quatf => {
                const raw = try self.at(rep.payload(), 16);
                for (0..4) |i| out[i] = @as(f32, @bitCast(std.mem.readInt(u32, raw[i * 4 ..][0..4], .little)));
            },
            .quatd => {
                const raw = try self.at(rep.payload(), 32);
                for (0..4) |i| out[i] = @bitCast(std.mem.readInt(u64, raw[i * 8 ..][0..8], .little));
            },
            .quath => {
                const raw = try self.at(rep.payload(), 8);
                for (0..4) |i| out[i] = @as(f16, @bitCast(std.mem.readInt(u16, raw[i * 2 ..][0..2], .little)));
            },
            else => return error.Malformed,
        }
        return out;
    }

    /// A four by four of doubles, row major as the format writes it; an
    /// inlined one is a diagonal of signed bytes.
    pub fn matrix4(self: Crate, rep: Rep) Error![16]f64 {
        if (rep.kind() != .matrix4d) return error.Malformed;
        var out: [16]f64 = @splat(0);
        if (rep.isInlined()) {
            const load = rep.payload();
            for (0..4) |i| out[i * 5] = @floatFromInt(@as(i8, @bitCast(@as(u8, @truncate(load >> @intCast(8 * i))))));
            return out;
        }
        const raw = try self.at(rep.payload(), 128);
        for (0..16) |i| out[i] = @bitCast(std.mem.readInt(u64, raw[i * 8 ..][0..8], .little));
        return out;
    }

    /// An array of reals, three per entry for a point list, one otherwise,
    /// raw or packed the ways the format packs reals.
    pub fn floats(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]f32 {
        if (!rep.isArray()) return error.Malformed;
        const width: usize = switch (rep.kind()) {
            .float => 1,
            .vec3f => 3,
            .double => 1,
            .vec3d => 3,
            else => return error.Malformed,
        };
        const doubles = rep.kind() == .double or rep.kind() == .vec3d;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        const count: usize = @intCast(try cursor.wide());
        if (count > (1 << 26)) return error.Malformed;
        const total = count * width;
        const out = try arena.alloc(f32, total);
        if (!rep.isCompressed()) {
            const size: usize = if (doubles) 8 else 4;
            const raw = try self.at(cursor.at, total * size);
            for (0..total) |i| out[i] = if (doubles) @floatCast(@as(f64, @bitCast(std.mem.readInt(u64, raw[i * 8 ..][0..8], .little)))) else @bitCast(std.mem.readInt(u32, raw[i * 4 ..][0..4], .little));
            return out;
        }
        // Packed reals: whole numbers kept as ints, or a lookup table of the
        // distinct values with packed indexes into it.
        const code = try cursor.byte();
        if (code == 'i') {
            const whole = try readCompressedInts(arena, &cursor, total);
            for (0..total) |i| out[i] = @floatFromInt(whole[i]);
            return out;
        }
        if (code != 't') return error.Malformed;
        const table_len: usize = @intCast(try cursor.word());
        const table = try arena.alloc(f32, table_len);
        for (0..table_len) |i| table[i] = if (doubles) @floatCast(@as(f64, @bitCast(try cursor.wide()))) else @bitCast(try cursor.word());
        const indexes = try readCompressedInts(arena, &cursor, total);
        for (0..total) |i| {
            const index = indexes[i];
            if (index < 0 or @as(usize, @intCast(index)) >= table_len) return error.Malformed;
            out[i] = table[@intCast(index)];
        }
        return out;
    }

    /// An array of four by fours of doubles, sixteen reals each, row major.
    pub fn matrices(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]f32 {
        if (!rep.isArray() or rep.kind() != .matrix4d) return error.Malformed;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        const count: usize = @intCast(try cursor.wide());
        if (count > (1 << 16)) return error.Malformed;
        const raw = try self.at(cursor.at, count * 128);
        const out = try arena.alloc(f32, count * 16);
        for (0..count * 16) |i| out[i] = @floatCast(@as(f64, @bitCast(std.mem.readInt(u64, raw[i * 8 ..][0..8], .little))));
        return out;
    }

    /// An array of whole numbers, raw or packed.
    pub fn ints(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]i32 {
        if (!rep.isArray() or rep.kind() != .int) return error.Malformed;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        const count: usize = @intCast(try cursor.wide());
        if (count > (1 << 26)) return error.Malformed;
        if (rep.isCompressed()) return readCompressedInts(arena, &cursor, count);
        const raw = try self.at(cursor.at, count * 4);
        const out = try arena.alloc(i32, count);
        for (0..count) |i| out[i] = std.mem.readInt(i32, raw[i * 4 ..][0..4], .little);
        return out;
    }

    /// The tokens of a token vector or array.
    pub fn tokenList(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]const []const u8 {
        if (rep.kind() != .token_vector and !(rep.kind() == .token and rep.isArray())) return error.Malformed;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        const count: usize = @intCast(try cursor.wide());
        if (count > (1 << 20)) return error.Malformed;
        const out = try arena.alloc([]const u8, count);
        for (0..count) |i| out[i] = try self.token(try cursor.word());
        return out;
    }

    /// The strings of a string vector.
    pub fn stringList(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]const []const u8 {
        if (rep.kind() != .string_vector) return error.Malformed;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        const count: usize = @intCast(try cursor.wide());
        if (count > (1 << 20)) return error.Malformed;
        const out = try arena.alloc([]const u8, count);
        for (0..count) |i| out[i] = try self.string(try cursor.word());
        return out;
    }

    /// The paths a path vector or path list op names: for a list op, the
    /// explicit items, else the prepended, appended then added ones in turn.
    pub fn pathList(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]const []const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        if (rep.kind() == .path_vector) {
            const count: usize = @intCast(try cursor.wide());
            if (count > (1 << 20)) return error.Malformed;
            for (0..count) |_| try out.append(arena, try self.pathAt(try cursor.word()));
            return out.toOwnedSlice(arena);
        }
        if (rep.kind() != .path_list_op) return error.Malformed;
        // A list op opens with one byte of flags, one bit per item list.
        const flags: u64 = try cursor.byte();
        var slot: u8 = 0;
        while (slot < 7) : (slot += 1) {
            if (slot == 0) continue;
            if (flags & (@as(u64, 1) << @intCast(slot)) == 0) continue;
            const count: usize = @intCast(try cursor.wide());
            if (count > (1 << 20)) return error.Malformed;
            // Explicit, added, prepended and appended items are the ones that
            // name a target; deleted and ordered ones only arrange.
            const keep = slot == 1 or slot == 2 or slot == 5 or slot == 6;
            for (0..count) |_| {
                const p = try self.pathAt(try cursor.word());
                if (keep) try out.append(arena, p);
            }
        }
        return out.toOwnedSlice(arena);
    }

    /// An arc to another layer: the asset and the prim it names, from a
    /// reference list op, a payload or a payload list op.
    pub const Arc = struct { asset: []const u8, prim: []const u8 };

    pub fn arcs(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]const Arc {
        var out: std.ArrayList(Arc) = .empty;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        switch (rep.kind()) {
            .payload => {
                try out.append(arena, try self.readArc(&cursor, false));
            },
            .reference_list_op, .payload_list_op => {
                const with_offset = rep.kind() == .reference_list_op;
                const flags: u64 = try cursor.byte();
                var slot: u8 = 1;
                while (slot < 7) : (slot += 1) {
                    if (flags & (@as(u64, 1) << @intCast(slot)) == 0) continue;
                    const count: usize = @intCast(try cursor.wide());
                    if (count > (1 << 16)) return error.Malformed;
                    const keep = slot == 1 or slot == 2 or slot == 5 or slot == 6;
                    for (0..count) |_| {
                        const arc = try self.readArc(&cursor, with_offset);
                        if (keep) try out.append(arena, arc);
                    }
                }
            },
            else => return error.Malformed,
        }
        return out.toOwnedSlice(arena);
    }

    fn readArc(self: Crate, cursor: *Cursor, with_custom_data: bool) Error!Arc {
        const asset = try self.string(try cursor.word());
        const prim = try self.pathAt(try cursor.word());
        // The layer offset, two doubles, and for a reference its custom
        // data, a dictionary this reader steps over by its count.
        _ = try cursor.wide();
        _ = try cursor.wide();
        if (with_custom_data) {
            const entries = try cursor.wide();
            if (entries != 0) return error.Malformed;
        }
        return .{ .asset = asset, .prim = prim };
    }

    /// The variant each set selects, as pairs of set and variant.
    pub fn selections(self: Crate, arena: std.mem.Allocator, rep: Rep) Error![]const [2][]const u8 {
        if (rep.kind() != .variant_selection_map) return error.Malformed;
        var cursor = Cursor{ .bytes = self.bytes, .at = rep.payload() };
        const count: usize = @intCast(try cursor.wide());
        if (count > (1 << 12)) return error.Malformed;
        const out = try arena.alloc([2][]const u8, count);
        for (0..count) |i| {
            out[i][0] = try self.string(try cursor.word());
            out[i][1] = try self.string(try cursor.word());
        }
        return out;
    }
};

const Cursor = struct {
    bytes: []const u8,
    at: u64,

    fn take(self: *Cursor, len: usize) Error![]const u8 {
        if (self.at > self.bytes.len or self.bytes.len - self.at < len) return error.Malformed;
        const out = self.bytes[@intCast(self.at)..][0..len];
        self.at += len;
        return out;
    }
    fn byte(self: *Cursor) Error!u8 {
        return (try self.take(1))[0];
    }
    fn word(self: *Cursor) Error!u32 {
        return std.mem.readInt(u32, (try self.take(4))[0..4], .little);
    }
    fn wide(self: *Cursor) Error!u64 {
        return std.mem.readInt(u64, (try self.take(8))[0..8], .little);
    }
};

/// Reads a crate's tables. Every offset a rep carries is checked against the
/// bytes when it is followed, never trusted on its own.
pub fn read(arena: std.mem.Allocator, bytes: []const u8) Error!Crate {
    if (bytes.len < bootstrap_len or !std.mem.eql(u8, bytes[0..8], magic)) return error.Malformed;
    if (bytes[8] != 0 or bytes[9] < 4) return error.Malformed;
    const toc_offset = std.mem.readInt(u64, bytes[16..24], .little);
    var cursor = Cursor{ .bytes = bytes, .at = toc_offset };
    const sections = try cursor.wide();
    if (sections > 64) return error.Malformed;
    var tokens_at: ?[2]u64 = null;
    var strings_at: ?[2]u64 = null;
    var fields_at: ?[2]u64 = null;
    var fieldsets_at: ?[2]u64 = null;
    var paths_at: ?[2]u64 = null;
    var specs_at: ?[2]u64 = null;
    for (0..@intCast(sections)) |_| {
        const name = try cursor.take(16);
        const start = try cursor.wide();
        const size = try cursor.wide();
        const trimmed = std.mem.sliceTo(name, 0);
        const span: [2]u64 = .{ start, size };
        if (std.mem.eql(u8, trimmed, "TOKENS")) tokens_at = span;
        if (std.mem.eql(u8, trimmed, "STRINGS")) strings_at = span;
        if (std.mem.eql(u8, trimmed, "FIELDS")) fields_at = span;
        if (std.mem.eql(u8, trimmed, "FIELDSETS")) fieldsets_at = span;
        if (std.mem.eql(u8, trimmed, "PATHS")) paths_at = span;
        if (std.mem.eql(u8, trimmed, "SPECS")) specs_at = span;
    }
    var crate: Crate = .{ .bytes = bytes, .tokens = &.{}, .strings = &.{}, .paths = &.{}, .specs = &.{} };

    // Tokens: a count, the unpacked size, and the packed run of
    // zero-ended strings.
    cursor.at = (tokens_at orelse return error.Malformed)[0];
    const token_count: usize = @intCast(try cursor.wide());
    const unpacked_len: usize = @intCast(try cursor.wide());
    const packed_len: usize = @intCast(try cursor.wide());
    if (token_count > (1 << 22) or unpacked_len > (1 << 28)) return error.Malformed;
    const unpacked = try decompress(arena, try cursor.take(packed_len), unpacked_len);
    const tokens = try arena.alloc([]const u8, token_count);
    var from: usize = 0;
    for (0..token_count) |i| {
        const end = std.mem.indexOfScalarPos(u8, unpacked, from, 0) orelse return error.Malformed;
        tokens[i] = unpacked[from..end];
        from = end + 1;
    }
    crate.tokens = tokens;

    // Strings are tokens by index.
    cursor.at = (strings_at orelse return error.Malformed)[0];
    const string_count: usize = @intCast(try cursor.wide());
    if (string_count > (1 << 22)) return error.Malformed;
    const strings = try arena.alloc([]const u8, string_count);
    for (0..string_count) |i| strings[i] = try crate.token(try cursor.word());
    crate.strings = strings;

    // Fields: packed token indexes, then the packed reps.
    cursor.at = (fields_at orelse return error.Malformed)[0];
    const field_count: usize = @intCast(try cursor.wide());
    if (field_count > (1 << 24)) return error.Malformed;
    const field_names = try readCompressedInts(arena, &cursor, field_count);
    const reps_packed_len: usize = @intCast(try cursor.wide());
    const reps_bytes = try decompress(arena, try cursor.take(reps_packed_len), field_count * 8);
    const fields = try arena.alloc(Field, field_count);
    for (0..field_count) |i| {
        if (field_names[i] < 0) return error.Malformed;
        fields[i] = .{ .name = try crate.token(@intCast(field_names[i])), .rep = .{ .bits = std.mem.readInt(u64, reps_bytes[i * 8 ..][0..8], .little) } };
    }

    // Field sets: packed field indexes, each set ended by the all-ones index.
    cursor.at = (fieldsets_at orelse return error.Malformed)[0];
    const set_count: usize = @intCast(try cursor.wide());
    if (set_count > (1 << 24)) return error.Malformed;
    const set_indexes = try readCompressedInts(arena, &cursor, set_count);

    // Paths: packed path indexes, element tokens and jumps, walked as a tree.
    cursor.at = (paths_at orelse return error.Malformed)[0];
    const path_count: usize = @intCast(try cursor.wide());
    const encoded: usize = @intCast(try cursor.wide());
    if (path_count > (1 << 22) or encoded > path_count) return error.Malformed;
    const path_indexes = try readCompressedInts(arena, &cursor, encoded);
    const element_tokens = try readCompressedInts(arena, &cursor, encoded);
    const jumps = try readCompressedInts(arena, &cursor, encoded);
    const paths = try arena.alloc([]const u8, path_count);
    @memset(paths, "");
    if (encoded > 0) try buildPaths(arena, crate, paths, path_indexes, element_tokens, jumps, 0, "");
    crate.paths = paths;

    // Specs: a path, a field set and a type each.
    cursor.at = (specs_at orelse return error.Malformed)[0];
    const spec_count: usize = @intCast(try cursor.wide());
    if (spec_count > (1 << 22)) return error.Malformed;
    const spec_paths = try readCompressedInts(arena, &cursor, spec_count);
    const spec_sets = try readCompressedInts(arena, &cursor, spec_count);
    const spec_types = try readCompressedInts(arena, &cursor, spec_count);
    const specs = try arena.alloc(Spec, spec_count);
    for (0..spec_count) |i| {
        if (spec_paths[i] < 0 or spec_sets[i] < 0 or spec_types[i] < 0) return error.Malformed;
        var held: std.ArrayList(Field) = .empty;
        var at: usize = @intCast(spec_sets[i]);
        while (at < set_indexes.len and set_indexes[at] != -1) : (at += 1) {
            const index = set_indexes[at];
            if (index < 0 or @as(usize, @intCast(index)) >= fields.len) return error.Malformed;
            try held.append(arena, fields[@intCast(index)]);
        }
        specs[i] = .{ .path = try crate.pathAt(@intCast(spec_paths[i])), .spec_type = @fromBackingInt(@intCast(@as(u32, @intCast(spec_types[i])))), .fields = try held.toOwnedSlice(arena) };
    }
    crate.specs = specs;
    return crate;
}

fn buildPaths(arena: std.mem.Allocator, crate: Crate, paths: [][]const u8, indexes: []const i32, elements: []const i32, jumps: []const i32, start: usize, parent_in: []const u8) Error!void {
    var parent = parent_in;
    var cursor = start;
    var has_child = false;
    var has_sibling = false;
    while (true) {
        if (cursor >= indexes.len) return error.Malformed;
        const this = cursor;
        cursor += 1;
        const slot = indexes[this];
        if (slot < 0 or @as(usize, @intCast(slot)) >= paths.len) return error.Malformed;
        if (parent.len == 0) {
            parent = "/";
            paths[@intCast(slot)] = parent;
        } else {
            const element = elements[this];
            const is_property = element < 0;
            const name = try crate.token(@abs(element));
            // A variant selection and what sits under it join without a slash,
            // as the path syntax has it: /prim{set=variant}child.
            const under_variant = name.len > 0 and name[0] == '{' or parent[parent.len - 1] == '}';
            const joiner: []const u8 = if (is_property) "." else if (std.mem.eql(u8, parent, "/") or under_variant) "" else "/";
            paths[@intCast(slot)] = try std.fmt.allocPrint(arena, "{s}{s}{s}", .{ parent, joiner, name });
        }
        has_child = jumps[this] > 0 or jumps[this] == -1;
        has_sibling = jumps[this] >= 0;
        if (has_child) {
            if (has_sibling) {
                const sibling = this + @as(usize, @intCast(jumps[this]));
                try buildPaths(arena, crate, paths, indexes, elements, jumps, sibling, parent);
            }
            parent = paths[@intCast(slot)];
        }
        if (!(has_child or has_sibling)) break;
    }
}

/// The format's packed run: a chunk count then LZ4 blocks, one when the
/// count is zero.
fn decompress(arena: std.mem.Allocator, packed_bytes: []const u8, unpacked_len: usize) Error![]u8 {
    if (packed_bytes.len == 0) return error.Malformed;
    const out = try arena.alloc(u8, unpacked_len);
    const chunks = packed_bytes[0];
    if (chunks == 0) {
        const written = try lz4Block(packed_bytes[1..], out);
        if (written != unpacked_len) return error.Malformed;
        return out;
    }
    var at: usize = 1;
    var filled: usize = 0;
    for (0..chunks) |_| {
        if (packed_bytes.len - at < 4) return error.Malformed;
        const size: usize = @intCast(std.mem.readInt(i32, packed_bytes[at..][0..4], .little));
        at += 4;
        if (packed_bytes.len - at < size) return error.Malformed;
        filled += try lz4Block(packed_bytes[at .. at + size], out[filled..]);
        at += size;
    }
    if (filled != unpacked_len) return error.Malformed;
    return out;
}

/// One LZ4 block: runs of literals and back-references, as the block format
/// states them.
fn lz4Block(src: []const u8, dst: []u8) Error!usize {
    var in: usize = 0;
    var out: usize = 0;
    while (in < src.len) {
        const token = src[in];
        in += 1;
        var literal: usize = token >> 4;
        if (literal == 15) {
            while (true) {
                if (in >= src.len) return error.Malformed;
                const more = src[in];
                in += 1;
                literal += more;
                if (more != 255) break;
            }
        }
        if (src.len - in < literal or dst.len - out < literal) return error.Malformed;
        @memcpy(dst[out .. out + literal], src[in .. in + literal]);
        in += literal;
        out += literal;
        if (in >= src.len) break;
        if (src.len - in < 2) return error.Malformed;
        const offset: usize = std.mem.readInt(u16, src[in..][0..2], .little);
        in += 2;
        if (offset == 0 or offset > out) return error.Malformed;
        var length: usize = (token & 15) + 4;
        if (token & 15 == 15) {
            while (true) {
                if (in >= src.len) return error.Malformed;
                const more = src[in];
                in += 1;
                length += more;
                if (more != 255) break;
            }
        }
        if (dst.len - out < length) return error.Malformed;
        for (0..length) |i| dst[out + i] = dst[out - offset + i];
        out += length;
    }
    return out;
}

/// Packed whole numbers: a packed size, the run, and inside it a common
/// value, two bits per number saying how its step from the last is coded,
/// then the steps.
fn readCompressedInts(arena: std.mem.Allocator, cursor: *Cursor, count: usize) Error![]i32 {
    const out = try arena.alloc(i32, count);
    if (count == 0) return out;
    const packed_len: usize = @intCast(try cursor.wide());
    const packed_bytes = try cursor.take(packed_len);
    const code_bytes = (count * 2 + 7) / 8;
    const worst = 4 + code_bytes + count * 4;
    const scratch = try arena.alloc(u8, worst);
    const unpacked_len = try decompressInto(packed_bytes, scratch);
    if (unpacked_len < 4 + code_bytes) return error.Malformed;
    const unpacked = scratch[0..unpacked_len];
    const common = std.mem.readInt(i32, unpacked[0..4], .little);
    var values: usize = 4 + code_bytes;
    var previous: i32 = 0;
    for (0..count) |i| {
        const code = (unpacked[4 + i / 4] >> @intCast(2 * (i % 4))) & 3;
        const step: i32 = switch (code) {
            0 => common,
            1 => blk: {
                if (values + 1 > unpacked.len) return error.Malformed;
                const v: i8 = @bitCast(unpacked[values]);
                values += 1;
                break :blk v;
            },
            2 => blk: {
                if (values + 2 > unpacked.len) return error.Malformed;
                const v = std.mem.readInt(i16, unpacked[values..][0..2], .little);
                values += 2;
                break :blk v;
            },
            else => blk: {
                if (values + 4 > unpacked.len) return error.Malformed;
                const v = std.mem.readInt(i32, unpacked[values..][0..4], .little);
                values += 4;
                break :blk v;
            },
        };
        previous +%= step;
        out[i] = previous;
    }
    return out;
}

/// As [decompress], into a buffer whose size is a bound rather than the
/// exact length, which is how the packed-number runs come.
fn decompressInto(packed_bytes: []const u8, dst: []u8) Error!usize {
    if (packed_bytes.len == 0) return error.Malformed;
    const chunks = packed_bytes[0];
    if (chunks == 0) return lz4Block(packed_bytes[1..], dst);
    var at: usize = 1;
    var filled: usize = 0;
    for (0..chunks) |_| {
        if (packed_bytes.len - at < 4) return error.Malformed;
        const size: usize = @intCast(std.mem.readInt(i32, packed_bytes[at..][0..4], .little));
        at += 4;
        if (packed_bytes.len - at < size) return error.Malformed;
        filled += try lz4Block(packed_bytes[at .. at + size], dst[filled..]);
        at += size;
    }
    return filled;
}

// --- Writing ---------------------------------------------------------------

/// A crate under construction: the tables as they grow, and the bytes the
/// reps point into. Values that fit a rep are inlined; the rest are written
/// where they fall and pointed at.
pub const Writer = struct {
    arena: std.mem.Allocator,
    bytes: std.ArrayList(u8) = .empty,
    tokens: std.ArrayList([]const u8) = .empty,
    strings: std.ArrayList(u32) = .empty,
    paths: std.ArrayList([]const u8) = .empty,
    fields: std.ArrayList(Field) = .empty,
    sets: std.ArrayList(i32) = .empty,
    specs: std.ArrayList(struct { path: u32, set: u32, spec_type: SpecType }) = .empty,

    pub fn init(arena: std.mem.Allocator) Error!Writer {
        var self: Writer = .{ .arena = arena };
        // The bootstrap is laid down first so every offset counts from the
        // start of the file.
        try self.bytes.appendNTimes(arena, 0, bootstrap_len);
        // Token zero is never a property name: a property is a negated
        // token index, and zero has no sign to carry.
        _ = try self.tokenIndex("");
        _ = try self.pathIndex("/");
        return self;
    }

    pub fn tokenIndex(self: *Writer, text: []const u8) Error!u32 {
        for (self.tokens.items, 0..) |one, i| if (std.mem.eql(u8, one, text)) return @intCast(i);
        try self.tokens.append(self.arena, text);
        return @intCast(self.tokens.items.len - 1);
    }

    pub fn stringIndex(self: *Writer, text: []const u8) Error!u32 {
        const t = try self.tokenIndex(text);
        for (self.strings.items, 0..) |one, i| if (one == t) return @intCast(i);
        try self.strings.append(self.arena, t);
        return @intCast(self.strings.items.len - 1);
    }

    pub fn pathIndex(self: *Writer, path: []const u8) Error!u32 {
        for (self.paths.items, 0..) |one, i| if (std.mem.eql(u8, one, path)) return @intCast(i);
        try self.paths.append(self.arena, path);
        return @intCast(self.paths.items.len - 1);
    }

    fn offset(self: *Writer) u64 {
        return self.bytes.items.len;
    }

    fn putU32(self: *Writer, v: u32) Error!void {
        try appendInt(&self.bytes, self.arena, u32, v);
    }
    fn putU64(self: *Writer, v: u64) Error!void {
        try appendInt(&self.bytes, self.arena, u64, v);
    }
    fn putF64(self: *Writer, v: f64) Error!void {
        try self.putU64(@bitCast(v));
    }

    pub fn tokenRep(self: *Writer, text: []const u8) Error!Rep {
        return Rep.make(.token, false, true, false, try self.tokenIndex(text));
    }
    pub fn stringRep(self: *Writer, text: []const u8) Error!Rep {
        return Rep.make(.string, false, true, false, try self.stringIndex(text));
    }
    pub fn boolRep(_: *Writer, v: bool) Rep {
        return Rep.make(.bool, false, true, false, @intFromBool(v));
    }
    pub fn intRep(_: *Writer, v: i32) Rep {
        return Rep.make(.int, false, true, false, @as(u32, @bitCast(v)));
    }
    pub fn specifierRep(_: *Writer, v: u32) Rep {
        return Rep.make(.specifier, false, true, false, v);
    }
    pub fn variabilityRep(_: *Writer, uniform: bool) Rep {
        return Rep.make(.variability, false, true, false, @intFromBool(uniform));
    }
    pub fn floatRep(_: *Writer, v: f32) Error!Rep {
        return Rep.make(.float, false, true, false, @as(u32, @bitCast(v)));
    }
    pub fn vec2fRep(self: *Writer, v: [2]f32) Error!Rep {
        const at = self.offset();
        for (v) |one| try self.putU32(@bitCast(one));
        return Rep.make(.vec2f, false, false, false, at);
    }
    pub fn doubleRep(self: *Writer, v: f64) Error!Rep {
        const at = self.offset();
        try self.putF64(v);
        return Rep.make(.double, false, false, false, at);
    }
    pub fn vec3fRep(self: *Writer, v: [3]f64) Error!Rep {
        const at = self.offset();
        for (v) |one| try self.putU32(@bitCast(@as(f32, @floatCast(one))));
        return Rep.make(.vec3f, false, false, false, at);
    }
    pub fn matrix4Rep(self: *Writer, m: [16]f64) Error!Rep {
        const at = self.offset();
        for (m) |one| try self.putF64(one);
        return Rep.make(.matrix4d, false, false, false, at);
    }
    pub fn vec3fArrayRep(self: *Writer, values: []const f32) Error!Rep {
        const at = self.offset();
        try self.putU64(values.len / 3);
        for (values) |one| try self.putU32(@bitCast(one));
        return Rep.make(.vec3f, true, false, false, at);
    }
    pub fn floatArrayRep(self: *Writer, values: []const f32) Error!Rep {
        const at = self.offset();
        try self.putU64(values.len);
        for (values) |one| try self.putU32(@bitCast(one));
        return Rep.make(.float, true, false, false, at);
    }
    pub fn matrix4ArrayRep(self: *Writer, values: []const f32) Error!Rep {
        const at = self.offset();
        try self.putU64(values.len / 16);
        for (values) |one| try self.putF64(one);
        return Rep.make(.matrix4d, true, false, false, at);
    }
    pub fn intArrayRep(self: *Writer, values: []const u32) Error!Rep {
        const at = self.offset();
        try self.putU64(values.len);
        for (values) |one| try self.putU32(one);
        return Rep.make(.int, true, false, false, at);
    }
    pub fn tokenVectorRep(self: *Writer, names: []const []const u8) Error!Rep {
        var indexes = try self.arena.alloc(u32, names.len);
        for (names, 0..) |one, i| indexes[i] = try self.tokenIndex(one);
        const at = self.offset();
        try self.putU64(names.len);
        for (indexes) |one| try self.putU32(one);
        return Rep.make(.token_vector, false, false, false, at);
    }
    /// A token[] attribute value, laid out as a token vector is but marked an array.
    pub fn tokenArrayRep(self: *Writer, names: []const []const u8) Error!Rep {
        const held = try self.tokenVectorRep(names);
        return Rep.make(.token, true, false, false, held.payload());
    }
    pub fn stringVectorRep(self: *Writer, texts: []const []const u8) Error!Rep {
        var indexes = try self.arena.alloc(u32, texts.len);
        for (texts, 0..) |one, i| indexes[i] = try self.stringIndex(one);
        const at = self.offset();
        try self.putU64(texts.len);
        for (indexes) |one| try self.putU32(one);
        return Rep.make(.string_vector, false, false, false, at);
    }
    /// A path list op with explicit items only.
    pub fn pathListRep(self: *Writer, targets: []const []const u8) Error!Rep {
        var indexes = try self.arena.alloc(u32, targets.len);
        for (targets, 0..) |one, i| indexes[i] = try self.pathIndex(one);
        const at = self.offset();
        try self.bytes.append(self.arena, 1 | 2);
        try self.putU64(targets.len);
        for (indexes) |one| try self.putU32(one);
        return Rep.make(.path_list_op, false, false, false, at);
    }
    /// A reference list op with one explicit reference, or a payload.
    pub fn arcRep(self: *Writer, asset: []const u8, prim: []const u8, as_payload: bool) Error!Rep {
        const asset_index = try self.stringIndex(asset);
        const prim_index = try self.pathIndex(prim);
        const at = self.offset();
        if (!as_payload) {
            try self.bytes.append(self.arena, 1 | 2);
            try self.putU64(1);
        }
        try self.putU32(asset_index);
        try self.putU32(prim_index);
        try self.putF64(0);
        try self.putF64(1);
        if (!as_payload) try self.putU64(0);
        return Rep.make(if (as_payload) .payload else .reference_list_op, false, false, false, at);
    }
    pub fn selectionsRep(self: *Writer, pairs: []const [2][]const u8) Error!Rep {
        var indexes = try self.arena.alloc([2]u32, pairs.len);
        for (pairs, 0..) |one, i| indexes[i] = .{ try self.stringIndex(one[0]), try self.stringIndex(one[1]) };
        const at = self.offset();
        try self.putU64(pairs.len);
        for (indexes) |one| {
            try self.putU32(one[0]);
            try self.putU32(one[1]);
        }
        return Rep.make(.variant_selection_map, false, false, false, at);
    }

    /// One spec with its fields, in the order given.
    pub fn addSpec(self: *Writer, path: []const u8, spec_type: SpecType, fields: []const Field) Error!void {
        const set_start: u32 = @intCast(self.sets.items.len);
        for (fields) |one| {
            var index: ?usize = null;
            for (self.fields.items, 0..) |held, i| {
                if (std.mem.eql(u8, held.name, one.name) and held.rep.bits == one.rep.bits) {
                    index = i;
                    break;
                }
            }
            if (index == null) {
                try self.fields.append(self.arena, .{ .name = try self.arena.dupe(u8, one.name), .rep = one.rep });
                index = self.fields.items.len - 1;
            }
            try self.sets.append(self.arena, @intCast(index.?));
        }
        try self.sets.append(self.arena, -1);
        try self.specs.append(self.arena, .{ .path = try self.pathIndex(path), .set = set_start, .spec_type = spec_type });
    }

    /// Lays the tables down after the values and writes the bootstrap and
    /// the table of contents, which is the file.
    pub fn finish(self: *Writer) Error![]u8 {
        var toc: std.ArrayList(struct { name: []const u8, start: u64, size: u64 }) = .empty;

        // Every token the later tables name is registered before the token
        // table is laid down: the field names and the path elements.
        var names = try self.arena.alloc(i32, self.fields.items.len);
        for (self.fields.items, 0..) |one, i| names[i] = @intCast(try self.tokenIndex(one.name));
        const encoded = try self.encodePaths();

        // Tokens.
        const tokens_start = self.offset();
        var run: std.ArrayList(u8) = .empty;
        for (self.tokens.items) |one| {
            try run.appendSlice(self.arena, one);
            try run.append(self.arena, 0);
        }
        const packed_tokens = try pack(self.arena, run.items);
        try self.putU64(self.tokens.items.len);
        try self.putU64(run.items.len);
        try self.putU64(packed_tokens.len);
        try self.bytes.appendSlice(self.arena, packed_tokens);
        try toc.append(self.arena, .{ .name = "TOKENS", .start = tokens_start, .size = self.offset() - tokens_start });

        // Strings.
        const strings_start = self.offset();
        try self.putU64(self.strings.items.len);
        for (self.strings.items) |one| try self.putU32(one);
        try toc.append(self.arena, .{ .name = "STRINGS", .start = strings_start, .size = self.offset() - strings_start });

        // Fields.
        const fields_start = self.offset();
        try self.putU64(self.fields.items.len);
        var reps: std.ArrayList(u8) = .empty;
        for (self.fields.items) |one| try appendInt(&reps, self.arena, u64, one.rep.bits);
        try self.putCompressedInts(names);
        const packed_reps = try pack(self.arena, reps.items);
        try self.putU64(packed_reps.len);
        try self.bytes.appendSlice(self.arena, packed_reps);
        try toc.append(self.arena, .{ .name = "FIELDS", .start = fields_start, .size = self.offset() - fields_start });

        // Field sets.
        const sets_start = self.offset();
        try self.putU64(self.sets.items.len);
        try self.putCompressedInts(self.sets.items);
        try toc.append(self.arena, .{ .name = "FIELDSETS", .start = sets_start, .size = self.offset() - sets_start });

        // Paths, as the tree walk the reader expects: every path in the
        // order held, each the child of the one before it or a sibling.
        const paths_start = self.offset();
        try self.putU64(self.paths.items.len);
        try self.putU64(encoded.indexes.len);
        try self.putCompressedInts(encoded.indexes);
        try self.putCompressedInts(encoded.elements);
        try self.putCompressedInts(encoded.jumps);
        try toc.append(self.arena, .{ .name = "PATHS", .start = paths_start, .size = self.offset() - paths_start });

        // Specs.
        const specs_start = self.offset();
        const n = self.specs.items.len;
        const sp = try self.arena.alloc(i32, n);
        const ss = try self.arena.alloc(i32, n);
        const st = try self.arena.alloc(i32, n);
        for (self.specs.items, 0..) |one, i| {
            sp[i] = @intCast(one.path);
            ss[i] = @intCast(one.set);
            st[i] = @intCast(@backingInt(one.spec_type));
        }
        try self.putU64(n);
        try self.putCompressedInts(sp);
        try self.putCompressedInts(ss);
        try self.putCompressedInts(st);
        try toc.append(self.arena, .{ .name = "SPECS", .start = specs_start, .size = self.offset() - specs_start });

        // The table of contents, then the bootstrap pointing at it.
        const toc_start = self.offset();
        try self.putU64(toc.items.len);
        for (toc.items) |one| {
            var name: [16]u8 = @splat(0);
            @memcpy(name[0..one.name.len], one.name);
            try self.bytes.appendSlice(self.arena, &name);
            try self.putU64(one.start);
            try self.putU64(one.size);
        }
        const head = self.bytes.items[0..bootstrap_len];
        @memcpy(head[0..8], magic);
        head[8] = version[0];
        head[9] = version[1];
        head[10] = version[2];
        std.mem.writeInt(u64, head[16..24], toc_start, .little);
        return self.bytes.items;
    }

    const Encoded = struct { indexes: []i32, elements: []i32, jumps: []i32 };

    /// The path tree in the format's walk order. Paths are sorted so every
    /// parent comes before its children, then each node's jump says where
    /// its next sibling's subtree starts.
    fn encodePaths(self: *Writer) Error!Encoded {
        const n = self.paths.items.len;
        // Children of each path, in held order.
        const Node = struct { index: u32, children: std.ArrayList(u32) = .empty };
        const nodes = try self.arena.alloc(Node, n);
        for (nodes, 0..) |*node, i| node.* = .{ .index = @intCast(i) };
        for (self.paths.items, 0..) |p, i| {
            if (i == 0) continue;
            const parent = parentOf(p);
            var parent_index: ?usize = null;
            for (self.paths.items, 0..) |q, j| if (std.mem.eql(u8, q, parent)) {
                parent_index = j;
                break;
            };
            const pi = parent_index orelse return error.Malformed;
            try nodes[pi].children.append(self.arena, @intCast(i));
        }
        var indexes: std.ArrayList(i32) = .empty;
        var elements: std.ArrayList(i32) = .empty;
        var jumps: std.ArrayList(i32) = .empty;
        try self.walk(nodes, 0, &indexes, &elements, &jumps, false);
        return .{ .indexes = indexes.items, .elements = elements.items, .jumps = jumps.items };
    }

    fn walk(self: *Writer, nodes: anytype, index: usize, indexes: *std.ArrayList(i32), elements: *std.ArrayList(i32), jumps: *std.ArrayList(i32), has_sibling: bool) Error!void {
        const p = self.paths.items[index];
        const slot = indexes.items.len;
        try indexes.append(self.arena, @intCast(index));
        if (index == 0) {
            try elements.append(self.arena, 0);
        } else {
            const name = leafOf(p);
            const token: i32 = @intCast(try self.tokenIndex(name));
            try elements.append(self.arena, if (isProperty(p)) -token else token);
        }
        try jumps.append(self.arena, 0);
        const children = nodes[index].children.items;
        // A node's children follow it in the stream and its next sibling's
        // subtree follows them; the jump counts forward to that sibling, 0
        // says the sibling is next, -1 says children only, -2 says a leaf.
        for (children, 0..) |child, i| {
            try self.walk(nodes, child, indexes, elements, jumps, i + 1 < children.len);
        }
        jumps.items[slot] = if (has_sibling)
            (if (children.len > 0) @as(i32, @intCast(indexes.items.len - slot)) else 0)
        else
            (if (children.len > 0) -1 else -2);
    }

    fn putCompressedInts(self: *Writer, values: []const i32) Error!void {
        if (values.len == 0) return;
        // Every step coded large, after a common value of zero: the simplest
        // valid coding, which any reader of the format takes.
        const code_bytes = (values.len * 2 + 7) / 8;
        var raw: std.ArrayList(u8) = .empty;
        try raw.appendNTimes(self.arena, 0, 4);
        try raw.appendNTimes(self.arena, 0xFF, code_bytes);
        var previous: i32 = 0;
        for (values) |v| {
            try appendInt(&raw, self.arena, i32, v -% previous);
            previous = v;
        }
        const packed_bytes = try pack(self.arena, raw.items);
        try self.putU64(packed_bytes.len);
        try self.bytes.appendSlice(self.arena, packed_bytes);
    }
};

fn appendInt(list: *std.ArrayList(u8), arena: std.mem.Allocator, comptime T: type, value: T) Error!void {
    var raw: [@sizeOf(T)]u8 = undefined;
    std.mem.writeInt(T, &raw, value, .little);
    try list.appendSlice(arena, &raw);
}

fn parentOf(path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, path, '.')) |dot| return path[0..dot];
    if (path.len > 0 and path[path.len - 1] == '}') {
        if (std.mem.lastIndexOfScalar(u8, path, '{')) |open| return path[0..open];
    }
    if (std.mem.lastIndexOfScalar(u8, path, '}')) |close| if (close + 1 < path.len and std.mem.indexOfScalarPos(u8, path, close, '/') == null) return path[0 .. close + 1];
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return "/";
    return if (slash == 0) "/" else path[0..slash];
}

fn leafOf(path: []const u8) []const u8 {
    if (std.mem.lastIndexOfScalar(u8, path, '.')) |dot| return path[dot + 1 ..];
    if (path.len > 0 and path[path.len - 1] == '}') {
        if (std.mem.lastIndexOfScalar(u8, path, '{')) |open| return path[open..];
    }
    if (std.mem.lastIndexOfScalar(u8, path, '}')) |close| if (close + 1 < path.len and std.mem.indexOfScalarPos(u8, path, close, '/') == null) return path[close + 1 ..];
    const slash = std.mem.lastIndexOfScalar(u8, path, '/') orelse return path;
    return path[slash + 1 ..];
}

fn isProperty(path: []const u8) bool {
    return std.mem.lastIndexOfScalar(u8, path, '.') != null;
}

/// The format's packed run from plain bytes: one chunk, one LZ4 block of
/// literals alone, which every reader of the block format takes.
fn pack(arena: std.mem.Allocator, raw: []const u8) Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    try out.append(arena, 0);
    if (raw.len == 0) return out.items;
    var at: usize = 0;
    // Blocks are capped so a length never needs more than the format allows.
    const cap: usize = 1 << 20;
    while (at < raw.len) {
        const take = @min(cap, raw.len - at);
        if (take >= 15) {
            try out.append(arena, 0xF0);
            var rest = take - 15;
            while (rest >= 255) : (rest -= 255) try out.append(arena, 255);
            try out.append(arena, @intCast(rest));
        } else {
            try out.append(arena, @intCast(take << 4));
        }
        try out.appendSlice(arena, raw[at .. at + take]);
        at += take;
        if (at < raw.len) {
            // A match of the shortest kind back one byte, so the next run of
            // literals can follow; the last block ends on literals alone.
            try out.appendSlice(arena, &.{ 1, 0 });
        }
    }
    return out.items;
}

test "a crate written here is read back table for table" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var w = try Writer.init(arena);
    const points = [_]f32{ 0, 0, 0, 1, 0, 0, 0, 1, 0 };
    const counts = [_]u32{3};
    const indices = [_]u32{ 0, 1, 2 };
    try w.addSpec("/", .pseudo_root, &.{
        .{ .name = "upAxis", .rep = try w.tokenRep("Z") },
        .{ .name = "metersPerUnit", .rep = try w.doubleRep(0.01) },
        .{ .name = "defaultPrim", .rep = try w.tokenRep("Root") },
        .{ .name = "primChildren", .rep = try w.tokenVectorRep(&.{"Root"}) },
    });
    try w.addSpec("/Root", .prim, &.{
        .{ .name = "specifier", .rep = w.specifierRep(0) },
        .{ .name = "typeName", .rep = try w.tokenRep("Xform") },
        .{ .name = "primChildren", .rep = try w.tokenVectorRep(&.{"Tri"}) },
    });
    try w.addSpec("/Root/Tri", .prim, &.{
        .{ .name = "specifier", .rep = w.specifierRep(0) },
        .{ .name = "typeName", .rep = try w.tokenRep("Mesh") },
        .{ .name = "references", .rep = try w.arcRep("other.usdc", "/Other", false) },
        .{ .name = "variantSelection", .rep = try w.selectionsRep(&.{.{ "look", "red" }}) },
    });
    try w.addSpec("/Root/Tri.points", .attribute, &.{
        .{ .name = "typeName", .rep = try w.tokenRep("point3f[]") },
        .{ .name = "default", .rep = try w.vec3fArrayRep(&points) },
    });
    try w.addSpec("/Root/Tri.faceVertexCounts", .attribute, &.{.{ .name = "default", .rep = try w.intArrayRep(&counts) }});
    try w.addSpec("/Root/Tri.faceVertexIndices", .attribute, &.{.{ .name = "default", .rep = try w.intArrayRep(&indices) }});
    try w.addSpec("/Root/Tri.material:binding", .relationship, &.{.{ .name = "targetPaths", .rep = try w.pathListRep(&.{"/Root/Look"}) }});
    const bytes = try w.finish();
    try std.testing.expect(std.mem.startsWith(u8, bytes, magic));

    const crate = try read(arena, bytes);
    try std.testing.expectEqual(@as(usize, 7), crate.specs.len);
    const root = crate.spec("/").?;
    try std.testing.expectEqualStrings("Z", try crate.text(root.field("upAxis").?));
    try std.testing.expectApproxEqAbs(@as(f64, 0.01), try crate.real(root.field("metersPerUnit").?), 1e-12);
    const tri = crate.spec("/Root/Tri").?;
    try std.testing.expectEqual(SpecType.prim, tri.spec_type);
    try std.testing.expectEqualStrings("Mesh", try crate.text(tri.field("typeName").?));
    const arcs = try crate.arcs(arena, tri.field("references").?);
    try std.testing.expectEqualStrings("other.usdc", arcs[0].asset);
    try std.testing.expectEqualStrings("/Other", arcs[0].prim);
    const picks = try crate.selections(arena, tri.field("variantSelection").?);
    try std.testing.expectEqualStrings("red", picks[0][1]);
    const got_points = try crate.floats(arena, crate.spec("/Root/Tri.points").?.field("default").?);
    try std.testing.expectEqualSlices(f32, &points, got_points);
    const got_indices = try crate.ints(arena, crate.spec("/Root/Tri.faceVertexIndices").?.field("default").?);
    try std.testing.expectEqualSlices(i32, &.{ 0, 1, 2 }, got_indices);
    const targets = try crate.pathList(arena, crate.spec("/Root/Tri.material:binding").?.field("targetPaths").?);
    try std.testing.expectEqualStrings("/Root/Look", targets[0]);
    // A reader that does not know the file refuses it rather than guessing.
    try std.testing.expectError(error.Malformed, read(arena, bytes[0 .. bytes.len / 2]));
}

test "packed whole numbers in every step width come back, and a block of literals unpacks" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Hand-coded: common 5; codes small, medium, large, common; steps 1, 300, 70000.
    var raw: std.ArrayList(u8) = .empty;
    try appendInt(&raw, arena, i32, 5);
    try raw.append(arena, 0b00_11_10_01);
    try raw.append(arena, 1);
    try appendInt(&raw, arena, i16, 300);
    try appendInt(&raw, arena, i32, 70000);
    const packed_bytes = try pack(arena, raw.items);
    var file: std.ArrayList(u8) = .empty;
    try appendInt(&file, arena, u64, packed_bytes.len);
    try file.appendSlice(arena, packed_bytes);
    var cursor = Cursor{ .bytes = file.items, .at = 0 };
    const out = try readCompressedInts(arena, &cursor, 4);
    try std.testing.expectEqualSlices(i32, &.{ 1, 301, 70301, 70306 }, out);
}
