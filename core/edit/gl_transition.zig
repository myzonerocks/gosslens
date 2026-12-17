//! Reading a GL Transition shader: who wrote it, under what licence, the
//! parameters it takes, and whether its body stays inside the subset this
//! engine will compile. Nothing is imported that cannot be attributed, and
//! nothing is compiled that this cannot read.

const std = @import("std");

pub const Error = error{ OutOfMemory, Malformed };

/// The most parameters one transition declares. Past this it is not a
/// transition, it is a program.
pub const max_parameters: usize = 16;

/// How many textures of its own a shader may name beyond the two frames. The
/// engine binds one slot for an import, so a file wanting more is refused.
pub const max_textures: usize = 1;

pub const Kind = enum(u8) { float, int, bool_, vec2, vec3, vec4 };

/// One uniform the shader declares, with the default its author wrote beside
/// it where there is one.
pub const Parameter = struct {
    name: []const u8,
    kind: Kind,
    /// The default as the file spells it, unparsed: a vector's spelling is the
    /// compiler's to read.
    default: []const u8 = "",
};

/// Why a shader cannot be imported, where that is the answer.
pub const Refusal = enum {
    no_transition_function,
    unsupported_sampler,
    unsupported_loop,
    unsupported_function,
    too_many_parameters,
};

pub const Read = struct {
    /// The transition's own name, which is the file's name upstream.
    name: []const u8 = "",
    author: []const u8 = "",
    license: []const u8 = "",
    parameters: []const Parameter = &.{},
    /// The textures the shader samples beyond the two frames, by the name it
    /// calls each one. This engine binds one, so a file naming more is
    /// refused rather than drawn with a texture it did not ask for.
    textures: []const []const u8 = &.{},
    /// Empty when the shader is importable; otherwise the first reason it is
    /// not, so a pipeline can classify rather than guess.
    refusals: []const Refusal = &.{},

    pub fn importable(self: Read) bool {
        return self.refusals.len == 0 and self.license.len > 0;
    }
};

/// What a library of upstream shaders amounts to once every file has been
/// read: how many can be imported, and the reason each of the rest cannot.
pub const Tally = struct {
    files: usize = 0,
    importable: usize = 0,
    unlicensed: usize = 0,
    refused: [std.enums.values(Refusal).len]usize = @splat(0),

    pub fn add(self: *Tally, held: Read) void {
        self.files += 1;
        if (held.importable()) {
            self.importable += 1;
            return;
        }
        if (held.license.len == 0) self.unlicensed += 1;
        for (held.refusals) |reason| self.refused[@intFromEnum(reason)] += 1;
    }

    pub fn refusedFor(self: Tally, reason: Refusal) usize {
        return self.refused[@intFromEnum(reason)];
    }
};

