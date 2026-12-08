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
    public func lens(sourcePrefix: String = "item") throws -> String {
        var prefix = Array(sourcePrefix.utf8)
        var needed: Int = 0
        try prefix.withUnsafeMutableBufferPointer { p in
            try checked(goss_engine_autocut_to_lens(engine.handle, handle, p.baseAddress, p.count, nil, 0, &needed))
        }
        var bytes = [UInt8](repeating: 0, count: needed)
        try prefix.withUnsafeMutableBufferPointer { p in
            try bytes.withUnsafeMutableBufferPointer { b in
                try checked(goss_engine_autocut_to_lens(engine.handle, handle, p.baseAddress, p.count, b.baseAddress, b.count, &needed))
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// One cut of the plan the last call built.
    public func cut(at index: UInt32) throws -> GossCut {
        var cut = GossCut()
        try checked(goss_engine_autocut_cut_at(engine.handle, handle, index, &cut))
        return cut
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
