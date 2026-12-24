//! The MCP server's stdio loop. One JSON object per line in, one per line out,
//! which is what every MCP client over stdio expects. The protocol shapes live
//! next door in server.zig so they are testable without a process.

const std = @import("std");
const server = @import("server.zig");
const abi = @import("abi");
const wav = @import("wav");

/// The engine and session the tools run against, made on the first call that
/// needs one. A client that only lists tools pays for no renderer, and a host
/// with no renderer still gets the tools that do not need one.
const Live = struct {
    io: std.Io,
    engine: ?*abi.Engine = null,
    session: ?*abi.Session = null,
    /// Rising, because a frame and a world both carry one and a timestamp that
    /// never moves reads as the same submission twice.
    stamp_us: i64 = 0,
    /// Whether a renderer came up on this host, which is what a frame needs.
    renderer_up: bool = false,
    /// The one automatic edit open on this server, zero for none, and how many
    /// tracks it has been offered, so each gets an id a plan can hand back.
    autocut: u32 = 0,
    sounds_offered: u32 = 0,

    fn nextTimestamp(live: *Live) i64 {
        live.stamp_us += 33_333;
        return live.stamp_us;
    }

    fn engineOrNull(live: *Live) ?*abi.Engine {
        if (live.engine) |e| return e;
        const engine = abi.createEngine(std.heap.smp_allocator, .{ .texture_pool_capacity = 8, .staging_pool_capacity = 8 }) catch return null;
        // A frame becomes a texture, so it needs a renderer. There is no window
        // here, which bgfx accepts: where the host gives one, every frame tool is
        // real, and where it does not, the tools that need one say so by name.
        const desc: abi.RendererDesc = .{ .native_window_handle = null, .width = 64, .height = 64 };
        live.renderer_up = abi.goss_engine_init_renderer(engine, &desc) == .ok;
        live.engine = engine;
        return live.engine;
    }

    fn sessionOrNull(live: *Live) ?*abi.Session {
        if (live.session) |s| return s;
        const engine = live.engineOrNull() orelse return null;
        live.session = abi.createSession(engine, .{ .frame_budget_us = 0, .reserved = 0 }) catch return null;
        return live.session;
    }
};

/// The biggest message this reads. An MCP client sends tool arguments, not
/// payloads, so a line past this is a client doing something else.
const max_line = 1 << 20;

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    var stdin_buffer: [8192]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(init.io, &stdin_buffer);
    var stdout_buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &stdout_buffer);

    var live: Live = .{ .io = init.io };
    defer {
        if (live.session) |s| abi.goss_session_destroy(s);
        if (live.engine) |e| abi.goss_engine_destroy(e);
    }

    while (true) {
        // Inclusive, so the newline is consumed with the line. The exclusive
        // form leaves it in the buffer and every later read comes back empty,
        // which is a loop that never advances.
        const line = stdin.interface.takeDelimiterInclusive('\n') catch |err| switch (err) {
            error.EndOfStream => break,
            error.StreamTooLong => {
                // A line past the bound is skipped rather than parsed in pieces,
                // which would turn one bad message into several.
                continue;
            },
            else => return err,
        };
        if (line.len == 0) continue;
        const trimmed = std.mem.trim(u8, line, " \t\r\n");
        if (trimmed.len == 0) continue;

        const request = parse(arena, trimmed) catch {
            try respondError(&stdout.interface, null, -32700, "the message is not json this server can read");
            continue;
        };

        // A notification carries no id and takes no reply, which is how
        // notifications/initialized is meant to be handled.
        if (std.mem.startsWith(u8, request.method, "notifications/")) continue;

        if (std.mem.eql(u8, request.method, "initialize")) {
            try respondRaw(&stdout.interface, request.id, writeInitialize);
            continue;
        }
        if (std.mem.eql(u8, request.method, "ping")) {
            try respondRaw(&stdout.interface, request.id, writeEmpty);
            continue;
        }
        if (std.mem.eql(u8, request.method, "tools/list")) {
            try respondRaw(&stdout.interface, request.id, server.writeToolList);
            continue;
        }
        if (std.mem.eql(u8, request.method, "resources/list")) {
            try respondRaw(&stdout.interface, request.id, writeEmptyResources);
            continue;
        }
        if (std.mem.eql(u8, request.method, "tools/call")) {
            const name = request.tool_name orelse {
                try respondError(&stdout.interface, request.id, -32602, "tools/call needs a name");
                continue;
            };
            if (server.toolNamed(name) == null) {
                try respondError(&stdout.interface, request.id, -32602, "this server has no such tool");
                continue;
            }
            var out: std.Io.Writer.Allocating = .init(arena);
            const failed = runTool(&live, arena, name, request.arguments, &out.writer) catch |err| blk: {
                try out.writer.print("the tool failed: {t}", .{err});
                break :blk true;
            };
            try stdout.interface.print("{{\"jsonrpc\":\"2.0\",\"id\":{d},\"result\":", .{request.id orelse 0});
            try server.writeToolResult(&stdout.interface, out.writer.buffered(), failed);
            try stdout.interface.writeAll("}\n");
            try stdout.interface.flush();
            continue;
        }
        try respondError(&stdout.interface, request.id, -32601, "this server does not implement that method");
    }
    return 0;
}

const Request = struct {
    method: []const u8,
    id: ?i64,
    tool_name: ?[]const u8,
    arguments: ?std.json.Value,
};

/// Runs one tool, and answers whether it failed. What it writes is what a model
/// reads either way: a missing precondition is an answer, an empty result is not.
fn runTool(live: *Live, arena: std.mem.Allocator, name: []const u8, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    if (std.mem.eql(u8, name, "list_templates")) return listTemplates(live, w);
    if (std.mem.eql(u8, name, "open_edit")) return openEdit(live, w);
    if (std.mem.eql(u8, name, "add_photo")) return addPhoto(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "add_clip")) return addClip(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "add_sound")) return addSound(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "generate_sound")) return generateSound(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "plan_edit")) return planEdit(live, arguments, w);
    if (std.mem.eql(u8, name, "read_cuts")) return readCuts(live, w);
    if (std.mem.eql(u8, name, "read_captions")) return readCaptions(live, w);
    if (std.mem.eql(u8, name, "export_timeline")) return exportTimeline(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "export_captions")) return exportCaptions(arena, live, w);
    if (std.mem.eql(u8, name, "frame_at")) return frameAt(live, arguments, w);
    if (std.mem.eql(u8, name, "export_walk")) return exportWalk(live, arguments, w);
    if (std.mem.eql(u8, name, "close_edit")) return closeEdit(live, w);
    if (std.mem.eql(u8, name, "activate_lens")) return activateLens(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "set_info")) return setInfo(live, arguments, w);
    if (std.mem.eql(u8, name, "read_parameter")) return readParameter(live, arguments, w);
    if (std.mem.eql(u8, name, "enable_tracking")) return enableTracking(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "read_safety_taxonomy")) return readSafetyTaxonomy(w);
    if (std.mem.eql(u8, name, "analyse_text")) return analyseText(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "normalise_text")) return normaliseTextTool(arena, arguments, w);
    if (std.mem.eql(u8, name, "read_safety_findings")) return readSafetyFindings(live, w);
    if (std.mem.eql(u8, name, "read_safety_calibration")) return readSafetyCalibration(arguments, w);
    if (std.mem.eql(u8, name, "submit_mono_frame")) return submitMono(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "begin_assurance")) return beginAssurance(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "read_assurance")) return readAssurance(live, w);
    if (std.mem.eql(u8, name, "end_assurance")) return endAssurance(live, w);
    if (std.mem.eql(u8, name, "model_support")) return modelSupport(live, arena, arguments, w);
    if (std.mem.eql(u8, name, "engine_report")) return engineReport(live, w);
    if (std.mem.eql(u8, name, "remember")) return remember(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "search_memory")) return searchMemory(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "read_perception")) return readPerception(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "read_text")) return readText(live, w);
    if (std.mem.eql(u8, name, "open_screen")) return openScreen(live, arguments, w);
    if (std.mem.eql(u8, name, "screen_point")) return screenPoint(live, arguments, w);
    if (std.mem.eql(u8, name, "open_clip")) return openClip(live, arguments, w);
    if (std.mem.eql(u8, name, "annotate")) return annotate(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "submit_image")) return submitImage(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "submit_world")) return submitWorld(live, arguments, w);
    if (std.mem.eql(u8, name, "submit_world_mesh")) return submitWorldMesh(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "floor_plane")) return floorPlane(live, w);
    if (std.mem.eql(u8, name, "place_on")) return placeOn(live, arguments, w);
    if (std.mem.eql(u8, name, "measure_between")) return measureBetween(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "path_across_world")) return pathAcrossWorld(arena, live, arguments, w);
    if (std.mem.eql(u8, name, "align_shared")) return alignShared(live, arguments, w);
    try w.print("{s} is declared and not wired", .{name});
    return true;
}

fn modelSupport(live: *Live, arena: std.mem.Allocator, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("model_support needs a path");
        return true;
    };
    const bytes = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(512 << 20)) catch {
        try w.print("cannot read {s}", .{path});
        return true;
    };
    var missing: [4096]u8 = undefined;
    var needed: usize = 0;
    if (abi.goss_ml_op_support(bytes.ptr, bytes.len, &missing, missing.len, &needed) != .ok) {
        try w.print("{s} is not a model this build can read", .{path});
        return true;
    }
    if (needed == 0) {
        try w.print("{s} needs no operator this build lacks", .{path});
        return false;
    }
    try w.print("{s} needs operators this build lacks: {s}", .{ path, missing[0..@min(needed, missing.len)] });
    return false;
}

