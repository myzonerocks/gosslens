//! How the neural clothing transfer is taught: lessons the engine drew itself,
//! a batch gathered across the machine's cores, and the model written out as
//! the ONNX the engine reads back. A run that cannot be read back is a run
//! that did not happen.

const std = @import("std");
const png = @import("png");
const model = @import("wardrobe_model");

const side = model.side;
const cells = side * side;

const Lesson = struct {
    in: [model.input]f32,
    want: [model.pixels]f32,
    worn: [cells]f32,
    /// A photographed wearer rather than a drawn one.
    photographed: bool = false,
};

fn readRgba(gpa: std.mem.Allocator, io: std.Io, path: []const u8) ?[]u8 {
    const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 20)) catch return null;
    const image = png.decodeRgba(gpa, bytes) catch return null;
    if (image.width != side or image.height != side) return null;
    return image.pixels;
}

fn readLessons(gpa: std.mem.Allocator, io: std.Io, root: []const u8, into: *std.ArrayList(Lesson)) !void {
    var dir = try std.Io.Dir.cwd().openDir(io, root, .{ .iterate = true });
    defer dir.close(io);
    var walk = dir.iterate();
    while (try walk.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".had.png")) continue;
        const stem = entry.name[0 .. entry.name.len - ".had.png".len];
        const had = readRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}/{s}.had.png", .{ root, stem })) orelse continue;
        const reference = readRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}/{s}.ref.png", .{ root, stem })) orelse continue;
        const reference_mask = readRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}/{s}.refmsk.png", .{ root, stem })) orelse continue;
        const want = readRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}/{s}.want.png", .{ root, stem })) orelse continue;
        const worn = readRgba(gpa, io, try std.fmt.allocPrint(gpa, "{s}/{s}.wornmsk.png", .{ root, stem })) orelse continue;

        var lesson: Lesson = undefined;
        model.engine.fillPicture(had, reference, reference_mask, &lesson.in);
        for (0..cells) |i| {
            for (0..model.channels) |c| {
                lesson.want[c * cells + i] = @as(f32, @floatFromInt(want[i * 4 + c])) / 255.0 - 0.5;
            }
            lesson.worn[i] = @as(f32, @floatFromInt(worn[i * 4])) / 255.0;
            // The coverage the model is asked for is the garment's own mask on
            // the wearer, which the engine drew beside the target.
            lesson.want[model.channels * cells + i] = lesson.worn[i];
        }
        lesson.photographed = std.mem.startsWith(u8, stem, "photo");
        try into.append(gpa, lesson);
    }
}

