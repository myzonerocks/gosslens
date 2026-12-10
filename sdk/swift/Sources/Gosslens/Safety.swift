import CGosslens
import Foundation

/// What the engine can say a piece of content holds: observations with their
/// own uncertainty, aggregated over time into whether a category is present.
/// The engine measures and names what measured it; what any of it means, and
/// what to do about it, is the consumer's.
public typealias GossSafetyConfig = goss_safety_config
public typealias GossSafetyObservation = goss_safety_observation
public typealias GossSafetyVerdict = goss_safety_verdict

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

    /// Ends the run and frees what it held.
    func endSafety() {
        goss_session_safety_end(handle)
    }
}