fn engineReport(live: *Live, w: *std.Io.Writer) !bool {
    const engine = live.engineOrNull() orelse {
        try w.writeAll("no engine on this host");
        return true;
    };
    var report: abi.EngineReport = undefined;
    if (abi.goss_engine_read_report(engine, &report) != .ok) {
        try w.writeAll("the engine would not report");
        return true;
    }
    try w.print(
        "renderer backend {d}; textures {d} of {d} live, peak {d}, {d} exhausted; staging {d} of {d} live, peak {d}; vendor heap {d} bytes",
        .{
            report.renderer_backend,      report.texture_pool_live,      report.texture_pool_capacity,
            report.texture_pool_peak,     report.texture_pool_exhausted, report.staging_pool_live,
            report.staging_pool_capacity, report.staging_pool_peak,      report.bgfx_live_bytes,
        },
    );
    if (live.session) |s| {
        var session_report: abi.SessionReport = undefined;
        if (abi.goss_session_read_report(s, &session_report) == .ok) {
            try w.print("; {d} frames submitted, {d} rendered, degrade level {d}", .{
                session_report.frames_submitted, session_report.frames_rendered, session_report.degrade_level,
            });
            // What a model rail costs and whether it is steady, which is the
            // difference between a reading an agent can plan against and a byte
            // count that happens to be true this frame.
            try w.print("; model plan {d} bytes, {d} growths", .{
                session_report.ml_plan_bytes, session_report.ml_plan_growths,
            });
        }
    }
    return false;
}

fn remember(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const id = intArg(arguments, "id") orelse {
        try w.writeAll("remember needs an id");
        return true;
    };
    const values = try floatsArg(arena, arguments, "embedding") orelse {
        try w.writeAll("remember needs an embedding");
        return true;
    };
    if (values.len == 0) {
        try w.writeAll("the embedding is empty");
        return true;
    }
    // Opened on the first remember at the width that arrived, so a caller does
    // not declare a dimension it has already shown.
    _ = abi.goss_session_memory_open(s, @intCast(values.len), 4096);
    const status = abi.goss_session_memory_remember(s, @bitCast(id), values.ptr, @intCast(values.len));
    if (status != .ok) {
        try w.print("the memory refused it: {t}", .{status});
        return true;
    }
    try w.print("remembered {d} at {d} dimensions", .{ id, values.len });
    return false;
}

fn searchMemory(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const values = try floatsArg(arena, arguments, "embedding") orelse {
        try w.writeAll("search_memory needs an embedding");
        return true;
    };
    var ids: [32]u64 = undefined;
    var scores: [32]f32 = undefined;
    var count: u32 = 0;
    const want: u32 = @intCast(@min(ids.len, @max(1, intArg(arguments, "k") orelse 8)));
    const status = abi.goss_session_memory_search(s, values.ptr, @intCast(values.len), want, &ids, &scores, &count);
    if (status != .ok) {
        try w.print("the memory would not answer: {t}", .{status});
        return true;
    }
    if (count == 0) {
        try w.writeAll("the memory holds nothing like it");
        return false;
    }
    for (0..count) |i| {
        if (i != 0) try w.writeAll(", ");
        try w.print("{d} at {d:.4}", .{ ids[i], scores[i] });
    }
    return false;
}

/// The sections the caller named, or every one when it named none. A name this
/// build does not know is skipped rather than failing the read, so a newer agent
/// asking for a section this engine lacks still gets the ones it has.
fn selectFrom(arguments: ?std.json.Value) u32 {
    const names = arrayArg(arguments, "sections") orelse return abi.goss_perception_select_all();
    var mask: u32 = 0;
    for (names) |value| {
        const name = switch (value) {
            .string => |text| text,
            else => continue,
        };
        inline for (comptime std.meta.fieldNames(abi.PerceptionSelect), 0..) |field, bit| {
            if (comptime std.mem.startsWith(u8, field, "_")) continue;
            if (std.mem.eql(u8, name, field)) mask |= @as(u32, 1) << @intCast(bit);
        }
    }
    // An empty or wholly unrecognised list is a caller asking for nothing, which is not
    // an answer; give it everything rather than an empty record it cannot read.
    return if (mask == 0) abi.goss_perception_select_all() else mask;
}

fn readPerception(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    // The json projection, because a model reads text. The mask comes from the
    // engine rather than from here, and the session narrows it to its own scope.
    const select = selectFrom(arguments);
    var needed: usize = 0;
    _ = abi.goss_session_perception_json(s, select, null, 0, &needed);
    if (needed == 0) {
        try w.writeAll("the record is empty, which means the session's scope allows no section");
        return true;
    }
    const buffer = try arena.alloc(u8, needed);
    if (abi.goss_session_perception_json(s, select, buffer.ptr, buffer.len, &needed) != .ok) {
        try w.writeAll("the record would not project");
        return true;
    }
    try w.writeAll(buffer[0..@min(needed, buffer.len)]);
    return false;
}

fn readText(live: *Live, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    var count: u32 = 0;
    var refused: u64 = 0;
    if (abi.goss_session_text_count(s, &count, &refused) != .ok) {
        try w.writeAll("the text rail is not enabled on this session");
        return true;
    }
    if (count == 0) {
        try w.writeAll("the frame says nothing");
        return false;
    }
    for (0..count) |i| {
        var entry: abi.TextEntry = undefined;
        if (abi.goss_session_text_at(s, @intCast(i), &entry) != .ok) continue;
        var text: [512]u8 = undefined;
        var text_len: usize = 0;
        _ = abi.goss_session_text_string(s, @intCast(i), &text, text.len, &text_len);
        if (i != 0) try w.writeAll("\n");
        try w.print("\"{s}\" at {d:.3},{d:.3} track {d} confidence {d:.2}", .{
            text[0..@min(text_len, text.len)], entry.quad[0], entry.quad[1], entry.track_id, entry.confidence,
        });
    }
    if (refused != 0) try w.print("\n{d} refused for want of room", .{refused});
    return false;
}

fn openScreen(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const engine = live.engineOrNull().?;
    var count: u32 = 0;
    if (abi.goss_engine_screen_count(engine, &count) != .ok or count == 0) {
        try w.writeAll("no surface is available: this host has granted no screen capture, or the platform offers none");
        return true;
    }
    var surface: abi.ScreenSurface = undefined;
    if (abi.goss_engine_screen_at(engine, 0, &surface) != .ok) {
        try w.writeAll("the host listed a surface it would not describe");
        return true;
    }
    const wanted: u64 = if (intArg(arguments, "surface_id")) |id| @bitCast(id) else surface.id;
    // The scale the caller asked for, which the schema declares and this ignored: an
    // agent setting it got the surface's own scale and no word that its number was
    // dropped. Zero still means the surface's own, as the schema says.
    const asked_scale = floatArg(arguments, "scale") orelse 0;
    const scale = if (asked_scale > 0) asked_scale else surface.scale;
    var screen: u32 = 0;
    const status = abi.goss_session_open_screen(s, wanted, scale, &screen);
    if (status != .ok) {
        try w.print("the screen would not open: {t}", .{status});
        return true;
    }
    try w.print("screen {d} open at {d:.0}x{d:.0} logical, scale {d:.2}, origin {d:.0},{d:.0}", .{
        screen, surface.logical_width, surface.logical_height, scale, surface.origin_x, surface.origin_y,
    });
    return false;
}

fn screenPoint(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const screen: u32 = @intCast(@max(0, intArg(arguments, "screen") orelse 0));
    const x = floatArg(arguments, "x") orelse 0.5;
    const y = floatArg(arguments, "y") orelse 0.5;
    var logical: [2]f32 = undefined;
    var pixel: [2]f32 = undefined;
    var desktop: [2]f32 = undefined;
    if (abi.goss_session_screen_point(s, screen, x, y, &logical, &pixel, &desktop) != .ok) {
        try w.writeAll("that screen is not open, or the point is off it");
        return true;
    }
    try w.print("logical {d:.1},{d:.1}; pixels {d:.1},{d:.1}; desktop {d:.1},{d:.1}", .{
        logical[0], logical[1], pixel[0], pixel[1], desktop[0], desktop[1],
    });
    return false;
}

fn openClip(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("open_clip needs a path");
        return true;
    };
    var clip: u32 = 0;
    const status = abi.goss_session_open_clip(s, path.ptr, path.len, &clip);
    if (status != .ok) {
        try w.print("that clip would not open: {t}", .{status});
        return true;
    }
    try w.print("clip {d} open from {s}", .{ clip, path });
    return false;
}

