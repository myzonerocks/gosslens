//! The MCP protocol surface: the tool list, the server info, and the result and
//! error shapes a client reads. The stdio loop lives in main.zig; these shapes
//! are here so they are testable without a process.

const std = @import("std");

pub const protocol_version = "2025-06-18";
pub const server_name = "gosslens";

/// One callable thing, with the schema a client needs to call it. The schema is
/// written out rather than derived, because a client reads it before it has ever
/// run the tool and a wrong schema is a tool nobody can use.
const Tool = struct {
    name: []const u8,
    description: []const u8,
    /// The JSON schema of the arguments, as a literal.
    schema: []const u8,
};

const tools = [_]Tool{
    .{
        .name = "open_clip",
        .description = "Open a video file as a source of frames. The graph cannot tell a clip from a camera, so everything else here works on it.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string","description":"Path to the video file."}},"required":["path"]}
        ,
    },
    .{
        .name = "open_screen",
        .description = "Open a display or a window as a source. Where the platform has not granted permission this answers that no surface is available, rather than an error; the host prompts.",
        .schema =
        \\{"type":"object","properties":{"surface_id":{"type":"integer","description":"From the engine's surface list; omit for the first display."},"scale":{"type":"number","description":"Zero takes the surface's own scale."}}}
        ,
    },
    .{
        .name = "screen_point",
        .description = "Where a normalized point lands on the captured surface: its logical points, its backing pixels, and the desktop. The scale factor is the difference between pressing a button and pressing what sits at half its place.",
        .schema =
        \\{"type":"object","properties":{"screen":{"type":"integer"},"x":{"type":"number"},"y":{"type":"number"}},"required":["screen","x","y"]}
        ,
    },
    .{
        .name = "read_perception",
        .description = "What the engine currently sees, as one record: the frame's geometry and timing, the faces, hands and bodies it found, what the frame says, and the engine's own state.",
        .schema =
        \\{"type":"object","properties":{"sections":{"type":"array","items":{"type":"string"},"description":"Which sections to read; omit for everything in scope."}}}
        ,
    },
    .{
        .name = "read_text",
        .description = "What the frame says: every recognised region with its quadrilateral, its confidence and a track id that survives a frame.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "annotate",
        .description = "Draw back into the frame. An annotation is addressed by id, so moving one every frame leaks nothing, and carries a lifetime because the failure mode of an overlay is annotations nobody removed.",
        .schema =
        \\{"type":"object","properties":{"id":{"type":"integer"},"kind":{"type":"integer","description":"1 box, 2 label, 3 point, 4 arrow, 5 path, 6 highlight, 7 mask overlay, 8 image, 9 meter. These are the engine's own numbers; this said 0 box and was off by one."},"rect":{"type":"array","items":{"type":"number"},"minItems":4,"maxItems":4,"description":"Normalized left, top, width, height."},"text":{"type":"string"}},"required":["id","kind"]}
        ,
    },
    .{
        .name = "remember",
        .description = "Put an embedding into the memory plane under an id. The same id replaces rather than duplicating.",
        .schema =
        \\{"type":"object","properties":{"id":{"type":"integer"},"embedding":{"type":"array","items":{"type":"number"}}},"required":["id","embedding"]}
        ,
    },
    .{
        .name = "search_memory",
        .description = "The nearest remembered embeddings to a query, fewer than asked on a smaller memory rather than padded.",
        .schema =
        \\{"type":"object","properties":{"embedding":{"type":"array","items":{"type":"number"}},"k":{"type":"integer","default":8}},"required":["embedding"]}
        ,
    },
    .{
        .name = "open_screen",
        .description = "Open a shared screen or window as a source of frames. Answers the surface's logical size and scale, which is what turns a point in the frame into a point on the desktop.",
        .schema =
        \\{"type":"object","properties":{"surface_id":{"type":"integer","description":"A surface the host has granted; omit for the first one."}}}
        ,
    },
    .{
        .name = "screen_point",
        .description = "Where a point in the frame lands on the screen: in the surface's logical coordinates, in its pixels, and on the desktop.",
        .schema =
        \\{"type":"object","properties":{"screen":{"type":"integer","default":0},"x":{"type":"number"},"y":{"type":"number"}},"required":["x","y"]}
        ,
    },
    .{
        .name = "submit_image",
        .description = "Submit a PNG as the session's frame, so everything that reads a frame has one. A model with no camera reaches the engine this way.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string","description":"Path to a PNG file."}},"required":["path"]}
        ,
    },
    .{
        .name = "submit_world",
        .description = "Submit the room: planes with their pose, extents and kind, and anchors with their pose. Everything spatial answers over what this leaves.",
        .schema =
        \\{"type":"object","properties":{"planes":{"type":"array","items":{"type":"object","properties":{"id":{"type":"integer"},"x":{"type":"number"},"y":{"type":"number"},"z":{"type":"number"},"extent_x":{"type":"number"},"extent_z":{"type":"number"},"kind":{"type":"integer","description":"0 unknown, 1 floor, 2 wall, 3 ceiling, 4 table, 5 seat, 6 door, 7 window, 8 screen."}}}},"anchors":{"type":"array","items":{"type":"object","properties":{"id":{"type":"integer"},"x":{"type":"number"},"y":{"type":"number"},"z":{"type":"number"}}}}}}
        ,
    },
    .{
        .name = "submit_world_mesh",
        .description = "Submit scanned geometry as xyz triples and triangle indices, which is what a route across the ground is computed over.",
        .schema =
        \\{"type":"object","properties":{"vertices":{"type":"array","items":{"type":"number"}},"indices":{"type":"array","items":{"type":"integer"}}},"required":["vertices","indices"]}
        ,
    },
    .{
        .name = "floor_plane",
        .description = "Which submitted surface the session would call the floor: the lowest one a thing can rest on.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "place_on",
        .description = "Where a footprint fits, best surface first: the bearing plane with the most room left afterwards, each answer carrying how much of that surface stays free.",
        .schema =
        \\{"type":"object","properties":{"width":{"type":"number"},"depth":{"type":"number"},"height":{"type":"number"},"occupants":{"type":"array","items":{"type":"object","properties":{"plane_id":{"type":"integer"},"x":{"type":"number"},"z":{"type":"number"},"width":{"type":"number"},"depth":{"type":"number"}}}}},"required":["width","depth"]}
        ,
    },
    .{
        .name = "measure_between",
        .description = "Point to point in metres with the uncertainty each end's accuracy implies. Says when nobody vouched for the number, rather than reporting zero doubt.",
        .schema =
        \\{"type":"object","properties":{"from":{"type":"array","items":{"type":"number"},"minItems":3,"maxItems":3},"to":{"type":"array","items":{"type":"number"},"minItems":3,"maxItems":3},"from_accuracy_m":{"type":"number"},"to_accuracy_m":{"type":"number"}},"required":["from","to"]}
        ,
    },
    .{
        .name = "path_across_world",
        .description = "A walkable route over the submitted mesh, so content is moved across scanned ground rather than through it.",
        .schema =
        \\{"type":"object","properties":{"start":{"type":"array","items":{"type":"number"},"minItems":3,"maxItems":3},"goal":{"type":"array","items":{"type":"number"},"minItems":3,"maxItems":3}},"required":["start","goal"]}
        ,
    },
    .{
        .name = "align_shared",
        .description = "The transform from another device's origin into this one, solved over the landmarks both recognise. Refuses under three matches, which cannot fix a rigid transform.",
        .schema =
        \\{"type":"object","properties":{"landmarks":{"type":"array","items":{"type":"object","properties":{"id":{"type":"integer"},"x":{"type":"number"},"y":{"type":"number"},"z":{"type":"number"},"confidence":{"type":"number"}}}}},"required":["landmarks"]}
        ,
    },
    .{
        .name = "list_templates",
        .description = "The edit templates this engine cuts with, by index: id, name, the beats each cut lasts, the clip range, and the tempo it suits. Pass an id to plan_edit.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "open_edit",
        .description = "Open an automatic edit. Media and tracks added after this are measured once and kept, so planning again with another template costs nothing. One edit is open at a time; close_edit frees it.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "add_photo",
        .description = "Add a PNG to the open edit, measured as it arrives: how good it is, where the eye goes, how it feels. Answers the item index a cut will name.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string","description":"Path to a PNG."}},"required":["path"]}
        ,
    },
    .{
        .name = "add_clip",
        .description = "Add a video file to the open edit: the engine decodes it through its own clip path, splits it into shots and scores each. Needs a renderer on this host.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string","description":"Path to the video file."}},"required":["path"]}
        ,
    },
    .{
        .name = "add_sound",
        .description = "Offer a WAVE file as a track for the open edit. Measured once into a beat grid and a feel; answers the tempo it read and how sure it is.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string","description":"Path to a WAVE file."}},"required":["path"]}
        ,
    },
    .{
        .name = "generate_sound",
        .description = "Compose a short track from a prompt and offer it to the open edit, for a cut that needs music and has none. Words like fast, slow, sad, bright and chill steer the key and tempo.",
        .schema =
        \\{"type":"object","properties":{"prompt":{"type":"string"},"bars":{"type":"integer","description":"How many bars, 1 to 64; omit for the prompt's own length."}},"required":["prompt"]}
        ,
    },
    .{
        .name = "plan_edit",
        .description = "Cut the open edit's media to a track on the beat. Omit the template to let the engine choose one that suits the media and the music, and omit the sound to let it choose the track. The same inputs and seed plan the same cuts.",
        .schema =
        \\{"type":"object","properties":{"template":{"type":"string","description":"A template id from list_templates."},"sound":{"type":"integer","description":"Index of an offered track; omit to let the engine pick."},"seed":{"type":"integer"}}}
        ,
    },
    .{
        .name = "read_cuts",
        .description = "Every cut of the plan last built: which item, the source range, where it sits on the timeline, the transition in, the rate at each end, the bounded exposure and white-balance stops that hold a reel together across mixed light, the gain on the clip's own sound, and the smoothed path of source rectangles the move runs through.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "read_captions",
        .description = "The caption spans the plan placed, each on the reel's own clock, naming the cut it belongs to and marked where a cut's end cut a sentence short. The engine does not listen: a host's recogniser supplies the words and the engine decides where they land.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "export_timeline",
        .description = "The open edit as an interchange document, which another tool reads: a clip per cut keeping the identity the planner gave it, the chosen track as its own, the captions as a text track, and whatever the subset cannot carry counted rather than dropped.",
        .schema =
        \\{"type":"object","properties":{"source_prefix":{"type":"string","description":"What each clip's media is named, with the item index after it."}}}
        ,
    },
    .{
        .name = "export_captions",
        .description = "The open edit's captions as WebVTT, which a player reads with no knowledge of this engine.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "frame_at",
        .description = "What the reel shows at a time, given as a value over a rate so a frame at 29.97 lands where it belongs: the outgoing source, the incoming source, and how far through the join the frame is. A seek answers the same whatever order the times are asked in.",
        .schema =
        \\{"type":"object","properties":{"value":{"type":"integer"},"rate":{"type":"integer","description":"Units a second the value counts in; 1000000 for microseconds."}},"required":["value"]}
        ,
    },
    .{
        .name = "export_walk",
        .description = "How many frames and audio samples an export of the open edit covers at an exact cadence, so a rate like 30000/1001 is itself rather than 29.97.",
        .schema =
        \\{"type":"object","properties":{"rate_numerator":{"type":"integer"},"rate_denominator":{"type":"integer"},"sample_rate":{"type":"integer"}},"required":["rate_numerator"]}
        ,
    },
    .{
        .name = "close_edit",
        .description = "Free the open edit and everything it measured.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "activate_lens",
        .description = "Run a lens on the session: a manifest JSON file, or a bundle directory. Answers whether every node reached ready, and names the status when one did not.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string","description":"A manifest .json or a bundle directory."}},"required":["path"]}
        ,
    },
    .{
        .name = "set_info",
        .description = "Write a value under a host info key. A lens parameter that names the key as its info_source reads it on the next tick, which is how a model drives an effect with no script.",
        .schema =
        \\{"type":"object","properties":{"key":{"type":"string"},"value":{"type":"string","description":"The text the lens parses; a number for a numeric parameter."}},"required":["key","value"]}
        ,
    },
    .{
        .name = "read_parameter",
        .description = "The live value of a parameter on the active lens.",
        .schema =
        \\{"type":"object","properties":{"name":{"type":"string"}},"required":["name"]}
        ,
    },
    .{
        .name = "enable_tracking",
        .description = "Turn a tracker on from the models this checkout has installed: face, hands or body. What it finds then appears in read_perception.",
        .schema =
        \\{"type":"object","properties":{"which":{"type":"string","enum":["face","hands","body"]}},"required":["which"]}
        ,
    },
    .{
        .name = "read_safety_taxonomy",
        .description = "Every category the engine can report about content, with its number, the modality it is observed in, and whether it says what the content holds or how it is framed. A finding and its framing are different claims.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "analyse_text",
        .description = "Reads text and reports what a pattern can honestly say about it: the shape of a scam, a way to reach a person, something that looks like a secret. The text is folded first, because obfuscated text is how a filter is walked past. Every reading is raw.",
        .schema =
        \\{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}
        ,
    },
    .{
        .name = "normalise_text",
        .description = "The folded form of a text, so a caller reading it judges the same sentence the engine would rather than the one somebody obfuscated.",
        .schema =
        \\{"type":"object","properties":{"text":{"type":"string"}},"required":["text"]}
        ,
    },
    .{
        .name = "read_safety_findings",
        .description = "What the open content-analysis run holds now: each category it has seen, whether it is present, the mean and peak of its readings, when it began and was last seen, and whether the number is calibrated or raw.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "submit_mono_frame",
        .description = "A raw single-channel capture as the session's frame: a thermal or near-infrared sensor, or one band of a multispectral stack. Answers the extremes and mean in the sensor's own counts, where the extremes are, and the same in kelvin when the caller declares the sensor's kelvin per count.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string"},"width":{"type":"integer"},"height":{"type":"integer"},"bits":{"type":"integer"},"big_endian":{"type":"integer"},"palette":{"type":"integer"},"kelvin_per_count":{"type":"number"},"kelvin_at_zero":{"type":"number"}},"required":["path","width","height"]}
        ,
    },
    .{
        .name = "read_safety_calibration",
        .description = "Whether a reading of a category may call itself calibrated, and the measurement behind the answer. Most categories are not, so a caller that treats a raw number as a probability is doing so against what the engine says.",
        .schema =
        \\{"type":"object","properties":{"category":{"type":"integer"},"language":{"type":"string"}},"required":["category"]}
        ,
    },
    .{
        .name = "begin_assurance",
        .description = "Start an age-assurance run over the tracked face: thresholds in years, challenges in order (blink, turn_left, turn_right, smile, nod), and the pinned age and liveness models attached when with_model is true. strict requires the passive model's own readings before liveness can pass. Turn the face tracker on first; read_assurance says what to prompt for.",
        .schema =
        \\{"type":"object","properties":{"thresholds":{"type":"array","items":{"type":"number"}},"challenges":{"type":"array","items":{"type":"string","enum":["blink","turn_left","turn_right","smile","nod"]}},"with_model":{"type":"boolean"},"window":{"type":"integer"},"strict":{"type":"boolean"}},"required":["thresholds"]}
        ,
    },
    .{
        .name = "read_assurance",
        .description = "Where the age-assurance run stands and what it has concluded: the phase, the challenge to prompt for, the quality flags, an outcome and a probability per threshold, the estimate with its margin, liveness with its reason, whether the run is final, and the models that produced it.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "end_assurance",
        .description = "End the age-assurance run and free everything it held, the models included.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
    .{
        .name = "model_support",
        .description = "Which operators a model needs that this build does not implement, so a failure is a precise list rather than the word unsupported.",
        .schema =
        \\{"type":"object","properties":{"path":{"type":"string"}},"required":["path"]}
        ,
    },
    .{
        .name = "engine_report",
        .description = "What the engine is doing: the renderer backend, the pool high-water marks, how many frames it has drawn and how far it has degraded.",
        .schema =
        \\{"type":"object","properties":{}}
        ,
    },
};

