//! The published editions check themselves. Every vector beside a
//! specification's text runs against the implementation that claims to read
//! it, so a normative sentence nothing exercises cannot ship.

const std = @import("std");
const t = std.testing;
const edit = @import("edit");
const template = edit.template;
const manifest = @import("lens_manifest");
const lens_runtime = @import("lens_runtime");
const snapshot = @import("perception").snapshot;
const transition = edit.transition;

const get_vectors = @embedFile("get/1.0/vectors.json");
const glf_vectors = @embedFile("glf/1.0/vectors.json");
const gsp_vectors = @embedFile("gsp/1.0/vectors.json");

/// Fixtures written by the upstream implementation at the edition this engine
/// pins, so a round trip through our own reader is not the proof.
const otio_fixtures = [_]struct { name: []const u8, source: []const u8 }{
    .{ .name = "ranges-24", .source = @embedFile("otio/0.18.1/fixtures/ranges-24.otio") },
    .{ .name = "transition-24", .source = @embedFile("otio/0.18.1/fixtures/transition-24.otio") },
    .{ .name = "missing-media", .source = @embedFile("otio/0.18.1/fixtures/missing-media.otio") },
    .{ .name = "mixed-rates", .source = @embedFile("otio/0.18.1/fixtures/mixed-rates.otio") },
    .{ .name = "metadata", .source = @embedFile("otio/0.18.1/fixtures/metadata.otio") },
    .{ .name = "nested", .source = @embedFile("otio/0.18.1/fixtures/nested.otio") },
    .{ .name = "effects-and-markers", .source = @embedFile("otio/0.18.1/fixtures/effects-and-markers.otio") },
};
const transition_vectors = @embedFile("transition/1.0/vectors.json");

/// A library written to the upstream transition contract, covering the shapes
/// that library really takes, so qualification is measured over a library
/// rather than claimed from one file.
const transition_library = [_]struct { name: []const u8, source: []const u8, importable: bool, refusal: ?edit.gl_transition.Refusal }{
    .{ .name = "directional-wipe", .source = @embedFile("transition/1.0/library/directional-wipe.glsl"), .importable = true, .refusal = null },
    .{ .name = "dissolve", .source = @embedFile("transition/1.0/library/dissolve.glsl"), .importable = true, .refusal = null },
    .{ .name = "unlicensed-slide", .source = @embedFile("transition/1.0/library/unlicensed-slide.glsl"), .importable = false, .refusal = null },
    .{ .name = "pixelize", .source = @embedFile("transition/1.0/library/pixelize.glsl"), .importable = true, .refusal = null },
    .{ .name = "swirl", .source = @embedFile("transition/1.0/library/swirl.glsl"), .importable = true, .refusal = null },
    .{ .name = "ripple", .source = @embedFile("transition/1.0/library/ripple.glsl"), .importable = false, .refusal = .unsupported_loop },
    .{ .name = "luma-wipe", .source = @embedFile("transition/1.0/library/luma-wipe.glsl"), .importable = true, .refusal = null },
    .{ .name = "two-maps", .source = @embedFile("transition/1.0/library/two-maps.glsl"), .importable = false, .refusal = .unsupported_sampler },
    .{ .name = "noise-fade", .source = @embedFile("transition/1.0/library/noise-fade.glsl"), .importable = false, .refusal = .unsupported_function },
};
const glf_nodes = @embedFile("glf/1.0/nodes.json");
const glf_node_fields = @embedFile("glf/1.0/node-fields.json");