fn annotate(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const id = intArg(arguments, "id") orelse {
        try w.writeAll("annotate needs an id");
        return true;
    };
    // An overlay nobody removes is the failure mode, so one placed through this
    // server lasts a bounded number of frames unless the caller says otherwise.
    var desc = std.mem.zeroes(abi.AnnotationDesc);
    desc.id = @intCast(@max(0, id));
    // A box by default, which is kind one. Defaulting to zero meant the engine's
    // "no such kind" value, so an agent omitting it asked for nothing drawable.
    desc.kind = @intCast(@max(1, intArg(arguments, "kind") orelse 1));
    desc.colour = .{ 255, 255, 255, 255 };
    desc.opacity = 1;
    desc.lifetime_kind = 1;
    desc.lifetime_value = intArg(arguments, "frames") orelse 120;
    if (try floatsArg(arena, arguments, "rect")) |rect| {
        for (0..@min(rect.len, 4)) |i| desc.rect[i] = rect[i];
    }
    const text = stringArg(arguments, "text") orelse "";
    const status = abi.goss_session_annotate(s, &desc, if (text.len == 0) null else text.ptr, text.len);
    if (status != .ok) {
        try w.print("the annotation was refused: {t}", .{status});
        return true;
    }
    try w.print("annotation {d} placed for {d} frames", .{ desc.id, desc.lifetime_value });
    return false;
}

/// A raw single-channel capture as the session's frame, read back in counts and
/// in kelvin where a scale is declared. A thermal file is width by height
/// samples and nothing else, so the caller says which shape it is.
fn submitMono(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("submit_mono_frame needs a path");
        return true;
    };
    const width: u32 = @intCast(@max(intArg(arguments, "width") orelse 0, 0));
    const height: u32 = @intCast(@max(intArg(arguments, "height") orelse 0, 0));
    if (width < 2 or height < 2) {
        try w.writeAll("submit_mono_frame needs the width and height of the capture, because a raw file carries neither");
        return true;
    }
    const bits: i64 = intArg(arguments, "bits") orelse 16;
    const big_endian = (intArg(arguments, "big_endian") orelse 0) != 0;
    const format: u32 = switch (bits) {
        8 => 13,
        16 => if (big_endian) 15 else 14,
        else => {
            try w.writeAll("submit_mono_frame reads 8 or 16 bits per sample");
            return true;
        },
    };
    const bytes = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(256 << 20)) catch {
        try w.print("cannot read {s}", .{path});
        return true;
    };
    const bpp: usize = if (bits == 8) 1 else 2;
    const want = @as(usize, width) * height * bpp;
    if (bytes.len < want) {
        try w.print("{s} holds {d} bytes and a {d}x{d} capture at {d} bits needs {d}", .{ path, bytes.len, width, height, bits, want });
        return true;
    }
    const mapping: abi.MonoMapping = .{
        .palette = @intCast(@max(intArg(arguments, "palette") orelse 0, 0)),
        .kelvin_per_count = floatArg(arguments, "kelvin_per_count") orelse 0,
        .kelvin_at_zero = floatArg(arguments, "kelvin_at_zero") orelse 0,
    };
    if (abi.goss_session_set_mono_mapping(s, &mapping) != .ok) {
        try w.writeAll("that palette or scale is not one the engine takes");
        return true;
    }
    var desc = std.mem.zeroes(abi.FrameDesc);
    desc.width = width;
    desc.height = height;
    desc.pixel_format = format;
    desc.color_range = 1;
    desc.timestamp_us = live.nextTimestamp();
    const status = abi.goss_session_submit_frame_rgba_copy(s, &desc, bytes.ptr, @intCast(width * bpp));
    if (status == .renderer_unavailable or !live.renderer_up) {
        try w.writeAll("this host would not bring up a renderer, and a frame becomes a texture, so nothing that reads a frame will answer here");
        return true;
    }
    if (status != .ok) {
        try w.print("the engine would not take that frame: {t}", .{status});
        return true;
    }
    var reading: abi.MonoReading = .{};
    if (abi.goss_session_mono_reading(s, &reading) != .ok) {
        try w.writeAll("the frame landed and the engine holds no reading of it, which should not happen");
        return true;
    }
    try w.print("{{\"low_counts\":{d},\"high_counts\":{d},\"mean_counts\":{d:.2}", .{ reading.low_counts, reading.high_counts, reading.mean_counts });
    try w.print(",\"hot\":[{d:.4},{d:.4}],\"cold\":[{d:.4},{d:.4}]", .{ reading.hot_x, reading.hot_y, reading.cold_x, reading.cold_y });
    if (reading.calibrated == 1) {
        try w.print(",\"calibrated\":true,\"low_kelvin\":{d:.2},\"high_kelvin\":{d:.2},\"mean_kelvin\":{d:.2}}}", .{ reading.low_kelvin, reading.high_kelvin, reading.mean_kelvin });
    } else {
        try w.writeAll(",\"calibrated\":false}");
    }
    return false;
}

/// A PNG as the session's frame. Without this the server had a session nothing
/// had ever fed, so every tool that reads a frame answered that it had none: the
/// protocol is the input path, the same way a clip arrives as a path.
fn submitImage(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("submit_image needs a path");
        return true;
    };
    const bytes = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(256 << 20)) catch {
        try w.print("cannot read {s}", .{path});
        return true;
    };
    // Decoded through the engine rather than here: the decoder it carries for its
    // own assets is the one every caller should reach, and a second copy of a
    // module in one compile is a collision this repo has a rule about.
    var width: u32 = 0;
    var height: u32 = 0;
    var needed: usize = 0;
    _ = abi.goss_engine_decode_png(bytes.ptr, bytes.len, null, 0, &width, &height, &needed);
    if (needed == 0) {
        try w.print("{s} is not a png the engine can read; it decodes png, so a jpeg has to be converted first", .{path});
        return true;
    }
    const rgba = try arena.alloc(u8, needed);
    if (abi.goss_engine_decode_png(bytes.ptr, bytes.len, rgba.ptr, rgba.len, &width, &height, &needed) != .ok) {
        try w.print("{s} would not decode", .{path});
        return true;
    }
    var desc = std.mem.zeroes(abi.FrameDesc);
    desc.width = width;
    desc.height = height;
    // 4 is rgba8, which is what the decoder writes. The header names them.
    desc.pixel_format = 4;
    desc.color_range = 1;
    desc.timestamp_us = live.nextTimestamp();
    const status = abi.goss_session_submit_frame_rgba_copy(s, &desc, rgba.ptr, width * 4);
    if (status == .renderer_unavailable or !live.renderer_up) {
        try w.writeAll("this host would not bring up a renderer, and a frame becomes a texture, so nothing that reads a frame will answer here");
        return true;
    }
    if (status != .ok) {
        try w.print("the frame was refused: {t}", .{status});
        return true;
    }
    try w.print("submitted {d}x{d} from {s}", .{ width, height, path });
    return false;
}

/// The room: planes and anchors, which is what every spatial answer is computed
/// over. A caller with no platform world session submits what it knows.
fn submitWorld(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    var planes: [32]abi.WorldPlane = undefined;
    var plane_count: usize = 0;
    if (arrayArg(arguments, "planes")) |items| {
        for (items) |item| {
            if (plane_count >= planes.len) break;
            if (item != .object) continue;
            const fields = item.object;
            var pose = identity16;
            pose[12] = numberFrom(fields.get("x")) orelse 0;
            pose[13] = numberFrom(fields.get("y")) orelse 0;
            pose[14] = numberFrom(fields.get("z")) orelse 0;
            planes[plane_count] = .{
                .id = @intFromFloat(@max(0, numberFrom(fields.get("id")) orelse 0)),
                .pose = pose,
                .extent_x = numberFrom(fields.get("extent_x")) orelse 1,
                .extent_z = numberFrom(fields.get("extent_z")) orelse 1,
                .classification = @intFromFloat(@max(0, numberFrom(fields.get("kind")) orelse 0)),
            };
            plane_count += 1;
        }
    }
    var anchors: [32]abi.WorldAnchor = undefined;
    var anchor_count: usize = 0;
    if (arrayArg(arguments, "anchors")) |items| {
        for (items) |item| {
            if (anchor_count >= anchors.len) break;
            if (item != .object) continue;
            const fields = item.object;
            var pose = identity16;
            pose[12] = numberFrom(fields.get("x")) orelse 0;
            pose[13] = numberFrom(fields.get("y")) orelse 0;
            pose[14] = numberFrom(fields.get("z")) orelse 0;
            anchors[anchor_count] = .{
                .id = @intFromFloat(@max(0, numberFrom(fields.get("id")) orelse 0)),
                .pose = pose,
            };
            anchor_count += 1;
        }
    }
    if (plane_count == 0 and anchor_count == 0) {
        try w.writeAll("submit_world needs planes, anchors, or both");
        return true;
    }
    const state: abi.WorldState = .{
        .tracking_state = 2,
        .world_from_camera = identity16,
        .projection = identity16,
        .timestamp_us = live.nextTimestamp(),
    };
    const status = abi.goss_session_submit_world(
        s,
        &state,
        if (plane_count == 0) null else &planes,
        plane_count,
        if (anchor_count == 0) null else &anchors,
        anchor_count,
        null,
    );
    if (status != .ok) {
        try w.print("the room was refused: {t}", .{status});
        return true;
    }
    try w.print("submitted {d} planes and {d} anchors", .{ plane_count, anchor_count });
    return false;
}

fn submitWorldMesh(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const vertices = try floatsArg(arena, arguments, "vertices") orelse {
        try w.writeAll("submit_world_mesh needs vertices");
        return true;
    };
    const index_floats = try floatsArg(arena, arguments, "indices") orelse {
        try w.writeAll("submit_world_mesh needs indices");
        return true;
    };
    if (vertices.len % 3 != 0 or index_floats.len % 3 != 0) {
        try w.writeAll("vertices come in threes and indices in triangles");
        return true;
    }
    const indices = try arena.alloc(u32, index_floats.len);
    for (index_floats, 0..) |v, i| indices[i] = @intFromFloat(@max(0, v));
    const status = abi.goss_session_submit_world_mesh(s, vertices.ptr, vertices.len / 3, indices.ptr, indices.len);
    if (status != .ok) {
        try w.print("the mesh was refused: {t}", .{status});
        return true;
    }
    try w.print("submitted {d} vertices and {d} triangles", .{ vertices.len / 3, indices.len / 3 });
    return false;
}

