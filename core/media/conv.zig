//! The convolution a picture model is made of, in one place: a layer that
//! reads three by three at its own reach, one that halves a picture as it
//! reads, and one that doubles it. The engine runs these; the trainer beside
//! them carries the same shapes back down the gradient.

const std = @import("std");

/// How many weights a three-by-three layer holds between two channel counts.
pub fn weightsFor(cin: usize, cout: usize) usize {
    return 9 * cin * cout + cout;
}

/// Where a tap reads from, held at the picture's edge rather than falling off.
pub fn tapAt(side: usize, row: usize, column: usize, ty: isize, tx: isize, dilation: usize) usize {
    const reach: isize = @intCast(dilation);
    const last: isize = @intCast(side - 1);
    const sy = std.math.clamp(@as(isize, @intCast(row)) + ty * reach, 0, last);
    const sx = std.math.clamp(@as(isize, @intCast(column)) + tx * reach, 0, last);
    return @intCast(sy * @as(isize, @intCast(side)) + sx);
}

pub fn leaky(x: f32) f32 {
    return if (x > 0) x else x * 0.1;
}

/// The slope of that, read back off the answer, which carries its own sign.
pub fn slope(held: f32) f32 {
    return if (held > 0) 1 else 0.1;
}

/// A layer between two channel counts, at one picture size: the shapes are
/// known when it is written, so the loops close over constants.
pub fn Layer(comptime side_in: usize, comptime cin: usize, comptime cout: usize) type {
    return struct {
        pub const taps: usize = 9;
        pub const weight_count: usize = taps * cin * cout + cout;
        pub const cells_in: usize = side_in * side_in;

        /// Reads the picture at its own size, every cell answered from the
        /// three by three around it at the reach it is given.
        pub fn same(w: []const f32, b: []const f32, from: []const f32, to: []f32, dilation: usize, rectify: bool) void {
            for (0..side_in) |row| {
                for (0..side_in) |column| {
                    var held: [cout]f32 = b[0..cout].*;
                    var tap: usize = 0;
                    for ([_]isize{ -1, 0, 1 }) |ty| {
                        for ([_]isize{ -1, 0, 1 }) |tx| {
                            const at = tapAt(side_in, row, column, ty, tx, dilation) * cin;
                            for (0..cin) |ci| {
                                const x = from[at + ci];
                                if (x == 0) continue;
                                for (0..cout) |co| held[co] += x * w[(tap * cin + ci) * cout + co];
                            }
                            tap += 1;
                        }
                    }
                    for (0..cout) |co| to[(row * side_in + column) * cout + co] = if (rectify) leaky(held[co]) else held[co];
                }
            }
        }

        /// The same layer on the way back: what it moves its own weights by,
        /// and what it hands the layer before it.
        pub fn sameBack(w: []const f32, d_w: []f32, d_b: []f32, from: []const f32, drawn: []const f32, d_to: []const f32, d_from: []f32, dilation: usize, rectified: bool, wanted: bool) void {
            if (wanted) @memset(d_from, 0);
            for (0..side_in) |row| {
                for (0..side_in) |column| {
                    const cell = (row * side_in + column) * cout;
                    var d: [cout]f32 = undefined;
                    for (0..cout) |co| {
                        d[co] = d_to[cell + co] * (if (rectified) slope(drawn[cell + co]) else 1);
                        d_b[co] += d[co];
                    }
                    var tap: usize = 0;
                    for ([_]isize{ -1, 0, 1 }) |ty| {
                        for ([_]isize{ -1, 0, 1 }) |tx| {
                            const at = tapAt(side_in, row, column, ty, tx, dilation) * cin;
                            for (0..cin) |ci| {
                                const x = from[at + ci];
                                var carried: f32 = 0;
                                for (0..cout) |co| {
                                    const where = (tap * cin + ci) * cout + co;
                                    carried += w[where] * d[co];
                                    d_w[where] += x * d[co];
                                }
                                if (wanted) d_from[at + ci] += carried;
                            }
                            tap += 1;
                        }
                    }
                }
            }
        }

        /// Reads the picture and halves it on the way through, which is how a
        /// model sees more of a face in fewer cells.
        pub fn half(w: []const f32, b: []const f32, from: []const f32, to: []f32) void {
            const side_out = side_in / 2;
            for (0..side_out) |row| {
                for (0..side_out) |column| {
                    var held: [cout]f32 = b[0..cout].*;
                    var tap: usize = 0;
                    for ([_]isize{ 0, 1, 2 }) |ty| {
                        for ([_]isize{ 0, 1, 2 }) |tx| {
                            const at = tapAt(side_in, row * 2, column * 2, ty - 1, tx - 1, 1) * cin;
                            for (0..cin) |ci| {
                                const x = from[at + ci];
                                if (x == 0) continue;
                                for (0..cout) |co| held[co] += x * w[(tap * cin + ci) * cout + co];
                            }
                            tap += 1;
                        }
                    }
                    for (0..cout) |co| to[(row * side_out + column) * cout + co] = leaky(held[co]);
                }
            }
        }

        /// The halving layer on the way back.
        pub fn halfBack(w: []const f32, d_w: []f32, d_b: []f32, from: []const f32, drawn: []const f32, d_to: []const f32, d_from: []f32, wanted: bool) void {
            if (wanted) @memset(d_from, 0);
            const side_out = side_in / 2;
            for (0..side_out) |row| {
                for (0..side_out) |column| {
                    const cell = (row * side_out + column) * cout;
                    var d: [cout]f32 = undefined;
                    for (0..cout) |co| {
                        d[co] = d_to[cell + co] * slope(drawn[cell + co]);
                        d_b[co] += d[co];
                    }
                    var tap: usize = 0;
                    for ([_]isize{ 0, 1, 2 }) |ty| {
                        for ([_]isize{ 0, 1, 2 }) |tx| {
                            const at = tapAt(side_in, row * 2, column * 2, ty - 1, tx - 1, 1) * cin;
                            for (0..cin) |ci| {
                                const x = from[at + ci];
                                var carried: f32 = 0;
                                for (0..cout) |co| {
                                    const where = (tap * cin + ci) * cout + co;
                                    carried += w[where] * d[co];
                                    d_w[where] += x * d[co];
                                }
                                if (wanted) d_from[at + ci] += carried;
                            }
                            tap += 1;
                        }
                    }
                }
            }
        }

        /// Doubles the picture and reads it, which is how a code becomes a
        /// face rather than a blur.
        pub fn double(w: []const f32, b: []const f32, from: []const f32, to: []f32, rectify: bool) void {
            const side_out = side_in * 2;
            for (0..side_out) |row| {
                for (0..side_out) |column| {
                    var held: [cout]f32 = b[0..cout].*;
                    var tap: usize = 0;
                    for ([_]isize{ -1, 0, 1 }) |ty| {
                        for ([_]isize{ -1, 0, 1 }) |tx| {
                            const at = tapAt(side_in, row / 2, column / 2, ty, tx, 1) * cin;
                            for (0..cin) |ci| {
                                const x = from[at + ci];
                                if (x == 0) continue;
                                for (0..cout) |co| held[co] += x * w[(tap * cin + ci) * cout + co];
                            }
                            tap += 1;
                        }
                    }
                    for (0..cout) |co| to[(row * side_out + column) * cout + co] = if (rectify) leaky(held[co]) else held[co];
                }
            }
        }

        /// The doubling layer on the way back.
        pub fn doubleBack(w: []const f32, d_w: []f32, d_b: []f32, from: []const f32, drawn: []const f32, d_to: []const f32, d_from: []f32, rectified: bool, wanted: bool) void {
            if (wanted) @memset(d_from, 0);
            const side_out = side_in * 2;
            for (0..side_out) |row| {
                for (0..side_out) |column| {
                    const cell = (row * side_out + column) * cout;
                    var d: [cout]f32 = undefined;
                    for (0..cout) |co| {
                        d[co] = d_to[cell + co] * (if (rectified) slope(drawn[cell + co]) else 1);
                        d_b[co] += d[co];
                    }
                    var tap: usize = 0;
                    for ([_]isize{ -1, 0, 1 }) |ty| {
                        for ([_]isize{ -1, 0, 1 }) |tx| {
                            const at = tapAt(side_in, row / 2, column / 2, ty, tx, 1) * cin;
                            for (0..cin) |ci| {
                                const x = from[at + ci];
                                var carried: f32 = 0;
                                for (0..cout) |co| {
                                    const where = (tap * cin + ci) * cout + co;
                                    carried += w[where] * d[co];
                                    d_w[where] += x * d[co];
                                }
                                if (wanted) d_from[at + ci] += carried;
                            }
                            tap += 1;
                        }
                    }
                }
            }
        }
    };
}
