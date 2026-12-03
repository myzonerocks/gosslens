import CGosslens

/// One reusable tracking readout. landmarks holds landmarkCount * 3
/// valid floats (x, y in frame pixels, z in the same scale); blendshapes
/// holds 52 scores in zero to one. landmarkCount zero means no face.
public final class GossFaceResult {
    public private(set) var frameSerial: UInt64 = 0
    public private(set) var timestampUs: Int64 = 0
    public private(set) var presence: Float = 0
    public private(set) var landmarkCount: Int = 0
    public private(set) var landmarks: [Float]
    public private(set) var blendshapes: [Float]

    var raw = goss_face_result()

    public init() {
        landmarks = [Float](repeating: 0, count: Int(GOSS_FACE_LANDMARK_COUNT) * 3)
        blendshapes = [Float](repeating: 0, count: Int(GOSS_FACE_BLENDSHAPE_COUNT))
    }

    /// Lifts raw's fields into the preallocated arrays - no per-frame
    /// allocation as long as the caller reuses one instance.
    func parse() {
        frameSerial = raw.frame_serial
        timestampUs = raw.timestamp_us
        presence = raw.presence
        landmarkCount = Int(raw.landmark_count)
        withUnsafeBytes(of: raw.landmarks) { source in
            landmarks.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
        withUnsafeBytes(of: raw.blendshapes) { source in
            blendshapes.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
    }
}

/// A canned gesture class, in the classifier's own label order. none is
/// also what a bundle without gesture models reports.
public enum GossGesture: UInt32 {
    case none = 0
    case closedFist = 1
    case openPalm = 2
    case pointingUp = 3
    case thumbDown = 4
    case thumbUp = 5
    case victory = 6
    case iLoveYou = 7
}

/// A named attach point on the tracked face mesh, for `faceRegion`. The
/// left/right labels are the subject's own.
public enum GossFaceRegion: UInt32 {
    case forehead = 0
    case glabella = 1
    case noseTip = 2
    case chin = 3
    case leftEye = 4
    case rightEye = 5
    case leftCheek = 6
    case rightCheek = 7
    case leftEar = 8
    case rightEar = 9
    case mouthCenter = 10
    case leftMouthCorner = 11
    case rightMouthCorner = 12
}

/// A named attach point on the tracked body skeleton, for `bodyJoint`. The
/// left/right labels are the subject's own.
public enum GossBodyJoint: UInt32 {
    case head = 0
    case leftShoulder = 1
    case rightShoulder = 2
    case leftElbow = 3
    case rightElbow = 4
    case leftWrist = 5
    case rightWrist = 6
    case leftHip = 7
    case rightHip = 8
    case leftKnee = 9
    case rightKnee = 10
    case leftAnkle = 11
    case rightAnkle = 12
}

/// A named attach point on a tracked hand, for `handJoint`. `palm` is the
/// middle-finger knuckle, a stable palm-centre proxy.
public enum GossHandJoint: UInt32 {
    case wrist = 0
    case thumbTip = 1
    case indexTip = 2
    case middleTip = 3
    case ringTip = 4
    case pinkyTip = 5
    case palm = 6
}

/// One reusable hand tracking readout, up to two hands per frame.
/// handedness is the model's score that the hand is a right hand; hand
/// h's point p sits at (h * landmarkCount + p) * 3 in landmarks.
public final class GossHandResult {
    public static let landmarkCount = Int(GOSS_HAND_LANDMARK_COUNT)
    public static let maxHands = Int(GOSS_HAND_MAX)

    public private(set) var frameSerial: UInt64 = 0
    public private(set) var timestampUs: Int64 = 0
    public private(set) var handCount: Int = 0
    public private(set) var presences: [Float]
    public private(set) var handednesses: [Float]
    public private(set) var gestures: [GossGesture]
    public private(set) var gestureScores: [Float]
    public private(set) var landmarks: [Float]

    var raw = goss_hand_result()

    public init() {
        presences = [Float](repeating: 0, count: Self.maxHands)
        handednesses = [Float](repeating: 0, count: Self.maxHands)
        gestures = [GossGesture](repeating: .none, count: Self.maxHands)
        gestureScores = [Float](repeating: 0, count: Self.maxHands)
        landmarks = [Float](repeating: 0, count: Self.maxHands * Self.landmarkCount * 3)
    }

    /// One hand an app's own tracker fills for submitHands: the model's
    /// presence and right-hand scores, an optional recognized gesture, and
    /// 21 (x, y, z) landmarks in frame pixels.
    public struct SubmittedHand {
        public var presence: Float
        public var handedness: Float
        public var gesture: GossGesture
        public var gestureScore: Float
        public var landmarks: [Float]
        public init(presence: Float = 1, handedness: Float = 0.5, gesture: GossGesture = .none, gestureScore: Float = 0, landmarks: [Float]) {
            self.presence = presence
            self.handedness = handedness
            self.gesture = gesture
            self.gestureScore = gestureScore
            self.landmarks = landmarks
        }
    }

    /// Builds a submittable result from an app's own tracker, keeping up to
    /// maxHands entries, so submitHands drives the same signals the built-in
    /// worker would.
    public convenience init(hands: [SubmittedHand], timestampUs: Int64 = 0) {
        self.init()
        raw.timestamp_us = timestampUs
        let landmark_floats = Self.landmarkCount * 3
        var count: UInt32 = 0
        withUnsafeMutableBytes(of: &raw.hands) { dest in
            for (at, one) in hands.prefix(Self.maxHands).enumerated() {
                let base = at * MemoryLayout<goss_hand>.stride
                dest.storeBytes(of: one.presence, toByteOffset: base, as: Float.self)
                dest.storeBytes(of: one.handedness, toByteOffset: base + 4, as: Float.self)
                dest.storeBytes(of: one.gesture.rawValue, toByteOffset: base + 8, as: UInt32.self)
                dest.storeBytes(of: one.gestureScore, toByteOffset: base + 12, as: Float.self)
                let floats = min(one.landmarks.count, landmark_floats)
                one.landmarks.withUnsafeBytes { src in
                    dest.baseAddress!.advanced(by: base + 16).copyMemory(from: src.baseAddress!, byteCount: floats * 4)
                }
                count += 1
            }
        }
        raw.hand_count = count
        parse()
    }

    /// Lifts raw's fields into the preallocated arrays - no per-frame
    /// allocation as long as the caller reuses one instance.
    func parse() {
        frameSerial = raw.frame_serial
        timestampUs = raw.timestamp_us
        handCount = Int(raw.hand_count)
        let landmark_floats = Self.landmarkCount * 3
        withUnsafeBytes(of: raw.hands) { source in
            for at in 0 ..< Self.maxHands {
                let base = at * MemoryLayout<goss_hand>.stride
                presences[at] = source.loadUnaligned(fromByteOffset: base, as: Float.self)
                handednesses[at] = source.loadUnaligned(fromByteOffset: base + 4, as: Float.self)
                gestures[at] = GossGesture(rawValue: source.loadUnaligned(fromByteOffset: base + 8, as: UInt32.self)) ?? .none
                gestureScores[at] = source.loadUnaligned(fromByteOffset: base + 12, as: Float.self)
                landmarks.withUnsafeMutableBytes { dest in
                    dest.baseAddress!.advanced(by: at * landmark_floats * 4)
                        .copyMemory(from: source.baseAddress!.advanced(by: base + 16), byteCount: landmark_floats * 4)
                }
            }
        }
    }
}

/// One reusable pose tracking readout: a 33-point skeleton with
/// per-point visibility and presence scores.
public final class GossPoseResult {
    public static let landmarkCount = Int(GOSS_POSE_LANDMARK_COUNT)

    public private(set) var frameSerial: UInt64 = 0
    public private(set) var timestampUs: Int64 = 0
    public private(set) var presence: Float = 0
    public private(set) var landmarkCount: Int = 0
    public private(set) var landmarks: [Float]
    public private(set) var visibilities: [Float]
    public private(set) var presences: [Float]

    var raw = goss_pose_result()

    public init() {
        landmarks = [Float](repeating: 0, count: Self.landmarkCount * 3)
        visibilities = [Float](repeating: 0, count: Self.landmarkCount)
        presences = [Float](repeating: 0, count: Self.landmarkCount)
    }

    /// Lifts raw's fields into the preallocated arrays - no per-frame
    /// allocation as long as the caller reuses one instance.
    func parse() {
        frameSerial = raw.frame_serial
        timestampUs = raw.timestamp_us
        presence = raw.presence
        landmarkCount = Int(raw.landmark_count)
        withUnsafeBytes(of: raw.landmarks) { source in
            landmarks.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
        withUnsafeBytes(of: raw.visibilities) { source in
            visibilities.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
        withUnsafeBytes(of: raw.presences) { source in
            presences.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
    }
}

/// One reusable pet tracking readout: which animal, the detector's box, and
/// the 17-point animal skeleton with a score per point.
public final class GossPetResult {
    public static let landmarkCount = Int(GOSS_PET_LANDMARK_COUNT)

    public private(set) var frameSerial: UInt64 = 0
    public private(set) var timestampUs: Int64 = 0
    public private(set) var presence: Float = 0
    public private(set) var landmarkCount: Int = 0
    /// GOSS_PET_NONE, GOSS_PET_CAT or GOSS_PET_DOG.
    public private(set) var kind: UInt32 = 0
    /// x, y, width, height in frame pixels.
    public private(set) var box: [Float] = [0, 0, 0, 0]
    public private(set) var landmarks: [Float]
    public private(set) var presences: [Float]

    var raw = goss_pet_result()

    public init() {
        landmarks = [Float](repeating: 0, count: Self.landmarkCount * 3)
        presences = [Float](repeating: 0, count: Self.landmarkCount)
    }

    func parse() {
        frameSerial = raw.frame_serial
        timestampUs = raw.timestamp_us
        presence = raw.presence
        landmarkCount = Int(raw.landmark_count)
        kind = raw.kind
        box = [raw.box.0, raw.box.1, raw.box.2, raw.box.3]
        withUnsafeBytes(of: raw.landmarks) { source in
            landmarks.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
        withUnsafeBytes(of: raw.presences) { source in
            presences.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
    }
}

/// One reusable pet face readout: the face points in the scheme's order, the
/// crop they came from, and the mouth opening as `expression`.
public final class GossPetFaceResult {
    public static let maxPoints = Int(GOSS_PET_FACE_MAX_POINTS)

    public private(set) var frameSerial: UInt64 = 0
    public private(set) var timestampUs: Int64 = 0
    public private(set) var kind: UInt32 = 0
    public private(set) var pointCount: Int = 0
    public private(set) var presence: Float = 0
    public private(set) var expression: Float = 0
    public private(set) var box: [Float] = [0, 0, 0, 0]
    public private(set) var points: [Float]

    var raw = goss_pet_face_result()

    public init() {
        points = [Float](repeating: 0, count: Self.maxPoints * 2)
    }

    func parse() {
        frameSerial = raw.frame_serial
        timestampUs = raw.timestamp_us
        kind = raw.kind
        pointCount = Int(raw.point_count)
        presence = raw.presence
        expression = raw.expression
        box = [raw.box.0, raw.box.1, raw.box.2, raw.box.3]
        withUnsafeBytes(of: raw.points) { source in
            points.withUnsafeMutableBytes { $0.copyMemory(from: source) }
        }
    }
}

/// One tracked object: a persistent id, the detector class, its score and
/// its box as x, y, width, height in frame pixels.
public struct GossObject {
    public let id: UInt32
    public let classIndex: UInt32
    public let score: Float
    public let box: [Float]

    /// The detector's label for the class.
    public var className: String { String(cString: goss_object_class_name(classIndex)) }
}

/// One reusable object tracking readout: the objects in frame this tick.
public final class GossObjectResult {
    public static let maxObjects = Int(GOSS_OBJECT_MAX)

    public private(set) var frameSerial: UInt64 = 0
    public private(set) var timestampUs: Int64 = 0
    public private(set) var objects: [GossObject] = []

    var raw = goss_object_result()

    public init() {}

    func parse() {
        frameSerial = raw.frame_serial
        timestampUs = raw.timestamp_us
        var list: [GossObject] = []
        let count = min(Int(raw.count), Self.maxObjects)
        withUnsafeBytes(of: raw.objects) { bytes in
            let stride = MemoryLayout<goss_object>.stride
            for i in 0..<count {
                let o = bytes.load(fromByteOffset: i * stride, as: goss_object.self)
                list.append(GossObject(id: o.id, classIndex: o.class_index, score: o.score, box: [o.box.0, o.box.1, o.box.2, o.box.3]))
            }
        }
        objects = list
    }
}

/// Tracking/telemetry readouts, reached directly off GossSession rather
/// than their own handle type.
extension GossSession {
    /// Fills result with the newest tracking output. Throws .again until
    /// the tracking worker has published its first result.
    public func faceResult(_ result: GossFaceResult) throws {
        try checked(goss_session_face_result(handle, &result.raw))
        result.parse()
    }

    /// Submits the faces tracked this frame for the multi-face path, so a
    /// lens can instance effects across every face and the face-anchor
    /// render fans out. An empty array clears the path back to the single
    /// internal tracker. Faces past GOSS_FACE_MAX are ignored.
    public func submitFaces(_ faces: [GossFaceResult]) throws {
        if faces.isEmpty {
            try checked(goss_session_submit_faces(handle, nil, 0))
            return
        }
        if faceSubmitScratch.count < faces.count {
            faceSubmitScratch = Array(repeating: goss_face_result(), count: faces.count)
        }
        for i in 0..<faces.count { faceSubmitScratch[i] = faces[i].raw }
        let count = UInt32(faces.count)
        try faceSubmitScratch.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_submit_faces(handle, buffer.baseAddress, count))
        }
    }

    /// The number of faces the last submitFaces kept, zero to GOSS_FACE_MAX.
    public func faceCount() throws -> Int {
        var count: UInt32 = 0
        try checked(goss_session_face_count(handle, &count))
        return Int(count)
    }

    /// Fills result with the index-th submitted face. Throws
    /// .invalidArgument once index reaches faceCount, so a caller loops zero
    /// to faceCount to visit every face.
    public func faceResult(at index: Int, into result: GossFaceResult) throws {
        try checked(goss_session_face_result_at(handle, UInt32(index), &result.raw))
        result.parse()
    }

    /// Submits the bodies tracked this frame for the multi-person path, so a
    /// lens can instance effects across every body. An empty array clears the
    /// path. Bodies past GOSS_BODY_MAX are ignored.
    public func submitBodies(_ bodies: [GossPoseResult]) throws {
        if bodies.isEmpty {
            try checked(goss_session_submit_bodies(handle, nil, 0))
            return
        }
        if bodySubmitScratch.count < bodies.count {
            bodySubmitScratch = Array(repeating: goss_pose_result(), count: bodies.count)
        }
        for i in 0..<bodies.count { bodySubmitScratch[i] = bodies[i].raw }
        let count = UInt32(bodies.count)
        try bodySubmitScratch.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_submit_bodies(handle, buffer.baseAddress, count))
        }
    }

    /// Submits the hands tracked this frame from the app's own tracker, so
    /// hand signals, gestures, and joints work with no built-in worker; the
    /// submitted hands win over the worker while set. Pass nil to clear the
    /// path back to the built-in worker.
    public func submitHands(_ hands: GossHandResult?) throws {
        guard let hands else {
            try checked(goss_session_submit_hands(handle, nil))
            return
        }
        try checked(goss_session_submit_hands(handle, &hands.raw))
    }

    /// Submits one frame's depth map from the host AR backend (ARKit scene
    /// depth): width by height metres per pixel, row major, with the near and
    /// far metres that bound it. An empty array clears it. Kept for depth
    /// occlusion against the rendered content.
    public func submitDepth(_ depth: [Float], width: UInt32, height: UInt32, near: Float, far: Float) throws {
        if depth.isEmpty {
            try checked(goss_session_submit_depth(handle, nil, 0, 0, 0, 0))
            return
        }
        try depth.withUnsafeBufferPointer { buf in
            try checked(goss_session_submit_depth(handle, buf.baseAddress, width, height, near, far))
        }
    }

    /// Submits the camera intrinsics an undistort.pass corrects for: the focal
    /// lengths and principal point in pixels of the submitted frame, and the
    /// radial distortion coefficients (k1, k2 read). An empty array or zero
    /// focal length clears them, leaving an undistort.pass inert.
    public func submitCameraIntrinsics(fx: Float, fy: Float, cx: Float, cy: Float, distortion: [Float]) throws {
        if distortion.isEmpty {
            try checked(goss_session_submit_camera_intrinsics(handle, 0, 0, 0, 0, nil, 0))
            return
        }
        try distortion.withUnsafeBufferPointer { buf in
            try checked(goss_session_submit_camera_intrinsics(handle, fx, fy, cx, cy, buf.baseAddress, UInt32(buf.count)))
        }
    }

    /// Submits one device gravity sample with its timestamp in microseconds. A
    /// rolling.pass reads the image-plane motion derived from consecutive samples
    /// to correct rolling-shutter skew; feed one per frame from the IMU. A
    /// near-zero vector clears the stream, leaving a rolling.pass inert.
    public func submitOrientation(gravityX: Float, gravityY: Float, gravityZ: Float, timestampUs: Int64) throws {
        try checked(goss_session_submit_orientation(handle, gravityX, gravityY, gravityZ, timestampUs))
    }

    /// Feeds a host info value keyed by name, the rail an info sticker reads: a
    /// text.2d node with a matching content_source shows the latest value each
    /// frame (a time, a place, a sensor reading). A nil value clears the key.
    public func setInfo(_ key: String, _ value: String?) throws {
        let k = Array(key.utf8)
        if let value {
            let v = Array(value.utf8)
            try checked(goss_session_set_info(handle, k, k.count, v, v.count))
        } else {
            try checked(goss_session_set_info(handle, k, k.count, nil, 0))
        }
    }

    /// Serializes the active lens's parameter state to a blob a connected lens
    /// publishes so the cloud syncs it to peers, or nil with no lens. Applying a
    /// peer's blob with applyLensState converges the shared state.
    public func snapshotLensState() -> [UInt8]? {
        var needed: Int = 0
        if goss_session_snapshot_lens_state(handle, nil, 0, &needed) != GOSS_OK { return nil }
        var out = [UInt8](repeating: 0, count: needed)
        var written: Int = 0
        if goss_session_snapshot_lens_state(handle, &out, out.count, &written) != GOSS_OK { return nil }
        return Array(out[0..<written])
    }

    /// Applies a peer's lens-state blob to the active lens, clamping each value
    /// into its parameter so two runtimes on the same lens converge.
    public func applyLensState(_ blob: [UInt8]) throws {
        try checked(goss_session_apply_lens_state(handle, blob, blob.count))
    }

    /// The active lens's content-provenance manifest as JSON (producer, lens,
    /// whether the frame is model-generated or edited, and the operations), for the
    /// host to bind to a capture per C2PA. Nil with no active lens.
    public func captureProvenance() -> String? {
        var needed: Int = 0
        if goss_session_capture_provenance(handle, nil, 0, &needed) != GOSS_OK { return nil }
        var out = [UInt8](repeating: 0, count: needed)
        var written: Int = 0
        if goss_session_capture_provenance(handle, &out, out.count, &written) != GOSS_OK { return nil }
        return String(decoding: out[0..<written], as: UTF8.self)
    }

    /// Captures the current viewpoint (the last submitted world pose and depth)
    /// into a guided scan, back-projecting the depth into a deterministic gaussian
    /// reconstruction, and returns the scan's coverage so the app can steer the
    /// user to the next uncovered viewpoint. Reset with resetCapture.
    public func captureView() throws -> CaptureGuidance {
        var g = goss_capture_guidance()
        try checked(goss_session_capture_view(handle, &g))
        return CaptureGuidance(covered: g.covered, total: g.total, complete: g.complete != 0, viewCount: g.view_count, splatCount: g.splat_count, nextYaw: g.next_yaw)
    }

    /// Clears a guided-capture scan: its covered targets, poses, and reconstruction.
    public func resetCapture() throws {
        try checked(goss_session_reset_capture(handle))
    }

    /// What the last drawn frame did with the active lens: how many of its stages were ready to
    /// draw, how many it has, and whether the beauty bridge ran. Zero ready over a non-zero total
    /// is a lens the engine activated and is drawing nothing of.
    public func chainReport() -> (ready: UInt32, total: UInt32, beauty: Bool) {
        var ready: UInt32 = 0
        var total: UInt32 = 0
        var beauty: UInt32 = 0
        _ = goss_session_chain_report(handle, &ready, &total, &beauty)
        return (ready, total, beauty != 0)
    }

    /// The scan's reconstruction as gaussians, fourteen floats each: xyz, scale, a rotation
    /// quaternion, opacity and rgb. This is what a client writes into a moment file.
    public func readReconstruction() throws -> [Float] {
        var count: UInt32 = 0
        try checked(goss_session_read_reconstruction(handle, nil, 0, &count))
        guard count > 0 else { return [] }
        var out = [Float](repeating: 0, count: Int(count) * 14)
        try checked(goss_session_read_reconstruction(handle, &out, count, &count))
        return Array(out.prefix(Int(count) * 14))
    }

    /// Puts a reconstruction back, replacing whatever the scan held, so a moment captured on one
    /// client opens on another.
    public func writeReconstruction(_ gaussians: [Float]) throws {
        guard !gaussians.isEmpty else {
            try checked(goss_session_write_reconstruction(handle, nil, 0))
            return
        }
        try gaussians.withUnsafeBufferPointer { buffer in
            try checked(goss_session_write_reconstruction(handle, buffer.baseAddress, UInt32(gaussians.count / 14)))
        }
    }

    /// One lens node that is not doing what its manifest asked.
    public struct GossNodeReport: Sendable {
        /// The node's manifest id, empty when the active lens no longer carries it.
        public let id: String
        public let nodeIndex: UInt32
        public let state: GossNodeState
        public let reason: GossNodeReason
    }

    public enum GossNodeState: UInt32, Sendable {
        case ready = 0, degraded = 1, failed = 2
    }

    public enum GossNodeReason: UInt32, Sendable {
        case none = 0, outOfMemory = 1, assetMissing = 2, assetMalformed = 3
        case assetTooLarge = 4, shaderMissing = 5, shaderLinkFailed = 6
        case modelRejected = 7, modelUnsupported = 8, capabilityUnavailable = 9
        case constraintFailed = 10
    }

    /// How many nodes of the active lens are not ready, beside how many
    /// diagnostics could not be recorded at all. A zero count with a non-zero
    /// lost count means the lens degraded in ways the session could not write
    /// down, which is not the same as a lens that is fine.
    public func nodeReportCount() throws -> (count: UInt32, lost: UInt32) {
        var count: UInt32 = 0
        var lost: UInt32 = 0
        try checked(goss_session_node_report_count(handle, &count, &lost))
        return (count, lost)
    }

    /// One node's diagnostic by position in the report list, with its manifest id
    /// resolved when the lens still carries the node.
    public func nodeReport(at index: UInt32) throws -> GossNodeReport {
        var raw = goss_node_report()
        try checked(goss_session_node_report_at(handle, index, &raw))
        var length = 0
        var id = ""
        if goss_session_node_report_id(handle, index, nil, 0, &length) == GOSS_OK, length > 0 {
            var bytes = [UInt8](repeating: 0, count: length)
            if goss_session_node_report_id(handle, index, &bytes, length, &length) == GOSS_OK {
                id = String(decoding: bytes.prefix(length), as: UTF8.self)
            }
        }
        return GossNodeReport(
            id: id,
            nodeIndex: raw.node_index,
            state: GossNodeState(rawValue: raw.state) ?? .failed,
            reason: GossNodeReason(rawValue: raw.reason) ?? .none
        )
    }

    /// Every node of the active lens that is not ready, the call a host wants
    /// after activating a lens it did not author.
    public func nodeReports() throws -> [GossNodeReport] {
        let (count, _) = try nodeReportCount()
        var out: [GossNodeReport] = []
        out.reserveCapacity(Int(count))
        var at: UInt32 = 0
        while at < count {
            out.append(try nodeReport(at: at))
            at += 1
        }
        return out
    }

    /// Enables or disables on-device dubbing: when on, a dub-bound audio.infer
    /// node synthesizes its decoded caption or translation to speech and plays it
    /// into the lens mixer. Off by default; a host turns it on for a voice-over.
    public func setDubbing(_ enabled: Bool) throws {
        try checked(goss_session_set_dubbing(handle, enabled ? 1 : 0))
    }

    /// The latest caption an audio.infer node decoded, by the node's id, or nil
    /// when that node has no caption binding or nothing decoded yet. On-device ASR
    /// the app can draw as a live subtitle. A length probe sizes the buffer.
    public func captionText(_ nodeId: String) -> String? {
        let id = Array(nodeId.utf8)
        var needed: Int = 0
        guard goss_session_caption_text(handle, id, id.count, nil, 0, &needed) == GOSS_OK, needed > 0 else { return nil }
        var out = [UInt8](repeating: 0, count: needed)
        var written: Int = 0
        guard goss_session_caption_text(handle, id, id.count, &out, out.count, &written) == GOSS_OK else { return nil }
        return String(decoding: out[0..<written], as: UTF8.self)
    }

    /// One ml.infer node's whole published output tensor, by the node's id
    /// and tensor index, or nil before the model's first publish or when the
    /// node or tensor does not exist. A length probe sizes the buffer, so a
    /// detection, embedding, or logits vector reads back at its own length.
    public func mlOutput(_ nodeId: String, tensor: UInt32 = 0) -> [Float]? {
        let id = Array(nodeId.utf8)
        var needed: Int = 0
        _ = goss_session_ml_output(handle, id, id.count, tensor, nil, 0, &needed)
        guard needed > 0 else { return nil }
        var out = [Float](repeating: 0, count: needed)
        var written: Int = 0
        guard goss_session_ml_output(handle, id, id.count, tensor, &out, out.count, &written) == GOSS_OK else { return nil }
        return out
    }

    /// One ml.infer node's mask-bound output resampled to the fixed
    /// segmentation plane, or nil when the node has no mask binding or the
    /// model has not published yet.
    public func mlMask(_ nodeId: String) -> [Float]? {
        let id = Array(nodeId.utf8)
        var needed: Int = 0
        _ = goss_session_ml_mask(handle, id, id.count, nil, 0, &needed)
        guard needed > 0 else { return nil }
        var out = [Float](repeating: 0, count: needed)
        var written: Int = 0
        guard goss_session_ml_mask(handle, id, id.count, &out, out.count, &written) == GOSS_OK else { return nil }
        return out
    }

    /// One diarized caption segment: the times it spanned, the speaker who spoke
    /// it (a diarize binding's clustered id), and its text.
    public struct CaptionSegment {
        public let startUs: Int64
        public let endUs: Int64
        public let speaker: UInt32
        public let text: String
    }

    /// The recent diarized caption segment at `index` (0 the newest), or nil when
    /// the index is past the segments held. A speaker-tagged transcript the app
    /// can draw as diarized subtitles.
    public func captionSegment(_ index: UInt32) -> CaptionSegment? {
        var seg = goss_caption_segment()
        guard goss_session_caption_segment(handle, index, &seg) == GOSS_OK else { return nil }
        var out = [UInt8](repeating: 0, count: Int(seg.text_len))
        var written: Int = 0
        if seg.text_len > 0 {
            guard goss_session_caption_segment_text(handle, index, &out, out.count, &written) == GOSS_OK else { return nil }
        }
        return CaptionSegment(startUs: seg.start_us, endUs: seg.end_us, speaker: seg.speaker, text: String(decoding: out[0..<written], as: UTF8.self))
    }

    /// Segments a host-provided still image through the running segmenter:
    /// rgba is width by height RGBA8 pixels, row major. The mask reaches the
    /// active lens the way a camera frame's would. Throws again with no
    /// segmenter enabled.
    public func submitSegmentationImage(_ rgba: [UInt8], width: UInt32, height: UInt32) throws {
        try rgba.withUnsafeBufferPointer { buf in
            try checked(goss_session_submit_segmentation_image(handle, buf.baseAddress, width, height))
        }
    }

    /// Feeds a segmentation mask the host tracking module computed as the
    /// subject texture the blend and mask channels sample: mask_side squared
    /// floats, row major. An empty array clears it. The web analysis-producer
    /// path; throws .unsupported off the web, where the in-engine worker runs.
    public func setSegmentationMask(_ mask: [Float]) throws {
        if mask.isEmpty {
            try checked(goss_session_set_segmentation_mask(handle, nil, 0))
            return
        }
        try mask.withUnsafeBufferPointer { buf in
            try checked(goss_session_set_segmentation_mask(handle, buf.baseAddress, UInt32(mask.count)))
        }
    }

    /// The class channels the active lens samples, as a bitmask over the mask
    /// channels (bit 0 person, bit 1 background, and so on). The host uploads
    /// exactly these class masks each frame with setSegmentationClassMask;
    /// zero means only the subject mask is wanted.
    public func segmentationChannels() -> UInt32 {
        goss_session_segmentation_channels(handle)
    }

    /// Uploads one class channel's mask (mask_side squared floats) as the
    /// texture that channel's passes sample. channel indexes the mask
    /// channels; channel 0 (person) rides setSegmentationMask, which clears
    /// the classes, so upload the classes after it. An empty array clears one.
    public func setSegmentationClassMask(channel: UInt32, mask: [Float]) throws {
        if mask.isEmpty {
            try checked(goss_session_set_segmentation_class_mask(handle, channel, nil, 0))
            return
        }
        try mask.withUnsafeBufferPointer { buf in
            try checked(goss_session_set_segmentation_class_mask(handle, channel, buf.baseAddress, UInt32(mask.count)))
        }
    }

    /// Samples a reference photo's makeup color per face part, so a tint.pass
    /// with a reference source paints the live face in that color. rgba is
    /// width by height RGBA8; landmarks is the reference face's 478 x, y, z
    /// points. An empty landmarks array clears the reference.
    public func setMakeupReference(_ rgba: [UInt8], width: UInt32, height: UInt32, landmarks: [Float]) throws {
        if landmarks.isEmpty {
            try checked(goss_session_set_makeup_reference(handle, nil, 0, 0, nil, 0))
            return
        }
        try rgba.withUnsafeBufferPointer { rbuf in
            try landmarks.withUnsafeBufferPointer { lbuf in
                try checked(goss_session_set_makeup_reference(handle, rbuf.baseAddress, width, height, lbuf.baseAddress, UInt32(landmarks.count / 3)))
            }
        }
    }

    /// The number of bodies the last submitBodies kept, zero to GOSS_BODY_MAX.
    public func bodyCount() throws -> Int {
        var count: UInt32 = 0
        try checked(goss_session_body_count(handle, &count))
        return Int(count)
    }

    /// Fills result with the index-th submitted body. Throws .invalidArgument
    /// once index reaches bodyCount, so a caller loops zero to bodyCount to
    /// visit every body.
    public func bodyResult(at index: Int, into result: GossPoseResult) throws {
        try checked(goss_session_body_result_at(handle, UInt32(index), &result.raw))
        result.parse()
    }

    /// Fills result with the newest hand tracking output. Throws .again
    /// until the hand worker has published its first result.
    public func handResult(_ result: GossHandResult) throws {
        try checked(goss_session_hand_result(handle, &result.raw))
        result.parse()
    }

    /// Fills result with the newest pose tracking output. Throws .again
    /// until the pose worker has published its first result.
    public func poseResult(_ result: GossPoseResult) throws {
        try checked(goss_session_pose_result(handle, &result.raw))
        result.parse()
    }

    /// Fills result with the newest pet tracking output. Throws .again
    /// until the pet worker has published its first result.
    public func petResult(_ result: GossPetResult) throws {
        try checked(goss_session_pet_result(handle, &result.raw))
        result.parse()
    }

    /// Fills result with the newest pet face output. Throws .again until the
    /// face stage has published its first result.
    public func petFaceResult(_ result: GossPetFaceResult) throws {
        try checked(goss_session_pet_face_result(handle, &result.raw))
        result.parse()
    }

    /// Fills result with the newest object tracking output. Throws .again
    /// until the object worker has published its first result.
    public func objectResult(_ result: GossObjectResult) throws {
        try checked(goss_session_object_result(handle, &result.raw))
        result.parse()
    }

    /// The tracked pet's named point (x, y in frame pixels, z zero), so a
    /// lens pins content to an eye, the nose, or a paw. Throws .again with
    /// no tracked pet.
    public func petJoint(_ joint: UInt32) throws -> [Float] {
        var xyz: [Float] = [0, 0, 0]
        try xyz.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_pet_joint(handle, joint, buffer.baseAddress))
        }
        return xyz
    }


    /// Fills matrix with the column-major head transform - canonical
    /// metric space into frame pixels. Throws .again until a face is
    /// tracked; matrix must hold at least sixteen floats.
    public func facePose(_ matrix: inout [Float]) throws {
        precondition(matrix.count >= 16)
        try matrix.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_face_pose(handle, buffer.baseAddress))
        }
    }

    /// The tracked point (x, y in frame pixels, z in the same scale) of a
    /// named face region, so a lens pins content to the forehead, a cheek, or
    /// the chin. Throws .again until a face is tracked.
    public func faceRegion(_ region: GossFaceRegion) throws -> (x: Float, y: Float, z: Float) {
        var xyz: [Float] = [0, 0, 0]
        try xyz.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_face_region(handle, region.rawValue, buffer.baseAddress))
        }
        return (xyz[0], xyz[1], xyz[2])
    }

    /// The tracked point (x, y in frame pixels, z in the same scale) of a named
    /// body skeleton joint, so a lens pins content to a shoulder, a wrist, or a
    /// knee. Throws .again until a body is tracked.
    public func bodyJoint(_ joint: GossBodyJoint) throws -> (x: Float, y: Float, z: Float) {
        var xyz: [Float] = [0, 0, 0]
        try xyz.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_body_joint(handle, joint.rawValue, buffer.baseAddress))
        }
        return (xyz[0], xyz[1], xyz[2])
    }

    /// The tracked point (x, y in frame pixels, z in the same scale) of a named
    /// joint on the handIndex-th tracked hand, so a lens pins content to a
    /// fingertip or the wrist. Throws .again until that hand is tracked.
    public func handJoint(_ joint: GossHandJoint, hand handIndex: Int = 0) throws -> (x: Float, y: Float, z: Float) {
        var xyz: [Float] = [0, 0, 0]
        try xyz.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_session_hand_joint(handle, UInt32(handIndex), joint.rawValue, buffer.baseAddress))
        }
        return (xyz[0], xyz[1], xyz[2])
    }

    /// The degradation level currently in effect.
    public func degradeLevel() -> GossDegradeLevel {
        GossDegradeLevel(rawValue: goss_session_degrade_level(handle).rawValue) ?? .passthrough
    }
}

/// A guided-capture scan's progress: how many target viewpoints it has covered,
/// whether it is complete, the views captured and gaussians reconstructed so far,
/// and the yaw (radians) of the next uncovered target to steer the user toward.
public struct CaptureGuidance {
    public let covered: UInt32
    public let total: UInt32
    public let complete: Bool
    public let viewCount: UInt32
    public let splatCount: UInt32
    public let nextYaw: Float
}