fn floorPlane(live: *Live, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    var id: u64 = 0;
    if (abi.goss_session_floor_plane(s, &id) != .ok) {
        try w.writeAll("no surface a thing can rest on has been submitted yet");
        return true;
    }
    var kind: u32 = 0;
    var bearing: u32 = 0;
    _ = abi.goss_session_plane_kind(s, id, &kind, &bearing);
    try w.print("plane {d} is the floor, kind {d}", .{ id, kind });
    return false;
}

fn placeOn(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    var item: abi.Footprint = .{
        .width = floatArg(arguments, "width") orelse 0,
        .depth = floatArg(arguments, "depth") orelse 0,
        .height = floatArg(arguments, "height") orelse 0,
    };
    if (!(item.width > 0) or !(item.depth > 0)) {
        try w.writeAll("place_on needs a width and a depth in metres");
        return true;
    }
    var occupants: [32]abi.Occupant = undefined;
    var occupant_count: usize = 0;
    if (arrayArg(arguments, "occupants")) |items| {
        for (items) |entry| {
            if (occupant_count >= occupants.len) break;
            if (entry != .object) continue;
            const fields = entry.object;
            occupants[occupant_count] = .{
                .plane_id = @intFromFloat(@max(0, numberFrom(fields.get("plane_id")) orelse 0)),
                .x = numberFrom(fields.get("x")) orelse 0,
                .z = numberFrom(fields.get("z")) orelse 0,
                .width = numberFrom(fields.get("width")) orelse 0,
                .depth = numberFrom(fields.get("depth")) orelse 0,
            };
            occupant_count += 1;
        }
    }
    var out: [16]abi.Placement = undefined;
    var found: usize = 0;
    const status = abi.goss_session_place_on(
        s,
        &item,
        if (occupant_count == 0) null else &occupants,
        occupant_count,
        &out,
        out.len,
        &found,
    );
    if (status != .ok and status != .again) {
        try w.print("the placement query was refused: {t}", .{status});
        return true;
    }
    if (found == 0) {
        try w.writeAll("nothing submitted can hold it");
        return false;
    }
    for (out[0..@min(found, out.len)], 0..) |p, i| {
        if (i != 0) try w.writeAll("\n");
        try w.print("plane {d} at {d:.2},{d:.2},{d:.2}, {d:.3} of it still free", .{
            p.plane_id, p.position[0], p.position[1], p.position[2], p.free_fraction,
        });
    }
    return false;
}

fn measureBetween(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const from = try floatsArg(arena, arguments, "from") orelse null;
    const to = try floatsArg(arena, arguments, "to") orelse null;
    if (from == null or to == null or from.?.len < 3 or to.?.len < 3) {
        try w.writeAll("measure_between needs two points of three numbers each");
        return true;
    }
    var metres: f32 = 0;
    var sigma: f32 = 0;
    var known: u32 = 0;
    const status = abi.goss_session_measure_between(
        s,
        from.?.ptr,
        floatArg(arguments, "from_accuracy_m") orelse 0,
        to.?.ptr,
        floatArg(arguments, "to_accuracy_m") orelse 0,
        &metres,
        &sigma,
        &known,
    );
    if (status != .ok) {
        try w.print("the measurement was refused: {t}", .{status});
        return true;
    }
    if (known == 0) {
        try w.print("{d:.4} metres, and nobody vouched for an accuracy, so the doubt is unbounded", .{metres});
        return false;
    }
    try w.print("{d:.4} metres, give or take {d:.4}", .{ metres, sigma });
    return false;
}

fn pathAcrossWorld(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const start = try floatsArg(arena, arguments, "start") orelse null;
    const goal = try floatsArg(arena, arguments, "goal") orelse null;
    if (start == null or goal == null or start.?.len < 3 or goal.?.len < 3) {
        try w.writeAll("path_across_world needs a start and a goal of three numbers each");
        return true;
    }
    var points: [256 * 3]f32 = undefined;
    var count: usize = 0;
    // The op takes the two points as arrays of three, which is what it reads.
    const from: *const [3]f32 = start.?[0..3];
    const to: *const [3]f32 = goal.?[0..3];
    const status = abi.goss_session_path_across_world(s, from, to, &points, 256, &count);
    if (status != .ok) {
        try w.writeAll("no route: either no mesh has been submitted, or the ground does not connect those two points");
        return true;
    }
    for (0..@min(count, 256)) |i| {
        if (i != 0) try w.writeAll(" -> ");
        try w.print("{d:.2},{d:.2},{d:.2}", .{ points[i * 3], points[i * 3 + 1], points[i * 3 + 2] });
    }
    return false;
}

fn alignShared(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const s = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    var theirs: [64]abi.SharedLandmark = undefined;
    var count: usize = 0;
    if (arrayArg(arguments, "landmarks")) |items| {
        for (items) |entry| {
            if (count >= theirs.len) break;
            if (entry != .object) continue;
            const fields = entry.object;
            theirs[count] = .{
                .id = @intFromFloat(@max(0, numberFrom(fields.get("id")) orelse 0)),
                .x = numberFrom(fields.get("x")) orelse 0,
                .y = numberFrom(fields.get("y")) orelse 0,
                .z = numberFrom(fields.get("z")) orelse 0,
                .confidence = numberFrom(fields.get("confidence")) orelse 1,
            };
            count += 1;
        }
    }
    if (count == 0) {
        try w.writeAll("align_shared needs the other device's landmarks");
        return true;
    }
    var transform: [16]f32 = undefined;
    var rms: f32 = 0;
    var matched: u32 = 0;
    if (abi.goss_session_align_shared(s, &theirs, count, &transform, &rms, &matched) != .ok) {
        try w.print("no alignment: {d} of the {d} landmarks were recognised here, and three is the minimum that fixes a rigid transform", .{ matched, count });
        return true;
    }
    try w.print("aligned over {d} landmarks at {d:.5}m of residual; the other origin sits at {d:.3},{d:.3},{d:.3} in this one", .{
        matched, rms, transform[12], transform[13], transform[14],
    });
    return false;
}

/// A JSON array argument, for the tools that take a list of objects.
fn arrayArg(arguments: ?std.json.Value, key: []const u8) ?[]std.json.Value {
    const object = objectArgs(arguments) orelse return null;
    const v = object.get(key) orelse return null;
    return if (v == .array) v.array.items else null;
}

/// One number out of a JSON field, whichever way it was written.
fn numberFrom(value: ?std.json.Value) ?f32 {
    const v = value orelse return null;
    return switch (v) {
        .float => @floatCast(v.float),
        .integer => @floatFromInt(v.integer),
        else => null,
    };
}

const identity16: [16]f32 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1 };

/// Whether the session's scope grants a verb, found by the name the engine
/// gives it rather than a bit typed here, so a verb appended upstream is still
/// the right bit. A refusal names the verb, which is what a host can grant.
fn scopeAllows(live: *Live, verb: []const u8, w: *std.Io.Writer) !bool {
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return false;
    };
    var sections: u32 = 0;
    var verbs: u32 = 0;
    if (abi.goss_session_scope(session, &sections, &verbs) != .ok) {
        try w.writeAll("the session would not say its scope");
        return false;
    }
    const count = abi.goss_scope_verb_count();
    var i: u32 = 0;
    while (i < count) : (i += 1) {
        var name_buf: [32]u8 = undefined;
        var len: usize = 0;
        if (abi.goss_scope_verb_name(i, &name_buf, name_buf.len, &len) != .ok) continue;
        if (!std.mem.eql(u8, name_buf[0..@min(len, name_buf.len)], verb)) continue;
        if (verbs & (@as(u32, 1) << @intCast(i)) != 0) return true;
        try w.print("out of scope: this session was not granted {s}", .{verb});
        return false;
    }
    try w.print("this engine has no verb named {s}", .{verb});
    return false;
}

fn listTemplates(live: *Live, w: *std.Io.Writer) !bool {
    const engine = live.engineOrNull() orelse {
        try w.writeAll("no engine on this host");
        return true;
    };
    const count = abi.goss_engine_template_count(engine);
    try w.writeAll("[");
    var i: u32 = 0;
    while (i < count) : (i += 1) {
        var tpl: abi.EditTemplate = .{};
        if (abi.goss_engine_template_at(engine, i, &tpl) != .ok) continue;
        if (i > 0) try w.writeAll(",");
        try w.print("{{\"index\":{d},\"id\":\"{s}\",\"name\":\"{s}\",\"cadence\":[", .{ i, tpl.idSlice(), tpl.nameSlice() });
        for (0..tpl.cadence_len) |c| {
            if (c > 0) try w.writeAll(",");
            try w.print("{d:.2}", .{tpl.cadence[c]});
        }
        try w.print("],\"clips\":[{d},{d}],\"tempo\":[{d:.0},{d:.0}],\"order\":\"{s}\",\"palette\":[", .{ tpl.min_clips, tpl.max_clips, tpl.tempo_min, tpl.tempo_max, if (tpl.order == 1) "build" else "given" });
        for (0..@min(tpl.palette_len, tpl.palette.len)) |k| {
            if (k > 0) try w.writeAll(",");
            try w.print("{d}", .{tpl.palette[k]});
        }
        try w.writeAll("]}");
    }
    try w.writeAll("]");
    return false;
}

