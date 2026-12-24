//! Source-tracked gate. Enforces both directions of the repository's ignore
//! policy plus commit provenance, locally (git hooks) and in CI.
//!
//!   --staged            pre-commit: staged files through every check
//!   --tree              CI/local: all tracked files through every check
//!   --commit-msg <file> commit-msg hook: scan the message being written
//!   --log <range>       CI: scan commit messages in a rev range
//!   --diff <range>      CI: scan added lines in a rev range for comment hygiene
//!   --pr-title <file>   CI: scan a PR title for provenance, counts and shape
//!   --pr-body <file>    CI: scan a PR body for provenance and shape
//!
//! Direction one, outbound: no layer of ignore (repo, .git/info/exclude, or a
//! contributor's global file) may hide source this repository owns. Every
//! owned top-level tree must carry a `!tree/**` re-include in .gitignore, and
//! any file that is ignored must be ignored by this repository's own
//! .gitignore, never by a personal layer.
//!
//! Direction two, inbound: private docs, vendored trees, model weights, build
//! outputs, archives, and oversized binaries never enter history. History is
//! forever; the repository being private today proves nothing about tomorrow.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

/// The most one file this reads. The ABI crossed a megabyte in this wave and two
/// checks quietly stopped seeing it, which is a gate that reports green because it
/// did not look. Generous enough for every source file here, and a file past it is
/// reported rather than skipped.
const max_file_scan_bytes: usize = 8 << 20;
const max_staged_file_bytes: u64 = 4 << 20;

// Trees whose contents must never be committed. Anything staged under these
// prefixes was force-added past the ignore file.
const forbidden_prefixes = [_][]const u8{
    "docs/private/",
    ".models/",
    ".vendor/",
    ".vendor-archives/",
    "zig-out/",
    ".zig-cache/",
    ".local/",
};

// Path segments that only ever appear inside build detritus.
const forbidden_segments = [_][]const u8{
    "node_modules",
    "DerivedData",
    ".gradle",
    ".build",
};

// Artifact classes that are fetched or built, never tracked.
const forbidden_extensions = [_][]const u8{
    ".task", ".gguf", ".tflite", ".onnx",  ".safetensors",
    ".zip",  ".tar",  ".tgz",    ".xz",    ".gz",
    ".7z",   ".a",    ".so",     ".dylib", ".dll",
    ".o",    ".jar",  ".aar",    ".apk",   ".ipa",
    ".wasm", ".ptau", ".pt",     ".h5",    ".out",
    ".jpg",  ".jpeg", ".png",    ".webp",  ".bmp",
};

// Ignored-by-design prefixes that are skipped before the foreign-layer check;
// they hold thousands of cache files and are attributed to the repo ignore.
const design_ignored_prefixes = [_][]const u8{
    ".zig-cache/",
    "zig-out/",
    ".local/",
    ".vendor/",
    ".vendor-archives/",
    ".models/",
    ".git/",
};

// Provenance tokens are assembled from halves so this file never contains the
// literal strings it bans.
const banned_tokens = [_][]const u8{
    "cla" ++ "ude",
    "anthro" ++ "pic",
    "chat" ++ "gpt",
    "open" ++ "ai",
    "copi" ++ "lot",
    "gem" ++ "ini",
    "deep" ++ "seek",
    "co-auth" ++ "ored-by",
    "generated " ++ "with",
    "ai-gen" ++ "erated",
};

// Messages get a wider net than files: these tool and vendor names
// collide with ordinary source ("cursor: pointer") but have no place
// in a commit message or PR body, so they are banned there outright.
const banned_message_tokens = [_][]const u8{
    "cur" ++ "sor",
    "cod" ++ "ex",
    "dev" ++ "in",
    "aid" ++ "er",
    "winds" ++ "urf",
    "qw" ++ "en",
    "gr" ++ "ok",
    "lla" ++ "ma",
    "mist" ++ "ral",
    "gp" ++ "t",
    "openro" ++ "uter",
    "perple" ++ "xity",
    "assisted" ++ "-by",
    "generated" ++ "-by",
    "co-devel" ++ "oped-by",
    "pair-progr" ++ "ammed",
    "language " ++ "model",
    "ai " ++ "agent",
    "coding " ++ "agent",
    "coding " ++ "assistant",
};

// A comment states what the code does and why; it never narrates the
// investigation that led here (what was checked, how confident the
// author is, when it happened) or cites a planning document. These
// markers catch that shape on added comment lines - this project's own
// recurring mistake, not a hypothetical. Local-only material is caught
// by its directory, never by enumerating its filenames here.
const verbose_comment_markers = [_][]const u8{
    "verified",       "confirmed",     "not assumed",
    "found that",     "found a real",  "real finding",
    "real question",  "real, proven",  "real and proven",
    "owner-directed", "owner-ordered", "SPEC.md",
    "docs/private",
};

// A comment explains the one thing a reader can't already see; it is
// not an essay. A run of consecutive added comment lines past this is
// the project's own recurring mistake (a narrated investigation where
// a sentence would do), not a hypothetical.
const max_comment_block_lines: usize = 4;

// W7: a signature crossing C carries at most four scalar float
// parameters. A [3]/[4] float group crosses by pointer, since spilling
// past the argument registers is the x86 marshalling bug that corrupts
// the group. The fifth consecutive scalar float is the rejection line.
const max_scalar_float_params: usize = 4;

// The frozen public ABI ops that already shipped loose float spreads.
// Conformance pins their lowering; they migrate to by-pointer groups at
// the next ABI major, when the frozen surface may change shape.
const frozen_float_spread = [_][]const u8{
    "goss_session_brush_set_style",
    "goss_session_ar_brush_set_style",
    "goss_session_set_source_composite",
    "goss_session_grab",
    "goss_session_ar_brush_point",
    "goss_session_add_collider",
    "goss_session_erase_collider",
};

// W10: a reference-taking platform handle is acquired, released on
// replace, and released at destroy, all on an owning instance. A
// file-scope var holding one aliases every instance and outlives its
// paired release, so it is banned outright.
const platform_reference_tokens = [_][]const u8{
    "ANativeWindow",
    "AMediaCodec",
    "AMediaMuxer",
    "CVPixelBuffer",
    "CVMetalTexture",
    "IOSurface",
};

// W10, the paired form: a reference-taking acquire and its release live
// in the same file, so a file that acquires without ever naming the
// release cannot be pairing them at all.
const platform_acquire_release = [_]struct { acquire: []const u8, release: []const u8 }{
    .{ .acquire = "ANativeWindow_fromSurface", .release = "ANativeWindow_release" },
    .{ .acquire = "AMediaCodec_createInputSurface", .release = "ANativeWindow_release" },
};

// A PR body is a short paragraph, not a report: what changed and why,
// nothing about how the change was proven out. Modeled on how ghostty's
// own PRs read - three sentences, no headers, no checklist.
const counted_numbers = [_][]const u8{
    "two",       "three",    "four",     "five",    "six",
    "seven",     "eight",    "nine",     "ten",     "eleven",
    "twelve",    "thirteen", "fourteen", "fifteen", "sixteen",
    "seventeen", "eighteen", "nineteen", "twenty",  "thirty",
};
// Sets that grow. A platform or a backend count is the shape of the world
// rather than a tally, so neither is here.
const countable_nouns = [_][]const u8{
    "tools",  "ops",          "operations", "verbs",   "operators",
    "SDKs",   "proofs",       "checks",     "shapes",  "models",
    "tests",  "sections",     "fields",     "structs", "kinds",
    "stages", "entry points",
};
const abi_wiring_names = [_][]const u8{
    "abi_module",  "abi_tracking_module", "abi_conformance_module",
    "abi_android", "abi_ios",             "abi_wasm",
    "abi_em",
};
const max_pr_title_bytes: usize = 120;
const max_pr_body_lines: usize = 12;
const max_pr_body_bytes: usize = 900;

const banned_pr_body_headers = [_][]const u8{
    "summary",    "test plan",    "testing",    "changes",
    "overview",   "background",   "motivation", "what changed",
    "how tested", "verification",
};

const Seam = struct {
    module: []const u8,
    real: []const u8,
    substitutes: []const []const u8,
};

const seam_families = [_]Seam{
    .{ .module = "ml_infer", .real = "adapters/tracking/ml_infer.zig", .substitutes = &.{ "adapters/tracking/ml_infer_sync.zig", "adapters/tracking/ml_infer_stub.zig" } },
    .{ .module = "render", .real = "adapters/bgfx/render.zig", .substitutes = &.{"adapters/bgfx/render_stub.zig"} },
    .{ .module = "tracking", .real = "adapters/tracking/tracking.zig", .substitutes = &.{"adapters/tracking/tracking_stub.zig"} },
    .{ .module = "screen_capture", .real = "adapters/screen/screen_capture.zig", .substitutes = &.{"adapters/screen/screen_capture_stub.zig"} },
    .{ .module = "physics", .real = "adapters/physics/physics.zig", .substitutes = &.{"adapters/physics/physics_stub.zig"} },
    .{ .module = "media_video", .real = "adapters/media/video.zig", .substitutes = &.{"adapters/media/video_stub.zig"} },
    .{ .module = "image", .real = "adapters/image/image.zig", .substitutes = &.{"adapters/image/image_stub.zig"} },
    .{ .module = "audio_playback", .real = "adapters/audio/audio_playback.zig", .substitutes = &.{"adapters/audio/audio_playback_stub.zig"} },
};

