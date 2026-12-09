//! The gosslens command, the headless creator workflow: new, inspect, validate
//! and pack (a deterministic .glens with a digest sidecar), keygen, sign and
//! verify (Ed25519 beside an archive), and preview and test, which drive the
//! built conformance binary. selftest runs the whole chain on a scratch dir.

const compat = @import("compat");
const std = @import("std");
const validator = @import("validator");
const manifest = @import("manifest");

const usage =
    \\usage: gosslens <command> [args]
    \\  new <dir> [--id <reverse.dns.id>] [--name <display name>]
    \\  inspect <bundle>
    \\  validate <bundle> [--package <out-dir>]
    \\  pack <bundle> <out-dir>
    \\  keygen <key-file>
    \\  sign <file> <key-file>
    \\  verify <file> <pub-file>
    \\  preview <bundle> <out.png>
    \\  test <bundle>
    \\  selftest <scratch-dir>
    \\
;

const max_manifest_bytes: usize = 256 * 1024;
const max_archive_bytes: usize = 256 << 20;
const conformance_bin = "zig-out/bin/conformance";

pub fn main(init: std.process.Init) !u8 {
    const io = init.io;
    const gpa = init.gpa;
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    _ = args.next();
    const command = args.next() orelse {
        std.debug.print("{s}", .{usage});
        return 2;
    };
    var rest: std.ArrayList([]const u8) = .empty;
    while (args.next()) |a| try rest.append(arena, a);
    return dispatch(io, gpa, arena, command, rest.items);
}

fn dispatch(io: std.Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, command: []const u8, rest: []const []const u8) !u8 {
    if (std.mem.eql(u8, command, "new")) return cmdNew(io, arena, rest);
    if (std.mem.eql(u8, command, "inspect")) return cmdInspect(io, gpa, arena, rest);
    if (std.mem.eql(u8, command, "validate")) return cmdValidate(io, gpa, rest);
    if (std.mem.eql(u8, command, "pack")) return cmdPack(io, gpa, arena, rest);
    if (std.mem.eql(u8, command, "keygen")) return cmdKeygen(io, arena, rest);
    if (std.mem.eql(u8, command, "sign")) return cmdSign(io, arena, rest);
    if (std.mem.eql(u8, command, "verify")) return cmdVerify(io, arena, rest);
    if (std.mem.eql(u8, command, "preview")) return cmdEngine(io, gpa, arena, "--preview", rest);
    if (std.mem.eql(u8, command, "test")) return cmdTest(io, gpa, arena, rest);
    if (std.mem.eql(u8, command, "selftest")) return cmdSelftest(io, gpa, arena, rest);
    std.debug.print("gosslens: unknown command '{s}'\n{s}", .{ command, usage });
    return 2;
}

fn arg(rest: []const []const u8, i: usize) ?[]const u8 {
    return if (i < rest.len) rest[i] else null;
}

/// `new`: a bundle directory with a manifest a validator accepts as it stands,
/// one parameter, one grade pass, and the asset directories ready to fill.
fn cmdNew(io: std.Io, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const dir = arg(rest, 0) orelse {
        std.debug.print("gosslens new <dir> [--id <id>] [--name <name>]\n", .{});
        return 2;
    };
    var id: []const u8 = "com.example.lens";
    var name: []const u8 = "My Lens";
    var i: usize = 1;
    while (i + 1 < rest.len) : (i += 2) {
        if (std.mem.eql(u8, rest[i], "--id")) id = rest[i + 1];
        if (std.mem.eql(u8, rest[i], "--name")) name = rest[i + 1];
    }
    const cwd = std.Io.Dir.cwd();
    for ([_][]const u8{ "assets", "shaders", "sounds" }) |sub| {
        const p = try std.fmt.allocPrint(arena, "{s}/{s}", .{ dir, sub });
        try cwd.createDirPath(io, p);
    }
    const text = try std.fmt.allocPrint(arena,
        \\{{
        \\  "glf": "1.0",
        \\  "id": "{s}",
        \\  "version": "0.1.0",
        \\  "display_name": "{s}",
        \\  "engine_compat": ">=0.5",
        \\  "capabilities": [],
        \\  "parameters": [
        \\    {{"name": "warmth", "type": "float", "default": 0.3, "min": -1.0, "max": 1.0}}
        \\  ],
        \\  "nodes": [
        \\    {{"id": "look", "type": "grade.pass", "inputs": {{"frame": "camera"}}, "params": {{}},
        \\     "grade": {{"temperature": 0.3, "saturation": 1.1}}}}
        \\  ],
        \\  "triggers": [
        \\    {{"when": "tap", "action": {{"kind": "param_ramp", "target": "warmth", "to": 1.0, "duration_ms": 300}}}}
        \\  ]
        \\}}
        \\
    , .{ id, name });
    const manifest_path = try std.fmt.allocPrint(arena, "{s}/manifest.json", .{dir});
    try cwd.writeFile(io, .{ .sub_path = manifest_path, .data = text });
    std.debug.print("gosslens: new bundle at {s} ({s})\n", .{ dir, id });
    return 0;
}

