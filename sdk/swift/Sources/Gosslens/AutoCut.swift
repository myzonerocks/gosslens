import CGosslens
import Foundation

/// The automatic edit: media and music are measured once, a template says how
/// a cut is paced, and the planner returns an ordered cut list on the beat.
/// The same inputs and seed always plan the same edit, so a row of templates
/// can be switched between with no further measurement.
public typealias GossBeatGrid = goss_beat_grid
public typealias GossVibe = goss_vibe
public typealias GossShot = goss_shot
public typealias GossEditItem = goss_autocut_item
public typealias GossSoundDescriptor = goss_autocut_sound
public typealias GossCut = goss_autocut_cut
public typealias GossPlan = goss_autocut_plan
public typealias GossAutoCutModel = goss_autocut_model
public typealias GossAutoCutShotHint = goss_autocut_shot_hint
public typealias GossAutoCutRecognizer = goss_autocut_recognizer
public typealias GossAutoCutTranslator = goss_autocut_translator
public typealias GossCaption = goss_autocut_caption
public typealias GossCaptionSpan = goss_autocut_caption_span

public extension GossBeatGrid {
    /// The start of beat `index`, in microseconds from the track's start.
    func beatUs(_ index: UInt32) -> Int64 {
        first_beat_us + Int64(index) * beat_period_us
    }

    /// Whether the grid is worth cutting to.
    var isUsable: Bool {
        tempo_bpm >= 60 && tempo_bpm <= 190 && confidence >= 0.15 && beat_count >= 4
    }
}

/// A parsed edit template, with its fixed-width names read back as strings.
public struct GossEditTemplate: Sendable {
    public let id: String
    public let displayName: String
    public let cadence: [Float]
    public let transitions: [UInt32]
    public let transitionBeats: [Float]
    public let minClips: UInt32
    public let maxClips: UInt32
    public let photoMotion: UInt32
    public let start: UInt32
    public let motionAmount: Float
    public let speed: Float
    public let tempoMin: Float
    public let tempoMax: Float
    public let energyMin: Float
    public let energyMax: Float
    /// The author's revision, as the dotted number they wrote.
    public let version: String

    init(_ raw: goss_edit_template) {
        var value = raw
        id = withUnsafeBytes(of: &value.id) { Self.name($0) }
        displayName = withUnsafeBytes(of: &value.display_name) { Self.name($0) }
        let cadenceLen = Int(min(value.cadence_len, 16))
        let transitionLen = Int(min(value.transition_len, 8))
        cadence = withUnsafeBytes(of: &value.cadence) { Array($0.bindMemory(to: Float.self).prefix(cadenceLen)) }
        transitions = withUnsafeBytes(of: &value.transitions) { Array($0.bindMemory(to: UInt32.self).prefix(transitionLen)) }
        transitionBeats = withUnsafeBytes(of: &value.transition_beats) { Array($0.bindMemory(to: Float.self).prefix(transitionLen)) }
        minClips = value.min_clips
        maxClips = value.max_clips
        photoMotion = value.photo_motion
        start = value.start
        motionAmount = value.motion_amount
        speed = value.speed
        tempoMin = value.tempo_min
        tempoMax = value.tempo_max
        energyMin = value.energy_min
        energyMax = value.energy_max
        version = withUnsafeBytes(of: &value.version) { Self.name($0) }
    }

    private static func name(_ bytes: UnsafeRawBufferPointer) -> String {
        let all = bytes.bindMemory(to: UInt8.self)
        let end = all.firstIndex(of: 0) ?? all.count
        return String(decoding: all.prefix(end), as: UTF8.self)
    }
}

public extension GossEngine {
    /// Passed as the sound index to let the engine choose the track itself.
    static let autoCutNoSound: UInt32 = 0xFFFF_FFFF
    /// The most section times one analysis reports.
    static let maxSections = 32

    /// Measures a track once into a descriptor: its beat grid, where its
    /// passages change and how it feels. Run this at ingest and keep the
    /// descriptor beside the track; choosing a song later needs no audio.
    func analyzeSound(samples: [Float], sampleRate: UInt32, channels: UInt32, id: UInt32) throws -> (sound: GossSoundDescriptor, sections: [Int64]) {
        var sound = GossSoundDescriptor()
        var sections = [Int64](repeating: 0, count: Self.maxSections)
        var count: UInt32 = 0
        let frames = UInt32(samples.count / Int(max(channels, 1)))
        try samples.withUnsafeBufferPointer { buffer in
            try sections.withUnsafeMutableBufferPointer { sectionBuffer in
                try checked(goss_engine_analyze_sound(handle, buffer.baseAddress, frames, sampleRate, channels, id, &sound, sectionBuffer.baseAddress, UInt32(Self.maxSections), &count))
            }
        }
        return (sound, Array(sections.prefix(Int(min(count, UInt32(Self.maxSections))))))
    }

    /// The quality, focus point and feel of one still, so a camera roll is
    /// ranked without opening an edit.
    func measurePhoto(rgba: Data, width: UInt32, height: UInt32) throws -> GossEditItem {
        var item = GossEditItem()
        try rgba.withUnsafeBytes { buffer in
            try checked(goss_engine_measure_photo(handle, buffer.bindMemory(to: UInt8.self).baseAddress, width, height, &item))
        }
        return item
    }

    /// How many edit templates this engine can cut with.
    func templateCount() -> UInt32 {
        goss_engine_template_count(handle)
    }

    /// One template by index, which is how a row a viewer picks from is drawn.
    func template(at index: UInt32) throws -> GossEditTemplate {
        var raw = goss_edit_template()
        try checked(goss_engine_template_at(handle, index, &raw))
        return GossEditTemplate(raw)
    }