const Gate = struct {
    arena: Allocator,
    io: Io,
    violations: std.ArrayList([]const u8) = .empty,
    /// Files this run looked at. A clean gate that says nothing is
    /// indistinguishable from one that examined nothing.
    examined: usize = 0,

    fn flag(g: *Gate, comptime fmt: []const u8, args: anytype) !void {
        try g.violations.append(g.arena, try std.fmt.allocPrint(g.arena, fmt, args));
    }

    fn git(g: *Gate, argv: []const []const u8, ok_codes: []const u8) ![]u8 {
        const res = std.process.run(g.arena, g.io, .{ .argv = argv }) catch |err| {
            std.debug.print("gate: cannot run {s}: {t}\n", .{ argv[0], err });
            return error.GitUnavailable;
        };
        switch (res.term) {
            .exited => |code| {
                if (std.mem.indexOfScalar(u8, ok_codes, code) == null) {
                    std.debug.print("gate: {s} exited {d}: {s}\n", .{ argv[1], code, res.stderr });
                    return error.GitFailed;
                }
            },
            else => {
                std.debug.print("gate: {s} terminated abnormally\n", .{argv[1]});
                return error.GitFailed;
            },
        }
        return res.stdout;
    }

    fn nulSeparated(g: *Gate, out: []u8) ![][]const u8 {
        var list: std.ArrayList([]const u8) = .empty;
        var it = std.mem.tokenizeScalar(u8, out, 0);
        while (it.next()) |p| try list.append(g.arena, p);
        return list.items;
    }

    // Direction one: the re-include list and the foreign-layer check.
    fn checkIgnoreIntegrity(g: *Gate) !void {
        const gitignore = Io.Dir.cwd().readFileAlloc(g.io, ".gitignore", g.arena, .limited(1 << 16)) catch {
            try g.flag("ignore-integrity: .gitignore missing at repo root", .{});
            return;
        };

        var root = try Io.Dir.cwd().openDir(g.io, ".", .{ .iterate = true });
        defer root.close(g.io);
        var dir_it = root.iterate();
        while (try dir_it.next(g.io)) |entry| {
            if (entry.kind != .directory) continue;
            if (entry.name.len == 0 or entry.name[0] == '.') continue;
            if (std.mem.eql(u8, entry.name, "zig-out")) continue;
            const line = try std.fmt.allocPrint(g.arena, "!{s}/**", .{entry.name});
            if (!hasLine(gitignore, line)) {
                try g.flag("ignore-integrity: owned tree '{s}' lacks a '{s}' re-include in .gitignore", .{ entry.name, line });
            }
        }

        const ignored_out = try g.git(&.{ "git", "ls-files", "--others", "--ignored", "--exclude-standard", "-z" }, &.{0});
        const ignored = try g.nulSeparated(ignored_out);

        var to_check: std.ArrayList([]const u8) = .empty;
        for (ignored) |path| {
            if (hasAnyPrefix(path, &design_ignored_prefixes)) continue;
            try to_check.append(g.arena, path);
        }

        var i: usize = 0;
        while (i < to_check.items.len) : (i += 50) {
            const chunk = to_check.items[i..@min(i + 50, to_check.items.len)];
            var argv: std.ArrayList([]const u8) = .empty;
            try argv.appendSlice(g.arena, &.{ "git", "check-ignore", "-v", "--" });
            try argv.appendSlice(g.arena, chunk);
            // exit 1 means nothing matched, which cannot happen for known-ignored paths
            const out = try g.git(argv.items, &.{ 0, 1 });
            var lines = std.mem.tokenizeScalar(u8, out, '\n');
            while (lines.next()) |line| {
                // <source>:<linenum>:<pattern>\t<pathname>
                const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
                const source = line[0 .. std.mem.indexOfScalar(u8, line[0..tab], ':') orelse continue];
                const path = line[tab + 1 ..];
                if (!std.mem.eql(u8, source, ".gitignore")) {
                    try g.flag("ignore-integrity: '{s}' is hidden by a foreign ignore layer ({s}); the repo .gitignore is the only authority", .{ path, source });
                }
            }
        }
    }

    // Direction two: nothing forbidden, no build detritus, no artifact
    // classes, nothing oversized.
    fn checkInbound(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            if (forbiddenPrefix(path)) |p| {
                try g.flag("inbound: '{s}' is inside forbidden tree '{s}'", .{ path, p });
                continue;
            }
            if (forbiddenSegment(path)) |s| {
                try g.flag("inbound: '{s}' contains build-detritus segment '{s}'", .{ path, s });
                continue;
            }
            if (forbiddenExtension(path)) |e| {
                try g.flag("inbound: '{s}' has forbidden artifact extension '{s}'", .{ path, e });
                continue;
            }
            const stat = Io.Dir.cwd().statFile(g.io, path, .{}) catch continue;
            if (stat.size > max_staged_file_bytes) {
                try g.flag("inbound: '{s}' is {d} bytes; files over {d} bytes are fetched via a tracked lock, not committed", .{ path, stat.size, max_staged_file_bytes });
            }
        }
    }

    fn checkFileProvenance(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            const stat = Io.Dir.cwd().statFile(g.io, path, .{}) catch continue;
            // Scan every byte the inbound cap admits: a file between the
            // old 1MB read limit and the 4MB inbound cap used to slip
            // provenance entirely while still entering history.
            if (stat.size > max_staged_file_bytes) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_staged_file_bytes)) catch continue;
            if (looksBinary(content)) continue;
            if (findBannedToken(content)) |tok| {
                try g.flag("provenance: '{s}' contains banned token '{s}'", .{ path, tok });
            }
        }
    }

    fn checkMessage(g: *Gate, message: []const u8, context: []const u8) !void {
        if (findBannedToken(message)) |tok| {
            try g.flag("provenance: {s} contains banned token '{s}'", .{ context, tok });
        }
        for (banned_message_tokens) |tok| {
            if (indexOfIgnoreCase(message, tok) != null) {
                try g.flag("provenance: {s} contains banned token '{s}'", .{ context, tok });
                break;
            }
        }
        if (findPhaseNomenclature(message)) |hit| {
            try g.flag("internal-plan: {s} names an internal delivery phase ('{s}'); describe the change, not the roadmap", .{ context, hit });
        }
    }

    // Scans added lines in a unified diff for comment-hygiene violations.
    // diff_args are appended to `git diff` (e.g. `--cached ...` for
    // staged, or a rev range for CI) so this one scanner serves both.
    fn checkCommentHygiene(g: *Gate, diff_args: []const []const u8) !void {
        var argv: std.ArrayList([]const u8) = .empty;
        try argv.appendSlice(g.arena, &.{ "git", "diff", "--diff-filter=ACMR", "-U0" });
        try argv.appendSlice(g.arena, diff_args);
        const out = try g.git(argv.items, &.{0});

        var current_path: []const u8 = "";
        var run_len: usize = 0;
        var run_first: []const u8 = "";

        var lines = std.mem.splitScalar(u8, out, '\n');
        while (lines.next()) |line| {
            if (std.mem.startsWith(u8, line, "+++ ")) {
                g.examined += 1;
                try g.flagOverlongCommentBlock(current_path, run_len, run_first);
                run_len = 0;
                const rest = line["+++ ".len..];
                current_path = if (std.mem.startsWith(u8, rest, "b/")) rest["b/".len..] else rest;
                continue;
            }
            const is_added = std.mem.startsWith(u8, line, "+") and !std.mem.startsWith(u8, line, "+++") and !isGeneratedWrapperScript(current_path) and !isProseFile(current_path);
            const content = if (is_added) line[1..] else "";
            const is_added_comment = is_added and isCommentLine(content);

            if (is_added_comment) {
                if (run_len == 0) run_first = std.mem.trim(u8, content, " \t");
                run_len += 1;
            } else {
                try g.flagOverlongCommentBlock(current_path, run_len, run_first);
                run_len = 0;
            }

            if (!is_added_comment) continue;
            if (findVerboseMarker(content)) |marker| {
                try g.flag("comment-hygiene: '{s}' has a verbose comment (matched '{s}'): {s}", .{ current_path, marker, std.mem.trim(u8, content, " \t") });
            }
            // Markdown is scanned whole by checkProseDashes; a comment in source
            // was read by nothing, which is how four files kept a long dash.
            const ctx = try std.fmt.allocPrint(g.arena, "the comment in '{s}'", .{current_path});
            try g.checkClauseDashes(content, ctx);
        }
        try g.flagOverlongCommentBlock(current_path, run_len, run_first);
    }

    /// A change that reaches a user says so under Unreleased. The release notes
    /// are that section, so a change with no line there ships without one.
    fn checkChangelog(g: *Gate, range: []const u8) !void {
        const out = try g.git(&.{ "git", "diff", "--diff-filter=ACMR", "--name-only", range }, &.{0});
        var shipped: ?[]const u8 = null;
        var logged = false;
        var it = std.mem.splitScalar(u8, out, '\n');
        while (it.next()) |raw| {
            const path = std.mem.trim(u8, raw, " \t\r");
            if (path.len == 0) continue;
            if (std.mem.eql(u8, path, changelog_path)) logged = true;
            if (shipped == null and shipsToUsers(path)) shipped = path;
        }
        if (shipped) |first| {
            if (!logged) try g.flag("changelog: '{s}' changes what ships without a line under Unreleased in {s}", .{ first, changelog_path });
        }
    }

    fn flagOverlongCommentBlock(g: *Gate, path: []const u8, run_len: usize, first_line: []const u8) !void {
        if (run_len <= max_comment_block_lines) return;
        try g.flag("comment-hygiene: '{s}' adds a {d}-line comment block starting '{s}'; say it in {d} lines or fewer", .{ path, run_len, first_line, max_comment_block_lines });
    }

    // A short paragraph: what changed and why, nothing about how it was
    // tested. No markdown headers, no checklist syntax, no banned
    // section words as a leading line - those are the report-shaped
    // tells this scanner exists to catch, not a style nitpick.
    fn checkProseShape(g: *Gate, text: []const u8, context: []const u8) !void {
        const trimmed = std.mem.trim(u8, text, " \t\r\n");
        if (trimmed.len > max_pr_body_bytes) {
            try g.flag("body-shape: {s} is {d} bytes; keep it to a short paragraph, under {d}", .{ context, trimmed.len, max_pr_body_bytes });
        }

        var line_count: usize = 0;
        var lines = std.mem.splitScalar(u8, trimmed, '\n');
        while (lines.next()) |line| {
            line_count += 1;
            const stripped = std.mem.trim(u8, line, " \t\r");
            if (std.mem.startsWith(u8, stripped, "#")) {
                try g.flag("body-shape: {s} uses a markdown header ('{s}'); write prose, not a report", .{ context, stripped });
            }
            if (isChecklistLine(stripped)) {
                try g.flag("body-shape: {s} has a checklist line ('{s}'); a test plan belongs in the PR run, not the body", .{ context, stripped });
            }
            const header_word = headerLikeLine(stripped);
            if (header_word) |w| {
                try g.flag("body-shape: {s} opens a section with '{s}'; write one paragraph instead", .{ context, w });
            }
        }
        if (line_count > max_pr_body_lines) {
            try g.flag("body-shape: {s} is {d} lines; keep it to {d} or fewer, like a short paragraph", .{ context, line_count, max_pr_body_lines });
        }
    }

    // A long dash (em-dash always, en-dash outside a number range) is a machine
    // writing tell. Flags each hit with a quote and the fix. Runs on doc prose,
    // commit messages, and PR bodies.
    fn checkClauseDashes(g: *Gate, text: []const u8, context: []const u8) !void {
        var from: usize = 0;
        while (nextBadDash(text, from)) |idx| {
            const snippet = clauseSnippet(text, idx);
            try g.flag("long-dash: {s} uses a long dash (\"{s}\"); a long dash reads as AI-written, so use a plain hyphen '-' or restructure the sentence. En-dashes are only for number ranges.", .{ context, snippet });
            from = idx + 3;
        }
    }

    // Every merged title in this repository is a plain sentence saying what changed, and
    // the only colons belong to a release prefix. A label with a flourish after it is
    // the shape this refuses: it reads as written by a machine, and nothing saw titles.
    fn checkTitleShape(g: *Gate, title: []const u8) !void {
        if (title.len == 0) {
            try g.flag("title-shape: the PR title is empty", .{});
            return;
        }
        if (title.len > max_pr_title_bytes) {
            try g.flag("title-shape: the PR title is {d} bytes; keep it to {d}, one plain sentence", .{ title.len, max_pr_title_bytes });
        }
        if (std.mem.indexOfScalar(u8, title, ':') != null and !std.mem.startsWith(u8, title, "release ")) {
            try g.flag("title-shape: '{s}' puts a label before a colon; say what changed in one plain sentence, the way every merged title here does", .{title});
        }
        for (counted_numbers) |number| {
            var at: usize = 0;
            while (indexOfWord(title, number, at)) |found| {
                at = found + number.len;
                if (nearbyCountable(title, at, &countable_nouns)) |noun| {
                    try g.flag("count-prose: the PR title says \"{s} {s}\"; name the thing, not how many", .{ number, noun });
                }
            }
        }
    }

    // The engine's own imports are the only truth about what an abi module needs, and
    // build.zig wires one per target by hand. Three had fallen behind at once, so android,
    // ios and emscripten could not compile and only android had a lane that said so.
    fn checkAbiWirings(g: *Gate) !void {
        const build_src = Io.Dir.cwd().readFileAlloc(g.io, "build.zig", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'build.zig' could not be read, so the abi wirings were compared against nothing", .{});
            return;
        };
        const abi_src = Io.Dir.cwd().readFileAlloc(g.io, "core/abi/abi.zig", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'core/abi/abi.zig' could not be read, so the abi wirings were compared against nothing", .{});
            return;
        };

        // What the engine imports, taken from the file itself rather than a list here.
        var needed: std.ArrayList([]const u8) = .empty;
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, abi_src, at, "@import(\"")) |found| {
            at = found + 9;
            const end = std.mem.indexOfScalarPos(u8, abi_src, at, '"') orelse break;
            const name = abi_src[at..end];
            if (std.mem.endsWith(u8, name, ".zig")) continue;
            if (std.mem.eql(u8, name, "std") or std.mem.eql(u8, name, "builtin")) continue;
            var seen = false;
            for (needed.items) |n| {
                if (std.mem.eql(u8, n, name)) seen = true;
            }
            if (!seen) try needed.append(g.arena, name);
        }

        for (abi_wiring_names) |wiring| {
            for (needed.items) |name| {
                if (wiringHas(build_src, wiring, name)) continue;
                try g.flag("abi-wiring: build.zig's '{s}' never imports '{s}', which the engine imports unconditionally; that target cannot compile", .{ wiring, name });
            }
        }
    }

    /// Whether one wiring is given a module, by an addImport or at creation.
    fn wiringHas(build_src: []const u8, wiring: []const u8, name: []const u8) bool {
        var buf: [256]u8 = undefined;
        const direct = std.fmt.bufPrint(&buf, "{s}.addImport(\"{s}\"", .{ wiring, name }) catch return true;
        if (std.mem.indexOf(u8, build_src, direct) != null) return true;
        // Creation-time imports sit inside the createModule call this wiring is assigned.
        var decl_buf: [128]u8 = undefined;
        const decl = std.fmt.bufPrint(&decl_buf, "{s} = b.createModule(", .{wiring}) catch return true;
        const start = std.mem.indexOf(u8, build_src, decl) orelse return false;
        const stop = std.mem.indexOfPos(u8, build_src, start, "\n    });") orelse build_src.len;
        var named_buf: [128]u8 = undefined;
        const named = std.fmt.bufPrint(&named_buf, ".name = \"{s}\"", .{name}) catch return true;
        return std.mem.indexOfPos(u8, build_src[0..stop], start, named) != null;
    }

    fn checkProseDashes(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            if (!isScannedProse(path)) continue;
            const stat = Io.Dir.cwd().statFile(g.io, path, .{}) catch continue;
            if (stat.size > max_file_scan_bytes) {
                try g.flag("unscanned: '{s}' is {d} bytes, past what this gate reads, so nothing checked it; split it or raise the bound deliberately", .{ path, stat.size });
                continue;
            }
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch continue;
            const ctx = try std.fmt.allocPrint(g.arena, "'{s}'", .{path});
            try g.checkClauseDashes(content, ctx);
        }
    }

    // The ledger and the audit are documents I write that git never sees, so no
    // path list named them and nothing read them for counts or long dashes.
    fn withAuthoredDocs(g: *Gate, paths: [][]const u8) ![][]const u8 {
        var out: std.ArrayList([]const u8) = .empty;
        try out.appendSlice(g.arena, paths);
        for (authored_docs) |path| {
            _ = Io.Dir.cwd().statFile(g.io, path, .{}) catch continue;
            try out.append(g.arena, path);
        }
        return out.items;
    }

    fn stagedPaths(g: *Gate) ![][]const u8 {
        const out = try g.git(&.{ "git", "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z" }, &.{0});
        return g.nulSeparated(out);
    }

    fn trackedPaths(g: *Gate) ![][]const u8 {
        const out = try g.git(&.{ "git", "ls-files", "-z" }, &.{0});
        return g.nulSeparated(out);
    }

    fn checkLogRange(g: *Gate, range: []const u8) !void {
        const out = try g.git(&.{ "git", "log", "--format=%H%x1f%B%x00", range }, &.{0});
        var records = std.mem.tokenizeScalar(u8, out, 0);
        while (records.next()) |rec| {
            const sep = std.mem.indexOfScalar(u8, rec, 0x1f) orelse continue;
            const sha = std.mem.trim(u8, rec[0..sep], "\n");
            const body = rec[sep + 1 ..];
            const ctx = try std.fmt.allocPrint(g.arena, "commit {s}", .{sha[0..@min(sha.len, 12)]});
            try g.checkMessage(body, ctx);
            try g.checkClauseDashes(body, ctx);
        }
    }

    // The exception stance is mechanical: every C++ TU build.zig compiles
    // either carries -fno-exceptions or its file shows a guard on every
    // extern "C" entry. Emcc-side compiles carry the flag in their own
    // argument arrays and have no unguarded extern "C" sources.
    fn checkBoundaryStance(g: *Gate) !void {
        const text = Io.Dir.cwd().readFileAlloc(g.io, "build.zig", g.arena, .limited(1 << 22)) catch {
            try g.flag("boundary: build.zig unreadable, cannot check the exception stance", .{});
            return;
        };
        const scopes = try splitFnScopes(g.arena, text);
        for (scopes) |scope| {
            // A compile-forwarding helper takes its flags as a parameter;
            // its stance is judged where it is called, not here.
            const signature = scope.body[0 .. std.mem.indexOfScalar(u8, scope.body, '\n') orelse scope.body.len];
            if (std.mem.indexOf(u8, signature, ", flags: []const []const u8") != null) continue;
            var scope_dynamic_checked = false;
            var search: usize = 0;
            while (std.mem.indexOfPos(u8, scope.body, search, "addCSourceFile(")) |at| {
                const open = at + "addCSourceFile".len;
                const args = balancedParens(scope.body, open) orelse {
                    search = at + 1;
                    continue;
                };
                search = open + 1 + args.len;
                const no_exceptions = try g.siteHasNoExceptions(scopes, scope, args);
                const literals = try collectStringLiterals(g.arena, args);
                var found_cxx = false;
                var found_other_source = false;
                for (literals) |lit| {
                    if (std.mem.indexOf(u8, lit, "{s}") != null) continue;
                    if (isExtensionToken(lit)) continue;
                    if (isCxxSourcePath(lit)) {
                        found_cxx = true;
                        const path = try g.resolveCompilePath(scope, lit);
                        if (no_exceptions) {
                            try g.verifyNoExceptionsTu(path);
                        } else {
                            try g.verifyGuardedTu(path);
                        }
                    } else if (std.mem.lastIndexOfScalar(u8, lit, '.') != null and std.mem.indexOfScalar(u8, lit, ' ') == null) {
                        found_other_source = true;
                    }
                }
                if (!found_cxx and !found_other_source and !no_exceptions and !scope_dynamic_checked) {
                    scope_dynamic_checked = true;
                    try g.verifyScopeDynamic(scope);
                }
            }
        }
    }

    // Stance for one addCSourceFile call: an inline flags literal decides
    // alone; a flags-building helper the call names decides next; the
    // enclosing function's own unconditional flag decides last.
    fn siteHasNoExceptions(g: *Gate, scopes: []const FnScope, scope: FnScope, args: []const u8) !bool {
        if (std.mem.indexOf(u8, args, "-fno-exceptions") != null) return true;
        if (std.mem.indexOf(u8, args, ".flags = &.{") != null) return false;
        for (scopes) |s| {
            if (s.name.len == 0) continue;
            const needle = try std.fmt.allocPrint(g.arena, "{s}(", .{s.name});
            if (std.mem.indexOf(u8, args, needle) != null and hasUnconditionalNoExceptions(s.body)) return true;
        }
        return hasUnconditionalNoExceptions(scope.body);
    }

    // Relative source names sit next to a root the same scope names in a
    // b.fmt pattern or include path; the joined path that exists wins.
    fn resolveCompilePath(g: *Gate, scope: FnScope, lit: []const u8) ![]const u8 {
        if (Io.Dir.cwd().statFile(g.io, lit, .{})) |_| return lit else |_| {}
        const roots = try collectStringLiterals(g.arena, scope.body);
        for (roots) |root_lit| {
            if (!std.mem.startsWith(u8, root_lit, ".vendor")) continue;
            var root = root_lit;
            if (std.mem.indexOf(u8, root, "{s}")) |cut| root = root[0..cut];
            root = std.mem.trimEnd(u8, root, "/");
            const joined = try std.fmt.allocPrint(g.arena, "{s}/{s}", .{ root, lit });
            if (Io.Dir.cwd().statFile(g.io, joined, .{})) |_| return joined else |_| {}
        }
        return lit;
    }

    // A dynamic compile loop without the flag: every C++ file the scope
    // names or globs must pass the per-file guard grep. A loop over only
    // C sources is out of scope and passes.
    fn verifyScopeDynamic(g: *Gate, scope: FnScope) !void {
        var found_cxx = false;
        var found_c = false;
        const scope_lits = try collectStringLiterals(g.arena, scope.body);
        for (scope_lits) |lit| {
            if (std.mem.indexOf(u8, lit, "{s}") != null) continue;
            if (isExtensionToken(lit)) continue;
            if (isCxxSourcePath(lit)) {
                found_cxx = true;
                try g.verifyGuardedTu(try g.resolveCompilePath(scope, lit));
            } else if (std.mem.endsWith(u8, lit, ".c") or std.mem.endsWith(u8, lit, ".m") or std.mem.endsWith(u8, lit, ".S")) {
                found_c = true;
            }
        }
        inline for (.{ "listFilesRecursive(b, ", "listFiles(b, ", "addCxxDir(b, " }) |marker| {
            const paren_at = comptime std.mem.indexOfScalar(u8, marker, '(').?;
            var from: usize = 0;
            while (std.mem.indexOfPos(u8, scope.body, from, marker)) |at| {
                from = at + marker.len;
                const call_args = balancedParens(scope.body, at + paren_at) orelse scope.body[at..@min(at + 200, scope.body.len)];
                const lits = try collectStringLiterals(g.arena, call_args);
                var dir: ?[]const u8 = null;
                var ext: []const u8 = ".cpp";
                for (lits) |lit| {
                    if (lit.len > 0 and lit[0] == '.' and std.mem.indexOfScalar(u8, lit, '/') == null) {
                        ext = lit;
                    } else if (dir == null and std.mem.indexOfScalar(u8, lit, '/') != null) {
                        dir = lit;
                    }
                }
                if (!isCxxSourcePath(ext)) continue;
                found_cxx = true;
                const d = dir orelse {
                    try g.flag("boundary: '{s}' compiles a C++ glob without -fno-exceptions and the directory is not a literal; add the flag", .{scope.name});
                    continue;
                };
                try g.verifyGuardedTree(d, ext);
            }
        }
        if (!found_cxx and !found_c) {
            try g.flag("boundary: '{s}' has a dynamic compile without -fno-exceptions that cannot be enumerated; add the flag", .{scope.name});
        }
    }

    fn verifyGuardedTree(g: *Gate, dir_path: []const u8, ext: []const u8) !void {
        var dir = Io.Dir.cwd().openDir(g.io, dir_path, .{ .iterate = true }) catch {
            try g.flag("boundary: cannot open '{s}' to check the exception stance of its compiles", .{dir_path});
            return;
        };
        defer dir.close(g.io);
        var it = dir.iterate();
        while (try it.next(g.io)) |entry| {
            const child = try std.fmt.allocPrint(g.arena, "{s}/{s}", .{ dir_path, entry.name });
            switch (entry.kind) {
                .directory => try g.verifyGuardedTree(child, ext),
                .file => if (std.mem.endsWith(u8, entry.name, ext)) try g.verifyGuardedTu(child),
                else => {},
            }
        }
    }

    // An exceptions-enabled TU with extern "C" entries: vendor files must
    // show a catch; first-party shims must guard every entry.
    fn verifyGuardedTu(g: *Gate, path: []const u8) !void {
        const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("boundary: cannot read '{s}' to check guards for its exceptions-enabled compile", .{path});
            return;
        };
        const entries = countLineAnchored(content, "extern \"C\"");
        if (entries == 0) return;
        if (std.mem.startsWith(u8, path, ".vendor/")) {
            if (std.mem.indexOf(u8, content, "catch") == null) {
                try g.flag("boundary: vendor TU '{s}' compiles with exceptions enabled, has extern \"C\" and no catch; give its flags -fno-exceptions", .{path});
            }
            return;
        }
        const total = std.mem.count(u8, content, "GOSS_SHIM_GUARD");
        const defines = std.mem.count(u8, content, "#define GOSS_SHIM_GUARD");
        const guards = total - defines;
        if (defines == 0 or guards < entries) {
            try g.flag("boundary: '{s}' compiles with exceptions enabled but its {d} extern \"C\" entries carry {d} GOSS_SHIM_GUARD guards; guard every entry or compile -fno-exceptions", .{ path, entries, guards });
        }
    }

    // A first-party -fno-exceptions TU with extern "C" entries opens with
    // the stance comment, so the file itself names what enforces it.
    fn verifyNoExceptionsTu(g: *Gate, path: []const u8) !void {
        if (std.mem.startsWith(u8, path, ".vendor/")) return;
        const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("boundary: cannot read '{s}' to check its stance comment", .{path});
            return;
        };
        if (countLineAnchored(content, "extern \"C\"") == 0) return;
        const first_line = content[0 .. std.mem.indexOfScalar(u8, content, '\n') orelse content.len];
        if (std.mem.indexOf(u8, first_line, "-fno-exceptions") == null) {
            try g.flag("boundary: '{s}' compiles -fno-exceptions but its first line does not state the stance and the build.zig site that sets it", .{path});
        }
    }

    // W7 mechanical check: no C-crossing signature carries more than four
    // consecutive scalar floats. Covers the public header and the physics
    // extern boundary; only the frozen public spreads are exempt.
    fn checkFloatCap(g: *Gate) !void {
        try g.checkFloatCapHeader("include/gosslens.h");
        try g.checkFloatCapExterns("adapters/physics/physics.zig");
    }

    // Every goss_ prototype in the C header: the identifier before a '('
    // names the callee, the balanced parens hold its parameters.
    fn checkFloatCapHeader(g: *Gate, path: []const u8) !void {
        const raw = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(1 << 20)) catch {
            try g.flag("float-cap: cannot read '{s}' to count scalar floats per signature", .{path});
            return;
        };
        const text = try stripCComments(g.arena, raw);
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            if (text[i] != '(') continue;
            var start = i;
            while (start > 0 and (std.ascii.isAlphanumeric(text[start - 1]) or text[start - 1] == '_')) start -= 1;
            const name = text[start..i];
            if (!std.mem.startsWith(u8, name, "goss_")) continue;
            const args = balancedParens(text, i) orelse continue;
            const run = maxConsecutiveScalarFloats(args, false);
            if (run > max_scalar_float_params and !isFrozenSpread(name)) {
                try g.flag("float-cap: '{s}' passes {d} consecutive scalar floats across C; pass the [3]/[4] group by pointer (const float*), the cap is {d}", .{ name, run, max_scalar_float_params });
            }
        }
    }

    // Every extern fn goss_ declaration in the physics shim boundary.
    fn checkFloatCapExterns(g: *Gate, path: []const u8) !void {
        const text = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(1 << 20)) catch {
            try g.flag("float-cap: cannot read '{s}' to count scalar floats per extern", .{path});
            return;
        };
        var lines = std.mem.splitScalar(u8, text, '\n');
        while (lines.next()) |line| {
            const trimmed = std.mem.trimStart(u8, line, " \t");
            if (!std.mem.startsWith(u8, trimmed, "extern fn goss_")) continue;
            const open = std.mem.indexOfScalar(u8, trimmed, '(') orelse continue;
            const name = std.mem.trim(u8, trimmed["extern fn ".len..open], " \t");
            const args = balancedParens(trimmed, open) orelse continue;
            const run = maxConsecutiveScalarFloats(args, true);
            if (run > max_scalar_float_params and !isFrozenSpread(name)) {
                try g.flag("float-cap: extern '{s}' passes {d} consecutive scalar f32 across C; pass the [3]/[4] group as *const [N]f32, the cap is {d}", .{ name, run, max_scalar_float_params });
            }
        }
    }

    // W3 mechanical check: a pub export fn returning ?*T or a status
    // cannot fail, so an errdefer in its body is dead code. The fix
    // moves the fallible work to a private fn; any errdefer inside an
    // export fn body across the tracked Zig sources fails here.
    fn checkExportErrdefer(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            if (!std.mem.endsWith(u8, path, ".zig")) continue;
            if (std.mem.startsWith(u8, path, ".vendor/")) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(1 << 22)) catch continue;
            var line_start: usize = 0;
            while (line_start < content.len) {
                const line_end = std.mem.indexOfScalarPos(u8, content, line_start, '\n') orelse content.len;
                const line = content[line_start..line_end];
                if (isExportFnSignature(line)) {
                    if (zigFnBody(content, line_start)) |body| {
                        if (zigCodeContainsWord(content[body.start..body.end], "errdefer")) {
                            try g.flag("export-errdefer: '{s}' has an errdefer inside an export fn (dead code there); split the fallible body into a private fn and return it `catch null`", .{path});
                        }
                    }
                }
                line_start = line_end + 1;
            }
        }
    }

    // W4 mechanical check: two ownership transfers in one return literal. The
    // first call empties its source on success, so an errdefer walking that
    // list protects nothing when the second one fails. Take each into a named
    // local with its own errdefer first.
    fn checkOwnershipTransfers(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            if (!std.mem.endsWith(u8, path, ".zig")) continue;
            if (std.mem.startsWith(u8, path, ".vendor/")) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(1 << 22)) catch continue;
            var lines = std.mem.splitScalar(u8, content, '\n');
            var number: usize = 0;
            while (lines.next()) |line| {
                number += 1;
                if (!movesTwoOwnedSlices(line)) continue;
                try g.flag("ownership-transfer: '{s}':{d} moves two owned slices out in one return; take each into a local with its own errdefer first", .{ path, number });
            }
        }
    }

    // W5 mechanical check: a create or acquire whose failure is swallowed. The
    // resource is already made by then, so an empty catch drops it; and a
    // parameter store whose failure is dropped degrades a node silently.
    fn checkSwallowedFailures(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            if (!std.mem.endsWith(u8, path, ".zig")) continue;
            if (std.mem.startsWith(u8, path, ".vendor/")) continue;
            // The harness may drop a failure a proof is deliberately ignoring.
            if (std.mem.startsWith(u8, path, "harness/")) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(1 << 22)) catch continue;
            var lines = std.mem.splitScalar(u8, content, '\n');
            var number: usize = 0;
            while (lines.next()) |line| {
                number += 1;
                if (!dropsFailureSilently(line)) continue;
                try g.flag("swallowed-failure: '{s}':{d} drops a failure with an empty catch; handle it, record it against the node, or say `// failure ignored: <reason>` on the line", .{ path, number });
            }
        }
    }

    // Shape three of the deferral list: a verb the scope declares and no op checks
    // is a permission that gates nothing, the same lie as a tool with no engine
    // behind it. Four of seven were like that when the audit started.
    fn checkVerbCoverage(g: *Gate) !void {
        const scope_src = Io.Dir.cwd().readFileAlloc(g.io, "core/perception/scope.zig", g.arena, .limited(max_file_scan_bytes)) catch return;
        const abi_src = Io.Dir.cwd().readFileAlloc(g.io, "core/abi/abi.zig", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'core/abi/abi.zig' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{});
            return;
        };

        const start = std.mem.indexOf(u8, scope_src, "pub const Verb = enum(u5) {") orelse return;
        const end = std.mem.indexOfPos(u8, scope_src, start, "\n};") orelse return;
        var lines = std.mem.splitScalar(u8, scope_src[start..end], '\n');
        _ = lines.next();
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t");
            if (line.len == 0 or std.mem.startsWith(u8, line, "//") or std.mem.startsWith(u8, line, "///")) continue;
            if (!std.mem.endsWith(u8, line, ",")) continue;
            const name = line[0 .. line.len - 1];
            if (name.len == 0 or std.mem.indexOfScalar(u8, name, ' ') != null) continue;
            var needle_buf: [128]u8 = undefined;
            const needle = std.fmt.bufPrint(&needle_buf, "allowsVerb(.{s})", .{name}) catch continue;
            if (std.mem.indexOf(u8, abi_src, needle) != null) continue;
            try g.flag("verb-gates-nothing: scope declares '{s}' and no op checks it; check it where it belongs or drop it, because a permission nothing enforces protects nothing", .{name});
        }
    }

    // Shape four, mechanical: a refusal that hides a path somebody could have
    // built. Every unsupported answer names its limit, either by sitting behind a
    // platform or capability condition or by saying so on the line, which is the
    // same shape the ignored-result and swallowed-failure rules already use.
    fn checkUnexplainedRefusals(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            if (!std.mem.endsWith(u8, path, ".zig")) continue;
            if (std.mem.startsWith(u8, path, ".vendor/")) continue;
            if (std.mem.startsWith(u8, path, "tools/")) continue;
            if (std.mem.endsWith(u8, path, "_stub.zig")) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch continue;
            var lines = std.mem.splitScalar(u8, content, '\n');
            var number: usize = 0;
            var prior: [4][]const u8 = @splat("");
            while (lines.next()) |line| {
                number += 1;
                defer {
                    prior[3] = prior[2];
                    prior[2] = prior[1];
                    prior[1] = prior[0];
                    prior[0] = line;
                }
                if (std.mem.indexOf(u8, line, "return .unsupported") == null) continue;
                if (std.mem.indexOf(u8, line, "unsupported:") != null) continue;
                var explained = false;
                for (prior) |earlier| {
                    for ([_][]const u8{ "comptime", "supported", "is_web", "builtin.os", "builtin.target", "builtin.abi", "have_", "null)", "orelse" }) |token| {
                        if (std.mem.indexOf(u8, earlier, token) != null) explained = true;
                    }
                }
                for ([_][]const u8{ "comptime", "supported", "is_web", "builtin.os" }) |token| {
                    if (std.mem.indexOf(u8, line, token) != null) explained = true;
                }
                if (explained) continue;
                try g.flag("unexplained-refusal: '{s}':{d} answers unsupported with no limit named; put it behind the capability check that makes it true, or say `// unsupported: <reason>` on the line", .{ path, number });
            }
        }
    }

    // Shape five, mechanical: a sentence that explains an absence. The loophole
    // vocabulary is allowed only where the paragraph names one of the four things
    // that may ever wait on the owner, which is a closed list.
    fn checkDeferralProse(g: *Gate, paths: []const []const u8) !void {
        // Postponement only. An absence with a real reason is legitimate prose, and
        // a reason that is merely false (the MCP paragraph that started this) is a
        // premise no check can test: that one is the reader's job at the sweep.
        const phrases = [_][]const u8{
            "will be built",       "in a later wave",   "in a future wave",
            "the next piece",      "left to the next",  "not yet wired",
            "not yet implemented", "not yet supported", "once the next",
            "when the next wave",  "deferred to",
        };
        const allowed = [_][]const u8{
            "physical device", "physical hardware", "physical iPhone",  "physical Android",
            "billing",         "credential",        "signing identity", "owner",
            "device lab",      "hardware the lab",
        };
        for (paths) |path| {
            if (!isMarkdownDoc(path)) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch continue;
            var paragraphs = std.mem.splitSequence(u8, content, "\n\n");
            while (paragraphs.next()) |paragraph| {
                for (phrases) |phrase| {
                    if (std.mem.indexOf(u8, paragraph, phrase) == null) continue;
                    var excused = false;
                    for (allowed) |word| {
                        if (std.mem.indexOf(u8, paragraph, word) != null) excused = true;
                    }
                    if (excused) continue;
                    try g.flag("deferral-prose: '{s}' says \"{s}\" without naming anything that may wait on the owner; build it, or name the money, credential, hardware or preference it waits on", .{ path, phrase });
                }
            }
        }
    }

    // A capability the engine reports and the header does not name is a bit a
    // consumer reads and cannot interpret; one the header names and the engine never
    // sets is a promise nothing keeps. Seven of the former shipped, reported by a
    // call whose own comment said half the engine had been invisible to it.
    fn checkCapabilityCoverage(g: *Gate) !void {
        const header = Io.Dir.cwd().readFileAlloc(g.io, "include/gosslens.h", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'include/gosslens.h' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{});
            return;
        };
        const abi_src = Io.Dir.cwd().readFileAlloc(g.io, "core/abi/abi.zig", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'core/abi/abi.zig' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{});
            return;
        };

        var declared: [64]bool = @splat(false);
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, header, at, "#define GOSS_CAP_")) |found| {
            at = found + 1;
            const shift = std.mem.indexOfPos(u8, header, found, "<< ") orelse continue;
            const bit = readNumber(header, shift + 3) orelse continue;
            if (bit < declared.len) declared[bit] = true;
        }

        var set: [64]bool = @splat(false);
        at = 0;
        while (std.mem.indexOfPos(u8, abi_src, at, "caps |= 1 << ")) |found| {
            at = found + 1;
            const bit = readNumber(abi_src, found + "caps |= 1 << ".len) orelse continue;
            if (bit < set.len) set[bit] = true;
        }

        for (0..declared.len) |bit| {
            if (set[bit] and !declared[bit]) {
                try g.flag("capability-coverage: the engine reports bit {d} and the header names no GOSS_CAP_ for it; a consumer reads a bit it cannot interpret", .{bit});
            }
            if (declared[bit] and !set[bit]) {
                try g.flag("capability-coverage: the header names a GOSS_CAP_ at bit {d} and the engine never sets it; a consumer waits on a capability nothing reports", .{bit});
            }
        }
    }

    // An event kind the header declares and nothing emits is a subscription that
    // never fires: a host waits for plane_added after submitting a room and learns
    // nothing. Declared and silent is the same defect as a permission that gates
    // nothing, and it was the largest one in this repository.
    fn checkEventCoverage(g: *Gate) !void {
        const header = Io.Dir.cwd().readFileAlloc(g.io, "include/gosslens.h", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'include/gosslens.h' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{});
            return;
        };
        const open = std.mem.indexOf(u8, header, "typedef enum goss_event_kind {") orelse return;
        const close = std.mem.indexOfPos(u8, header, open, "} goss_event_kind;") orelse return;
        const body = try stripLineComments(g.arena, header[open..close]);

        var sources: std.ArrayList([]const u8) = .empty;
        for (try g.trackedPaths()) |path| {
            if (!std.mem.endsWith(u8, path, ".zig")) continue;
            if (!std.mem.startsWith(u8, path, "core/") and !std.mem.startsWith(u8, path, "adapters/")) continue;
            const text = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch continue;
            // Test bodies removed rather than everything after the first test: a file
            // this size interleaves them with shipped code, and truncating at the first
            // one hid every emission below it. A kind only a test publishes is still a
            // kind the engine never sends.
            try sources.append(g.arena, try withoutTestBodies(g.arena, text));
        }

        var at: usize = 0;
        while (std.mem.indexOfPos(u8, body, at, "GOSS_EVENT_")) |found| {
            const start = found + "GOSS_EVENT_".len;
            var end = start;
            while (end < body.len and isWordByte(body[end])) end += 1;
            at = end;
            const upper = body[start..end];
            const lower = try std.ascii.allocLowerString(g.arena, upper);
            var needle: [128]u8 = undefined;
            const dotted = std.fmt.bufPrint(&needle, ".{s}", .{lower}) catch continue;
            var emitted = false;
            for (sources.items) |text| {
                if (indexOfWord(text, dotted, 0) != null) emitted = true;
            }
            if (!emitted) try g.flag("event-coverage: the header declares GOSS_EVENT_{s} and nothing in core or adapters names it; a host subscribing to it waits for something that never happens", .{upper});
        }
    }

    // A record section the engine writes and the schema does not declare has no
    // layout, so the projection reports its byte count instead of its fields and the
    // baseline pins nothing. The lens section sat that way with a document describing
    // a third thing. Both directions are checked: declared and unwritten is as bad.
    fn textOf(value: ?std.json.Value) ?[]const u8 {
        const v = value orelse return null;
        return switch (v) {
            .string => |t| if (t.len == 0) null else t,
            else => null,
        };
    }

    fn checkStandardsRegister(g: *Gate) !void {
        const path = "docs/standards-register.json";
        const src = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: '{s}' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{path});
            return;
        };
        var parsed = std.json.parseFromSlice(std.json.Value, g.arena, src, .{}) catch {
            try g.flag("standards-register: '{s}' is not readable as json", .{path});
            return;
        };
        defer parsed.deinit();
        const entries = switch (parsed.value) {
            .object => |root| root.get("entries") orelse {
                try g.flag("standards-register: no entries", .{});
                return;
            },
            else => {
                try g.flag("standards-register: the register is not an object", .{});
                return;
            },
        };
        const list = switch (entries) {
            .array => |a| a.items,
            else => {
                try g.flag("standards-register: entries is not a list", .{});
                return;
            },
        };
        for (list) |item| {
            const entry = switch (item) {
                .object => |o| o,
                else => {
                    try g.flag("standards-register: an entry is not an object", .{});
                    continue;
                },
            };
            const id = textOf(entry.get("id")) orelse {
                try g.flag("standards-register: an entry has no id", .{});
                continue;
            };
            for ([_][]const u8{ "domain", "specification", "publisher", "edition", "url", "class", "status", "scope", "licensing" }) |field| {
                if (textOf(entry.get(field)) == null) {
                    try g.flag("standards-register: '{s}' has no {s}", .{ id, field });
                }
            }
            const status = textOf(entry.get("status")) orelse continue;
            var known = false;
            for ([_][]const u8{ "intent", "partial", "qualified", "unsupported" }) |allowed| {
                if (std.mem.eql(u8, status, allowed)) known = true;
            }
            if (!known) {
                try g.flag("standards-register: '{s}' claims status '{s}', which is not one the register defines", .{ id, status });
            }
            const tests = switch (entry.get("tests") orelse .null) {
                .array => |a| a.items.len,
                else => 0,
            };
            if (std.mem.eql(u8, status, "qualified")) {
                if (tests == 0) {
                    try g.flag("standards-register: '{s}' says qualified and names no test; evidence is what qualified means", .{id});
                }
                if (std.mem.eql(u8, textOf(entry.get("edition")) orelse "", "unpinned")) {
                    try g.flag("standards-register: '{s}' says qualified against an unpinned edition", .{id});
                }
            }
            if (std.mem.eql(u8, status, "intent") and tests != 0) {
                try g.flag("standards-register: '{s}' says intent and names a test; it is at least partial", .{id});
            }
        }
    }

    fn checkRecordSections(g: *Gate) !void {
        const schema_src = Io.Dir.cwd().readFileAlloc(g.io, "core/perception/schema.zig", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'core/perception/schema.zig' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{});
            return;
        };
        const abi_src = Io.Dir.cwd().readFileAlloc(g.io, "core/abi/abi.zig", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'core/abi/abi.zig' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{});
            return;
        };

        var declared: std.ArrayList([]const u8) = .empty;
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, schema_src, at, ".tag = .")) |found| {
            const start = found + ".tag = .".len;
            var end = start;
            while (end < schema_src.len and isWordByte(schema_src[end])) end += 1;
            at = end;
            try declared.append(g.arena, schema_src[start..end]);
        }

        var written: std.ArrayList([]const u8) = .empty;
        at = 0;
        while (std.mem.indexOfPos(u8, abi_src, at, "beginSection(.")) |found| {
            const start = found + "beginSection(.".len;
            var end = start;
            while (end < abi_src.len and isWordByte(abi_src[end])) end += 1;
            at = end;
            try written.append(g.arena, abi_src[start..end]);
        }

        for (written.items) |name| {
            var found_it = false;
            for (declared.items) |other| {
                if (std.mem.eql(u8, name, other)) found_it = true;
            }
            if (!found_it) try g.flag("record-section: the engine writes '{s}' and core/perception/schema.zig declares no layout for it; a reader gets a byte count instead of fields", .{name});
        }
        for (declared.items) |name| {
            var found_it = false;
            for (written.items) |other| {
                if (std.mem.eql(u8, name, other)) found_it = true;
            }
            if (!found_it) try g.flag("record-section: schema.zig declares '{s}' and nothing writes it; a reader cannot tell an empty answer from one this build never produced", .{name});
        }
    }

    // A count in published prose is a second source of truth with nothing holding it
    // to the first: wrong the moment the set changes, and no test notices.
    fn checkCountProse(g: *Gate, paths: []const []const u8) !void {
        const numbers = counted_numbers;
        const countable = countable_nouns;
        for (paths) |path| {
            // Only documents that describe the surface as it stands: a count inside a
            // dated ledger entry records what was true that day and is never rewritten,
            // so it cannot go stale, which is the whole reason for this rule.
            if (!isMarkdownDoc(path)) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch continue;
            for (numbers) |number| {
                var at: usize = 0;
                while (indexOfWord(content, number, at)) |found| {
                    at = found + number.len;
                    if (nearbyCountable(content, at, &countable)) |noun| {
                        try g.flag("count-prose: '{s}' says \"{s} {s}\"; name the thing, not how many, so the set can grow without a document going stale", .{ path, number, noun });
                    }
                }
            }
        }
    }

    // A core module nothing imports is one nobody can use, whatever its tests say:
    // the spatial rail sat that way with a passing suite. Scoped to `core/`, since a
    // program root and a seam substitute are reached by something other than an
    // import and neither is a mistake.
    fn checkOrphanModules(g: *Gate) !void {
        const build_zig = Io.Dir.cwd().readFileAlloc(g.io, "build.zig", g.arena, .limited(max_file_scan_bytes)) catch {
            try g.flag("unreadable: 'build.zig' could not be read, so this check saw nothing; a check that cannot see its subject is not a check", .{});
            return;
        };

        var roots: std.ArrayList([]const u8) = .empty;
        var at: usize = 0;
        while (std.mem.indexOfPos(u8, build_zig, at, "b.path(\"")) |found| {
            at = found + 8;
            const close = std.mem.indexOfScalarPos(u8, build_zig, at, '"') orelse break;
            const root = build_zig[at..close];
            at = close;
            if (!std.mem.startsWith(u8, root, "core/")) continue;
            if (!std.mem.endsWith(u8, root, ".zig")) continue;
            if (!isModuleRoot(build_zig, found)) continue;
            var already = false;
            for (roots.items) |have| {
                if (std.mem.eql(u8, have, root)) already = true;
            }
            if (!already) try roots.append(g.arena, root);
        }
        if (roots.items.len == 0) return;

        const reached = try g.arena.alloc(bool, roots.items.len);
        @memset(reached, false);

        // Every tracked file read once, against every root: the other way round is
        // one read per root per file, which is thousands of reads of the same bytes.
        const paths = try g.trackedPaths();
        for (paths) |path| {
            if (!std.mem.endsWith(u8, path, ".zig")) continue;
            if (std.mem.startsWith(u8, path, ".vendor/")) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch continue;
            for (roots.items, 0..) |root, i| {
                if (reached[i]) continue;
                if (std.mem.eql(u8, path, root)) continue;
                if (importsRoot(content, path, root)) reached[i] = true;
            }
        }

        for (roots.items, 0..) |root, i| {
            if (reached[i]) continue;
            try g.flag("orphan-module: nothing imports '{s}'; a core module only a test can reach is one nobody can use, so import it where it belongs or delete it", .{root});
        }
    }

    // A module swapped per target is only a seam if every substitute answers what
    // the tree asks of it: the wasm build broke on four names the real adapter
    // exported and its synchronous twin did not. The asking side decides.
    fn checkSeamParity(g: *Gate) !void {
        const paths = try g.trackedPaths();
        for (seam_families) |seam| {
            var used: std.ArrayList([]const u8) = .empty;
            for (paths) |path| {
                if (!std.mem.endsWith(u8, path, ".zig")) continue;
                if (std.mem.eql(u8, path, seam.real)) continue;
                if (std.mem.startsWith(u8, path, ".vendor/")) continue;
                var is_substitute = false;
                for (seam.substitutes) |sub| {
                    if (std.mem.eql(u8, path, sub)) is_substitute = true;
                }
                if (is_substitute) continue;
                const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(max_file_scan_bytes)) catch continue;
                const binding = importBinding(content, seam.module) orelse continue;
                try collectMemberUses(g, content, binding, &used);
            }
            if (used.items.len == 0) continue;
            for (seam.substitutes) |sub| {
                const content = Io.Dir.cwd().readFileAlloc(g.io, sub, g.arena, .limited(max_file_scan_bytes)) catch continue;
                for (used.items) |name| {
                    if (declaresPublic(content, name)) continue;
                    try g.flag("seam-parity: '{s}' has no pub '{s}', and the tree reaches for '{s}.{s}'; a substituted module answers every name the real one does", .{ sub, name, seam.module, name });
                }
            }
        }
    }

    // W9 mechanical check: a vendor call whose return encodes failure, ignored
    // with no reason. Discarding one is allowed when the line says why.
    fn checkIgnoredVendorResults(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            if (!std.mem.endsWith(u8, path, ".zig")) continue;
            if (!std.mem.startsWith(u8, path, "adapters/")) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(1 << 22)) catch continue;
            var lines = std.mem.splitScalar(u8, content, '\n');
            var number: usize = 0;
            while (lines.next()) |line| {
                number += 1;
                if (!ignoresVendorResult(line)) continue;
                try g.flag("ignored-vendor-result: '{s}':{d} discards a vendor call's result; check it, or say `// result ignored: <reason>` on the line", .{ path, number });
            }
        }
    }

    // W10 mechanical check: a file-scope var holding a platform
    // reference aliases every instance and outlives its paired release.
    // Per-instance handles live on the instance struct; a top-level var
    // naming one of the reference-taking platform types is banned.
    fn checkPlatformReferences(g: *Gate, paths: []const []const u8) !void {
        for (paths) |path| {
            const is_zig = std.mem.endsWith(u8, path, ".zig");
            const is_objc = std.mem.endsWith(u8, path, ".mm") or std.mem.endsWith(u8, path, ".m");
            if (!is_zig and !is_objc) continue;
            if (std.mem.startsWith(u8, path, ".vendor/")) continue;
            const content = Io.Dir.cwd().readFileAlloc(g.io, path, g.arena, .limited(1 << 22)) catch continue;
            var lines = std.mem.splitScalar(u8, content, '\n');
            while (lines.next()) |line| {
                if (line.len == 0 or line[0] == ' ' or line[0] == '\t') continue;
                if (!isFileScopeVar(line, is_zig)) continue;
                for (platform_reference_tokens) |tok| {
                    if (std.mem.indexOf(u8, line, tok) != null) {
                        try g.flag("platform-ref: '{s}' holds '{s}' in a file-scope var; a platform reference lives on the owning instance, released on replace and at destroy, never in a global", .{ path, tok });
                        break;
                    }
                }
            }
            for (platform_acquire_release) |pair| {
                if (std.mem.indexOf(u8, content, pair.acquire) != null and std.mem.indexOf(u8, content, pair.release) == null) {
                    try g.flag("platform-ref: '{s}' calls '{s}' but never '{s}'; the acquire and its release must both be visible in the file that owns the handle", .{ path, pair.acquire, pair.release });
                }
            }
        }
    }
};

