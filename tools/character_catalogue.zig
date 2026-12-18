//! Writes the character catalogue: a package per character, each one a GLF
//! document over node types the engine already has, with its own face texture
//! painted in canonical face-mesh UVs. One table is the whole catalogue, so a
//! character is a row rather than a directory somebody hand-copied.

const std = @import("std");
const png = @import("png");
const topology = @import("face_topology");
const mesh = @import("mesh");
const geometry = @import("face_geometry");
const topology_positions = geometry.canonical_positions;

pub const version: u32 = 1;

const side: u32 = 512;


const Rgb = [3]f32;

/// How a face texture is laid out. The pattern decides what the skin carries;
/// the colours decide what it reads as.
const Pattern = enum {
    plain,
    freckles,
    scales,
    stripes,
    cracks,
    plates,
    runes,
    veins,
    warts,
    frost,
    fur,
    bark,
    circuit,
    ash,
    glitter,
};

const Knob = struct { []const u8, f32 };

/// A family is the shared recipe; a character is the family plus its own
/// colours, pattern and sculpt, so two characters never repeat a recipe.
const Family = struct {
    name: []const u8,
    /// The sculpt every character of the family starts from.
    sculpt: []const Knob,
    /// What the family does to the whole frame, as grade.pass reads it.
    grade: Grade,
    /// Whether the family recolours hair, irises, lips and teeth.
    tints: Tints,
    stylize: ?Stylize = null,
    body: []const Knob = &.{},
    voice: ?Voice = null,
    worn: []const Worn = &.{},
    age: Age = .{},
};

const Grade = struct {
    exposure: f32 = 0,
    contrast: f32 = 1,
    saturation: f32 = 1,
    temperature: f32 = 0,
    hue: f32 = 0,
};

/// How much a face shows its age in its own texture: the folds at the nose and
/// mouth, the lines at the eyes and across the brow, and how slack the skin
/// reads. Zero is a face that creases nowhere.
const Age = struct {
    folds: f32 = 0,
    crows: f32 = 0,
    brow: f32 = 0,
    slack: f32 = 0,
};

const Tints = struct {
    hair: bool = false,
    iris: bool = true,
    lips: bool = false,
    teeth: bool = false,
};

const Stylize = struct { mode: []const u8, strength: f32 };

/// What a character sounds like, because a face nobody's voice matches is half
/// a transformation.
const Voice = struct { pitch: f32 = 1, formant: f32 = 1, robot: f32 = 0 };

/// What a character wears that paint cannot draw: a shape pinned to a tracked
/// landmark, so it rides the head rather than the frame.
const Part = enum { ear, horn, tusk, antenna, fin };

/// One worn piece: its shape, the landmark each side pins to, and the size it
/// holds on screen.
const Worn = struct {
    part: Part,
    /// The canonical face landmark each side grows from.
    left: u16,
    right: u16,
    /// How far the piece reaches from its landmark, and how wide it is at the
    /// base, both in the canonical face model's own units.
    reach: f32,
    spread: f32,
};

const worn_ears: Worn = .{ .part = .ear, .left = 234, .right = 454, .reach = 5.5, .spread = 1.6 };
const worn_horns: Worn = .{ .part = .horn, .left = 103, .right = 332, .reach = 6.0, .spread = 1.4 };
const worn_tusks: Worn = .{ .part = .tusk, .left = 61, .right = 291, .reach = 2.2, .spread = 0.7 };
const worn_antennae: Worn = .{ .part = .antenna, .left = 103, .right = 332, .reach = 8.0, .spread = 0.6 };
const worn_top_ears: Worn = .{ .part = .ear, .left = 103, .right = 332, .reach = 3.2, .spread = 1.8 };
const worn_long_ears: Worn = .{ .part = .ear, .left = 103, .right = 332, .reach = 9.0, .spread = 1.2 };
const worn_crest: Worn = .{ .part = .fin, .left = 103, .right = 332, .reach = 3.0, .spread = 1.6 };
const worn_fins: Worn = .{ .part = .fin, .left = 234, .right = 454, .reach = 4.0, .spread = 2.4 };

const Character = struct {
    id: []const u8,
    name: []const u8,
    family: usize,
    skin: Rgb,
    mark: Rgb,
    iris: Rgb,
    hair: Rgb = .{ 0.2, 0.15, 0.12 },
    lips: Rgb = .{ 0.5, 0.2, 0.25 },
    pattern: Pattern,
    /// What this character changes in its family's sculpt.
    sculpt: []const Knob = &.{},
};

const families = [_]Family{
    .{ .name = "elf", .sculpt = &.{ .{ "eye_size_l", 0.3 }, .{ "eye_size_r", 0.3 }, .{ "eye_tilt", 0.25 }, .{ "jaw_slim", 0.4 }, .{ "chin_point", 0.35 }, .{ "face_v_shape", 0.3 }, .{ "cheekbone_height", 0.2 } }, .grade = .{ .saturation = 1.05, .temperature = -0.04 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 1.12, .formant = 1.08 }, .worn = &.{worn_ears} },
    .{ .name = "goblin", .sculpt = &.{ .{ "nose_width", 0.45 }, .{ "nose_tip_size", 0.4 }, .{ "brow_thickness", 0.4 }, .{ "brow_height_l", -0.3 }, .{ "brow_height_r", -0.3 }, .{ "jaw_width", 0.3 }, .{ "chin_forward", 0.25 } }, .grade = .{ .saturation = 1.1, .temperature = -0.08, .contrast = 1.08 }, .tints = .{ .teeth = true }, .voice = .{ .pitch = 1.35, .formant = 1.22 }, .worn = &.{ worn_ears, worn_tusks } },
    .{ .name = "orc", .sculpt = &.{ .{ "jaw_width", 0.5 }, .{ "jaw_angle", 0.35 }, .{ "chin_forward", 0.4 }, .{ "brow_thickness", 0.45 }, .{ "nose_width", 0.3 }, .{ "forehead_height", -0.2 } }, .grade = .{ .contrast = 1.12, .saturation = 0.95 }, .tints = .{ .teeth = true }, .body = &.{ .{ "shoulder_width", 0.35 }, .{ "chest_size", 0.25 } }, .voice = .{ .pitch = 0.72, .formant = 0.82 }, .worn = &.{worn_tusks} },
    .{ .name = "vampire", .sculpt = &.{ .{ "cheek_slim_l", 0.4 }, .{ "cheek_slim_r", 0.4 }, .{ "face_length", 0.2 }, .{ "brow_tilt", 0.3 }, .{ "chin_point", 0.3 }, .{ "lip_size", -0.1 } }, .grade = .{ .exposure = -0.05, .saturation = 0.8, .temperature = -0.12, .contrast = 1.15 }, .tints = .{ .hair = true, .lips = true, .teeth = true }, .voice = .{ .pitch = 0.92, .formant = 0.95 } },
    .{ .name = "werewolf", .sculpt = &.{ .{ "nose_length", 0.4 }, .{ "nose_tip_height", -0.3 }, .{ "jaw_angle", 0.3 }, .{ "brow_thickness", 0.5 }, .{ "mouth_position", 0.2 }, .{ "forehead_round", 0.2 } }, .grade = .{ .contrast = 1.1, .temperature = 0.05 }, .tints = .{ .hair = true, .teeth = true }, .voice = .{ .pitch = 0.78, .formant = 0.86, .robot = 0.1 }, .worn = &.{worn_ears} },
    .{ .name = "alien", .sculpt = &.{ .{ "forehead_size", 0.5 }, .{ "forehead_height", 0.4 }, .{ "eye_scale", 0.6 }, .{ "eye_distance", 0.3 }, .{ "jaw_slim", 0.5 }, .{ "chin_size", -0.4 }, .{ "nose_scale", -0.5 } }, .grade = .{ .saturation = 0.9, .temperature = -0.1 }, .tints = .{}, .voice = .{ .pitch = 1.05, .formant = 1.4, .robot = 0.35 }, .worn = &.{worn_antennae} },
    .{ .name = "robot", .sculpt = &.{ .{ "face_symmetry", 1.0 }, .{ "jaw_width", 0.2 }, .{ "chin_width", 0.3 }, .{ "cheekbone_width", 0.25 }, .{ "brow_tilt", -0.1 } }, .grade = .{ .saturation = 0.7, .contrast = 1.2 }, .tints = .{ .iris = true }, .stylize = .{ .mode = "emboss", .strength = 0.6 }, .voice = .{ .pitch = 1.0, .formant = 1.0, .robot = 0.85 } },
    .{ .name = "fairy", .sculpt = &.{ .{ "eye_size_l", 0.4 }, .{ "eye_size_r", 0.4 }, .{ "face_scale", -0.2 }, .{ "chin_point", 0.3 }, .{ "nose_scale", -0.3 }, .{ "lip_size", 0.15 } }, .grade = .{ .exposure = 0.08, .saturation = 1.15 }, .tints = .{ .hair = true, .lips = true }, .voice = .{ .pitch = 1.45, .formant = 1.3 }, .worn = &.{worn_ears} },
    .{ .name = "demon", .sculpt = &.{ .{ "brow_peak", 0.5 }, .{ "brow_tilt", 0.45 }, .{ "eye_tilt", 0.35 }, .{ "jaw_angle", 0.3 }, .{ "chin_point", 0.25 }, .{ "cheekbone_height", 0.3 } }, .grade = .{ .contrast = 1.18, .saturation = 1.05, .temperature = 0.1 }, .tints = .{ .iris = true, .teeth = true }, .voice = .{ .pitch = 0.65, .formant = 0.78, .robot = 0.15 }, .worn = &.{worn_horns} },
    .{ .name = "zombie", .sculpt = &.{ .{ "cheek_slim_l", 0.5 }, .{ "cheek_slim_r", 0.5 }, .{ "eye_lower", 0.3 }, .{ "lip_size", -0.25 }, .{ "jaw_height", -0.2 }, .{ "chin_length", 0.15 } }, .grade = .{ .exposure = -0.1, .saturation = 0.55, .temperature = -0.05, .contrast = 1.1 }, .tints = .{ .iris = true, .teeth = true }, .voice = .{ .pitch = 0.85, .formant = 0.9, .robot = 0.2 }, .age = .{ .folds = 0.5, .crows = 0.45, .brow = 0.4, .slack = 0.55 } },
    .{ .name = "merfolk", .sculpt = &.{ .{ "eye_distance", 0.25 }, .{ "eye_size_l", 0.2 }, .{ "eye_size_r", 0.2 }, .{ "cheekbone_width", 0.3 }, .{ "nose_width", -0.2 }, .{ "lip_width", 0.2 } }, .grade = .{ .saturation = 1.1, .temperature = -0.18 }, .tints = .{ .hair = true, .lips = true }, .voice = .{ .pitch = 1.18, .formant = 1.12 }, .worn = &.{worn_fins} },
    .{ .name = "dragonkin", .sculpt = &.{ .{ "brow_peak", 0.4 }, .{ "nose_bridge_height", 0.35 }, .{ "jaw_angle", 0.25 }, .{ "forehead_round", -0.2 }, .{ "eye_tilt", 0.3 } }, .grade = .{ .contrast = 1.15, .saturation = 1.08 }, .tints = .{ .iris = true }, .voice = .{ .pitch = 0.8, .formant = 0.88 }, .worn = &.{worn_horns} },
    .{ .name = "angel", .sculpt = &.{ .{ "face_symmetry", 0.8 }, .{ "brow_height_l", 0.25 }, .{ "brow_height_r", 0.25 }, .{ "cheekbone_height", 0.2 }, .{ "lip_size", 0.1 } }, .grade = .{ .exposure = 0.12, .saturation = 0.95, .temperature = 0.04 }, .tints = .{ .hair = true, .lips = true }, .voice = .{ .pitch = 1.22, .formant = 1.15 } },
    .{ .name = "troll", .sculpt = &.{ .{ "forehead_width", 0.4 }, .{ "nose_scale", 0.45 }, .{ "jaw_width", 0.4 }, .{ "brow_thickness", 0.35 }, .{ "mouth_corner", -0.2 } }, .grade = .{ .saturation = 0.95, .contrast = 1.1, .temperature = -0.06 }, .tints = .{ .teeth = true }, .body = &.{ .{ "shoulder_width", 0.3 }, .{ "height", 0.2 } }, .voice = .{ .pitch = 0.7, .formant = 0.8 }, .worn = &.{ worn_ears, worn_tusks }, .age = .{ .folds = 0.4, .crows = 0.3, .brow = 0.45, .slack = 0.3 } },
    .{ .name = "yeti", .sculpt = &.{ .{ "face_width", 0.4 }, .{ "forehead_height", 0.25 }, .{ "nose_width", 0.3 }, .{ "brow_thickness", 0.4 }, .{ "jaw_width", 0.3 } }, .grade = .{ .exposure = 0.06, .saturation = 0.8, .temperature = -0.2 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 0.75, .formant = 0.84 }, .worn = &.{worn_ears} },
    .{ .name = "spirit", .sculpt = &.{ .{ "face_slim", 0.35 }, .{ "eye_scale", 0.3 }, .{ "cheek_slim_l", 0.3 }, .{ "cheek_slim_r", 0.3 }, .{ "lip_size", -0.15 } }, .grade = .{ .exposure = 0.1, .saturation = 0.6, .contrast = 0.92 }, .tints = .{ .iris = true }, .stylize = .{ .mode = "toon", .strength = 0.35 }, .voice = .{ .pitch = 1.3, .formant = 1.2, .robot = 0.25 } },
    .{ .name = "cyborg", .sculpt = &.{ .{ "face_symmetry", 0.9 }, .{ "cheekbone_width", 0.3 }, .{ "jaw_slim", 0.2 }, .{ "brow_thickness", 0.2 } }, .grade = .{ .saturation = 0.85, .contrast = 1.15, .temperature = -0.1 }, .tints = .{ .iris = true }, .voice = .{ .pitch = 0.95, .formant = 1.0, .robot = 0.6 } },
    .{ .name = "mummy", .sculpt = &.{ .{ "cheek_slim_l", 0.55 }, .{ "cheek_slim_r", 0.55 }, .{ "eye_lower", 0.25 }, .{ "temple_width", -0.2 }, .{ "lip_size", -0.3 } }, .grade = .{ .saturation = 0.6, .temperature = 0.12, .contrast = 1.05 }, .tints = .{ .iris = true, .teeth = true }, .voice = .{ .pitch = 0.88, .formant = 0.92, .robot = 0.1 }, .age = .{ .folds = 0.6, .crows = 0.5, .brow = 0.55, .slack = 0.5 } },
    .{ .name = "witch", .sculpt = &.{ .{ "nose_length", 0.35 }, .{ "nose_tip_height", -0.35 }, .{ "chin_point", 0.4 }, .{ "chin_length", 0.25 }, .{ "brow_tilt", 0.3 } }, .grade = .{ .saturation = 0.95, .temperature = -0.08, .contrast = 1.1 }, .tints = .{ .hair = true, .lips = true }, .voice = .{ .pitch = 1.15, .formant = 1.05 }, .age = .{ .folds = 0.45, .crows = 0.4, .brow = 0.35, .slack = 0.3 } },
    .{ .name = "glamour", .sculpt = &.{ .{ "cheek_slim_l", 0.3 }, .{ "cheek_slim_r", 0.3 }, .{ "jaw_v_line", 0.35 }, .{ "lip_size", 0.3 }, .{ "eye_size_l", 0.2 }, .{ "eye_size_r", 0.2 }, .{ "brow_peak", 0.2 } }, .grade = .{ .exposure = 0.06, .saturation = 1.06, .temperature = 0.03 }, .tints = .{ .hair = true, .lips = true, .teeth = true }, .voice = .{ .pitch = 1.04, .formant = 1.02 } },
    .{ .name = "human-feminine", .sculpt = &.{ .{ "jaw_slim", 0.25 }, .{ "jaw_v_line", 0.25 }, .{ "lip_size", 0.2 }, .{ "brow_height_l", 0.15 }, .{ "brow_height_r", 0.15 }, .{ "cheekbone_height", 0.2 }, .{ "nose_width", -0.15 } }, .grade = .{ .exposure = 0.03, .saturation = 1.02 }, .tints = .{ .hair = true, .lips = true }, .voice = .{ .pitch = 1.18, .formant = 1.12 } },
    .{ .name = "human-masculine", .sculpt = &.{ .{ "jaw_width", 0.3 }, .{ "jaw_angle", 0.25 }, .{ "brow_thickness", 0.3 }, .{ "brow_height_l", -0.15 }, .{ "brow_height_r", -0.15 }, .{ "chin_width", 0.2 }, .{ "lip_size", -0.1 } }, .grade = .{ .contrast = 1.04 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 0.82, .formant = 0.88 } },
    .{ .name = "human-androgynous", .sculpt = &.{ .{ "jaw_slim", 0.12 }, .{ "cheekbone_width", 0.15 }, .{ "brow_tilt", 0.08 }, .{ "lip_size", 0.05 } }, .grade = .{ .saturation = 1.0 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 1.0, .formant = 1.0 } },
    .{ .name = "human-natural", .sculpt = &.{ .{ "face_symmetry", 0.3 }, .{ "cheek_slim_l", 0.1 }, .{ "cheek_slim_r", 0.1 } }, .grade = .{ .exposure = 0.04, .saturation = 1.03, .temperature = 0.02 }, .tints = .{ .lips = true }, .voice = null },
    .{ .name = "age-child", .sculpt = &.{ .{ "eye_scale", 0.35 }, .{ "forehead_round", 0.3 }, .{ "forehead_height", 0.2 }, .{ "nose_scale", -0.35 }, .{ "chin_size", -0.3 }, .{ "cheek_fullness_l", 0.3 }, .{ "cheek_fullness_r", 0.3 } }, .grade = .{ .exposure = 0.05, .saturation = 1.05 }, .tints = .{ .iris = true }, .voice = .{ .pitch = 1.3, .formant = 1.25 } },
    .{ .name = "age-young", .sculpt = &.{ .{ "cheek_fullness_l", 0.2 }, .{ "cheek_fullness_r", 0.2 }, .{ "jaw_v_line", 0.2 }, .{ "brow_peak", 0.1 } }, .grade = .{ .exposure = 0.04, .saturation = 1.04 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 1.08, .formant = 1.05 }, .age = .{ .folds = 0.08, .crows = 0.05 } },
    .{ .name = "age-mature", .sculpt = &.{ .{ "cheek_lower_slim", 0.25 }, .{ "jaw_angle", 0.15 }, .{ "brow_height_l", -0.1 }, .{ "brow_height_r", -0.1 } }, .grade = .{ .saturation = 0.98, .contrast = 1.04 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 0.95, .formant = 0.97 }, .age = .{ .folds = 0.45, .crows = 0.35, .brow = 0.3, .slack = 0.25 } },
    .{ .name = "age-elder", .sculpt = &.{ .{ "cheek_slim_l", 0.35 }, .{ "cheek_slim_r", 0.35 }, .{ "eye_lower", 0.2 }, .{ "lip_size", -0.2 }, .{ "brow_height_l", -0.2 }, .{ "brow_height_r", -0.2 }, .{ "face_length", 0.1 } }, .grade = .{ .saturation = 0.82, .contrast = 1.02 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 0.88, .formant = 0.93 }, .age = .{ .folds = 0.8, .crows = 0.75, .brow = 0.7, .slack = 0.6 } },
    .{ .name = "toon-cinema", .sculpt = &.{ .{ "eye_scale", 0.4 }, .{ "head_size", 0 }, .{ "nose_scale", -0.25 }, .{ "chin_point", 0.2 } }, .grade = .{ .saturation = 1.2, .contrast = 1.1 }, .tints = .{ .hair = true, .lips = true }, .stylize = .{ .mode = "toon", .strength = 0.9 }, .voice = .{ .pitch = 1.15, .formant = 1.18 } },
    .{ .name = "toon-anime", .sculpt = &.{ .{ "eye_scale", 0.6 }, .{ "eye_tilt", 0.2 }, .{ "nose_scale", -0.45 }, .{ "chin_point", 0.35 }, .{ "jaw_slim", 0.35 } }, .grade = .{ .saturation = 1.25, .exposure = 0.05 }, .tints = .{ .hair = true, .lips = true }, .stylize = .{ .mode = "toon", .strength = 1.0 }, .voice = .{ .pitch = 1.22, .formant = 1.2 } },
    .{ .name = "toon-clay", .sculpt = &.{ .{ "nose_tip_size", 0.3 }, .{ "cheek_fullness_l", 0.35 }, .{ "cheek_fullness_r", 0.35 }, .{ "eye_scale", 0.2 } }, .grade = .{ .saturation = 1.08, .contrast = 1.06 }, .tints = .{ .iris = true }, .stylize = .{ .mode = "emboss", .strength = 0.7 }, .voice = .{ .pitch = 1.1, .formant = 1.3 } },
    .{ .name = "toon-chibi", .sculpt = &.{ .{ "eye_scale", 0.75 }, .{ "face_scale", -0.3 }, .{ "forehead_size", 0.3 }, .{ "nose_scale", -0.6 }, .{ "chin_size", -0.35 } }, .grade = .{ .saturation = 1.22, .exposure = 0.06 }, .tints = .{ .hair = true }, .stylize = .{ .mode = "toon", .strength = 0.8 }, .voice = .{ .pitch = 1.4, .formant = 1.35 } },
    .{ .name = "toon-comic", .sculpt = &.{ .{ "jaw_angle", 0.3 }, .{ "brow_thickness", 0.4 }, .{ "chin_width", 0.25 } }, .grade = .{ .contrast = 1.25, .saturation = 1.12 }, .tints = .{ .iris = true }, .stylize = .{ .mode = "crosshatch", .strength = 0.9 }, .voice = .{ .pitch = 0.94, .formant = 1.05 } },
    .{ .name = "toon-puppet", .sculpt = &.{ .{ "eye_distance", 0.3 }, .{ "eye_scale", 0.45 }, .{ "mouth_position", -0.15 }, .{ "cheek_fullness_l", 0.25 }, .{ "cheek_fullness_r", 0.25 } }, .grade = .{ .saturation = 1.15 }, .tints = .{ .hair = true }, .stylize = .{ .mode = "emboss", .strength = 0.5 }, .voice = .{ .pitch = 1.28, .formant = 1.4 } },
    .{ .name = "animal-cat", .sculpt = &.{ .{ "eye_tilt", 0.3 }, .{ "eye_scale", 0.25 }, .{ "nose_scale", -0.3 }, .{ "lip_width", -0.15 }, .{ "cheek_fullness_l", 0.2 }, .{ "cheek_fullness_r", 0.2 } }, .grade = .{ .saturation = 1.08 }, .tints = .{ .hair = true, .iris = true }, .voice = .{ .pitch = 1.25, .formant = 1.18 }, .worn = &.{worn_top_ears} },
    .{ .name = "animal-dog", .sculpt = &.{ .{ "nose_length", 0.3 }, .{ "nose_tip_size", 0.3 }, .{ "mouth_position", 0.15 }, .{ "brow_height_l", 0.15 }, .{ "brow_height_r", 0.15 } }, .grade = .{ .saturation = 1.06, .temperature = 0.04 }, .tints = .{ .hair = true, .teeth = true }, .voice = .{ .pitch = 0.9, .formant = 1.1 }, .worn = &.{worn_long_ears} },
    .{ .name = "animal-fox", .sculpt = &.{ .{ "nose_length", 0.35 }, .{ "jaw_slim", 0.35 }, .{ "eye_tilt", 0.3 }, .{ "chin_point", 0.3 } }, .grade = .{ .saturation = 1.14, .temperature = 0.08 }, .tints = .{ .hair = true, .iris = true }, .voice = .{ .pitch = 1.2, .formant = 1.14 }, .worn = &.{worn_top_ears} },
    .{ .name = "animal-wolf", .sculpt = &.{ .{ "nose_length", 0.4 }, .{ "brow_thickness", 0.35 }, .{ "jaw_angle", 0.25 }, .{ "cheek_slim_l", 0.2 }, .{ "cheek_slim_r", 0.2 } }, .grade = .{ .contrast = 1.08, .saturation = 0.96 }, .tints = .{ .hair = true, .teeth = true }, .voice = .{ .pitch = 0.76, .formant = 0.9 }, .worn = &.{worn_top_ears} },
    .{ .name = "animal-rabbit", .sculpt = &.{ .{ "eye_scale", 0.3 }, .{ "nose_scale", -0.3 }, .{ "cheek_fullness_l", 0.3 }, .{ "cheek_fullness_r", 0.3 }, .{ "lip_upper", 0.2 } }, .grade = .{ .exposure = 0.05, .saturation = 1.04 }, .tints = .{ .hair = true, .teeth = true }, .voice = .{ .pitch = 1.34, .formant = 1.26 }, .worn = &.{worn_long_ears} },
    .{ .name = "animal-bird", .sculpt = &.{ .{ "nose_bridge_height", 0.35 }, .{ "nose_tip_height", 0.3 }, .{ "eye_distance", 0.3 }, .{ "jaw_slim", 0.3 } }, .grade = .{ .saturation = 1.18 }, .tints = .{ .iris = true }, .voice = .{ .pitch = 1.42, .formant = 1.3 }, .worn = &.{worn_crest} },
    .{ .name = "scifi-hologram", .sculpt = &.{ .{ "face_symmetry", 0.7 }, .{ "eye_scale", 0.2 } }, .grade = .{ .exposure = 0.1, .saturation = 1.2, .temperature = -0.16 }, .tints = .{ .iris = true }, .stylize = .{ .mode = "sketch", .strength = 0.5 }, .voice = .{ .pitch = 1.05, .formant = 1.1, .robot = 0.5 } },
    .{ .name = "scifi-explorer", .sculpt = &.{ .{ "cheekbone_width", 0.2 }, .{ "jaw_angle", 0.15 }, .{ "brow_thickness", 0.15 } }, .grade = .{ .contrast = 1.06, .temperature = -0.04 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 0.98, .formant = 1.0, .robot = 0.15 } },
    .{ .name = "scifi-energy", .sculpt = &.{ .{ "face_slim", 0.3 }, .{ "eye_scale", 0.4 }, .{ "cheek_slim_l", 0.25 }, .{ "cheek_slim_r", 0.25 } }, .grade = .{ .exposure = 0.14, .saturation = 1.3, .contrast = 1.1 }, .tints = .{ .iris = true }, .stylize = .{ .mode = "sketch", .strength = 0.4 }, .voice = .{ .pitch = 1.12, .formant = 1.2, .robot = 0.4 } },
    .{ .name = "comedy-bigmouth", .sculpt = &.{ .{ "lip_size", 0.8 }, .{ "lip_width", 0.6 }, .{ "mouth_corner", 0.4 }, .{ "chin_length", 0.2 } }, .grade = .{ .saturation = 1.12 }, .tints = .{ .lips = true, .teeth = true }, .voice = .{ .pitch = 1.3, .formant = 1.3 } },
    .{ .name = "comedy-tinyhead", .sculpt = &.{ .{ "face_scale", -0.6 }, .{ "forehead_size", -0.4 }, .{ "eye_scale", -0.2 } }, .grade = .{ .saturation = 1.05 }, .tints = .{ .hair = true }, .voice = .{ .pitch = 1.48, .formant = 1.4 }, .body = &.{ .{ "head_size", -0.5 }, .{ "shoulder_width", 0.2 } } },
    .{ .name = "comedy-elastic", .sculpt = &.{ .{ "face_length", 0.6 }, .{ "jaw_height", 0.4 }, .{ "nose_length", 0.35 }, .{ "eye_distance", -0.2 } }, .grade = .{ .contrast = 1.1, .saturation = 1.08 }, .tints = .{ .iris = true }, .voice = .{ .pitch = 0.86, .formant = 1.22 } },
    .{ .name = "minotaur", .sculpt = &.{ .{ "jaw_width", 0.5 }, .{ "nose_width", 0.5 }, .{ "nose_tip_size", 0.45 }, .{ "brow_thickness", 0.5 }, .{ "forehead_width", 0.3 }, .{ "chin_forward", 0.3 } }, .grade = .{ .contrast = 1.12, .saturation = 0.98 }, .tints = .{ .teeth = true }, .voice = .{ .pitch = 0.66, .formant = 0.78 }, .worn = &.{ worn_horns, worn_top_ears }, .body = &.{ .{ "shoulder_width", 0.4 }, .{ "chest_size", 0.3 } } },
    .{ .name = "gorgon", .sculpt = &.{ .{ "eye_scale", 0.35 }, .{ "eye_tilt", 0.35 }, .{ "cheekbone_height", 0.3 }, .{ "lip_width", 0.2 }, .{ "jaw_slim", 0.25 } }, .grade = .{ .saturation = 1.1, .temperature = -0.06 }, .tints = .{ .iris = true, .lips = true }, .voice = .{ .pitch = 1.08, .formant = 1.06 }, .worn = &.{worn_crest} },
    .{ .name = "ember", .sculpt = &.{ .{ "brow_peak", 0.35 }, .{ "cheek_slim_l", 0.25 }, .{ "cheek_slim_r", 0.25 }, .{ "eye_tilt", 0.25 } }, .grade = .{ .exposure = 0.08, .saturation = 1.25, .temperature = 0.2, .contrast = 1.14 }, .tints = .{ .hair = true, .iris = true }, .voice = .{ .pitch = 0.96, .formant = 1.04, .robot = 0.2 }, .worn = &.{worn_crest} },
    .{ .name = "frostborn", .sculpt = &.{ .{ "cheekbone_height", 0.35 }, .{ "face_slim", 0.25 }, .{ "brow_height_l", 0.2 }, .{ "brow_height_r", 0.2 } }, .grade = .{ .exposure = 0.06, .saturation = 0.9, .temperature = -0.24 }, .tints = .{ .hair = true, .iris = true }, .voice = .{ .pitch = 1.1, .formant = 1.08 }, .worn = &.{worn_horns} },
    .{ .name = "stonekin", .sculpt = &.{ .{ "jaw_width", 0.45 }, .{ "forehead_width", 0.35 }, .{ "nose_scale", 0.3 }, .{ "chin_width", 0.35 }, .{ "brow_thickness", 0.4 } }, .grade = .{ .saturation = 0.72, .contrast = 1.16 }, .tints = .{}, .voice = .{ .pitch = 0.6, .formant = 0.74, .robot = 0.15 }, .body = &.{ .{ "shoulder_width", 0.45 }, .{ "chest_size", 0.35 } } },
    .{ .name = "stormcaller", .sculpt = &.{ .{ "brow_tilt", 0.35 }, .{ "eye_scale", 0.3 }, .{ "cheekbone_width", 0.25 } }, .grade = .{ .contrast = 1.2, .saturation = 1.05, .temperature = -0.12 }, .tints = .{ .hair = true, .iris = true }, .voice = .{ .pitch = 1.02, .formant = 1.05, .robot = 0.3 }, .worn = &.{worn_crest} },
    .{ .name = "plantfolk", .sculpt = &.{ .{ "face_v_shape", 0.25 }, .{ "eye_distance", 0.2 }, .{ "nose_scale", -0.2 }, .{ "chin_point", 0.25 } }, .grade = .{ .saturation = 1.12, .temperature = -0.04 }, .tints = .{ .hair = true, .iris = true }, .voice = .{ .pitch = 1.14, .formant = 1.1 }, .worn = &.{ worn_crest, worn_ears } },
    .{ .name = "insectfolk", .sculpt = &.{ .{ "eye_scale", 0.5 }, .{ "eye_distance", 0.35 }, .{ "jaw_slim", 0.4 }, .{ "nose_scale", -0.45 }, .{ "chin_size", -0.3 } }, .grade = .{ .saturation = 1.08, .contrast = 1.1 }, .tints = .{ .iris = true }, .voice = .{ .pitch = 1.2, .formant = 1.25, .robot = 0.4 }, .worn = &.{worn_antennae} },
    .{ .name = "celestial", .sculpt = &.{ .{ "face_symmetry", 0.85 }, .{ "cheekbone_height", 0.25 }, .{ "brow_height_l", 0.2 }, .{ "brow_height_r", 0.2 }, .{ "eye_scale", 0.2 } }, .grade = .{ .exposure = 0.14, .saturation = 1.1 }, .tints = .{ .hair = true, .iris = true, .lips = true }, .voice = .{ .pitch = 1.16, .formant = 1.12 }, .worn = &.{worn_crest} },
    .{ .name = "revenant", .sculpt = &.{ .{ "cheek_slim_l", 0.45 }, .{ "cheek_slim_r", 0.45 }, .{ "eye_lower", 0.3 }, .{ "brow_tilt", 0.3 }, .{ "lip_size", -0.25 }, .{ "temple_width", -0.25 } }, .grade = .{ .saturation = 0.7, .contrast = 1.18, .temperature = -0.1 }, .tints = .{ .iris = true, .teeth = true }, .voice = .{ .pitch = 0.82, .formant = 0.88, .robot = 0.25 }, .age = .{ .folds = 0.5, .crows = 0.5, .brow = 0.45, .slack = 0.45 } },
};

