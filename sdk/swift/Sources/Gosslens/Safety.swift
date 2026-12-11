import CGosslens
import Foundation

/// What the engine can say a piece of content holds: observations with their
/// own uncertainty, aggregated over time into whether a category is present.
/// The engine measures and names what measured it; what any of it means, and
/// what to do about it, is the consumer's.
/// A watched place and what changed there since its reference was taken.
public typealias GossSitePlace = goss_site_place
public typealias GossSiteChange = goss_site_change

public typealias GossSafetyConfig = goss_safety_config
public typealias GossSafetyObservation = goss_safety_observation
public typealias GossSafetyVerdict = goss_safety_verdict
public typealias GossSafetyModel = goss_safety_model
public typealias GossSafetyReference = goss_safety_reference
public typealias GossSafetyRedaction = goss_safety_redaction
public typealias GossSafetyAudioModel = goss_safety_audio_model
public typealias GossSafetyAudioMapping = goss_safety_audio_mapping
public typealias GossSafetyActivityModel = goss_safety_activity_model

/// How a region is removed from a picture. None of the three can be undone
/// from the result.
public enum GossRedactStyle: UInt32, Sendable {
    case fill = 0
    case pixelate = 1
    case blur = 2
}

/// How a classifier's outputs are read. Reading a net the wrong way reports a
/// number as a measurement when it is not one.
public enum GossSafetyMap: UInt32, Sendable {
    case direct = 0
    case logistic = 1
    case softmax = 2
}

public enum GossSafetyModality: UInt32, Sendable {
    case visual = 0
    case audio = 1
    case text = 2
    case temporal = 3
}

/// Whether a category says what the content holds, how it is framed, or
/// something about the recording itself.
public enum GossSafetySense: UInt32, Sendable {
    case finding = 0
    case context = 1
    case quality = 2
}

public enum GossSafetyPresence: UInt32, Sendable {
    case absent = 0
    case rising = 1
    case present = 2
    case falling = 3
}

/// How much a score means. A model whose outputs were never measured against
/// a corpus reports `raw`: the number orders observations and nothing more.
public enum GossSafetyCalibration: UInt32, Sendable {
    case raw = 0
    case calibrated = 1
}

/// One category the engine can report.
public struct GossSafetyCategory: Sendable {
    public let id: UInt32
    public let name: String
    public let modality: GossSafetyModality
    public let sense: GossSafetySense
}

public extension GossSafetyConfig {
    init(threshold: Float = 0.5, enter: UInt32 = 3, leave: UInt32 = 8, decayOver: UInt32 = 16) {
        self.init()
        self.threshold = threshold
        self.enter = enter
        self.leave = leave
        self.decay_over = decayOver
    }
}

public extension GossSafetyVerdict {
    var presenceState: GossSafetyPresence { GossSafetyPresence(rawValue: presence) ?? .absent }
    var calibrationState: GossSafetyCalibration { GossSafetyCalibration(rawValue: calibration) ?? .raw }
    /// True once two models have fed this category, in which case the digest
    /// is zero rather than naming one of them.
    var isMixed: Bool { mixed_models != 0 }
}

public extension Gosslens {
    /// Any-thread. The categories this build can report, walked rather than
    /// hard-coded, and the taxonomy version a record declares.
    static func safetyCategories() -> [GossSafetyCategory] {
        var out: [GossSafetyCategory] = []
        var buffer = [UInt8](repeating: 0, count: 64)
        for index in 0..<goss_safety_category_count() {
            var id: UInt32 = 0
            var modality: UInt32 = 0
            var sense: UInt32 = 0
            var length = 0
            let name: String? = buffer.withUnsafeMutableBufferPointer { raw in
                guard goss_safety_category_at(index, &id, &modality, &sense, raw.baseAddress, raw.count, &length) == GOSS_OK else { return nil }
                return String(decoding: UnsafeBufferPointer(start: raw.baseAddress, count: length), as: UTF8.self)
            }
            guard let name else { continue }
            out.append(.init(id: id, name: name,
                             modality: GossSafetyModality(rawValue: modality) ?? .visual,
                             sense: GossSafetySense(rawValue: sense) ?? .finding))
        }
        return out
    }

