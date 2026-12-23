//! The engine's own instance matte: which pixels belong to the person a
//! composite is keying, rather than to whoever is standing beside them. The
//! shape the model has and the way it is read live in the engine beside the
//! reader; what is here is how it is taught.

const std = @import("std");
const engine = @import("instance_matte");

pub const side = engine.side;
pub const pixels = engine.pixels;
pub const input = engine.input;
pub const chan = engine.chan;
pub const taps = engine.taps;
pub const middles = engine.middles;
pub const weight_count = engine.weight_count;
pub const nearness = engine.nearness;

pub const dilations = engine.dilations;

const V = @Vector(chan, f32);

/// The net as the trainer holds it: the engine's own, with room beside it for
/// the layers a step reads back on its way down the gradient.
pub const Net = struct {
    net: engine.Net = .{},
    block: []f32 = &.{},
    /// Where a patch's gradients are gathered before any weight moves: a
    /// layer's weights are read at every cell, so each has to be summed over
    /// the whole patch and applied once.
    slopes: engine.Net = .{},
    slope_block: []f32 = &.{},
    /// What each layer drew, kept whole because a step reads all of it back.
    drawn: [][]f32 = &.{},
    answer: [pixels]f32 = @splat(0),
    gradient: [][]f32 = &.{},

    pub fn init(gpa: std.mem.Allocator) !Net {
        var self: Net = .{};
        self.block = try gpa.alloc(f32, weight_count + 2 * pixels * chan);
        @memset(self.block, 0);
        self.net.bind(self.block);
        self.slope_block = try gpa.alloc(f32, weight_count + 2 * pixels * chan);
        @memset(self.slope_block, 0);
        self.slopes.bind(self.slope_block);
        self.drawn = try gpa.alloc([]f32, middles + 1);
        self.gradient = try gpa.alloc([]f32, middles + 1);
        for (self.drawn, self.gradient) |*layer, *slopes| {
            layer.* = try gpa.alloc(f32, pixels * chan);
            slopes.* = try gpa.alloc(f32, pixels * chan);
        }
        return self;
    }

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        for (self.drawn, self.gradient) |layer, slopes| {
            gpa.free(layer);
            gpa.free(slopes);
        }
        gpa.free(self.drawn);
        gpa.free(self.gradient);
        gpa.free(self.block);
        gpa.free(self.slope_block);
        self.* = .{};
    }

    /// Takes another net's weights, which is how a thread starts a batch
    /// from where the last one ended.
    pub fn takeWeights(self: *Net, from: *const Net) void {
        @memcpy(self.block[0..weight_count], from.block[0..weight_count]);
    }

    /// Adds what another thread gathered to what this net holds.
    pub fn takeSlopes(self: *Net, from: *const Net) void {
        for (self.slope_block[0..weight_count], from.slope_block[0..weight_count]) |*into, held| into.* += held;
    }

    pub fn seed(self: *Net, rand: std.Random) void {
        spread(self.net.first_w, rand, 2);
        for (self.net.middle_w) |w| spread(w, rand, chan);
        spread(self.net.head_w, rand, chan);
    }

    /// Weights drawn for the fan the layer reads over, which is what keeps a
    /// stack of layers from either dying or blowing up as it is taught.
    fn spread(w: []f32, rand: std.Random, fan_in: usize) void {
        const reach = @sqrt(2.0 / @as(f32, @floatFromInt(taps * fan_in)));
        for (w) |*x| x.* = rand.floatNorm(f32) * reach;
    }

    /// Every layer, kept as it is drawn so a step can read it back.
    pub fn draw(self: *Net, in: *const [input]f32) void {
        self.net.readFirst(in, self.drawn[0]);
        for (0..middles) |which| self.net.readMiddle(which, self.drawn[which], self.drawn[which + 1]);
        self.net.readHead(self.drawn[middles], &self.answer);
    }

    pub fn matte(self: *Net, in: *const [input]f32, out: *[pixels]f32) void {
        self.draw(in);
        out.* = self.answer;
    }
};