fn openEdit(live: *Live, w: *std.Io.Writer) !bool {
    const engine = live.engineOrNull() orelse {
        try w.writeAll("no engine on this host");
        return true;
    };
    if (live.autocut != 0) {
        abi.goss_engine_autocut_close(engine, live.autocut);
        live.autocut = 0;
    }
    var handle: u32 = 0;
    if (abi.goss_engine_autocut_open(engine, &handle) != .ok) {
        try w.writeAll("the engine would not open an edit");
        return true;
    }
    live.autocut = handle;
    live.sounds_offered = 0;
    try w.print("edit open as {d}", .{handle});
    return false;
}

fn editOrNull(live: *Live, w: *std.Io.Writer) !?*abi.Engine {
    const engine = live.engineOrNull() orelse {
        try w.writeAll("no engine on this host");
        return null;
    };
    if (live.autocut == 0) {
        try w.writeAll("no edit is open; call open_edit first");
        return null;
    }
    return engine;
}

/// Reads a PNG the way submit_image does, through the engine's own decoder.
fn decodePng(arena: std.mem.Allocator, live: *Live, path: []const u8, w: *std.Io.Writer) !?struct { rgba: []u8, width: u32, height: u32 } {
    const bytes = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(256 << 20)) catch {
        try w.print("cannot read {s}", .{path});
        return null;
    };
    var width: u32 = 0;
    var height: u32 = 0;
    var needed: usize = 0;
    _ = abi.goss_engine_decode_png(bytes.ptr, bytes.len, null, 0, &width, &height, &needed);
    if (needed == 0) {
        try w.print("{s} is not a png the engine can read", .{path});
        return null;
    }
    const rgba = try arena.alloc(u8, needed);
    if (abi.goss_engine_decode_png(bytes.ptr, bytes.len, rgba.ptr, rgba.len, &width, &height, &needed) != .ok) {
        try w.print("{s} would not decode", .{path});
        return null;
    }
    return .{ .rgba = rgba, .width = width, .height = height };
}

fn addPhoto(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("add_photo needs a path");
        return true;
    };
    const image = (try decodePng(arena, live, path, w)) orelse return true;
    var item: u32 = 0;
    if (abi.goss_engine_autocut_add_photo(engine, live.autocut, image.rgba.ptr, image.width, image.height, &item) != .ok) {
        try w.print("the edit refused {s}", .{path});
        return true;
    }
    var measured: abi.AutoCutItem = .{};
    _ = abi.goss_engine_autocut_item_at(engine, live.autocut, item, &measured);
    try w.print("item {d}: score {d:.3}, focus ({d:.2}, {d:.2}), energy {d:.2}, warmth {d:.2}", .{ item, measured.score, measured.focus_x, measured.focus_y, measured.look.energy, measured.look.warmth });
    return false;
}

/// How often a clip is sampled into the edit, and the most frames one takes.
const clip_step_us: i64 = 100_000;
const clip_max_frames: usize = 600;

fn addClip(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    if (!try scopeAllows(live, "open_clip", w)) return true;
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("add_clip needs a path");
        return true;
    };
    // The file is named before the renderer is asked for: a missing file is
    // the answer a model can act on, whatever host it is running on.
    var clip: u32 = 0;
    const opened = abi.goss_session_open_clip(session, path.ptr, path.len, &clip);
    if (opened != .ok) {
        try w.print("cannot open {s}: {s}", .{ path, @tagName(opened) });
        return true;
    }
    defer _ = abi.goss_session_close_clip(session, clip);
    if (!live.renderer_up) {
        try w.writeAll("no renderer on this host, which a clip needs to decode through");
        return true;
    }
    var info: abi.ClipInfo = undefined;
    if (abi.goss_session_clip_info(session, clip, &info) != .ok or info.duration_us <= 0) {
        try w.print("{s} opened but reports no duration", .{path});
        return true;
    }
    var item: u32 = 0;
    if (abi.goss_engine_autocut_add_clip(engine, live.autocut, &item) != .ok) {
        try w.writeAll("the edit would not take a clip");
        return true;
    }
    var fed: usize = 0;
    var ts: i64 = 0;
    var frame: []u8 = &.{};
    while (ts < info.duration_us and fed < clip_max_frames) : (ts += clip_step_us) {
        if (abi.goss_session_clip_submit_frame(session, clip, ts) != .ok) break;
        if (abi.goss_engine_render_frame(engine, session) != .ok) break;
        var width: u32 = 0;
        var height: u32 = 0;
        // The first read learns the capture's own size, which is the only size
        // the readback writes.
        if (frame.len == 0) {
            var probe: [4]u8 = undefined;
            _ = abi.goss_engine_capture_frame(engine, session, &probe, probe.len, &width, &height);
            if (width == 0 or height == 0) break;
            frame = try arena.alloc(u8, @as(usize, width) * height * 4);
        }
        if (abi.goss_engine_capture_frame(engine, session, frame.ptr, frame.len, &width, &height) != .ok) break;
        if (abi.goss_engine_autocut_clip_frame(engine, live.autocut, item, frame.ptr, width, height, ts) != .ok) break;
        fed += 1;
    }
    if (fed == 0) {
        try w.print("{s} opened but no frame came back through the renderer", .{path});
        return true;
    }
    var shots: u32 = 0;
    _ = abi.goss_engine_autocut_shot_count(engine, live.autocut, item, &shots);
    try w.print("item {d}: {d} frames read over {d} ms, {d} shots", .{ item, fed, @divTrunc(info.duration_us, 1000), shots });
    return false;
}

fn offerSound(live: *Live, engine: *abi.Engine, samples: []const f32, frame_count: u32, sample_rate: u32, channels: u32, w: *std.Io.Writer) !bool {
    live.sounds_offered += 1;
    var index: u32 = 0;
    if (abi.goss_engine_autocut_add_sound(engine, live.autocut, live.sounds_offered, samples.ptr, frame_count, sample_rate, channels, &index) != .ok) {
        try w.writeAll("the edit would not take the track");
        return true;
    }
    var sound: abi.AutoCutSound = .{};
    _ = abi.goss_engine_autocut_sound_at(engine, live.autocut, index, &sound);
    try w.print("track {d} offered as id {d}: {d:.1} bpm at confidence {d:.2}, energy {d:.2}, {d} ms long", .{ index, sound.id, sound.grid.tempo_bpm, sound.grid.confidence, sound.look.energy, @divTrunc(sound.grid.duration_us, 1000) });
    return false;
}

fn addSound(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("add_sound needs a path");
        return true;
    };
    const bytes = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(512 << 20)) catch {
        try w.print("cannot read {s}", .{path});
        return true;
    };
    const decoded = wav.decode(arena, bytes) catch |err| {
        try w.print("{s} is not a wave this engine reads: {t}", .{ path, err });
        return true;
    };
    return offerSound(live, engine, decoded.samples, decoded.frame_count, decoded.sample_rate, decoded.channels, w);
}

fn generateSound(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    const prompt = stringArg(arguments, "prompt") orelse {
        try w.writeAll("generate_sound needs a prompt");
        return true;
    };
    const bars: u32 = @intCast(std.math.clamp(intArg(arguments, "bars") orelse 0, 0, 64));
    const cap: usize = 32 << 20;
    const buf = try arena.alloc(u8, cap);
    var written: usize = 0;
    if (abi.goss_engine_generate_song(engine, prompt.ptr, prompt.len, 48000, 7, bars, buf.ptr, cap, &written) != .ok) {
        try w.writeAll("the engine would not compose that");
        return true;
    }
    const decoded = wav.decode(arena, buf[0..written]) catch {
        try w.writeAll("the composed track did not read back");
        return true;
    };
    return offerSound(live, engine, decoded.samples, decoded.frame_count, decoded.sample_rate, decoded.channels, w);
}

fn planEdit(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    const template = stringArg(arguments, "template") orelse "";
    // Both arrive as whatever a client typed, so they are held to the range a
    // u32 carries rather than cast and trusted.
    const sound: u32 = if (intArg(arguments, "sound")) |v| (if (v >= 0) @intCast(@min(v, 0xFFFF_FFFE)) else 0xFFFF_FFFF) else 0xFFFF_FFFF;
    const seed: u32 = @intCast(std.math.clamp(intArg(arguments, "seed") orelse 0, 0, std.math.maxInt(u32)));
    var plan: abi.AutoCutPlan = .{};
    const status = abi.goss_engine_autocut_plan(engine, live.autocut, template.ptr, template.len, sound, seed, &plan);
    if (status != .ok) {
        try w.print("the engine would not plan: {s}", .{@tagName(status)});
        return true;
    }
    try w.print("{{\"cut_count\":{d},\"tempo_bpm\":{d:.1},\"sound_id\":{d},\"sound_start_us\":{d},\"duration_us\":{d},\"match\":{d:.2}}}", .{ plan.cut_count, plan.tempo_bpm, plan.sound_id, plan.sound_start_us, plan.duration_us, plan.match });
    return false;
}

