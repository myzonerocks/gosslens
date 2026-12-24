//! Writes the environment catalogue: backdrops a subject is composited onto,
//! each drawn from its own seed rather than photographed, because a photograph
//! of a real place needs rights this catalogue does not carry.

const std = @import("std");
const png = @import("png");

const width: u32 = 1280;
const height: u32 = 720;

/// What a scene is: a kind of place, drawn by the routine that knows how that
/// place is put together, in the palette and light this row names. A gradient
/// with a silhouette is not a place; a highway has lanes, a high-rise has
/// windows, a stadium has stands.
const Scene = struct {
    id: []const u8,
    name: []const u8,
    place: Place,
    /// Sky at the top of the frame and at the horizon.
    sky_high: [3]f32,
    sky_low: [3]f32,
    /// The ground's own colour, near the camera and at the horizon.
    ground_near: [3]f32,
    ground_far: [3]f32,
    /// Where the horizon sits, zero at the top of the frame.
    horizon: f32,
    /// What the scene is lit by: how strong the key light is and where it sits
    /// across the frame.
    light: f32 = 0.5,
    light_at: f32 = 0.3,
    /// Whether the light reads as night, which is what turns windows on.
    night: bool = false,
    /// What the weather is doing over the place, drawn after it.
    weather: Weather = .clear,
};

/// What the air is doing in a scene. Each one is drawn, not labelled: fog
/// swallows distance, rain streaks and darkens, snow flecks and lifts, a storm
/// bruises the sky and throws one sheet of light across it.
const Weather = enum { clear, overcast, rain, downpour, fog, snow, storm };

/// How a place is lit and weathered in one of the conditions the catalogue
/// carries it in. The base scene is the place at its own best hour; each of
/// these is that place under different air.
const Condition = struct {
    suffix: []const u8,
    name: []const u8,
    weather: Weather = .clear,
    night: ?bool = null,
    /// What the condition does to the key light and the palette: the light
    /// scales, the sky and ground move toward a tint by this much.
    light: f32 = 1,
    toward: [3]f32 = .{ 0.5, 0.5, 0.5 },
    by: f32 = 0,
};

const conditions = [_]Condition{
    .{ .suffix = "overcast", .name = "Overcast", .weather = .overcast, .light = 0.45, .toward = .{ 0.62, 0.64, 0.68 }, .by = 0.42 },
    .{ .suffix = "rain", .name = "Rain", .weather = .rain, .light = 0.4, .toward = .{ 0.42, 0.46, 0.52 }, .by = 0.45 },
    .{ .suffix = "downpour", .name = "Downpour", .weather = .downpour, .light = 0.3, .toward = .{ 0.3, 0.34, 0.4 }, .by = 0.55 },
    .{ .suffix = "fog", .name = "Fog", .weather = .fog, .light = 0.5, .toward = .{ 0.74, 0.76, 0.78 }, .by = 0.5 },
    .{ .suffix = "snow", .name = "Snowfall", .weather = .snow, .light = 0.6, .toward = .{ 0.82, 0.85, 0.9 }, .by = 0.42 },
    .{ .suffix = "storm", .name = "Storm", .weather = .storm, .light = 0.35, .toward = .{ 0.24, 0.24, 0.3 }, .by = 0.5 },
    .{ .suffix = "golden", .name = "Golden Hour", .light = 1.1, .toward = .{ 0.95, 0.66, 0.34 }, .by = 0.38 },
    .{ .suffix = "blue", .name = "Blue Hour", .light = 0.5, .toward = .{ 0.26, 0.34, 0.56 }, .by = 0.5 },
    .{ .suffix = "night", .name = "Night", .night = true, .light = 0.3, .toward = .{ 0.06, 0.07, 0.14 }, .by = 0.62 },
};

const Place = enum {
    city_street,
    rooftop,
    highway,
    stadium,
    theatre,
    studio,
    beach,
    lake,
    harbour,
    forest,
    savanna,
    desert,
    mountains,
    snowfield,
    polar,
    orbit,
};

const places = [_]Scene{
    .{ .id = "scene-city-day", .name = "City, Day", .place = .city_street, .sky_high = .{ 0.33, 0.52, 0.8 }, .sky_low = .{ 0.76, 0.84, 0.9 }, .ground_near = .{ 0.33, 0.33, 0.35 }, .ground_far = .{ 0.46, 0.46, 0.48 }, .horizon = 0.62, .light = 0.7, .light_at = 0.3 },
    .{ .id = "scene-city-dusk", .name = "City, Dusk", .place = .city_street, .sky_high = .{ 0.16, 0.17, 0.33 }, .sky_low = .{ 0.86, 0.47, 0.28 }, .ground_near = .{ 0.19, 0.18, 0.21 }, .ground_far = .{ 0.3, 0.26, 0.28 }, .horizon = 0.62, .light = 0.45, .light_at = 0.72 },
    .{ .id = "scene-city-night", .name = "City, Night", .place = .city_street, .sky_high = .{ 0.03, 0.04, 0.1 }, .sky_low = .{ 0.12, 0.13, 0.22 }, .ground_near = .{ 0.09, 0.09, 0.12 }, .ground_far = .{ 0.16, 0.16, 0.2 }, .horizon = 0.6, .light = 0.25, .light_at = 0.5, .night = true },
    .{ .id = "scene-rooftop", .name = "Rooftop", .place = .rooftop, .sky_high = .{ 0.28, 0.45, 0.76 }, .sky_low = .{ 0.82, 0.8, 0.76 }, .ground_near = .{ 0.44, 0.43, 0.42 }, .ground_far = .{ 0.34, 0.34, 0.36 }, .horizon = 0.68, .light = 0.6, .light_at = 0.25 },
    .{ .id = "scene-highway", .name = "Highway", .place = .highway, .sky_high = .{ 0.36, 0.52, 0.76 }, .sky_low = .{ 0.8, 0.82, 0.82 }, .ground_near = .{ 0.24, 0.24, 0.26 }, .ground_far = .{ 0.4, 0.4, 0.42 }, .horizon = 0.52, .light = 0.6, .light_at = 0.6 },
    .{ .id = "scene-stadium", .name = "Stadium", .place = .stadium, .sky_high = .{ 0.16, 0.2, 0.32 }, .sky_low = .{ 0.4, 0.44, 0.52 }, .ground_near = .{ 0.22, 0.46, 0.24 }, .ground_far = .{ 0.26, 0.52, 0.28 }, .horizon = 0.42, .light = 0.8, .light_at = 0.5, .night = true },
    .{ .id = "scene-theatre", .name = "Theatre", .place = .theatre, .sky_high = .{ 0.08, 0.05, 0.08 }, .sky_low = .{ 0.22, 0.1, 0.13 }, .ground_near = .{ 0.2, 0.09, 0.1 }, .ground_far = .{ 0.3, 0.14, 0.16 }, .horizon = 0.56, .light = 0.5, .light_at = 0.5, .night = true },
    .{ .id = "scene-studio", .name = "Studio", .place = .studio, .sky_high = .{ 0.86, 0.86, 0.88 }, .sky_low = .{ 0.7, 0.7, 0.73 }, .ground_near = .{ 0.5, 0.5, 0.53 }, .ground_far = .{ 0.62, 0.62, 0.65 }, .horizon = 0.7, .light = 0.9, .light_at = 0.42 },
    .{ .id = "scene-beach-day", .name = "Beach, Day", .place = .beach, .sky_high = .{ 0.3, 0.58, 0.88 }, .sky_low = .{ 0.8, 0.89, 0.93 }, .ground_near = .{ 0.88, 0.82, 0.66 }, .ground_far = .{ 0.26, 0.56, 0.68 }, .horizon = 0.46, .light = 0.85, .light_at = 0.7 },
    .{ .id = "scene-beach-sunset", .name = "Beach, Sunset", .place = .beach, .sky_high = .{ 0.3, 0.24, 0.42 }, .sky_low = .{ 0.95, 0.56, 0.28 }, .ground_near = .{ 0.6, 0.47, 0.38 }, .ground_far = .{ 0.44, 0.34, 0.42 }, .horizon = 0.48, .light = 0.6, .light_at = 0.52 },
    .{ .id = "scene-lake", .name = "Lake", .place = .lake, .sky_high = .{ 0.38, 0.57, 0.8 }, .sky_low = .{ 0.76, 0.85, 0.88 }, .ground_near = .{ 0.22, 0.38, 0.44 }, .ground_far = .{ 0.3, 0.5, 0.56 }, .horizon = 0.44, .light = 0.55, .light_at = 0.35 },
    .{ .id = "scene-river", .name = "River", .place = .lake, .sky_high = .{ 0.42, 0.6, 0.78 }, .sky_low = .{ 0.8, 0.85, 0.82 }, .ground_near = .{ 0.26, 0.42, 0.42 }, .ground_far = .{ 0.34, 0.52, 0.48 }, .horizon = 0.4, .light = 0.5, .light_at = 0.62 },
    .{ .id = "scene-harbour", .name = "Harbour", .place = .harbour, .sky_high = .{ 0.34, 0.5, 0.74 }, .sky_low = .{ 0.78, 0.82, 0.86 }, .ground_near = .{ 0.2, 0.33, 0.42 }, .ground_far = .{ 0.28, 0.44, 0.52 }, .horizon = 0.46, .light = 0.55, .light_at = 0.4 },
    .{ .id = "scene-forest", .name = "Forest", .place = .forest, .sky_high = .{ 0.44, 0.62, 0.72 }, .sky_low = .{ 0.78, 0.84, 0.74 }, .ground_near = .{ 0.24, 0.3, 0.18 }, .ground_far = .{ 0.18, 0.26, 0.16 }, .horizon = 0.38, .light = 0.45, .light_at = 0.6 },
    .{ .id = "scene-savanna", .name = "Savanna", .place = .savanna, .sky_high = .{ 0.42, 0.6, 0.82 }, .sky_low = .{ 0.9, 0.86, 0.7 }, .ground_near = .{ 0.76, 0.68, 0.4 }, .ground_far = .{ 0.6, 0.54, 0.32 }, .horizon = 0.44, .light = 0.8, .light_at = 0.55 },
    .{ .id = "scene-desert", .name = "Desert", .place = .desert, .sky_high = .{ 0.48, 0.66, 0.86 }, .sky_low = .{ 0.93, 0.86, 0.7 }, .ground_near = .{ 0.86, 0.73, 0.5 }, .ground_far = .{ 0.72, 0.6, 0.4 }, .horizon = 0.48, .light = 0.9, .light_at = 0.45 },
    .{ .id = "scene-mountains", .name = "Mountains", .place = .mountains, .sky_high = .{ 0.32, 0.5, 0.78 }, .sky_low = .{ 0.8, 0.86, 0.92 }, .ground_near = .{ 0.36, 0.4, 0.38 }, .ground_far = .{ 0.54, 0.6, 0.66 }, .horizon = 0.56, .light = 0.6, .light_at = 0.28 },
    .{ .id = "scene-snowfield", .name = "Snowfield", .place = .snowfield, .sky_high = .{ 0.54, 0.68, 0.86 }, .sky_low = .{ 0.88, 0.92, 0.95 }, .ground_near = .{ 0.92, 0.94, 0.96 }, .ground_far = .{ 0.8, 0.86, 0.92 }, .horizon = 0.5, .light = 0.7, .light_at = 0.66 },
    .{ .id = "scene-polar", .name = "Polar Ice", .place = .polar, .sky_high = .{ 0.26, 0.4, 0.6 }, .sky_low = .{ 0.68, 0.8, 0.9 }, .ground_near = .{ 0.84, 0.9, 0.95 }, .ground_far = .{ 0.62, 0.76, 0.88 }, .horizon = 0.46, .light = 0.5, .light_at = 0.3 },
    .{ .id = "scene-space", .name = "Orbit", .place = .orbit, .sky_high = .{ 0.01, 0.01, 0.04 }, .sky_low = .{ 0.03, 0.03, 0.08 }, .ground_near = .{ 0.1, 0.22, 0.42 }, .ground_far = .{ 0.04, 0.1, 0.24 }, .horizon = 0.74, .light = 0.4, .light_at = 0.7, .night = true },
};