    /// Adds an authored template from its JSON and returns the index it took.
    /// A malformed template is refused whole.
    @discardableResult
    func registerTemplate(json: String) throws -> UInt32 {
        var index: UInt32 = 0
        var bytes = Array(json.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_template_register(handle, buffer.baseAddress, buffer.count, &index))
        }
        return index
    }

    /// The index of the template registered under this id. An id is the
    /// identity a template keeps across releases; an index is this engine's.
    func templateIndex(id: String) throws -> UInt32 {
        var index: UInt32 = 0
        var bytes = Array(id.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_template_by_id(handle, buffer.baseAddress, buffer.count, &index))
        }
        return index
    }

    /// The digest of the template at `index`, over the template as parsed, so
    /// two spellings of one template answer alike.
    func templateDigest(index: UInt32) throws -> UInt64 {
        var digest: UInt64 = 0
        try checked(goss_engine_template_digest(handle, index, &digest))
        return digest
    }

    /// The canonical editable object: tracks of clips on one clock.
    func openProject() throws -> UInt32 {
        var project: UInt32 = 0
        try checked(goss_project_open(handle, &project))
        return project
    }

    func closeProject(_ project: UInt32) {
        goss_project_close(handle, project)
    }

    /// The plan an automatic edit built, as a project a person can open.
    func projectFromAutoCut(_ autocut: UInt32, sourcePrefix: String = "item") throws -> UInt32 {
        var project: UInt32 = 0
        var bytes = Array(sourcePrefix.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_project_from_autocut(handle, autocut, buffer.baseAddress, buffer.count, &project))
        }
        return project
    }

    /// A project read from an interchange document, with what the subset could
    /// not carry counted rather than dropped.
    func projectFromOtio(_ json: String) throws -> (project: UInt32, losses: UInt32) {
        var project: UInt32 = 0
        var losses: UInt32 = 0
        var bytes = Array(json.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_project_from_otio(handle, buffer.baseAddress, buffer.count, &project, &losses))
        }
        return (project, losses)
    }

    /// The project as an interchange document.
    func projectToOtio(_ project: UInt32) throws -> (json: String, losses: UInt32) {
        var needed = 0
        var losses: UInt32 = 0
        try checked(goss_project_to_otio(handle, project, nil, 0, &needed, &losses))
        var bytes = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_project_to_otio(handle, project, buffer.baseAddress, buffer.count, &needed, &losses))
        }
        return (String(decoding: bytes, as: UTF8.self), losses)
    }

    /// The template a project was drawn by, and the digest it had then.
    func projectTemplatePin(_ project: UInt32) throws -> (id: String, digest: UInt64) {
        var needed = 0
        var digest: UInt64 = 0
        try checked(goss_project_template_pin(handle, project, nil, 0, &needed, &digest))
        var bytes = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_project_template_pin(self.handle, project, buffer.baseAddress, buffer.count, &needed, &digest))
        }
        return (String(decoding: bytes, as: UTF8.self), digest)
    }

    /// A package or an asset a project resolved, with the digest it had then.
    func projectPinResource(_ project: UInt32, kind: UInt32, name: String, digest: UInt64) throws {
        var bytes = Array(name.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_project_pin_resource(self.handle, project, kind, buffer.baseAddress, buffer.count, digest))
        }
    }

    /// What a project was built from, so drift in a registry is visible.
    func projectResourceCount(_ project: UInt32) throws -> UInt32 {
        var count: UInt32 = 0
        try checked(goss_project_resource_count(handle, project, &count))
        return count
    }

    func projectResourceAt(_ project: UInt32, index: UInt32) throws -> goss_project_resource {
        var resource = goss_project_resource()
        try checked(goss_project_resource_at(handle, project, index, &resource))
        return resource
    }

    /// A track of pictures or sound.
    @discardableResult
    func projectAddTrack(_ project: UInt32, kind: UInt32, name: String) throws -> UInt32 {
        var track: UInt32 = 0
        var bytes = Array(name.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_project_add_track(handle, project, kind, buffer.baseAddress, buffer.count, &track))
        }
        return track
    }

    /// A clip at a position, or at the end when index is the child count.
    func projectAddClip(_ project: UInt32, track: UInt32, index: UInt32, name: String, media: String, sourceStart: Int64, sourceEnd: Int64, sourceRate: Int64) throws {
        var nameBytes = Array(name.utf8)
        var mediaBytes = Array(media.utf8)
        try nameBytes.withUnsafeMutableBufferPointer { n in
            try mediaBytes.withUnsafeMutableBufferPointer { m in
                try checked(goss_project_add_clip(self.handle, project, track, index, n.baseAddress, n.count, m.baseAddress, m.count, sourceStart, sourceEnd, sourceRate))
            }
        }
    }

    /// A text item on a text track, carrying the words to draw.
    func projectAddText(_ project: UInt32, track: UInt32, index: UInt32, text: String, start: Int64, end: Int64, rate: Int64) throws {
        var bytes = Array(text.utf8)
        try bytes.withUnsafeMutableBufferPointer { b in
            try checked(goss_project_add_text(self.handle, project, track, index, b.baseAddress, b.count, start, end, rate))
        }
    }

    /// An effect on the clip at index, with the scalar a linear retime reads.
    func projectAddEffect(_ project: UInt32, track: UInt32, index: UInt32, effect: String, timeScalar: Double) throws {
        var bytes = Array(effect.utf8)
        try bytes.withUnsafeMutableBufferPointer { b in
            try checked(goss_project_add_effect(self.handle, project, track, index, b.baseAddress, b.count, timeScalar))
        }
    }

    /// The reel the project describes at an instant, from its own tracks.
    func projectFrameAt(_ project: UInt32, timeValue: Int64, timeRate: Int64) throws -> goss_autocut_frame {
        var frame = goss_autocut_frame()
        try checked(goss_project_frame_at(handle, project, timeValue, timeRate, &frame))
        return frame
    }

    /// How many frames and samples an export of the project covers.
    func projectExportWalk(_ project: UInt32, rateNumerator: Int64, rateDenominator: Int64, sampleRate: Int64) throws -> goss_export_walk {
        var walk = goss_export_walk()
        try checked(goss_project_export_walk(handle, project, rateNumerator, rateDenominator, sampleRate, &walk))
        return walk
    }

    /// The media one item of the project reads.
    func projectMediaAt(_ project: UInt32, item: UInt32) throws -> String {
        var needed = 0
        try checked(goss_project_media_at(handle, project, item, nil, 0, &needed))
        var bytes = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeMutableBufferPointer { b in
            try checked(goss_project_media_at(handle, project, item, b.baseAddress, b.count, &needed))
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// What a track carries: video, audio, text, graphics or effects.
    func projectTrackRole(_ project: UInt32, track: UInt32) throws -> UInt32 {
        var role: UInt32 = 0
        try checked(goss_project_track_role(handle, project, track, &role))
        return role
    }

    /// What this build of the project API can do, so a host asks rather than
    /// assumes.
    func projectCapabilities() throws -> goss_project_capabilities {
        var out = goss_project_capabilities()
        try checked(goss_project_read_capabilities(handle, &out))
        return out
    }

    /// A join before the clip at index, by the id the registry carries.
    func projectSetTransition(_ project: UInt32, track: UInt32, index: UInt32, transition: UInt32, inValue: Int64, outValue: Int64, rate: Int64) throws {
        try checked(goss_project_set_transition(handle, project, track, index, transition, inValue, outValue, rate))
    }

    /// The two edits a timeline drag is made of.
    func projectRemoveChild(_ project: UInt32, track: UInt32, index: UInt32) throws {
        try checked(goss_project_remove_child(handle, project, track, index))
    }

    func projectMoveChild(_ project: UInt32, track: UInt32, from: UInt32, to: UInt32) throws {
        try checked(goss_project_move_child(handle, project, track, from, to))
    }

    /// How many tracks the project holds.
    func projectTrackCount(_ project: UInt32) throws -> UInt32 {
        var count: UInt32 = 0
        try checked(goss_project_track_count(handle, project, &count))
        return count
    }

    /// What one track carries, and how many children it holds.
    func projectTrackAt(_ project: UInt32, track: UInt32) throws -> (kind: UInt32, children: UInt32) {
        var kind: UInt32 = 0
        var children: UInt32 = 0
        try checked(goss_project_track_at(handle, project, track, &kind, &children))
        return (kind, children)
    }

    /// One clip, gap or transition of a track.
    func projectClipAt(_ project: UInt32, track: UInt32, index: UInt32) throws -> goss_project_clip {
        var clip = goss_project_clip()
        try checked(goss_project_clip_at(handle, project, track, index, &clip))
        return clip
    }

    /// One part of a sound kept: harmonic holds a pitch, percussive does not.
    public static func audioKeepPart(part: UInt32, strength: Float, channels: UInt32, samples: [Float]) -> [Float]? {
        guard channels > 0, samples.count % Int(channels) == 0, !samples.isEmpty else { return nil }
        let frames = UInt32(samples.count / Int(channels))
        var out = [Float](repeating: 0, count: samples.count)
        let status = samples.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { o in
                goss_audio_keep_part(part, strength, channels, input.baseAddress, frames, o.baseAddress)
            }
        }
        return status == GOSS_OK ? out : nil
    }

    /// A reel's audio being assembled at a rate and a channel count.
    func openAudioBed(_ autocut: UInt32, sampleRate: UInt32, channels: UInt32) throws -> UInt32 {
        var bed: UInt32 = 0
        try checked(goss_engine_autocut_audio_open(handle, autocut, sampleRate, channels, &bed))
        return bed
    }

    func closeAudioBed(_ bed: UInt32) {
        goss_engine_autocut_audio_close(handle, bed)
    }

    /// One item's audio, interleaved at the bed's own rate. Pass
    /// GOSS_AUTOCUT_MUSIC_ITEM for the chosen track.
    func audioBedAdd(_ bed: UInt32, item: UInt32, samples: [Float], frames: UInt32) throws {
        var held = samples
        try held.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_audio_add(handle, bed, item, buffer.baseAddress, frames))
        }
    }

    /// A bus the bed mixes through: its own level, and the bus it feeds, or
    /// -1 for the mix itself.
    @discardableResult
    func audioBedAddBus(_ bed: UInt32, name: String, gain: Float, outputBus: Int32 = -1) throws -> UInt32 {
        var bus: UInt32 = 0
        var bytes = Array(name.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_audio_add_bus(handle, bed, buffer.baseAddress, buffer.count, gain, outputBus, &bus))
        }
        return bus
    }

    /// Where one item's audio goes, and a second bus it also feeds at a level.
    func audioBedRoute(_ bed: UInt32, item: UInt32, outputBus: Int32, sendBus: Int32 = -1, sendGain: Float = 0) throws {
        try checked(goss_engine_autocut_audio_route(handle, bed, item, outputBus, sendBus, sendGain))
    }

    /// Where the music goes, which is a route of its own.
    func audioBedRouteMusic(_ bed: UInt32, outputBus: Int32) throws {
        try checked(goss_engine_autocut_audio_route_music(handle, bed, outputBus))
    }

    /// The mixed bed and its programme loudness.
    func audioBedMix(_ bed: UInt32, channels: UInt32) throws -> (samples: [Float], lufs: Double) {
        var frames = 0
        var lufs: Double = 0
        try checked(goss_engine_autocut_audio_mix(handle, bed, nil, 0, &frames, &lufs))
        var samples = [Float](repeating: 0, count: frames * Int(channels))
        try samples.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_audio_mix(handle, bed, buffer.baseAddress, frames, &frames, &lufs))
        }
        return (samples, lufs)
    }

    /// Where to start rendering, and how many frames to run first, when an
    /// effect depends on what came before.
    func autoCutCheckpoint(_ autocut: UInt32, timeValue: Int64, timeRate: Int64, warmupUs: Int64, frameUs: Int64) throws -> (startUs: Int64, warmupFrames: UInt32) {
        var start: Int64 = 0
        var frames: UInt32 = 0
        try checked(goss_engine_autocut_checkpoint(handle, autocut, timeValue, timeRate, warmupUs, frameUs, &start, &frames))
        return (start, frames)
    }

    /// The reel's own frame at a time, as RGBA8: each side read through its
    /// cut's rectangle and wearing its cut's colour stops.
    func autoCutRenderFrame(_ autocut: UInt32, timeValue: Int64, timeRate: Int64, width: UInt32, height: UInt32, from: [UInt8]?, to: [UInt8]?) throws -> [UInt8] {
        let count = Int(width) * Int(height) * 4
        var out = [UInt8](repeating: 0, count: count)
        try out.withUnsafeMutableBufferPointer { o in
            // The address is taken once: a closure that outlives this call
            // cannot hold the buffer pointer itself.
            let into = o.baseAddress
            let run: (UnsafePointer<UInt8>?, UnsafePointer<UInt8>?) -> goss_status = { a, b in
                goss_engine_autocut_render_frame(self.handle, autocut, timeValue, timeRate, width, height, a, b, into)
            }
            if let from, let to {
                try checked(from.withUnsafeBufferPointer { a in to.withUnsafeBufferPointer { b in run(a.baseAddress, b.baseAddress) } })
            } else if let from {
                try checked(from.withUnsafeBufferPointer { a in run(a.baseAddress, nil) })
            } else if let to {
                try checked(to.withUnsafeBufferPointer { b in run(nil, b.baseAddress) })
            } else {
                try checked(run(nil, nil))
            }
        }
        return out
    }

    /// A file being written. Closing without finishing cancels the export and
    /// leaves no partial file behind.
    func openMuxer() throws -> UInt32 {
        var muxer: UInt32 = 0
        try checked(goss_muxer_open(handle, &muxer))
        return muxer
    }

    func closeMuxer(_ muxer: UInt32) {
        goss_muxer_close(handle, muxer)
    }

    /// Declares a track and the decoder configuration its samples need.
    @discardableResult
    func muxerAddTrack(_ muxer: UInt32, kind: UInt32, timescale: UInt32, codec: String, configKind: String, config: [UInt8], width: UInt32 = 0, height: UInt32 = 0, channels: UInt32 = 0, sampleRate: UInt32 = 0) throws -> UInt32 {
        var track: UInt32 = 0
        var codecBytes = Array(codec.utf8)
        var kindBytes = Array(configKind.utf8)
        guard codecBytes.count == 4, kindBytes.count == 4 else { throw GossStatus.invalidArgument }
        var configBytes = config
        try codecBytes.withUnsafeMutableBufferPointer { c in
            try kindBytes.withUnsafeMutableBufferPointer { k in
                try configBytes.withUnsafeMutableBufferPointer { cfg in
                    try checked(goss_muxer_add_track(handle, muxer, kind, timescale, c.baseAddress, k.baseAddress, cfg.baseAddress, cfg.count, width, height, channels, sampleRate, &track))
                }
            }
        }
        return track
    }

    /// One encoded sample. The bytes are copied, so an encoder may reuse its
    /// buffer at once.
    func muxerAddSample(_ muxer: UInt32, track: UInt32, bytes: [UInt8], duration: UInt32, sync: Bool, compositionOffset: Int32 = 0) throws {
        var held = bytes
        try held.withUnsafeMutableBufferPointer { b in
            try checked(goss_muxer_add_sample(handle, muxer, track, b.baseAddress, b.count, duration, sync ? 1 : 0, compositionOffset))
        }
    }

    /// The finished container bytes, from the samples fed so far.
    func muxerFinish(_ muxer: UInt32) throws -> [UInt8] {
        var needed = 0
        try checked(goss_muxer_finish(handle, muxer, nil, 0, &needed))
        var bytes = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_muxer_finish(handle, muxer, buffer.baseAddress, buffer.count, &needed))
        }
        return bytes
    }

    /// How many frames and samples an export of this reel covers at an exact
    /// cadence. A rate is a numerator over a denominator, never a decimal.
    func autoCutExportWalk(_ autocut: UInt32, rateNumerator: Int64, rateDenominator: Int64, sampleRate: Int64) throws -> goss_export_walk {
        var walk = goss_export_walk()
        try checked(goss_engine_autocut_export_walk(handle, autocut, rateNumerator, rateDenominator, sampleRate, &walk))
        return walk
    }

    /// Binds one item of the reel to the media it decodes from.
    func autoCutBindMedia(_ autocut: UInt32, item: UInt32, path: String) throws {
        var bytes = Array(path.utf8)
        try bytes.withUnsafeMutableBufferPointer { b in
            try checked(goss_engine_autocut_bind_media(handle, autocut, item, b.baseAddress, b.count))
        }
    }

    /// How many media may stay open at once, and how far ahead of the playhead
    /// the scheduler reads.
    func autoCutSetDecoderBudget(_ autocut: UInt32, capacity: UInt32, prefetchUs: Int64) throws {
        try checked(goss_engine_autocut_set_decoder_budget(handle, autocut, capacity, prefetchUs))
    }

    /// Runs the scheduler at an instant on the reel, opening what the window
    /// needs and closing what it does not.
    func autoCutAdvance(_ autocut: UInt32, whenUs: Int64) throws -> goss_reel_step {
        var step = goss_reel_step()
        try checked(goss_engine_autocut_advance(handle, autocut, whenUs, &step))
        return step
    }

    /// One frame of an item's media at an instant, decoded from what the
    /// scheduler holds open. The pixels are BGRA, as the decoder gives them.
    func autoCutFrame(_ autocut: UInt32, item: UInt32, whenUs: Int64) throws -> (pixels: [UInt8], width: UInt32, height: UInt32) {
        var width: UInt32 = 0
        var height: UInt32 = 0
        try checked(goss_engine_autocut_frame_bgra(handle, autocut, item, whenUs, nil, 0, &width, &height))
        var pixels = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        try pixels.withUnsafeMutableBufferPointer { b in
            try checked(goss_engine_autocut_frame_bgra(handle, autocut, item, whenUs, b.baseAddress, b.count, &width, &height))
        }
        return (pixels, width, height)
    }

    /// One side of the reel at an instant, decoded from media the scheduler
    /// holds open and read where the cut's own speed ramp puts it.
    func autoCutReelFrame(_ autocut: UInt32, whenUs: Int64, side: UInt32) throws -> (pixels: [UInt8], width: UInt32, height: UInt32) {
        var width: UInt32 = 0
        var height: UInt32 = 0
        try checked(goss_engine_autocut_reel_frame_bgra(handle, autocut, whenUs, side, nil, 0, &width, &height))
        var pixels = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        try pixels.withUnsafeMutableBufferPointer { b in
            try checked(goss_engine_autocut_reel_frame_bgra(handle, autocut, whenUs, side, b.baseAddress, b.count, &width, &height))
        }
        return (pixels, width, height)
    }

    /// The reel's captions as WebVTT, which a player reads with no knowledge
    /// of this engine.
    func autoCutToVtt(_ autocut: UInt32) throws -> String {
        var needed = 0
        try checked(goss_engine_autocut_to_vtt(handle, autocut, nil, 0, &needed))
        if needed == 0 { return "" }
        var bytes = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_to_vtt(handle, autocut, buffer.baseAddress, buffer.count, &needed))
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// The media the reel needs resident over a half-open time range, which is
    /// what a host binds textures for. A range needing more than `capacity`
    /// fills it, so a short answer is not proof there was no more.
    func autoCutLiveSources(_ autocut: UInt32, fromValue: Int64, toValue: Int64, timeRate: Int64, capacity: Int = 16) throws -> [UInt32] {
        var items = [UInt32](repeating: 0, count: max(capacity, 1))
        var count: UInt32 = 0
        try items.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_live_sources(handle, autocut, fromValue, toValue, timeRate, buffer.baseAddress, UInt32(buffer.count), &count))
        }
        return Array(items.prefix(Int(count)))
    }

    /// The reel at an explicit time, as a value over a rate so a frame at
    /// 29.97 lands where it belongs. A seek answers the same whatever order
    /// the times are asked in.
    func autoCutFrame(_ autocut: UInt32, timeValue: Int64, timeRate: Int64) throws -> goss_autocut_frame {
        var frame = goss_autocut_frame()
        try checked(goss_engine_autocut_frame_at(handle, autocut, timeValue, timeRate, &frame))
        return frame
    }

    /// Opens an automatic edit, which holds what it measured until it is
    /// closed.
    func openAutoCut() throws -> GossAutoCut {
        var autocut: UInt32 = 0
        try checked(goss_engine_autocut_open(handle, &autocut))
        return GossAutoCut(engine: self, handle: autocut)
    }
}