// A column-zero export fn definition line, `export fn` or `pub export
// fn`; an indented one is not a top-level export.
fn isExportFnSignature(line: []const u8) bool {
    if (line.len == 0 or line[0] == ' ' or line[0] == '\t') return false;
    return std.mem.startsWith(u8, line, "export fn ") or std.mem.startsWith(u8, line, "pub export fn ");
}

// A file-scope variable declaration: a Zig top-level `var`/`pub var`/
// `threadlocal var`, or an ObjC++ file-scope `static`. Const bindings
// and extern fn decls do not hold a mutable acquired reference.
fn isFileScopeVar(line: []const u8, is_zig: bool) bool {
    if (is_zig) {
        return std.mem.startsWith(u8, line, "var ") or
            std.mem.startsWith(u8, line, "pub var ") or
            std.mem.startsWith(u8, line, "threadlocal var ") or
            std.mem.startsWith(u8, line, "pub threadlocal var ");
    }
    return std.mem.startsWith(u8, line, "static ");
}

fn isFrozenSpread(name: []const u8) bool {
    for (frozen_float_spread) |f| {
        if (std.mem.eql(u8, name, f)) return true;
    }
    return false;
}

// The longest run of adjacent scalar-float parameters in an argument
// list. A pointer or array parameter (the by-pointer group) breaks the
// run, as does any non-float. `zig` picks the f32 spelling.
fn maxConsecutiveScalarFloats(args: []const u8, zig: bool) usize {
    var best: usize = 0;
    var cur: usize = 0;
    var it = std.mem.splitScalar(u8, args, ',');
    while (it.next()) |raw| {
        const param = std.mem.trim(u8, raw, " \t\r\n");
        if (param.len == 0) continue;
        const scalar = if (zig) isZigScalarFloat(param) else isCScalarFloat(param);
        if (scalar) {
            cur += 1;
            if (cur > best) best = cur;
        } else {
            cur = 0;
        }
    }
    return best;
}