/// Every place at its own hour, then every place under each condition: the
/// catalogue is the cross of the two, and a scene's id says which it is.
const scenes = blk: {
    @setEvalBranchQuota(200_000);
    var all: [places.len * (1 + conditions.len)]Scene = undefined;
    var at: usize = 0;
    for (places) |place| {
        all[at] = place;
        at += 1;
    }
    for (places) |place| {
        for (conditions) |condition| {
            var held = place;
            held.id = place.id ++ "-" ++ condition.suffix;
            held.name = place.name ++ ", " ++ condition.name;
            held.weather = condition.weather;
            if (condition.night) |held_night| held.night = held_night;
            held.light = @min(1, place.light * condition.light);
            held.sky_high = mix3(place.sky_high, condition.toward, condition.by);
            held.sky_low = mix3(place.sky_low, condition.toward, condition.by);
            held.ground_near = mix3(place.ground_near, condition.toward, condition.by * 0.7);
            held.ground_far = mix3(place.ground_far, condition.toward, condition.by * 0.8);
            all[at] = held;
            at += 1;
        }
    }
    break :blk all;
};

/// A value hashed from a lattice point, which is where every grain, speckle and
/// jitter in these drawings comes from: the same point gives the same value, so
/// a scene is the same drawing every time it is generated.
fn lattice(seed: u32, x: i32, y: i32) f32 {
    var held: u32 = @bitCast(x *% 374_761_393 +% y *% 668_265_263 +% @as(i32, @bitCast(seed)) *% 362_437);
    held = (held ^ (held >> 13)) *% 1_274_126_177;
    held ^= held >> 16;
    return @as(f32, @floatFromInt(held % 4096)) / 4095.0;
}

fn noise(seed: u32, x: f32, y: f32) f32 {
    const x0: i32 = @intFromFloat(@floor(x));
    const y0: i32 = @intFromFloat(@floor(y));
    const fx = (x - @floor(x)) * (x - @floor(x)) * (3.0 - 2.0 * (x - @floor(x)));
    const fy = (y - @floor(y)) * (y - @floor(y)) * (3.0 - 2.0 * (y - @floor(y)));
    const top = std.math.lerp(lattice(seed, x0, y0), lattice(seed, x0 + 1, y0), fx);
    const bottom = std.math.lerp(lattice(seed, x0, y0 + 1), lattice(seed, x0 + 1, y0 + 1), fx);
    return std.math.lerp(top, bottom, fy);
}

fn octaves(seed: u32, x: f32, y: f32, count: u32) f32 {
    var total: f32 = 0;
    var weight: f32 = 0;
    var scale: f32 = 1;
    var amplitude: f32 = 1;
    for (0..count) |_| {
        total += noise(seed, x * scale, y * scale) * amplitude;
        weight += amplitude;
        scale *= 2;
        amplitude *= 0.5;
    }
    return total / weight;
}

fn mix3(a: [3]f32, b: [3]f32, t: f32) [3]f32 {
    return .{ std.math.lerp(a[0], b[0], t), std.math.lerp(a[1], b[1], t), std.math.lerp(a[2], b[2], t) };
}

fn scale3(a: [3]f32, by: f32) [3]f32 {
    return .{ a[0] * by, a[1] * by, a[2] * by };
}