/// One automatic edit. Measurements are kept, so asking for another template
/// re-plans without touching a pixel again.
public final class GossAutoCut: @unchecked Sendable {
    private let engine: GossEngine
    public let handle: UInt32
    private var closed = false

    init(engine: GossEngine, handle: UInt32) {
        self.engine = engine
        self.handle = handle
    }

    deinit {
        if !closed { goss_engine_autocut_close(engine.handle, handle) }
    }

    /// Frees what the edit measured. Closing twice does nothing.
    public func close() {
        guard !closed else { return }
        closed = true
        goss_engine_autocut_close(engine.handle, handle)
    }

    /// Adds a still, measured as it arrives. The item index is what a cut
    /// names and what a hint addresses.
    @discardableResult
    public func addPhoto(rgba: Data, width: UInt32, height: UInt32) throws -> UInt32 {
        var item: UInt32 = 0
        try rgba.withUnsafeBytes { buffer in
            try checked(goss_engine_autocut_add_photo(engine.handle, handle, buffer.bindMemory(to: UInt8.self).baseAddress, width, height, &item))
        }
        return item
    }

    /// Opens a clip item; its frames go in through `clipFrame` in time order.
    @discardableResult
    public func addClip() throws -> UInt32 {
        var item: UInt32 = 0
        try checked(goss_engine_autocut_add_clip(engine.handle, handle, &item))
        return item
    }

