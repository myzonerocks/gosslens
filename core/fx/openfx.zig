//! The published image effect contract as a host speaks it: the structures
//! both sides pass, the suites a plugin asks for by name, the actions a host
//! calls. Names are the published ones, and the engine stays the one renderer.
//! A plugin is an effect it calls, never a second engine.

const std = @import("std");

/// The contract itself, as its own project publishes it. Every structure a
/// plugin and a host pass between them comes from these headers rather than
/// from a copy written here, because a copy that drifts by one function
/// pointer calls the wrong thing in somebody else's plugin.
pub const c = @import("ofx_c");

pub const api_version: i32 = 1;
pub const plugin_api = "OfxImageEffectPluginAPI";

/// What a call answers with, by the numbers the contract gives them.
pub const Status = enum(i32) {
    ok = 0,
    failed = 1,
    fatal = 2,
    unknown = 3,
    missing_host_feature = 4,
    unsupported = 5,
    exists = 6,
    format = 7,
    memory_full = 8,
    bad_index = 9,
    value = 10,
    reply_default = 14,
};

/// The handles the contract passes about are opaque to a plugin; on this side
/// each is a pointer to something the host owns.
pub const Handle = ?*anyopaque;

/// A property set: the one way a plugin and a host exchange anything that is
/// not an image. Everything the contract calls a property lives here, keyed by
/// the published name and an index.
/// A copy of a string with its terminator, which a plugin reads it back by.
fn dupeZ(gpa: std.mem.Allocator, text: []const u8) ![:0]u8 {
    const held = try gpa.allocSentinel(u8, text.len, 0);
    @memcpy(held, text);
    return held;
}