/// A JSON string, escaped. Every string this server emits goes through here,
/// because a recognised sign is untrusted input and a quote in it must not end
/// the message.
fn writeJsonString(w: *std.Io.Writer, text: []const u8) !void {
    try w.writeByte('"');
    for (text) |ch| {
        switch (ch) {
            '"' => try w.writeAll("\\\""),
            '\\' => try w.writeAll("\\\\"),
            '\n' => try w.writeAll("\\n"),
            '\r' => try w.writeAll("\\r"),
            '\t' => try w.writeAll("\\t"),
            0...8, 11, 12, 14...31 => try w.print("\\u{x:0>4}", .{ch}),
            else => try w.writeByte(ch),
        }
    }
    try w.writeByte('"');
}

/// The tool list, as the protocol wants it.
pub fn writeToolList(w: *std.Io.Writer) !void {
    try w.writeAll("{\"tools\":[");
    for (tools, 0..) |tool, i| {
        if (i != 0) try w.writeAll(",");
        try w.writeAll("{\"name\":");
        try writeJsonString(w, tool.name);
        try w.writeAll(",\"description\":");
        try writeJsonString(w, tool.description);
        try w.writeAll(",\"inputSchema\":");
        try w.writeAll(tool.schema);
        try w.writeAll("}");
    }
    try w.writeAll("]}");
}