/// Reads a bundle's manifest, composing its components the way activation does.
fn readComposed(io: std.Io, arena: std.mem.Allocator, bundle: []const u8) ![]const u8 {
    const path = try std.fmt.allocPrint(arena, "{s}/manifest.json", .{bundle});
    const raw = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(max_manifest_bytes + 1));
    const refs = try manifest.component.list(arena, raw);
    if (refs.len == 0) return raw;
    const sources = try arena.alloc([]const u8, refs.len);
    for (refs, 0..) |ref, i| {
        const comp = try std.fmt.allocPrint(arena, "{s}/components/{s}/manifest.json", .{ bundle, ref.bundle });
        sources[i] = try std.Io.Dir.cwd().readFileAlloc(io, comp, arena, .limited(max_manifest_bytes + 1));
    }
    return manifest.component.compose(arena, raw, refs, sources);
}

/// `inspect`: what the bundle declares, read back through the parser that
/// activates it, so what prints is what the engine would run.
fn cmdInspect(io: std.Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const bundle = arg(rest, 0) orelse {
        std.debug.print("gosslens inspect <bundle>\n", .{});
        return 2;
    };
    const source = readComposed(io, arena, bundle) catch |err| {
        std.debug.print("gosslens: cannot read {s}: {t}\n", .{ bundle, err });
        return 1;
    };
    var diags = manifest.Diagnostics{ .arena = arena };
    var lens = try manifest.parse(gpa, &diags, source) orelse {
        for (diags.list.items) |d| std.debug.print("  {s}: {s}\n", .{ d.path, d.message });
        return 1;
    };
    defer lens.deinit();
    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;
    try w.print("{s} {s} ({s}) glf 1.{d} engine {s}\n", .{ lens.id, lens.version, lens.display_name, lens.glf_minor, "compat declared" });
    try w.print("capabilities:", .{});
    for (lens.capabilities) |cap| try w.print(" {t}", .{cap});
    try w.print("\nparameters ({d}):\n", .{lens.parameters.len});
    for (lens.parameters) |p| {
        switch (p.default) {
            .float => |v| try w.print("  {s} float default {d} range {d}..{d}\n", .{ p.name, v, p.min, p.max }),
            .int => |v| try w.print("  {s} int default {d} range {d}..{d}\n", .{ p.name, v, p.min, p.max }),
            .bool => |v| try w.print("  {s} bool default {}\n", .{ p.name, v }),
            .color => try w.print("  {s} color\n", .{p.name}),
        }
        if (p.info_source.len > 0) try w.print("    bound to host info '{s}'\n", .{p.info_source});
    }
    try w.print("nodes ({d}):\n", .{lens.nodes.len});
    for (lens.nodes) |n| {
        try w.print("  {s} {s}", .{ n.id, n.type });
        for (n.inputs) |in| try w.print(" {s}<-{s}", .{ in.name, in.source });
        if (n.z_order != 0) try w.print(" z {d}", .{n.z_order});
        if (n.optional) try w.print(" optional", .{});
        try w.print("\n", .{});
    }
    try w.print("triggers ({d}):\n", .{lens.triggers.len});
    for (lens.triggers) |trig| try w.print("  when {s} -> {t} {s}\n", .{ trig.when_source, trig.action.kind, trig.action.target });
    if (lens.scenes.len > 0) {
        try w.print("scenes:", .{});
        for (lens.scenes) |sc| try w.print(" {s}({d})", .{ sc.name, sc.nodes.len });
        try w.print(" initial {s}\n", .{lens.initial_scene});
    }
    try w.flush();
    return 0;
}