// A C parameter that is a bare `float`: a pointer or array is the
// by-pointer form and does not count.
fn isCScalarFloat(param: []const u8) bool {
    if (std.mem.indexOfScalar(u8, param, '*') != null) return false;
    if (std.mem.indexOfScalar(u8, param, '[') != null) return false;
    var toks = std.mem.tokenizeAny(u8, param, " \t");
    while (toks.next()) |tok| {
        if (std.mem.eql(u8, tok, "float")) return true;
    }
    return false;
}

// A Zig extern parameter whose type is exactly `f32`; `*const [3]f32`
// and `[*]const f32` are the by-pointer forms and do not count.
fn isZigScalarFloat(param: []const u8) bool {
    const colon = std.mem.indexOfScalar(u8, param, ':') orelse return false;
    const ty = std.mem.trim(u8, param[colon + 1 ..], " \t\r\n");
    return std.mem.eql(u8, ty, "f32");
}

// Blanks C block and line comments so a '(' or the word float inside a
// comment cannot be read as part of a signature.
fn stripCComments(arena: Allocator, text: []const u8) ![]u8 {
    const out = try arena.alloc(u8, text.len);
    var n: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        if (i + 1 < text.len and text[i] == '/' and text[i + 1] == '*') {
            i += 2;
            while (i + 1 < text.len and !(text[i] == '*' and text[i + 1] == '/')) i += 1;
            i = @min(i + 2, text.len);
            out[n] = ' ';
            n += 1;
            continue;
        }
        if (i + 1 < text.len and text[i] == '/' and text[i + 1] == '/') {
            while (i < text.len and text[i] != '\n') i += 1;
            continue;
        }
        out[n] = text[i];
        n += 1;
        i += 1;
    }
    return out[0..n];
}