test "every vector the published edition carries reads as the edition says" {
    const gpa = t.allocator;
    var doc = try std.json.parseFromSlice(std.json.Value, gpa, get_vectors, .{});
    defer doc.deinit();
    try t.expectEqualStrings(template.edition, doc.value.object.get("edition").?.string);

    const cases = doc.value.object.get("cases").?.array.items;
    try t.expect(cases.len > 0);
    for (cases) |case| {
        const name = case.object.get("name").?.string;
        const source = case.object.get("document").?.string;
        const accept = std.mem.eql(u8, case.object.get("expect").?.string, "accept");
        const read = try template.parse(gpa, source);
        switch (read) {
            .fail => |why| if (accept) {
                std.debug.print("vector '{s}' must be accepted, refused as: {s}\n", .{ name, why });
                return error.VectorRefused;
            },
            .ok => |value| {
                if (!accept) {
                    std.debug.print("vector '{s}' must be refused, was accepted\n", .{name});
                    return error.VectorAccepted;
                }
                var tpl = value;
                const fields = case.object.get("fields") orelse continue;
                var it = fields.object.iterator();
                while (it.next()) |field| {
                    const key = field.key_ptr.*;
                    const want = field.value_ptr.*;
                    if (std.mem.eql(u8, key, "id")) {
                        try t.expectEqualStrings(want.string, tpl.idSlice());
                    } else if (std.mem.eql(u8, key, "display_name")) {
                        try t.expectEqualStrings(want.string, tpl.nameSlice());
                    } else if (std.mem.eql(u8, key, "version")) {
                        try t.expectEqualStrings(want.string, tpl.versionSlice());
                    } else {
                        const counted: u32 = @intCast(want.integer);
                        const held: u32 = if (std.mem.eql(u8, key, "cadence_len"))
                            tpl.cadence_len
                        else if (std.mem.eql(u8, key, "transition_len"))
                            tpl.transition_len
                        else if (std.mem.eql(u8, key, "palette_len"))
                            tpl.palette_len
                        else if (std.mem.eql(u8, key, "min_clips"))
                            tpl.min_clips
                        else if (std.mem.eql(u8, key, "max_clips"))
                            tpl.max_clips
                        else
                            return error.VectorNamesNoSuchField;
                        if (held != counted) {
                            std.debug.print("vector '{s}' field {s}: want {d}, got {d}\n", .{ name, key, counted, held });
                            return error.VectorFieldMismatch;
                        }
                    }
                }
            },
        }
    }
}

test "every vector the lens edition carries reads as the edition says" {
    const gpa = t.allocator;
    var doc = try std.json.parseFromSlice(std.json.Value, gpa, glf_vectors, .{});
    defer doc.deinit();
    try t.expectEqualStrings("glf-1.0", doc.value.object.get("edition").?.string);

    for (doc.value.object.get("cases").?.array.items) |case| {
        const name = case.object.get("name").?.string;
        const source = case.object.get("document").?.string;
        const accept = std.mem.eql(u8, case.object.get("expect").?.string, "accept");

        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        var diags: manifest.Diagnostics = .{ .arena = arena.allocator() };
        const read = try manifest.parse(gpa, &diags, source);
        if (read == null) {
            if (accept) {
                std.debug.print("vector '{s}' must be accepted, refused with:\n", .{name});
                for (diags.list.items) |d| std.debug.print("  {s}: {s}\n", .{ d.path, d.message });
                return error.VectorRefused;
            }
            try t.expect(diags.list.items.len > 0);
            continue;
        }
        var held = read.?;
        defer held.deinit();
        if (!accept) {
            std.debug.print("vector '{s}' must be refused, was accepted\n", .{name});
            return error.VectorAccepted;
        }
        const fields = case.object.get("fields") orelse continue;
        var it = fields.object.iterator();
        while (it.next()) |field| {
            const key = field.key_ptr.*;
            const want = field.value_ptr.*;
            if (std.mem.eql(u8, key, "id")) {
                try t.expectEqualStrings(want.string, held.id);
            } else if (std.mem.eql(u8, key, "version")) {
                try t.expectEqualStrings(want.string, held.version);
            } else if (std.mem.eql(u8, key, "display_name")) {
                try t.expectEqualStrings(want.string, held.display_name);
            } else {
                const counted: usize = @intCast(want.integer);
                const got: usize = if (std.mem.eql(u8, key, "capabilities"))
                    held.capabilities.len
                else if (std.mem.eql(u8, key, "parameters"))
                    held.parameters.len
                else if (std.mem.eql(u8, key, "nodes"))
                    held.nodes.len
                else if (std.mem.eql(u8, key, "triggers"))
                    held.triggers.len
                else
                    return error.VectorNamesNoSuchField;
                if (got != counted) {
                    std.debug.print("vector '{s}' field {s}: want {d}, got {d}\n", .{ name, key, counted, got });
                    return error.VectorFieldMismatch;
                }
            }
        }
    }
}

