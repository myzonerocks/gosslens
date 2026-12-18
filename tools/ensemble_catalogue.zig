//! Writes the ensemble catalogue: one package carrying a whole look, a
//! character with its worn geometry, a piece on its hand, clothes recoloured, a
//! backdrop and a voice. Every part already exists, so this only arranges it.

const std = @import("std");

/// What an ensemble is made of, each named by the package it borrows from, so
/// the art has one source and this table only arranges it.
const Ensemble = struct {
    id: []const u8,
    name: []const u8,
    character: []const u8,
    worn: []const u8,
    scene: []const u8,
    garment: [3]f32,
    voice: struct { pitch: f32, formant: f32, robot: f32 },
};

const ensembles = [_]Ensemble{
    .{ .id = "ensemble-woodland-ranger", .name = "Woodland Ranger", .character = "elf-woodland", .worn = "ring-band", .scene = "scene-forest", .garment = .{ 0.2, 0.34, 0.22 }, .voice = .{ .pitch = 1.12, .formant = 1.08, .robot = 0 } },
    .{ .id = "ensemble-night-court", .name = "Night Court", .character = "vampire-noble", .worn = "ring-signet", .scene = "scene-city-night", .garment = .{ 0.14, 0.12, 0.18 }, .voice = .{ .pitch = 0.92, .formant = 0.95, .robot = 0 } },
    .{ .id = "ensemble-harbour-watch", .name = "Harbour Watch", .character = "merfolk-deep", .worn = "band-fitness", .scene = "scene-harbour", .garment = .{ 0.16, 0.34, 0.44 }, .voice = .{ .pitch = 1.18, .formant = 1.12, .robot = 0 } },
    .{ .id = "ensemble-orbit-engineer", .name = "Orbit Engineer", .character = "cyborg-field", .worn = "watch-steel", .scene = "scene-space", .garment = .{ 0.26, 0.3, 0.36 }, .voice = .{ .pitch = 0.95, .formant = 1.0, .robot = 0.6 } },
    .{ .id = "ensemble-runway-evening", .name = "Runway Evening", .character = "glamour-runway", .worn = "earring-drop", .scene = "scene-theatre", .garment = .{ 0.46, 0.1, 0.2 }, .voice = .{ .pitch = 1.04, .formant = 1.02, .robot = 0 } },
    .{ .id = "ensemble-highland-elder", .name = "Highland Elder", .character = "age-elder-highelder", .worn = "eyewear-gold", .scene = "scene-mountains", .garment = .{ 0.4, 0.36, 0.3 }, .voice = .{ .pitch = 0.88, .formant = 0.93, .robot = 0 } },
};

fn settle(io: std.Io, gpa: std.mem.Allocator, path: []const u8, data: []const u8, checking: bool) !bool {
    if (!checking) {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
        return true;
    }
    const held = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(32 << 20)) catch return false;
    defer gpa.free(held);
    return std.mem.eql(u8, held, data);
}

