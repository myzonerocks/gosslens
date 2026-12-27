//! The host side of the published image-effect contract: it answers the suites
//! a plugin asks for, holds the property sets both sides read and write, and
//! drives a plugin through describe, create, render and destroy. The frame a
//! plugin renders into is the engine's own.

const std = @import("std");
const builtin = @import("builtin");
const fx = @import("openfx.zig");

pub const Error = error{ OutOfMemory, Refused, NoPlugin, Describe, Render, NoBundle, Depth };

/// A plugin library on disk, opened by the two entry points the contract
/// publishes. Loading somebody else's code needs a loader, so a target
/// without one says so rather than pretending the shelf is empty.
pub const Bundle = struct {
    library: std.DynLib,
    count: i32,
    at: *const fn (i32) callconv(.c) ?*const fx.c.OfxPlugin,

    pub const loadable = builtin.target.ofmt != .wasm;

    pub fn open(path: []const u8) Error!Bundle {
        if (!loadable) return error.NoBundle;
        var library = std.DynLib.open(path) catch return error.NoBundle;
        const number = library.lookup(*const fn () callconv(.c) i32, "OfxGetNumberOfPlugins") orelse {
            library.close();
            return error.NoPlugin;
        };
        const at = library.lookup(*const fn (i32) callconv(.c) ?*const fx.c.OfxPlugin, "OfxGetPlugin") orelse {
            library.close();
            return error.NoPlugin;
        };
        return .{ .library = library, .count = number(), .at = at };
    }

    pub fn plugin(self: *Bundle, index: i32) Error!*const fx.c.OfxPlugin {
        if (index < 0 or index >= self.count) return error.NoPlugin;
        return self.at(index) orelse error.NoPlugin;
    }

    pub fn close(self: *Bundle) void {
        self.library.close();
    }
};

/// One image handed across the boundary: the pixels the engine owns, said in
/// the terms the contract uses to describe them.
pub const Image = struct {
    pixels: []u8,
    width: u32,
    height: u32,
    row_bytes: u32,
    /// Four channels at the depth stated: eight-bit, sixteen-bit or real,
    /// which are the depths this host tells a plugin it offers.
    depth: []const u8 = fx.depth.byte,
    components: []const u8 = fx.components.rgba,

    pub fn bytesPerPixel(self: Image) u32 {
        return fx.depth.bytesPerPixel(self.depth);
    }
};

/// A clip as the plugin sees it: a name, and the image behind it this frame.
/// A clip can hold more than one frame, which is what a plugin asking for
/// another time is answered from.
const Clip = struct {
    name: []const u8,
    properties: fx.Properties,
    image: ?Image = null,
    frames: std.ArrayListUnmanaged(Held) = .empty,
    /// The depth the plugin asked this clip to carry when its preferences
    /// were taken, or nothing where it left the host's choice standing.
    preferred_depth: ?[]const u8 = null,

    /// One frame of this clip, at the time it belongs to.
    const Held = struct { at: f64, image: Image };

    fn at(self: *const Clip, when: f64) ?Image {
        var nearest: ?Image = self.image;
        var distance: f64 = std.math.floatMax(f64);
        for (self.frames.items) |held| {
            const apart = @abs(held.at - when);
            if (apart < distance) {
                distance = apart;
                nearest = held.image;
            }
        }
        return nearest;
    }
};

/// One parameter a plugin declared: what it is, what it holds now, and the
/// keyframes a host moves it through.
const Param = struct {
    name: []const u8,
    properties: fx.Properties,
    value: f64 = 0,
    text: ?[]u8 = null,
    keys: std.ArrayListUnmanaged(Key) = .empty,

    /// One value a parameter passes through at a time.
    const Key = struct { at: f64, value: f64 };

    /// What the parameter is worth at a time: the keyframes either side of it
    /// read across, which is how an animated parameter reads between them.
    fn at(self: *const Param, when: f64) f64 {
        if (self.keys.items.len == 0) return self.value;
        var before: ?Key = null;
        var after: ?Key = null;
        for (self.keys.items) |key| {
            if (key.at <= when and (before == null or key.at > before.?.at)) before = key;
            if (key.at >= when and (after == null or key.at < after.?.at)) after = key;
        }
        if (before == null) return after.?.value;
        if (after == null) return before.?.value;
        const span = after.?.at - before.?.at;
        if (span <= 0) return before.?.value;
        const along = (when - before.?.at) / span;
        return before.?.value + (after.?.value - before.?.value) * along;
    }
};