/// The frame a scene is drawn into, in the drawing's own terms: a point, a
/// colour, and the depth that decides what covers what.
const Canvas = struct {
    pixels: []u8,
    depth: []f32,

    fn clear(canvas: Canvas) void {
        @memset(canvas.pixels, 0);
        @memset(canvas.depth, std.math.floatMax(f32));
    }

    /// Writes one pixel when nothing nearer has already claimed it.
    fn plot(canvas: Canvas, x: usize, y: usize, colour: [3]f32, at_depth: f32) void {
        if (x >= width or y >= height) return;
        const index = y * width + x;
        if (at_depth > canvas.depth[index]) return;
        canvas.depth[index] = at_depth;
        canvas.pixels[index * 4 + 0] = byteOf(colour[0]);
        canvas.pixels[index * 4 + 1] = byteOf(colour[1]);
        canvas.pixels[index * 4 + 2] = byteOf(colour[2]);
        canvas.pixels[index * 4 + 3] = 255;
    }

    /// A filled disc, which is what every leaf clump, lamp and sun is made of.
    fn disc(canvas: Canvas, cx: f32, cy: f32, radius: f32, colour: [3]f32, at_depth: f32) void {
        const left: usize = @intFromFloat(@max(0, @floor(cx - radius)));
        const right: usize = @intFromFloat(@max(0, @ceil(cx + radius)));
        const top: usize = @intFromFloat(@max(0, @floor(cy - radius)));
        const bottom: usize = @intFromFloat(@max(0, @ceil(cy + radius)));
        var y = top;
        while (y < @min(bottom, height)) : (y += 1) {
            var x = left;
            while (x < @min(right, width)) : (x += 1) {
                const dx = @as(f32, @floatFromInt(x)) + 0.5 - cx;
                const dy = @as(f32, @floatFromInt(y)) + 0.5 - cy;
                if (dx * dx + dy * dy > radius * radius) continue;
                canvas.plot(x, y, colour, at_depth);
            }
        }
    }

    /// A filled upright box, which is what every building, stand, seat and
    /// guardrail in these drawings is made of.
    fn box(canvas: Canvas, x0: f32, y0: f32, x1: f32, y1: f32, colour: [3]f32, at_depth: f32) void {
        const left: usize = @intFromFloat(@max(0, @floor(@min(x0, x1))));
        const right: usize = @intFromFloat(@max(0, @ceil(@max(x0, x1))));
        const top: usize = @intFromFloat(@max(0, @floor(@min(y0, y1))));
        const bottom: usize = @intFromFloat(@max(0, @ceil(@max(y0, y1))));
        var y = top;
        while (y < @min(bottom, height)) : (y += 1) {
            var x = left;
            while (x < @min(right, width)) : (x += 1) canvas.plot(x, y, colour, at_depth);
        }
    }
};

fn byteOf(value: f32) u8 {
    return @intFromFloat(std.math.clamp(value, 0, 1) * 255.0 + 0.5);
}

/// The sky, and the haze that gathers at the horizon, under everything else.
fn paintSky(canvas: Canvas, scene: Scene, seed: u32) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    for (0..height) |row| {
        const v = @as(f32, @floatFromInt(row)) / @as(f32, @floatFromInt(height));
        const t = std.math.clamp(v / @max(scene.horizon, 0.001), 0, 1);
        var colour = mix3(scene.sky_high, scene.sky_low, t * t);
        // The key light, as a glow the sky carries around it.
        const away_x = @abs(0.5 - scene.light_at);
        _ = away_x;
        for (0..width) |column| {
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            const to_light = @sqrt((u - scene.light_at) * (u - scene.light_at) * 1.4 +
                (v - scene.horizon * 0.86) * (v - scene.horizon * 0.86));
            const glow = @max(0, 1 - to_light * 2.6) * scene.light;
            var lit = colour;
            for (0..3) |channel| lit[channel] = @min(1, lit[channel] + glow * glow * 0.8);
            // A little cloud, only where the sky is open.
            if (!scene.night and v < scene.horizon) {
                const cloud = octaves(seed, u * 5, v * 9, 3);
                const band = @max(0, 1 - @abs(v - scene.horizon * 0.45) * 6);
                if (cloud > 0.58) {
                    const soft = (cloud - 0.58) * 2.0 * band;
                    lit = mix3(lit, .{ 0.95, 0.95, 0.96 }, @min(0.75, soft));
                }
            }
            canvas.plot(column, row, lit, 1000);
        }
        if (@as(f32, @floatFromInt(row)) > horizon_row) colour = scene.ground_far;
    }
}

/// The ground plane, in perspective: a row's distance grows away from the
/// camera, so a texture on it compresses toward the horizon the way a real
/// surface does.
fn paintGround(canvas: Canvas, scene: Scene, seed: u32, grain: f32) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        // How far this row is: one at the horizon, falling to zero underfoot.
        const span = @as(f32, @floatFromInt(height)) - horizon_row;
        const toward = (y - horizon_row) / @max(span, 1);
        const distance = 1.0 / @max(toward, 0.02);
        var base = mix3(scene.ground_far, scene.ground_near, toward);
        for (0..width) |column| {
            const u = (@as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width)) - 0.5) * distance;
            const texture = (octaves(seed, u * 6, distance * 2.4, 3) - 0.5) * grain * toward;
            var colour = base;
            for (0..3) |channel| colour[channel] = std.math.clamp(colour[channel] + texture, 0, 1);
            canvas.plot(column, row, colour, distance);
        }
        base = base;
    }
}

/// A street with buildings down both sides, the road running away between them
/// and its kerbs and markings: the shape a city reads as from the pavement.
fn paintCityStreet(canvas: Canvas, scene: Scene, seed: u32) void {
    const frame_w = @as(f32, @floatFromInt(width));
    const frame_h = @as(f32, @floatFromInt(height));
    const horizon_row = scene.horizon * frame_h;
    const span = frame_h - horizon_row;
    const vanish = frame_w * 0.5;

    // The road first, so the buildings stand on it.
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        const toward = (y - horizon_row) / @max(span, 1);
        const depth = 1.0 / @max(toward, 0.02);
        const half = frame_w * (0.015 + toward * 0.22);
        const asphalt = mix3(scene.ground_far, scene.ground_near, toward);
        canvas.box(vanish - half, y, vanish + half, y + 1, asphalt, depth);
        // The centre dashes, and a kerb either side with the pavement beyond.
        if (@mod(depth * 2.0, 2.0) < 1.0) {
            const thick = @max(1.0, half * 0.02);
            canvas.box(vanish - thick, y, vanish + thick, y + 1, .{ 0.9, 0.88, 0.76 }, depth - 0.01);
        }
        for ([_]f32{ -1, 1 }) |side| {
            const kerb = vanish + side * half;
            const lip = @max(1.0, half * 0.04);
            canvas.box(kerb - lip, y - lip * 0.5, kerb + lip, y + 1, .{ 0.62, 0.62, 0.64 }, depth - 0.02);
            // Paving: slabs that compress toward the horizon, so the pavement
            // reads as a surface going away rather than as a flat grey field.
            const slab = if (@mod(depth * 1.6, 1.0) < 0.06) @as(f32, 0.88) else 1.0;
            const pavement = scale3(mix3(scene.ground_far, .{ 0.52, 0.52, 0.54 }, toward), slab);
            if (side < 0) {
                canvas.box(0, y, kerb - lip, y + 1, pavement, depth + 0.05);
            } else {
                canvas.box(kerb + lip, y, frame_w, y + 1, pavement, depth + 0.05);
            }
        }
    }

    // Buildings down both sides, far blocks first so near ones cover them.
    const facade = scale3(scene.ground_far, if (scene.night) 0.45 else 0.95);
    var block: i32 = 11;
    while (block >= 0) : (block -= 1) {
        const away = @as(f32, @floatFromInt(block));
        const depth = 1.0 + away * 1.5;
        const shrink = 1.0 / depth;
        for ([_]f32{ -1, 1 }) |side| {
            const lot = lattice(seed, block, if (side < 0) 3 else 11);
            // A block stands back from the kerb, further the deeper it is.
            const kerb_at = frame_w * (0.5 + side * (0.02 + 0.34 * shrink));
            const breadth = frame_w * (0.1 + lot * 0.1) * shrink * 1.4;
            const centre = kerb_at + side * breadth * (0.5 + lot * 0.5);
            // Height is capped so a tower keeps its roof inside the frame.
            // A block stands on the pavement, so its base drops below the
            // horizon as it comes forward, and its roof stays in frame.
            const base = horizon_row + span * shrink * shrink * 1.1;
            const tall = @min(frame_h * 0.78, (0.5 + lattice(seed, block, 7) * 1.4) * frame_h * shrink);
            const top = base - tall;
            const wall = mix3(scene.sky_low, facade, std.math.lerp(0.5, 1.0, shrink));
            canvas.box(centre - breadth * 0.5, top, centre + breadth * 0.5, base, wall, depth);
            // The side face a block turns toward the street, darker than the
            // front, which is what makes it read as a solid rather than a flat.
            const side_face = breadth * 0.22 * shrink * 2.0;
            const inner = centre - side * breadth * 0.5;
            canvas.box(inner, top + tall * 0.03, inner + side * side_face, base, scale3(wall, 0.72), depth - 0.002);
            // A parapet, then the window grid.
            canvas.box(centre - breadth * 0.54, top, centre + breadth * 0.54, top + @max(2.0, tall * 0.02), scale3(wall, 1.1), depth - 0.005);
            const across: usize = @intFromFloat(@max(2, @min(14, breadth / 16)));
            const down: usize = @intFromFloat(@max(3, @min(26, tall / 24)));
            for (0..down) |win_row| {
                for (0..across) |win_col| {
                    const cell_w = breadth / @as(f32, @floatFromInt(across));
                    const cell_h = tall / @as(f32, @floatFromInt(down));
                    const wx = centre - breadth * 0.5 + (@as(f32, @floatFromInt(win_col)) + 0.25) * cell_w;
                    const wy = top + tall * 0.05 + (@as(f32, @floatFromInt(win_row)) + 0.25) * cell_h;
                    const lit = lattice(seed, block * 97 + @as(i32, @intCast(win_col)), @as(i32, @intCast(win_row)) + @as(i32, @intFromFloat(side)) * 31);
                    const glass: [3]f32 = if (scene.night)
                        (if (lit > 0.5) mix3(.{ 0.99, 0.9, 0.62 }, .{ 0.8, 0.86, 1.0 }, lattice(seed, block, @intCast(win_row)) * 0.4) else scale3(wall, 0.5))
                    else
                        mix3(scene.sky_low, .{ 0.18, 0.24, 0.32 }, 0.55 + lit * 0.35);
                    canvas.box(wx, wy, wx + cell_w * 0.5, wy + cell_h * 0.55, glass, depth - 0.01);
                }
            }
        }
    }

    // Street lights along the kerbs, which at night put a pool on the road.
    var lamp: usize = 0;
    while (lamp < 6) : (lamp += 1) {
        const l = @as(f32, @floatFromInt(lamp));
        const depth = 1.4 + l * 1.5;
        const toward = 1.0 / depth;
        const y = horizon_row + span * toward;
        const half = frame_w * (0.015 + toward * 0.22);
        for ([_]f32{ -1, 1 }) |side| {
            const x = vanish + side * half * 1.08;
            const post = span * toward * 0.9;
            canvas.box(x - 1.5 * toward * 4, y - post, x + 1.5 * toward * 4, y, .{ 0.3, 0.3, 0.32 }, depth - 0.1);
            const head = @max(2.0, 10 * toward);
            canvas.box(x - head, y - post - head, x + head, y - post, if (scene.night) .{ 1.0, 0.92, 0.7 } else .{ 0.6, 0.62, 0.64 }, depth - 0.2);
        }
    }
}

