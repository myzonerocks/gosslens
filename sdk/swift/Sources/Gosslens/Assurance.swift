import CGosslens
import Foundation

/// Age assurance over the session's tracked face: a quality gate, a liveness
/// challenge the person answers with their own face, an age estimate read from
/// a model, and an outcome per age threshold with the model's error honoured.
/// Nothing about the face outlives the run; a host reads numbers out and ends it.
public typealias GossAssuranceConfig = goss_assurance_config
public typealias GossAssuranceModel = goss_assurance_model
public typealias GossAssuranceState = goss_assurance_state
public typealias GossAssuranceResult = goss_assurance_result

public enum GossAssuranceOutcome: UInt32, Sendable {
    case inconclusive = 0
    case pass = 1
    case fail = 2
}

public enum GossAssuranceChallenge: UInt32, Sendable {
    case none = 0
    case blink = 1
    case turnLeft = 2
    case turnRight = 3
    case smile = 4
    case nod = 5
}

public enum GossAssurancePhase: UInt32, Sendable {
    case idle = 0
    case quality = 1
    case challenge = 2
    case estimating = 3
    case done = 4
}

public enum GossAssuranceReason: UInt32, Sendable {
    case none = 0
    case challengesMet = 1
    case stillPicture = 2
    case timedOut = 3
    case spoofScore = 4
    case faceLost = 5
    case notAsked = 6
}

public enum GossAssuranceModelKind: UInt32, Sendable {
    case age = 0
    case liveness = 1
}

/// Quality flags of the last frame, OR-ed into a state's `quality`.
public struct GossAssuranceQuality: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let noFace = GossAssuranceQuality(rawValue: 1)
    public static let manyFaces = GossAssuranceQuality(rawValue: 2)
    public static let tooSmall = GossAssuranceQuality(rawValue: 4)
    public static let tooBlurry = GossAssuranceQuality(rawValue: 8)
    public static let tooDark = GossAssuranceQuality(rawValue: 16)
    public static let tooBright = GossAssuranceQuality(rawValue: 32)
    public static let turnedAway = GossAssuranceQuality(rawValue: 64)
}

private func storeFloats(_ values: [Float], into bytes: UnsafeMutableRawBufferPointer, limit: Int) {
    for (i, v) in values.prefix(limit).enumerated() {
        bytes.storeBytes(of: v, toByteOffset: i * 4, as: Float.self)
    }
}

public extension GossAssuranceConfig {
    /// A run over the given age thresholds, asking for the challenges in order.
    /// A margin of zero takes the attached model's own stated error.
    init(thresholds: [Float], challenges: [GossAssuranceChallenge] = [], marginYears: Float = 0, window: UInt32 = 8, minFaceFraction: Float = 0.12, minSharpness: Float = 0.15, challengeFrames: UInt32 = 150, stillFrames: UInt32 = 90, spoofFloor: Float = 0.5, inferEvery: UInt32 = 0, requirePassive: Bool = false, minLiveScores: UInt32 = 0, minEstimates: UInt32 = 0, maxFrames: UInt32 = 0, confidence: Float = 0.9, subjectJump: Float = 0.5) {
        self.init()
        let kept = Array(thresholds.prefix(4))
        withUnsafeMutableBytes(of: &self.thresholds) { storeFloats(kept, into: $0, limit: 4) }
        threshold_count = UInt32(kept.count)
        let asked = Array(challenges.prefix(4))
        withUnsafeMutableBytes(of: &self.challenges) { bytes in
            for (i, c) in asked.enumerated() {
                bytes.storeBytes(of: c.rawValue, toByteOffset: i * 4, as: UInt32.self)
            }
        }
        challenge_count = UInt32(asked.count)
        margin_years = marginYears
        self.window = window
        min_face_fraction = minFaceFraction
        min_sharpness = minSharpness
        challenge_frames = challengeFrames
        still_frames = stillFrames
        spoof_floor = spoofFloor
        infer_every = inferEvery
        require_passive = requirePassive ? 1 : 0
        min_live_scores = minLiveScores
        min_estimates = minEstimates
        max_frames = maxFrames
        self.confidence = confidence
        subject_jump = subjectJump
    }
}

public extension GossAssuranceModel {
    /// The binding for the age model the engine pins, so the shipped model is
    /// attached without retyping how it is read.
    static func ageBinding() -> GossAssuranceModel? {
        var binding = GossAssuranceModel()
        guard goss_assurance_age_binding(&binding) == GOSS_OK else { return nil }
        return binding
    }

    /// The binding for the passive liveness model the engine pins.
    static func livenessBinding() -> GossAssuranceModel? {
        var binding = GossAssuranceModel()
        guard goss_assurance_liveness_binding(&binding) == GOSS_OK else { return nil }
        return binding
    }