fn headerValue(source: []const u8, key: []const u8) []const u8 {
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r/*");
        // Upstream writes these as "Author:" or "author:", so the key is
        // matched without regard to case.
        if (line.len < key.len) continue;
        if (!std.ascii.eqlIgnoreCase(line[0..key.len], key)) continue;
        const rest = std.mem.trim(u8, line[key.len..], " \t:=");
        if (rest.len > 0) return rest;
    }
    return "";
}

fn kindOf(word: []const u8) ?Kind {
    if (std.mem.eql(u8, word, "float")) return .float;
    if (std.mem.eql(u8, word, "int")) return .int;
    if (std.mem.eql(u8, word, "bool")) return .bool_;
    if (std.mem.eql(u8, word, "vec2")) return .vec2;
    if (std.mem.eql(u8, word, "vec3")) return .vec3;
    if (std.mem.eql(u8, word, "vec4")) return .vec4;
    return null;
}

/// The calls a transition body may make. Anything else is a refusal rather
/// than something to translate and hope about.
const permitted_calls = [_][]const u8{
    "getFromColor", "getToColor", "mix",     "step",  "smoothstep", "clamp",
    "min",          "max",        "abs",     "floor", "ceil",       "fract",
    "mod",          "pow",        "sqrt",    "sin",   "cos",        "tan",
    "atan",         "length",     "distance", "dot",  "normalize",  "vec2",
    "vec3",         "vec4",       "float",   "int",   "bool",
    // How an upstream file samples the texture it named for itself.
    "texture2D",
};

/// Every for loop in the file counts to a literal bound, so the compilers
/// this engine ships to can unroll it.
fn everyLoopBounded(source: []const u8) bool {
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, source, at, "for")) |found| {
        at = found + 3;
        // "uniform" carries the same three letters and prose says "for" too,
        // so the word is bounded and must open its header at once.
        if (found > 0 and (std.ascii.isAlphanumeric(source[found - 1]) or source[found - 1] == '_')) continue;
        var head = at;
        while (head < source.len and (source[head] == ' ' or source[head] == '\t')) head += 1;
        if (head >= source.len or source[head] != '(') continue;
        const open = head;
        const close = std.mem.indexOfScalarPos(u8, source, open, ')') orelse return false;
        const header = source[open + 1 .. close];
        const comparison = std.mem.indexOfAny(u8, header, "<>") orelse return false;
        var digits = false;
        for (header[comparison..]) |ch| {
            if (std.ascii.isDigit(ch)) digits = true;
            if (ch == ';') break;
        }
        if (!digits) return false;
        at = close;
    }
    return true;
}

/// The functions the file defines for itself, so a call to one of them is not
/// mistaken for a call to something this engine cannot compile.
fn helperNames(arena: std.mem.Allocator, source: []const u8) Error![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        var words = std.mem.tokenizeAny(u8, line, " \t");
        const type_word = words.next() orelse continue;
        if (kindOf(type_word) == null) continue;
        const rest = std.mem.trim(u8, line[type_word.len..], " \t");
        const open = std.mem.indexOfScalar(u8, rest, '(') orelse continue;
        const name = std.mem.trim(u8, rest[0..open], " \t");
        if (name.len == 0 or std.mem.eql(u8, name, "transition")) continue;
        if (std.mem.indexOfAny(u8, name, " \t=") != null) continue;
        try names.append(arena, try arena.dupe(u8, name));
    }
    return names.toOwnedSlice(arena);
}

/// Reads one shader. The caller owns nothing: every slice points into the
/// source or into the arena it passed.
pub fn read(arena: std.mem.Allocator, name: []const u8, source: []const u8) Error!Read {
    var out: Read = .{
        .name = try arena.dupe(u8, name),
        .author = try arena.dupe(u8, headerValue(source, "author")),
        .license = try arena.dupe(u8, headerValue(source, "license")),
    };

    var parameters: std.ArrayList(Parameter) = .empty;
    var refusals: std.ArrayList(Refusal) = .empty;

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (!std.mem.startsWith(u8, line, "uniform ")) continue;
        var words = std.mem.tokenizeAny(u8, line["uniform ".len..], " \t;");
        const type_word = words.next() orelse continue;
        const kind = kindOf(type_word) orelse continue;
        const field = words.next() orelse continue;
        var parameter: Parameter = .{
            .name = try arena.dupe(u8, std.mem.trim(u8, field, " \t;")),
            .kind = kind,
        };
        // Upstream writes a default in a trailing comment: "// = 0.3".
        if (std.mem.indexOf(u8, line, "=")) |at| {
            const rest = std.mem.trim(u8, line[at + 1 ..], " \t;/");
            if (rest.len > 0) parameter.default = try arena.dupe(u8, rest);
        }
        if (parameters.items.len >= max_parameters) {
            try refusals.append(arena, .too_many_parameters);
            break;
        }
        try parameters.append(arena, parameter);
    }

    if (std.mem.indexOf(u8, source, "transition(") == null) {
        try refusals.append(arena, .no_transition_function);
    }
    // A shader may name one texture of its own beyond the two frames, which a
    // host binds; a file naming more asks for slots this engine does not have.
    var textures: std.ArrayList([]const u8) = .empty;
    var sampler_at: usize = 0;
    while (std.mem.indexOfPos(u8, source, sampler_at, "sampler2D")) |found| {
        sampler_at = found + "sampler2D".len;
        var rest = std.mem.trimStart(u8, source[sampler_at..], " \t");
        var end: usize = 0;
        while (end < rest.len and (std.ascii.isAlphanumeric(rest[end]) or rest[end] == '_')) end += 1;
        if (end == 0) continue;
        try textures.append(arena, try arena.dupe(u8, rest[0..end]));
    }
    if (textures.items.len > max_textures) {
        try refusals.append(arena, .unsupported_sampler);
    }
    out.textures = try textures.toOwnedSlice(arena);
    // A loop counted to a literal bound compiles everywhere this engine ships.
    // A loop with no such bound, and any while loop, does not.
    if (std.mem.indexOf(u8, source, "while (") != null or std.mem.indexOf(u8, source, "while(") != null or
        !everyLoopBounded(source))
    {
        try refusals.append(arena, .unsupported_loop);
    }

    const helpers = try helperNames(arena, source);

    // Every call the body makes must be one this engine compiles.
    var at: usize = 0;
    while (std.mem.indexOfScalarPos(u8, source, at, '(')) |open| {
        at = open + 1;
        var start = open;
        while (start > 0) {
            const ch = source[start - 1];
            if (std.ascii.isAlphanumeric(ch) or ch == '_') start -= 1 else break;
        }
        if (start == open) continue;
        const call = source[start..open];
        if (std.mem.eql(u8, call, "transition")) continue;
        var known = false;
        for (permitted_calls) |permitted| {
            if (std.mem.eql(u8, call, permitted)) known = true;
        }
        for (parameters.items) |parameter| {
            if (std.mem.eql(u8, call, parameter.name)) known = true;
        }
        // A function the file defines itself travels with the body.
        for (helpers) |helper| {
            if (std.mem.eql(u8, call, helper)) known = true;
        }
        if (std.mem.eql(u8, call, "for") or std.mem.eql(u8, call, "while")) known = true;
        if (!known and !std.mem.eql(u8, call, "if") and !std.mem.eql(u8, call, "return")) {
            try refusals.append(arena, .unsupported_function);
            break;
        }
    }

    out.parameters = try parameters.toOwnedSlice(arena);
    out.refusals = try refusals.toOwnedSlice(arena);
    return out;
}

/// The pass source for one upstream shader: the frame reads become texture
/// samples, progress and ratio become the join pass's own uniforms, and the
/// transition function becomes a fragment entry point. A refused shader has no
/// pass source.
pub fn toPassSource(arena: std.mem.Allocator, held: Read, source: []const u8) Error![]u8 {
    if (!held.importable()) return error.Malformed;

    var out: std.Io.Writer.Allocating = .init(arena);
    errdefer out.deinit();
    const w = &out.writer;
    w.writeAll(
        \\$input v_texcoord0
        \\
        \\#include <bgfx_shader.sh>
        \\
        \\SAMPLER2D(s_texColor, 0);
        \\SAMPLER2D(s_texBackground, 1);
        \\
        \\uniform vec4 u_joinParams;
        \\uniform vec4 u_joinFromRect;
        \\uniform vec4 u_joinToRect;
        \\
        \\#define progress u_joinParams.y
        \\#define ratio u_joinParams.z
        \\#define getFromColor(coord) texture2D(s_texColor, clamp(coord, 0.0, 1.0))
        \\#define getToColor(coord) texture2D(s_texBackground, clamp(coord, 0.0, 1.0))
        \\
    ) catch return error.OutOfMemory;

    // A texture the file names of its own becomes the slot this engine binds
    // for an import, under the author's own name.
    for (held.textures) |named| {
        w.print("SAMPLER2D(s_texImported, 2);\n#define {s} s_texImported\n", .{named}) catch return error.OutOfMemory;
    }

    // Each declared parameter becomes a uniform of its own, so an author's
    // knob stays a knob rather than being baked at import.
    for (held.parameters) |parameter| {
        const kind = switch (parameter.kind) {
            .float, .int, .bool_ => "vec4",
            .vec2, .vec3, .vec4 => "vec4",
        };
        w.print("uniform {s} u_{s};\n", .{ kind, parameter.name }) catch return error.OutOfMemory;
        switch (parameter.kind) {
            .float, .int, .bool_ => w.print("#define {s} u_{s}.x\n", .{ parameter.name, parameter.name }) catch return error.OutOfMemory,
            .vec2 => w.print("#define {s} u_{s}.xy\n", .{ parameter.name, parameter.name }) catch return error.OutOfMemory,
            .vec3 => w.print("#define {s} u_{s}.xyz\n", .{ parameter.name, parameter.name }) catch return error.OutOfMemory,
            .vec4 => w.print("#define {s} u_{s}\n", .{ parameter.name, parameter.name }) catch return error.OutOfMemory,
        }
    }

    // Whatever the file defines before its entry point travels with it, minus
    // the uniform declarations that became this pass's own.
    const start = std.mem.indexOf(u8, source, "transition(") orelse return error.Malformed;
    var declaration = std.mem.lastIndexOfScalar(u8, source[0..start], '\n') orelse 0;
    if (declaration > 0) declaration += 1;
    var before = std.mem.splitScalar(u8, source[0..declaration], '\n');
    while (before.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0 or std.mem.startsWith(u8, line, "uniform ") or std.mem.startsWith(u8, line, "//")) continue;
        w.print("{s}\n", .{line}) catch return error.OutOfMemory;
    }

    const open = std.mem.indexOfScalarPos(u8, source, start, '{') orelse return error.Malformed;
    const body = source[open + 1 ..];
    const close = std.mem.lastIndexOfScalar(u8, body, '}') orelse return error.Malformed;

    w.writeAll("\nvoid main()\n{\n\tvec2 uv = v_texcoord0;\n") catch return error.OutOfMemory;
    var lines = std.mem.splitScalar(u8, body[0..close], '\n');
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\r");
        if (line.len == 0) continue;
        if (std.mem.startsWith(u8, line, "return ")) {
            const value = std.mem.trim(u8, line["return ".len..], " \t;");
            w.print("\tgl_FragColor = {s};\n\treturn;\n", .{value}) catch return error.OutOfMemory;
            continue;
        }
        w.print("\t{s}\n", .{line}) catch return error.OutOfMemory;
    }
    w.writeAll("}\n") catch return error.OutOfMemory;
    return out.toOwnedSlice() catch error.OutOfMemory;
}

const t = std.testing;

const simple =
    \\// Author: Jane Example
    \\// License: MIT
    \\uniform float intensity; // = 0.3
    \\uniform vec4 tint; // = vec4(1.0, 0.5, 0.2, 1.0)
    \\
    \\vec4 transition(vec2 uv) {
    \\  vec4 a = getFromColor(uv);
    \\  vec4 b = getToColor(uv);
    \\  return mix(a, b, clamp(progress * intensity, 0.0, 1.0));
    \\}
;

test "a shader's author, licence and parameters are read before anything else" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const held = try read(arena.allocator(), "SimpleFade", simple);

    try t.expectEqualStrings("SimpleFade", held.name);
    try t.expectEqualStrings("Jane Example", held.author);
    try t.expectEqualStrings("MIT", held.license);
    try t.expectEqual(@as(usize, 2), held.parameters.len);
    try t.expectEqualStrings("intensity", held.parameters[0].name);
    try t.expectEqual(Kind.float, held.parameters[0].kind);
    try t.expectEqualStrings("0.3", held.parameters[0].default);
    try t.expectEqual(Kind.vec4, held.parameters[1].kind);
    try t.expect(held.importable());
}

test "a shader with no licence is not importable however well it reads" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const held = try read(arena.allocator(), "Unattributed",
        \\vec4 transition(vec2 uv) { return mix(getFromColor(uv), getToColor(uv), progress); }
    );
    try t.expectEqual(@as(usize, 0), held.refusals.len);
    try t.expectEqualStrings("", held.license);
    try t.expect(!held.importable());
}

test "a shader outside the subset says which part of it is" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();

    // One texture of its own is bound for it; two is more than this engine
    // has slots for, and is refused by name.
    const sampled = try read(arena.allocator(), "Textured",
        \\// License: MIT
        \\uniform sampler2D noise;
        \\vec4 transition(vec2 uv) { return texture2D(noise, uv); }
    );
    try t.expect(sampled.importable());
    try t.expectEqual(@as(usize, 1), sampled.textures.len);
    try t.expectEqualStrings("noise", sampled.textures[0]);

    const over = try read(arena.allocator(), "TooManyTextures",
        \\// License: MIT
        \\uniform sampler2D noise;
        \\uniform sampler2D grain;
        \\vec4 transition(vec2 uv) { return texture2D(noise, uv) + texture2D(grain, uv); }
    );
    try t.expect(!over.importable());
    var found_sampler = false;
    for (over.refusals) |refusal| {
        if (refusal == .unsupported_sampler) found_sampler = true;
    }
    try t.expect(found_sampler);

    // A loop counted to a literal bound is compiled; one that waits on a
    // value is not, and says so.
    const counted = try read(arena.allocator(), "Counted",
        \\// License: MIT
        \\vec4 transition(vec2 uv) {
        \\  vec4 sum = vec4(0.0);
        \\  for (int i = 0; i < 4; i++) { sum = sum + getFromColor(uv); }
        \\  return sum;
        \\}
    );
    try t.expect(counted.importable());

    const looped = try read(arena.allocator(), "Looped",
        \\// License: MIT
        \\vec4 transition(vec2 uv) {
        \\  float d = 0.0;
        \\  while (d < progress) { d = d + 0.1; }
        \\  return mix(getFromColor(uv), getToColor(uv), d);
        \\}
    );
    var found_loop = false;
    for (looped.refusals) |refusal| {
        if (refusal == .unsupported_loop) found_loop = true;
    }
    try t.expect(found_loop);

    const bodyless = try read(arena.allocator(), "Empty", "// License: MIT\n");
    try t.expectEqual(Refusal.no_transition_function, bodyless.refusals[0]);
}

test "a classified shader becomes a pass this engine compiles" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const held = try read(arena.allocator(), "SimpleFade", simple);
    const pass = try toPassSource(arena.allocator(), held, simple);

    // The frame reads and the progress become what the join pass already
    // carries, so one set of uniforms serves every imported transition.
    try t.expect(std.mem.indexOf(u8, pass, "#define getFromColor(coord) texture2D(s_texColor") != null);
    try t.expect(std.mem.indexOf(u8, pass, "#define progress u_joinParams.y") != null);

    // An author's own knob stays a knob.
    try t.expect(std.mem.indexOf(u8, pass, "uniform vec4 u_intensity;") != null);
    try t.expect(std.mem.indexOf(u8, pass, "#define intensity u_intensity.x") != null);
    try t.expect(std.mem.indexOf(u8, pass, "#define tint u_tint") != null);

    // The entry point is a fragment one, and the author's return writes the
    // fragment colour.
    try t.expect(std.mem.indexOf(u8, pass, "void main()") != null);
    try t.expect(std.mem.indexOf(u8, pass, "vec2 uv = v_texcoord0;") != null);
    try t.expect(std.mem.indexOf(u8, pass, "gl_FragColor = mix(a, b, clamp(progress * intensity, 0.0, 1.0));") != null);
    try t.expect(std.mem.indexOf(u8, pass, "transition(") == null);
}

test "a shader the reader refused has no pass source" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const unattributed = try read(arena.allocator(), "Unattributed",
        \\vec4 transition(vec2 uv) { return mix(getFromColor(uv), getToColor(uv), progress); }
    );
    try t.expectError(error.Malformed, toPassSource(arena.allocator(), unattributed, "whatever"));

    const looped = try read(arena.allocator(), "Looped",
        \\// License: MIT
        \\vec4 transition(vec2 uv) { while (progress > 0.0) { } return getFromColor(uv); }
    );
    try t.expectError(error.Malformed, toPassSource(arena.allocator(), looped, "whatever"));
}

test "a library is qualified file by file, and the refusals are kept apart" {
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var tally: Tally = .{};
    tally.add(try read(a, "fade", "// Author: upstream\n// License: MIT\nvec4 transition(vec2 uv) { return mix(getFromColor(uv), getToColor(uv), progress); }\n"));
    tally.add(try read(a, "nolicence", "// Author: upstream\nvec4 transition(vec2 uv) { return getFromColor(uv); }\n"));
    tally.add(try read(a, "nofunction", "// License: MIT\nvec4 other(vec2 uv) { return getFromColor(uv); }\n"));

    try t.expectEqual(@as(usize, 3), tally.files);
    try t.expectEqual(@as(usize, 1), tally.importable);
    try t.expectEqual(@as(usize, 1), tally.unlicensed);
    try t.expectEqual(@as(usize, 1), tally.refusedFor(.no_transition_function));
    try t.expectEqual(@as(usize, 0), tally.refusedFor(.unsupported_loop));
}