fn gatherShare(one: *model.Net, lessons: []const Lesson, share: []const usize, loss: *f64) void {
    for (share) |at| {
        loss.* += model.gather(one, &lessons[at].in, &lessons[at].want, &lessons[at].worn);
    }
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    const io = init.io;
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    const root = args.next() orelse "/private/tmp/wardrobe-drawn";
    const out_path = args.next() orelse ".models/wardrobe_transfer.onnx";
    const rounds: usize = if (args.next()) |n| try std.fmt.parseInt(usize, n, 10) else 40;
    const given_rate: f32 = if (args.next()) |n| try std.fmt.parseFloat(f32, n) else 0.5;

    var lessons: std.ArrayList(Lesson) = .empty;
    defer lessons.deinit(gpa);
    readLessons(gpa, io, root, &lessons) catch {}; // failure ignored: the count below says whether there is enough
    if (lessons.items.len < 50) {
        std.debug.print("wardrobe_train: {d} lesson(s) under {s}; run wardrobe-corpus first\n", .{ lessons.items.len, root });
        return 1;
    }
    // Every fifth lesson is held back whole, so what is reported is read off
    // garments and figures the model was never taught. The lessons are
    // shuffled once first, so the drawn and the photographed are held back
    // alike rather than whichever the directory listed last.
    var prng = std.Random.DefaultPrng.init(0xC107_4E55);
    prng.random().shuffle(Lesson, lessons.items);
    const learn_from = lessons.items.len * 4 / 5;
    var photographed: usize = 0;
    for (lessons.items[0..learn_from]) |lesson| photographed += @intFromBool(lesson.photographed);
    std.debug.print("wardrobe_train: {d} lesson(s), {d} held back, {d} of the learned photographed\n", .{ lessons.items.len, lessons.items.len - learn_from, photographed });

    var net = try model.Net.init(gpa);
    defer net.deinit(gpa);
    net.seed(prng.random());

    const hands = @max(1, (std.Thread.getCpuCount() catch 2) - 1);
    const crew = try gpa.alloc(model.Net, hands);
    defer gpa.free(crew);
    for (crew) |*one| one.* = try model.Net.init(gpa);
    defer for (crew) |*one| one.deinit(gpa);
    const threads = try gpa.alloc(?std.Thread, hands);
    defer gpa.free(threads);
    const shares = try gpa.alloc(f64, hands);
    defer gpa.free(shares);

    // A photographed lesson is taken as many times a round as it takes to
    // weigh the same as the drawn ones, so the model sees both kinds equally.
    const drawn_count = learn_from - photographed;
    const repeat: usize = if (photographed == 0) 1 else @max(1, drawn_count / photographed);
    const order = try gpa.alloc(usize, drawn_count + photographed * repeat);
    defer gpa.free(order);
    var filled: usize = 0;
    for (lessons.items[0..learn_from], 0..) |lesson, i| {
        const times: usize = if (lesson.photographed) repeat else 1;
        for (0..times) |_| {
            order[filled] = i;
            filled += 1;
        }
    }

    const batch: usize = 64;
    var rate: f32 = given_rate;
    for (0..rounds) |round| {
        prng.random().shuffle(usize, order);
        var loss: f64 = 0;
        var from: usize = 0;
        while (from < order.len) : (from += batch) {
            const until = @min(from + batch, order.len);
            const share = (until - from + hands - 1) / hands;
            for (crew, threads, shares, 0..) |*one, *thread, *held, hand| {
                one.takeWeights(&net);
                model.forget(one);
                held.* = 0;
                const first = @min(from + hand * share, until);
                const last = @min(first + share, until);
                thread.* = if (first >= last) null else std.Thread.spawn(.{}, gatherShare, .{ one, lessons.items, order[first..last], held }) catch null;
                if (thread.* == null and first < last) gatherShare(one, lessons.items, order[first..last], held);
            }
            model.forget(&net);
            for (crew, threads, shares) |*one, thread, held| {
                if (thread) |t| t.join();
                net.takeSlopes(one);
                loss += held;
            }
            const counted: f32 = @floatFromInt(until - from);
            for (net.slope_block[0..model.weight_count]) |*gathered| gathered.* /= counted;
            model.apply(&net, rate);
        }
        rate *= 0.97;
        std.debug.print("wardrobe_train: round {d} loss {d:.5}\n", .{ round, loss / @as(f64, @floatFromInt(order.len)) });
    }

    // What it does on garments and figures it never saw, reported inside the
    // garment and outside it apart: a transfer that redrew the background
    // would read well on one and badly on the other.
    var inside_error: f64 = 0;
    var outside_error: f64 = 0;
    var covered_error: f64 = 0;
    var inside_cells: f64 = 0;
    var outside_cells: f64 = 0;
    var drawn: [model.pixels]f32 = undefined;
    for (lessons.items[learn_from..]) |lesson| {
        net.net.wear(&lesson.in, &drawn);
        for (0..cells) |i| {
            for (0..model.channels) |c| {
                const apart = @abs(drawn[c * cells + i] - lesson.want[c * cells + i]);
                if (lesson.worn[i] > 0.5) {
                    inside_error += apart;
                    inside_cells += 1;
                } else {
                    outside_error += apart;
                    outside_cells += 1;
                }
            }
            covered_error += @abs(drawn[model.channels * cells + i] - lesson.worn[i]);
        }
    }
    std.debug.print("wardrobe_train: on lessons it never saw, {d:.4} off inside the garment, {d:.4} off outside it, and its coverage {d:.4} off the garment's own\n", .{
        inside_error / @max(inside_cells, 1),
        outside_error / @max(outside_cells, 1),
        covered_error / (@as(f64, @floatFromInt(@max(lessons.items.len - learn_from, 1))) * @as(f64, @floatFromInt(cells))),
    });

    const bytes = try exportOnnx(gpa, &net);
    defer gpa.free(bytes);
    try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = out_path, .data = bytes });
    std.debug.print("wardrobe_train: wrote {s} ({d} bytes)\n", .{ out_path, bytes.len });

    // Read back through the engine's own reader and held to what was taught:
    // a model the engine cannot read is a model that does not exist.
    var reread = model.engine.read(gpa, bytes) orelse {
        std.debug.print("wardrobe_train: the engine cannot read back what was written\n", .{});
        return 1;
    };
    defer reread.deinit(gpa);
    var theirs: [model.pixels]f32 = undefined;
    net.net.wear(&lessons.items[learn_from].in, &drawn);
    reread.wear(&lessons.items[learn_from].in, &theirs);
    var worst: f32 = 0;
    for (drawn, theirs) |a, b| worst = @max(worst, @abs(a - b));
    if (worst > 1e-4) {
        std.debug.print("wardrobe_train: the engine draws {d:.7} away from what was taught\n", .{worst});
        return 1;
    }
    std.debug.print("wardrobe_train: the engine draws what was taught within {d:.7}\n", .{worst});
    return 0;
}