fn cmdValidate(io: std.Io, gpa: std.mem.Allocator, rest: []const []const u8) !u8 {
    const bundle = arg(rest, 0) orelse {
        std.debug.print("gosslens validate <bundle> [--package <out-dir>]\n", .{});
        return 2;
    };
    var package: ?[]const u8 = null;
    if (arg(rest, 1)) |flag| {
        if (std.mem.eql(u8, flag, "--package")) package = arg(rest, 2);
    }
    return validator.run(io, gpa, bundle, package);
}

/// A zip entry, name and bytes, written in STORE mode with a fixed timestamp so
/// the same tree packs to the same bytes everywhere.
const ZipEntry = struct { name: []const u8, data: []const u8 };

fn lessName(_: void, a: ZipEntry, b: ZipEntry) bool {
    return std.mem.lessThan(u8, a.name, b.name);
}

fn put16(out: *std.ArrayList(u8), gpa: std.mem.Allocator, v: u16) !void {
    var b: [2]u8 = undefined;
    std.mem.writeInt(u16, &b, v, .little);
    try out.appendSlice(gpa, &b);
}

fn put32(out: *std.ArrayList(u8), gpa: std.mem.Allocator, v: u32) !void {
    var b: [4]u8 = undefined;
    std.mem.writeInt(u32, &b, v, .little);
    try out.appendSlice(gpa, &b);
}

/// Writes a deterministic zip of the entries (sorted by name, stored, dated
/// 1980-01-01) and returns its bytes.
fn writeZip(gpa: std.mem.Allocator, entries: []ZipEntry) ![]u8 {
    std.sort.insertion(ZipEntry, entries, {}, lessName);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var central: std.ArrayList(u8) = .empty;
    defer central.deinit(gpa);
    for (entries) |e| {
        const offset: u32 = @intCast(out.items.len);
        const crc = std.hash.Crc32.hash(e.data);
        const size: u32 = @intCast(e.data.len);
        try put32(&out, gpa, 0x04034b50);
        try put16(&out, gpa, 20);
        try put16(&out, gpa, 0);
        try put16(&out, gpa, 0);
        try put16(&out, gpa, 0);
        try put16(&out, gpa, 0x0021);
        try put32(&out, gpa, crc);
        try put32(&out, gpa, size);
        try put32(&out, gpa, size);
        try put16(&out, gpa, @intCast(e.name.len));
        try put16(&out, gpa, 0);
        try out.appendSlice(gpa, e.name);
        try out.appendSlice(gpa, e.data);
        try put32(&central, gpa, 0x02014b50);
        try put16(&central, gpa, 20);
        try put16(&central, gpa, 20);
        try put16(&central, gpa, 0);
        try put16(&central, gpa, 0);
        try put16(&central, gpa, 0);
        try put16(&central, gpa, 0x0021);
        try put32(&central, gpa, crc);
        try put32(&central, gpa, size);
        try put32(&central, gpa, size);
        try put16(&central, gpa, @intCast(e.name.len));
        try put16(&central, gpa, 0);
        try put16(&central, gpa, 0);
        try put16(&central, gpa, 0);
        try put16(&central, gpa, 0);
        try put32(&central, gpa, 0);
        try put32(&central, gpa, offset);
        try central.appendSlice(gpa, e.name);
    }
    const central_offset: u32 = @intCast(out.items.len);
    try out.appendSlice(gpa, central.items);
    try put32(&out, gpa, 0x06054b50);
    try put16(&out, gpa, 0);
    try put16(&out, gpa, 0);
    try put16(&out, gpa, @intCast(entries.len));
    try put16(&out, gpa, @intCast(entries.len));
    try put32(&out, gpa, @intCast(central.items.len));
    try put32(&out, gpa, central_offset);
    try put16(&out, gpa, 0);
    return out.toOwnedSlice(gpa);
}

/// Every file under a directory tree, as zip entries with forward-slash paths.
fn collectTree(io: std.Io, arena: std.mem.Allocator, root: []const u8) ![]ZipEntry {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walker = try dir.walk(arena);
    defer compat.closeWalker(&walker, io);
    var entries: std.ArrayList(ZipEntry) = .empty;
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (std.mem.eql(u8, entry.basename, ".DS_Store")) continue;
        const data = try entry.dir.readFileAlloc(io, entry.basename, arena, .limited(max_archive_bytes));
        try entries.append(arena, .{ .name = try arena.dupe(u8, entry.path), .data = data });
    }
    return entries.toOwnedSlice(arena);
}