/// Everything one loaded plugin holds while a host is using it.
pub const Effect = struct {
    gpa: std.mem.Allocator,
    plugin: *const fx.c.OfxPlugin,
    host_struct: fx.c.OfxHost,
    host_properties: fx.Properties,
    descriptor: fx.Properties,
    instance: fx.Properties,
    clips: std.ArrayListUnmanaged(*Clip) = .empty,
    params: std.ArrayListUnmanaged(*Param) = .empty,
    /// The property sets handed out during a call, kept so a handle a plugin
    /// still holds is never a dangling one.
    scratch: std.ArrayListUnmanaged(*fx.Properties) = .empty,
    created: bool = false,
    /// The time the call in flight is at, which is what an animated parameter
    /// and a clip reaching for another frame are read against.
    at_time: f64 = 0,
    /// Whether the host has asked for the render in flight to be abandoned,
    /// which a plugin reads inside its own loop.
    cancelled: bool = false,
    /// The timeline the effect stands on: its bounds, set by the host from the
    /// footage, and where the plugin last asked it to go.
    time_first: f64 = 0,
    time_last: f64 = 0,
    /// How far the plugin says its work has come, nil between a start and no
    /// end, and the label it gave the work.
    progress: ?f64 = null,
    progress_label: [128]u8 = @splat(0),
    progress_label_len: usize = 0,
    /// The last line the plugin posted and the one it asked to persist, each
    /// with its kind, so a host can show them and an error can stop a render.
    last_message: Message = .{},
    persistent_message: Message = .{},

    pub const Message = struct {
        kind: [32]u8 = @splat(0),
        kind_len: usize = 0,
        text: [1024]u8 = @splat(0),
        text_len: usize = 0,

        pub fn kindText(self: *const Message) []const u8 {
            return self.kind[0..self.kind_len];
        }

        pub fn body(self: *const Message) []const u8 {
            return self.text[0..self.text_len];
        }

        /// Whether the message is one the contract says should stop the host.
        pub fn stops(self: *const Message) bool {
            const kind = self.kindText();
            return std.mem.eql(u8, kind, "OfxMessageError") or std.mem.eql(u8, kind, "OfxMessageFatal");
        }

        fn set(self: *Message, kind: []const u8, text: []const u8) void {
            self.kind_len = @min(kind.len, self.kind.len);
            @memcpy(self.kind[0..self.kind_len], kind[0..self.kind_len]);
            self.text_len = @min(text.len, self.text.len);
            @memcpy(self.text[0..self.text_len], text[0..self.text_len]);
        }
    };

    /// Where the footage begins and ends, which the timeline suite answers.
    pub fn setTimeBounds(self: *Effect, first: f64, last: f64) void {
        self.time_first = first;
        self.time_last = if (last < first) first else last;
    }

    pub fn deinit(self: *Effect) void {
        if (self.created) {
            _ = self.call(fx.action.destroy_instance, @ptrCast(&self.instance), null, null);
            self.created = false;
        }
        _ = self.call(fx.action.unload, null, null, null);
        for (self.clips.items) |clip| {
            clip.properties.deinit();
            clip.frames.deinit(self.gpa);
            if (clip.preferred_depth) |held| self.gpa.free(held);
            self.gpa.free(clip.name);
            self.gpa.destroy(clip);
        }
        self.clips.deinit(self.gpa);
        for (self.params.items) |held| {
            held.properties.deinit();
            held.keys.deinit(self.gpa);
            if (held.text) |text| self.gpa.free(text);
            self.gpa.free(held.name);
            self.gpa.destroy(held);
        }
        self.params.deinit(self.gpa);
        for (self.scratch.items) |held| {
            held.deinit();
            self.gpa.destroy(held);
        }
        self.scratch.deinit(self.gpa);
        self.instance.deinit();
        self.descriptor.deinit();
        self.host_properties.deinit();
    }

    fn call(self: *Effect, named: []const u8, handle: fx.Handle, in_args: fx.Handle, out_args: fx.Handle) i32 {
        var buffer: [96]u8 = @splat(0);
        if (named.len >= buffer.len) return @backingInt(fx.Status.failed);
        @memcpy(buffer[0..named.len], named);
        const held: [*:0]const u8 = @ptrCast(&buffer);
        return self.plugin.mainEntry.?(held, @ptrCast(handle), @ptrCast(in_args), @ptrCast(out_args));
    }

    fn scratchSet(self: *Effect) !*fx.Properties {
        const held = try self.gpa.create(fx.Properties);
        held.* = fx.Properties.init(self.gpa);
        try self.scratch.append(self.gpa, held);
        return held;
    }

    fn clipNamed(self: *Effect, named: []const u8) ?*Clip {
        for (self.clips.items) |clip| {
            if (std.mem.eql(u8, clip.name, named)) return clip;
        }
        return null;
    }

    fn paramNamed(self: *Effect, named: []const u8) ?*Param {
        for (self.params.items) |held| {
            if (std.mem.eql(u8, held.name, named)) return held;
        }
        return null;
    }

    /// What a plugin declared, so a host can show it and store it: the name,
    /// what kind it is, and what it starts at.
    pub fn parameters(self: *Effect) []const *Param {
        return self.params.items;
    }

    /// Sets a parameter a host owns, which the plugin reads back at render.
    pub fn setParam(self: *Effect, named: []const u8, value: f64) Error!void {
        const held = self.paramNamed(named) orelse return error.Refused;
        held.value = value;
    }

    /// Moves a parameter through a value at a time, which is what makes it
    /// animated rather than set once.
    pub fn keyParam(self: *Effect, named: []const u8, at_time: f64, value: f64) Error!void {
        const held = self.paramNamed(named) orelse return error.Refused;
        try held.keys.append(self.gpa, .{ .at = at_time, .value = value });
    }

    /// Binds an image to a clip at a time, so a plugin reaching for another
    /// frame is answered from what the host holds rather than refused.
    pub fn bindAt(self: *Effect, clip_name: []const u8, at_time: f64, image: Image) Error!void {
        if (!self.supportsDepth(image.depth)) return error.Depth;
        try self.bind(clip_name, image);
        const clip = self.clipNamed(clip_name) orelse return error.Refused;
        try clip.frames.append(self.gpa, .{ .at = at_time, .image = image });
    }

    /// Asks the plugin what it would draw over, and whether it would draw at
    /// all: a plugin that says it is the identity at this time saves the host
    /// the render.
    pub fn regionOfDefinition(self: *Effect, at_time: f64) Error![4]f64 {
        var in_args = fx.Properties.init(self.gpa);
        defer in_args.deinit();
        try in_args.setDouble(fx.prop.time, &.{at_time});
        var out_args = fx.Properties.init(self.gpa);
        defer out_args.deinit();
        const status = self.call(fx.action.get_region_of_definition, @ptrCast(&self.instance), @ptrCast(&in_args), @ptrCast(&out_args));
        if (status != 0 and status != @backingInt(fx.Status.reply_default)) return error.Render;
        var held: [4]f64 = .{ 0, 0, 0, 0 };
        for (0..4) |at| held[at] = out_args.double(fx.prop.region_of_definition, at) orelse 0;
        return held;
    }

    pub fn isIdentity(self: *Effect, at_time: f64) Error!?[]const u8 {
        var in_args = fx.Properties.init(self.gpa);
        defer in_args.deinit();
        try in_args.setDouble(fx.prop.time, &.{at_time});
        var out_args = fx.Properties.init(self.gpa);
        defer out_args.deinit();
        const status = self.call(fx.action.is_identity, @ptrCast(&self.instance), @ptrCast(&in_args), @ptrCast(&out_args));
        if (status == @backingInt(fx.Status.reply_default)) return null;
        if (status != 0) return error.Render;
        const named = out_args.text("OfxPropName") orelse return null;
        return try self.gpa.dupe(u8, named);
    }

    /// A plugin may leave an action it does not trap to the host, and the
    /// contract spells that reply apart from a failure.
    fn handled(status: fx.c.OfxStatus) bool {
        return status == fx.c.kOfxStatOK or status == @as(fx.c.OfxStatus, @backingInt(fx.Status.reply_default));
    }

    /// Describes the plugin, then describes it again in the context this host
    /// uses it in, which is the order the contract states.
    pub fn describe(self: *Effect, in_context: []const u8) Error!void {
        if (!handled(self.call(fx.action.describe, @ptrCast(&self.descriptor), null, null))) return error.Describe;
        var in_args = fx.Properties.init(self.gpa);
        defer in_args.deinit();
        try in_args.setText(fx.prop.context, in_context);
        if (!handled(self.call(fx.action.describe_in_context, @ptrCast(&self.descriptor), @ptrCast(&in_args), null))) return error.Describe;
    }

    /// Makes the instance a render runs against.
    pub fn create(self: *Effect) Error!void {
        if (!handled(self.call(fx.action.create_instance, @ptrCast(&self.instance), null, null))) return error.Describe;
        self.created = true;
    }

    /// Whether the plugin said it can take pixels at a depth. A plugin that
    /// stated none is taken at its word for eight-bit alone.
    pub fn supportsDepth(self: *const Effect, depth: []const u8) bool {
        const count = self.descriptor.dimension(fx.prop.supported_components);
        if (count == 0) return std.mem.eql(u8, depth, fx.depth.byte);
        for (0..count) |i| {
            if (self.descriptor.textAt(fx.prop.supported_components, i)) |one| if (std.mem.eql(u8, one, depth)) return true;
        }
        return false;
    }

    /// Asks the plugin how it wants its clips: the depth each should carry,
    /// as the contract's own action answers it. False where the plugin left
    /// the host's choice standing, which the contract allows.
    pub fn negotiate(self: *Effect) Error!bool {
        var out_args = fx.Properties.init(self.gpa);
        defer out_args.deinit();
        const status = self.call(fx.action.get_clip_preferences, @ptrCast(&self.instance), null, @ptrCast(&out_args));
        if (status == @as(fx.c.OfxStatus, @backingInt(fx.Status.reply_default))) return false;
        if (status != fx.c.kOfxStatOK) return error.Refused;
        for (self.clips.items) |clip| {
            var key_buffer: [128]u8 = undefined;
            const key = std.fmt.bufPrint(&key_buffer, "OfxImageClipPropDepth_{s}", .{clip.name}) catch continue;
            if (out_args.text(key)) |asked| {
                if (!self.supportsDepth(asked)) return error.Depth;
                if (clip.preferred_depth) |old| self.gpa.free(old);
                clip.preferred_depth = try self.gpa.dupe(u8, asked);
            }
        }
        return true;
    }

    /// The depth a clip was asked to carry, where the plugin asked.
    pub fn preferredDepth(self: *Effect, clip_name: []const u8) ?[]const u8 {
        const clip = self.clipNamed(clip_name) orelse return null;
        return clip.preferred_depth;
    }

    /// Binds an image to a clip by name for this frame. An image at a depth
    /// the plugin never said it takes is refused rather than handed over.
    pub fn bind(self: *Effect, clip_name: []const u8, image: Image) Error!void {
        if (!self.supportsDepth(image.depth)) return error.Depth;
        if (self.clipNamed(clip_name)) |clip| {
            clip.image = image;
            return;
        }
        const clip = try self.gpa.create(Clip);
        clip.* = .{ .name = try self.gpa.dupe(u8, clip_name), .properties = fx.Properties.init(self.gpa), .image = image };
        try self.clips.append(self.gpa, clip);
    }

    /// Renders one frame through the plugin over the window given.
    pub fn render(self: *Effect, at_time: f64, window: [4]i32) Error!void {
        var in_args = fx.Properties.init(self.gpa);
        defer in_args.deinit();
        try in_args.setDouble(fx.prop.time, &.{at_time});
        try in_args.setInt(fx.prop.render_window, &window);
        self.at_time = at_time;
        if (self.call(fx.action.render, @ptrCast(&self.instance), @ptrCast(&in_args), null) != 0) return error.Render;
    }

    /// Renders over a window that may reach past the bound output: the window
    /// is cut to the output's own bounds, refused when nothing remains, and
    /// walked in tiles no larger than the side given where the plugin takes
    /// tiles, or rendered whole where it said it does not.
    pub fn renderTiled(self: *Effect, at_time: f64, window: [4]i32, tile: u32) Error!void {
        const output = self.clipNamed("Output") orelse return error.Render;
        const image = output.at(at_time) orelse return error.Render;
        const cut: [4]i32 = .{
            @max(window[0], 0),                               @max(window[1], 0),
            @min(window[2], @as(i32, @intCast(image.width))), @min(window[3], @as(i32, @intCast(image.height))),
        };
        if (cut[2] <= cut[0] or cut[3] <= cut[1]) return error.Render;
        const takes_tiles = (self.descriptor.int("OfxImageEffectPropSupportsTiles", 0) orelse 1) != 0;
        if (!takes_tiles or tile == 0) return self.render(at_time, cut);
        const side: i32 = @intCast(@min(tile, 16384));
        var y = cut[1];
        while (y < cut[3]) : (y += side) {
            var x = cut[0];
            while (x < cut[2]) : (x += side) {
                try self.render(at_time, .{ x, y, @min(x + side, cut[2]), @min(y + side, cut[3]) });
            }
        }
    }

    /// Whether the plugin carries an overlay interact. This host draws none,
    /// so the overlay is named to a caller rather than run.
    pub fn hasOverlay(self: *const Effect) bool {
        return self.descriptor.pointer("OfxImageEffectPluginPropOverlayInteractV1") != null;
    }

    /// Renders a run of frames the way the contract orders it: the sequence
    /// opened once with its range and step, each frame rendered, the sequence
    /// closed, so a plugin that readies itself for a run is told it is one.
    pub fn renderSequence(self: *Effect, first: f64, last: f64, step: f64, window: [4]i32) Error!void {
        if (!(step > 0) or last < first) return error.Render;
        var in_args = fx.Properties.init(self.gpa);
        defer in_args.deinit();
        try in_args.setDouble("OfxImageEffectPropFrameRange", &.{ first, last });
        try in_args.setDouble("OfxImageEffectPropFrameStep", &.{step});
        try in_args.setInt("OfxPropIsInteractive", &.{0});
        try in_args.setDouble("OfxImageEffectPropRenderScale", &.{ 1, 1 });
        try in_args.setInt("OfxImageEffectPropSequentialRenderStatus", &.{1});
        try in_args.setInt("OfxImageEffectPropInteractiveRenderStatus", &.{0});
        if (!handled(self.call(fx.action.begin_sequence, @ptrCast(&self.instance), @ptrCast(&in_args), null))) return error.Render;
        var at = first;
        var result: Error!void = {};
        while (at <= last + 1e-9) : (at += step) {
            self.render(at, window) catch |failed| {
                result = failed;
                break;
            };
        }
        if (!handled(self.call(fx.action.end_sequence, @ptrCast(&self.instance), @ptrCast(&in_args), null))) return error.Render;
        return result;
    }
};