pub const Properties = struct {
    const Value = union(enum) {
        /// Strings are kept with their terminator, since a plugin reads them
        /// back as C strings through a pointer the host still owns.
        text: [:0]u8,
        /// A string property with more than one value, as a plugin's list of
        /// supported depths or contexts is stated: one entry per index.
        texts: [][:0]u8,
        integers: []i32,
        doubles: []f64,
        pointer: ?*anyopaque,
    };

    fn freeValue(self: *Properties, value: Value) void {
        switch (value) {
            .text => |held| self.gpa.free(held),
            .texts => |held| {
                for (held) |one| self.gpa.free(one);
                self.gpa.free(held);
            },
            .integers => |held| self.gpa.free(held),
            .doubles => |held| self.gpa.free(held),
            .pointer => {},
        }
    }

    gpa: std.mem.Allocator,
    held: std.StringArrayHashMapUnmanaged(Value) = .empty,

    pub fn init(gpa: std.mem.Allocator) Properties {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Properties) void {
        for (self.held.keys(), self.held.values()) |key, value| {
            self.gpa.free(key);
            switch (value) {
                .text => |held| self.gpa.free(held),
                .texts => |held| {
                    for (held) |one| self.gpa.free(one);
                    self.gpa.free(held);
                },
                .integers => |held| self.gpa.free(held),
                .doubles => |held| self.gpa.free(held),
                .pointer => {},
            }
        }
        self.held.deinit(self.gpa);
    }

    fn put(self: *Properties, name: []const u8, value: Value) !void {
        const held = try self.held.getOrPut(self.gpa, name);
        if (held.found_existing) {
            self.freeValue(held.value_ptr.*);
        } else {
            held.key_ptr.* = try self.gpa.dupe(u8, name);
        }
        held.value_ptr.* = value;
    }

    pub fn setText(self: *Properties, name: []const u8, value: []const u8) !void {
        try self.put(name, .{ .text = try dupeZ(self.gpa, value) });
    }

    /// Sets one entry of a string property, growing the list to reach it, so
    /// a plugin stating its depths one index at a time keeps every one.
    pub fn setTextAt(self: *Properties, name: []const u8, at: usize, value: []const u8) !void {
        if (at == 0 and self.dimension(name) <= 1) return self.setText(name, value);
        const have = self.dimension(name);
        const wide = @max(have, at + 1);
        const list = try self.gpa.alloc([:0]u8, wide);
        var filled: usize = 0;
        errdefer {
            for (list[0..filled]) |one| self.gpa.free(one);
            self.gpa.free(list);
        }
        for (0..wide) |i| {
            const source = if (i == at) value else (self.textAt(name, i) orelse "");
            list[i] = try dupeZ(self.gpa, source);
            filled += 1;
        }
        try self.put(name, .{ .texts = list });
    }

    /// One entry of a string property, or nothing past its end.
    pub fn textAt(self: *const Properties, name: []const u8, at: usize) ?[]const u8 {
        const held = self.held.get(name) orelse return null;
        return switch (held) {
            .text => |value| if (at == 0) value else null,
            .texts => |value| if (at < value.len) value[at] else null,
            else => null,
        };
    }

    pub fn setInt(self: *Properties, name: []const u8, values: []const i32) !void {
        try self.put(name, .{ .integers = try self.gpa.dupe(i32, values) });
    }

    pub fn setDouble(self: *Properties, name: []const u8, values: []const f64) !void {
        try self.put(name, .{ .doubles = try self.gpa.dupe(f64, values) });
    }

    pub fn setPointer(self: *Properties, name: []const u8, value: ?*anyopaque) !void {
        try self.put(name, .{ .pointer = value });
    }

    pub fn text(self: *const Properties, name: []const u8) ?[]const u8 {
        const held = self.held.get(name) orelse return null;
        return switch (held) {
            .text => |value| value,
            .texts => |value| if (value.len > 0) value[0] else null,
            else => null,
        };
    }

    pub fn int(self: *const Properties, name: []const u8, at: usize) ?i32 {
        const held = self.held.get(name) orelse return null;
        return switch (held) {
            .integers => |value| if (at < value.len) value[at] else null,
            else => null,
        };
    }

    pub fn double(self: *const Properties, name: []const u8, at: usize) ?f64 {
        const held = self.held.get(name) orelse return null;
        return switch (held) {
            .doubles => |value| if (at < value.len) value[at] else null,
            else => null,
        };
    }

    /// How many values a property holds, which the contract lets a plugin
    /// ask before it reads them.
    pub fn dimension(self: *const Properties, name: []const u8) usize {
        const held = self.held.get(name) orelse return 0;
        return switch (held) {
            .text => 1,
            .texts => |value| value.len,
            .integers => |value| value.len,
            .doubles => |value| value.len,
            .pointer => 1,
        };
    }

    /// Forgets a property, which is what the contract's own reset does.
    pub fn clear(self: *Properties, name: []const u8) void {
        const at = self.held.getIndex(name) orelse return;
        self.freeValue(self.held.values()[at]);
        self.gpa.free(self.held.keys()[at]);
        self.held.orderedRemoveAt(at);
    }

    pub fn pointer(self: *const Properties, name: []const u8) ?*anyopaque {
        const held = self.held.get(name) orelse return null;
        return switch (held) {
            .pointer => |value| value,
            else => null,
        };
    }
};

/// The property names the contract spells, kept here so a reader sees the
/// whole vocabulary this host answers in one place.
pub const prop = struct {
    pub const name = "OfxPropName";
    pub const label = "OfxPropLabel";
    pub const api_version_name = "OfxPropAPIVersion";
    pub const version = "OfxPropVersion";
    pub const time = "OfxPropTime";
    pub const effect_instance = "OfxImageEffectPropContext";
    pub const context = "OfxImageEffectPropContext";
    pub const supported_contexts = "OfxImageEffectPropSupportedContexts";
    pub const supported_components = "OfxImageEffectPropSupportedPixelDepths";
    /// The depth of an image's pixels, under the name the contract gives
    /// the property on an image and a clip alike.
    pub const pixel_depth = "OfxImageEffectPropPixelDepth";
    pub const components = "OfxImageEffectPropComponents";
    pub const row_bytes = "OfxImagePropRowBytes";
    pub const bounds = "OfxImagePropBounds";
    pub const data = "OfxImagePropData";
    pub const render_window = "OfxImageEffectPropRenderWindow";
    pub const region_of_definition = "OfxImageEffectPropRegionOfDefinition";
    pub const plugin_handle = "OfxImageEffectPropPluginHandle";
    pub const host_handle = "OfxPropHostHandle";
};