const Pb = struct {
    buf: std.ArrayList(u8) = .empty,
    a: std.mem.Allocator,

    fn varint(p: *Pb, v_in: u64) !void {
        var v = v_in;
        while (true) {
            var byte: u8 = @truncate(v & 0x7f);
            v >>= 7;
            if (v != 0) byte |= 0x80;
            try p.buf.append(p.a, byte);
            if (v == 0) break;
        }
    }
    fn tag(p: *Pb, field: u32, wire: u3) !void {
        try p.varint((@as(u64, field) << 3) | wire);
    }
    fn varintField(p: *Pb, field: u32, value: i64) !void {
        try p.tag(field, 0);
        try p.varint(@bitCast(value));
    }
    fn bytesField(p: *Pb, field: u32, value: []const u8) !void {
        try p.tag(field, 2);
        try p.varint(value.len);
        try p.buf.appendSlice(p.a, value);
    }
    fn floatField(p: *Pb, field: u32, value: f32) !void {
        try p.tag(field, 5);
        var raw: [4]u8 = undefined;
        std.mem.writeInt(u32, &raw, @bitCast(value), .little);
        try p.buf.appendSlice(p.a, &raw);
    }
};

fn valueInfo(a: std.mem.Allocator, name: []const u8, dims: []const i64) ![]u8 {
    var shape: Pb = .{ .a = a };
    for (dims) |d| {
        var dim: Pb = .{ .a = a };
        try dim.varintField(1, d);
        try shape.bytesField(1, dim.buf.items);
    }
    var tt: Pb = .{ .a = a };
    try tt.varintField(1, 1);
    try tt.bytesField(2, shape.buf.items);
    var typ: Pb = .{ .a = a };
    try typ.bytesField(1, tt.buf.items);
    var vi: Pb = .{ .a = a };
    try vi.bytesField(1, name);
    try vi.bytesField(2, typ.buf.items);
    return vi.buf.items;
}

fn initializer(a: std.mem.Allocator, name: []const u8, dims: []const i64, values: []const f32) ![]u8 {
    var t: Pb = .{ .a = a };
    for (dims) |d| try t.varintField(1, d);
    try t.varintField(2, 1);
    var raw: std.ArrayList(u8) = .empty;
    for (values) |v| {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, @bitCast(v), .little);
        try raw.appendSlice(a, &b);
    }
    try t.bytesField(9, raw.items);
    try t.bytesField(8, name);
    return t.buf.items;
}

fn node(a: std.mem.Allocator, op: []const u8, inputs: []const []const u8, outputs: []const []const u8) ![]u8 {
    return nodeWith(a, op, inputs, outputs, &.{});
}