/// The one host in a process, which every effect it loads points back at.
pub const Host = struct {
    gpa: std.mem.Allocator,
    properties: fx.Properties,
    /// The effect a suite call is being made on behalf of, set for the length
    /// of a call, because the contract hands a plugin only its own handles.
    live: ?*Effect = null,

    var only: ?*Host = null;

    pub fn init(gpa: std.mem.Allocator) !*Host {
        // The variadic parameter entries read in C are pointed here once.
        goss_fx_varargs_bind(&paramGetValueFixed, &paramGetValueAtTimeFixed, &paramSetValueFixed, &paramSetValueAtTimeFixed);
        goss_fx_message_bind(&messageSink);
        const held = try gpa.create(Host);
        held.* = .{ .gpa = gpa, .properties = fx.Properties.init(gpa) };
        try held.properties.setText(fx.prop.name, "goss.engine");
        try held.properties.setText(fx.prop.label, "Gosslens");
        try held.properties.setInt("OfxImageEffectHostPropIsBackground", &.{0});
        try held.properties.setInt("OfxImageEffectPropSupportsMultipleClipDepths", &.{1});
        try held.properties.setInt("OfxImageEffectPropSupportsTiles", &.{1});
        try held.properties.setInt("OfxImageEffectPropSupportsMultiResolution", &.{0});
        try held.properties.setInt("OfxImageEffectPropSupportsOverlays", &.{0});
        try held.properties.setTextAt(fx.prop.supported_components, 0, fx.depth.byte);
        try held.properties.setTextAt(fx.prop.supported_components, 1, fx.depth.short);
        try held.properties.setTextAt(fx.prop.supported_components, 2, fx.depth.float);
        only = held;
        return held;
    }

    pub fn deinit(self: *Host) void {
        self.properties.deinit();
        if (only == self) only = null;
        self.gpa.destroy(self);
    }

    /// Loads one plugin out of a library the caller already opened, by the
    /// entry points the contract publishes.
    pub fn open(self: *Host, plugin: *const fx.c.OfxPlugin) Error!*Effect {
        if (!std.mem.eql(u8, std.mem.span(plugin.pluginApi), std.mem.span(@as([*:0]const u8, fx.c.kOfxImageEffectPluginApi)))) return error.Refused;
        if (plugin.apiVersion != 1) return error.Refused;
        const effect = try self.gpa.create(Effect);
        effect.* = .{
            .gpa = self.gpa,
            .plugin = plugin,
            .host_struct = .{ .host = @ptrCast(&self.properties), .fetchSuite = fetchSuite },
            .host_properties = fx.Properties.init(self.gpa),
            .descriptor = fx.Properties.init(self.gpa),
            .instance = fx.Properties.init(self.gpa),
        };
        plugin.setHost.?(&effect.host_struct);
        if (!Effect.handled(effect.call(fx.action.load, null, null, null))) {
            effect.deinit();
            self.gpa.destroy(effect);
            return error.Refused;
        }
        return effect;
    }

    pub fn close(self: *Host, effect: *Effect) void {
        effect.deinit();
        self.gpa.destroy(effect);
    }
};

/// What a plugin asks for by name. A suite this host does not answer comes
/// back as nothing, which the contract says a plugin must survive.
fn fetchSuite(host: ?*fx.c.OfxPropertySetStruct, suite_name: [*c]const u8, suite_version: c_int) callconv(.c) ?*const anyopaque {
    _ = host;
    const named = std.mem.span(suite_name);
    // The suites that come in two editions: the later one is a superset, and
    // a plugin asks for the edition it was written against.
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxProgressSuite)))) {
        return switch (suite_version) {
            1 => @ptrCast(&progress_suite_v1),
            2 => @ptrCast(&progress_suite_v2),
            else => null,
        };
    }
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxMessageSuite)))) {
        return switch (suite_version) {
            1 => @ptrCast(&message_suite_v1),
            2 => @ptrCast(&message_suite_v2),
            else => null,
        };
    }
    if (suite_version != 1) return null;
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxTimeLineSuite)))) return @ptrCast(&timeline_suite);
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxPropertySuite)))) return @ptrCast(&property_suite);
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxImageEffectSuite)))) return @ptrCast(&effect_suite);
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxParameterSuite)))) return @ptrCast(&parameter_suite);
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxMemorySuite)))) return @ptrCast(&memory_suite);
    if (std.mem.eql(u8, named, std.mem.span(@as([*:0]const u8, fx.c.kOfxMultiThreadSuite)))) return @ptrCast(&thread_suite);
    // A suite this host does not answer comes back as nothing, which the
    // contract says a plugin must survive.
    return null;
}

/// The property suite, as the contract publishes it: every function it names,
/// in the order it names them, because a plugin calls them by position.
fn asProperties(handle: fx.Handle) ?*fx.Properties {
    return @ptrCast(@alignCast(handle orelse return null));
}

fn setPointer(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, value: ?*anyopaque) callconv(.c) fx.c.OfxStatus {
    _ = at;
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    held.setPointer(std.mem.span(name), value) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

fn setPointerN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, values: [*c]const ?*anyopaque) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    if (count < 1) return fx.c.kOfxStatOK;
    held.setPointer(std.mem.span(name), values[0]) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

fn setString(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, value: [*c]const u8) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    if (at < 0 or at > 64) return fx.c.kOfxStatErrBadIndex;
    held.setTextAt(std.mem.span(name), @intCast(at), std.mem.span(value)) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

fn setStringN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, values: [*c]const [*c]const u8) callconv(.c) fx.c.OfxStatus {
    if (count < 1) return fx.c.kOfxStatOK;
    for (0..@intCast(@min(count, 64))) |i| {
        const status = setString(handle, name, @intCast(i), values[i]);
        if (status != fx.c.kOfxStatOK) return status;
    }
    return fx.c.kOfxStatOK;
}

fn setDouble(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, value: f64) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    const named = std.mem.span(name);
    var values: [16]f64 = @splat(0);
    const wide = @max(@as(usize, @intCast(@max(at, 0))) + 1, 1);
    for (0..@min(wide, values.len)) |i| values[i] = held.double(named, i) orelse 0;
    if (at >= 0 and @as(usize, @intCast(at)) < values.len) values[@intCast(at)] = value;
    held.setDouble(named, values[0..@min(wide, values.len)]) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

fn setDoubleN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, values: [*c]const f64) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    if (count < 0) return fx.c.kOfxStatErrValue;
    held.setDouble(std.mem.span(name), values[0..@intCast(count)]) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

fn setInt(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, value: c_int) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    const named = std.mem.span(name);
    var values: [16]i32 = @splat(0);
    const wide = @max(@as(usize, @intCast(@max(at, 0))) + 1, 1);
    for (0..@min(wide, values.len)) |i| values[i] = held.int(named, i) orelse 0;
    if (at >= 0 and @as(usize, @intCast(at)) < values.len) values[@intCast(at)] = @intCast(value);
    held.setInt(named, values[0..@min(wide, values.len)]) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

fn setIntN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, values: [*c]const c_int) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    if (count < 0) return fx.c.kOfxStatErrValue;
    var room: [16]i32 = @splat(0);
    const wide = @min(@as(usize, @intCast(count)), room.len);
    for (0..wide) |i| room[i] = @intCast(values[i]);
    held.setInt(std.mem.span(name), room[0..wide]) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

fn getPointer(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, out: [*c]?*anyopaque) callconv(.c) fx.c.OfxStatus {
    _ = at;
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    out[0] = held.pointer(std.mem.span(name));
    return fx.c.kOfxStatOK;
}

fn getPointerN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, out: [*c]?*anyopaque) callconv(.c) fx.c.OfxStatus {
    if (count < 1) return fx.c.kOfxStatOK;
    return getPointer(handle, name, 0, out);
}

fn getString(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, out: [*c][*c]u8) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    if (at < 0) return fx.c.kOfxStatErrBadIndex;
    // The host owns what it hands back: the stored string carries its own
    // terminator, so the pointer is the property's and outlives the call.
    const value = held.textAt(std.mem.span(name), @intCast(at)) orelse return fx.c.kOfxStatErrUnknown;
    out[0] = @ptrCast(@constCast(value.ptr));
    return fx.c.kOfxStatOK;
}

fn getStringN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, out: [*c][*c]u8) callconv(.c) fx.c.OfxStatus {
    if (count < 1) return fx.c.kOfxStatOK;
    for (0..@intCast(@min(count, 64))) |i| {
        const status = getString(handle, name, @intCast(i), out + i);
        if (status != fx.c.kOfxStatOK) return status;
    }
    return fx.c.kOfxStatOK;
}