    static var safetyTaxonomyVersion: UInt32 { goss_safety_taxonomy_version() }

    /// Any-thread. The measurement behind a calibrated claim, or nil where
    /// nothing has been measured, which is every category today. A reading
    /// without a row stays raw, and a binding claiming otherwise is refused.
    static func safetyCalibrated(category: UInt32, language: String = "") -> (recall: Float, falsePositive: Float)? {
        var recall: Float = 0
        var falsePositive: Float = 0
        var tag = Array(language.utf8)
        let ok = tag.withUnsafeMutableBufferPointer { buffer in
            goss_safety_calibrated(category, buffer.baseAddress, buffer.count, &recall, &falsePositive) == GOSS_OK
        }
        return ok ? (recall, falsePositive) : nil
    }

    /// Any-thread. How many recommended classifiers this build knows.
    static var safetyRecommendedCount: UInt32 { goss_safety_recommended_count() }

    /// Any-thread. The binding for one of the classifiers this engine
    /// recommends. The weights stay the caller's to fetch and licence.
    static func safetyRecommendedBinding(_ kind: UInt32) -> GossSafetyModel? {
        var out = GossSafetyModel()
        guard goss_safety_recommended_binding(kind, &out) == GOSS_OK else { return nil }
        return out
    }

    /// Any-thread. The binding for the explicit-imagery classifier this engine
    /// recommends. The weights are the caller's to fetch and licence; this is
    /// the preparation and the mapping they need.
    static func safetyExplicitBinding() -> GossSafetyModel? {
        var out = GossSafetyModel()
        guard goss_safety_explicit_binding(&out) == GOSS_OK else { return nil }
        return out
    }

    /// How many references one run may hold.
    static var safetyMaxReferences: UInt32 { goss_safety_max_references() }

    /// Any-thread. Which categories this build answers by prompt rather than
    /// by a trained net, so a caller can treat those readings accordingly.
    static func safetyPromptedCategories() -> [String] {
        var out: [String] = []
        var buffer = [UInt8](repeating: 0, count: 64)
        for index in 0..<goss_safety_prompted_count() {
            var length = 0
            let name: String? = buffer.withUnsafeMutableBufferPointer { raw in
                guard goss_safety_prompted_at(index, raw.baseAddress, raw.count, &length) == GOSS_OK else { return nil }
                return String(decoding: UnsafeBufferPointer(start: raw.baseAddress, count: length), as: UTF8.self)
            }
            if let name { out.append(name) }
        }
        return out
    }

    /// Removes regions from an RGBA picture in place and answers how many it
    /// removed. What should be hidden is the caller's; this draws it. A region
    /// nobody can read is skipped rather than widened.
    static func redact(_ engine: OpaquePointer?, pixels: UnsafeMutablePointer<UInt8>, width: UInt32, height: UInt32, stride: UInt32, regions: [GossSafetyRedaction]) -> UInt32 {
        var values = regions
        return values.withUnsafeMutableBufferPointer { buffer in
            goss_safety_redact(engine, pixels, width, height, stride, buffer.baseAddress, UInt32(buffer.count))
        }
    }

    /// Any-thread. The normalised form of a text, so a caller feeding its own
    /// classifier reads the same sentence the engine would.
    static func normaliseText(_ text: String) -> String? {
        var bytes = Array(text.utf8)
        if bytes.isEmpty { return nil }
        var out = [UInt8](repeating: 0, count: bytes.count)
        var wrote = 0
        let ok = bytes.withUnsafeMutableBufferPointer { source in
            out.withUnsafeMutableBufferPointer { dest in
                goss_safety_normalise_text(source.baseAddress, source.count, dest.baseAddress, dest.count, &wrote) == GOSS_OK
            }
        }
        guard ok else { return nil }
        return String(decoding: out[0..<wrote], as: UTF8.self)
    }

    /// Any-thread. The confidence to act on for a chain of two guesses, so a
    /// caller reads the product rather than multiplying it itself and perhaps
    /// not. Two nine-tenths steps make an eight-tenths sentence.
    static func compoundConfidence(heard: Float, translation: Float) -> Float {
        var out: Float = 0
        guard goss_safety_compound_confidence(heard, translation, &out) == GOSS_OK else { return 0 }
        return out
    }