    /// Feeds one decoded frame of a clip item.
    public func clipFrame(item: UInt32, rgba: Data, width: UInt32, height: UInt32, timestampUs: Int64) throws {
        try rgba.withUnsafeBytes { buffer in
            try checked(goss_engine_autocut_clip_frame(engine.handle, handle, item, buffer.bindMemory(to: UInt8.self).baseAddress, width, height, timestampUs))
        }
    }

    /// Overrides what the engine measured, which is where a model's answer
    /// goes: a tracked subject's centre, a learned aesthetic score, a tagger's
    /// read of the feel. A negative focus or score leaves that one as measured.
    public func setHint(item: UInt32, focusX: Float = -1, focusY: Float = -1, score: Float = -1, look: GossVibe? = nil) throws {
        if var value = look {
            try checked(goss_engine_autocut_set_hint(engine.handle, handle, item, focusX, focusY, score, &value))
        } else {
            try checked(goss_engine_autocut_set_hint(engine.handle, handle, item, focusX, focusY, score, nil))
        }
    }

    /// Offers a track as raw samples, analysed on the spot.
    @discardableResult
    public func addSound(id: UInt32, samples: [Float], sampleRate: UInt32, channels: UInt32) throws -> UInt32 {
        var index: UInt32 = 0
        let frames = UInt32(samples.count / Int(max(channels, 1)))
        try samples.withUnsafeBufferPointer { buffer in
            try checked(goss_engine_autocut_add_sound(engine.handle, handle, id, buffer.baseAddress, frames, sampleRate, channels, &index))
        }
        return index
    }

    /// Offers a track as the descriptor `analyzeSound` produced, which is how
    /// a catalogue of thousands is ranked with no audio on the device.
    @discardableResult
    public func addSound(descriptor: GossSoundDescriptor) throws -> UInt32 {
        var index: UInt32 = 0
        var value = descriptor
        try checked(goss_engine_autocut_add_sound_descriptor(engine.handle, handle, &value, &index))
        return index
    }

    /// Reads back a track's descriptor, so a host caches what the engine
    /// worked out and never analyses that track again.
    public func sound(at index: UInt32) throws -> GossSoundDescriptor {
        var sound = GossSoundDescriptor()
        try checked(goss_engine_autocut_sound_at(engine.handle, handle, index, &sound))
        return sound
    }

    /// Reads back what the engine measured for one item, hints included.
    public func item(at index: UInt32) throws -> GossEditItem {
        var item = GossEditItem()
        try checked(goss_engine_autocut_item_at(engine.handle, handle, index, &item))
        return item
    }

    /// How many shots a clip item was found to hold. A photo item holds none.
    public func shotCount(item: UInt32) throws -> UInt32 {
        var count: UInt32 = 0
        try checked(goss_engine_autocut_shot_count(engine.handle, handle, item, &count))
        return count
    }

    /// One shot of a clip item, so an editor builds a shot list without
    /// planning a cut.
    public func shot(item: UInt32, at index: UInt32) throws -> GossShot {
        var shot = GossShot()
        try checked(goss_engine_autocut_shot_at(engine.handle, handle, item, index, &shot))
        return shot
    }

    /// Attaches a model that measures what the engine cannot: a learned
    /// aesthetic score, where a subject actually is, a tagger's read of the
    /// feel. It runs on every still added after this and on a clip's
    /// sharpest frame, writing only the hints the binding names.
    public func attachModel(_ model: Data, binding: GossAutoCutModel) throws {
        var value = binding
        try model.withUnsafeBytes { buffer in
            try checked(goss_engine_autocut_attach_model(engine.handle, handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count, &value))
        }
    }

    /// A binding that leaves every hint as measured, for a caller to fill in
    /// only the ones its model answers.
    public static func modelBinding(threads: Int32 = 1, inputRange: UInt32 = 0) -> GossAutoCutModel {
        var binding = GossAutoCutModel()
        withUnsafeMutableBytes(of: &binding.tensor) { raw in
            let slots = raw.bindMemory(to: Int32.self)
            for i in slots.indices { slots[i] = -1 }
        }
        withUnsafeMutableBytes(of: &binding.map) { raw in
            let slots = raw.bindMemory(to: Int32.self)
            for i in slots.indices { slots[i] = 0 }
        }
        withUnsafeMutableBytes(of: &binding.input_std) { raw in
            let slots = raw.bindMemory(to: Float.self)
            for i in slots.indices { slots[i] = 1 }
        }
        binding.threads = threads
        binding.input_range = inputRange
        return binding
    }

    /// Gives one item the richer read a learned pass would otherwise fill: the
    /// subject box, the shot type, whether a face is in frame, and the
    /// embedding similarity between shots is measured on.
    public func setShotHint(item: UInt32, subject: (Float, Float, Float, Float), shotType: UInt32 = 0, facePresent: Bool = false, embedding: [Float] = []) throws {
        var hint = GossAutoCutShotHint()
        withUnsafeMutableBytes(of: &hint.subject) { raw in
            let slots = raw.bindMemory(to: Float.self)
            slots[0] = subject.0
            slots[1] = subject.1
            slots[2] = subject.2
            slots[3] = subject.3
        }
        hint.shot_type = shotType
        hint.face_present = facePresent ? 1 : 0
        let used = min(embedding.count, 64)
        withUnsafeMutableBytes(of: &hint.embedding) { raw in
            let slots = raw.bindMemory(to: Float.self)
            for i in 0..<used { slots[i] = embedding[i] }
        }
        hint.embedding_len = UInt32(used)
        try checked(goss_engine_autocut_set_shot_hint(engine.handle, handle, item, &hint))
    }

    /// Attaches a recogniser that hears a clip's own sound, with the
    /// dictionary its classes name, one token a line and the blank left out.
    /// What it says is decoded and placed as caption spans; a host that
    /// already has a recogniser calls `addCaption` instead.
    public func attachRecognizer(_ model: Data, dictionary: String, binding: GossAutoCutRecognizer) throws {
        var value = binding
        var tokens = Array(dictionary.utf8)
        try model.withUnsafeBytes { buffer in
            try tokens.withUnsafeMutableBufferPointer { dict in
                try checked(goss_engine_autocut_attach_recognizer(engine.handle, handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count, dict.baseAddress, dict.count, &value))
            }
        }
    }

    /// A binding that names nothing, for a caller to fill in what its model
    /// emits and the window it wants.
    public static func recognizerBinding(sampleRate: UInt32 = 16000, windowSamples: UInt32 = 16000, hopSamples: UInt32 = 8000) -> GossAutoCutRecognizer {
        var binding = GossAutoCutRecognizer()
        binding.logits_tensor = -1
        binding.sample_rate = sampleRate
        binding.window_samples = windowSamples
        binding.hop_samples = hopSamples
        return binding
    }

    /// Attaches the second graph of a recogniser that ships in two: a
    /// frontend over the waveform and a head that answers the class scores.
    public func attachRecognizerHead(_ model: Data) throws {
        try model.withUnsafeBytes { buffer in
            try checked(goss_engine_autocut_attach_recognizer_head(engine.handle, handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count))
        }
    }

    /// Attaches a translator over the recogniser already attached: a decoder
    /// model and the tokens it emits, one a line. Each window the recogniser
    /// hears is then written in the translator's language, and the two
    /// confidences compound.
    public func attachTranslator(_ model: Data, tokens: String, binding: GossAutoCutTranslator) throws {
        var value = binding
        var vocab = Array(tokens.utf8)
        try model.withUnsafeBytes { buffer in
            try vocab.withUnsafeMutableBufferPointer { toks in
                try checked(goss_engine_autocut_attach_translator(engine.handle, handle, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count, toks.baseAddress, toks.count, &value))
            }
        }
    }

    /// A translator binding naming the language it writes and how sure it is.
    public static func translatorBinding(memoryTensor: Int32, into language: String, confidence: Float = 1, maxTokens: UInt32 = 64) -> GossAutoCutTranslator {
        var binding = GossAutoCutTranslator()
        binding.memory_tensor = memoryTensor
        binding.max_tokens = maxTokens
        binding.confidence = confidence
        let tag = Array(language.utf8.prefix(16))
        withUnsafeMutableBytes(of: &binding.language) { raw in
            let slots = raw.bindMemory(to: UInt8.self)
            for i in tag.indices { slots[i] = tag[i] }
        }
        binding.language_len = UInt32(tag.count)
        return binding
    }

    /// Feeds one item's own sound, in whatever pieces a host has it.
    public func clipAudio(item: UInt32, samples: [Float], sampleRate: UInt32, channels: UInt32) throws {
        let frames = UInt32(samples.count / Int(max(channels, 1)))
        try samples.withUnsafeBufferPointer { buffer in
            try checked(goss_engine_autocut_clip_audio(engine.handle, handle, item, buffer.baseAddress, frames, sampleRate, channels))
        }
    }