/// A road running to a vanishing point, with lane dashes, edge lines, a
/// shoulder and a guardrail: the shape a highway reads as from the hard
/// shoulder.
fn paintHighway(canvas: Canvas, scene: Scene, seed: u32) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const span = @as(f32, @floatFromInt(height)) - horizon_row;
    const vanish = @as(f32, @floatFromInt(width)) * 0.5;
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        const toward = (y - horizon_row) / @max(span, 1);
        const depth = 1.0 / @max(toward, 0.02);
        // The carriageway widens toward the camera.
        const half = @as(f32, @floatFromInt(width)) * (0.02 + toward * 0.46);
        const asphalt = mix3(scene.ground_far, scene.ground_near, toward);
        canvas.box(vanish - half, y, vanish + half, y + 1, asphalt, depth);
        // Four lanes: the dashes between them, and the solid edges.
        for ([_]f32{ -0.5, 0, 0.5 }) |lane| {
            const x = vanish + lane * half;
            const dash = @mod(depth * 2.2, 2.0) < 1.1 or lane == 0;
            if (!dash) continue;
            const thick = @max(1.0, half * 0.012);
            canvas.box(x - thick, y, x + thick, y + 1, .{ 0.92, 0.9, 0.8 }, depth - 0.01);
        }
        for ([_]f32{ -1, 1 }) |edge| {
            const x = vanish + edge * half * 0.97;
            const thick = @max(1.0, half * 0.016);
            canvas.box(x - thick, y, x + thick, y + 1, .{ 0.95, 0.95, 0.92 }, depth - 0.01);
            // The shoulder and the rail beyond it.
            const rail_x = vanish + edge * half * 1.12;
            const rail_y = y - half * 0.06;
            canvas.box(rail_x - thick * 2, rail_y, rail_x + thick * 2, rail_y + @max(1.0, half * 0.02), .{ 0.72, 0.73, 0.75 }, depth - 0.02);
        }
        // Verge grass either side of the rail.
        const verge = mix3(.{ 0.3, 0.38, 0.22 }, .{ 0.42, 0.5, 0.3 }, octaves(seed, toward * 8, 1.0, 2));
        canvas.box(0, y, vanish - half * 1.16, y + 1, verge, depth + 0.1);
        canvas.box(vanish + half * 1.16, y, @floatFromInt(width), y + 1, verge, depth + 0.1);
    }
}

/// A pitch with its markings, the stands rising around it, and the floodlights
/// over them.
fn paintStadium(canvas: Canvas, scene: Scene, seed: u32) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const span = @as(f32, @floatFromInt(height)) - horizon_row;
    // The stands: tiers of crowd behind the pitch.
    const tiers: usize = 6;
    for (0..tiers) |tier| {
        const t = @as(f32, @floatFromInt(tier));
        const top = horizon_row - span * 0.42 + t * span * 0.065;
        const tone = 0.3 + t * 0.06;
        canvas.box(0, top, @floatFromInt(width), top + span * 0.065, scale3(.{ 0.3, 0.32, 0.4 }, tone + 0.4), 40 - t);
        // Crowd speckle, denser toward the middle of the stand.
        // The crowd: heads and shoulders packed along the tier, not a comb.
        var column: usize = 0;
        while (column < width) : (column += 5) {
            const grain = lattice(seed, @intCast(column), @intCast(tier));
            if (grain < 0.25) continue;
            const row = top + span * 0.012 + grain * span * 0.03;
            const shirt: [3]f32 = .{ 0.35 + grain * 0.5, 0.3 + lattice(seed, @intCast(column), 99) * 0.45, 0.38 + lattice(seed, 7, @intCast(column)) * 0.45 };
            canvas.disc(@as(f32, @floatFromInt(column)) + 2, row, @max(1.6, span * 0.011), shirt, 39 - t);
            canvas.box(@as(f32, @floatFromInt(column)), row + span * 0.008, @as(f32, @floatFromInt(column)) + 4, row + span * 0.026, scale3(shirt, 0.8), 39 - t);
        }
    }
    // Floodlights above the stands.
    for ([_]f32{ 0.18, 0.5, 0.82 }) |at| {
        const x = @as(f32, @floatFromInt(width)) * at;
        const head_top = @max(span * 0.04, horizon_row - span * 0.62);
        canvas.box(x - 4, head_top, x + 4, horizon_row - span * 0.42, .{ 0.3, 0.32, 0.36 }, 45);
        // The head: a dark rack carrying a grid of lamps.
        canvas.box(x - 40, head_top - span * 0.06, x + 40, head_top, .{ 0.22, 0.23, 0.26 }, 44);
        for (0..4) |lamp_row| {
            for (0..8) |lamp_col| {
                const lx = x - 36 + @as(f32, @floatFromInt(lamp_col)) * 9;
                const ly = head_top - span * 0.055 + @as(f32, @floatFromInt(lamp_row)) * span * 0.013;
                canvas.box(lx, ly, lx + 7, ly + span * 0.01, .{ 1.0, 0.98, 0.86 }, 43);
            }
        }
    }
    // The pitch and its lines, in perspective.
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        const toward = (y - horizon_row) / @max(span, 1);
        const depth = 1.0 / @max(toward, 0.02);
        const stripe = if (@mod(@floor(depth * 1.6), 2.0) < 1.0) @as(f32, 1.04) else 0.96;
        const grass = scale3(mix3(scene.ground_far, scene.ground_near, toward), stripe);
        canvas.box(0, y, @floatFromInt(width), y + 1, grass, depth);
        const half = @as(f32, @floatFromInt(width)) * (0.06 + toward * 0.5);
        const centre = @as(f32, @floatFromInt(width)) * 0.5;
        const thick = @max(1.0, half * 0.01);
        // Touchlines and the halfway line.
        for ([_]f32{ -1, 1 }) |edge| {
            const x = centre + edge * half;
            canvas.box(x - thick, y, x + thick, y + 1, .{ 0.95, 0.96, 0.95 }, depth - 0.01);
        }
        if (@abs(depth - 3.0) < 0.06) canvas.box(centre - half, y, centre + half, y + 1, .{ 0.95, 0.96, 0.95 }, depth - 0.01);
        // The centre circle: the two points its arc crosses on this row, drawn
        // only where the row really meets the circle.
        const from_centre = (depth - 3.0) / 1.1;
        if (@abs(from_centre) < 1.0) {
            const arc = half * 0.34 * @sqrt(1.0 - from_centre * from_centre);
            canvas.box(centre - arc - thick, y, centre - arc + thick, y + 1, .{ 0.95, 0.96, 0.95 }, depth - 0.01);
            canvas.box(centre + arc - thick, y, centre + arc + thick, y + 1, .{ 0.95, 0.96, 0.95 }, depth - 0.01);
        }
    }
}