fn hex(arena: std.mem.Allocator, bytes: []const u8) ![]const u8 {
    const out = try arena.alloc(u8, bytes.len * 2);
    const digits = "0123456789abcdef";
    for (bytes, 0..) |b, i| {
        out[i * 2] = digits[b >> 4];
        out[i * 2 + 1] = digits[b & 15];
    }
    return out;
}

fn unhex(arena: std.mem.Allocator, text: []const u8) ![]u8 {
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    if (trimmed.len % 2 != 0) return error.BadHex;
    const out = try arena.alloc(u8, trimmed.len / 2);
    _ = try std.fmt.hexToBytes(out, trimmed);
    return out;
}

/// `pack`: validate and package the bundle into <out>/<name>/, then write
/// <out>/<name>.glens (a deterministic zip of the package) and <out>/<name>.json
/// with the archive's sha256 and byte count.
fn cmdPack(io: std.Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const bundle = arg(rest, 0) orelse {
        std.debug.print("gosslens pack <bundle> <out-dir>\n", .{});
        return 2;
    };
    const out_dir = arg(rest, 1) orelse {
        std.debug.print("gosslens pack <bundle> <out-dir>\n", .{});
        return 2;
    };
    const name = std.fs.path.basename(std.mem.trimEnd(u8, bundle, "/"));
    const package_dir = try std.fmt.allocPrint(arena, "{s}/{s}", .{ out_dir, name });
    const code = try validator.run(io, gpa, bundle, package_dir);
    if (code != 0) return code;
    const entries = try collectTree(io, arena, package_dir);
    const zip = try writeZip(gpa, entries);
    defer gpa.free(zip);
    const archive_path = try std.fmt.allocPrint(arena, "{s}/{s}.glens", .{ out_dir, name });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = archive_path, .data = zip });
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(zip, &digest, .{});
    const sidecar = try std.fmt.allocPrint(arena, "{{\"id\":\"{s}\",\"sha256\":\"{s}\",\"bytes\":{d}}}\n", .{ name, try hex(arena, &digest), zip.len });
    const sidecar_path = try std.fmt.allocPrint(arena, "{s}/{s}.json", .{ out_dir, name });
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = sidecar_path, .data = sidecar });
    std.debug.print("gosslens: packed {s} ({d} bytes, sha256 {s})\n", .{ archive_path, zip.len, try hex(arena, &digest) });
    return 0;
}

const Ed25519 = std.crypto.sign.Ed25519;

/// `keygen`: an Ed25519 key pair, the secret key as hex in <key-file> and the
/// public key as hex in <key-file>.pub.
fn cmdKeygen(io: std.Io, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const key_file = arg(rest, 0) orelse {
        std.debug.print("gosslens keygen <key-file>\n", .{});
        return 2;
    };
    const kp = Ed25519.KeyPair.generate(io);
    const secret = kp.secret_key.toBytes();
    const public = kp.public_key.toBytes();
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = key_file, .data = try std.fmt.allocPrint(arena, "{s}\n", .{try hex(arena, &secret)}) });
    const pub_path = try std.fmt.allocPrint(arena, "{s}.pub", .{key_file});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = pub_path, .data = try std.fmt.allocPrint(arena, "{s}\n", .{try hex(arena, &public)}) });
    std.debug.print("gosslens: wrote {s} and {s}\n", .{ key_file, pub_path });
    return 0;
}

/// `sign`: the Ed25519 signature of a file's bytes, as hex in <file>.sig.
fn cmdSign(io: std.Io, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const file = arg(rest, 0) orelse {
        std.debug.print("gosslens sign <file> <key-file>\n", .{});
        return 2;
    };
    const key_file = arg(rest, 1) orelse {
        std.debug.print("gosslens sign <file> <key-file>\n", .{});
        return 2;
    };
    const data = try std.Io.Dir.cwd().readFileAlloc(io, file, arena, .limited(max_archive_bytes));
    const key_hex = try std.Io.Dir.cwd().readFileAlloc(io, key_file, arena, .limited(1 << 10));
    const key_bytes = try unhex(arena, key_hex);
    if (key_bytes.len != Ed25519.SecretKey.encoded_length) return error.BadKey;
    const secret = try Ed25519.SecretKey.fromBytes(key_bytes[0..Ed25519.SecretKey.encoded_length].*);
    const kp = try Ed25519.KeyPair.fromSecretKey(secret);
    const sig = try kp.sign(data, null);
    const sig_bytes = sig.toBytes();
    const sig_path = try std.fmt.allocPrint(arena, "{s}.sig", .{file});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = sig_path, .data = try std.fmt.allocPrint(arena, "{s}\n", .{try hex(arena, &sig_bytes)}) });
    std.debug.print("gosslens: signed {s} -> {s}\n", .{ file, sig_path });
    return 0;
}