fn getDouble(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, out: [*c]f64) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    out[0] = held.double(std.mem.span(name), @intCast(@max(at, 0))) orelse return fx.c.kOfxStatErrUnknown;
    return fx.c.kOfxStatOK;
}

fn getDoubleN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, out: [*c]f64) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    const named = std.mem.span(name);
    var at: usize = 0;
    while (at < @as(usize, @intCast(@max(count, 0)))) : (at += 1) {
        out[at] = held.double(named, at) orelse return fx.c.kOfxStatErrUnknown;
    }
    return fx.c.kOfxStatOK;
}

fn getInt(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, at: c_int, out: [*c]c_int) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    out[0] = held.int(std.mem.span(name), @intCast(@max(at, 0))) orelse return fx.c.kOfxStatErrUnknown;
    return fx.c.kOfxStatOK;
}

fn getIntN(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, count: c_int, out: [*c]c_int) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    const named = std.mem.span(name);
    var at: usize = 0;
    while (at < @as(usize, @intCast(@max(count, 0)))) : (at += 1) {
        out[at] = held.int(named, at) orelse return fx.c.kOfxStatErrUnknown;
    }
    return fx.c.kOfxStatOK;
}

fn propReset(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    held.clear(std.mem.span(name));
    return fx.c.kOfxStatOK;
}

fn propDimension(handle: ?*fx.c.OfxPropertySetStruct, name: [*c]const u8, out: [*c]c_int) callconv(.c) fx.c.OfxStatus {
    const held = asProperties(@ptrCast(handle)) orelse return fx.c.kOfxStatErrBadIndex;
    out[0] = @intCast(held.dimension(std.mem.span(name)));
    return fx.c.kOfxStatOK;
}

const property_suite: fx.c.OfxPropertySuiteV1 = .{
    .propSetPointer = setPointer,
    .propSetString = setString,
    .propSetDouble = setDouble,
    .propSetInt = setInt,
    .propSetPointerN = setPointerN,
    .propSetStringN = setStringN,
    .propSetDoubleN = setDoubleN,
    .propSetIntN = setIntN,
    .propGetPointer = getPointer,
    .propGetString = getString,
    .propGetDouble = getDouble,
    .propGetInt = getInt,
    .propGetPointerN = getPointerN,
    .propGetStringN = getStringN,
    .propGetDoubleN = getDoubleN,
    .propGetIntN = getIntN,
    .propReset = propReset,
    .propGetDimension = propDimension,
};

/// The image effect suite, as the contract publishes it. What this host does
/// not yet answer says so by its own status rather than by doing nothing.
fn effectPropertySet(effect: ?*fx.c.OfxImageEffectStruct, out: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    out[0] = @ptrCast(effect);
    return fx.c.kOfxStatOK;
}

fn effectParamSet(effect: ?*fx.c.OfxImageEffectStruct, out: [*c]?*fx.c.OfxParamSetStruct) callconv(.c) fx.c.OfxStatus {
    out[0] = @ptrCast(effect);
    return fx.c.kOfxStatOK;
}

fn defineClip(effect: ?*fx.c.OfxImageEffectStruct, name: [*c]const u8, out: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    _ = effect;
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const named = std.mem.span(name);
    if (held.clipNamed(named)) |clip| {
        out[0] = @ptrCast(&clip.properties);
        return fx.c.kOfxStatOK;
    }
    const clip = held.gpa.create(Clip) catch return fx.c.kOfxStatErrMemory;
    clip.* = .{
        .name = held.gpa.dupe(u8, named) catch return fx.c.kOfxStatErrMemory,
        .properties = fx.Properties.init(held.gpa),
    };
    held.clips.append(held.gpa, clip) catch return fx.c.kOfxStatErrMemory;
    out[0] = @ptrCast(&clip.properties);
    return fx.c.kOfxStatOK;
}

fn clipHandle(effect: ?*fx.c.OfxImageEffectStruct, name: [*c]const u8, out: [*c]?*fx.c.OfxImageClipStruct, out_properties: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    var held: ?*fx.c.OfxPropertySetStruct = null;
    const status = defineClip(effect, name, @ptrCast(&held));
    out[0] = @ptrCast(held);
    if (out_properties != null) out_properties[0] = held;
    return status;
}

fn clipPropertySet(clip: ?*fx.c.OfxImageClipStruct, out: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    out[0] = @ptrCast(clip);
    return fx.c.kOfxStatOK;
}

fn clipImage(clip: ?*fx.c.OfxImageClipStruct, at_time: fx.c.OfxTime, region: [*c]const fx.c.OfxRectD, out: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const properties: *fx.Properties = @ptrCast(@alignCast(clip orelse return fx.c.kOfxStatErrBadIndex));
    for (held.clips.items) |one| {
        if (&one.properties != properties) continue;
        const image = one.at(at_time) orelse return fx.c.kOfxStatFailed;
        // The region a plugin asks for is answered where it asks for less
        // than the whole image: the bounds say what the data covers, and the
        // pointer starts at the first pixel inside them.
        var from_x: i32 = 0;
        var from_y: i32 = 0;
        var to_x: i32 = @intCast(image.width);
        var to_y: i32 = @intCast(image.height);
        if (region != null) {
            from_x = @max(from_x, @as(i32, @intFromFloat(@floor(region[0].x1))));
            from_y = @max(from_y, @as(i32, @intFromFloat(@floor(region[0].y1))));
            to_x = @min(to_x, @as(i32, @intFromFloat(@ceil(region[0].x2))));
            to_y = @min(to_y, @as(i32, @intFromFloat(@ceil(region[0].y2))));
            if (to_x <= from_x or to_y <= from_y) return fx.c.kOfxStatFailed;
        }
        const starts = @as(usize, @intCast(from_y)) * image.row_bytes + @as(usize, @intCast(from_x)) * image.bytesPerPixel();
        const answer = held.scratchSet() catch return fx.c.kOfxStatErrMemory;
        answer.setPointer(fx.prop.data, @ptrCast(image.pixels.ptr + starts)) catch return fx.c.kOfxStatErrMemory;
        answer.setInt(fx.prop.row_bytes, &.{@intCast(image.row_bytes)}) catch return fx.c.kOfxStatErrMemory;
        answer.setInt(fx.prop.bounds, &.{ from_x, from_y, to_x, to_y }) catch return fx.c.kOfxStatErrMemory;
        answer.setInt("OfxImagePropRegionOfDefinition", &.{ 0, 0, @intCast(image.width), @intCast(image.height) }) catch return fx.c.kOfxStatErrMemory;
        answer.setText(fx.prop.pixel_depth, image.depth) catch return fx.c.kOfxStatErrMemory;
        answer.setText(fx.prop.components, image.components) catch return fx.c.kOfxStatErrMemory;
        answer.setText("OfxImageEffectPropPreMultiplication", "OfxImageUnPreMultiplied") catch return fx.c.kOfxStatErrMemory;
        answer.setDouble("OfxImageEffectPropRenderScale", &.{ 1, 1 }) catch return fx.c.kOfxStatErrMemory;
        answer.setDouble("OfxImagePropPixelAspectRatio", &.{1}) catch return fx.c.kOfxStatErrMemory;
        answer.setText("OfxImagePropField", "OfxImageFieldNone") catch return fx.c.kOfxStatErrMemory;
        answer.setText("OfxImagePropUniqueIdentifier", one.name) catch return fx.c.kOfxStatErrMemory;
        out[0] = @ptrCast(answer);
        return fx.c.kOfxStatOK;
    }
    return fx.c.kOfxStatFailed;
}

fn releaseImage(image: ?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    _ = image;
    return fx.c.kOfxStatOK;
}

fn clipRegionOfDefinition(clip: ?*fx.c.OfxImageClipStruct, at_time: fx.c.OfxTime, out: [*c]fx.c.OfxRectD) callconv(.c) fx.c.OfxStatus {
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const properties: *fx.Properties = @ptrCast(@alignCast(clip orelse return fx.c.kOfxStatErrBadIndex));
    for (held.clips.items) |one| {
        if (&one.properties != properties) continue;
        const image = one.at(at_time) orelse return fx.c.kOfxStatFailed;
        out[0] = .{ .x1 = 0, .y1 = 0, .x2 = @floatFromInt(image.width), .y2 = @floatFromInt(image.height) };
        return fx.c.kOfxStatOK;
    }
    return fx.c.kOfxStatFailed;
}

/// Whether the host wants the render abandoned. A host that never cancels
/// still has to answer, because a plugin asks inside its own loop.
fn abortRender(effect: ?*fx.c.OfxImageEffectStruct) callconv(.c) c_int {
    _ = effect;
    const live = Host.only orelse return 0;
    const held = live.live orelse return 0;
    return if (held.cancelled) 1 else 0;
}

fn imageMemoryAlloc(effect: ?*fx.c.OfxImageEffectStruct, bytes: usize, out: [*c]?*fx.c.OfxImageMemoryStruct) callconv(.c) fx.c.OfxStatus {
    _ = effect;
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.gpa.alignedAlloc(u8, .of(usize), bytes + @sizeOf(usize)) catch return fx.c.kOfxStatErrMemory;
    std.mem.writeInt(usize, held[0..@sizeOf(usize)], bytes + @sizeOf(usize), .little);
    out[0] = @ptrCast(held.ptr + @sizeOf(usize));
    return fx.c.kOfxStatOK;
}