/// What one patch is judged by, past the plain distance to its alpha: the
/// edge where a matte is read, and the people the matte must not take.
pub const Judgement = struct {
    /// How much heavier a cell on the person's own edge counts. A matte is
    /// looked at along its boundary, so that is where error shows.
    boundary: f32 = 3.0,
    /// How hard a cell belonging to somebody else is pushed down. Leakage is
    /// the failure a keyer is actually judged by.
    leakage: f32 = 14.0,
    /// How much heavier a cell counts where the line the model is guided by
    /// is plainly wrong: an arm reached across is the person's and nowhere
    /// near their body line, and that is the case the picture has to answer.
    reach: f32 = 10.0,
};

fn vec(from: []const f32, at: usize) V {
    return from[at..][0..chan].*;
}

fn put(into: []f32, at: usize, value: V) void {
    const held: [chan]f32 = value;
    @memcpy(into[at..][0..chan], &held);
}

fn tapAt(row: usize, column: usize, ty: isize, tx: isize, dilation: usize) usize {
    const reach: isize = @intCast(dilation);
    const last: isize = @intCast(side - 1);
    const sy = std.math.clamp(@as(isize, @intCast(row)) + ty * reach, 0, last);
    const sx = std.math.clamp(@as(isize, @intCast(column)) + tx * reach, 0, last);
    return @intCast(sy * @as(isize, @intCast(side)) + sx);
}

/// One step down the gradient for one patch. The loss is the distance to the
/// alpha the picture came with, weighted along the person's own edge, plus a
/// penalty on every cell the matte takes from whoever else is in frame.
pub fn learn(self: *Net, in: *const [input]f32, want: *const [pixels]f32, others: *const [pixels]f32, judged: Judgement, rate: f32) f32 {
    self.forget();
    const loss = gather(self, in, want, others, judged);
    self.apply(rate);
    return loss;
}

/// Clears what a batch has gathered so far.
pub fn forget(self: *Net) void {
    @memset(self.slope_block[0..weight_count], 0);
}

/// Moves the weights by what the batch gathered.
/// Moves the weights by what the batch gathered, with the step held to a
/// length: one batch of hard lessons can gather a slope steep enough to throw
/// every weight past where any picture is, and a held step cannot.
pub fn apply(self: *Net, rate: f32) void {
    var length: f32 = 0;
    for (self.slope_block[0..weight_count]) |gathered| length += gathered * gathered;
    length = @sqrt(length);
    if (!std.math.isFinite(length)) return;
    // Only a step long enough to be a spike is held; an ordinary one is left
    // alone, because holding every step is a slower way to learn.
    const held = if (length > 10.0) rate * 10.0 / length else rate;
    for (self.block[0..weight_count], self.slope_block[0..weight_count]) |*weight, gathered| {
        weight.* -= held * gathered;
    }
}

/// Adds one patch's gradients to what the batch has gathered, without moving
/// a weight: a batch is gathered across as many threads as the machine has
/// and applied once, so the step is the same whoever gathered it.
pub fn gather(self: *Net, in: *const [input]f32, want: *const [pixels]f32, others: *const [pixels]f32, judged: Judgement) f32 {
    self.draw(in);
    const net = &self.net;

    var d_head: [pixels]f32 = undefined;
    var loss: f32 = 0;
    const scale = 2.0 / @as(f32, @floatFromInt(pixels));
    var guided: f32 = 0;
    for (in[pixels..]) |said| guided = @max(guided, said);
    for (self.answer, 0..) |o, i| {
        // A cell beside one that is not the person is a cell on the edge.
        var edge: f32 = 0;
        const row = i / side;
        const column = i % side;
        if (row > 0) edge = @max(edge, @abs(want[i] - want[i - side]));
        if (row + 1 < side) edge = @max(edge, @abs(want[i] - want[i + side]));
        if (column > 0) edge = @max(edge, @abs(want[i] - want[i - 1]));
        if (column + 1 < side) edge = @max(edge, @abs(want[i] - want[i + 1]));
        // Where the guidance disagrees with the alpha, the picture is the
        // only thing that can answer, so that is where the error is counted.
        const astray = if (guided > 0.1) @abs(want[i] - in[pixels + i]) else 0;
        const weight = 1.0 + judged.boundary * edge + judged.reach * astray;
        const diff = o - want[i];
        loss += diff * diff * weight;
        var grad = diff * weight;
        // Whatever the matte takes from somebody else is pushed down, whether
        // or not the alpha it was given happens to agree.
        const theirs = others[i] * (1 - want[i]);
        if (theirs > 0) {
            loss += judged.leakage * theirs * o * o;
            grad += judged.leakage * theirs * o;
        }
        // Through the sigmoid on the way back.
        d_head[i] = grad * scale * o * (1 - o);
    }

    // The head, and the slope it hands the last layer the stack drew.
    const head_weights = vec(net.head_w, 0);
    var d_head_w: V = @splat(0);
    var d_head_b: f32 = 0;
    const last = self.gradient[middles];
    for (d_head, 0..) |d, p| {
        const held = vec(self.drawn[middles], p * chan);
        d_head_w += @as(V, @splat(d)) * held;
        d_head_b += d;
        put(last, p * chan, @as(V, @splat(d)) * head_weights * slope(held));
    }
    put(self.slopes.head_w, 0, vec(self.slopes.head_w, 0) + d_head_w);
    self.slopes.head_b[0] += d_head_b;

    // Each middle layer in turn, back to the one that read the picture.
    var which = middles;
    while (which > 0) : (which -= 1) {
        back(net.middle_w[which - 1], self.slopes.middle_w[which - 1], self.slopes.middle_b[which - 1], self.drawn[which - 1], self.gradient[which], self.gradient[which - 1], dilations[which], which > 1);
    }
    backFirst(&self.slopes, in, self.gradient[0]);
    return loss / @as(f32, @floatFromInt(pixels));
}