/// The contexts an effect can be used in, by the published names.
pub const context = struct {
    pub const filter = "OfxImageEffectContextFilter";
    pub const generator = "OfxImageEffectContextGenerator";
    pub const transition = "OfxImageEffectContextTransition";
    pub const general = "OfxImageEffectContextGeneral";
};

/// The parameter kinds the contract names, and the properties a parameter
/// carries, so a plugin declares what a host should show and store.
pub const param = struct {
    pub const double = "OfxParamTypeDouble";
    pub const integer = "OfxParamTypeInteger";
    pub const boolean = "OfxParamTypeBoolean";
    pub const string = "OfxParamTypeString";
    pub const rgba = "OfxParamTypeRGBA";
    pub const kind = "OfxParamPropType";
    pub const default = "OfxParamPropDefault";
    pub const minimum = "OfxParamPropMin";
    pub const maximum = "OfxParamPropMax";
    pub const animates = "OfxParamPropAnimates";
};

/// The actions a host calls on a plugin, by the published names.
pub const action = struct {
    pub const load = "OfxActionLoad";
    pub const unload = "OfxActionUnload";
    pub const describe = "OfxActionDescribe";
    pub const describe_in_context = "OfxImageEffectActionDescribeInContext";
    pub const create_instance = "OfxActionCreateInstance";
    pub const destroy_instance = "OfxActionDestroyInstance";
    pub const render = "OfxImageEffectActionRender";
    pub const get_region_of_definition = "OfxImageEffectActionGetRegionOfDefinition";
    pub const is_identity = "OfxImageEffectActionIsIdentity";
    pub const begin_sequence = "OfxImageEffectActionBeginSequenceRender";
    pub const end_sequence = "OfxImageEffectActionEndSequenceRender";
    pub const instance_changed = "OfxActionInstanceChanged";
    pub const get_clip_preferences = "OfxImageEffectActionGetClipPreferences";
};

/// The pixel depths and component layouts this host offers.
pub const depth = struct {
    pub const byte = "OfxBitDepthByte";
    pub const short = "OfxBitDepthShort";
    pub const float = "OfxBitDepthFloat";

    /// How many bytes one four-channel pixel takes at a depth.
    pub fn bytesPerPixel(named: []const u8) u32 {
        if (std.mem.eql(u8, named, float)) return 16;
        if (std.mem.eql(u8, named, short)) return 8;
        return 4;
    }
};

pub const components = struct {
    pub const rgba = "OfxImageComponentRGBA";
    pub const alpha = "OfxImageComponentAlpha";
};

/// The entry points a plugin publishes, which is the whole of what a host
/// needs from the shared library it loads.
pub const PluginStruct = extern struct {
    plugin_api: [*:0]const u8,
    api_version: i32,
    plugin_identifier: [*:0]const u8,
    plugin_version_major: u32,
    plugin_version_minor: u32,
    set_host: *const fn (host: *HostStruct) callconv(.c) void,
    main_entry: *const fn (
        action: [*:0]const u8,
        handle: Handle,
        in_args: Handle,
        out_args: Handle,
    ) callconv(.c) i32,
};

/// What a host hands a plugin: its own property set, and the one call a plugin
/// uses to ask for everything else by name.
pub const HostStruct = extern struct {
    host: Handle,
    fetch_suite: *const fn (host: Handle, suite_name: [*:0]const u8, suite_version: i32) callconv(.c) ?*const anyopaque,
};
