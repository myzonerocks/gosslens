import CGosslens
import Foundation

/// A device haptic a haptic trigger asked for. style is the style index (0
/// light, 1 medium, 2 heavy, 3 soft, 4 rigid, 5 success, 6 warning, 7 failure)
/// and intensity a 0..1 hint the platform may honor.
public struct Haptic {
    public let style: UInt32
    public let intensity: Float
}

/// The live signals goss_session_tick_lens evaluates a lens's compiled
/// triggers against. hasFace false means every face-driven signal reads
/// as false regardless of what blendshapes holds.
public struct GossLensSignals {
    public var hasFace: Bool
    public var handsPresent: Bool
    public var tap: Bool
    public var worldTrackingState: Double
    public var audioLevel: Double
    public var blendshapes: [Float]

    public init(hasFace: Bool = false, handsPresent: Bool = false, tap: Bool = false, worldTrackingState: Double = 0, audioLevel: Double = 0, blendshapes: [Float] = []) {
        self.hasFace = hasFace
        self.handsPresent = handsPresent
        self.tap = tap
        self.worldTrackingState = worldTrackingState
        self.audioLevel = audioLevel
        self.blendshapes = blendshapes
    }

    func withRaw<R>(_ body: (inout goss_lens_signals) throws -> R) rethrows -> R {
        var raw = goss_lens_signals()
        raw.has_face = hasFace
        raw.hands_present = handsPresent
        raw.tap = tap
        raw.world_tracking_state = worldTrackingState
        raw.audio_level = audioLevel
        withUnsafeMutableBytes(of: &raw.blendshapes) { dest in
            let floats = dest.bindMemory(to: Float.self)
            for i in 0..<min(floats.count, blendshapes.count) {
                floats[i] = blendshapes[i]
            }
        }
        return try body(&raw)
    }
}

/// Lens lifecycle, reached directly off GossSession rather than its own
/// handle type.
extension GossSession {
    /// Replaces any currently active lens with the one manifestJson
    /// describes, and applies its default effect values to the beauty
    /// chain if one is enabled.
    /// Returns false when the lens is live but a node the manifest did not mark
    /// optional could not do what it asked; nodeReports says which and why.
    /// Throws only when the lens did not activate at all.
    @discardableResult
    public func activateLens(manifestJson: Data) throws -> Bool {
        try manifestJson.withUnsafeBytes { buffer in
            try activated(goss_session_activate_lens(handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count))
        }
    }

    /// Hands the engine one bundle asset's bytes under its manifest name
    /// ahead of a JSON activateLens, so a lens's models and label files load
    /// from memory with no bundle directory. Empty data removes a previously
    /// staged name; the engine keeps its own copy.
    public func provideLensAsset(name: String, bytes: Data) throws {
        let id = Array(name.utf8)
        try bytes.withUnsafeBytes { buffer in
            try checked(goss_session_provide_lens_asset(handle, id, id.count, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count))
        }
    }

    /// Same activation activateLens performs, from
    /// bundlePath/manifest.json, plus compiling a program for every
    /// shader.pass node the lens splices.
    /// The directory sibling of activateLens, with the same Bool meaning.
    @discardableResult
    public func activateLensFromDirectory(bundlePath: String) throws -> Bool {
        let bytes = Array(bundlePath.utf8)
        return try bytes.withUnsafeBufferPointer { buffer in
            try activated(goss_session_activate_lens_from_directory(handle, buffer.baseAddress, buffer.count))
        }
    }

    /// Unsplices the active lens. Accepts no active lens and does
    /// nothing.
    public func deactivateLens() {
        goss_session_deactivate_lens(handle)
    }

    /// Advances the active lens by dtUs of real time, applying every
    /// effect value its triggers change to the beauty chain. Throws
    /// .again with no active lens.
    public func tickLens(dtUs: UInt32, signals: GossLensSignals) throws {
        try signals.withRaw { raw in
            try checked(goss_session_tick_lens(handle, dtUs, &raw))
        }
    }

    /// Reads a live parameter of the active lens by name, including whatever
    /// a script node last wrote. Throws .again with no active lens.
    public func parameterValue(_ name: String) throws -> Float {
        var value: Float = 0
        let bytes = Array(name.utf8)
        try bytes.withUnsafeBufferPointer { buffer in
            try checked(goss_session_parameter_value(handle, buffer.baseAddress, buffer.count, &value))
        }
        return value
    }

