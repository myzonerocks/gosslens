//! Render backend stub for targets without a compiled render stack, such as
//! the CI host running unit tests. Mirrors the real module's surface;
//! every entry point reports the renderer as unavailable. The engine treats
//! that as a configuration the SDK must handle, never a crash.

const std = @import("std");
const math = @import("math");

pub const invalid_handle: u16 = std.math.maxInt(u16);

pub const TextureHandle = struct { idx: u16 = invalid_handle };
pub const VertexBufferHandle = struct { idx: u16 = invalid_handle };
pub const IndexBufferHandle = struct { idx: u16 = invalid_handle };

/// fs_beauty_reshape.sc's own u_facePoints packing - mirrored here so
/// abi.zig's contour slicing compiles identically against the stub.
pub const face_point_vec4_count = 53;
pub const body_reshape_points_vec4_count = 3;
pub const body_reshape_bank_vec4_count = 3;

// Format constants mirrored so the export layer compiles identically
// against the stub and the real binding.
pub const c = struct {
    pub const BGFX_TEXTURE_FORMAT_R8: u32 = 0;
    pub const BGFX_TEXTURE_FORMAT_RG8: u32 = 1;
    pub const BGFX_TEXTURE_FORMAT_BGRA8: u32 = 2;
    pub const BGFX_TEXTURE_FORMAT_RGBA8: u32 = 3;
};

pub const InitOptions = struct {
    native_window_handle: ?*anyopaque,
    width: u32,
    height: u32,
    vsync: bool = true,
};

pub const Nv12Textures = struct {
    y: TextureHandle,
    uv: TextureHandle,
};

pub const PreviewFrame = union(enum) {
    bgra: struct {
        texture: TextureHandle,
    },
    nv12: struct {
        y: TextureHandle,
        uv: TextureHandle,
        conversion: math.color.Conversion,
    },
};

/// The vendor-heap counters the real renderer keeps. No bgfx here, so nothing
/// allocates on it and every figure is zero.
pub fn goss_bgfx_live_bytes() usize {
    return 0;
}

pub fn goss_bgfx_alloc_calls() usize {
    return 0;
}

pub fn goss_bgfx_alloc_bytes() usize {
    return 0;
}