/// The version is passed in rather than imported, so this file carries the
/// protocol and nothing else: its tests need no engine and no renderer.
pub fn writeServerInfo(w: *std.Io.Writer, major: u16, minor: u16) !void {
    try w.print(
        "{{\"protocolVersion\":\"{s}\",\"capabilities\":{{\"tools\":{{}},\"resources\":{{}}}},\"serverInfo\":{{\"name\":\"{s}\",\"version\":\"{d}.{d}\"}},\"instructions\":",
        .{ protocol_version, server_name, major, minor },
    );
    try writeJsonString(w,
        \\Tools over a gosslens session. Open a camera, a clip or a screen; read what the engine sees as one record; read what the frame says; search the memory plane; draw back into the frame. Everything runs on this device and no tool here sends a frame anywhere. A session's scope governs what each tool will answer.
    );
    try w.writeAll("}");
}

/// A tool's result, in the content shape the protocol specifies. isError is the
/// protocol's way of telling a model a call failed without failing the
/// transport, which is what lets it try something else.
pub fn writeToolResult(w: *std.Io.Writer, text: []const u8, is_error: bool) !void {
    try w.writeAll("{\"content\":[{\"type\":\"text\",\"text\":");
    try writeJsonString(w, text);
    try w.print("}}],\"isError\":{s}}}", .{if (is_error) "true" else "false"});
}