/// A stage seen from the seats: the proscenium, the curtains either side, the
/// boards, and the rows of seats falling away in front.
fn paintTheatre(canvas: Canvas, scene: Scene, seed: u32) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const span = @as(f32, @floatFromInt(height)) - horizon_row;
    const stage_top = horizon_row - span * 0.9;
    // The back wall of the stage, lit from the front.
    canvas.box(@as(f32, @floatFromInt(width)) * 0.12, stage_top, @as(f32, @floatFromInt(width)) * 0.88, horizon_row, .{ 0.26, 0.14, 0.14 }, 30);
    // Curtains: vertical folds either side.
    var fold: usize = 0;
    while (fold < 16) : (fold += 1) {
        const f = @as(f32, @floatFromInt(fold));
        const shade = 0.4 + 0.35 * @abs(@sin(f * 1.7));
        const left = @as(f32, @floatFromInt(width)) * (0.02 + f * 0.0065);
        canvas.box(left, stage_top - span * 0.12, left + @as(f32, @floatFromInt(width)) * 0.008, horizon_row + span * 0.1, scale3(.{ 0.55, 0.1, 0.14 }, shade), 20);
        const right = @as(f32, @floatFromInt(width)) * (0.88 + f * 0.0065);
        canvas.box(right, stage_top - span * 0.12, right + @as(f32, @floatFromInt(width)) * 0.008, horizon_row + span * 0.1, scale3(.{ 0.55, 0.1, 0.14 }, shade), 20);
    }
    // The boards, warm under the stage light.
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        const toward = (y - horizon_row) / @max(span, 1);
        const depth = 1.0 / @max(toward, 0.02);
        const plank = if (@mod(@floor(depth * 3.0), 2.0) < 1.0) @as(f32, 1.06) else 0.94;
        canvas.box(0, y, @floatFromInt(width), y + 1, scale3(mix3(scene.ground_far, scene.ground_near, toward), plank), depth);
    }
    // Seat backs in the near rows, as a dark silhouette the subject stands over.
    var seat_row: usize = 0;
    while (seat_row < 3) : (seat_row += 1) {
        const t = @as(f32, @floatFromInt(seat_row));
        const y = @as(f32, @floatFromInt(height)) - span * (0.06 + t * 0.14);
        var column: usize = 0;
        while (column < width) : (column += 46) {
            const jitter = lattice(seed, @intCast(column), @intCast(seat_row)) * 6;
            canvas.box(@as(f32, @floatFromInt(column)) + jitter, y, @as(f32, @floatFromInt(column)) + 38 + jitter, y + span * 0.12, .{ 0.16, 0.07, 0.09 }, 0.5 - t * 0.1);
        }
    }
}

/// A seamless backdrop with a light pool on it and the floor line where it
/// curves away, which is what a studio is.
fn paintStudio(canvas: Canvas, scene: Scene) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        for (0..width) |column| {
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            const v = y / @as(f32, @floatFromInt(height));
            const to_light = @sqrt((u - scene.light_at) * (u - scene.light_at) + (v - 0.42) * (v - 0.42) * 1.6);
            const pool = @max(0, 1 - to_light * 1.5);
            const base = if (y < horizon_row)
                mix3(scene.sky_high, scene.sky_low, v / @max(scene.horizon, 0.001))
            else
                mix3(scene.ground_far, scene.ground_near, (v - scene.horizon) / @max(1 - scene.horizon, 0.001));
            var colour = base;
            for (0..3) |channel| colour[channel] = @min(1, colour[channel] + pool * pool * 0.35 * scene.light);
            canvas.plot(column, row, colour, if (y < horizon_row) 100 else 10);
        }
    }
}

/// Sand with the swash line on it, the surf breaking over the shallows and the
/// sea going out to the horizon.
fn paintBeach(canvas: Canvas, scene: Scene, seed: u32) void {
    const frame_w = @as(f32, @floatFromInt(width));
    const frame_h = @as(f32, @floatFromInt(height));
    const horizon_row = scene.horizon * frame_h;
    const span = frame_h - horizon_row;
    const shore = horizon_row + span * 0.4;
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        const toward = (y - horizon_row) / @max(span, 1);
        const depth = 1.0 / @max(toward, 0.02);
        if (y < shore) {
            // The sea: deep at the horizon, turquoise over the shallows, with
            // swell rolling in and breaking where it shoals.
            const into_shore = (y - horizon_row) / @max(shore - horizon_row, 1);
            const deep: [3]f32 = .{ 0.06, 0.26, 0.42 };
            const shallow: [3]f32 = .{ 0.28, 0.66, 0.68 };
            const water = mix3(deep, shallow, into_shore * into_shore);
            // Swell: a slow rise and fall that compresses toward the horizon.
            const swell = @sin(depth * 2.2) * 0.5 + 0.5;
            const breaking = @max(0.0, (into_shore - 0.55) / 0.45);
            for (0..width) |column| {
                const u = @as(f32, @floatFromInt(column)) / frame_w;
                const ripple = octaves(seed, u * 9, depth * 1.6, 2);
                var colour = water;
                for (0..3) |channel| colour[channel] = std.math.clamp(colour[channel] + (ripple - 0.5) * 0.06 + (swell - 0.5) * 0.04, 0, 1);
                // The light's lane across the water, and the glitter in it.
                // The sun's lane: a narrow band of glitter that fades out
                // rather than a block of speckle with an edge.
                const across = @abs(u - scene.light_at);
                const lane = @max(0, 1 - across * 4.0);
                const strength = lane * lane * lane * scene.light;
                if (strength > 0.01) {
                    const glint = lattice(seed, @intCast(column), @intCast(row));
                    if (glint > 1.0 - strength * 0.1) colour = mix3(colour, .{ 1.0, 0.98, 0.92 }, 0.4 + strength * 0.5);
                    for (0..3) |channel| colour[channel] = @min(1, colour[channel] + strength * 0.1 * ripple);
                }
                // Foam where the swell breaks, soft rather than a drawn line.
                const crest = @max(0.0, 1.0 - @abs(@mod(depth * 2.2 + ripple * 0.5, 2.0) - 1.0) * 6.0);
                if (crest > 0 and breaking > 0) {
                    colour = mix3(colour, .{ 0.95, 0.97, 0.96 }, @min(0.85, crest * breaking));
                }
                canvas.plot(column, row, colour, depth);
            }
        } else {
            // Sand: wet and darker at the swash line, dry and grainy up the
            // beach, with the foam edge where the two meet.
            const wet = @max(0, 1 - (y - shore) / (span * 0.2));
            const dry = mix3(scene.ground_near, .{ 0.78, 0.72, 0.58 }, octaves(seed, toward * 4, 1.0, 2) * 0.4);
            const sand = mix3(dry, .{ 0.56, 0.5, 0.42 }, wet * 0.6);
            for (0..width) |column| {
                const u = (@as(f32, @floatFromInt(column)) / frame_w - 0.5) * depth;
                const grain = (octaves(seed, u * 26, depth * 9, 2) - 0.5) * 0.07;
                var colour = sand;
                for (0..3) |channel| colour[channel] = std.math.clamp(colour[channel] + grain, 0, 1);
                // The swash: a ragged foam line that the sand shows through.
                const edge = @abs((y - shore) / (span * 0.05) - octaves(seed, @as(f32, @floatFromInt(column)) * 0.004, 2.0, 2) * 1.6);
                if (edge < 0.7) colour = mix3(colour, .{ 0.96, 0.97, 0.96 }, (0.7 - edge) * 1.1);
                canvas.plot(column, row, colour, depth);
            }
        }
    }
}