fn imageMemoryFree(handle: ?*fx.c.OfxImageMemoryStruct) callconv(.c) fx.c.OfxStatus {
    return memoryFree(@ptrCast(handle));
}

fn imageMemoryLock(handle: ?*fx.c.OfxImageMemoryStruct, out: [*c]?*anyopaque) callconv(.c) fx.c.OfxStatus {
    out[0] = @ptrCast(handle);
    return fx.c.kOfxStatOK;
}

fn imageMemoryUnlock(handle: ?*fx.c.OfxImageMemoryStruct) callconv(.c) fx.c.OfxStatus {
    _ = handle;
    return fx.c.kOfxStatOK;
}

const effect_suite: fx.c.OfxImageEffectSuiteV1 = .{
    .getPropertySet = effectPropertySet,
    .getParamSet = effectParamSet,
    .clipDefine = defineClip,
    .clipGetHandle = clipHandle,
    .clipGetPropertySet = clipPropertySet,
    .clipGetImage = clipImage,
    .clipReleaseImage = releaseImage,
    .clipGetRegionOfDefinition = clipRegionOfDefinition,
    .abort = abortRender,
    .imageMemoryAlloc = imageMemoryAlloc,
    .imageMemoryFree = imageMemoryFree,
    .imageMemoryLock = imageMemoryLock,
    .imageMemoryUnlock = imageMemoryUnlock,
};

/// The parameter suite, as the contract publishes it: a plugin declares what
/// a host should show, reads it back at a time, and moves it through keys.
/// What this host does not carry answers with the contract's own status.
fn paramFor(handle: ?*fx.c.OfxParamStruct) ?*Param {
    const live = Host.only orelse return null;
    const held = live.live orelse return null;
    const properties: *fx.Properties = @ptrCast(@alignCast(handle orelse return null));
    for (held.params.items) |one| {
        if (&one.properties == properties) return one;
    }
    return null;
}

fn paramDefine(params: ?*fx.c.OfxParamSetStruct, kind: [*c]const u8, name: [*c]const u8, out: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    _ = params;
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const named = std.mem.span(name);
    if (held.paramNamed(named)) |one| {
        if (out != null) out[0] = @ptrCast(&one.properties);
        return fx.c.kOfxStatOK;
    }
    const one = held.gpa.create(Param) catch return fx.c.kOfxStatErrMemory;
    one.* = .{
        .name = held.gpa.dupe(u8, named) catch return fx.c.kOfxStatErrMemory,
        .properties = fx.Properties.init(held.gpa),
    };
    one.properties.setText(fx.param.kind, std.mem.span(kind)) catch return fx.c.kOfxStatErrMemory;
    one.properties.setText(fx.prop.name, named) catch return fx.c.kOfxStatErrMemory;
    held.params.append(held.gpa, one) catch return fx.c.kOfxStatErrMemory;
    if (out != null) out[0] = @ptrCast(&one.properties);
    return fx.c.kOfxStatOK;
}

fn paramHandle(params: ?*fx.c.OfxParamSetStruct, name: [*c]const u8, out: [*c]?*fx.c.OfxParamStruct, out_properties: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const one = held.paramNamed(std.mem.span(name)) orelse {
        var made: ?*fx.c.OfxPropertySetStruct = null;
        const status = paramDefine(params, "OfxParamTypeDouble", name, @ptrCast(&made));
        out[0] = @ptrCast(made);
        if (out_properties != null) out_properties[0] = made;
        return status;
    };
    out[0] = @ptrCast(&one.properties);
    if (out_properties != null) out_properties[0] = @ptrCast(&one.properties);
    return fx.c.kOfxStatOK;
}

fn paramSetProperties(params: ?*fx.c.OfxParamSetStruct, out: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    out[0] = @ptrCast(params);
    return fx.c.kOfxStatOK;
}

fn paramProperties(param: ?*fx.c.OfxParamStruct, out: [*c]?*fx.c.OfxPropertySetStruct) callconv(.c) fx.c.OfxStatus {
    out[0] = @ptrCast(param);
    return fx.c.kOfxStatOK;
}

/// The contract reads and writes a parameter through variadic calls, which
/// C reads for every target (fx_varargs.c) and hands on here with the one
/// argument the plugin passed: a pointer to write into, or a value.
fn paramGetValueFixed(param: ?*fx.c.OfxParamStruct, into: [*c]f64) callconv(.c) fx.c.OfxStatus {
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    into[0] = one.at(held.at_time);
    return fx.c.kOfxStatOK;
}

fn paramGetValueAtTimeFixed(param: ?*fx.c.OfxParamStruct, when: fx.c.OfxTime, into: [*c]f64) callconv(.c) fx.c.OfxStatus {
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    into[0] = one.at(when);
    return fx.c.kOfxStatOK;
}

fn paramSetValueFixed(param: ?*fx.c.OfxParamStruct, value: f64) callconv(.c) fx.c.OfxStatus {
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    one.value = value;
    return fx.c.kOfxStatOK;
}

fn paramSetValueAtTimeFixed(param: ?*fx.c.OfxParamStruct, when: fx.c.OfxTime, value: f64) callconv(.c) fx.c.OfxStatus {
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    one.keys.append(held.gpa, .{ .at = when, .value = value }) catch return fx.c.kOfxStatErrMemory;
    return fx.c.kOfxStatOK;
}

extern fn goss_fx_varargs_bind(
    get_value: *const fn (?*fx.c.OfxParamStruct, [*c]f64) callconv(.c) fx.c.OfxStatus,
    get_value_at_time: *const fn (?*fx.c.OfxParamStruct, fx.c.OfxTime, [*c]f64) callconv(.c) fx.c.OfxStatus,
    set_value: *const fn (?*fx.c.OfxParamStruct, f64) callconv(.c) fx.c.OfxStatus,
    set_value_at_time: *const fn (?*fx.c.OfxParamStruct, fx.c.OfxTime, f64) callconv(.c) fx.c.OfxStatus,
) callconv(.c) void;
extern fn goss_fx_param_get_value(param: ?*fx.c.OfxParamStruct, ...) callconv(.c) fx.c.OfxStatus;
extern fn goss_fx_param_get_value_at_time(param: ?*fx.c.OfxParamStruct, when: fx.c.OfxTime, ...) callconv(.c) fx.c.OfxStatus;
extern fn goss_fx_param_set_value(param: ?*fx.c.OfxParamStruct, ...) callconv(.c) fx.c.OfxStatus;
extern fn goss_fx_param_set_value_at_time(param: ?*fx.c.OfxParamStruct, when: fx.c.OfxTime, ...) callconv(.c) fx.c.OfxStatus;
extern fn goss_fx_param_derivative(param: ?*fx.c.OfxParamStruct, when: fx.c.OfxTime, ...) callconv(.c) fx.c.OfxStatus;
extern fn goss_fx_param_integral(param: ?*fx.c.OfxParamStruct, from: fx.c.OfxTime, to: fx.c.OfxTime, ...) callconv(.c) fx.c.OfxStatus;

fn paramKeyCount(param: ?*fx.c.OfxParamStruct, out: [*c]c_uint) callconv(.c) fx.c.OfxStatus {
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    out[0] = @intCast(one.keys.items.len);
    return fx.c.kOfxStatOK;
}

fn paramKeyTime(param: ?*fx.c.OfxParamStruct, at: c_uint, out: [*c]fx.c.OfxTime) callconv(.c) fx.c.OfxStatus {
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    if (at >= one.keys.items.len) return fx.c.kOfxStatErrBadIndex;
    out[0] = one.keys.items[at].at;
    return fx.c.kOfxStatOK;
}

fn paramKeyIndex(param: ?*fx.c.OfxParamStruct, when: fx.c.OfxTime, direction: c_int, out: [*c]c_int) callconv(.c) fx.c.OfxStatus {
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    for (one.keys.items, 0..) |key, at| {
        const matches = switch (direction) {
            0 => key.at == when,
            1 => key.at > when,
            else => key.at < when,
        };
        if (matches) {
            out[0] = @intCast(at);
            return fx.c.kOfxStatOK;
        }
    }
    return fx.c.kOfxStatFailed;
}

fn paramDeleteKey(param: ?*fx.c.OfxParamStruct, when: fx.c.OfxTime) callconv(.c) fx.c.OfxStatus {
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    for (one.keys.items, 0..) |key, at| {
        if (key.at != when) continue;
        _ = one.keys.orderedRemove(at);
        return fx.c.kOfxStatOK;
    }
    return fx.c.kOfxStatFailed;
}

fn paramDeleteAllKeys(param: ?*fx.c.OfxParamStruct) callconv(.c) fx.c.OfxStatus {
    const one = paramFor(param) orelse return fx.c.kOfxStatErrBadIndex;
    one.keys.clearRetainingCapacity();
    return fx.c.kOfxStatOK;
}

fn paramCopy(into: ?*fx.c.OfxParamStruct, from: ?*fx.c.OfxParamStruct, offset: fx.c.OfxTime, range: [*c]const fx.c.OfxRangeD) callconv(.c) fx.c.OfxStatus {
    _ = range;
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.live orelse return fx.c.kOfxStatFailed;
    const target = paramFor(into) orelse return fx.c.kOfxStatErrBadIndex;
    const source = paramFor(from) orelse return fx.c.kOfxStatErrBadIndex;
    target.value = source.value;
    target.keys.clearRetainingCapacity();
    for (source.keys.items) |key| {
        target.keys.append(held.gpa, .{ .at = key.at + offset, .value = key.value }) catch return fx.c.kOfxStatErrMemory;
    }
    return fx.c.kOfxStatOK;
}