fn readCuts(live: *Live, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    try w.writeAll("[");
    var i: u32 = 0;
    while (true) : (i += 1) {
        var cut: abi.AutoCutCut = .{};
        if (abi.goss_engine_autocut_cut_at(engine, live.autocut, i, &cut) != .ok) break;
        if (i > 0) try w.writeAll(",");
        try w.print("{{\"item\":{d},\"start_us\":{d},\"end_us\":{d},\"source_in_us\":{d},\"source_out_us\":{d},\"transition\":{d},\"transition_us\":{d},\"speed\":{d:.2},\"speed_in\":{d:.2},\"speed_out\":{d:.2},\"exposure\":{d:.3},\"white_balance\":{d:.3},\"gain\":{d:.2},\"from\":[{d:.3},{d:.3},{d:.3},{d:.3}],\"to\":[{d:.3},{d:.3},{d:.3},{d:.3}],\"via\":[", .{ cut.item, cut.start_us, cut.end_us, cut.source_in_us, cut.source_out_us, cut.transition, cut.transition_us, cut.speed, cut.speed_in, cut.speed_out, cut.exposure, cut.white_balance, cut.gain, cut.from_rect[0], cut.from_rect[1], cut.from_rect[2], cut.from_rect[3], cut.to_rect[0], cut.to_rect[1], cut.to_rect[2], cut.to_rect[3] });
        const waypoints = @min(cut.via_count, cut.via_rect.len);
        for (cut.via_rect[0..waypoints], 0..) |r, k| {
            if (k > 0) try w.writeAll(",");
            try w.print("[{d:.3},{d:.3},{d:.3},{d:.3}]", .{ r[0], r[1], r[2], r[3] });
        }
        try w.writeAll("]}");
    }
    try w.writeAll("]");
    return false;
}

/// What the plan placed, on the reel's own clock. A host draws these; the
/// engine decided only which cut carries each span and where it lands.
fn exportTimeline(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    const prefix = stringArg(arguments, "source_prefix") orelse "item";
    var needed: usize = 0;
    var losses: u32 = 0;
    if (abi.goss_engine_autocut_to_otio(engine, live.autocut, prefix.ptr, prefix.len, null, 0, &needed, &losses) != .ok) {
        try w.writeAll("the engine would not write the timeline");
        return true;
    }
    const document = try arena.alloc(u8, needed);
    if (abi.goss_engine_autocut_to_otio(engine, live.autocut, prefix.ptr, prefix.len, document.ptr, document.len, &needed, &losses) != .ok) {
        try w.writeAll("the engine would not write the timeline");
        return true;
    }
    try w.print("{{\"losses\":{d},\"document\":", .{losses});
    try std.json.Stringify.value(document, .{}, w);
    try w.writeAll("}");
    return false;
}

fn exportCaptions(arena: std.mem.Allocator, live: *Live, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    var needed: usize = 0;
    if (abi.goss_engine_autocut_to_vtt(engine, live.autocut, null, 0, &needed) != .ok) {
        try w.writeAll("the engine would not write the captions");
        return true;
    }
    const vtt = try arena.alloc(u8, needed);
    if (abi.goss_engine_autocut_to_vtt(engine, live.autocut, vtt.ptr, vtt.len, &needed) != .ok) {
        try w.writeAll("the engine would not write the captions");
        return true;
    }
    try std.json.Stringify.value(vtt, .{}, w);
    return false;
}

fn frameAt(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    const value = intArg(arguments, "value") orelse 0;
    const rate = intArg(arguments, "rate") orelse 1_000_000;
    var frame: abi.AutoCutFrame = .{};
    if (abi.goss_engine_autocut_frame_at(engine, live.autocut, value, rate, &frame) != .ok) {
        try w.writeAll("the engine would not read the reel at that time");
        return true;
    }
    try w.print(
        "{{\"transition\":{d},\"progress\":{d:.4},\"from\":",
        .{ frame.transition, frame.progress },
    );
    if (frame.from_valid != 0) {
        try w.print("{{\"item\":{d},\"cut\":{d},\"source_us\":{d},\"speed\":{d:.4}}}", .{ frame.from_item, frame.from_cut, frame.from_source_us, frame.from_speed });
    } else try w.writeAll("null");
    try w.writeAll(",\"to\":");
    if (frame.to_valid != 0) {
        try w.print("{{\"item\":{d},\"cut\":{d},\"source_us\":{d},\"speed\":{d:.4}}}", .{ frame.to_item, frame.to_cut, frame.to_source_us, frame.to_speed });
    } else try w.writeAll("null");
    try w.writeAll("}");
    return false;
}

fn exportWalk(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    const numerator = intArg(arguments, "rate_numerator") orelse 30;
    const denominator = intArg(arguments, "rate_denominator") orelse 1;
    const sample_rate = intArg(arguments, "sample_rate") orelse 48_000;
    var walk: abi.ExportWalk = .{};
    if (abi.goss_engine_autocut_export_walk(engine, live.autocut, numerator, denominator, sample_rate, &walk) != .ok) {
        try w.writeAll("the engine would not plan that export");
        return true;
    }
    try w.print("{{\"frames\":{d},\"samples\":{d},\"duration_value\":{d},\"duration_rate\":{d},\"rate_numerator\":{d},\"rate_denominator\":{d}}}", .{
        walk.frames,
        walk.samples,
        walk.duration_value,
        walk.duration_rate,
        walk.rate_numerator,
        walk.rate_denominator,
    });
    return false;
}

fn readCaptions(live: *Live, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    var count: u32 = 0;
    if (abi.goss_engine_autocut_captions(engine, live.autocut, null, 0, &count) != .ok) {
        try w.writeAll("the engine would not read its captions");
        return true;
    }
    var spans: [32]abi.AutoCutCaptionSpan = @splat(.{});
    var held: u32 = 0;
    if (abi.goss_engine_autocut_captions(engine, live.autocut, &spans, spans.len, &held) != .ok) {
        try w.writeAll("the engine would not read its captions");
        return true;
    }
    try w.writeAll("[");
    const drawn = @min(@min(count, held), spans.len);
    for (spans[0..drawn], 0..) |span, i| {
        if (i > 0) try w.writeAll(",");
        try w.print("{{\"cut\":{d},\"start_us\":{d},\"end_us\":{d},\"confidence\":{d:.2},\"clipped\":{},\"language\":\"{s}\",\"text\":\"{s}\"}}", .{
            span.cut,
            span.start_us,
            span.end_us,
            span.confidence,
            span.clipped != 0,
            span.language[0..@min(span.language_len, span.language.len)],
            span.text[0..@min(span.text_len, span.text.len)],
        });
    }
    try w.writeAll("]");
    return false;
}

fn closeEdit(live: *Live, w: *std.Io.Writer) !bool {
    const engine = (try editOrNull(live, w)) orelse return true;
    abi.goss_engine_autocut_close(engine, live.autocut);
    live.autocut = 0;
    try w.writeAll("edit closed");
    return false;
}

fn activateLens(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    if (!try scopeAllows(live, "activate_lens", w)) return true;
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const path = stringArg(arguments, "path") orelse {
        try w.writeAll("activate_lens needs a path");
        return true;
    };
    var status: abi.Status = undefined;
    if (std.mem.endsWith(u8, path, ".json")) {
        const json = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(16 << 20)) catch {
            try w.print("cannot read {s}", .{path});
            return true;
        };
        status = abi.goss_session_activate_lens(session, json.ptr, json.len);
    } else {
        status = abi.goss_session_activate_lens_from_directory(session, path.ptr, path.len);
    }
    if (status == .ok) {
        try w.print("{s} activated, every node ready", .{path});
        return false;
    }
    try w.print("{s} answered {s}", .{ path, @tagName(status) });
    return status != .lens_node_failed;
}

fn setInfo(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    if (!try scopeAllows(live, "activate_lens", w)) return true;
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const key = stringArg(arguments, "key") orelse {
        try w.writeAll("set_info needs a key");
        return true;
    };
    const value = stringArg(arguments, "value") orelse {
        try w.writeAll("set_info needs a value");
        return true;
    };
    const status = abi.goss_session_set_info(session, key.ptr, key.len, value.ptr, value.len);
    if (status != .ok) {
        try w.print("the session refused {s}: {s}", .{ key, @tagName(status) });
        return true;
    }
    try w.print("{s} set to {s}; a parameter naming it as its info_source reads it on the next tick", .{ key, value });
    return false;
}

fn readParameter(live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const name = stringArg(arguments, "name") orelse {
        try w.writeAll("read_parameter needs a name");
        return true;
    };
    var value: f32 = 0;
    const status = abi.goss_session_parameter_value(session, name.ptr, name.len, &value);
    if (status != .ok) {
        try w.print("no parameter named {s} on the active lens: {s}", .{ name, @tagName(status) });
        return true;
    }
    try w.print("{s} = {d:.4}", .{ name, value });
    return false;
}

