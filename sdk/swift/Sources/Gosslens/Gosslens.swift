// The C surface rides along for a package client: the app reaches the engine's own C
// API through the same product, whichever way the package was resolved.
@_exported import CGosslens

/// ABI bootstrap and pure math - callable before any handle exists.
public enum Gosslens {
    /// Any-thread. The raw version, for a caller that wants to read it;
    /// `abiCheck` is what refuses a mismatch.
    public static func abiVersion() -> UInt32 {
        goss_abi_version()
    }

    /// The compatibility revision this engine implements.
    public static func abiCompat() -> UInt32 {
        goss_abi_compat()
    }

    /// Any-thread. Whether this binary speaks the major this SDK was built
    /// against. `GossEngine.create` asks it, so a caller need not remember to.
    public static func abiCheck() throws {
        try checked(goss_abi_check(UInt32(GOSS_ABI_CALLER_VALUE)))
    }

    /// Any-thread. The byte size the loaded engine gives one ABI struct, by
    /// the header's own name, or nil when it has no struct of that name.
    public static func abiStructBytes(_ name: String) -> UInt32? {
        var buffer = [UInt8](repeating: 0, count: 64)
        for index in 0..<goss_abi_struct_count() {
            var length = 0
            let matched: Bool = buffer.withUnsafeMutableBufferPointer { out in
                guard goss_abi_struct_name(index, out.baseAddress, out.count, &length) == GOSS_OK else { return false }
                return String(decoding: UnsafeBufferPointer(start: out.baseAddress, count: length), as: UTF8.self) == name
            }
            if matched { return goss_abi_struct_bytes(index) }
        }
        return nil
    }

    /// Any-thread. Every struct this package allocates, checked against the
    /// engine it linked: a header and a binary from different versions
    /// disagree here rather than past the end of a buffer. The names that
    /// disagree, empty when they all match.
    public static func abiLayoutMismatches() -> [String] {
        let expected: [(String, Int)] = [
            ("goss_assurance_config", MemoryLayout<goss_assurance_config>.size),
            ("goss_assurance_model", MemoryLayout<goss_assurance_model>.size),
            ("goss_assurance_state", MemoryLayout<goss_assurance_state>.size),
            ("goss_assurance_result", MemoryLayout<goss_assurance_result>.size),
            ("goss_autocut_model", MemoryLayout<goss_autocut_model>.size),
        ]
        return expected.filter { abiStructBytes($0.0).map { Int($0) } != $0.1 }.map(\.0)
    }

    /// Any-thread. The rails a lens declares that this build lacks, as GossCapability
    /// bits; empty means every one it asked for is here. A catalogue filters on this
    /// rather than activating a lens to find out.
    public static func lensCapabilitiesMissing(_ manifestJson: String) throws -> UInt64 {
        var missing: UInt64 = 0
        var bytes = Array(manifestJson.utf8)
        try checked(goss_lens_capabilities_missing(&bytes, bytes.count, &missing))
        return missing
    }

    /// The capabilities this build compiled real. A stub library shares the
    /// full one's filename and abi version, so check the rail you need here
    /// before feeding real bytes to an enable call.
    public struct Capabilities: OptionSet, Sendable {
        public let rawValue: UInt64
        public init(rawValue: UInt64) { self.rawValue = rawValue }
        public static let tracking = Capabilities(rawValue: 1 << 0)
        public static let segmentation = Capabilities(rawValue: 1 << 1)
        public static let mlInference = Capabilities(rawValue: 1 << 2)
        public static let diffusion = Capabilities(rawValue: 1 << 3)
        public static let beauty = Capabilities(rawValue: 1 << 4)
        public static let physics = Capabilities(rawValue: 1 << 5)
        public static let videoTextures = Capabilities(rawValue: 1 << 6)
        public static let photoCapture = Capabilities(rawValue: 1 << 7)
        public static let recording = Capabilities(rawValue: 1 << 8)
        public static let fileIo = Capabilities(rawValue: 1 << 9)
    }

    /// Any-thread. Which capabilities this build compiled real.
    public static func capabilities() -> Capabilities {
        Capabilities(rawValue: goss_capabilities())
    }

    /// Any-thread, pure. The YCbCr to RGB conversion for a standard and
    /// range as one column-major homogeneous matrix.
    public static func yuvToRgb(colorStandard: GossColorStandard, colorRange: GossColorRange) throws -> [Float] {
        var matrix = [Float](repeating: 0, count: 16)
        try matrix.withUnsafeMutableBufferPointer { buffer in
            try checked(goss_color_yuv_to_rgb(colorStandard.rawValue, colorRange.rawValue, buffer.baseAddress))
        }
        return matrix
    }

    /// Analytic two-bone inverse kinematics for a limb. root, target, and pole
    /// are (x, y, z); returns the mid joint and end positions. An out-of-reach
    /// target extends the limb straight at it.
    public static func solveTwoBoneIk(root: [Float], upperLen: Float, lowerLen: Float, target: [Float], pole: [Float]) throws -> (mid: [Float], end: [Float]) {
        var mid = [Float](repeating: 0, count: 3)
        var end = [Float](repeating: 0, count: 3)
        try mid.withUnsafeMutableBufferPointer { m in
            try end.withUnsafeMutableBufferPointer { e in
                try checked(goss_solve_two_bone_ik(root, upperLen, lowerLen, target, pole, m.baseAddress, e.baseAddress))
            }
        }
        return (mid, end)
    }
}