pub const Renderer = struct {
    default_mask_texture: TextureHandle = .{},
    zero_mask_texture: TextureHandle = .{},
    width: u32 = 0,
    height: u32 = 0,
    tile: ?Tile = null,

    pub fn init(gpa: std.mem.Allocator, options: InitOptions) !Renderer {
        _ = gpa;
        _ = options;
        return error.RendererUnavailable;
    }

    pub fn deinit(r: *Renderer) void {
        _ = r;
    }

    pub fn resize(r: *Renderer, width: u32, height: u32) void {
        _ = r;
        _ = width;
        _ = height;
    }

    pub fn wrapExternalRenderTarget(r: *Renderer, pt: *PersistentTexture, width: u16, height: u16, format: u32, native_ptr: usize) ?TextureHandle {
        _ = r;
        _ = pt;
        _ = width;
        _ = height;
        _ = format;
        _ = native_ptr;
        return null;
    }

    pub const PersistentTexture = struct {
        handle: TextureHandle = .{},
        /// Mirrors the real renderer's field so a caller setting it compiles for
        /// every target. This renderer owns nothing either way.
        owns_handle: bool = true,

        /// Holds a handle another owner vends. Nothing to own here.
        pub fn adopt(self: *PersistentTexture, handle: TextureHandle, width: u16, height: u16) void {
            _ = width;
            _ = height;
            self.handle = handle;
        }

        pub fn rebind(self: *PersistentTexture, width: u16, height: u16, format: u32, native_ptr: usize) TextureHandle {
            _ = self;
            _ = width;
            _ = height;
            _ = format;
            _ = native_ptr;
            return .{};
        }

        pub fn deinit(self: *PersistentTexture) void {
            _ = self;
        }

        pub fn uploadCopy(self: *PersistentTexture, r: *Renderer, width: u16, height: u16, format: u32, data: [*]const u8, stride: u32) TextureHandle {
            _ = r;
            _ = width;
            _ = height;
            _ = format;
            _ = data;
            _ = stride;
            return self.handle;
        }
    };

    pub fn createAndroidBeautyRenderTarget(r: *Renderer, width: u16, height: u16, hardware_buffer: *anyopaque) ?TextureHandle {
        _ = r;
        _ = width;
        _ = height;
        _ = hardware_buffer;
        return null;
    }

    pub fn wrapAndroidBeautyOutput(r: *Renderer, width: u16, height: u16, hardware_buffer: *anyopaque) ?TextureHandle {
        _ = r;
        _ = width;
        _ = height;
        _ = hardware_buffer;
        return null;
    }

    pub fn destroyTexture(r: *Renderer, handle: TextureHandle) void {
        _ = r;
        _ = handle;
    }

    pub fn nativeDevice(r: *Renderer) ?*anyopaque {
        _ = r;
        return null;
    }

    pub fn activeBackend(r: *const Renderer) u32 {
        _ = r;
        return 0;
    }

    pub fn isAndroidVulkan(r: *const Renderer) bool {
        _ = r;
        return false;
    }

    pub fn createStaticTexture(width: u16, height: u16, rgba: []const u8) TextureHandle {
        _ = width;
        _ = height;
        _ = rgba;
        return .{};
    }

    pub fn createMaskTexture(width: u16, height: u16, mask: []const u8) TextureHandle {
        _ = width;
        _ = height;
        _ = mask;
        return .{};
    }

    pub const DynamicMask = struct {
        handle: TextureHandle = .{},
        width: u16 = 0,
        height: u16 = 0,

        pub fn upload(self: *DynamicMask, r: *Renderer, width: u16, height: u16, mask: []const u8) TextureHandle {
            _ = r;
            _ = mask;
            self.width = width;
            self.height = height;
            return self.handle;
        }

        pub fn deinit(self: *DynamicMask) void {
            self.* = .{};
        }

        pub fn valid(self: DynamicMask) bool {
            _ = self;
            return false;
        }
    };

    pub fn createDynamicBgraTexture(width: u16, height: u16) TextureHandle {
        _ = width;
        _ = height;
        return .{};
    }

    pub fn updateDynamicBgraTexture(r: *Renderer, handle: TextureHandle, width: u16, height: u16, bgra: []const u8) void {
        _ = r;
        _ = handle;
        _ = width;
        _ = height;
        _ = bgra;
    }

    pub fn passthroughProgram(r: *Renderer) ProgramHandle {
        _ = r;
        return .{};
    }

    pub fn submitPreview(r: *Renderer, view_id: u16, preview: PreviewFrame, rotation_degrees: u32, mirror: bool) void {
        _ = r;
        _ = view_id;
        _ = preview;
        _ = rotation_degrees;
        _ = mirror;
    }

    pub fn submitFaceMesh(r: *Renderer, view_id: u16, background_texture: TextureHandle, mesh_texture: TextureHandle, landmarks: []const f32, frame_width: f32, frame_height: f32, intensity: f32) void {
        _ = r;
        _ = view_id;
        _ = background_texture;
        _ = mesh_texture;
        _ = landmarks;
        _ = frame_width;
        _ = frame_height;
        _ = intensity;
    }

    pub fn submitFaceMaterial(r: *Renderer, view_id: u16, background_texture: TextureHandle, material_texture: TextureHandle, mask_texture: TextureHandle, landmarks: []const f32, frame_width: f32, frame_height: f32, opacity: f32, blend: f32) void {
        _ = r;
        _ = view_id;
        _ = background_texture;
        _ = material_texture;
        _ = mask_texture;
        _ = landmarks;
        _ = frame_width;
        _ = frame_height;
        _ = opacity;
        _ = blend;
    }

    pub fn submitFaceSwap(r: *Renderer, view_id: u16, background_texture: TextureHandle, donor_texture: TextureHandle, mask_texture: TextureHandle, landmarks: []const f32, frame_width: f32, frame_height: f32, opacity: f32, feather: f32) void {
        _ = r;
        _ = view_id;
        _ = background_texture;
        _ = donor_texture;
        _ = mask_texture;
        _ = landmarks;
        _ = frame_width;
        _ = frame_height;
        _ = opacity;
        _ = feather;
    }

    pub fn submitLashMesh(r: *Renderer, view_id: u16, background_texture: TextureHandle, landmarks: []const f32, frame_width: f32, frame_height: f32, color: [4]f32, length: f32, curl: f32) void {
        _ = r;
        _ = view_id;
        _ = background_texture;
        _ = landmarks;
        _ = frame_width;
        _ = frame_height;
        _ = color;
        _ = length;
        _ = curl;
    }

    pub fn clearComposite(view_id: u16, target: OffscreenTarget, width: u16, height: u16) void {
        _ = view_id;
        _ = target;
        _ = width;
        _ = height;
    }

    pub fn submitLayoutSource(r: *Renderer, view_id: u16, source_tex: TextureHandle, target: OffscreenTarget, dx: u16, dy: u16, dw: u16, dh: u16) void {
        _ = r;
        _ = view_id;
        _ = source_tex;
        _ = target;
        _ = dx;
        _ = dy;
        _ = dw;
        _ = dh;
    }

    pub fn submitCompositeSource(r: *Renderer, view_id: u16, source_tex: TextureHandle, mask_tex: TextureHandle, target: OffscreenTarget, dx: u16, dy: u16, dw: u16, dh: u16, params: [4]f32, chroma: [4]f32) void {
        _ = r;
        _ = view_id;
        _ = source_tex;
        _ = mask_tex;
        _ = target;
        _ = dx;
        _ = dy;
        _ = dw;
        _ = dh;
        _ = params;
        _ = chroma;
    }

    pub fn submitSpriteAtRect(r: *Renderer, view_id: u16, sprite_tex: TextureHandle, dx: u16, dy: u16, dw: u16, dh: u16, opacity: f32, source_alpha: bool) void {
        _ = r;
        _ = view_id;
        _ = sprite_tex;
        _ = dx;
        _ = dy;
        _ = dw;
        _ = dh;
        _ = opacity;
        _ = source_alpha;
    }

    pub fn submitSpriteRotated(r: *Renderer, view_id: u16, sprite_tex: TextureHandle, cx: f32, cy: f32, hw: f32, hh: f32, rotation: f32, aspect: f32, opacity: f32, source_alpha: bool, uv: [4]f32, rows_down: bool) void {
        _ = uv;
        _ = rows_down;
        _ = r;
        _ = view_id;
        _ = sprite_tex;
        _ = cx;
        _ = cy;
        _ = hw;
        _ = hh;
        _ = rotation;
        _ = aspect;
        _ = opacity;
        _ = source_alpha;
    }

    pub fn setLayoutViewport(view_id: u16, target: OffscreenTarget, dx: u16, dy: u16, dw: u16, dh: u16) void {
        _ = view_id;
        _ = target;
        _ = dx;
        _ = dy;
        _ = dw;
        _ = dh;
    }

    pub fn submitShaderPass(r: *Renderer, view_id: u16, program: ProgramHandle, input_texture: TextureHandle, mask_texture: TextureHandle) void {
        _ = r;
        _ = view_id;
        _ = program;
        _ = input_texture;
        _ = mask_texture;
    }

    pub fn submitShaderPassGenerated(r: *Renderer, view_id: u16, program: ProgramHandle, input_texture: TextureHandle, mask_texture: TextureHandle, generated_texture: TextureHandle) void {
        _ = r;
        _ = view_id;
        _ = program;
        _ = input_texture;
        _ = mask_texture;
        _ = generated_texture;
    }

    pub fn submitBrush(r: *Renderer, view_id: u16, verts: [*]const f32, vertex_count: u32, additive: bool) void {
        _ = r;
        _ = view_id;
        _ = verts;
        _ = vertex_count;
        _ = additive;
    }

    pub fn submitLutPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, lut_texture: TextureHandle) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = lut_texture;
    }

    pub const BlendScene = struct {
        background: TextureHandle,
        depth: ?TextureHandle = null,
        strands: ?TextureHandle = null,
        ground: bool = false,
        strength: f32 = 1,
        camera: [3]f32 = .{ 1, 0, 0 },
        cast: [4]f32 = .{ 0, 1, 6, 0.45 },
        relight: [4]f32 = .{ 0, 0, 0, 0 },
        look: [3]f32 = .{ 0, 0, 0 },
        reflect: f32 = 0,
        smear: [3]f32 = .{ 0, 0, 0 },
        tone: [4]f32 = .{ 0, 0, 0, 0 },
        certainty: f32 = 1,
        covers: bool = false,
        stand_at: f32 = 1,
        focus: f32 = 0,
        person: i32 = -1,
        people: [4][4]f32 = @splat(.{ 0, 0, 0, 0 }),
        people_count: u32 = 0,
        region: ?TextureHandle = null,
    };

    pub fn submitBlendPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, scene: BlendScene) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = scene;
    }

    pub fn submitJoinPass(r: *Renderer, view_id: u16, from_texture: TextureHandle, to_texture: TextureHandle, recipe: [4]f32, flash_color: [3]f32, from_rect: [4]f32, to_rect: [4]f32, grade: [4]f32) void {
        _ = r;
        _ = view_id;
        _ = from_texture;
        _ = to_texture;
        _ = recipe;
        _ = flash_color;
        _ = from_rect;
        _ = to_rect;
        _ = grade;
    }

    pub const ImportedTransition = enum(u8) { fade, paper_tear, film_burn, digital_glitch, luma_wipe, swirl };

    pub fn submitImportedTransitionPass(r: *Renderer, view_id: u16, which: ImportedTransition, from_texture: TextureHandle, to_texture: TextureHandle, recipe: [4]f32, ratio: f32, knob: [4]f32, auxiliary: ?TextureHandle) void {
        _ = auxiliary;
        _ = r;
        _ = view_id;
        _ = which;
        _ = ratio;
        _ = from_texture;
        _ = to_texture;
        _ = recipe;
        _ = knob;
    }

    pub fn submitBlurPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, step: [2]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = step;
    }

    pub fn submitDofPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, depth_texture: TextureHandle, focus: f32, strength: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = depth_texture;
        _ = focus;
        _ = strength;
    }

    pub fn submitFogPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, depth_texture: TextureHandle, color: [3]f32, density: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = depth_texture;
        _ = color;
        _ = density;
    }

    pub fn submitOutlinePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, depth_texture: TextureHandle, color: [3]f32, threshold: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = depth_texture;
        _ = color;
        _ = threshold;
    }

    pub fn submitTintPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, color: [3]f32, opacity: f32, mode: u8, finish: u8) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = color;
        _ = opacity;
        _ = mode;
        _ = finish;
    }

    pub fn submitSmoothPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, amount: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = amount;
    }

    pub fn submitOccluderPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, restore_texture: TextureHandle, mask_texture: TextureHandle, params: [4]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = restore_texture;
        _ = mask_texture;
        _ = params;
    }

    pub fn submitCutoutPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, color: [3]f32, softness: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = color;
        _ = softness;
    }

    pub fn submitCutoutSticker(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, softness: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = softness;
    }

    pub fn submitRetouchPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, mode: f32, amount: f32, lines: f32, angle: f32, texture: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = mode;
        _ = amount;
        _ = lines;
        _ = angle;
        _ = texture;
    }

    pub fn submitMatteRefinePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, matte_texture: TextureHandle, params: [3]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = matte_texture;
        _ = params;
    }

    pub fn submitTrailPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, prev_texture: TextureHandle, amount: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = prev_texture;
        _ = amount;
    }

    pub fn submitSsrPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, depth_texture: TextureHandle, strength: f32, plane: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = depth_texture;
        _ = strength;
        _ = plane;
    }

    pub fn submitEnvPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, top: [3]f32, bottom: [3]f32, intensity: f32, pitch: f32, yaw: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = top;
        _ = bottom;
        _ = intensity;
        _ = pitch;
        _ = yaw;
    }

    pub fn submitEnvmapPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, env_texture: TextureHandle, mask_texture: TextureHandle, rot: [3][4]f32, intensity: f32, aspect: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = env_texture;
        _ = mask_texture;
        _ = rot;
        _ = intensity;
        _ = aspect;
    }

    pub fn submitGradePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, grade: [12]f32, mask_texture: TextureHandle, masked: bool) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = grade;
        _ = mask_texture;
        _ = masked;
    }

    pub fn submitDehazePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, strength: f32, texel_w: f32, texel_h: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = strength;
        _ = texel_w;
        _ = texel_h;
    }

    pub fn submitRelightPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, params3: [3]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = params3;
    }

    pub fn submitGlarePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, strength: f32, threshold: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = strength;
        _ = threshold;
    }

    pub fn submitVignettePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, strength: f32, radius: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = strength;
        _ = radius;
    }

    pub fn submitTaaPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, history_texture: TextureHandle, blend: f32, clamp_history: bool, texel_w: f32, texel_h: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = history_texture;
        _ = blend;
        _ = clamp_history;
        _ = texel_w;
        _ = texel_h;
    }

    pub fn submitUpscalePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, source_w: f32, source_h: f32, sharpness: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = source_w;
        _ = source_h;
        _ = sharpness;
    }

    pub const EnvBinding = struct { texture: TextureHandle, sh: [28]f32, params: [4]f32 };

    pub fn createEnvTexture(gpa: std.mem.Allocator, width: u16, height: u16, rgba: []const u8) !struct { texture: TextureHandle, mips: u8 } {
        _ = gpa;
        _ = width;
        _ = height;
        _ = rgba;
        return .{ .texture = .{}, .mips = 1 };
    }

    pub fn createOffscreenTargetMsaa(width: u16, height: u16, hdr: bool, samples: u8) !OffscreenTarget {
        _ = hdr;
        _ = samples;
        return createOffscreenTarget(width, height);
    }

    pub fn submitFxaaPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, strength: f32, threshold: f32, texel_w: f32, texel_h: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = strength;
        _ = threshold;
        _ = texel_w;
        _ = texel_h;
    }

    pub fn submitGrainPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, amount: f32, size: f32, seed: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = amount;
        _ = size;
        _ = seed;
    }

    pub fn submitFlarePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, params: *const [4]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = params;
    }

    pub fn submitVolumePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, rect: *const [4]f32, params: *const [4]f32, color: *const [4]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = rect;
        _ = params;
        _ = color;
    }

    pub fn submitLowLightPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, strength: f32, denoise: f32, texel_w: f32, texel_h: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = strength;
        _ = denoise;
        _ = texel_w;
        _ = texel_h;
    }

    pub fn submitUndistortPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, k1: f32, k2: f32, strength: f32, aspect: f32, cx: f32, cy: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = k1;
        _ = k2;
        _ = strength;
        _ = aspect;
        _ = cx;
        _ = cy;
    }

    pub fn submitAwbPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, gains: [3]f32, strength: f32, black: f32, white: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = gains;
        _ = strength;
        _ = black;
        _ = white;
    }

    pub fn submitStabilizePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, shift: [2]f32, inset: f32, strength: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = shift;
        _ = inset;
        _ = strength;
    }

    pub fn submitZoomPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, factor: f32, cx: f32, cy: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = factor;
        _ = cx;
        _ = cy;
    }

    pub fn submitDereflectPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, strength: f32, texel_w: f32, texel_h: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = strength;
        _ = texel_w;
        _ = texel_h;
    }

    pub fn submitHarmonizePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, fg_mean: [3]f32, fg_std: [3]f32, bg_mean: [3]f32, bg_std: [3]f32, strength: f32, direction: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = fg_mean;
        _ = fg_std;
        _ = bg_mean;
        _ = bg_std;
        _ = strength;
        _ = direction;
    }

    pub fn submitInpaintPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, radius: f32, aspect: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = radius;
        _ = aspect;
    }

    pub fn submitInpaintCoherence(r: *Renderer, view_id: u16, fresh_texture: TextureHandle, prev_texture: TextureHandle, mask_texture: TextureHandle, coherence: f32) void {
        _ = r;
        _ = view_id;
        _ = fresh_texture;
        _ = prev_texture;
        _ = mask_texture;
        _ = coherence;
    }

    pub fn submitRollingPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, skew_x: f32, skew_y: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = skew_x;
        _ = skew_y;
    }

    pub fn submitParallaxPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, depth_texture: TextureHandle, shift_x: f32, shift_y: f32, focus: f32, fill: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = depth_texture;
        _ = shift_x;
        _ = shift_y;
        _ = focus;
        _ = fill;
    }

    pub fn submitStylizePass(r: *Renderer, view_id: u16, input_texture: TextureHandle, params: [4]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = params;
    }

    pub fn submitWarpPass(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, warp: [4]f32, params: [4]f32, extra: [4]f32, points: *const [8][4]f32, fall: *const [8][4]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = warp;
        _ = params;
        _ = extra;
        _ = points;
        _ = fall;
    }

    pub fn submitEdgeSobel(r: *Renderer, view_id: u16, input_texture: TextureHandle, params: [4]f32, texel: [2]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = params;
        _ = texel;
    }

    pub fn submitEdgeNms(r: *Renderer, view_id: u16, input_texture: TextureHandle, params: [4]f32, texel: [2]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = params;
        _ = texel;
    }

    pub fn submitEdgeHyst(r: *Renderer, view_id: u16, input_texture: TextureHandle, params: [4]f32, texel: [2]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = params;
        _ = texel;
    }

    pub fn submitBloomExtract(r: *Renderer, view_id: u16, input_texture: TextureHandle, params: [4]f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = params;
    }

    pub fn submitBloomComposite(r: *Renderer, view_id: u16, base_texture: TextureHandle, bloom_texture: TextureHandle, params: [4]f32) void {
        _ = r;
        _ = view_id;
        _ = base_texture;
        _ = bloom_texture;
        _ = params;
    }

    pub fn submitBeautyFace(r: *Renderer, view_id: u16, input_texture: TextureHandle, mean_texture: TextureHandle, lookup_gray: TextureHandle, lookup_origin: TextureHandle, lookup_skin: TextureHandle, lookup_custom: TextureHandle, smooth_amount: f32, whiten_amount: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mean_texture;
        _ = lookup_gray;
        _ = lookup_origin;
        _ = lookup_skin;
        _ = lookup_custom;
        _ = smooth_amount;
        _ = whiten_amount;
    }

    pub fn submitBeautyReshape(r: *Renderer, view_id: u16, input_texture: TextureHandle, face_points: *const [face_point_vec4_count * 4]f32, aspect_ratio: f32, thin_face_amount: f32, big_eye_amount: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = face_points;
        _ = aspect_ratio;
        _ = thin_face_amount;
        _ = big_eye_amount;
    }

    pub fn submitReshapeBank(r: *Renderer, view_id: u16, input_texture: TextureHandle, face_points: *const [face_point_vec4_count * 4]f32, hubs: [4]f32, bank: *const [70]f32, aspect_ratio: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = face_points;
        _ = hubs;
        _ = bank;
        _ = aspect_ratio;
    }

    pub fn submitReshapeBody(r: *Renderer, view_id: u16, input_texture: TextureHandle, mask_texture: TextureHandle, points: *const [body_reshape_points_vec4_count * 4]f32, bank: *const [12]f32, aspect_ratio: f32) void {
        _ = r;
        _ = view_id;
        _ = input_texture;
        _ = mask_texture;
        _ = points;
        _ = bank;
        _ = aspect_ratio;
    }

    // 111 tracked points, two floats each - makeup_mesh.canonical_uv.len
    // in the real module, mirrored as a literal here rather than
    // importing makeup_mesh into a stub that otherwise has zero
    // dependencies of its own.
    pub fn submitMakeup(r: *Renderer, view_id: u16, background_texture: TextureHandle, makeup_texture: TextureHandle, uv_buffer: VertexBufferHandle, positions: *const [222]f32, intensity: f32) void {
        _ = r;
        _ = view_id;
        _ = background_texture;
        _ = makeup_texture;
        _ = uv_buffer;
        _ = positions;
        _ = intensity;
    }

    pub fn makeupLipstickUvBuffer(r: *const Renderer) VertexBufferHandle {
        _ = r;
        return .{};
    }

    pub fn makeupBlushUvBuffer(r: *const Renderer) VertexBufferHandle {
        _ = r;
        return .{};
    }

    pub const ModelMesh = struct {
        vertex_buffer: VertexBufferHandle = .{},
        index_buffer: IndexBufferHandle = .{},
        index_count: u32 = 0,
        dynamic: bool = false,
        lit: bool = false,
    };

    pub fn createModelMesh(r: *Renderer, positions: []const [3]f32, indices: []const u32) !ModelMesh {
        _ = r;
        _ = positions;
        _ = indices;
        return error.RendererUnavailable;
    }

    pub fn createLitDynamicModelMesh(r: *Renderer, positions: []const [3]f32, normals: []const [3]f32, indices: []const u32) !ModelMesh {
        _ = r;
        _ = positions;
        _ = normals;
        _ = indices;
        return error.RendererUnavailable;
    }

    pub fn updateLitModelMesh(r: *Renderer, mesh: ModelMesh, positions: []const [3]f32, normals: []const [3]f32) void {
        _ = r;
        _ = mesh;
        _ = positions;
        _ = normals;
    }

    pub fn createLitModelMesh(r: *Renderer, positions: []const [3]f32, normals: []const [3]f32, indices: []const u32) !ModelMesh {
        _ = r;
        _ = positions;
        _ = normals;
        _ = indices;
        return error.RendererUnavailable;
    }

    pub fn createDynamicModelMesh(r: *Renderer, positions: []const [3]f32, indices: []const u32) !ModelMesh {
        _ = r;
        _ = positions;
        _ = indices;
        return error.RendererUnavailable;
    }

    pub fn updateModelMesh(r: *Renderer, mesh: ModelMesh, positions: []const [3]f32) void {
        _ = r;
        _ = mesh;
        _ = positions;
    }

    pub fn destroyModelMesh(mesh: ModelMesh) void {
        _ = mesh;
    }

    pub fn submitModel(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ModelMesh, model_matrix: math.Mat4, base_color: [4]f32, aspect_ratio: f32) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = model_matrix;
        _ = base_color;
        _ = aspect_ratio;
    }

    pub fn drawModelMesh(r: *Renderer, mesh_view: u8, mesh: ModelMesh, model_matrix: math.Mat4, base_color: [4]f32, aspect_ratio: f32) void {
        _ = r;
        _ = mesh_view;
        _ = mesh;
        _ = model_matrix;
        _ = base_color;
        _ = aspect_ratio;
    }

    pub const ShadowMap = struct { size: u16 = 0, texture: TextureHandle = .{} };
    pub const ShadowBinding = struct { texture: TextureHandle, light_vp: math.Mat4, params: [4]f32 };

    pub fn shadowFlipY() f32 {
        return -0.5;
    }

    pub fn createShadowMap(size: u16) !ShadowMap {
        return .{ .size = size };
    }

    pub fn destroyShadowMap(sm: ShadowMap) void {
        _ = sm;
    }

    pub fn lightViewProj(direction: [3]f32) math.Mat4 {
        _ = direction;
        return math.Mat4.identity;
    }

    pub fn beginShadowPass(view_id: u16, sm: ShadowMap, light_vp: math.Mat4) void {
        _ = view_id;
        _ = sm;
        _ = light_vp;
    }

    pub fn drawShadowCaster(r: *Renderer, view_id: u16, mesh: ModelMesh, model_matrix: math.Mat4) void {
        _ = r;
        _ = view_id;
        _ = mesh;
        _ = model_matrix;
    }

    pub const body_occluder_bound = 32;

    pub fn beginChain(r: *Renderer) void {
        _ = r;
    }

    pub fn setBodyOccluder(r: *Renderer, bones: []const math.Mat4) void {
        _ = r;
        _ = bones;
    }

    pub fn clearBodyOccluder(r: *Renderer) void {
        _ = r;
    }

    pub fn setHeadOccluder(r: *Renderer, head_to_world: math.Mat4) void {
        _ = r;
        _ = head_to_world;
    }

    pub fn clearHeadOccluder(r: *Renderer) void {
        _ = r;
    }

    pub fn submitLitModel(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ModelMesh, model_matrix: math.Mat4, base_color: [4]f32, light: [16]f32, material: [8]f32, aspect_ratio: f32, shadow: ?ShadowBinding, env: ?EnvBinding) void {
        _ = shadow;
        _ = env;
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = model_matrix;
        _ = base_color;
        _ = light;
        _ = material;
        _ = aspect_ratio;
    }

    pub fn drawLitModelMesh(r: *Renderer, mesh_view: u8, mesh: ModelMesh, model_matrix: math.Mat4, base_color: [4]f32, light: [16]f32, material: [8]f32, aspect_ratio: f32, shadow: ?ShadowBinding, env: ?EnvBinding) void {
        _ = shadow;
        _ = env;
        _ = r;
        _ = mesh_view;
        _ = mesh;
        _ = model_matrix;
        _ = base_color;
        _ = light;
        _ = material;
        _ = aspect_ratio;
    }

    pub fn submitParticleMeshes(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ModelMesh, positions: []const f32, scale: f32, base_color: [4]f32, aspect_ratio: f32) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = positions;
        _ = scale;
        _ = base_color;
        _ = aspect_ratio;
    }

    pub fn submitParticleMeshesInstanced(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ModelMesh, positions: []const f32, scale: f32, base_color: [4]f32, aspect_ratio: f32) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = positions;
        _ = scale;
        _ = base_color;
        _ = aspect_ratio;
    }

    pub const SkinnedMesh = struct {
        position_buffer: TextureHandle = .{},
        index_buffer: IndexBufferHandle = .{},
        vertex_count: u32 = 0,
        index_count: u32 = 0,
        lit: bool = false,
    };

    pub fn createSkinnedMesh(r: *Renderer, vertex_count: u32, indices: []const u32) !SkinnedMesh {
        _ = r;
        _ = vertex_count;
        _ = indices;
        return error.RendererUnavailable;
    }

    pub fn createLitSkinnedMesh(r: *Renderer, vertex_count: u32, indices: []const u32) !SkinnedMesh {
        _ = r;
        _ = vertex_count;
        _ = indices;
        return error.RendererUnavailable;
    }

    pub fn updateSkinnedMesh(r: *Renderer, mesh: SkinnedMesh, positions: []const [3]f32) void {
        _ = r;
        _ = mesh;
        _ = positions;
    }

    pub fn updateLitSkinnedMesh(r: *Renderer, mesh: SkinnedMesh, positions: []const [3]f32, normals: []const [3]f32) void {
        _ = r;
        _ = mesh;
        _ = positions;
        _ = normals;
    }

    pub fn destroySkinnedMesh(mesh: SkinnedMesh) void {
        _ = mesh;
    }

    pub fn drawSkinnedMesh(r: *Renderer, mesh_view: u8, mesh: SkinnedMesh, model_matrix: math.Mat4, base_color: [4]f32, aspect_ratio: f32) void {
        _ = r;
        _ = mesh_view;
        _ = mesh;
        _ = model_matrix;
        _ = base_color;
        _ = aspect_ratio;
    }

    pub fn drawLitSkinnedMesh(r: *Renderer, mesh_view: u8, mesh: SkinnedMesh, model_matrix: math.Mat4, base_color: [4]f32, light: [16]f32, material: [8]f32, aspect_ratio: f32, shadow: ?ShadowBinding, env: ?EnvBinding) void {
        _ = r;
        _ = mesh_view;
        _ = mesh;
        _ = model_matrix;
        _ = base_color;
        _ = light;
        _ = material;
        _ = aspect_ratio;
        _ = shadow;
        _ = env;
    }

    pub fn uploadNv12(r: *Renderer, width: u16, height: u16, y: [*]const u8, y_stride: u32, uv: [*]const u8, uv_stride: u32) !Nv12Textures {
        _ = r;
        _ = width;
        _ = height;
        _ = y;
        _ = y_stride;
        _ = uv;
        _ = uv_stride;
        return error.RendererUnavailable;
    }

    pub fn uploadRgba(r: *Renderer, width: u16, height: u16, format: u32, rgba: [*]const u8, stride: u32) !TextureHandle {
        _ = r;
        _ = width;
        _ = height;
        _ = format;
        _ = rgba;
        _ = stride;
        return error.RendererUnavailable;
    }

    pub fn submitHardwareBuffer(r: *Renderer, hardware_buffer: *anyopaque, width: u32, height: u32, conversion: math.color.Conversion) !TextureHandle {
        _ = r;
        _ = hardware_buffer;
        _ = width;
        _ = height;
        _ = conversion;
        return error.Unsupported;
    }

    pub fn touch(r: *Renderer) void {
        _ = r;
    }

    pub fn frame(r: *Renderer) u32 {
        _ = r;
        return 0;
    }

    pub fn requestScreenshot(r: *Renderer, path: [*:0]const u8) void {
        _ = r;
        _ = path;
    }

    pub fn readTexture(texture: TextureHandle, data: [*]u8) u32 {
        _ = texture;
        _ = data;
        return 0;
    }

    pub const ClothMesh = struct {
        position_buffer: TextureHandle = .{},
        index_buffer: TextureHandle = .{},
        vertex_count: u32 = 0,
        index_count: u32 = 0,
        lit: bool = false,
    };

    pub fn createLitClothMesh(r: *Renderer, cols: u32, rows: u32) !ClothMesh {
        _ = r;
        _ = cols;
        _ = rows;
        return .{};
    }

    pub fn updateLitClothMesh(r: *Renderer, mesh: ClothMesh, positions: []const f32, cols: u32, rows: u32) void {
        _ = r;
        _ = mesh;
        _ = positions;
        _ = cols;
        _ = rows;
    }

    pub fn createClothMesh(r: *Renderer, cols: u32, rows: u32) !ClothMesh {
        _ = r;
        _ = cols;
        _ = rows;
        return .{};
    }

    pub fn createSoftMesh(r: *Renderer, vertex_count: u32, indices: []const u32) !ClothMesh {
        _ = r;
        _ = vertex_count;
        _ = indices;
        return .{};
    }

    pub fn updateClothMesh(r: *Renderer, mesh: ClothMesh, positions: []const f32) void {
        _ = r;
        _ = mesh;
        _ = positions;
    }

    pub fn destroyClothMesh(mesh: ClothMesh) void {
        _ = mesh;
    }

    pub const ParticleMesh = struct {
        position_buffer: TextureHandle = .{},
        vertex_count: u32 = 0,
    };

    pub const GpuParticleSim = struct {
        state_buffer: TextureHandle = .{},
        billboard: ParticleMesh = .{},
        count: u32 = 0,
        seeded: bool = false,
    };

    pub const ParticleForces = struct {
        drag: f32 = 0,
        turbulence: f32 = 0,
        wind: [3]f32 = .{ 0, 0, 0 },
        curl: f32 = 0,
        attract: [3]f32 = .{ 0, 0, 0 },
        attract_strength: f32 = 0,
        vortex: f32 = 0,
    };

    pub fn createGpuParticleSim(r: *Renderer, count: u32) ?GpuParticleSim {
        _ = r;
        _ = count;
        return null;
    }

    pub fn dispatchGpuParticles(r: *Renderer, view: u16, sim: *GpuParticleSim, dt: f32, gravity: f32, speed: f32, lifetime: f32, forces: ParticleForces) void {
        _ = r;
        _ = view;
        _ = sim;
        _ = dt;
        _ = gravity;
        _ = speed;
        _ = lifetime;
        _ = forces;
    }

    pub fn destroyGpuParticleSim(sim: GpuParticleSim) void {
        _ = sim;
    }

    pub fn createParticleMesh(r: *Renderer, count: u32, fade: bool) !ParticleMesh {
        _ = r;
        _ = count;
        _ = fade;
        return .{};
    }

    pub fn updateParticleMesh(r: *Renderer, mesh: ParticleMesh, positions: []const f32) void {
        _ = r;
        _ = mesh;
        _ = positions;
    }

    pub fn updateParticleMeshFaded(r: *Renderer, mesh: ParticleMesh, faded: []const f32) void {
        _ = r;
        _ = mesh;
        _ = faded;
    }

    pub fn destroyParticleMesh(mesh: ParticleMesh) void {
        _ = mesh;
    }

    pub fn defaultSpriteTexture(r: *const Renderer) TextureHandle {
        _ = r;
        return .{};
    }

    pub fn submitParticles(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ParticleMesh, base_color: [4]f32, cool_color: [4]f32, aspect_ratio: f32, fade: bool, particle_params: [4]f32, particle_fx: [4]f32, glow: bool, sprite_texture: TextureHandle) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = base_color;
        _ = cool_color;
        _ = aspect_ratio;
        _ = fade;
        _ = particle_params;
        _ = particle_fx;
        _ = glow;
        _ = sprite_texture;
    }

    pub fn submitRibbons(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ParticleMesh, base_color: [4]f32, aspect_ratio: f32) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = base_color;
        _ = aspect_ratio;
    }

    pub fn submitSplats(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ParticleMesh, aspect_ratio: f32, scissor: ?[4]u16) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = aspect_ratio;
        _ = scissor;
    }

    pub const HairMesh = struct {
        position_buffer: TextureHandle = .{},
        index_buffer: TextureHandle = .{},
        vertex_count: u32 = 0,
        index_count: u32 = 0,
    };

    pub fn createHairMesh(r: *Renderer, strand_count: u32, verts: u32) !HairMesh {
        _ = r;
        _ = strand_count;
        _ = verts;
        return .{};
    }

    pub fn updateHairMesh(r: *Renderer, mesh: HairMesh, positions: []const f32) void {
        _ = r;
        _ = mesh;
        _ = positions;
    }

    pub fn destroyHairMesh(mesh: HairMesh) void {
        _ = mesh;
    }

    pub fn submitHair(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: HairMesh, base_color: [4]f32, aspect_ratio: f32) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = base_color;
        _ = aspect_ratio;
    }

    pub fn submitCloth(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ClothMesh, base_color: [4]f32, aspect_ratio: f32, worn_on: ?math.Mat4, light: [16]f32) void {
        _ = worn_on;
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = base_color;
        _ = aspect_ratio;
        _ = light;
    }

    pub fn submitModelWithCamera(r: *Renderer, blit_view: u8, mesh_view: u8, input_texture: TextureHandle, mesh: ModelMesh, model_matrix: math.Mat4, view: math.Mat4, projection: math.Mat4, base_color: [4]f32) void {
        _ = r;
        _ = blit_view;
        _ = mesh_view;
        _ = input_texture;
        _ = mesh;
        _ = model_matrix;
        _ = view;
        _ = projection;
        _ = base_color;
    }

    pub fn createWindowTarget(nwh: *anyopaque, width: u16, height: u16) !OffscreenTarget {
        _ = nwh;
        _ = width;
        _ = height;
        return error.FrameBufferCreate;
    }

    pub fn createReadbackTexture(width: u16, height: u16) !TextureHandle {
        _ = width;
        _ = height;
        return .{};
    }

    pub fn blitTexture(view_id: u8, dst: TextureHandle, src: TextureHandle, width: u16, height: u16) void {
        _ = view_id;
        _ = dst;
        _ = src;
        _ = width;
        _ = height;
    }

    pub fn currentShaderProfileTag() ![]const u8 {
        return error.RendererUnavailable;
    }

    pub fn loadLensProgram(fs_bytes: []const u8) !ProgramHandle {
        _ = fs_bytes;
        return error.RendererUnavailable;
    }

    pub fn loadLutProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadBlendProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadBlurProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadGradeProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadDehazeProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadRelightProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadGlareProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadVignetteProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadLowLightProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadUndistortProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadAwbProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadStabilizeProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadZoomProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadDereflectProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadHarmonizeProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadStylizeProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadWarpProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadEdgeSobelProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadEdgeNmsProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadEdgeHystProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadBloomExtractProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadBloomCompositeProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadBeautyFaceProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadBeautyReshapeProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadReshapeBankProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadReshapeBodyProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadMakeupProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn loadModelProgram() !ProgramHandle {
        return error.RendererUnavailable;
    }

    pub fn destroyProgram(program: ProgramHandle) void {
        _ = program;
    }

    pub const OffscreenTarget = struct { texture: TextureHandle = .{} };

    /// Set on every packed payload, so a zero payload means no resource rather
    /// than handle zero. Matches the real renderer's contract.
    pub const payload_present: u64 = 1 << 32;

    /// A target as one integer and back; this renderer's target is its texture.
    pub fn packTarget(target: OffscreenTarget) u64 {
        return payload_present | target.texture.idx;
    }

    pub fn unpackTarget(stored: u64) OffscreenTarget {
        return .{ .texture = .{ .idx = @intCast(stored & 0xffff) } };
    }

    pub fn packTexture(texture: TextureHandle) u64 {
        return payload_present | texture.idx;
    }

    pub fn unpackTexture(stored: u64) TextureHandle {
        return .{ .idx = @intCast(stored & 0xffff) };
    }

    pub const Tile = struct {
        u0: f32,
        v0: f32,
        u1: f32,
        v1: f32,
    };

    pub fn createOffscreenTarget(width: u16, height: u16) !OffscreenTarget {
        _ = width;
        _ = height;
        return error.RendererUnavailable;
    }

    pub fn createOffscreenTargetHdr(width: u16, height: u16) !OffscreenTarget {
        _ = width;
        _ = height;
        return error.RendererUnavailable;
    }

    pub fn destroyOffscreenTarget(target: OffscreenTarget) void {
        _ = target;
    }

    pub fn createExternalTarget(handle: TextureHandle) !OffscreenTarget {
        _ = handle;
        return error.RendererUnavailable;
    }

    pub fn setViewTarget(view_id: u16, target: ?OffscreenTarget, width: u16, height: u16) void {
        _ = view_id;
        _ = target;
        _ = width;
        _ = height;
    }
};

pub const ProgramHandle = struct { idx: u16 = invalid_handle };

test "stub renderer refuses to initialize" {
    try std.testing.expectError(error.RendererUnavailable, Renderer.init(std.testing.allocator, .{
        .native_window_handle = null,
        .width = 1,
        .height = 1,
    }));
}