/// Still water with the far shore reflected in it, and the trees or hills that
/// shore carries.
fn paintLake(canvas: Canvas, scene: Scene, seed: u32) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const span = @as(f32, @floatFromInt(height)) - horizon_row;
    // The far bank: a ragged line of trees above the water.
    for (0..width) |column| {
        const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
        const canopy = (0.04 + octaves(seed, u * 14, 2.0, 3) * 0.07) * @as(f32, @floatFromInt(height));
        canvas.box(@floatFromInt(column), horizon_row - canopy, @as(f32, @floatFromInt(column)) + 1, horizon_row + 1, .{ 0.14, 0.22, 0.16 }, 60);
    }
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        const toward = (y - horizon_row) / @max(span, 1);
        const depth = 1.0 / @max(toward, 0.02);
        for (0..width) |column| {
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            // The bank's reflection, broken by the ripple.
            const ripple = @sin((y + octaves(seed, u * 8, toward * 6, 2) * 14) * 0.6) * 0.5 + 0.5;
            const mirrored = octaves(seed, u * 14, 2.0, 3);
            var colour = mix3(scene.ground_far, scene.ground_near, toward);
            colour = mix3(colour, .{ 0.16, 0.24, 0.2 }, @max(0, mirrored - 0.45) * (1 - toward) * 1.2);
            for (0..3) |channel| colour[channel] = std.math.clamp(colour[channel] + (ripple - 0.5) * 0.05, 0, 1);
            const lane = @max(0, 1 - @abs(u - scene.light_at) * 2.4) * scene.light * (1 - toward);
            for (0..3) |channel| colour[channel] = @min(1, colour[channel] + lane * ripple * 0.3);
            canvas.plot(column, row, colour, depth);
        }
    }
}

/// A quay with its bollards and masts, the water working between them.
fn paintHarbour(canvas: Canvas, scene: Scene, seed: u32) void {
    paintLake(canvas, scene, seed);
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const span = @as(f32, @floatFromInt(height)) - horizon_row;
    // Hulls along the far quay, with masts over them.
    var berth: usize = 0;
    while (berth < 7) : (berth += 1) {
        const b = @as(f32, @floatFromInt(berth));
        const x = @as(f32, @floatFromInt(width)) * (0.06 + b * 0.14);
        const beam = @as(f32, @floatFromInt(width)) * (0.05 + lattice(seed, @intCast(berth), 5) * 0.03);
        const hull = span * (0.05 + lattice(seed, @intCast(berth), 9) * 0.03);
        canvas.box(x, horizon_row - hull, x + beam, horizon_row + 2, .{ 0.86, 0.86, 0.88 }, 50);
        const mast = span * (0.3 + lattice(seed, @intCast(berth), 13) * 0.3);
        canvas.box(x + beam * 0.45, horizon_row - hull - mast, x + beam * 0.45 + 2, horizon_row - hull, .{ 0.8, 0.8, 0.82 }, 49);
    }
    // The quay edge in the near field.
    canvas.box(0, @as(f32, @floatFromInt(height)) - span * 0.1, @floatFromInt(width), @floatFromInt(height), .{ 0.42, 0.4, 0.38 }, 0.4);
}

/// Trunks standing on the forest floor with their crowns over them, drawn far
/// to near so the near ones cover: the shape a wood reads as from inside it.
fn paintForest(canvas: Canvas, scene: Scene, seed: u32) void {
    const frame_w = @as(f32, @floatFromInt(width));
    const frame_h = @as(f32, @floatFromInt(height));
    const horizon_row = scene.horizon * frame_h;
    const span = frame_h - horizon_row;
    paintGround(canvas, scene, seed, 0.45);

    // Leaf litter: brighter flecks on the floor, thinning with distance.
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        if (y < horizon_row) continue;
        const toward = (y - horizon_row) / @max(span, 1);
        const depth = 1.0 / @max(toward, 0.02);
        var column: usize = 0;
        while (column < width) : (column += 1) {
            const fleck = lattice(seed, @intCast(column), @intCast(row));
            if (fleck < 0.93) continue;
            const litter = mix3(.{ 0.34, 0.28, 0.16 }, .{ 0.5, 0.42, 0.22 }, fleck);
            canvas.plot(column, row, litter, depth - 0.01);
        }
    }

    // The wood carrying on behind: a dark ragged mass along the horizon.
    for (0..width) |column| {
        const u = @as(f32, @floatFromInt(column)) / frame_w;
        const mass = (0.05 + octaves(seed, u * 11, 2.0, 3) * 0.1) * frame_h;
        canvas.box(@floatFromInt(column), horizon_row - mass, @as(f32, @floatFromInt(column)) + 1, horizon_row + 2, mix3(scene.sky_low, .{ 0.12, 0.2, 0.12 }, 0.8), 30);
    }

    var tree: i32 = 17;
    while (tree >= 0) : (tree -= 1) {
        const t = @as(f32, @floatFromInt(tree));
        const depth = 1.0 + t * 0.9;
        const shrink = 1.0 / depth;
        const x = frame_w * (lattice(seed, tree, 17) * 1.3 - 0.15);
        // Where the trunk meets the floor, and how far up it goes.
        const base = horizon_row + span * shrink * shrink * 1.3;
        const tall = frame_h * (0.75 + lattice(seed, tree, 29) * 0.5) * shrink;
        const thick = @max(2.0, frame_w * 0.05 * shrink);
        const haze = std.math.clamp(shrink * 1.4, 0.25, 1.0);
        const bark = mix3(scene.sky_low, mix3(.{ 0.2, 0.15, 0.11 }, .{ 0.34, 0.26, 0.18 }, lattice(seed, tree, 5)), haze);
        canvas.box(x - thick * 0.5, base - tall, x + thick * 0.5, base, bark, depth);
        // The crown: clumps of leaf stacked above the trunk, widest in the
        // middle, so it reads as foliage rather than as a block.
        // The crown: many small clumps scattered through a rough dome, so the
        // edge is leaf-shaped rather than a straight line.
        const crown_base = base - tall * 0.66;
        const crown = thick * 6.5;
        var clump: usize = 0;
        while (clump < 54) : (clump += 1) {
            const c = @as(f32, @floatFromInt(clump));
            const angle = lattice(seed, tree * 31 + @as(i32, @intCast(clump)), 3) * std.math.tau;
            const reach = @sqrt(lattice(seed, tree * 17 + @as(i32, @intCast(clump)), 7));
            const cx = x + @cos(angle) * crown * reach;
            const cy = crown_base - tall * 0.22 + @sin(angle) * crown * reach * 0.6 - c * tall * 0.002;
            const blob = @max(2.0, crown * (0.16 + lattice(seed, tree, @intCast(clump)) * 0.14));
            const leaf = mix3(.{ 0.1, 0.18, 0.09 }, .{ 0.3, 0.45, 0.2 }, lattice(seed, tree * 7, @intCast(clump)));
            canvas.disc(cx, cy, blob * 0.5, mix3(scene.sky_low, leaf, haze), depth - 0.02 - reach * 0.001);
        }
    }

    // Shafts of light coming down through the canopy.
    var shaft: usize = 0;
    while (shaft < 4) : (shaft += 1) {
        const at = frame_w * (0.15 + @as(f32, @floatFromInt(shaft)) * 0.23 + lattice(seed, @intCast(shaft), 41) * 0.06);
        var row: usize = 0;
        while (row < height) : (row += 1) {
            const y = @as(f32, @floatFromInt(row));
            const fall = y / frame_h;
            const lean = at + fall * frame_w * 0.05;
            const beam_w = frame_w * 0.03 * (1.0 - fall * 0.4);
            var column: usize = @intFromFloat(@max(0, lean - beam_w));
            while (column < @min(width, @as(usize, @intFromFloat(@max(0, lean + beam_w))))) : (column += 1) {
                const index = row * width + column;
                // A shaft is brightest at its middle and fades at its edges,
                // and it falls off as it reaches the floor.
                const across = @abs(@as(f32, @floatFromInt(column)) - lean) / @max(beam_w, 1);
                const glow = (1.0 - fall) * (1.0 - across * across) * 0.16 * scene.light;
                for (0..3) |channel| {
                    const held = @as(f32, @floatFromInt(canvas.pixels[index * 4 + channel])) / 255.0;
                    canvas.pixels[index * 4 + channel] = byteOf(@min(1.0, held + glow));
                }
            }
        }
    }
}