    /// Declares what a caption must clear before it is drawn: the recogniser's
    /// own confidence compounded with a translator's, and the languages this
    /// deployment has measured itself against. An empty list takes any tag,
    /// which is honest and is not the same as having measured one.
    public func requireCaption(floor: Float, languages: [String] = []) throws {
        var joined = Array(languages.joined(separator: ",").utf8)
        if joined.isEmpty {
            try checked(goss_engine_autocut_require_caption(engine.handle, handle, floor, nil, 0))
            return
        }
        try joined.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_require_caption(engine.handle, handle, floor, buffer.baseAddress, buffer.count))
        }
    }

    /// Adds what a recogniser heard against one item, on that item's own
    /// clock. A translation confidence above zero says the text is a
    /// translator's, and the two compound.
    public func addCaption(item: UInt32, startUs: Int64, endUs: Int64, text: String, confidence: Float, language: String = "", translation: Float = 0) throws {
        var caption = GossCaption()
        caption.item = item
        caption.start_us = startUs
        caption.end_us = endUs
        caption.confidence = confidence
        caption.translation = translation
        let said = Array(text.utf8.prefix(192))
        withUnsafeMutableBytes(of: &caption.text) { raw in
            let slots = raw.bindMemory(to: UInt8.self)
            for i in said.indices { slots[i] = said[i] }
        }
        caption.text_len = UInt32(said.count)
        let tag = Array(language.utf8.prefix(16))
        withUnsafeMutableBytes(of: &caption.language) { raw in
            let slots = raw.bindMemory(to: UInt8.self)
            for i in tag.indices { slots[i] = tag[i] }
        }
        caption.language_len = UInt32(tag.count)
        try checked(goss_engine_autocut_add_caption(engine.handle, handle, &caption))
    }

    /// The caption spans the plan placed, each on the reel's own clock and
    /// naming the cut it belongs to.
    public func captions() throws -> [GossCaptionSpan] {
        var count: UInt32 = 0
        try checked(goss_engine_autocut_captions(engine.handle, handle, nil, 0, &count))
        if count == 0 { return [] }
        var out = [GossCaptionSpan](repeating: GossCaptionSpan(), count: Int(count))
        try out.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_captions(engine.handle, handle, buffer.baseAddress, count, &count))
        }
        return out
    }

    /// Builds the edit. An empty template id lets the engine choose the
    /// template that suits the media and the music, and `autoCutNoSound` lets
    /// it choose the track.
    @discardableResult
    public func plan(templateId: String = "", soundIndex: UInt32 = GossEngine.autoCutNoSound, seed: UInt32 = 0) throws -> GossPlan {
        var plan = GossPlan()
        var bytes = Array(templateId.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_autocut_plan(engine.handle, handle, buffer.baseAddress, buffer.count, soundIndex, seed, &plan))
        }
        return plan
    }

    /// The plan last built, written as a lens the engine draws itself: one
    /// sprite per cut reads the host source named `<prefix><item>`, and the
    /// lens's own `reel` timer ramps each cut in at its time.
    /// The plan as an OpenTimelineIO document, with the count of what the
    /// vocabulary could not carry.
    public func timeline(sourcePrefix: String = "item") throws -> (document: String, losses: UInt32) {
        var prefix = Array(sourcePrefix.utf8)
        var needed = 0
        var losses: UInt32 = 0
        try prefix.withUnsafeMutableBufferPointer { p in
            try checked(goss_engine_autocut_to_otio(engine.handle, handle, p.baseAddress, p.count, nil, 0, &needed, &losses))
        }
        var bytes = [UInt8](repeating: 0, count: needed)
        try prefix.withUnsafeMutableBufferPointer { p in
            try bytes.withUnsafeMutableBufferPointer { b in
                try checked(goss_engine_autocut_to_otio(engine.handle, handle, p.baseAddress, p.count, b.baseAddress, b.count, &needed, &losses))
            }
        }
        return (String(decoding: bytes, as: UTF8.self), losses)
    }

    /// What a threshold comparison answers. A reading nothing measured
    /// abstains rather than returning a verdict.
    public enum GossDecision: UInt32, Sendable {
        case below = 0
        case above = 1
        case abstain = 2
    }

    /// Compares one reading to a threshold, or abstains. `calibrated` is true
    /// only where a measurement backs the number.
    public static func readingDecide(score: Float, calibrated: Bool, threshold: Float) -> GossDecision {
        GossDecision(rawValue: goss_reading_decide(score, calibrated ? 1 : 0, threshold)) ?? .abstain
    }

    /// A whole RGBA8 frame moved between colour spaces and transfer
    /// functions, alpha carried untouched.
    public static func colorConvertFrame(fromSpace: UInt32, fromTransfer: UInt32, toSpace: UInt32, toTransfer: UInt32, toneMapPeak: Double, width: UInt32, height: UInt32, rgba: [UInt8]) -> [UInt8]? {
        let count = Int(width) * Int(height) * 4
        guard count > 0, rgba.count == count else { return nil }
        var out = [UInt8](repeating: 0, count: count)
        let status = rgba.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { o in
                goss_color_convert_frame(fromSpace, fromTransfer, toSpace, toTransfer, toneMapPeak, width, height, input.baseAddress, o.baseAddress)
            }
        }
        return status == GOSS_OK ? out : nil
    }

    /// A subsampled chroma plane read back at full resolution, at the siting
    /// the standard states.
    public static func colorUpsampleChroma(width: UInt32, height: UInt32, sampling: UInt32, siting: UInt32, plane: [UInt8]) -> [UInt8]? {
        var out = [UInt8](repeating: 0, count: Int(width) * Int(height))
        let status = plane.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { o in
                goss_color_upsample_chroma(width, height, sampling, siting, input.baseAddress, o.baseAddress)
            }
        }
        return status == GOSS_OK ? out : nil
    }

    /// A chroma plane written at its subsampled size.
    public static func colorDownsampleChroma(width: UInt32, height: UInt32, sampling: UInt32, plane: [UInt8]) -> [UInt8]? {
        let planeWidth = sampling == 0 ? Int(width) : (Int(width) + 1) / 2
        let planeHeight = sampling == 2 ? (Int(height) + 1) / 2 : Int(height)
        var out = [UInt8](repeating: 0, count: planeWidth * planeHeight)
        let status = plane.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { o in
                goss_color_downsample_chroma(width, height, sampling, input.baseAddress, o.baseAddress)
            }
        }
        return status == GOSS_OK ? out : nil
    }

    /// A frame drawn the way it is meant to be seen, by the arrangement a file
    /// carries. A quarter turn swaps the frame's own axes.
    public static func colorOrientFrame(width: UInt32, height: UInt32, orientation: UInt32, rgba: [UInt8]) -> (pixels: [UInt8], width: UInt32, height: UInt32)? {
        var outWidth: UInt32 = 0
        var outHeight: UInt32 = 0
        guard goss_color_orient_frame(width, height, orientation, nil, nil, &outWidth, &outHeight) == GOSS_OK else { return nil }
        var out = [UInt8](repeating: 0, count: Int(outWidth) * Int(outHeight) * 4)
        let status = rgba.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { o in
                goss_color_orient_frame(width, height, orientation, input.baseAddress, o.baseAddress, &outWidth, &outHeight)
            }
        }
        return status == GOSS_OK ? (out, outWidth, outHeight) : nil
    }

    /// One RGB triple moved between colour spaces and transfer functions
    /// through linear light. Values are 0..1 and clamped to the destination.
    public static func colorConvert(fromSpace: UInt32, fromTransfer: UInt32, toSpace: UInt32, toTransfer: UInt32, rgb: [Float]) -> [Float]? {
        guard rgb.count == 3 else { return nil }
        var out = [Float](repeating: 0, count: 3)
        let status = rgb.withUnsafeBufferPointer { input in
            out.withUnsafeMutableBufferPointer { o in
                goss_color_convert(fromSpace, fromTransfer, toSpace, toTransfer, input.baseAddress, o.baseAddress)
            }
        }
        return status == GOSS_OK ? out : nil
    }

    /// One frame of a join composed on the CPU, as RGBA8. Either side may be
    /// absent, which is what the ends of a join look like.
    public static func compositeJoin(transition: UInt32, progress: Float, width: UInt32, height: UInt32, from: [UInt8]?, to: [UInt8]?) -> [UInt8]? {
        let count = Int(width) * Int(height) * 4
        guard count > 0, from == nil || from!.count == count, to == nil || to!.count == count else { return nil }
        var out = [UInt8](repeating: 0, count: count)
        let status = out.withUnsafeMutableBufferPointer { o -> goss_status in
            let into = o.baseAddress
            let run: (UnsafePointer<UInt8>?, UnsafePointer<UInt8>?) -> goss_status = { a, b in
                goss_composite_join(transition, progress, width, height, a, b, into)
            }
            if let from, let to {
                return from.withUnsafeBufferPointer { a in to.withUnsafeBufferPointer { b in run(a.baseAddress, b.baseAddress) } }
            }
            if let from { return from.withUnsafeBufferPointer { a in run(a.baseAddress, nil) } }
            if let to { return to.withUnsafeBufferPointer { b in run(nil, b.baseAddress) } }
            return run(nil, nil)
        }
        return status == GOSS_OK ? out : nil
    }

    /// One source colour over one backdrop colour, by the W3C compositing and
    /// blending formulas. Colours are non-premultiplied RGBA in 0..1.
    public static func compositeBlend(mode: UInt32, backdrop: [Float], source: [Float]) -> [Float]? {
        guard backdrop.count == 4, source.count == 4 else { return nil }
        var out = [Float](repeating: 0, count: 4)
        let status = backdrop.withUnsafeBufferPointer { b in
            source.withUnsafeBufferPointer { s in
                out.withUnsafeMutableBufferPointer { o in
                    goss_composite_blend(mode, b.baseAddress, s.baseAddress, o.baseAddress)
                }
            }
        }
        return status == GOSS_OK ? out : nil
    }

    /// One frame of an offline export from rendered pixels and the timestamp
    /// it belongs at. A stride of zero means tightly packed.
    func recordingSubmitRgba(_ rgba: [UInt8], stride: UInt32 = 0, timestampUs: Int64) throws {
        var held = rgba
        try held.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_engine_recording_submit_rgba(self.engine.handle, buffer.baseAddress, stride, timestampUs))
        }
    }

    /// How much of a material document this engine draws: nodes held, nodes
    /// mapped onto a node this engine has, and nodes not.
    func readMaterialX(_ document: String) throws -> (nodes: UInt32, mapped: UInt32, unmapped: UInt32, imported: Bool) {
        var nodes: UInt32 = 0
        var mapped: UInt32 = 0
        var unmapped: UInt32 = 0
        var imported: UInt32 = 0
        var bytes = Array(document.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_material_read_materialx(self.engine.handle, buffer.baseAddress, buffer.count, &nodes, &mapped, &unmapped, &imported))
        }
        return (nodes, mapped, unmapped, imported != 0)
    }

    /// Whether a package is the one its author signed, which is what a host
    /// asks before anything inside it runs.
    public static func verifyPackage(_ bytes: [UInt8], publicKey: [UInt8], signature: [UInt8]) -> Bool {
        var verified: UInt32 = 0
        let status = bytes.withUnsafeBufferPointer { data in
            publicKey.withUnsafeBufferPointer { key in
                signature.withUnsafeBufferPointer { sig in
                    goss_lens_verify_package(data.baseAddress, data.count, key.baseAddress, key.count, sig.baseAddress, sig.count, &verified)
                }
            }
        }
        return status == GOSS_OK && verified != 0
    }

    /// A drawing drawn: every shape it carries, placed by the view box into
    /// the pixels asked for, in its own colour or the gradient it names.
    func renderDrawing(_ document: String, width: UInt32, height: UInt32) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        var bytes = Array(document.utf8)
        try bytes.withUnsafeMutableBufferPointer { input in
            try out.withUnsafeMutableBufferPointer { o in
                try checked(goss_svg_render(self.engine.handle, input.baseAddress, input.count, width, height, o.baseAddress))
            }
        }
        return out
    }

    /// One frame of an animation document, drawn: every shape layer live at
    /// that frame, through its own transform, in the colour its author gave.
    func renderAnimationFrame(_ document: String, frame: Float, width: UInt32, height: UInt32) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        var bytes = Array(document.utf8)
        try bytes.withUnsafeMutableBufferPointer { input in
            try out.withUnsafeMutableBufferPointer { o in
                try checked(goss_lottie_render_frame(self.engine.handle, input.baseAddress, input.count, frame, width, height, o.baseAddress))
            }
        }
        return out
    }

    /// How many animations a dotLottie archive carries, and one of them as the
    /// document it is.
    public static func lottieArchiveCount(_ bytes: [UInt8]) -> UInt32? {
        var count: UInt32 = 0
        let status = bytes.withUnsafeBufferPointer { buffer in
            goss_lottie_archive_count(buffer.baseAddress, buffer.count, &count)
        }
        return status == GOSS_OK ? count : nil
    }

    func lottieArchiveAnimation(_ bytes: [UInt8], index: UInt32) throws -> String {
        var needed = 0
        try bytes.withUnsafeBufferPointer { buffer in
            try checked(goss_lottie_archive_animation(self.engine.handle, buffer.baseAddress, buffer.count, index, nil, 0, &needed))
        }
        var out = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeBufferPointer { buffer in
            try out.withUnsafeMutableBufferPointer { o in
                try checked(goss_lottie_archive_animation(self.engine.handle, buffer.baseAddress, buffer.count, index, o.baseAddress, o.count, &needed))
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// What a scene document holds: the prims carried, the geometry they
    /// state, the layers they point at, and what the reader did not carry.
    func readScene(_ document: String) throws -> goss_scene_read {
        var out = goss_scene_read()
        var bytes = Array(document.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_scene_read_usd(self.engine.handle, buffer.baseAddress, buffer.count, &out))
        }
        return out
    }

    /// One mesh a scene document carries: the points, how many corners each
    /// face has, which point each corner is, and the transform the prim
    /// carries. The counts come back first, so the buffers are sized from the
    /// document rather than guessed.
    func sceneMesh(_ document: String, at index: UInt32) throws -> (points: [Float], faceCounts: [UInt32], indices: [UInt32], transform: [Float]) {
        var bytes = Array(document.utf8)
        var pointCount: UInt32 = 0
        var faceCount: UInt32 = 0
        var indexCount: UInt32 = 0
        var transform = [Float](repeating: 0, count: 16)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_scene_usd_mesh(self.engine.handle, buffer.baseAddress, buffer.count, index, nil, 0, &pointCount, nil, 0, &faceCount, nil, 0, &indexCount, &transform))
        }
        var points = [Float](repeating: 0, count: Int(pointCount))
        var faceCounts = [UInt32](repeating: 0, count: Int(faceCount))
        var indices = [UInt32](repeating: 0, count: Int(indexCount))
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_scene_usd_mesh(self.engine.handle, buffer.baseAddress, buffer.count, index, &points, points.count, &pointCount, &faceCounts, faceCounts.count, &faceCount, &indices, indices.count, &indexCount, &transform))
        }
        return (points, faceCounts, indices, transform)
    }

    /// Gives the engine a scene layer by the name other layers use for it, so
    /// a stage read afterwards composes its sublayers, references and
    /// payloads from it. A name given twice keeps the later text.
    func provideSceneLayer(named name: String, document: String) throws {
        var nameBytes = Array(name.utf8)
        var bytes = Array(document.utf8)
        try nameBytes.withUnsafeMutableBufferPointer { held in
            try bytes.withUnsafeMutableBufferPointer { buffer in
                try checked(goss_scene_usd_layer(self.engine.handle, held.baseAddress, held.count, buffer.baseAddress, buffer.count))
            }
        }
    }

    /// One camera out of a scene document: eight numbers in the schema's units and the
    /// transform it carries.
    public func sceneCamera(_ document: String, at index: UInt32) throws -> (values: [Float], transform: [Float]) {
        return try scenePrim(document, at: index, light: false)
    }

    /// One light out of a scene document: its shape, intensity, exposure, colour, radius and
    /// cone angle, with the transform it carries.
    public func sceneLight(_ document: String, at index: UInt32) throws -> (values: [Float], transform: [Float]) {
        return try scenePrim(document, at: index, light: true)
    }

    private func scenePrim(_ document: String, at index: UInt32, light: Bool) throws -> (values: [Float], transform: [Float]) {
        var bytes = Array(document.utf8)
        var values = [Float](repeating: 0, count: 8)
        var transform = [Float](repeating: 0, count: 16)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            if light {
                try checked(goss_scene_usd_light(self.engine.handle, buffer.baseAddress, buffer.count, index, &values, &transform))
            } else {
                try checked(goss_scene_usd_camera(self.engine.handle, buffer.baseAddress, buffer.count, index, &values, &transform))
            }
        }
        return (values, transform)
    }

    /// One skinned mesh's binding: joint indices and weights, so many per point.
    public func sceneSkin(_ document: String, at index: UInt32) throws -> (indices: [UInt32], weights: [Float], influences: UInt32) {
        var bytes = Array(document.utf8)
        var indexCount: UInt32 = 0
        var weightCount: UInt32 = 0
        var influences: UInt32 = 0
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_scene_usd_skin(self.engine.handle, buffer.baseAddress, buffer.count, index, nil, 0, &indexCount, nil, 0, &weightCount, &influences))
        }
        var indices = [UInt32](repeating: 0, count: Int(indexCount))
        var weights = [Float](repeating: 0, count: Int(weightCount))
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_scene_usd_skin(self.engine.handle, buffer.baseAddress, buffer.count, index, &indices, indices.count, &indexCount, &weights, weights.count, &weightCount, &influences))
        }
        return (indices, weights, influences)
    }

    /// One skeleton: the rest and bind transforms of every joint, sixteen numbers each, and the
    /// skeleton's own transform.
    public func sceneSkeleton(_ document: String, at index: UInt32) throws -> (joints: UInt32, rest: [Float], bind: [Float], transform: [Float]) {
        var bytes = Array(document.utf8)
        var joints: UInt32 = 0
        var transform = [Float](repeating: 0, count: 16)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_scene_usd_skeleton(self.engine.handle, buffer.baseAddress, buffer.count, index, &joints, nil, 0, nil, 0, &transform))
        }
        var rest = [Float](repeating: 0, count: Int(joints) * 16)
        var bind = [Float](repeating: 0, count: Int(joints) * 16)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_scene_usd_skeleton(self.engine.handle, buffer.baseAddress, buffer.count, index, &joints, &rest, rest.count, &bind, bind.count, &transform))
        }
        return (joints, rest, bind, transform)
    }

    /// Lets every provided scene layer go, so the next stage read composes
    /// from nothing but its own text.
    func forgetSceneLayers() throws {
        try checked(goss_scene_usd_forget_layers(engine.handle))
    }

    /// A stage read from its text, binary crate or package with the layers provided,
    /// written as a binary crate layer.
    public func writeSceneCrate(_ document: [UInt8]) throws -> [UInt8] {
        var needed = 0
        try checked(goss_scene_usd_write(engine.handle, document, document.count, nil, 0, &needed))
        var out = [UInt8](repeating: 0, count: needed)
        try checked(goss_scene_usd_write(engine.handle, document, document.count, &out, out.count, &needed))
        return out
    }

    /// The imported material as the JSON a lens carries, so a document is
    /// packaged and drawn the way an authored material is.
    func materialXToGlf(_ document: String) throws -> String {
        var bytes = Array(document.utf8)
        var needed = 0
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_material_materialx_to_glf(self.engine.handle, buffer.baseAddress, buffer.count, nil, 0, &needed))
        }
        var out = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try out.withUnsafeMutableBufferPointer { o in
                try checked(goss_material_materialx_to_glf(self.engine.handle, buffer.baseAddress, buffer.count, o.baseAddress, o.count, &needed))
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// A time resolved against a timing: whether the animation applies, the
    /// eased progress to read a value at, and the iteration it fell in.
    public static func timingProgress(_ timing: goss_timing, localUs: Int64) -> (applies: Bool, progress: Float, iteration: UInt32)? {
        var held = timing
        var progress: Float = 0
        var iteration: UInt32 = 0
        var applies: UInt32 = 0
        guard goss_timing_progress(&held, localUs, &progress, &iteration, &applies) == GOSS_OK else { return nil }
        return (applies != 0, progress, iteration)
    }

    /// Adds a transition by name and recipe. A name already registered is
    /// refused rather than shadowed.
    public static func registerTransition(name: String, otioType: String = "Custom", overlaps: Bool = true, behaviour: UInt32, angle: Float = 0, reach: Float = 0.3, color: [Float] = [1, 1, 1]) -> UInt32? {
        var id: UInt32 = 0
        var nameBytes = Array(name.utf8)
        var typeBytes = Array(otioType.utf8)
        var colorBytes = color
        let status = nameBytes.withUnsafeMutableBufferPointer { n in
            typeBytes.withUnsafeMutableBufferPointer { ty in
                colorBytes.withUnsafeMutableBufferPointer { c in
                    goss_edit_transition_register(n.baseAddress, n.count, ty.baseAddress, ty.count, overlaps ? 1 : 0, behaviour, angle, reach, c.baseAddress, &id)
                }
            }
        }
        return status == GOSS_OK ? id : nil
    }

    /// What a transition draws at one point and one instant: where each frame
    /// is read, how much of the incoming frame shows, and how much white is
    /// thrown over the result.
    public struct TransitionSample: Sendable {
        public let fromUV: (Float, Float)
        public let toUV: (Float, Float)
        public let mix: Float
        public let flash: Float
    }

    /// What the named transition draws at `uv` when it is `progress` through.
    /// Progress 0 is the outgoing frame untouched and 1 the incoming.
    public static func transitionSample(id: UInt32, u: Float, v: Float, progress: Float) -> TransitionSample? {
        var raw = goss_transition_sample()
        guard goss_edit_transition_sample(id, u, v, progress, &raw) == GOSS_OK else { return nil }
        return .init(
            fromUV: (raw.from_uv.0, raw.from_uv.1),
            toUV: (raw.to_uv.0, raw.to_uv.1),
            mix: raw.mix,
            flash: raw.flash
        )
    }

    /// Every transition this build draws, by the stable name a template and a
    /// document carry. The id is an index into this build alone.
    public static func transitionNames() -> [String] {
        var names: [String] = []
        for id in 0..<goss_edit_transition_count() {
            var needed = 0
            guard goss_edit_transition_name(id, nil, 0, &needed) == GOSS_OK, needed > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: needed)
            let ok = bytes.withUnsafeMutableBufferPointer { b in
                goss_edit_transition_name(id, b.baseAddress, b.count, &needed) == GOSS_OK
            }
            if ok { names.append(String(decoding: bytes, as: UTF8.self)) }
        }
        return names
    }

    /// Every transition this build imported from an upstream-contract file,
    /// in the order the ids a session takes follow.
    public static func importedTransitionNames() -> [String] {
        var names: [String] = []
        for id in 1...max(goss_edit_imported_transition_count(), 1) where goss_edit_imported_transition_count() > 0 {
            var needed = 0
            guard goss_edit_imported_transition_name(id, nil, 0, &needed) == GOSS_OK, needed > 0 else { continue }
            var bytes = [UInt8](repeating: 0, count: needed)
            let ok = bytes.withUnsafeMutableBufferPointer { b in
                goss_edit_imported_transition_name(id, b.baseAddress, b.count, &needed) == GOSS_OK
            }
            if ok { names.append(String(decoding: bytes, as: UTF8.self)) }
        }
        return names
    }

    /// The id a name resolves to in this build.
    public static func transitionID(named name: String) -> UInt32? {
        var id: UInt32 = 0
        var bytes = Array(name.utf8)
        let ok = bytes.withUnsafeMutableBufferPointer { b in
            goss_edit_transition_by_name(b.baseAddress, b.count, &id) == GOSS_OK
        }
        return ok ? id : nil
    }

    /// One cut of the plan the last call built.
    public func cut(at index: UInt32) throws -> GossCut {
        var cut = GossCut()
        try checked(goss_engine_autocut_cut_at(engine.handle, handle, index, &cut))
        return cut
    }

    /// The garment in one picture drawn onto the person in another, through
    /// the learned transfer. Every picture is the same size, straight RGBA, and
    /// whatever the occluder marks stays in front of the cloth.
    public func wardrobeTransfer(model: [UInt8], wearer: [UInt8], garment: [UInt8], garmentMask: [UInt8], occluder: [UInt8]? = nil, width: UInt32, height: UInt32) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        try out.withUnsafeMutableBufferPointer { o in
            try checked(goss_wardrobe_transfer(self.engine.handle, model, model.count, wearer, garment, garmentMask, occluder, width, height, o.baseAddress))
        }
        return out
    }

    /// A colour decision list read into the slopes, offsets and powers it
    /// carries plus its saturation, with a count of what the document said
    /// and this engine has no place for.
    public func readGrade(_ document: String) throws -> (slope: [Float], offset: [Float], power: [Float], saturation: Float, unsupported: UInt32) {
        var bytes = Array(document.utf8)
        var slope = [Float](repeating: 0, count: 3)
        var offset = [Float](repeating: 0, count: 3)
        var power = [Float](repeating: 0, count: 3)
        var saturation: Float = 0
        var unsupported: UInt32 = 0
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_grade_cdl_read(self.engine.handle, buffer.baseAddress, buffer.count, &slope, &offset, &power, &saturation, &unsupported))
        }
        return (slope, offset, power, saturation, unsupported)
    }

    /// The same grade written back as the published document.
    public func writeGrade(slope: [Float], offset: [Float], power: [Float], saturation: Float) throws -> String {
        var needed = 0
        try checked(goss_grade_cdl_write(self.engine.handle, slope, offset, power, saturation, nil, 0, &needed))
        var out = [UInt8](repeating: 0, count: needed)
        try out.withUnsafeMutableBufferPointer { o in
            try checked(goss_grade_cdl_write(self.engine.handle, slope, offset, power, saturation, o.baseAddress, o.count, &needed))
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// One colour through a grade, in the published order.
    public func applyGrade(slope: [Float], offset: [Float], power: [Float], saturation: Float, rgb: [Float]) throws -> [Float] {
        var out = [Float](repeating: 0, count: 3)
        try checked(goss_grade_cdl_apply(slope, offset, power, saturation, rgb, &out))
        return out
    }

    /// A colour from one space of a published colour configuration to another, the files it
    /// names handed in by name.
    public func applyColorConfig(_ config: String, from src: String, to dst: String, references: [String: String], rgb: [Float]) throws -> (rgb: [Float], unsupported: UInt32) {
        var bytes = Array(config.utf8)
        var srcBytes = Array(src.utf8)
        var dstBytes = Array(dst.utf8)
        var out = [Float](repeating: 0, count: 3)
        var unsupported: UInt32 = 0
        let names = Array(references.keys)
        let docs = names.map { Array(references[$0]!.utf8) }
        let lens = docs.map { $0.count }
        var cNames: [UnsafePointer<CChar>?] = names.map { strdup($0).map { UnsafePointer($0) } }
        defer { for p in cNames { free(UnsafeMutablePointer(mutating: p)) } }
        let docPtrs: [UnsafeMutablePointer<UInt8>] = docs.map { d in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: max(d.count, 1))
            p.initialize(from: d, count: d.count)
            return p
        }
        defer { for p in docPtrs { p.deallocate() } }
        var cDocs: [UnsafePointer<UInt8>?] = docPtrs.map { UnsafePointer($0) }
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try srcBytes.withUnsafeMutableBufferPointer { s in
                try dstBytes.withUnsafeMutableBufferPointer { d in
                    try cNames.withUnsafeMutableBufferPointer { n in
                        try cDocs.withUnsafeMutableBufferPointer { docsPtr in
                            try checked(goss_grade_config_apply(self.engine.handle, buffer.baseAddress, buffer.count, s.baseAddress, s.count, d.baseAddress, d.count, n.baseAddress, docsPtr.baseAddress, lens, UInt32(names.count), rgb, &out, &unsupported))
                        }
                    }
                }
            }
        }
        return (out, unsupported)
    }

    /// A colour through a published look-up document whose references the host resolved,
    /// each path the document names paired with the document it names.
    public func applyLookDocument(_ document: String, references: [String: String], rgb: [Float]) throws -> (rgb: [Float], unsupported: UInt32) {
        var bytes = Array(document.utf8)
        var out = [Float](repeating: 0, count: 3)
        var unsupported: UInt32 = 0
        let names = Array(references.keys)
        let docs = names.map { Array(references[$0]!.utf8) }
        let lens = docs.map { $0.count }
        var cNames: [UnsafePointer<CChar>?] = names.map { strdup($0).map { UnsafePointer($0) } }
        defer { for p in cNames { free(UnsafeMutablePointer(mutating: p)) } }
        let docPtrs: [UnsafeMutablePointer<UInt8>] = docs.map { d in
            let p = UnsafeMutablePointer<UInt8>.allocate(capacity: max(d.count, 1))
            p.initialize(from: d, count: d.count)
            return p
        }
        defer { for p in docPtrs { p.deallocate() } }
        var cDocs: [UnsafePointer<UInt8>?] = docPtrs.map { UnsafePointer($0) }
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try cNames.withUnsafeMutableBufferPointer { n in
                try cDocs.withUnsafeMutableBufferPointer { d in
                    try checked(goss_grade_clf_apply_with(self.engine.handle, buffer.baseAddress, buffer.count, n.baseAddress, d.baseAddress, lens, UInt32(names.count), rgb, &out, &unsupported))
                }
            }
        }
        return (out, unsupported)
    }

    /// A colour through the ACES reference gamut compression, or back out of it; seven
    /// parameters, thresholds, limits and the power, or nil for the published ones.
    public static func compressGamut(_ rgb: [Float], params: [Float]? = nil, invert: Bool = false) -> [Float]? {
        guard rgb.count == 3, params == nil || params?.count == 7 else { return nil }
        var out = [Float](repeating: 0, count: 3)
        let status: goss_status
        if let params { status = goss_grade_gamut_compress(rgb, &out, params, invert ? 1 : 0) } else { status = goss_grade_gamut_compress(rgb, &out, nil, invert ? 1 : 0) }
        return status == GOSS_OK ? out : nil
    }

    /// A colour through a published look-up document.
    public func applyLookDocument(_ document: String, rgb: [Float]) throws -> (rgb: [Float], unsupported: UInt32) {
        var bytes = Array(document.utf8)
        var out = [Float](repeating: 0, count: 3)
        var unsupported: UInt32 = 0
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_grade_clf_apply(self.engine.handle, buffer.baseAddress, buffer.count, rgb, &out, &unsupported))
        }
        return (out, unsupported)
    }

    /// The projection a headset's own field of view asks for.
    public func viewProjection(left: Float, right: Float, up: Float, down: Float, near: Float, far: Float) throws -> [Float] {
        var out = [Float](repeating: 0, count: 16)
        try checked(goss_xr_view_projection([left, right, up, down], near, far, &out))
        return out
    }

    /// A pose as the matrix a renderer multiplies by.
    public func poseMatrix(orientation: [Float], position: [Float]) throws -> [Float] {
        var out = [Float](repeating: 0, count: 16)
        try checked(goss_xr_pose_matrix(orientation, position, &out))
        return out
    }

    /// Which person in frame heard speech belongs to. Nobody placed reads as
    /// no speaker, which is not the same as a speaker with no confidence.
    public func associateSound(level: Float, mouths: [Float], ids: [UInt32]) -> (speaker: UInt32?, confidence: Float, ambiguous: Bool) {
        var speaker: UInt32 = 0
        var confidence: Float = 0
        var ambiguous: UInt32 = 0
        let status = goss_fusion_associate_sound(level, mouths, ids, mouths.count, &speaker, &confidence, &ambiguous)
        return (status == GOSS_OK ? speaker : nil, confidence, ambiguous != 0)
    }

    /// How strange a reading is, and whether that is strange enough to say
    /// nothing at all.
    public func readingStrangeness(reading: [Float], mean: [Float], spread: [Float], past: Float) throws -> (strangeness: Float, abstains: Bool) {
        var strangeness: Float = 0
        var abstains: UInt32 = 0
        try checked(goss_fusion_reading_strangeness(reading, mean, spread, reading.count, past, &strangeness, &abstains))
        return (strangeness, abstains != 0)
    }

    /// How many effects a published plugin bundle carries.
    public func effectBundleCount(path: String) throws -> UInt32 {
        var bytes = Array(path.utf8)
        var count: UInt32 = 0
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_fx_bundle_count(buffer.baseAddress, buffer.count, &count))
        }
        return count
    }

    /// One effect's own identifier out of a bundle, as the plugin states it.
    public func effectBundleIdentifier(path: String, at index: UInt32) throws -> String {
        var bytes = Array(path.utf8)
        var needed = 0
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_fx_bundle_identifier(buffer.baseAddress, buffer.count, index, nil, 0, &needed))
        }
        var out = [UInt8](repeating: 0, count: needed)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try out.withUnsafeMutableBufferPointer { o in
                try checked(goss_fx_bundle_identifier(buffer.baseAddress, buffer.count, index, o.baseAddress, o.count, &needed))
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// A frame through one effect of a published bundle.
    public func effectBundleRender(path: String, at index: UInt32, width: UInt32, height: UInt32, rgba: [UInt8]) throws -> [UInt8] {
        var bytes = Array(path.utf8)
        var out = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try out.withUnsafeMutableBufferPointer { o in
                try checked(goss_fx_bundle_render(self.engine.handle, buffer.baseAddress, buffer.count, index, width, height, rgba, o.baseAddress))
            }
        }
        return out
    }

    /// A frame through one effect of a published bundle over a window of the caller's, cut to
    /// the frame and walked in tiles of the side given, or whole with a side of zero.
    public func effectBundleRenderWindow(path: String, at index: UInt32, width: UInt32, height: UInt32, rgba: [UInt8], window: [Int32], tile: UInt32) throws -> [UInt8] {
        guard window.count == 4 else { throw GossStatus.invalidArgument }
        var bytes = Array(path.utf8)
        var out = [UInt8](repeating: 0, count: Int(width) * Int(height) * 4)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try out.withUnsafeMutableBufferPointer { o in
                try checked(goss_fx_bundle_render_window(self.engine.handle, buffer.baseAddress, buffer.count, index, width, height, rgba, o.baseAddress, window, tile))
            }
        }
        return out
    }

    /// Whether one effect of a published bundle carries an overlay interact, which this host
    /// names rather than draws.
    public func effectBundleOverlay(path: String, at index: UInt32) throws -> Bool {
        var bytes = Array(path.utf8)
        var has: UInt32 = 0
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_fx_bundle_overlay(self.engine.handle, buffer.baseAddress, buffer.count, index, &has))
        }
        return has != 0
    }

    /// Every cut of a plan, in order.
    public func cuts(of plan: GossPlan) throws -> [GossCut] {
        var out: [GossCut] = []
        out.reserveCapacity(Int(plan.cut_count))
        for index in 0 ..< plan.cut_count {
            out.append(try cut(at: index))
        }
        return out
    }
}

public extension GossCaptionSpan {
    /// What was said, as text rather than a fixed byte array.
    var said: String {
        var bytes = text
        return withUnsafeBytes(of: &bytes) { raw in
            let slots = raw.bindMemory(to: UInt8.self)
            let used = Int(min(text_len, 192))
            return String(decoding: slots[0..<used], as: UTF8.self)
        }
    }

    /// The language tag the recogniser gave, empty when it did not say.
    var languageTag: String {
        var bytes = language
        return withUnsafeBytes(of: &bytes) { raw in
            let slots = raw.bindMemory(to: UInt8.self)
            let used = Int(min(language_len, 16))
            return String(decoding: slots[0..<used], as: UTF8.self)
        }
    }
}