const characters = [_]Character{
    .{ .id = "elf-woodland", .name = "Woodland Elf", .family = 0, .skin = .{ 0.78, 0.72, 0.60 }, .mark = .{ 0.42, 0.55, 0.35 }, .iris = .{ 0.35, 0.62, 0.40 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "elf-high", .name = "High Elf", .family = 0, .skin = .{ 0.88, 0.84, 0.78 }, .mark = .{ 0.70, 0.68, 0.80 }, .iris = .{ 0.55, 0.70, 0.85 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "elf-winter", .name = "Winter Elf", .family = 0, .skin = .{ 0.90, 0.90, 0.92 }, .mark = .{ 0.72, 0.82, 0.90 }, .iris = .{ 0.70, 0.85, 0.92 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "elf-blood", .name = "Blood Elf", .family = 0, .skin = .{ 0.80, 0.70, 0.66 }, .mark = .{ 0.55, 0.18, 0.18 }, .iris = .{ 0.60, 0.12, 0.16 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "elf-shadow", .name = "Shadow Elf", .family = 0, .skin = .{ 0.42, 0.40, 0.46 }, .mark = .{ 0.22, 0.20, 0.30 }, .iris = .{ 0.55, 0.40, 0.75 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "elf-sun", .name = "Sun Elf", .family = 0, .skin = .{ 0.86, 0.74, 0.56 }, .mark = .{ 0.85, 0.65, 0.25 }, .iris = .{ 0.75, 0.60, 0.20 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "elf-sea", .name = "Sea Elf", .family = 0, .skin = .{ 0.72, 0.80, 0.80 }, .mark = .{ 0.30, 0.60, 0.62 }, .iris = .{ 0.25, 0.65, 0.68 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "elf-wild", .name = "Wild Elf", .family = 0, .skin = .{ 0.74, 0.66, 0.52 }, .mark = .{ 0.40, 0.34, 0.22 }, .iris = .{ 0.45, 0.52, 0.28 }, .hair = .{ 0.72, 0.66, 0.50 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "goblin-swamp", .name = "Swamp Goblin", .family = 1, .skin = .{ 0.44, 0.58, 0.32 }, .mark = .{ 0.28, 0.40, 0.20 }, .iris = .{ 0.80, 0.72, 0.25 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .warts, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "goblin-cave", .name = "Cave Goblin", .family = 1, .skin = .{ 0.46, 0.50, 0.42 }, .mark = .{ 0.30, 0.32, 0.26 }, .iris = .{ 0.85, 0.60, 0.20 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .warts, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "goblin-market", .name = "Market Goblin", .family = 1, .skin = .{ 0.56, 0.62, 0.34 }, .mark = .{ 0.36, 0.42, 0.18 }, .iris = .{ 0.72, 0.66, 0.22 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "goblin-tinker", .name = "Tinker Goblin", .family = 1, .skin = .{ 0.50, 0.56, 0.38 }, .mark = .{ 0.34, 0.30, 0.22 }, .iris = .{ 0.60, 0.70, 0.30 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "goblin-ash", .name = "Ash Goblin", .family = 1, .skin = .{ 0.40, 0.42, 0.38 }, .mark = .{ 0.24, 0.24, 0.22 }, .iris = .{ 0.78, 0.44, 0.18 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "goblin-bog", .name = "Bog Goblin", .family = 1, .skin = .{ 0.38, 0.52, 0.36 }, .mark = .{ 0.22, 0.34, 0.22 }, .iris = .{ 0.66, 0.72, 0.26 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "goblin-night", .name = "Night Goblin", .family = 1, .skin = .{ 0.32, 0.40, 0.30 }, .mark = .{ 0.18, 0.24, 0.18 }, .iris = .{ 0.80, 0.60, 0.18 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "goblin-royal", .name = "Royal Goblin", .family = 1, .skin = .{ 0.52, 0.64, 0.36 }, .mark = .{ 0.42, 0.34, 0.52 }, .iris = .{ 0.76, 0.70, 0.26 }, .hair = .{ 0.24, 0.22, 0.18 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "orc-warchief", .name = "Warchief Orc", .family = 2, .skin = .{ 0.40, 0.52, 0.40 }, .mark = .{ 0.24, 0.30, 0.24 }, .iris = .{ 0.76, 0.52, 0.20 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .warts, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "orc-hunter", .name = "Hunter Orc", .family = 2, .skin = .{ 0.46, 0.54, 0.42 }, .mark = .{ 0.30, 0.26, 0.20 }, .iris = .{ 0.70, 0.60, 0.24 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "orc-shaman", .name = "Shaman Orc", .family = 2, .skin = .{ 0.44, 0.50, 0.46 }, .mark = .{ 0.52, 0.36, 0.62 }, .iris = .{ 0.60, 0.50, 0.78 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "orc-grey", .name = "Grey Orc", .family = 2, .skin = .{ 0.48, 0.48, 0.48 }, .mark = .{ 0.28, 0.28, 0.30 }, .iris = .{ 0.68, 0.66, 0.60 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "orc-blood", .name = "Blood Orc", .family = 2, .skin = .{ 0.52, 0.40, 0.38 }, .mark = .{ 0.46, 0.16, 0.16 }, .iris = .{ 0.72, 0.24, 0.20 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "orc-iron", .name = "Iron Orc", .family = 2, .skin = .{ 0.42, 0.46, 0.50 }, .mark = .{ 0.30, 0.34, 0.38 }, .iris = .{ 0.62, 0.66, 0.72 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "orc-frost", .name = "Frost Orc", .family = 2, .skin = .{ 0.56, 0.64, 0.68 }, .mark = .{ 0.38, 0.48, 0.56 }, .iris = .{ 0.70, 0.84, 0.90 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "orc-ember", .name = "Ember Orc", .family = 2, .skin = .{ 0.50, 0.42, 0.34 }, .mark = .{ 0.60, 0.28, 0.12 }, .iris = .{ 0.86, 0.42, 0.14 }, .hair = .{ 0.26, 0.24, 0.20 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "vampire-noble", .name = "Noble Vampire", .family = 3, .skin = .{ 0.90, 0.88, 0.88 }, .mark = .{ 0.42, 0.16, 0.20 }, .iris = .{ 0.62, 0.14, 0.18 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "vampire-nosferatu", .name = "Nosferatu Vampire", .family = 3, .skin = .{ 0.74, 0.76, 0.72 }, .mark = .{ 0.32, 0.30, 0.28 }, .iris = .{ 0.52, 0.42, 0.30 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "vampire-fledgling", .name = "Fledgling Vampire", .family = 3, .skin = .{ 0.88, 0.84, 0.82 }, .mark = .{ 0.46, 0.22, 0.26 }, .iris = .{ 0.54, 0.24, 0.28 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "vampire-ancient", .name = "Ancient Vampire", .family = 3, .skin = .{ 0.80, 0.78, 0.80 }, .mark = .{ 0.28, 0.18, 0.24 }, .iris = .{ 0.70, 0.16, 0.20 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "vampire-crimson", .name = "Crimson Vampire", .family = 3, .skin = .{ 0.86, 0.80, 0.80 }, .mark = .{ 0.58, 0.12, 0.16 }, .iris = .{ 0.76, 0.10, 0.14 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "vampire-moon", .name = "Moon Vampire", .family = 3, .skin = .{ 0.92, 0.92, 0.94 }, .mark = .{ 0.46, 0.46, 0.60 }, .iris = .{ 0.62, 0.66, 0.84 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "vampire-dusk", .name = "Dusk Vampire", .family = 3, .skin = .{ 0.72, 0.70, 0.74 }, .mark = .{ 0.36, 0.26, 0.40 }, .iris = .{ 0.58, 0.30, 0.60 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "vampire-hunter", .name = "Hunter Vampire", .family = 3, .skin = .{ 0.84, 0.80, 0.78 }, .mark = .{ 0.30, 0.24, 0.22 }, .iris = .{ 0.44, 0.36, 0.26 }, .hair = .{ 0.12, 0.10, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "werewolf-full-moon", .name = "Full Moon Werewolf", .family = 4, .skin = .{ 0.56, 0.48, 0.40 }, .mark = .{ 0.34, 0.28, 0.22 }, .iris = .{ 0.84, 0.70, 0.22 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "werewolf-timber", .name = "Timber Werewolf", .family = 4, .skin = .{ 0.50, 0.44, 0.38 }, .mark = .{ 0.30, 0.26, 0.20 }, .iris = .{ 0.72, 0.60, 0.24 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "werewolf-black", .name = "Black Werewolf", .family = 4, .skin = .{ 0.30, 0.28, 0.28 }, .mark = .{ 0.18, 0.16, 0.16 }, .iris = .{ 0.80, 0.64, 0.20 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "werewolf-white", .name = "White Werewolf", .family = 4, .skin = .{ 0.86, 0.84, 0.82 }, .mark = .{ 0.62, 0.60, 0.58 }, .iris = .{ 0.70, 0.78, 0.86 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "werewolf-red", .name = "Red Werewolf", .family = 4, .skin = .{ 0.58, 0.38, 0.30 }, .mark = .{ 0.40, 0.20, 0.14 }, .iris = .{ 0.82, 0.52, 0.18 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "werewolf-grey", .name = "Grey Werewolf", .family = 4, .skin = .{ 0.60, 0.58, 0.56 }, .mark = .{ 0.38, 0.38, 0.38 }, .iris = .{ 0.72, 0.72, 0.68 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "werewolf-dire", .name = "Dire Werewolf", .family = 4, .skin = .{ 0.44, 0.40, 0.36 }, .mark = .{ 0.24, 0.22, 0.20 }, .iris = .{ 0.86, 0.38, 0.16 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "werewolf-cub", .name = "Cub Werewolf", .family = 4, .skin = .{ 0.66, 0.56, 0.46 }, .mark = .{ 0.44, 0.36, 0.28 }, .iris = .{ 0.70, 0.62, 0.30 }, .hair = .{ 0.32, 0.26, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "alien-grey", .name = "Grey Alien", .family = 5, .skin = .{ 0.72, 0.76, 0.74 }, .mark = .{ 0.52, 0.58, 0.58 }, .iris = .{ 0.08, 0.08, 0.10 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "alien-green", .name = "Green Alien", .family = 5, .skin = .{ 0.56, 0.74, 0.52 }, .mark = .{ 0.36, 0.54, 0.34 }, .iris = .{ 0.10, 0.12, 0.10 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "alien-insectoid", .name = "Insectoid Alien", .family = 5, .skin = .{ 0.46, 0.52, 0.40 }, .mark = .{ 0.26, 0.32, 0.22 }, .iris = .{ 0.70, 0.78, 0.20 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "alien-aquatic", .name = "Aquatic Alien", .family = 5, .skin = .{ 0.52, 0.70, 0.78 }, .mark = .{ 0.30, 0.50, 0.60 }, .iris = .{ 0.24, 0.62, 0.74 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "alien-crystal", .name = "Crystal Alien", .family = 5, .skin = .{ 0.84, 0.88, 0.94 }, .mark = .{ 0.62, 0.72, 0.88 }, .iris = .{ 0.70, 0.86, 0.96 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "alien-void", .name = "Void Alien", .family = 5, .skin = .{ 0.26, 0.26, 0.34 }, .mark = .{ 0.14, 0.14, 0.22 }, .iris = .{ 0.60, 0.34, 0.84 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "alien-solar", .name = "Solar Alien", .family = 5, .skin = .{ 0.88, 0.76, 0.52 }, .mark = .{ 0.76, 0.56, 0.22 }, .iris = .{ 0.92, 0.70, 0.22 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "alien-hive", .name = "Hive Alien", .family = 5, .skin = .{ 0.60, 0.54, 0.44 }, .mark = .{ 0.40, 0.34, 0.24 }, .iris = .{ 0.80, 0.66, 0.18 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "robot-chrome", .name = "Chrome Robot", .family = 6, .skin = .{ 0.78, 0.80, 0.84 }, .mark = .{ 0.54, 0.58, 0.64 }, .iris = .{ 0.40, 0.70, 0.90 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "robot-brass", .name = "Brass Robot", .family = 6, .skin = .{ 0.74, 0.62, 0.38 }, .mark = .{ 0.52, 0.42, 0.22 }, .iris = .{ 0.86, 0.66, 0.26 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "robot-matte", .name = "Matte Robot", .family = 6, .skin = .{ 0.36, 0.38, 0.40 }, .mark = .{ 0.22, 0.24, 0.26 }, .iris = .{ 0.90, 0.30, 0.26 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "robot-porcelain", .name = "Porcelain Robot", .family = 6, .skin = .{ 0.92, 0.90, 0.88 }, .mark = .{ 0.70, 0.70, 0.72 }, .iris = .{ 0.36, 0.64, 0.86 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "robot-sentinel", .name = "Sentinel Robot", .family = 6, .skin = .{ 0.44, 0.48, 0.52 }, .mark = .{ 0.28, 0.32, 0.36 }, .iris = .{ 0.92, 0.42, 0.16 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "robot-companion", .name = "Companion Robot", .family = 6, .skin = .{ 0.86, 0.84, 0.90 }, .mark = .{ 0.64, 0.62, 0.74 }, .iris = .{ 0.56, 0.80, 0.92 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "robot-rust", .name = "Rust Robot", .family = 6, .skin = .{ 0.58, 0.40, 0.30 }, .mark = .{ 0.40, 0.24, 0.16 }, .iris = .{ 0.80, 0.50, 0.20 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "robot-prototype", .name = "Prototype Robot", .family = 6, .skin = .{ 0.66, 0.68, 0.70 }, .mark = .{ 0.42, 0.46, 0.50 }, .iris = .{ 0.30, 0.88, 0.70 }, .hair = .{ 0.40, 0.42, 0.46 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "fairy-meadow", .name = "Meadow Fairy", .family = 7, .skin = .{ 0.90, 0.84, 0.76 }, .mark = .{ 0.62, 0.78, 0.48 }, .iris = .{ 0.42, 0.74, 0.46 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "fairy-frost", .name = "Frost Fairy", .family = 7, .skin = .{ 0.92, 0.92, 0.96 }, .mark = .{ 0.70, 0.84, 0.94 }, .iris = .{ 0.66, 0.86, 0.94 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "fairy-dusk", .name = "Dusk Fairy", .family = 7, .skin = .{ 0.78, 0.72, 0.82 }, .mark = .{ 0.52, 0.42, 0.68 }, .iris = .{ 0.56, 0.40, 0.80 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "fairy-ember", .name = "Ember Fairy", .family = 7, .skin = .{ 0.90, 0.78, 0.68 }, .mark = .{ 0.86, 0.50, 0.22 }, .iris = .{ 0.88, 0.48, 0.18 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "fairy-petal", .name = "Petal Fairy", .family = 7, .skin = .{ 0.94, 0.84, 0.86 }, .mark = .{ 0.86, 0.56, 0.68 }, .iris = .{ 0.84, 0.50, 0.64 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "fairy-moss", .name = "Moss Fairy", .family = 7, .skin = .{ 0.82, 0.82, 0.70 }, .mark = .{ 0.46, 0.58, 0.34 }, .iris = .{ 0.44, 0.62, 0.36 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "fairy-tide", .name = "Tide Fairy", .family = 7, .skin = .{ 0.84, 0.90, 0.92 }, .mark = .{ 0.44, 0.70, 0.78 }, .iris = .{ 0.36, 0.72, 0.82 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "fairy-star", .name = "Star Fairy", .family = 7, .skin = .{ 0.90, 0.88, 0.94 }, .mark = .{ 0.74, 0.72, 0.90 }, .iris = .{ 0.78, 0.78, 0.96 }, .hair = .{ 0.86, 0.72, 0.82 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "demon-crimson", .name = "Crimson Demon", .family = 8, .skin = .{ 0.62, 0.24, 0.22 }, .mark = .{ 0.40, 0.12, 0.12 }, .iris = .{ 0.94, 0.52, 0.16 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "demon-abyss", .name = "Abyss Demon", .family = 8, .skin = .{ 0.26, 0.24, 0.32 }, .mark = .{ 0.14, 0.12, 0.20 }, .iris = .{ 0.72, 0.24, 0.68 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "demon-ember", .name = "Ember Demon", .family = 8, .skin = .{ 0.54, 0.30, 0.22 }, .mark = .{ 0.72, 0.32, 0.10 }, .iris = .{ 0.96, 0.56, 0.12 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "demon-ash", .name = "Ash Demon", .family = 8, .skin = .{ 0.40, 0.38, 0.38 }, .mark = .{ 0.22, 0.20, 0.20 }, .iris = .{ 0.88, 0.36, 0.14 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "demon-ice", .name = "Ice Demon", .family = 8, .skin = .{ 0.62, 0.70, 0.78 }, .mark = .{ 0.36, 0.48, 0.60 }, .iris = .{ 0.60, 0.84, 0.96 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "demon-gilded", .name = "Gilded Demon", .family = 8, .skin = .{ 0.60, 0.46, 0.26 }, .mark = .{ 0.82, 0.64, 0.22 }, .iris = .{ 0.92, 0.74, 0.24 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "demon-plague", .name = "Plague Demon", .family = 8, .skin = .{ 0.46, 0.52, 0.34 }, .mark = .{ 0.28, 0.36, 0.18 }, .iris = .{ 0.76, 0.84, 0.22 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "demon-void", .name = "Void Demon", .family = 8, .skin = .{ 0.22, 0.22, 0.26 }, .mark = .{ 0.12, 0.12, 0.16 }, .iris = .{ 0.56, 0.26, 0.86 }, .hair = .{ 0.20, 0.14, 0.14 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "zombie-fresh", .name = "Fresh Zombie", .family = 9, .skin = .{ 0.66, 0.66, 0.58 }, .mark = .{ 0.44, 0.40, 0.34 }, .iris = .{ 0.58, 0.58, 0.52 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "zombie-rotten", .name = "Rotten Zombie", .family = 9, .skin = .{ 0.52, 0.58, 0.44 }, .mark = .{ 0.32, 0.38, 0.26 }, .iris = .{ 0.48, 0.52, 0.40 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "zombie-drowned", .name = "Drowned Zombie", .family = 9, .skin = .{ 0.56, 0.64, 0.66 }, .mark = .{ 0.34, 0.44, 0.48 }, .iris = .{ 0.46, 0.58, 0.62 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "zombie-burned", .name = "Burned Zombie", .family = 9, .skin = .{ 0.44, 0.38, 0.34 }, .mark = .{ 0.26, 0.20, 0.18 }, .iris = .{ 0.52, 0.42, 0.36 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "zombie-frozen", .name = "Frozen Zombie", .family = 9, .skin = .{ 0.74, 0.80, 0.84 }, .mark = .{ 0.50, 0.60, 0.68 }, .iris = .{ 0.62, 0.74, 0.82 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "zombie-ancient", .name = "Ancient Zombie", .family = 9, .skin = .{ 0.60, 0.56, 0.46 }, .mark = .{ 0.38, 0.34, 0.26 }, .iris = .{ 0.50, 0.46, 0.38 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "zombie-plague", .name = "Plague Zombie", .family = 9, .skin = .{ 0.58, 0.62, 0.42 }, .mark = .{ 0.34, 0.40, 0.22 }, .iris = .{ 0.60, 0.66, 0.34 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .warts, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "zombie-hungry", .name = "Hungry Zombie", .family = 9, .skin = .{ 0.62, 0.58, 0.52 }, .mark = .{ 0.40, 0.30, 0.28 }, .iris = .{ 0.70, 0.30, 0.26 }, .hair = .{ 0.34, 0.32, 0.28 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "merfolk-coral", .name = "Coral Merfolk", .family = 10, .skin = .{ 0.78, 0.68, 0.66 }, .mark = .{ 0.84, 0.46, 0.46 }, .iris = .{ 0.42, 0.70, 0.74 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "merfolk-deep", .name = "Deep Merfolk", .family = 10, .skin = .{ 0.44, 0.54, 0.62 }, .mark = .{ 0.26, 0.36, 0.46 }, .iris = .{ 0.30, 0.60, 0.78 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "merfolk-reef", .name = "Reef Merfolk", .family = 10, .skin = .{ 0.66, 0.76, 0.70 }, .mark = .{ 0.40, 0.66, 0.56 }, .iris = .{ 0.36, 0.74, 0.66 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "merfolk-pearl", .name = "Pearl Merfolk", .family = 10, .skin = .{ 0.90, 0.88, 0.86 }, .mark = .{ 0.72, 0.76, 0.80 }, .iris = .{ 0.66, 0.80, 0.86 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "merfolk-kelp", .name = "Kelp Merfolk", .family = 10, .skin = .{ 0.56, 0.66, 0.48 }, .mark = .{ 0.32, 0.46, 0.28 }, .iris = .{ 0.40, 0.66, 0.44 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "merfolk-storm", .name = "Storm Merfolk", .family = 10, .skin = .{ 0.58, 0.62, 0.68 }, .mark = .{ 0.36, 0.42, 0.52 }, .iris = .{ 0.52, 0.66, 0.84 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "merfolk-siren", .name = "Siren Merfolk", .family = 10, .skin = .{ 0.80, 0.74, 0.78 }, .mark = .{ 0.62, 0.38, 0.60 }, .iris = .{ 0.58, 0.44, 0.80 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "merfolk-abyssal", .name = "Abyssal Merfolk", .family = 10, .skin = .{ 0.34, 0.40, 0.50 }, .mark = .{ 0.20, 0.26, 0.36 }, .iris = .{ 0.30, 0.84, 0.86 }, .hair = .{ 0.30, 0.60, 0.62 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "dragonkin-ember", .name = "Ember Dragonkin", .family = 11, .skin = .{ 0.62, 0.34, 0.26 }, .mark = .{ 0.76, 0.36, 0.14 }, .iris = .{ 0.92, 0.62, 0.16 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "dragonkin-jade", .name = "Jade Dragonkin", .family = 11, .skin = .{ 0.44, 0.62, 0.48 }, .mark = .{ 0.26, 0.44, 0.32 }, .iris = .{ 0.40, 0.80, 0.52 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "dragonkin-storm", .name = "Storm Dragonkin", .family = 11, .skin = .{ 0.52, 0.58, 0.66 }, .mark = .{ 0.32, 0.38, 0.50 }, .iris = .{ 0.56, 0.70, 0.92 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "dragonkin-bone", .name = "Bone Dragonkin", .family = 11, .skin = .{ 0.84, 0.80, 0.72 }, .mark = .{ 0.62, 0.58, 0.50 }, .iris = .{ 0.70, 0.64, 0.52 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "dragonkin-obsidian", .name = "Obsidian Dragonkin", .family = 11, .skin = .{ 0.28, 0.28, 0.32 }, .mark = .{ 0.16, 0.16, 0.20 }, .iris = .{ 0.80, 0.36, 0.18 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "dragonkin-gold", .name = "Gold Dragonkin", .family = 11, .skin = .{ 0.76, 0.62, 0.34 }, .mark = .{ 0.84, 0.66, 0.24 }, .iris = .{ 0.92, 0.76, 0.26 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "dragonkin-frost", .name = "Frost Dragonkin", .family = 11, .skin = .{ 0.72, 0.80, 0.86 }, .mark = .{ 0.48, 0.62, 0.74 }, .iris = .{ 0.64, 0.84, 0.94 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "dragonkin-verdant", .name = "Verdant Dragonkin", .family = 11, .skin = .{ 0.50, 0.60, 0.38 }, .mark = .{ 0.30, 0.42, 0.22 }, .iris = .{ 0.52, 0.76, 0.34 }, .hair = .{ 0.28, 0.26, 0.24 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "angel-dawn", .name = "Dawn Angel", .family = 12, .skin = .{ 0.92, 0.86, 0.80 }, .mark = .{ 0.88, 0.74, 0.52 }, .iris = .{ 0.70, 0.78, 0.88 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "angel-seraph", .name = "Seraph Angel", .family = 12, .skin = .{ 0.94, 0.90, 0.84 }, .mark = .{ 0.92, 0.80, 0.46 }, .iris = .{ 0.84, 0.82, 0.60 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "angel-marble", .name = "Marble Angel", .family = 12, .skin = .{ 0.92, 0.92, 0.92 }, .mark = .{ 0.74, 0.76, 0.80 }, .iris = .{ 0.66, 0.72, 0.82 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "angel-sentinel", .name = "Sentinel Angel", .family = 12, .skin = .{ 0.86, 0.84, 0.82 }, .mark = .{ 0.66, 0.68, 0.74 }, .iris = .{ 0.54, 0.68, 0.86 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "angel-mercy", .name = "Mercy Angel", .family = 12, .skin = .{ 0.94, 0.88, 0.88 }, .mark = .{ 0.86, 0.66, 0.70 }, .iris = .{ 0.74, 0.74, 0.88 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "angel-storm", .name = "Storm Angel", .family = 12, .skin = .{ 0.84, 0.86, 0.90 }, .mark = .{ 0.60, 0.68, 0.82 }, .iris = .{ 0.60, 0.76, 0.94 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "angel-fallen", .name = "Fallen Angel", .family = 12, .skin = .{ 0.76, 0.72, 0.72 }, .mark = .{ 0.44, 0.36, 0.40 }, .iris = .{ 0.62, 0.38, 0.46 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "angel-choir", .name = "Choir Angel", .family = 12, .skin = .{ 0.90, 0.88, 0.84 }, .mark = .{ 0.80, 0.74, 0.56 }, .iris = .{ 0.78, 0.78, 0.70 }, .hair = .{ 0.88, 0.84, 0.70 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "troll-mountain", .name = "Mountain Troll", .family = 13, .skin = .{ 0.52, 0.54, 0.50 }, .mark = .{ 0.32, 0.34, 0.30 }, .iris = .{ 0.66, 0.62, 0.44 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "troll-forest", .name = "Forest Troll", .family = 13, .skin = .{ 0.46, 0.56, 0.40 }, .mark = .{ 0.28, 0.36, 0.22 }, .iris = .{ 0.58, 0.66, 0.34 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "troll-river", .name = "River Troll", .family = 13, .skin = .{ 0.48, 0.56, 0.58 }, .mark = .{ 0.28, 0.36, 0.40 }, .iris = .{ 0.50, 0.68, 0.70 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "troll-cave", .name = "Cave Troll", .family = 13, .skin = .{ 0.42, 0.42, 0.44 }, .mark = .{ 0.24, 0.24, 0.26 }, .iris = .{ 0.60, 0.56, 0.46 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "troll-snow", .name = "Snow Troll", .family = 13, .skin = .{ 0.74, 0.78, 0.80 }, .mark = .{ 0.50, 0.56, 0.60 }, .iris = .{ 0.68, 0.78, 0.84 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "troll-bridge", .name = "Bridge Troll", .family = 13, .skin = .{ 0.50, 0.48, 0.42 }, .mark = .{ 0.30, 0.28, 0.24 }, .iris = .{ 0.62, 0.58, 0.40 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .warts, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "troll-stone", .name = "Stone Troll", .family = 13, .skin = .{ 0.56, 0.56, 0.54 }, .mark = .{ 0.36, 0.36, 0.34 }, .iris = .{ 0.58, 0.58, 0.56 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "troll-ember", .name = "Ember Troll", .family = 13, .skin = .{ 0.54, 0.44, 0.38 }, .mark = .{ 0.62, 0.30, 0.14 }, .iris = .{ 0.84, 0.46, 0.16 }, .hair = .{ 0.30, 0.32, 0.26 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "yeti-snowfield", .name = "Snowfield Yeti", .family = 14, .skin = .{ 0.90, 0.92, 0.94 }, .mark = .{ 0.70, 0.78, 0.86 }, .iris = .{ 0.64, 0.80, 0.92 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "yeti-glacier", .name = "Glacier Yeti", .family = 14, .skin = .{ 0.84, 0.90, 0.94 }, .mark = .{ 0.60, 0.74, 0.86 }, .iris = .{ 0.56, 0.80, 0.94 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "yeti-highland", .name = "Highland Yeti", .family = 14, .skin = .{ 0.80, 0.80, 0.78 }, .mark = .{ 0.58, 0.58, 0.56 }, .iris = .{ 0.66, 0.70, 0.72 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "yeti-night", .name = "Night Yeti", .family = 14, .skin = .{ 0.56, 0.60, 0.66 }, .mark = .{ 0.34, 0.38, 0.46 }, .iris = .{ 0.60, 0.74, 0.88 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "yeti-elder", .name = "Elder Yeti", .family = 14, .skin = .{ 0.86, 0.86, 0.84 }, .mark = .{ 0.64, 0.64, 0.62 }, .iris = .{ 0.70, 0.72, 0.70 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "yeti-storm", .name = "Storm Yeti", .family = 14, .skin = .{ 0.72, 0.76, 0.82 }, .mark = .{ 0.48, 0.56, 0.66 }, .iris = .{ 0.58, 0.72, 0.88 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "yeti-ash", .name = "Ash Yeti", .family = 14, .skin = .{ 0.66, 0.66, 0.64 }, .mark = .{ 0.42, 0.42, 0.40 }, .iris = .{ 0.62, 0.60, 0.56 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "yeti-cub", .name = "Cub Yeti", .family = 14, .skin = .{ 0.92, 0.90, 0.88 }, .mark = .{ 0.74, 0.72, 0.70 }, .iris = .{ 0.70, 0.76, 0.80 }, .hair = .{ 0.88, 0.90, 0.92 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "spirit-wisp", .name = "Wisp Spirit", .family = 15, .skin = .{ 0.84, 0.90, 0.92 }, .mark = .{ 0.62, 0.80, 0.88 }, .iris = .{ 0.70, 0.88, 0.94 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "spirit-ancestor", .name = "Ancestor Spirit", .family = 15, .skin = .{ 0.78, 0.80, 0.86 }, .mark = .{ 0.56, 0.60, 0.74 }, .iris = .{ 0.66, 0.70, 0.88 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "spirit-flame", .name = "Flame Spirit", .family = 15, .skin = .{ 0.88, 0.78, 0.70 }, .mark = .{ 0.86, 0.52, 0.24 }, .iris = .{ 0.92, 0.60, 0.20 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "spirit-forest", .name = "Forest Spirit", .family = 15, .skin = .{ 0.76, 0.84, 0.76 }, .mark = .{ 0.48, 0.66, 0.46 }, .iris = .{ 0.52, 0.76, 0.52 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "spirit-tide", .name = "Tide Spirit", .family = 15, .skin = .{ 0.76, 0.86, 0.90 }, .mark = .{ 0.46, 0.70, 0.80 }, .iris = .{ 0.44, 0.76, 0.86 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "spirit-ash", .name = "Ash Spirit", .family = 15, .skin = .{ 0.70, 0.70, 0.72 }, .mark = .{ 0.46, 0.46, 0.48 }, .iris = .{ 0.56, 0.56, 0.60 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "spirit-void", .name = "Void Spirit", .family = 15, .skin = .{ 0.46, 0.44, 0.52 }, .mark = .{ 0.26, 0.24, 0.34 }, .iris = .{ 0.62, 0.32, 0.86 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "spirit-dawn", .name = "Dawn Spirit", .family = 15, .skin = .{ 0.92, 0.88, 0.82 }, .mark = .{ 0.84, 0.72, 0.56 }, .iris = .{ 0.80, 0.78, 0.70 }, .hair = .{ 0.70, 0.76, 0.84 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "cyborg-field", .name = "Field Cyborg", .family = 16, .skin = .{ 0.70, 0.68, 0.66 }, .mark = .{ 0.44, 0.48, 0.52 }, .iris = .{ 0.40, 0.80, 0.88 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "cyborg-medic", .name = "Medic Cyborg", .family = 16, .skin = .{ 0.80, 0.78, 0.78 }, .mark = .{ 0.56, 0.62, 0.68 }, .iris = .{ 0.36, 0.84, 0.70 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "cyborg-courier", .name = "Courier Cyborg", .family = 16, .skin = .{ 0.66, 0.64, 0.62 }, .mark = .{ 0.40, 0.44, 0.50 }, .iris = .{ 0.90, 0.56, 0.20 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "cyborg-diver", .name = "Diver Cyborg", .family = 16, .skin = .{ 0.62, 0.68, 0.72 }, .mark = .{ 0.38, 0.48, 0.56 }, .iris = .{ 0.34, 0.74, 0.90 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "cyborg-miner", .name = "Miner Cyborg", .family = 16, .skin = .{ 0.58, 0.54, 0.50 }, .mark = .{ 0.36, 0.34, 0.30 }, .iris = .{ 0.86, 0.62, 0.22 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "cyborg-pilot", .name = "Pilot Cyborg", .family = 16, .skin = .{ 0.74, 0.72, 0.72 }, .mark = .{ 0.48, 0.52, 0.58 }, .iris = .{ 0.46, 0.72, 0.92 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "cyborg-sentry", .name = "Sentry Cyborg", .family = 16, .skin = .{ 0.52, 0.54, 0.58 }, .mark = .{ 0.32, 0.36, 0.42 }, .iris = .{ 0.92, 0.34, 0.24 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "cyborg-archivist", .name = "Archivist Cyborg", .family = 16, .skin = .{ 0.82, 0.80, 0.80 }, .mark = .{ 0.58, 0.60, 0.66 }, .iris = .{ 0.60, 0.80, 0.90 }, .hair = .{ 0.30, 0.32, 0.36 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "mummy-linen", .name = "Linen Mummy", .family = 17, .skin = .{ 0.78, 0.72, 0.58 }, .mark = .{ 0.56, 0.50, 0.38 }, .iris = .{ 0.52, 0.46, 0.34 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "mummy-pharaoh", .name = "Pharaoh Mummy", .family = 17, .skin = .{ 0.74, 0.66, 0.48 }, .mark = .{ 0.80, 0.64, 0.24 }, .iris = .{ 0.80, 0.66, 0.26 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "mummy-priest", .name = "Priest Mummy", .family = 17, .skin = .{ 0.70, 0.64, 0.50 }, .mark = .{ 0.48, 0.44, 0.56 }, .iris = .{ 0.56, 0.50, 0.66 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "mummy-guard", .name = "Guard Mummy", .family = 17, .skin = .{ 0.68, 0.62, 0.48 }, .mark = .{ 0.44, 0.40, 0.32 }, .iris = .{ 0.62, 0.50, 0.30 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "mummy-scribe", .name = "Scribe Mummy", .family = 17, .skin = .{ 0.76, 0.70, 0.56 }, .mark = .{ 0.52, 0.48, 0.38 }, .iris = .{ 0.58, 0.54, 0.42 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "mummy-bog", .name = "Bog Mummy", .family = 17, .skin = .{ 0.56, 0.54, 0.42 }, .mark = .{ 0.34, 0.34, 0.24 }, .iris = .{ 0.44, 0.46, 0.30 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "mummy-desert", .name = "Desert Mummy", .family = 17, .skin = .{ 0.80, 0.72, 0.54 }, .mark = .{ 0.60, 0.52, 0.34 }, .iris = .{ 0.66, 0.58, 0.36 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "mummy-forgotten", .name = "Forgotten Mummy", .family = 17, .skin = .{ 0.62, 0.58, 0.48 }, .mark = .{ 0.38, 0.36, 0.30 }, .iris = .{ 0.46, 0.44, 0.36 }, .hair = .{ 0.34, 0.30, 0.24 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "witch-hedge", .name = "Hedge Witch", .family = 18, .skin = .{ 0.80, 0.76, 0.70 }, .mark = .{ 0.44, 0.54, 0.34 }, .iris = .{ 0.42, 0.60, 0.38 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "witch-storm", .name = "Storm Witch", .family = 18, .skin = .{ 0.78, 0.78, 0.80 }, .mark = .{ 0.46, 0.52, 0.66 }, .iris = .{ 0.52, 0.62, 0.86 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "witch-ember", .name = "Ember Witch", .family = 18, .skin = .{ 0.82, 0.74, 0.68 }, .mark = .{ 0.76, 0.40, 0.18 }, .iris = .{ 0.86, 0.50, 0.18 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "witch-frost", .name = "Frost Witch", .family = 18, .skin = .{ 0.86, 0.88, 0.92 }, .mark = .{ 0.60, 0.72, 0.84 }, .iris = .{ 0.62, 0.80, 0.92 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "witch-night", .name = "Night Witch", .family = 18, .skin = .{ 0.68, 0.64, 0.70 }, .mark = .{ 0.40, 0.32, 0.50 }, .iris = .{ 0.56, 0.36, 0.76 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "witch-sea", .name = "Sea Witch", .family = 18, .skin = .{ 0.76, 0.80, 0.80 }, .mark = .{ 0.40, 0.62, 0.66 }, .iris = .{ 0.38, 0.70, 0.74 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "witch-bone", .name = "Bone Witch", .family = 18, .skin = .{ 0.84, 0.80, 0.74 }, .mark = .{ 0.60, 0.58, 0.52 }, .iris = .{ 0.64, 0.60, 0.52 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "witch-garden", .name = "Garden Witch", .family = 18, .skin = .{ 0.84, 0.78, 0.74 }, .mark = .{ 0.66, 0.48, 0.62 }, .iris = .{ 0.62, 0.50, 0.70 }, .hair = .{ 0.26, 0.22, 0.28 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "glamour-editorial", .name = "Editorial Glamour", .family = 19, .skin = .{ 0.86, 0.76, 0.70 }, .mark = .{ 0.74, 0.46, 0.46 }, .iris = .{ 0.42, 0.52, 0.66 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.05 }, .{ "cheekbone_width", -0.1 } } },
    .{ .id = "glamour-runway", .name = "Runway Glamour", .family = 19, .skin = .{ 0.80, 0.68, 0.60 }, .mark = .{ 0.70, 0.36, 0.40 }, .iris = .{ 0.40, 0.46, 0.58 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.08 }, .{ "cheekbone_width", -0.05 } } },
    .{ .id = "glamour-bronze", .name = "Bronze Glamour", .family = 19, .skin = .{ 0.78, 0.62, 0.46 }, .mark = .{ 0.72, 0.48, 0.26 }, .iris = .{ 0.46, 0.38, 0.28 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.11 }, .{ "cheekbone_width", 0.0 } } },
    .{ .id = "glamour-porcelain", .name = "Porcelain Glamour", .family = 19, .skin = .{ 0.92, 0.86, 0.84 }, .mark = .{ 0.80, 0.56, 0.58 }, .iris = .{ 0.52, 0.62, 0.74 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheekbone_width", 0.05 } } },
    .{ .id = "glamour-noir", .name = "Noir Glamour", .family = 19, .skin = .{ 0.74, 0.66, 0.62 }, .mark = .{ 0.50, 0.22, 0.26 }, .iris = .{ 0.32, 0.30, 0.32 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.17 }, .{ "cheekbone_width", 0.1 } } },
    .{ .id = "glamour-rose", .name = "Rose Glamour", .family = 19, .skin = .{ 0.90, 0.80, 0.78 }, .mark = .{ 0.84, 0.54, 0.58 }, .iris = .{ 0.54, 0.50, 0.62 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.2 }, .{ "cheekbone_width", 0.15 } } },
    .{ .id = "glamour-gilded", .name = "Gilded Glamour", .family = 19, .skin = .{ 0.84, 0.74, 0.58 }, .mark = .{ 0.84, 0.66, 0.32 }, .iris = .{ 0.58, 0.50, 0.34 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.23 }, .{ "cheekbone_width", 0.2 } } },
    .{ .id = "glamour-midnight", .name = "Midnight Glamour", .family = 19, .skin = .{ 0.70, 0.64, 0.62 }, .mark = .{ 0.46, 0.30, 0.44 }, .iris = .{ 0.40, 0.36, 0.56 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.26 }, .{ "cheekbone_width", 0.25 } } },
    .{ .id = "human-feminine-aurelia", .name = "Aurelia Feminine", .family = 20, .skin = .{ 0.92, 0.80, 0.72 }, .mark = .{ 0.78, 0.56, 0.52 }, .iris = .{ 0.42, 0.56, 0.70 }, .hair = .{ 0.62, 0.48, 0.30 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "human-feminine-amara", .name = "Amara Feminine", .family = 20, .skin = .{ 0.52, 0.36, 0.28 }, .mark = .{ 0.42, 0.26, 0.20 }, .iris = .{ 0.30, 0.22, 0.16 }, .hair = .{ 0.14, 0.10, 0.08 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "human-feminine-sienna", .name = "Sienna Feminine", .family = 20, .skin = .{ 0.74, 0.56, 0.42 }, .mark = .{ 0.62, 0.42, 0.32 }, .iris = .{ 0.34, 0.24, 0.18 }, .hair = .{ 0.26, 0.16, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "human-feminine-freya", .name = "Freya Feminine", .family = 20, .skin = .{ 0.90, 0.84, 0.78 }, .mark = .{ 0.76, 0.60, 0.58 }, .iris = .{ 0.52, 0.64, 0.72 }, .hair = .{ 0.80, 0.70, 0.48 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "human-feminine-nova", .name = "Nova Feminine", .family = 20, .skin = .{ 0.64, 0.48, 0.38 }, .mark = .{ 0.52, 0.34, 0.26 }, .iris = .{ 0.28, 0.20, 0.16 }, .hair = .{ 0.20, 0.14, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "human-feminine-elara", .name = "Elara Feminine", .family = 20, .skin = .{ 0.84, 0.70, 0.60 }, .mark = .{ 0.70, 0.50, 0.44 }, .iris = .{ 0.38, 0.30, 0.22 }, .hair = .{ 0.34, 0.22, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "human-feminine-iris", .name = "Iris Feminine", .family = 20, .skin = .{ 0.78, 0.64, 0.54 }, .mark = .{ 0.64, 0.46, 0.38 }, .iris = .{ 0.44, 0.40, 0.28 }, .hair = .{ 0.22, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "human-feminine-sofia", .name = "Sofia Feminine", .family = 20, .skin = .{ 0.88, 0.76, 0.68 }, .mark = .{ 0.74, 0.54, 0.48 }, .iris = .{ 0.36, 0.42, 0.52 }, .hair = .{ 0.30, 0.20, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "human-masculine-atlas", .name = "Atlas Masculine", .family = 21, .skin = .{ 0.72, 0.56, 0.44 }, .mark = .{ 0.58, 0.40, 0.30 }, .iris = .{ 0.32, 0.24, 0.18 }, .hair = .{ 0.18, 0.14, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "human-masculine-leon", .name = "Leon Masculine", .family = 21, .skin = .{ 0.88, 0.76, 0.68 }, .mark = .{ 0.72, 0.56, 0.48 }, .iris = .{ 0.40, 0.46, 0.56 }, .hair = .{ 0.26, 0.18, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "human-masculine-kai", .name = "Kai Masculine", .family = 21, .skin = .{ 0.68, 0.52, 0.40 }, .mark = .{ 0.54, 0.36, 0.26 }, .iris = .{ 0.26, 0.20, 0.14 }, .hair = .{ 0.14, 0.12, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "human-masculine-elias", .name = "Elias Masculine", .family = 21, .skin = .{ 0.90, 0.80, 0.72 }, .mark = .{ 0.74, 0.58, 0.50 }, .iris = .{ 0.48, 0.54, 0.62 }, .hair = .{ 0.52, 0.38, 0.22 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "human-masculine-mateo", .name = "Mateo Masculine", .family = 21, .skin = .{ 0.76, 0.60, 0.46 }, .mark = .{ 0.62, 0.44, 0.32 }, .iris = .{ 0.30, 0.22, 0.16 }, .hair = .{ 0.20, 0.14, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "human-masculine-orion", .name = "Orion Masculine", .family = 21, .skin = .{ 0.46, 0.32, 0.26 }, .mark = .{ 0.36, 0.24, 0.18 }, .iris = .{ 0.24, 0.18, 0.14 }, .hair = .{ 0.12, 0.10, 0.08 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "human-masculine-axel", .name = "Axel Masculine", .family = 21, .skin = .{ 0.84, 0.72, 0.64 }, .mark = .{ 0.68, 0.52, 0.44 }, .iris = .{ 0.42, 0.48, 0.40 }, .hair = .{ 0.36, 0.26, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "human-masculine-rowan", .name = "Rowan Masculine", .family = 21, .skin = .{ 0.80, 0.66, 0.56 }, .mark = .{ 0.66, 0.48, 0.38 }, .iris = .{ 0.34, 0.40, 0.34 }, .hair = .{ 0.44, 0.30, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "human-androgynous-ash", .name = "Ash Androgynous", .family = 22, .skin = .{ 0.82, 0.72, 0.66 }, .mark = .{ 0.66, 0.52, 0.46 }, .iris = .{ 0.40, 0.44, 0.48 }, .hair = .{ 0.24, 0.22, 0.22 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "human-androgynous-wren", .name = "Wren Androgynous", .family = 22, .skin = .{ 0.70, 0.56, 0.46 }, .mark = .{ 0.56, 0.40, 0.32 }, .iris = .{ 0.32, 0.26, 0.20 }, .hair = .{ 0.20, 0.16, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "human-androgynous-sage", .name = "Sage Androgynous", .family = 22, .skin = .{ 0.88, 0.78, 0.72 }, .mark = .{ 0.72, 0.58, 0.52 }, .iris = .{ 0.46, 0.52, 0.50 }, .hair = .{ 0.56, 0.52, 0.46 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "human-androgynous-quinn", .name = "Quinn Androgynous", .family = 22, .skin = .{ 0.58, 0.42, 0.34 }, .mark = .{ 0.46, 0.30, 0.24 }, .iris = .{ 0.28, 0.22, 0.18 }, .hair = .{ 0.16, 0.14, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "human-androgynous-reese", .name = "Reese Androgynous", .family = 22, .skin = .{ 0.90, 0.82, 0.76 }, .mark = .{ 0.74, 0.60, 0.54 }, .iris = .{ 0.50, 0.56, 0.58 }, .hair = .{ 0.70, 0.58, 0.40 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "human-androgynous-ellis", .name = "Ellis Androgynous", .family = 22, .skin = .{ 0.74, 0.60, 0.50 }, .mark = .{ 0.60, 0.44, 0.36 }, .iris = .{ 0.34, 0.30, 0.24 }, .hair = .{ 0.22, 0.18, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "human-androgynous-rune", .name = "Rune Androgynous", .family = 22, .skin = .{ 0.66, 0.52, 0.44 }, .mark = .{ 0.52, 0.36, 0.30 }, .iris = .{ 0.30, 0.26, 0.22 }, .hair = .{ 0.26, 0.24, 0.26 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "human-androgynous-indigo", .name = "Indigo Androgynous", .family = 22, .skin = .{ 0.80, 0.68, 0.62 }, .mark = .{ 0.64, 0.48, 0.42 }, .iris = .{ 0.38, 0.36, 0.46 }, .hair = .{ 0.30, 0.26, 0.34 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "human-natural-clear", .name = "Clear Natural", .family = 23, .skin = .{ 0.86, 0.74, 0.66 }, .mark = .{ 0.72, 0.54, 0.48 }, .iris = .{ 0.38, 0.34, 0.26 }, .hair = .{ 0.24, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "human-natural-warm", .name = "Warm Natural", .family = 23, .skin = .{ 0.80, 0.64, 0.50 }, .mark = .{ 0.66, 0.46, 0.34 }, .iris = .{ 0.32, 0.24, 0.18 }, .hair = .{ 0.22, 0.16, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "human-natural-cool", .name = "Cool Natural", .family = 23, .skin = .{ 0.88, 0.80, 0.76 }, .mark = .{ 0.72, 0.58, 0.54 }, .iris = .{ 0.42, 0.48, 0.56 }, .hair = .{ 0.26, 0.22, 0.20 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "human-natural-deep", .name = "Deep Natural", .family = 23, .skin = .{ 0.50, 0.36, 0.30 }, .mark = .{ 0.40, 0.26, 0.22 }, .iris = .{ 0.26, 0.20, 0.16 }, .hair = .{ 0.14, 0.12, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "human-natural-olive", .name = "Olive Natural", .family = 23, .skin = .{ 0.72, 0.62, 0.46 }, .mark = .{ 0.58, 0.46, 0.32 }, .iris = .{ 0.32, 0.28, 0.18 }, .hair = .{ 0.20, 0.16, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "human-natural-amber", .name = "Amber Natural", .family = 23, .skin = .{ 0.78, 0.62, 0.44 }, .mark = .{ 0.64, 0.46, 0.30 }, .iris = .{ 0.36, 0.26, 0.16 }, .hair = .{ 0.24, 0.18, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "human-natural-rose", .name = "Rose Natural", .family = 23, .skin = .{ 0.90, 0.78, 0.76 }, .mark = .{ 0.76, 0.56, 0.56 }, .iris = .{ 0.40, 0.38, 0.42 }, .hair = .{ 0.28, 0.20, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "human-natural-umber", .name = "Umber Natural", .family = 23, .skin = .{ 0.58, 0.44, 0.36 }, .mark = .{ 0.46, 0.32, 0.26 }, .iris = .{ 0.28, 0.22, 0.18 }, .hair = .{ 0.16, 0.14, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "age-child-spark", .name = "Spark Child", .family = 24, .skin = .{ 0.90, 0.80, 0.74 }, .mark = .{ 0.78, 0.60, 0.56 }, .iris = .{ 0.42, 0.54, 0.68 }, .hair = .{ 0.56, 0.42, 0.26 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "age-child-pip", .name = "Pip Child", .family = 24, .skin = .{ 0.72, 0.56, 0.46 }, .mark = .{ 0.60, 0.42, 0.34 }, .iris = .{ 0.30, 0.24, 0.18 }, .hair = .{ 0.18, 0.14, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "age-child-juno", .name = "Juno Child", .family = 24, .skin = .{ 0.84, 0.70, 0.62 }, .mark = .{ 0.70, 0.52, 0.46 }, .iris = .{ 0.36, 0.42, 0.50 }, .hair = .{ 0.30, 0.22, 0.14 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "age-child-milo", .name = "Milo Child", .family = 24, .skin = .{ 0.54, 0.40, 0.32 }, .mark = .{ 0.44, 0.30, 0.24 }, .iris = .{ 0.26, 0.20, 0.16 }, .hair = .{ 0.14, 0.12, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "age-child-poppy", .name = "Poppy Child", .family = 24, .skin = .{ 0.92, 0.84, 0.80 }, .mark = .{ 0.80, 0.62, 0.60 }, .iris = .{ 0.48, 0.58, 0.66 }, .hair = .{ 0.74, 0.56, 0.34 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "age-child-bo", .name = "Bo Child", .family = 24, .skin = .{ 0.76, 0.62, 0.50 }, .mark = .{ 0.62, 0.46, 0.36 }, .iris = .{ 0.32, 0.26, 0.20 }, .hair = .{ 0.22, 0.18, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "age-child-lark", .name = "Lark Child", .family = 24, .skin = .{ 0.88, 0.78, 0.70 }, .mark = .{ 0.74, 0.58, 0.52 }, .iris = .{ 0.40, 0.50, 0.56 }, .hair = .{ 0.44, 0.32, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "age-child-fen", .name = "Fen Child", .family = 24, .skin = .{ 0.66, 0.50, 0.40 }, .mark = .{ 0.54, 0.38, 0.30 }, .iris = .{ 0.28, 0.22, 0.18 }, .hair = .{ 0.16, 0.14, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "age-young-dawnling", .name = "Dawnling Young", .family = 25, .skin = .{ 0.88, 0.78, 0.70 }, .mark = .{ 0.74, 0.56, 0.50 }, .iris = .{ 0.40, 0.46, 0.56 }, .hair = .{ 0.34, 0.24, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "age-young-summerling", .name = "Summerling Young", .family = 25, .skin = .{ 0.78, 0.62, 0.48 }, .mark = .{ 0.64, 0.46, 0.34 }, .iris = .{ 0.32, 0.26, 0.18 }, .hair = .{ 0.22, 0.16, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "age-young-studentling", .name = "Studentling Young", .family = 25, .skin = .{ 0.60, 0.44, 0.36 }, .mark = .{ 0.48, 0.32, 0.26 }, .iris = .{ 0.28, 0.22, 0.18 }, .hair = .{ 0.16, 0.14, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "age-young-cityling", .name = "Cityling Young", .family = 25, .skin = .{ 0.84, 0.72, 0.66 }, .mark = .{ 0.70, 0.54, 0.48 }, .iris = .{ 0.38, 0.42, 0.48 }, .hair = .{ 0.26, 0.22, 0.22 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "age-young-seaside", .name = "Seaside Young", .family = 25, .skin = .{ 0.90, 0.82, 0.76 }, .mark = .{ 0.76, 0.60, 0.56 }, .iris = .{ 0.46, 0.56, 0.64 }, .hair = .{ 0.68, 0.54, 0.32 }, .pattern = .freckles, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "age-young-highland", .name = "Highland Young", .family = 25, .skin = .{ 0.74, 0.60, 0.50 }, .mark = .{ 0.60, 0.44, 0.36 }, .iris = .{ 0.34, 0.32, 0.24 }, .hair = .{ 0.30, 0.22, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "age-young-desertling", .name = "Desertling Young", .family = 25, .skin = .{ 0.70, 0.54, 0.40 }, .mark = .{ 0.56, 0.40, 0.28 }, .iris = .{ 0.30, 0.24, 0.16 }, .hair = .{ 0.20, 0.16, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "age-young-northling", .name = "Northling Young", .family = 25, .skin = .{ 0.92, 0.86, 0.82 }, .mark = .{ 0.78, 0.64, 0.60 }, .iris = .{ 0.52, 0.60, 0.70 }, .hair = .{ 0.80, 0.72, 0.52 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "age-mature-steady", .name = "Steady Mature", .family = 26, .skin = .{ 0.84, 0.72, 0.64 }, .mark = .{ 0.68, 0.52, 0.46 }, .iris = .{ 0.36, 0.40, 0.46 }, .hair = .{ 0.34, 0.30, 0.28 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "age-mature-keeper", .name = "Keeper Mature", .family = 26, .skin = .{ 0.66, 0.50, 0.40 }, .mark = .{ 0.52, 0.36, 0.28 }, .iris = .{ 0.28, 0.22, 0.18 }, .hair = .{ 0.22, 0.20, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "age-mature-mentor", .name = "Mentor Mature", .family = 26, .skin = .{ 0.88, 0.78, 0.72 }, .mark = .{ 0.72, 0.56, 0.50 }, .iris = .{ 0.44, 0.50, 0.56 }, .hair = .{ 0.42, 0.38, 0.34 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "age-mature-builder", .name = "Builder Mature", .family = 26, .skin = .{ 0.72, 0.58, 0.46 }, .mark = .{ 0.58, 0.42, 0.32 }, .iris = .{ 0.32, 0.26, 0.20 }, .hair = .{ 0.28, 0.24, 0.20 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "age-mature-captain", .name = "Captain Mature", .family = 26, .skin = .{ 0.52, 0.38, 0.32 }, .mark = .{ 0.42, 0.28, 0.24 }, .iris = .{ 0.26, 0.20, 0.16 }, .hair = .{ 0.18, 0.16, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "age-mature-gardener", .name = "Gardener Mature", .family = 26, .skin = .{ 0.80, 0.68, 0.58 }, .mark = .{ 0.66, 0.50, 0.42 }, .iris = .{ 0.34, 0.36, 0.28 }, .hair = .{ 0.36, 0.32, 0.26 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "age-mature-teacher", .name = "Teacher Mature", .family = 26, .skin = .{ 0.86, 0.74, 0.68 }, .mark = .{ 0.70, 0.54, 0.48 }, .iris = .{ 0.40, 0.44, 0.50 }, .hair = .{ 0.38, 0.34, 0.30 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "age-mature-traveller", .name = "Traveller Mature", .family = 26, .skin = .{ 0.76, 0.62, 0.52 }, .mark = .{ 0.62, 0.46, 0.38 }, .iris = .{ 0.32, 0.30, 0.24 }, .hair = .{ 0.30, 0.26, 0.22 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "age-elder-silver", .name = "Silver Elder", .family = 27, .skin = .{ 0.86, 0.80, 0.78 }, .mark = .{ 0.66, 0.58, 0.56 }, .iris = .{ 0.46, 0.50, 0.54 }, .hair = .{ 0.84, 0.84, 0.86 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "age-elder-frostbeard", .name = "Frostbeard Elder", .family = 27, .skin = .{ 0.82, 0.76, 0.74 }, .mark = .{ 0.62, 0.54, 0.52 }, .iris = .{ 0.44, 0.48, 0.54 }, .hair = .{ 0.90, 0.90, 0.92 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "age-elder-elderwood", .name = "Elderwood Elder", .family = 27, .skin = .{ 0.64, 0.54, 0.46 }, .mark = .{ 0.46, 0.36, 0.30 }, .iris = .{ 0.30, 0.26, 0.20 }, .hair = .{ 0.72, 0.70, 0.66 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "age-elder-sunworn", .name = "Sunworn Elder", .family = 27, .skin = .{ 0.74, 0.62, 0.50 }, .mark = .{ 0.54, 0.42, 0.32 }, .iris = .{ 0.32, 0.28, 0.20 }, .hair = .{ 0.80, 0.78, 0.72 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "age-elder-nightelder", .name = "Nightelder Elder", .family = 27, .skin = .{ 0.48, 0.40, 0.36 }, .mark = .{ 0.34, 0.26, 0.24 }, .iris = .{ 0.24, 0.20, 0.18 }, .hair = .{ 0.66, 0.64, 0.62 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "age-elder-seasalt", .name = "Seasalt Elder", .family = 27, .skin = .{ 0.80, 0.74, 0.70 }, .mark = .{ 0.60, 0.52, 0.50 }, .iris = .{ 0.42, 0.48, 0.52 }, .hair = .{ 0.88, 0.88, 0.90 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "age-elder-highelder", .name = "Highelder Elder", .family = 27, .skin = .{ 0.70, 0.62, 0.56 }, .mark = .{ 0.50, 0.42, 0.38 }, .iris = .{ 0.34, 0.32, 0.28 }, .hair = .{ 0.78, 0.76, 0.74 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "age-elder-storyteller", .name = "Storyteller Elder", .family = 27, .skin = .{ 0.78, 0.70, 0.64 }, .mark = .{ 0.58, 0.48, 0.44 }, .iris = .{ 0.38, 0.38, 0.34 }, .hair = .{ 0.82, 0.80, 0.78 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "toon-cinema-hero", .name = "Hero Cinema", .family = 28, .skin = .{ 0.88, 0.74, 0.64 }, .mark = .{ 0.70, 0.48, 0.40 }, .iris = .{ 0.30, 0.56, 0.80 }, .hair = .{ 0.30, 0.20, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "toon-cinema-sidekick", .name = "Sidekick Cinema", .family = 28, .skin = .{ 0.82, 0.66, 0.52 }, .mark = .{ 0.64, 0.42, 0.30 }, .iris = .{ 0.76, 0.52, 0.18 }, .hair = .{ 0.56, 0.34, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "toon-cinema-villain", .name = "Villain Cinema", .family = 28, .skin = .{ 0.62, 0.56, 0.60 }, .mark = .{ 0.40, 0.32, 0.40 }, .iris = .{ 0.78, 0.20, 0.26 }, .hair = .{ 0.16, 0.14, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "toon-cinema-scientist", .name = "Scientist Cinema", .family = 28, .skin = .{ 0.86, 0.78, 0.72 }, .mark = .{ 0.66, 0.56, 0.52 }, .iris = .{ 0.34, 0.70, 0.60 }, .hair = .{ 0.78, 0.78, 0.80 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "toon-cinema-athlete", .name = "Athlete Cinema", .family = 28, .skin = .{ 0.70, 0.52, 0.38 }, .mark = .{ 0.54, 0.36, 0.24 }, .iris = .{ 0.24, 0.62, 0.44 }, .hair = .{ 0.18, 0.14, 0.10 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "toon-cinema-inventor", .name = "Inventor Cinema", .family = 28, .skin = .{ 0.84, 0.70, 0.58 }, .mark = .{ 0.66, 0.48, 0.36 }, .iris = .{ 0.84, 0.62, 0.20 }, .hair = .{ 0.42, 0.26, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "toon-cinema-captain", .name = "Captain Cinema", .family = 28, .skin = .{ 0.78, 0.62, 0.50 }, .mark = .{ 0.60, 0.42, 0.32 }, .iris = .{ 0.26, 0.50, 0.84 }, .hair = .{ 0.24, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "toon-cinema-rookie", .name = "Rookie Cinema", .family = 28, .skin = .{ 0.90, 0.80, 0.74 }, .mark = .{ 0.72, 0.56, 0.50 }, .iris = .{ 0.40, 0.74, 0.56 }, .hair = .{ 0.62, 0.44, 0.22 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "toon-anime-starlight", .name = "Starlight Anime", .family = 29, .skin = .{ 0.92, 0.84, 0.80 }, .mark = .{ 0.76, 0.58, 0.58 }, .iris = .{ 0.40, 0.66, 0.92 }, .hair = .{ 0.34, 0.46, 0.86 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "toon-anime-blossom", .name = "Blossom Anime", .family = 29, .skin = .{ 0.94, 0.86, 0.86 }, .mark = .{ 0.84, 0.58, 0.66 }, .iris = .{ 0.86, 0.42, 0.62 }, .hair = .{ 0.92, 0.52, 0.70 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "toon-anime-thunder", .name = "Thunder Anime", .family = 29, .skin = .{ 0.86, 0.74, 0.68 }, .mark = .{ 0.66, 0.46, 0.40 }, .iris = .{ 0.92, 0.76, 0.22 }, .hair = .{ 0.88, 0.72, 0.20 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "toon-anime-midnight", .name = "Midnight Anime", .family = 29, .skin = .{ 0.80, 0.72, 0.74 }, .mark = .{ 0.56, 0.46, 0.54 }, .iris = .{ 0.56, 0.30, 0.84 }, .hair = .{ 0.22, 0.20, 0.34 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "toon-anime-ember", .name = "Ember Anime", .family = 29, .skin = .{ 0.88, 0.74, 0.66 }, .mark = .{ 0.70, 0.46, 0.34 }, .iris = .{ 0.92, 0.44, 0.18 }, .hair = .{ 0.80, 0.26, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "toon-anime-frostlight", .name = "Frostlight Anime", .family = 29, .skin = .{ 0.92, 0.90, 0.94 }, .mark = .{ 0.72, 0.78, 0.88 }, .iris = .{ 0.56, 0.86, 0.94 }, .hair = .{ 0.72, 0.86, 0.94 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "toon-anime-verdant", .name = "Verdant Anime", .family = 29, .skin = .{ 0.88, 0.82, 0.74 }, .mark = .{ 0.66, 0.56, 0.44 }, .iris = .{ 0.36, 0.84, 0.52 }, .hair = .{ 0.32, 0.70, 0.44 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "toon-anime-crimson", .name = "Crimson Anime", .family = 29, .skin = .{ 0.86, 0.76, 0.72 }, .mark = .{ 0.68, 0.48, 0.44 }, .iris = .{ 0.88, 0.22, 0.28 }, .hair = .{ 0.62, 0.14, 0.20 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "toon-clay-bumble", .name = "Bumble Clay", .family = 30, .skin = .{ 0.86, 0.70, 0.54 }, .mark = .{ 0.64, 0.46, 0.30 }, .iris = .{ 0.28, 0.24, 0.20 }, .hair = .{ 0.52, 0.32, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "toon-clay-pebble", .name = "Pebble Clay", .family = 30, .skin = .{ 0.76, 0.72, 0.66 }, .mark = .{ 0.54, 0.50, 0.44 }, .iris = .{ 0.30, 0.28, 0.24 }, .hair = .{ 0.40, 0.38, 0.34 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "toon-clay-mallow", .name = "Mallow Clay", .family = 30, .skin = .{ 0.92, 0.84, 0.84 }, .mark = .{ 0.78, 0.60, 0.62 }, .iris = .{ 0.32, 0.26, 0.26 }, .hair = .{ 0.76, 0.58, 0.60 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "toon-clay-ginger", .name = "Ginger Clay", .family = 30, .skin = .{ 0.84, 0.64, 0.46 }, .mark = .{ 0.66, 0.42, 0.24 }, .iris = .{ 0.30, 0.22, 0.18 }, .hair = .{ 0.72, 0.38, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "toon-clay-mint", .name = "Mint Clay", .family = 30, .skin = .{ 0.80, 0.88, 0.80 }, .mark = .{ 0.56, 0.70, 0.56 }, .iris = .{ 0.26, 0.30, 0.26 }, .hair = .{ 0.46, 0.68, 0.48 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "toon-clay-cocoa", .name = "Cocoa Clay", .family = 30, .skin = .{ 0.56, 0.42, 0.34 }, .mark = .{ 0.40, 0.28, 0.22 }, .iris = .{ 0.24, 0.18, 0.16 }, .hair = .{ 0.30, 0.20, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "toon-clay-butter", .name = "Butter Clay", .family = 30, .skin = .{ 0.92, 0.86, 0.68 }, .mark = .{ 0.74, 0.66, 0.42 }, .iris = .{ 0.30, 0.26, 0.20 }, .hair = .{ 0.84, 0.74, 0.40 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "toon-clay-plum", .name = "Plum Clay", .family = 30, .skin = .{ 0.74, 0.64, 0.74 }, .mark = .{ 0.52, 0.40, 0.54 }, .iris = .{ 0.26, 0.22, 0.28 }, .hair = .{ 0.48, 0.30, 0.52 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "toon-chibi-bean", .name = "Bean Chibi", .family = 31, .skin = .{ 0.92, 0.82, 0.76 }, .mark = .{ 0.78, 0.60, 0.56 }, .iris = .{ 0.30, 0.60, 0.88 }, .hair = .{ 0.40, 0.28, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "toon-chibi-dot", .name = "Dot Chibi", .family = 31, .skin = .{ 0.76, 0.60, 0.48 }, .mark = .{ 0.62, 0.44, 0.32 }, .iris = .{ 0.26, 0.22, 0.18 }, .hair = .{ 0.20, 0.16, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "toon-chibi-mochi", .name = "Mochi Chibi", .family = 31, .skin = .{ 0.94, 0.88, 0.84 }, .mark = .{ 0.80, 0.64, 0.62 }, .iris = .{ 0.86, 0.46, 0.66 }, .hair = .{ 0.88, 0.60, 0.72 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "toon-chibi-pumpkin", .name = "Pumpkin Chibi", .family = 31, .skin = .{ 0.88, 0.72, 0.58 }, .mark = .{ 0.70, 0.50, 0.34 }, .iris = .{ 0.90, 0.56, 0.18 }, .hair = .{ 0.82, 0.44, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "toon-chibi-acorn", .name = "Acorn Chibi", .family = 31, .skin = .{ 0.70, 0.54, 0.42 }, .mark = .{ 0.56, 0.38, 0.28 }, .iris = .{ 0.30, 0.24, 0.18 }, .hair = .{ 0.34, 0.22, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "toon-chibi-cloudlet", .name = "Cloudlet Chibi", .family = 31, .skin = .{ 0.94, 0.92, 0.94 }, .mark = .{ 0.78, 0.78, 0.84 }, .iris = .{ 0.58, 0.80, 0.94 }, .hair = .{ 0.84, 0.86, 0.92 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "toon-chibi-sprout", .name = "Sprout Chibi", .family = 31, .skin = .{ 0.86, 0.86, 0.76 }, .mark = .{ 0.66, 0.70, 0.52 }, .iris = .{ 0.38, 0.80, 0.46 }, .hair = .{ 0.44, 0.70, 0.40 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "toon-chibi-berry", .name = "Berry Chibi", .family = 31, .skin = .{ 0.84, 0.74, 0.80 }, .mark = .{ 0.66, 0.48, 0.60 }, .iris = .{ 0.74, 0.28, 0.56 }, .hair = .{ 0.56, 0.28, 0.52 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "toon-comic-inkline", .name = "Inkline Comic", .family = 32, .skin = .{ 0.84, 0.76, 0.70 }, .mark = .{ 0.30, 0.28, 0.30 }, .iris = .{ 0.34, 0.40, 0.52 }, .hair = .{ 0.18, 0.16, 0.18 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "toon-comic-halftone", .name = "Halftone Comic", .family = 32, .skin = .{ 0.88, 0.80, 0.74 }, .mark = .{ 0.44, 0.42, 0.46 }, .iris = .{ 0.40, 0.44, 0.50 }, .hair = .{ 0.26, 0.24, 0.26 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "toon-comic-pulpnoir", .name = "Pulpnoir Comic", .family = 32, .skin = .{ 0.68, 0.62, 0.62 }, .mark = .{ 0.26, 0.24, 0.28 }, .iris = .{ 0.30, 0.32, 0.38 }, .hair = .{ 0.14, 0.14, 0.16 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "toon-comic-sundaypage", .name = "Sundaypage Comic", .family = 32, .skin = .{ 0.90, 0.78, 0.68 }, .mark = .{ 0.72, 0.40, 0.26 }, .iris = .{ 0.26, 0.46, 0.80 }, .hair = .{ 0.74, 0.40, 0.16 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "toon-comic-vigilante", .name = "Vigilante Comic", .family = 32, .skin = .{ 0.74, 0.66, 0.62 }, .mark = .{ 0.32, 0.28, 0.34 }, .iris = .{ 0.78, 0.24, 0.24 }, .hair = .{ 0.16, 0.14, 0.16 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "toon-comic-bombastic", .name = "Bombastic Comic", .family = 32, .skin = .{ 0.86, 0.74, 0.64 }, .mark = .{ 0.66, 0.42, 0.28 }, .iris = .{ 0.92, 0.70, 0.20 }, .hair = .{ 0.30, 0.22, 0.14 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "toon-comic-retroprint", .name = "Retroprint Comic", .family = 32, .skin = .{ 0.88, 0.82, 0.72 }, .mark = .{ 0.56, 0.50, 0.44 }, .iris = .{ 0.36, 0.60, 0.62 }, .hair = .{ 0.38, 0.32, 0.26 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "toon-comic-graphite", .name = "Graphite Comic", .family = 32, .skin = .{ 0.80, 0.78, 0.78 }, .mark = .{ 0.38, 0.38, 0.40 }, .iris = .{ 0.42, 0.44, 0.46 }, .hair = .{ 0.30, 0.30, 0.32 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "toon-puppet-feltfriend", .name = "Feltfriend Puppet", .family = 33, .skin = .{ 0.86, 0.72, 0.56 }, .mark = .{ 0.62, 0.46, 0.30 }, .iris = .{ 0.20, 0.18, 0.18 }, .hair = .{ 0.56, 0.34, 0.16 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "toon-puppet-woolly", .name = "Woolly Puppet", .family = 33, .skin = .{ 0.90, 0.84, 0.74 }, .mark = .{ 0.68, 0.60, 0.48 }, .iris = .{ 0.22, 0.20, 0.18 }, .hair = .{ 0.82, 0.74, 0.56 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "toon-puppet-stitches", .name = "Stitches Puppet", .family = 33, .skin = .{ 0.72, 0.66, 0.60 }, .mark = .{ 0.48, 0.42, 0.38 }, .iris = .{ 0.24, 0.22, 0.20 }, .hair = .{ 0.40, 0.36, 0.32 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "toon-puppet-bluefelt", .name = "Bluefelt Puppet", .family = 33, .skin = .{ 0.60, 0.72, 0.86 }, .mark = .{ 0.38, 0.50, 0.66 }, .iris = .{ 0.20, 0.20, 0.22 }, .hair = .{ 0.32, 0.46, 0.68 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "toon-puppet-sunnyfelt", .name = "Sunnyfelt Puppet", .family = 33, .skin = .{ 0.92, 0.84, 0.54 }, .mark = .{ 0.72, 0.64, 0.32 }, .iris = .{ 0.22, 0.20, 0.16 }, .hair = .{ 0.86, 0.76, 0.34 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "toon-puppet-mossfelt", .name = "Mossfelt Puppet", .family = 33, .skin = .{ 0.68, 0.78, 0.60 }, .mark = .{ 0.44, 0.56, 0.38 }, .iris = .{ 0.20, 0.22, 0.18 }, .hair = .{ 0.42, 0.58, 0.36 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "toon-puppet-rosyfelt", .name = "Rosyfelt Puppet", .family = 33, .skin = .{ 0.92, 0.76, 0.78 }, .mark = .{ 0.72, 0.50, 0.54 }, .iris = .{ 0.22, 0.18, 0.20 }, .hair = .{ 0.82, 0.54, 0.58 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "toon-puppet-inkfelt", .name = "Inkfelt Puppet", .family = 33, .skin = .{ 0.52, 0.50, 0.56 }, .mark = .{ 0.32, 0.30, 0.36 }, .iris = .{ 0.24, 0.22, 0.26 }, .hair = .{ 0.28, 0.26, 0.32 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "animal-cat-tabby", .name = "Tabby Cat", .family = 34, .skin = .{ 0.78, 0.66, 0.50 }, .mark = .{ 0.44, 0.34, 0.24 }, .iris = .{ 0.86, 0.74, 0.22 }, .hair = .{ 0.52, 0.40, 0.26 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "animal-cat-tuxedo", .name = "Tuxedo Cat", .family = 34, .skin = .{ 0.86, 0.86, 0.86 }, .mark = .{ 0.18, 0.18, 0.20 }, .iris = .{ 0.70, 0.84, 0.40 }, .hair = .{ 0.16, 0.16, 0.18 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "animal-cat-ginger", .name = "Ginger Cat", .family = 34, .skin = .{ 0.86, 0.62, 0.38 }, .mark = .{ 0.62, 0.36, 0.16 }, .iris = .{ 0.84, 0.70, 0.24 }, .hair = .{ 0.72, 0.44, 0.18 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "animal-cat-siamese", .name = "Siamese Cat", .family = 34, .skin = .{ 0.90, 0.84, 0.74 }, .mark = .{ 0.52, 0.42, 0.34 }, .iris = .{ 0.40, 0.74, 0.92 }, .hair = .{ 0.44, 0.34, 0.28 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "animal-cat-smoke", .name = "Smoke Cat", .family = 34, .skin = .{ 0.62, 0.60, 0.62 }, .mark = .{ 0.34, 0.34, 0.36 }, .iris = .{ 0.76, 0.82, 0.34 }, .hair = .{ 0.36, 0.36, 0.38 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "animal-cat-calico", .name = "Calico Cat", .family = 34, .skin = .{ 0.88, 0.78, 0.66 }, .mark = .{ 0.66, 0.38, 0.22 }, .iris = .{ 0.80, 0.72, 0.28 }, .hair = .{ 0.56, 0.36, 0.22 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "animal-cat-midnight", .name = "Midnight Cat", .family = 34, .skin = .{ 0.30, 0.30, 0.34 }, .mark = .{ 0.16, 0.16, 0.20 }, .iris = .{ 0.88, 0.76, 0.22 }, .hair = .{ 0.16, 0.16, 0.18 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "animal-cat-snowpaw", .name = "Snowpaw Cat", .family = 34, .skin = .{ 0.94, 0.92, 0.90 }, .mark = .{ 0.70, 0.72, 0.74 }, .iris = .{ 0.50, 0.80, 0.92 }, .hair = .{ 0.90, 0.90, 0.92 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "animal-dog-retriever", .name = "Retriever Dog", .family = 35, .skin = .{ 0.88, 0.74, 0.50 }, .mark = .{ 0.66, 0.50, 0.28 }, .iris = .{ 0.40, 0.28, 0.18 }, .hair = .{ 0.80, 0.64, 0.36 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "animal-dog-shepherd", .name = "Shepherd Dog", .family = 35, .skin = .{ 0.70, 0.54, 0.34 }, .mark = .{ 0.30, 0.24, 0.18 }, .iris = .{ 0.34, 0.24, 0.16 }, .hair = .{ 0.40, 0.30, 0.20 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "animal-dog-husky", .name = "Husky Dog", .family = 35, .skin = .{ 0.86, 0.88, 0.90 }, .mark = .{ 0.34, 0.36, 0.40 }, .iris = .{ 0.46, 0.78, 0.92 }, .hair = .{ 0.52, 0.56, 0.62 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "animal-dog-beagle", .name = "Beagle Dog", .family = 35, .skin = .{ 0.86, 0.76, 0.62 }, .mark = .{ 0.52, 0.36, 0.24 }, .iris = .{ 0.34, 0.26, 0.18 }, .hair = .{ 0.62, 0.46, 0.30 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "animal-dog-poodle", .name = "Poodle Dog", .family = 35, .skin = .{ 0.90, 0.86, 0.80 }, .mark = .{ 0.70, 0.64, 0.58 }, .iris = .{ 0.30, 0.24, 0.20 }, .hair = .{ 0.84, 0.80, 0.74 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "animal-dog-dachshund", .name = "Dachshund Dog", .family = 35, .skin = .{ 0.72, 0.50, 0.32 }, .mark = .{ 0.46, 0.28, 0.16 }, .iris = .{ 0.32, 0.22, 0.16 }, .hair = .{ 0.56, 0.34, 0.18 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "animal-dog-terrier", .name = "Terrier Dog", .family = 35, .skin = .{ 0.84, 0.78, 0.66 }, .mark = .{ 0.58, 0.50, 0.38 }, .iris = .{ 0.30, 0.24, 0.18 }, .hair = .{ 0.70, 0.62, 0.46 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "animal-dog-mastiff", .name = "Mastiff Dog", .family = 35, .skin = .{ 0.66, 0.54, 0.44 }, .mark = .{ 0.36, 0.28, 0.24 }, .iris = .{ 0.32, 0.24, 0.18 }, .hair = .{ 0.44, 0.34, 0.26 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "animal-fox-red", .name = "Red Fox", .family = 36, .skin = .{ 0.86, 0.52, 0.28 }, .mark = .{ 0.94, 0.92, 0.90 }, .iris = .{ 0.84, 0.68, 0.22 }, .hair = .{ 0.74, 0.36, 0.14 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "animal-fox-arctic", .name = "Arctic Fox", .family = 36, .skin = .{ 0.94, 0.94, 0.96 }, .mark = .{ 0.74, 0.80, 0.88 }, .iris = .{ 0.52, 0.76, 0.90 }, .hair = .{ 0.90, 0.92, 0.96 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "animal-fox-fennec", .name = "Fennec Fox", .family = 36, .skin = .{ 0.90, 0.80, 0.60 }, .mark = .{ 0.70, 0.60, 0.42 }, .iris = .{ 0.80, 0.70, 0.26 }, .hair = .{ 0.84, 0.74, 0.54 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "animal-fox-silver", .name = "Silver Fox", .family = 36, .skin = .{ 0.60, 0.60, 0.64 }, .mark = .{ 0.90, 0.90, 0.92 }, .iris = .{ 0.78, 0.74, 0.30 }, .hair = .{ 0.42, 0.42, 0.46 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "animal-fox-cross", .name = "Cross Fox", .family = 36, .skin = .{ 0.74, 0.46, 0.26 }, .mark = .{ 0.34, 0.30, 0.28 }, .iris = .{ 0.82, 0.66, 0.24 }, .hair = .{ 0.52, 0.30, 0.16 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "animal-fox-swift", .name = "Swift Fox", .family = 36, .skin = .{ 0.82, 0.66, 0.44 }, .mark = .{ 0.62, 0.48, 0.30 }, .iris = .{ 0.80, 0.68, 0.28 }, .hair = .{ 0.68, 0.52, 0.32 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "animal-fox-shadow", .name = "Shadow Fox", .family = 36, .skin = .{ 0.42, 0.36, 0.34 }, .mark = .{ 0.24, 0.20, 0.20 }, .iris = .{ 0.84, 0.62, 0.20 }, .hair = .{ 0.26, 0.22, 0.22 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "animal-fox-ember", .name = "Ember Fox", .family = 36, .skin = .{ 0.88, 0.46, 0.20 }, .mark = .{ 0.96, 0.78, 0.40 }, .iris = .{ 0.90, 0.52, 0.16 }, .hair = .{ 0.80, 0.32, 0.12 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "animal-wolf-timber", .name = "Timber Wolf", .family = 37, .skin = .{ 0.62, 0.56, 0.48 }, .mark = .{ 0.36, 0.32, 0.28 }, .iris = .{ 0.78, 0.74, 0.34 }, .hair = .{ 0.46, 0.42, 0.36 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "animal-wolf-tundra", .name = "Tundra Wolf", .family = 37, .skin = .{ 0.88, 0.88, 0.90 }, .mark = .{ 0.62, 0.64, 0.68 }, .iris = .{ 0.52, 0.78, 0.92 }, .hair = .{ 0.78, 0.80, 0.84 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "animal-wolf-dire", .name = "Dire Wolf", .family = 37, .skin = .{ 0.46, 0.42, 0.40 }, .mark = .{ 0.24, 0.22, 0.22 }, .iris = .{ 0.88, 0.44, 0.18 }, .hair = .{ 0.28, 0.26, 0.26 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "animal-wolf-ironcoat", .name = "Ironcoat Wolf", .family = 37, .skin = .{ 0.56, 0.58, 0.62 }, .mark = .{ 0.32, 0.34, 0.38 }, .iris = .{ 0.70, 0.76, 0.86 }, .hair = .{ 0.38, 0.40, 0.44 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "animal-wolf-nightrun", .name = "Nightrun Wolf", .family = 37, .skin = .{ 0.32, 0.32, 0.36 }, .mark = .{ 0.18, 0.18, 0.22 }, .iris = .{ 0.84, 0.72, 0.24 }, .hair = .{ 0.20, 0.20, 0.24 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "animal-wolf-riverwolf", .name = "Riverwolf Wolf", .family = 37, .skin = .{ 0.68, 0.66, 0.60 }, .mark = .{ 0.42, 0.42, 0.38 }, .iris = .{ 0.60, 0.78, 0.72 }, .hair = .{ 0.50, 0.50, 0.46 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "animal-wolf-sandwolf", .name = "Sandwolf Wolf", .family = 37, .skin = .{ 0.78, 0.70, 0.54 }, .mark = .{ 0.52, 0.46, 0.34 }, .iris = .{ 0.78, 0.70, 0.30 }, .hair = .{ 0.62, 0.56, 0.42 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "animal-wolf-stormwolf", .name = "Stormwolf Wolf", .family = 37, .skin = .{ 0.58, 0.62, 0.68 }, .mark = .{ 0.34, 0.38, 0.44 }, .iris = .{ 0.66, 0.80, 0.94 }, .hair = .{ 0.42, 0.46, 0.52 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "animal-rabbit-cottontail", .name = "Cottontail Rabbit", .family = 38, .skin = .{ 0.92, 0.88, 0.84 }, .mark = .{ 0.74, 0.70, 0.66 }, .iris = .{ 0.60, 0.34, 0.34 }, .hair = .{ 0.88, 0.84, 0.80 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "animal-rabbit-harewood", .name = "Harewood Rabbit", .family = 38, .skin = .{ 0.76, 0.64, 0.48 }, .mark = .{ 0.54, 0.44, 0.30 }, .iris = .{ 0.44, 0.28, 0.20 }, .hair = .{ 0.62, 0.50, 0.36 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "animal-rabbit-dutch", .name = "Dutch Rabbit", .family = 38, .skin = .{ 0.88, 0.84, 0.80 }, .mark = .{ 0.26, 0.24, 0.24 }, .iris = .{ 0.34, 0.26, 0.22 }, .hair = .{ 0.30, 0.28, 0.28 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "animal-rabbit-lop", .name = "Lop Rabbit", .family = 38, .skin = .{ 0.84, 0.72, 0.60 }, .mark = .{ 0.60, 0.48, 0.38 }, .iris = .{ 0.40, 0.28, 0.22 }, .hair = .{ 0.70, 0.58, 0.46 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "animal-rabbit-angora", .name = "Angora Rabbit", .family = 38, .skin = .{ 0.94, 0.92, 0.88 }, .mark = .{ 0.78, 0.76, 0.72 }, .iris = .{ 0.54, 0.34, 0.32 }, .hair = .{ 0.92, 0.90, 0.88 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "animal-rabbit-snowshoe", .name = "Snowshoe Rabbit", .family = 38, .skin = .{ 0.92, 0.92, 0.94 }, .mark = .{ 0.70, 0.72, 0.78 }, .iris = .{ 0.48, 0.56, 0.70 }, .hair = .{ 0.88, 0.90, 0.94 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "animal-rabbit-cinnamon", .name = "Cinnamon Rabbit", .family = 38, .skin = .{ 0.80, 0.58, 0.40 }, .mark = .{ 0.58, 0.38, 0.24 }, .iris = .{ 0.42, 0.26, 0.18 }, .hair = .{ 0.68, 0.44, 0.26 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "animal-rabbit-meadow", .name = "Meadow Rabbit", .family = 38, .skin = .{ 0.84, 0.80, 0.66 }, .mark = .{ 0.60, 0.58, 0.42 }, .iris = .{ 0.38, 0.30, 0.22 }, .hair = .{ 0.70, 0.66, 0.50 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "animal-bird-raven", .name = "Raven Bird", .family = 39, .skin = .{ 0.34, 0.34, 0.40 }, .mark = .{ 0.18, 0.18, 0.24 }, .iris = .{ 0.80, 0.74, 0.30 }, .hair = .{ 0.22, 0.22, 0.28 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "animal-bird-falcon", .name = "Falcon Bird", .family = 39, .skin = .{ 0.72, 0.64, 0.52 }, .mark = .{ 0.42, 0.36, 0.28 }, .iris = .{ 0.86, 0.72, 0.26 }, .hair = .{ 0.50, 0.44, 0.34 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "animal-bird-parrot", .name = "Parrot Bird", .family = 39, .skin = .{ 0.46, 0.78, 0.42 }, .mark = .{ 0.90, 0.62, 0.18 }, .iris = .{ 0.92, 0.80, 0.24 }, .hair = .{ 0.36, 0.70, 0.36 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "animal-bird-owl", .name = "Owl Bird", .family = 39, .skin = .{ 0.78, 0.68, 0.52 }, .mark = .{ 0.50, 0.42, 0.30 }, .iris = .{ 0.92, 0.76, 0.22 }, .hair = .{ 0.60, 0.52, 0.38 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "animal-bird-peacock", .name = "Peacock Bird", .family = 39, .skin = .{ 0.26, 0.56, 0.62 }, .mark = .{ 0.34, 0.78, 0.60 }, .iris = .{ 0.80, 0.84, 0.30 }, .hair = .{ 0.22, 0.48, 0.58 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "animal-bird-dove", .name = "Dove Bird", .family = 39, .skin = .{ 0.90, 0.88, 0.86 }, .mark = .{ 0.70, 0.68, 0.68 }, .iris = .{ 0.60, 0.42, 0.38 }, .hair = .{ 0.86, 0.84, 0.84 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "animal-bird-cardinal", .name = "Cardinal Bird", .family = 39, .skin = .{ 0.80, 0.22, 0.20 }, .mark = .{ 0.40, 0.12, 0.12 }, .iris = .{ 0.26, 0.20, 0.18 }, .hair = .{ 0.70, 0.18, 0.16 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "animal-bird-heron", .name = "Heron Bird", .family = 39, .skin = .{ 0.70, 0.74, 0.78 }, .mark = .{ 0.46, 0.50, 0.56 }, .iris = .{ 0.84, 0.74, 0.28 }, .hair = .{ 0.56, 0.60, 0.66 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "scifi-hologram-azure", .name = "Azure Hologram", .family = 40, .skin = .{ 0.56, 0.78, 0.92 }, .mark = .{ 0.30, 0.60, 0.86 }, .iris = .{ 0.40, 0.84, 0.96 }, .hair = .{ 0.40, 0.70, 0.90 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "scifi-hologram-magenta", .name = "Magenta Hologram", .family = 40, .skin = .{ 0.84, 0.54, 0.86 }, .mark = .{ 0.62, 0.26, 0.70 }, .iris = .{ 0.88, 0.44, 0.90 }, .hair = .{ 0.70, 0.36, 0.80 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "scifi-hologram-emerald", .name = "Emerald Hologram", .family = 40, .skin = .{ 0.48, 0.86, 0.66 }, .mark = .{ 0.24, 0.66, 0.46 }, .iris = .{ 0.38, 0.92, 0.68 }, .hair = .{ 0.34, 0.72, 0.54 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "scifi-hologram-amber", .name = "Amber Hologram", .family = 40, .skin = .{ 0.92, 0.76, 0.42 }, .mark = .{ 0.72, 0.54, 0.20 }, .iris = .{ 0.94, 0.78, 0.28 }, .hair = .{ 0.80, 0.62, 0.26 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "scifi-hologram-violet", .name = "Violet Hologram", .family = 40, .skin = .{ 0.70, 0.60, 0.92 }, .mark = .{ 0.46, 0.34, 0.76 }, .iris = .{ 0.62, 0.46, 0.96 }, .hair = .{ 0.54, 0.42, 0.84 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "scifi-hologram-scanline", .name = "Scanline Hologram", .family = 40, .skin = .{ 0.74, 0.80, 0.84 }, .mark = .{ 0.48, 0.56, 0.64 }, .iris = .{ 0.60, 0.76, 0.88 }, .hair = .{ 0.56, 0.64, 0.72 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "scifi-hologram-glitch", .name = "Glitch Hologram", .family = 40, .skin = .{ 0.80, 0.70, 0.78 }, .mark = .{ 0.40, 0.84, 0.76 }, .iris = .{ 0.90, 0.36, 0.62 }, .hair = .{ 0.52, 0.56, 0.64 }, .pattern = .circuit, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "scifi-hologram-ghostlight", .name = "Ghostlight Hologram", .family = 40, .skin = .{ 0.88, 0.92, 0.94 }, .mark = .{ 0.62, 0.76, 0.86 }, .iris = .{ 0.70, 0.88, 0.96 }, .hair = .{ 0.74, 0.84, 0.90 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "scifi-explorer-deepspace", .name = "Deepspace Explorer", .family = 41, .skin = .{ 0.76, 0.68, 0.62 }, .mark = .{ 0.46, 0.44, 0.48 }, .iris = .{ 0.38, 0.52, 0.70 }, .hair = .{ 0.26, 0.24, 0.26 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "scifi-explorer-lunar", .name = "Lunar Explorer", .family = 41, .skin = .{ 0.86, 0.84, 0.82 }, .mark = .{ 0.60, 0.60, 0.62 }, .iris = .{ 0.44, 0.56, 0.68 }, .hair = .{ 0.40, 0.40, 0.42 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "scifi-explorer-martian", .name = "Martian Explorer", .family = 41, .skin = .{ 0.78, 0.62, 0.52 }, .mark = .{ 0.60, 0.36, 0.26 }, .iris = .{ 0.50, 0.44, 0.36 }, .hair = .{ 0.30, 0.24, 0.20 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "scifi-explorer-voidwalker", .name = "Voidwalker Explorer", .family = 41, .skin = .{ 0.56, 0.52, 0.56 }, .mark = .{ 0.30, 0.28, 0.34 }, .iris = .{ 0.44, 0.60, 0.80 }, .hair = .{ 0.22, 0.20, 0.24 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "scifi-explorer-solarsail", .name = "Solarsail Explorer", .family = 41, .skin = .{ 0.88, 0.78, 0.62 }, .mark = .{ 0.70, 0.56, 0.28 }, .iris = .{ 0.56, 0.52, 0.40 }, .hair = .{ 0.46, 0.38, 0.26 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "scifi-explorer-iceminer", .name = "Iceminer Explorer", .family = 41, .skin = .{ 0.84, 0.88, 0.90 }, .mark = .{ 0.56, 0.64, 0.72 }, .iris = .{ 0.50, 0.68, 0.84 }, .hair = .{ 0.58, 0.62, 0.68 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "scifi-explorer-drifter", .name = "Drifter Explorer", .family = 41, .skin = .{ 0.70, 0.64, 0.58 }, .mark = .{ 0.42, 0.38, 0.36 }, .iris = .{ 0.40, 0.46, 0.52 }, .hair = .{ 0.32, 0.30, 0.28 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "scifi-explorer-pathfinder", .name = "Pathfinder Explorer", .family = 41, .skin = .{ 0.80, 0.72, 0.66 }, .mark = .{ 0.52, 0.48, 0.46 }, .iris = .{ 0.42, 0.58, 0.74 }, .hair = .{ 0.36, 0.34, 0.32 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "scifi-energy-plasma", .name = "Plasma Energy", .family = 42, .skin = .{ 0.84, 0.56, 0.92 }, .mark = .{ 0.92, 0.30, 0.80 }, .iris = .{ 0.94, 0.40, 0.86 }, .hair = .{ 0.78, 0.34, 0.84 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "scifi-energy-solarflare", .name = "Solarflare Energy", .family = 42, .skin = .{ 0.94, 0.76, 0.40 }, .mark = .{ 0.96, 0.50, 0.16 }, .iris = .{ 0.98, 0.64, 0.20 }, .hair = .{ 0.92, 0.58, 0.18 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "scifi-energy-voltarc", .name = "Voltarc Energy", .family = 42, .skin = .{ 0.72, 0.86, 0.94 }, .mark = .{ 0.40, 0.74, 0.96 }, .iris = .{ 0.52, 0.84, 0.98 }, .hair = .{ 0.46, 0.78, 0.96 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "scifi-energy-emberflow", .name = "Emberflow Energy", .family = 42, .skin = .{ 0.88, 0.62, 0.46 }, .mark = .{ 0.94, 0.36, 0.14 }, .iris = .{ 0.96, 0.48, 0.16 }, .hair = .{ 0.86, 0.40, 0.16 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "scifi-energy-frostcurrent", .name = "Frostcurrent Energy", .family = 42, .skin = .{ 0.84, 0.92, 0.96 }, .mark = .{ 0.52, 0.80, 0.94 }, .iris = .{ 0.62, 0.88, 0.98 }, .hair = .{ 0.60, 0.84, 0.96 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "scifi-energy-voidspark", .name = "Voidspark Energy", .family = 42, .skin = .{ 0.52, 0.46, 0.66 }, .mark = .{ 0.66, 0.26, 0.92 }, .iris = .{ 0.72, 0.34, 0.96 }, .hair = .{ 0.48, 0.26, 0.70 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "scifi-energy-greenwave", .name = "Greenwave Energy", .family = 42, .skin = .{ 0.62, 0.92, 0.66 }, .mark = .{ 0.28, 0.90, 0.48 }, .iris = .{ 0.34, 0.94, 0.54 }, .hair = .{ 0.34, 0.80, 0.48 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "scifi-energy-goldcurrent", .name = "Goldcurrent Energy", .family = 42, .skin = .{ 0.92, 0.84, 0.56 }, .mark = .{ 0.94, 0.74, 0.24 }, .iris = .{ 0.96, 0.80, 0.28 }, .hair = .{ 0.90, 0.76, 0.30 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "comedy-bigmouth-chatter", .name = "Chatter Bigmouth", .family = 43, .skin = .{ 0.86, 0.72, 0.62 }, .mark = .{ 0.72, 0.48, 0.44 }, .iris = .{ 0.34, 0.36, 0.44 }, .hair = .{ 0.26, 0.20, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "comedy-bigmouth-yell", .name = "Yell Bigmouth", .family = 43, .skin = .{ 0.80, 0.64, 0.52 }, .mark = .{ 0.76, 0.36, 0.34 }, .iris = .{ 0.30, 0.26, 0.20 }, .hair = .{ 0.22, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "comedy-bigmouth-grin", .name = "Grin Bigmouth", .family = 43, .skin = .{ 0.88, 0.76, 0.68 }, .mark = .{ 0.80, 0.52, 0.52 }, .iris = .{ 0.38, 0.44, 0.52 }, .hair = .{ 0.30, 0.22, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "comedy-bigmouth-gulp", .name = "Gulp Bigmouth", .family = 43, .skin = .{ 0.70, 0.56, 0.46 }, .mark = .{ 0.62, 0.38, 0.32 }, .iris = .{ 0.28, 0.22, 0.18 }, .hair = .{ 0.18, 0.16, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "comedy-bigmouth-sing", .name = "Sing Bigmouth", .family = 43, .skin = .{ 0.90, 0.80, 0.74 }, .mark = .{ 0.84, 0.56, 0.58 }, .iris = .{ 0.42, 0.50, 0.60 }, .hair = .{ 0.34, 0.26, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "comedy-bigmouth-whistle", .name = "Whistle Bigmouth", .family = 43, .skin = .{ 0.84, 0.70, 0.58 }, .mark = .{ 0.70, 0.46, 0.38 }, .iris = .{ 0.32, 0.30, 0.24 }, .hair = .{ 0.24, 0.20, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "comedy-bigmouth-munch", .name = "Munch Bigmouth", .family = 43, .skin = .{ 0.76, 0.62, 0.50 }, .mark = .{ 0.66, 0.42, 0.34 }, .iris = .{ 0.30, 0.24, 0.20 }, .hair = .{ 0.20, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "comedy-bigmouth-gasp", .name = "Gasp Bigmouth", .family = 43, .skin = .{ 0.92, 0.84, 0.80 }, .mark = .{ 0.86, 0.60, 0.62 }, .iris = .{ 0.46, 0.54, 0.64 }, .hair = .{ 0.38, 0.30, 0.22 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "comedy-tinyhead-pinhead", .name = "Pinhead Tinyhead", .family = 44, .skin = .{ 0.86, 0.74, 0.64 }, .mark = .{ 0.70, 0.50, 0.44 }, .iris = .{ 0.34, 0.38, 0.46 }, .hair = .{ 0.26, 0.20, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "comedy-tinyhead-bobble", .name = "Bobble Tinyhead", .family = 44, .skin = .{ 0.90, 0.80, 0.72 }, .mark = .{ 0.74, 0.56, 0.50 }, .iris = .{ 0.40, 0.46, 0.54 }, .hair = .{ 0.32, 0.24, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "comedy-tinyhead-peanut", .name = "Peanut Tinyhead", .family = 44, .skin = .{ 0.76, 0.62, 0.50 }, .mark = .{ 0.62, 0.44, 0.34 }, .iris = .{ 0.30, 0.24, 0.20 }, .hair = .{ 0.22, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "comedy-tinyhead-thimble", .name = "Thimble Tinyhead", .family = 44, .skin = .{ 0.70, 0.56, 0.46 }, .mark = .{ 0.56, 0.38, 0.30 }, .iris = .{ 0.28, 0.22, 0.18 }, .hair = .{ 0.18, 0.16, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "comedy-tinyhead-acorncap", .name = "Acorncap Tinyhead", .family = 44, .skin = .{ 0.82, 0.68, 0.56 }, .mark = .{ 0.66, 0.48, 0.38 }, .iris = .{ 0.36, 0.30, 0.24 }, .hair = .{ 0.28, 0.22, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "comedy-tinyhead-marble", .name = "Marble Tinyhead", .family = 44, .skin = .{ 0.92, 0.86, 0.82 }, .mark = .{ 0.76, 0.62, 0.58 }, .iris = .{ 0.44, 0.52, 0.60 }, .hair = .{ 0.36, 0.30, 0.24 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "comedy-tinyhead-button", .name = "Button Tinyhead", .family = 44, .skin = .{ 0.80, 0.66, 0.54 }, .mark = .{ 0.64, 0.46, 0.36 }, .iris = .{ 0.32, 0.28, 0.22 }, .hair = .{ 0.24, 0.20, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "comedy-tinyhead-pebblehead", .name = "Pebblehead Tinyhead", .family = 44, .skin = .{ 0.66, 0.54, 0.46 }, .mark = .{ 0.52, 0.36, 0.30 }, .iris = .{ 0.26, 0.22, 0.18 }, .hair = .{ 0.20, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "comedy-elastic-stretch", .name = "Stretch Elastic", .family = 45, .skin = .{ 0.88, 0.76, 0.66 }, .mark = .{ 0.72, 0.52, 0.44 }, .iris = .{ 0.36, 0.40, 0.48 }, .hair = .{ 0.28, 0.22, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.04 }, .{ "cheek_scale", -0.08 } } },
    .{ .id = "comedy-elastic-noodle", .name = "Noodle Elastic", .family = 45, .skin = .{ 0.82, 0.70, 0.58 }, .mark = .{ 0.66, 0.48, 0.38 }, .iris = .{ 0.32, 0.30, 0.24 }, .hair = .{ 0.24, 0.20, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.065 }, .{ "cheek_scale", -0.04 } } },
    .{ .id = "comedy-elastic-longface", .name = "Longface Elastic", .family = 45, .skin = .{ 0.76, 0.62, 0.52 }, .mark = .{ 0.62, 0.42, 0.34 }, .iris = .{ 0.30, 0.26, 0.20 }, .hair = .{ 0.20, 0.18, 0.14 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.09 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "comedy-elastic-springjaw", .name = "Springjaw Elastic", .family = 45, .skin = .{ 0.90, 0.80, 0.74 }, .mark = .{ 0.74, 0.56, 0.50 }, .iris = .{ 0.40, 0.46, 0.56 }, .hair = .{ 0.32, 0.26, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.115 }, .{ "cheek_scale", 0.04 } } },
    .{ .id = "comedy-elastic-taffy", .name = "Taffy Elastic", .family = 45, .skin = .{ 0.92, 0.82, 0.80 }, .mark = .{ 0.80, 0.58, 0.60 }, .iris = .{ 0.42, 0.48, 0.58 }, .hair = .{ 0.34, 0.28, 0.22 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.08 } } },
    .{ .id = "comedy-elastic-rubberband", .name = "Rubberband Elastic", .family = 45, .skin = .{ 0.70, 0.58, 0.48 }, .mark = .{ 0.56, 0.40, 0.32 }, .iris = .{ 0.28, 0.24, 0.20 }, .hair = .{ 0.20, 0.16, 0.12 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.165 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "comedy-elastic-wobble", .name = "Wobble Elastic", .family = 45, .skin = .{ 0.84, 0.72, 0.62 }, .mark = .{ 0.68, 0.50, 0.42 }, .iris = .{ 0.34, 0.34, 0.28 }, .hair = .{ 0.26, 0.22, 0.18 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.19 }, .{ "cheek_scale", 0.16 } } },
    .{ .id = "comedy-elastic-squish", .name = "Squish Elastic", .family = 45, .skin = .{ 0.78, 0.66, 0.56 }, .mark = .{ 0.64, 0.46, 0.38 }, .iris = .{ 0.32, 0.28, 0.22 }, .hair = .{ 0.22, 0.20, 0.16 }, .pattern = .plain, .sculpt = &.{ .{ "face_overall", 0.215 }, .{ "cheek_scale", 0.2 } } },
    .{ .id = "minotaur-bronze", .name = "Bronze Minotaur", .family = 46, .skin = .{ 0.46, 0.34, 0.24 }, .mark = .{ 0.30, 0.20, 0.14 }, .iris = .{ 0.78, 0.50, 0.18 }, .hair = .{ 0.26, 0.18, 0.12 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "minotaur-black", .name = "Black Minotaur", .family = 46, .skin = .{ 0.26, 0.22, 0.20 }, .mark = .{ 0.16, 0.14, 0.12 }, .iris = .{ 0.84, 0.42, 0.16 }, .hair = .{ 0.16, 0.14, 0.12 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "minotaur-white", .name = "White Minotaur", .family = 46, .skin = .{ 0.86, 0.84, 0.80 }, .mark = .{ 0.62, 0.60, 0.56 }, .iris = .{ 0.70, 0.62, 0.40 }, .hair = .{ 0.84, 0.82, 0.78 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "minotaur-ashen", .name = "Ashen Minotaur", .family = 46, .skin = .{ 0.50, 0.48, 0.46 }, .mark = .{ 0.32, 0.30, 0.28 }, .iris = .{ 0.76, 0.60, 0.26 }, .hair = .{ 0.38, 0.36, 0.34 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "minotaur-red", .name = "Red Minotaur", .family = 46, .skin = .{ 0.56, 0.30, 0.24 }, .mark = .{ 0.38, 0.18, 0.14 }, .iris = .{ 0.88, 0.46, 0.16 }, .hair = .{ 0.34, 0.18, 0.14 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "minotaur-dun", .name = "Dun Minotaur", .family = 46, .skin = .{ 0.66, 0.56, 0.42 }, .mark = .{ 0.44, 0.36, 0.26 }, .iris = .{ 0.74, 0.58, 0.24 }, .hair = .{ 0.44, 0.36, 0.26 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "minotaur-brindle", .name = "Brindle Minotaur", .family = 46, .skin = .{ 0.50, 0.40, 0.30 }, .mark = .{ 0.30, 0.24, 0.18 }, .iris = .{ 0.80, 0.56, 0.20 }, .hair = .{ 0.30, 0.24, 0.18 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "minotaur-frost", .name = "Frost Minotaur", .family = 46, .skin = .{ 0.74, 0.78, 0.80 }, .mark = .{ 0.50, 0.56, 0.60 }, .iris = .{ 0.66, 0.78, 0.86 }, .hair = .{ 0.78, 0.82, 0.86 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "gorgon-emerald", .name = "Emerald Gorgon", .family = 47, .skin = .{ 0.62, 0.72, 0.56 }, .mark = .{ 0.30, 0.50, 0.30 }, .iris = .{ 0.86, 0.76, 0.20 }, .hair = .{ 0.24, 0.44, 0.26 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "gorgon-obsidian", .name = "Obsidian Gorgon", .family = 47, .skin = .{ 0.40, 0.40, 0.44 }, .mark = .{ 0.20, 0.20, 0.24 }, .iris = .{ 0.90, 0.50, 0.20 }, .hair = .{ 0.16, 0.16, 0.20 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "gorgon-coral", .name = "Coral Gorgon", .family = 47, .skin = .{ 0.78, 0.62, 0.60 }, .mark = .{ 0.72, 0.36, 0.40 }, .iris = .{ 0.82, 0.66, 0.26 }, .hair = .{ 0.60, 0.26, 0.32 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "gorgon-ivory", .name = "Ivory Gorgon", .family = 47, .skin = .{ 0.88, 0.84, 0.78 }, .mark = .{ 0.66, 0.62, 0.56 }, .iris = .{ 0.74, 0.72, 0.30 }, .hair = .{ 0.76, 0.72, 0.66 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "gorgon-violet", .name = "Violet Gorgon", .family = 47, .skin = .{ 0.66, 0.56, 0.70 }, .mark = .{ 0.42, 0.30, 0.50 }, .iris = .{ 0.78, 0.50, 0.86 }, .hair = .{ 0.40, 0.28, 0.50 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "gorgon-sand", .name = "Sand Gorgon", .family = 47, .skin = .{ 0.80, 0.72, 0.56 }, .mark = .{ 0.56, 0.48, 0.32 }, .iris = .{ 0.80, 0.70, 0.28 }, .hair = .{ 0.56, 0.48, 0.32 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "gorgon-tide", .name = "Tide Gorgon", .family = 47, .skin = .{ 0.60, 0.72, 0.72 }, .mark = .{ 0.30, 0.50, 0.52 }, .iris = .{ 0.40, 0.76, 0.80 }, .hair = .{ 0.26, 0.46, 0.50 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "gorgon-ember", .name = "Ember Gorgon", .family = 47, .skin = .{ 0.72, 0.50, 0.40 }, .mark = .{ 0.68, 0.30, 0.16 }, .iris = .{ 0.92, 0.56, 0.18 }, .hair = .{ 0.52, 0.24, 0.16 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "ember-coal", .name = "Coal Ember", .family = 48, .skin = .{ 0.42, 0.30, 0.26 }, .mark = .{ 0.90, 0.40, 0.12 }, .iris = .{ 0.96, 0.62, 0.18 }, .hair = .{ 0.50, 0.20, 0.12 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "ember-forge", .name = "Forge Ember", .family = 48, .skin = .{ 0.60, 0.38, 0.26 }, .mark = .{ 0.96, 0.56, 0.16 }, .iris = .{ 0.98, 0.72, 0.22 }, .hair = .{ 0.72, 0.30, 0.14 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "ember-candle", .name = "Candle Ember", .family = 48, .skin = .{ 0.78, 0.62, 0.46 }, .mark = .{ 0.94, 0.68, 0.30 }, .iris = .{ 0.96, 0.80, 0.36 }, .hair = .{ 0.80, 0.50, 0.20 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "ember-magma", .name = "Magma Ember", .family = 48, .skin = .{ 0.50, 0.26, 0.20 }, .mark = .{ 0.98, 0.34, 0.10 }, .iris = .{ 0.98, 0.50, 0.14 }, .hair = .{ 0.60, 0.18, 0.10 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "ember-ash", .name = "Ash Ember", .family = 48, .skin = .{ 0.46, 0.42, 0.40 }, .mark = .{ 0.76, 0.40, 0.20 }, .iris = .{ 0.86, 0.50, 0.20 }, .hair = .{ 0.36, 0.32, 0.30 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "ember-solar", .name = "Solar Ember", .family = 48, .skin = .{ 0.82, 0.68, 0.40 }, .mark = .{ 0.98, 0.78, 0.24 }, .iris = .{ 0.98, 0.86, 0.30 }, .hair = .{ 0.86, 0.66, 0.22 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "ember-blue", .name = "Blue Ember", .family = 48, .skin = .{ 0.52, 0.56, 0.66 }, .mark = .{ 0.34, 0.68, 0.96 }, .iris = .{ 0.46, 0.78, 0.98 }, .hair = .{ 0.30, 0.50, 0.80 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "ember-dying", .name = "Dying Ember", .family = 48, .skin = .{ 0.44, 0.36, 0.34 }, .mark = .{ 0.60, 0.28, 0.16 }, .iris = .{ 0.70, 0.36, 0.16 }, .hair = .{ 0.40, 0.26, 0.20 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "frostborn-glacier", .name = "Glacier Frostborn", .family = 49, .skin = .{ 0.84, 0.90, 0.94 }, .mark = .{ 0.56, 0.74, 0.90 }, .iris = .{ 0.60, 0.84, 0.96 }, .hair = .{ 0.80, 0.88, 0.94 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "frostborn-rime", .name = "Rime Frostborn", .family = 49, .skin = .{ 0.90, 0.92, 0.94 }, .mark = .{ 0.66, 0.78, 0.88 }, .iris = .{ 0.70, 0.86, 0.94 }, .hair = .{ 0.88, 0.90, 0.94 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "frostborn-deepwinter", .name = "Deepwinter Frostborn", .family = 49, .skin = .{ 0.72, 0.80, 0.90 }, .mark = .{ 0.42, 0.60, 0.80 }, .iris = .{ 0.50, 0.74, 0.94 }, .hair = .{ 0.70, 0.80, 0.90 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "frostborn-aurora", .name = "Aurora Frostborn", .family = 49, .skin = .{ 0.80, 0.88, 0.92 }, .mark = .{ 0.44, 0.86, 0.72 }, .iris = .{ 0.50, 0.90, 0.78 }, .hair = .{ 0.60, 0.86, 0.80 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "frostborn-hoar", .name = "Hoar Frostborn", .family = 49, .skin = .{ 0.88, 0.90, 0.90 }, .mark = .{ 0.62, 0.70, 0.76 }, .iris = .{ 0.68, 0.80, 0.86 }, .hair = .{ 0.86, 0.88, 0.90 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "frostborn-blue", .name = "Blue Frostborn", .family = 49, .skin = .{ 0.70, 0.82, 0.94 }, .mark = .{ 0.36, 0.58, 0.86 }, .iris = .{ 0.44, 0.70, 0.96 }, .hair = .{ 0.66, 0.78, 0.92 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "frostborn-snowveil", .name = "Snowveil Frostborn", .family = 49, .skin = .{ 0.94, 0.94, 0.96 }, .mark = .{ 0.74, 0.82, 0.90 }, .iris = .{ 0.76, 0.88, 0.96 }, .hair = .{ 0.92, 0.92, 0.96 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "frostborn-still", .name = "Still Frostborn", .family = 49, .skin = .{ 0.78, 0.84, 0.86 }, .mark = .{ 0.52, 0.64, 0.70 }, .iris = .{ 0.60, 0.76, 0.84 }, .hair = .{ 0.74, 0.80, 0.84 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "stonekin-granite", .name = "Granite Stonekin", .family = 50, .skin = .{ 0.56, 0.56, 0.58 }, .mark = .{ 0.36, 0.36, 0.38 }, .iris = .{ 0.46, 0.46, 0.48 }, .hair = .{ 0.40, 0.40, 0.42 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "stonekin-basalt", .name = "Basalt Stonekin", .family = 50, .skin = .{ 0.34, 0.34, 0.36 }, .mark = .{ 0.20, 0.20, 0.22 }, .iris = .{ 0.40, 0.40, 0.42 }, .hair = .{ 0.24, 0.24, 0.26 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "stonekin-sandstone", .name = "Sandstone Stonekin", .family = 50, .skin = .{ 0.76, 0.68, 0.52 }, .mark = .{ 0.54, 0.48, 0.34 }, .iris = .{ 0.56, 0.50, 0.38 }, .hair = .{ 0.60, 0.54, 0.40 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "stonekin-marble", .name = "Marble Stonekin", .family = 50, .skin = .{ 0.88, 0.88, 0.86 }, .mark = .{ 0.66, 0.66, 0.66 }, .iris = .{ 0.60, 0.60, 0.62 }, .hair = .{ 0.84, 0.84, 0.82 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "stonekin-slate", .name = "Slate Stonekin", .family = 50, .skin = .{ 0.44, 0.48, 0.50 }, .mark = .{ 0.28, 0.30, 0.32 }, .iris = .{ 0.44, 0.48, 0.50 }, .hair = .{ 0.34, 0.36, 0.38 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "stonekin-ironvein", .name = "Ironvein Stonekin", .family = 50, .skin = .{ 0.50, 0.46, 0.42 }, .mark = .{ 0.62, 0.42, 0.22 }, .iris = .{ 0.60, 0.46, 0.30 }, .hair = .{ 0.38, 0.34, 0.30 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "stonekin-mossgrown", .name = "Mossgrown Stonekin", .family = 50, .skin = .{ 0.56, 0.58, 0.50 }, .mark = .{ 0.32, 0.44, 0.28 }, .iris = .{ 0.44, 0.52, 0.38 }, .hair = .{ 0.40, 0.46, 0.34 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "stonekin-obsidian", .name = "Obsidian Stonekin", .family = 50, .skin = .{ 0.26, 0.26, 0.30 }, .mark = .{ 0.14, 0.14, 0.18 }, .iris = .{ 0.62, 0.62, 0.68 }, .hair = .{ 0.20, 0.20, 0.24 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "stormcaller-thunder", .name = "Thunder Stormcaller", .family = 51, .skin = .{ 0.72, 0.74, 0.80 }, .mark = .{ 0.50, 0.58, 0.76 }, .iris = .{ 0.72, 0.84, 0.98 }, .hair = .{ 0.40, 0.46, 0.60 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "stormcaller-squall", .name = "Squall Stormcaller", .family = 51, .skin = .{ 0.66, 0.70, 0.76 }, .mark = .{ 0.42, 0.52, 0.66 }, .iris = .{ 0.60, 0.78, 0.92 }, .hair = .{ 0.36, 0.42, 0.54 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "stormcaller-tempest", .name = "Tempest Stormcaller", .family = 51, .skin = .{ 0.60, 0.64, 0.72 }, .mark = .{ 0.36, 0.46, 0.62 }, .iris = .{ 0.56, 0.74, 0.94 }, .hair = .{ 0.30, 0.36, 0.48 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "stormcaller-cloudbreak", .name = "Cloudbreak Stormcaller", .family = 51, .skin = .{ 0.80, 0.82, 0.86 }, .mark = .{ 0.58, 0.66, 0.78 }, .iris = .{ 0.68, 0.82, 0.94 }, .hair = .{ 0.50, 0.56, 0.66 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "stormcaller-monsoon", .name = "Monsoon Stormcaller", .family = 51, .skin = .{ 0.62, 0.68, 0.68 }, .mark = .{ 0.36, 0.50, 0.54 }, .iris = .{ 0.50, 0.74, 0.80 }, .hair = .{ 0.30, 0.40, 0.44 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "stormcaller-duststorm", .name = "Duststorm Stormcaller", .family = 51, .skin = .{ 0.76, 0.68, 0.52 }, .mark = .{ 0.56, 0.48, 0.32 }, .iris = .{ 0.78, 0.70, 0.40 }, .hair = .{ 0.50, 0.44, 0.32 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "stormcaller-seastorm", .name = "Seastorm Stormcaller", .family = 51, .skin = .{ 0.64, 0.72, 0.76 }, .mark = .{ 0.38, 0.54, 0.62 }, .iris = .{ 0.50, 0.78, 0.86 }, .hair = .{ 0.32, 0.44, 0.50 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "stormcaller-nightstorm", .name = "Nightstorm Stormcaller", .family = 51, .skin = .{ 0.48, 0.50, 0.58 }, .mark = .{ 0.28, 0.32, 0.44 }, .iris = .{ 0.58, 0.70, 0.94 }, .hair = .{ 0.24, 0.26, 0.36 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "plantfolk-fern", .name = "Fern Plantfolk", .family = 52, .skin = .{ 0.62, 0.72, 0.50 }, .mark = .{ 0.34, 0.50, 0.28 }, .iris = .{ 0.44, 0.66, 0.36 }, .hair = .{ 0.32, 0.52, 0.30 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "plantfolk-blossom", .name = "Blossom Plantfolk", .family = 52, .skin = .{ 0.82, 0.76, 0.74 }, .mark = .{ 0.84, 0.56, 0.64 }, .iris = .{ 0.56, 0.70, 0.46 }, .hair = .{ 0.80, 0.54, 0.62 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "plantfolk-oak", .name = "Oak Plantfolk", .family = 52, .skin = .{ 0.60, 0.52, 0.40 }, .mark = .{ 0.38, 0.30, 0.20 }, .iris = .{ 0.50, 0.60, 0.32 }, .hair = .{ 0.42, 0.36, 0.24 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "plantfolk-moss", .name = "Moss Plantfolk", .family = 52, .skin = .{ 0.56, 0.64, 0.46 }, .mark = .{ 0.30, 0.42, 0.24 }, .iris = .{ 0.42, 0.60, 0.34 }, .hair = .{ 0.34, 0.46, 0.28 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "plantfolk-kelp", .name = "Kelp Plantfolk", .family = 52, .skin = .{ 0.50, 0.62, 0.54 }, .mark = .{ 0.26, 0.42, 0.36 }, .iris = .{ 0.36, 0.64, 0.50 }, .hair = .{ 0.28, 0.46, 0.38 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "plantfolk-thorn", .name = "Thorn Plantfolk", .family = 52, .skin = .{ 0.50, 0.52, 0.40 }, .mark = .{ 0.30, 0.32, 0.22 }, .iris = .{ 0.60, 0.56, 0.26 }, .hair = .{ 0.32, 0.34, 0.24 }, .pattern = .bark, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "plantfolk-sunflower", .name = "Sunflower Plantfolk", .family = 52, .skin = .{ 0.78, 0.74, 0.50 }, .mark = .{ 0.88, 0.72, 0.24 }, .iris = .{ 0.62, 0.64, 0.30 }, .hair = .{ 0.84, 0.70, 0.26 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "plantfolk-nightshade", .name = "Nightshade Plantfolk", .family = 52, .skin = .{ 0.54, 0.50, 0.58 }, .mark = .{ 0.34, 0.26, 0.44 }, .iris = .{ 0.50, 0.40, 0.66 }, .hair = .{ 0.30, 0.24, 0.40 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "insectfolk-mantis", .name = "Mantis Insectfolk", .family = 53, .skin = .{ 0.54, 0.68, 0.42 }, .mark = .{ 0.32, 0.46, 0.24 }, .iris = .{ 0.76, 0.84, 0.30 }, .hair = .{ 0.30, 0.44, 0.24 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "insectfolk-beetle", .name = "Beetle Insectfolk", .family = 53, .skin = .{ 0.38, 0.36, 0.42 }, .mark = .{ 0.22, 0.20, 0.26 }, .iris = .{ 0.72, 0.60, 0.26 }, .hair = .{ 0.24, 0.22, 0.28 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "insectfolk-moth", .name = "Moth Insectfolk", .family = 53, .skin = .{ 0.72, 0.66, 0.58 }, .mark = .{ 0.52, 0.44, 0.36 }, .iris = .{ 0.64, 0.56, 0.30 }, .hair = .{ 0.58, 0.50, 0.42 }, .pattern = .fur, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "insectfolk-wasp", .name = "Wasp Insectfolk", .family = 53, .skin = .{ 0.76, 0.68, 0.30 }, .mark = .{ 0.26, 0.22, 0.16 }, .iris = .{ 0.80, 0.70, 0.24 }, .hair = .{ 0.30, 0.26, 0.18 }, .pattern = .stripes, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "insectfolk-firefly", .name = "Firefly Insectfolk", .family = 53, .skin = .{ 0.56, 0.60, 0.42 }, .mark = .{ 0.84, 0.86, 0.36 }, .iris = .{ 0.90, 0.92, 0.42 }, .hair = .{ 0.40, 0.44, 0.30 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "insectfolk-dragonfly", .name = "Dragonfly Insectfolk", .family = 53, .skin = .{ 0.50, 0.66, 0.70 }, .mark = .{ 0.30, 0.52, 0.60 }, .iris = .{ 0.46, 0.80, 0.86 }, .hair = .{ 0.30, 0.50, 0.56 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "insectfolk-ant", .name = "Ant Insectfolk", .family = 53, .skin = .{ 0.44, 0.34, 0.28 }, .mark = .{ 0.26, 0.20, 0.16 }, .iris = .{ 0.60, 0.44, 0.22 }, .hair = .{ 0.28, 0.22, 0.18 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "insectfolk-cicada", .name = "Cicada Insectfolk", .family = 53, .skin = .{ 0.60, 0.58, 0.48 }, .mark = .{ 0.38, 0.36, 0.28 }, .iris = .{ 0.66, 0.62, 0.30 }, .hair = .{ 0.40, 0.38, 0.30 }, .pattern = .scales, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "celestial-dawnstar", .name = "Dawnstar Celestial", .family = 54, .skin = .{ 0.92, 0.86, 0.78 }, .mark = .{ 0.90, 0.78, 0.50 }, .iris = .{ 0.78, 0.84, 0.94 }, .hair = .{ 0.86, 0.76, 0.50 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "celestial-nebula", .name = "Nebula Celestial", .family = 54, .skin = .{ 0.78, 0.72, 0.86 }, .mark = .{ 0.60, 0.42, 0.82 }, .iris = .{ 0.66, 0.56, 0.94 }, .hair = .{ 0.56, 0.44, 0.78 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "celestial-comet", .name = "Comet Celestial", .family = 54, .skin = .{ 0.88, 0.90, 0.94 }, .mark = .{ 0.70, 0.80, 0.94 }, .iris = .{ 0.74, 0.86, 0.98 }, .hair = .{ 0.80, 0.86, 0.94 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "celestial-eclipse", .name = "Eclipse Celestial", .family = 54, .skin = .{ 0.56, 0.54, 0.62 }, .mark = .{ 0.34, 0.30, 0.42 }, .iris = .{ 0.88, 0.78, 0.40 }, .hair = .{ 0.28, 0.26, 0.34 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "celestial-moonlit", .name = "Moonlit Celestial", .family = 54, .skin = .{ 0.90, 0.90, 0.94 }, .mark = .{ 0.72, 0.76, 0.88 }, .iris = .{ 0.72, 0.80, 0.94 }, .hair = .{ 0.86, 0.88, 0.92 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "celestial-solaris", .name = "Solaris Celestial", .family = 54, .skin = .{ 0.94, 0.84, 0.60 }, .mark = .{ 0.96, 0.78, 0.30 }, .iris = .{ 0.96, 0.84, 0.38 }, .hair = .{ 0.90, 0.76, 0.34 }, .pattern = .glitter, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "celestial-voidlight", .name = "Voidlight Celestial", .family = 54, .skin = .{ 0.60, 0.58, 0.72 }, .mark = .{ 0.36, 0.30, 0.58 }, .iris = .{ 0.50, 0.42, 0.86 }, .hair = .{ 0.34, 0.30, 0.50 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "celestial-auroral", .name = "Auroral Celestial", .family = 54, .skin = .{ 0.82, 0.90, 0.88 }, .mark = .{ 0.46, 0.88, 0.74 }, .iris = .{ 0.52, 0.92, 0.80 }, .hair = .{ 0.60, 0.86, 0.80 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
    .{ .id = "revenant-graveborn", .name = "Graveborn Revenant", .family = 55, .skin = .{ 0.62, 0.60, 0.56 }, .mark = .{ 0.38, 0.36, 0.34 }, .iris = .{ 0.56, 0.60, 0.50 }, .hair = .{ 0.42, 0.40, 0.38 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.03 }, .{ "cheek_scale", -0.06 } } },
    .{ .id = "revenant-drowned", .name = "Drowned Revenant", .family = 55, .skin = .{ 0.56, 0.62, 0.64 }, .mark = .{ 0.34, 0.42, 0.46 }, .iris = .{ 0.46, 0.62, 0.66 }, .hair = .{ 0.40, 0.46, 0.48 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.052 }, .{ "cheek_scale", -0.03 } } },
    .{ .id = "revenant-burnt", .name = "Burnt Revenant", .family = 55, .skin = .{ 0.44, 0.38, 0.34 }, .mark = .{ 0.26, 0.20, 0.18 }, .iris = .{ 0.64, 0.40, 0.20 }, .hair = .{ 0.28, 0.24, 0.22 }, .pattern = .ash, .sculpt = &.{ .{ "face_overall", 0.074 }, .{ "cheek_scale", 0.0 } } },
    .{ .id = "revenant-frozen", .name = "Frozen Revenant", .family = 55, .skin = .{ 0.76, 0.80, 0.84 }, .mark = .{ 0.50, 0.58, 0.66 }, .iris = .{ 0.60, 0.74, 0.86 }, .hair = .{ 0.74, 0.78, 0.82 }, .pattern = .frost, .sculpt = &.{ .{ "face_overall", 0.096 }, .{ "cheek_scale", 0.03 } } },
    .{ .id = "revenant-bound", .name = "Bound Revenant", .family = 55, .skin = .{ 0.60, 0.56, 0.50 }, .mark = .{ 0.36, 0.32, 0.26 }, .iris = .{ 0.52, 0.48, 0.38 }, .hair = .{ 0.38, 0.34, 0.30 }, .pattern = .runes, .sculpt = &.{ .{ "face_overall", 0.118 }, .{ "cheek_scale", 0.06 } } },
    .{ .id = "revenant-hollow", .name = "Hollow Revenant", .family = 55, .skin = .{ 0.52, 0.50, 0.52 }, .mark = .{ 0.30, 0.28, 0.30 }, .iris = .{ 0.46, 0.50, 0.52 }, .hair = .{ 0.34, 0.32, 0.34 }, .pattern = .cracks, .sculpt = &.{ .{ "face_overall", 0.14 }, .{ "cheek_scale", 0.09 } } },
    .{ .id = "revenant-plaguebound", .name = "Plaguebound Revenant", .family = 55, .skin = .{ 0.56, 0.60, 0.44 }, .mark = .{ 0.32, 0.40, 0.24 }, .iris = .{ 0.60, 0.68, 0.34 }, .hair = .{ 0.36, 0.40, 0.28 }, .pattern = .veins, .sculpt = &.{ .{ "face_overall", 0.162 }, .{ "cheek_scale", 0.12 } } },
    .{ .id = "revenant-sentinel", .name = "Sentinel Revenant", .family = 55, .skin = .{ 0.58, 0.58, 0.62 }, .mark = .{ 0.34, 0.34, 0.40 }, .iris = .{ 0.60, 0.64, 0.76 }, .hair = .{ 0.36, 0.36, 0.42 }, .pattern = .plates, .sculpt = &.{ .{ "face_overall", 0.184 }, .{ "cheek_scale", 0.15 } } },
};

/// Where a tracked landmark sits in the canonical texture, which is how the
/// painting is anchored to a real face rather than to a guess.
fn landmarkUv(landmark: u16) ?[2]f32 {
    for (topology.vertex_landmarks, 0..) |held, at| {
        if (held != landmark) continue;
        return .{ topology.vertex_uvs[at * 2], topology.vertex_uvs[at * 2 + 1] };
    }
    return null;
}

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

/// How strongly the pattern shows at a point, from zero to one. Each pattern
/// is a different function of the point, so two characters sharing colours
/// still read apart.
fn patternAt(pattern: Pattern, seed: u32, x: f32, y: f32) f32 {
    return switch (pattern) {
        .plain => 0,
        .freckles => blk: {
            const spots = octaves(seed, x * 26, y * 26, 2);
            break :blk if (spots > 0.76) (spots - 0.76) * 4 else 0;
        },
        .scales => blk: {
            const row = @floor(y * 34);
            const offset = if (@mod(row, 2) == 0) @as(f32, 0) else 0.5;
            const cell_x = @abs(@mod(x * 26 + offset, 1.0) - 0.5);
            const cell_y = @abs(@mod(y * 34, 1.0) - 0.5);
            break :blk @max(0, 1 - (cell_x + cell_y) * 2.4);
        },
        .stripes => @max(0, @sin(y * 44 + octaves(seed, x * 6, y * 6, 2) * 3)),
        .cracks => blk: {
            const web = @abs(octaves(seed, x * 12, y * 12, 3) - 0.5);
            break :blk if (web < 0.045) (0.045 - web) * 20 else 0;
        },
        .plates => blk: {
            const seam_x = @abs(@mod(x * 7, 1.0) - 0.5);
            const seam_y = @abs(@mod(y * 9, 1.0) - 0.5);
            break :blk if (@min(seam_x, seam_y) < 0.06) 0.85 else 0.12;
        },
        .runes => blk: {
            const glyph = octaves(seed, x * 18, y * 18, 1);
            const band = @abs(@mod(y * 11, 1.0) - 0.5);
            break :blk if (band < 0.12 and glyph > 0.55) 0.9 else 0;
        },
        .veins => blk: {
            const branch = @abs(octaves(seed, x * 8, y * 8, 4) - 0.5);
            break :blk if (branch < 0.03) (0.03 - branch) * 28 else 0;
        },
        .warts => blk: {
            const bumps = octaves(seed, x * 18, y * 18, 2);
            break :blk if (bumps > 0.7) (bumps - 0.7) * 3 else 0;
        },
        .frost => blk: {
            const needle = @abs(octaves(seed, x * 14, y * 14, 3) - 0.5);
            break :blk @max(0, 0.6 - needle * 6) + octaves(seed, x * 40, y * 40, 1) * 0.15;
        },
        .fur => @max(0, @sin(x * 180 + octaves(seed, x * 8, y * 8, 2) * 9) * 0.5 + 0.2),
        .bark => @max(0, @sin(y * 70 + octaves(seed, x * 4, y * 10, 3) * 7) * 0.6),
        .circuit => blk: {
            const trace_x = @abs(@mod(x * 15, 1.0) - 0.5);
            const trace_y = @abs(@mod(y * 15, 1.0) - 0.5);
            const node = octaves(seed, x * 15, y * 15, 1);
            break :blk if ((trace_x < 0.05 and node > 0.4) or (trace_y < 0.05 and node < 0.6)) 0.8 else 0;
        },
        .ash => octaves(seed, x * 20, y * 20, 4) * 0.7,
        .glitter => blk: {
            const grains = lattice(seed, @intFromFloat(x * 512), @intFromFloat(y * 512));
            break :blk if (grains > 0.93) (grains - 0.93) * 10 else 0;
        },
    };
}

/// Where a worn piece grows from and which way it reaches, read from the
/// canonical face model so the geometry sits on the head the engine tracks.
fn wornBase(landmark: u16) [3]f32 {
    return .{
        topology_positions[landmark * 3],
        topology_positions[landmark * 3 + 1],
        topology_positions[landmark * 3 + 2],
    };
}

/// Which way a piece reaches: up and out for an ear, up and back for a horn,
/// up and forward for a tusk, straight up for an antenna, out and back for a
/// fin. The sign of x carries the side.
fn wornReach(part: Part, outward: f32) [3]f32 {
    return switch (part) {
        .ear => .{ outward * 0.35, 1.0, -0.1 },
        .horn => .{ outward * 0.25, 0.95, -0.4 },
        .tusk => .{ outward * 0.1, 0.9, 0.45 },
        .antenna => .{ outward * 0.15, 1.0, 0.0 },
        .fin => .{ outward * 0.8, 0.5, -0.6 },
    };
}

/// Every piece a character wears, as one glb in the canonical face model's own
/// space with the character's own colour on it. Each kind is built from the
/// shape it really is: an ear and a tusk taper to a point, a horn curves back
/// as it rises, an antenna carries a bulb, a fin spreads as rays.
fn buildParts(gpa: std.mem.Allocator, family: Family, character: Character) ![]u8 {
    var positions: std.ArrayList(f32) = .empty;
    var indices: std.ArrayList(u16) = .empty;
    for (family.worn) |worn| {
        for ([_]struct { u16, f32 }{ .{ worn.left, -1 }, .{ worn.right, 1 } }) |side_of| {
            const base = wornBase(side_of[0]);
            const reach = wornReach(worn.part, side_of[1]);
            switch (worn.part) {
                .ear => try mesh.appendHorn(&positions, &indices, gpa, base, reach, worn.reach, worn.spread * 0.5, .{ side_of[1] * 0.2, 0.1, -0.2 }, 7, 10),
                .horn => try mesh.appendHorn(&positions, &indices, gpa, base, reach, worn.reach, worn.spread * 0.55, .{ side_of[1] * 0.35, -0.15, -0.6 }, 9, 12),
                .tusk => try mesh.appendHorn(&positions, &indices, gpa, base, reach, worn.reach, worn.spread * 0.45, .{ side_of[1] * 0.1, 0.1, 0.2 }, 6, 8),
                .antenna => {
                    try mesh.appendHorn(&positions, &indices, gpa, base, reach, worn.reach * 0.82, worn.spread * 0.3, .{ side_of[1] * 0.4, 0, 0 }, 7, 8);
                    const tip: [3]f32 = .{
                        base[0] + reach[0] * worn.reach * 0.86 + side_of[1] * 0.3,
                        base[1] + reach[1] * worn.reach * 0.86,
                        base[2] + reach[2] * worn.reach * 0.86,
                    };
                    try mesh.appendBall(&positions, &indices, gpa, tip, worn.spread * 0.55, 7, 10);
                },
                .fin => {
                    // A fan of rays off the same base, each a flat blade.
                    for ([_]f32{ -0.55, -0.2, 0.2, 0.55 }) |tilt| {
                        const tilted: [3]f32 = .{ reach[0], reach[1] + tilt, reach[2] };
                        try mesh.appendBlade(&positions, &indices, gpa, base, tilted, worn.reach, worn.spread * 0.5, worn.spread * 0.12);
                    }
                },
            }
        }
    }
    return mesh.pack(gpa, positions.items, indices.items, character.mark, "parts");
}

fn byteOf(value: f32) u8 {
    return @intFromFloat(std.math.clamp(value, 0, 1) * 255.0 + 0.5);
}

/// Paints one character's face texture: its skin, the pattern its family
/// carries, the iris colour at the tracked iris, and the lip colour inside the
/// tracked lip ring.
fn paintFace(pixels: []u8, character: Character, age: Age, seed: u32) void {
    const left_iris = landmarkUv(474) orelse [2]f32{ 0.62, 0.42 };
    const right_iris = landmarkUv(469) orelse [2]f32{ 0.38, 0.42 };
    const lip_centre = landmarkUv(13) orelse [2]f32{ 0.5, 0.72 };
    const lip_corner = landmarkUv(61) orelse [2]f32{ 0.38, 0.72 };
    const lip_reach = @abs(lip_centre[0] - lip_corner[0]);

    for (0..side) |row| {
        const v = (@as(f32, @floatFromInt(row)) + 0.5) / @as(f32, @floatFromInt(side));
        for (0..side) |column| {
            const u = (@as(f32, @floatFromInt(column)) + 0.5) / @as(f32, @floatFromInt(side));
            const weight = std.math.clamp(patternAt(character.pattern, seed, u, v), 0, 1);
            var colour: Rgb = .{
                std.math.lerp(character.skin[0], character.mark[0], weight),
                std.math.lerp(character.skin[1], character.mark[1], weight),
                std.math.lerp(character.skin[2], character.mark[2], weight),
            };

            // The lips carry their own colour, drawn inside the tracked ring
            // and faded at its edge so the mouth is not a hard patch.
            const lip_distance = @sqrt((u - lip_centre[0]) * (u - lip_centre[0]) * 1.0 +
                (v - lip_centre[1]) * (v - lip_centre[1]) * 4.0);
            if (lip_reach > 0 and lip_distance < lip_reach) {
                const held = 1 - lip_distance / lip_reach;
                for (0..3) |channel| colour[channel] = std.math.lerp(colour[channel], character.lips[channel], held);
            }

            // Each iris, at the tracked iris landmark, which is where an eye
            // colour belongs rather than wherever a texture happened to put it.
            for ([_][2]f32{ left_iris, right_iris }) |iris| {
                const away = @sqrt((u - iris[0]) * (u - iris[0]) + (v - iris[1]) * (v - iris[1]));
                if (away >= 0.028) continue;
                const held = 1 - away / 0.028;
                for (0..3) |channel| colour[channel] = std.math.lerp(colour[channel], character.iris[channel], held);
            }

            // What age does to a face's own texture: folds from the nose to
            // the mouth, lines at the eye corners and across the brow, and a
            // general loss of evenness where the skin has gone slack.
            if (age.folds > 0 or age.crows > 0 or age.brow > 0 or age.slack > 0) {
                var crease: f32 = 0;
                for ([_]struct { [2]f32, f32 }{
                    .{ .{ lip_corner[0], lip_corner[1] - 0.06 }, age.folds },
                    .{ .{ 1 - lip_corner[0], lip_corner[1] - 0.06 }, age.folds },
                    .{ .{ left_iris[0] + 0.05, left_iris[1] + 0.01 }, age.crows },
                    .{ .{ right_iris[0] - 0.05, right_iris[1] + 0.01 }, age.crows },
                }) |place| {
                    if (place[1] <= 0) continue;
                    const away = @sqrt((u - place[0][0]) * (u - place[0][0]) + (v - place[0][1]) * (v - place[0][1]) * 0.6);
                    if (away > 0.12) continue;
                    const line = @abs(@sin((away + octaves(seed, u * 30, v * 30, 2) * 0.02) * 90));
                    crease = @max(crease, (1 - away / 0.12) * place[1] * line);
                }
                if (age.brow > 0 and v < 0.3) {
                    const band = @abs(@sin(v * 140 + octaves(seed, u * 12, v * 12, 2) * 2));
                    crease = @max(crease, band * age.brow * (1 - v / 0.3) * 0.8);
                }
                if (age.slack > 0) {
                    const sag = (octaves(seed, u * 7, v * 11, 3) - 0.5) * age.slack * 0.3;
                    for (0..3) |channel| colour[channel] = std.math.clamp(colour[channel] + sag, 0, 1);
                }
                for (0..3) |channel| colour[channel] = std.math.clamp(colour[channel] * (1 - crease * 0.35), 0, 1);
            }

            const at = (row * side + column) * 4;
            pixels[at + 0] = byteOf(colour[0]);
            pixels[at + 1] = byteOf(colour[1]);
            pixels[at + 2] = byteOf(colour[2]);
            pixels[at + 3] = 255;
        }
    }
}

/// The sculpt a character draws with: its family's, then its own on top, so a
/// knob a character names twice is the character's own value.
fn writeSculpt(out: *std.Io.Writer, family: Family, character: Character) !void {
    var written: usize = 0;
    for (family.sculpt) |knob| {
        var overridden = false;
        for (character.sculpt) |own| overridden = overridden or std.mem.eql(u8, own[0], knob[0]);
        if (overridden) continue;
        if (written > 0) try out.writeAll(", ");
        try out.print("\"{s}\": {d}", .{ knob[0], knob[1] });
        written += 1;
    }
    for (character.sculpt) |knob| {
        if (written > 0) try out.writeAll(", ");
        try out.print("\"{s}\": {d}", .{ knob[0], knob[1] });
        written += 1;
    }
}

/// The document a character is: nodes over types the engine already carries,
/// chained so each pass reads the one before it.
fn writeManifest(out: *std.Io.Writer, family: Family, character: Character) !void {
    try out.print(
        \\{{
        \\  "glf": "1.0",
        \\  "id": "goss.character.{s}",
        \\  "version": "1.0.0",
        \\  "display_name": "{s}",
        \\  "engine_compat": ">=0.5",
        \\  "capabilities": ["face", "segmentation", "audio_level"],
        \\  "light": {{"direction": [0.0, -0.25, -1.0], "color": [1.0, 0.98, 0.94], "intensity": 0.85, "ambient": 0.3}},
        \\  "parameters": [],
        \\  "nodes": [
        \\
    , .{ character.id, character.name });

    try out.writeAll("    {\"id\": \"sculpt\", \"type\": \"reshape.bank\", \"inputs\": {\"frame\": \"camera\"}, \"params\": {}, \"reshape\": {");
    try writeSculpt(out, family, character);
    try out.writeAll("}},\n");

    var last: []const u8 = "sculpt";
    try out.print("    {{\"id\": \"skin\", \"type\": \"mesh.face\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}}},\n", .{last});
    last = "skin";

    if (family.tints.hair) {
        try out.print("    {{\"id\": \"hair\", \"type\": \"tint.pass\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"tint\": {{\"color\": [{d}, {d}, {d}], \"opacity\": 0.8, \"mask\": \"hair\"}}}},\n", .{ last, character.hair[0], character.hair[1], character.hair[2] });
        last = "hair";
    }
    if (family.tints.lips) {
        try out.print("    {{\"id\": \"mouth\", \"type\": \"tint.pass\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"tint\": {{\"color\": [{d}, {d}, {d}], \"opacity\": 0.65, \"mask\": \"lips\"}}}},\n", .{ last, character.lips[0], character.lips[1], character.lips[2] });
        last = "mouth";
    }
    if (family.tints.iris) {
        try out.print("    {{\"id\": \"eyes\", \"type\": \"tint.pass\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"tint\": {{\"color\": [{d}, {d}, {d}], \"opacity\": 0.75, \"mask\": \"iris\"}}}},\n", .{ last, character.iris[0], character.iris[1], character.iris[2] });
        last = "eyes";
    }
    if (family.tints.teeth) {
        try out.print("    {{\"id\": \"teeth\", \"type\": \"tint.pass\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"tint\": {{\"color\": [0.82, 0.8, 0.66], \"opacity\": 0.5, \"mask\": \"teeth\"}}}},\n", .{last});
        last = "teeth";
    }
    // What the character wears is geometry on the tracked head, not paint: one
    // mesh in the canonical face model's own space, so it holds when a head
    // turns and hides behind the face when it should.
    if (family.worn.len > 0) {
        try out.print("    {{\"id\": \"parts\", \"type\": \"model.gltf\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"anchor\": \"face\"}},\n", .{last});
        // Hair in front of a horn is in front of it: the strand matte keys the
        // camera's own hair back over what the mesh drew.
        try out.writeAll("    {\"id\": \"strands\", \"type\": \"occluder.pass\", \"inputs\": {\"frame\": \"parts\"}, \"params\": {}, \"occluder\": {\"expand\": 0.0, \"softness\": 0.03, \"mask\": \"hair_matte\"}},\n");
        last = "strands";
    }
    if (family.body.len > 0) {
        try out.print("    {{\"id\": \"build\", \"type\": \"reshape.body\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"body\": {{", .{last});
        for (family.body, 0..) |knob, at| {
            if (at > 0) try out.writeAll(", ");
            try out.print("\"{s}\": {d}", .{ knob[0], knob[1] });
        }
        try out.writeAll("}},\n");
        last = "build";
    }
    if (family.stylize) |stylize| {
        try out.print("    {{\"id\": \"style\", \"type\": \"stylize.pass\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"stylize\": {{\"mode\": \"{s}\", \"strength\": {d}}}}},\n", .{ last, stylize.mode, stylize.strength });
        last = "style";
    }
    // The voice reads the camera rather than the pass before it: it changes the
    // microphone, not the frame, and a frame chain threaded through it is a
    // chain that draws nothing.
    if (family.voice) |voice| {
        try out.print("    {{\"id\": \"voice\", \"type\": \"voice.transform\", \"inputs\": {{\"frame\": \"camera\"}}, \"params\": {{}}, \"voice\": {{\"pitch\": {d}, \"formant\": {d}, \"robot\": {d}}}}},\n", .{ voice.pitch, voice.formant, voice.robot });
    }
    try out.print("    {{\"id\": \"look\", \"type\": \"grade.pass\", \"inputs\": {{\"frame\": \"{s}\"}}, \"params\": {{}}, \"grade\": {{\"exposure\": {d}, \"contrast\": {d}, \"saturation\": {d}, \"temperature\": {d}, \"hue\": {d}}}}}\n", .{ last, family.grade.exposure, family.grade.contrast, family.grade.saturation, family.grade.temperature, family.grade.hue });
    try out.writeAll("  ],\n  \"triggers\": []\n}\n");
}

/// Writes one file, or compares it with what is there when checking, so the
/// tree and this table can never drift apart unnoticed.
fn settle(io: std.Io, gpa: std.mem.Allocator, path: []const u8, data: []const u8, checking: bool) !bool {
    if (!checking) {
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
        return true;
    }
    const held = std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(8 << 20)) catch return false;
    defer gpa.free(held);
    return std.mem.eql(u8, held, data);
}

pub fn main(init: std.process.Init) !u8 {
    const gpa = init.arena.allocator();
    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, gpa);
    _ = args.next();
    var checking = false;
    var root: []const u8 = "lenses/characters";
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--check")) checking = true else root = arg;
    }

    const pixels = try gpa.alloc(u8, @as(usize, side) * side * 4);
    var drifted: usize = 0;
    var catalogue: std.Io.Writer.Allocating = .init(gpa);
    try catalogue.writer.writeAll(
        \\# The character catalogue
        \\
        \\Each character is a package of the published lens format over node types
        \\the engine already carries: a sculpt from the reshape bank, a face texture
        \\painted in canonical face-mesh UVs, the regions a character recolours, and
        \\the grade its family wears. Nothing here needed an engine change.
        \\
        \\This page and every package under it are written by the catalogue tool from
        \\one table, so a character is a row rather than a directory.
        \\
        \\| Character | Family | Skin | Pattern |
        \\|---|---|---|---|
        \\
    );

    for (characters, 0..) |character, index| {
        const family = families[character.family];
        const directory = try std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, character.id });
        if (!checking) {
            try std.Io.Dir.cwd().createDirPath(init.io, try std.fmt.allocPrint(gpa, "{s}/assets", .{directory}));
        }

        var document: std.Io.Writer.Allocating = .init(gpa);
        try writeManifest(&document.writer, family, character);
        const manifest_path = try std.fmt.allocPrint(gpa, "{s}/manifest.json", .{directory});
        if (!try settle(init.io, gpa, manifest_path, document.writer.buffered(), checking)) drifted += 1;

        // The seed is the character's place in the table, so the same row
        // paints the same face every time it is generated.
        paintFace(pixels, character, family.age, @intCast(index + 1));
        var encoded: std.ArrayList(u8) = .empty;
        try png.encodeRgba(gpa, &encoded, pixels, side, side);
        const texture_path = try std.fmt.allocPrint(gpa, "{s}/assets/skin.png", .{directory});
        if (!try settle(init.io, gpa, texture_path, encoded.items, checking)) drifted += 1;

        if (family.worn.len > 0) {
            const parts = try buildParts(gpa, family, character);
            const parts_path = try std.fmt.allocPrint(gpa, "{s}/assets/parts.glb", .{directory});
            if (!try settle(init.io, gpa, parts_path, parts, checking)) drifted += 1;
        }

        try catalogue.writer.print("| `{s}` | {s} | {d:.2}, {d:.2}, {d:.2} | {s} |\n", .{
            character.id,         family.name,          character.skin[0],
            character.skin[1],    character.skin[2],    @tagName(character.pattern),
        });
    }

    const catalogue_path = try std.fmt.allocPrint(gpa, "{s}/CATALOGUE.md", .{root});
    if (!try settle(init.io, gpa, catalogue_path, catalogue.writer.buffered(), checking)) drifted += 1;

    if (checking and drifted > 0) {
        std.debug.print("character_catalogue: {d} file(s) differ from the table; run zig build character-catalogue\n", .{drifted});
        return 1;
    }
    std.debug.print("character_catalogue: {s} {d} character(s) across {d} famil(ies)\n", .{
        if (checking) "checked" else "wrote",
        characters.len,
        families.len,
    });
    return 0;
}