/// Leaky through the layer's own answer, which carries the sign the step needs.
fn slope(held: V) V {
    return @select(f32, held > @as(V, @splat(0)), @as(V, @splat(1)), @as(V, @splat(0.1)));
}

/// One middle layer on the way back: the weights it moves, and the slope it
/// hands the layer before it when there is one.
fn back(w: []const f32, d_w: []f32, d_b: []f32, from: []const f32, d_out: []const f32, d_in: []f32, dilation: usize, wanted: bool) void {
    if (wanted) @memset(d_in, 0);
    var gathered_b: V = @splat(0);
    for (0..side) |row| {
        for (0..side) |column| {
            const d = vec(d_out, (row * side + column) * chan);
            gathered_b += d;
            var tap: usize = 0;
            for ([_]isize{ -1, 0, 1 }) |ty| {
                for ([_]isize{ -1, 0, 1 }) |tx| {
                    const at = tapAt(row, column, ty, tx, dilation) * chan;
                    for (0..chan) |ci| {
                        const where = (tap * chan + ci) * chan;
                        if (wanted) d_in[at + ci] += @reduce(.Add, vec(w, where) * d);
                        put(d_w, where, vec(d_w, where) + @as(V, @splat(from[at + ci])) * d);
                    }
                    tap += 1;
                }
            }
        }
    }
    put(d_b, 0, vec(d_b, 0) + gathered_b);
    if (wanted) {
        for (0..pixels) |p| put(d_in, p * chan, vec(d_in, p * chan) * slope(vec(from, p * chan)));
    }
}

/// The layer that reads the picture and the body line: nothing is handed
/// further back, so only its own weights move.
fn backFirst(slopes: *engine.Net, in: *const [input]f32, d_out: []const f32) void {
    var gathered_b: V = @splat(0);
    for (0..side) |row| {
        for (0..side) |column| {
            const d = vec(d_out, (row * side + column) * chan);
            gathered_b += d;
            var tap: usize = 0;
            for ([_]isize{ -1, 0, 1 }) |ty| {
                for ([_]isize{ -1, 0, 1 }) |tx| {
                    const from = tapAt(row, column, ty, tx, dilations[0]);
                    const picture = (tap * 2) * chan;
                    const line = (tap * 2 + 1) * chan;
                    put(slopes.first_w, picture, vec(slopes.first_w, picture) + @as(V, @splat(in[from])) * d);
                    put(slopes.first_w, line, vec(slopes.first_w, line) + @as(V, @splat(in[pixels + from])) * d);
                    tap += 1;
                }
            }
        }
    }
    put(slopes.first_b, 0, vec(slopes.first_b, 0) + gathered_b);
}