/// Copies one asset out of the package it belongs to, so an ensemble carries
/// the same art rather than a second copy somebody drew.
fn borrow(io: std.Io, gpa: std.mem.Allocator, from: []const u8, to: []const u8, checking: bool) !bool {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, from, gpa, .limited(32 << 20)) catch {
        std.debug.print("ensemble_catalogue: {s} is missing; write the catalogues it borrows from first\n", .{from});
        return false;
    };
    defer gpa.free(bytes);
    return settle(io, gpa, to, bytes, checking);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    var checking = false;
    var root: []const u8 = "lenses/ensembles";
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--check")) checking = true else root = arg;
    }

    var drifted: usize = 0;
    var catalogue: std.Io.Writer.Allocating = .init(gpa);
    try catalogue.writer.writeAll(
        \\# The ensemble catalogue
        \\
        \\A whole look in one package: the character's own sculpt and face, the
        \\geometry it wears, a piece on its hand, its clothes recoloured, the scene
        \\behind it and the voice it speaks with. Each borrows its art from the
        \\catalogue that owns it, so a change there reaches here.
        \\
        \\| Ensemble | Character | Worn | Scene |
        \\|---|---|---|---|
        \\
    );

    for (ensembles) |ensemble| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, ensemble.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, try std.fmt.allocPrint(gpa, "{s}/assets", .{directory}));

        // The art each part owns, under the names this document reads it by.
        if (!try borrow(init.io, gpa, try std.fmt.allocPrint(gpa, "lenses/characters/{s}/assets/skin.png", .{ensemble.character}), try std.fmt.allocPrint(gpa, "{s}/assets/skin.png", .{directory}), checking)) drifted += 1;
        if (!try borrow(init.io, gpa, try std.fmt.allocPrint(gpa, "lenses/environments/{s}/assets/backdrop.png", .{ensemble.scene}), try std.fmt.allocPrint(gpa, "{s}/assets/backdrop.png", .{directory}), checking)) drifted += 1;
        if (!try borrow(init.io, gpa, try std.fmt.allocPrint(gpa, "lenses/wardrobe/{s}/assets/worn.glb", .{ensemble.worn}), try std.fmt.allocPrint(gpa, "{s}/assets/accessory.glb", .{directory}), checking)) drifted += 1;
        const parts = try std.fmt.allocPrint(gpa, "lenses/characters/{s}/assets/parts.glb", .{ensemble.character});
        const wears_parts = std.Io.Dir.cwd().access(init.io, parts, .{}) != error.FileNotFound;
        if (wears_parts) {
            if (!try borrow(init.io, gpa, parts, try std.fmt.allocPrint(gpa, "{s}/assets/parts.glb", .{directory}), checking)) drifted += 1;
        }

        // Which anchor the borrowed accessory rides, read from its own package.
        const worn_manifest = try std.Io.Dir.cwd().readFileAlloc(init.io, try std.fmt.allocPrint(gpa, "lenses/wardrobe/{s}/manifest.json", .{ensemble.worn}), gpa, .limited(1 << 20));
        defer gpa.free(worn_manifest);
        const anchor_start = std.mem.indexOf(u8, worn_manifest, "\"anchor\"") orelse return 1;
        const anchor_end = std.mem.indexOfScalarPos(u8, worn_manifest, anchor_start, '}') orelse return 1;
        const accessory_anchor = std.mem.trimEnd(u8, worn_manifest[anchor_start..anchor_end], " \n\r\t");

        var document: std.Io.Writer.Allocating = .init(gpa);
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.ensemble.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": ["face", "hands", "segmentation", "audio_level"],
            \\  "light": {{"direction": [0.0, -0.25, -1.0], "color": [1.0, 0.98, 0.94], "intensity": 0.85, "ambient": 0.3}},
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "backdrop", "type": "blend.pass", "inputs": {{"frame": "camera"}}, "params": {{}}}},
            \\    {{"id": "sculpt", "type": "reshape.bank", "inputs": {{"frame": "backdrop"}}, "params": {{}}, "reshape": {{"face_overall": 0.06, "cheek_slim_l": 0.2, "cheek_slim_r": 0.2}}}},
            \\    {{"id": "skin", "type": "mesh.face", "inputs": {{"frame": "sculpt"}}, "params": {{}}}},
            \\    {{"id": "garment", "type": "tint.pass", "inputs": {{"frame": "skin"}}, "params": {{}}, "tint": {{"color": [{d}, {d}, {d}], "opacity": 0.75, "mask": "clothes"}}}},
            \\
        , .{ ensemble.id, ensemble.name, ensemble.garment[0], ensemble.garment[1], ensemble.garment[2] });
        var last: []const u8 = "garment";
        if (wears_parts) {
            try document.writer.print("    {{\"id\": \"parts\", \"type\": \"model.gltf\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"anchor\": \"face\"}},\n", .{last});
            last = "parts";
        }
        try document.writer.print("    {{\"id\": \"accessory\", \"type\": \"model.gltf\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, {s}}},\n", .{ last, accessory_anchor });
        try document.writer.print("    {{\"id\": \"voice\", \"type\": \"voice.transform\", \"inputs\": {{\"frame\": \"camera\"}}, \"params\": {{}}, \"voice\": {{\"pitch\": {d}, \"formant\": {d}, \"robot\": {d}}}}},\n", .{ ensemble.voice.pitch, ensemble.voice.formant, ensemble.voice.robot });
        try document.writer.writeAll(
            \\    {"id": "look", "type": "grade.pass", "inputs": {"frame": "accessory"}, "params": {}, "grade": {"saturation": 1.04, "contrast": 1.03}}
            \\  ],
            \\  "triggers": []
            \\}
            \\
        );
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;

        try catalogue.writer.print("| `{s}` | {s} | {s} | {s} |\n", .{ ensemble.id, ensemble.character, ensemble.worn, ensemble.scene });
    }

    const catalogue_path = try std.fmt.allocPrint(gpa, "{s}/CATALOGUE.md", .{root});
    if (!try settle(init.io, gpa, catalogue_path, catalogue.writer.buffered(), checking)) drifted += 1;

    if (checking and drifted > 0) {
        std.debug.print("ensemble_catalogue: {d} file(s) differ from the table; run zig build ensemble-catalogue\n", .{drifted});
        return 1;
    }
    std.debug.print("ensemble_catalogue: {s} {d} ensemble(s)\n", .{ if (checking) "checked" else "wrote", ensembles.len });
    return 0;
}
