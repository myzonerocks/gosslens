// The benchmark slice through the Swift surface: check the package the author
// signed, build the reel from a person's own stills, read it back as a project
// and pace the export. No engine source, no renderer, nothing private.

import Foundation
import CGosslens

public enum PaperMemories {
    /// What the slice found, so a caller sees the reel rather than a log line.
    public struct Result {
        public let packageVerified: Bool
        public let cuts: UInt32
        public let durationUs: Int64
        public let tracks: UInt32
        public let frames: Int64
    }

    /// Runs the slice. The package arguments are optional: a host that has not
    /// fetched one yet still gets its reel.
    public static func run(stills: [Data], width: UInt32, height: UInt32, package: Data? = nil, publicKey: Data? = nil, signature: Data? = nil) throws -> Result {
        let engine = try GossEngine.create()
        defer { engine.destroy() }

        var verified = false
        if let package, let publicKey, let signature {
            verified = GossAutoCut.verifyPackage([UInt8](package), publicKey: [UInt8](publicKey), signature: [UInt8](signature))
            guard verified else { throw GossStatus.invalidArgument }
        }

        let autocut = try engine.openAutoCut()
        defer { autocut.close() }
        for still in stills {
            _ = try autocut.addPhoto(rgba: still, width: width, height: height)
        }
        let plan = try autocut.plan()

        let project = try engine.projectFromAutoCut(autocut.handle)
        defer { engine.closeProject(project) }
        let tracks = try engine.projectTrackCount(project)
        let walk = try engine.projectExportWalk(project, rateNumerator: 30000, rateDenominator: 1001, sampleRate: 48000)

        return Result(
            packageVerified: verified,
            cuts: plan.cut_count,
            durationUs: plan.duration_us,
            tracks: tracks,
            frames: walk.frames
        )
    }
}