    /// Writes a live parameter of the active lens by name, clamped into the
    /// range the manifest declares: what a strength or amount dial calls.
    public func setParameter(_ name: String, _ value: Float) throws {
        let bytes = Array(name.utf8)
        try bytes.withUnsafeBufferPointer { buffer in
            try checked(goss_session_set_parameter(handle, buffer.baseAddress, buffer.count, value))
        }
    }

    /// What the lens worn now needs of its host before it can draw, as the
    /// GOSS_LENS_WANTS_* bits. Nil with no lens on, which is not the same as a
    /// lens that needs nothing.
    public func lensRequirements() throws -> UInt32? {
        var wants: UInt32 = 0
        let status = goss_session_lens_requirements(handle, &wants)
        if status == GOSS_AGAIN { return nil }
        try checked(status)
        return wants
    }

    /// Pulls the next block of mixed lens audio (frames interleaved s16) that
    /// play_sound triggers produced, for the app to route to platform audio.
    public func pullAudio(into out: inout [Int16], frames: UInt32) throws {
        try out.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_pull_audio(handle, buffer.baseAddress, frames))
        }
    }

    /// Folds the active lens sound into the caller's outgoing call/live track:
    /// `mic` (interleaved f32 at `sampleRate`/`channels`, or nil for silence)
    /// summed with the 48 kHz mono lens mixer resampled to that rate; returns
    /// the mixed interleaved s16. Advances the mixer once, replacing `pullAudio`.
    /// The same fold from and into storage the caller keeps: `mic` interleaved floats or nil for
    /// silence, `out` at least frameCount*channels 16-bit samples. Nothing here allocates.
    public func mixOutputAudio(
        mic: UnsafePointer<Float>?, into out: UnsafeMutablePointer<Int16>, frameCount: UInt32, sampleRate: UInt32, channels: UInt32,
    ) throws {
        try checked(goss_session_mix_output_audio(handle, mic, out, frameCount, sampleRate, channels))
    }

    public func mixOutputAudio(mic: [Float]?, frameCount: UInt32, sampleRate: UInt32, channels: UInt32) throws -> [Int16] {
        var out = [Int16](repeating: 0, count: Int(frameCount) * Int(channels))
        try out.withUnsafeMutableBufferPointer { outBuffer in
            if let mic = mic {
                try mic.withUnsafeBufferPointer { micBuffer in
                    try checked(goss_session_mix_output_audio(handle, micBuffer.baseAddress, outBuffer.baseAddress, frameCount, sampleRate, channels))
                }
            } else {
                try checked(goss_session_mix_output_audio(handle, nil, outBuffer.baseAddress, frameCount, sampleRate, channels))
            }
        }
        return out
    }

    /// Stores validated camera-hardware intent on the session; the engine
    /// normalizes every field. Read it back with `cameraControls` and apply it
    /// to the platform camera - the engine never touches camera hardware.
    public func setCameraControls(_ controls: goss_camera_controls) throws {
        var c = controls
        try checked(goss_session_set_camera_controls(handle, &c))
    }

    /// The normalized camera controls for the SDK to apply to the platform camera.
    public var cameraControls: goss_camera_controls {
        get throws {
            var out = goss_camera_controls()
            try checked(goss_session_camera_controls(handle, &out))
            return out
        }
    }

    /// Stores the recording policy the SDK applies to the platform recorder.
    public func setRecordingPolicy(_ policy: goss_recording_policy) throws {
        var p = policy
        try checked(goss_session_set_recording_policy(handle, &p))
    }

    public var recordingPolicy: goss_recording_policy {
        get throws {
            var out = goss_recording_policy()
            try checked(goss_session_recording_policy(handle, &out))
            return out
        }
    }

    /// Stores the capture-UI intent the app renders (grid, timer, night mode, the
    /// front-screen flash).
    public func setCaptureUi(_ ui: goss_capture_ui) throws {
        var u = ui
        try checked(goss_session_set_capture_ui(handle, &u))
    }

    public var captureUi: goss_capture_ui {
        get throws {
            var out = goss_capture_ui()
            try checked(goss_session_capture_ui(handle, &out))
            return out
        }
    }

    /// Fires a named event the next `tickLens` delivers to the lens's
    /// `event('name')` triggers for one tick. Drive an on-screen effect from an
    /// app moment; the engine knows the name, never its meaning.
    public func fireEvent(_ name: String) throws {
        var bytes = Array(name.utf8)
        try bytes.withUnsafeMutableBufferPointer { buf in
            try checked(goss_session_fire_event(handle, buf.baseAddress, buf.count))
        }
    }

    /// Registers a named RGBA source for multi-source composition (Duet, Stitch,
    /// live grids). The camera is the implicit source 0.
    public func defineSource(_ name: String) throws {
        var b = Array(name.utf8)
        try b.withUnsafeMutableBufferPointer { buf in
            try checked(goss_session_define_source(handle, buf.baseAddress, buf.count))
        }
    }

    public func removeSource(_ name: String) throws {
        var b = Array(name.utf8)
        try b.withUnsafeMutableBufferPointer { buf in
            try checked(goss_session_remove_source(handle, buf.baseAddress, buf.count))
        }
    }

    /// Uploads one RGBA/BGRA frame into a named source (pixelFormat 3 BGRA, 4 RGBA).
    /// Zero-copy for a named source: one platform texture handle (an MTLTexture over the second
    /// camera's buffer) wrapped, not read, so a second lens composites at no per-frame copy. The
    /// platform object must outlive the next rendered frame.
    public func submitSourceFrame(_ name: String, desc: GossFrameDesc, plane: UInt64) throws {
        var raw = desc.raw
        var framePlanes = goss_frame_planes(plane_count: 1, reserved: 0, planes: (plane, 0, 0))
        try name.utf8CString.withUnsafeBufferPointer { buffer in
            try checked(goss_session_submit_source_frame(handle, buffer.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: UInt8.self) }, name.utf8.count, &raw, &framePlanes))
        }
    }

    public func submitSourceFrame(_ name: String, rgba: [UInt8], width: UInt32, height: UInt32, stride: UInt32, pixelFormat: UInt32 = 4) throws {
        try rgba.withUnsafeBufferPointer { rb in
            guard let base = rb.baseAddress else { return }
            try submitSourceFrame(
                name, rgba: base, width: width, height: height, stride: stride,
                pixelFormat: GossPixelFormat(rawValue: pixelFormat) ?? .rgba8,
            )
        }
    }

    /// The same upload from a pointer, the sibling of `submitFrameRgbaCopy`: a lane feeding a
    /// source every frame hands the decoder's own buffer over rather than copying it into an
    /// array first, and a clip that was filmed sideways says so here as a camera frame does.
    public func submitSourceFrame(_ name: String, rgba: UnsafePointer<UInt8>, width: UInt32, height: UInt32, stride: UInt32, pixelFormat: GossPixelFormat = .rgba8, rotationDegrees: UInt32 = 0, mirrored: Bool = false, timestampUs: Int64 = 0) throws {
        var mutableName = name
        var raw = GossFrameDesc(width: width, height: height, pixelFormat: pixelFormat, rotationDegrees: rotationDegrees, mirrored: mirrored, timestampUs: timestampUs).raw
        try mutableName.withUTF8 { nb in
            try checked(goss_session_submit_source_frame_rgba_copy(handle, nb.baseAddress, nb.count, &raw, rgba, stride))
        }
    }

    /// Arranges the camera and named sources: 0 custom, 1 side-by-side, 2 top-bottom, 3 pip,
    /// 4 grid, 5 overlay, where every source covers the whole frame and stacks by opacity.
    public func setLayout(_ arrangement: UInt32) throws {
        try checked(goss_session_set_layout(handle, arrangement))
    }

    public func clearLayout() throws {
        try checked(goss_session_clear_layout(handle))
    }

    /// Sets a source's composite blend: opacity, key mode (0 none, 1 matte from
    /// the source alpha, 2 chroma-key, 3 a supplied per-source mask), the chroma
    /// color, and a match similarity. The name "camera" addresses the live camera
    /// base, which has no source mask.
    public func setSourceComposite(_ name: String, opacity: Float = 1, key: UInt32 = 0, chroma: (r: Float, g: Float, b: Float) = (0, 0, 0), similarity: Float = 0) throws {
        var b = Array(name.utf8)
        try b.withUnsafeMutableBufferPointer { buf in
            try checked(goss_session_set_source_composite(handle, buf.baseAddress, buf.count, opacity, key, chroma.r, chroma.g, chroma.b, similarity))
        }
    }

    /// Uploads a per-source matte for key mode 3 (red channel is the mask): an
    /// opaque guest is keyed to a subject without a baked alpha.
    public func submitSourceMask(_ name: String, rgba: [UInt8], width: UInt32, height: UInt32) throws {
        var nameBytes = Array(name.utf8)
        try nameBytes.withUnsafeMutableBufferPointer { nb in
            try rgba.withUnsafeBufferPointer { rb in
                try checked(goss_session_submit_source_mask(handle, nb.baseAddress, nb.count, rb.baseAddress, width, height))
            }
        }
    }

    /// Runs the engine's own segmenter on a source's frames so its key mode 3
    /// matte is computed on-device (a virtual background for a remote guest).
    /// The model is the selfie/hair net enableSegmentation takes; an empty model
    /// tears the source segmenter down.
    public func enableSourceSegmentation(_ name: String, model: Data, threads: Int32) throws {
        var nameBytes = Array(name.utf8)
        try nameBytes.withUnsafeMutableBufferPointer { nb in
            try model.withUnsafeBytes { mb in
                try checked(goss_session_enable_source_segmentation(handle, nb.baseAddress, nb.count, mb.bindMemory(to: UInt8.self).baseAddress, mb.count, threads))
            }
        }
    }

    /// Defines a screen-share source: its frame letterboxes to fit its cell
    /// instead of stretching.
    public func defineScreenShare(_ name: String) throws {
        var b = Array(name.utf8)
        try b.withUnsafeMutableBufferPointer { buf in
            try checked(goss_session_define_screen_share(handle, buf.baseAddress, buf.count))
        }
    }

    /// Feeds a location fix for on-device geo.in_region membership; the location never leaves the engine.
    public func submitLocation(latitude: Double, longitude: Double, accuracyM: Float, timestampUs: Int64) throws {
        try checked(goss_session_submit_location(handle, latitude, longitude, accuracyM, timestampUs))
    }

    /// Sets the geofence circle the app derives from a lens's intended place.
    public func setGeofence(latitude: Double, longitude: Double, radiusM: Double) throws {
        try checked(goss_session_set_geofence(handle, latitude, longitude, radiusM))
    }

    public func clearGeofence() throws {
        try checked(goss_session_clear_geofence(handle))
    }

    /// Sets the geofence to an axis-aligned lat/lon box.
    public func setGeofenceBBox(minLat: Double, minLon: Double, maxLat: Double, maxLon: Double) throws {
        try checked(goss_session_set_geofence_bbox(handle, minLat, minLon, maxLat, maxLon))
    }

    /// Sets the geofence to a polygon ring of `[latitude, longitude]` pairs,
    /// three to 64 vertices.
    public func setGeofencePolygon(_ vertices: [(latitude: Double, longitude: Double)]) throws {
        var coords = [Double]()
        coords.reserveCapacity(vertices.count * 2)
        for v in vertices { coords.append(v.latitude); coords.append(v.longitude) }
        try coords.withUnsafeBufferPointer { buffer in
            try checked(goss_session_set_geofence_polygon(handle, buffer.baseAddress, vertices.count))
        }
    }

    /// Adds a circular region by name alongside the default geofence, so a lens
    /// can watch several places at once with `geo.in_region('name')`; re-adding a
    /// name replaces its region. Up to the engine's named-region cap.
    public func setNamedGeofence(_ name: String, latitude: Double, longitude: Double, radiusM: Double) throws {
        var nameBytes = Array(name.utf8)
        try nameBytes.withUnsafeMutableBufferPointer { nb in
            try checked(goss_session_set_named_geofence(handle, nb.baseAddress, nb.count, latitude, longitude, radiusM))
        }
    }

    /// Adds a polygon region by name (a ring of `[latitude, longitude]` pairs,
    /// three or more), the non-circular counterpart of `setNamedGeofence`, so a
    /// lens fires `geo.in_region('name')` for a non-circular place.
    public func setNamedGeofencePolygon(_ name: String, vertices: [(latitude: Double, longitude: Double)]) throws {
        var nameBytes = Array(name.utf8)
        var coords = [Double]()
        coords.reserveCapacity(vertices.count * 2)
        for v in vertices { coords.append(v.latitude); coords.append(v.longitude) }
        try nameBytes.withUnsafeMutableBufferPointer { nb in
            try coords.withUnsafeBufferPointer { cb in
                try checked(goss_session_set_named_geofence_polygon(handle, nb.baseAddress, nb.count, cb.baseAddress, vertices.count))
            }
        }
    }

    /// Empties the named-region set; the default geofence is untouched.
    public func clearNamedGeofences() throws {
        try checked(goss_session_clear_named_geofences(handle))
    }

    /// Sets the worst fix accuracy (meters) that still counts as inside a region;
    /// zero clears the gate.
    public func setGeoAccuracy(maxAccuracyM: Float) throws {
        try checked(goss_session_set_geo_accuracy(handle, maxAccuracyM))
    }

    /// Tunes the temporal filter every landmark stream runs through: the one-euro
    /// cutoff and beta, the prediction ahead of the tracked frame, the hold a lost
    /// subject is carried through, and on/off. A session starts on the engine defaults.
    public func setTrackingFilter(_ filter: goss_tracking_filter) throws {
        var f = filter
        try checked(goss_session_set_tracking_filter(handle, &f))
    }

    /// Sets the color and half-width (normalized units) the next stroke opens with.
    public func setBrushStyle(red: Float, green: Float, blue: Float, alpha: Float, width: Float) throws {
        try checked(goss_session_brush_set_style(handle, red, green, blue, alpha, width))
    }

    /// Uploads the RGBA sprite a stamp-mode stroke lays along its length, an
    /// emoji or icon the host rasterizes. The bytes are copied.
    public func setBrushStamp(rgba: [UInt8], width: Int, height: Int) throws {
        try rgba.withUnsafeBufferPointer { buffer in
            try checked(goss_session_brush_set_stamp(handle, buffer.baseAddress, UInt32(width), UInt32(height)))
        }
    }

    /// Opens a stroke in the current style. A fresh stroke drops the redo stack.
    public func beginStroke() throws { try checked(goss_session_brush_begin(handle)) }

    /// Adds a point to the open stroke, in normalized screen space (0..1).
    public func addStrokePoint(x: Float, y: Float) throws { try checked(goss_session_brush_point(handle, x, y)) }

    /// Commits the open stroke. A stroke of fewer than two points is dropped.
    public func endStroke() throws { try checked(goss_session_brush_end(handle)) }

    public func undoStroke() throws { try checked(goss_session_brush_undo(handle)) }
    public func redoStroke() throws { try checked(goss_session_brush_redo(handle)) }
    public func clearStrokes() throws { try checked(goss_session_brush_clear(handle)) }

    /// The brush preset the next stroke opens with.
    public enum BrushMode: UInt32 { case pen = 0, highlighter = 1, marker = 2, neon = 3, stamp = 4 }

    public func setBrushMode(_ mode: BrushMode) throws { try checked(goss_session_brush_set_mode(handle, mode.rawValue)) }

    /// Erases committed strokes within `radius` (normalized units) of the point
    /// and returns how many were removed.
    @discardableResult
    public func eraseStrokes(x: Float, y: Float, radius: Float) throws -> Int {
        var removed = 0
        try checked(goss_session_brush_erase_at(handle, x, y, radius, &removed))
        return removed
    }

    /// Pulls the finished brush ribbon (x, y, r, g, b, a per vertex) for the
    /// renderer to draw. Queries the float count first, then fills a buffer.
    public func brushVertices() throws -> [Float] {
        var count = 0
        try checked(goss_session_brush_vertices(handle, nil, 0, &count))
        if count == 0 { return [] }
        var out = [Float](repeating: 0, count: count)
        try out.withUnsafeMutableBufferPointer { buffer in
            var written = 0
            try checked(goss_session_brush_vertices(handle, buffer.baseAddress, buffer.count, &written))
        }
        return out
    }

    /// The float count the finished brush ribbon needs, so a caller can size a
    /// buffer once for the allocation-free brushVertices(into:).
    public func brushVertexCount() throws -> Int {
        var count = 0
        try checked(goss_session_brush_vertices(handle, nil, 0, &count))
        return count
    }

    /// The allocation-free sibling of brushVertices: fills a caller-owned
    /// buffer with the ribbon (x, y, r, g, b, a per vertex) and returns the
    /// float count written, so a renderer reuses one buffer every frame.
    @discardableResult
    public func brushVertices(into buffer: UnsafeMutableBufferPointer<Float>) throws -> Int {
        var written = 0
        try checked(goss_session_brush_vertices(handle, buffer.baseAddress, buffer.count, &written))
        return written
    }

    /// The world-anchored brush. Points are pushed in the world frame the
    /// platform world tracking reports; the engine projects and draws them, so a
    /// stroke stays fixed in the scene.
    public func setARBrushStyle(red: Float, green: Float, blue: Float, alpha: Float, width: Float) throws {
        try checked(goss_session_ar_brush_set_style(handle, red, green, blue, alpha, width))
    }

    public func setARBrushMode(_ mode: BrushMode) throws { try checked(goss_session_ar_brush_set_mode(handle, mode.rawValue)) }
    public func beginARStroke() throws { try checked(goss_session_ar_brush_begin(handle)) }
    public func addARStrokePoint(x: Float, y: Float, z: Float) throws { try checked(goss_session_ar_brush_point(handle, x, y, z)) }
    public func endARStroke() throws { try checked(goss_session_ar_brush_end(handle)) }
    public func undoARStroke() throws { try checked(goss_session_ar_brush_undo(handle)) }
    public func redoARStroke() throws { try checked(goss_session_ar_brush_redo(handle)) }

    /// Where a placed sprite.2d, text.2d or video.texture node currently draws: its rect in
    /// normalized coordinates and its turn in degrees clockwise - the authored angle, plus any
    /// bound parameter, plus any gesture the wearer applied. Nil for an unknown node.
    public struct SpriteTransform: Equatable {
        public let x: Float
        public let y: Float
        public let width: Float
        public let height: Float
        public let rotation: Float
    }

    public func spriteTransform(nodeId: String) -> SpriteTransform? {
        var x: Float = 0, y: Float = 0, w: Float = 0, h: Float = 0, r: Float = 0
        let bytes = Array(nodeId.utf8)
        let ok = bytes.withUnsafeBufferPointer { buffer in
            goss_session_sprite_transform(handle, buffer.baseAddress, buffer.count, &x, &y, &w, &h, &r) == GOSS_OK
        }
        guard ok else { return nil }
        return SpriteTransform(x: x, y: y, width: w, height: h, rotation: r)
    }
    public func clearARStrokes() throws { try checked(goss_session_ar_brush_clear(handle)) }
    /// Feeds one screen touch event so the engine recognizes the gestures a
    /// lens reacts to. phase is 0 began, 1 moved, 2 ended, 3 cancelled;
    /// pointerId names the finger; x and y are normalized 0..1 over the frame.
    public func touch(phase: UInt32, pointerId: UInt32 = 0, x: Float, y: Float) throws {
        try checked(goss_session_touch(handle, phase, pointerId, x, y))
    }
    /// Drains one haptic a haptic trigger queued this tick, or nil when none
    /// remain. Call in a loop after tickLens and buzz the device for each.
    public func pullHaptic() -> Haptic? {
        var style: UInt32 = 0
        var intensity: Float = 0
        return goss_session_pull_haptic(handle, &style, &intensity) == GOSS_OK ? Haptic(style: style, intensity: intensity) : nil
    }
    /// The photosensitivity risk (0..1) the flash detector last reported for the
    /// frames this session was fed, the same value a lens reads as safety.flash_risk.
    public func flashRisk() throws -> Float {
        var risk: Float = 0
        try checked(goss_session_flash_risk(handle, &risk))
        return risk
    }

    public func grab(x: Float, y: Float, z: Float) throws { try checked(goss_session_grab(handle, x, y, z)) }
    public func release() throws { try checked(goss_session_release(handle)) }
    public func addCollider(x: Float, y: Float, z: Float) throws { try checked(goss_session_add_collider(handle, x, y, z)) }
    public func eraseCollider(x: Float, y: Float, z: Float, radius: Float) throws { try checked(goss_session_erase_collider(handle, x, y, z, radius)) }

    /// Releases one solver hair by the id the physics world assigned it,
    /// pairing the acquire a hair lens performs at activation, so a hair
    /// can retire mid-session without tearing the physics world down.
    public func physicsHairRemove(hairId: UInt32) throws { try checked(goss_physics_hair_remove(handle, hairId)) }
}