const FnBody = struct { start: usize, end: usize };

// The brace-delimited body of a fn whose signature begins at
// `sig_start`: past its parameter parens to the opening brace, then to
// the matching close. Null if either delimiter never resolves.
fn zigFnBody(text: []const u8, sig_start: usize) ?FnBody {
    const paren_open = std.mem.indexOfScalarPos(u8, text, sig_start, '(') orelse return null;
    const params = balancedParens(text, paren_open) orelse return null;
    const after_params = paren_open + 1 + params.len + 1;
    const brace = std.mem.indexOfScalarPos(u8, text, after_params, '{') orelse return null;
    const end = matchBrace(text, brace) orelse return null;
    return .{ .start = brace, .end = end };
}

// The index just past the brace matching the one at `open`, counting
// depth while skipping Zig strings, char literals, and comments so a
// brace inside any of those never moves the count.
fn matchBrace(text: []const u8, open: usize) ?usize {
    var depth: usize = 0;
    var i = open;
    while (i < text.len) {
        if (skipZigTrivia(text, i)) |next| {
            i = next;
            continue;
        }
        switch (text[i]) {
            '{' => depth += 1,
            '}' => {
                depth -= 1;
                if (depth == 0) return i + 1;
            },
            else => {},
        }
        i += 1;
    }
    return null;
}

// True when `word` appears as a whole token in `text` outside any
// string, char literal, or comment; keyword scans use it so a match in
// a literal is never a hit.
fn zigCodeContainsWord(text: []const u8, word: []const u8) bool {
    var i: usize = 0;
    while (i < text.len) {
        if (skipZigTrivia(text, i)) |next| {
            i = next;
            continue;
        }
        if (std.mem.startsWith(u8, text[i..], word)) {
            const before_ok = i == 0 or !isIdentChar(text[i - 1]);
            const after = i + word.len;
            const after_ok = after >= text.len or !isIdentChar(text[after]);
            if (before_ok and after_ok) return true;
        }
        i += 1;
    }
    return false;
}

/// How many times a word appears in code, skipping strings and comments. The
/// counting sibling of zigCodeContainsWord.
fn zigCodeCountWord(text: []const u8, word: []const u8) usize {
    var found: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        if (skipZigTrivia(text, i)) |next| {
            i = next;
            continue;
        }
        if (std.mem.startsWith(u8, text[i..], word)) {
            const before_ok = i == 0 or !isIdentChar(text[i - 1]);
            const after = i + word.len;
            const after_ok = after >= text.len or !isIdentChar(text[after]);
            if (before_ok and after_ok) {
                found += 1;
                i = after;
                continue;
            }
        }
        i += 1;
    }
    return found;
}

// If `text[i]` opens a Zig line comment, multiline string, string, or
// char literal, the index just past it; otherwise null. One skipper
// backs both the brace matcher and the keyword scan.
fn skipZigTrivia(text: []const u8, i: usize) ?usize {
    const ch = text[i];
    if (ch == '/' and i + 1 < text.len and text[i + 1] == '/') {
        return std.mem.indexOfScalarPos(u8, text, i, '\n') orelse text.len;
    }
    if (ch == '\\' and i + 1 < text.len and text[i + 1] == '\\') {
        return std.mem.indexOfScalarPos(u8, text, i, '\n') orelse text.len;
    }
    if (ch == '"') return scanQuoted(text, i, '"');
    if (ch == '\'') return scanQuoted(text, i, '\'');
    return null;
}

// The index just past a quote-delimited literal opening at `i`,
// honoring backslash escapes.
fn scanQuoted(text: []const u8, i: usize, quote: u8) usize {
    var j = i + 1;
    while (j < text.len and text[j] != quote) : (j += 1) {
        if (text[j] == '\\') j += 1;
    }
    return @min(j + 1, text.len);
}

fn indexOfIgnoreCase(haystack: []const u8, needle: []const u8) ?usize {
    if (needle.len > haystack.len) return null;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.startsWithIgnoreCase(haystack[i..], needle)) return i;
    }
    return null;
}

/// The local name a file binds a module to, so `ml.Bounds` is found whether the
/// file wrote `const ml_infer = @import("ml_infer")` or shortened it.
fn importBinding(content: []const u8, module: []const u8) ?[]const u8 {
    var needle_buf: [128]u8 = undefined;
    const needle = std.fmt.bufPrint(&needle_buf, "@import(\"{s}\")", .{module}) catch return null;
    var search: usize = 0;
    while (std.mem.indexOfPos(u8, content, search, needle)) |at| {
        search = at + needle.len;
        var line_start = at;
        while (line_start > 0 and content[line_start - 1] != '\n') line_start -= 1;
        const line = content[line_start..at];
        const eq = std.mem.lastIndexOfScalar(u8, line, '=') orelse continue;
        var name_end = eq;
        while (name_end > 0 and (line[name_end - 1] == ' ' or line[name_end - 1] == '\t')) name_end -= 1;
        var name_start = name_end;
        while (name_start > 0 and isIdentChar(line[name_start - 1])) name_start -= 1;
        if (name_start == name_end) continue;
        return line[name_start..name_end];
    }
    return null;
}

/// Every `<binding>.<name>` the file's code reaches for, deduplicated. Comments
/// and string literals are cut first: a doc comment naming a node type and an
/// import path both read as uses otherwise, and neither is one.
fn collectMemberUses(g: *Gate, content: []const u8, binding: []const u8, out: *std.ArrayList([]const u8)) !void {
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |raw| {
        const line = try codeOf(g.arena, raw);
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, line, search, binding)) |at| {
            search = at + binding.len;
            if (at > 0 and isIdentChar(line[at - 1])) continue;
            const after = at + binding.len;
            if (after >= line.len or line[after] != '.') continue;
            var end = after + 1;
            while (end < line.len and isIdentChar(line[end])) end += 1;
            if (end == after + 1) continue;
            const name = line[after + 1 .. end];
            var seen = false;
            for (out.items) |have| {
                if (std.mem.eql(u8, have, name)) seen = true;
            }
            if (!seen) try out.append(g.arena, name);
        }
    }
}

/// A line with its comment dropped and its string literals blanked, so only code
/// is read: a doc comment naming a node type and an import path both look like
/// uses otherwise, and neither is one.
fn codeOf(arena: Allocator, line: []const u8) ![]const u8 {
    const out = try arena.alloc(u8, line.len);
    var i: usize = 0;
    var in_string = false;
    while (i < line.len) : (i += 1) {
        if (in_string) {
            out[i] = ' ';
            if (line[i] == '\\' and i + 1 < line.len) {
                i += 1;
                out[i] = ' ';
                continue;
            }
            if (line[i] == '"') in_string = false;
            continue;
        }
        if (line[i] == '"') {
            in_string = true;
            out[i] = ' ';
            continue;
        }
        if (line[i] == '/' and i + 1 < line.len and line[i + 1] == '/') return out[0..i];
        out[i] = line[i];
    }
    return out;
}

/// Whether a file declares a name publicly at file scope. The substitutes are
/// flat by design, so a top-level `pub const`, `pub fn` or `pub var` is the
/// whole question.
fn declaresPublic(content: []const u8, name: []const u8) bool {
    for ([_][]const u8{ "pub const ", "pub fn ", "pub var ", "pub threadlocal var " }) |prefix| {
        var search: usize = 0;
        while (std.mem.indexOfPos(u8, content, search, prefix)) |at| {
            search = at + prefix.len;
            if (at != 0 and content[at - 1] != '\n') continue;
            const rest = content[at + prefix.len ..];
            if (!std.mem.startsWith(u8, rest, name)) continue;
            if (rest.len > name.len and isIdentChar(rest[name.len])) continue;
            return true;
        }
    }
    return false;
}

/// Whether this file reaches that module root: by module name from anywhere, or by
/// file name from inside the root's own package, which is how a package root
/// gathers what it exports. Either way something can call it.
fn importsRoot(content: []const u8, path: []const u8, root: []const u8) bool {
    const slash = std.mem.lastIndexOfScalar(u8, root, '/') orelse return true;
    const dir = root[0..slash];
    const file = root[slash + 1 ..];
    const stem = file[0 .. file.len - 4];

    var buf: [512]u8 = undefined;
    if (std.mem.startsWith(u8, path, dir)) {
        const by_file = std.fmt.bufPrint(&buf, "@import(\"{s}\")", .{file}) catch return true;
        if (std.mem.indexOf(u8, content, by_file) != null) return true;
    }
    const by_module = std.fmt.bufPrint(&buf, "@import(\"{s}\")", .{stem}) catch return true;
    return std.mem.indexOf(u8, content, by_module) != null;
}

/// Whether a `b.path("...")` sits in a module construction rather than in a C
/// compile or an asset step. The marker is the field it fills.
fn isModuleRoot(build_zig: []const u8, at: usize) bool {
    var line_start = at;
    while (line_start > 0 and build_zig[line_start - 1] != '\n') line_start -= 1;
    var line_end = at;
    while (line_end < build_zig.len and build_zig[line_end] != '\n') line_end += 1;
    return std.mem.indexOf(u8, build_zig[line_start..line_end], "root_source_file") != null;
}

fn isIdentChar(ch: u8) bool {
    return std.ascii.isAlphanumeric(ch) or ch == '_';
}