test "every vector the perception edition carries reads as the edition says" {
    const gpa = t.allocator;
    var doc = try std.json.parseFromSlice(std.json.Value, gpa, gsp_vectors, .{});
    defer doc.deinit();
    try t.expectEqualStrings("gsp-1.0", doc.value.object.get("edition").?.string);

    for (doc.value.object.get("cases").?.array.items) |case| {
        const name = case.object.get("name").?.string;
        const hex = case.object.get("record").?.string;
        const accept = std.mem.eql(u8, case.object.get("expect").?.string, "accept");

        const record = try gpa.alloc(u8, hex.len / 2);
        defer gpa.free(record);
        _ = try std.fmt.hexToBytes(record, hex);

        var reader = snapshot.Reader.init(record) catch {
            if (accept) {
                std.debug.print("vector '{s}' must be accepted, was refused\n", .{name});
                return error.VectorRefused;
            }
            continue;
        };
        var tags: std.ArrayList(u16) = .empty;
        defer tags.deinit(gpa);
        var walked = true;
        while (reader.next() catch null) |section| {
            try tags.append(gpa, @intFromEnum(section.tag));
        } else walked = reader.at >= reader.record.len;
        if (!accept) {
            if (walked) {
                std.debug.print("vector '{s}' must be refused, walked whole\n", .{name});
                return error.VectorAccepted;
            }
            continue;
        }
        if (!walked) {
            std.debug.print("vector '{s}' must be accepted, refused mid-walk\n", .{name});
            return error.VectorRefused;
        }
        if (case.object.get("head")) |want| {
            const head = reader.head();
            if (want.object.get("schema")) |v| try t.expectEqual(@as(u16, @intCast(v.integer)), head.schema);
            if (want.object.get("snapshot_us")) |v| try t.expectEqual(@as(i64, v.integer), head.snapshot_us);
        }
        const want_tags = case.object.get("tags").?.array.items;
        try t.expectEqual(want_tags.len, tags.items.len);
        for (want_tags, tags.items) |want, got| try t.expectEqual(@as(u16, @intCast(want.integer)), got);
    }
}

fn axis(value: std.json.Value) f32 {
    return switch (value) {
        .float => |f| @floatCast(f),
        .integer => |i| @floatFromInt(i),
        else => std.math.nan(f32),
    };
}

fn pair(value: std.json.Value) [2]f32 {
    return .{ axis(value.array.items[0]), axis(value.array.items[1]) };
}

test "every vector the transition edition carries reads as the edition says" {
    const gpa = t.allocator;
    var doc = try std.json.parseFromSlice(std.json.Value, gpa, transition_vectors, .{});
    defer doc.deinit();
    try t.expectEqualStrings("transition-1.0", doc.value.object.get("edition").?.string);
    const tolerance = axis(doc.value.object.get("tolerance").?);

    for (doc.value.object.get("cases").?.array.items) |case| {
        const name = case.object.get("name").?.string;
        const id = transition.byName(case.object.get("transition").?.string) orelse return error.VectorNamesNoSuchTransition;
        const uv = pair(case.object.get("uv").?);
        const got = transition.sample(id, uv, axis(case.object.get("progress").?));
        const want_from = pair(case.object.get("from_uv").?);
        const want_to = pair(case.object.get("to_uv").?);
        const checks = [_][2]f32{
            .{ want_from[0], got.from_uv[0] },  .{ want_from[1], got.from_uv[1] },
            .{ want_to[0], got.to_uv[0] },      .{ want_to[1], got.to_uv[1] },
            .{ axis(case.object.get("mix").?), got.mix },
            .{ axis(case.object.get("flash").?), got.flash },
        };
        for (checks) |check| {
            if (@abs(check[0] - check[1]) > tolerance) {
                std.debug.print("vector '{s}': want {d:.4}, got {d:.4}\n", .{ name, check[0], check[1] });
                return error.VectorMismatch;
            }
        }
    }
}

test "no two registered transitions draw the same join" {
    const steps = 9;
    for (0..transition.count()) |a| {
        for (a + 1..transition.count()) |b| {
            var differs = false;
            for (0..steps) |i| {
                const p = @as(f32, @floatFromInt(i)) / (steps - 1);
                for (0..steps) |j| {
                    const uv: [2]f32 = .{ @as(f32, @floatFromInt(j)) / (steps - 1), 0.5 };
                    const left = transition.sample(@intCast(a), uv, p);
                    const right = transition.sample(@intCast(b), uv, p);
                    if (!std.meta.eql(left, right)) differs = true;
                }
            }
            if (!differs) {
                std.debug.print("{s} and {s} draw the same join\n", .{ transition.nameOf(@intCast(a)), transition.nameOf(@intCast(b)) });
                return error.TransitionsAlike;
            }
        }
    }
}

test "every registered transition resolves its endpoints" {
    for (0..transition.count()) |id| {
        for (0..5) |j| {
            const uv: [2]f32 = .{ @as(f32, @floatFromInt(j)) / 4, 0.25 };
            const start = transition.sample(@intCast(id), uv, 0);
            try t.expectEqual(uv, start.from_uv);
            try t.expectEqual(@as(f32, 0), start.mix);
            try t.expectEqual(@as(f32, 0), start.flash);
            const end = transition.sample(@intCast(id), uv, 1);
            try t.expectEqual(uv, end.to_uv);
            try t.expectEqual(@as(f32, 1), end.mix);
            try t.expectEqual(@as(f32, 0), end.flash);
        }
    }
}