    /// Any-thread. A similarity hash of a text, for matching a copy against
    /// references a caller holds. Nil for a text with almost no words in it.
    /// It finds a copy and a lightly edited copy, never a paraphrase.
    static func hashText(_ text: String) -> UInt64? {
        var out: UInt64 = 0
        var bytes = Array(text.utf8)
        let ok = bytes.withUnsafeMutableBufferPointer { buffer in
            goss_safety_hash_text(buffer.baseAddress, buffer.count, &out) == GOSS_OK
        }
        return ok ? out : nil
    }

    /// Any-thread. A hash of one window of mono audio, by the shape of its
    /// spectrum rather than its volume. One window is not a match: enrol a
    /// track as a run of these. Nil for silence.
    static func hashAudio(_ samples: [Float]) -> UInt64? {
        var out: UInt64 = 0
        var values = samples
        let ok = values.withUnsafeMutableBufferPointer { buffer in
            goss_safety_hash_audio(buffer.baseAddress, buffer.count, &out) == GOSS_OK
        }
        return ok ? out : nil
    }

    /// How many samples one audio hash needs.
    static var safetyAudioWindow: UInt32 { goss_safety_audio_window() }

    /// Any-thread. The perceptual hash of one picture's luma plane, the same
    /// function the engine matches with, so a caller enrols its own library
    /// with it. Nil for a picture with too little structure to tell from any
    /// other blank one.
    static func hashPicture(_ luma: UnsafePointer<UInt8>, width: UInt32, height: UInt32, stride: UInt32) -> UInt64? {
        var out: UInt64 = 0
        guard goss_safety_hash_picture(luma, width, height, stride, &out) == GOSS_OK else { return nil }
        return out
    }

    /// Any-thread. Stores this frame as the reference for a place, as bytes the
    /// host keeps so a comparison spans sessions and devices. Nil for a frame
    /// with too little structure to hash.
    static func captureSite(_ place: GossSitePlace, luma: UnsafePointer<UInt8>, width: UInt32, height: UInt32, stride: UInt32, capturedUs: Int64) -> Data? {
        var value = place
        var out = [UInt8](repeating: 0, count: Int(goss_site_reference_bytes()))
        var wrote = 0
        let ok = out.withUnsafeMutableBufferPointer { buffer in
            goss_site_capture(&value, luma, width, height, stride, capturedUs, buffer.baseAddress, buffer.count, &wrote) == GOSS_OK
        }
        guard ok else { return nil }
        return Data(out.prefix(wrote))
    }

    /// Any-thread. Reads this frame against a stored site reference. Nil when
    /// the stored bytes are not one this engine wrote; a frame refused for its
    /// place, bearing or view comes back with comparable zero and a reason.
    static func compareSite(_ reference: Data, place: GossSitePlace, luma: UnsafePointer<UInt8>, width: UInt32, height: UInt32, stride: UInt32, nowUs: Int64) -> GossSiteChange? {
        var value = place
        var out = GossSiteChange()
        let ok = reference.withUnsafeBytes { raw in
            goss_site_compare(raw.bindMemory(to: UInt8.self).baseAddress, reference.count, &value, luma, width, height, stride, nowUs, &out) == GOSS_OK
        }
        return ok ? out : nil
    }
}

public extension GossSession {
    /// Starts a content-analysis run, replacing one in progress. Needs the
    /// classify verb in scope.
    func beginSafety(_ config: GossSafetyConfig = GossSafetyConfig()) throws {
        var value = config
        try checked(goss_session_safety_begin(handle, &value))
    }

