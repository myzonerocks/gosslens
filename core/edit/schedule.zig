//! Which media stays open. A reel references more media than any machine
//! holds decoders for, so the scheduler answers, for a time and a budget,
//! what to open now, what to keep and what to let go. Decisions come from the
//! timeline rather than from playback history, so a seek is not a special
//! case.

const std = @import("std");
const plan_mod = @import("plan.zig");
const rational = @import("rational.zig");
const evaluate = @import("evaluate.zig");

pub const Error = rational.Error || error{OutOfMemory};

/// The most media one scheduler holds open at once. A host with fewer
/// decoders passes its own, smaller, capacity.
pub const max_resident: usize = 16;

/// What a host should do before rendering at a time: open these, close those,
/// and keep everything else as it is.
pub const Step = struct {
    open: []const u32,
    close: []const u32,
    /// Media the window needs that the budget could not hold. A host either
    /// raises the budget or accepts that these are not ready.
    starved: []const u32,
};

/// One item held open, and the time it was last needed at.
const Resident = struct {
    item: u32,
    last_needed: i64,
};

pub const Scheduler = struct {
    capacity: usize,
    resident: [max_resident]Resident = @splat(.{ .item = 0, .last_needed = 0 }),
    count: usize = 0,
    /// Rises every step, so "least recently needed" is an order rather than a
    /// clock a seek can run backwards.
    tick: i64 = 0,

    pub fn init(capacity: usize) Scheduler {
        return .{ .capacity = @min(@max(capacity, 1), max_resident) };
    }

    pub fn holds(self: *const Scheduler, item: u32) bool {
        for (self.resident[0..self.count]) |held| {
            if (held.item == item) return true;
        }
        return false;
    }

    fn touch(self: *Scheduler, item: u32) void {
        for (self.resident[0..self.count]) |*held| {
            if (held.item == item) held.last_needed = self.tick;
        }
    }

    fn evictOne(self: *Scheduler, keep: []const u32) ?u32 {
        var oldest: ?usize = null;
        for (self.resident[0..self.count], 0..) |held, index| {
            var needed = false;
            for (keep) |item| {
                if (item == held.item) needed = true;
            }
            if (needed) continue;
            if (oldest == null or held.last_needed < self.resident[oldest.?].last_needed) oldest = index;
        }
        const at = oldest orelse return null;
        const item = self.resident[at].item;
        self.resident[at] = self.resident[self.count - 1];
        self.count -= 1;
        return item;
    }

    /// Plans the step for rendering at `when`, reading ahead by `prefetch`.
    /// The lists are allocated from `gpa` and owned by the caller.
    ///
    /// Media already open is never reopened: that is what makes a seek cheap
    /// when it lands inside what is already resident.
    pub fn advance(
        self: *Scheduler,
        gpa: std.mem.Allocator,
        plan: plan_mod.Plan,
        cuts: []const plan_mod.Cut,
        when: rational.Time,
        prefetch: rational.Time,
        out_close: *std.ArrayList(u32),
    ) Error!Step {
        self.tick += 1;
        const until = try when.add_(prefetch);

        var wanted: [max_resident]u32 = undefined;
        // Asked for more than the budget holds on purpose: what the window
        // needs and what fits are different questions, and a host is told both.
        const count = try evaluate.liveOver(plan, cuts, when, until, &wanted);
        const needed = wanted[0..count];

        var open: std.ArrayList(u32) = .empty;
        var starved: std.ArrayList(u32) = .empty;

        for (needed) |item| {
            if (self.holds(item)) {
                self.touch(item);
                continue;
            }
            if (self.count == self.capacity) {
                const evicted = self.evictOne(needed) orelse {
                    try starved.append(gpa, item);
                    continue;
                };
                try out_close.append(gpa, evicted);
            }
            self.resident[self.count] = .{ .item = item, .last_needed = self.tick };
            self.count += 1;
            try open.append(gpa, item);
        }

        return .{
            .open = try open.toOwnedSlice(gpa),
            .close = out_close.items,
            .starved = try starved.toOwnedSlice(gpa),
        };
    }

    /// Lets everything go, which is what closing a project does.
    pub fn clear(self: *Scheduler) void {
        self.count = 0;
    }
};

const t = std.testing;

fn secondsAt(us: i64) rational.Time {
    return .{ .value = us, .rate = 1_000_000 };
}