fn enableTracking(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    if (!try scopeAllows(live, "enable_tracking", w)) return true;
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const which = stringArg(arguments, "which") orelse {
        try w.writeAll("enable_tracking needs which: face, hands or body");
        return true;
    };
    const path: []const u8 = if (std.mem.eql(u8, which, "face"))
        ".models/face_landmarker.task"
    else if (std.mem.eql(u8, which, "hands"))
        ".models/hand_landmarker.task"
    else if (std.mem.eql(u8, which, "body"))
        ".models/pose_landmarker_full.task"
    else {
        try w.print("no tracker called {s}; this engine has face, hands and body", .{which});
        return true;
    };
    const bytes = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(64 << 20)) catch {
        try w.print("cannot read {s}; run zig build fetch-models", .{path});
        return true;
    };
    const status = if (std.mem.eql(u8, which, "face"))
        abi.goss_session_enable_face_tracking(session, bytes.ptr, bytes.len, 2)
    else if (std.mem.eql(u8, which, "hands"))
        abi.goss_session_enable_hand_tracking(session, bytes.ptr, bytes.len, 2)
    else
        abi.goss_session_enable_pose_tracking(session, bytes.ptr, bytes.len, 2);
    if (status != .ok) {
        try w.print("{s} tracking refused: {s}", .{ which, @tagName(status) });
        return true;
    }
    try w.print("{s} tracking on; what it finds appears in read_perception", .{which});
    return false;
}

fn stringArg(arguments: ?std.json.Value, key: []const u8) ?[]const u8 {
    const object = objectArgs(arguments) orelse return null;
    const v = object.get(key) orelse return null;
    return if (v == .string) v.string else null;
}

fn intArg(arguments: ?std.json.Value, key: []const u8) ?i64 {
    const object = objectArgs(arguments) orelse return null;
    const v = object.get(key) orelse return null;
    return switch (v) {
        .integer => v.integer,
        .float => @intFromFloat(v.float),
        else => null,
    };
}

fn boolArg(arguments: ?std.json.Value, key: []const u8) ?bool {
    const object = objectArgs(arguments) orelse return null;
    const v = object.get(key) orelse return null;
    return if (v == .bool) v.bool else null;
}

fn assuranceChallengeNamed(name: []const u8) ?u32 {
    const names = [_][]const u8{ "none", "blink", "turn_left", "turn_right", "smile", "nod" };
    for (names, 0..) |n, i| {
        if (std.mem.eql(u8, n, name)) return @intCast(i);
    }
    return null;
}

fn assuranceWord(comptime names: []const []const u8, value: u32) []const u8 {
    return if (value < names.len) names[value] else "unknown";
}

const assurance_phases = [_][]const u8{ "idle", "quality", "challenge", "estimating", "done" };
const assurance_challenges = [_][]const u8{ "none", "blink", "turn_left", "turn_right", "smile", "nod" };
const assurance_outcomes = [_][]const u8{ "inconclusive", "pass", "fail" };
const assurance_reasons = [_][]const u8{ "none", "challenges_met", "still_picture", "timed_out", "spoof_score", "face_lost", "not_asked", "subject_changed", "no_passive_evidence", "passive_scores" };
const assurance_quality_names = [_][]const u8{ "no_face", "many_faces", "too_small", "too_blurry", "too_dark", "too_bright", "turned_away" };

/// The categories the engine can report, read off the engine rather than
/// typed into the server, so a category added to the taxonomy appears here
/// with no second list to update.
fn readSafetyTaxonomy(w: *std.Io.Writer) !bool {
    const modalities = [_][]const u8{ "visual", "audio", "text", "temporal" };
    const senses = [_][]const u8{ "finding", "context", "quality" };
    try w.print("{{\"version\":{d},\"categories\":[", .{abi.goss_safety_taxonomy_version()});
    var index: u32 = 0;
    while (index < abi.goss_safety_category_count()) : (index += 1) {
        var id: u32 = 0;
        var modality: u32 = 0;
        var sense: u32 = 0;
        var name_buf: [64]u8 = undefined;
        var len: usize = 0;
        if (abi.goss_safety_category_at(index, &id, &modality, &sense, &name_buf, name_buf.len, &len) != .ok) continue;
        if (index > 0) try w.writeAll(",");
        try w.print("{{\"id\":{d},\"name\":\"{s}\",\"modality\":\"{s}\",\"sense\":\"{s}\"}}", .{
            id,
            name_buf[0..@min(len, name_buf.len)],
            if (modality < modalities.len) modalities[modality] else "unknown",
            if (sense < senses.len) senses[sense] else "unknown",
        });
    }
    try w.writeAll("]}");
    return false;
}

/// Folds a text and reports what a pattern can say about it. An agent is the
/// consumer most likely to over-trust a number, so every reading says raw.
fn analyseText(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const said = stringArg(arguments, "text") orelse {
        try w.writeAll("analyse_text needs text");
        return true;
    };
    if (said.len == 0) {
        try w.writeAll("analyse_text needs text that is not empty");
        return true;
    }
    _ = arena;
    var config: abi.SafetyConfig = .{ .threshold = 0.05, .enter = 1, .leave = 2, .decay_over = 8 };
    if (abi.goss_session_safety_begin(session, &config) != .ok) {
        try w.writeAll("this session may not classify");
        return true;
    }
    if (abi.goss_session_safety_submit_text(session, said.ptr, said.len, 0) != .ok) {
        _ = abi.goss_session_safety_end(session);
        try w.writeAll("the text could not be read");
        return true;
    }
    var verdicts: [16]abi.SafetyVerdict = undefined;
    var count: u32 = 0;
    _ = abi.goss_session_safety_verdicts(session, &verdicts, verdicts.len, &count);
    try writeFindings(w, verdicts[0..@min(count, verdicts.len)]);
    _ = abi.goss_session_safety_end(session);
    return false;
}

/// One shape for every answer that reports findings, so an agent reading two
/// of them does not have to learn two layouts.
fn writeFindings(w: *std.Io.Writer, verdicts: []const abi.SafetyVerdict) !void {
    const presence = [_][]const u8{ "absent", "rising", "present", "falling" };
    try w.writeAll("{\"findings\":[");
    for (verdicts, 0..) |v, i| {
        if (i > 0) try w.writeAll(",");
        var name_buf: [64]u8 = undefined;
        var name: []const u8 = "unknown";
        var index: u32 = 0;
        while (index < abi.goss_safety_category_count()) : (index += 1) {
            var id: u32 = 0;
            var len: usize = 0;
            if (abi.goss_safety_category_at(index, &id, null, null, &name_buf, name_buf.len, &len) != .ok) continue;
            if (id == v.category) {
                name = name_buf[0..@min(len, name_buf.len)];
                break;
            }
        }
        try w.print("{{\"category\":\"{s}\",\"presence\":\"{s}\",\"mean\":{d:.4},\"peak\":{d:.4},\"readings\":{d},\"calibration\":\"{s}\"}}", .{
            name,
            if (v.presence < presence.len) presence[v.presence] else "unknown",
            v.mean,
            v.peak,
            v.readings,
            if (v.calibration == 1) "calibrated" else "raw",
        });
    }
    try w.writeAll("]}");
}

/// The folded form of a text, so a caller judges the sentence the engine would
/// read rather than the one somebody obfuscated.
fn normaliseTextTool(arena: std.mem.Allocator, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const said = stringArg(arguments, "text") orelse {
        try w.writeAll("normalise_text needs text");
        return true;
    };
    if (said.len == 0) {
        try w.writeAll("normalise_text needs text that is not empty");
        return true;
    }
    const buffer = try arena.alloc(u8, said.len);
    var wrote: usize = 0;
    if (abi.goss_safety_normalise_text(said.ptr, said.len, buffer.ptr, buffer.len, &wrote) != .ok) {
        try w.writeAll("the text could not be folded");
        return true;
    }
    try w.print("{{\"folded\":\"", .{});
    for (buffer[0..wrote]) |c| {
        if (c == '"' or c == '\\') try w.writeByte('\\');
        try w.writeByte(c);
    }
    try w.writeAll("\"}");
    return false;
}

/// What the open run holds now, in the same shape analyse_text answers in.
fn readSafetyFindings(live: *Live, w: *std.Io.Writer) !bool {
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    var verdicts: [32]abi.SafetyVerdict = undefined;
    var count: u32 = 0;
    if (abi.goss_session_safety_verdicts(session, &verdicts, verdicts.len, &count) != .ok) {
        try w.writeAll("no content analysis is open on this session");
        return true;
    }
    try writeFindings(w, verdicts[0..@min(count, verdicts.len)]);
    return false;
}

/// Whether a category's reading may call itself calibrated. Nothing is, in
/// this build, and an agent asking is told so rather than left to assume.
fn readSafetyCalibration(arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const category = intArg(arguments, "category") orelse {
        try w.writeAll("read_safety_calibration needs a category number");
        return true;
    };
    if (category <= 0 or category > std.math.maxInt(u16)) {
        try w.writeAll("that is not a category this engine knows");
        return true;
    }
    const language = stringArg(arguments, "language") orelse "";
    var recall: f32 = 0;
    var false_positive: f32 = 0;
    const status = abi.goss_safety_calibrated(@intCast(category), language.ptr, language.len, &recall, &false_positive);
    if (status == .invalid_argument) {
        try w.writeAll("that is not a category this engine knows");
        return true;
    }
    if (status != .ok) {
        try w.print("{{\"calibrated\":false,\"why\":\"no measurement exists for this category, so the reading is raw and orders observations rather than stating a probability\"}}", .{});
        return false;
    }
    try w.print("{{\"calibrated\":true,\"recall\":{d:.4},\"false_positive\":{d:.4}}}", .{ recall, false_positive });
    return false;
}

