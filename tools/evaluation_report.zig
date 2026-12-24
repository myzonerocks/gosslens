//! Reads back what independent participants answered and reports it properly:
//! how many people, how many samples, who was left out and why, the spread
//! around every average, and whether anybody answered the same sample the same
//! way twice. An average with none of that is a number, not a measurement.

const std = @import("std");

const Scored = struct {
    label: []const u8 = "",
    file: []const u8 = "",
    kind: []const u8 = "",
    repeat: bool = false,
    scores: std.json.ArrayHashMap(f64) = .{},
};

const Sheet = struct {
    taken_at: []const u8 = "",
    setup: []const u8 = "",
    answers: []Scored = &.{},
};

/// Everything one question collected, across everybody who answered it.
const Question = struct {
    name: []const u8,
    held: std.ArrayListUnmanaged(f64) = .empty,

    fn mean(self: *const Question) f64 {
        if (self.held.items.len == 0) return 0;
        var sum: f64 = 0;
        for (self.held.items) |one| sum += one;
        return sum / @as(f64, @floatFromInt(self.held.items.len));
    }

    /// The spread around that average, and the range a further participant
    /// would be expected to fall inside nineteen times in twenty.
    fn spread(self: *const Question) f64 {
        if (self.held.items.len < 2) return 0;
        const middle = self.mean();
        var sum: f64 = 0;
        for (self.held.items) |one| sum += (one - middle) * (one - middle);
        return @sqrt(sum / @as(f64, @floatFromInt(self.held.items.len - 1)));
    }

    fn confidence(self: *const Question) f64 {
        if (self.held.items.len < 2) return 0;
        return 1.96 * self.spread() / @sqrt(@as(f64, @floatFromInt(self.held.items.len)));
    }
};

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "zig-out/evaluation-answers";

    var dir = std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true }) catch {
        std.debug.print("evaluation_report: no answers under {s}; nobody has taken part yet\n", .{root});
        return 1;
    };
    defer dir.close(io);

    var questions: std.StringArrayHashMapUnmanaged(Question) = .empty;
    var people: usize = 0;
    var scored: usize = 0;
    var left_out: usize = 0;
    var repeats: usize = 0;
    var repeat_apart: f64 = 0;

    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".json")) continue;
        const path = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, entry.name });
        const text = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 20)) catch continue;
        const sheet = std.json.parseFromSliceLeaky(Sheet, gpa, text, .{ .ignore_unknown_fields = true }) catch {
            left_out += 1;
            continue;
        };
        // A sheet that answered almost nothing is left out and said to be.
        if (sheet.answers.len < 4) {
            left_out += 1;
            continue;
        }
        people += 1;
        var first_repeat: ?f64 = null;
        for (sheet.answers) |one| {
            scored += 1;
            var walk_scores = one.scores.map.iterator();
            var sheet_mean: f64 = 0;
            var counted: f64 = 0;
            while (walk_scores.next()) |pair| {
                const held = try questions.getOrPut(gpa, pair.key_ptr.*);
                if (!held.found_existing) held.value_ptr.* = .{ .name = pair.key_ptr.* };
                try held.value_ptr.held.append(gpa, pair.value_ptr.*);
                sheet_mean += pair.value_ptr.*;
                counted += 1;
            }
            if (counted > 0 and one.repeat) {
                repeats += 1;
                if (first_repeat) |held| repeat_apart += @abs(held - sheet_mean / counted) else first_repeat = sheet_mean / counted;
            }
        }
    }

    if (people == 0) {
        std.debug.print("evaluation_report: no sheet under {s} carried answers; the kit is ready and the participation is not\n", .{root});
        return 1;
    }

    std.debug.print("evaluation_report: {d} participant(s), {d} sample(s) scored, {d} sheet(s) left out\n", .{ people, scored, left_out });
    for (questions.values()) |*one| {
        std.debug.print("evaluation_report: {s} {d:.2} out of 5, give or take {d:.2}, over {d} answer(s)\n", .{
            one.name,
            one.mean(),
            one.confidence(),
            one.held.items.len,
        });
    }
    if (repeats > 0) {
        std.debug.print("evaluation_report: a repeated sample was answered {d:.2} apart on average, which is how steady the answers are\n", .{repeat_apart / @as(f64, @floatFromInt(repeats))});
    }
    // What the numbers do not say, said here so nobody reads more into them.
    if (people < 12) {
        std.debug.print("evaluation_report: fewer than twelve people took part, so this is a pilot rather than a result\n", .{});
    }
    return 0;
}