pub fn main(init: std.process.Init) !u8 {
    const arena = init.arena.allocator();
    var g: Gate = .{ .arena = arena, .io = init.io };

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, arena);
    _ = args.next(); // program path
    const mode = args.next() orelse {
        std.debug.print("gate: usage: gate --staged | --tree | --commit-msg <file> | --log <range> | --diff <range> | --pr-title <file> | --pr-body <file>\n", .{});
        return 2;
    };

    if (std.mem.eql(u8, mode, "--staged")) {
        const paths = try g.stagedPaths();
        g.examined = paths.len;
        const prose_paths = try g.withAuthoredDocs(paths);
        try g.checkIgnoreIntegrity();
        try g.checkInbound(paths);
        try g.checkFileProvenance(paths);
        try g.checkCommentHygiene(&.{"--cached"});
        try g.checkProseDashes(prose_paths);
        try g.checkBoundaryStance();
        try g.checkFloatCap();
        try g.checkExportErrdefer(paths);
        try g.checkPlatformReferences(paths);
        try g.checkOwnershipTransfers(paths);
        try g.checkSwallowedFailures(paths);
        try g.checkIgnoredVendorResults(paths);
        try g.checkSeamParity();
        try g.checkOrphanModules();
        try g.checkVerbCoverage();
        try g.checkUnexplainedRefusals(paths);
        try g.checkDeferralProse(paths);
        try g.checkCountProse(paths);
        try g.checkStandardsRegister();
        try g.checkRecordSections();
        try g.checkEventCoverage();
        try g.checkCapabilityCoverage();
        try g.checkAbiWirings();
    } else if (std.mem.eql(u8, mode, "--tree")) {
        const paths = try g.trackedPaths();
        g.examined = paths.len;
        const prose_paths = try g.withAuthoredDocs(paths);
        try g.checkIgnoreIntegrity();
        try g.checkInbound(paths);
        try g.checkFileProvenance(paths);
        try g.checkProseDashes(prose_paths);
        try g.checkBoundaryStance();
        try g.checkFloatCap();
        try g.checkExportErrdefer(paths);
        try g.checkPlatformReferences(paths);
        try g.checkOwnershipTransfers(paths);
        try g.checkSwallowedFailures(paths);
        try g.checkIgnoredVendorResults(paths);
        try g.checkSeamParity();
        try g.checkOrphanModules();
        try g.checkVerbCoverage();
        try g.checkUnexplainedRefusals(paths);
        try g.checkDeferralProse(paths);
        try g.checkCountProse(paths);
        try g.checkStandardsRegister();
        try g.checkRecordSections();
        try g.checkEventCoverage();
        try g.checkCapabilityCoverage();
        try g.checkAbiWirings();
    } else if (std.mem.eql(u8, mode, "--commit-msg")) {
        const file = args.next() orelse {
            std.debug.print("gate: --commit-msg needs a file argument\n", .{});
            return 2;
        };
        const message = try Io.Dir.cwd().readFileAlloc(g.io, file, arena, .limited(max_file_scan_bytes));
        try g.checkMessage(message, "commit message");
        try g.checkClauseDashes(message, "commit message");
    } else if (std.mem.eql(u8, mode, "--log")) {
        const range = args.next() orelse {
            std.debug.print("gate: --log needs a rev range argument\n", .{});
            return 2;
        };
        try g.checkLogRange(range);
    } else if (std.mem.eql(u8, mode, "--diff")) {
        const range = args.next() orelse {
            std.debug.print("gate: --diff needs a rev range argument\n", .{});
            return 2;
        };
        try g.checkCommentHygiene(&.{range});
        try g.checkChangelog(range);
    } else if (std.mem.eql(u8, mode, "--pr-title")) {
        const file = args.next() orelse {
            std.debug.print("gate: --pr-title needs a file argument\n", .{});
            return 2;
        };
        const raw = try Io.Dir.cwd().readFileAlloc(g.io, file, arena, .limited(max_file_scan_bytes));
        const title = std.mem.trim(u8, raw, " \t\r\n");
        try g.checkMessage(title, "PR title");
        try g.checkClauseDashes(title, "PR title");
        try g.checkTitleShape(title);
    } else if (std.mem.eql(u8, mode, "--pr-body")) {
        const file = args.next() orelse {
            std.debug.print("gate: --pr-body needs a file argument\n", .{});
            return 2;
        };
        const body = try Io.Dir.cwd().readFileAlloc(g.io, file, arena, .limited(max_file_scan_bytes));
        try g.checkMessage(body, "PR body");
        try g.checkProseShape(body, "PR body");
        try g.checkClauseDashes(body, "PR body");
    } else {
        std.debug.print("gate: unknown mode '{s}'\n", .{mode});
        return 2;
    }

    if (g.violations.items.len != 0) {
        for (g.violations.items) |v| std.debug.print("gate: {s}\n", .{v});
        std.debug.print("gate: {d} violation(s)\n", .{g.violations.items.len});
        return 1;
    }
    std.debug.print("gate: {s} clean over {d} file(s)\n", .{ mode, g.examined });
    return 0;
}

/// Vendor calls whose return is documented as something other than a status, so
/// discarding one cannot hide a failure. Each entry says what it returns; the
/// check is about fallible calls, and demanding a reason on a chaining call
/// would only teach contributors to paste one.
const not_a_status_calls = [_]struct { prefix: []const u8, returns: []const u8 }{
    .{ .prefix = "_ = c.bgfx_vertex_layout_", .returns = "the layout, for chaining" },
    .{ .prefix = "_ = c.bgfx_set_", .returns = "the number of elements bound" },
    .{ .prefix = "_ = c.bgfx_frame(", .returns = "the frame number" },
    .{ .prefix = "_ = c.bgfx_render_frame(", .returns = "the render status of a frame not yet submitted" },
    .{ .prefix = "_ = c.bgfx_touch(", .returns = "the view's draw count" },
    .{ .prefix = "_ = c.bgfx_submit", .returns = "the view's draw count" },
    .{ .prefix = "_ = c.bgfx_dispatch", .returns = "the view's dispatch count" },
    .{ .prefix = "_ = c.bgfx_encoder_", .returns = "a count or nothing, never a status" },
    .{ .prefix = "_ = c.bgfx_get_avail_", .returns = "an availability count the caller already checked" },
    .{ .prefix = "_ = c.bgfx_alloc_", .returns = "the allocated buffer, filled through its out pointer" },
};

/// W4: the line hands two owned slices out of one return. The first call empties
/// its source on success, so an errdefer over that source protects nothing when
/// the second one fails.
fn movesTwoOwnedSlices(line: []const u8) bool {
    if (isCommentLine(line)) return false;
    if (!zigCodeContainsWord(line, "return")) return false;
    return zigCodeCountWord(line, "toOwnedSlice") >= 2;
}

/// W5: the line drops a failure and says nothing about why. Every empty catch
/// counts, not only one over a create: a script handler and a physics joint both
/// failed silently under a narrower shape list that neither of them matched.
fn dropsFailureSilently(line: []const u8) bool {
    if (isCommentLine(line)) return false;
    // Code-aware, so the gate's own tests, which carry these shapes as string
    // literals, are not flagged as the thing they test for.
    if (!zigCodeContainsWord(line, "catch {}")) return false;
    return std.mem.indexOf(u8, line, "// failure ignored:") == null;
}

/// W9: the line discards a vendor call's result with no reason, and that result
/// is one that can encode failure.
const changelog_path = "CHANGELOG.md";
const authored_docs = [_][]const u8{ "docs/private/ledger.md", "docs/private/REAL-AUDIT.md" };

/// Which paths reach a user of the engine. The harness, the tools and the private
/// documents do not: a gate that asked for a changelog line on its own source
/// would ask on every change to itself.
const shipped_roots = [_][]const u8{ "core/", "adapters/", "include/", "sdk/", "third_party/models.lock" };

fn shipsToUsers(path: []const u8) bool {
    for (shipped_roots) |root| {
        if (std.mem.startsWith(u8, path, root)) return true;
    }
    return false;
}

test "only the paths that reach a user ask for a changelog line" {
    try std.testing.expect(shipsToUsers("core/perception/snapshot.zig"));
    try std.testing.expect(shipsToUsers("adapters/screen/screen_capture.zig"));
    try std.testing.expect(shipsToUsers("include/gosslens.h"));
    try std.testing.expect(shipsToUsers("sdk/ts/src/index.ts"));
    try std.testing.expect(shipsToUsers("third_party/models.lock"));
    // The harness, the tools and the documents change without shipping anything.
    try std.testing.expect(!shipsToUsers("harness/conformance.zig"));
    try std.testing.expect(!shipsToUsers("tools/gate.zig"));
    try std.testing.expect(!shipsToUsers("docs/API.md"));
    try std.testing.expect(!shipsToUsers("build.zig"));
}

fn ignoresVendorResult(line: []const u8) bool {
    if (isCommentLine(line)) return false;
    const trimmed = std.mem.trimStart(u8, line, " \t");
    if (!std.mem.startsWith(u8, trimmed, "_ = c.")) return false;
    if (std.mem.indexOf(u8, line, "// result ignored:") != null) return false;
    return !returnIsNotAStatus(trimmed);
}

fn returnIsNotAStatus(trimmed: []const u8) bool {
    for (not_a_status_calls) |entry| {
        if (std.mem.startsWith(u8, trimmed, entry.prefix)) return true;
    }
    return false;
}

fn countOccurrences(haystack: []const u8, needle: []const u8) usize {
    var count: usize = 0;
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, haystack, at, needle)) |found| {
        count += 1;
        at = found + needle.len;
    }
    return count;
}

fn hasLine(text: []const u8, wanted: []const u8) bool {
    var lines = std.mem.tokenizeScalar(u8, text, '\n');
    while (lines.next()) |line| {
        if (std.mem.eql(u8, std.mem.trim(u8, line, " \t\r"), wanted)) return true;
    }
    return false;
}

fn hasAnyPrefix(path: []const u8, prefixes: []const []const u8) bool {
    for (prefixes) |p| {
        if (std.mem.startsWith(u8, path, p)) return true;
    }
    return false;
}

fn forbiddenPrefix(path: []const u8) ?[]const u8 {
    for (forbidden_prefixes) |p| {
        if (std.mem.startsWith(u8, path, p)) return p;
    }
    return null;
}

fn forbiddenSegment(path: []const u8) ?[]const u8 {
    var segs = std.mem.tokenizeScalar(u8, path, '/');
    while (segs.next()) |seg| {
        for (forbidden_segments) |bad| {
            if (std.mem.eql(u8, seg, bad)) return bad;
        }
        if (std.mem.endsWith(u8, seg, ".xcframework")) return ".xcframework";
    }
    return null;
}

fn forbiddenExtension(path: []const u8) ?[]const u8 {
    // A reference lens's own assets/*.png is real bundle content the
    // format itself defines (lut.pass and blend.pass name an asset by
    // id the same way shader.pass names a .glsl source file) - not a
    // fetched or built artifact like every other extension here.
    if (std.mem.startsWith(u8, path, "lenses/") and std.mem.endsWith(u8, path, ".png") and std.mem.indexOf(u8, path, "/assets/") != null) {
        return null;
    }
    // The web demo's own beauty LUT textures - same reasoning, real
    // bundle content copied in once rather than fetched or built.
    if (std.mem.startsWith(u8, path, "sdk/ts/demo/res/") and std.mem.endsWith(u8, path, ".png")) {
        return null;
    }
    // The README's own film and loops: finished pieces made once and tracked,
    // the one place a webp or an mp4 belongs. Everywhere else they are a
    // fetched or built artifact.
    if (std.mem.startsWith(u8, path, "showcase/") and
        (std.mem.endsWith(u8, path, ".webp") or std.mem.endsWith(u8, path, ".mp4")))
    {
        return null;
    }
    // Gradle's own bootstrap stub, not a build output - JitPack (and
    // anyone else) clones this repo and runs ./gradlew directly, which
    // does not exist without the jar next to it.
    if (std.mem.eql(u8, path, "sdk/kotlin/gradle/wrapper/gradle-wrapper.jar")) {
        return null;
    }
    for (forbidden_extensions) |ext| {
        if (std.mem.endsWith(u8, path, ext)) return ext;
    }
    return null;
}

fn looksBinary(content: []const u8) bool {
    const probe = content[0..@min(content.len, 4096)];
    return std.mem.indexOfScalar(u8, probe, 0) != null;
}

fn findBannedToken(text: []const u8) ?[]const u8 {
    for (banned_tokens) |tok| {
        if (indexOfIgnoreCase(text, tok) != null) return tok;
    }
    return null;
}

// Internal delivery-phase numbering belongs to the planning docs, not a
// public commit or PR body. These words directly followed by a number are
// the tell; a bare word ("waveform", a hand wave, a WAVE chunk) is fine.
const phase_words = [_][]const u8{ "wave", "milestone", "sprint" };

// Returns the offending "<word> <number>" span if the message references an
// internal phase by number, so it never rides along into public history.
fn findPhaseNomenclature(text: []const u8) ?[]const u8 {
    for (phase_words) |word| {
        var start: usize = 0;
        while (start < text.len) {
            const rel = indexOfIgnoreCase(text[start..], word) orelse break;
            const idx = start + rel;
            start = idx + 1;
            if (idx > 0 and isIdentChar(text[idx - 1])) continue;
            var end = idx + word.len;
            if (end < text.len and (text[end] | 0x20) == 's') end += 1;
            var j = end;
            while (j < text.len and (text[j] == ' ' or text[j] == '\t')) j += 1;
            if (j < text.len and std.ascii.isDigit(text[j])) return text[idx .. j + 1];
        }
    }
    return null;
}

// Gradle's own wrapper script - `gradle wrapper` generates it verbatim
// and it is never hand-edited, the same reasoning a vendored tree gets.
fn isGeneratedWrapperScript(path: []const u8) bool {
    return std.mem.endsWith(u8, path, "/gradlew") or std.mem.eql(u8, path, "gradlew");
}

// Markdown is prose, not source - its `#` headings and `*` bullets look
// like comment syntax to this scanner but are the document itself.
// Patch files carry verbatim upstream diff content, not authored
// comments, so they get the same pass.
fn isProseFile(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".md") or std.mem.endsWith(u8, path, ".patch");
}

// A `#`-led line that is real C/ObjC code (#define, #include, #if...),
// not a shell/Python/YAML comment - the two share a leading marker.
fn isPreprocessorDirective(trimmed: []const u8) bool {
    const rest = std.mem.trimStart(u8, trimmed[1..], " \t");
    // Deliberately excludes if/ifdef/ifndef/else/elif/endif - real
    // directives, but also how plenty of plain-English comments open.
    const directives = [_][]const u8{ "define", "include", "pragma", "import" };
    for (directives) |word| {
        if (std.mem.startsWith(u8, rest, word)) {
            const after = rest[word.len..];
            if (after.len == 0 or !std.ascii.isAlphanumeric(after[0])) return true;
        }
    }
    return false;
}

fn isCommentLine(line: []const u8) bool {
    const trimmed = std.mem.trim(u8, line, " \t");
    // A `*` line is a block-comment continuation only when the star
    // stands alone or is followed by a space or `/` - a pointer store
    // like `*ptr = x;` is code, not commentary.
    const star_continuation = std.mem.startsWith(u8, trimmed, "*") and
        (trimmed.len == 1 or trimmed[1] == ' ' or trimmed[1] == '/');
    return std.mem.startsWith(u8, trimmed, "//") or
        std.mem.startsWith(u8, trimmed, "///") or
        star_continuation or
        (std.mem.startsWith(u8, trimmed, "#") and !isPreprocessorDirective(trimmed));
}

fn hasIsoDate(line: []const u8) bool {
    if (line.len < 10) return false;
    var i: usize = 0;
    while (i + 10 <= line.len) : (i += 1) {
        const s = line[i..][0..10];
        if (s[0] == '2' and s[1] == '0' and
            std.ascii.isDigit(s[2]) and std.ascii.isDigit(s[3]) and
            s[4] == '-' and std.ascii.isDigit(s[5]) and std.ascii.isDigit(s[6]) and
            s[7] == '-' and std.ascii.isDigit(s[8]) and std.ascii.isDigit(s[9]))
        {
            return true;
        }
    }
    return false;
}