/// Open grass with the odd flat-topped tree, which is what a savanna reads as.
fn paintSavanna(canvas: Canvas, scene: Scene, seed: u32) void {
    paintGround(canvas, scene, seed, 0.35);
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    var tree: usize = 0;
    while (tree < 6) : (tree += 1) {
        const depth = 1.4 + @as(f32, @floatFromInt(tree)) * 1.1;
        const x = @as(f32, @floatFromInt(width)) * lattice(seed, @intCast(tree), 23);
        const tall = @as(f32, @floatFromInt(height)) * 0.2 / depth * 1.8;
        const trunk = @max(2.0, @as(f32, @floatFromInt(width)) * 0.004 / depth * 2.4);
        canvas.box(x - trunk, horizon_row - tall, x + trunk, horizon_row + 2, .{ 0.24, 0.18, 0.12 }, depth);
        const crown = tall * 1.4;
        var clump: usize = 0;
        while (clump < 9) : (clump += 1) {
            const c = @as(f32, @floatFromInt(clump));
            const cx = x + (c / 8.0 - 0.5) * crown;
            const lift = @abs(c / 8.0 - 0.5);
            canvas.disc(cx, horizon_row - tall - crown * 0.12 + lift * crown * 0.1, crown * 0.16, .{ 0.2, 0.28, 0.14 }, depth - 0.01);
        }
    }
}

/// Dunes, layered front to back so their crests overlap.
fn paintDesert(canvas: Canvas, scene: Scene, seed: u32) void {
    paintGround(canvas, scene, seed, 0.2);
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const span = @as(f32, @floatFromInt(height)) - horizon_row;
    var ridge: usize = 0;
    while (ridge < 5) : (ridge += 1) {
        const r = @as(f32, @floatFromInt(ridge));
        const depth = 6.0 - r;
        for (0..width) |column| {
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            const crest = horizon_row + span * (0.04 + r * 0.14) - span * octaves(seed, u * (2.0 + r), r, 2) * 0.12;
            const lit = scale3(mix3(scene.ground_far, scene.ground_near, r / 5.0), 0.9 + 0.1 * @sin(u * 6 + r));
            canvas.box(@floatFromInt(column), crest, @as(f32, @floatFromInt(column)) + 1, crest + span * 0.2, lit, depth);
        }
    }
}

/// Ridges stacked into the distance, each paler than the one in front, which is
/// how a mountain range reads.
fn paintMountains(canvas: Canvas, scene: Scene, seed: u32, snowy: bool) void {
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    var range: usize = 0;
    while (range < 5) : (range += 1) {
        const r = @as(f32, @floatFromInt(range));
        const depth = 20.0 - r * 2;
        const haze = 1.0 - r * 0.17;
        for (0..width) |column| {
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            const peak = octaves(seed, u * (3.0 + r * 1.5), r * 3, 3);
            const top = horizon_row - @as(f32, @floatFromInt(height)) * (0.08 + peak * (0.3 - r * 0.04));
            const rock = mix3(scene.sky_low, scene.ground_near, haze);
            canvas.box(@floatFromInt(column), top, @as(f32, @floatFromInt(column)) + 1, horizon_row + 2, rock, depth);
            if (snowy or peak > 0.62) {
                const cap = top + @as(f32, @floatFromInt(height)) * 0.03 * haze;
                canvas.box(@floatFromInt(column), top, @as(f32, @floatFromInt(column)) + 1, cap, mix3(rock, .{ 0.96, 0.97, 1.0 }, 0.8), depth - 0.1);
            }
        }
    }
    paintGround(canvas, scene, seed, if (snowy) 0.12 else 0.3);
}

/// Pack ice: flat white with pressure ridges and the odd open lead.
fn paintPolar(canvas: Canvas, scene: Scene, seed: u32) void {
    paintMountains(canvas, scene, seed, true);
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const span = @as(f32, @floatFromInt(height)) - horizon_row;
    var lead: usize = 0;
    while (lead < 4) : (lead += 1) {
        const l = @as(f32, @floatFromInt(lead));
        const y = horizon_row + span * (0.2 + l * 0.2);
        const depth = 1.0 / @max((y - horizon_row) / span, 0.02);
        for (0..width) |column| {
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            const wide = span * (0.01 + octaves(seed, u * 6, l, 2) * 0.03);
            canvas.box(@floatFromInt(column), y, @as(f32, @floatFromInt(column)) + 1, y + wide, .{ 0.24, 0.46, 0.62 }, depth - 0.05);
        }
    }
}

/// A planet's limb under a starfield, which is what orbit looks like from a
/// window.
fn paintOrbit(canvas: Canvas, scene: Scene, seed: u32) void {
    for (0..height) |row| {
        for (0..width) |column| {
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            const v = @as(f32, @floatFromInt(row)) / @as(f32, @floatFromInt(height));
            var colour = mix3(scene.sky_high, scene.sky_low, v);
            // A nebula wash, then stars over it.
            const wash = octaves(seed, u * 3, v * 3, 4);
            colour = mix3(colour, .{ 0.18, 0.12, 0.3 }, @max(0, wash - 0.55) * 0.8);
            const star = lattice(seed, @intCast(column), @intCast(row));
            if (star > 0.9988) colour = .{ 1, 1, 1 } else if (star > 0.9975) colour = mix3(colour, .{ 0.9, 0.92, 1.0 }, 0.7);
            canvas.plot(column, row, colour, 500);
        }
    }
    // The planet below: a lit limb with a thin atmosphere over it.
    const horizon_row = scene.horizon * @as(f32, @floatFromInt(height));
    const radius = @as(f32, @floatFromInt(width)) * 1.6;
    const centre_y = horizon_row + radius;
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        for (0..width) |column| {
            const x = @as(f32, @floatFromInt(column)) - @as(f32, @floatFromInt(width)) * 0.5;
            const away = @sqrt(x * x + (y - centre_y) * (y - centre_y));
            if (away > radius) continue;
            const u = @as(f32, @floatFromInt(column)) / @as(f32, @floatFromInt(width));
            const toward_light = @max(0, 1 - @abs(u - scene.light_at) * 1.6);
            const cloud = octaves(seed, u * 8, (y - horizon_row) * 0.01, 3);
            var colour = mix3(scene.ground_far, scene.ground_near, toward_light);
            colour = mix3(colour, .{ 0.92, 0.95, 1.0 }, @max(0, cloud - 0.52) * 1.4 * toward_light);
            if (radius - away < @as(f32, @floatFromInt(height)) * 0.02) {
                colour = mix3(colour, .{ 0.5, 0.72, 1.0 }, 0.6);
            }
            canvas.plot(column, row, colour, 200);
        }
    }
}

