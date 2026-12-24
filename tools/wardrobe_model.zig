//! How the neural clothing transfer is taught. The shape it has and the way it
//! is read live in the engine beside the reader; what is here is the gradient
//! for each layer and the step that moves them.

const std = @import("std");
pub const engine = @import("wardrobe_transfer");
const conv = engine.conv;

pub const side = engine.side;
pub const channels = engine.channels;
pub const out_channels = engine.out_channels;
pub const pixels = engine.pixels;
pub const input = engine.input;
pub const weight_count = engine.weight_count;
pub const steps = engine.steps;
pub const widths = engine.widths;

const Down0 = conv.Layer(steps[0], widths[0], widths[1]);
const Down1 = conv.Layer(steps[1], widths[1], widths[2]);
const Down2 = conv.Layer(steps[2], widths[2], widths[3]);
const Up0 = conv.Layer(steps[3], widths[3], widths[2]);
const Up1 = conv.Layer(steps[2], widths[2], widths[1]);
const Up2 = conv.Layer(steps[1], widths[1], out_channels);

/// The net as the trainer holds it: the engine's own, with a second copy of
/// every weight to gather a batch's gradients in and room for the slopes each
/// layer hands the one before it.
pub const Net = struct {
    net: engine.Net = .{},
    slopes: engine.Net = .{},
    block: []f32 = &.{},
    slope_block: []f32 = &.{},
    back: [5][]f32 = @splat(&.{}),
    drawn: [pixels]f32 = @splat(0),

    pub fn init(gpa: std.mem.Allocator) !Net {
        var self: Net = .{};
        self.block = try gpa.alloc(f32, weight_count + engine.work_count);
        @memset(self.block, 0);
        self.net.bind(self.block);
        self.slope_block = try gpa.alloc(f32, weight_count + engine.work_count);
        @memset(self.slope_block, 0);
        self.slopes.bind(self.slope_block);
        const room = [_]usize{
            steps[1] * steps[1] * widths[1],
            steps[2] * steps[2] * widths[2],
            steps[3] * steps[3] * widths[3],
            steps[2] * steps[2] * widths[2],
            steps[1] * steps[1] * widths[1],
        };
        for (&self.back, room) |*held, wanted| held.* = try gpa.alloc(f32, wanted);
        return self;
    }

    pub fn deinit(self: *Net, gpa: std.mem.Allocator) void {
        for (self.back) |held| gpa.free(held);
        gpa.free(self.block);
        gpa.free(self.slope_block);
        self.* = .{};
    }

    pub fn seed(self: *Net, rand: std.Random) void {
        const reading = [_]usize{ widths[0], widths[1], widths[2] };
        const drawing = [_]usize{ widths[3], widths[2], widths[1] };
        for (self.net.down_w, reading) |w, fan| spread(w, rand, 9 * fan);
        for (self.net.up_w, drawing) |w, fan| spread(w, rand, 9 * fan);
    }

    fn spread(w: []f32, rand: std.Random, fan_in: usize) void {
        const reach = @sqrt(2.0 / @as(f32, @floatFromInt(@max(fan_in, 1))));
        for (w) |*x| x.* = rand.floatNorm(f32) * reach;
    }

    pub fn takeWeights(self: *Net, from: *const Net) void {
        @memcpy(self.block[0..weight_count], from.block[0..weight_count]);
    }

    pub fn takeSlopes(self: *Net, from: *const Net) void {
        for (self.slope_block[0..weight_count], from.slope_block[0..weight_count]) |*into, held| into.* += held;
    }
};

pub fn forget(self: *Net) void {
    @memset(self.slope_block[0..weight_count], 0);
}

/// Moves the weights by what the batch gathered, with the step held to a
/// length so one hard lesson cannot throw every weight past where any garment
/// is.
pub fn apply(self: *Net, rate: f32) void {
    var length: f32 = 0;
    for (self.slope_block[0..weight_count]) |gathered| length += gathered * gathered;
    length = @sqrt(length);
    if (!std.math.isFinite(length)) return;
    const held = if (length > 1.0) rate / length else rate;
    for (self.block[0..weight_count], self.slope_block[0..weight_count]) |*weight, gathered| {
        weight.* -= held * gathered;
    }
}

/// How much harder an error inside the garment counts than one outside it. A
/// transfer judged over the whole patch learns to redraw the background, which
/// is the one part it was never asked to change.
pub const inside: f32 = 6.0;

/// One lesson: the wearer and the garment go in, what the engine drew with
/// that garment fitted is what should come out, and the distance between them
/// moves every weight. The garment's own mask says which pixels matter.
pub fn gather(self: *Net, in: *const [input]f32, want: *const [pixels]f32, worn_mask: *const [side * side]f32) f32 {
    self.net.wear(in, &self.drawn);

    var loss: f32 = 0;
    var d_out: [pixels]f32 = undefined;
    const scale = 2.0 / @as(f32, @floatFromInt(pixels));
    const cells = side * side;
    // The garment's share of the patch, so a small region on a photograph
    // weighs as much as a large one drawn: otherwise the cheapest answer on
    // a small region is to copy the wearer and let the region go.
    var region: f32 = 0;
    for (worn_mask) |covers| region += covers;
    const whole: f32 = @floatFromInt(cells);
    const inside_weight = inside * @sqrt(whole / @max(region, whole / 64.0));
    for (self.drawn, want.*, 0..) |drew, wanted, i| {
        // The coverage plane is judged on its own against the garment's own
        // mask, and the colour planes only where the garment is: what the
        // model draws under cloth that is not there is nobody's business.
        const covers = worn_mask[i % cells];
        const weight = if (i >= channels * cells) inside else 1.0 + inside_weight * covers;
        const diff = (drew - wanted) * weight;
        loss += diff * diff;
        d_out[i] = diff * scale;
    }

    Up2.doubleBack(self.net.up_w[2], self.slopes.up_w[2], self.slopes.up_b[2], self.net.drawn[4], &self.drawn, &d_out, self.back[4], false, true);
    Up1.doubleBack(self.net.up_w[1], self.slopes.up_w[1], self.slopes.up_b[1], self.net.drawn[3], self.net.drawn[4], self.back[4], self.back[3], true, true);
    Up0.doubleBack(self.net.up_w[0], self.slopes.up_w[0], self.slopes.up_b[0], self.net.drawn[2], self.net.drawn[3], self.back[3], self.back[2], true, true);
    Down2.halfBack(self.net.down_w[2], self.slopes.down_w[2], self.slopes.down_b[2], self.net.drawn[1], self.net.drawn[2], self.back[2], self.back[1], true);
    Down1.halfBack(self.net.down_w[1], self.slopes.down_w[1], self.slopes.down_b[1], self.net.drawn[0], self.net.drawn[1], self.back[1], self.back[0], true);
    Down0.halfBack(self.net.down_w[0], self.slopes.down_w[0], self.slopes.down_b[0], in, self.net.drawn[0], self.back[0], &.{}, false);
    return loss / @as(f32, @floatFromInt(pixels));
}