// A line that is just a banned word, optionally with a trailing colon
// or markdown bold - "Summary", "**Test plan**", "Testing:" - read as a
// report's section header, not a sentence that happens to contain the
// word.
fn headerLikeLine(line: []const u8) ?[]const u8 {
    var body = std.mem.trim(u8, line, "*# \t");
    if (std.mem.endsWith(u8, body, ":")) body = body[0 .. body.len - 1];
    for (banned_pr_body_headers) |word| {
        if (std.ascii.eqlIgnoreCase(body, word)) return word;
    }
    return null;
}

fn isChecklistLine(line: []const u8) bool {
    return std.mem.startsWith(u8, line, "- [ ]") or std.mem.startsWith(u8, line, "- [x]");
}

fn findVerboseMarker(line: []const u8) ?[]const u8 {
    for (verbose_comment_markers) |marker| {
        if (indexOfIgnoreCase(line, marker) != null) return marker;
    }
    if (hasIsoDate(line)) return "a dated timeline entry, not a fact about the code";
    return null;
}

// A long dash at the start of s: the em-dash (U+2014) or en-dash (U+2013),
// both three bytes under E2 80. Returns the third byte (0x94 or 0x93) or null.
fn dashByte(s: []const u8) ?u8 {
    if (s.len >= 3 and s[0] == 0xE2 and s[1] == 0x80 and (s[2] == 0x94 or s[2] == 0x93)) return s[2];
    return null;
}

fn isAsciiDigit(c: u8) bool {
    return c >= '0' and c <= '9';
}

// Index of the next long dash that reads as AI-written, or null. The em-dash
// is always the tell. The en-dash is allowed only as a numeric range (a digit
// on both sides, like 2013-2015); anywhere else it is flagged too. A plain
// ascii hyphen '-' is never a hit.
fn nextBadDash(text: []const u8, from: usize) ?usize {
    var i: usize = from;
    while (i < text.len) : (i += 1) {
        const kind = dashByte(text[i..]) orelse continue;
        if (kind == 0x94) return i; // em-dash: always the tell
        const range = i > 0 and isAsciiDigit(text[i - 1]) and i + 3 < text.len and isAsciiDigit(text[i + 3]);
        if (!range) return i; // en-dash outside a numeric range
        i += 2;
    }
    return null;
}

fn hasBadDash(text: []const u8) bool {
    return nextBadDash(text, 0) != null;
}

// A short quote around the dash, bounded to its own line and a small
// window so a violation shows the joined clause, not the paragraph.
fn clauseSnippet(text: []const u8, dash_index: usize) []const u8 {
    var line_start: usize = dash_index;
    while (line_start > 0 and text[line_start - 1] != '\n') line_start -= 1;
    var line_end: usize = dash_index;
    while (line_end < text.len and text[line_end] != '\n') line_end += 1;
    const window: usize = 24;
    const start = if (dash_index - line_start > window) dash_index - window else line_start;
    const stop = if (line_end - dash_index > window) dash_index + window else line_end;
    return std.mem.trim(u8, text[start..stop], " \t\r");
}

// Authored markdown prose, the only files scanned for clause dashes. The
// private docs tree is gitignored and never scanned; source keeps its
// own spaced hyphens and is out of scope.
/// The number a position holds, for reading a bit out of a shift expression.
fn readNumber(text: []const u8, from: usize) ?usize {
    var i = from;
    while (i < text.len and (text[i] == ' ' or text[i] == '(')) i += 1;
    var value: usize = 0;
    var saw = false;
    while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) {
        value = value * 10 + (text[i] - '0');
        saw = true;
    }
    return if (saw) value else null;
}

/// A copy with every top-level test body blanked. A test is a declaration at column
/// zero, so it ends at the first closing brace in that column.
fn withoutTestBodies(arena: std.mem.Allocator, text: []const u8) ![]u8 {
    const copy = try arena.dupe(u8, text);
    var at: usize = 0;
    while (std.mem.indexOfPos(u8, copy, at, "\ntest \"")) |found| {
        const end = std.mem.indexOfPos(u8, copy, found + 1, "\n}") orelse copy.len;
        const stop = @min(end + 2, copy.len);
        @memset(copy[found + 1 .. stop], ' ');
        at = stop;
    }
    return copy;
}

/// Blanks the comments in a C enum body so a word inside one is never read as a name.
fn stripLineComments(arena: std.mem.Allocator, text: []const u8) ![]u8 {
    const copy = try arena.dupe(u8, text);
    var i: usize = 0;
    while (i + 1 < copy.len) {
        if (copy[i] == '/' and copy[i + 1] == '*') {
            while (i + 1 < copy.len and !(copy[i] == '*' and copy[i + 1] == '/')) : (i += 1) copy[i] = ' ';
            copy[i] = ' ';
            copy[i + 1] = ' ';
            i += 2;
            continue;
        }
        i += 1;
    }
    return copy;
}

/// A word boundary search, so "ten" does not match inside "often".
/// Case-insensitive on purpose: a count opening a sentence is capitalised, and matching
/// only the lower-case spelling is how "Eighteen tools answer" survived every sweep for
/// exactly that phrase.
fn indexOfWord(text: []const u8, word: []const u8, from: usize) ?usize {
    var at = from;
    while (indexOfIgnoreCasePos(text, word, at)) |found| {
        at = found + 1;
        const before_ok = found == 0 or !isWordByte(text[found - 1]);
        const after = found + word.len;
        const after_ok = after >= text.len or !isWordByte(text[after]);
        if (before_ok and after_ok) return found;
    }
    return null;
}

/// The first index at or after `from` where `needle` appears, ignoring case.
fn indexOfIgnoreCasePos(text: []const u8, needle: []const u8, from: usize) ?usize {
    if (needle.len == 0 or text.len < needle.len) return null;
    var i = from;
    while (i + needle.len <= text.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(text[i .. i + needle.len], needle)) return i;
    }
    return null;
}

fn isWordByte(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '-';
}

/// One of the countable nouns within the next few words, which is what turns a
/// number into a tally rather than a turn of phrase.
fn nearbyCountable(text: []const u8, from: usize, countable: []const []const u8) ?[]const u8 {
    var at = from;
    var words: usize = 0;
    while (words < 2 and at < text.len) : (words += 1) {
        // Punctuation ends the phrase: "two words: the sections" counts words, not
        // sections, and reading across the colon is how a check cries wolf.
        while (at < text.len and !isWordByte(text[at])) : (at += 1) {
            if (text[at] == '\n' and at + 1 < text.len and text[at + 1] == '\n') return null;
            if (text[at] != ' ' and text[at] != '\n' and text[at] != '`' and text[at] != '*') return null;
        }
        const start = at;
        while (at < text.len and isWordByte(text[at])) at += 1;
        const word = text[start..at];
        for (countable) |noun| {
            if (std.mem.eql(u8, word, noun)) return noun;
        }
    }
    return null;
}

fn isMarkdownDoc(path: []const u8) bool {
    if (!std.mem.endsWith(u8, path, ".md")) return false;
    if (std.mem.startsWith(u8, path, "docs/private/")) return false;
    return true;
}

// The folder these sit in holds the owner's papers too, which isMarkdownDoc excludes
// so this gate never rewrites them. These two are mine, so they are named one by one
// rather than matched by where they live.
fn isScannedProse(path: []const u8) bool {
    if (isMarkdownDoc(path)) return true;
    for (authored_docs) |doc| {
        if (std.mem.eql(u8, doc, path)) return true;
    }
    return false;
}

const FnScope = struct {
    name: []const u8,
    body: []const u8,
};

// build.zig cut at every column-zero fn so each compile site can be
// judged against the flags its own function builds.
fn splitFnScopes(arena: Allocator, text: []const u8) ![]FnScope {
    var scopes: std.ArrayList(FnScope) = .empty;
    var name: []const u8 = "";
    var start: usize = 0;
    var line_start: usize = 0;
    while (line_start < text.len) {
        const line_end = std.mem.indexOfScalarPos(u8, text, line_start, '\n') orelse text.len;
        if (topLevelFnName(text[line_start..line_end])) |fn_name| {
            try scopes.append(arena, .{ .name = name, .body = text[start..line_start] });
            name = fn_name;
            start = line_start;
        }
        line_start = line_end + 1;
    }
    try scopes.append(arena, .{ .name = name, .body = text[start..] });
    return scopes.items;
}

fn topLevelFnName(line: []const u8) ?[]const u8 {
    if (line.len == 0 or line[0] == ' ' or line[0] == '\t') return null;
    var rest = line;
    if (std.mem.startsWith(u8, rest, "pub ")) rest = rest["pub ".len..];
    if (!std.mem.startsWith(u8, rest, "fn ")) return null;
    const after = rest["fn ".len..];
    const paren = std.mem.indexOfScalar(u8, after, '(') orelse return null;
    return after[0..paren];
}

// True when a scope carries the flag on a line of its own, not behind a
// per-target conditional - the wasm-only shape this check exists to ban.
fn hasUnconditionalNoExceptions(body: []const u8) bool {
    var lines = std.mem.splitScalar(u8, body, '\n');
    while (lines.next()) |line| {
        if (std.mem.indexOf(u8, line, "-fno-exceptions") == null) continue;
        if (std.mem.indexOf(u8, line, "if (") != null) continue;
        return true;
    }
    return false;
}

// The text between the parens that open at `open`, or null if they
// never close. String contents are not paren-balanced; build.zig's
// compile-site arguments carry no parens inside their literals.
fn balancedParens(text: []const u8, open: usize) ?[]const u8 {
    if (open >= text.len or text[open] != '(') return null;
    var depth: usize = 0;
    var i = open;
    while (i < text.len) : (i += 1) {
        if (text[i] == '(') {
            depth += 1;
        } else if (text[i] == ')') {
            if (depth == 0) return null;
            depth -= 1;
            if (depth == 0) return text[open + 1 .. i];
        }
    }
    return null;
}

fn collectStringLiterals(arena: Allocator, text: []const u8) ![][]const u8 {
    var out: std.ArrayList([]const u8) = .empty;
    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] != '"') continue;
        var j = i + 1;
        while (j < text.len and text[j] != '"') : (j += 1) {
            if (text[j] == '\\') j += 1;
        }
        if (j >= text.len) break;
        try out.append(arena, text[i + 1 .. j]);
        i = j;
    }
    return out.items;
}

fn isCxxSourcePath(path: []const u8) bool {
    return std.mem.endsWith(u8, path, ".cc") or
        std.mem.endsWith(u8, path, ".cpp") or
        std.mem.endsWith(u8, path, ".mm");
}

// A bare extension argument like ".cpp", as glob calls pass, never a
// compilable path of its own.
fn isExtensionToken(lit: []const u8) bool {
    return lit.len > 0 and lit[0] == '.' and std.mem.indexOfScalar(u8, lit, '/') == null;
}

// Occurrences that begin a line (after indentation), so a definition
// counts and a comment that merely mentions the phrase does not.
fn countLineAnchored(content: []const u8, needle: []const u8) usize {
    var n: usize = 0;
    var lines = std.mem.splitScalar(u8, content, '\n');
    while (lines.next()) |line| {
        if (std.mem.startsWith(u8, std.mem.trimStart(u8, line, " \t"), needle)) n += 1;
    }
    return n;
}

test "top-level trees require their re-include line" {
    const ignore = "!core/**\n!tools/**\ndocs/private/\n";
    try std.testing.expect(hasLine(ignore, "!core/**"));
    try std.testing.expect(hasLine(ignore, "!tools/**"));
    try std.testing.expect(!hasLine(ignore, "!lenses/**"));
}

test "forbidden prefixes catch force-added trees" {
    try std.testing.expectEqualStrings("docs/private/", forbiddenPrefix("docs/private/notes.md").?);
    try std.testing.expectEqualStrings(".models/", forbiddenPrefix(".models/face.task").?);
    try std.testing.expectEqualStrings("zig-out/", forbiddenPrefix("zig-out/bin/gate").?);
    try std.testing.expect(forbiddenPrefix("docs/ROADMAP.md") == null);
    try std.testing.expect(forbiddenPrefix("core/graph/node.zig") == null);
}

test "forbidden segments catch build detritus anywhere in the path" {
    try std.testing.expectEqualStrings("node_modules", forbiddenSegment("sdk/ts/node_modules/x/y.js").?);
    try std.testing.expectEqualStrings(".build", forbiddenSegment("sdk/swift/.build/debug/a").?);
    try std.testing.expectEqualStrings(".xcframework", forbiddenSegment("sdk/swift/Gosslens.xcframework/Info.plist").?);
    try std.testing.expect(forbiddenSegment("core/graph/scheduler.zig") == null);
}

test "forbidden extensions catch artifact classes" {
    try std.testing.expectEqualStrings(".task", forbiddenExtension("face_landmarker.task").?);
    try std.testing.expectEqualStrings(".wasm", forbiddenExtension("sdk/ts/core.wasm").?);
    try std.testing.expectEqualStrings(".a", forbiddenExtension("libfoo.a").?);
    try std.testing.expectEqualStrings(".out", forbiddenExtension("a.out").?);
    try std.testing.expect(forbiddenExtension("core/math/mat4.zig") == null);
    try std.testing.expect(forbiddenExtension("include/gosslens.h") == null);
    // A png anywhere else is still a fetched/scratch artifact - only a
    // reference lens's own assets/ directory is real bundle content.
    try std.testing.expectEqualStrings(".png", forbiddenExtension("sdk/kotlin/demo/src/main/assets/res/mouth.png").?);
    try std.testing.expect(forbiddenExtension("lenses/reference/background-swap/assets/beach.png") == null);
    try std.testing.expect(forbiddenExtension("sdk/ts/demo/res/lookup_gray.png") == null);
    // A jar anywhere else is still a build output - only the Gradle
    // wrapper's own bootstrap stub is real, necessary bundle content.
    try std.testing.expectEqualStrings(".jar", forbiddenExtension("some/other/lib.jar").?);
    try std.testing.expect(forbiddenExtension("sdk/kotlin/gradle/wrapper/gradle-wrapper.jar") == null);
}

test "banned tokens match case-insensitively and only when present" {
    const dirty = "Co-Auth" ++ "ored-By: somebody";
    try std.testing.expect(findBannedToken(dirty) != null);
    const clean = "frame graph scheduling with bounded pools";
    try std.testing.expect(findBannedToken(clean) == null);
}

test "binary probe" {
    try std.testing.expect(looksBinary("\x00\x01\x02"));
    try std.testing.expect(!looksBinary("plain text"));
}

test "design-ignored prefixes are skipped" {
    try std.testing.expect(hasAnyPrefix(".zig-cache/h/x", &design_ignored_prefixes));
    try std.testing.expect(!hasAnyPrefix("core/x.zig", &design_ignored_prefixes));
}

test "comment lines are recognized across languages" {
    try std.testing.expect(isCommentLine("    // a comment"));
    try std.testing.expect(isCommentLine("/// a doc comment"));
    try std.testing.expect(isCommentLine("  # a shell comment"));
    try std.testing.expect(!isCommentLine("    const x = 1;"));
    // A block-comment continuation is a star alone or star-space; a
    // pointer store is code.
    try std.testing.expect(isCommentLine(" * continuation text"));
    try std.testing.expect(isCommentLine(" */"));
    try std.testing.expect(!isCommentLine("*previous_program = 0;"));
    try std.testing.expect(!isCommentLine("  *ptr += 1;"));
}