/// A host that keeps no undo stack still answers, because a plugin brackets
/// its own edits with these and a missing answer reads as a failure.
fn paramEditBegin(params: ?*fx.c.OfxParamSetStruct, name: [*c]const u8) callconv(.c) fx.c.OfxStatus {
    _ = params;
    _ = name;
    return fx.c.kOfxStatOK;
}

fn paramEditEnd(params: ?*fx.c.OfxParamSetStruct) callconv(.c) fx.c.OfxStatus {
    _ = params;
    return fx.c.kOfxStatOK;
}

const parameter_suite: fx.c.OfxParameterSuiteV1 = .{
    .paramDefine = paramDefine,
    .paramGetHandle = paramHandle,
    .paramSetGetPropertySet = paramSetProperties,
    .paramGetPropertySet = paramProperties,
    .paramGetValue = goss_fx_param_get_value,
    .paramGetValueAtTime = goss_fx_param_get_value_at_time,
    .paramGetDerivative = goss_fx_param_derivative,
    .paramGetIntegral = goss_fx_param_integral,
    .paramSetValue = goss_fx_param_set_value,
    .paramSetValueAtTime = goss_fx_param_set_value_at_time,
    .paramGetNumKeys = paramKeyCount,
    .paramGetKeyTime = paramKeyTime,
    .paramGetKeyIndex = paramKeyIndex,
    .paramDeleteKey = paramDeleteKey,
    .paramDeleteAllKeys = paramDeleteAllKeys,
    .paramCopy = paramCopy,
    .paramEditBegin = paramEditBegin,
    .paramEditEnd = paramEditEnd,
};

/// The memory suite, answered out of the host's own allocator so a plugin's
/// allocations are bounded by the engine rather than by the process.
fn memoryAlloc(handle: ?*anyopaque, bytes: usize, out: [*c]?*anyopaque) callconv(.c) fx.c.OfxStatus {
    _ = handle;
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.gpa.alignedAlloc(u8, .of(usize), bytes + @sizeOf(usize)) catch return fx.c.kOfxStatErrMemory;
    // The length is kept in front of what the plugin is given, so a free can
    // hand the allocator back exactly what it lent.
    std.mem.writeInt(usize, held[0..@sizeOf(usize)], bytes + @sizeOf(usize), .little);
    out[0] = @ptrCast(held.ptr + @sizeOf(usize));
    return fx.c.kOfxStatOK;
}

fn memoryFree(pointer: ?*anyopaque) callconv(.c) fx.c.OfxStatus {
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held: [*]u8 = @ptrCast(@alignCast(pointer orelse return fx.c.kOfxStatOK));
    const start = held - @sizeOf(usize);
    const bytes = std.mem.readInt(usize, start[0..@sizeOf(usize)], .little);
    live.gpa.free(@as([*]align(@alignOf(usize)) u8, @alignCast(start))[0..bytes]);
    return fx.c.kOfxStatOK;
}

const memory_suite: fx.c.OfxMemorySuiteV1 = .{ .memoryAlloc = memoryAlloc, .memoryFree = memoryFree };

/// The effect an instance handle names, which is the handle this host hands
/// a plugin at creation and the one it hands back on every suite call.
fn effectOf(instance: ?*anyopaque) ?*Effect {
    const live = (Host.only orelse return null).live orelse return null;
    if (instance == null) return null;
    const asked: *anyopaque = instance.?;
    if (asked == @as(*anyopaque, @ptrCast(live)) or asked == @as(*anyopaque, @ptrCast(&live.instance))) return live;
    return null;
}

/// The timeline suite: where the footage stands, and where the plugin asks it
/// to go. A time outside the footage is refused as the contract says.
fn timelineGetTime(instance: ?*anyopaque, time: [*c]f64) callconv(.c) fx.c.OfxStatus {
    const effect = effectOf(instance) orelse return fx.c.kOfxStatErrBadHandle;
    if (time == null) return fx.c.kOfxStatErrBadHandle;
    time[0] = effect.at_time;
    return fx.c.kOfxStatOK;
}

fn timelineGotoTime(instance: ?*anyopaque, time: f64) callconv(.c) fx.c.OfxStatus {
    const effect = effectOf(instance) orelse return fx.c.kOfxStatErrBadHandle;
    if (!std.math.isFinite(time) or time < effect.time_first or time > effect.time_last) return fx.c.kOfxStatErrValue;
    effect.at_time = time;
    return fx.c.kOfxStatOK;
}

fn timelineGetTimeBounds(instance: ?*anyopaque, first: [*c]f64, last: [*c]f64) callconv(.c) fx.c.OfxStatus {
    const effect = effectOf(instance) orelse return fx.c.kOfxStatErrBadHandle;
    if (first == null or last == null) return fx.c.kOfxStatErrBadHandle;
    first[0] = effect.time_first;
    last[0] = effect.time_last;
    return fx.c.kOfxStatOK;
}

const timeline_suite: fx.c.OfxTimeLineSuiteV1 = .{
    .getTime = timelineGetTime,
    .gotoTime = timelineGotoTime,
    .getTimeBounds = timelineGetTimeBounds,
};

/// The progress suite: a plugin says what it is doing and how far it has
/// come, and learns from the update whether the host wants it to stop.
fn progressBegin(effect: *Effect, label: ?[*:0]const u8) void {
    effect.progress = 0;
    const text: []const u8 = if (label) |held| std.mem.span(held) else "";
    effect.progress_label_len = @min(text.len, effect.progress_label.len);
    @memcpy(effect.progress_label[0..effect.progress_label_len], text[0..effect.progress_label_len]);
}

fn progressStartV1(instance: ?*anyopaque, label: [*c]const u8) callconv(.c) fx.c.OfxStatus {
    const effect = effectOf(instance) orelse return fx.c.kOfxStatErrBadHandle;
    progressBegin(effect, label);
    return fx.c.kOfxStatOK;
}

fn progressStartV2(instance: ?*anyopaque, message: [*c]const u8, message_id: [*c]const u8) callconv(.c) fx.c.OfxStatus {
    _ = message_id;
    const effect = effectOf(instance) orelse return fx.c.kOfxStatErrBadHandle;
    progressBegin(effect, message);
    return fx.c.kOfxStatOK;
}

fn progressUpdate(instance: ?*anyopaque, progress: f64) callconv(.c) fx.c.OfxStatus {
    const effect = effectOf(instance) orelse return fx.c.kOfxStatErrBadHandle;
    if (!std.math.isFinite(progress)) return fx.c.kOfxStatErrValue;
    effect.progress = @min(1, @max(0, progress));
    return if (effect.cancelled) fx.c.kOfxStatReplyNo else fx.c.kOfxStatOK;
}

fn progressEnd(instance: ?*anyopaque) callconv(.c) fx.c.OfxStatus {
    const effect = effectOf(instance) orelse return fx.c.kOfxStatErrBadHandle;
    effect.progress = null;
    effect.progress_label_len = 0;
    return fx.c.kOfxStatOK;
}

const progress_suite_v1: fx.c.OfxProgressSuiteV1 = .{ .progressStart = progressStartV1, .progressUpdate = progressUpdate, .progressEnd = progressEnd };
const progress_suite_v2: fx.c.OfxProgressSuiteV2 = .{ .progressStart = progressStartV2, .progressUpdate = progressUpdate, .progressEnd = progressEnd };

/// Where a formatted message lands: kept on the effect by kind, the persistent
/// one apart. A question has nobody here to answer it and is answered no.
fn messageSink(handle: ?*anyopaque, kind: [*c]const u8, id: [*c]const u8, text: [*c]const u8, persistent: c_int) callconv(.c) fx.c.OfxStatus {
    _ = id;
    const effect = effectOf(handle) orelse return fx.c.kOfxStatErrBadHandle;
    const kind_text: []const u8 = if (kind) |held| std.mem.span(held) else "";
    const body: []const u8 = if (text) |held| std.mem.span(held) else "";
    if (persistent != 0) effect.persistent_message.set(kind_text, body) else effect.last_message.set(kind_text, body);
    if (std.mem.eql(u8, kind_text, std.mem.span(@as([*:0]const u8, fx.c.kOfxMessageQuestion)))) return fx.c.kOfxStatReplyNo;
    return fx.c.kOfxStatOK;
}

fn clearPersistentMessage(handle: ?*anyopaque) callconv(.c) fx.c.OfxStatus {
    const effect = effectOf(handle) orelse return fx.c.kOfxStatErrBadHandle;
    effect.persistent_message = .{};
    return fx.c.kOfxStatOK;
}

extern fn goss_fx_message_bind(sink: *const fn (?*anyopaque, [*c]const u8, [*c]const u8, [*c]const u8, c_int) callconv(.c) fx.c.OfxStatus) callconv(.c) void;
extern fn goss_fx_message(handle: ?*anyopaque, kind: [*c]const u8, id: [*c]const u8, format: [*c]const u8, ...) callconv(.c) fx.c.OfxStatus;
extern fn goss_fx_set_persistent_message(handle: ?*anyopaque, kind: [*c]const u8, id: [*c]const u8, format: [*c]const u8, ...) callconv(.c) fx.c.OfxStatus;