fn reel(cuts: *[24]plan_mod.Cut) plan_mod.Plan {
    for (cuts, 0..) |*cut, k| {
        const at_us: i64 = @intCast(k * 1_000_000);
        cut.* = .{ .item = @intCast(k), .start_us = at_us, .end_us = at_us + 1_000_000 };
    }
    return .{ .cut_count = cuts.len };
}

test "a long reel opens only what the window needs" {
    const gpa = t.allocator;
    var cuts: [24]plan_mod.Cut = undefined;
    const plan = reel(&cuts);

    var scheduler = Scheduler.init(4);
    var close: std.ArrayList(u32) = .empty;
    defer close.deinit(gpa);

    const step = try scheduler.advance(gpa, plan, &cuts, secondsAt(0), secondsAt(2_000_000), &close);
    defer gpa.free(step.open);
    defer gpa.free(step.starved);

    try t.expectEqual(@as(usize, 2), step.open.len);
    try t.expectEqual(@as(usize, 0), step.close.len);
    try t.expectEqual(@as(usize, 0), step.starved.len);
    try t.expect(scheduler.holds(0) and scheduler.holds(1));
    try t.expect(!scheduler.holds(5));
}

test "media already open is not opened again, however the time was reached" {
    const gpa = t.allocator;
    var cuts: [24]plan_mod.Cut = undefined;
    const plan = reel(&cuts);

    var scheduler = Scheduler.init(4);
    var close: std.ArrayList(u32) = .empty;
    defer close.deinit(gpa);

    const first = try scheduler.advance(gpa, plan, &cuts, secondsAt(0), secondsAt(1_000_000), &close);
    gpa.free(first.open);
    gpa.free(first.starved);

    // Jumping away and straight back reopens nothing: the second item was
    // still resident, which is what makes a short seek cheap.
    const away = try scheduler.advance(gpa, plan, &cuts, secondsAt(1_000_000), secondsAt(1_000_000), &close);
    gpa.free(away.open);
    gpa.free(away.starved);
    const back = try scheduler.advance(gpa, plan, &cuts, secondsAt(0), secondsAt(1_000_000), &close);
    defer gpa.free(back.open);
    defer gpa.free(back.starved);
    try t.expectEqual(@as(usize, 0), back.open.len);
}

test "a seek past the budget closes the oldest rather than everything" {
    const gpa = t.allocator;
    var cuts: [24]plan_mod.Cut = undefined;
    const plan = reel(&cuts);

    var scheduler = Scheduler.init(2);
    var close: std.ArrayList(u32) = .empty;
    defer close.deinit(gpa);

    const early = try scheduler.advance(gpa, plan, &cuts, secondsAt(0), secondsAt(1_500_000), &close);
    gpa.free(early.open);
    gpa.free(early.starved);
    try t.expect(scheduler.holds(0) and scheduler.holds(1));

    const far = try scheduler.advance(gpa, plan, &cuts, secondsAt(20_000_000), secondsAt(1_500_000), &close);
    defer gpa.free(far.open);
    defer gpa.free(far.starved);
    try t.expectEqual(@as(usize, 2), far.open.len);
    try t.expectEqual(@as(usize, 2), close.items.len);
    try t.expect(scheduler.holds(20) and scheduler.holds(21));
    try t.expect(!scheduler.holds(0));
}

test "a window wanting more than the budget says which media it could not hold" {
    const gpa = t.allocator;
    var cuts: [24]plan_mod.Cut = undefined;
    const plan = reel(&cuts);

    var scheduler = Scheduler.init(2);
    var close: std.ArrayList(u32) = .empty;
    defer close.deinit(gpa);

    const step = try scheduler.advance(gpa, plan, &cuts, secondsAt(0), secondsAt(4_000_000), &close);
    defer gpa.free(step.open);
    defer gpa.free(step.starved);
    try t.expectEqual(@as(usize, 2), step.open.len);
    // The window reaches four pieces of media and the budget holds two, so
    // the other two are named rather than silently missing.
    try t.expectEqual(@as(usize, 2), step.starved.len);
}

test "closing a project lets everything go" {
    const gpa = t.allocator;
    var cuts: [24]plan_mod.Cut = undefined;
    const plan = reel(&cuts);

    var scheduler = Scheduler.init(4);
    var close: std.ArrayList(u32) = .empty;
    defer close.deinit(gpa);
    const step = try scheduler.advance(gpa, plan, &cuts, secondsAt(0), secondsAt(1_000_000), &close);
    gpa.free(step.open);
    gpa.free(step.starved);

    scheduler.clear();
    try t.expect(!scheduler.holds(0));
    try t.expectEqual(@as(usize, 0), scheduler.count);
}