/// The air over a place, drawn after it: fog swallows distance toward the
/// horizon, rain streaks across, snow flecks down, a storm throws one sheet of
/// light. Clear weather draws nothing, so a place keeps its own picture.
fn paintWeather(canvas: Canvas, scene: Scene, seed: u32) void {
    if (scene.weather == .clear) return;
    const frame_w = @as(f32, @floatFromInt(width));
    const frame_h = @as(f32, @floatFromInt(height));
    const horizon_row = scene.horizon * frame_h;
    const air: [3]f32 = switch (scene.weather) {
        .fog => .{ 0.78, 0.8, 0.82 },
        .snow => .{ 0.86, 0.89, 0.93 },
        .storm => .{ 0.2, 0.2, 0.26 },
        else => .{ 0.5, 0.54, 0.6 },
    };
    const thickness: f32 = switch (scene.weather) {
        .overcast => 0.1,
        .rain => 0.2,
        .downpour => 0.34,
        .fog => 0.72,
        .snow => 0.26,
        .storm => 0.3,
        .clear => 0,
    };
    for (0..height) |row| {
        const y = @as(f32, @floatFromInt(row));
        // Distance does the work: the far ground and the horizon go first,
        // what is underfoot keeps its own colour.
        const away = 1.0 - @abs(y - horizon_row) / @max(frame_h, 1);
        const veil = std.math.clamp(thickness * (0.35 + away * 0.9), 0, 0.95);
        for (0..width) |column| {
            const index = row * width + column;
            var colour: [3]f32 = .{
                @as(f32, @floatFromInt(canvas.pixels[index * 4])) / 255.0,
                @as(f32, @floatFromInt(canvas.pixels[index * 4 + 1])) / 255.0,
                @as(f32, @floatFromInt(canvas.pixels[index * 4 + 2])) / 255.0,
            };
            colour = mix3(colour, air, veil);
            canvas.pixels[index * 4] = byteOf(colour[0]);
            canvas.pixels[index * 4 + 1] = byteOf(colour[1]);
            canvas.pixels[index * 4 + 2] = byteOf(colour[2]);
        }
    }
    if (scene.weather == .storm) {
        // One sheet of light across the sky, and the bruise it leaves under it.
        const at = 0.18 + lattice(seed, 7, 3) * 0.6;
        for (0..height) |row| {
            const y = @as(f32, @floatFromInt(row));
            if (y > horizon_row) break;
            const spread = 0.004 + y / frame_h * 0.03;
            const wander = (octaves(seed, y * 0.02, 3.0, 3) - 0.5) * 0.12;
            for (0..width) |column| {
                const u = @as(f32, @floatFromInt(column)) / frame_w;
                const near = @abs(u - (at + wander));
                if (near > spread) continue;
                const index = row * width + column;
                const lit = 1.0 - near / spread;
                for (0..3) |channel| {
                    const held = @as(f32, @floatFromInt(canvas.pixels[index * 4 + channel])) / 255.0;
                    canvas.pixels[index * 4 + channel] = byteOf(held + lit * 0.9);
                }
            }
        }
    }
    const falling: usize = switch (scene.weather) {
        .rain => 2600,
        .downpour => 7000,
        .snow => 2200,
        .storm => 4200,
        else => 0,
    };
    for (0..falling) |drop| {
        const seeded: u32 = @intCast(drop);
        const x = lattice(seed +% 11, @intCast(seeded % 977), @intCast(seeded / 977)) * frame_w;
        const y = lattice(seed +% 29, @intCast(seeded % 701), @intCast(seeded / 701)) * frame_h;
        if (scene.weather == .snow) {
            const flake = 1.0 + lattice(seed +% 41, @intCast(seeded), 5) * 1.8;
            canvas.disc(x, y, flake, .{ 0.97, 0.98, 1.0 }, 0.01);
            continue;
        }
        const length = frame_h * (0.015 + lattice(seed +% 53, @intCast(seeded), 9) * 0.03);
        const lean = length * 0.22;
        var step: f32 = 0;
        while (step < length) : (step += 1) {
            const sx: usize = @intFromFloat(@max(0, x + step * lean / length));
            const sy: usize = @intFromFloat(@max(0, y + step));
            if (sx >= width or sy >= height) break;
            const index = sy * width + sx;
            for (0..3) |channel| {
                const held = @as(f32, @floatFromInt(canvas.pixels[index * 4 + channel])) / 255.0;
                canvas.pixels[index * 4 + channel] = byteOf(held + 0.16);
            }
        }
    }
}

fn paint(canvas: Canvas, scene: Scene, seed: u32) void {
    canvas.clear();
    if (scene.place != .orbit) paintSky(canvas, scene, seed);
    switch (scene.place) {
        .city_street => {
            paintGround(canvas, scene, seed, 0.18);
            paintCityStreet(canvas, scene, seed);
        },
        .rooftop => {
            paintCityStreet(canvas, scene, seed);
            paintGround(canvas, scene, seed, 0.22);
        },
        .highway => paintHighway(canvas, scene, seed),
        .stadium => paintStadium(canvas, scene, seed),
        .theatre => paintTheatre(canvas, scene, seed),
        .studio => paintStudio(canvas, scene),
        .beach => paintBeach(canvas, scene, seed),
        .lake => paintLake(canvas, scene, seed),
        .harbour => paintHarbour(canvas, scene, seed),
        .forest => paintForest(canvas, scene, seed),
        .savanna => paintSavanna(canvas, scene, seed),
        .desert => paintDesert(canvas, scene, seed),
        .mountains => paintMountains(canvas, scene, seed, false),
        .snowfield => paintMountains(canvas, scene, seed, true),
        .polar => paintPolar(canvas, scene, seed),
        .orbit => paintOrbit(canvas, scene, seed),
    }
    paintWeather(canvas, scene, seed);
}

fn settle(io: std.Io, gpa: std.mem.Allocator, path: []const u8, data: []const u8, checking: bool) !bool {
    if (!checking) {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
        return true;
    }
    const held = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(16 << 20)) catch return false;
    defer gpa.free(held);
    return std.mem.eql(u8, held, data);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    var checking = false;
    var root: []const u8 = "lenses/environments";
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--check")) checking = true else root = arg;
    }

    const canvas: Canvas = .{
        .pixels = try gpa.alloc(u8, @as(usize, width) * height * 4),
        .depth = try gpa.alloc(f32, @as(usize, width) * height),
    };
    var drifted: usize = 0;
    var catalogue: std.Io.Writer.Allocating = .init(gpa);
    try catalogue.writer.writeAll(
        \\# The environment catalogue
        \\
        \\Backdrops a subject is composited onto, each a package of the published lens
        \\format over the engine's own compositing node. Every scene here is drawn from
        \\its own seed: none of them is a photograph of a real place, and none claims
        \\to be one. A scene named after a kind of place is that kind of place as this
        \\generator draws it.
        \\
        \\Photographic environments need photography this project has rights to. When
        \\they arrive they carry their provenance beside them, and a generated scene
        \\stays marked as generated.
        \\
        \\Each place is carried at its own hour and under every condition the air
        \\takes: overcast, rain, downpour, fog, snowfall, storm, golden hour, blue
        \\hour and night. A condition is drawn, not labelled, so two rows of the
        \\same place are two different pictures.
        \\
        \\| Scene | Place | Weather | Horizon | Light |
        \\|---|---|---|---|---|
        \\
    );

    for (scenes, 0..) |scene, index| {
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, scene.id });
        if (!checking) try std.Io.Dir.cwd().createDirPath(init.io, try std.fmt.allocPrint(gpa, "{s}/assets", .{directory}));

        var document: std.Io.Writer.Allocating = .init(gpa);
        try document.writer.print(
            \\{{
            \\  "glf": "1.0",
            \\  "id": "goss.environment.{s}",
            \\  "version": "1.0.0",
            \\  "display_name": "{s}",
            \\  "engine_compat": ">=0.5",
            \\  "capabilities": ["segmentation"],
            \\  "parameters": [],
            \\  "nodes": [
            \\    {{"id": "backdrop", "type": "blend.pass", "inputs": {{"frame": "camera"}}, "params": {{}}}}
            \\  ],
            \\  "triggers": []
            \\}}
            \\
        , .{ scene.id, scene.name });
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;

        paint(canvas, scene, @intCast(index + 1));
        var encoded: std.ArrayList(u8) = .empty;
        try png.encodeRgba(gpa, &encoded, canvas.pixels, width, height);
        const asset_path = try std.fmt.allocPrint(gpa, "{s}/assets/backdrop.png", .{directory});
        if (!try settle(init.io, gpa, asset_path, encoded.items, checking)) drifted += 1;

        try catalogue.writer.print("| `{s}` | {s} | {s} | {d:.2} | {s} |\n", .{ scene.id, @tagName(scene.place), @tagName(scene.weather), scene.horizon, if (scene.night) "night" else "day" });
    }

    const catalogue_path = try std.fmt.allocPrint(gpa, "{s}/CATALOGUE.md", .{root});
    if (!try settle(init.io, gpa, catalogue_path, catalogue.writer.buffered(), checking)) drifted += 1;

    if (checking and drifted > 0) {
        std.debug.print("environment_catalogue: {d} file(s) differ from the table; run zig build environment-catalogue\n", .{drifted});
        return 1;
    }
    std.debug.print("environment_catalogue: {s} {d} scene(s)\n", .{ if (checking) "checked" else "wrote", scenes.len });
    return 0;
}