const message_suite_v1: fx.c.OfxMessageSuiteV1 = .{ .message = goss_fx_message };
const message_suite_v2: fx.c.OfxMessageSuiteV2 = .{
    .message = goss_fx_message,
    .setPersistentMessage = goss_fx_set_persistent_message,
    .clearPersistentMessage = clearPersistentMessage,
};

/// The threading suite. The engine owns its own threads, so a plugin asking
/// to be spread across them is run on the calling thread and told there is
/// one, which the contract allows and a plugin must handle.
fn multiThread(kernel: ?*const fn (c_uint, c_uint, ?*anyopaque) callconv(.c) void, threads: c_uint, arguments: ?*anyopaque) callconv(.c) fx.c.OfxStatus {
    const run = kernel orelse return fx.c.kOfxStatErrValue;
    run(0, @max(threads, 1), arguments);
    return fx.c.kOfxStatOK;
}

fn threadCount(out: [*c]c_uint) callconv(.c) fx.c.OfxStatus {
    out[0] = 1;
    return fx.c.kOfxStatOK;
}

fn threadIndex(out: [*c]c_uint) callconv(.c) fx.c.OfxStatus {
    out[0] = 0;
    return fx.c.kOfxStatOK;
}

fn spawnedThread() callconv(.c) c_int {
    return 0;
}

fn mutexCreate(out: [*c]?*fx.c.OfxMutex, count: c_int) callconv(.c) fx.c.OfxStatus {
    _ = count;
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held = live.gpa.create(std.atomic.Mutex) catch return fx.c.kOfxStatErrMemory;
    held.* = .unlocked;
    out[0] = @ptrCast(held);
    return fx.c.kOfxStatOK;
}

fn mutexDestroy(handle: ?*const fx.c.OfxMutex) callconv(.c) fx.c.OfxStatus {
    const live = Host.only orelse return fx.c.kOfxStatFailed;
    const held: *std.atomic.Mutex = @ptrCast(@alignCast(@constCast(handle orelse return fx.c.kOfxStatOK)));
    live.gpa.destroy(held);
    return fx.c.kOfxStatOK;
}

fn mutexLock(handle: ?*const fx.c.OfxMutex) callconv(.c) fx.c.OfxStatus {
    const held: *std.atomic.Mutex = @ptrCast(@alignCast(@constCast(handle orelse return fx.c.kOfxStatErrBadIndex)));
    // The engine runs a plugin on the calling thread, so a lock it asks for
    // is held by spinning rather than by parking a thread that is not there.
    while (!held.tryLock()) std.atomic.spinLoopHint();
    return fx.c.kOfxStatOK;
}

fn mutexUnlock(handle: ?*const fx.c.OfxMutex) callconv(.c) fx.c.OfxStatus {
    const held: *std.atomic.Mutex = @ptrCast(@alignCast(@constCast(handle orelse return fx.c.kOfxStatErrBadIndex)));
    held.unlock();
    return fx.c.kOfxStatOK;
}

fn mutexTryLock(handle: ?*const fx.c.OfxMutex) callconv(.c) fx.c.OfxStatus {
    const held: *std.atomic.Mutex = @ptrCast(@alignCast(@constCast(handle orelse return fx.c.kOfxStatErrBadIndex)));
    return if (held.tryLock()) fx.c.kOfxStatOK else fx.c.kOfxStatFailed;
}

const thread_suite: fx.c.OfxMultiThreadSuiteV1 = .{
    .multiThread = multiThread,
    .multiThreadNumCPUs = threadCount,
    .multiThreadIndex = threadIndex,
    .multiThreadIsSpawnedThread = spawnedThread,
    .mutexCreate = mutexCreate,
    .mutexDestroy = mutexDestroy,
    .mutexLock = mutexLock,
    .mutexUnLock = mutexUnlock,
    .mutexTryLock = mutexTryLock,
};

const t = std.testing;

/// The plugin a test drives: the same entry points a shared library publishes,
/// linked in rather than opened, so the contract is exercised without a file.
extern fn OfxGetNumberOfPlugins() callconv(.c) i32;
extern fn OfxGetPlugin(index: i32) callconv(.c) ?*const fx.c.OfxPlugin;
extern fn OfxGetPluginDissolve(index: i32) callconv(.c) ?*const fx.c.OfxPlugin;