fn beginAssurance(arena: std.mem.Allocator, live: *Live, arguments: ?std.json.Value, w: *std.Io.Writer) !bool {
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    const object = objectArgs(arguments) orelse {
        try w.writeAll("begin_assurance needs thresholds, ages in years");
        return true;
    };
    var config: abi.AssuranceConfig = .{};
    const thresholds = object.get("thresholds") orelse {
        try w.writeAll("begin_assurance needs thresholds, ages in years");
        return true;
    };
    if (thresholds != .array) {
        try w.writeAll("thresholds must be a list of ages in years");
        return true;
    }
    for (thresholds.array.items) |v| {
        if (config.threshold_count >= config.thresholds.len) break;
        const years: f64 = switch (v) {
            .float => |f| f,
            .integer => |i| @floatFromInt(i),
            else => continue,
        };
        if (!(years >= 0 and years <= 150)) continue;
        config.thresholds[config.threshold_count] = @floatCast(years);
        config.threshold_count += 1;
    }
    if (object.get("challenges")) |list| {
        if (list == .array) {
            for (list.array.items) |v| {
                if (v != .string or config.challenge_count >= config.challenges.len) continue;
                const which = assuranceChallengeNamed(v.string) orelse {
                    try w.print("no challenge called {s}; the engine asks for blink, turn_left, turn_right, smile or nod", .{v.string});
                    return true;
                };
                if (which == 0) continue;
                config.challenges[config.challenge_count] = which;
                config.challenge_count += 1;
            }
        }
    }
    if (intArg(arguments, "window")) |n| config.window = @intCast(std.math.clamp(n, 1, 32));
    // Strict is what a host acting on the answer asks for: the passive model's
    // own readings, enough of them, and enough age readings behind a threshold.
    if (boolArg(arguments, "strict") orelse false) {
        config.require_passive = 1;
        config.min_live_scores = 3;
        config.min_estimates = 2;
    }
    const status = abi.goss_session_assurance_begin(session, &config);
    if (status != .ok) {
        try w.print("assurance refused: {s}", .{@tagName(status)});
        return true;
    }
    if (boolArg(arguments, "with_model") orelse false) {
        const path = ".models/age_googlenet.onnx";
        const bytes = std.Io.Dir.cwd().readFileAlloc(live.io, path, arena, .limited(64 << 20)) catch {
            try w.print("cannot read {s}; run zig build fetch-models", .{path});
            return true;
        };
        var binding: abi.AssuranceModel = .{};
        if (abi.goss_assurance_age_binding(&binding) != .ok) {
            try w.writeAll("the engine would not say how its age model is read");
            return true;
        }
        const attached = abi.goss_session_assurance_attach_model(session, 0, bytes.ptr, bytes.len, &binding);
        if (attached != .ok) {
            try w.print("age model refused: {s}", .{@tagName(attached)});
            return true;
        }
        const live_path = ".models/minifasnet_v2.onnx";
        const live_bytes = std.Io.Dir.cwd().readFileAlloc(live.io, live_path, arena, .limited(16 << 20)) catch {
            try w.print("cannot read {s}; run zig build fetch-models", .{live_path});
            return true;
        };
        var live_binding: abi.AssuranceModel = .{};
        if (abi.goss_assurance_liveness_binding(&live_binding) != .ok) {
            try w.writeAll("the engine would not say how its liveness model is read");
            return true;
        }
        const live_attached = abi.goss_session_assurance_attach_model(session, 1, live_bytes.ptr, live_bytes.len, &live_binding);
        if (live_attached != .ok) {
            try w.print("liveness model refused: {s}", .{@tagName(live_attached)});
            return true;
        }
        try w.writeAll("assurance begun with the age and liveness models attached; read_assurance says what to prompt for");
        return false;
    }
    try w.writeAll("assurance begun; read_assurance says what to prompt for");
    return false;
}

fn readAssurance(live: *Live, w: *std.Io.Writer) !bool {
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    var state: abi.AssuranceState = .{};
    if (abi.goss_session_assurance_state(session, &state) != .ok) {
        try w.writeAll("no assurance run; begin_assurance starts one");
        return true;
    }
    var result: abi.AssuranceResult = .{};
    _ = abi.goss_session_assurance_result(session, &result);
    try w.print("{{\"phase\":\"{s}\",\"challenge\":\"{s}\",\"quality\":[", .{ assuranceWord(&assurance_phases, state.phase), assuranceWord(&assurance_challenges, state.challenge) });
    var first = true;
    for (assurance_quality_names, 0..) |name, bit| {
        if (state.quality & (@as(u32, 1) << @intCast(bit)) == 0) continue;
        if (!first) try w.writeAll(",");
        first = false;
        try w.print("\"{s}\"", .{name});
    }
    try w.writeAll("],\"outcomes\":[");
    for (0..@min(result.threshold_count, result.outcomes.len)) |i| {
        if (i > 0) try w.writeAll(",");
        try w.print("{{\"threshold\":{d:.1},\"outcome\":\"{s}\"}}", .{ result.thresholds[i], assuranceWord(&assurance_outcomes, result.outcomes[i]) });
    }
    try w.writeAll("],");
    if (result.has_estimate != 0) {
        try w.print("\"estimate_years\":{d:.1},", .{result.estimate_years});
    } else {
        try w.writeAll("\"estimate_years\":null,");
    }
    try w.print("\"margin_years\":{d:.1},\"liveness\":\"{s}\",\"reason\":\"{s}\",\"frames\":{d},\"estimates\":{d},\"live_scores\":{d},\"live_low\":{d},\"final\":{s},\"probabilities\":[", .{ result.margin_years, assuranceWord(&assurance_outcomes, result.liveness), assuranceWord(&assurance_reasons, result.reason), result.frames, result.estimate_count, result.live_scores, result.live_low, if (result.final != 0) "true" else "false" });
    for (0..@min(result.threshold_count, result.probabilities.len)) |i| {
        if (i > 0) try w.writeAll(",");
        try w.print("{d:.3}", .{result.probabilities[i]});
    }
    try w.print("],\"age_model\":\"{x:0>16}\",\"liveness_model\":\"{x:0>16}\"}}", .{ result.age_model_digest, result.live_model_digest });
    return false;
}

fn endAssurance(live: *Live, w: *std.Io.Writer) !bool {
    const session = live.sessionOrNull() orelse {
        try w.writeAll("no session on this host");
        return true;
    };
    _ = abi.goss_session_assurance_end(session);
    try w.writeAll("assurance ended; nothing about the face was kept");
    return false;
}

fn floatArg(arguments: ?std.json.Value, key: []const u8) ?f32 {
    const object = objectArgs(arguments) orelse return null;
    const v = object.get(key) orelse return null;
    return switch (v) {
        .float => @floatCast(v.float),
        .integer => @floatFromInt(v.integer),
        else => null,
    };
}

fn floatsArg(arena: std.mem.Allocator, arguments: ?std.json.Value, key: []const u8) !?[]f32 {
    const object = objectArgs(arguments) orelse return null;
    const v = object.get(key) orelse return null;
    if (v != .array) return null;
    const out = try arena.alloc(f32, v.array.items.len);
    for (v.array.items, 0..) |item, i| {
        out[i] = switch (item) {
            .float => @floatCast(item.float),
            .integer => @floatFromInt(item.integer),
            else => 0,
        };
    }
    return out;
}

fn objectArgs(arguments: ?std.json.Value) ?std.json.ObjectMap {
    const args = arguments orelse return null;
    return if (args == .object) args.object else null;
}

/// Reads just the three things this server acts on. A full parse is not needed
/// to route a message, and a smaller reader is a smaller surface for a client
/// that sends something strange.
fn parse(arena: std.mem.Allocator, text: []const u8) !Request {
    const parsed = try std.json.parseFromSlice(std.json.Value, arena, text, .{});
    const root = parsed.value;
    if (root != .object) return error.BadMessage;
    const method = root.object.get("method") orelse return error.BadMessage;
    if (method != .string) return error.BadMessage;

    var id: ?i64 = null;
    if (root.object.get("id")) |v| {
        if (v == .integer) id = v.integer;
    }
    var tool_name: ?[]const u8 = null;
    var arguments: ?std.json.Value = null;
    if (root.object.get("params")) |params| {
        if (params == .object) {
            if (params.object.get("name")) |n| {
                if (n == .string) tool_name = n.string;
            }
            arguments = params.object.get("arguments");
        }
    }
    return .{ .method = method.string, .id = id, .tool_name = tool_name, .arguments = arguments };
}

fn writeInitialize(w: *std.Io.Writer) !void {
    try server.writeServerInfo(w, abi.abi_major, abi.abi_minor);
}

fn writeEmpty(w: *std.Io.Writer) !void {
    try w.writeAll("{}");
}

fn writeEmptyResources(w: *std.Io.Writer) !void {
    try w.writeAll("{\"resources\":[]}");
}

fn respondRaw(w: *std.Io.Writer, id: ?i64, body: *const fn (*std.Io.Writer) anyerror!void) !void {
    try w.print("{{\"jsonrpc\":\"2.0\",\"id\":{d},\"result\":", .{id orelse 0});
    try body(w);
    try w.writeAll("}\n");
    try w.flush();
}

fn respondError(w: *std.Io.Writer, id: ?i64, code: i32, message: []const u8) !void {
    try w.print("{{\"jsonrpc\":\"2.0\",\"id\":{d},\"error\":", .{id orelse 0});
    try server.writeError(w, code, message);
    try w.writeAll("}\n");
    try w.flush();
}
