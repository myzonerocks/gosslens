//! Rebuilds .models from third_party/models.lock. Every model is pinned by
//! versioned url and digest; a fresh clone plus this tool reproduces the
//! model set bit for bit, and nothing under .models is ever committed.
//!
//!   fetch-models            fetch and verify everything the lock names
//!   fetch-models --check    verify only; exit 1 on anything missing or
//!                           tampered (part of the ci gate)

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

const Model = struct {
    name: []const u8,
    url: []const u8,
    sha256: []const u8,
    license: []const u8,
};

const Lock = struct {
    models: []const Model,
};

/// The largest model this tool holds in memory to hash. A transformer at full
/// precision runs to a third of a gigabyte, so a cap below that truncates the
/// read and the digest then disagrees for a reason that has nothing to do with
/// the bytes anybody published.
const max_model_bytes: usize = 1 << 30;

fn sha256Hex(data: []const u8) [64]u8 {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(data, &digest, .{});
    return std.fmt.bytesToHex(digest, .lower);
}

const Fetch = struct {
    arena: Allocator,
    io: Io,
    check_only: bool,
    failures: usize = 0,

    fn fail(f: *Fetch, comptime fmt: []const u8, args: anytype) void {
        f.failures += 1;
        std.debug.print("fetch-models: " ++ fmt ++ "\n", args);
    }

    /// Whether the file on disk hashes to what the lock pins. Silent: a file
    /// that is absent or wrong is the ordinary reason to download one.
    fn digestMatches(f: *Fetch, path: []const u8, expected: []const u8) bool {
        const data = Io.Dir.cwd().readFileAlloc(f.io, path, f.arena, .limited(max_model_bytes)) catch return false;
        return std.mem.eql(u8, &sha256Hex(data), expected);
    }

    /// The same question after a download, where a mismatch is a failure and
    /// the numbers belong in the message. A cap smaller than the file
    /// truncates the read, and a bare mismatch then points at whoever
    /// published the bytes rather than at the limit that caused it.
    fn digestMatchesDownload(f: *Fetch, path: []const u8, expected: []const u8) bool {
        const data = Io.Dir.cwd().readFileAlloc(f.io, path, f.arena, .limited(max_model_bytes)) catch |err| {
            f.fail("{s}: could not be read back to hash it ({s}); the limit is {d} bytes", .{ path, @errorName(err), max_model_bytes });
            return false;
        };
        if (std.mem.eql(u8, &sha256Hex(data), expected)) return true;
        f.fail("{s}: hashed {s} over {d} bytes, expected {s}", .{ path, sha256Hex(data), data.len, expected });
        return false;
    }

    fn licenseAllowed(license: []const u8) bool {
        // Permissive terms, attribution terms (met by third_party/MODEL-LICENSES.md),
        // and the non-commercial exceptions that record names there. A term not
        // listed is refused before a byte is fetched.
        for ([_][]const u8{ "Apache-2.0", "MIT", "BSD-3-Clause", "Public-domain-US-government", "CC-BY-4.0", "CC-BY-NC-4.0-exception" }) |allowed| {
            if (std.mem.eql(u8, license, allowed)) return true;
        }
        return false;
    }

    fn syncOne(f: *Fetch, model: Model) !void {
        if (!licenseAllowed(model.license)) {
            f.fail("{s}: license '{s}' is not on the allowlist", .{ model.name, model.license });
            return;
        }
        const path = try std.fmt.allocPrint(f.arena, ".models/{s}", .{model.name});
        if (std.fs.path.dirname(path)) |parent| {
            Io.Dir.cwd().createDirPath(f.io, parent) catch {}; // failure ignored: the write below reports a path that truly cannot be made
        }
        if (f.digestMatches(path, model.sha256)) {
            std.debug.print("fetch-models: {s} ok\n", .{model.name});
            return;
        }
        if (f.check_only) {
            f.fail("{s}: missing or tampered; run zig build fetch-models", .{model.name});
            return;
        }
        std.debug.print("fetch-models: fetching {s}\n", .{model.url});
        // The host drops connections and answers 504 often enough over twenty-odd
        // models to lose a whole lane, and neither is a code curl retries on its
        // own, so retry everything and wait long enough to outlast a short outage.
        const res = try std.process.run(f.arena, f.io, .{ .argv = &.{
            "curl",               "-fsSL",
            "--retry",            "5",
            "--retry-delay",      "5",
            "--retry-max-time",   "180",
            "--retry-all-errors", model.url,
            "-o",                 path,
        } });
        switch (res.term) {
            .exited => |code| if (code != 0) {
                f.fail("{s}: download failed: {s}", .{ model.name, res.stderr });
                return;
            },
            else => {
                f.fail("{s}: download terminated abnormally", .{model.name});
                return;
            },
        }
        if (!f.digestMatchesDownload(path, model.sha256)) {
            Io.Dir.cwd().deleteFile(f.io, path) catch {}; // failure ignored: the digest mismatch above is already fatal; a stale file is rejected the same way next run
        } else {
            std.debug.print("fetch-models: {s} synced\n", .{model.name});
        }
    }
};

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    _ = args.next();
    var check_only = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--check")) {
            check_only = true;
        } else {
            std.debug.print("fetch-models: unknown argument '{s}'\n", .{arg});
            return 2;
        }
    }

    var f: Fetch = .{ .arena = arena, .io = init.io, .check_only = check_only };

    const source = try Io.Dir.cwd().readFileAllocOptions(f.io, "third_party/models.lock", arena, .limited(1 << 16), .of(u8), 0);
    // The parser names the line and the reason; without printing them a bad lock file
    // reaches the caller as the word ParseZon and nothing else.
    var diagnostics: std.zon.parse.Diagnostics = .{ .errors = &.{} };
    const lock = std.zon.parse.fromSlice(Lock, .{
        .gpa = arena,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
    }) catch |err| {
        if (diagnostics.errors.len != 0) std.debug.print("{f}\n", .{diagnostics.fmt("third_party/models.lock")});
        return err;
    };

    if (!check_only) Io.Dir.cwd().createDirPath(f.io, ".models") catch {}; // failure ignored: the write below reports a path that truly cannot be made
    for (lock.models) |model| try f.syncOne(model);

    if (f.failures != 0) {
        std.debug.print("fetch-models: {d} failure(s)\n", .{f.failures});
        return 1;
    }
    return 0;
}

test "the license allowlist admits exactly the shipped terms" {
    try std.testing.expect(Fetch.licenseAllowed("Apache-2.0"));
    try std.testing.expect(Fetch.licenseAllowed("Public-domain-US-government"));
    try std.testing.expect(Fetch.licenseAllowed("CC-BY-4.0"));
    try std.testing.expect(Fetch.licenseAllowed("CC-BY-NC-4.0-exception"));
    try std.testing.expect(!Fetch.licenseAllowed("CC-BY-NC-4.0"));
    try std.testing.expect(!Fetch.licenseAllowed("GPL-3.0"));
    try std.testing.expect(!Fetch.licenseAllowed(""));
}

test "digests hash to the expected hex" {
    const hex = sha256Hex("abc");
    try std.testing.expectEqualStrings("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", &hex);
}