test "the upstream project's own plugin, unmodified, renders through this host" {
    if (OfxGetNumberOfPlugins() < 1) return error.SkipZigTest;
    const plugin = OfxGetPlugin(0) orelse return error.NoPlugin;
    // It is the upstream example, by its own identifier, not one written here.
    try t.expectEqualStrings("uk.co.thefoundry.OfxInvertExample", std.mem.span(plugin.pluginIdentifier));

    const host = try Host.init(t.allocator);
    defer host.deinit();
    const effect = try host.open(plugin);
    defer host.close(effect);
    host.live = effect;
    defer host.live = null;

    try effect.describe(fx.context.filter);
    try effect.create();

    // A picture with a known answer: upstream inverts all four channels,
    // alpha included, so every channel is checked rather than a count.
    const side: u32 = 8;
    var source: [8 * 8 * 4]u8 = undefined;
    var drawn: [8 * 8 * 4]u8 = @splat(0);
    for (0..side * side) |at| {
        source[at * 4 + 0] = @intCast(at % 256);
        source[at * 4 + 1] = @intCast((at * 3) % 256);
        source[at * 4 + 2] = @intCast((at * 7) % 256);
        source[at * 4 + 3] = 200;
    }
    try effect.bind(std.mem.span(@as([*:0]const u8, fx.c.kOfxImageEffectSimpleSourceClipName)), .{ .pixels = &source, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind(std.mem.span(@as([*:0]const u8, fx.c.kOfxImageEffectOutputClipName)), .{ .pixels = &drawn, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.render(0, .{ 0, 0, @intCast(side), @intCast(side) });

    for (0..side * side * 4) |at| {
        try t.expectEqual(@as(u8, 255) - source[at], drawn[at]);
    }
}

test "a transition plugin reads an animated parameter and joins two sources" {
    const plugin = OfxGetPluginDissolve(0) orelse return error.NoPlugin;
    const host = try Host.init(t.allocator);
    defer host.deinit();
    const effect = try host.open(plugin);
    defer host.close(effect);
    host.live = effect;
    defer host.live = null;

    try effect.describe(fx.context.transition);
    try effect.create();

    // The parameter the plugin declared is the one the host now holds.
    try t.expect(effect.parameters().len == 1);
    try t.expectEqualStrings("Transition", effect.parameters()[0].name);

    const side: u32 = 4;
    var from: [4 * 4 * 4]u8 = @splat(0);
    var to: [4 * 4 * 4]u8 = @splat(255);
    var drawn: [4 * 4 * 4]u8 = @splat(0);
    try effect.bind("SourceFrom", .{ .pixels = &from, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("SourceTo", .{ .pixels = &to, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("Output", .{ .pixels = &drawn, .width = side, .height = side, .row_bytes = side * 4 });

    // Nothing drawn at the start, everything at the end, and the halfway
    // frame between them: the parameter animates and the plugin reads it.
    try effect.keyParam("Transition", 0, 0);
    try effect.keyParam("Transition", 10, 1);

    // Where the transition has not started the plugin says the host may take
    // its first source untouched rather than render at all.
    const standing = try effect.isIdentity(0);
    try t.expect(standing != null);
    t.allocator.free(standing.?);

    try effect.render(5, .{ 0, 0, @intCast(side), @intCast(side) });
    for (0..side * side * 4) |at| try t.expectApproxEqAbs(@as(f32, 128), @as(f32, @floatFromInt(drawn[at])), 1);

    try effect.render(10, .{ 0, 0, @intCast(side), @intCast(side) });
    for (0..side * side * 4) |at| try t.expectEqual(@as(u8, 255), drawn[at]);

    // What the effect covers comes from the source it was given.
    const covered = try effect.regionOfDefinition(5);
    try t.expectApproxEqAbs(@as(f64, @floatFromInt(side)), covered[2], 0.001);
}

test "a clip answers the frame a plugin asks for rather than only the last one" {
    const plugin = OfxGetPluginDissolve(0) orelse return error.NoPlugin;
    const host = try Host.init(t.allocator);
    defer host.deinit();
    const effect = try host.open(plugin);
    defer host.close(effect);
    host.live = effect;
    defer host.live = null;
    try effect.describe(fx.context.transition);
    try effect.create();

    const side: u32 = 2;
    var early: [2 * 2 * 4]u8 = @splat(10);
    var late: [2 * 2 * 4]u8 = @splat(200);
    var other: [2 * 2 * 4]u8 = @splat(0);
    var drawn: [2 * 2 * 4]u8 = @splat(0);
    try effect.bindAt("SourceFrom", 0, .{ .pixels = &early, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bindAt("SourceFrom", 20, .{ .pixels = &late, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("SourceTo", .{ .pixels = &other, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("Output", .{ .pixels = &drawn, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.setParam("Transition", 0);

    // At the later time the earlier frame is not what comes back.
    try effect.render(20, .{ 0, 0, @intCast(side), @intCast(side) });
    try t.expectEqual(@as(u8, 200), drawn[0]);
    try effect.render(0, .{ 0, 0, @intCast(side), @intCast(side) });
    try t.expectEqual(@as(u8, 10), drawn[0]);
}

test "the timeline, progress and message suites answer a plugin as the contract says" {
    if (OfxGetNumberOfPlugins() < 1) return error.SkipZigTest;
    const plugin = OfxGetPlugin(0) orelse return error.NoPlugin;
    const host = try Host.init(t.allocator);
    defer host.deinit();
    const effect = try host.open(plugin);
    defer host.close(effect);
    host.live = effect;
    defer host.live = null;
    try effect.describe(fx.context.filter);
    try effect.create();
    const handle: ?*anyopaque = @ptrCast(effect);

    // The timeline stands on the footage: a frame outside it is refused.
    const timeline: *const fx.c.OfxTimeLineSuiteV1 = @ptrCast(@alignCast(fetchSuite(null, fx.c.kOfxTimeLineSuite, 1).?));
    effect.setTimeBounds(0, 48);
    var first: f64 = -1;
    var last: f64 = -1;
    try t.expectEqual(fx.c.kOfxStatOK, timeline.getTimeBounds.?(handle, &first, &last));
    try t.expectEqual(@as(f64, 48), last);
    try t.expectEqual(fx.c.kOfxStatOK, timeline.gotoTime.?(handle, 12));
    var now: f64 = 0;
    try t.expectEqual(fx.c.kOfxStatOK, timeline.getTime.?(handle, &now));
    try t.expectEqual(@as(f64, 12), now);
    try t.expectEqual(fx.c.kOfxStatErrValue, timeline.gotoTime.?(handle, 49));
    try t.expectEqual(fx.c.kOfxStatErrBadHandle, timeline.getTime.?(null, &now));

    // Progress is kept while the work runs and answers the host's cancel.
    const progress: *const fx.c.OfxProgressSuiteV2 = @ptrCast(@alignCast(fetchSuite(null, fx.c.kOfxProgressSuite, 2).?));
    try t.expectEqual(fx.c.kOfxStatOK, progress.progressStart.?(handle, "Inverting", "invert"));
    try t.expectEqualStrings("Inverting", effect.progress_label[0..effect.progress_label_len]);
    try t.expectEqual(fx.c.kOfxStatOK, progress.progressUpdate.?(handle, 0.5));
    try t.expectEqual(@as(f64, 0.5), effect.progress.?);
    effect.cancelled = true;
    try t.expectEqual(fx.c.kOfxStatReplyNo, progress.progressUpdate.?(handle, 0.75));
    effect.cancelled = false;
    try t.expectEqual(fx.c.kOfxStatOK, progress.progressEnd.?(handle));
    try t.expect(effect.progress == null);
    try t.expect(fetchSuite(null, fx.c.kOfxProgressSuite, 3) == null);

    // A message is laid out from the plugin's own format; an error persists
    // until cleared and says it should stop the host; a question is answered no.
    const messages: *const fx.c.OfxMessageSuiteV2 = @ptrCast(@alignCast(fetchSuite(null, fx.c.kOfxMessageSuite, 2).?));
    try t.expectEqual(fx.c.kOfxStatOK, messages.message.?(handle, fx.c.kOfxMessageMessage, "note", "frame %d of %d at %.2f (%s)", @as(c_int, 3), @as(c_int, 48), @as(f64, 0.25), "fine"));
    try t.expectEqualStrings("frame 3 of 48 at 0.25 (fine)", effect.last_message.body());
    try t.expect(!effect.last_message.stops());
    try t.expectEqual(fx.c.kOfxStatOK, messages.setPersistentMessage.?(handle, fx.c.kOfxMessageError, "bad", "no %s", "source"));
    try t.expectEqualStrings("no source", effect.persistent_message.body());
    try t.expect(effect.persistent_message.stops());
    try t.expectEqual(fx.c.kOfxStatOK, messages.clearPersistentMessage.?(handle));
    try t.expectEqual(@as(usize, 0), effect.persistent_message.text_len);
    try t.expectEqual(fx.c.kOfxStatReplyNo, messages.message.?(handle, fx.c.kOfxMessageQuestion, "ask", "continue?"));
}

test "a plugin that takes reals renders them exactly, asks for them, and a byte-only plugin is never handed them" {
    const host = try Host.init(t.allocator);
    defer host.deinit();
    const plugin = OfxGetPluginDissolve(0) orelse return error.NoPlugin;
    const effect = try host.open(plugin);
    defer host.close(effect);
    host.live = effect;
    defer host.live = null;
    try effect.describe(fx.context.transition);
    try effect.create();
    try t.expect(effect.supportsDepth(fx.depth.float));
    try t.expect(!effect.supportsDepth(fx.depth.short));

    const side: u32 = 4;
    var from: [4 * 4 * 4]f32 = @splat(0.0);
    var to: [4 * 4 * 4]f32 = @splat(1.0);
    var drawn: [4 * 4 * 4]f32 = @splat(-1.0);
    const row: u32 = side * 16;
    try effect.bind("SourceFrom", .{ .pixels = std.mem.sliceAsBytes(&from), .width = side, .height = side, .row_bytes = row, .depth = fx.depth.float });
    try effect.bind("SourceTo", .{ .pixels = std.mem.sliceAsBytes(&to), .width = side, .height = side, .row_bytes = row, .depth = fx.depth.float });
    try effect.bind("Output", .{ .pixels = std.mem.sliceAsBytes(&drawn), .width = side, .height = side, .row_bytes = row, .depth = fx.depth.float });
    // Asked its preferences, the dissolve asks for reals on every clip.
    try t.expect(try effect.negotiate());
    try t.expectEqualStrings(fx.depth.float, effect.preferredDepth("Output").?);
    try effect.setParam("Transition", 0.25);
    try effect.render(0, .{ 0, 0, @intCast(side), @intCast(side) });
    for (drawn) |value| try t.expectApproxEqAbs(@as(f32, 0.25), value, 1e-6);

    // The upstream plugin states eight-bit alone, so a real image never reaches it.
    if (OfxGetNumberOfPlugins() < 1) return error.SkipZigTest;
    const invert = try host.open(OfxGetPlugin(0) orelse return error.NoPlugin);
    defer host.close(invert);
    try invert.describe(fx.context.filter);
    try invert.create();
    try t.expectError(error.Depth, invert.bind("Source", .{ .pixels = std.mem.sliceAsBytes(&from), .width = side, .height = side, .row_bytes = row, .depth = fx.depth.float }));
}

test "a run of frames is rendered as one sequence, opened and closed around every frame" {
    const plugin = OfxGetPluginDissolve(0) orelse return error.NoPlugin;
    const host = try Host.init(t.allocator);
    defer host.deinit();
    const effect = try host.open(plugin);
    defer host.close(effect);
    host.live = effect;
    defer host.live = null;
    try effect.describe(fx.context.transition);
    try effect.create();
    const side: u32 = 2;
    var from: [2 * 2 * 4]u8 = @splat(0);
    var to: [2 * 2 * 4]u8 = @splat(200);
    var drawn: [2 * 2 * 4]u8 = @splat(7);
    try effect.bind("SourceFrom", .{ .pixels = &from, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("SourceTo", .{ .pixels = &to, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("Output", .{ .pixels = &drawn, .width = side, .height = side, .row_bytes = side * 4 });
    // The mix animates from nothing to all over the run; the last frame
    // rendered is the one left in the output.
    try effect.keyParam("Transition", 0, 0);
    try effect.keyParam("Transition", 20, 1);
    try effect.renderSequence(0, 20, 10, .{ 0, 0, @intCast(side), @intCast(side) });
    try t.expectEqual(@as(u8, 200), drawn[0]);
    try effect.renderSequence(0, 10, 10, .{ 0, 0, @intCast(side), @intCast(side) });
    try t.expectEqual(@as(u8, 100), drawn[0]);
    // A step that would never advance is refused rather than looped on.
    try t.expectError(error.Render, effect.renderSequence(0, 10, 0, .{ 0, 0, @intCast(side), @intCast(side) }));
}

test "a window past the bound output is cut to it and rendered in tiles" {
    const plugin = OfxGetPluginDissolve(0) orelse return error.NoPlugin;
    const host = try Host.init(t.allocator);
    defer host.deinit();
    const effect = try host.open(plugin);
    defer host.close(effect);
    host.live = effect;
    defer host.live = null;
    try effect.describe(fx.context.transition);
    try effect.create();
    const side: u32 = 4;
    var from: [4 * 4 * 4]u8 = @splat(0);
    var to: [4 * 4 * 4]u8 = @splat(200);
    var drawn: [4 * 4 * 4]u8 = @splat(7);
    try effect.bind("SourceFrom", .{ .pixels = &from, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("SourceTo", .{ .pixels = &to, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.bind("Output", .{ .pixels = &drawn, .width = side, .height = side, .row_bytes = side * 4 });
    try effect.keyParam("Transition", 0, 1);
    // Asked for twice the image in three-pixel tiles, the host renders the
    // image and no more: every pixel is drawn, none past the edge is touched.
    try effect.renderTiled(0, .{ -2, -2, 8, 8 }, 3);
    for (drawn) |one| try t.expectEqual(@as(u8, 200), one);
    // A window with nothing inside the output is refused rather than drawn.
    try t.expectError(error.Render, effect.renderTiled(0, .{ 4, 4, 9, 9 }, 3));
    // The reference transition carries no overlay, and the host says so.
    try t.expect(!effect.hasOverlay());
}