/// `verify`: checks <file>.sig against the file and a public key; exit 0 holds.
fn cmdVerify(io: std.Io, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const file = arg(rest, 0) orelse {
        std.debug.print("gosslens verify <file> <pub-file>\n", .{});
        return 2;
    };
    const pub_file = arg(rest, 1) orelse {
        std.debug.print("gosslens verify <file> <pub-file>\n", .{});
        return 2;
    };
    const data = try std.Io.Dir.cwd().readFileAlloc(io, file, arena, .limited(max_archive_bytes));
    const sig_path = try std.fmt.allocPrint(arena, "{s}.sig", .{file});
    const sig_hex = try std.Io.Dir.cwd().readFileAlloc(io, sig_path, arena, .limited(1 << 10));
    const pub_hex = try std.Io.Dir.cwd().readFileAlloc(io, pub_file, arena, .limited(1 << 10));
    const sig_bytes = try unhex(arena, sig_hex);
    const pub_bytes = try unhex(arena, pub_hex);
    if (sig_bytes.len != Ed25519.Signature.encoded_length or pub_bytes.len != Ed25519.PublicKey.encoded_length) {
        std.debug.print("gosslens: {s}: malformed signature or key\n", .{file});
        return 1;
    }
    const sig = Ed25519.Signature.fromBytes(sig_bytes[0..Ed25519.Signature.encoded_length].*);
    const public = Ed25519.PublicKey.fromBytes(pub_bytes[0..Ed25519.PublicKey.encoded_length].*) catch {
        std.debug.print("gosslens: {s}: malformed public key\n", .{pub_file});
        return 1;
    };
    sig.verify(data, public) catch {
        std.debug.print("gosslens: {s}: signature does not verify\n", .{file});
        return 1;
    };
    std.debug.print("gosslens: {s}: signature verifies\n", .{file});
    return 0;
}

/// Runs the built conformance binary in one of its authoring modes, relaying
/// its output and exit code; `zig build conformance` builds that binary.
fn cmdEngine(io: std.Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, mode: []const u8, rest: []const []const u8) !u8 {
    const bundle = arg(rest, 0) orelse {
        std.debug.print("gosslens {s} <bundle> [out.png]\n", .{mode[2..]});
        return 2;
    };
    std.Io.Dir.cwd().access(io, conformance_bin, .{}) catch {
        std.debug.print("gosslens: {s} is not built; run `zig build conformance` first\n", .{conformance_bin});
        return 2;
    };
    var argv: std.ArrayList([]const u8) = .empty;
    try argv.append(arena, conformance_bin);
    try argv.append(arena, mode);
    try argv.append(arena, bundle);
    if (arg(rest, 1)) |out| try argv.append(arena, out);
    const result = try std.process.run(gpa, io, .{ .argv = argv.items, .stdout_limit = .limited(1 << 20), .stderr_limit = .limited(1 << 20) });
    defer gpa.free(result.stdout);
    defer gpa.free(result.stderr);
    std.debug.print("{s}{s}", .{ result.stdout, result.stderr });
    return switch (result.term) {
        .exited => |code| code,
        else => 1,
    };
}

/// `test`: validate, then render the bundle twice through the engine and
/// require the frames to match.
fn cmdTest(io: std.Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const bundle = arg(rest, 0) orelse {
        std.debug.print("gosslens test <bundle>\n", .{});
        return 2;
    };
    const code = try validator.run(io, gpa, bundle, null);
    if (code != 0) return code;
    return cmdEngine(io, gpa, arena, "--replay", &.{bundle});
}

