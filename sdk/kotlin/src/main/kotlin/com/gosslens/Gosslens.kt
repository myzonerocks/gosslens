package com.gosslens

import android.os.Build
import android.view.Surface
import java.lang.ref.Cleaner
import java.nio.ByteBuffer
import java.nio.ByteOrder

// The Kotlin face of the goss_ ABI. The native names mirror the C surface one
// to one and carry no logic; GossSession and GossEngine below are the idiomatic
// wrappers the app consumes.

/** The engine's thermal states, the same four the other SDKs name. */
enum class Thermal(
    val raw: Int,
) {
    NOMINAL(0),
    FAIR(1),
    SERIOUS(2),
    CRITICAL(3),
    ;

    companion object {
        fun from(raw: Int): Thermal = entries.firstOrNull { it.raw == raw } ?: NOMINAL
    }
}

/** What interrupted a recording, as the host saw it. */
enum class Interruption(
    val raw: Int,
) {
    PAUSE(0),
    CAMERA_LOST(1),
    AUDIO_ROUTE(2),
    BACKGROUNDED(3),
    THERMAL(4),
}

/**
 * What the last single-channel frame held. Counts are always there; the kelvin
 * fields are set only where calibrated is true, so a reader never mistakes a
 * number derived from counts for a measured one. Positions are normalised.
 */
data class GossMonoReading(
    val lowCounts: Int = 0,
    val highCounts: Int = 0,
    val meanCounts: Float = 0f,
    val lowKelvin: Float = 0f,
    val highKelvin: Float = 0f,
    val meanKelvin: Float = 0f,
    val hotX: Float = 0f,
    val hotY: Float = 0f,
    val coldX: Float = 0f,
    val coldY: Float = 0f,
    val calibrated: Boolean = false,
    val frames: Int = 0,
)

/**
 * Where a site reference was taken and how far a later frame may stray and
 * still be read against it. A radius or tolerance of zero declares no limit.
 */
data class GossSitePlace(
    val lat: Double = 0.0,
    val lon: Double = 0.0,
    val radiusM: Float = 0f,
    val bearingDeg: Float = 0f,
    val bearingToleranceDeg: Float = 0f,
)

/**
 * What changed at a site since its reference was taken. comparable is false
 * when the frame was refused and the readings are then unset; refusal says why.
 */
data class GossSiteChange(
    val elapsedUs: Long = 0,
    val amount: Float = 0f,
    val worstAmount: Float = 0f,
    val resemblance: Float = 0f,
    val changedTiles: Int = 0,
    val comparable: Boolean = false,
    val refusal: Int = 0,
    val worstX: Float = 0f,
    val worstY: Float = 0f,
    val worstW: Float = 0f,
    val worstH: Float = 0f,
)

/** One mapped output of a sound-event net: which index of its output vector
 * carries the class, and which category that class means. */
data class GossSafetyAudioMapping(
    val index: Int,
    val category: Int,
)

/** What a host declares when it attaches a clip classifier. The mapping is the
 * sound-event one; [frames] is the clip it reads at once. */
data class GossSafetyActivityModel(
    val mapped: Int,
    val entries: List<GossSafetyAudioMapping>,
    val threads: Int = 1,
    val frames: Int = 8,
    val map: Int = 0,
    val calibration: Int = Gosslens.SAFETY_RAW,
    val inferEvery: Int = 3,
    val inputRange: Int = 0,
    val bgr: Boolean = false,
    val crop: Float = 1f,
    val inputMean: FloatArray = floatArrayOf(0f, 0f, 0f),
    val inputStd: FloatArray = floatArrayOf(1f, 1f, 1f),
)

/** What a host declares when it attaches a sound-event net. */
data class GossSafetyAudioModel(
    val mapped: Int,
    val entries: List<GossSafetyAudioMapping>,
    val threads: Int = 1,
    val tensor: Int = 0,
    val map: Int = 0,
    val calibration: Int = Gosslens.SAFETY_RAW,
)

/** One region to remove from a picture, normalized, with the treatment and how
 * much of it. The colour is used by a fill. */
data class GossRedaction(
    val x: Float,
    val y: Float,
    val w: Float,
    val h: Float,
    val style: Int = Gosslens.REDACT_BLUR,
    val strength: Int = 50,
    val red: Byte = 0,
    val green: Byte = 0,
    val blue: Byte = 0,
    val alpha: Byte = -1,
)

/** One reference a host registered: a number that means something to the host
 * and nothing to the engine, and a picture's hash from [Gosslens.hashPicture]. */
data class GossSafetyReference(
    val id: Int,
    val hash: Long,
)

/** What a host declares when it attaches a visual classifier. [category] holds
 * the taxonomy number each output means, and zero marks an output saying the
 * content holds nothing. */
data class GossSafetyModel(
    val outputs: Int,
    val category: IntArray,
    val inputSize: Int = 224,
    val inputRange: Int = 0,
    val inputMean: FloatArray = floatArrayOf(0f, 0f, 0f),
    val inputStd: FloatArray = floatArrayOf(1f, 1f, 1f),
    val bgr: Boolean = false,
    val threads: Int = 1,
    val tensor: Int = 0,
    val index: Int = 0,
    val map: Int = Gosslens.SAFETY_MAP_DIRECT,
    val calibration: Int = Gosslens.SAFETY_RAW,
    val inferEvery: Int = 3,
    val crop: Float = 1f,
)

/** One category the engine can report: its number, its dotted name, the
 * modality it is observed in, and whether it says what the content holds or
 * how it is framed. */
data class GossSafetyCategory(
    val id: Int,
    val name: String,
    val modality: Int,
    val sense: Int,
)

/** One thing an analysis saw. The region is normalized; the span is equal at
 * both ends when it is one instant. */
data class GossSafetyObservation(
    val category: Int,
    val score: Float,
    val calibration: Int = Gosslens.SAFETY_RAW,
    val x: Float = 0f,
    val y: Float = 0f,
    val w: Float = 1f,
    val h: Float = 1f,
    val startUs: Long = 0,
    val endUs: Long = 0,
    val modelDigest: Long = 0,
)

/** What a run holds for one category. [mixed] is true once two models have fed
 * it, in which case the digest is zero rather than naming one of them. */
data class GossSafetyVerdict(
    val category: Int,
    val presence: Int,
    val readings: Int,
    val calibration: Int,
    val mean: Float,
    val peak: Float,
    val beganUs: Long,
    val lastUs: Long,
    val modelDigest: Long,
    val mixed: Boolean,
)

/** How an attached assurance model's output is read: [count] entries from
 * [index] of [tensor], [map] 0 as they are, 1 through a logistic, 2 as a
 * softmax; an age model with [mode] 1 is the expectation over [binCentre],
 * otherwise entry [pick] times [scale] plus [offset]. */
data class GossAssuranceModel(
    val tensor: Int = 0,
    val index: Int = 0,
    val count: Int = 1,
    val pick: Int = 0,
    val map: Int = 0,
    val mode: Int = 0,
    val scale: Float = 1f,
    val offset: Float = 0f,
    val errorYears: Float = 0f,
    val binCentre: FloatArray = FloatArray(0),
    val inputRange: Int = 0,
    val bgr: Boolean = false,
    val threads: Int = 1,
    val inputMean: FloatArray = floatArrayOf(0f, 0f, 0f),
    val inputStd: FloatArray = floatArrayOf(1f, 1f, 1f),
    /** The face box is grown by this before sampling; zero takes the run's own crop. */
    val cropScale: Float = 0f,
) {
    internal fun toBuffer(): ByteBuffer {
        val out = ByteBuffer.allocateDirect(Gosslens.ASSURANCE_MODEL_BYTES).order(ByteOrder.nativeOrder())
        out
            .putInt(tensor)
            .putInt(index)
            .putInt(count)
            .putInt(pick)
            .putInt(map)
            .putInt(mode)
        out.putFloat(scale).putFloat(offset).putFloat(errorYears)
        for (i in 0 until 16) out.putFloat(binCentre.getOrElse(i) { 0f })
        out.putInt(inputRange).putInt(if (bgr) 1 else 0).putInt(threads)
        for (i in 0 until 3) out.putFloat(inputMean.getOrElse(i) { 0f })
        for (i in 0 until 3) out.putFloat(inputStd.getOrElse(i) { 1f })
        out.putFloat(cropScale)
        out.rewind()
        return out
    }

    companion object {
        internal fun fromBuffer(raw: ByteBuffer): GossAssuranceModel {
            raw.rewind()
            val tensor = raw.getInt()
            val index = raw.getInt()
            val count = raw.getInt()
            val pick = raw.getInt()
            val map = raw.getInt()
            val mode = raw.getInt()
            val scale = raw.getFloat()
            val offset = raw.getFloat()
            val errorYears = raw.getFloat()
            val centres = FloatArray(16) { raw.getFloat() }
            val inputRange = raw.getInt()
            val bgr = raw.getInt() != 0
            val threads = raw.getInt()
            val mean = FloatArray(3) { raw.getFloat() }
            val std = FloatArray(3) { raw.getFloat() }
            val cropScale = raw.getFloat()
            return GossAssuranceModel(tensor, index, count, pick, map, mode, scale, offset, errorYears, centres, inputRange, bgr, threads, mean, std, cropScale)
        }
    }
}

/** Where an assurance run stands: its phase, the challenge to prompt for now,
 * the quality flags of the last frame and how far the estimate has come. */
data class GossAssuranceState(
    val phase: Int,
    val challenge: Int,
    val challengeIndex: Int,
    val quality: Int,
    val frames: Int,
    val faceFrames: Int,
    val estimateCount: Int,
    val liveness: Int,
    val reason: Int,
)

/** What an assurance run concluded: an outcome per threshold, the estimate and
 * the margin it was judged under, liveness with its reason, and the digests of
 * the models that produced it. */
data class GossAssuranceResult(
    val outcomes: IntArray,
    val thresholds: FloatArray,
    val estimateYears: Float?,
    val marginYears: Float,
    val liveness: Int,
    val reason: Int,
    val quality: Int,
    val frames: Int,
    val faceFrames: Int,
    val estimateCount: Int,
    val ageModelDigest: Long,
    val liveModelDigest: Long,
    val liveScores: Int,
    val liveLow: Int,
    /** True once the run is over: a decision rests on a final result. */
    val isFinal: Boolean,
    /** How likely the person is at least each threshold's age, from a banded
     * model's own distribution; zero where the model reports no bands. */
    val probabilities: FloatArray,
)

/** What this build's media backend declares it encodes. */
data class MediaCapabilities(
    val videoCodecs: Int,
    val audioCodecs: Int,
    val containers: Int,
    val maxWidth: Int,
    val maxHeight: Int,
    val maxBitDepth: Int,
    val hdr: Boolean,
    val zeroCopy: Boolean,
)

/** One thing an agent draws back into the frame. */
data class Annotation(
    val id: Int,
    val kind: Int,
    val space: Int = 0,
    val rect: FloatArray = floatArrayOf(0f, 0f, 0f, 0f),
    val trackId: Int = 0,
    val colour: Int = -1,
    val z: Int = 0,
    val opacity: Float = 1f,
    val lifetimeKind: Int = 0,
    val lifetimeValue: Long = 0,
    val onLost: Int = 0,
    val value: Float = 0f,
    val text: String = "",
)

/** What the brain sees and what it costs. */
data class EgressConfig(
    val targetLongEdge: Int = 0,
    val format: Int = 0,
    val quality: Int = 80,
    val maxFps: Int = 0,
    val maxBytesPerSecond: Long = 0,
    val source: Int = 0,
    val trigger: Int = (1 shl 1) or (1 shl 3),
    val changeThreshold: Float = 0.02f,
    val keyframeIntervalUs: Long = 5_000_000,
)

/** Why a frame was or was not sent, so a gateway can explain itself. */
data class EgressDecision(
    val send: Boolean,
    val reason: Int,
    val changeScore: Float,
    val sinceLastUs: Long,
    val sentTotal: Long,
    val heldTotal: Long,
)

/** One thing that happened. What a and b mean is per kind. */
data class GossEvent(
    val kind: Int,
    val sequence: Long,
    val timestampUs: Long,
    val a: Int,
    val b: Int,
    val value: Float,
)

/** A drained batch, with what was missed since the last drain. */
data class EventBatch(
    val events: List<GossEvent>,
    val dropped: Long,
)

/** What an opened clip is and where it is. */
data class ClipInfo(
    val width: Int,
    val height: Int,
    val durationUs: Long,
    val positionUs: Long,
    val ended: Boolean,
)

/** What one recording has done. */
data class RecordingReport(
    val durationUs: Long,
    val clips: Int,
    val interruptions: Int,
    val driftUs: Long,
    val frames: Long,
    val dropped: Long,
    val paused: Boolean,
)

/** The rungs of the degradation ladder, top to bottom. */
enum class DegradeLevel(
    val raw: Int,
) {
    FULL(0),
    REDUCED_ML_CADENCE(1),
    SEGMENTATION_OFF(2),
    BEAUTY_SIMPLIFIED(3),
    PASSTHROUGH(4),
    ;

    companion object {
        /** An unknown rung reads as passthrough: the conservative one to assume. */
        fun from(raw: Int): DegradeLevel = entries.firstOrNull { it.raw == raw } ?: PASSTHROUGH
    }
}

/**
 * The pure helpers, off the Gosslens object on purpose: that one loads the native
 * library in its initialiser, so anything reachable only through it is out of a
 * plain jvm's reach. The unit suite tests these and could not touch them.
 */
object GossFlags {
    const val FLAG_MIRROR = 1
    const val ROTATION_SHIFT = 8

    /** Quarter turns above the shift, with the mirror bit beside them. */
    @JvmStatic
    fun flagsFor(
        rotationDegrees: Int,
        mirrored: Boolean,
    ): Int {
        val quarterTurns = ((rotationDegrees % 360) / 90) and 0x3
        var flags = quarterTurns shl ROTATION_SHIFT
        if (mirrored) flags = flags or FLAG_MIRROR
        return flags
    }

    /**
     * The device's thermal status mapped onto the engine's four states.
     * Devices below API 29 report none, which reads as nominal.
     */
    @JvmStatic
    fun platformThermal(context: android.content.Context): Thermal {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return Thermal.NOMINAL
        val power = context.getSystemService(android.os.PowerManager::class.java) ?: return Thermal.NOMINAL
        return when (power.currentThermalStatus) {
            android.os.PowerManager.THERMAL_STATUS_NONE -> Thermal.NOMINAL
            android.os.PowerManager.THERMAL_STATUS_LIGHT -> Thermal.FAIR
            android.os.PowerManager.THERMAL_STATUS_MODERATE -> Thermal.FAIR
            android.os.PowerManager.THERMAL_STATUS_SEVERE -> Thermal.SERIOUS
            else -> Thermal.CRITICAL
        }
    }
}

object Gosslens {
    /** Kept so a caller that already holds the engine does not have to learn a
     * second entry point; the implementation lives on GossFlags. */
    @JvmStatic
    fun platformThermal(context: android.content.Context): Thermal = GossFlags.platformThermal(context)

    init {
        System.loadLibrary("gosslens")
    }

    @PublishedApi internal external fun nativeAbiVersion(): Int

    @PublishedApi internal external fun nativeAbiCheck(callerVersion: Int): Int

    @PublishedApi internal external fun nativeLensCapabilitiesMissing(
        manifestBuffer: ByteBuffer,
        manifestLen: Int,
    ): Long

    @PublishedApi internal external fun nativeCapabilities(): Long

    @PublishedApi internal external fun nativeEngineCreate(
        texturePoolCapacity: Int,
        stagingPoolCapacity: Int,
    ): Long

    @PublishedApi internal external fun nativeEngineDestroy(engine: Long)

    @PublishedApi internal external fun nativeInitRenderer(
        engine: Long,
        surface: Surface,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeResize(
        engine: Long,
        width: Int,
        height: Int,
    )

    @PublishedApi internal external fun nativeRequestScreenshot(
        engine: Long,
        pathBuffer: ByteBuffer,
        pathLen: Int,
    ): Int

    @PublishedApi internal external fun nativeCapturePhoto(
        engine: Long,
        session: Long,
        dataBuffer: ByteBuffer,
        dataCapacity: Long,
        infoBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCaptureLiveFrame(
        engine: Long,
        session: Long,
        format: Int,
        dataBuffer: ByteBuffer,
        dataCapacity: Long,
        infoBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCaptureStill(
        engine: Long,
        session: Long,
        width: Int,
        height: Int,
        supersample: Int,
        format: Int,
        quality: Int,
        colorSpace: Int,
        bitDepth: Int,
        dataBuffer: ByteBuffer,
        dataCapacity: Long,
        infoBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeRecordingStart(
        engine: Long,
        session: Long,
        pathBuffer: ByteBuffer,
        pathLen: Int,
        width: Int,
        height: Int,
        bitrate: Int,
        codec: Int,
        realtime: Int,
    ): Int

    @PublishedApi internal external fun nativeRecordingStop(engine: Long): Int

    @PublishedApi internal external fun nativeOpenClip(
        session: Long,
        path: ByteBuffer,
        pathLen: Int,
    ): Int

    @PublishedApi internal external fun nativeClipSubmitFrame(
        session: Long,
        clip: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeClipSeek(
        session: Long,
        clip: Int,
        targetUs: Long,
    ): Int

    @PublishedApi internal external fun nativeClipInfo(
        session: Long,
        clip: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCloseClip(
        session: Long,
        clip: Int,
    ): Int

    @PublishedApi internal external fun nativeClipStep(
        session: Long,
        clip: Int,
        frames: Int,
    ): Int

    @PublishedApi internal external fun nativeMediaCapabilities(
        engine: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativePerceptionSelectAll(): Int

    @PublishedApi internal external fun nativePerceptionSnapshot(
        session: Long,
        select: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativePerceptionJson(
        session: Long,
        select: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativePollEvents(
        session: Long,
        out: ByteBuffer,
        capacity: Int,
        dropped: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAnnotate(
        session: Long,
        desc: ByteBuffer,
        text: ByteBuffer?,
        textLen: Int,
    ): Int

    @PublishedApi internal external fun nativeAnnotationRemove(
        session: Long,
        id: Int,
    ): Int

    @PublishedApi internal external fun nativeAnnotationClear(session: Long): Int

    @PublishedApi internal external fun nativeAnnotationCount(
        session: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEgressConfigure(
        session: Long,
        config: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEgressRequest(session: Long): Int

    @PublishedApi internal external fun nativeEgressDecide(
        session: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeRecordingPause(engine: Long): Int

    @PublishedApi internal external fun nativeRecordingResume(engine: Long): Int

    @PublishedApi internal external fun nativeReportInterruption(
        session: Long,
        kind: Int,
    ): Int

    @PublishedApi internal external fun nativeRecordingReport(
        engine: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSubmitWorld(
        session: Long,
        stateBuffer: ByteBuffer,
        planesBuffer: ByteBuffer,
        planeCount: Int,
        anchorsBuffer: ByteBuffer,
        anchorCount: Int,
        lightBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCaptureView(
        session: Long,
        guidanceBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeResetCapture(session: Long): Int

    @PublishedApi internal external fun nativeSubmitAudio(
        session: Long,
        samplesBuffer: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeRenderFrame(
        engine: Long,
        session: Long,
    ): Int

    @PublishedApi internal external fun nativeCompilePrompt(
        engine: Long,
        promptBuffer: ByteBuffer,
        promptLen: Int,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeGenerateSong(
        engine: Long,
        promptBuffer: ByteBuffer,
        promptLen: Int,
        sampleRate: Int,
        seed: Int,
        bars: Int,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeScanBarcode(
        engine: Long,
        lumBuffer: ByteBuffer,
        width: Int,
        height: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeScanQr(
        engine: Long,
        lumBuffer: ByteBuffer,
        width: Int,
        height: Int,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeGenerateQr(
        engine: Long,
        payloadBuffer: ByteBuffer,
        payloadLen: Int,
        moduleScale: Int,
        quietModules: Int,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        dimBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMediaSearch(
        engine: Long,
        corpusBuffer: ByteBuffer,
        count: Int,
        dim: Int,
        queryBuffer: ByteBuffer,
        k: Int,
        indicesBuffer: ByteBuffer,
        scoresBuffer: ByteBuffer,
        countBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSealMedia(
        keyBuffer: ByteBuffer,
        nonceBuffer: ByteBuffer,
        plaintextBuffer: ByteBuffer,
        plaintextLen: Int,
        aadBuffer: ByteBuffer,
        aadLen: Int,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeOpenMedia(
        keyBuffer: ByteBuffer,
        nonceBuffer: ByteBuffer,
        sealedBuffer: ByteBuffer,
        sealedLen: Int,
        aadBuffer: ByteBuffer,
        aadLen: Int,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeBestTake(
        engine: Long,
        framesBuffer: ByteBuffer,
        frameStride: Long,
        count: Int,
        width: Int,
        height: Int,
        opennessBuffer: ByteBuffer,
        opennessWeight: Float,
        indexBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMusicAddReference(
        engine: Long,
        trackId: Int,
        samplesBuffer: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): Int

    @PublishedApi internal external fun nativeMusicClearReferences(engine: Long)

    @PublishedApi internal external fun nativeMusicIdentify(
        engine: Long,
        samplesBuffer: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
        minVotes: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeBeatMap(
        engine: Long,
        samplesBuffer: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
        outBuffer: ByteBuffer,
        capacity: Int,
        countBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeChainReport(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeReadReconstruction(
        session: Long,
        outBuffer: ByteBuffer,
        capacity: Int,
        countBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeWriteReconstruction(
        session: Long,
        buffer: ByteBuffer,
        count: Int,
    ): Int

    @PublishedApi internal external fun nativeMlOpSupport(
        model: ByteBuffer,
        modelLen: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeScreenGrant(
        width: Float,
        height: Float,
        density: Float,
        label: ByteBuffer?,
        labelLen: Int,
    ): Int

    @PublishedApi internal external fun nativeScreenRevoke(): Int

    @PublishedApi internal external fun nativeScreenFrame(
        pixels: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeScreenCount(engine: Long): Int

    @PublishedApi internal external fun nativeScreenAt(
        engine: Long,
        index: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeScreenTitle(
        engine: Long,
        index: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeOpenScreen(
        session: Long,
        surfaceId: Long,
        scale: Float,
    ): Int

    @PublishedApi internal external fun nativeCloseScreen(
        session: Long,
        screen: Int,
    ): Int

    @PublishedApi internal external fun nativeStepScreen(
        session: Long,
        screen: Int,
        name: ByteBuffer?,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeScreenPoint(
        session: Long,
        screen: Int,
        x: Float,
        y: Float,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSetScope(
        session: Long,
        sections: Int,
        verbs: Int,
    ): Int

    @PublishedApi internal external fun nativeScope(session: Long): Long

    @PublishedApi internal external fun nativeMemoryOpen(
        session: Long,
        dim: Int,
        maxEntries: Int,
    ): Int

    @PublishedApi internal external fun nativeMemoryClose(session: Long): Int

    @PublishedApi internal external fun nativeMemoryRemember(
        session: Long,
        id: Long,
        embedding: ByteBuffer,
        dim: Int,
    ): Int

    @PublishedApi internal external fun nativeMemoryForget(
        session: Long,
        id: Long,
    ): Int

    @PublishedApi internal external fun nativeMemorySearch(
        session: Long,
        query: ByteBuffer,
        dim: Int,
        k: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMemoryStats(session: Long): Long

    @PublishedApi internal external fun nativeMemorySave(
        session: Long,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeMemorySaveSealed(
        session: Long,
        key: ByteBuffer,
        nonce: ByteBuffer,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeMemoryLoadSealed(
        session: Long,
        key: ByteBuffer,
        bytes: ByteBuffer,
        len: Int,
    ): Int

    @PublishedApi internal external fun nativeMemoryLoad(
        session: Long,
        bytes: ByteBuffer,
        len: Int,
    ): Int

    @PublishedApi internal external fun nativeEnableText(
        session: Long,
        detector: ByteBuffer,
        detectorLen: Int,
        recognizer: ByteBuffer?,
        recognizerLen: Int,
        dictionary: ByteBuffer?,
        dictionaryLen: Int,
        detectSide: Int,
    ): Int

    @PublishedApi internal external fun nativeDisableText(session: Long): Int

    @PublishedApi internal external fun nativeTextCount(session: Long): Long

    @PublishedApi internal external fun nativeTextAt(
        session: Long,
        index: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeTextString(
        session: Long,
        index: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeEngineReport(
        engine: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSessionReport(
        session: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeNodeReports(
        session: Long,
        out: ByteBuffer,
        capacityU32: Int,
    ): Int

    @PublishedApi internal external fun nativeNodeReportId(
        session: Long,
        index: Int,
        out: ByteBuffer,
        capacity: Int,
        outLen: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSessionCreate(
        engine: Long,
        frameBudgetUs: Int,
    ): Long

    @PublishedApi internal external fun nativeSessionDestroy(session: Long)

    @PublishedApi internal external fun nativeSubmitFrameCopy(
        session: Long,
        yBuffer: ByteBuffer,
        yStride: Int,
        uvBuffer: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        flags: Int,
        colorStandard: Int,
        colorRange: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSubmitFrameBracket(
        session: Long,
        yBuffer: ByteBuffer,
        yStride: Int,
        uvBuffer: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        colorStandard: Int,
        colorRange: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSubmitFrameBracketRgba(
        session: Long,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeFrameCost(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeReportFrame(
        session: Long,
        frameTimeUs: Int,
        thermal: Int,
    ): Int

    @PublishedApi internal external fun nativeEnableFaceTracking(
        session: Long,
        taskBuffer: ByteBuffer,
        taskLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeDisableFaceTracking(session: Long)

    @PublishedApi internal external fun nativeEnableHandTracking(
        session: Long,
        taskBuffer: ByteBuffer,
        taskLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeDisableHandTracking(session: Long)

    @PublishedApi internal external fun nativeHandResult(
        session: Long,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEnablePoseTracking(
        session: Long,
        taskBuffer: ByteBuffer,
        taskLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeDisablePoseTracking(session: Long)

    @PublishedApi internal external fun nativeSetPoseUpperBody(
        session: Long,
        enabled: Int,
    ): Int

    @PublishedApi internal external fun nativePoseResult(
        session: Long,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEnablePetTracking(
        session: Long,
        detectorBuffer: ByteBuffer,
        detectorLen: Int,
        landmarksBuffer: ByteBuffer,
        landmarksLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeDisablePetTracking(session: Long)

    @PublishedApi internal external fun nativePetResult(
        session: Long,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEnablePetFace(
        session: Long,
        dogBuffer: ByteBuffer,
        dogLen: Int,
        catBuffer: ByteBuffer,
        catLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeDisablePetFace(session: Long)

    @PublishedApi internal external fun nativePetFaceResult(
        session: Long,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativePetJoint(
        session: Long,
        joint: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEnableObjectTracking(
        session: Long,
        modelBuffer: ByteBuffer,
        modelLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeAnalyzeSound(
        engine: Long,
        samples: java.nio.FloatBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
        id: Int,
        soundBuffer: ByteBuffer,
        sectionsBuffer: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeMeasurePhoto(
        engine: Long,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
        itemBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeTemplateCount(engine: Long): Int

    @PublishedApi internal external fun nativeTemplateAt(
        engine: Long,
        index: Int,
        templateBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeTemplateRegister(
        engine: Long,
        json: ByteBuffer,
        jsonLen: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutFrameAt(
        engine: Long,
        autocut: Int,
        timeValue: Long,
        timeRate: Long,
        frameBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectOpen(engine: Long): Int

    @PublishedApi internal external fun nativeProjectClose(
        engine: Long,
        project: Int,
    )

    @PublishedApi internal external fun nativeProjectFromAutoCut(
        engine: Long,
        autocut: Int,
        prefix: ByteBuffer,
        prefixLen: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectFromOtio(
        engine: Long,
        json: ByteBuffer,
        jsonLen: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectToOtio(
        engine: Long,
        project: Int,
        out: ByteBuffer?,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectTemplatePin(
        engine: Long,
        project: Int,
        out: ByteBuffer?,
        capacity: Int,
        digest: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectPinResource(
        engine: Long,
        project: Int,
        kind: Int,
        name: ByteBuffer,
        nameLen: Int,
        digest: Long,
    ): Int

    @PublishedApi internal external fun nativeProjectResourceCount(
        engine: Long,
        project: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectResourceAt(
        engine: Long,
        project: Int,
        index: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectAddTrack(
        engine: Long,
        project: Int,
        kind: Int,
        name: ByteBuffer,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectAddText(
        engine: Long,
        project: Int,
        track: Int,
        index: Int,
        text: ByteBuffer,
        textLen: Int,
        start: Long,
        end: Long,
        rate: Long,
    ): Int

    @PublishedApi internal external fun nativeProjectAddEffect(
        engine: Long,
        project: Int,
        track: Int,
        index: Int,
        effect: ByteBuffer,
        effectLen: Int,
        timeScalar: Double,
    ): Int

    @PublishedApi internal external fun nativeProjectFrameAt(
        engine: Long,
        project: Int,
        timeValue: Long,
        timeRate: Long,
        frame: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectExportWalk(
        engine: Long,
        project: Int,
        rateNumerator: Long,
        rateDenominator: Long,
        sampleRate: Long,
        walk: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectMediaAt(
        engine: Long,
        project: Int,
        item: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectTrackRole(
        engine: Long,
        project: Int,
        track: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectCapabilities(
        engine: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectAddClip(
        engine: Long,
        project: Int,
        track: Int,
        index: Int,
        name: ByteBuffer,
        nameLen: Int,
        media: ByteBuffer,
        mediaLen: Int,
        sourceStart: Long,
        sourceEnd: Long,
        sourceRate: Long,
    ): Int

    @PublishedApi internal external fun nativeProjectSetTransition(
        engine: Long,
        project: Int,
        track: Int,
        index: Int,
        transition: Int,
        inValue: Long,
        outValue: Long,
        rate: Long,
    ): Int

    @PublishedApi internal external fun nativeProjectRemoveChild(
        engine: Long,
        project: Int,
        track: Int,
        index: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectMoveChild(
        engine: Long,
        project: Int,
        track: Int,
        fromIndex: Int,
        toIndex: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectTrackCount(
        engine: Long,
        project: Int,
    ): Int

    @PublishedApi internal external fun nativeProjectTrackAt(
        engine: Long,
        project: Int,
        track: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeProjectClipAt(
        engine: Long,
        project: Int,
        track: Int,
        index: Int,
        clip: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAudioKeepPart(
        part: Int,
        strength: Float,
        channels: Int,
        samples: ByteBuffer,
        frames: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAudioBedOpen(
        engine: Long,
        autocut: Int,
        sampleRate: Int,
        channels: Int,
    ): Int

    @PublishedApi internal external fun nativeAudioBedClose(
        engine: Long,
        bed: Int,
    )

    @PublishedApi internal external fun nativeAudioBedAdd(
        engine: Long,
        bed: Int,
        item: Int,
        samples: ByteBuffer,
        frames: Int,
    ): Int

    @PublishedApi internal external fun nativeAudioBedAddBus(
        engine: Long,
        bed: Int,
        name: ByteBuffer,
        nameLen: Int,
        gain: Float,
        outputBus: Int,
    ): Int

    @PublishedApi internal external fun nativeAudioBedRoute(
        engine: Long,
        bed: Int,
        item: Int,
        outputBus: Int,
        sendBus: Int,
        sendGain: Float,
    ): Int

    @PublishedApi internal external fun nativeAudioBedRouteMusic(
        engine: Long,
        bed: Int,
        outputBus: Int,
    ): Int

    @PublishedApi internal external fun nativeAudioBedMix(
        engine: Long,
        bed: Int,
        out: ByteBuffer?,
        capacityFrames: Int,
        lufs: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutCheckpoint(
        engine: Long,
        autocut: Int,
        timeValue: Long,
        timeRate: Long,
        warmupUs: Long,
        frameUs: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutRenderFrame(
        engine: Long,
        autocut: Int,
        timeValue: Long,
        timeRate: Long,
        width: Int,
        height: Int,
        from: ByteBuffer?,
        to: ByteBuffer?,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMuxerOpen(engine: Long): Int

    @PublishedApi internal external fun nativeMuxerClose(
        engine: Long,
        muxer: Int,
    )

    @PublishedApi internal external fun nativeMuxerAddTrack(
        engine: Long,
        muxer: Int,
        kind: Int,
        timescale: Int,
        codec: ByteBuffer,
        configKind: ByteBuffer,
        config: ByteBuffer?,
        configLen: Int,
        width: Int,
        height: Int,
        channels: Int,
        sampleRate: Int,
    ): Int

    @PublishedApi internal external fun nativeMuxerAddSample(
        engine: Long,
        muxer: Int,
        track: Int,
        bytes: ByteBuffer,
        len: Int,
        duration: Int,
        sync: Int,
        compositionOffset: Int,
    ): Int

    @PublishedApi internal external fun nativeMuxerFinish(
        engine: Long,
        muxer: Int,
        out: ByteBuffer?,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutBindMedia(
        engine: Long,
        autocut: Int,
        item: Int,
        path: ByteBuffer,
        pathLen: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutSetDecoderBudget(
        engine: Long,
        autocut: Int,
        capacity: Int,
        prefetchUs: Long,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAdvance(
        engine: Long,
        autocut: Int,
        whenUs: Long,
        step: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutFrameBgra(
        engine: Long,
        autocut: Int,
        item: Int,
        whenUs: Long,
        out: ByteBuffer?,
        capacity: Int,
        sizes: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutReelFrameBgra(
        engine: Long,
        autocut: Int,
        whenUs: Long,
        side: Int,
        out: ByteBuffer?,
        capacity: Int,
        sizes: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutExportWalk(
        engine: Long,
        autocut: Int,
        rateNumerator: Long,
        rateDenominator: Long,
        sampleRate: Long,
        walk: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutToVtt(
        engine: Long,
        autocut: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutLiveSources(
        engine: Long,
        autocut: Int,
        fromValue: Long,
        toValue: Long,
        timeRate: Long,
        items: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeReadingDecide(
        score: Float,
        calibration: Int,
        threshold: Float,
    ): Int

    @PublishedApi internal external fun nativeColorConvertFrame(
        fromSpace: Int,
        fromTransfer: Int,
        toSpace: Int,
        toTransfer: Int,
        toneMapPeak: Double,
        width: Int,
        height: Int,
        input: ByteBuffer,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeColorUpsampleChroma(
        width: Int,
        height: Int,
        sampling: Int,
        siting: Int,
        input: ByteBuffer,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeColorDownsampleChroma(
        width: Int,
        height: Int,
        sampling: Int,
        input: ByteBuffer,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeColorOrientFrame(
        width: Int,
        height: Int,
        orientation: Int,
        input: ByteBuffer?,
        out: ByteBuffer?,
        sizes: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeColorConvert(
        fromSpace: Int,
        fromTransfer: Int,
        toSpace: Int,
        toTransfer: Int,
        rgb: ByteBuffer,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSessionSetJoin(
        session: Long,
        from: ByteBuffer,
        fromLen: Int,
        to: ByteBuffer,
        toLen: Int,
        transition: Int,
        progress: Float,
    ): Int

    @PublishedApi internal external fun nativeSessionSetJoinTexture(
        session: Long,
        name: ByteBuffer?,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSessionSetJoinImport(
        session: Long,
        imported: Int,
        knob: ByteBuffer?,
    ): Int

    @PublishedApi internal external fun nativeSessionSetJoinLayers(
        session: Long,
        fromRect: ByteBuffer?,
        toRect: ByteBuffer?,
        fromExposure: Float,
        fromWhiteBalance: Float,
        toExposure: Float,
        toWhiteBalance: Float,
    ): Int

    @PublishedApi internal external fun nativeSessionClearJoin(session: Long)

    @PublishedApi internal external fun nativeCompositeJoin(
        transition: Int,
        progress: Float,
        width: Int,
        height: Int,
        from: ByteBuffer?,
        to: ByteBuffer?,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCompositeBlend(
        mode: Int,
        backdrop: ByteBuffer,
        source: ByteBuffer,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeRecordingSubmitRgba(
        engine: Long,
        rgba: ByteBuffer,
        stride: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeLensVerifyPackage(
        bytes: ByteBuffer,
        len: Int,
        publicKey: ByteBuffer,
        keyLen: Int,
        signature: ByteBuffer,
        signatureLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSvgRender(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        width: Int,
        height: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeLottieRenderFrame(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        frame: Float,
        width: Int,
        height: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeLottieArchiveCount(
        bytes: ByteBuffer,
        len: Int,
    ): Int

    @PublishedApi internal external fun nativeLottieArchiveAnimation(
        engine: Long,
        bytes: ByteBuffer,
        len: Int,
        index: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeSceneReadUsd(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSceneUsdLayer(
        engine: Long,
        name: ByteBuffer,
        nameLen: Int,
        document: ByteBuffer,
        documentLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSceneUsdForgetLayers(engine: Long): Int

    @PublishedApi internal external fun nativeSceneSkin(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        index: Int,
        indices: ByteBuffer?,
        weights: ByteBuffer?,
        counts: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSceneSkeleton(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        index: Int,
        rest: ByteBuffer?,
        bind: ByteBuffer?,
        counts: ByteBuffer,
        transform: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeScenePrim(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        index: Int,
        light: Int,
        values: ByteBuffer,
        transform: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSceneUsdWrite(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        out: ByteBuffer?,
        capacity: Int,
        meta: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMaterialXToGlf(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeMaterialReadMaterialX(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeTimingProgress(
        timing: ByteBuffer,
        localUs: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEditTransitionRegister(
        name: ByteBuffer,
        nameLen: Int,
        otioType: ByteBuffer,
        otioTypeLen: Int,
        overlaps: Int,
        behaviour: Int,
        angle: Float,
        reach: Float,
        color: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEditTransitionSample(
        id: Int,
        u: Float,
        v: Float,
        progress: Float,
        sampleBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeTemplateById(
        engine: Long,
        id: ByteBuffer,
        idLen: Int,
    ): Int

    @PublishedApi internal external fun nativeTemplateDigest(
        engine: Long,
        index: Int,
    ): Long

    @PublishedApi internal external fun nativeAutoCutOpen(engine: Long): Int

    @PublishedApi internal external fun nativeAutoCutClose(
        engine: Long,
        autocut: Int,
    )

    @PublishedApi internal external fun nativeAutoCutAddPhoto(
        engine: Long,
        autocut: Int,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAddClip(
        engine: Long,
        autocut: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutClipFrame(
        engine: Long,
        autocut: Int,
        item: Int,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeAutoCutSetHint(
        engine: Long,
        autocut: Int,
        item: Int,
        focusX: Float,
        focusY: Float,
        score: Float,
        look: ByteBuffer?,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAddSound(
        engine: Long,
        autocut: Int,
        id: Int,
        samples: java.nio.FloatBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAddSoundDescriptor(
        engine: Long,
        autocut: Int,
        sound: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutSoundAt(
        engine: Long,
        autocut: Int,
        index: Int,
        soundBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutItemAt(
        engine: Long,
        autocut: Int,
        index: Int,
        itemBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutShotCount(
        engine: Long,
        autocut: Int,
        item: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutShotAt(
        engine: Long,
        autocut: Int,
        item: Int,
        index: Int,
        shotBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutPlan(
        engine: Long,
        autocut: Int,
        templateId: ByteBuffer,
        templateIdLen: Int,
        soundIndex: Int,
        seed: Int,
        planBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAttachModel(
        engine: Long,
        autocut: Int,
        model: ByteBuffer,
        modelLen: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAttachRecognizer(
        engine: Long,
        autocut: Int,
        model: ByteBuffer,
        modelLen: Int,
        dictionary: ByteBuffer,
        dictionaryLen: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAttachRecognizerHead(
        engine: Long,
        autocut: Int,
        model: ByteBuffer,
        modelLen: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAttachTranslator(
        engine: Long,
        autocut: Int,
        model: ByteBuffer,
        modelLen: Int,
        tokens: ByteBuffer,
        tokensLen: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutClipAudio(
        engine: Long,
        autocut: Int,
        item: Int,
        samples: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutSetShotHint(
        engine: Long,
        autocut: Int,
        item: Int,
        hint: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutRequireCaption(
        engine: Long,
        autocut: Int,
        floor: Float,
        languages: ByteBuffer?,
        languagesLen: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutAddCaption(
        engine: Long,
        autocut: Int,
        caption: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAutoCutCaptions(
        engine: Long,
        autocut: Int,
        out: ByteBuffer?,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutToOtio(
        engine: Long,
        autocut: Int,
        prefix: ByteBuffer,
        prefixLen: Int,
        out: ByteBuffer?,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeEditTransitionCount(): Int

    @PublishedApi internal external fun nativeEditTransitionName(
        id: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeEditImportedTransitionCount(): Int

    @PublishedApi internal external fun nativeEditImportedTransitionName(
        importId: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeEditTransitionByName(
        name: ByteBuffer,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeAutoCutCutAt(
        engine: Long,
        autocut: Int,
        index: Int,
        cutBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeDisableObjectTracking(session: Long)

    @PublishedApi internal external fun nativeObjectResult(
        session: Long,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeObjectClassName(
        classIndex: Int,
        outBuffer: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeEnableClothingSegmentation(
        session: Long,
        modelBuffer: ByteBuffer,
        modelLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeDisableClothingSegmentation(session: Long)

    @PublishedApi internal external fun nativeSetUpscaler(
        session: Long,
        mode: Int,
        sharpness: Float,
    ): Int

    @PublishedApi internal external fun nativeFacePose(
        session: Long,
        matrixBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFaceRegion(
        session: Long,
        region: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAssuranceBegin(
        session: Long,
        config: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAssuranceAttachModel(
        session: Long,
        kind: Int,
        model: ByteBuffer,
        modelLen: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAssuranceState(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAssuranceResult(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAssuranceEnd(session: Long): Int

    @PublishedApi internal external fun nativeAssuranceAgeBinding(outBuffer: ByteBuffer): Int

    @PublishedApi internal external fun nativeAssuranceLivenessBinding(outBuffer: ByteBuffer): Int

    @PublishedApi internal external fun nativeAssuranceModelDigest(
        session: Long,
        kind: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyBegin(
        session: Long,
        config: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetySubmit(
        session: Long,
        observations: ByteBuffer,
        count: Int,
    ): Int

    @PublishedApi internal external fun nativeSafetyVerdicts(
        session: Long,
        outBuffer: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeSafetyEnd(session: Long): Int

    @PublishedApi internal external fun nativeSafetyAttachModel(
        session: Long,
        model: ByteBuffer,
        length: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyModelDigest(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyProgress(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetySkipped(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyMotion(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyOutputs(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyHashPicture(
        luma: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
    ): Long

    @PublishedApi internal external fun nativeSiteReferenceBytes(): Int

    @PublishedApi internal external fun nativeSiteCapture(
        place: ByteBuffer,
        luma: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        capturedUs: Long,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeSiteCompare(
        reference: ByteBuffer,
        referenceLen: Int,
        place: ByteBuffer,
        luma: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        nowUs: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyHashText(
        text: ByteBuffer,
        length: Int,
    ): Long

    @PublishedApi internal external fun nativeSafetyCompoundConfidence(
        heard: Float,
        translation: Float,
    ): Float

    @PublishedApi internal external fun nativeSafetySubmitTranslation(
        session: Long,
        translated: ByteBuffer,
        length: Int,
        heardConfidence: Float,
        translationConfidence: Float,
        into: ByteBuffer,
        intoLength: Int,
        timestampUs: Long,
    ): Int

    /** The confidence to act on for a chain of two guesses, so a caller reads
     * the product rather than multiplying it itself and perhaps not. */
    fun compoundConfidence(
        heard: Float,
        translation: Float,
    ): Float = nativeSafetyCompoundConfidence(heard, translation)

    @PublishedApi internal external fun nativeSafetyNormaliseText(
        text: ByteBuffer,
        length: Int,
        out: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeSafetySubmitText(
        session: Long,
        text: ByteBuffer,
        length: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSafetyRequireTranscript(
        session: Long,
        floor: Float,
        languages: ByteBuffer?,
        length: Int,
    ): Int

    @PublishedApi internal external fun nativeSafetySubmitTranscript(
        session: Long,
        said: ByteBuffer,
        length: Int,
        confidence: Float,
        language: ByteBuffer,
        languageLength: Int,
        timestampUs: Long,
    ): Int

    /** The normalised form of a text, so a caller feeding its own classifier
     * reads the same sentence the engine would. */
    fun normaliseText(text: String): String? {
        val bytes = text.toByteArray()
        if (bytes.isEmpty()) return null
        val input = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        input.put(bytes)
        input.rewind()
        val output = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        val wrote = nativeSafetyNormaliseText(input, bytes.size, output, bytes.size)
        if (wrote < 0) return null
        val kept = ByteArray(wrote)
        output.rewind()
        output.get(kept)
        return String(kept)
    }

    @PublishedApi internal external fun nativeSafetyHashAudio(
        samples: ByteBuffer,
        frameCount: Int,
    ): Long

    @PublishedApi internal external fun nativeSafetyAudioWindow(): Int

    /** A similarity hash of a text. Null for a text with almost no words in
     * it. It finds a copy and a lightly edited copy, never a paraphrase. */
    fun hashText(text: String): Long? {
        val bytes = text.toByteArray()
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        buffer.rewind()
        val h = nativeSafetyHashText(buffer, bytes.size)
        return if (h == 0L) null else h
    }

    /** A hash of one window of mono audio, by the shape of its spectrum rather
     * than its volume. One window is not a match: enrol a track as a run of
     * these. Null for silence. */
    fun hashAudio(samples: FloatArray): Long? {
        val buffer = ByteBuffer.allocateDirect(maxOf(samples.size, 1) * 4).order(ByteOrder.nativeOrder())
        for (v in samples) buffer.putFloat(v)
        buffer.rewind()
        val h = nativeSafetyHashAudio(buffer, samples.size)
        return if (h == 0L) null else h
    }

    /** How many samples one audio hash needs. */
    fun safetyAudioWindow(): Int = nativeSafetyAudioWindow()

    @PublishedApi internal external fun nativeSafetyReferences(
        session: Long,
        references: ByteBuffer,
        count: Int,
        threshold: Float,
    ): Int

    @PublishedApi internal external fun nativeSafetyMaxReferences(): Int

    @PublishedApi internal external fun nativeSafetyRedact(
        engine: Long,
        pixels: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        regions: ByteBuffer,
        count: Int,
    ): Int

    /** How many references one run may hold. */
    fun safetyMaxReferences(): Int = nativeSafetyMaxReferences()

    /** The perceptual hash of one picture's luma plane, the same function the
     * engine matches with. Null for a picture with too little structure to
     * tell from any other blank one. */
    fun hashPicture(
        luma: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
    ): Long? {
        val h = nativeSafetyHashPicture(luma, width, height, stride)
        return if (h == 0L) null else h
    }

    private fun placeBuffer(place: GossSitePlace): ByteBuffer {
        val out = ByteBuffer.allocateDirect(SITE_PLACE_BYTES).order(ByteOrder.nativeOrder())
        out.putDouble(place.lat).putDouble(place.lon)
        out.putFloat(place.radiusM).putFloat(place.bearingDeg).putFloat(place.bearingToleranceDeg)
        out.putInt(0)
        out.rewind()
        return out
    }

    /**
     * Stores this frame as the reference for a place, as bytes the host keeps
     * so a comparison spans sessions and devices. Null for a frame with too
     * little structure to hash.
     */
    fun captureSite(
        place: GossSitePlace,
        luma: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        capturedUs: Long,
    ): ByteArray? {
        val capacity = nativeSiteReferenceBytes()
        val out = ByteBuffer.allocateDirect(capacity).order(ByteOrder.nativeOrder())
        val wrote = nativeSiteCapture(placeBuffer(place), luma, width, height, stride, capturedUs, out, capacity)
        if (wrote <= 0) return null
        val kept = ByteArray(wrote)
        out.rewind()
        out.get(kept)
        return kept
    }

    /**
     * Reads this frame against a stored site reference. Null when the bytes are
     * not one this engine wrote; a frame refused for its place, bearing or view
     * comes back with comparable false and a reason.
     */
    fun compareSite(
        reference: ByteArray,
        place: GossSitePlace,
        luma: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        nowUs: Long,
    ): GossSiteChange? {
        val stored = ByteBuffer.allocateDirect(reference.size).order(ByteOrder.nativeOrder())
        stored.put(reference)
        stored.rewind()
        val out = ByteBuffer.allocateDirect(SITE_CHANGE_BYTES).order(ByteOrder.nativeOrder())
        if (nativeSiteCompare(stored, reference.size, placeBuffer(place), luma, width, height, stride, nowUs, out) != 0) return null
        out.rewind()
        return GossSiteChange(
            elapsedUs = out.getLong(),
            amount = out.getFloat(),
            worstAmount = out.getFloat(),
            resemblance = out.getFloat(),
            changedTiles = out.getInt(),
            comparable = out.getInt() == 1,
            refusal = out.getInt(),
            worstX = out.getFloat(),
            worstY = out.getFloat(),
            worstW = out.getFloat(),
            worstH = out.getFloat(),
        )
    }

    @PublishedApi internal external fun nativeSafetyCategoryCount(): Int

    @PublishedApi internal external fun nativeSafetyCategoryAt(
        index: Int,
        outBuffer: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeSafetyTaxonomyVersion(): Int

    @PublishedApi internal external fun nativeSafetyCalibrated(
        category: Int,
        language: ByteBuffer,
        languageLength: Int,
        outBuffer: ByteBuffer,
    ): Int

    /** The measurement behind a calibrated claim, or null where nothing has
     * been measured, which is every category today. A reading without a row
     * stays raw, and a binding claiming otherwise is refused. */
    fun safetyCalibrated(
        category: Int,
        language: String = "",
    ): Pair<Float, Float>? {
        val tag = language.toByteArray()
        val tagBuffer = ByteBuffer.allocateDirect(maxOf(tag.size, 1)).order(ByteOrder.nativeOrder())
        tagBuffer.put(tag)
        tagBuffer.rewind()
        val out = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (nativeSafetyCalibrated(category, tagBuffer, tag.size, out) != 0) return null
        out.rewind()
        return Pair(out.float, out.float)
    }

    @PublishedApi internal external fun nativeSafetyExplicitBinding(outBuffer: ByteBuffer): Int

    @PublishedApi internal external fun nativeSafetyRecommendedBinding(
        kind: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyRecommendedCount(): Int

    @PublishedApi internal external fun nativeSafetyAttachPrompts(
        session: Long,
        model: ByteBuffer,
        modelLength: Int,
        table: ByteBuffer,
        tableLength: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyPromptedCount(): Int

    @PublishedApi internal external fun nativeSafetyAttachAudio(
        session: Long,
        model: ByteBuffer,
        length: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyAttachActivity(
        session: Long,
        model: ByteBuffer,
        length: Int,
        binding: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetyClipFilled(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSafetySubmitAudio(
        session: Long,
        samples: ByteBuffer,
        frameCount: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSafetyPromptedAt(
        index: Int,
        outBuffer: ByteBuffer,
        capacity: Int,
    ): Int

    /** Which categories this build answers by prompt rather than by a trained
     * net, so a caller can treat those readings accordingly. */
    fun safetyPromptedCategories(): List<String> {
        val out = ArrayList<String>()
        val buffer = ByteBuffer.allocateDirect(64).order(ByteOrder.nativeOrder())
        for (i in 0 until nativeSafetyPromptedCount()) {
            val len = nativeSafetyPromptedAt(i, buffer, 64)
            if (len <= 0) continue
            val name = ByteArray(len)
            buffer.rewind()
            buffer.get(name)
            out.add(String(name))
        }
        return out
    }

    /** How many recommended classifiers this build knows. */
    fun safetyRecommendedCount(): Int = nativeSafetyRecommendedCount()

    /** The binding for one of the classifiers this engine recommends. The
     * weights stay the caller's to fetch and licence. */
    fun safetyRecommendedBinding(kind: Int): GossSafetyModel? {
        val b = ByteBuffer.allocateDirect(SAFETY_MODEL_BYTES).order(ByteOrder.nativeOrder())
        if (nativeSafetyRecommendedBinding(kind, b) != 0) return null
        return readSafetyModel(b)
    }

    /** The binding for the explicit-imagery classifier this engine recommends.
     * The weights are the caller's to fetch and licence; this is the
     * preparation and the mapping they need. */
    fun safetyExplicitBinding(): GossSafetyModel? {
        val b = ByteBuffer.allocateDirect(SAFETY_MODEL_BYTES).order(ByteOrder.nativeOrder())
        if (nativeSafetyExplicitBinding(b) != 0) return null
        return readSafetyModel(b)
    }

    private fun readSafetyModel(b: ByteBuffer): GossSafetyModel {
        b.rewind()
        val inputSize = b.int
        val inputRange = b.int
        val mean = FloatArray(3) { b.float }
        val std = FloatArray(3) { b.float }
        val bgr = b.int != 0
        val threads = b.int
        val tensor = b.int
        val index = b.int
        val outputs = b.int
        val map = b.int
        val calibration = b.int
        val inferEvery = b.int
        val crop = b.float
        val category = IntArray(SAFETY_MAX_OUTPUTS) { b.int }
        return GossSafetyModel(
            outputs,
            category,
            inputSize,
            inputRange,
            mean,
            std,
            bgr,
            threads,
            tensor,
            index,
            map,
            calibration,
            inferEvery,
            crop,
        )
    }

    /** Removes regions from an RGBA picture in place and answers how many it
     * removed. What should be hidden is the caller's; this draws it. A region
     * nobody can read is skipped rather than widened. */
    fun redact(
        engine: Long,
        pixels: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        regions: List<GossRedaction>,
    ): Int {
        val buffer =
            ByteBuffer
                .allocateDirect(SAFETY_REDACTION_BYTES * maxOf(regions.size, 1))
                .order(ByteOrder.nativeOrder())
        for (r in regions) {
            buffer
                .putFloat(r.x)
                .putFloat(r.y)
                .putFloat(r.w)
                .putFloat(r.h)
            buffer.putInt(r.style).putInt(r.strength)
            buffer
                .put(r.red)
                .put(r.green)
                .put(r.blue)
                .put(r.alpha)
        }
        buffer.rewind()
        return nativeSafetyRedact(engine, pixels, width, height, stride, buffer, regions.size)
    }

    /** The categories this build can report, walked rather than hard-coded. */
    fun safetyCategories(): List<GossSafetyCategory> {
        val out = ArrayList<GossSafetyCategory>()
        val buffer = ByteBuffer.allocateDirect(128).order(ByteOrder.nativeOrder())
        for (i in 0 until nativeSafetyCategoryCount()) {
            val len = nativeSafetyCategoryAt(i, buffer, 128)
            if (len <= 0) continue
            buffer.rewind()
            val id = buffer.int
            val modality = buffer.int
            val sense = buffer.int
            val name = ByteArray(len)
            buffer.get(name)
            out.add(GossSafetyCategory(id, String(name), modality, sense))
        }
        return out
    }

    /** The taxonomy version a record declares. */
    fun safetyTaxonomyVersion(): Int = nativeSafetyTaxonomyVersion()

    @PublishedApi internal external fun nativeAbiStructCount(): Int

    @PublishedApi internal external fun nativeAbiStructBytes(index: Int): Int

    @PublishedApi internal external fun nativeAbiStructName(
        index: Int,
        outBuffer: ByteBuffer,
        capacity: Int,
    ): Int

    /** The byte size the loaded engine gives one ABI struct, by the header's
     * own name, or -1 when it has no struct of that name. */
    fun abiStructBytes(name: String): Int {
        val buffer = ByteBuffer.allocateDirect(64).order(ByteOrder.nativeOrder())
        for (i in 0 until nativeAbiStructCount()) {
            val len = nativeAbiStructName(i, buffer, 64)
            if (len <= 0) continue
            buffer.rewind()
            val raw = ByteArray(len)
            buffer.get(raw)
            if (String(raw) == name) return nativeAbiStructBytes(i)
        }
        return -1
    }

    /** Every struct this wrapper allocates for itself, checked against the
     * engine it loaded: a wrapper and a native library from different versions
     * disagree here rather than past the end of a buffer. Returns the names
     * that disagree, empty when they all match. */
    fun abiLayoutMismatches(): List<String> {
        val expected =
            mapOf(
                "goss_assurance_config" to ASSURANCE_CONFIG_BYTES,
                "goss_assurance_model" to ASSURANCE_MODEL_BYTES,
                "goss_assurance_state" to ASSURANCE_STATE_BYTES,
                "goss_assurance_result" to ASSURANCE_RESULT_BYTES,
                "goss_autocut_model" to AUTOCUT_MODEL_BYTES,
                "goss_edit_template" to EDIT_TEMPLATE_BYTES,
                "goss_autocut_item" to EDIT_ITEM_BYTES,
                "goss_autocut_sound" to SOUND_BYTES,
                "goss_autocut_cut" to CUT_BYTES,
                "goss_autocut_plan" to PLAN_BYTES,
                "goss_autocut_shot_hint" to SHOT_HINT_BYTES,
                "goss_autocut_recognizer" to RECOGNIZER_BYTES,
                "goss_autocut_translator" to TRANSLATOR_BYTES,
                "goss_autocut_caption" to CAPTION_BYTES,
                "goss_autocut_caption_span" to CAPTION_SPAN_BYTES,
                "goss_shot" to SHOT_BYTES,
            )
        return expected.filter { abiStructBytes(it.key) != it.value }.keys.toList()
    }

    @PublishedApi internal external fun nativeBodyJoint(
        session: Long,
        joint: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeHandJoint(
        session: Long,
        handIndex: Int,
        joint: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeTrackFrame(
        session: Long,
        yBuffer: ByteBuffer,
        yStride: Int,
        uvBuffer: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        colorStandard: Int,
        colorRange: Int,
        flags: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSubmitAvatarSource(
        session: Long,
        yBuffer: ByteBuffer,
        yStride: Int,
        uvBuffer: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        colorStandard: Int,
        colorRange: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSubmitAvatarSourceRgba(
        session: Long,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeFaceResult(
        session: Long,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSubmitFaces(
        session: Long,
        faces: ByteBuffer,
        count: Int,
    ): Int

    @PublishedApi internal external fun nativeFaceCount(session: Long): Int

    @PublishedApi internal external fun nativeFaceResultAt(
        session: Long,
        index: Int,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFaceTrackId(
        session: Long,
        index: Int,
    ): Int

    @PublishedApi internal external fun nativeSetVoiceBypass(
        session: Long,
        bypass: Int,
    ): Int

    @PublishedApi internal external fun nativeVoiceBypassed(session: Long): Int

    @PublishedApi internal external fun nativeWardrobeTransfer(
        engine: Long,
        model: ByteBuffer,
        modelLen: Int,
        wearer: ByteBuffer,
        garment: ByteBuffer,
        garmentMask: ByteBuffer,
        occluder: ByteBuffer?,
        width: Int,
        height: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCameraMotion(
        session: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeResetTracking(session: Long): Int

    @PublishedApi internal external fun nativeBodyBuild(
        session: Long,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFitToMeasuredBody(
        session: Long,
        enabled: Int,
    ): Int

    @PublishedApi internal external fun nativeGradeCdlRead(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeGradeCdlWrite(
        engine: Long,
        grade: ByteBuffer,
        out: ByteBuffer?,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeGradeCdlApply(
        grade: ByteBuffer,
        rgb: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeGradeClfApply(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        rgb: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeGradeConfigApply(
        engine: Long,
        config: ByteBuffer,
        configLen: Int,
        src: ByteBuffer,
        srcLen: Int,
        dst: ByteBuffer,
        dstLen: Int,
        blob: ByteBuffer,
        lens: ByteBuffer,
        count: Int,
        rgb: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeGradeClfApplyWith(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        blob: ByteBuffer,
        lens: ByteBuffer,
        count: Int,
        rgb: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeGradeGamutCompress(
        rgb: ByteBuffer,
        params: ByteBuffer?,
        invert: Int,
    ): Int

    @PublishedApi internal external fun nativeXrViewProjection(
        angles: ByteBuffer,
        near: Float,
        far: Float,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeXrPoseMatrix(
        pose: ByteBuffer,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFusionAssociateSound(
        level: Float,
        mouths: ByteBuffer,
        ids: ByteBuffer,
        count: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFusionReadingStrangeness(
        reading: ByteBuffer,
        mean: ByteBuffer,
        spread: ByteBuffer,
        count: Int,
        past: Float,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFxBundleCount(
        path: ByteBuffer,
        pathLen: Int,
    ): Int

    @PublishedApi internal external fun nativeFxBundleIdentifier(
        path: ByteBuffer,
        pathLen: Int,
        index: Int,
        out: ByteBuffer?,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeFxBundleRender(
        engine: Long,
        path: ByteBuffer,
        pathLen: Int,
        index: Int,
        width: Int,
        height: Int,
        inRgba: ByteBuffer,
        outRgba: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFxBundleRenderWindow(
        engine: Long,
        path: ByteBuffer,
        pathLen: Int,
        index: Int,
        width: Int,
        height: Int,
        inRgba: ByteBuffer,
        outRgba: ByteBuffer,
        window: ByteBuffer,
        tile: Int,
    ): Int

    @PublishedApi internal external fun nativeFxBundleOverlay(
        engine: Long,
        path: ByteBuffer,
        pathLen: Int,
        index: Int,
        meta: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSceneMesh(
        engine: Long,
        document: ByteBuffer,
        documentLen: Int,
        index: Int,
        points: ByteBuffer?,
        faceCounts: ByteBuffer?,
        indices: ByteBuffer?,
        counts: ByteBuffer,
        transform: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFrameLook(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMatteConfidence(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFrameTone(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFrameDepthOfField(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeVisemes(
        session: Long,
        outBuffer: ByteBuffer,
        capacity: Int,
    ): Int

    @PublishedApi internal external fun nativeIdentityChange(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeWornFit(
        session: Long,
        joint: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeBodyGirth(
        session: Long,
        place: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeWornSize(
        session: Long,
        nodeIdBuffer: ByteBuffer,
        nodeIdLen: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSubmitBodies(
        session: Long,
        bodies: ByteBuffer,
        count: Int,
    ): Int

    @PublishedApi internal external fun nativeSubmitHands(
        session: Long,
        hands: ByteBuffer?,
    ): Int

    @PublishedApi internal external fun nativeProvideLensAsset(
        session: Long,
        name: ByteBuffer,
        nameLen: Int,
        bytes: ByteBuffer,
        len: Long,
    ): Int

    @PublishedApi internal external fun nativeMlOutput(
        session: Long,
        nodeId: ByteBuffer,
        nodeIdLen: Int,
        tensor: Int,
        out: ByteBuffer,
        capacity: Long,
        outLen: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMlMask(
        session: Long,
        nodeId: ByteBuffer,
        nodeIdLen: Int,
        out: ByteBuffer,
        capacity: Long,
        outLen: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSubmitDepth(
        session: Long,
        depth: ByteBuffer,
        width: Int,
        height: Int,
        near: Float,
        far: Float,
    ): Int

    @PublishedApi internal external fun nativeSubmitCameraIntrinsics(
        session: Long,
        fx: Float,
        fy: Float,
        cx: Float,
        cy: Float,
        distortion: ByteBuffer,
        distortionLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSubmitOrientation(
        session: Long,
        gravityX: Float,
        gravityY: Float,
        gravityZ: Float,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSetInfo(
        session: Long,
        keyBuffer: ByteBuffer,
        keyLen: Int,
        valueBuffer: ByteBuffer?,
        valueLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSnapshotLensState(
        session: Long,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeApplyLensState(
        session: Long,
        blobBuffer: ByteBuffer,
        blobLen: Int,
    ): Int

    @PublishedApi internal external fun nativeCaptureProvenance(
        session: Long,
        outBuffer: ByteBuffer,
        outCapacity: Long,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCaptionText(
        session: Long,
        nodeId: ByteBuffer,
        nodeIdLen: Int,
        out: ByteBuffer,
        capacity: Long,
        outLen: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCaptionSegment(
        session: Long,
        index: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCaptionSegmentText(
        session: Long,
        index: Int,
        out: ByteBuffer,
        capacity: Long,
        outLen: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSetDubbing(
        session: Long,
        enabled: Int,
    ): Int

    @PublishedApi internal external fun nativeSubmitSegmentationImage(
        session: Long,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeSetMakeupReference(
        session: Long,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
        landmarks: ByteBuffer,
        count: Int,
    ): Int

    @PublishedApi internal external fun nativeBodyCount(session: Long): Int

    @PublishedApi internal external fun nativeBodyResultAt(
        session: Long,
        index: Int,
        resultBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEnableBeauty(
        session: Long,
        pathBuffer: ByteBuffer,
        pathLen: Int,
    ): Int

    @PublishedApi internal external fun nativeDisableBeauty(session: Long)

    @PublishedApi internal external fun nativeSetBeauty(
        session: Long,
        effect: Int,
        value: Float,
    ): Int

    @PublishedApi internal external fun nativeBeautifyFrame(
        session: Long,
        rgbaIn: ByteBuffer,
        rgbaOut: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeActivateLens(
        session: Long,
        manifestBuffer: ByteBuffer,
        manifestLen: Int,
    ): Int

    @PublishedApi internal external fun nativeDeactivateLens(session: Long)

    @PublishedApi internal external fun nativeTickLens(
        session: Long,
        dtUs: Int,
        signalsBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeParameterValue(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSetParameter(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        value: Float,
    ): Int

    @PublishedApi internal external fun nativeLensRequirements(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeHitTest(
        session: Long,
        screenX: Float,
        screenY: Float,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSubmitWorldMesh(
        session: Long,
        verticesBuffer: ByteBuffer,
        vertexCount: Int,
        indicesBuffer: ByteBuffer,
        indexCount: Int,
    ): Int

    @PublishedApi internal external fun nativeRaycastWorldMesh(
        session: Long,
        originBuffer: ByteBuffer,
        directionBuffer: ByteBuffer,
        pointBuffer: ByteBuffer,
        distanceBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeScopeVerbName(
        verb: Int,
        outBuffer: ByteBuffer,
        capacity: Int,
        lenBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeScopeVerbCount(): Int

    @PublishedApi internal external fun nativeDecodePng(
        inBuffer: ByteBuffer,
        inLen: Int,
        outBuffer: ByteBuffer?,
        capacity: Int,
        metaBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeDecodeExr(
        input: ByteBuffer,
        inputLen: Int,
        out: ByteBuffer?,
        capacity: Int,
        meta: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEncodeExr(
        width: Int,
        height: Int,
        rgba: ByteBuffer,
        half: Int,
        out: ByteBuffer?,
        capacity: Int,
        meta: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativePathAcrossWorld(
        session: Long,
        startBuffer: ByteBuffer,
        goalBuffer: ByteBuffer,
        outBuffer: ByteBuffer,
        capacity: Int,
        countBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativePlaneKind(
        session: Long,
        planeId: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFloorPlane(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativePlaceOn(
        session: Long,
        itemBuffer: ByteBuffer,
        occupantBuffer: ByteBuffer?,
        occupantCount: Int,
        outBuffer: ByteBuffer,
        capacity: Int,
        countBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeMeasureBetween(
        session: Long,
        fromBuffer: ByteBuffer,
        fromAccuracy: Float,
        toBuffer: ByteBuffer,
        toAccuracy: Float,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSharedLandmarks(
        session: Long,
        outBuffer: ByteBuffer,
        capacity: Int,
        countBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeAlignShared(
        session: Long,
        theirBuffer: ByteBuffer,
        count: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativePullAudio(
        session: Long,
        outBuffer: ByteBuffer,
        frames: Int,
    ): Int

    @PublishedApi internal external fun nativeMixOutputAudio(
        session: Long,
        micBuffer: ByteBuffer?,
        outBuffer: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): Int

    @PublishedApi internal external fun nativeSetCameraControls(
        session: Long,
        buffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCameraControls(
        session: Long,
        buffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSetRecordingPolicy(
        session: Long,
        buffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeRecordingPolicy(
        session: Long,
        buffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSetCaptureUi(
        session: Long,
        buffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCaptureUi(
        session: Long,
        buffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFireEvent(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeDefineSource(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeRemoveSource(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSubmitSourceFrameRgba(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        rgbaBuffer: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        pixelFormat: Int,
    ): Int

    @PublishedApi internal external fun nativeSetLayout(
        session: Long,
        arrangement: Int,
    ): Int

    @PublishedApi internal external fun nativeClearLayout(session: Long): Int

    @PublishedApi internal external fun nativeSetSourceComposite(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        opacity: Float,
        keyMode: Int,
        keyR: Float,
        keyG: Float,
        keyB: Float,
        similarity: Float,
    ): Int

    @PublishedApi internal external fun nativeSubmitSourceMask(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        rgbaBuffer: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeEnableSourceSegmentation(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        modelBuffer: ByteBuffer,
        modelLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeDefineScreenShare(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSubmitLocation(
        session: Long,
        latitude: Double,
        longitude: Double,
        accuracyM: Float,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSetGeofence(
        session: Long,
        latitude: Double,
        longitude: Double,
        radiusM: Double,
    ): Int

    @PublishedApi internal external fun nativeClearGeofence(session: Long): Int

    @PublishedApi internal external fun nativeSetGeofenceBbox(
        session: Long,
        minLat: Double,
        minLon: Double,
        maxLat: Double,
        maxLon: Double,
    ): Int

    @PublishedApi internal external fun nativeSetGeofencePolygon(
        session: Long,
        coordsBuffer: ByteBuffer,
        vertexCount: Int,
    ): Int

    @PublishedApi internal external fun nativeSetNamedGeofence(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        latitude: Double,
        longitude: Double,
        radiusM: Double,
    ): Int

    @PublishedApi internal external fun nativeSetNamedGeofencePolygon(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        coordsBuffer: ByteBuffer,
        vertexCount: Int,
    ): Int

    @PublishedApi internal external fun nativeClearNamedGeofences(session: Long): Int

    @PublishedApi internal external fun nativeSetGeoAccuracy(
        session: Long,
        maxAccuracyM: Float,
    ): Int

    @PublishedApi internal external fun nativeSetTrackingFilter(
        session: Long,
        buffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeBrushSetStyle(
        session: Long,
        r: Float,
        g: Float,
        b: Float,
        a: Float,
        width: Float,
    ): Int

    @PublishedApi internal external fun nativeBrushSetStamp(
        session: Long,
        rgbaBuffer: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeBrushBegin(session: Long): Int

    @PublishedApi internal external fun nativeBrushPoint(
        session: Long,
        x: Float,
        y: Float,
    ): Int

    @PublishedApi internal external fun nativeBrushEnd(session: Long): Int

    @PublishedApi internal external fun nativeBrushUndo(session: Long): Int

    @PublishedApi internal external fun nativeBrushRedo(session: Long): Int

    @PublishedApi internal external fun nativeBrushClear(session: Long): Int

    @PublishedApi internal external fun nativeBrushVertexCount(session: Long): Int

    @PublishedApi internal external fun nativeBrushVertices(
        session: Long,
        outBuffer: ByteBuffer,
        capacityFloats: Int,
    ): Int

    @PublishedApi internal external fun nativeBrushSetMode(
        session: Long,
        mode: Int,
    ): Int

    @PublishedApi internal external fun nativeBrushEraseAt(
        session: Long,
        x: Float,
        y: Float,
        radius: Float,
    ): Int

    @PublishedApi internal external fun nativeArBrushSetStyle(
        session: Long,
        r: Float,
        g: Float,
        b: Float,
        a: Float,
        width: Float,
    ): Int

    @PublishedApi internal external fun nativeArBrushSetMode(
        session: Long,
        mode: Int,
    ): Int

    @PublishedApi internal external fun nativeArBrushBegin(session: Long): Int

    @PublishedApi internal external fun nativeArBrushPoint(
        session: Long,
        x: Float,
        y: Float,
        z: Float,
    ): Int

    @PublishedApi internal external fun nativeArBrushEnd(session: Long): Int

    @PublishedApi internal external fun nativeArBrushUndo(session: Long): Int

    @PublishedApi internal external fun nativeArBrushRedo(session: Long): Int

    @PublishedApi internal external fun nativeSpriteTransform(
        session: Long,
        nodeId: ByteBuffer,
        nodeIdLen: Int,
        out: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeArBrushClear(session: Long): Int

    @PublishedApi internal external fun nativeGrab(
        session: Long,
        x: Float,
        y: Float,
        z: Float,
    ): Int

    @PublishedApi internal external fun nativeTouch(
        session: Long,
        phase: Int,
        pointerId: Int,
        x: Float,
        y: Float,
    ): Int

    @PublishedApi internal external fun nativePullHaptic(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeFlashRisk(session: Long): Float

    @PublishedApi internal external fun nativeSubmitSourceFrame(
        session: Long,
        nameBuffer: ByteBuffer,
        nameLen: Int,
        plane0: Long,
        width: Int,
        height: Int,
        pixelFormat: Int,
    ): Int

    @PublishedApi internal external fun nativeRelease(session: Long): Int

    @PublishedApi internal external fun nativeAddCollider(
        session: Long,
        x: Float,
        y: Float,
        z: Float,
    ): Int

    @PublishedApi internal external fun nativeEraseCollider(
        session: Long,
        x: Float,
        y: Float,
        z: Float,
        radius: Float,
    ): Int

    @PublishedApi internal external fun nativeSubmitHardwareBuffer(
        session: Long,
        hardwareBuffer: android.hardware.HardwareBuffer,
        width: Int,
        height: Int,
        flags: Int,
        colorStandard: Int,
        colorRange: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSubmitSourceHardwareBuffer(
        session: Long,
        name: ByteBuffer,
        nameLen: Int,
        hardwareBuffer: android.hardware.HardwareBuffer,
        width: Int,
        height: Int,
        flags: Int,
        colorStandard: Int,
        colorRange: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeDegradeLevel(session: Long): Int

    @PublishedApi internal external fun nativeYuvToRgb(
        standard: Int,
        range: Int,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeSolveTwoBoneIk(
        inBuffer: ByteBuffer,
        upperLen: Float,
        lowerLen: Float,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeActivateLensFromDirectory(
        session: Long,
        pathBuffer: ByteBuffer,
        pathLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSubmitFrame(
        session: Long,
        plane0: Long,
        plane1: Long,
        plane2: Long,
        planeCount: Int,
        width: Int,
        height: Int,
        pixelFormat: Int,
        flags: Int,
        colorStandard: Int,
        colorRange: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSubmitFrameRgbaCopy(
        session: Long,
        rgba: ByteBuffer,
        stride: Int,
        width: Int,
        height: Int,
        pixelFormat: Int,
        flags: Int,
        timestampUs: Long,
    ): Int

    @PublishedApi internal external fun nativeSetMonoMapping(
        session: Long,
        palette: Int,
        spanLow: Int,
        spanHigh: Int,
        kelvinPerCount: Float,
        kelvinAtZero: Float,
    ): Int

    @PublishedApi internal external fun nativeMonoReading(
        session: Long,
        outBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeEnableSegmentation(
        session: Long,
        modelBuffer: ByteBuffer,
        modelLen: Int,
        threads: Int,
    ): Int

    @PublishedApi internal external fun nativeAllowModelDigest(
        session: Long,
        digestBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeClearModelAllowlist(session: Long): Int

    @PublishedApi internal external fun nativeDisableSegmentation(session: Long)

    @PublishedApi internal external fun nativeSetSegmentationMask(
        session: Long,
        maskBuffer: ByteBuffer,
        maskLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSetSegmentationClassMask(
        session: Long,
        channel: Int,
        maskBuffer: ByteBuffer,
        maskLen: Int,
    ): Int

    @PublishedApi internal external fun nativeSegmentationChannels(session: Long): Int

    @PublishedApi internal external fun nativeSetFaceLandmarks(
        session: Long,
        pointsBuffer: ByteBuffer,
        pointCount: Int,
    ): Int

    @PublishedApi internal external fun nativeSetBeautyLut(
        session: Long,
        slot: Int,
        rgbaBuffer: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeSetBeautyMakeupTexture(
        session: Long,
        effect: Int,
        rgbaBuffer: ByteBuffer,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeCaptureFrame(
        engine: Long,
        session: Long,
        dataBuffer: ByteBuffer,
        dataCapacity: Long,
        infoBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeCapturePhotoAs(
        engine: Long,
        session: Long,
        format: Int,
        quality: Int,
        dataBuffer: ByteBuffer,
        dataCapacity: Long,
        infoBuffer: ByteBuffer,
    ): Int

    @PublishedApi internal external fun nativeRenderToLiveTexture(
        engine: Long,
        session: Long,
        nativeHandle: Long,
        width: Int,
        height: Int,
    ): Int

    @PublishedApi internal external fun nativeReleaseLiveTexture(
        engine: Long,
        nativeHandle: Long,
    ): Int

    @PublishedApi internal external fun nativePhysicsHairRemove(
        session: Long,
        hairId: Int,
    ): Int

    const val COLOR_BT601 = 0
    const val COLOR_BT709 = 1
    const val COLOR_BT2020 = 2
    const val RANGE_VIDEO = 0
    const val RANGE_FULL = 1
    const val PIXEL_NV12 = 0
    const val PIXEL_NV21 = 1
    const val PIXEL_I420 = 2
    const val PIXEL_BGRA8 = 3
    const val PIXEL_RGBA8 = 4

    /** Raw Bayer mosaics, demosaiced on the CPU by submitFrameRgbaCopy. */
    const val PIXEL_BAYER_RGGB8 = 5
    const val PIXEL_BAYER_BGGR8 = 6
    const val PIXEL_BAYER_GRBG8 = 7
    const val PIXEL_BAYER_GBRG8 = 8
    const val PIXEL_BAYER_RGGB16 = 9
    const val PIXEL_BAYER_BGGR16 = 10
    const val PIXEL_BAYER_GRBG16 = 11
    const val PIXEL_BAYER_GBRG16 = 12

    /**
     * Single-channel frames: a thermal or near-infrared sensor, or one band of
     * a multispectral stack. Sixteen bits comes in both byte orders because
     * thermal sensors ship either.
     */
    const val PIXEL_MONO8 = 13
    const val PIXEL_MONO16_LE = 14
    const val PIXEL_MONO16_BE = 15

    /** How a single-channel frame becomes a picture. */
    const val MONO_GREY = 0
    const val MONO_IRONBOW = 1
    const val MONO_RAINBOW = 2

    /** Bytes one goss_mono_reading takes, for the buffer monoReading fills. */
    const val MONO_READING_BYTES = 48

    /** Bytes the site structs take, for the buffers the site calls fill. */
    const val SITE_PLACE_BYTES = 32
    const val SITE_CHANGE_BYTES = 48
    const val FLAG_MIRROR = GossFlags.FLAG_MIRROR
    const val ROTATION_SHIFT = GossFlags.ROTATION_SHIFT
    const val FACE_LANDMARK_COUNT = 478
    const val FACE_BLENDSHAPE_COUNT = 52
    const val FACE_RESULT_BYTES = 5968
    const val FACE_MAX = 4
    const val BODY_MAX = 4

    // Named face-mesh attach points for faceRegion; left/right are the subject's.
    const val FACE_REGION_FOREHEAD = 0
    const val FACE_REGION_GLABELLA = 1
    const val FACE_REGION_NOSE_TIP = 2
    const val FACE_REGION_CHIN = 3
    const val FACE_REGION_LEFT_EYE = 4
    const val FACE_REGION_RIGHT_EYE = 5
    const val FACE_REGION_LEFT_CHEEK = 6
    const val FACE_REGION_RIGHT_CHEEK = 7
    const val FACE_REGION_LEFT_EAR = 8
    const val FACE_REGION_RIGHT_EAR = 9
    const val FACE_REGION_MOUTH_CENTER = 10
    const val FACE_REGION_LEFT_MOUTH_CORNER = 11
    const val FACE_REGION_RIGHT_MOUTH_CORNER = 12

    // Named attach points on the tracked body skeleton for bodyJoint.
    const val BODY_JOINT_HEAD = 0
    const val BODY_JOINT_LEFT_SHOULDER = 1
    const val BODY_JOINT_RIGHT_SHOULDER = 2
    const val BODY_JOINT_LEFT_ELBOW = 3
    const val BODY_JOINT_RIGHT_ELBOW = 4
    const val BODY_JOINT_LEFT_WRIST = 5
    const val BODY_JOINT_RIGHT_WRIST = 6
    const val BODY_JOINT_LEFT_HIP = 7
    const val BODY_JOINT_RIGHT_HIP = 8
    const val BODY_JOINT_LEFT_KNEE = 9
    const val BODY_JOINT_RIGHT_KNEE = 10
    const val BODY_JOINT_LEFT_ANKLE = 11
    const val BODY_JOINT_RIGHT_ANKLE = 12

    // Named attach points on a tracked hand for handJoint; palm is the knuckle.
    const val HAND_JOINT_WRIST = 0
    const val HAND_JOINT_THUMB_TIP = 1
    const val HAND_JOINT_INDEX_TIP = 2
    const val HAND_JOINT_MIDDLE_TIP = 3
    const val HAND_JOINT_RING_TIP = 4
    const val HAND_JOINT_PINKY_TIP = 5
    const val HAND_JOINT_PALM = 6
    const val HAND_LANDMARK_COUNT = 21
    const val HAND_MAX = 2
    const val HAND_RESULT_BYTES = 560
    const val POSE_LANDMARK_COUNT = 33

    /** How many amounts a body sculpt carries. */
    const val BODY_SCULPT_COUNT = 13
    const val POSE_RESULT_BYTES = 688
    const val PET_LANDMARK_COUNT = 17
    const val PET_RESULT_BYTES = 320
    const val UPSCALE_BILINEAR = 0
    const val UPSCALE_SHARP = 1
    const val OBJECT_MAX = 8
    const val OBJECT_RESULT_BYTES = 280

    /** Sizes of the automatic-edit structures, frozen alongside the header. */
    const val BEAT_GRID_BYTES = 48
    const val VIBE_BYTES = 16
    const val SHOT_BYTES = 48
    const val EDIT_TEMPLATE_BYTES = 328
    const val AUTOCUT_FRAME_BYTES = 88

    /** The item number that means the chosen music rather than a piece of media. */
    const val AUTOCUT_MUSIC_ITEM = -1
    const val EXPORT_WALK_BYTES = 48
    const val REEL_STEP_BYTES = 16
    const val PROJECT_CAPABILITIES_BYTES = 32
    const val SCENE_READ_BYTES = 52
    const val PROJECT_CLIP_BYTES = 232
    const val TIMING_BYTES = 64
    const val TRANSITION_SAMPLE_BYTES = 24
    const val EDIT_ITEM_BYTES = 344
    const val SOUND_BYTES = 864
    const val CUT_BYTES = 240
    const val PLAN_BYTES = 48
    const val EDIT_MAX_SECTIONS = 32
    const val EDIT_MAX_ACCENT = 128
    const val EDIT_EMBEDDING_LEN = 64
    const val EDIT_MAX_VIA = 8
    const val RECOGNIZER_BYTES = 28
    const val TRANSLATOR_BYTES = 44
    const val SHOT_HINT_BYTES = 288
    const val CAPTION_BYTES = 248
    const val CAPTION_SPAN_BYTES = 248
    const val CAPTION_MAX_TEXT = 192
    const val CAPTION_MAX_LANGUAGE = 16

    /** What a shot is, as a frame an editor would name. */
    const val SHOT_UNKNOWN = 0
    const val SHOT_WIDE = 1
    const val SHOT_MEDIUM = 2
    const val SHOT_CLOSE = 3

    /** How a template orders what it was given. */
    const val EDIT_ORDER_GIVEN = 0
    const val EDIT_ORDER_BUILD = 1

    /** Passed as the sound index to let the engine choose the track itself. */
    const val AUTOCUT_NO_SOUND = -1

    /** The attached-model binding's frozen size, and which hint each slot feeds. */
    const val AUTOCUT_MODEL_BYTES = 184
    const val SAFETY_CONFIG_BYTES = 16
    const val SAFETY_MODEL_BYTES = 196
    const val SAFETY_REFERENCE_BYTES = 16
    const val SAFETY_REDACTION_BYTES = 28
    const val SAFETY_AUDIO_MODEL_BYTES = 280
    const val SAFETY_ACTIVITY_MODEL_BYTES = 324
    const val SAFETY_AUDIO_MAX_MAPPED = 32
    const val REDACT_FILL = 0
    const val REDACT_PIXELATE = 1
    const val REDACT_BLUR = 2
    const val SAFETY_MAX_OUTPUTS = 32
    const val SAFETY_MAP_DIRECT = 0
    const val SAFETY_MAP_LOGISTIC = 1
    const val SAFETY_MAP_SOFTMAX = 2
    const val SAFETY_OBSERVATION_BYTES = 56
    const val SAFETY_VERDICT_BYTES = 56
    const val SAFETY_VISUAL = 0
    const val SAFETY_AUDIO = 1
    const val SAFETY_TEXT = 2
    const val SAFETY_TEMPORAL = 3
    const val SAFETY_FINDING = 0
    const val SAFETY_CONTEXT = 1
    const val SAFETY_QUALITY = 2
    const val SAFETY_RAW = 0
    const val SAFETY_CALIBRATED = 1
    const val SAFETY_ABSENT = 0
    const val SAFETY_RISING = 1
    const val SAFETY_PRESENT = 2
    const val SAFETY_FALLING = 3
    const val ASSURANCE_CONFIG_BYTES = 96
    const val ASSURANCE_MODEL_BYTES = 140
    const val ASSURANCE_STATE_BYTES = 36
    const val ASSURANCE_RESULT_BYTES = 120
    const val ASSURANCE_REASON_SUBJECT_CHANGED = 7
    const val ASSURANCE_REASON_NO_PASSIVE_EVIDENCE = 8
    const val ASSURANCE_REASON_PASSIVE_SCORES = 9
    const val ASSURANCE_INCONCLUSIVE = 0
    const val ASSURANCE_PASS = 1
    const val ASSURANCE_FAIL = 2
    const val ASSURANCE_CHALLENGE_NONE = 0
    const val ASSURANCE_CHALLENGE_BLINK = 1
    const val ASSURANCE_CHALLENGE_TURN_LEFT = 2
    const val ASSURANCE_CHALLENGE_TURN_RIGHT = 3
    const val ASSURANCE_CHALLENGE_SMILE = 4
    const val ASSURANCE_CHALLENGE_NOD = 5
    const val ASSURANCE_PHASE_IDLE = 0
    const val ASSURANCE_PHASE_QUALITY = 1
    const val ASSURANCE_PHASE_CHALLENGE = 2
    const val ASSURANCE_PHASE_ESTIMATING = 3
    const val ASSURANCE_PHASE_DONE = 4
    const val ASSURANCE_REASON_NONE = 0
    const val ASSURANCE_REASON_CHALLENGES_MET = 1
    const val ASSURANCE_REASON_STILL_PICTURE = 2
    const val ASSURANCE_REASON_TIMED_OUT = 3
    const val ASSURANCE_REASON_SPOOF_SCORE = 4
    const val ASSURANCE_REASON_FACE_LOST = 5
    const val ASSURANCE_REASON_NOT_ASKED = 6
    const val ASSURANCE_MODEL_AGE = 0
    const val ASSURANCE_MODEL_LIVENESS = 1
    const val ASSURANCE_QUALITY_NO_FACE = 1
    const val ASSURANCE_QUALITY_MANY_FACES = 2
    const val ASSURANCE_QUALITY_TOO_SMALL = 4
    const val ASSURANCE_QUALITY_TOO_BLURRY = 8
    const val ASSURANCE_QUALITY_TOO_DARK = 16
    const val ASSURANCE_QUALITY_TOO_BRIGHT = 32
    const val ASSURANCE_QUALITY_TURNED_AWAY = 64
    const val AUTOCUT_HINT_SCORE = 0
    const val AUTOCUT_HINT_FOCUS_X = 1
    const val AUTOCUT_HINT_FOCUS_Y = 2
    const val AUTOCUT_HINT_ENERGY = 3
    const val AUTOCUT_HINT_PACE = 4
    const val AUTOCUT_HINT_BRIGHTNESS = 5
    const val AUTOCUT_HINT_WARMTH = 6
    const val AUTOCUT_HINT_COUNT = 7

    /** Transition kinds a cut can open with. */
    const val TRANSITION_CUT = 0
    const val TRANSITION_CROSSFADE = 1
    const val TRANSITION_WIPE = 2
    const val TRANSITION_SLIDE = 3
    const val TRANSITION_FLASH = 4
    const val TRANSITION_ZOOM = 5
    const val PET_FACE_MAX_POINTS = 48
    const val PET_FACE_RESULT_BYTES = 432
    const val PET_NONE = 0
    const val PET_CAT = 1
    const val PET_DOG = 2
    const val GESTURE_NONE = 0
    const val GESTURE_CLOSED_FIST = 1
    const val GESTURE_OPEN_PALM = 2
    const val GESTURE_POINTING_UP = 3
    const val GESTURE_THUMB_DOWN = 4
    const val GESTURE_THUMB_UP = 5
    const val GESTURE_VICTORY = 6
    const val GESTURE_ILOVEYOU = 7
    const val LENS_SIGNALS_BYTES = 232
    const val STATUS_AGAIN = 7

    /** The session's scope does not carry the verb an op needs. A host can grant
     * this one; STATUS_UNSUPPORTED means no amount of asking will help. */
    const val STATUS_OUT_OF_SCOPE = 9
    const val STATUS_NOT_FOUND = 10
    const val STATUS_UNSUPPORTED = 6

    /** How many verbs this engine build knows, asked of the engine rather than
     * counted from the enum, so a newer engine behind this wrapper is not misread. */
    fun verbCount(): Int = nativeScopeVerbCount()

    fun abiVersion(): Int = nativeAbiVersion()

    /** What a lens needs of its host before it can draw, from lensRequirements. */
    const val GOSS_LENS_WANTS_FACE: Int = 0x1
    const val GOSS_LENS_WANTS_BODY: Int = 0x2
    const val GOSS_LENS_WANTS_HANDS: Int = 0x4
    const val GOSS_LENS_WANTS_SEGMENTATION: Int = 0x8
    const val GOSS_LENS_WANTS_CLOTHING: Int = 0x10
    const val GOSS_LENS_WANTS_SCENE: Int = 0x20
    const val GOSS_LENS_WANTS_WORLD: Int = 0x40
    const val GOSS_LENS_WANTS_PHYSICS: Int = 0x80
    const val GOSS_LENS_WANTS_AUDIO: Int = 0x100

    /** The ABI major these bindings were generated against, so the check compares two
     * independent things: passing the engine its own version back would always match
     * and test nothing. The major rather than the whole version, because the minor
     * moves on every surface change. Held to the header by the abi gate. */
    const val GOSS_ABI_MAJOR: Int = 0

    /** Advances with every approved incompatible change while the major stays
     * at zero. A build against another revision is refused. */
    const val GOSS_ABI_COMPAT: Int = 3

    /** Whether this binary speaks the major these bindings were built against.
     * Engine.create asks it, so a caller need not remember to. */
    fun abiCheck(): Boolean = nativeAbiCheck((GOSS_ABI_MAJOR shl 16) or GOSS_ABI_COMPAT) == 0

    /** The compatibility revision this build implements. */
    fun abiCompat(): Int = nativeAbiCompat()

    @PublishedApi internal external fun nativeAbiCompat(): Int

    /** The rails a lens declares that this build lacks, as CAP_ bits; zero means every
     * one it asked for is here. A catalogue filters on this rather than activating a
     * lens to find out. */
    fun lensCapabilitiesMissing(manifestJson: String): Long {
        val bytes = manifestJson.toByteArray()
        val buf = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        buf.put(bytes)
        return nativeLensCapabilitiesMissing(buf, bytes.size)
    }

    /** Which capabilities this build compiled real, as CAP_* bits. A stub
     * library shares the full one's filename and abi version, so check the
     * rail you need here before feeding real bytes to an enable call. */
    fun capabilities(): Long = nativeCapabilities()

    const val CAP_TRACKING = 1L shl 0
    const val CAP_SEGMENTATION = 1L shl 1
    const val CAP_ML_INFER = 1L shl 2
    const val CAP_DIFFUSION = 1L shl 3
    const val CAP_BEAUTY = 1L shl 4
    const val CAP_PHYSICS = 1L shl 5
    const val CAP_VIDEO_TEXTURES = 1L shl 6
    const val CAP_PHOTO_CAPTURE = 1L shl 7
    const val CAP_RECORDING = 1L shl 8
    const val CAP_FILE_IO = 1L shl 9

    /** The 4x4 YUV-to-RGB conversion matrix for a color standard and
     * range, column-major, sixteen floats. */
    fun yuvToRgb(
        colorStandard: Int,
        colorRange: Int,
    ): FloatArray {
        val buffer = ByteBuffer.allocateDirect(16 * 4).order(java.nio.ByteOrder.nativeOrder())
        check(nativeYuvToRgb(colorStandard, colorRange, buffer) == 0) { "unknown color standard or range" }
        val matrix = FloatArray(16)
        buffer.asFloatBuffer().get(matrix)
        return matrix
    }

    /** Analytic two-bone inverse kinematics for a limb: root, the upper and
     * lower bone lengths, target, and pole (each xyz); returns the mid joint
     * then the end. An out-of-reach target extends the limb straight at it. */
    fun solveTwoBoneIk(
        root: FloatArray,
        upperLen: Float,
        lowerLen: Float,
        target: FloatArray,
        pole: FloatArray,
    ): Pair<FloatArray, FloatArray> {
        val inBuf = ByteBuffer.allocateDirect(9 * 4).order(java.nio.ByteOrder.nativeOrder())
        inBuf.asFloatBuffer().apply {
            put(root)
            put(target)
            put(pole)
        }
        val outBuf = ByteBuffer.allocateDirect(6 * 4).order(java.nio.ByteOrder.nativeOrder())
        check(nativeSolveTwoBoneIk(inBuf, upperLen, lowerLen, outBuf) == 0) { "invalid ik arguments" }
        val out = FloatArray(6)
        outBuf.asFloatBuffer().get(out)
        return Pair(out.copyOfRange(0, 3), out.copyOfRange(3, 6))
    }

    fun flagsFor(
        rotationDegrees: Int,
        mirrored: Boolean,
    ): Int = GossFlags.flagsFor(rotationDegrees, mirrored)
}

/** Pool capacities for the engine's texture and staging pools; the
 * core clamps and defaults exactly as the C config does. */
data class GossEngineConfig(
    val texturePoolCapacity: Int,
    val stagingPoolCapacity: Int,
)

/** The best track a music snippet matched: its id and how many landmarks agreed. */
data class MusicMatch(
    val trackId: Int,
    val votes: Int,
)

/** frameBudgetUs is the whole-pipeline frame time the degradation
 * policy holds the session to; zero means the built-in 30 fps budget. */
data class GossSessionConfig(
    val frameBudgetUs: Int,
)

/** Declarative camera-hardware intent. The engine normalizes every field; the
 * app reads it back and drives CameraX. Modes: flash 0 off/1 on/2 auto; focus
 * 0 auto/1 locked/2 point; exposure 0 auto/1 locked. Points are normalized. */
data class GossCameraControls(
    val flashMode: Int = 0,
    val torch: Int = 0,
    val focusMode: Int = 0,
    val exposureMode: Int = 0,
    val focusPointX: Float = 0.5f,
    val focusPointY: Float = 0.5f,
    val exposureLinked: Int = 1,
    val exposurePointX: Float = 0.5f,
    val exposurePointY: Float = 0.5f,
    val exposureBiasEv: Float = 0f,
    val zoomFactor: Float = 1f,
    val maxZoomFactor: Float = 0f,
    val mirrorSavePolicy: Int = 0,
)

/** The temporal filter every landmark stream runs through; the defaults are the engine's. */
data class GossTrackingFilter(
    val minCutoffHz: Float = 1f,
    val beta: Float = 5f,
    val derivativeCutoffHz: Float = 1f,
    val predictionMs: Float = 0f,
    val holdMs: Float = 150f,
    val enabled: Int = 1,
)

data class GossRecordingPolicy(
    val maxDurationMs: Int = 0,
    val minClipMs: Int = 0,
    val segmentMode: Int = 0,
    val loopPlayback: Int = 0,
    val speedPreset: Int = 0,
    val micMuted: Int = 0,
    val saveOriginal: Int = 0,
    val stabilization: Int = 0,
)

data class GossCaptureUi(
    val gridMode: Int = 0,
    val levelIndicator: Int = 0,
    val shutterMode: Int = 0,
    val countdownS: Int = 0,
    val nightMode: Int = 0,
    val screenFlashMode: Int = 0,
    val screenFlashIntensity: Float = 1f,
    val screenFlashWarmth: Float = 0.5f,
)

/** A guided-capture scan's progress: covered targets, whether it is complete, the
 * views captured and gaussians reconstructed so far, and the next uncovered yaw. */
data class GossCaptureGuidance(
    val covered: Int,
    val total: Int,
    val complete: Boolean,
    val viewCount: Int,
    val splatCount: Int,
    val nextYaw: Float,
)

/** One daemon-backed cleaner for the whole SDK. The cleaning action holds
 * only the native handle, never the wrapper, so a dropped engine or session
 * still frees its native side. java.lang.ref.Cleaner lands at API 33; below
 * that the explicit close() path is the only release, so every call site
 * guards on the level before ever touching this object. */
internal object NativeCleaner {
    private val cleaner: Cleaner = Cleaner.create()

    fun register(
        owner: Any,
        action: Runnable,
    ): Any = cleaner.register(owner, action)

    fun disarm(registration: Any) = (registration as Cleaner.Cleanable).clean()
}

/** Create/destroy/init/resize/render. Confined to the thread that creates
 * it. Destroy sessions before the engine: nativeEngineDestroy tears down any
 * still-live session, after which that session's own handle is stale. On the
 * garbage-collected path a session holds its engine strongly, so a dropped
 * pair is always cleaned session-first. */
class GossEngine private constructor(
    internal val handle: Long,
) : AutoCloseable {
    private var closed = false

    /** Frees the native engine if the wrapper is dropped without close();
     * only registered on API 33+, where Cleaner exists. */
    private val cleanable: Any? =
        if (Build.VERSION.SDK_INT >= 33) NativeCleaner.register(this, EngineDisposer(handle)) else null

    private class EngineDisposer(
        private val handle: Long,
    ) : Runnable {
        override fun run() = Gosslens.nativeEngineDestroy(handle)
    }

    /** The per-frame live-broadcast readback reuses one info and one data
     * direct buffer instead of allocating both each published frame; grown
     * to the largest frame, dropped with the engine. */
    private val liveInfo: ByteBuffer = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
    private var liveScratch: ByteBuffer = ByteBuffer.allocateDirect(0)

    private fun liveStage(bytes: Int): ByteBuffer {
        if (liveScratch.capacity() < bytes) liveScratch = ByteBuffer.allocateDirect(bytes)
        liveScratch.clear()
        liveScratch.limit(bytes)
        return liveScratch
    }

    companion object {
        /** Null config means the core's own defaults, same as C's null. */
        fun create(config: GossEngineConfig? = null): GossEngine {
            // The engine refuses a caller from another major, asked rather than
            // remembered: these bindings read the version and never compared it.
            check(Gosslens.abiCheck()) { "gosslens abi major mismatch" }
            val handle =
                Gosslens.nativeEngineCreate(
                    config?.texturePoolCapacity ?: -1,
                    config?.stagingPoolCapacity ?: -1,
                )
            check(handle != 0L) { "engine create failed" }
            return GossEngine(handle)
        }
    }

    fun initRenderer(
        surface: Surface,
        width: Int,
        height: Int,
    ) {
        check(Gosslens.nativeInitRenderer(handle, surface, width, height) == 0) { "renderer init failed" }
    }

    fun resize(
        width: Int,
        height: Int,
    ) = Gosslens.nativeResize(handle, width, height)

    /** Requests a screenshot of the next presented frame, written as
     * [path] plus a ".tga" suffix the renderer's own callback appends -
     * debug/test tooling (the conformance run this exists for), never a
     * user-facing control. */
    fun requestScreenshot(path: String): Boolean {
        val bytes = path.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size)
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeRequestScreenshot(handle, buffer, bytes.size) == 0
    }

    fun renderFrame(session: GossSession?): Boolean = Gosslens.nativeRenderFrame(handle, session?.handle ?: 0L) == 0

    /** Measures a track once into a descriptor: its beat grid, where its
     * passages change and how it feels. Run this at ingest and keep the
     * descriptor beside the track; choosing a song later needs no audio.
     * The second half of the pair is the section times it found. */
    fun analyzeSound(
        samples: java.nio.FloatBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
        id: Int,
    ): Pair<GossSoundDescriptor, LongArray>? {
        val sound = ByteBuffer.allocateDirect(Gosslens.SOUND_BYTES).order(ByteOrder.nativeOrder())
        val sections = ByteBuffer.allocateDirect(Gosslens.EDIT_MAX_SECTIONS * 8).order(ByteOrder.nativeOrder())
        val count =
            Gosslens.nativeAnalyzeSound(
                handle,
                samples,
                frameCount,
                sampleRate,
                channels,
                id,
                sound,
                sections,
                Gosslens.EDIT_MAX_SECTIONS,
            )
        if (count < 0) return null
        sections.rewind()
        val held = minOf(count, Gosslens.EDIT_MAX_SECTIONS)
        return Pair(GossEditLayout.sound(sound), LongArray(held) { sections.long })
    }

    /** The quality, focus point and feel of one still, so a camera roll is
     * ranked without opening an edit. */
    fun measurePhoto(
        rgba: ByteBuffer,
        width: Int,
        height: Int,
    ): GossEditItem? {
        val item = ByteBuffer.allocateDirect(Gosslens.EDIT_ITEM_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMeasurePhoto(handle, rgba, width, height, item) != 0) return null
        return GossEditLayout.item(item)
    }

    /** How many edit templates this engine can cut with. */
    fun templateCount(): Int = Gosslens.nativeTemplateCount(handle)

    /** One template by index, which is how a row a viewer picks from is
     * drawn. */
    fun templateAt(index: Int): GossEditTemplate? {
        val raw = ByteBuffer.allocateDirect(Gosslens.EDIT_TEMPLATE_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeTemplateAt(handle, index, raw) != 0) return null
        return GossEditLayout.template(raw)
    }

    /** Adds an authored template from its JSON and returns the index it took,
     * or -1 when it was refused. A malformed template is refused whole. */
    fun registerTemplate(json: String): Int {
        val bytes = json.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeTemplateRegister(handle, buffer, bytes.size)
    }

    /** The index of the template registered under this id, or -1 when none
     * is. An id is the identity a template keeps across releases. */
    fun templateById(id: String): Int {
        val bytes = id.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeTemplateById(handle, buffer, bytes.size)
    }

    /** The digest of the template at this index, over the template as parsed,
     * so two spellings of one template answer alike. Zero when there is
     * none. */
    fun templateDigest(index: Int): Long = Gosslens.nativeTemplateDigest(handle, index)

    /** The canonical editable object: tracks of clips on one clock. */
    fun openProject(): Int? {
        val project = Gosslens.nativeProjectOpen(handle)
        return if (project <= 0) null else project
    }

    fun closeProject(project: Int) = Gosslens.nativeProjectClose(handle, project)

    /** The plan an automatic edit built, as a project a person can open. */
    fun projectFromAutoCut(
        autocut: Int,
        sourcePrefix: String = "item",
    ): Int? {
        val bytes = sourcePrefix.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val project = Gosslens.nativeProjectFromAutoCut(handle, autocut, buffer, bytes.size)
        return if (project <= 0) null else project
    }

    /** A project read from an interchange document. */
    fun projectFromOtio(json: String): Int? {
        val bytes = json.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val project = Gosslens.nativeProjectFromOtio(handle, buffer, bytes.size)
        return if (project <= 0) null else project
    }

    /** The project as an interchange document. */
    fun projectToOtio(project: Int): String? {
        val needed = Gosslens.nativeProjectToOtio(handle, project, null, 0)
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectToOtio(handle, project, out, needed) < 0) return null
        val bytes = ByteArray(needed)
        out.rewind()
        out.get(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    /** The template a project was drawn by, and the digest it had then. */
    fun projectTemplatePin(project: Int): Pair<String, Long>? {
        val digest = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val needed = Gosslens.nativeProjectTemplatePin(handle, project, null, 0, digest)
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectTemplatePin(handle, project, out, needed, digest) < 0) return null
        val bytes = ByteArray(needed)
        out.rewind()
        out.get(bytes)
        return Pair(String(bytes, Charsets.UTF_8), digest.asLongBuffer().get(0))
    }

    /** A package or an asset a project resolved, with the digest it had
     * then. */
    fun projectPinResource(
        project: Int,
        kind: Int,
        name: String,
        digest: Long,
    ): Boolean {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        return Gosslens.nativeProjectPinResource(handle, project, kind, buffer, bytes.size, digest) == 0
    }

    /** What a project was built from, so drift in a registry is visible. */
    fun projectResourceCount(project: Int): Int = maxOf(Gosslens.nativeProjectResourceCount(handle, project), 0)

    fun projectResourceAt(
        project: Int,
        index: Int,
    ): Triple<Int, String, Long>? {
        val out = ByteBuffer.allocateDirect(144).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectResourceAt(handle, project, index, out) != 0) return null
        out.rewind()
        val kind = out.int
        val nameLen = out.int
        val digest = out.long
        val bytes = ByteArray(128)
        out.get(bytes)
        return Triple(kind, String(bytes, 0, minOf(nameLen, 128), Charsets.UTF_8), digest)
    }

    /** A track of pictures or sound. */
    fun projectAddTrack(
        project: Int,
        kind: Int,
        name: String,
    ): Int? {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val track = Gosslens.nativeProjectAddTrack(handle, project, kind, buffer, bytes.size)
        return if (track < 0) null else track
    }

    /** A clip at a position, or at the end when index is the child count. */
    fun projectAddClip(
        project: Int,
        track: Int,
        index: Int,
        name: String,
        media: String,
        sourceStart: Long,
        sourceEnd: Long,
        sourceRate: Long,
    ): Boolean {
        val nameBytes = name.toByteArray(Charsets.UTF_8)
        val mediaBytes = media.toByteArray(Charsets.UTF_8)
        val nameBuffer = ByteBuffer.allocateDirect(maxOf(nameBytes.size, 1)).order(ByteOrder.nativeOrder())
        val mediaBuffer = ByteBuffer.allocateDirect(maxOf(mediaBytes.size, 1)).order(ByteOrder.nativeOrder())
        nameBuffer.put(nameBytes).rewind()
        mediaBuffer.put(mediaBytes).rewind()
        return Gosslens.nativeProjectAddClip(
            handle,
            project,
            track,
            index,
            nameBuffer,
            nameBytes.size,
            mediaBuffer,
            mediaBytes.size,
            sourceStart,
            sourceEnd,
            sourceRate,
        ) == 0
    }

    /** A text item on a text track, carrying the words to draw. */
    fun projectAddText(
        project: Int,
        track: Int,
        index: Int,
        text: String,
        start: Long,
        end: Long,
        rate: Long,
    ): Boolean {
        val bytes = text.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        return Gosslens.nativeProjectAddText(handle, project, track, index, buffer, bytes.size, start, end, rate) == 0
    }

    /** An effect on the clip at index, with the scalar a linear retime reads. */
    fun projectAddEffect(
        project: Int,
        track: Int,
        index: Int,
        effect: String,
        timeScalar: Double,
    ): Boolean {
        val bytes = effect.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        return Gosslens.nativeProjectAddEffect(handle, project, track, index, buffer, bytes.size, timeScalar) == 0
    }

    /** The reel the project describes at an instant, from its own tracks. */
    fun projectFrameAt(
        project: Int,
        timeValue: Long,
        timeRate: Long,
    ): GossAutoCutFrame? {
        val raw = ByteBuffer.allocateDirect(Gosslens.AUTOCUT_FRAME_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectFrameAt(handle, project, timeValue, timeRate, raw) != 0) return null
        return GossEditLayout.autoCutFrame(raw)
    }

    /** How many frames and samples an export of the project covers. */
    fun projectExportWalk(
        project: Int,
        rateNumerator: Long,
        rateDenominator: Long,
        sampleRate: Long,
    ): GossExportWalk? {
        val raw = ByteBuffer.allocateDirect(Gosslens.EXPORT_WALK_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectExportWalk(handle, project, rateNumerator, rateDenominator, sampleRate, raw) != 0) return null
        raw.rewind()
        return GossExportWalk(raw.long, raw.long, raw.long, raw.long, raw.long, raw.long)
    }

    /** The media one item of the project reads. */
    fun projectMediaAt(
        project: Int,
        item: Int,
    ): String? {
        val out = ByteBuffer.allocateDirect(256).order(ByteOrder.nativeOrder())
        val written = Gosslens.nativeProjectMediaAt(handle, project, item, out, out.capacity())
        if (written <= 0) return null
        val bytes = ByteArray(written)
        out.rewind()
        out.get(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    /** What a track carries: video, audio, text, graphics or effects. */
    fun projectTrackRole(
        project: Int,
        track: Int,
    ): Int? {
        val raw = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectTrackRole(handle, project, track, raw) != 0) return null
        raw.rewind()
        return raw.int
    }

    /** What this build of the project API can do, so a host asks rather than
     * assumes. */
    fun projectCapabilities(): GossProjectCapabilities? {
        val raw = ByteBuffer.allocateDirect(Gosslens.PROJECT_CAPABILITIES_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectCapabilities(handle, raw) != 0) return null
        raw.rewind()
        return GossProjectCapabilities(raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int)
    }

    /** A join before the clip at index, by the id the registry carries. */
    fun projectSetTransition(
        project: Int,
        track: Int,
        index: Int,
        transition: Int,
        inValue: Long,
        outValue: Long,
        rate: Long,
    ): Boolean = Gosslens.nativeProjectSetTransition(handle, project, track, index, transition, inValue, outValue, rate) == 0

    /** The two edits a timeline drag is made of. */
    fun projectRemoveChild(
        project: Int,
        track: Int,
        index: Int,
    ): Boolean = Gosslens.nativeProjectRemoveChild(handle, project, track, index) == 0

    fun projectMoveChild(
        project: Int,
        track: Int,
        fromIndex: Int,
        toIndex: Int,
    ): Boolean = Gosslens.nativeProjectMoveChild(handle, project, track, fromIndex, toIndex) == 0

    /** How many tracks the project holds. */
    fun projectTrackCount(project: Int): Int = maxOf(Gosslens.nativeProjectTrackCount(handle, project), 0)

    /** What one track carries, and how many children it holds. */
    fun projectTrackAt(
        project: Int,
        track: Int,
    ): Pair<Int, Int>? {
        val out = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectTrackAt(handle, project, track, out) != 0) return null
        out.rewind()
        return Pair(out.int, out.int)
    }

    /** One clip, gap or transition of a track. */
    fun projectClipAt(
        project: Int,
        track: Int,
        index: Int,
    ): GossProjectClip? {
        val raw = ByteBuffer.allocateDirect(Gosslens.PROJECT_CLIP_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeProjectClipAt(handle, project, track, index, raw) != 0) return null
        return GossEditLayout.projectClip(raw)
    }

    /** One part of a sound kept: harmonic holds a pitch, percussive does
     * not. */
    fun audioKeepPart(
        part: Int,
        strength: Float,
        channels: Int,
        samples: FloatArray,
    ): FloatArray? {
        if (channels <= 0 || samples.isEmpty() || samples.size % channels != 0) return null
        val input = ByteBuffer.allocateDirect(samples.size * 4).order(ByteOrder.nativeOrder())
        val out = ByteBuffer.allocateDirect(samples.size * 4).order(ByteOrder.nativeOrder())
        input.asFloatBuffer().put(samples)
        if (Gosslens.nativeAudioKeepPart(part, strength, channels, input, samples.size / channels, out) != 0) return null
        val held = FloatArray(samples.size)
        out.asFloatBuffer().get(held)
        return held
    }

    /** A reel's audio being assembled at a rate and a channel count. */
    fun openAudioBed(
        autocut: Int,
        sampleRate: Int,
        channels: Int,
    ): Int? {
        val bed = Gosslens.nativeAudioBedOpen(handle, autocut, sampleRate, channels)
        return if (bed <= 0) null else bed
    }

    fun closeAudioBed(bed: Int) = Gosslens.nativeAudioBedClose(handle, bed)

    /** One item's audio, interleaved at the bed's own rate. Pass
     * AUTOCUT_MUSIC_ITEM for the chosen track, which ducks under the clips. */
    fun audioBedAdd(
        bed: Int,
        item: Int,
        samples: FloatArray,
        frames: Int,
    ): Boolean {
        if (samples.isEmpty()) return false
        val buffer = ByteBuffer.allocateDirect(samples.size * 4).order(ByteOrder.nativeOrder())
        buffer.asFloatBuffer().put(samples)
        return Gosslens.nativeAudioBedAdd(handle, bed, item, buffer, frames) == 0
    }

    /** A bus the bed mixes through: its own level, and the bus it feeds, or
     * -1 for the mix itself. */
    fun audioBedAddBus(
        bed: Int,
        name: String,
        gain: Float,
        outputBus: Int = -1,
    ): Int? {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val bus = Gosslens.nativeAudioBedAddBus(handle, bed, buffer, bytes.size, gain, outputBus)
        return if (bus < 0) null else bus
    }

    /** Where one item's audio goes, and a second bus it also feeds at a
     * level. */
    fun audioBedRoute(
        bed: Int,
        item: Int,
        outputBus: Int,
        sendBus: Int = -1,
        sendGain: Float = 0f,
    ): Boolean = Gosslens.nativeAudioBedRoute(handle, bed, item, outputBus, sendBus, sendGain) == 0

    /** Where the music goes, which is a route of its own. */
    fun audioBedRouteMusic(
        bed: Int,
        outputBus: Int,
    ): Boolean = Gosslens.nativeAudioBedRouteMusic(handle, bed, outputBus) == 0

    /** The mixed bed and its programme loudness in LUFS. */
    fun audioBedMix(
        bed: Int,
        channels: Int,
    ): Pair<FloatArray, Double>? {
        val lufs = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val frames = Gosslens.nativeAudioBedMix(handle, bed, null, 0, lufs)
        if (frames <= 0) return null
        val out = ByteBuffer.allocateDirect(frames * channels * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAudioBedMix(handle, bed, out, frames, lufs) < 0) return null
        val samples = FloatArray(frames * channels)
        out.asFloatBuffer().get(samples)
        return Pair(samples, lufs.asDoubleBuffer().get(0))
    }

    /** Where to start rendering, and how many frames to run first, when an
     * effect depends on what came before. */
    fun autoCutCheckpoint(
        autocut: Int,
        timeValue: Long,
        timeRate: Long,
        warmupUs: Long,
        frameUs: Long,
    ): Pair<Long, Int>? {
        val out = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutCheckpoint(handle, autocut, timeValue, timeRate, warmupUs, frameUs, out) != 0) return null
        out.rewind()
        return Pair(out.long, out.int)
    }

    /** The reel's own frame at a time, as RGBA8: each side read through its
     * cut's rectangle and wearing its cut's colour stops. */
    fun autoCutRenderFrame(
        autocut: Int,
        timeValue: Long,
        timeRate: Long,
        width: Int,
        height: Int,
        from: ByteBuffer?,
        to: ByteBuffer?,
    ): ByteBuffer? {
        val count = width * height * 4
        if (count <= 0) return null
        val out = ByteBuffer.allocateDirect(count).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutRenderFrame(handle, autocut, timeValue, timeRate, width, height, from, to, out) != 0) return null
        return out
    }

    /** A file being written. Closing without finishing cancels the export and
     * leaves no partial file behind. */
    fun openMuxer(): Int? {
        val muxer = Gosslens.nativeMuxerOpen(handle)
        return if (muxer <= 0) null else muxer
    }

    fun closeMuxer(muxer: Int) = Gosslens.nativeMuxerClose(handle, muxer)

    /** Declares a track and the decoder configuration its samples need. The
     * codec and config kind are four-character codes. */
    fun muxerAddTrack(
        muxer: Int,
        kind: Int,
        timescale: Int,
        codec: String,
        configKind: String,
        config: ByteArray,
        width: Int = 0,
        height: Int = 0,
        channels: Int = 0,
        sampleRate: Int = 0,
    ): Int? {
        if (codec.length != 4 || configKind.length != 4) return null
        val codecBuffer = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        val kindBuffer = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        val configBuffer = ByteBuffer.allocateDirect(maxOf(config.size, 1)).order(ByteOrder.nativeOrder())
        codecBuffer.put(codec.toByteArray(Charsets.US_ASCII)).rewind()
        kindBuffer.put(configKind.toByteArray(Charsets.US_ASCII)).rewind()
        if (config.isNotEmpty()) configBuffer.put(config).rewind()
        val track =
            Gosslens.nativeMuxerAddTrack(
                handle,
                muxer,
                kind,
                timescale,
                codecBuffer,
                kindBuffer,
                configBuffer,
                config.size,
                width,
                height,
                channels,
                sampleRate,
            )
        return if (track < 0) null else track
    }

    /** One encoded sample, copied so an encoder may reuse its buffer at
     * once. */
    fun muxerAddSample(
        muxer: Int,
        track: Int,
        bytes: ByteArray,
        duration: Int,
        sync: Boolean,
        compositionOffset: Int = 0,
    ): Boolean {
        if (bytes.isEmpty()) return false
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        return Gosslens.nativeMuxerAddSample(handle, muxer, track, buffer, bytes.size, duration, if (sync) 1 else 0, compositionOffset) == 0
    }

    /** The finished container bytes, from the samples fed so far. */
    fun muxerFinish(muxer: Int): ByteArray? {
        val needed = Gosslens.nativeMuxerFinish(handle, muxer, null, 0)
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMuxerFinish(handle, muxer, out, needed) < 0) return null
        val bytes = ByteArray(needed)
        out.rewind()
        out.get(bytes)
        return bytes
    }

    /** How many frames and samples an export of this reel covers at an exact
     * cadence. A rate is a numerator over a denominator, never a decimal. */
    fun autoCutExportWalk(
        autocut: Int,
        rateNumerator: Long,
        rateDenominator: Long,
        sampleRate: Long,
    ): GossExportWalk? {
        val raw = ByteBuffer.allocateDirect(Gosslens.EXPORT_WALK_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutExportWalk(handle, autocut, rateNumerator, rateDenominator, sampleRate, raw) != 0) return null
        raw.rewind()
        return GossExportWalk(raw.long, raw.long, raw.long, raw.long, raw.long, raw.long)
    }

    /** Binds one item of the reel to the media it decodes from. */
    fun autoCutBindMedia(
        autocut: Int,
        item: Int,
        path: String,
    ): Boolean {
        val bytes = path.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        return Gosslens.nativeAutoCutBindMedia(handle, autocut, item, buffer, bytes.size) == 0
    }

    /** How many media may stay open at once, and how far ahead of the playhead
     * the scheduler reads. */
    fun autoCutSetDecoderBudget(
        autocut: Int,
        capacity: Int,
        prefetchUs: Long,
    ): Boolean = Gosslens.nativeAutoCutSetDecoderBudget(handle, autocut, capacity, prefetchUs) == 0

    /** Runs the scheduler at an instant on the reel, opening what the window
     * needs and closing what it does not. */
    fun autoCutAdvance(
        autocut: Int,
        whenUs: Long,
    ): GossReelStep? {
        val raw = ByteBuffer.allocateDirect(Gosslens.REEL_STEP_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutAdvance(handle, autocut, whenUs, raw) != 0) return null
        raw.rewind()
        return GossReelStep(raw.int, raw.int, raw.int, raw.int)
    }

    /** One frame of an item's media at an instant, decoded from what the
     * scheduler holds open. The pixels are BGRA, as the decoder gives them. */
    fun autoCutFrame(
        autocut: Int,
        item: Int,
        whenUs: Long,
    ): Triple<ByteArray, Int, Int>? {
        val sizes = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutFrameBgra(handle, autocut, item, whenUs, null, 0, sizes) != 0) return null
        sizes.rewind()
        val width = sizes.int
        val height = sizes.int
        if (width <= 0 || height <= 0) return null
        val needed = width * height * 4
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutFrameBgra(handle, autocut, item, whenUs, out, needed, sizes) != 0) return null
        val pixels = ByteArray(needed)
        out.rewind()
        out.get(pixels)
        return Triple(pixels, width, height)
    }

    /** One side of the reel at an instant, decoded from media the scheduler
     * holds open and read where the cut's own speed ramp puts it. */
    fun autoCutReelFrame(
        autocut: Int,
        whenUs: Long,
        side: Int,
    ): Triple<ByteArray, Int, Int>? {
        val sizes = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutReelFrameBgra(handle, autocut, whenUs, side, null, 0, sizes) != 0) return null
        sizes.rewind()
        val width = sizes.int
        val height = sizes.int
        if (width <= 0 || height <= 0) return null
        val needed = width * height * 4
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutReelFrameBgra(handle, autocut, whenUs, side, out, needed, sizes) != 0) return null
        val pixels = ByteArray(needed)
        out.rewind()
        out.get(pixels)
        return Triple(pixels, width, height)
    }

    /** The reel's captions as WebVTT, which a player reads with no knowledge
     * of this engine. */
    fun autoCutToVtt(autocut: Int): String {
        val needed = Gosslens.nativeAutoCutToVtt(handle, autocut, ByteBuffer.allocateDirect(1).order(ByteOrder.nativeOrder()), 0)
        if (needed <= 0) return ""
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutToVtt(handle, autocut, out, needed) < 0) return ""
        val bytes = ByteArray(needed)
        out.rewind()
        out.get(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    /** The media the reel needs resident over a half-open time range, which is
     * what a host binds textures for. A range needing more than [capacity]
     * fills it, so a full list is not proof there was no more. */
    fun autoCutLiveSources(
        autocut: Int,
        fromValue: Long,
        toValue: Long,
        timeRate: Long,
        capacity: Int = 16,
    ): IntArray {
        val held = maxOf(capacity, 1)
        val items = ByteBuffer.allocateDirect(held * 4).order(ByteOrder.nativeOrder())
        val count = Gosslens.nativeAutoCutLiveSources(handle, autocut, fromValue, toValue, timeRate, items, held)
        if (count < 0) return IntArray(0)
        val out = IntArray(count)
        items.rewind()
        for (i in 0 until count) out[i] = items.int
        return out
    }

    /** The reel at an explicit time, as a value over a rate so a frame at
     * 29.97 lands where it belongs. A seek answers the same whatever order the
     * times are asked in. */
    fun autoCutFrameAt(
        autocut: Int,
        timeValue: Long,
        timeRate: Long,
    ): GossAutoCutFrame? {
        val raw = ByteBuffer.allocateDirect(Gosslens.AUTOCUT_FRAME_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutFrameAt(handle, autocut, timeValue, timeRate, raw) != 0) return null
        return GossEditLayout.autoCutFrame(raw)
    }

    /** Opens an automatic edit, which holds what it measured until it is
     * closed. */
    fun openAutoCut(): GossAutoCut? {
        val autocut = Gosslens.nativeAutoCutOpen(handle)
        return if (autocut <= 0) null else GossAutoCut(this, autocut)
    }

    /** Compiles a text prompt into a GLF lens manifest on device. The result
     * is ordinary GLF the caller can inspect or pass to activateLens, and needs
     * no assets. A length probe sizes the buffer, then a fill call writes it. */
    fun compilePrompt(prompt: String): String {
        val bytes = prompt.toByteArray(Charsets.UTF_8)
        val promptBuffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1))
        promptBuffer.put(bytes)
        promptBuffer.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        Gosslens.nativeCompilePrompt(handle, promptBuffer, bytes.size, probe, 0L, len)
        val needed = len.getLong(0).toInt()
        val out = ByteBuffer.allocateDirect(maxOf(needed, 1))
        Gosslens.nativeCompilePrompt(handle, promptBuffer, bytes.size, out, needed.toLong(), len)
        val written = len.getLong(0).toInt()
        val result = ByteArray(written)
        out.get(result)
        return String(result, Charsets.UTF_8)
    }

    /** Composes an on-device generative-music track from a text prompt and
     * returns it as a mono 16-bit WAV. A non-zero seed varies the take; bars 0
     * uses the default length. Deterministic, no model and no network. */
    fun generateSong(
        prompt: String,
        sampleRate: Int = 48000,
        seed: Int = 0,
        bars: Int = 0,
    ): ByteArray {
        val bytes = prompt.toByteArray(Charsets.UTF_8)
        val promptBuffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1))
        promptBuffer.put(bytes)
        promptBuffer.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        Gosslens.nativeGenerateSong(handle, promptBuffer, bytes.size, sampleRate, seed, bars, probe, 0L, len)
        val needed = len.getLong(0).toInt()
        val out = ByteBuffer.allocateDirect(maxOf(needed, 1))
        Gosslens.nativeGenerateSong(handle, promptBuffer, bytes.size, sampleRate, seed, bars, out, needed.toLong(), len)
        val written = len.getLong(0).toInt()
        val result = ByteArray(written)
        out.get(result)
        return result
    }

    /** Scans a width*height 8-bit luminance frame for an EAN-13 / UPC-A barcode,
     * returning its 13 digits or null when no checksum-valid symbol is found.
     * Purely algorithmic and deterministic, no model. */
    fun scanBarcode(
        luminance: ByteArray,
        width: Int,
        height: Int,
    ): ByteArray? {
        val lumBuffer = ByteBuffer.allocateDirect(maxOf(luminance.size, 1))
        lumBuffer.put(luminance)
        lumBuffer.rewind()
        val out = ByteBuffer.allocateDirect(13)
        if (Gosslens.nativeScanBarcode(handle, lumBuffer, width, height, out) != 0) return null
        val result = ByteArray(13)
        out.get(result)
        return result
    }

    /** Scans a width*height 8-bit luminance frame for a QR code and returns its
     * decoded payload bytes, or null when no QR decodes. Reed-Solomon error
     * correction, algorithmic and deterministic, no model. */
    fun scanQR(
        luminance: ByteArray,
        width: Int,
        height: Int,
    ): ByteArray? {
        val lumBuffer = ByteBuffer.allocateDirect(maxOf(luminance.size, 1))
        lumBuffer.put(luminance)
        lumBuffer.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeScanQr(handle, lumBuffer, width, height, probe, 0L, len) != 0) return null
        val needed = len.getLong(0).toInt()
        val out = ByteBuffer.allocateDirect(maxOf(needed, 1))
        if (Gosslens.nativeScanQr(handle, lumBuffer, width, height, out, needed.toLong(), len) != 0) return null
        val written = len.getLong(0).toInt()
        val result = ByteArray(written)
        out.get(result)
        return result
    }

    /** Generates a QR code for a payload and renders it into a square 8-bit
     * luminance image (0 dark, 255 light); returns the pixels and the side
     * length. Algorithmic and deterministic, no model. */
    fun generateQR(
        payload: ByteArray,
        moduleScale: Int = 6,
        quietModules: Int = 4,
    ): Pair<ByteArray, Int>? {
        val payloadBuffer = ByteBuffer.allocateDirect(maxOf(payload.size, 1))
        payloadBuffer.put(payload)
        payloadBuffer.rewind()
        val dim = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeGenerateQr(handle, payloadBuffer, payload.size, moduleScale, quietModules, probe, 0L, dim) != 0) return null
        val side = dim.getInt(0)
        val out = ByteBuffer.allocateDirect(maxOf(side * side, 1))
        if (Gosslens.nativeGenerateQr(handle, payloadBuffer, payload.size, moduleScale, quietModules, out, (side * side).toLong(), dim) != 0) return null
        val result = ByteArray(side * side)
        out.get(result)
        return Pair(result, side)
    }

    /** One semantic-search hit: the archive index of a media item and its cosine
     * similarity to the query. */
    data class MediaHit(
        val index: Int,
        val score: Float,
    )

    /** Ranks a media archive by semantic similarity. [corpus] holds [count]
     * embedding vectors of length [dim] contiguously and [query] is one
     * dim-vector, all from your own embedding model; returns the top [k] hits by
     * cosine similarity. The engine owns the exact search; any embedder feeds it. */
    fun mediaSearch(
        corpus: FloatArray,
        count: Int,
        dim: Int,
        query: FloatArray,
        k: Int,
    ): List<MediaHit> {
        val corpusBuffer = ByteBuffer.allocateDirect(maxOf(corpus.size, 1) * 4).order(ByteOrder.nativeOrder())
        corpusBuffer.asFloatBuffer().put(corpus)
        val queryBuffer = ByteBuffer.allocateDirect(maxOf(query.size, 1) * 4).order(ByteOrder.nativeOrder())
        queryBuffer.asFloatBuffer().put(query)
        val indices = ByteBuffer.allocateDirect(maxOf(k, 1) * 4).order(ByteOrder.nativeOrder())
        val scores = ByteBuffer.allocateDirect(maxOf(k, 1) * 4).order(ByteOrder.nativeOrder())
        val written = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMediaSearch(handle, corpusBuffer, count, dim, queryBuffer, k, indices, scores, written) != 0) return emptyList()
        val n = written.getInt(0)
        return (0 until n).map { MediaHit(indices.getInt(it * 4), scores.getFloat(it * 4)) }
    }

    /** Seals a media blob for the on-device vault with ChaCha20-Poly1305 under a
     * 32-byte [key] and 12-byte [nonce], binding [aad]; returns ciphertext then
     * the 16-byte tag. Keep the key in the platform keystore. */
    fun sealMedia(
        key: ByteArray,
        nonce: ByteArray,
        plaintext: ByteArray,
        aad: ByteArray = ByteArray(0),
    ): ByteArray? {
        val keyBuffer = ByteBuffer.allocateDirect(maxOf(key.size, 1))
        keyBuffer.put(key)
        keyBuffer.rewind()
        val nonceBuffer = ByteBuffer.allocateDirect(maxOf(nonce.size, 1))
        nonceBuffer.put(nonce)
        nonceBuffer.rewind()
        val plainBuffer = ByteBuffer.allocateDirect(maxOf(plaintext.size, 1))
        plainBuffer.put(plaintext)
        plainBuffer.rewind()
        val aadBuffer = ByteBuffer.allocateDirect(maxOf(aad.size, 1))
        aadBuffer.put(aad)
        aadBuffer.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeSealMedia(keyBuffer, nonceBuffer, plainBuffer, plaintext.size, aadBuffer, aad.size, probe, 0L, len) != 0) return null
        val needed = len.getLong(0).toInt()
        val out = ByteBuffer.allocateDirect(maxOf(needed, 1))
        if (Gosslens.nativeSealMedia(keyBuffer, nonceBuffer, plainBuffer, plaintext.size, aadBuffer, aad.size, out, needed.toLong(), len) != 0) return null
        val result = ByteArray(len.getLong(0).toInt())
        out.get(result)
        return result
    }

    /** Opens a sealed vault blob back to plaintext under the same key, nonce and
     * aad. Returns null if authentication fails, so a tampered blob never
     * decodes. */
    fun openMedia(
        key: ByteArray,
        nonce: ByteArray,
        sealed: ByteArray,
        aad: ByteArray = ByteArray(0),
    ): ByteArray? {
        val keyBuffer = ByteBuffer.allocateDirect(maxOf(key.size, 1))
        keyBuffer.put(key)
        keyBuffer.rewind()
        val nonceBuffer = ByteBuffer.allocateDirect(maxOf(nonce.size, 1))
        nonceBuffer.put(nonce)
        nonceBuffer.rewind()
        val sealedBuffer = ByteBuffer.allocateDirect(maxOf(sealed.size, 1))
        sealedBuffer.put(sealed)
        sealedBuffer.rewind()
        val aadBuffer = ByteBuffer.allocateDirect(maxOf(aad.size, 1))
        aadBuffer.put(aad)
        aadBuffer.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeOpenMedia(keyBuffer, nonceBuffer, sealedBuffer, sealed.size, aadBuffer, aad.size, probe, 0L, len) != 0) return null
        val needed = len.getLong(0).toInt()
        val out = ByteBuffer.allocateDirect(maxOf(needed, 1))
        if (Gosslens.nativeOpenMedia(keyBuffer, nonceBuffer, sealedBuffer, sealed.size, aadBuffer, aad.size, out, needed.toLong(), len) != 0) return null
        val result = ByteArray(len.getLong(0).toInt())
        out.get(result)
        return result
    }

    /** Picks the best frame of a burst: [count] luminance frames of width*height
     * [frameStride] bytes apart, scored by sharpness blended with a per-frame
     * [openness] score weighted by [opennessWeight] in 0..1. Returns the winning
     * frame index for best-take fusion. */
    fun bestTake(
        frames: ByteArray,
        frameStride: Long,
        count: Int,
        width: Int,
        height: Int,
        openness: FloatArray,
        opennessWeight: Float,
    ): Int {
        val framesBuffer = ByteBuffer.allocateDirect(maxOf(frames.size, 1))
        framesBuffer.put(frames)
        framesBuffer.rewind()
        val opennessBuffer = ByteBuffer.allocateDirect(maxOf(openness.size, 1) * 4).order(ByteOrder.nativeOrder())
        opennessBuffer.asFloatBuffer().put(openness)
        val index = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeBestTake(handle, framesBuffer, frameStride, count, width, height, opennessBuffer, opennessWeight, index) != 0) return 0
        return index.getInt(0)
    }

    /** Fingerprints a reference recording and registers it under [trackId] in the
     * engine's on-device music catalog. Samples are interleaved f32. */
    fun addMusicReference(
        trackId: Int,
        samples: FloatArray,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): Boolean {
        val buf = ByteBuffer.allocateDirect(maxOf(samples.size, 1) * 4).order(ByteOrder.nativeOrder())
        buf.asFloatBuffer().put(samples)
        return Gosslens.nativeMusicAddReference(handle, trackId, buf, frameCount, sampleRate, channels) == 0
    }

    /** Empties the engine's music catalog. */
    fun clearMusicReferences() = Gosslens.nativeMusicClearReferences(handle)

    /** Fingerprints a captured snippet and matches it against the catalog,
     * returning the best track and its vote count, or null below [minVotes]. */
    fun identifyMusic(
        samples: FloatArray,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
        minVotes: Int = 5,
    ): MusicMatch? {
        val buf = ByteBuffer.allocateDirect(maxOf(samples.size, 1) * 4).order(ByteOrder.nativeOrder())
        buf.asFloatBuffer().put(samples)
        val out = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMusicIdentify(handle, buf, frameCount, sampleRate, channels, minVotes, out) != 0) return null
        val votes = out.getInt(4)
        return if (votes == 0) null else MusicMatch(out.getInt(0), votes)
    }

    /** The times, in seconds from the buffer's start, of every beat in a piece of
     * audio, from the same onset detector a lens's beat trigger rides. Samples are
     * interleaved f32, and a take cut to these meets its sound on the beat. */
    fun beatMap(
        samples: FloatArray,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): DoubleArray {
        val buf = ByteBuffer.allocateDirect(maxOf(samples.size, 1) * 4).order(ByteOrder.nativeOrder())
        buf.asFloatBuffer().put(samples)
        val countBuffer = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        val empty = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeBeatMap(handle, buf, frameCount, sampleRate, channels, empty, 0, countBuffer) != 0) return DoubleArray(0)
        val count = countBuffer.getInt(0)
        if (count <= 0) return DoubleArray(0)
        val times = ByteBuffer.allocateDirect(count * 8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeBeatMap(handle, buf, frameCount, sampleRate, channels, times, count, countBuffer) != 0) return DoubleArray(0)
        val out = DoubleArray(count)
        for (i in 0 until count) out[i] = times.getLong(i * 8) / 1_000_000.0
        return out
    }

    /** Starts recording the session's rendered frames, effects baked
     * in, into an MP4 at [path]. One recording per engine; every
     * rendered frame appends until [stopRecording].
     * [realtime] false is for an offline lane with no viewfinder: the composite goes straight
     * to the encoder rather than waiting on a display refresh nobody is watching. */
    fun startRecording(
        session: GossSession,
        path: String,
        width: Int = 0,
        height: Int = 0,
        bitrate: Int = 0,
        hevc: Boolean = false,
        realtime: Boolean = true,
    ): Boolean {
        val bytes = path.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size)
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeRecordingStart(handle, session.handle, buffer, bytes.size, width, height, bitrate, if (hevc) 1 else 0, if (realtime) 1 else 0) ==
            0
    }

    /** Stops the recording, flushing in-flight frames and finalizing
     * the file. */
    fun stopRecording(): Boolean = Gosslens.nativeRecordingStop(handle) == 0

    /**
     * Opens a clip as a source of frames for this session, returning its handle or
     * null. The engine decodes; this session decides when each frame lands, so the
     * graph is driven by the clip rather than the clip decorating a camera feed.
     */
    fun openClip(path: String): Int? {
        val bytes = path.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size)
        buffer.put(bytes)
        buffer.rewind()
        val clip = Gosslens.nativeOpenClip(handle, buffer, bytes.size)
        return if (clip < 0) null else clip
    }

    /** False at the end of the stream; loop by seeking rather than reopening. */
    fun clipSubmitFrame(
        clip: Int,
        timestampUs: Long = 0,
    ): Boolean = Gosslens.nativeClipSubmitFrame(handle, clip, timestampUs) == 0

    fun clipSeek(
        clip: Int,
        targetUs: Long,
    ): Boolean = Gosslens.nativeClipSeek(handle, clip, targetUs) == 0

    fun clipInfo(clip: Int): ClipInfo? {
        // Two u32, two i64, one u32, padded: the struct's own layout.
        val buf = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeClipInfo(handle, clip, buf) != 0) return null
        val w = buf.asIntBuffer()
        val q = buf.duplicate().order(ByteOrder.nativeOrder()).asLongBuffer()
        return ClipInfo(w.get(0), w.get(1), q.get(1), q.get(2), w.get(6) != 0)
    }

    fun closeClip(clip: Int): Boolean = Gosslens.nativeCloseClip(handle, clip) == 0

    /**
     * Every section this build writes, asked of the engine rather than written by
     * hand: a hand-written mask excluded the embedding section the day it landed.
     */
    fun selectAll(): Int = Gosslens.nativePerceptionSelectAll()

    /**
     * Turns on the text rail. A detector alone finds where the text is; pass a
     * recogniser and its dictionary to get strings back.
     */
    fun enableText(
        detector: ByteArray,
        recognizer: ByteArray = ByteArray(0),
        dictionary: ByteArray = ByteArray(0),
        detectSide: Int = 320,
    ): Boolean {
        val det = ByteBuffer.allocateDirect(detector.size).put(detector)
        val rec = if (recognizer.isEmpty()) null else ByteBuffer.allocateDirect(recognizer.size).put(recognizer)
        val dict = if (dictionary.isEmpty()) null else ByteBuffer.allocateDirect(dictionary.size).put(dictionary)
        return Gosslens.nativeEnableText(handle, det, detector.size, rec, recognizer.size, dict, dictionary.size, detectSide) == 0
    }

    fun disableText(): Boolean = Gosslens.nativeDisableText(handle) == 0

    /** Live count in the low word and refused in the high, from one crossing. */
    fun textCount(): Pair<Int, Int> {
        val packed = Gosslens.nativeTextCount(handle)
        return Pair((packed and 0xFFFFFFFFL).toInt(), (packed ushr 32).toInt())
    }

    /** Everything the frame says, each reading with its quadrilateral and string. */
    fun readings(): List<GossReading> {
        val (live, _) = textCount()
        if (live <= 0) return emptyList()
        val entry = ByteBuffer.allocateDirect(80).order(ByteOrder.LITTLE_ENDIAN)
        val out = ArrayList<GossReading>(live)
        for (index in 0 until live) {
            entry.clear()
            if (Gosslens.nativeTextAt(handle, index, entry) != 0) continue
            val quad = FloatArray(8) { entry.getFloat(it * 4) }
            val textLen = entry.getInt(60)
            var text = ""
            if (textLen > 0) {
                val buffer = ByteBuffer.allocateDirect(textLen)
                if (Gosslens.nativeTextString(handle, index, buffer, textLen) == textLen) {
                    val bytes = ByteArray(textLen)
                    buffer.get(bytes)
                    text = String(bytes)
                }
            }
            out.add(
                GossReading(
                    text = text,
                    quad = quad,
                    confidence = entry.getFloat(32),
                    origin = entry.getInt(36),
                    script = entry.getInt(40),
                    direction = entry.getInt(44),
                    trackId = entry.getInt(48),
                    line = entry.getInt(52),
                    paragraph = entry.getInt(56),
                ),
            )
        }
        return out
    }

    /** Opens the memory plane at a fixed embedding width under a caller-set bound. */
    fun memoryOpen(
        dim: Int,
        maxEntries: Int = 4096,
    ): Boolean = Gosslens.nativeMemoryOpen(handle, dim, maxEntries) == 0

    fun memoryClose(): Boolean = Gosslens.nativeMemoryClose(handle) == 0

    /**
     * The memory sealed under a host key. The nonce is yours: reusing one under the
     * same key breaks the cipher, and only you know what you have written.
     */
    fun memorySaveSealed(
        key: ByteArray,
        nonce: ByteArray,
    ): ByteArray {
        val keyBuffer = ByteBuffer.allocateDirect(key.size).put(key)
        val nonceBuffer = ByteBuffer.allocateDirect(nonce.size).put(nonce)
        val empty = ByteBuffer.allocateDirect(1)
        val needed = Gosslens.nativeMemorySaveSealed(handle, keyBuffer, nonceBuffer, empty, 0)
        if (needed <= 0) return ByteArray(0)
        val out = ByteBuffer.allocateDirect(needed)
        if (Gosslens.nativeMemorySaveSealed(handle, keyBuffer, nonceBuffer, out, needed) != needed) return ByteArray(0)
        val bytes = ByteArray(needed)
        out.get(bytes)
        return bytes
    }

    /** Reads a sealed memory back, refusing a wrong key or a changed byte. */
    fun memoryLoadSealed(
        key: ByteArray,
        bytes: ByteArray,
    ): Boolean {
        val keyBuffer = ByteBuffer.allocateDirect(key.size).put(key)
        val data = ByteBuffer.allocateDirect(bytes.size).put(bytes)
        return Gosslens.nativeMemoryLoadSealed(handle, keyBuffer, data, bytes.size) == 0
    }

    /** Remembers one embedding; the same id replaces rather than duplicating. */
    fun remember(
        id: Long,
        embedding: FloatArray,
    ): Boolean {
        val buffer = ByteBuffer.allocateDirect(embedding.size * 4).order(ByteOrder.LITTLE_ENDIAN)
        embedding.forEach { buffer.putFloat(it) }
        return Gosslens.nativeMemoryRemember(handle, id, buffer, embedding.size) == 0
    }

    fun forget(id: Long): Boolean = Gosslens.nativeMemoryForget(handle, id) == 0

    /** The nearest remembered embeddings, fewer than k on a smaller memory. */
    fun memorySearch(
        query: FloatArray,
        k: Int = 8,
    ): List<GossMemoryMatch> {
        val queryBuffer = ByteBuffer.allocateDirect(query.size * 4).order(ByteOrder.LITTLE_ENDIAN)
        query.forEach { queryBuffer.putFloat(it) }
        val out = ByteBuffer.allocateDirect(k * 12).order(ByteOrder.LITTLE_ENDIAN)
        val count = Gosslens.nativeMemorySearch(handle, queryBuffer, query.size, k, out)
        if (count <= 0) return emptyList()
        return (0 until count).map { GossMemoryMatch(out.getLong(it * 12), out.getFloat(it * 12 + 8)) }
    }

    /** What the memory holds, and what it costs. */
    fun memoryStats(): Pair<Int, Long> {
        val packed = Gosslens.nativeMemoryStats(handle)
        return Pair((packed and 0xFFFFFFFFL).toInt(), packed ushr 32)
    }

    /**
     * Narrows what this session answers. A read out of scope is dropped from the
     * record rather than failing; a verb out of scope is refused.
     */
    fun setScope(
        sections: Int,
        verbs: Int,
    ): Boolean = Gosslens.nativeSetScope(handle, sections, verbs) == 0

    fun scope(): Pair<Int, Int> {
        val packed = Gosslens.nativeScope(handle)
        return Pair((packed and 0xFFFFFFFFL).toInt(), (packed ushr 32).toInt())
    }

    /** Opens a screen as a source, after MediaProjection consent is granted. */
    fun openScreen(
        surfaceId: Long,
        scale: Float = 0f,
    ): Int = Gosslens.nativeOpenScreen(handle, surfaceId, scale)

    fun closeScreen(screen: Int): Boolean = Gosslens.nativeCloseScreen(handle, screen) == 0

    /** Submits the newest frame. False when the screen has not changed. */
    fun stepScreen(
        screen: Int,
        source: String = "",
    ): Boolean {
        val bytes = source.toByteArray()
        val buffer = if (bytes.isEmpty()) null else ByteBuffer.allocateDirect(bytes.size).put(bytes)
        return Gosslens.nativeStepScreen(handle, screen, buffer, bytes.size) == 0
    }

    /** Where a normalized point lands: logical points, backing pixels, desktop. */
    fun screenPoint(
        screen: Int,
        x: Float,
        y: Float,
    ): Triple<FloatArray, FloatArray, FloatArray>? {
        val out = ByteBuffer.allocateDirect(24).order(ByteOrder.LITTLE_ENDIAN)
        if (Gosslens.nativeScreenPoint(handle, screen, x, y, out) != 0) return null
        return Triple(
            floatArrayOf(out.getFloat(0), out.getFloat(4)),
            floatArrayOf(out.getFloat(8), out.getFloat(12)),
            floatArrayOf(out.getFloat(16), out.getFloat(20)),
        )
    }

    /**
     * One versioned record of what the engine currently sees, into the caller's
     * buffer. The bytes written, or the size needed when the buffer is short.
     */
    fun perceptionSnapshot(
        select: Int,
        out: ByteBuffer,
    ): Int = Gosslens.nativePerceptionSnapshot(handle, select, out, out.capacity())

    /** The same record as compact JSON. Same size-once contract. */
    fun perceptionJson(
        select: Int,
        out: ByteBuffer,
    ): Int = Gosslens.nativePerceptionJson(handle, select, out, out.capacity())

    /**
     * Adds or updates one annotation. The same id replaces rather than
     * duplicating, so moving one box every frame leaks no entry per frame.
     */
    fun annotate(a: Annotation): Boolean {
        val buf = ByteBuffer.allocateDirect(64).order(ByteOrder.nativeOrder())
        buf.putInt(0, a.id)
        buf.putInt(4, a.kind)
        buf.putInt(8, a.space)
        for (i in 0 until 4) buf.putFloat(12 + i * 4, a.rect.getOrElse(i) { 0f })
        buf.putInt(28, a.trackId)
        buf.putInt(32, a.colour)
        buf.putInt(36, a.z)
        buf.putFloat(40, a.opacity)
        buf.putInt(44, a.lifetimeKind)
        buf.putLong(48, a.lifetimeValue)
        buf.putInt(56, a.onLost)
        buf.putFloat(60, a.value)
        val bytes = a.text.toByteArray(Charsets.UTF_8)
        val textBuf = if (bytes.isEmpty()) null else ByteBuffer.allocateDirect(bytes.size).put(bytes).also { it.rewind() }
        return Gosslens.nativeAnnotate(handle, buf, textBuf, bytes.size) == 0
    }

    fun annotationRemove(id: Int): Boolean = Gosslens.nativeAnnotationRemove(handle, id) == 0

    fun annotationClear(): Boolean = Gosslens.nativeAnnotationClear(handle) == 0

    /** Live count, and how many adds the bound turned away. */
    fun annotationCount(): Pair<Int, Long> {
        val buf = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val n = Gosslens.nativeAnnotationCount(handle, buf)
        return Pair(if (n < 0) 0 else n, buf.getLong(0))
    }

    /** Installs the egress policy; false when the configuration is out of range. */
    fun egressConfigure(config: EgressConfig): Boolean {
        // Six u32, one u64, one u32, one u32, one f32, one i64 with alignment.
        val buf = ByteBuffer.allocateDirect(48).order(ByteOrder.nativeOrder())
        buf.putInt(0, config.targetLongEdge)
        buf.putInt(4, config.format)
        buf.putInt(8, config.quality)
        buf.putInt(12, config.maxFps)
        buf.putLong(16, config.maxBytesPerSecond)
        buf.putInt(24, config.source)
        buf.putInt(28, config.trigger)
        buf.putFloat(32, config.changeThreshold)
        buf.putLong(40, config.keyframeIntervalUs)
        return Gosslens.nativeEgressConfigure(handle, buf) == 0
    }

    fun egressRequest(): Boolean = Gosslens.nativeEgressRequest(handle) == 0

    /** Whether this frame is worth sending, and why. Null when nothing to score. */
    fun egressDecide(): EgressDecision? {
        val buf = ByteBuffer.allocateDirect(40).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeEgressDecide(handle, buf) != 0) return null
        return EgressDecision(
            buf.getInt(0) != 0,
            buf.getInt(4),
            buf.getFloat(8),
            buf.getLong(16),
            buf.getLong(24),
            buf.getLong(32),
        )
    }

    /**
     * Drains the ring and hands each event to a callback, returning what was
     * dropped. A caller using coroutines wraps this in a flow in one line; the SDK
     * takes no coroutines dependency of its own.
     */
    fun drainEvents(
        capacity: Int = 64,
        onEvent: (GossEvent) -> Unit,
    ): Long {
        val batch = pollEvents(capacity)
        for (event in batch.events) onEvent(event)
        return batch.dropped
    }

    /**
     * Drains the session's event ring in order. dropped says whether anything was
     * missed since the last drain, and is cleared by the read.
     */
    fun pollEvents(capacity: Int = 64): EventBatch {
        // kind u32 at 0, sequence u64 at 8, timestamp i64 at 16, a u32 at 24,
        // b u32 at 28, value f32 at 32; forty bytes with the tail padding.
        val stride = 40
        val buf = ByteBuffer.allocateDirect(capacity * stride).order(ByteOrder.nativeOrder())
        val droppedBuf = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val n = Gosslens.nativePollEvents(handle, buf, capacity, droppedBuf)
        if (n < 0) return EventBatch(emptyList(), 0)
        val out = ArrayList<GossEvent>(n)
        for (i in 0 until n) {
            val base = i * stride
            out.add(
                GossEvent(
                    buf.getInt(base),
                    buf.getLong(base + 8),
                    buf.getLong(base + 16),
                    buf.getInt(base + 24),
                    buf.getInt(base + 28),
                    buf.getFloat(base + 32),
                ),
            )
        }
        return EventBatch(out, droppedBuf.getLong(0))
    }

    /** Forward decodes; backward seeks and decodes. */
    fun clipStep(
        clip: Int,
        frames: Int,
    ): Boolean = Gosslens.nativeClipStep(handle, clip, frames) == 0

    /**
     * Holds the recording clock. Frames submitted while paused are not written and
     * the output has no gap, so a pause and resume pair is a clip boundary.
     */
    fun pauseRecording(): Boolean = Gosslens.nativeRecordingPause(handle) == 0

    fun resumeRecording(): Boolean = Gosslens.nativeRecordingResume(handle) == 0

    /** What the recording has done, or null when there is none. */
    fun recordingReport(): RecordingReport? {
        // Two i64, two u32, one i64, two u64, one u32, in declaration order.
        val buf = ByteBuffer.allocateDirect(48).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeRecordingReport(handle, buf) != 0) return null
        val q = buf.asLongBuffer()
        val w = buf.duplicate().order(ByteOrder.nativeOrder()).asIntBuffer()
        return RecordingReport(q.get(0), w.get(2), w.get(3), q.get(2), q.get(3), q.get(4), w.get(10) != 0)
    }

    /** Feeds interleaved f32 PCM into the session: the engine's level
     * and beat analysis drives audio triggers, and an active recording
     * muxes it where the backend supports audio. [samples] is a direct
     * float buffer. */
    fun submitAudio(
        session: GossSession,
        samples: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
        timestampUs: Long,
    ): Boolean = Gosslens.nativeSubmitAudio(session.handle, samples, frameCount, sampleRate, channels, timestampUs) == 0

    /** Renders like renderFrame and returns the composited output
     * encoded as PNG bytes, sized by a probe call first. Deterministic:
     * the same composited pixels, the same bytes. Null when the
     * renderer is unavailable. */
    fun capturePhoto(session: GossSession?): ByteArray? {
        val info = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        val probeStatus = Gosslens.nativeCapturePhoto(handle, session?.handle ?: 0L, probe, 0L, info)
        val needed = info.getLong(0)
        if (probeStatus == 0 && needed == 0L) return ByteArray(0)
        if (needed <= 0L) {
            android.util.Log.w("gosslens", "capture photo refused: status $probeStatus")
            return null
        }
        val data = ByteBuffer.allocateDirect(needed.toInt())
        if (Gosslens.nativeCapturePhoto(handle, session?.handle ?: 0L, data, needed, info) != 0) return null
        val encoded = ByteArray(info.getLong(0).toInt())
        data.get(encoded)
        return encoded
    }

    /** The composited frame in a WebRTC format (BGRA8 = 3 by default, NV12 = 0
     * for a hardware encoder), the supported per-frame output for a live
     * broadcast source. width and height are the render size; returns the
     * packed frame bytes, or null when the renderer is away. */
    fun captureLiveFrame(
        session: GossSession?,
        width: Int,
        height: Int,
        format: Int = 3,
    ): ByteArray? {
        if (width <= 0 || height <= 0) return null
        val pixels = width.toLong() * height
        val capacity = if (format == 0) pixels + pixels / 2 else pixels * 4
        if (capacity > Int.MAX_VALUE) return null
        val data = liveStage(capacity.toInt())
        if (Gosslens.nativeCaptureLiveFrame(handle, session?.handle ?: 0L, format, data, capacity, liveInfo) != 0) return null
        val frame = ByteArray(capacity.toInt())
        data.rewind()
        data.get(frame)
        return frame
    }

    /** Reads the composited frame into [into] without allocating - the
     * reuse sibling of captureLiveFrame for a per-frame broadcast loop.
     * Returns the byte count, or -1 when the renderer is away or [into]
     * is too short for the format at this size. */
    fun captureLiveFrame(
        session: GossSession?,
        width: Int,
        height: Int,
        into: ByteArray,
        format: Int = 3,
    ): Int {
        if (width <= 0 || height <= 0) return -1
        val pixels = width.toLong() * height
        val capacity = if (format == 0) pixels + pixels / 2 else pixels * 4
        if (capacity > Int.MAX_VALUE || into.size < capacity.toInt()) return -1
        val data = liveStage(capacity.toInt())
        if (Gosslens.nativeCaptureLiveFrame(handle, session?.handle ?: 0L, format, data, capacity, liveInfo) != 0) return -1
        data.rewind()
        data.get(into, 0, capacity.toInt())
        return capacity.toInt()
    }

    /** A high-resolution still: the composited frame at its own or a
     * requested resolution, encoded as PNG (0), JPEG (1) or HEIC (2).
     * colorSpace tags the gamut (0 sRGB, 1 P3, 2 Rec2020); bitDepth 16 is
     * the PNG high-bit-depth path. Null when the renderer/backend is away. */
    fun captureStill(
        session: GossSession?,
        width: Int = 0,
        height: Int = 0,
        supersample: Int = 0,
        format: Int = 0,
        quality: Int = 0,
        colorSpace: Int = 0,
        bitDepth: Int = 8,
    ): ByteArray? {
        val info = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        val probeStatus =
            Gosslens.nativeCaptureStill(
                handle,
                session?.handle ?: 0L,
                width,
                height,
                supersample,
                format,
                quality,
                colorSpace,
                bitDepth,
                probe,
                0L,
                info,
            )
        val needed = info.getLong(0)
        if (probeStatus == 0 && needed == 0L) return ByteArray(0)
        if (needed <= 0L) return null
        val data = ByteBuffer.allocateDirect(needed.toInt())
        if (Gosslens.nativeCaptureStill(handle, session?.handle ?: 0L, width, height, supersample, format, quality, colorSpace, bitDepth, data, needed, info) !=
            0
        ) {
            return null
        }
        val encoded = ByteArray(info.getLong(0).toInt())
        data.get(encoded)
        return encoded
    }

    /** Captures the composited frame as a platform photo (1 JPEG, 2 HEIC)
     * at [quality] percent, sized by a probe call first. Lossy and not
     * bit-stable across runs - the PNG [capturePhoto] stays the
     * deterministic surface. Null when the photo backend is away. */
    fun capturePhotoAs(
        session: GossSession?,
        format: Int,
        quality: Int = 0,
    ): ByteArray? {
        val info = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        val probeStatus = Gosslens.nativeCapturePhotoAs(handle, session?.handle ?: 0L, format, quality, probe, 0L, info)
        val needed = info.getLong(0)
        if (probeStatus == 0 && needed == 0L) return ByteArray(0)
        if (needed <= 0L) return null
        val data = ByteBuffer.allocateDirect(needed.toInt())
        if (Gosslens.nativeCapturePhotoAs(handle, session?.handle ?: 0L, format, quality, data, needed, info) != 0) return null
        val encoded = ByteArray(info.getLong(0).toInt())
        data.get(encoded)
        return encoded
    }

    /** Debug/test tooling only. Renders like renderFrame and reads the
     * composited output back as RGBA8, row 0 first, at the render size;
     * [width] and [height] must be at least the render surface. Null when
     * the renderer is unavailable. */
    fun captureFrame(
        session: GossSession?,
        width: Int,
        height: Int,
    ): ByteArray? {
        if (width <= 0 || height <= 0) return null
        val info = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val capacity = width * height * 4
        val data = ByteBuffer.allocateDirect(capacity)
        if (Gosslens.nativeCaptureFrame(handle, session?.handle ?: 0L, data, capacity.toLong(), info) != 0) return null
        val frame = ByteArray(capacity)
        data.get(frame)
        return frame
    }

    /** Renders the composited frame straight into a caller-supplied external
     * texture ([nativeHandle], a platform texture object) instead of reading
     * it back, zero-copy. False means the override is warming up (skip this
     * frame and retry) or the path is unavailable on this backend. */
    fun renderToLiveTexture(
        session: GossSession,
        nativeHandle: Long,
        width: Int,
        height: Int,
    ): Boolean = Gosslens.nativeRenderToLiveTexture(handle, session.handle, nativeHandle, width, height) == 0

    /** Releases the persistent wrap renderToLiveTexture keeps for one
     * external texture, when a publish surface retires before the engine
     * does. False for a handle with no live wrap. */
    fun releaseLiveTexture(nativeHandle: Long): Boolean = Gosslens.nativeReleaseLiveTexture(handle, nativeHandle) == 0

    // Idempotent like destroy() everywhere else - a second close() must
    // not hand the native side an already-freed handle. Disarming the
    // Cleaner runs the same disposer once; below API 33 there is no
    // registration, so free the handle directly.

    /**
     * A named composite source's NV12 frame straight from a platform buffer, so
     * a second camera or a screen never needs the RGBA copy.
     */
    fun submitSourceHardwareBuffer(
        name: String,
        buffer: android.hardware.HardwareBuffer,
        width: Int,
        height: Int,
        rotationDegrees: Int = 0,
        mirrored: Boolean = false,
        colorStandard: Int = Gosslens.COLOR_BT709,
        colorRange: Int = Gosslens.RANGE_VIDEO,
        timestampUs: Long,
    ): Boolean {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val buf = ByteBuffer.allocateDirect(bytes.size.coerceAtLeast(1)).order(ByteOrder.nativeOrder())
        buf.put(bytes)
        return Gosslens.nativeSubmitSourceHardwareBuffer(
            handle,
            buf,
            bytes.size,
            buffer,
            width,
            height,
            Gosslens.flagsFor(rotationDegrees, mirrored),
            colorStandard,
            colorRange,
            timestampUs,
        ) == 0
    }

    override fun close() {
        if (closed) return
        closed = true
        if (cleanable != null) NativeCleaner.disarm(cleanable) else Gosslens.nativeEngineDestroy(handle)
    }
}

/** One tracking result read back from the core. The buffer mirrors the
 * frozen C layout; parse() lifts the fields into Kotlin values without
 * allocating per frame. */
class GossFaceResult {
    internal val buffer: ByteBuffer =
        ByteBuffer.allocateDirect(Gosslens.FACE_RESULT_BYTES).order(java.nio.ByteOrder.nativeOrder())

    var frameSerial: Long = 0
        private set
    var timestampUs: Long = 0
        private set
    var presence: Float = 0f
        private set
    var landmarkCount: Int = 0
        private set

    /** x, y frame pixels and z, three floats per landmark. */
    val landmarks = FloatArray(Gosslens.FACE_LANDMARK_COUNT * 3)
    val blendshapes = FloatArray(Gosslens.FACE_BLENDSHAPE_COUNT)

    internal fun parse() {
        buffer.rewind()
        frameSerial = buffer.long
        timestampUs = buffer.long
        presence = buffer.float
        landmarkCount = buffer.int
        buffer.asFloatBuffer().let { floats ->
            floats.get(landmarks)
            floats.get(blendshapes)
        }
    }
}

/** The live signals one tick evaluates a lens's compiled triggers
 * against. The buffer mirrors the frozen goss_lens_signals layout
 * (booleans and a reserved byte, then the padding to the first double
 * at offset 8, then blendshapes at offset 24) - absolute puts, not
 * relative, so this doesn't depend on writing the padding by hand. */
class GossLensSignals {
    internal val buffer: ByteBuffer =
        ByteBuffer.allocateDirect(Gosslens.LENS_SIGNALS_BYTES).order(java.nio.ByteOrder.nativeOrder())

    /** blendshapes may be shorter than FACE_BLENDSHAPE_COUNT; the rest
     * reads as zero. Pass hasFace = false when no face is tracked -
     * every face-driven signal then reads false regardless of what
     * blendshapes holds. */
    fun set(
        hasFace: Boolean,
        handsPresent: Boolean,
        tap: Boolean,
        worldTrackingState: Double,
        audioLevel: Double,
        blendshapes: FloatArray,
    ) {
        buffer.put(0, if (hasFace) 1 else 0)
        buffer.put(1, if (handsPresent) 1 else 0)
        buffer.put(2, if (tap) 1 else 0)
        buffer.put(3, 0)
        buffer.putDouble(8, worldTrackingState)
        buffer.putDouble(16, audioLevel)
        val floats = buffer.duplicate().order(buffer.order()).asFloatBuffer()
        for (i in 0 until Gosslens.FACE_BLENDSHAPE_COUNT) {
            floats.put(6 + i, if (i < blendshapes.size) blendshapes[i] else 0f)
        }
    }
}

/** One reusable hand tracking readout. The buffer mirrors the frozen C
 * layout; parse() lifts the fields into flat per-hand arrays without
 * allocating per frame. handedness is the model's score that the hand
 * is a right hand; gestures hold GESTURE_* classes, NONE when the
 * enabled bundle carries no gesture models. */
class GossHandResult {
    internal val buffer: ByteBuffer =
        ByteBuffer.allocateDirect(Gosslens.HAND_RESULT_BYTES).order(java.nio.ByteOrder.nativeOrder())

    var frameSerial: Long = 0
        private set
    var timestampUs: Long = 0
        private set
    var handCount: Int = 0
        private set

    val presences = FloatArray(Gosslens.HAND_MAX)
    val handednesses = FloatArray(Gosslens.HAND_MAX)
    val gestures = IntArray(Gosslens.HAND_MAX)
    val gestureScores = FloatArray(Gosslens.HAND_MAX)

    /** Hand h's point p sits at (h * HAND_LANDMARK_COUNT + p) * 3. */
    val landmarks = FloatArray(Gosslens.HAND_MAX * Gosslens.HAND_LANDMARK_COUNT * 3)

    internal fun parse() {
        buffer.rewind()
        frameSerial = buffer.long
        timestampUs = buffer.long
        handCount = buffer.int
        buffer.int
        for (handAt in 0 until Gosslens.HAND_MAX) {
            presences[handAt] = buffer.float
            handednesses[handAt] = buffer.float
            gestures[handAt] = buffer.int
            gestureScores[handAt] = buffer.float
            val floats = buffer.asFloatBuffer()
            floats.get(landmarks, handAt * Gosslens.HAND_LANDMARK_COUNT * 3, Gosslens.HAND_LANDMARK_COUNT * 3)
            buffer.position(buffer.position() + Gosslens.HAND_LANDMARK_COUNT * 3 * 4)
        }
    }

    /** Writes the public arrays back into the frozen C layout, so an app's
     * own tracker fills presences, handednesses, gestures, and landmarks and
     * submits this result through submitHands. */
    fun pack(
        hands: Int,
        timestampUs: Long = 0L,
    ) {
        buffer.rewind()
        buffer.putLong(frameSerial)
        buffer.putLong(timestampUs)
        buffer.putInt(hands.coerceIn(0, Gosslens.HAND_MAX))
        buffer.putInt(0)
        for (handAt in 0 until Gosslens.HAND_MAX) {
            buffer.putFloat(presences[handAt])
            buffer.putFloat(handednesses[handAt])
            buffer.putInt(gestures[handAt])
            buffer.putFloat(gestureScores[handAt])
            val floats = buffer.asFloatBuffer()
            floats.put(landmarks, handAt * Gosslens.HAND_LANDMARK_COUNT * 3, Gosslens.HAND_LANDMARK_COUNT * 3)
            buffer.position(buffer.position() + Gosslens.HAND_LANDMARK_COUNT * 3 * 4)
        }
        buffer.rewind()
    }
}

/** One reusable pose tracking readout. The buffer mirrors the frozen C
 * layout; parse() lifts the fields into flat arrays without allocating
 * per frame. */
class GossPoseResult {
    internal val buffer: ByteBuffer =
        ByteBuffer.allocateDirect(Gosslens.POSE_RESULT_BYTES).order(java.nio.ByteOrder.nativeOrder())

    var frameSerial: Long = 0
        private set
    var timestampUs: Long = 0
        private set
    var presence: Float = 0f
        private set
    var landmarkCount: Int = 0
        private set

    /** x, y frame pixels and z, three floats per landmark. */
    val landmarks = FloatArray(Gosslens.POSE_LANDMARK_COUNT * 3)
    val visibilities = FloatArray(Gosslens.POSE_LANDMARK_COUNT)
    val presences = FloatArray(Gosslens.POSE_LANDMARK_COUNT)

    internal fun parse() {
        buffer.rewind()
        frameSerial = buffer.long
        timestampUs = buffer.long
        presence = buffer.float
        landmarkCount = buffer.int
        buffer.asFloatBuffer().let { floats ->
            floats.get(landmarks)
            floats.get(visibilities)
            floats.get(presences)
        }
    }
}

/** One reusable pet tracking readout: which animal, the detector's box, and
 * the 17-point animal skeleton with a score per point. The buffer mirrors the
 * frozen C layout; parse() lifts the fields without allocating per frame. */
class GossPetResult {
    internal val buffer: ByteBuffer =
        ByteBuffer.allocateDirect(Gosslens.PET_RESULT_BYTES).order(java.nio.ByteOrder.nativeOrder())

    var frameSerial: Long = 0
        private set
    var timestampUs: Long = 0
        private set
    var presence: Float = 0f
        private set
    var landmarkCount: Int = 0
        private set

    /** PET_NONE, PET_CAT or PET_DOG. */
    var kind: Int = 0
        private set

    /** x, y, width, height in frame pixels. */
    val box = FloatArray(4)

    /** x, y frame pixels and z, three floats per landmark. */
    val landmarks = FloatArray(Gosslens.PET_LANDMARK_COUNT * 3)
    val presences = FloatArray(Gosslens.PET_LANDMARK_COUNT)

    internal fun parse() {
        buffer.rewind()
        frameSerial = buffer.long
        timestampUs = buffer.long
        presence = buffer.float
        landmarkCount = buffer.int
        kind = buffer.int
        buffer.int
        buffer.asFloatBuffer().let { floats ->
            floats.get(box)
            floats.get(landmarks)
            floats.get(presences)
        }
    }
}

/** One reusable pet face readout: the face points in the scheme's order, the
 * crop they came from, and the mouth opening as [expression]. */
class GossPetFaceResult {
    internal val buffer: ByteBuffer =
        ByteBuffer.allocateDirect(Gosslens.PET_FACE_RESULT_BYTES).order(java.nio.ByteOrder.nativeOrder())

    var frameSerial: Long = 0
        private set
    var timestampUs: Long = 0
        private set
    var kind: Int = 0
        private set
    var pointCount: Int = 0
        private set
    var presence: Float = 0f
        private set
    var expression: Float = 0f
        private set
    val box = FloatArray(4)
    val points = FloatArray(Gosslens.PET_FACE_MAX_POINTS * 2)

    internal fun parse() {
        buffer.rewind()
        frameSerial = buffer.long
        timestampUs = buffer.long
        kind = buffer.int
        pointCount = buffer.int
        presence = buffer.float
        expression = buffer.float
        buffer.asFloatBuffer().let { floats ->
            floats.get(box)
            floats.get(points)
        }
    }
}

/** One tracked object: a persistent id, the detector class, its score and its
 * box as x, y, width, height in frame pixels. */
class GossObject(
    val id: Int,
    val classIndex: Int,
    val score: Float,
    val box: FloatArray,
) {
    /** The detector's label for the class. */
    val className: String
        get() {
            val buffer = ByteBuffer.allocateDirect(32)
            val n = Gosslens.nativeObjectClassName(classIndex, buffer, 32)
            val bytes = ByteArray(n)
            buffer.rewind()
            buffer.get(bytes)
            return String(bytes, Charsets.UTF_8)
        }
}

/** One reusable object tracking readout: the objects in frame this tick. The
 * buffer mirrors the frozen C layout. */
class GossObjectResult {
    internal val buffer: ByteBuffer =
        ByteBuffer.allocateDirect(Gosslens.OBJECT_RESULT_BYTES).order(java.nio.ByteOrder.nativeOrder())

    var frameSerial: Long = 0
        private set
    var timestampUs: Long = 0
        private set
    var objects: List<GossObject> = emptyList()
        private set

    internal fun parse() {
        buffer.rewind()
        frameSerial = buffer.long
        timestampUs = buffer.long
        val count = minOf(buffer.int, Gosslens.OBJECT_MAX)
        buffer.int
        val list = ArrayList<GossObject>(count)
        for (i in 0 until count) {
            val id = buffer.int
            val cls = buffer.int
            val score = buffer.float
            buffer.float
            val box = FloatArray(4) { buffer.float }
            list.add(GossObject(id, cls, score, box))
        }
        objects = list
    }
}

/** Per-preview runtime. Every call and the teardown dereference engine
 * state, so the session holds its engine strongly: the engine cannot be
 * collected while a session is live, which keeps nativeSessionDestroy
 * ordered before nativeEngineDestroy on the garbage-collected path. */
class GossSession private constructor(
    private val engine: GossEngine,
    internal val handle: Long,
) : AutoCloseable {
    private var closed = false

    /** Frees the native session if the wrapper is dropped without close();
     * only registered on API 33+, where Cleaner exists. */
    private val cleanable: Any? =
        if (Build.VERSION.SDK_INT >= 33) NativeCleaner.register(this, SessionDisposer(engine, handle)) else null

    /** Holds the engine wrapper: a pending cleaner action is a strong ref,
     * so the engine cannot be cleaned before this session's native side is
     * gone, ordering the GC path session-first like the explicit one. */
    private class SessionDisposer(
        @Suppress("unused") private val engine: GossEngine,
        private val handle: Long,
    ) : Runnable {
        override fun run() = Gosslens.nativeSessionDestroy(handle)
    }

    /** A per-session direct staging buffer the per-frame submit and readback
     * paths reuse instead of allocating a fresh direct buffer each call -
     * direct buffers are finalizer-reclaimed, the worst churn class on
     * Android. Grown to the largest frame, dropped with the session. */
    private var scratch: ByteBuffer = ByteBuffer.allocateDirect(0).order(ByteOrder.nativeOrder())

    private fun stage(bytes: Int): ByteBuffer {
        if (scratch.capacity() < bytes) {
            scratch = ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())
        }
        scratch.clear()
        scratch.limit(bytes)
        return scratch
    }

    companion object {
        /** What a report struct measures, checked against the engine's own layout. */
        internal const val ENGINE_REPORT_BYTES = 80
        internal const val SESSION_REPORT_BYTES = 88

        /** Null config means the core's own defaults, same as C's null. */
        fun create(
            engine: GossEngine,
            config: GossSessionConfig? = null,
        ): GossSession {
            val handle = Gosslens.nativeSessionCreate(engine.handle, config?.frameBudgetUs ?: -1)
            check(handle != 0L) { "session create failed" }
            return GossSession(engine, handle)
        }
    }

    fun submitFrameCopy(
        y: ByteBuffer,
        yStride: Int,
        uv: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        rotationDegrees: Int,
        mirrored: Boolean,
        colorStandard: Int = Gosslens.COLOR_BT709,
        colorRange: Int = Gosslens.RANGE_VIDEO,
        timestampUs: Long,
    ): Boolean =
        Gosslens.nativeSubmitFrameCopy(
            handle,
            y,
            yStride,
            uv,
            uvStride,
            width,
            height,
            Gosslens.flagsFor(rotationDegrees, mirrored),
            colorStandard,
            colorRange,
            timestampUs,
        ) == 0

    /** Zero-copy submission: up to three platform texture handles (an
     * AHardwareBuffer-backed image or a GL texture) as opaque pointer-sized
     * values in [planes]. The platform objects must outlive the next rendered
     * frame; [pixelFormat] is a PIXEL_* value. Prefer this over the copy paths. */
    fun submitFrame(
        planes: LongArray,
        width: Int,
        height: Int,
        rotationDegrees: Int,
        mirrored: Boolean,
        pixelFormat: Int = Gosslens.PIXEL_NV12,
        colorStandard: Int = Gosslens.COLOR_BT709,
        colorRange: Int = Gosslens.RANGE_VIDEO,
        timestampUs: Long,
    ): Boolean =
        Gosslens.nativeSubmitFrame(
            handle,
            if (planes.isNotEmpty()) planes[0] else 0L,
            if (planes.size > 1) planes[1] else 0L,
            if (planes.size > 2) planes[2] else 0L,
            planes.size,
            width,
            height,
            pixelFormat,
            Gosslens.flagsFor(rotationDegrees, mirrored),
            colorStandard,
            colorRange,
            timestampUs,
        ) == 0

    /** The CPU-copy path for a single interleaved BGRA8/RGBA8 plane - a
     * Bitmap or decoded video frame's own byte buffer, with no native GPU
     * handle behind it. [pixelFormat] is PIXEL_BGRA8 or PIXEL_RGBA8. */
    fun submitFrameRgbaCopy(
        rgba: ByteBuffer,
        stride: Int,
        width: Int,
        height: Int,
        pixelFormat: Int = Gosslens.PIXEL_RGBA8,
        rotationDegrees: Int = 0,
        mirrored: Boolean = false,
        timestampUs: Long = 0,
    ): Boolean =
        Gosslens.nativeSubmitFrameRgbaCopy(
            handle,
            rgba,
            stride,
            width,
            height,
            pixelFormat,
            Gosslens.flagsFor(rotationDegrees, mirrored),
            timestampUs,
        ) == 0

    /**
     * How a single-channel frame is painted and what its counts mean. A span of
     * zero reads the span per frame, which is what makes a narrow thermal scene
     * visible; a declared span holds one scale so two frames are comparable.
     */
    fun setMonoMapping(
        palette: Int = Gosslens.MONO_GREY,
        spanLow: Int = 0,
        spanHigh: Int = 0,
        kelvinPerCount: Float = 0f,
        kelvinAtZero: Float = 0f,
    ): Boolean =
        Gosslens.nativeSetMonoMapping(
            handle,
            palette,
            spanLow,
            spanHigh,
            kelvinPerCount,
            kelvinAtZero,
        ) == 0

    /**
     * What the last single-channel frame held, or null before one has been
     * submitted. The kelvin fields are set only where calibrated is true.
     */
    fun monoReading(): GossMonoReading? {
        val out =
            ByteBuffer
                .allocateDirect(Gosslens.MONO_READING_BYTES)
                .order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMonoReading(handle, out) != 0) return null
        out.rewind()
        return GossMonoReading(
            lowCounts = out.getInt(),
            highCounts = out.getInt(),
            meanCounts = out.getFloat(),
            lowKelvin = out.getFloat(),
            highKelvin = out.getFloat(),
            meanKelvin = out.getFloat(),
            hotX = out.getFloat(),
            hotY = out.getFloat(),
            coldX = out.getFloat(),
            coldY = out.getFloat(),
            calibrated = out.getInt() == 1,
            frames = out.getInt(),
        )
    }

    fun reportFrame(
        frameTimeUs: Int,
        thermal: Thermal,
    ): DegradeLevel = DegradeLevel.from(Gosslens.nativeReportFrame(handle, frameTimeUs, thermal.raw))

    private val frameCostBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(3 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** What this session's frames have cost, from the times reported: the
     * middle one, the worst, and how many went over its budget. */
    fun frameCost(): IntArray {
        if (Gosslens.nativeFrameCost(handle, frameCostBuffer) != 0) return intArrayOf(0, 0, 0)
        frameCostBuffer.rewind()
        return IntArray(3) { frameCostBuffer.getInt(it * 4) }
    }

    /**
     * Reports one finished frame with the device's thermal status read from
     * the given context, the call a frame loop wants. This is the ladder's only
     * clock; the engine has no way to reach the thermal API on its own.
     */
    fun reportFrame(
        frameTimeUs: Int,
        context: android.content.Context,
    ): DegradeLevel = reportFrame(frameTimeUs, Gosslens.platformThermal(context))

    fun degradeLevel(): DegradeLevel = DegradeLevel.from(Gosslens.nativeDegradeLevel(handle))

    fun enableFaceTracking(
        taskBundle: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnableFaceTracking(handle, taskBundle, taskBundle.remaining(), threads) == 0

    fun disableFaceTracking() = Gosslens.nativeDisableFaceTracking(handle)

    // Age assurance: a run over the tracked face that gates on quality, asks
    // for movements a picture cannot make, estimates age through a model and
    // answers pass, inconclusive or fail per threshold. Nothing about the face
    // outlives the run.

    /** Starts a run, replacing one in progress; it is fed from every tracked
     * frame or submitted face. [thresholds] are ages in years, [challenges]
     * ASSURANCE_CHALLENGE_* values asked for in order, and a zero margin takes
     * the attached model's own stated error. */
    fun beginAssurance(
        thresholds: FloatArray,
        challenges: IntArray = IntArray(0),
        marginYears: Float = 0f,
        window: Int = 8,
        minFaceFraction: Float = 0.12f,
        minSharpness: Float = 0.15f,
        challengeFrames: Int = 150,
        stillFrames: Int = 90,
        spoofFloor: Float = 0.5f,
        inferEvery: Int = 0,
        requirePassive: Boolean = false,
        minLiveScores: Int = 0,
        minEstimates: Int = 0,
        maxFrames: Int = 0,
        confidence: Float = 0.9f,
        subjectJump: Float = 0.5f,
    ): Boolean {
        val config = ByteBuffer.allocateDirect(Gosslens.ASSURANCE_CONFIG_BYTES).order(ByteOrder.nativeOrder())
        val keptThresholds = minOf(thresholds.size, 4)
        for (i in 0 until 4) config.putFloat(if (i < keptThresholds) thresholds[i] else 0f)
        config.putInt(keptThresholds)
        val asked = minOf(challenges.size, 4)
        for (i in 0 until 4) config.putInt(if (i < asked) challenges[i] else 0)
        config.putInt(asked)
        config.putFloat(marginYears)
        config.putInt(window)
        config.putFloat(minFaceFraction)
        config.putFloat(minSharpness)
        config.putInt(challengeFrames)
        config.putInt(stillFrames)
        config.putFloat(spoofFloor)
        config.putInt(inferEvery)
        config.putInt(if (requirePassive) 1 else 0)
        config.putInt(minLiveScores)
        config.putInt(minEstimates)
        config.putInt(maxFrames)
        config.putFloat(confidence)
        config.putFloat(subjectJump)
        config.rewind()
        return Gosslens.nativeAssuranceBegin(handle, config) == 0
    }

    /** Attaches a model to the run, ASSURANCE_MODEL_AGE or ASSURANCE_MODEL_LIVENESS;
     * TFLite or ONNX by its own bytes. Needs load_model in scope. */
    fun attachAssuranceModel(
        kind: Int,
        model: ByteBuffer,
        modelLen: Int,
        binding: GossAssuranceModel,
    ): Boolean {
        val raw = binding.toBuffer()
        return Gosslens.nativeAssuranceAttachModel(handle, kind, model, modelLen, raw) == 0
    }

    /** Where the run stands, for prompting the person; null without a run. */
    fun assuranceState(): GossAssuranceState? {
        val out = ByteBuffer.allocateDirect(Gosslens.ASSURANCE_STATE_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAssuranceState(handle, out) != 0) return null
        out.rewind()
        return GossAssuranceState(
            phase = out.getInt(),
            challenge = out.getInt(),
            challengeIndex = out.getInt(),
            quality = out.getInt(),
            frames = out.getInt(),
            faceFrames = out.getInt(),
            estimateCount = out.getInt(),
            liveness = out.getInt(),
            reason = out.getInt(),
        )
    }

    /** What the run has concluded so far; final once the phase is done. */
    fun assuranceResult(): GossAssuranceResult? {
        val out = ByteBuffer.allocateDirect(Gosslens.ASSURANCE_RESULT_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAssuranceResult(handle, out) != 0) return null
        out.rewind()
        val outcomes = IntArray(4) { out.getInt() }
        val thresholds = FloatArray(4) { out.getFloat() }
        val count = out.getInt()
        val hasEstimate = out.getInt() != 0
        val estimate = out.getFloat()
        val margin = out.getFloat()
        val liveness = out.getInt()
        val reason = out.getInt()
        val quality = out.getInt()
        val frames = out.getInt()
        val faceFrames = out.getInt()
        val estimateCount = out.getInt()
        val ageDigest = out.getLong()
        val liveDigest = out.getLong()
        val liveScores = out.getInt()
        val liveLow = out.getInt()
        val isFinal = out.getInt() != 0
        val probabilities = FloatArray(4) { out.getFloat() }
        val kept = count.coerceIn(0, 4)
        return GossAssuranceResult(
            outcomes = outcomes.copyOf(kept),
            thresholds = thresholds.copyOf(kept),
            estimateYears = if (hasEstimate) estimate else null,
            marginYears = margin,
            liveness = liveness,
            reason = reason,
            quality = quality,
            frames = frames,
            faceFrames = faceFrames,
            estimateCount = estimateCount,
            ageModelDigest = ageDigest,
            liveModelDigest = liveDigest,
            liveScores = liveScores,
            liveLow = liveLow,
            isFinal = isFinal,
            probabilities = probabilities.copyOf(kept),
        )
    }

    /** Starts a content-analysis run, replacing one in progress; needs the
     * classify verb in scope. */
    fun beginSafety(
        threshold: Float = 0.5f,
        enter: Int = 3,
        leave: Int = 8,
        decayOver: Int = 16,
    ): Boolean {
        val config = ByteBuffer.allocateDirect(Gosslens.SAFETY_CONFIG_BYTES).order(ByteOrder.nativeOrder())
        config
            .putFloat(threshold)
            .putInt(enter)
            .putInt(leave)
            .putInt(decayOver)
        config.rewind()
        return Gosslens.nativeSafetyBegin(handle, config) == 0
    }

    /** Feeds one analysis in. A category this build does not know, or a score
     * outside zero to one, is dropped rather than guessed at. */
    fun submitSafety(observations: List<GossSafetyObservation>): Boolean {
        val buffer =
            ByteBuffer
                .allocateDirect(Gosslens.SAFETY_OBSERVATION_BYTES * maxOf(observations.size, 1))
                .order(ByteOrder.nativeOrder())
        for (o in observations) {
            buffer.putInt(o.category).putFloat(o.score).putInt(o.calibration)
            buffer
                .putFloat(o.x)
                .putFloat(o.y)
                .putFloat(o.w)
                .putFloat(o.h)
            buffer.putInt(0)
            buffer.putLong(o.startUs).putLong(o.endUs).putLong(o.modelDigest)
        }
        buffer.rewind()
        return Gosslens.nativeSafetySubmit(handle, buffer, observations.size) == 0
    }

    /** What the run holds now, one entry per category it has seen. */
    fun safetyVerdicts(): List<GossSafetyVerdict> {
        val capacity = 64
        val buffer =
            ByteBuffer
                .allocateDirect(Gosslens.SAFETY_VERDICT_BYTES * capacity)
                .order(ByteOrder.nativeOrder())
        val kept = Gosslens.nativeSafetyVerdicts(handle, buffer, capacity)
        if (kept < 0) return emptyList()
        buffer.rewind()
        val out = ArrayList<GossSafetyVerdict>(kept)
        for (i in 0 until minOf(kept, capacity)) {
            val category = buffer.int
            val presence = buffer.int
            val readings = buffer.int
            val calibration = buffer.int
            val mean = buffer.float
            val peak = buffer.float
            val beganUs = buffer.long
            val lastUs = buffer.long
            val digest = buffer.long
            val mixed = buffer.int
            buffer.int
            out.add(GossSafetyVerdict(category, presence, readings, calibration, mean, peak, beganUs, lastUs, digest, mixed != 0))
        }
        return out
    }

    /** Attaches a visual classifier to the open run, replacing one already
     * there and starting the evidence again. The weights are the caller's and
     * so is the mapping from an output to a category. */
    fun attachSafetyModel(
        model: ByteArray,
        binding: GossSafetyModel,
    ): Boolean {
        val bytes = ByteBuffer.allocateDirect(model.size).order(ByteOrder.nativeOrder())
        bytes.put(model)
        bytes.rewind()
        return Gosslens.nativeSafetyAttachModel(handle, bytes, model.size, writeSafetyModel(binding)) == 0
    }

    /** One binding written for the native side, shared by every op that takes
     * one so a field offset lives in one place. */
    private fun writeSafetyModel(binding: GossSafetyModel): ByteBuffer {
        val b = ByteBuffer.allocateDirect(Gosslens.SAFETY_MODEL_BYTES).order(ByteOrder.nativeOrder())
        b.putInt(binding.inputSize).putInt(binding.inputRange)
        for (v in binding.inputMean) b.putFloat(v)
        for (v in binding.inputStd) b.putFloat(v)
        b.putInt(if (binding.bgr) 1 else 0).putInt(binding.threads)
        b.putInt(binding.tensor).putInt(binding.index).putInt(binding.outputs)
        b.putInt(binding.map).putInt(binding.calibration).putInt(binding.inferEvery)
        b.putFloat(binding.crop)
        for (i in 0 until Gosslens.SAFETY_MAX_OUTPUTS) {
            b.putInt(if (i < binding.category.size) binding.category[i] else 0)
        }
        b.rewind()
        return b
    }

    /** What the attached classifier publishes: how many output tensors it has,
     * and how many values the one the binding names holds. A caller wiring a
     * binding reads this rather than guessing where its scores are. */
    fun safetyOutputs(): Pair<Int, Int>? {
        val buffer = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSafetyOutputs(handle, buffer) != 0) return null
        buffer.rewind()
        val tensors = buffer.int
        buffer.int
        return Pair(tensors, buffer.long.toInt())
    }

    /** How much of the frame moved last time it was read, as tiles out of the
     * total, so a caller tells something moving in front of the camera from
     * the camera moving. */
    fun safetyMotion(): Pair<Int, Int>? {
        val buffer = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSafetyMotion(handle, buffer) != 0) return null
        buffer.rewind()
        return Pair(buffer.int, buffer.int)
    }

    /** What the cascade did not pay for: inferences skipped because the picture
     * was not worth reading, and because the scene had not changed since the
     * answer the run is still holding. */
    fun safetySkipped(): Pair<Int, Int>? {
        val buffer = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSafetySkipped(handle, buffer) != 0) return null
        buffer.rewind()
        return Pair(buffer.int, buffer.int)
    }

    /** Frames the run has read, and times the attached classifier answered. An
     * empty verdict list means a net that never ran or one that ran and found
     * nothing, and these tell those apart. */
    fun safetyProgress(): Pair<Int, Int>? {
        val buffer = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSafetyProgress(handle, buffer) != 0) return null
        buffer.rewind()
        return Pair(buffer.int, buffer.int)
    }

    /** Attaches a clip classifier: a net reading a run of frames rather than
     * one, so an activity that only exists over time can be read at all. */
    fun attachSafetyActivity(
        model: ByteArray,
        binding: GossSafetyActivityModel,
    ): Boolean {
        val bytes = ByteBuffer.allocateDirect(maxOf(model.size, 1)).order(ByteOrder.nativeOrder())
        bytes.put(model)
        bytes.rewind()
        val b = ByteBuffer.allocateDirect(Gosslens.SAFETY_ACTIVITY_MODEL_BYTES).order(ByteOrder.nativeOrder())
        b.putInt(binding.threads).putInt(binding.frames).putInt(binding.mapped)
        b.putInt(binding.map).putInt(binding.calibration).putInt(binding.inferEvery)
        b.putInt(binding.inputRange).putInt(if (binding.bgr) 1 else 0)
        b.putFloat(binding.crop)
        for (v in binding.inputMean) b.putFloat(v)
        for (v in binding.inputStd) b.putFloat(v)
        for (i in 0 until Gosslens.SAFETY_AUDIO_MAX_MAPPED) {
            val entry = binding.entries.getOrNull(i)
            b.putInt(entry?.index ?: 0).putInt(entry?.category ?: 0)
        }
        b.rewind()
        return Gosslens.nativeSafetyAttachActivity(handle, bytes, model.size, b) == 0
    }

    /** How much of the clip the net has seen. A clip classifier says nothing
     * until its window fills, so this is what tells a caller to wait. */
    fun safetyClipFilled(): Pair<Int, Int>? {
        val buffer = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSafetyClipFilled(handle, buffer) != 0) return null
        buffer.rewind()
        return Pair(buffer.int, buffer.int)
    }

    /** Attaches a sound-event net and declares which of its outputs mean which
     * categories. A net publishes hundreds of classes and a caller wants a
     * handful scattered across them, which is what a mapping names. */
    fun attachSafetyAudio(
        model: ByteArray,
        binding: GossSafetyAudioModel,
    ): Boolean {
        val bytes = ByteBuffer.allocateDirect(maxOf(model.size, 1)).order(ByteOrder.nativeOrder())
        bytes.put(model)
        bytes.rewind()
        val b = ByteBuffer.allocateDirect(Gosslens.SAFETY_AUDIO_MODEL_BYTES).order(ByteOrder.nativeOrder())
        b.putInt(binding.threads).putInt(binding.tensor).putInt(binding.mapped)
        b.putInt(binding.map).putInt(binding.calibration).putInt(0)
        for (i in 0 until Gosslens.SAFETY_AUDIO_MAX_MAPPED) {
            val entry = binding.entries.getOrNull(i)
            b.putInt(entry?.index ?: 0).putInt(entry?.category ?: 0)
        }
        b.rewind()
        return Gosslens.nativeSafetyAttachAudio(handle, bytes, model.size, b) == 0
    }

    /** Feeds one window of mono audio to that net. Sound arrives on its own
     * clock, so a window is submitted rather than taken from the camera. */
    fun submitSafetyAudio(
        samples: FloatArray,
        timestampUs: Long = 0,
    ): Boolean {
        val buffer = ByteBuffer.allocateDirect(maxOf(samples.size, 1) * 4).order(ByteOrder.nativeOrder())
        for (v in samples) buffer.putFloat(v)
        buffer.rewind()
        return Gosslens.nativeSafetySubmitAudio(handle, buffer, samples.size, timestampUs) == 0
    }

    /** Attaches the prompted rail: an image tower and the embedded sentence
     * table its answers are compared against. A table for a different prompt
     * set is refused rather than scored against the wrong sentences. */
    fun attachSafetyPrompts(
        model: ByteArray,
        table: ByteArray,
        binding: GossSafetyModel,
    ): Boolean {
        val modelBuffer = ByteBuffer.allocateDirect(maxOf(model.size, 1)).order(ByteOrder.nativeOrder())
        modelBuffer.put(model)
        modelBuffer.rewind()
        val tableBuffer = ByteBuffer.allocateDirect(maxOf(table.size, 1)).order(ByteOrder.nativeOrder())
        tableBuffer.put(table)
        tableBuffer.rewind()
        val b = writeSafetyModel(binding)
        return Gosslens.nativeSafetyAttachPrompts(handle, modelBuffer, model.size, tableBuffer, table.size, b) == 0
    }

    /** The whole SHA-256 of the classifier the run is using; null without one. */
    fun safetyModelDigest(): ByteArray? {
        val buffer = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSafetyModelDigest(handle, buffer) != 0) return null
        val out = ByteArray(32)
        buffer.rewind()
        buffer.get(out)
        return out
    }

    /** Replaces the run's whole reference set and the similarity a resemblance
     * must reach. An empty set turns matching off. A hit says two pictures look
     * alike and how closely, never that one is a copy of the other. */
    fun safetyReferences(
        references: List<GossSafetyReference>,
        threshold: Float = 0.9f,
    ): Boolean {
        val buffer =
            ByteBuffer
                .allocateDirect(Gosslens.SAFETY_REFERENCE_BYTES * maxOf(references.size, 1))
                .order(ByteOrder.nativeOrder())
        for (r in references) buffer.putLong(r.hash).putInt(r.id).putInt(0)
        buffer.rewind()
        return Gosslens.nativeSafetyReferences(handle, buffer, references.size, threshold) == 0
    }

    /** Declares what a transcript must clear before anything is read from it:
     * the recogniser's confidence, and the languages this deployment has
     * measured itself against. An empty list takes any tag, which is honest
     * and is not the same as having measured one. */
    fun requireTranscript(
        floor: Float = 0.9f,
        languages: List<String> = emptyList(),
    ): Boolean {
        if (languages.isEmpty()) {
            return Gosslens.nativeSafetyRequireTranscript(handle, floor, null, 0) == 0
        }
        val bytes = languages.joinToString(",").toByteArray()
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeSafetyRequireTranscript(handle, floor, buffer, bytes.size) == 0
    }

    /** Feeds what a recogniser heard. Below the floor nothing is read at all,
     * because acting on a misheard sentence is worse than not hearing it, and
     * what is read carries the recogniser's confidence in its score. False
     * when the floor turned the transcript away. */
    fun submitTranscript(
        said: String,
        confidence: Float,
        language: String = "",
        timestampUs: Long = 0,
    ): Boolean {
        val body = said.toByteArray()
        val tag = language.toByteArray()
        val bodyBuffer = ByteBuffer.allocateDirect(maxOf(body.size, 1)).order(ByteOrder.nativeOrder())
        bodyBuffer.put(body)
        bodyBuffer.rewind()
        val tagBuffer = ByteBuffer.allocateDirect(maxOf(tag.size, 1)).order(ByteOrder.nativeOrder())
        tagBuffer.put(tag)
        tagBuffer.rewind()
        return Gosslens.nativeSafetySubmitTranscript(handle, bodyBuffer, body.size, confidence, tagBuffer, tag.size, timestampUs) == 0
    }

    /** Feeds a translated transcript. The recogniser's guess and the
     * translator's compound, so the confidence acted on is their product and a
     * floor of nine tenths turns away a chain of two nine-tenths steps. */
    fun submitTranslation(
        translated: String,
        heardConfidence: Float,
        translationConfidence: Float,
        into: String = "",
        timestampUs: Long = 0,
    ): Boolean {
        val body = translated.toByteArray()
        val tag = into.toByteArray()
        val bodyBuffer = ByteBuffer.allocateDirect(maxOf(body.size, 1)).order(ByteOrder.nativeOrder())
        bodyBuffer.put(body)
        bodyBuffer.rewind()
        val tagBuffer = ByteBuffer.allocateDirect(maxOf(tag.size, 1)).order(ByteOrder.nativeOrder())
        tagBuffer.put(tag)
        tagBuffer.rewind()
        return Gosslens.nativeSafetySubmitTranslation(
            handle,
            bodyBuffer,
            body.size,
            heardConfidence,
            translationConfidence,
            tagBuffer,
            tag.size,
            timestampUs,
        ) == 0
    }

    /** Reads text with no camera and feeds the run what a pattern can honestly
     * say about it, every reading raw because a match is not a probability. */
    fun submitText(
        text: String,
        timestampUs: Long = 0,
    ): Boolean {
        val bytes = text.toByteArray()
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeSafetySubmitText(handle, buffer, bytes.size, timestampUs) == 0
    }

    /** Ends the run and frees what it held. */
    fun endSafety() {
        Gosslens.nativeSafetyEnd(handle)
    }

    /** Ends the run and frees everything it held, models included. */
    fun endAssurance() {
        Gosslens.nativeAssuranceEnd(handle)
    }

    /** The binding for the age model the engine pins, so the shipped model is
     * attached without retyping how it is read. */
    fun ageModelBinding(): GossAssuranceModel? {
        val out = ByteBuffer.allocateDirect(Gosslens.ASSURANCE_MODEL_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAssuranceAgeBinding(out) != 0) return null
        return GossAssuranceModel.fromBuffer(out)
    }

    /** The binding for the passive liveness model the engine pins. */
    fun livenessModelBinding(): GossAssuranceModel? {
        val out = ByteBuffer.allocateDirect(Gosslens.ASSURANCE_MODEL_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAssuranceLivenessBinding(out) != 0) return null
        return GossAssuranceModel.fromBuffer(out)
    }

    /** The whole SHA-256 of the model a run is using, so a record of a
     * decision names what produced it; null until one is attached. */
    fun assuranceModelDigest(kind: Int): ByteArray? {
        val out = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAssuranceModelDigest(handle, kind, out) != 0) return null
        out.rewind()
        val bytes = ByteArray(32)
        out.get(bytes)
        return bytes
    }

    /** Stands the hand tracking worker up from a hand landmarker or
     * gesture recognizer task bundle; up to two hands publish per frame,
     * with canned gestures scored when the bundle carries the models. */
    fun enableHandTracking(
        taskBundle: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnableHandTracking(handle, taskBundle, taskBundle.remaining(), threads) == 0

    fun disableHandTracking() = Gosslens.nativeDisableHandTracking(handle)

    /** Stands the pose tracking worker up from a pose landmarker task
     * bundle; one 33-point body publishes per frame. */
    fun enablePoseTracking(
        taskBundle: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnablePoseTracking(handle, taskBundle, taskBundle.remaining(), threads) == 0

    fun disablePoseTracking() = Gosslens.nativeDisablePoseTracking(handle)

    /** Upper-body pose mode: while enabled the tracked pose reports only the
     * upper body; the lower-body joints (knees down) read absent. */
    fun setPoseUpperBody(enabled: Boolean): Boolean = Gosslens.nativeSetPoseUpperBody(handle, if (enabled) 1 else 0) == 0

    /** Fills [result] with the newest pose tracking output; false until
     * the worker publishes its first result. */
    fun poseResult(result: GossPoseResult): Boolean {
        val status = Gosslens.nativePoseResult(handle, result.buffer)
        if (status != 0) return false
        result.parse()
        return true
    }

    /** Stands the pet tracking worker up from the two raw models fetch-models
     * installs: the object detector that finds a cat or dog and the animal
     * keypoint model that reads its crop; one 17-point pet publishes per frame. */
    fun enablePetTracking(
        detector: ByteBuffer,
        landmarks: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnablePetTracking(handle, detector, detector.remaining(), landmarks, landmarks.remaining(), threads) == 0

    fun disablePetTracking() = Gosslens.nativeDisablePetTracking(handle)

    /** Attaches the pet face stage to the running pet worker from the two raw
     * face landmark models fetch-models installs (dog, then cat). */
    fun enablePetFace(
        dog: ByteBuffer,
        cat: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnablePetFace(handle, dog, dog.remaining(), cat, cat.remaining(), threads) == 0

    fun disablePetFace() = Gosslens.nativeDisablePetFace(handle)

    /** Fills [result] with the newest pet face output; false until the face
     * stage publishes its first result. */
    fun petFaceResult(result: GossPetFaceResult): Boolean {
        val status = Gosslens.nativePetFaceResult(handle, result.buffer)
        if (status != 0) return false
        result.parse()
        return true
    }

    /** Stands the object tracking worker up from the raw object detector
     * fetch-models installs; the objects in frame publish per frame with
     * persistent ids. */
    fun enableObjectTracking(
        detector: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnableObjectTracking(handle, detector, detector.remaining(), threads) == 0

    fun disableObjectTracking() = Gosslens.nativeDisableObjectTracking(handle)

    /** Stands the clothing segmenter up from the raw model fetch-models
     * installs; the upper_body, lower_body and dress mask channels fill for
     * any lens that keys them. */
    fun enableClothingSegmentation(
        model: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnableClothingSegmentation(handle, model, model.remaining(), threads) == 0

    fun disableClothingSegmentation() = Gosslens.nativeDisableClothingSegmentation(handle)

    /** Fills [result] with the newest object tracking output; false until the
     * worker publishes its first result. */
    fun objectResult(result: GossObjectResult): Boolean {
        val status = Gosslens.nativeObjectResult(handle, result.buffer)
        if (status != 0) return false
        result.parse()
        return true
    }

    /** The upscaler for frames smaller than the output surface: UPSCALE_BILINEAR
     * (the default) or UPSCALE_SHARP, a Catmull-Rom resample with a
     * contrast-adaptive sharpen of [sharpness] (0..1) as the chain's last stage. */
    fun setUpscaler(
        mode: Int,
        sharpness: Float,
    ): Boolean = Gosslens.nativeSetUpscaler(handle, mode, sharpness) == 0

    /** Fills [result] with the newest pet tracking output; false until the
     * worker publishes its first result. */
    fun petResult(result: GossPetResult): Boolean {
        val status = Gosslens.nativePetResult(handle, result.buffer)
        if (status != 0) return false
        result.parse()
        return true
    }

    private val petJointBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(3 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** The tracked pet's named point (x, y in frame pixels, z zero), or null
     * with no tracked pet or an unknown joint. */
    fun petJoint(joint: Int): FloatArray? {
        if (Gosslens.nativePetJoint(handle, joint, petJointBuffer) != 0) return null
        petJointBuffer.rewind()
        return FloatArray(3) { petJointBuffer.getFloat(it * 4) }
    }

    private val facePoseBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(16 * 4).order(java.nio.ByteOrder.nativeOrder())

    private val faceRegionBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(3 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** Fills [matrix] with the column-major head transform - canonical
     * metric space into frame pixels; false until a face is tracked. */
    fun facePose(matrix: FloatArray): Boolean {
        require(matrix.size >= 16)
        if (Gosslens.nativeFacePose(handle, facePoseBuffer) != 0) return false
        facePoseBuffer.rewind()
        facePoseBuffer.asFloatBuffer().get(matrix, 0, 16)
        return true
    }

    /** The tracked point (x, y in frame pixels, z in the same scale) of a
     * named FACE_REGION_*, or null until a face is tracked. */
    fun faceRegion(region: Int): FloatArray? {
        if (Gosslens.nativeFaceRegion(handle, region, faceRegionBuffer) != 0) return null
        faceRegionBuffer.rewind()
        val out = FloatArray(3)
        faceRegionBuffer.asFloatBuffer().get(out, 0, 3)
        return out
    }

    /** The tracked point (x, y in frame pixels, z in the same scale) of a
     * named BODY_JOINT_*, or null until a body is tracked. */
    fun bodyJoint(joint: Int): FloatArray? {
        if (Gosslens.nativeBodyJoint(handle, joint, faceRegionBuffer) != 0) return null
        faceRegionBuffer.rewind()
        val out = FloatArray(3)
        faceRegionBuffer.asFloatBuffer().get(out, 0, 3)
        return out
    }

    /** The tracked point (x, y in frame pixels, z in the same scale) of a
     * named HAND_JOINT_* on the [handIndex]-th hand, or null until that hand
     * is tracked. */
    fun handJoint(
        joint: Int,
        handIndex: Int = 0,
    ): FloatArray? {
        if (Gosslens.nativeHandJoint(handle, handIndex, joint, faceRegionBuffer) != 0) return null
        faceRegionBuffer.rewind()
        val out = FloatArray(3)
        faceRegionBuffer.asFloatBuffer().get(out, 0, 3)
        return out
    }

    /** Fills [result] with the newest hand tracking output; false until
     * the worker publishes its first result. */
    fun handResult(result: GossHandResult): Boolean {
        val status = Gosslens.nativeHandResult(handle, result.buffer)
        if (status != 0) return false
        result.parse()
        return true
    }

    /** Feeds one NV12 frame to every enabled tracker. The engine turns it upright
     * by [rotationDegrees] before any model sees it, so results sit in the picture's
     * frame; [mirrored] names the front camera the same way submitFrame does. */
    fun trackFrame(
        y: ByteBuffer,
        yStride: Int,
        uv: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        colorStandard: Int = Gosslens.COLOR_BT709,
        colorRange: Int = Gosslens.RANGE_VIDEO,
        rotationDegrees: Int = 0,
        mirrored: Boolean = false,
        timestampUs: Long,
    ): Boolean =
        Gosslens.nativeTrackFrame(
            handle,
            y,
            yStride,
            uv,
            uvStride,
            width,
            height,
            colorStandard,
            colorRange,
            Gosslens.flagsFor(rotationDegrees, mirrored),
            timestampUs,
        ) == 0

    /** Runs each selfie-source splat.cloud once over one NV12 still, so a
     * photoreal avatar is generated from a photo and then held off the camera. */
    fun submitAvatarSource(
        y: ByteBuffer,
        yStride: Int,
        uv: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        colorStandard: Int = Gosslens.COLOR_BT709,
        colorRange: Int = Gosslens.RANGE_VIDEO,
        timestampUs: Long,
    ): Boolean =
        Gosslens.nativeSubmitAvatarSource(
            handle,
            y,
            yStride,
            uv,
            uvStride,
            width,
            height,
            colorStandard,
            colorRange,
            timestampUs,
        ) == 0

    /** The RGBA sibling of submitAvatarSource: runs each selfie-source splat
     * once over one width by height RGBA8 still, row major. */
    fun submitAvatarSourceRgba(
        rgba: ByteArray,
        width: Int,
        height: Int,
    ): Boolean {
        val buf = stage(rgba.size)
        buf.put(rgba)
        buf.rewind()
        return Gosslens.nativeSubmitAvatarSourceRgba(handle, buf, width, height) == 0
    }

    /** Feeds the platform's world understanding into the session: the camera
     * pose and projection state, tracked planes, anchors, and light estimate,
     * each a direct ByteBuffer laid out as the world ABI structs. Drives the
     * world.tracking_state trigger and world-anchored lens content. */
    fun submitWorld(
        stateBuffer: ByteBuffer,
        planesBuffer: ByteBuffer,
        planeCount: Int,
        anchorsBuffer: ByteBuffer,
        anchorCount: Int,
        lightBuffer: ByteBuffer,
    ): Boolean =
        Gosslens.nativeSubmitWorld(
            handle,
            stateBuffer,
            planesBuffer,
            planeCount,
            anchorsBuffer,
            anchorCount,
            lightBuffer,
        ) == 0

    /** What the last drawn frame did with the active lens: stages ready to draw, stages it
     * has, and whether the beauty bridge ran. Zero ready over a non-zero total is a lens the
     * engine activated and is drawing nothing of. */
    fun chainReport(): ChainReport {
        val out = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeChainReport(handle, out) != 0) return ChainReport(0, 0, false)
        return ChainReport(out.getInt(0), out.getInt(4), out.getInt(8) != 0)
    }

    /** The scan's reconstruction as gaussians, fourteen floats each: xyz, scale, a
     * rotation quaternion, opacity and rgb. This is what a client writes into a
     * moment file. */
    fun readReconstruction(): FloatArray {
        val countBuffer = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        val empty = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeReadReconstruction(handle, empty, 0, countBuffer) != 0) return FloatArray(0)
        val count = countBuffer.getInt(0)
        if (count <= 0) return FloatArray(0)
        val floats = count * 14
        val out = ByteBuffer.allocateDirect(floats * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeReadReconstruction(handle, out, count, countBuffer) != 0) return FloatArray(0)
        val result = FloatArray(floats)
        out.asFloatBuffer().get(result)
        return result
    }

    /** Puts a reconstruction back, replacing whatever the scan held, so a moment
     * captured on one client opens on another. */
    fun writeReconstruction(gaussians: FloatArray): Boolean {
        if (gaussians.isEmpty()) return Gosslens.nativeWriteReconstruction(handle, ByteBuffer.allocateDirect(1), 0) == 0
        val buf = ByteBuffer.allocateDirect(gaussians.size * 4).order(ByteOrder.nativeOrder())
        buf.asFloatBuffer().put(gaussians)
        return Gosslens.nativeWriteReconstruction(handle, buf, gaussians.size / 14) == 0
    }

    /** What the engine is doing now, as against what it was asked for. */
    data class EngineReport(
        val rendererBackend: Int,
        val zeroCopyImport: Boolean,
        val texturePoolCapacity: Int,
        val texturePoolLive: Int,
        val texturePoolPeak: Int,
        val texturePoolExhausted: Int,
        val stagingPoolCapacity: Int,
        val stagingPoolLive: Int,
        val stagingPoolPeak: Int,
        val stagingPoolExhausted: Int,
        val texturePoolBins: Int,
        val texturePoolBinsRefused: Int,
        val stagingPoolBins: Int,
        val bgfxLiveBytes: Long,
        val bgfxAllocCallsLastFrame: Long,
        val bgfxBytesLastFrame: Long,
    )

    /** This session's counters: work asked for against work done. */
    data class SessionReport(
        val framesSubmitted: Long,
        val framesRendered: Long,
        val degradeLevel: DegradeLevel,
        val degradeTransitions: Int,
        val faceAnalysis: Long,
        val handAnalysis: Long,
        val poseAnalysis: Long,
        val segmentationAnalysis: Long,
        val mlAnalysis: Long,
        val nodesDegraded: Int,
        val nodeReportsLost: Int,
        val scriptFaults: Int,
        /** A model rail's frame buffer growing mid-run; steady state is zero. */
        val mlPlanGrowths: Int,
        val mlPlanBytes: Long,
    )

    /** What a lens node is doing, as against what its manifest asked for. */
    enum class NodeState { READY, DEGRADED, FAILED }

    /** Why a node is not ready. */
    enum class NodeReason {
        NONE,
        OUT_OF_MEMORY,
        ASSET_MISSING,
        ASSET_MALFORMED,
        ASSET_TOO_LARGE,
        SHADER_MISSING,
        SHADER_LINK_FAILED,
        MODEL_REJECTED,
        MODEL_UNSUPPORTED,
        CAPABILITY_UNAVAILABLE,
        CONSTRAINT_FAILED,
    }

    /** One lens node that is not doing what its manifest asked. */
    data class NodeReport(
        val id: String,
        val nodeIndex: Int,
        val state: NodeState,
        val reason: NodeReason,
    )

    /** What this build's media backend declares it encodes. */
    fun mediaCapabilities(): MediaCapabilities? {
        // Eight u32 in declaration order.
        val buf = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMediaCapabilities(engine.handle, buf) != 0) return null
        val w = buf.asIntBuffer()
        return MediaCapabilities(w.get(0), w.get(1), w.get(2), w.get(3), w.get(4), w.get(5), w.get(6) != 0, w.get(7) != 0)
    }

    /** What the engine is doing now; every field is measured, not configured. */
    fun engineReport(): EngineReport? {
        // Thirteen u32, four padding bytes, then three u64: the struct's own layout.
        val buf = ByteBuffer.allocateDirect(ENGINE_REPORT_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeEngineReport(engine.handle, buf) != 0) return null
        val w = buf.asIntBuffer()
        val q =
            buf
                .duplicate()
                .order(ByteOrder.nativeOrder())
                .position(14 * 4)
                .let { (it as ByteBuffer).asLongBuffer() }
        return EngineReport(
            w.get(0),
            w.get(1) != 0,
            w.get(2),
            w.get(3),
            w.get(4),
            w.get(5),
            w.get(6),
            w.get(7),
            w.get(8),
            w.get(9),
            w.get(10),
            w.get(11),
            w.get(12),
            q.get(0),
            q.get(1),
            q.get(2),
        )
    }

    /** This session's counters. */
    fun sessionReport(): SessionReport? {
        // Two u64, two u32, five u64, four u32, one u64, in declaration order.
        val buf = ByteBuffer.allocateDirect(SESSION_REPORT_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSessionReport(handle, buf) != 0) return null
        val q = buf.asLongBuffer()
        val w = buf.duplicate().order(ByteOrder.nativeOrder()).asIntBuffer()
        return SessionReport(
            q.get(0),
            q.get(1),
            DegradeLevel.from(w.get(4)),
            w.get(5),
            q.get(3),
            q.get(4),
            q.get(5),
            q.get(6),
            q.get(7),
            w.get(16),
            w.get(17),
            w.get(18),
            w.get(19),
            q.get(10),
        )
    }

    /**
     * Every node of the active lens that is not ready, beside how many
     * diagnostics could not be recorded. An empty list with a non-zero lost
     * count is a lens that degraded unrecordably, not a lens that is fine.
     */
    fun nodeReports(): Pair<List<NodeReport>, Int> {
        // Two header words plus three per node, read in one crossing.
        val room = 2 + 3 * 64
        val buf = ByteBuffer.allocateDirect(room * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeNodeReports(handle, buf, room) != 0) return Pair(emptyList(), 0)
        val words = buf.asIntBuffer()
        val count = words.get(0)
        val lost = words.get(1)
        val kept = minOf(count, 64)
        val idBuf = ByteBuffer.allocateDirect(256)
        val lenBuf = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        val out = ArrayList<NodeReport>(kept)
        for (at in 0 until kept) {
            val nodeIndex = words.get(2 + at * 3)
            val state = words.get(3 + at * 3)
            val reason = words.get(4 + at * 3)
            var id = ""
            idBuf.clear()
            lenBuf.clear()
            if (Gosslens.nativeNodeReportId(handle, at, idBuf, idBuf.capacity(), lenBuf) == 0) {
                val len = lenBuf.asIntBuffer().get(0)
                if (len in 1..idBuf.capacity()) {
                    val bytes = ByteArray(len)
                    idBuf.position(0)
                    idBuf.get(bytes, 0, len)
                    id = String(bytes, Charsets.UTF_8)
                }
            }
            out.add(
                NodeReport(
                    id,
                    nodeIndex,
                    NodeState.entries.getOrElse(state) { NodeState.FAILED },
                    NodeReason.entries.getOrElse(reason) { NodeReason.NONE },
                ),
            )
        }
        return Pair(out, lost)
    }

    data class ChainReport(
        val ready: Int,
        val total: Int,
        val beauty: Boolean,
    )

    /** Submits a bare camera pose and projection, for a host driving a scan with no
     * platform world session behind it: a selfie scan on the front camera, where the
     * depth comes from a lens's own net rather than a sensor. Both matrices are
     * column-major, sixteen floats. */
    fun submitCameraPose(
        worldFromCamera: FloatArray,
        projection: FloatArray,
        timestampUs: Long,
    ): Boolean {
        if (worldFromCamera.size != 16 || projection.size != 16) return false
        // The world state as the ABI lays it out: tracking state, the two matrices, the stamp.
        val state = ByteBuffer.allocateDirect(4 + 64 + 64 + 8).order(ByteOrder.nativeOrder())
        state.putInt(2)
        for (v in worldFromCamera) state.putFloat(v)
        for (v in projection) state.putFloat(v)
        state.putLong(timestampUs)
        state.rewind()
        val light = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        light.putFloat(1000f)
        light.putFloat(6500f)
        light.rewind()
        val none = ByteBuffer.allocateDirect(1)
        return submitWorld(state, none, 0, none, 0, light)
    }

    /** Stands the segmentation worker up from a raw model - a selfie or hair
     * segmenter .tflite; [model] is a direct buffer of the model bytes. Once
     * enabled, trackFrame feeds it the same frame it feeds the trackers. */
    fun enableSegmentation(
        model: ByteBuffer,
        threads: Int,
    ): Boolean = Gosslens.nativeEnableSegmentation(handle, model, model.remaining(), threads) == 0

    fun disableSegmentation() = Gosslens.nativeDisableSegmentation(handle)

    /** Feeds a subject mask a host tracking module computed (MASK_SIDE squared
     * floats, row major) as the subject texture the blend and mask channels
     * sample; an empty array clears it. The producer path for an app that runs
     * its own segmentation instead of the in-engine worker. */
    fun setSegmentationMask(mask: FloatArray): Boolean {
        val buf = stage(mask.size * 4)
        buf.asFloatBuffer().put(mask)
        return Gosslens.nativeSetSegmentationMask(handle, buf, mask.size) == 0
    }

    /** The class channels the active lens samples, as a bitmask over the mask
     * channels (bit 0 person, bit 1 background, and so on). Upload exactly these
     * each frame with setSegmentationClassMask; zero wants only the subject. */
    fun segmentationChannels(): Int = Gosslens.nativeSegmentationChannels(handle)

    /** Uploads one class channel's mask (MASK_SIDE squared floats) as the texture
     * that channel's passes sample; channel 0 (person) rides setSegmentationMask,
     * so upload the classes after it. An empty array clears one channel. */
    fun setSegmentationClassMask(
        channel: Int,
        mask: FloatArray,
    ): Boolean {
        val buf = stage(mask.size * 4)
        buf.asFloatBuffer().put(mask)
        return Gosslens.nativeSetSegmentationClassMask(handle, channel, buf, mask.size) == 0
    }

    /** Allowlists a bring-your-own model by its 32-byte SHA-256 digest, so a net
     * whose digest is not listed is refused when a tracker or segmenter is
     * enabled. With none set, any model loads. Call before enabling the worker. */
    fun allowModelDigest(digest: ByteArray): Boolean {
        require(digest.size == 32) { "a model digest is 32 bytes" }
        val buf = ByteBuffer.allocateDirect(32).order(ByteOrder.nativeOrder())
        buf.put(digest)
        buf.rewind()
        return Gosslens.nativeAllowModelDigest(handle, buf) == 0
    }

    /** Clears the model allowlist; with none set, any model loads again. */
    fun clearModelAllowlist(): Boolean = Gosslens.nativeClearModelAllowlist(handle) == 0

    /** Feeds one frame's tracked face landmarks in directly (x, y in frame
     * pixels, z in the same scale, three floats per point); an empty array
     * clears them. The web-only path for the landmark-driven beauty effects;
     * UNSUPPORTED off web, where trackFrame feeds the same effects instead. */
    fun setFaceLandmarks(points: FloatArray): Boolean {
        if (points.isEmpty()) return Gosslens.nativeSetFaceLandmarks(handle, stage(4), 0) == 0
        val buf = stage(points.size * 4)
        buf.asFloatBuffer().put(points)
        buf.rewind()
        return Gosslens.nativeSetFaceLandmarks(handle, buf, points.size / 3) == 0
    }

    /** Stands the beauty chain up; [resourceDir] holds the effect engine's
     * shader and image assets on disk. */
    fun enableBeauty(resourceDir: String): Boolean {
        val bytes = resourceDir.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size + 1)
        buffer.put(bytes)
        buffer.put(0)
        buffer.rewind()
        return Gosslens.nativeEnableBeauty(handle, buffer, bytes.size) == 0
    }

    fun disableBeauty() = Gosslens.nativeDisableBeauty(handle)

    /** Effects in order: smooth 0, whiten 1, thin face 2, big eye 3,
     * lipstick 4, blush 5; values clamp to zero and one. */
    fun setBeauty(
        effect: Int,
        amount: Float,
    ): Boolean = Gosslens.nativeSetBeauty(handle, effect, amount) == 0

    fun setSmooth(amount: Float) = setBeauty(0, amount)

    fun setWhiten(amount: Float) = setBeauty(1, amount)

    fun setThinFace(amount: Float) = setBeauty(2, amount)

    fun setBigEye(amount: Float) = setBeauty(3, amount)

    fun setLipstick(amount: Float) = setBeauty(4, amount)

    fun setBlush(amount: Float) = setBeauty(5, amount)

    /** Web only; UNSUPPORTED on every other target, where whiten runs through
     * the native beauty engine. Uploads one of whiten's four lookup textures
     * (slot 0 gray, 1 origin, 2 skin, 3 custom); [rgba] is width by height
     * RGBA8. Whiten stays inert until all four slots are loaded. */
    fun setBeautyLut(
        slot: Int,
        rgba: ByteArray,
        width: Int,
        height: Int,
    ): Boolean {
        val buf = ByteBuffer.allocateDirect(rgba.size).order(ByteOrder.nativeOrder())
        buf.put(rgba)
        buf.rewind()
        return Gosslens.nativeSetBeautyLut(handle, slot, buf, width, height) == 0
    }

    /** Web only; UNSUPPORTED on every other target. Uploads lipstick's (4) or
     * blush's (5) own source image; [rgba] is width by height RGBA8. */
    fun setBeautyMakeupTexture(
        effect: Int,
        rgba: ByteArray,
        width: Int,
        height: Int,
    ): Boolean {
        val buf = ByteBuffer.allocateDirect(rgba.size).order(ByteOrder.nativeOrder())
        buf.put(rgba)
        buf.rewind()
        return Gosslens.nativeSetBeautyMakeupTexture(handle, effect, buf, width, height) == 0
    }

    fun beautifyFrame(
        rgbaIn: ByteBuffer,
        rgbaOut: ByteBuffer,
        width: Int,
        height: Int,
    ): Boolean = Gosslens.nativeBeautifyFrame(handle, rgbaIn, rgbaOut, width, height) == 0

    /** Fills [result] with the newest tracking output; false until the
     * worker publishes its first result. */
    fun faceResult(result: GossFaceResult): Boolean {
        val status = Gosslens.nativeFaceResult(handle, result.buffer)
        if (status != 0) return false
        result.parse()
        return true
    }

    /** Submits the faces tracked this frame for the multi-face path, so a
     * lens can instance effects across every face and the face-anchor render
     * fans out. An empty list clears the path back to the single internal
     * tracker; faces past FACE_MAX are ignored. */
    fun submitFaces(faces: List<GossFaceResult>): Boolean {
        if (faces.isEmpty()) return Gosslens.nativeSubmitFaces(handle, stage(1), 0) == 0
        val packed = stage(faces.size * Gosslens.FACE_RESULT_BYTES)
        for (f in faces) {
            f.buffer.rewind()
            packed.put(f.buffer)
        }
        packed.rewind()
        return Gosslens.nativeSubmitFaces(handle, packed, faces.size) == 0
    }

    /** The number of faces the last submitFaces kept, zero to FACE_MAX. */
    fun faceCount(): Int = Gosslens.nativeFaceCount(handle).coerceAtLeast(0)

    /** Fills [result] with the index-th submitted face; false once index
     * reaches faceCount, so a caller loops zero to faceCount. */
    fun faceResultAt(
        index: Int,
        result: GossFaceResult,
    ): Boolean {
        if (Gosslens.nativeFaceResultAt(handle, index, result.buffer) != 0) return false
        result.parse()
        return true
    }

    /** The stable track id of the index-th face, an integer that stays with the
     * same person across frames as the submission order shuffles, or null once
     * index reaches faceCount. */
    fun faceTrackId(index: Int): Int? {
        val id = Gosslens.nativeFaceTrackId(handle, index)
        return if (id < 0) null else id
    }

    /** Turns the active lens's voice transform off or back on without touching
     * anything it draws, so a person keeps their own voice while wearing a
     * character. The change crossfades, so a switch mid-word does not click. */
    fun setVoiceBypass(bypass: Boolean): Boolean = Gosslens.nativeSetVoiceBypass(handle, if (bypass) 1 else 0) == 0

    /** Whether the lens's voice is bypassed right now. */
    fun voiceBypassed(): Boolean = Gosslens.nativeVoiceBypassed(handle) == 1

    private val frameLookBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(2 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** How the submitted footage looks: sharpness 0 to 1 and the grain riding
     * on it. A composited scene is drawn to these. */
    fun frameLook(): FloatArray {
        if (Gosslens.nativeFrameLook(handle, frameLookBuffer) != 0) return floatArrayOf(0f, 0f)
        frameLookBuffer.rewind()
        return FloatArray(2) { frameLookBuffer.getFloat(it * 4) }
    }

    private val matteConfidenceBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(4).order(java.nio.ByteOrder.nativeOrder())

    /** How sure the subject matte a composite keys through is: the share of
     * its cells that are plainly in or plainly out. A matte the engine
     * learned reports the model's own certainty here. */
    fun matteConfidence(): Float {
        if (Gosslens.nativeMatteConfidence(handle, matteConfidenceBuffer) != 0) return 0f
        matteConfidenceBuffer.rewind()
        return matteConfidenceBuffer.getFloat(0)
    }

    private val frameToneBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(4 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** The average colour the submitted footage is, three floats, with how
     * much of the frame was neither crushed nor blown out as the fourth. */
    fun frameTone(): FloatArray {
        if (Gosslens.nativeFrameTone(handle, frameToneBuffer) != 0) return floatArrayOf(0f, 0f, 0f, 0f)
        frameToneBuffer.rewind()
        return FloatArray(4) { frameToneBuffer.getFloat(it * 4) }
    }

    /** How shallow the footage's own depth of field reads, zero where the
     * whole frame carries the same detail. */
    fun frameDepthOfField(): Float {
        if (Gosslens.nativeFrameDepthOfField(handle, frameLookBuffer) != 0) return 0f
        frameLookBuffer.rewind()
        return frameLookBuffer.getFloat(0)
    }

    private val visemeBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(16 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** How much of each mouth shape the audio is speaking, in the order
     * aa, ee, oo, ss, mm. */
    fun visemes(): FloatArray {
        val count = Gosslens.nativeVisemes(handle, visemeBuffer, 16)
        if (count <= 0) return FloatArray(0)
        visemeBuffer.rewind()
        return FloatArray(count) { visemeBuffer.getFloat(it * 4) }
    }

    private val identityBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(2 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** Where the face the active lens wears came from (0 none, 1 synthetic,
     * 2 original, 3 consented) and whether to disclose the change. */
    private val wornFitBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(2 * 4).order(java.nio.ByteOrder.nativeOrder())

    /** How long the body part a worn piece rides measures, with its sigma, or
     * null where the engine will not state a size from pixels alone. */
    private val wornSizeBuffer: ByteBuffer =
        ByteBuffer.allocateDirect(8).order(java.nio.ByteOrder.nativeOrder())

    /** How wide the real piece a node draws is, in millimetres, as the document
     * stated it, and whether that was taken off the product or is the nominal
     * figure for its kind. Zero where it states none. */
    fun wornSize(node: String): Pair<Float, Boolean> {
        val name = node.toByteArray(Charsets.UTF_8)
        val held = ByteBuffer.allocateDirect(name.size.coerceAtLeast(1)).order(java.nio.ByteOrder.nativeOrder())
        held.put(name)
        if (Gosslens.nativeWornSize(handle, held, name.size, wornSizeBuffer) != 0) return Pair(0f, false)
        wornSizeBuffer.rewind()
        return Pair(wornSizeBuffer.getFloat(0), wornSizeBuffer.getFloat(4) != 0f)
    }

    fun wornFit(joint: Int): FloatArray? {
        if (Gosslens.nativeWornFit(handle, joint, wornFitBuffer) != 1) return null
        wornFitBuffer.rewind()
        return FloatArray(2) { wornFitBuffer.getFloat(it * 4) }
    }

    /** How far across the person is at the chest (0), the waist (1) or the
     * hip (2), in metres, with its sigma. Null where it was not read. */
    fun bodyGirth(place: Int): FloatArray? {
        if (Gosslens.nativeBodyGirth(handle, place, wornFitBuffer) != 1) return null
        wornFitBuffer.rewind()
        return FloatArray(2) { wornFitBuffer.getFloat(it * 4) }
    }

    /** Which way the picture moved since the last frame and how much of it
     * moved rather than changed. Null where nothing moved. */
    fun cameraMotion(): FloatArray? {
        val out = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeCameraMotion(handle, out) != 1) return null
        return FloatArray(3) { out.getFloat(it * 4) }
    }

    /** Forgets everyone the session is tracking and keeps every model, so a
     * camera switch or a new clip starts from nobody. */
    fun resetTracking() {
        Gosslens.nativeResetTracking(handle)
    }

    /** The build the engine reads off the subject, in the order a lens states
     * its body sculpt. Null until all three bands are measured. */
    fun bodyBuild(): FloatArray? {
        val out = ByteBuffer.allocateDirect(Gosslens.BODY_SCULPT_COUNT * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeBodyBuild(handle, out) != 1) return null
        return FloatArray(Gosslens.BODY_SCULPT_COUNT) { out.getFloat(it * 4) }
    }

    /** Whether the body sculpt and the garments over it follow the measured
     * build rather than the one the lens states. */
    fun fitToMeasuredBody(on: Boolean): Boolean = Gosslens.nativeFitToMeasuredBody(handle, if (on) 1 else 0) == 0

    fun identityChange(): Pair<Int, Boolean> {
        if (Gosslens.nativeIdentityChange(handle, identityBuffer) != 0) return Pair(0, true)
        identityBuffer.rewind()
        return Pair(identityBuffer.getInt(0), identityBuffer.getInt(4) != 0)
    }

    /** Submits the bodies tracked this frame for the multi-person path, so a
     * lens can instance effects across every body. An empty list clears the
     * path; bodies past BODY_MAX are ignored. */
    fun submitBodies(bodies: List<GossPoseResult>): Boolean {
        if (bodies.isEmpty()) return Gosslens.nativeSubmitBodies(handle, stage(1), 0) == 0
        val packed = stage(bodies.size * Gosslens.POSE_RESULT_BYTES)
        for (b in bodies) {
            b.buffer.rewind()
            packed.put(b.buffer)
        }
        packed.rewind()
        return Gosslens.nativeSubmitBodies(handle, packed, bodies.size) == 0
    }

    /** Submits the hands tracked this frame from the app's own tracker (fill
     * a GossHandResult and pack() it), so hand signals, gestures, and joints
     * work with no built-in worker; the submitted hands win over the worker
     * while set. Null clears the path back to the built-in worker. */
    fun submitHands(hands: GossHandResult?): Boolean {
        if (hands == null) return Gosslens.nativeSubmitHands(handle, null) == 0
        return Gosslens.nativeSubmitHands(handle, hands.buffer) == 0
    }

    /** Hands the engine one bundle asset's bytes under its manifest name
     * ahead of a JSON activateLens, so a lens's models and label files load
     * from memory with no bundle directory. An empty array removes a
     * previously staged name; the engine keeps its own copy. */
    fun provideLensAsset(
        name: String,
        bytes: ByteArray,
    ): Boolean {
        val idBytes = name.toByteArray(Charsets.UTF_8)
        val idBuf = ByteBuffer.allocateDirect(maxOf(idBytes.size, 1))
        idBuf.put(idBytes)
        idBuf.rewind()
        val payload = ByteBuffer.allocateDirect(maxOf(bytes.size, 1))
        payload.put(bytes)
        payload.rewind()
        return Gosslens.nativeProvideLensAsset(handle, idBuf, idBytes.size, payload, bytes.size.toLong()) == 0
    }

    /** One ml.infer node's whole published output tensor, by the node's id
     * and tensor index, or null before the model's first publish or when the
     * node or tensor does not exist. A length probe sizes the buffer. */
    fun mlOutput(
        nodeId: String,
        tensor: Int = 0,
    ): FloatArray? {
        val idBytes = nodeId.toByteArray(Charsets.UTF_8)
        val idBuf = ByteBuffer.allocateDirect(maxOf(idBytes.size, 1))
        idBuf.put(idBytes)
        idBuf.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        Gosslens.nativeMlOutput(handle, idBuf, idBytes.size, tensor, probe, 0L, len)
        val needed = len.getLong(0).toInt()
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMlOutput(handle, idBuf, idBytes.size, tensor, out, needed.toLong(), len) != 0) return null
        val result = FloatArray(needed)
        out.asFloatBuffer().get(result)
        return result
    }

    /** One ml.infer node's mask-bound output resampled to the fixed
     * segmentation plane, or null when the node has no mask binding or the
     * model has not published yet. */
    fun mlMask(nodeId: String): FloatArray? {
        val idBytes = nodeId.toByteArray(Charsets.UTF_8)
        val idBuf = ByteBuffer.allocateDirect(maxOf(idBytes.size, 1))
        idBuf.put(idBytes)
        idBuf.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        Gosslens.nativeMlMask(handle, idBuf, idBytes.size, probe, 0L, len)
        val needed = len.getLong(0).toInt()
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMlMask(handle, idBuf, idBytes.size, out, needed.toLong(), len) != 0) return null
        val result = FloatArray(needed)
        out.asFloatBuffer().get(result)
        return result
    }

    /** Submits one frame's depth map from the host AR backend (ARCore Depth
     * API): width by height metres per pixel, row major, with the near and
     * far metres that bound it. An empty array clears it. Kept for depth
     * occlusion against the rendered content. */
    fun submitDepth(
        depth: FloatArray,
        width: Int,
        height: Int,
        near: Float,
        far: Float,
    ): Boolean {
        if (depth.isEmpty()) return Gosslens.nativeSubmitDepth(handle, stage(4), 0, 0, 0f, 0f) == 0
        val buf = stage(depth.size * 4)
        buf.asFloatBuffer().put(depth)
        buf.rewind()
        return Gosslens.nativeSubmitDepth(handle, buf, width, height, near, far) == 0
    }

    /** Submits the camera intrinsics an undistort.pass corrects for: the focal
     * lengths and principal point in pixels of the submitted frame, and the
     * radial distortion coefficients (k1, k2 read). An empty array or zero
     * focal length clears them, leaving an undistort.pass inert. */
    fun submitCameraIntrinsics(
        fx: Float,
        fy: Float,
        cx: Float,
        cy: Float,
        distortion: FloatArray,
    ): Boolean {
        if (distortion.isEmpty()) return Gosslens.nativeSubmitCameraIntrinsics(handle, 0f, 0f, 0f, 0f, stage(4), 0) == 0
        val buf = stage(distortion.size * 4)
        buf.asFloatBuffer().put(distortion)
        buf.rewind()
        return Gosslens.nativeSubmitCameraIntrinsics(handle, fx, fy, cx, cy, buf, distortion.size) == 0
    }

    /** Submits one device gravity sample with its timestamp in microseconds. A
     * rolling.pass reads the image-plane motion derived from consecutive samples
     * to correct rolling-shutter skew; feed one per frame from the IMU. A
     * near-zero vector clears the stream, leaving a rolling.pass inert. */
    fun submitOrientation(
        gravityX: Float,
        gravityY: Float,
        gravityZ: Float,
        timestampUs: Long,
    ): Boolean = Gosslens.nativeSubmitOrientation(handle, gravityX, gravityY, gravityZ, timestampUs) == 0

    /** Feeds a host info value keyed by name, the rail an info sticker reads: a
     * text.2d node with a matching content_source shows the latest value each
     * frame (a time, a place, a sensor reading). A null value clears the key. */
    fun setInfo(
        key: String,
        value: String?,
    ): Boolean {
        val keyBytes = key.toByteArray(Charsets.UTF_8)
        val keyBuffer = ByteBuffer.allocateDirect(maxOf(keyBytes.size, 1))
        keyBuffer.put(keyBytes)
        keyBuffer.rewind()
        if (value == null) return Gosslens.nativeSetInfo(handle, keyBuffer, keyBytes.size, null, 0) == 0
        val valueBytes = value.toByteArray(Charsets.UTF_8)
        val valueBuffer = ByteBuffer.allocateDirect(maxOf(valueBytes.size, 1))
        valueBuffer.put(valueBytes)
        valueBuffer.rewind()
        return Gosslens.nativeSetInfo(handle, keyBuffer, keyBytes.size, valueBuffer, valueBytes.size) == 0
    }

    /** Serializes the active lens's parameter state to a blob a connected lens
     * publishes so the cloud syncs it to peers, or null with no lens. */
    fun snapshotLensState(): ByteArray? {
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeSnapshotLensState(handle, probe, 0L, len) != 0) return null
        val needed = len.getLong(0).toInt()
        val out = ByteBuffer.allocateDirect(maxOf(needed, 1))
        if (Gosslens.nativeSnapshotLensState(handle, out, needed.toLong(), len) != 0) return null
        val written = len.getLong(0).toInt()
        val result = ByteArray(written)
        out.get(result)
        return result
    }

    /** Applies a peer's lens-state blob to the active lens, clamping each value
     * into its parameter so two runtimes on the same lens converge. */
    fun applyLensState(blob: ByteArray): Boolean {
        val blobBuffer = ByteBuffer.allocateDirect(maxOf(blob.size, 1))
        blobBuffer.put(blob)
        blobBuffer.rewind()
        return Gosslens.nativeApplyLensState(handle, blobBuffer, blob.size) == 0
    }

    /** The active lens's content-provenance manifest as JSON (producer, lens,
     * whether the frame is model-generated or edited, and the operations), for the
     * host to bind to a capture per C2PA. Null with no active lens. */
    fun captureProvenance(): String? {
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeCaptureProvenance(handle, probe, 0L, len) != 0) return null
        val needed = len.getLong(0).toInt()
        val out = ByteBuffer.allocateDirect(maxOf(needed, 1))
        if (Gosslens.nativeCaptureProvenance(handle, out, needed.toLong(), len) != 0) return null
        val written = len.getLong(0).toInt()
        val result = ByteArray(written)
        out.get(result)
        return String(result, Charsets.UTF_8)
    }

    /** Captures the current viewpoint (the last submitted world pose and depth)
     * into a guided scan, back-projecting the depth into a deterministic gaussian
     * reconstruction, and returns the scan's coverage. Null on failure. */
    fun captureView(): GossCaptureGuidance? {
        val buf = ByteBuffer.allocateDirect(24).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeCaptureView(handle, buf) != 0) return null
        return GossCaptureGuidance(
            covered = buf.getInt(0),
            total = buf.getInt(4),
            complete = buf.getInt(8) != 0,
            viewCount = buf.getInt(12),
            splatCount = buf.getInt(16),
            nextYaw = buf.getFloat(20),
        )
    }

    /** Clears a guided-capture scan: its covered targets, poses, and reconstruction. */
    fun resetCapture(): Boolean = Gosslens.nativeResetCapture(handle) == 0

    /** Enables or disables on-device dubbing: when on, a dub-bound audio.infer
     * node synthesizes its decoded caption or translation to speech and plays it
     * into the lens mixer. Off by default; a host turns it on for a voice-over. */
    fun setDubbing(enabled: Boolean): Boolean = Gosslens.nativeSetDubbing(handle, if (enabled) 1 else 0) == 0

    /** The latest caption an audio.infer node decoded, by the node's id, or null
     * when that node has no caption binding or nothing decoded yet. On-device ASR
     * the app can draw as a live subtitle. A length probe sizes the buffer. */
    fun captionText(nodeId: String): String? {
        val idBytes = nodeId.toByteArray(Charsets.UTF_8)
        val idBuf = ByteBuffer.allocateDirect(maxOf(idBytes.size, 1))
        idBuf.put(idBytes)
        idBuf.rewind()
        val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val probe = ByteBuffer.allocateDirect(1)
        if (Gosslens.nativeCaptionText(handle, idBuf, idBytes.size, probe, 0L, len) != 0) return null
        val needed = len.getLong(0).toInt()
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed)
        if (Gosslens.nativeCaptionText(handle, idBuf, idBytes.size, out, needed.toLong(), len) != 0) return null
        val written = len.getLong(0).toInt()
        val result = ByteArray(written)
        out.get(result)
        return String(result, Charsets.UTF_8)
    }

    /** One diarized caption segment: the times it spanned, the speaker who spoke
     * it, and its text. */
    data class CaptionSegment(
        val startUs: Long,
        val endUs: Long,
        val speaker: Int,
        val text: String,
    )

    /** The recent diarized caption segment at [index] (0 the newest), or null when
     * the index is past the segments held: a speaker-tagged transcript the app can
     * draw as diarized subtitles. */
    fun captionSegment(index: Int): CaptionSegment? {
        val seg = ByteBuffer.allocateDirect(24).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeCaptionSegment(handle, index, seg) != 0) return null
        val startUs = seg.getLong(0)
        val endUs = seg.getLong(8)
        val speaker = seg.getInt(16)
        val textLen = seg.getInt(20)
        var text = ""
        if (textLen > 0) {
            val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
            val out = ByteBuffer.allocateDirect(textLen)
            if (Gosslens.nativeCaptionSegmentText(handle, index, out, textLen.toLong(), len) == 0) {
                val written = len.getLong(0).toInt()
                val bytes = ByteArray(written)
                out.get(bytes)
                text = String(bytes, Charsets.UTF_8)
            }
        }
        return CaptionSegment(startUs, endUs, speaker, text)
    }

    /** Segments a host-provided still image through the running segmenter:
     * rgba is width by height RGBA8 pixels, row major. The mask reaches the
     * active lens the way a camera frame's would. */
    fun submitSegmentationImage(
        rgba: ByteArray,
        width: Int,
        height: Int,
    ): Boolean {
        val buf = stage(rgba.size)
        buf.put(rgba)
        buf.rewind()
        return Gosslens.nativeSubmitSegmentationImage(handle, buf, width, height) == 0
    }

    /** Submits one exposure of an HDR bracket, fed only to bracket-source
     * temporal.fuse nodes; the fusion publishes once the ring holds a full
     * bracket. y and uv are direct NV12 plane buffers, as submitFrameCopy takes. */
    fun submitFrameBracket(
        y: ByteBuffer,
        yStride: Int,
        uv: ByteBuffer,
        uvStride: Int,
        width: Int,
        height: Int,
        colorStandard: Int = Gosslens.COLOR_BT709,
        colorRange: Int = Gosslens.RANGE_VIDEO,
    ): Boolean =
        Gosslens.nativeSubmitFrameBracket(
            handle,
            y,
            yStride,
            uv,
            uvStride,
            width,
            height,
            colorStandard,
            colorRange,
            0L,
        ) == 0

    /** Submits one RGBA exposure of an HDR bracket (width by height RGBA8, row
     * major), converted to NV12 and fed to bracket-source temporal.fuse nodes. */
    fun submitFrameBracketRgba(
        rgba: ByteArray,
        width: Int,
        height: Int,
    ): Boolean {
        val buf = stage(rgba.size)
        buf.put(rgba)
        buf.rewind()
        return Gosslens.nativeSubmitFrameBracketRgba(handle, buf, width, height) == 0
    }

    /** Samples a reference photo's makeup color per face part, so a tint.pass
     * with a reference source paints the live face in that color. rgba is
     * width by height RGBA8; landmarks is the reference face's 478 x, y, z
     * points. An empty landmarks array clears the reference. */
    fun setMakeupReference(
        rgba: ByteArray,
        width: Int,
        height: Int,
        landmarks: FloatArray,
    ): Boolean {
        if (landmarks.isEmpty()) return Gosslens.nativeSetMakeupReference(handle, ByteBuffer.allocateDirect(4), 0, 0, ByteBuffer.allocateDirect(4), 0) == 0
        val rbuf = ByteBuffer.allocateDirect(rgba.size).order(ByteOrder.nativeOrder())
        rbuf.put(rgba)
        rbuf.rewind()
        val lbuf = ByteBuffer.allocateDirect(landmarks.size * 4).order(ByteOrder.nativeOrder())
        lbuf.asFloatBuffer().put(landmarks)
        lbuf.rewind()
        return Gosslens.nativeSetMakeupReference(handle, rbuf, width, height, lbuf, landmarks.size / 3) == 0
    }

    /** The number of bodies the last submitBodies kept, zero to BODY_MAX. */
    fun bodyCount(): Int = Gosslens.nativeBodyCount(handle).coerceAtLeast(0)

    /** Fills [result] with the index-th submitted body; false once index
     * reaches bodyCount, so a caller loops zero to bodyCount. */
    fun bodyResultAt(
        index: Int,
        result: GossPoseResult,
    ): Boolean {
        if (Gosslens.nativeBodyResultAt(handle, index, result.buffer) != 0) return false
        result.parse()
        return true
    }

    /**
     * Replaces any active lens with the one manifestJson describes, splicing its
     * nodes into the session graph. False when it did not activate, and when it
     * is live with a node the manifest did not mark optional that could not do
     * what it asked; nodeReports says which node and why.
     */
    fun activateLens(manifestJson: ByteArray): Boolean {
        val buffer = ByteBuffer.allocateDirect(manifestJson.size)
        buffer.put(manifestJson)
        buffer.rewind()
        return Gosslens.nativeActivateLens(handle, buffer, manifestJson.size) == 0
    }

    /** Activates a lens from an on-disk .glens bundle directory. */
    fun activateLensFromDirectory(bundlePath: String): Boolean {
        val bytes = bundlePath.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size)
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeActivateLensFromDirectory(handle, buffer, bytes.size) == 0
    }

    fun deactivateLens() = Gosslens.nativeDeactivateLens(handle)

    /** Advances the active lens by [dtUs] of real time and applies
     * whatever effect values its triggers/ramps changed to the beauty
     * chain, if one is enabled. False with no active lens. */
    fun tickLens(
        dtUs: Int,
        signals: GossLensSignals,
    ): Boolean = Gosslens.nativeTickLens(handle, dtUs, signals.buffer) == 0

    /** Reads a live parameter of the active lens by name, including whatever
     * a script node last wrote. Null with no active lens or no such name. */
    fun parameterValue(name: String): Float? {
        val nameBytes = name.toByteArray(Charsets.UTF_8)
        val nameBuf =
            ByteBuffer.allocateDirect(nameBytes.size).apply {
                put(nameBytes)
                rewind()
            }
        val outBuf = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        return if (Gosslens.nativeParameterValue(handle, nameBuf, nameBytes.size, outBuf) == 0) outBuf.getFloat(0) else null
    }

    /** Writes a live parameter of the active lens by name, clamped into the range
     * the manifest declares: what a strength or amount dial calls as it moves. */
    fun setParameter(
        name: String,
        value: Float,
    ): Boolean {
        val nameBytes = name.toByteArray(Charsets.UTF_8)
        val nameBuf =
            ByteBuffer.allocateDirect(nameBytes.size).apply {
                put(nameBytes)
                rewind()
            }
        return Gosslens.nativeSetParameter(handle, nameBuf, nameBytes.size, value) == 0
    }

    /** What the lens worn now needs of its host before it can draw, as the
     * GOSS_LENS_WANTS_* bits; null with no lens on, which is not the same as a
     * lens that needs nothing. */
    fun lensRequirements(): Int? {
        val outBuf = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        return if (Gosslens.nativeLensRequirements(handle, outBuf) == 0) outBuf.getInt(0) else null
    }

    /** Raycasts a normalized screen point (0..1, origin top-left) against the
     * tracked ground plane, returning the world hit position as [x, y, z], or
     * null until world tracking is live and the ray meets the plane. A
     * tap-to-place lens polls this and drops an anchor at the hit. */
    fun hitTest(
        screenX: Float,
        screenY: Float,
    ): FloatArray? {
        val outBuf = ByteBuffer.allocateDirect(3 * 4).order(ByteOrder.nativeOrder())
        return if (Gosslens.nativeHitTest(handle, screenX, screenY, outBuf) == 0) {
            floatArrayOf(outBuf.getFloat(0), outBuf.getFloat(4), outBuf.getFloat(8))
        } else {
            null
        }
    }

    /** One world-mesh raycast hit: the world-space [point] and the ray
     * [distance] to it. */
    data class WorldMeshHit(
        val point: FloatArray,
        val distance: Float,
    )

    /** Submits the device's pre-scanned world mesh (scene reconstruction, a VPS
     * scan) in world space: [vertices] are xyz triples and [indices] name three
     * vertices per triangle. Passing empty arrays clears the stored mesh. */
    fun submitWorldMesh(
        vertices: FloatArray,
        indices: IntArray,
    ) {
        val vBuf = ByteBuffer.allocateDirect(maxOf(vertices.size, 1) * 4).order(ByteOrder.nativeOrder())
        vBuf.asFloatBuffer().put(vertices)
        val iBuf = ByteBuffer.allocateDirect(maxOf(indices.size, 1) * 4).order(ByteOrder.nativeOrder())
        iBuf.asIntBuffer().put(indices)
        Gosslens.nativeSubmitWorldMesh(handle, vBuf, vertices.size / 3, iBuf, indices.size)
    }

    /** Casts a world-space ray against the submitted world mesh, returning the
     * nearest surface hit and its ray distance, or null when no mesh is
     * submitted or the ray misses. A tap-to-place lens anchors content there. */
    fun raycastWorldMesh(
        origin: FloatArray,
        direction: FloatArray,
    ): WorldMeshHit? {
        val oBuf = ByteBuffer.allocateDirect(3 * 4).order(ByteOrder.nativeOrder())
        oBuf.asFloatBuffer().put(origin)
        val dBuf = ByteBuffer.allocateDirect(3 * 4).order(ByteOrder.nativeOrder())
        dBuf.asFloatBuffer().put(direction)
        val pBuf = ByteBuffer.allocateDirect(3 * 4).order(ByteOrder.nativeOrder())
        val distBuf = ByteBuffer.allocateDirect(4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeRaycastWorldMesh(handle, oBuf, dBuf, pBuf, distBuf) != 0) return null
        return WorldMeshHit(floatArrayOf(pBuf.getFloat(0), pBuf.getFloat(4), pBuf.getFloat(8)), distBuf.getFloat(0))
    }

    /** What a scope may carry. Reading is covered by the snapshot sections; these
     * are the things that change something or reach a resource. */
    enum class Verb {
        ANNOTATE,
        EGRESS,
        RECORD,
        REMEMBER,
        SEARCH_MEMORY,
        OPEN_CLIP,
        CAPTURE_SCREEN,
        SUBMIT_FRAME,
        SUBMIT_WORLD,
        SUBMIT_AUDIO,
        AUDIO_OUT,
        SEAL_MEMORY,
        ACTIVATE_LENS,
        LOAD_MODEL,
        ENABLE_TRACKING,
        RETOUCH,
        ;

        val bit: Int get() = 1 shl ordinal

        /** The engine's own name for it, so a refusal reads as words. */
        fun engineName(): String {
            val out = ByteBuffer.allocateDirect(64).order(ByteOrder.nativeOrder())
            val len = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
            if (Gosslens.nativeScopeVerbName(ordinal, out, out.capacity(), len) != 0) return ""
            val n = minOf(len.getLong(0).toInt(), out.capacity())
            val bytes = ByteArray(n)
            out.position(0)
            out.get(bytes)
            return String(bytes)
        }
    }

    /** A decoded PNG: packed RGBA8 with its size, through the decoder the engine
     * already carries. Null when the bytes are not a png it can read. */
    data class DecodedImage(
        val rgba: ByteArray,
        val width: Int,
        val height: Int,
    )

    fun decodePng(bytes: ByteArray): DecodedImage? {
        val input = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        input.put(bytes)
        val meta = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        Gosslens.nativeDecodePng(input, bytes.size, null, 0, meta)
        val needed = meta.getInt(8)
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeDecodePng(input, bytes.size, out, needed, meta) != 0) return null
        val rgba = ByteArray(needed)
        out.position(0)
        out.get(rgba)
        return DecodedImage(rgba, meta.getInt(0), meta.getInt(4))
    }

    /** An OpenEXR scanline image as interleaved R G B A reals with its size. */
    data class DecodedExr(
        val rgba: FloatArray,
        val width: Int,
        val height: Int,
    )

    /** An OpenEXR scanline image through the reader the engine carries: half and
     * float channels, plain or deflated. Null when the bytes are not one it reads. */
    fun decodeExr(bytes: ByteArray): DecodedExr? {
        val input = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        input.put(bytes)
        val meta = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        Gosslens.nativeDecodeExr(input, bytes.size, null, 0, meta)
        val needed = meta.getInt(8)
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeDecodeExr(input, bytes.size, out, needed, meta) != 0) return null
        val rgba = FloatArray(needed)
        out.position(0)
        out.asFloatBuffer().get(rgba)
        return DecodedExr(rgba, meta.getInt(0), meta.getInt(4))
    }

    /** Interleaved R G B A reals written as an OpenEXR scanline image, half or
     * float channels, deflated a line at a time. Null when the size is not one. */
    fun encodeExr(
        width: Int,
        height: Int,
        rgba: FloatArray,
        half: Boolean = true,
    ): ByteArray? {
        if (rgba.size != width * height * 4) return null
        val input = ByteBuffer.allocateDirect(rgba.size * 4).order(ByteOrder.nativeOrder())
        input.asFloatBuffer().put(rgba)
        val meta = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        Gosslens.nativeEncodeExr(width, height, input, if (half) 1 else 0, null, 0, meta)
        val needed = meta.getInt(0)
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeEncodeExr(width, height, input, if (half) 1 else 0, out, needed, meta) != 0) return null
        val bytes = ByteArray(needed)
        out.position(0)
        out.get(bytes)
        return bytes
    }

    /** A walkable route over the submitted world mesh, so an agent walks content
     * across real scanned ground. Null when no mesh is submitted or no route
     * exists. */
    fun pathAcrossWorld(
        start: FloatArray,
        goal: FloatArray,
    ): List<FloatArray>? {
        val capacity = 256
        val a = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        a.asFloatBuffer().put(start)
        val b = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        b.asFloatBuffer().put(goal)
        val out = ByteBuffer.allocateDirect(capacity * 12).order(ByteOrder.nativeOrder())
        val count = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativePathAcrossWorld(handle, a, b, out, capacity, count) != 0) return null
        val found = minOf(count.getLong(0).toInt(), capacity)
        return (0 until found).map { i ->
            floatArrayOf(out.getFloat(i * 12), out.getFloat(i * 12 + 4), out.getFloat(i * 12 + 8))
        }
    }

    /** What a submitted plane is, as a named kind rather than the platform's own
     * number, and whether a thing can rest on it. */
    enum class PlaneKind { UNKNOWN, FLOOR, WALL, CEILING, TABLE, SEAT, DOOR, WINDOW, SCREEN }

    data class PlaneFacts(
        val kind: PlaneKind,
        val bearing: Boolean,
    )

    fun planeKind(planeId: Long): PlaneFacts? {
        val out = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativePlaneKind(handle, planeId, out) != 0) return null
        val ordinal = out.getInt(0)
        val kinds = PlaneKind.entries
        return PlaneFacts(if (ordinal in kinds.indices) kinds[ordinal] else PlaneKind.UNKNOWN, out.getInt(4) == 1)
    }

    /** The plane this session would call the floor: the lowest bearing surface it
     * has been shown, or null when it has been shown none. */
    fun floorPlaneId(): Long? {
        val out = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeFloorPlane(handle, out) != 0) return null
        return out.getLong(0)
    }

    /** Something already on a plane, on that plane's own axes in metres from its
     * centre, so a placement answers about the surface as it is now. */
    data class Occupant(
        val planeId: Long,
        val x: Float,
        val z: Float,
        val width: Float,
        val depth: Float,
    )

    data class Placement(
        val planeId: Long,
        val position: FloatArray,
        val freeFraction: Float,
    )

    /** Where a footprint fits, best surface first: the bearing plane with the most
     * room left afterwards. An empty list is an answer. */
    fun placeOn(
        width: Float,
        depth: Float,
        height: Float = 0f,
        occupants: List<Occupant> = emptyList(),
    ): List<Placement> {
        val item = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        item.putFloat(0, width)
        item.putFloat(4, depth)
        item.putFloat(8, height)
        val taken = if (occupants.isEmpty()) null else ByteBuffer.allocateDirect(occupants.size * 24).order(ByteOrder.nativeOrder())
        occupants.forEachIndexed { i, o ->
            val base = i * 24
            taken!!.putLong(base, o.planeId)
            taken.putFloat(base + 8, o.x)
            taken.putFloat(base + 12, o.z)
            taken.putFloat(base + 16, o.width)
            taken.putFloat(base + 20, o.depth)
        }
        val capacity = 32
        val out = ByteBuffer.allocateDirect(capacity * 24).order(ByteOrder.nativeOrder())
        val count = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val status = Gosslens.nativePlaceOn(handle, item, taken, occupants.size, out, capacity, count)
        // GOSS_AGAIN means more fit than the buffer held, which is still an answer.
        if (status != 0 && status != 7) return emptyList()
        val found = minOf(count.getLong(0).toInt(), capacity)
        return (0 until found).map { i ->
            val base = i * 24
            Placement(
                out.getLong(base),
                floatArrayOf(out.getFloat(base + 8), out.getFloat(base + 12), out.getFloat(base + 16)),
                out.getFloat(base + 20),
            )
        }
    }

    /** Point to point in metres with its uncertainty. [known] is false when either
     * end vouched for no accuracy, so a sigma of zero is never read as certainty. */
    data class Distance(
        val metres: Float,
        val sigma: Float,
        val known: Boolean,
    )

    fun measureBetween(
        from: FloatArray,
        to: FloatArray,
        fromAccuracyM: Float = 0f,
        toAccuracyM: Float = 0f,
    ): Distance? {
        val a = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        a.asFloatBuffer().put(from)
        val b = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        b.asFloatBuffer().put(to)
        val out = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMeasureBetween(handle, a, fromAccuracyM, b, toAccuracyM, out) != 0) return null
        return Distance(out.getFloat(0), out.getFloat(4), out.getInt(8) == 1)
    }

    /** One landmark as it crosses to another device. No pose: a pose is
     * meaningless in another origin. */
    data class SharedLandmark(
        val id: Long,
        val position: FloatArray,
        val confidence: Float = 1f,
    )

    /** What this device can offer another: one landmark per world anchor it holds. */
    fun sharedLandmarks(): List<SharedLandmark> {
        val capacity = 32
        val out = ByteBuffer.allocateDirect(capacity * 24).order(ByteOrder.nativeOrder())
        val count = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        val status = Gosslens.nativeSharedLandmarks(handle, out, capacity, count)
        if (status != 0 && status != 7) return emptyList()
        val found = minOf(count.getLong(0).toInt(), capacity)
        return (0 until found).map { i ->
            val base = i * 24
            SharedLandmark(
                out.getLong(base),
                floatArrayOf(out.getFloat(base + 8), out.getFloat(base + 12), out.getFloat(base + 16)),
                out.getFloat(base + 20),
            )
        }
    }

    /** The transform from the sender's origin into this one, column-major, with the
     * fit it achieved. Null when fewer than three matched, which cannot fix a
     * rigid transform. */
    data class Alignment(
        val transform: FloatArray,
        val rmsError: Float,
        val matched: Int,
    )

    fun alignShared(theirs: List<SharedLandmark>): Alignment? {
        val list = ByteBuffer.allocateDirect(maxOf(theirs.size, 1) * 24).order(ByteOrder.nativeOrder())
        theirs.forEachIndexed { i, l ->
            val base = i * 24
            list.putLong(base, l.id)
            list.putFloat(base + 8, l.position[0])
            list.putFloat(base + 12, l.position[1])
            list.putFloat(base + 16, l.position[2])
            list.putFloat(base + 20, l.confidence)
        }
        val out = ByteBuffer.allocateDirect(18 * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAlignShared(handle, list, theirs.size, out) != 0) return null
        val transform = FloatArray(16) { out.getFloat(it * 4) }
        return Alignment(transform, out.getFloat(64), out.getInt(68))
    }

    /** Pulls the next block of mixed lens audio into a direct [out] buffer
     * (frames interleaved s16) that play_sound triggers produced, for the app
     * to route to platform audio out. */
    fun pullAudio(
        out: ByteBuffer,
        frames: Int,
    ): Boolean = Gosslens.nativePullAudio(handle, out, frames) == 0

    /** Folds the active lens sound into the caller's outgoing call/live track:
     * [mic] (interleaved f32 at [sampleRate]/[channels], or null for silence)
     * summed with the 48 kHz mono lens mixer resampled to that rate, into [out]
     * (frameCount*channels s16). Advances the mixer once, replacing [pullAudio]. */
    fun mixOutputAudio(
        mic: ByteBuffer?,
        out: ByteBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): Boolean = Gosslens.nativeMixOutputAudio(handle, mic, out, frameCount, sampleRate, channels) == 0

    /** Stores validated camera-hardware intent; the engine normalizes it. Read
     * it back with [cameraControls] and drive CameraX with the result. */
    fun setCameraControls(c: GossCameraControls): Boolean {
        val buf = ByteBuffer.allocateDirect(56).order(ByteOrder.nativeOrder())
        buf.putInt(c.flashMode)
        buf.putInt(c.torch)
        buf.putInt(c.focusMode)
        buf.putInt(c.exposureMode)
        buf.putFloat(c.focusPointX)
        buf.putFloat(c.focusPointY)
        buf.putInt(c.exposureLinked)
        buf.putFloat(c.exposurePointX)
        buf.putFloat(c.exposurePointY)
        buf.putFloat(c.exposureBiasEv)
        buf.putFloat(c.zoomFactor)
        buf.putFloat(c.maxZoomFactor)
        buf.putInt(c.mirrorSavePolicy)
        buf.putInt(0)
        buf.rewind()
        return Gosslens.nativeSetCameraControls(handle, buf) == 0
    }

    /** The normalized camera controls the app applies to the platform camera. */
    fun cameraControls(): GossCameraControls? {
        val buf = ByteBuffer.allocateDirect(56).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeCameraControls(handle, buf) != 0) return null
        return GossCameraControls(
            buf.getInt(0),
            buf.getInt(4),
            buf.getInt(8),
            buf.getInt(12),
            buf.getFloat(16),
            buf.getFloat(20),
            buf.getInt(24),
            buf.getFloat(28),
            buf.getFloat(32),
            buf.getFloat(36),
            buf.getFloat(40),
            buf.getFloat(44),
            buf.getInt(48),
        )
    }

    /** Stores the recording policy the SDK applies to the platform recorder. */
    fun setRecordingPolicy(p: GossRecordingPolicy): Boolean {
        val buf = ByteBuffer.allocateDirect(40).order(ByteOrder.nativeOrder())
        buf.putInt(p.maxDurationMs)
        buf.putInt(p.minClipMs)
        buf.putInt(p.segmentMode)
        buf.putInt(p.loopPlayback)
        buf.putInt(p.speedPreset)
        buf.putInt(p.micMuted)
        buf.putInt(p.saveOriginal)
        buf.putInt(p.stabilization)
        buf.putInt(0)
        buf.putInt(0)
        buf.rewind()
        return Gosslens.nativeSetRecordingPolicy(handle, buf) == 0
    }

    fun recordingPolicy(): GossRecordingPolicy? {
        val buf = ByteBuffer.allocateDirect(40).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeRecordingPolicy(handle, buf) != 0) return null
        return GossRecordingPolicy(
            buf.getInt(0),
            buf.getInt(4),
            buf.getInt(8),
            buf.getInt(12),
            buf.getInt(16),
            buf.getInt(20),
            buf.getInt(24),
            buf.getInt(28),
        )
    }

    /** Stores the capture-UI intent the app renders (grid, timer, night mode, flash). */
    fun setCaptureUi(u: GossCaptureUi): Boolean {
        val buf = ByteBuffer.allocateDirect(40).order(ByteOrder.nativeOrder())
        buf.putInt(u.gridMode)
        buf.putInt(u.levelIndicator)
        buf.putInt(u.shutterMode)
        buf.putInt(u.countdownS)
        buf.putInt(u.nightMode)
        buf.putInt(u.screenFlashMode)
        buf.putFloat(u.screenFlashIntensity)
        buf.putFloat(u.screenFlashWarmth)
        buf.putInt(0)
        buf.putInt(0)
        buf.rewind()
        return Gosslens.nativeSetCaptureUi(handle, buf) == 0
    }

    fun captureUi(): GossCaptureUi? {
        val buf = ByteBuffer.allocateDirect(40).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeCaptureUi(handle, buf) != 0) return null
        return GossCaptureUi(
            buf.getInt(0),
            buf.getInt(4),
            buf.getInt(8),
            buf.getInt(12),
            buf.getInt(16),
            buf.getInt(20),
            buf.getFloat(24),
            buf.getFloat(28),
        )
    }

    /** Fires a named event the next [tickLens] delivers to the lens's
     * event('name') triggers for one tick. */
    fun fireEvent(name: String): Boolean {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val buf =
            ByteBuffer.allocateDirect(bytes.size).apply {
                put(bytes)
                rewind()
            }
        return Gosslens.nativeFireEvent(handle, buf, bytes.size) == 0
    }

    /** Direct buffers for source names, cached per name so the per-frame
     * submit paths reuse them instead of allocating one every call. */
    private val nameBufs = HashMap<String, Pair<ByteBuffer, Int>>()

    private fun nameBuf(name: String): Pair<ByteBuffer, Int> =
        nameBufs.getOrPut(name) {
            val b = name.toByteArray(Charsets.UTF_8)
            ByteBuffer.allocateDirect(b.size).apply {
                put(b)
                rewind()
            } to b.size
        }

    /** Registers a named RGBA source for multi-source composition. */
    fun defineSource(name: String): Boolean {
        val (buf, n) = nameBuf(name)
        return Gosslens.nativeDefineSource(handle, buf, n) == 0
    }

    /** Removes a named source. */
    fun removeSource(name: String): Boolean {
        val (buf, n) = nameBuf(name)
        val ok = Gosslens.nativeRemoveSource(handle, buf, n) == 0
        if (ok) nameBufs.remove(name)
        return ok
    }

    /** Uploads one RGBA/BGRA frame into a named source ([pixelFormat] 3 BGRA, 4 RGBA). */
    fun submitSourceFrameRgba(
        name: String,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        pixelFormat: Int = 4,
    ): Boolean {
        val (buf, n) = nameBuf(name)
        return Gosslens.nativeSubmitSourceFrameRgba(handle, buf, n, rgba, width, height, stride, pixelFormat) == 0
    }

    /** Arranges the camera and named sources: 0 custom, 1 side-by-side, 2 top-bottom, 3 pip,
     * 4 grid, 5 overlay, where every source covers the whole frame and stacks by opacity. */
    fun setLayout(arrangement: Int): Boolean = Gosslens.nativeSetLayout(handle, arrangement) == 0

    /** Joins two defined sources at the head of the composite: the frame draws
     * as the transition says instead of as a layout. */
    fun setJoin(
        from: String,
        to: String,
        transition: Int,
        progress: Float,
    ): Boolean {
        val fromBytes = from.toByteArray(Charsets.UTF_8)
        val toBytes = to.toByteArray(Charsets.UTF_8)
        val fromBuffer = ByteBuffer.allocateDirect(maxOf(fromBytes.size, 1)).order(ByteOrder.nativeOrder())
        val toBuffer = ByteBuffer.allocateDirect(maxOf(toBytes.size, 1)).order(ByteOrder.nativeOrder())
        fromBuffer.put(fromBytes).rewind()
        toBuffer.put(toBytes).rewind()
        return Gosslens.nativeSessionSetJoin(handle, fromBuffer, fromBytes.size, toBuffer, toBytes.size, transition, progress) == 0
    }

    /** What each side of a join reads and wears: its own rectangle, exposure
     * in stops and white balance. */
    fun setJoinLayers(
        fromRect: FloatArray?,
        toRect: FloatArray?,
        fromExposure: Float,
        fromWhiteBalance: Float,
        toExposure: Float,
        toWhiteBalance: Float,
    ): Boolean {
        val from =
            fromRect?.let {
                val buffer = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
                buffer.asFloatBuffer().put(it.copyOf(4))
                buffer
            }
        val to =
            toRect?.let {
                val buffer = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
                buffer.asFloatBuffer().put(it.copyOf(4))
                buffer
            }
        return Gosslens.nativeSessionSetJoinLayers(handle, from, to, fromExposure, fromWhiteBalance, toExposure, toWhiteBalance) == 0
    }

    /** Draws the join through one of the imported transitions, with the knob
     * its author declared. The id is one-based in import order, and zero goes
     * back to the registry's own drawing. */
    fun setJoinImport(
        importId: Int,
        knob: FloatArray? = null,
    ): Boolean {
        val buffer =
            knob?.let {
                val held = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
                held.asFloatBuffer().put(it.copyOf(4))
                held
            }
        return Gosslens.nativeSessionSetJoinImport(handle, importId, buffer) == 0
    }

    /** Binds a defined source as the texture an imported transition named for
     * itself. An empty name unbinds it. */
    fun setJoinTexture(name: String): Boolean {
        val bytes = name.toByteArray(Charsets.UTF_8)
        if (bytes.isEmpty()) return Gosslens.nativeSessionSetJoinTexture(handle, null, 0) == 0
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        return Gosslens.nativeSessionSetJoinTexture(handle, buffer, bytes.size) == 0
    }

    /** Ends the join, so the composite goes back to its layout. */
    fun clearJoin() = Gosslens.nativeSessionClearJoin(handle)

    fun clearLayout(): Boolean = Gosslens.nativeClearLayout(handle) == 0

    /** Sets a source's composite blend: opacity, key mode (0 none, 1 matte, 2 chroma), chroma color, similarity. Name "camera" is the base. */
    fun setSourceComposite(
        name: String,
        opacity: Float = 1f,
        keyMode: Int = 0,
        keyR: Float = 0f,
        keyG: Float = 0f,
        keyB: Float = 0f,
        similarity: Float = 0f,
    ): Boolean {
        val (buf, n) = nameBuf(name)
        return Gosslens.nativeSetSourceComposite(handle, buf, n, opacity, keyMode, keyR, keyG, keyB, similarity) == 0
    }

    /** Uploads a per-source matte for key mode 3 (red channel is the mask), so an
     * opaque guest is keyed to a subject without a baked alpha. */
    fun submitSourceMask(
        name: String,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
    ): Boolean {
        val (buf, n) = nameBuf(name)
        return Gosslens.nativeSubmitSourceMask(handle, buf, n, rgba, width, height) == 0
    }

    /** Runs the engine's own segmenter on a source's frames so its key mode 3 matte is computed
     * on-device (a virtual background for a remote guest). The model is the selfie/hair net
     * enableSegmentation takes; an empty model tears the source segmenter down. */
    fun enableSourceSegmentation(
        name: String,
        model: ByteBuffer,
        threads: Int,
    ): Boolean {
        val (buf, n) = nameBuf(name)
        return Gosslens.nativeEnableSourceSegmentation(handle, buf, n, model, model.remaining(), threads) == 0
    }

    /** Defines a screen-share source whose frame letterboxes to fit its cell instead of stretching. */
    fun defineScreenShare(name: String): Boolean {
        val (buf, n) = nameBuf(name)
        return Gosslens.nativeDefineScreenShare(handle, buf, n) == 0
    }

    /** Feeds a location fix for on-device geo.in_region membership. */
    fun submitLocation(
        latitude: Double,
        longitude: Double,
        accuracyM: Float,
        timestampUs: Long,
    ): Boolean = Gosslens.nativeSubmitLocation(handle, latitude, longitude, accuracyM, timestampUs) == 0

    /** Sets the geofence circle the app derives from a lens's intended place. */
    fun setGeofence(
        latitude: Double,
        longitude: Double,
        radiusM: Double,
    ): Boolean = Gosslens.nativeSetGeofence(handle, latitude, longitude, radiusM) == 0

    fun clearGeofence(): Boolean = Gosslens.nativeClearGeofence(handle) == 0

    /** Sets the geofence to an axis-aligned lat/lon box. */
    fun setGeofenceBBox(
        minLat: Double,
        minLon: Double,
        maxLat: Double,
        maxLon: Double,
    ): Boolean = Gosslens.nativeSetGeofenceBbox(handle, minLat, minLon, maxLat, maxLon) == 0

    /** Sets the geofence to a polygon ring of (lat, lon) pairs, three to 64 vertices. */
    fun setGeofencePolygon(vertices: List<Pair<Double, Double>>): Boolean {
        val buffer = ByteBuffer.allocateDirect(vertices.size * 2 * 8).order(ByteOrder.nativeOrder())
        val doubles = buffer.asDoubleBuffer()
        for (v in vertices) {
            doubles.put(v.first)
            doubles.put(v.second)
        }
        return Gosslens.nativeSetGeofencePolygon(handle, buffer, vertices.size) == 0
    }

    /** Adds a named circular geofence, so a lens fires geo.in_region("name") for
     * its own place among several; re-adding a name replaces its region. */
    fun setNamedGeofence(
        name: String,
        latitude: Double,
        longitude: Double,
        radiusM: Double,
    ): Boolean {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        return Gosslens.nativeSetNamedGeofence(handle, buffer, bytes.size, latitude, longitude, radiusM) == 0
    }

    /** Adds a named polygon geofence (a ring of (lat, lon) pairs, three or more),
     * the non-circular counterpart of setNamedGeofence; re-adding a name replaces it. */
    fun setNamedGeofencePolygon(
        name: String,
        vertices: List<Pair<Double, Double>>,
    ): Boolean {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val nameBuf = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        nameBuf.put(bytes)
        val coords = ByteBuffer.allocateDirect(vertices.size * 2 * 8).order(ByteOrder.nativeOrder())
        val doubles = coords.asDoubleBuffer()
        for (v in vertices) {
            doubles.put(v.first)
            doubles.put(v.second)
        }
        return Gosslens.nativeSetNamedGeofencePolygon(handle, nameBuf, bytes.size, coords, vertices.size) == 0
    }

    /** Clears every named geofence; the default geofence is untouched. */
    fun clearNamedGeofences(): Boolean = Gosslens.nativeClearNamedGeofences(handle) == 0

    /** Sets the worst fix accuracy (meters) that still counts as inside a region; zero clears the gate. */
    fun setGeoAccuracy(maxAccuracyM: Float): Boolean = Gosslens.nativeSetGeoAccuracy(handle, maxAccuracyM) == 0

    /** Tunes the temporal filter every landmark stream runs through: cutoff and beta,
     * prediction ahead of the tracked frame, the hold a lost subject is carried through, on/off. */
    fun setTrackingFilter(f: GossTrackingFilter): Boolean {
        val buf = ByteBuffer.allocateDirect(24).order(ByteOrder.nativeOrder())
        buf.putFloat(f.minCutoffHz)
        buf.putFloat(f.beta)
        buf.putFloat(f.derivativeCutoffHz)
        buf.putFloat(f.predictionMs)
        buf.putFloat(f.holdMs)
        buf.putInt(f.enabled)
        buf.rewind()
        return Gosslens.nativeSetTrackingFilter(handle, buf) == 0
    }

    /** Sets the color and half-width (normalized units) the next stroke opens with. */
    fun setBrushStyle(
        r: Float,
        g: Float,
        b: Float,
        a: Float,
        width: Float,
    ): Boolean = Gosslens.nativeBrushSetStyle(handle, r, g, b, a, width) == 0

    /** Uploads the RGBA sprite a stamp-mode stroke (brush mode 4) lays along its
     * length, an emoji or icon the host rasterizes. [rgba] is width by height RGBA8. */
    fun setBrushStamp(
        rgba: ByteArray,
        width: Int,
        height: Int,
    ): Boolean {
        val buf = ByteBuffer.allocateDirect(rgba.size).order(ByteOrder.nativeOrder())
        buf.put(rgba)
        buf.rewind()
        return Gosslens.nativeBrushSetStamp(handle, buf, width, height) == 0
    }

    /** Opens a stroke in the current style. A fresh stroke drops the redo stack. */
    fun beginStroke(): Boolean = Gosslens.nativeBrushBegin(handle) == 0

    /** Adds a point to the open stroke, in normalized screen space (0..1). */
    fun addStrokePoint(
        x: Float,
        y: Float,
    ): Boolean = Gosslens.nativeBrushPoint(handle, x, y) == 0

    /** Commits the open stroke. A stroke of fewer than two points is dropped. */
    fun endStroke(): Boolean = Gosslens.nativeBrushEnd(handle) == 0

    fun undoStroke(): Boolean = Gosslens.nativeBrushUndo(handle) == 0

    fun redoStroke(): Boolean = Gosslens.nativeBrushRedo(handle) == 0

    fun clearStrokes(): Boolean = Gosslens.nativeBrushClear(handle) == 0

    /** The brush preset the next stroke opens with. */
    enum class BrushMode(
        val raw: Int,
    ) {
        PEN(0),
        HIGHLIGHTER(1),
        MARKER(2),
        NEON(3),
        STAMP(4),
    }

    fun setBrushMode(mode: BrushMode): Boolean = Gosslens.nativeBrushSetMode(handle, mode.raw) == 0

    /** Erases committed strokes within radius (normalized units) of the point; returns how many, or -1 on a bad session. */
    fun eraseStrokes(
        x: Float,
        y: Float,
        radius: Float,
    ): Int = Gosslens.nativeBrushEraseAt(handle, x, y, radius)

    /** The world-anchored brush. Points are pushed in the world frame world tracking reports; the engine projects and draws them so a stroke stays fixed in the scene. */
    fun setARBrushStyle(
        r: Float,
        g: Float,
        b: Float,
        a: Float,
        width: Float,
    ): Boolean = Gosslens.nativeArBrushSetStyle(handle, r, g, b, a, width) == 0

    fun setARBrushMode(mode: BrushMode): Boolean = Gosslens.nativeArBrushSetMode(handle, mode.raw) == 0

    fun beginARStroke(): Boolean = Gosslens.nativeArBrushBegin(handle) == 0

    fun addARStrokePoint(
        x: Float,
        y: Float,
        z: Float,
    ): Boolean = Gosslens.nativeArBrushPoint(handle, x, y, z) == 0

    fun endARStroke(): Boolean = Gosslens.nativeArBrushEnd(handle) == 0

    fun undoARStroke(): Boolean = Gosslens.nativeArBrushUndo(handle) == 0

    fun redoARStroke(): Boolean = Gosslens.nativeArBrushRedo(handle) == 0

    fun clearARStrokes(): Boolean = Gosslens.nativeArBrushClear(handle) == 0

    // / Where a placed sprite.2d, text.2d or video.texture node currently draws: its rect in
    // / normalized coordinates and its turn in degrees clockwise - the authored angle, plus any
    // / bound parameter, plus any gesture. Null for an unknown node.
    data class SpriteTransform(
        val x: Float,
        val y: Float,
        val w: Float,
        val h: Float,
        val rotation: Float,
    )

    fun spriteTransform(nodeId: String): SpriteTransform? {
        val idBytes = nodeId.toByteArray(Charsets.UTF_8)
        val idBuf = ByteBuffer.allocateDirect(maxOf(idBytes.size, 1))
        idBuf.put(idBytes)
        idBuf.rewind()
        val out = ByteBuffer.allocateDirect(5 * 4).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSpriteTransform(handle, idBuf, idBytes.size, out) != 0) return null
        return SpriteTransform(out.getFloat(0), out.getFloat(4), out.getFloat(8), out.getFloat(12), out.getFloat(16))
    }

    // / Feeds one screen touch event so the engine recognizes the gestures a
    // / lens reacts to. phase is 0 began, 1 moved, 2 ended, 3 cancelled;
    // / pointerId names the finger; x and y are normalized 0..1 over the frame.
    fun touch(
        phase: Int,
        pointerId: Int = 0,
        x: Float,
        y: Float,
    ): Boolean = Gosslens.nativeTouch(handle, phase, pointerId, x, y) == 0

    // / A device haptic a haptic trigger asked for: the style index (0 light..7
    // / failure) and a 0..1 intensity hint.
    data class Haptic(
        val style: Int,
        val intensity: Float,
    )

    private val hapticBuffer: ByteBuffer = ByteBuffer.allocateDirect(2 * 4).order(ByteOrder.nativeOrder())

    // / Drains one haptic queued this tick, or null when none remain. Call in a
    // / loop after tickLens and buzz the device for each.
    fun pullHaptic(): Haptic? {
        if (Gosslens.nativePullHaptic(handle, hapticBuffer) != 0) return null
        hapticBuffer.rewind()
        val fb = hapticBuffer.asFloatBuffer()
        return Haptic(fb.get(0).toInt(), fb.get(1))
    }

    // / The photosensitivity risk (0..1) the flash detector last reported for the
    // / frames this session was fed, the same value a lens reads as safety.flash_risk.
    fun flashRisk(): Float = Gosslens.nativeFlashRisk(handle)

    // / Zero-copy for a named source: one platform texture handle wrapped, not read, so a second
    // / lens composites at no per-frame copy. The platform object must outlive the next frame.
    fun submitSourceFrame(
        name: String,
        plane: Long,
        width: Int,
        height: Int,
        pixelFormat: Int = Gosslens.PIXEL_BGRA8,
    ): Boolean {
        val (buf, n) = nameBuf(name)
        return Gosslens.nativeSubmitSourceFrame(handle, buf, n, plane, width, height, pixelFormat) == 0
    }

    fun grab(
        x: Float,
        y: Float,
        z: Float,
    ): Boolean = Gosslens.nativeGrab(handle, x, y, z) == 0

    fun release(): Boolean = Gosslens.nativeRelease(handle) == 0

    fun addCollider(
        x: Float,
        y: Float,
        z: Float,
    ): Boolean = Gosslens.nativeAddCollider(handle, x, y, z) == 0

    fun eraseCollider(
        x: Float,
        y: Float,
        z: Float,
        radius: Float,
    ): Boolean = Gosslens.nativeEraseCollider(handle, x, y, z, radius) == 0

    /** Releases one solver hair by the id the physics world assigned it,
     * pairing the acquire a hair lens performs at activation, so a hair
     * can retire mid-session without tearing the physics world down. */
    fun physicsHairRemove(hairId: Int): Boolean = Gosslens.nativePhysicsHairRemove(handle, hairId) == 0

    /** Pulls the finished brush ribbon (x, y, r, g, b, a per vertex) for the renderer. */
    fun brushVertices(): FloatArray {
        val count = Gosslens.nativeBrushVertexCount(handle)
        if (count <= 0) return FloatArray(0)
        val buffer = stage(count * 4)
        val written = Gosslens.nativeBrushVertices(handle, buffer, count)
        if (written <= 0) return FloatArray(0)
        val out = FloatArray(written)
        buffer.asFloatBuffer().get(out)
        return out
    }

    fun submitHardwareBuffer(
        buffer: android.hardware.HardwareBuffer,
        width: Int,
        height: Int,
        rotationDegrees: Int,
        mirrored: Boolean,
        colorStandard: Int = Gosslens.COLOR_BT709,
        colorRange: Int = Gosslens.RANGE_VIDEO,
        timestampUs: Long,
    ): Boolean =
        Gosslens.nativeSubmitHardwareBuffer(
            handle,
            buffer,
            width,
            height,
            Gosslens.flagsFor(rotationDegrees, mirrored),
            colorStandard,
            colorRange,
            timestampUs,
        ) == 0

    override fun close() {
        if (closed) return
        closed = true
        if (cleanable != null) NativeCleaner.disarm(cleanable) else Gosslens.nativeSessionDestroy(handle)
    }
}

// / The operators a model needs that this build does not implement. An empty
// / list means the model runs; anything in it names exactly what is missing,
// / which beats a bare "unsupported" when choosing a model.
fun mlOpSupport(model: ByteArray): List<String> {
    val modelBuf = ByteBuffer.allocateDirect(model.size)
    modelBuf.put(model)
    var capacity = 256
    while (capacity <= 1 shl 16) {
        val out = ByteBuffer.allocateDirect(capacity)
        val written = Gosslens.nativeMlOpSupport(modelBuf, model.size, out, capacity)
        if (written < 0) return emptyList()
        if (written <= capacity) {
            val bytes = ByteArray(written)
            out.get(bytes)
            return String(bytes).split("\n").filter { it.isNotEmpty() }
        }
        capacity = written
    }
    return emptyList()
}

// / What the frame says at one place in it. The quadrilateral is in normalized
// / frame space and in reading order, so a coordinate sent back maps to a pixel.
data class GossReading(
    val text: String,
    val quad: FloatArray,
    val confidence: Float,
    val origin: Int,
    val script: Int,
    val direction: Int,
    val trackId: Int,
    val line: Int,
    val paragraph: Int,
)

// / One remembered embedding and how near it was.
data class GossMemoryMatch(
    val id: Long,
    val score: Float,
)

// / What the engine will let this process capture. Scale is the field to carry
// / through: a point sent back without it lands at half its place on a dense
// / display.
data class GossScreenSurface(
    val id: Long,
    val kind: Int,
    val title: String,
    val logicalWidth: Float,
    val logicalHeight: Float,
    val originX: Float,
    val originY: Float,
    val scale: Float,
)

// / The MediaProjection consent flow. Only an Activity can show the dialog and
// / receive the answer, so this is the app's to drive: grant after the result
// / arrives, feed each frame the virtual display produces, and revoke when the
// / projection stops.
object GossScreenCapture {
    fun grant(
        widthPx: Float,
        heightPx: Float,
        density: Float,
        label: String,
    ) {
        val bytes = label.toByteArray()
        val buffer = ByteBuffer.allocateDirect(bytes.size.coerceAtLeast(1))
        buffer.put(bytes)
        Gosslens.nativeScreenGrant(widthPx, heightPx, density, buffer, bytes.size)
    }

    fun revoke() {
        Gosslens.nativeScreenRevoke()
    }

    // / One frame off the ImageReader. The buffer must be direct and must stay
    // / valid until the next call, which is what the engine reads from.
    fun frame(
        pixels: ByteBuffer,
        width: Int,
        height: Int,
        stride: Int,
        timestampUs: Long,
    ): Boolean = Gosslens.nativeScreenFrame(pixels, width, height, stride, timestampUs) == 0
}

/** A regular grid over a track. Beat i starts at firstBeatUs + i *
 * beatPeriodUs, and bars fall on downbeatIndex and every beatsPerBar after. */
data class GossBeatGrid(
    val tempoBpm: Float,
    val confidence: Float,
    val firstBeatUs: Long,
    val beatPeriodUs: Long,
    val durationUs: Long,
    val beatCount: Int,
    val beatsPerBar: Int,
    val downbeatIndex: Int,
    val sectionCount: Int,
) {
    /** The start of beat [index], in microseconds from the track's start. */
    fun beatUs(index: Int): Long = firstBeatUs + index.toLong() * beatPeriodUs

    /** Whether the grid is worth cutting to. */
    val isUsable: Boolean
        get() = tempoBpm >= 60f && tempoBpm <= 190f && confidence >= 0.15f && beatCount >= 4
}

/** The four axes a picture and a track both answer to, each 0 to 1. */
data class GossVibe(
    val energy: Float,
    val pace: Float,
    val brightness: Float,
    val warmth: Float,
)

/** One shot of a clip and what choosing it depends on. */
data class GossShot(
    val startUs: Long,
    val endUs: Long,
    val bestUs: Long,
    val score: Float,
    val sharpness: Float,
    val motion: Float,
    val exposure: Float,
    val focusX: Float,
    val focusY: Float,
)

/** One piece of media the planner can place. */
data class GossEditItem(
    val sourceStartUs: Long,
    val sourceEndUs: Long,
    val bestUs: Long,
    val kind: Int,
    val score: Float,
    val focusX: Float,
    val focusY: Float,
    val look: GossVibe,
    /** Where the subject sits as x, y, width, height in 0..1. A point cannot
     * say how much of the frame a subject holds, which is what decides whether
     * a cut may push in. */
    val subject: FloatArray,
    /** SHOT_UNKNOWN, SHOT_WIDE, SHOT_MEDIUM or SHOT_CLOSE. */
    val shotType: Int,
    val facePresent: Int,
    /** What similarity between two shots is measured on; empty when a model
     * read none, and neighbours are never called alike on nothing. */
    val embedding: FloatArray,
)

/** A track as its descriptor rather than its audio: about eighty bytes, so a
 * catalogue ships one per track and never the samples. */
data class GossSoundDescriptor(
    val grid: GossBeatGrid,
    val firstSectionUs: Long,
    val look: GossVibe,
    val id: Int,
    /** Every section change the analysis found, not just the first. */
    val sectionsUs: LongArray = LongArray(0),
    /** How many bars a phrase runs, zero when none was detectable. */
    val phraseBars: Int = 0,
    /** How hard each bar is struck, 0 to 1 against the loudest. */
    val accent: FloatArray = FloatArray(0),
)

/** One cut of the finished edit. fromRect and toRect are the normalized
 * source rectangles the frame is read through at its start and end. */
data class GossCut(
    val sourceInUs: Long,
    val sourceOutUs: Long,
    val startUs: Long,
    val endUs: Long,
    val transitionUs: Long,
    val item: Int,
    val transition: Int,
    val speed: Float,
    val fromRect: FloatArray,
    val toRect: FloatArray,
    /** Rate at the cut's start and end, the host interpolating between them,
     * so a cut can run into a beat and snap back. */
    val speedIn: Float = 1f,
    val speedOut: Float = 1f,
    /** Bounded stops that pull neighbouring shots toward each other, so a reel
     * from mixed light reads as one piece. Not a look and not a grade. */
    val exposure: Float = 0f,
    val whiteBalance: Float = 0f,
    /** Gain on this cut's own sound, so speech is not lost under the track. */
    val gain: Float = 1f,
    /** Where the frame is read between the two ends, already smoothed. Empty
     * when the cut walks a straight line. */
    val viaRect: Array<FloatArray> = emptyArray(),
)

/** A caption span on the finished reel's clock, naming the cut that carries
 * it. clipped is set where the cut's end cut the span short, so a host draws a
 * continuation rather than a sentence that stops mid-word. */
data class GossCaptionSpan(
    val cut: Int,
    val startUs: Long,
    val endUs: Long,
    val text: String,
    val confidence: Float,
    val language: String,
    val clipped: Boolean,
)

/** What the planner decided. */
data class GossPlan(
    val durationUs: Long,
    val soundStartUs: Long,
    val tempoBpm: Float,
    val sound: Int,
    val soundId: Int,
    val cutCount: Int,
    val match: Float,
    val seed: Int,
    /** Which template cut this, an index into the row template() walks. */
    val templateIndex: Int,
)

/** One child of a project's track: 0 a clip, 1 a gap, 2 a transition. */
data class GossProjectClip(
    val name: String,
    val kind: Int,
    val sourceStartValue: Long,
    val sourceEndValue: Long,
    val sourceRate: Long,
    val media: String,
    val mediaPresent: Boolean,
)

/** What a scene document holds, as this engine reads it. */
data class GossSceneRead(
    val prims: Int,
    val meshes: Int,
    val points: Int,
    val faces: Int,
    val references: Int,
    val payloads: Int,
    val bound: Int,
    val instanced: Int,
    val variantSets: Int,
    val hidden: Int,
    val unsupported: Int,
    val upAxis: Int,
    val metresPerUnit: Float,
)

/** One skeleton: its joint count, the rest and bind transforms sixteen numbers a joint, and its transform. */
data class GossSceneSkeleton(
    val joints: Int,
    val rest: FloatArray,
    val bind: FloatArray,
    val transform: FloatArray,
)

/** One mesh a scene document carries, as a builder needs it. */
data class GossSceneMesh(
    val points: FloatArray,
    val faceCounts: IntArray,
    val indices: IntArray,
    val transform: FloatArray,
)

/** What this build of the project API can do. */
data class GossProjectCapabilities(
    val trackRoles: Int,
    val maxTracks: Int,
    val maxChildrenPerTrack: Int,
    val transitions: Int,
    val importedTransitions: Int,
    val interchangeMajor: Int,
    val interchangeMinor: Int,
    val interchangePatch: Int,
)

/** What one step of the scheduler did with the reel's media. */
data class GossReelStep(
    val opened: Int,
    val closed: Int,
    val starved: Int,
    val resident: Int,
)

data class GossExportWalk(
    val frames: Long,
    val samples: Long,
    val durationValue: Long,
    val durationRate: Long,
    val rateNumerator: Long,
    val rateDenominator: Long,
)

/** What a transition draws at one point and one instant. */
data class GossTransitionSample(
    val fromUV: FloatArray,
    val toUV: FloatArray,
    val mix: Float,
    val flash: Float,
)

/** One source live at an instant: which media, where it is read, and through
 * what rectangle. */
data class GossAutoCutSide(
    val item: Int,
    val cut: Int,
    val sourceUs: Long,
    val rect: FloatArray,
    val speed: Float,
)

/** The reel at one instant: the outgoing source, the incoming source, and how
 * the join between them is drawn. */
data class GossAutoCutFrame(
    val from: GossAutoCutSide?,
    val to: GossAutoCutSide?,
    val transition: Int,
    val progress: Float,
)

/** A parsed edit template, with its fixed-width names read back as strings. */
data class GossEditTemplate(
    val id: String,
    val displayName: String,
    val cadence: FloatArray,
    val transitions: IntArray,
    val transitionBeats: FloatArray,
    val minClips: Int,
    val maxClips: Int,
    val photoMotion: Int,
    val start: Int,
    val motionAmount: Float,
    val speed: Float,
    val tempoMin: Float,
    val tempoMax: Float,
    val energyMin: Float,
    val energyMax: Float,
    /** The author's revision, as the dotted number they wrote. */
    val version: String,
)

/** Reads the frozen automatic-edit layouts out of the direct buffers the
 * native side fills. Every reader rewinds first, so a buffer is reusable. */
internal object GossEditLayout {
    fun beatGrid(buffer: ByteBuffer): GossBeatGrid {
        buffer.rewind()
        return GossBeatGrid(
            tempoBpm = buffer.float,
            confidence = buffer.float,
            firstBeatUs = buffer.long,
            beatPeriodUs = buffer.long,
            durationUs = buffer.long,
            beatCount = buffer.int,
            beatsPerBar = buffer.int,
            downbeatIndex = buffer.int,
            sectionCount = buffer.int,
        )
    }

    fun vibe(buffer: ByteBuffer): GossVibe = GossVibe(buffer.float, buffer.float, buffer.float, buffer.float)

    fun shot(buffer: ByteBuffer): GossShot {
        buffer.rewind()
        return GossShot(
            startUs = buffer.long,
            endUs = buffer.long,
            bestUs = buffer.long,
            score = buffer.float,
            sharpness = buffer.float,
            motion = buffer.float,
            exposure = buffer.float,
            focusX = buffer.float,
            focusY = buffer.float,
        )
    }

    fun item(buffer: ByteBuffer): GossEditItem {
        buffer.rewind()
        val sourceStartUs = buffer.long
        val sourceEndUs = buffer.long
        val bestUs = buffer.long
        val kind = buffer.int
        val score = buffer.float
        val focusX = buffer.float
        val focusY = buffer.float
        val look = vibe(buffer)
        val subject = FloatArray(4) { buffer.float }
        val shotType = buffer.int
        val facePresent = buffer.int
        val embeddingAll = FloatArray(Gosslens.EDIT_EMBEDDING_LEN) { buffer.float }
        val used = minOf(buffer.int, Gosslens.EDIT_EMBEDDING_LEN)
        return GossEditItem(
            sourceStartUs = sourceStartUs,
            sourceEndUs = sourceEndUs,
            bestUs = bestUs,
            kind = kind,
            score = score,
            focusX = focusX,
            focusY = focusY,
            look = look,
            subject = subject,
            shotType = shotType,
            facePresent = facePresent,
            embedding = embeddingAll.copyOf(maxOf(used, 0)),
        )
    }

    fun sound(buffer: ByteBuffer): GossSoundDescriptor {
        val grid = beatGrid(buffer)
        val firstSectionUs = buffer.long
        val look = vibe(buffer)
        val id = buffer.int
        buffer.int
        val sectionsAll = LongArray(Gosslens.EDIT_MAX_SECTIONS) { buffer.long }
        val sectionLen = minOf(buffer.int, Gosslens.EDIT_MAX_SECTIONS)
        val phraseBars = buffer.int
        val accentAll = FloatArray(Gosslens.EDIT_MAX_ACCENT) { buffer.float }
        val accentLen = minOf(buffer.int, Gosslens.EDIT_MAX_ACCENT)
        return GossSoundDescriptor(
            grid = grid,
            firstSectionUs = firstSectionUs,
            look = look,
            id = id,
            sectionsUs = sectionsAll.copyOf(maxOf(sectionLen, 0)),
            phraseBars = phraseBars,
            accent = accentAll.copyOf(maxOf(accentLen, 0)),
        )
    }

    fun writeSound(
        buffer: ByteBuffer,
        sound: GossSoundDescriptor,
    ) {
        buffer.rewind()
        buffer.putFloat(sound.grid.tempoBpm)
        buffer.putFloat(sound.grid.confidence)
        buffer.putLong(sound.grid.firstBeatUs)
        buffer.putLong(sound.grid.beatPeriodUs)
        buffer.putLong(sound.grid.durationUs)
        buffer.putInt(sound.grid.beatCount)
        buffer.putInt(sound.grid.beatsPerBar)
        buffer.putInt(sound.grid.downbeatIndex)
        buffer.putInt(sound.grid.sectionCount)
        buffer.putLong(sound.firstSectionUs)
        buffer.putFloat(sound.look.energy)
        buffer.putFloat(sound.look.pace)
        buffer.putFloat(sound.look.brightness)
        buffer.putFloat(sound.look.warmth)
        buffer.putInt(sound.id)
        buffer.putInt(0)
        for (i in 0 until Gosslens.EDIT_MAX_SECTIONS) {
            buffer.putLong(if (i < sound.sectionsUs.size) sound.sectionsUs[i] else 0L)
        }
        buffer.putInt(minOf(sound.sectionsUs.size, Gosslens.EDIT_MAX_SECTIONS))
        buffer.putInt(sound.phraseBars)
        for (i in 0 until Gosslens.EDIT_MAX_ACCENT) {
            buffer.putFloat(if (i < sound.accent.size) sound.accent[i] else 0f)
        }
        buffer.putInt(minOf(sound.accent.size, Gosslens.EDIT_MAX_ACCENT))
        buffer.putInt(0)
        buffer.rewind()
    }

    fun cut(buffer: ByteBuffer): GossCut {
        buffer.rewind()
        val sourceIn = buffer.long
        val sourceOut = buffer.long
        val start = buffer.long
        val end = buffer.long
        val transitionUs = buffer.long
        val item = buffer.int
        val transition = buffer.int
        val speed = buffer.float
        buffer.int
        val from = FloatArray(4) { buffer.float }
        val to = FloatArray(4) { buffer.float }
        val speedIn = buffer.float
        val speedOut = buffer.float
        val exposure = buffer.float
        val whiteBalance = buffer.float
        val gain = buffer.float
        val viaAll = Array(Gosslens.EDIT_MAX_VIA) { FloatArray(4) { buffer.float } }
        val viaCount = minOf(buffer.int, Gosslens.EDIT_MAX_VIA)
        return GossCut(
            sourceIn,
            sourceOut,
            start,
            end,
            transitionUs,
            item,
            transition,
            speed,
            from,
            to,
            speedIn,
            speedOut,
            exposure,
            whiteBalance,
            gain,
            viaAll.copyOfRange(0, maxOf(viaCount, 0)),
        )
    }

    fun captionSpan(buffer: ByteBuffer): GossCaptionSpan {
        val cut = buffer.int
        buffer.int
        val startUs = buffer.long
        val endUs = buffer.long
        val said = ByteArray(Gosslens.CAPTION_MAX_TEXT) { buffer.get() }
        val saidLen = minOf(buffer.int, Gosslens.CAPTION_MAX_TEXT)
        val confidence = buffer.float
        val tag = ByteArray(Gosslens.CAPTION_MAX_LANGUAGE) { buffer.get() }
        val tagLen = minOf(buffer.int, Gosslens.CAPTION_MAX_LANGUAGE)
        val clipped = buffer.int
        return GossCaptionSpan(
            cut = cut,
            startUs = startUs,
            endUs = endUs,
            text = String(said, 0, maxOf(saidLen, 0), Charsets.UTF_8),
            confidence = confidence,
            language = String(tag, 0, maxOf(tagLen, 0), Charsets.UTF_8),
            clipped = clipped != 0,
        )
    }

    fun plan(buffer: ByteBuffer): GossPlan {
        buffer.rewind()
        return GossPlan(
            durationUs = buffer.long,
            soundStartUs = buffer.long,
            tempoBpm = buffer.float,
            sound = buffer.int,
            soundId = buffer.int,
            cutCount = buffer.int,
            match = buffer.float,
            seed = buffer.int,
            templateIndex = buffer.int,
        )
    }

    fun projectClip(buffer: ByteBuffer): GossProjectClip {
        buffer.rewind()
        val nameBytes = ByteArray(64)
        buffer.get(nameBytes)
        val nameLen = buffer.int
        val kind = buffer.int
        buffer.position(72)
        val start = buffer.long
        val end = buffer.long
        val rate = buffer.long
        val mediaBytes = ByteArray(128)
        buffer.get(mediaBytes)
        val mediaLen = buffer.int
        val present = buffer.int != 0
        return GossProjectClip(
            name = String(nameBytes, 0, minOf(nameLen, 64), Charsets.UTF_8),
            kind = kind,
            sourceStartValue = start,
            sourceEndValue = end,
            sourceRate = rate,
            media = String(mediaBytes, 0, minOf(mediaLen, 128), Charsets.UTF_8),
            mediaPresent = present,
        )
    }

    fun autoCutFrame(buffer: ByteBuffer): GossAutoCutFrame {
        buffer.rewind()
        val fromValid = buffer.int != 0
        val toValid = buffer.int != 0
        val fromItem = buffer.int
        val fromCut = buffer.int
        val toItem = buffer.int
        val toCut = buffer.int
        buffer.position(24)
        val fromSource = buffer.long
        val toSource = buffer.long
        val fromRect = FloatArray(4) { buffer.float }
        val toRect = FloatArray(4) { buffer.float }
        val fromSpeed = buffer.float
        val toSpeed = buffer.float
        return GossAutoCutFrame(
            from = if (fromValid) GossAutoCutSide(fromItem, fromCut, fromSource, fromRect, fromSpeed) else null,
            to = if (toValid) GossAutoCutSide(toItem, toCut, toSource, toRect, toSpeed) else null,
            transition = buffer.int,
            progress = buffer.float,
        )
    }

    fun template(buffer: ByteBuffer): GossEditTemplate {
        buffer.rewind()
        val id = name(buffer, 48)
        val displayName = name(buffer, 48)
        val cadenceAll = FloatArray(16) { buffer.float }
        val transitionsAll = IntArray(8) { buffer.int }
        val beatsAll = FloatArray(8) { buffer.float }
        val cadenceLen = minOf(buffer.int, 16)
        val transitionLen = minOf(buffer.int, 8)
        return GossEditTemplate(
            id = id,
            displayName = displayName,
            cadence = cadenceAll.copyOf(cadenceLen),
            transitions = transitionsAll.copyOf(transitionLen),
            transitionBeats = beatsAll.copyOf(transitionLen),
            minClips = buffer.int,
            maxClips = buffer.int,
            photoMotion = buffer.int,
            start = buffer.int,
            motionAmount = buffer.float,
            speed = buffer.float,
            tempoMin = buffer.float,
            tempoMax = buffer.float,
            energyMin = buffer.float,
            energyMax = buffer.float,
            version = versionAt(buffer),
        )
    }

    private fun versionAt(buffer: ByteBuffer): String {
        buffer.position(312)
        return name(buffer, 16)
    }

    private fun name(
        buffer: ByteBuffer,
        length: Int,
    ): String {
        val bytes = ByteArray(length)
        buffer.get(bytes)
        var end = 0
        while (end < length && bytes[end].toInt() != 0) end++
        return String(bytes, 0, end, Charsets.UTF_8)
    }
}

/** One automatic edit. Measurements are kept, so asking for another template
 * re-plans without touching a pixel again. */
class GossAutoCut internal constructor(
    private val engine: GossEngine,
    val handle: Int,
) : AutoCloseable {
    private var closed = false
    private val itemBuffer: ByteBuffer = direct(Gosslens.EDIT_ITEM_BYTES)
    private val soundBuffer: ByteBuffer = direct(Gosslens.SOUND_BYTES)
    private val shotBuffer: ByteBuffer = direct(Gosslens.SHOT_BYTES)
    private val cutBuffer: ByteBuffer = direct(Gosslens.CUT_BYTES)
    private val planBuffer: ByteBuffer = direct(Gosslens.PLAN_BYTES)
    private val vibeBuffer: ByteBuffer = direct(Gosslens.VIBE_BYTES)

    private fun direct(bytes: Int): ByteBuffer = ByteBuffer.allocateDirect(bytes).order(ByteOrder.nativeOrder())

    /** Adds a still, measured as it arrives. The item index is what a cut
     * names and what a hint addresses; -1 means it was refused. */
    fun addPhoto(
        rgba: ByteBuffer,
        width: Int,
        height: Int,
    ): Int = Gosslens.nativeAutoCutAddPhoto(engine.handle, handle, rgba, width, height)

    /** Opens a clip item; its frames go in through [clipFrame] in time order. */
    fun addClip(): Int = Gosslens.nativeAutoCutAddClip(engine.handle, handle)

    /** Feeds one decoded frame of a clip item. */
    fun clipFrame(
        item: Int,
        rgba: ByteBuffer,
        width: Int,
        height: Int,
        timestampUs: Long,
    ): Boolean = Gosslens.nativeAutoCutClipFrame(engine.handle, handle, item, rgba, width, height, timestampUs) == 0

    /** Overrides what the engine measured, which is where a model's answer
     * goes: a tracked subject's centre, a learned aesthetic score, a tagger's
     * read of the feel. A negative focus or score leaves that one as
     * measured. */
    fun setHint(
        item: Int,
        focusX: Float = -1f,
        focusY: Float = -1f,
        score: Float = -1f,
        look: GossVibe? = null,
    ): Boolean {
        var buffer: ByteBuffer? = null
        if (look != null) {
            vibeBuffer.rewind()
            vibeBuffer.putFloat(look.energy)
            vibeBuffer.putFloat(look.pace)
            vibeBuffer.putFloat(look.brightness)
            vibeBuffer.putFloat(look.warmth)
            vibeBuffer.rewind()
            buffer = vibeBuffer
        }
        return Gosslens.nativeAutoCutSetHint(engine.handle, handle, item, focusX, focusY, score, buffer) == 0
    }

    /** Offers a track as raw samples, analysed on the spot. */
    fun addSound(
        id: Int,
        samples: java.nio.FloatBuffer,
        frameCount: Int,
        sampleRate: Int,
        channels: Int,
    ): Int = Gosslens.nativeAutoCutAddSound(engine.handle, handle, id, samples, frameCount, sampleRate, channels)

    /** Offers a track as the descriptor analyzeSound produced, which is how a
     * catalogue of thousands is ranked with no audio on the device. */
    fun addSound(sound: GossSoundDescriptor): Int {
        GossEditLayout.writeSound(soundBuffer, sound)
        return Gosslens.nativeAutoCutAddSoundDescriptor(engine.handle, handle, soundBuffer)
    }

    /** Reads back a track's descriptor, so a host caches what the engine
     * worked out and never analyses that track again. */
    fun soundAt(index: Int): GossSoundDescriptor? {
        if (Gosslens.nativeAutoCutSoundAt(engine.handle, handle, index, soundBuffer) != 0) return null
        return GossEditLayout.sound(soundBuffer)
    }

    /** Reads back what the engine measured for one item, hints included. */
    fun itemAt(index: Int): GossEditItem? {
        if (Gosslens.nativeAutoCutItemAt(engine.handle, handle, index, itemBuffer) != 0) return null
        return GossEditLayout.item(itemBuffer)
    }

    /** How many shots a clip item was found to hold. A photo holds none. */
    fun shotCount(item: Int): Int = Gosslens.nativeAutoCutShotCount(engine.handle, handle, item)

    /** One shot of a clip item, so an editor builds a shot list without
     * planning a cut. */
    fun shotAt(
        item: Int,
        index: Int,
    ): GossShot? {
        if (Gosslens.nativeAutoCutShotAt(engine.handle, handle, item, index, shotBuffer) != 0) return null
        return GossEditLayout.shot(shotBuffer)
    }

    /** Builds the edit. An empty template id lets the engine choose the
     * template that suits the media and the music, and AUTOCUT_NO_SOUND lets
     * it choose the track. */
    fun plan(
        templateId: String = "",
        soundIndex: Int = Gosslens.AUTOCUT_NO_SOUND,
        seed: Int = 0,
    ): GossPlan? {
        val bytes = templateId.toByteArray(Charsets.UTF_8)
        val idBuffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        idBuffer.put(bytes)
        idBuffer.rewind()
        val status =
            Gosslens.nativeAutoCutPlan(
                engine.handle,
                handle,
                idBuffer,
                bytes.size,
                soundIndex,
                seed,
                planBuffer,
            )
        if (status != 0) return null
        return GossEditLayout.plan(planBuffer)
    }

    /** One cut of the plan the last call built. */
    fun cutAt(index: Int): GossCut? {
        if (Gosslens.nativeAutoCutCutAt(engine.handle, handle, index, cutBuffer) != 0) return null
        return GossEditLayout.cut(cutBuffer)
    }

    /** Every cut of a plan, in order. */
    fun cuts(plan: GossPlan): List<GossCut> {
        val out = ArrayList<GossCut>(plan.cutCount)
        for (i in 0 until plan.cutCount) {
            cutAt(i)?.let { out.add(it) }
        }
        return out
    }

    /** Attaches a model that measures what the engine cannot; it runs on every
     * still added after this and on a clip's sharpest frame, writing only the
     * hints the binding names. [tensor], [index] and [map] are indexed by the
     * AUTOCUT_HINT constants; -1 leaves a hint as measured, map 1 is logistic. */
    fun attachModel(
        model: ByteBuffer,
        modelLen: Int,
        tensor: IntArray,
        index: IntArray,
        map: IntArray = IntArray(0),
        inputRange: Int = 0,
        threads: Int = 1,
        inputMean: FloatArray = floatArrayOf(0f, 0f, 0f),
        inputStd: FloatArray = floatArrayOf(1f, 1f, 1f),
        subjectTensor: IntArray = IntArray(0),
        subjectIndex: IntArray = IntArray(0),
        shotTypeTensor: Int = -1,
        shotTypeIndex: Int = 0,
        faceTensor: Int = -1,
        faceIndex: Int = 0,
        faceLogit: Int = 0,
        embeddingTensor: Int = -1,
        embeddingIndex: Int = 0,
        embeddingCount: Int = 0,
    ): Boolean {
        val binding = ByteBuffer.allocateDirect(Gosslens.AUTOCUT_MODEL_BYTES).order(ByteOrder.nativeOrder())
        for (i in 0 until Gosslens.AUTOCUT_HINT_COUNT) binding.putInt(tensor.getOrElse(i) { -1 })
        for (i in 0 until Gosslens.AUTOCUT_HINT_COUNT) binding.putInt(index.getOrElse(i) { 0 })
        for (i in 0 until Gosslens.AUTOCUT_HINT_COUNT) binding.putInt(map.getOrElse(i) { 0 })
        binding.putInt(inputRange)
        binding.putInt(threads)
        for (i in 0 until 3) binding.putFloat(inputMean.getOrElse(i) { 0f })
        for (i in 0 until 3) binding.putFloat(inputStd.getOrElse(i) { 1f })
        // A slot left at zero would name tensor zero, so what a model does not
        // emit is written as -1 rather than left to the buffer.
        for (i in 0 until 4) binding.putInt(subjectTensor.getOrElse(i) { -1 })
        for (i in 0 until 4) binding.putInt(subjectIndex.getOrElse(i) { 0 })
        binding.putInt(shotTypeTensor)
        binding.putInt(shotTypeIndex)
        binding.putInt(faceTensor)
        binding.putInt(faceIndex)
        binding.putInt(faceLogit)
        binding.putInt(embeddingTensor)
        binding.putInt(embeddingIndex)
        binding.putInt(embeddingCount)
        binding.putInt(0)
        binding.rewind()
        return Gosslens.nativeAutoCutAttachModel(engine.handle, handle, model, modelLen, binding) == 0
    }

    /** Gives one item the richer read a learned pass would otherwise fill: the
     * subject box, the shot type, whether a face is in frame, and the
     * embedding similarity between shots is measured on. */
    fun setShotHint(
        item: Int,
        subject: FloatArray,
        shotType: Int = Gosslens.SHOT_UNKNOWN,
        facePresent: Boolean = false,
        embedding: FloatArray = FloatArray(0),
    ): Boolean {
        val hint = ByteBuffer.allocateDirect(Gosslens.SHOT_HINT_BYTES).order(ByteOrder.nativeOrder())
        for (i in 0 until 4) hint.putFloat(subject.getOrElse(i) { if (i < 2) 0f else 1f })
        hint.putInt(shotType)
        hint.putInt(if (facePresent) 1 else 0)
        val used = minOf(embedding.size, Gosslens.EDIT_EMBEDDING_LEN)
        for (i in 0 until Gosslens.EDIT_EMBEDDING_LEN) hint.putFloat(embedding.getOrElse(i) { 0f })
        hint.putInt(used)
        hint.putInt(0)
        hint.rewind()
        return Gosslens.nativeAutoCutSetShotHint(engine.handle, handle, item, hint) == 0
    }

    /** Attaches a recogniser that hears a clip's own sound, with the dictionary
     * its classes name, one token a line and the blank left out. What it says
     * is decoded and placed as caption spans; a host that already has a
     * recogniser calls addCaption instead. */
    fun attachRecognizer(
        model: ByteBuffer,
        modelLen: Int,
        dictionary: String,
        logitsTensor: Int,
        classCount: Int,
        timeSteps: Int,
        sampleRate: Int = 16000,
        windowSamples: Int = 16000,
        hopSamples: Int = 8000,
    ): Boolean {
        val tokens = dictionary.toByteArray(Charsets.UTF_8)
        val dict = ByteBuffer.allocateDirect(maxOf(tokens.size, 1)).order(ByteOrder.nativeOrder())
        dict.put(tokens)
        dict.rewind()
        val binding = ByteBuffer.allocateDirect(Gosslens.RECOGNIZER_BYTES).order(ByteOrder.nativeOrder())
        binding.putInt(logitsTensor)
        binding.putInt(classCount)
        binding.putInt(timeSteps)
        binding.putInt(sampleRate)
        binding.putInt(windowSamples)
        binding.putInt(hopSamples)
        binding.putInt(0)
        binding.rewind()
        return Gosslens.nativeAutoCutAttachRecognizer(engine.handle, handle, model, modelLen, dict, tokens.size, binding) == 0
    }

    /** Attaches the second graph of a recogniser that ships in two: a frontend
     * over the waveform and a head that answers the class scores. */
    fun attachRecognizerHead(
        model: ByteBuffer,
        modelLen: Int,
    ): Boolean = Gosslens.nativeAutoCutAttachRecognizerHead(engine.handle, handle, model, modelLen) == 0

    /** Attaches a translator over the recogniser already attached: a decoder
     * model and the tokens it emits, one a line. Each window the recogniser
     * hears is then written in the translator's language, and the two
     * confidences compound. */
    fun attachTranslator(
        model: ByteBuffer,
        modelLen: Int,
        tokens: String,
        memoryTensor: Int,
        language: String,
        confidence: Float = 1f,
        bos: Int = 0,
        eos: Int = 0,
        maxTokens: Int = 64,
    ): Boolean {
        val vocab = tokens.toByteArray(Charsets.UTF_8)
        val toks = ByteBuffer.allocateDirect(maxOf(vocab.size, 1)).order(ByteOrder.nativeOrder())
        toks.put(vocab)
        toks.rewind()
        val tag = language.toByteArray(Charsets.UTF_8)
        val tagLen = minOf(tag.size, Gosslens.CAPTION_MAX_LANGUAGE)
        val binding = ByteBuffer.allocateDirect(Gosslens.TRANSLATOR_BYTES).order(ByteOrder.nativeOrder())
        binding.putInt(memoryTensor)
        binding.putInt(bos)
        binding.putInt(eos)
        binding.putInt(maxTokens)
        binding.putFloat(confidence)
        for (i in 0 until Gosslens.CAPTION_MAX_LANGUAGE) binding.put(if (i < tagLen) tag[i] else 0)
        binding.putInt(tagLen)
        binding.putInt(0)
        binding.rewind()
        return Gosslens.nativeAutoCutAttachTranslator(engine.handle, handle, model, modelLen, toks, vocab.size, binding) == 0
    }

    /** Feeds one item's own sound, in whatever pieces a host has it. */
    fun clipAudio(
        item: Int,
        samples: FloatArray,
        sampleRate: Int,
        channels: Int,
    ): Boolean {
        val buffer = ByteBuffer.allocateDirect(samples.size * 4).order(ByteOrder.nativeOrder())
        buffer.asFloatBuffer().put(samples)
        buffer.rewind()
        val frames = samples.size / maxOf(channels, 1)
        return Gosslens.nativeAutoCutClipAudio(engine.handle, handle, item, buffer, frames, sampleRate, channels) == 0
    }

    /** Declares what a caption must clear before it is drawn: the recogniser's
     * own confidence compounded with a translator's, and the languages this
     * deployment has measured itself against. An empty list takes any tag,
     * which is honest and is not the same as having measured one. */
    fun requireCaption(
        floor: Float,
        languages: List<String> = emptyList(),
    ): Boolean {
        if (languages.isEmpty()) {
            return Gosslens.nativeAutoCutRequireCaption(engine.handle, handle, floor, null, 0) == 0
        }
        val bytes = languages.joinToString(",").toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        buffer.rewind()
        return Gosslens.nativeAutoCutRequireCaption(engine.handle, handle, floor, buffer, bytes.size) == 0
    }

    /** Adds what a recogniser heard against one item, on that item's own clock.
     * A translation confidence above zero says the text is a translator's, and
     * the two compound. */
    fun addCaption(
        item: Int,
        startUs: Long,
        endUs: Long,
        text: String,
        confidence: Float,
        language: String = "",
        translation: Float = 0f,
    ): Boolean {
        val said = text.toByteArray(Charsets.UTF_8)
        val saidLen = minOf(said.size, Gosslens.CAPTION_MAX_TEXT)
        val tag = language.toByteArray(Charsets.UTF_8)
        val tagLen = minOf(tag.size, Gosslens.CAPTION_MAX_LANGUAGE)
        val buffer = ByteBuffer.allocateDirect(Gosslens.CAPTION_BYTES).order(ByteOrder.nativeOrder())
        buffer.putInt(item)
        buffer.putInt(0)
        buffer.putLong(startUs)
        buffer.putLong(endUs)
        for (i in 0 until Gosslens.CAPTION_MAX_TEXT) buffer.put(if (i < saidLen) said[i] else 0)
        buffer.putInt(saidLen)
        buffer.putFloat(confidence)
        for (i in 0 until Gosslens.CAPTION_MAX_LANGUAGE) buffer.put(if (i < tagLen) tag[i] else 0)
        buffer.putInt(tagLen)
        buffer.putFloat(translation)
        buffer.rewind()
        return Gosslens.nativeAutoCutAddCaption(engine.handle, handle, buffer) == 0
    }

    /** The caption spans the plan placed, each on the reel's own clock and
     * naming the cut it belongs to. */
    fun captions(): List<GossCaptionSpan> {
        val count = Gosslens.nativeAutoCutCaptions(engine.handle, handle, null, 0)
        if (count <= 0) return emptyList()
        val buffer =
            ByteBuffer
                .allocateDirect(Gosslens.CAPTION_SPAN_BYTES * count)
                .order(ByteOrder.nativeOrder())
        val written = Gosslens.nativeAutoCutCaptions(engine.handle, handle, buffer, count)
        if (written <= 0) return emptyList()
        buffer.rewind()
        return (0 until minOf(written, count)).map { GossEditLayout.captionSpan(buffer) }
    }

    /** The plan as an OpenTimelineIO document, or null when it cannot be
     * written. */
    fun timeline(sourcePrefix: String = "item"): String? {
        val prefixBytes = sourcePrefix.toByteArray(Charsets.UTF_8)
        val prefix = ByteBuffer.allocateDirect(maxOf(prefixBytes.size, 1)).order(ByteOrder.nativeOrder())
        prefix.put(prefixBytes)
        prefix.rewind()
        val needed = Gosslens.nativeAutoCutToOtio(engine.handle, handle, prefix, prefixBytes.size, null, 0)
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeAutoCutToOtio(engine.handle, handle, prefix, prefixBytes.size, out, needed) < 0) return null
        val bytes = ByteArray(needed)
        out.rewind()
        out.get(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    /** Compares one reading to a threshold, or abstains: 0 below, 1 above,
     * 2 abstain. A reading nothing measured always abstains. */
    fun readingDecide(
        score: Float,
        calibrated: Boolean,
        threshold: Float,
    ): Int = Gosslens.nativeReadingDecide(score, if (calibrated) 1 else 0, threshold)

    /** A whole RGBA8 frame moved between colour spaces and transfer
     * functions, alpha carried untouched. */
    fun colorConvertFrame(
        fromSpace: Int,
        fromTransfer: Int,
        toSpace: Int,
        toTransfer: Int,
        toneMapPeak: Double,
        width: Int,
        height: Int,
        rgba: ByteBuffer,
    ): ByteBuffer? {
        val count = width * height * 4
        if (count <= 0) return null
        val out = ByteBuffer.allocateDirect(count).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeColorConvertFrame(fromSpace, fromTransfer, toSpace, toTransfer, toneMapPeak, width, height, rgba, out) != 0) return null
        return out
    }

    /** A subsampled chroma plane read back at full resolution, at the siting
     * the standard states. */
    fun colorUpsampleChroma(
        width: Int,
        height: Int,
        sampling: Int,
        siting: Int,
        plane: ByteBuffer,
    ): ByteBuffer? {
        val full = width * height
        if (full <= 0) return null
        val out = ByteBuffer.allocateDirect(full).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeColorUpsampleChroma(width, height, sampling, siting, plane, out) != 0) return null
        return out
    }

    /** A chroma plane written at its subsampled size. */
    fun colorDownsampleChroma(
        width: Int,
        height: Int,
        sampling: Int,
        plane: ByteBuffer,
    ): ByteBuffer? {
        val planeWidth = if (sampling == 0) width else (width + 1) / 2
        val planeHeight = if (sampling == 2) (height + 1) / 2 else height
        val needed = planeWidth * planeHeight
        if (needed <= 0) return null
        val out = ByteBuffer.allocateDirect(needed).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeColorDownsampleChroma(width, height, sampling, plane, out) != 0) return null
        return out
    }

    /** A frame drawn the way it is meant to be seen, by the arrangement a file
     * carries. A quarter turn swaps the frame's own axes. */
    fun colorOrientFrame(
        width: Int,
        height: Int,
        orientation: Int,
        rgba: ByteBuffer,
    ): Triple<ByteBuffer, Int, Int>? {
        val sizes = ByteBuffer.allocateDirect(8).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeColorOrientFrame(width, height, orientation, null, null, sizes) != 0) return null
        sizes.rewind()
        val outWidth = sizes.int
        val outHeight = sizes.int
        val count = outWidth * outHeight * 4
        if (count <= 0) return null
        val out = ByteBuffer.allocateDirect(count).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeColorOrientFrame(width, height, orientation, rgba, out, sizes) != 0) return null
        return Triple(out, outWidth, outHeight)
    }

    /** One RGB triple moved between colour spaces and transfer functions
     * through linear light. Values are 0..1, clamped to the destination. */
    fun colorConvert(
        fromSpace: Int,
        fromTransfer: Int,
        toSpace: Int,
        toTransfer: Int,
        rgb: FloatArray,
    ): FloatArray? {
        if (rgb.size != 3) return null
        val input = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        val out = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        input.asFloatBuffer().put(rgb)
        if (Gosslens.nativeColorConvert(fromSpace, fromTransfer, toSpace, toTransfer, input, out) != 0) return null
        val held = FloatArray(3)
        out.asFloatBuffer().get(held)
        return held
    }

    /** One frame of a join composed on the CPU, as RGBA8. Either side may be
     * null, which is what the ends of a join look like. */
    fun compositeJoin(
        transition: Int,
        progress: Float,
        width: Int,
        height: Int,
        from: ByteBuffer?,
        to: ByteBuffer?,
    ): ByteBuffer? {
        val count = width * height * 4
        if (count <= 0) return null
        val out = ByteBuffer.allocateDirect(count).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeCompositeJoin(transition, progress, width, height, from, to, out) != 0) return null
        return out
    }

    /** One source colour over one backdrop colour, by the W3C compositing and
     * blending formulas. Colours are non-premultiplied RGBA in 0..1. */
    fun compositeBlend(
        mode: Int,
        backdrop: FloatArray,
        source: FloatArray,
    ): FloatArray? {
        if (backdrop.size != 4 || source.size != 4) return null
        val b = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        val s = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        val o = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        b.asFloatBuffer().put(backdrop)
        s.asFloatBuffer().put(source)
        if (Gosslens.nativeCompositeBlend(mode, b, s, o) != 0) return null
        val out = FloatArray(4)
        o.asFloatBuffer().get(out)
        return out
    }

    /** One frame of an offline export from rendered pixels and the timestamp
     * it belongs at. A stride of zero means tightly packed. */
    fun recordingSubmitRgba(
        rgba: ByteBuffer,
        stride: Int,
        timestampUs: Long,
    ): Boolean = Gosslens.nativeRecordingSubmitRgba(engine.handle, rgba, stride, timestampUs) == 0

    /** Whether a package is the one its author signed, which is what a host
     * asks before anything inside it runs. */
    fun verifyPackage(
        bytes: ByteBuffer,
        publicKey: ByteBuffer,
        signature: ByteBuffer,
    ): Boolean = Gosslens.nativeLensVerifyPackage(bytes, bytes.capacity(), publicKey, publicKey.capacity(), signature, signature.capacity()) == 1

    /** A drawing drawn: every shape it carries, placed by the view box into
     * the pixels asked for, in its own colour or the gradient it names. */
    fun renderDrawing(
        document: String,
        width: Int,
        height: Int,
    ): ByteBuffer? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val count = width * height * 4
        if (count <= 0) return null
        val out = ByteBuffer.allocateDirect(count).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSvgRender(engine.handle, buffer, bytes.size, width, height, out) != 0) return null
        return out
    }

    /** One frame of an animation document, drawn: every shape layer live at
     * that frame, through its own transform, in the colour its author gave. */
    fun renderAnimationFrame(
        document: String,
        frame: Float,
        width: Int,
        height: Int,
    ): ByteBuffer? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val count = width * height * 4
        if (count <= 0) return null
        val out = ByteBuffer.allocateDirect(count).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeLottieRenderFrame(engine.handle, buffer, bytes.size, frame, width, height, out) != 0) return null
        return out
    }

    /** How many animations a dotLottie archive carries, and one of them as the
     * document it is. */
    fun lottieArchiveCount(bytes: ByteBuffer): Int = Gosslens.nativeLottieArchiveCount(bytes, bytes.capacity())

    fun lottieArchiveAnimation(
        bytes: ByteBuffer,
        index: Int,
    ): String? {
        val out = ByteBuffer.allocateDirect(1 shl 20).order(ByteOrder.nativeOrder())
        val written = Gosslens.nativeLottieArchiveAnimation(engine.handle, bytes, bytes.capacity(), index, out, out.capacity())
        if (written <= 0) return null
        val held = ByteArray(written)
        out.rewind()
        out.get(held)
        return String(held, Charsets.UTF_8)
    }

    /** The garment in one picture drawn onto the person in another, through
     * the learned transfer. Every picture is the same size, straight RGBA. */
    fun wardrobeTransfer(
        model: ByteArray,
        wearer: ByteArray,
        garment: ByteArray,
        garmentMask: ByteArray,
        width: Int,
        height: Int,
        occluder: ByteArray? = null,
    ): ByteArray? {
        val count = width * height * 4
        val held = direct(maxOf(model.size, 1))
        held.put(model).rewind()
        val worn = direct(maxOf(count, 1))
        worn.put(wearer).rewind()
        val piece = direct(maxOf(count, 1))
        piece.put(garment).rewind()
        val shape = direct(maxOf(count, 1))
        shape.put(garmentMask).rewind()
        val front =
            occluder?.let {
                val buffer = direct(maxOf(count, 1))
                buffer.put(it).rewind()
                buffer
            }
        val into = direct(maxOf(count, 1))
        if (Gosslens.nativeWardrobeTransfer(engine.handle, held, model.size, worn, piece, shape, front, width, height, into) != 0) return null
        val out = ByteArray(count)
        into.get(out)
        return out
    }

    /** A grade as the engine carries it: three slopes, three offsets, three
     * powers, a saturation, and what the document held no place for. */
    data class GossGrade(
        val slope: FloatArray,
        val offset: FloatArray,
        val power: FloatArray,
        val saturation: Float,
        val unsupported: Int,
    )

    private fun gradeBuffer(
        slope: FloatArray,
        offset: FloatArray,
        power: FloatArray,
        saturation: Float,
    ): ByteBuffer {
        val held = direct(40)
        for (i in 0 until 3) held.putFloat(i * 4, slope[i])
        for (i in 0 until 3) held.putFloat(12 + i * 4, offset[i])
        for (i in 0 until 3) held.putFloat(24 + i * 4, power[i])
        held.putFloat(36, saturation)
        return held
    }

    fun readGrade(document: String): GossGrade? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        val out = direct(44)
        if (Gosslens.nativeGradeCdlRead(engine.handle, held, bytes.size, out) != 0) return null
        return GossGrade(
            FloatArray(3) { out.getFloat(it * 4) },
            FloatArray(3) { out.getFloat(12 + it * 4) },
            FloatArray(3) { out.getFloat(24 + it * 4) },
            out.getFloat(36),
            out.getFloat(40).toInt(),
        )
    }

    fun writeGrade(
        slope: FloatArray,
        offset: FloatArray,
        power: FloatArray,
        saturation: Float,
    ): String? {
        val grade = gradeBuffer(slope, offset, power, saturation)
        val needed = Gosslens.nativeGradeCdlWrite(engine.handle, grade, null, 0)
        if (needed < 0) return null
        val out = direct(maxOf(needed, 1))
        if (Gosslens.nativeGradeCdlWrite(engine.handle, grade, out, needed) < 0) return null
        val bytes = ByteArray(needed)
        out.get(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    fun applyGrade(
        slope: FloatArray,
        offset: FloatArray,
        power: FloatArray,
        saturation: Float,
        rgb: FloatArray,
    ): FloatArray? {
        val colour = direct(12)
        for (i in 0 until 3) colour.putFloat(i * 4, rgb[i])
        if (Gosslens.nativeGradeCdlApply(gradeBuffer(slope, offset, power, saturation), colour) != 0) return null
        return FloatArray(3) { colour.getFloat(it * 4) }
    }

    fun applyLookDocument(
        document: String,
        rgb: FloatArray,
    ): FloatArray? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        val colour = direct(12)
        for (i in 0 until 3) colour.putFloat(i * 4, rgb[i])
        if (Gosslens.nativeGradeClfApply(engine.handle, held, bytes.size, colour) != 0) return null
        return FloatArray(3) { colour.getFloat(it * 4) }
    }

    /** A colour from one space of a published colour configuration to another, the files it
     *  names handed in by name. Null when a space is not in the configuration. */
    fun applyColorConfig(
        config: String,
        src: String,
        dst: String,
        references: Map<String, String>,
        rgb: FloatArray,
    ): FloatArray? {
        val bytes = config.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        val srcBytes = src.toByteArray(Charsets.UTF_8)
        val srcBuf = direct(maxOf(srcBytes.size, 1))
        srcBuf.put(srcBytes).rewind()
        val dstBytes = dst.toByteArray(Charsets.UTF_8)
        val dstBuf = direct(maxOf(dstBytes.size, 1))
        dstBuf.put(dstBytes).rewind()
        val (blob, lens, count) = referenceBlob(references)
        val colour = direct(12)
        for (i in 0 until 3) colour.putFloat(i * 4, rgb[i])
        if (Gosslens.nativeGradeConfigApply(engine.handle, held, bytes.size, srcBuf, srcBytes.size, dstBuf, dstBytes.size, blob, lens, count, colour) !=
            0
        ) {
            return null
        }
        return FloatArray(3) { colour.getFloat(it * 4) }
    }

    /** The documents a look or a configuration names, packed as one blob of name, zero, bytes
     *  and a table of the two lengths each, which is how they cross to the native side. */
    private fun referenceBlob(references: Map<String, String>): Triple<ByteBuffer, ByteBuffer, Int> {
        val names = references.keys.map { it.toByteArray(Charsets.UTF_8) }
        val docs = references.keys.map { references.getValue(it).toByteArray(Charsets.UTF_8) }
        val blobSize = names.sumOf { it.size + 1 } + docs.sumOf { it.size }
        val blob = direct(maxOf(blobSize, 1))
        val lens = direct(maxOf(names.size * 8, 1))
        for (i in names.indices) {
            blob.put(names[i]).put(0)
            blob.put(docs[i])
            lens.putInt(i * 8, names[i].size).putInt(i * 8 + 4, docs[i].size)
        }
        blob.rewind()
        return Triple(blob, lens, names.size)
    }

    /** A colour through a published look-up document whose references the host resolved,
     *  each path the document names paired with the document it names. */
    fun applyLookDocument(
        document: String,
        references: Map<String, String>,
        rgb: FloatArray,
    ): FloatArray? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        val (blob, lens, count) = referenceBlob(references)
        val colour = direct(12)
        for (i in 0 until 3) colour.putFloat(i * 4, rgb[i])
        if (Gosslens.nativeGradeClfApplyWith(engine.handle, held, bytes.size, blob, lens, count, colour) != 0) return null
        return FloatArray(3) { colour.getFloat(it * 4) }
    }

    /** A colour through the ACES reference gamut compression, or back out of it; seven
     *  parameters, thresholds, limits and the power, or null for the published ones. */
    fun compressGamut(
        rgb: FloatArray,
        params: FloatArray? = null,
        invert: Boolean = false,
    ): FloatArray? {
        if (rgb.size != 3 || (params != null && params.size != 7)) return null
        val colour = direct(12)
        for (i in 0 until 3) colour.putFloat(i * 4, rgb[i])
        val held = params?.let { p -> direct(28).also { b -> for (i in 0 until 7) b.putFloat(i * 4, p[i]) } }
        if (Gosslens.nativeGradeGamutCompress(colour, held, if (invert) 1 else 0) != 0) return null
        return FloatArray(3) { colour.getFloat(it * 4) }
    }

    fun viewProjection(
        left: Float,
        right: Float,
        up: Float,
        down: Float,
        near: Float,
        far: Float,
    ): FloatArray? {
        val angles = direct(16)
        for ((i, angle) in listOf(left, right, up, down).withIndex()) angles.putFloat(i * 4, angle)
        val out = direct(64)
        if (Gosslens.nativeXrViewProjection(angles, near, far, out) != 0) return null
        return FloatArray(16) { out.getFloat(it * 4) }
    }

    fun poseMatrix(
        orientation: FloatArray,
        position: FloatArray,
    ): FloatArray? {
        val pose = direct(28)
        for (i in 0 until 4) pose.putFloat(i * 4, orientation[i])
        for (i in 0 until 3) pose.putFloat(16 + i * 4, position[i])
        val out = direct(64)
        if (Gosslens.nativeXrPoseMatrix(pose, out) != 0) return null
        return FloatArray(16) { out.getFloat(it * 4) }
    }

    /** Which person in frame heard speech belongs to. No speaker is a real
     * answer, which is why it is nullable rather than zero. */
    data class GossSpeakerMatch(
        val speaker: Int?,
        val confidence: Float,
        val ambiguous: Boolean,
    )

    fun associateSound(
        level: Float,
        mouths: FloatArray,
        ids: IntArray,
    ): GossSpeakerMatch {
        val heard = direct(maxOf(mouths.size * 4, 1))
        for (i in mouths.indices) heard.putFloat(i * 4, mouths[i])
        val who = direct(maxOf(ids.size * 4, 1))
        for (i in ids.indices) who.putInt(i * 4, ids[i])
        val out = direct(12)
        val status = Gosslens.nativeFusionAssociateSound(level, heard, who, mouths.size, out)
        return GossSpeakerMatch(
            if (status == 0) out.getFloat(0).toInt() else null,
            out.getFloat(4),
            out.getFloat(8) != 0f,
        )
    }

    fun readingStrangeness(
        reading: FloatArray,
        mean: FloatArray,
        spread: FloatArray,
        past: Float,
    ): Pair<Float, Boolean>? {
        val read = direct(maxOf(reading.size * 4, 1))
        for (i in reading.indices) read.putFloat(i * 4, reading[i])
        val middle = direct(maxOf(mean.size * 4, 1))
        for (i in mean.indices) middle.putFloat(i * 4, mean[i])
        val width = direct(maxOf(spread.size * 4, 1))
        for (i in spread.indices) width.putFloat(i * 4, spread[i])
        val out = direct(8)
        if (Gosslens.nativeFusionReadingStrangeness(read, middle, width, reading.size, past, out) != 0) return null
        return Pair(out.getFloat(0), out.getFloat(4) != 0f)
    }

    private fun pathBuffer(path: String): Pair<ByteBuffer, Int> {
        val bytes = path.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        return Pair(held, bytes.size)
    }

    fun effectBundleCount(path: String): Int {
        val (held, size) = pathBuffer(path)
        return Gosslens.nativeFxBundleCount(held, size)
    }

    fun effectBundleIdentifier(
        path: String,
        index: Int,
    ): String? {
        val (held, size) = pathBuffer(path)
        val needed = Gosslens.nativeFxBundleIdentifier(held, size, index, null, 0)
        if (needed < 0) return null
        val out = direct(maxOf(needed, 1))
        if (Gosslens.nativeFxBundleIdentifier(held, size, index, out, needed) < 0) return null
        val bytes = ByteArray(needed)
        out.get(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    fun effectBundleRender(
        path: String,
        index: Int,
        width: Int,
        height: Int,
        rgba: ByteArray,
    ): ByteArray? {
        val (held, size) = pathBuffer(path)
        val from = direct(maxOf(rgba.size, 1))
        from.put(rgba).rewind()
        val into = direct(maxOf(width * height * 4, 1))
        if (Gosslens.nativeFxBundleRender(engine.handle, held, size, index, width, height, from, into) != 0) return null
        val out = ByteArray(width * height * 4)
        into.get(out)
        return out
    }

    /** A frame through one effect of a published bundle over a window of the caller's, cut to
     *  the frame and walked in tiles of the side given, or whole with a side of zero. */
    fun effectBundleRenderWindow(
        path: String,
        index: Int,
        width: Int,
        height: Int,
        rgba: ByteArray,
        window: IntArray,
        tile: Int,
    ): ByteArray? {
        if (window.size != 4) return null
        val (held, size) = pathBuffer(path)
        val from = direct(maxOf(rgba.size, 1))
        from.put(rgba).rewind()
        val into = direct(maxOf(width * height * 4, 1))
        val box = direct(16)
        for (i in 0 until 4) box.putInt(i * 4, window[i])
        if (Gosslens.nativeFxBundleRenderWindow(engine.handle, held, size, index, width, height, from, into, box, tile) != 0) return null
        val out = ByteArray(width * height * 4)
        into.get(out)
        return out
    }

    /** Whether one effect of a published bundle carries an overlay interact, which this host
     *  names rather than draws. Null when the bundle cannot be read. */
    fun effectBundleOverlay(
        path: String,
        index: Int,
    ): Boolean? {
        val (held, size) = pathBuffer(path)
        val meta = direct(4)
        if (Gosslens.nativeFxBundleOverlay(engine.handle, held, size, index, meta) != 0) return null
        return meta.getInt(0) != 0
    }

    /** One mesh a scene document carries: the points, how many corners each
     * face has, which point each corner is, and the transform the prim
     * carries. The counts come back first, so the buffers are sized from the
     * document rather than guessed. */
    fun sceneMesh(
        document: String,
        index: Int,
    ): GossSceneMesh? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val held = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(java.nio.ByteOrder.nativeOrder())
        held.put(bytes).rewind()
        val counts = ByteBuffer.allocateDirect(12).order(java.nio.ByteOrder.nativeOrder())
        val transform = ByteBuffer.allocateDirect(64).order(java.nio.ByteOrder.nativeOrder())
        if (Gosslens.nativeSceneMesh(engine.handle, held, bytes.size, index, null, null, null, counts, transform) != 0) return null
        counts.rewind()
        val pointCount = counts.getInt(0)
        val faceCount = counts.getInt(4)
        val indexCount = counts.getInt(8)
        val points = ByteBuffer.allocateDirect(maxOf(pointCount, 1) * 4).order(java.nio.ByteOrder.nativeOrder())
        val faceCounts = ByteBuffer.allocateDirect(maxOf(faceCount, 1) * 4).order(java.nio.ByteOrder.nativeOrder())
        val indices = ByteBuffer.allocateDirect(maxOf(indexCount, 1) * 4).order(java.nio.ByteOrder.nativeOrder())
        if (Gosslens.nativeSceneMesh(engine.handle, held, bytes.size, index, points, faceCounts, indices, counts, transform) != 0) return null
        points.rewind()
        faceCounts.rewind()
        indices.rewind()
        transform.rewind()
        return GossSceneMesh(
            FloatArray(pointCount) { points.getFloat(it * 4) },
            IntArray(faceCount) { faceCounts.getInt(it * 4) },
            IntArray(indexCount) { indices.getInt(it * 4) },
            FloatArray(16) { transform.getFloat(it * 4) },
        )
    }

    fun readScene(document: String): GossSceneRead? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val raw = ByteBuffer.allocateDirect(Gosslens.SCENE_READ_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeSceneReadUsd(engine.handle, buffer, bytes.size, raw) != 0) return null
        raw.rewind()
        return GossSceneRead(raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.int, raw.float)
    }

    /** Gives the engine a scene layer by the name other layers use for it, so a
     * stage read afterwards composes its sublayers, references and payloads
     * from it. A name given twice keeps the later text. */
    fun provideSceneLayer(
        name: String,
        document: String,
    ): Boolean {
        val nameBytes = name.toByteArray(Charsets.UTF_8)
        val held = ByteBuffer.allocateDirect(maxOf(nameBytes.size, 1)).order(ByteOrder.nativeOrder())
        held.put(nameBytes).rewind()
        val bytes = document.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        return Gosslens.nativeSceneUsdLayer(engine.handle, held, nameBytes.size, buffer, bytes.size) == 0
    }

    /** One camera out of a scene document: eight numbers in the schema's units and its
     *  transform. Null when there is no such camera. */
    fun sceneCamera(
        document: String,
        index: Int,
    ): Pair<FloatArray, FloatArray>? = scenePrim(document, index, light = false)

    /** One light out of a scene document: its shape, intensity, exposure, colour, radius and
     *  cone angle, with its transform. Null when there is no such light. */
    fun sceneLight(
        document: String,
        index: Int,
    ): Pair<FloatArray, FloatArray>? = scenePrim(document, index, light = true)

    private fun scenePrim(
        document: String,
        index: Int,
        light: Boolean,
    ): Pair<FloatArray, FloatArray>? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        val values = direct(32)
        val transform = direct(64)
        if (Gosslens.nativeScenePrim(engine.handle, held, bytes.size, index, if (light) 1 else 0, values, transform) != 0) return null
        return Pair(FloatArray(8) { values.getFloat(it * 4) }, FloatArray(16) { transform.getFloat(it * 4) })
    }

    /** One skinned mesh's binding: joint indices and weights, so many per point, with how many
     *  influences each point carries. Null when there is no such mesh. */
    fun sceneSkin(
        document: String,
        index: Int,
    ): Triple<IntArray, FloatArray, Int>? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        val counts = direct(12)
        if (Gosslens.nativeSceneSkin(engine.handle, held, bytes.size, index, null, null, counts) != 0) return null
        val indexCount = counts.getInt(0)
        val weightCount = counts.getInt(4)
        val indices = direct(maxOf(indexCount, 1) * 4)
        val weights = direct(maxOf(weightCount, 1) * 4)
        if (Gosslens.nativeSceneSkin(engine.handle, held, bytes.size, index, indices, weights, counts) != 0) return null
        return Triple(IntArray(indexCount) { indices.getInt(it * 4) }, FloatArray(weightCount) { weights.getFloat(it * 4) }, counts.getInt(8))
    }

    /** One skeleton: the rest and bind transforms of every joint, sixteen numbers each, and the
     *  skeleton's own transform. Null when there is no such skeleton. */
    fun sceneSkeleton(
        document: String,
        index: Int,
    ): GossSceneSkeleton? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val held = direct(maxOf(bytes.size, 1))
        held.put(bytes).rewind()
        val counts = direct(4)
        val transform = direct(64)
        if (Gosslens.nativeSceneSkeleton(engine.handle, held, bytes.size, index, null, null, counts, transform) != 0) return null
        val joints = counts.getInt(0)
        val rest = direct(maxOf(joints * 16, 1) * 4)
        val bind = direct(maxOf(joints * 16, 1) * 4)
        if (Gosslens.nativeSceneSkeleton(engine.handle, held, bytes.size, index, rest, bind, counts, transform) != 0) return null
        return GossSceneSkeleton(
            joints,
            FloatArray(joints * 16) { rest.getFloat(it * 4) },
            FloatArray(joints * 16) { bind.getFloat(it * 4) },
            FloatArray(16) {
                transform.getFloat(it * 4)
            },
        )
    }

    /** Lets every provided scene layer go, so the next stage read composes from
     * nothing but its own text. */
    fun forgetSceneLayers(): Boolean = Gosslens.nativeSceneUsdForgetLayers(engine.handle) == 0

    /** A stage read from its text, binary crate or package with the layers provided, written
     *  as a binary crate layer. Null when the document cannot be read. */
    fun writeSceneCrate(document: ByteArray): ByteArray? {
        val held = direct(maxOf(document.size, 1))
        held.put(document).rewind()
        val meta = direct(4)
        if (Gosslens.nativeSceneUsdWrite(engine.handle, held, document.size, null, 0, meta) != 0) return null
        val needed = meta.getInt(0)
        if (needed <= 0) return null
        val out = direct(needed)
        if (Gosslens.nativeSceneUsdWrite(engine.handle, held, document.size, out, needed, meta) != 0) return null
        val bytes = ByteArray(needed)
        out.get(bytes)
        return bytes
    }

    /** The imported material as the JSON a lens carries, so a document is
     * packaged and drawn the way an authored material is. */
    fun materialXToGlf(document: String): String? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val out = ByteBuffer.allocateDirect(1 shl 16).order(ByteOrder.nativeOrder())
        val written = Gosslens.nativeMaterialXToGlf(engine.handle, buffer, bytes.size, out, out.capacity())
        if (written <= 0) return null
        val held = ByteArray(written)
        out.rewind()
        out.get(held)
        return String(held, Charsets.UTF_8)
    }

    fun readMaterialX(document: String): IntArray? {
        val bytes = document.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes).rewind()
        val out = ByteBuffer.allocateDirect(16).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeMaterialReadMaterialX(engine.handle, buffer, bytes.size, out) != 0) return null
        out.rewind()
        return intArrayOf(out.int, out.int, out.int, out.int)
    }

    /** A time resolved against a timing: whether the animation applies, the
     * eased progress to read a value at, and the iteration it fell in. */
    fun timingProgress(
        timing: ByteBuffer,
        localUs: Long,
    ): Triple<Boolean, Float, Int>? {
        val out = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeTimingProgress(timing, localUs, out) != 0) return null
        out.rewind()
        val progress = out.float
        val iteration = out.int
        val applies = out.int
        return Triple(applies != 0, progress, iteration)
    }

    /** Adds a transition by name and recipe. A name already registered is
     * refused rather than shadowed. */
    fun registerTransition(
        name: String,
        otioType: String = "Custom",
        overlaps: Boolean = true,
        behaviour: Int = 1,
        angle: Float = 0f,
        reach: Float = 0.3f,
        color: FloatArray = floatArrayOf(1f, 1f, 1f),
    ): Int? {
        val nameBytes = name.toByteArray(Charsets.UTF_8)
        val typeBytes = otioType.toByteArray(Charsets.UTF_8)
        val nameBuffer = ByteBuffer.allocateDirect(maxOf(nameBytes.size, 1)).order(ByteOrder.nativeOrder())
        val typeBuffer = ByteBuffer.allocateDirect(maxOf(typeBytes.size, 1)).order(ByteOrder.nativeOrder())
        val colorBuffer = ByteBuffer.allocateDirect(12).order(ByteOrder.nativeOrder())
        nameBuffer.put(nameBytes).rewind()
        typeBuffer.put(typeBytes).rewind()
        colorBuffer.asFloatBuffer().put(color.copyOf(3))
        val id =
            Gosslens.nativeEditTransitionRegister(
                nameBuffer,
                nameBytes.size,
                typeBuffer,
                typeBytes.size,
                if (overlaps) 1 else 0,
                behaviour,
                angle,
                reach,
                colorBuffer,
            )
        return if (id < 0) null else id
    }

    /** What the transition draws at one point and one instant, or null when
     * this build draws no such transition. */
    fun transitionSample(
        id: Int,
        u: Float,
        v: Float,
        progress: Float,
    ): GossTransitionSample? {
        val raw = ByteBuffer.allocateDirect(Gosslens.TRANSITION_SAMPLE_BYTES).order(ByteOrder.nativeOrder())
        if (Gosslens.nativeEditTransitionSample(id, u, v, progress, raw) != 0) return null
        raw.rewind()
        return GossTransitionSample(
            fromUV = floatArrayOf(raw.float, raw.float),
            toUV = floatArrayOf(raw.float, raw.float),
            mix = raw.float,
            flash = raw.float,
        )
    }

    /** Every transition this build draws, by the stable name a template and a
     * document carry. The id is an index into this build alone. */
    fun transitionNames(): List<String> {
        val names = mutableListOf<String>()
        val out = ByteBuffer.allocateDirect(64).order(ByteOrder.nativeOrder())
        for (id in 0 until Gosslens.nativeEditTransitionCount()) {
            out.rewind()
            val written = Gosslens.nativeEditTransitionName(id, out, out.capacity())
            if (written <= 0) continue
            val bytes = ByteArray(written)
            out.rewind()
            out.get(bytes)
            names.add(String(bytes, Charsets.UTF_8))
        }
        return names
    }

    /** Every transition this build imported from an upstream-contract file,
     * in the order the ids a session takes follow. */
    fun importedTransitionNames(): List<String> {
        val names = mutableListOf<String>()
        val out = ByteBuffer.allocateDirect(64).order(ByteOrder.nativeOrder())
        for (id in 1..Gosslens.nativeEditImportedTransitionCount()) {
            out.rewind()
            val written = Gosslens.nativeEditImportedTransitionName(id, out, out.capacity())
            if (written <= 0) continue
            val bytes = ByteArray(written)
            out.rewind()
            out.get(bytes)
            names.add(String(bytes, Charsets.UTF_8))
        }
        return names
    }

    /** The id a name resolves to in this build, or null when it draws none. */
    fun transitionId(name: String): Int? {
        val bytes = name.toByteArray(Charsets.UTF_8)
        val buffer = ByteBuffer.allocateDirect(maxOf(bytes.size, 1)).order(ByteOrder.nativeOrder())
        buffer.put(bytes)
        buffer.rewind()
        val id = Gosslens.nativeEditTransitionByName(buffer, bytes.size)
        return if (id < 0) null else id
    }

    /** Frees what the edit measured. Closing twice does nothing. */
    override fun close() {
        if (closed) return
        closed = true
        Gosslens.nativeAutoCutClose(engine.handle, handle)
    }
}