    /// Feeds one analysis in. An observation naming a category this build does
    /// not know, or scoring outside zero to one, is dropped rather than
    /// guessed at, and every category not named here is advanced as an absence.
    func submitSafety(_ observations: [GossSafetyObservation]) throws {
        var values = observations
        try values.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_safety_submit(handle, buffer.baseAddress, UInt32(buffer.count)))
        }
    }

    /// What the run holds now, one entry per category it has seen.
    func safetyVerdicts() -> [GossSafetyVerdict] {
        var count: UInt32 = 0
        guard goss_session_safety_verdicts(handle, nil, 0, &count) == GOSS_OK, count > 0 else { return [] }
        var out = [GossSafetyVerdict](repeating: GossSafetyVerdict(), count: Int(count))
        let ok = out.withUnsafeMutableBufferPointer { buffer in
            goss_session_safety_verdicts(handle, buffer.baseAddress, count, &count) == GOSS_OK
        }
        guard ok else { return [] }
        return Array(out.prefix(Int(count)))
    }

    /// Attaches a visual classifier to the open run, replacing one already
    /// there and starting the evidence again. The weights are the caller's and
    /// so is the mapping from an output to a category.
    func attachSafetyModel(_ model: Data, binding: GossSafetyModel) throws {
        var value = binding
        try model.withUnsafeBytes { raw in
            try checked(goss_session_safety_attach_model(handle, raw.bindMemory(to: UInt8.self).baseAddress, model.count, &value))
        }
    }

    /// What the attached classifier publishes: how many output tensors it has,
    /// and how many values the one the binding names holds. A caller wiring a
    /// binding reads this rather than guessing where its scores are.
    func safetyOutputs() -> (tensors: UInt32, length: Int)? {
        var tensors: UInt32 = 0
        var length = 0
        guard goss_session_safety_outputs(handle, &tensors, &length) == GOSS_OK else { return nil }
        return (tensors, length)
    }

    /// How much of the frame moved last time it was read, as tiles out of the
    /// total, so a caller tells something moving in front of the camera from
    /// the camera moving.
    func safetyMotion() -> (tiles: UInt32, total: UInt32)? {
        var moved: UInt32 = 0
        var total: UInt32 = 0
        guard goss_session_safety_motion(handle, &moved, &total) == GOSS_OK else { return nil }
        return (moved, total)
    }

    /// What the cascade did not pay for: inferences skipped because the
    /// picture was not worth reading, and because the scene had not changed
    /// since the answer the run is still holding.
    func safetySkipped() -> (unusable: UInt32, unchanged: UInt32)? {
        var unusable: UInt32 = 0
        var unchanged: UInt32 = 0
        guard goss_session_safety_skipped(handle, &unusable, &unchanged) == GOSS_OK else { return nil }
        return (unusable, unchanged)
    }

    /// Frames the run has read, and times the attached classifier answered. An
    /// empty verdict list means a net that never ran or one that ran and found
    /// nothing, and these tell those apart.
    func safetyProgress() -> (frames: UInt32, answers: UInt32)? {
        var frames: UInt32 = 0
        var answers: UInt32 = 0
        guard goss_session_safety_progress(handle, &frames, &answers) == GOSS_OK else { return nil }
        return (frames, answers)
    }

    /// Attaches a clip classifier: a net reading a run of frames rather than
    /// one, so an activity that only exists over time can be read at all.
    func attachSafetyActivity(_ model: Data, binding: GossSafetyActivityModel) throws {
        var value = binding
        try model.withUnsafeBytes { raw in
            try checked(goss_session_safety_attach_activity(handle, raw.bindMemory(to: UInt8.self).baseAddress, model.count, &value))
        }
    }

    /// How much of the clip the net has seen. A clip classifier says nothing
    /// until its window fills, so this is what tells a caller to wait.
    func safetyClipFilled() -> (frames: UInt32, wanted: UInt32)? {
        var frames: UInt32 = 0
        var wanted: UInt32 = 0
        guard goss_session_safety_clip_filled(handle, &frames, &wanted) == GOSS_OK else { return nil }
        return (frames, wanted)
    }

    /// Attaches a sound-event net and declares which of its outputs mean which
    /// categories. A net publishes hundreds of classes and a caller wants a
    /// handful scattered across them, which is what a mapping names.
    func attachSafetyAudio(_ model: Data, binding: GossSafetyAudioModel) throws {
        var value = binding
        try model.withUnsafeBytes { raw in
            try checked(goss_session_safety_attach_audio(handle, raw.bindMemory(to: UInt8.self).baseAddress, model.count, &value))
        }
    }

    /// Feeds one window of mono audio to that net. Sound arrives on its own
    /// clock, so a window is submitted rather than taken from the camera.
    func submitSafetyAudio(_ samples: [Float], timestampUs: Int64 = 0) throws {
        var values = samples
        try values.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_safety_submit_audio(handle, buffer.baseAddress, buffer.count, timestampUs))
        }
    }

    /// Attaches the prompted rail: an image tower and the embedded sentence
    /// table its answers are compared against. A table for a different prompt
    /// set is refused rather than scored against the wrong sentences.
    func attachSafetyPrompts(model: Data, table: Data, binding: GossSafetyModel) throws {
        var value = binding
        try model.withUnsafeBytes { modelRaw in
            try table.withUnsafeBytes { tableRaw in
                try checked(goss_session_safety_attach_prompts(
                    handle,
                    modelRaw.bindMemory(to: UInt8.self).baseAddress,
                    model.count,
                    tableRaw.bindMemory(to: UInt8.self).baseAddress,
                    table.count,
                    &value
                ))
            }
        }
    }

    /// The whole SHA-256 of the classifier the run is using; nil without one.
    func safetyModelDigest() -> Data? {
        var out = [UInt8](repeating: 0, count: 32)
        let ok = out.withUnsafeMutableBufferPointer { buffer in
            goss_session_safety_model_digest(handle, buffer.baseAddress) == GOSS_OK
        }
        return ok ? Data(out) : nil
    }

    /// Replaces the run's whole reference set and the similarity a resemblance
    /// must reach. An empty set turns matching off. A hit says two pictures
    /// look alike and how closely, never that one is a copy of the other.
    func safetyReferences(_ references: [GossSafetyReference], threshold: Float = 0.9) throws {
        var values = references
        try values.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_safety_references(handle, buffer.baseAddress, UInt32(buffer.count), threshold))
        }
    }

    /// Declares what a transcript must clear before anything is read from it:
    /// the recogniser's confidence, and the languages this deployment has
    /// measured itself against. An empty list takes any tag, which is honest
    /// and is not the same as having measured one.
    func requireTranscript(floor: Float = 0.9, languages: [String] = []) throws {
        if languages.isEmpty {
            try checked(goss_session_safety_require_transcript(handle, floor, nil, 0))
            return
        }
        var joined = Array(languages.joined(separator: ",").utf8)
        try joined.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_safety_require_transcript(handle, floor, buffer.baseAddress, buffer.count))
        }
    }

    /// Feeds what a recogniser heard. Below the floor nothing is read at all,
    /// because acting on a misheard sentence is worse than not hearing it, and
    /// what is read carries the recogniser's confidence in its score.
    /// Returns false when the floor turned the transcript away.
    func submitTranscript(_ said: String, confidence: Float, language: String = "", timestampUs: Int64 = 0) -> Bool {
        var text = Array(said.utf8)
        var tag = Array(language.utf8)
        return text.withUnsafeMutableBufferPointer { body in
            tag.withUnsafeMutableBufferPointer { name in
                goss_session_safety_submit_transcript(handle, body.baseAddress, body.count, confidence, name.baseAddress, name.count, timestampUs) == GOSS_OK
            }
        }
    }

    /// Feeds a translated transcript. The recogniser's guess and the
    /// translator's compound, so the confidence acted on is their product and
    /// a floor of nine tenths turns away a chain of two nine-tenths steps.
    /// Returns false when the floor turned it away.
    func submitTranslation(_ translated: String, heardConfidence: Float, translationConfidence: Float, into: String = "", timestampUs: Int64 = 0) -> Bool {
        var body = Array(translated.utf8)
        var tag = Array(into.utf8)
        return body.withUnsafeMutableBufferPointer { text in
            tag.withUnsafeMutableBufferPointer { name in
                goss_session_safety_submit_translation(handle, text.baseAddress, text.count, heardConfidence, translationConfidence, name.baseAddress, name.count, timestampUs) == GOSS_OK
            }
        }
    }

    /// Reads text with no camera and feeds the run what a pattern can honestly
    /// say about it, every reading raw because a match is not a probability.
    func submitText(_ text: String, timestampUs: Int64 = 0) throws {
        var bytes = Array(text.utf8)
        try bytes.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_safety_submit_text(handle, buffer.baseAddress, buffer.count, timestampUs))
        }
    }

    /// Ends the run and frees what it held.
    func endSafety() {
        goss_session_safety_end(handle)
    }
}