test "every fixture the upstream implementation wrote reads, and says what it could not carry" {
    const gpa = t.allocator;
    for (otio_fixtures) |fixture| {
        var arena = std.heap.ArenaAllocator.init(gpa);
        defer arena.deinit();
        const read = edit.otio.read(arena.allocator(), fixture.source) catch |err| {
            std.debug.print("fixture '{s}' failed to read: {s}\n", .{ fixture.name, @errorName(err) });
            return error.FixtureRefused;
        };

        if (read.timeline.tracks.len == 0) {
            std.debug.print("fixture '{s}' read no tracks\n", .{fixture.name});
            return error.FixtureEmpty;
        }
        if (read.diagnostics.len != 0) {
            std.debug.print("fixture '{s}' reported {d} loss(es) it should carry\n", .{ fixture.name, read.diagnostics.len });
            return error.LossOverreported;
        }
    }
}

test "an upstream fixture's own values survive the read" {
    const gpa = t.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const read = try edit.otio.read(arena.allocator(), otio_fixtures[0].source);
    try t.expectEqualStrings("ranges", read.timeline.name);
    try t.expectEqual(@as(usize, 1), read.timeline.tracks.len);
    const children = read.timeline.tracks[0].children;
    try t.expectEqual(@as(usize, 3), children.len);

    // Upstream writes a range as a start and a duration; ours is half open, so
    // the end is the start plus the duration and the rate comes through whole.
    const first = children[0].clip;
    try t.expectEqualStrings("one", first.name);
    try t.expectEqualStrings("one.mov", first.media.target_url);
    try t.expectEqual(@as(i64, 24), first.source_range.?.start.rate);
    try t.expectEqual(@as(i64, 10), first.source_range.?.start.value);
    try t.expectEqual(@as(i64, 58), first.source_range.?.end.value);
    try t.expect(children[1] == .gap);

    // And a transition upstream wrote as SMPTE_Dissolve resolves to the
    // transition this engine draws for it.
    var joined_arena = std.heap.ArenaAllocator.init(gpa);
    defer joined_arena.deinit();
    const joined = try edit.otio.read(joined_arena.allocator(), otio_fixtures[1].source);
    const middle = joined.timeline.tracks[0].children[1];
    try t.expect(middle == .transition);
    try t.expectEqual(edit.transition.byName("crossfade").?, edit.transition.fromOtioType(middle.transition.transition_type).?);
}

test "a nested composition, an effect and a marker all survive the read" {
    const gpa = t.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();

    const nested = try edit.otio.read(arena.allocator(), otio_fixtures[5].source);
    const inner = nested.timeline.tracks[0].children[0];
    try t.expect(inner == .stack);
    try t.expectEqualStrings("inner", inner.stack.name);
    try t.expectEqual(@as(usize, 1), inner.stack.tracks.len);
    try t.expectEqualStrings("deep", inner.stack.tracks[0].children[0].clip.name);

    const marked = try edit.otio.read(arena.allocator(), otio_fixtures[6].source);
    const clip = marked.timeline.tracks[0].children[0].clip;
    try t.expectEqual(@as(usize, 1), clip.effects.len);
    try t.expectEqualStrings("half", clip.effects[0].name);
    try t.expectEqual(@as(f64, 0.5), clip.effects[0].time_scalar.?);
    try t.expectEqual(@as(usize, 1), clip.markers.len);
    try t.expectEqualStrings("look here", clip.markers[0].name);

    // And what this engine writes back still holds them.
    const written = try edit.otio.write(gpa, nested.timeline);
    defer gpa.free(written);
    const again = try edit.otio.read(arena.allocator(), written);
    try t.expectEqualStrings("deep", again.timeline.tracks[0].children[0].stack.tracks[0].children[0].clip.name);
}