fn nodeWith(a: std.mem.Allocator, op: []const u8, inputs: []const []const u8, outputs: []const []const u8, attributes: []const []const u8) ![]u8 {
    var nd: Pb = .{ .a = a };
    for (inputs) |i| try nd.bytesField(1, i);
    for (outputs) |o| try nd.bytesField(2, o);
    try nd.bytesField(4, op);
    for (attributes) |at| try nd.bytesField(5, at);
    return nd.buf.items;
}

/// A layer's weights in the order the format gives a convolution: every
/// output channel's taps together, rather than the tap-first order the net
/// reads them in.
fn convWeights(a: std.mem.Allocator, held: []const f32, cin: usize) ![]f32 {
    const out = try a.alloc(f32, held.len);
    const cout = held.len / (9 * cin);
    for (0..cout) |co| {
        for (0..cin) |ci| {
            for (0..9) |tap| {
                out[(co * cin + ci) * 9 + tap] = held[(tap * cin + ci) * cout + co];
            }
        }
    }
    return out;
}

/// The attribute kinds the graph names, by the numbers the format gives them.
fn attributeInts(a: std.mem.Allocator, name: []const u8, values: []const i64) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 7);
    for (values) |v| try at.varintField(8, v);
    return at.buf.items;
}

fn attributeInt(a: std.mem.Allocator, name: []const u8, value: i64) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 2);
    try at.varintField(3, value);
    return at.buf.items;
}

fn attributeFloat(a: std.mem.Allocator, name: []const u8, value: f32) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 1);
    try at.floatField(2, value);
    return at.buf.items;
}

fn attributeString(a: std.mem.Allocator, name: []const u8, value: []const u8) ![]u8 {
    var at: Pb = .{ .a = a };
    try at.bytesField(1, name);
    try at.varintField(20, 3);
    try at.bytesField(4, value);
    return at.buf.items;
}