/// `selftest`: the whole authoring chain on a scratch directory, each step's
/// exit code checked, and the packed archive proven byte-identical on a repeat
/// and refused once a byte flips under its signature.
fn cmdSelftest(io: std.Io, gpa: std.mem.Allocator, arena: std.mem.Allocator, rest: []const []const u8) !u8 {
    const scratch = arg(rest, 0) orelse {
        std.debug.print("gosslens selftest <scratch-dir>\n", .{});
        return 2;
    };
    const bundle = try std.fmt.allocPrint(arena, "{s}/kit", .{scratch});
    const out = try std.fmt.allocPrint(arena, "{s}/out", .{scratch});
    try std.Io.Dir.cwd().createDirPath(io, out);
    if (try cmdNew(io, arena, &.{ bundle, "--id", "com.gosslens.selftest" }) != 0) return 1;
    if (try cmdInspect(io, gpa, arena, &.{bundle}) != 0) return 1;
    if (try cmdValidate(io, gpa, &.{bundle}) != 0) return 1;
    if (try cmdPack(io, gpa, arena, &.{ bundle, out }) != 0) return 1;
    const archive = try std.fmt.allocPrint(arena, "{s}/kit.glens", .{out});
    const first = try std.Io.Dir.cwd().readFileAlloc(io, archive, arena, .limited(max_archive_bytes));
    if (try cmdPack(io, gpa, arena, &.{ bundle, out }) != 0) return 1;
    const second = try std.Io.Dir.cwd().readFileAlloc(io, archive, arena, .limited(max_archive_bytes));
    if (!std.mem.eql(u8, first, second)) {
        std.debug.print("gosslens selftest: pack is not byte-identical on a repeat\n", .{});
        return 1;
    }
    const key = try std.fmt.allocPrint(arena, "{s}/signer.key", .{scratch});
    const pub_key = try std.fmt.allocPrint(arena, "{s}/signer.key.pub", .{scratch});
    if (try cmdKeygen(io, arena, &.{key}) != 0) return 1;
    if (try cmdSign(io, arena, &.{ archive, key }) != 0) return 1;
    if (try cmdVerify(io, arena, &.{ archive, pub_key }) != 0) return 1;
    // A flipped byte must fail the signature.
    const tampered = try arena.dupe(u8, first);
    tampered[tampered.len / 2] ^= 0x01;
    const tampered_path = try std.fmt.allocPrint(arena, "{s}/kit-tampered.glens", .{out});
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = tampered_path, .data = tampered });
    const sig_src = try std.fmt.allocPrint(arena, "{s}.sig", .{archive});
    const sig_dst = try std.fmt.allocPrint(arena, "{s}.sig", .{tampered_path});
    const sig_text = try std.Io.Dir.cwd().readFileAlloc(io, sig_src, arena, .limited(1 << 10));
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = sig_dst, .data = sig_text });
    if (try cmdVerify(io, arena, &.{ tampered_path, pub_key }) == 0) {
        std.debug.print("gosslens selftest: a tampered archive verified\n", .{});
        return 1;
    }
    std.debug.print("gosslens selftest: new, inspect, validate, pack (byte-identical twice), keygen, sign, verify and a refused tamper all hold\n", .{});
    return 0;
}

const t = std.testing;

test "the zip writer is deterministic and lays entries out sorted" {
    var a = [_]ZipEntry{ .{ .name = "b.txt", .data = "bee" }, .{ .name = "a.txt", .data = "ay" } };
    const first = try writeZip(t.allocator, &a);
    defer t.allocator.free(first);
    var b = [_]ZipEntry{ .{ .name = "a.txt", .data = "ay" }, .{ .name = "b.txt", .data = "bee" } };
    const second = try writeZip(t.allocator, &b);
    defer t.allocator.free(second);
    try t.expect(std.mem.eql(u8, first, second));
    try t.expect(std.mem.indexOf(u8, first, "a.txt").? < std.mem.indexOf(u8, first, "b.txt").?);
    try t.expectEqual(@as(u32, 0x04034b50), std.mem.readInt(u32, first[0..4], .little));
}

test "hex round-trips" {
    var arena = std.heap.ArenaAllocator.init(t.allocator);
    defer arena.deinit();
    const h = try hex(arena.allocator(), &.{ 0xde, 0xad, 0x00, 0xff });
    try t.expectEqualStrings("dead00ff", h);
    const back = try unhex(arena.allocator(), h);
    try t.expectEqualSlices(u8, &.{ 0xde, 0xad, 0x00, 0xff }, back);
}