test "preprocessor directives are not comments, even though they share a shell comment's # marker" {
    try std.testing.expect(!isCommentLine("#define ANGLE_COMMIT_DATE \"2026-08-18\""));
    try std.testing.expect(!isCommentLine("#include <zlib.h>"));
    try std.testing.expect(!isCommentLine("#import <UIKit/UIKit.h>"));
    try std.testing.expect(!isCommentLine("#pragma once"));
    // if/ifdef/endif stay comment-classified on purpose - too many real
    // English comments open the same way ("# if this ever fires...").
    try std.testing.expect(isCommentLine("#if this ever fires, retry"));
    try std.testing.expect(isCommentLine("  # a shell comment"));
}

test "generated wrapper scripts are recognized, hand-written scripts are not" {
    try std.testing.expect(isGeneratedWrapperScript("sdk/kotlin/gradlew"));
    try std.testing.expect(isGeneratedWrapperScript("gradlew"));
    try std.testing.expect(!isGeneratedWrapperScript("sdk/kotlin/demo/prove-emulator.sh"));
}

test "markdown and patches are prose, source is not" {
    try std.testing.expect(isProseFile("NOTICE.md"));
    try std.testing.expect(isProseFile("docs/API.md"));
    try std.testing.expect(isProseFile("third_party/bgfx/patches/0001-webgpu-timer-query-noop.patch"));
    try std.testing.expect(!isProseFile("core/abi/abi.zig"));
    try std.testing.expect(!isProseFile("adapters/beauty/beauty_shim.cc"));
}

test "verbose comment markers are caught, plain ones are not" {
    try std.testing.expect(findVerboseMarker("// verified this is correct") != null);
    try std.testing.expect(findVerboseMarker("// see docs/private/notes.md for context") != null);
    try std.testing.expect(findVerboseMarker("// found 2026-08-17 that this works") != null);
    try std.testing.expect(findVerboseMarker("// converts YUV to RGB via a fixed matrix") == null);
}

test "header-like lines catch report section markers, not prose that mentions them" {
    try std.testing.expectEqualStrings("summary", headerLikeLine("Summary").?);
    try std.testing.expectEqualStrings("test plan", headerLikeLine("## Test plan").?);
    try std.testing.expectEqualStrings("testing", headerLikeLine("**Testing:**").?);
    try std.testing.expect(headerLikeLine("this change needed real testing before landing") == null);
    try std.testing.expect(headerLikeLine("adds a snapshot decoder option") == null);
}

test "checklist lines are recognized" {
    try std.testing.expect(isChecklistLine("- [ ] zig build ci green"));
    try std.testing.expect(isChecklistLine("- [x] real device run"));
    try std.testing.expect(!isChecklistLine("- a plain bullet"));
}

test "any long dash is the AI tell; only a hyphen and a numeric range are fine" {
    // The em-dash is always the tell, before a lowercase clause...
    try std.testing.expect(hasBadDash("someone \xE2\x80\x94 every thread stays end-to-end encrypted"));
    // ...and equally before a capital (an appositive is not an exception).
    try std.testing.expect(hasBadDash("Melbourne \xE2\x80\x94 A city located in Victoria, AU."));
    try std.testing.expect(hasBadDash("Gosslens \xE2\x80\x94 Kotlin SDK"));
    // An en-dash between two digits is a numeric range, allowed.
    try std.testing.expect(!hasBadDash("2013\xE2\x80\x9315"));
    try std.testing.expect(!hasBadDash("10\xE2\x80\x9320"));
    // An en-dash anywhere else is flagged too.
    try std.testing.expect(hasBadDash("it stopped \xE2\x80\x93 then it resumed"));
    // A plain hyphen, spaced or in a range, is never a hit.
    try std.testing.expect(!hasBadDash("Melbourne - a city in Victoria, AU."));
    try std.testing.expect(!hasBadDash("a real web page - see the demo"));
}

test "only authored markdown prose is scanned for clause dashes" {
    try std.testing.expect(isMarkdownDoc("README.md"));
    try std.testing.expect(isMarkdownDoc("lenses/format.md"));
    try std.testing.expect(isMarkdownDoc("sdk/ts/README.md"));
    try std.testing.expect(!isMarkdownDoc("docs/private/notes.md"));
    try std.testing.expect(!isMarkdownDoc("core/graph/node.zig"));
    try std.testing.expect(!isMarkdownDoc("adapters/beauty/beauty_shim.cc"));
}

test "column-zero fn lines open a scope, nested and indented ones do not" {
    try std.testing.expectEqualStrings("buildJoltLib", topLevelFnName("fn buildJoltLib(b: *std.Build) void {").?);
    try std.testing.expectEqualStrings("build", topLevelFnName("pub fn build(b: *std.Build) void {").?);
    try std.testing.expect(topLevelFnName("    fn lessThan(_: void) bool {") == null);
    try std.testing.expect(topLevelFnName("const x = fn () void;") == null);
}

test "scope splitting keeps each fn body separate" {
    const text = "const a = 1;\nfn one(x: u32) void {\n  body1;\n}\nfn two() void {\n  body2;\n}\n";
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const scopes = try splitFnScopes(arena_state.allocator(), text);
    try std.testing.expectEqual(@as(usize, 3), scopes.len);
    try std.testing.expectEqualStrings("one", scopes[1].name);
    try std.testing.expect(std.mem.indexOf(u8, scopes[1].body, "body1") != null);
    try std.testing.expect(std.mem.indexOf(u8, scopes[1].body, "body2") == null);
    try std.testing.expectEqualStrings("two", scopes[2].name);
}

test "the flag counts only when it sits outside a per-target conditional" {
    try std.testing.expect(hasUnconditionalNoExceptions("flags.appendSlice(&.{ \"-std=c++17\", \"-fno-exceptions\" });"));
    try std.testing.expect(!hasUnconditionalNoExceptions("if (target.result.cpu.arch.isWasm()) flags.append(\"-fno-exceptions\");"));
    try std.testing.expect(!hasUnconditionalNoExceptions("flags.appendSlice(&.{ \"-std=c++17\", \"-w\" });"));
}

test "balanced parens capture one call's arguments" {
    const text = "addCSourceFile(.{ .file = b.path(\"a.cc\"), .flags = &.{ \"-w\" } }); more()";
    const open = std.mem.indexOfScalar(u8, text, '(').?;
    const args = balancedParens(text, open).?;
    try std.testing.expect(std.mem.indexOf(u8, args, "a.cc") != null);
    try std.testing.expect(std.mem.indexOf(u8, args, "more") == null);
}

test "string literals come out of a call's arguments" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const lits = try collectStringLiterals(arena_state.allocator(), ".file = b.path(\"x.mm\"), .flags = &.{ \"-std=c++17\" }");
    try std.testing.expectEqual(@as(usize, 2), lits.len);
    try std.testing.expectEqualStrings("x.mm", lits[0]);
    try std.testing.expectEqualStrings("-std=c++17", lits[1]);
}

test "C++ source extensions are recognized, C and headers are not" {
    try std.testing.expect(isCxxSourcePath("adapters/beauty/beauty_shim.cc"));
    try std.testing.expect(isCxxSourcePath("adapters/physics/jolt_shim.cpp"));
    try std.testing.expect(isCxxSourcePath("adapters/media/video_apple.mm"));
    try std.testing.expect(!isCxxSourcePath("adapters/script/qjs_shim.c"));
    try std.testing.expect(!isCxxSourcePath("include/gosslens.h"));
}

test "consecutive scalar floats are counted, pointers and arrays break the run" {
    // C: a by-pointer group counts as zero; a loose spread counts fully.
    try std.testing.expectEqual(@as(usize, 5), maxConsecutiveScalarFloats("void* h, float r, float g, float b, float a, float width", false));
    try std.testing.expectEqual(@as(usize, 0), maxConsecutiveScalarFloats("void* h, const float* pos, const float* size, uint32_t m", false));
    try std.testing.expectEqual(@as(usize, 2), maxConsecutiveScalarFloats("const float* p, float min_distance, float max_distance", false));
    // A uint between two floats breaks the run.
    try std.testing.expectEqual(@as(usize, 4), maxConsecutiveScalarFloats("float opacity, uint32_t key_mode, float key_r, float key_g, float key_b, float similarity", false));
    // Zig: only a bare f32 counts, not *const [N]f32 or [*]const f32.
    try std.testing.expectEqual(@as(usize, 0), maxConsecutiveScalarFloats("handle: *anyopaque, pos: *const [3]f32, size: *const [3]f32", true));
    try std.testing.expectEqual(@as(usize, 3), maxConsecutiveScalarFloats("a: u32, rest_length: f32, frequency: f32, damping: f32", true));
    try std.testing.expectEqual(@as(usize, 0), maxConsecutiveScalarFloats("verts: [*]const f32, count: u32", true));
}

test "the frozen public spreads are exempt, other names are not" {
    try std.testing.expect(isFrozenSpread("goss_session_brush_set_style"));
    try std.testing.expect(isFrozenSpread("goss_session_ar_brush_set_style"));
    try std.testing.expect(!isFrozenSpread("goss_physics_body_add_oriented"));
    try std.testing.expect(!isFrozenSpread("goss_physics_constrain_spring"));
}

test "C comments are blanked so a paren or float inside one is not a signature" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const cleaned = try stripCComments(arena_state.allocator(), "a /* float x( */ b // float y(\nc");
    try std.testing.expect(std.mem.indexOf(u8, cleaned, "float") == null);
    try std.testing.expect(std.mem.indexOfScalar(u8, cleaned, '(') == null);
    try std.testing.expect(std.mem.indexOfScalar(u8, cleaned, 'c') != null);
}

test "export fn signature lines are recognized only at column zero" {
    try std.testing.expect(isExportFnSignature("export fn goss_x() void {"));
    try std.testing.expect(isExportFnSignature("pub export fn goss_y(a: u32) ?*T {"));
    try std.testing.expect(!isExportFnSignature("    export fn nested() void {"));
    try std.testing.expect(!isExportFnSignature("fn createY() Err!*T {"));
    try std.testing.expect(!isExportFnSignature("// export fn in a comment"));
}

test "brace matching skips braces inside strings, chars, and comments" {
    const text = "fn f() void {\n  const s = \"}{ not a brace\";\n  const c = '}';\n  // } comment\n}\nafter";
    const body = zigFnBody(text, 0).?;
    try std.testing.expectEqualStrings("after", std.mem.trim(u8, text[body.end..], "\n"));
}

test "an errdefer in an export fn body is detected, one in a nested private fn is not the export's" {
    const with = "pub export fn goss_a() ?*T {\n  const x = alloc() catch return null;\n  errdefer free(x);\n  return x;\n}\n";
    const body = zigFnBody(with, 0).?;
    try std.testing.expect(zigCodeContainsWord(with[body.start..body.end], "errdefer"));

    const without = "pub export fn goss_b() ?*T {\n  return makeB() catch null;\n}\nfn makeB() Err!*T {\n  const x = try alloc();\n  errdefer free(x);\n  return x;\n}\n";
    const export_body = zigFnBody(without, 0).?;
    try std.testing.expect(!zigCodeContainsWord(without[export_body.start..export_body.end], "errdefer"));
}

test "a keyword inside a string or comment is not a code hit" {
    try std.testing.expect(!zigCodeContainsWord("const s = \"errdefer here\";", "errdefer"));
    try std.testing.expect(!zigCodeContainsWord("// errdefer here", "errdefer"));
    try std.testing.expect(zigCodeContainsWord("  errdefer free(x);", "errdefer"));
    try std.testing.expect(!zigCodeContainsWord("myerrdeferx();", "errdefer"));
}

test "file-scope var forms are recognized, const and extern decls are not" {
    try std.testing.expect(isFileScopeVar("var w: *c.ANativeWindow = undefined;", true));
    try std.testing.expect(isFileScopeVar("pub var g: ?*c.AMediaCodec = null;", true));
    try std.testing.expect(!isFileScopeVar("const ANativeWindow = opaque {};", true));
    try std.testing.expect(!isFileScopeVar("extern fn ANativeWindow_release(w: ?*anyopaque) void;", true));
    try std.testing.expect(isFileScopeVar("static AMediaCodec *g_codec;", false));
    // Shape only; a plain var is a file-scope var, and carries no
    // platform token for checkPlatformReferences to flag.
    try std.testing.expect(isFileScopeVar("var harness_io: std.Io = undefined;", true));
}

test "two ownership transfers in one return are flagged, one is not" {
    try std.testing.expect(movesTwoOwnedSlices("    return .{ .a = try x.toOwnedSlice(gpa), .b = try y.toOwnedSlice(gpa) };"));
    try std.testing.expect(!movesTwoOwnedSlices("    return .{ .a = try x.toOwnedSlice(gpa), .b = b };"));
    // A comment describing the shape is prose, and a line with no return is a
    // local that an errdefer can still protect.
    try std.testing.expect(!movesTwoOwnedSlices("    // two toOwnedSlice toOwnedSlice calls in a return"));
    try std.testing.expect(!movesTwoOwnedSlices("    const a = try x.toOwnedSlice(gpa); const b = try y.toOwnedSlice(gpa);"));
}

test "an empty catch is flagged unless the line states the reason" {
    try std.testing.expect(dropsFailureSilently("    list.append(gpa, item) catch {};"));
    try std.testing.expect(dropsFailureSilently("    engine.event(\"onTap\", a, b) catch {};"));
    try std.testing.expect(!dropsFailureSilently("    list.append(gpa, item) catch {}; // failure ignored: the next poll retries"));
    try std.testing.expect(!dropsFailureSilently("    // catch {} in prose is not code"));
    // A catch that does something is not a drop.
    try std.testing.expect(!dropsFailureSilently("    list.append(gpa, item) catch noteOom(s, index);"));
}

test "a discarded vendor result is flagged unless named or known not to be a status" {
    try std.testing.expect(ignoresVendorResult("    _ = c.JPH_Body_SetFriction(body, 0.5);"));
    try std.testing.expect(!ignoresVendorResult("    _ = c.JPH_Body_SetFriction(body, 0.5); // result ignored: the setter cannot fail"));
    // Not a vendor call at all.
    try std.testing.expect(!ignoresVendorResult("    _ = self.something();"));
    // A call whose return is not a status is exempt by name.
    for (not_a_status_calls) |entry| {
        var line_buf: [256]u8 = undefined;
        const line = std.fmt.bufPrint(&line_buf, "    {s}arg);", .{entry.prefix}) catch continue;
        try std.testing.expect(!ignoresVendorResult(line));
    }
}

test "the three W predicates read code, not the strings that describe it" {
    // The gate's own tests carry these shapes as literals; flagging them would
    // make the gate fail on the proof that it works.
    try std.testing.expect(!dropsFailureSilently("    try expect(p(\"x catch {};\"));"));
    try std.testing.expect(!movesTwoOwnedSlices("    const s = \"return a.toOwnedSlice(g), b.toOwnedSlice(g)\";"));
    try std.testing.expect(!ignoresVendorResult("    // _ = c.JPH_Thing(x);"));
    try std.testing.expectEqual(@as(usize, 2), zigCodeCountWord("a.toOwnedSlice(g) b.toOwnedSlice(g)", "toOwnedSlice"));
    try std.testing.expectEqual(@as(usize, 0), zigCodeCountWord("\"toOwnedSlice toOwnedSlice\"", "toOwnedSlice"));
}