fn exportOnnx(gpa: std.mem.Allocator, net: *const model.Net) ![]u8 {
    var arena_state = std.heap.ArenaAllocator.init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    var steps: [4]i64 = undefined;
    var widths: [4]i64 = undefined;
    for (model.steps, model.widths, 0..) |step, width, at| {
        steps[at] = @intCast(step);
        widths[at] = @intCast(width);
    }
    var g: Pb = .{ .a = a };

    // Down the ladder: each step reads three by three over a picture held at
    // its edges and halves it.
    var feeding: []const u8 = "worn";
    inline for (0..3) |step| {
        const held = try std.fmt.allocPrint(a, "dheld{d}", .{step});
        const drawn = try std.fmt.allocPrint(a, "ddrawn{d}", .{step});
        const answered = try std.fmt.allocPrint(a, "dout{d}", .{step});
        const edges = try std.fmt.allocPrint(a, "dedges{d}", .{step});
        const weights = try std.fmt.allocPrint(a, "dw{d}", .{step});
        const bias = try std.fmt.allocPrint(a, "db{d}", .{step});
        try g.bytesField(5, try initializerI64(a, edges, &.{8}, &.{ 0, 0, 1, 1, 0, 0, 1, 1 }));
        try g.bytesField(1, try nodeWith(a, "Pad", &.{ feeding, edges }, &.{held}, &.{try attributeString(a, "mode", "edge")}));
        try g.bytesField(1, try nodeWith(a, "Conv", &.{ held, weights, bias }, &.{drawn}, &.{
            try attributeInts(a, "kernel_shape", &.{ 3, 3 }),
            try attributeInts(a, "strides", &.{ 2, 2 }),
            try attributeInts(a, "pads", &.{ 0, 0, 0, 0 }),
            try attributeInt(a, "group", 1),
        }));
        try g.bytesField(1, try nodeWith(a, "LeakyRelu", &.{drawn}, &.{answered}, &.{try attributeFloat(a, "alpha", 0.1)}));
        try g.bytesField(5, try initializer(a, weights, &.{ widths[step + 1], widths[step], 3, 3 }, try convWeights(a, net.net.down_w[step], @intCast(widths[step]))));
        try g.bytesField(5, try initializer(a, bias, &.{widths[step + 1]}, net.net.down_b[step]));
        feeding = answered;
    }

    // And back up: each step doubles the picture and reads it, the last one
    // answering the three channels a torso is drawn in.
    inline for (0..3) |step| {
        const bigger = try std.fmt.allocPrint(a, "ubigger{d}", .{step});
        const held = try std.fmt.allocPrint(a, "uheld{d}", .{step});
        const drawn = try std.fmt.allocPrint(a, "udrawn{d}", .{step});
        const answered = try std.fmt.allocPrint(a, "uout{d}", .{step});
        const edges = try std.fmt.allocPrint(a, "uedges{d}", .{step});
        const sizes = try std.fmt.allocPrint(a, "usizes{d}", .{step});
        const weights = try std.fmt.allocPrint(a, "uw{d}", .{step});
        const bias = try std.fmt.allocPrint(a, "ub{d}", .{step});
        const reading = widths[3 - step];
        const writing = if (step == 2) @as(i64, @intCast(model.out_channels)) else widths[2 - step];
        const wide_out = steps[3 - step] * 2;
        try g.bytesField(5, try initializerI64(a, sizes, &.{4}, &.{ 1, reading, wide_out, wide_out }));
        try g.bytesField(1, try nodeWith(a, "Resize", &.{ feeding, "", "", sizes }, &.{bigger}, &.{try attributeString(a, "mode", "nearest")}));
        try g.bytesField(5, try initializerI64(a, edges, &.{8}, &.{ 0, 0, 1, 1, 0, 0, 1, 1 }));
        try g.bytesField(1, try nodeWith(a, "Pad", &.{ bigger, edges }, &.{held}, &.{try attributeString(a, "mode", "edge")}));
        try g.bytesField(1, try nodeWith(a, "Conv", &.{ held, weights, bias }, &.{drawn}, &.{
            try attributeInts(a, "kernel_shape", &.{ 3, 3 }),
            try attributeInts(a, "pads", &.{ 0, 0, 0, 0 }),
            try attributeInt(a, "group", 1),
        }));
        if (step < 2) {
            try g.bytesField(1, try nodeWith(a, "LeakyRelu", &.{drawn}, &.{answered}, &.{try attributeFloat(a, "alpha", 0.1)}));
            feeding = answered;
        } else {
            feeding = drawn;
        }
        try g.bytesField(5, try initializer(a, weights, &.{ writing, reading, 3, 3 }, try convWeights(a, net.net.up_w[step], @intCast(reading))));
        try g.bytesField(5, try initializer(a, bias, &.{writing}, net.net.up_b[step]));
    }
    try g.bytesField(1, try node(a, "Identity", &.{feeding}, &.{"wearing"}));

    try g.bytesField(11, try valueInfo(a, "worn", &.{ 1, widths[0], steps[0], steps[0] }));
    try g.bytesField(12, try valueInfo(a, "wearing", &.{ 1, @as(i64, @intCast(model.out_channels)), steps[0], steps[0] }));
    try g.bytesField(2, "goss.wardrobe.transfer");

    var m: Pb = .{ .a = a };
    try m.varintField(1, 7);
    try m.bytesField(2, "gosslens");
    var opset: Pb = .{ .a = a };
    try opset.bytesField(1, "");
    try opset.varintField(2, 13);
    try m.bytesField(8, opset.buf.items);
    try m.bytesField(7, g.buf.items);
    return gpa.dupe(u8, m.buf.items);
}

fn initializerI64(a: std.mem.Allocator, name: []const u8, dims: []const i64, values: []const i64) ![]u8 {
    var t: Pb = .{ .a = a };
    for (dims) |d| try t.varintField(1, d);
    try t.varintField(2, 7);
    var raw: std.ArrayList(u8) = .empty;
    for (values) |v| {
        var b: [8]u8 = undefined;
        std.mem.writeInt(i64, &b, v, .little);
        try raw.appendSlice(a, &b);
    }
    try t.bytesField(9, raw.items);
    try t.bytesField(8, name);
    return t.buf.items;
}