test "the node catalogue and the engine's own registry name the same types" {
    const gpa = t.allocator;
    var doc = try std.json.parseFromSlice(std.json.Value, gpa, glf_nodes, .{});
    defer doc.deinit();
    try t.expectEqualStrings("glf-1.0", doc.value.object.get("edition").?.string);

    const listed = doc.value.object.get("types").?.array.items;
    const info = @typeInfo(lens_runtime.NodeType).@"enum";
    var seen: [info.field_names.len]bool = @splat(false);
    for (listed) |entry| {
        const name = entry.object.get("type").?.string;
        const resolved = lens_runtime.parseNodeType(name) orelse {
            std.debug.print("the catalogue names '{s}', which the engine does not draw\n", .{name});
            return error.CatalogueNamesUnknownType;
        };
        // The identifier is how a reader ties a catalogue row to the engine's
        // own name for it, so a rename shows up here.
        try t.expectEqualStrings(entry.object.get("identifier").?.string, @tagName(resolved));
        seen[@intFromEnum(resolved)] = true;
    }

    inline for (info.field_names, info.field_values) |name, value| {
        if (!seen[value]) {
            std.debug.print("the engine draws '{s}', which the catalogue does not name\n", .{name});
            return error.CatalogueMissesType;
        }
    }

    // And a type outside the catalogue resolves to nothing, which is what lets
    // activation report it rather than draw something arbitrary.
    try t.expect(lens_runtime.parseNodeType("sorcery.pass") == null);
}

test "the transition library is qualified file by file, and every refusal names itself" {
    var tally: edit.gl_transition.Tally = .{};
    for (transition_library) |file| {
        var arena = std.heap.ArenaAllocator.init(t.allocator);
        defer arena.deinit();
        const held = try edit.gl_transition.read(arena.allocator(), file.name, file.source);
        tally.add(held);

        if (held.importable() != file.importable) {
            std.debug.print("'{s}' qualified as {} where the edition says {}\n", .{ file.name, held.importable(), file.importable });
            return error.QualificationDisagrees;
        }
        if (file.refusal) |expected| {
            if (held.refusals.len == 0 or held.refusals[0] != expected) {
                std.debug.print("'{s}' refused for {s}, not {s}\n", .{
                    file.name,
                    if (held.refusals.len > 0) @tagName(held.refusals[0]) else "nothing",
                    @tagName(expected),
                });
                return error.RefusalDisagrees;
            }
        }
        // A file naming a texture of its own carries it through the import,
        // under the name it chose.
        if (held.importable() and held.textures.len > 0) {
            const pass = try edit.gl_transition.toPassSource(arena.allocator(), held, file.source);
            try t.expect(std.mem.indexOf(u8, pass, "SAMPLER2D(s_texImported, 2)") != null);
            try t.expect(std.mem.indexOf(u8, pass, held.textures[0]) != null);
        }

        // Every importable file in the library turns into a pass, and every
        // refused one has no pass at all.
        if (held.importable()) {
            const pass = try edit.gl_transition.toPassSource(arena.allocator(), held, file.source);
            try t.expect(std.mem.indexOf(u8, pass, "gl_FragColor") != null);
        } else {
            try t.expectError(error.Malformed, edit.gl_transition.toPassSource(arena.allocator(), held, file.source));
        }
    }
    try t.expectEqual(transition_library.len, tally.files);
    try t.expectEqual(@as(usize, 1), tally.unlicensed);
    try t.expect(tally.importable > 0 and tally.importable < tally.files);
}

test "the published field schema and the engine's own node structs agree" {
    @setEvalBranchQuota(400_000);
    const gpa = t.allocator;
    var doc = try std.json.parseFromSlice(std.json.Value, gpa, glf_node_fields, .{});
    defer doc.deinit();
    try t.expectEqualStrings("glf-1.0", doc.value.object.get("edition").?.string);
    const listed = doc.value.object.get("settings").?.array.items;
    try t.expectEqual(manifest.node_field_sets.len, listed.len);

    inline for (manifest.node_field_sets, 0..) |set, index| {
        const entry = listed[index].object;
        try t.expectEqualStrings(set.type, entry.get("type").?.string);
        try t.expectEqualStrings(set.key, entry.get("key").?.string);
        // The type the settings hang on must be one the engine draws or one
        // of the behaviour nodes it runs, or the schema names a node nothing
        // reads at all.
        try t.expect(lens_runtime.parseNodeType(set.type) != null or lens_runtime.isBehaviorNode(set.type));

        const fields = entry.get("fields").?.array.items;
        const info = @typeInfo(set.Schema).@"struct";
        if (fields.len != info.field_names.len) {
            std.debug.print("'{s}' publishes {d} field(s) and the struct has {d}\n", .{ set.type, fields.len, info.field_names.len });
            return error.FieldCountDisagrees;
        }
        inline for (info.field_names, info.field_attrs, 0..) |field_name, attrs, at| {
            const published = fields[at].object;
            try t.expectEqualStrings(field_name, published.get("name").?.string);
            const required = published.get("required").?.bool;
            try t.expectEqual(attrs.default_value_ptr == null, required);
        }
    }
}