    /// The centres of an age model's bands, for a `mode` 1 binding.
    mutating func setBinCentres(_ centres: [Float]) {
        withUnsafeMutableBytes(of: &bin_centre) { storeFloats(centres, into: $0, limit: 16) }
    }

    mutating func setInputMean(_ mean: [Float]) {
        withUnsafeMutableBytes(of: &input_mean) { storeFloats(mean, into: $0, limit: 3) }
    }

    mutating func setInputStd(_ std: [Float]) {
        withUnsafeMutableBytes(of: &input_std) { storeFloats(std, into: $0, limit: 3) }
    }
}

public extension GossAssuranceState {
    var currentPhase: GossAssurancePhase { GossAssurancePhase(rawValue: phase) ?? .idle }
    /// The challenge to prompt the person for now, none outside that phase.
    var currentChallenge: GossAssuranceChallenge { GossAssuranceChallenge(rawValue: challenge) ?? .none }
    var qualityFlags: GossAssuranceQuality { GossAssuranceQuality(rawValue: quality) }
}

public extension GossAssuranceResult {
    /// One outcome per configured threshold, in the order they were given.
    var outcomeList: [GossAssuranceOutcome] {
        var value = self
        let count = Int(min(threshold_count, 4))
        return withUnsafeBytes(of: &value.outcomes) { bytes in
            Array(bytes.bindMemory(to: UInt32.self).prefix(count)).map { GossAssuranceOutcome(rawValue: $0) ?? .inconclusive }
        }
    }

    var thresholdList: [Float] {
        var value = self
        let count = Int(min(threshold_count, 4))
        return withUnsafeBytes(of: &value.thresholds) { Array($0.bindMemory(to: Float.self).prefix(count)) }
    }

    /// The median estimate in years, nil before the first.
    var estimate: Float? { has_estimate != 0 ? estimate_years : nil }

    /// True once the run is over: a decision rests on a final result.
    var isFinal: Bool { final != 0 }

    /// How likely the person is at least each threshold's age, from a banded
    /// model's own distribution; zero where the model reports no bands.
    var probabilityList: [Float] {
        var value = self
        let count = Int(min(threshold_count, 4))
        return withUnsafeBytes(of: &value.probabilities) { Array($0.bindMemory(to: Float.self).prefix(count)) }
    }
    var livenessOutcome: GossAssuranceOutcome { GossAssuranceOutcome(rawValue: liveness) ?? .inconclusive }
    var livenessReason: GossAssuranceReason { GossAssuranceReason(rawValue: reason) ?? .none }
    var qualityFlags: GossAssuranceQuality { GossAssuranceQuality(rawValue: quality) }
}

public extension GossSession {
    /// Starts a run on the tracked face, replacing one in progress. The run is
    /// fed from every frame the session tracks or every face the host submits.
    func beginAssurance(_ config: GossAssuranceConfig) throws {
        var value = config
        try checked(goss_session_assurance_begin(handle, &value))
    }

    /// Attaches a model to the run: age from the face region, or a live score.
    /// TFLite or ONNX by its own bytes. Needs load_model in scope.
    func attachAssuranceModel(_ kind: GossAssuranceModelKind, model: Data, binding: GossAssuranceModel) throws {
        var value = binding
        try model.withUnsafeBytes { buffer in
            try checked(goss_session_assurance_attach_model(handle, kind.rawValue, buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count, &value))
        }
    }

    /// Where the run stands, for prompting the person; nil without a run.
    func assuranceState() -> GossAssuranceState? {
        var state = GossAssuranceState()
        guard goss_session_assurance_state(handle, &state) == GOSS_OK else { return nil }
        return state
    }

    /// What the run has concluded so far; final once the phase is done.
    func assuranceResult() -> GossAssuranceResult? {
        var result = GossAssuranceResult()
        guard goss_session_assurance_result(handle, &result) == GOSS_OK else { return nil }
        return result
    }

    /// Ends the run and frees everything it held, models included.
    func endAssurance() {
        goss_session_assurance_end(handle)
    }

    /// The whole SHA-256 of the model a run is using, so a record of a decision
    /// names what produced it; nil until one is attached.
    func assuranceModelDigest(_ kind: GossAssuranceModelKind) -> Data? {
        var digest = [UInt8](repeating: 0, count: 32)
        let ok = digest.withUnsafeMutableBufferPointer { buffer in
            goss_session_assurance_model_digest(handle, kind.rawValue, buffer.baseAddress) == GOSS_OK
        }
        return ok ? Data(digest) : nil
    }
}
