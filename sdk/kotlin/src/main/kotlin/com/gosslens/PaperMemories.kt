package com.gosslens

import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * The benchmark slice through the Kotlin surface: check the package the author
 * signed, build the reel from a person's own stills, read it back as a project
 * and pace the export. No engine source, no renderer, nothing private.
 */
object PaperMemories {
    /** What the slice found, so a caller sees the reel rather than a log line. */
    data class Result(
        val packageVerified: Boolean,
        val cuts: Int,
        val durationUs: Long,
        val tracks: Int,
        val frames: Long,
    )

    fun run(
        engine: GossEngine,
        stills: List<ByteBuffer>,
        width: Int,
        height: Int,
        archive: ByteBuffer? = null,
        publicKey: ByteBuffer? = null,
        signature: ByteBuffer? = null,
    ): Result? {
        val autocut = engine.openAutoCut() ?: return null
        try {
            var verified = false
            if (archive != null && publicKey != null && signature != null) {
                verified = autocut.verifyPackage(archive, publicKey, signature)
                if (!verified) return null
            }

            for (still in stills) {
                if (autocut.addPhoto(still, width, height) < 0) return null
            }
            val plan = autocut.plan() ?: return null
            val project = engine.projectFromAutoCut(autocut.handle) ?: return null
            try {
                val tracks = engine.projectTrackCount(project) ?: return null
                val walk = engine.projectExportWalk(project, 30000L, 1001L, 48000L) ?: return null
                return Result(verified, plan.cutCount, plan.durationUs, tracks, walk.frames)
            } finally {
                engine.closeProject(project)
            }
        } finally {
            autocut.close()
        }
    }

    /** A still of one flat colour, which is what an example has instead of a
     * person's own photographs. */
    fun still(
        width: Int,
        height: Int,
        red: Int,
        green: Int,
        blue: Int,
    ): ByteBuffer {
        val out = ByteBuffer.allocateDirect(width * height * 4).order(ByteOrder.nativeOrder())
        for (pixel in 0 until width * height) {
            out.put((pixel * 4) + 0, red.toByte())
            out.put((pixel * 4) + 1, green.toByte())
            out.put((pixel * 4) + 2, blue.toByte())
            out.put((pixel * 4) + 3, 255.toByte())
        }
        return out
    }
}