pub fn writeError(w: *std.Io.Writer, code: i32, message: []const u8) !void {
    try w.print("{{\"code\":{d},\"message\":", .{code});
    try writeJsonString(w, message);
    try w.writeAll("}");
}

pub fn toolNamed(name: []const u8) ?Tool {
    for (tools) |tool| {
        if (std.mem.eql(u8, tool.name, name)) return tool;
    }
    return null;
}

const testing = std.testing;

test "the tool list is the shape a client reads before it calls anything" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try writeToolList(&out.writer);
    const text = out.writer.buffered();

    // Every tool named, each with a schema, and the whole thing one object.
    try testing.expect(std.mem.startsWith(u8, text, "{\"tools\":["));
    try testing.expect(std.mem.endsWith(u8, text, "]}"));
    for (tools) |tool| {
        try testing.expect(std.mem.indexOf(u8, text, tool.name) != null);
    }
    try testing.expectEqual(tools.len, std.mem.count(u8, text, "\"inputSchema\":"));
    // A tool with no description is a tool a model will misuse.
    for (tools) |tool| try testing.expect(tool.description.len > 40);
}

test "the server announces the version it speaks and the abi it is" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try writeServerInfo(&out.writer, 0, 152);
    const text = out.writer.buffered();
    try testing.expect(std.mem.indexOf(u8, text, protocol_version) != null);
    try testing.expect(std.mem.indexOf(u8, text, "\"tools\":{}") != null);
    try testing.expect(std.mem.indexOf(u8, text, "gosslens") != null);
    // The instructions say what the tools do and where they run, which is what a
    // model reads before deciding whether to use any of them.
    try testing.expect(std.mem.indexOf(u8, text, "Tools over a gosslens session") != null);
    try testing.expect(std.mem.indexOf(u8, text, "no tool here sends a frame anywhere") != null);
}

test "a recognised sign with a quote in it stays valid json" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    // What a camera saw is untrusted input: a quote must not end the message.
    try writeToolResult(&out.writer, "read \"SALE 50%\"\nline two", false);
    const text = out.writer.buffered();
    try testing.expect(std.mem.indexOf(u8, text, "\\\"SALE") != null);
    try testing.expect(std.mem.indexOf(u8, text, "\\n") != null);
    try testing.expect(std.mem.indexOf(u8, text, "\"isError\":false") != null);

    var err: std.Io.Writer.Allocating = .init(testing.allocator);
    defer err.deinit();
    try writeToolResult(&err.writer, "no clip is open", true);
    try testing.expect(std.mem.indexOf(u8, err.writer.buffered(), "\"isError\":true") != null);
}

test "an unknown tool is not a tool" {
    try testing.expect(toolNamed("read_text") != null);
    try testing.expect(toolNamed("rm_rf") == null);
}
