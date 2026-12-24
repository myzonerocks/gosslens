//! MaterialX documents, read as the node graph they describe. The elements
//! and their connections; what each category means to this engine is the
//! material module's business, so this reads and that maps.

const std = @import("std");
const svg = @import("svg.zig");

pub const Error = error{ OutOfMemory, Malformed };

pub const max_nodes: usize = 1024;
pub const max_inputs: usize = 8;

/// One input of a node: the port name, and either the node it reads or the
/// value it was given.
pub const Input = struct {
    name: []const u8,
    /// The node this input reads, empty where it holds a value instead.
    nodename: []const u8 = "",
    /// The literal the document wrote, unparsed: a type's own spelling is the
    /// material module's to read.
    value: []const u8 = "",
};

/// One node of the graph: what it is called, what category it belongs to, and
/// what type it carries.
pub const Element = struct {
    category: []const u8,
    name: []const u8 = "",
    value_type: []const u8 = "",
    inputs: []const Input = &.{},
};

pub const Document = struct {
    /// The node graph's own name, where the document names one.
    graph: []const u8 = "",
    version: []const u8 = "",
    nodes: []const Element = &.{},
    /// What the document holds that a reader should know it is not getting.
    diagnostics: []const []const u8 = &.{},
};

fn tagOf(element: []const u8) []const u8 {
    var end: usize = 1;
    while (end < element.len and !std.ascii.isWhitespace(element[end]) and element[end] != '/' and element[end] != '>') end += 1;
    return element[1..end];
}

/// Reads a document's nodes. Elements that describe the document rather than
/// the graph are skipped; elements with their own semantics this does not read
/// are named.
pub fn read(arena: std.mem.Allocator, source: []const u8) Error!Document {
    if (std.mem.indexOf(u8, source, "<materialx") == null) return error.Malformed;

    var nodes: std.ArrayList(Element) = .empty;
    var diagnostics: std.ArrayList([]const u8) = .empty;
    var document: Document = .{};

    var at: usize = 0;
    var pending: ?Element = null;
    var inputs: std.ArrayList(Input) = .empty;

    while (std.mem.indexOfScalarPos(u8, source, at, '<')) |open| {
        const close = std.mem.indexOfScalarPos(u8, source, open, '>') orelse break;
        const element = source[open .. close + 1];
        at = close + 1;
        if (element.len < 3 or element[1] == '?' or element[1] == '!') continue;

        const closing = element[1] == '/';
        const tag = if (closing) element[2 .. element.len - 1] else tagOf(element);
        const self_closing = element[element.len - 2] == '/';

        if (std.mem.eql(u8, tag, "materialx")) {
            if (svg.attribute(element, "version")) |version| document.version = try arena.dupe(u8, version);
            continue;
        }
        if (std.mem.eql(u8, tag, "nodegraph")) {
            if (!closing) {
                if (svg.attribute(element, "name")) |name| document.graph = try arena.dupe(u8, name);
            }
            continue;
        }
        if (std.mem.eql(u8, tag, "input")) {
            if (pending == null) continue;
            if (inputs.items.len >= max_inputs) return error.Malformed;
            try inputs.append(arena, .{
                .name = try arena.dupe(u8, svg.attribute(element, "name") orelse ""),
                .nodename = try arena.dupe(u8, svg.attribute(element, "nodename") orelse ""),
                .value = try arena.dupe(u8, svg.attribute(element, "value") orelse ""),
            });
            continue;
        }
        var document_level = false;
        for ([_][]const u8{ "look", "materialassign", "variantset", "shaderref", "bindinput" }) |held| {
            if (std.mem.eql(u8, tag, held)) {
                try diagnostics.append(arena, try arena.dupe(u8, held));
                document_level = true;
            }
        }
        // These describe the document rather than the graph, so naming one is
        // the whole of what this does with it.
        if (document_level) continue;

        if (closing) {
            if (pending) |held| {
                var finished = held;
                finished.inputs = try inputs.toOwnedSlice(arena);
                try nodes.append(arena, finished);
                pending = null;
            }
            continue;
        }

        // Anything else at graph level is a node: its tag is its category.
        if (nodes.items.len >= max_nodes) return error.Malformed;
        const node: Element = .{
            .category = try arena.dupe(u8, tag),
            .name = try arena.dupe(u8, svg.attribute(element, "name") orelse ""),
            .value_type = try arena.dupe(u8, svg.attribute(element, "type") orelse ""),
        };
        if (self_closing) {
            try nodes.append(arena, node);
        } else {
            if (pending) |held| {
                var finished = held;
                finished.inputs = try inputs.toOwnedSlice(arena);
                try nodes.append(arena, finished);
            }
            pending = node;
            inputs = .empty;
        }
    }
    if (pending) |held| {
        var finished = held;
        finished.inputs = try inputs.toOwnedSlice(arena);
        try nodes.append(arena, finished);
    }

    document.nodes = try nodes.toOwnedSlice(arena);
    document.diagnostics = try diagnostics.toOwnedSlice(arena);
    return document;
}

/// The node a name refers to, or null. A connection naming nothing is a
/// document to refuse rather than a graph with a hole in it.
pub fn byName(document: Document, name: []const u8) ?Element {
    for (document.nodes) |node| {
        if (std.mem.eql(u8, node.name, name)) return node;
    }
    return null;
}

const t = std.testing;

const sample =
    \\<?xml version="1.0"?>
    \\<materialx version="1.39">
    \\  <nodegraph name="tinted">
    \\    <texcoord name="uv" type="vector2" />
    \\    <image name="base" type="color4">
    \\      <input name="file" value="base.png" />
    \\      <input name="texcoord" nodename="uv" />
    \\    </image>
    \\    <constant name="tint" type="color4">
    \\      <input name="value" value="1, 0.5, 0.2, 1" />
    \\    </constant>
    \\    <multiply name="tinted" type="color4">
    \\      <input name="in1" nodename="base" />
    \\      <input name="in2" nodename="tint" />
    \\    </multiply>
    \\  </nodegraph>
    \\  <look name="unused" />
    \\</materialx>
;

test "a document reads its nodes, their types and their connections" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document = try read(arena.allocator(), sample);

    try t.expectEqualStrings("1.39", document.version);
    try t.expectEqualStrings("tinted", document.graph);
    try t.expectEqual(@as(usize, 4), document.nodes.len);

    const image = byName(document, "base").?;
    try t.expectEqualStrings("image", image.category);
    try t.expectEqualStrings("color4", image.value_type);
    try t.expectEqual(@as(usize, 2), image.inputs.len);
    try t.expectEqualStrings("base.png", image.inputs[0].value);
    try t.expectEqualStrings("uv", image.inputs[1].nodename);

    const product = byName(document, "tinted").?;
    try t.expectEqualStrings("multiply", product.category);
    try t.expectEqualStrings("base", product.inputs[0].nodename);
    try t.expectEqualStrings("tint", product.inputs[1].nodename);

    // A look is a document-level element this does not read, and it says so.
    try t.expectEqual(@as(usize, 1), document.diagnostics.len);
    try t.expectEqualStrings("look", document.diagnostics[0]);
}

test "a self-closing node carries no inputs and still arrives" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const document = try read(arena.allocator(), sample);
    const uv = byName(document, "uv").?;
    try t.expectEqualStrings("texcoord", uv.category);
    try t.expectEqual(@as(usize, 0), uv.inputs.len);
    try t.expect(byName(document, "absent") == null);
}

test "a document that is not MaterialX is refused" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    try t.expectError(error.Malformed, read(arena.allocator(), "<svg viewBox=\"0 0 1 1\"/>"));
}
